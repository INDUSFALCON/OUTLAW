extends "res://tests/test_suite.gd"
## Unit tests for WeaponState and WeaponData (pure ammo/reload/cooldown logic).


func _make_data() -> WeaponData:
	var data := WeaponData.new()
	data.weapon_id = &"test_rifle"
	data.display_name = "Test Rifle"
	data.category = "carbine"
	data.damage = 20.0
	data.fire_rate = 4.0
	data.magazine_size = 3
	data.starting_reserve = 6
	data.max_reserve = 6
	data.reload_time = 1.0
	return data


func test_configure_fills_magazine_and_reserve() -> void:
	var data := _make_data()
	var state := WeaponState.new(data)
	check_equal(state.get_magazine(), 3)
	check_equal(state.get_reserve(), 6)
	check_false(state.is_reloading())
	check_true(state.can_fire())
	check_equal(state.get_reload_remaining(), 0.0)
	check_equal(state.get_reload_progress(), 0.0)
	check_equal(state.get_data(), data)


func test_empty_constructor_is_inert() -> void:
	var state := WeaponState.new()
	check_equal(state.get_magazine(), 0)
	check_equal(state.get_reserve(), 0)
	check_false(state.can_fire())
	check_false(state.fire())
	check_false(state.start_reload())


func test_fire_consumes_round_and_respects_cooldown() -> void:
	var state := WeaponState.new(_make_data())
	var fired_events: Array = []
	var ammo_events: Array = []
	state.fired.connect(func(ammo: int, reserve: int) -> void:
		fired_events.append([ammo, reserve])
	)
	state.ammo_changed.connect(func(ammo: int, reserve: int) -> void:
		ammo_events.append([ammo, reserve])
	)
	check_true(state.fire())
	check_equal(state.get_magazine(), 2)
	check_equal(state.get_reserve(), 6)
	check_false(state.can_fire(), "cooldown blocks an immediate second shot")
	check_false(state.fire(), "shot during cooldown is rejected")
	check_equal(state.get_magazine(), 2)
	check_equal(fired_events, [[2, 6]])
	check_equal(ammo_events, [[2, 6]])
	state.tick(0.2)
	check_false(state.can_fire(), "0.2 s is under the 0.25 s cooldown")
	state.tick(0.06)
	check_true(state.can_fire())
	check_true(state.fire())
	check_equal(state.get_magazine(), 1)


func test_tick_ignores_non_positive_delta() -> void:
	var state := WeaponState.new(_make_data())
	check_true(state.fire())
	state.tick(-1.0)
	state.tick(0.0)
	check_false(state.can_fire(), "negative/zero delta must not advance timers")
	state.tick(0.25)
	check_true(state.can_fire())


func test_dry_fire_when_magazine_empty() -> void:
	var state := WeaponState.new(_make_data())
	for i: int in 3:
		check_true(state.fire())
		state.tick(0.25)
	check_equal(state.get_magazine(), 0)
	check_false(state.can_fire())
	var dry_count := [0]
	state.dry_fired.connect(func() -> void:
		dry_count[0] += 1
	)
	check_false(state.fire())
	check_equal(dry_count[0], 1, "dry_fired emitted once for an empty trigger pull")
	check_equal(state.get_magazine(), 0, "empty trigger pull never makes the magazine negative")


func test_cannot_fire_while_reloading() -> void:
	var state := WeaponState.new(_make_data())
	check_true(state.fire())
	state.tick(0.25)
	check_true(state.start_reload())
	check_true(state.is_reloading())
	check_false(state.can_fire())
	check_false(state.fire())
	check_equal(state.get_magazine(), 2)


func test_reload_takes_full_duration_and_moves_missing_rounds() -> void:
	var state := WeaponState.new(_make_data())
	check_true(state.fire())
	state.tick(0.25)
	var events: Array = []
	state.reload_started.connect(func(duration: float) -> void:
		events.append(["started", duration])
	)
	state.reload_finished.connect(func(rounds: int) -> void:
		events.append(["finished", rounds])
	)
	check_true(state.start_reload())
	check_equal(state.get_reload_remaining(), 1.0)
	check_false(state.start_reload(), "cannot restart an in-progress reload")
	check_approx(state.get_reload_progress(), 0.0)
	state.tick(0.4)
	check_true(state.is_reloading())
	check_approx(state.get_reload_remaining(), 0.6)
	check_approx(state.get_reload_progress(), 0.4)
	state.tick(0.4)
	check_true(state.is_reloading(), "reload must not finish early")
	check_approx(state.get_reload_remaining(), 0.2)
	state.tick(0.2)
	check_false(state.is_reloading())
	check_equal(state.get_magazine(), 3)
	check_equal(state.get_reserve(), 5)
	check_equal(state.get_reload_remaining(), 0.0)
	check_equal(state.get_reload_progress(), 0.0)
	check_equal(events, [["started", 1.0], ["finished", 1]])
	check_true(state.can_fire())


func test_reload_does_not_double_count_across_small_ticks() -> void:
	var state := WeaponState.new(_make_data())
	check_true(state.fire())
	state.tick(0.25)
	check_true(state.start_reload())
	for i: int in 9:
		state.tick(0.1)
	check_true(state.is_reloading(), "0.9 s of 1.0 s ticks is not finished")
	state.tick(0.1)
	check_false(state.is_reloading(), "1.0 s of 0.1 s ticks finishes exactly once")
	check_equal(state.get_magazine(), 3)
	check_equal(state.get_reserve(), 5)


func test_reload_fails_with_full_magazine_or_empty_reserve() -> void:
	var state := WeaponState.new(_make_data())
	check_false(state.start_reload(), "full magazine needs no reload")
	for i: int in 3:
		check_true(state.fire())
		state.tick(0.25)
	# Empty the reserve through two reload cycles.
	check_true(state.start_reload())
	state.tick(1.0)
	for i: int in 3:
		check_true(state.fire())
		state.tick(0.25)
	check_true(state.start_reload())
	state.tick(1.0)
	check_equal(state.get_reserve(), 0)
	for i: int in 3:
		check_true(state.fire())
		state.tick(0.25)
	check_false(state.start_reload(), "no reserve ammo left to reload with")
	check_false(state.is_reloading())


func test_partial_reload_only_loads_available_reserve() -> void:
	var data := _make_data()
	data.starting_reserve = 2
	var state := WeaponState.new(data)
	check_true(state.fire())
	state.tick(0.25)
	check_true(state.start_reload())
	state.tick(1.0)
	check_equal(state.get_magazine(), 3, "1 free space filled from the 2-round reserve")
	check_equal(state.get_reserve(), 1)

	data = _make_data()
	data.starting_reserve = 1
	state = WeaponState.new(data)
	check_true(state.fire())
	state.tick(0.25)
	check_true(state.fire())
	state.tick(0.25)
	check_true(state.start_reload())
	state.tick(1.0)
	check_equal(state.get_magazine(), 2)
	check_equal(state.get_reserve(), 0)


func test_cancel_reload_keeps_ammo_and_restores_firing() -> void:
	var state := WeaponState.new(_make_data())
	check_true(state.fire())
	state.tick(0.25)
	var cancelled := [0]
	state.reload_cancelled.connect(func() -> void:
		cancelled[0] += 1
	)
	check_true(state.start_reload())
	state.tick(0.5)
	state.cancel_reload()
	check_false(state.is_reloading())
	check_equal(state.get_magazine(), 2)
	check_equal(state.get_reserve(), 6)
	check_equal(state.get_reload_remaining(), 0.0)
	check_equal(cancelled[0], 1)
	check_true(state.can_fire())
	state.cancel_reload()
	check_equal(cancelled[0], 1, "cancelling when not reloading is a no-op")


func test_resupply_restores_full_loadout_and_cancels_reload() -> void:
	var state := WeaponState.new(_make_data())
	check_true(state.fire())
	state.tick(0.25)
	check_true(state.start_reload())
	state.resupply()
	check_false(state.is_reloading())
	check_equal(state.get_magazine(), 3)
	check_equal(state.get_reserve(), 6)
	check_true(state.can_fire())


func test_zero_reload_time_completes_immediately() -> void:
	var data := _make_data()
	data.reload_time = 0.0
	var state := WeaponState.new(data)
	check_true(state.fire())
	state.tick(0.25)
	check_true(state.start_reload())
	check_false(state.is_reloading())
	check_equal(state.get_magazine(), 3)
	check_equal(state.get_reserve(), 5)


func test_starting_reserve_is_clamped_to_max() -> void:
	var data := _make_data()
	data.starting_reserve = 99
	data.max_reserve = 6
	var state := WeaponState.new(data)
	check_equal(state.get_reserve(), 6)
