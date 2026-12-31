extends "res://tests/test_suite.gd"
## Unit tests for EnemyStateMachine (pure behaviour transitions).

const Machine := preload("res://scripts/combat/enemy_state_machine.gd")

var PATROL := Machine.State.PATROL
var ALERT := Machine.State.ALERT
var ATTACK := Machine.State.ATTACK
var RETREAT := Machine.State.RETREAT
var SEARCH := Machine.State.SEARCH
var RETURN := Machine.State.RETURN

const TARGET := Vector3(5.0, 0.0, 2.0)


func _seen_machine() -> RefCounted:
	var m: RefCounted = Machine.new()
	m.notify_seen(TARGET)
	return m


func test_starts_in_patrol() -> void:
	var m: RefCounted = Machine.new()
	check_equal(m.current_state, PATROL)
	check_equal(m.previous_state, PATROL)
	check_false(m.is_alerted())


func test_state_names_are_stable() -> void:
	check_equal(Machine.state_to_name(PATROL), "PATROL")
	check_equal(Machine.state_to_name(ALERT), "ALERT")
	check_equal(Machine.state_to_name(ATTACK), "ATTACK")
	check_equal(Machine.state_to_name(RETREAT), "RETREAT")
	check_equal(Machine.state_to_name(SEARCH), "SEARCH")
	check_equal(Machine.state_to_name(RETURN), "RETURN")


func test_patrol_stays_unaware_without_sight() -> void:
	var m: RefCounted = Machine.new()
	for i: int in 20:
		check_equal(m.update(0.1, false, 0.0, 1.0), PATROL)
	check_false(m.is_alerted())


func test_patrol_enters_alert_on_sight_within_range_and_requests_assistance() -> void:
	var m := _seen_machine()
	var help: Array = []
	m.assistance_requested.connect(func(position: Vector3) -> void:
		help.append(position)
	)
	check_false(m.is_alerted(), "notify_seen only records; update decides the transition")
	check_equal(m.update(0.1, true, 10.0, 1.0), ALERT)
	check_true(m.is_alerted())
	check_equal(help, [TARGET], "entering ALERT emits assistance_requested with the last known position")
	m.update(0.1, true, 10.0, 1.0)
	check_equal(help.size(), 1, "assistance is not re-emitted while staying in ALERT")


func test_patrol_ignores_targets_beyond_attack_range() -> void:
	var m: RefCounted = Machine.new()
	m.notify_seen(TARGET)
	check_equal(m.update(0.1, true, m.attack_range + 5.0, 1.0), PATROL)


func test_alert_waits_then_attacks_when_target_still_visible() -> void:
	var m := _seen_machine()
	check_equal(m.update(0.3, true, 8.0, 1.0), ALERT, "PATROL -> ALERT starts the reaction timer")
	check_equal(m.update(0.3, true, 8.0, 1.0), ALERT)
	check_equal(m.update(0.29, true, 8.0, 1.0), ALERT, "0.59 s not yet reached")
	check_equal(m.update(0.02, true, 8.0, 1.0), ATTACK)
	check_true(m.is_alerted())


func test_alert_goes_to_search_when_target_is_lost() -> void:
	var m := _seen_machine()
	check_equal(m.update(0.3, true, 8.0, 1.0), ALERT)
	check_equal(m.update(0.3, true, 8.0, 1.0), ALERT)
	check_equal(m.update(0.3, false, 0.0, 1.0), SEARCH, "reaction finished without a visible target")


func test_attack_does_not_retreat_above_health_threshold() -> void:
	var m := _attack_machine()
	check_equal(m.update(0.1, true, 8.0, 0.36), ATTACK)
	check_equal(m.update(0.1, true, 8.0, 0.8), ATTACK)


func test_attack_retreats_at_low_health_then_returns_or_searches() -> void:
	var m := _attack_machine()
	check_equal(m.update(0.1, true, 8.0, 0.35), RETREAT)
	check_true(m.is_alerted())
	check_equal(m.update(1.0, true, 8.0, 0.35), RETREAT)
	check_equal(m.update(1.0, true, 8.0, 0.35), RETREAT, "retreat lasts 2.5 s")
	check_equal(m.update(0.51, true, 8.0, 0.35), ATTACK)
	check_approx(m.get_retreat_cooldown(), Machine.RETREAT_COOLDOWN)
	check_equal(m.update(0.1, true, 8.0, 0.2), ATTACK, "no immediate second retreat during cooldown")
	check_equal(m.update(Machine.RETREAT_COOLDOWN, true, 8.0, 0.2), RETREAT, "retreat available again after cooldown")


func test_retreat_without_sight_falls_to_search() -> void:
	var m := _attack_machine()
	check_equal(m.update(0.1, true, 8.0, 0.2), RETREAT)
	check_equal(m.update(2.5, false, 0.0, 0.2), SEARCH)


func test_attack_lost_sight_grace_then_search() -> void:
	var m := _attack_machine()
	check_equal(m.update(1.9, false, 0.0, 0.8), ATTACK, "still inside 2 s grace")
	check_equal(m.update(0.11, false, 0.0, 0.8), SEARCH)


func test_attack_lost_sight_timer_resets_when_target_reappears() -> void:
	var m := _attack_machine()
	check_equal(m.update(1.5, false, 0.0, 0.8), ATTACK)
	check_equal(m.update(0.1, true, 8.0, 0.8), ATTACK)
	check_equal(m.update(1.5, false, 0.0, 0.8), ATTACK, "grace restarted after reacquiring sight")
	check_equal(m.update(0.6, false, 0.0, 0.8), SEARCH)


func test_search_reattacks_visible_target() -> void:
	var m := _attack_machine()
	m.update(0.1, true, 8.0, 0.2)
	check_equal(m.update(2.5, false, 0.0, 0.2), SEARCH)
	check_equal(m.update(0.1, true, 12.0, 0.2), ATTACK)


func test_search_looks_around_at_last_known_position_then_returns() -> void:
	var m := _attack_machine()
	m.update(0.1, true, 8.0, 0.2)
	check_equal(m.update(2.5, false, 0.0, 0.2), SEARCH)
	# Not arrived yet: stays SEARCH even beyond the look-around duration.
	check_equal(m.update(4.4, false, 0.0, 0.2, false), SEARCH, "still travelling to last known position")
	check_equal(m.update(0.05, false, 0.0, 0.2, true), SEARCH, "look-around has only just started")
	check_equal(m.update(4.4, false, 0.0, 0.2, true), SEARCH, "4.45 s of look-around < 4.5 s")
	check_equal(m.update(0.1, false, 0.0, 0.2, true), RETURN)


func test_search_times_out_even_if_never_arrives() -> void:
	var m := _attack_machine()
	m.update(0.1, true, 8.0, 0.2)
	check_equal(m.update(2.5, false, 0.0, 0.2), SEARCH)
	check_equal(m.update(11.9, false, 0.0, 0.2, false), SEARCH)
	check_equal(m.update(0.2, false, 0.0, 0.2, false), RETURN)


func test_return_resumes_patrol_or_realerts_on_sight() -> void:
	var m := _attack_machine()
	m.update(0.1, true, 8.0, 0.2)
	m.update(2.5, false, 0.0, 0.2)
	check_equal(m.update(12.1, false, 0.0, 0.2, false), RETURN, "search timed out without arriving")
	check_false(m.is_alerted(), "RETURN is an unaware state")
	check_equal(m.update(0.1, false, 0.0, 0.2, false), RETURN)
	check_equal(m.update(0.1, false, 0.0, 0.2, true), PATROL)


func test_return_that_sees_target_goes_through_alert() -> void:
	var m := _attack_machine()
	m.update(0.1, true, 8.0, 0.2)
	m.update(2.5, false, 0.0, 0.2)
	check_equal(m.update(12.1, false, 0.0, 0.2, false), RETURN)
	check_equal(m.update(0.1, true, 10.0, 0.2), ALERT)
	check_equal(m.update(Machine.ALERT_DURATION, true, 10.0, 0.2), ATTACK)


func test_hearing_stimulus_alerts_only_unaware_states() -> void:
	var m: RefCounted = Machine.new()
	var noise := Vector3(3.0, 0.0, 4.0)
	m.hear_stimulus(noise)
	check_equal(m.current_state, ALERT)
	check_equal(m.last_known_position, noise)
	# ALERT stays ALERT and keeps the newest investigation point.
	m.hear_stimulus(Vector3(1.0, 0.0, 1.0))
	check_equal(m.current_state, ALERT)
	check_equal(m.last_known_position, Vector3(1.0, 0.0, 1.0))
	# SEARCH re-alerts.
	m.update(0.7, false, 0.0, 1.0)
	check_equal(m.current_state, SEARCH)
	m.hear_stimulus(Vector3(2.0, 0.0, 2.0))
	check_equal(m.current_state, ALERT)


func test_hearing_stimulus_does_not_interrupt_attack_or_retreat() -> void:
	var m := _attack_machine()
	check_equal(m.update(0.1, true, 8.0, 1.0), ATTACK)
	m.hear_stimulus(Vector3(9.0, 0.0, 9.0))
	check_equal(m.current_state, ATTACK)
	check_equal(m.last_known_position, Vector3(9.0, 0.0, 9.0))
	m.update(0.1, true, 8.0, 0.2)
	check_equal(m.current_state, RETREAT)
	m.hear_stimulus(Vector3(1.0, 0.0, 1.0))
	check_equal(m.current_state, RETREAT)


func test_take_damage_from_patrol_alerts_toward_attacker() -> void:
	var m: RefCounted = Machine.new()
	var attacker := Vector3(-4.0, 0.0, 6.0)
	m.take_damage(attacker)
	check_equal(m.current_state, ALERT)
	check_equal(m.last_known_position, attacker)
	check_true(m.is_alerted())


func test_take_damage_in_alert_restarts_reaction_timer() -> void:
	var m := _seen_machine()
	m.update(0.5, true, 8.0, 1.0)
	m.take_damage(TARGET)
	check_equal(m.current_state, ALERT)
	check_equal(m.update(0.3, true, 8.0, 1.0), ALERT, "reaction delay restarted by hit")
	check_equal(m.update(0.3, true, 8.0, 1.0), ATTACK)


func test_take_damage_without_source_keeps_last_known_position() -> void:
	var m := _seen_machine()
	m.take_damage()
	check_equal(m.current_state, ALERT)
	check_equal(m.last_known_position, TARGET)


func _attack_machine() -> RefCounted:
	var m := _seen_machine()
	m.update(0.1, true, 8.0, 1.0) # PATROL -> ALERT
	m.update(Machine.ALERT_DURATION, true, 8.0, 1.0) # ALERT -> ATTACK
	m.update(10.0, true, 8.0, 1.0) # burn out the retreat cooldown window used by update's timer
	return m
