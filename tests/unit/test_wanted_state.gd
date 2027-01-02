extends "res://tests/test_suite.gd"
## Unit tests for the Milestone 06 wanted-level rules (WantedState).

const WantedStateScript := preload("res://scripts/systems/wanted_state.gd")


func test_initial_state() -> void:
	var state: WantedState = WantedStateScript.new()
	check_false(state.is_wanted(), "starts not wanted")
	check_approx(state.get_heat(), 0.0, 0.0001, "starts at zero heat")
	check_equal(state.get_stars(), 0, "starts at zero stars")
	check_equal(state.get_officer_target(), 0, "no officers dispatched at zero stars")
	check_equal(state.get_wanted_text(), "WANTED [-----] 0/5", "idle wanted text")
	check_false(state.is_replica(), "authoritative by default")


func test_robbery_starts_wanted() -> void:
	var state: WantedState = WantedStateScript.new()
	var events: Array = []
	state.crime_committed.connect(func(kind: StringName, added: float, heat: float) -> void:
		events.append([kind, added, heat])
	)
	check_true(state.commit_crime(WantedStateScript.KIND_ROBBERY), "robbery applies")
	check_true(state.is_wanted(), "robbery starts a wanted level")
	check_approx(state.get_heat(), WantedStateScript.ROBBERY_HEAT, 0.0001, "robbery adds its heat")
	check_approx(state.get_heat(), 40.0, 0.0001, "robbery heat is 40")
	check_equal(state.get_stars(), 2, "40 heat is two stars")
	check_equal(state.get_officer_target(), 4, "two stars dispatch four officers")
	check_equal(state.get_wanted_text(), "WANTED [##---] 2/5", "two-star wanted text")
	check_approx(state.get_grace_remaining(), WantedStateScript.DECAY_GRACE, 0.0001, "robbery starts the decay grace period")
	check_equal(events.size(), 1, "robbery emits one crime event")
	check_equal(events[0][0], WantedStateScript.KIND_ROBBERY, "crime event names the robbery")
	check_approx(events[0][1], 40.0, 0.0001, "crime event reports heat added")


func test_crimes_require_wanted_level() -> void:
	var state: WantedState = WantedStateScript.new()
	check_false(state.commit_crime(WantedStateScript.KIND_GUNSHOT), "gunfire is ignored when not wanted")
	check_false(state.commit_crime(WantedStateScript.KIND_GUARD_KILL), "guard kill is ignored when not wanted")
	check_false(state.commit_crime(WantedStateScript.KIND_POLICE_KILL), "police kill is ignored when not wanted")
	check_false(state.commit_crime(&"unknown"), "unknown crime kind is rejected")
	check_approx(state.get_heat(), 0.0, 0.0001, "ignored crimes add no heat")
	check_false(state.is_wanted(), "still not wanted")


func test_gunshot_cooldown() -> void:
	var state: WantedState = WantedStateScript.new()
	state.commit_crime(WantedStateScript.KIND_ROBBERY)
	check_true(state.commit_crime(WantedStateScript.KIND_GUNSHOT), "first gunshot while wanted adds heat")
	check_approx(state.get_heat(), 48.0, 0.001, "gunshot adds 8 heat (40 -> 48)")
	check_equal(state.get_stars(), 3, "48 heat is three stars")
	check_false(state.commit_crime(WantedStateScript.KIND_GUNSHOT), "second gunshot inside the cooldown is ignored")
	check_approx(state.get_heat(), 48.0, 0.001, "cooldown blocks extra heat")
	state.tick(WantedStateScript.GUNSHOT_COOLDOWN * 0.5)
	check_false(state.commit_crime(WantedStateScript.KIND_GUNSHOT), "still on cooldown halfway through")
	state.tick(WantedStateScript.GUNSHOT_COOLDOWN * 0.5)
	check_approx(state.get_gunshot_cooldown(), 0.0, 0.0001, "cooldown expires after its window")
	check_true(state.commit_crime(WantedStateScript.KIND_GUNSHOT), "gunshot after the cooldown adds heat again")
	check_approx(state.get_heat(), 56.0, 0.001, "second gunshot adds 8 heat (48 -> 56)")


func test_kill_heat_and_cap() -> void:
	var state: WantedState = WantedStateScript.new()
	var gained: Array = []
	state.crime_committed.connect(func(_kind: StringName, added: float, _heat: float) -> void:
		gained.append(added)
	)
	state.commit_crime(WantedStateScript.KIND_ROBBERY)
	check_true(state.commit_crime(WantedStateScript.KIND_GUARD_KILL), "guard kill while wanted adds heat")
	check_approx(state.get_heat(), 60.0, 0.001, "guard kill adds 20 heat (40 -> 60)")
	check_equal(state.get_stars(), 3, "60 heat is three stars")
	check_true(state.commit_crime(WantedStateScript.KIND_POLICE_KILL), "police kill while wanted adds heat")
	check_approx(state.get_heat(), 85.0, 0.001, "police kill adds 25 heat (60 -> 85)")
	check_equal(state.get_stars(), 5, "85 heat is five stars")
	check_equal(state.get_officer_target(), 10, "five stars dispatch ten officers")
	check_true(state.commit_crime(WantedStateScript.KIND_GUARD_KILL), "crime at high heat still registers")
	check_approx(state.get_heat(), WantedStateScript.MAX_HEAT, 0.0001, "heat caps at 100")
	check_equal(state.get_stars(), WantedStateScript.MAX_STARS, "heat never exceeds five stars")
	check_approx(float(gained[3]), 15.0, 0.0001, "capped crime reports only the heat actually added (85 -> 100)")
	state.commit_crime(WantedStateScript.KIND_GUARD_KILL)
	check_approx(float(gained[4]), 0.0, 0.0001, "crime at max heat adds no heat")
	check_approx(state.get_heat(), WantedStateScript.MAX_HEAT, 0.0001, "heat stays capped at 100")
	check_equal(state.get_wanted_text(), "WANTED [#####] 5/5", "five-star wanted text")


func test_star_thresholds() -> void:
	var state: WantedState = WantedStateScript.new()
	state.set_replica(true)
	var expectations := {
		0.0: 0, 0.1: 1, 20.0: 1, 20.1: 2, 40.0: 2, 40.1: 3,
		60.0: 3, 60.1: 4, 80.0: 4, 80.1: 5, 100.0: 5,
	}
	for heat: float in expectations.keys():
		state.apply_remote_heat(heat)
		check_equal(state.get_stars(), int(expectations[heat]), "heat %.1f maps to %d stars" % [heat, int(expectations[heat])])
		check_equal(state.get_officer_target(), int(expectations[heat]) * 2, "officer target follows stars at %.1f heat" % heat)
	state.apply_remote_heat(500.0)
	check_approx(state.get_heat(), 100.0, 0.0001, "replica heat clamps to max")
	check_equal(state.get_stars(), 5, "over-max replica heat stays five stars")
	state.apply_remote_heat(-5.0)
	check_approx(state.get_heat(), 0.0, 0.0001, "replica heat clamps to zero")


func test_grace_period_blocks_decay() -> void:
	var state: WantedState = WantedStateScript.new()
	state.commit_crime(WantedStateScript.KIND_ROBBERY)
	state.tick(2.0)
	check_approx(state.get_heat(), 40.0, 0.001, "no decay 2 s after the crime")
	check_approx(state.get_grace_remaining(), 3.0, 0.001, "grace counts down")
	state.tick(2.5)
	check_approx(state.get_heat(), 40.0, 0.001, "no decay just before grace expires")
	check_approx(state.get_grace_remaining(), 0.5, 0.001, "grace nearly elapsed")
	state.tick(0.5)
	check_approx(state.get_heat(), 40.0, 0.001, "exact grace expiry still adds no decay")
	state.tick(0.5)
	check_approx(state.get_heat(), 36.0, 0.001, "heat decays at 8 per second after grace")


func test_crime_resets_grace() -> void:
	var state: WantedState = WantedStateScript.new()
	state.commit_crime(WantedStateScript.KIND_ROBBERY)
	state.tick(4.5)
	check_approx(state.get_grace_remaining(), 0.5, 0.001, "grace almost over")
	state.commit_crime(WantedStateScript.KIND_GUARD_KILL)
	check_approx(state.get_grace_remaining(), WantedStateScript.DECAY_GRACE, 0.0001, "new crime restarts the grace period")
	state.tick(4.0)
	check_approx(state.get_heat(), 60.0, 0.001, "heat holds during the new grace period")


func test_decay_clears_wanted() -> void:
	var state: WantedState = WantedStateScript.new()
	var counts := {"cleared": 0, "stars": []}
	state.wanted_cleared.connect(func() -> void:
		counts["cleared"] += 1
	)
	state.stars_changed.connect(func(stars: int) -> void:
		counts["stars"].append(stars)
	)
	state.commit_crime(WantedStateScript.KIND_ROBBERY)
	state.commit_crime(WantedStateScript.KIND_GUNSHOT)
	check_equal(counts["stars"].size(), 2, "robbery and gunshot each cross a star boundary (2 then 3)")
	# Grace 5 s, then 48 heat at 8/s -> 6 s to zero.
	state.tick(WantedStateScript.DECAY_GRACE)
	state.tick(1.0)
	check_approx(state.get_heat(), 40.0, 0.001, "48 heat decays to 40 after one second")
	check_equal(state.get_stars(), 2, "crossing back under 41 drops to two stars")
	check_equal(counts["stars"].size(), 3, "dropping to two stars emits stars_changed")
	state.tick(4.0)
	check_approx(state.get_heat(), 8.0, 0.001, "heat falls to 8 after five decay seconds")
	check_true(state.is_wanted(), "still wanted above zero heat")
	state.tick(0.5)
	check_approx(state.get_heat(), 4.0, 0.001, "heat keeps falling")
	check_equal(counts["cleared"], 0, "not cleared while heat remains")
	state.tick(1.0)
	check_approx(state.get_heat(), 0.0, 0.0001, "heat floors at zero")
	check_false(state.is_wanted(), "decay clears the wanted level")
	check_equal(state.get_stars(), 0, "evade returns to zero stars")
	check_equal(counts["cleared"], 1, "evade emits wanted_cleared once")
	check_equal(state.get_wanted_text(), "WANTED [-----] 0/5", "evaded wanted text")
	state.tick(2.0)
	check_equal(counts["cleared"], 1, "further ticks do not re-emit wanted_cleared")
	check_approx(state.get_heat(), 0.0, 0.0001, "heat never goes negative")


func test_clear_wanted() -> void:
	var state: WantedState = WantedStateScript.new()
	var counts := {"cleared": 0}
	state.wanted_cleared.connect(func() -> void:
		counts["cleared"] += 1
	)
	state.clear_wanted()
	check_equal(counts["cleared"], 0, "clearing when not wanted emits nothing")
	state.commit_crime(WantedStateScript.KIND_ROBBERY)
	state.clear_wanted()
	check_false(state.is_wanted(), "clear_wanted removes the wanted level")
	check_approx(state.get_heat(), 0.0, 0.0001, "clear_wanted zeroes heat")
	check_equal(state.get_stars(), 0, "clear_wanted zeroes stars")
	check_equal(counts["cleared"], 1, "clear_wanted emits wanted_cleared once")
	state.tick(1.0)
	check_approx(state.get_heat(), 0.0, 0.0001, "cleared state does not decay negative")


func test_replica_ignores_local_changes() -> void:
	var state: WantedState = WantedStateScript.new()
	state.set_replica(true)
	check_true(state.is_replica(), "replica flag set")
	check_false(state.commit_crime(WantedStateScript.KIND_ROBBERY), "replica rejects local crimes")
	state.apply_remote_heat(40.0)
	check_equal(state.get_stars(), 2, "replica mirrors host heat")
	check_false(state.commit_crime(WantedStateScript.KIND_GUNSHOT), "replica still rejects crimes after sync")
	state.tick(100.0)
	check_approx(state.get_heat(), 40.0, 0.0001, "replica does not decay locally")
	state.clear_wanted()
	check_approx(state.get_heat(), 40.0, 0.0001, "replica ignores local clear")
	var counts := {"cleared": 0}
	state.wanted_cleared.connect(func() -> void:
		counts["cleared"] += 1
	)
	state.apply_remote_heat(0.0)
	check_equal(counts["cleared"], 1, "host clearing emits wanted_cleared on the replica")
	check_false(state.is_wanted(), "replica follows host clear")
	state.apply_remote_heat(NAN)
	check_approx(state.get_heat(), 0.0, 0.0001, "non-finite host heat is ignored")
