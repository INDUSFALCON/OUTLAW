extends "res://tests/test_suite.gd"
## Unit tests for WeaponBallistics (range falloff and deterministic spread).


func _data() -> WeaponData:
	var data := WeaponData.new()
	data.damage = 20.0
	data.falloff_start = 20.0
	data.falloff_end = 40.0
	data.min_damage_ratio = 0.5
	return data


func test_damage_is_full_inside_falloff_start() -> void:
	var data := _data()
	check_approx(WeaponBallistics.compute_damage(data, 0.0), 20.0)
	check_approx(WeaponBallistics.compute_damage(data, 10.0), 20.0)
	check_approx(WeaponBallistics.compute_damage(data, 20.0), 20.0, 0.0001, "falloff starts after start distance")


func test_damage_falls_off_linearly_to_minimum() -> void:
	var data := _data()
	check_approx(WeaponBallistics.compute_damage(data, 30.0), 15.0, 0.0001, "midpoint is halfway between full and minimum")
	check_approx(WeaponBallistics.compute_damage(data, 40.0), 10.0, 0.0001, "end distance deals minimum ratio damage")
	check_approx(WeaponBallistics.compute_damage(data, 200.0), 10.0, 0.0001, "beyond falloff_end clamps to minimum")


func test_invalid_falloff_range_clamps_after_start() -> void:
	var data := _data()
	data.falloff_end = 20.0
	check_approx(WeaponBallistics.compute_damage(data, 20.0), 20.0)
	check_approx(WeaponBallistics.compute_damage(data, 20.01), 10.0)
	data.falloff_end = 10.0
	check_approx(WeaponBallistics.compute_damage(data, 21.0), 10.0)


func test_null_data_deals_zero() -> void:
	check_approx(WeaponBallistics.compute_damage(null, 10.0), 0.0)


func test_zero_spread_returns_forward() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var forward := Vector3(1.0, 0.2, -0.5)
	var result := WeaponBallistics.spread_direction(forward, 0.0, rng)
	check_approx(result.distance_to(forward.normalized()), 0.0, 0.0001)
	result = WeaponBallistics.spread_direction(forward, -3.0, rng)
	check_approx(result.distance_to(forward.normalized()), 0.0, 0.0001)


func test_degenerate_forward_falls_back_to_forward_axis() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 1
	var result := WeaponBallistics.spread_direction(Vector3.ZERO, 2.0, rng)
	check_approx(result.length(), 1.0, 0.0001, "always unit length")


func test_spread_direction_stays_inside_cone_and_is_unit_length() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261230
	var forward := Vector3(0.0, 0.1, -1.0).normalized()
	var spread := 4.0
	for i: int in 200:
		var dir := WeaponBallistics.spread_direction(forward, spread, rng)
		check_approx(dir.length(), 1.0, 0.0005)
		var angle := rad_to_deg(forward.angle_to(dir))
		if angle > spread + 0.001:
			check_true(false, "pellet angle %.3f exceeded spread %.3f" % [angle, spread])
			return
	check_true(true)


func test_spread_direction_is_deterministic_per_seed() -> void:
	var a := RandomNumberGenerator.new()
	a.seed = 99
	var b := RandomNumberGenerator.new()
	b.seed = 99
	var c := RandomNumberGenerator.new()
	c.seed = 100
	var forward := Vector3(0.0, 0.0, -1.0)
	var differs := false
	for i: int in 10:
		var da := WeaponBallistics.spread_direction(forward, 3.0, a)
		var db := WeaponBallistics.spread_direction(forward, 3.0, b)
		var dc := WeaponBallistics.spread_direction(forward, 3.0, c)
		check_approx(da.distance_to(db), 0.0, 0.000001, "same seed gives identical pellet")
		if da.distance_to(dc) > 0.0001:
			differs = true
	check_true(differs, "different seeds produce different patterns")


func test_spread_handles_vertical_forward() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var up := Vector3.UP
	for i: int in 20:
		var dir := WeaponBallistics.spread_direction(up, 2.0, rng)
		check_approx(dir.length(), 1.0, 0.0005)
		check_true(rad_to_deg(up.angle_to(dir)) <= 2.001)
