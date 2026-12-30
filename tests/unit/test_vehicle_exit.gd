extends "res://tests/test_suite.gd"
## Unit tests for VehicleExit (pure exit-candidate search).

const HALF := Vector3(1.05, 0.9, 2.35)
const MARGIN := 0.75


func _identity() -> Transform3D:
	return Transform3D(Basis.IDENTITY, Vector3.ZERO)


func _expected_locals(margin: float = MARGIN) -> Array[Vector3]:
	return [
		Vector3(-HALF.x - margin, 0.15, -0.2),
		Vector3(HALF.x + margin, 0.15, -0.2),
		Vector3(0.0, 0.15, HALF.z + margin),
		Vector3(0.0, 0.15, -HALF.z - margin),
		Vector3(0.0, 2.35, 0.0),
	]


func test_candidates_are_in_priority_order() -> void:
	var candidates := VehicleExit.candidates(_identity(), HALF)
	check_equal(candidates.size(), 5)
	var expected_sides: Array[StringName] = [&"left", &"right", &"rear", &"front", &"roof"]
	for i: int in expected_sides.size():
		check_equal(candidates[i]["side"], expected_sides[i])


func test_identity_positions_match_door_rear_front_and_roof_offsets() -> void:
	var candidates := VehicleExit.candidates(_identity(), HALF)
	var locals := _expected_locals()
	for i: int in candidates.size():
		var actual: Vector3 = candidates[i]["position"]
		var expected: Vector3 = locals[i]
		check_true(actual.is_equal_approx(expected), "candidate %d at %s (expected %s)" % [i, actual, expected])
	check_true((candidates[0]["position"] as Vector3).is_equal_approx(Vector3(-1.8, 0.15, -0.2)), "driver door on the left")
	check_true((candidates[1]["position"] as Vector3).is_equal_approx(Vector3(1.8, 0.15, -0.2)), "passenger door on the right")
	check_true((candidates[2]["position"] as Vector3).is_equal_approx(Vector3(0.0, 0.15, 3.1)), "rear behind +Z")
	check_true((candidates[3]["position"] as Vector3).is_equal_approx(Vector3(0.0, 0.15, -3.1)), "front ahead of -Z")
	check_true((candidates[4]["position"] as Vector3).is_equal_approx(Vector3(0.0, 2.35, 0.0)), "roof above the body")


func test_candidates_follow_rotation_and_translation() -> void:
	var vehicle := Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(10, 0.5, -4))
	var candidates := VehicleExit.candidates(vehicle, HALF)
	var locals := _expected_locals()
	for i: int in candidates.size():
		var actual: Vector3 = candidates[i]["position"]
		var expected: Vector3 = vehicle * locals[i]
		check_true(actual.is_equal_approx(expected), "rotated candidate %d at %s (expected %s)" % [i, actual, expected])
	check_false((candidates[0]["position"] as Vector3).is_equal_approx(Vector3(-1.8, 0.15, -0.2)), "rotation actually moves the point")
	# +90 degrees about Y maps local -X (driver side) onto world +Z, and local -Z (front) onto world -X.
	check_true((candidates[0]["position"] as Vector3).is_equal_approx(Vector3(10.0 - 0.2, 0.65, -4.0 + 1.8)))
	check_true((candidates[3]["position"] as Vector3).is_equal_approx(Vector3(10.0 - 3.1, 0.65, -4.0)))


func test_pick_chooses_driver_side_when_clear() -> void:
	var calls: Array = []
	var choice := VehicleExit.pick(_identity(), HALF, func(candidate: Vector3) -> bool:
		calls.append(candidate)
		return false
	)
	check_true(bool(choice["found"]))
	check_equal(choice["side"], &"left")
	check_true((choice["position"] as Vector3).is_equal_approx(Vector3(-1.8, 0.15, -0.2)))
	check_equal(calls.size(), 1, "stops at the first free candidate")


func test_pick_skips_blocked_candidates_in_order() -> void:
	var expected_sides: Array[StringName] = [&"right", &"rear", &"front", &"roof"]
	for blocked_count: int in range(1, 5):
		var candidate_positions := VehicleExit.candidates(_identity(), HALF)
		var counter: Array[int] = [0]
		var choice := VehicleExit.pick(_identity(), HALF, func(_candidate: Vector3) -> bool:
			var is_blocked := counter[0] < blocked_count
			counter[0] += 1
			return is_blocked
		)
		check_true(bool(choice["found"]), "roof is free for %d blocked candidates" % blocked_count)
		check_equal(choice["side"], expected_sides[blocked_count - 1], "blocked count %d" % blocked_count)
		check_true((choice["position"] as Vector3).is_equal_approx(candidate_positions[blocked_count]["position"]))
		check_equal(counter[0], blocked_count + 1)


func test_pick_all_blocked_falls_back_to_roof() -> void:
	var calls: Array = []
	var roof := VehicleExit.candidates(_identity(), HALF)[4]
	var choice := VehicleExit.pick(_identity(), HALF, func(candidate: Vector3) -> bool:
		calls.append(candidate)
		return true
	)
	check_false(bool(choice["found"]))
	check_equal(choice["side"], &"roof")
	check_true((choice["position"] as Vector3).is_equal_approx(roof["position"] as Vector3))
	check_equal(calls.size(), 5, "tries every candidate exactly once")


func test_pick_tests_candidates_in_world_space() -> void:
	var vehicle := Transform3D(Basis(Vector3.UP, -PI * 0.5), Vector3(-3, 0, 8))
	var expected := VehicleExit.candidates(vehicle, HALF)
	var tested: Array = []
	VehicleExit.pick(vehicle, HALF, func(candidate: Vector3) -> bool:
		tested.append(candidate)
		return false
	)
	check_equal(tested.size(), 1)
	check_true((tested[0] as Vector3).is_equal_approx(expected[0]["position"] as Vector3))
	tested.clear()
	VehicleExit.pick(vehicle, HALF, func(candidate: Vector3) -> bool:
		tested.append(candidate)
		return true
	)
	check_equal(tested.size(), 5)
	for i: int in tested.size():
		check_true((tested[i] as Vector3).is_equal_approx(expected[i]["position"] as Vector3), "world candidate %d" % i)


func test_custom_margin_only_moves_ground_candidates() -> void:
	var candidates := VehicleExit.candidates(_identity(), HALF, 1.0)
	var locals := _expected_locals(1.0)
	for i: int in 4:
		check_true((candidates[i]["position"] as Vector3).is_equal_approx(locals[i]), "ground candidate %d" % i)
	check_true((candidates[4]["position"] as Vector3).is_equal_approx(Vector3(0.0, 2.35, 0.0)), "roof ignores margin")
	var picked := VehicleExit.pick(_identity(), HALF, func(candidate: Vector3) -> bool:
		return candidate.x < 0.0
	, 1.0)
	check_equal(picked["side"], &"right", "custom margin is forwarded to the candidates")
	check_true((picked["position"] as Vector3).is_equal_approx(Vector3(2.05, 0.15, -0.2)))


func test_default_margin_and_zero_extents() -> void:
	var candidates := VehicleExit.candidates(_identity(), Vector3.ZERO)
	check_true((candidates[0]["position"] as Vector3).is_equal_approx(Vector3(-0.75, 0.15, -0.2)))
	check_true((candidates[1]["position"] as Vector3).is_equal_approx(Vector3(0.75, 0.15, -0.2)))
	check_true((candidates[2]["position"] as Vector3).is_equal_approx(Vector3(0.0, 0.15, 0.75)))
	check_true((candidates[3]["position"] as Vector3).is_equal_approx(Vector3(0.0, 0.15, -0.75)))
	check_true((candidates[4]["position"] as Vector3).is_equal_approx(Vector3(0.0, 2.35, 0.0)))
