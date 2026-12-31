extends "res://tests/test_suite.gd"
## Unit tests for HealthPool (pure damage/heal/death rules).


func test_starts_full_and_alive() -> void:
	var pool := HealthPool.new(100.0)
	check_equal(pool.get_health(), 100.0)
	check_equal(pool.get_max_health(), 100.0)
	check_false(pool.is_dead())
	check_equal(pool.get_ratio(), 1.0)


func test_default_and_zero_maximum() -> void:
	var pool := HealthPool.new()
	check_equal(pool.get_max_health(), 100.0)
	check_equal(pool.get_health(), 100.0)
	var empty := HealthPool.new(0.0)
	check_true(empty.is_dead(), "zero maximum health starts dead")
	check_equal(empty.get_ratio(), 0.0)


func test_apply_damage_reduces_health_and_returns_applied() -> void:
	var pool := HealthPool.new(60.0)
	var damage_events: Array = []
	var change_events: Array = []
	pool.damaged.connect(func(amount: float, remaining: float) -> void:
		damage_events.append([amount, remaining])
	)
	pool.health_changed.connect(func(current: float, maximum: float) -> void:
		change_events.append([current, maximum])
	)
	check_equal(pool.apply_damage(24.0), 24.0)
	check_equal(pool.get_health(), 36.0)
	check_approx(pool.get_ratio(), 0.6)
	check_equal(pool.apply_damage(50.0), 36.0, "overkill applies only remaining health")
	check_equal(pool.get_health(), 0.0)
	check_true(pool.is_dead())
	check_equal(damage_events, [[24.0, 36.0], [36.0, 0.0]])
	check_equal(change_events, [[36.0, 60.0], [0.0, 60.0]])


func test_died_fires_exactly_once() -> void:
	var pool := HealthPool.new(50.0)
	var deaths := [0]
	pool.died.connect(func() -> void:
		deaths[0] += 1
	)
	pool.apply_damage(49.0)
	check_equal(deaths[0], 0)
	pool.apply_damage(1.0)
	check_equal(deaths[0], 1)
	check_equal(pool.apply_damage(10.0), 0.0, "hits on a dead pool are ignored")
	check_equal(pool.apply_damage(1.0), 0.0)
	check_equal(deaths[0], 1)
	check_equal(pool.get_health(), 0.0)


func test_zero_and_negative_damage_are_ignored() -> void:
	var pool := HealthPool.new(100.0)
	var events := [0]
	pool.damaged.connect(func(_amount: float, _remaining: float) -> void:
		events[0] += 1
	)
	check_equal(pool.apply_damage(0.0), 0.0)
	check_equal(pool.apply_damage(-5.0), 0.0)
	check_equal(pool.get_health(), 100.0)
	check_equal(events[0], 0)


func test_heal_clamps_to_maximum_and_returns_applied() -> void:
	var pool := HealthPool.new(100.0)
	pool.apply_damage(30.0)
	var healed_events: Array = []
	pool.healed.connect(func(amount: float, remaining: float) -> void:
		healed_events.append([amount, remaining])
	)
	check_equal(pool.heal(10.0), 10.0)
	check_equal(pool.get_health(), 80.0)
	check_equal(pool.heal(50.0), 20.0, "heal cannot exceed maximum")
	check_equal(pool.get_health(), 100.0)
	check_equal(pool.heal(5.0), 0.0, "healing at full health applies nothing")
	check_equal(healed_events, [[10.0, 80.0], [20.0, 100.0]])
	check_equal(pool.heal(0.0), 0.0)
	check_equal(pool.heal(-3.0), 0.0)


func test_dead_pool_cannot_be_healed_until_reset() -> void:
	var pool := HealthPool.new(40.0)
	pool.apply_damage(40.0)
	check_equal(pool.heal(20.0), 0.0)
	check_true(pool.is_dead())
	check_equal(pool.get_health(), 0.0)
	var changes: Array = []
	pool.health_changed.connect(func(current: float, maximum: float) -> void:
		changes.append([current, maximum])
	)
	pool.reset()
	check_false(pool.is_dead())
	check_equal(pool.get_health(), 40.0)
	check_equal(changes, [[40.0, 40.0]], "reset announces the health change")


func test_died_rearms_after_reset() -> void:
	var pool := HealthPool.new(30.0)
	var deaths := [0]
	pool.died.connect(func() -> void:
		deaths[0] += 1
	)
	pool.apply_damage(30.0)
	pool.reset()
	pool.apply_damage(10.0)
	check_equal(deaths[0], 1, "damage after reset is not lethal")
	pool.apply_damage(20.0)
	check_equal(deaths[0], 2, "second death fires died again after reset")
