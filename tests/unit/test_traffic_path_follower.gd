extends "res://tests/test_suite.gd"
## Unit tests for TrafficPathFollower (pure waypoint driving logic).

const FORWARD := Vector3(0, 0, -1)


func _square_path() -> PackedVector3Array:
	return PackedVector3Array([
		Vector3(0, 0, 0), Vector3(20, 0, 0), Vector3(20, 0, 20), Vector3(0, 0, 20),
	])


func _straight_path() -> PackedVector3Array:
	return PackedVector3Array([Vector3(0, 0, -60), Vector3(0, 0, -120)])


func test_empty_path_produces_no_motion() -> void:
	var follower := TrafficPathFollower.new()
	follower.configure(PackedVector3Array(), true, 8.0, Vector3.ZERO)
	var command := follower.update(Vector3.ZERO, FORWARD, 0.0, -1.0)
	check_approx(float(command["throttle"]), 0.0)
	check_approx(float(command["steer"]), 0.0)
	check_false(bool(command["brake"]))
	check_equal(follower.get_target_waypoint(), Vector3.ZERO)
	check_approx(follower.get_distance_to_target(Vector3(5, 0, 0)), 0.0)
	check_false(follower.is_finished())


func test_configure_selects_nearest_waypoint() -> void:
	var follower := TrafficPathFollower.new()
	follower.configure(_square_path(), true, 8.0, Vector3(4, 0, -12))
	check_equal(follower.index, 0, "12.6 m from waypoint 0 is outside the arrival radius")
	follower.configure(_square_path(), true, 8.0, Vector3(20, 0, 2))
	check_equal(follower.index, 2, "nearest to (20,0,0) inside radius advances one step")


func test_configure_advances_when_starting_inside_waypoint() -> void:
	var follower := TrafficPathFollower.new()
	follower.configure(_square_path(), true, 8.0, Vector3(0, 0, 0))
	check_equal(follower.index, 1, "starting on waypoint 0 targets waypoint 1")
	follower.configure(_square_path(), true, 8.0, Vector3(19, 0, 19))
	check_equal(follower.index, 3, "waypoint 2 is nearest and is skipped on arrival")
	follower.configure(_square_path(), true, 8.0, Vector3(0, 0, 20))
	check_equal(follower.index, 0, "loop wraps from the last waypoint to the first")


func test_configure_non_loop_stays_on_last_waypoint() -> void:
	var follower := TrafficPathFollower.new()
	var path := PackedVector3Array([Vector3(0, 0, 0), Vector3(20, 0, 0)])
	follower.configure(path, false, 8.0, Vector3(20, 0, 0))
	check_equal(follower.index, 1, "no wrap when loop is false")


func test_configure_clamps_cruise_speed_and_resets_flags() -> void:
	var follower := TrafficPathFollower.new()
	follower.configure(_straight_path(), false, 0.0, Vector3.ZERO)
	check_approx(follower.cruise_speed, 1.0)
	follower.stopped_for_obstacle = true
	follower.finished = true
	follower.configure(_straight_path(), false, 8.0, Vector3.ZERO)
	check_false(follower.stopped_for_obstacle)
	check_false(follower.finished)
	check_approx(follower.cruise_speed, 8.0)


func test_steers_left_toward_a_target_on_the_left() -> void:
	var follower := TrafficPathFollower.new()
	follower.configure(PackedVector3Array([Vector3(-10, 0, -10), Vector3(-60, 0, -10)]), false, 8.0, Vector3.ZERO)
	var command := follower.update(Vector3.ZERO, FORWARD, 4.0, -1.0)
	check_true(float(command["steer"]) < 0.0, "negative steer command turns left")
	check_approx(float(command["steer"]), -1.0, 0.001, "large left error saturates the steer")


func test_steers_right_toward_a_target_on_the_right() -> void:
	var follower := TrafficPathFollower.new()
	follower.configure(PackedVector3Array([Vector3(10, 0, -10), Vector3(60, 0, -10)]), false, 8.0, Vector3.ZERO)
	var command := follower.update(Vector3.ZERO, FORWARD, 4.0, -1.0)
	check_true(float(command["steer"]) > 0.0, "positive steer command turns right")
	check_approx(float(command["steer"]), 1.0, 0.001)
	check_false(bool(command["brake"]))


func test_steer_is_zero_when_target_is_straight_ahead() -> void:
	var follower := TrafficPathFollower.new()
	follower.configure(_straight_path(), false, 8.0, Vector3.ZERO)
	var command := follower.update(Vector3.ZERO, FORWARD, 4.0, -1.0)
	check_approx(float(command["steer"]), 0.0, 0.0001)


func test_steer_scales_with_heading_error() -> void:
	var target := Vector3(5, 0, -40)
	var follower := TrafficPathFollower.new()
	follower.configure(PackedVector3Array([target, Vector3(10, 0, -100)]), false, 8.0, Vector3.ZERO)
	var expected_error := FORWARD.signed_angle_to(target.normalized(), Vector3.UP)
	var expected_steer := clampf(-expected_error / TrafficPathFollower.MAX_STEER_ERROR, -1.0, 1.0)
	var command := follower.update(Vector3.ZERO, FORWARD, 4.0, -1.0)
	check_true(absf(expected_steer) > 0.05 and absf(expected_steer) < 0.95, "test angle is not saturated")
	check_approx(float(command["steer"]), expected_steer, 0.0001)


func test_throttle_maps_speed_error_on_a_straight() -> void:
	var follower := TrafficPathFollower.new()
	follower.configure(_straight_path(), false, 8.0, Vector3.ZERO)
	var at_rest := follower.update(Vector3.ZERO, FORWARD, 0.0, -1.0)
	check_approx(float(at_rest["throttle"]), 1.0, 0.0001)
	check_false(bool(at_rest["brake"]))

	var matching := follower.update(Vector3.ZERO, FORWARD, 8.0, -1.0)
	check_approx(float(matching["throttle"]), TrafficPathFollower.THROTTLE_TRIM, 0.0001)
	check_false(bool(matching["brake"]))

	var slow := follower.update(Vector3.ZERO, FORWARD, 7.0, -1.0)
	check_approx(float(slow["throttle"]), 0.8, 0.0001, "(8-7)/2 + 0.3")

	var slightly_below_cutoff := follower.update(Vector3.ZERO, FORWARD, 8.4, -1.0)
	check_false(bool(slightly_below_cutoff["brake"]), "within BRAKE_MARGIN still feeds throttle")

	var over_speed := follower.update(Vector3.ZERO, FORWARD, 8.5, -1.0)
	check_true(bool(over_speed["brake"]), "above desired + margin brakes")
	check_approx(float(over_speed["throttle"]), 0.0)

	var reversing := follower.update(Vector3.ZERO, FORWARD, -2.0, -1.0)
	check_approx(float(reversing["throttle"]), 1.0, 0.0001, "throttle clamps at 1")


func test_corner_slowdown_brakes_near_a_turn() -> void:
	var follower := TrafficPathFollower.new()
	follower.configure(_square_path(), true, 8.0, Vector3(0, 0, 0))
	check_equal(follower.index, 1)
	check_approx(follower.get_target_waypoint().x, 20.0)
	check_approx(follower.get_distance_to_target(Vector3(12, 0, 0)), 8.0)

	# 8 m from a 90-degree corner: corner speed is 0.625 * cruise, blended
	# toward cruise by (distance - 3.5) / (15 - 3.5) = 0.391.
	var expected_desired := lerpf(8.0 * 0.625, 8.0, (8.0 - 3.5) / (15.0 - 3.5))
	var near_corner := follower.update(Vector3(12, 0, 0), Vector3(1, 0, 0), 8.0, -1.0)
	check_true(bool(near_corner["brake"]), "above slowed corner speed")
	check_approx(float(near_corner["throttle"]), 0.0)

	var at_corner_speed := follower.update(Vector3(12, 0, 0), Vector3(1, 0, 0), expected_desired, -1.0)
	check_false(bool(at_corner_speed["brake"]))
	check_approx(float(at_corner_speed["throttle"]), TrafficPathFollower.THROTTLE_TRIM, 0.0001)

	var below_corner_speed := follower.update(Vector3(12, 0, 0), Vector3(1, 0, 0), expected_desired - 0.5, -1.0)
	check_approx(float(below_corner_speed["throttle"]), 0.3 + 0.5 / TrafficPathFollower.THROTTLE_SPAN, 0.0001)
	check_false(bool(below_corner_speed["brake"]))

	# Far from the corner (18 m out) the corner limit fades back to cruise.
	var far_from_corner := follower.update(Vector3(2, 0, 0), Vector3(1, 0, 0), 8.0, -1.0)
	check_false(bool(far_from_corner["brake"]), "no slowdown outside SLOWDOWN_DISTANCE")
	check_approx(float(far_from_corner["throttle"]), TrafficPathFollower.THROTTLE_TRIM, 0.0001)


func test_straight_waypoints_do_not_slow_down() -> void:
	var follower := TrafficPathFollower.new()
	follower.configure(PackedVector3Array([Vector3(0, 0, 0), Vector3(0, 0, -20), Vector3(0, 0, -40)]), true, 8.0, Vector3(0, 0, 0))
	check_equal(follower.index, 1)
	var command := follower.update(Vector3(0, 0, -8), FORWARD, 8.0, -1.0)
	check_false(bool(command["brake"]), "collinear loop waypoint has a zero turn angle")
	check_approx(float(command["throttle"]), TrafficPathFollower.THROTTLE_TRIM, 0.0001)


func test_full_reversal_corner_slows_to_minimum() -> void:
	# A loop whose waypoint 0 is a 180-degree reversal: incoming +Z, outgoing -Z.
	var follower := TrafficPathFollower.new()
	follower.configure(PackedVector3Array([Vector3(0, 0, 0), Vector3(0, 0, -20), Vector3(0, 0, -40)]), true, 8.0, Vector3(0, 0, -40))
	check_equal(follower.index, 0, "start on the last waypoint wraps to the first")
	# Drive 36 m up the return leg so the vehicle is 4 m from waypoint 0 facing +Z.
	var position := Vector3(0, 0, -4)
	var distance := 4.0
	var closeness := (distance - 3.5) / (15.0 - 3.5)
	# A 180-degree corner would drop to 0.25 * cruise, but the corner speed is
	# floored at MIN_CORNER_SPEED_RATIO (0.35 * cruise).
	var corner_speed := 8.0 * maxf(1.0 - 0.75, TrafficPathFollower.MIN_CORNER_SPEED_RATIO)
	check_approx(corner_speed, 8.0 * TrafficPathFollower.MIN_CORNER_SPEED_RATIO, 0.0001)
	var expected_desired := lerpf(corner_speed, 8.0, closeness)
	check_approx(follower.get_distance_to_target(position), distance)
	var braking := follower.update(position, Vector3(0, 0, 1), 8.0, -1.0)
	check_true(bool(braking["brake"]))
	var matching := follower.update(position, Vector3(0, 0, 1), expected_desired, -1.0)
	check_false(bool(matching["brake"]))
	check_approx(float(matching["throttle"]), TrafficPathFollower.THROTTLE_TRIM, 0.0001)


func test_large_heading_error_reduces_desired_speed() -> void:
	var follower := TrafficPathFollower.new()
	follower.configure(_straight_path(), false, 8.0, Vector3.ZERO)
	# Facing backwards: error = PI, error factor clamps to MIN_CORNER_SPEED_RATIO.
	var expected := 8.0 * TrafficPathFollower.MIN_CORNER_SPEED_RATIO
	var braking := follower.update(Vector3.ZERO, Vector3(0, 0, 1), 5.0, -1.0)
	check_true(bool(braking["brake"]), "5 m/s is above the turned-around desired speed")
	check_approx(absf(float(braking["steer"])), 1.0, 0.001, "reversing heading requests full lock toward the target")
	var slow := follower.update(Vector3.ZERO, Vector3(0, 0, 1), 1.0, -1.0)
	check_false(bool(slow["brake"]))
	check_approx(float(slow["throttle"]), 1.0, 0.0001)
	var trim := follower.update(Vector3.ZERO, Vector3(0, 0, 1), expected, -1.0)
	check_false(bool(trim["brake"]))
	check_approx(float(trim["throttle"]), TrafficPathFollower.THROTTLE_TRIM, 0.0001)

	# Moderate error just above TURN_ERROR_FREE: factor = 1 - (error - 0.25) * 0.5.
	var error_angle := 0.75
	var target := Basis(Vector3.UP, error_angle) * Vector3(0, 0, -60)
	var angled := TrafficPathFollower.new()
	angled.configure(PackedVector3Array([target, Basis(Vector3.UP, error_angle) * Vector3(0, 0, -120)]), false, 8.0, Vector3.ZERO)
	var angled_desired := 8.0 * (1.0 - (error_angle - TrafficPathFollower.TURN_ERROR_FREE) * 0.5)
	var angled_braking := angled.update(Vector3.ZERO, FORWARD, angled_desired + 0.5, -1.0)
	check_true(bool(angled_braking["brake"]), "power error above desired slows down")
	check_true(float(angled_braking["throttle"]) == 0.0)
	var angled_trim := angled.update(Vector3.ZERO, FORWARD, angled_desired, -1.0)
	check_false(bool(angled_trim["brake"]))
	check_approx(float(angled_trim["throttle"]), TrafficPathFollower.THROTTLE_TRIM, 0.0001)
	check_true(angled_desired < 8.0 and angled_desired > 8.0 * TrafficPathFollower.MIN_CORNER_SPEED_RATIO)


func test_obstacle_stop_and_resume_hysteresis() -> void:
	var follower := TrafficPathFollower.new()
	follower.configure(_straight_path(), false, 8.0, Vector3.ZERO)
	# At speed the stop window grows by the comfortable braking distance
	# (5 m/s -> 5 + 25 / 12 = 7.083 m).
	var moving_stop_edge := TrafficPathFollower.STOP_DISTANCE \
		+ 5.0 * 5.0 / (2.0 * TrafficPathFollower.COMFORT_DECELERATION)
	var clear := follower.update(Vector3.ZERO, FORWARD, 5.0, 8.0)
	check_false(follower.stopped_for_obstacle, "8 m is clear at 5 m/s")
	check_false(bool(clear["brake"]))
	check_true(float(clear["throttle"]) > 0.0)

	var moving_stopped := follower.update(Vector3.ZERO, FORWARD, 5.0, moving_stop_edge - 0.01)
	check_true(follower.stopped_for_obstacle, "a moving vehicle brakes a stopping-distance early")
	check_true(bool(moving_stopped["brake"]))
	check_approx(float(moving_stopped["throttle"]), 0.0)

	var moving_hold := follower.update(Vector3.ZERO, FORWARD, 2.0, 6.5)
	check_true(follower.stopped_for_obstacle, "hysteresis tracks the shrinking stop window while slowing")
	check_true(bool(moving_hold["brake"]))
	follower.update(Vector3.ZERO, FORWARD, 0.0, -1.0)

	var between := follower.update(Vector3.ZERO, FORWARD, 0.0, 6.0)
	check_false(follower.stopped_for_obstacle, "6 m does not stop a stationary vehicle")
	check_false(bool(between["brake"]))

	var stopped := follower.update(Vector3.ZERO, FORWARD, 5.0, 4.9)
	check_true(follower.stopped_for_obstacle)
	check_true(bool(stopped["brake"]))
	check_approx(float(stopped["throttle"]), 0.0)

	var hold_one := follower.update(Vector3.ZERO, FORWARD, 0.0, 5.5)
	check_true(follower.stopped_for_obstacle, "stays stopped inside the resume hysteresis")
	check_true(bool(hold_one["brake"]))
	check_approx(float(hold_one["throttle"]), 0.0)

	var hold_two := follower.update(Vector3.ZERO, FORWARD, 0.0, 6.9)
	check_true(follower.stopped_for_obstacle)
	check_true(bool(hold_two["brake"]))

	var resumed := follower.update(Vector3.ZERO, FORWARD, 0.0, 7.1)
	check_false(follower.stopped_for_obstacle, "resumes once the obstacle is beyond RESUME_DISTANCE")
	check_false(bool(resumed["brake"]))
	check_true(float(resumed["throttle"]) > 0.0)

	# Boundary values: exactly STOP_DISTANCE is not a stop, exactly RESUME_DISTANCE resumes.
	follower.update(Vector3.ZERO, FORWARD, 0.0, 5.0)
	check_false(follower.stopped_for_obstacle)
	follower.update(Vector3.ZERO, FORWARD, 0.0, 4.0)
	check_true(follower.stopped_for_obstacle)
	follower.update(Vector3.ZERO, FORWARD, 0.0, 7.0)
	check_false(follower.stopped_for_obstacle)

	var cleared := follower.update(Vector3.ZERO, FORWARD, 0.0, 3.0)
	check_true(follower.stopped_for_obstacle)
	cleared = follower.update(Vector3.ZERO, FORWARD, 0.0, -1.0)
	check_false(follower.stopped_for_obstacle, "negative distance means clear road")
	check_false(bool(cleared["brake"]))


func test_stopped_for_obstacle_still_steers_toward_waypoint() -> void:
	var follower := TrafficPathFollower.new()
	follower.configure(PackedVector3Array([Vector3(10, 0, -10), Vector3(60, 0, -10)]), false, 8.0, Vector3.ZERO)
	var command := follower.update(Vector3.ZERO, FORWARD, 3.0, 2.0)
	check_true(follower.stopped_for_obstacle)
	check_true(bool(command["brake"]))
	check_approx(float(command["throttle"]), 0.0)
	check_true(float(command["steer"]) > 0.0, "steering stays active while stopped")


func test_loop_advances_and_wraps_without_finishing() -> void:
	var follower := TrafficPathFollower.new()
	follower.configure(PackedVector3Array([Vector3(0, 0, 0), Vector3(10, 0, 0), Vector3(10, 0, 10)]), true, 8.0, Vector3(0, 0, 0))
	check_equal(follower.index, 1)
	var at_b := follower.update(Vector3(10, 0, 0), Vector3(1, 0, 0), 4.0, -1.0)
	check_equal(follower.index, 2, "arriving at waypoint 1 advances to 2")
	check_approx(float(at_b["steer"]), 1.0, 0.001, "command is computed for the new target (+Z is right of +X)")
	check_approx(follower.get_target_waypoint().z, 10.0)
	check_approx(follower.get_distance_to_target(Vector3(10, 0, 0)), 10.0)

	follower.update(Vector3(10, 0, 10), Vector3(0, 0, 1), 4.0, -1.0)
	check_equal(follower.index, 0, "last waypoint wraps to the first on a loop")
	check_false(follower.is_finished())
	check_approx(follower.get_target_waypoint().x, 0.0)
	follower.update(Vector3(0, 0, 0), Vector3(-1, 0, 0), 4.0, -1.0)
	check_equal(follower.index, 1)
	check_false(follower.is_finished())


func test_non_loop_finishes_at_last_waypoint() -> void:
	var follower := TrafficPathFollower.new()
	follower.configure(PackedVector3Array([Vector3(0, 0, 0), Vector3(20, 0, 0)]), false, 8.0, Vector3(0, 0, 0))
	check_equal(follower.index, 1)
	var mid := follower.update(Vector3(6, 0, 0), Vector3(1, 0, 0), 4.0, -1.0)
	check_false(follower.is_finished())
	check_true(float(mid["throttle"]) > 0.0)

	var end := follower.update(Vector3(18, 0, 0), Vector3(1, 0, 0), 4.0, -1.0)
	check_true(follower.is_finished())
	check_true(bool(end["brake"]))
	check_approx(float(end["throttle"]), 0.0)
	check_approx(float(end["steer"]), 0.0)

	var again := follower.update(Vector3(18, 0, 0), Vector3(1, 0, 0), 0.0, -1.0)
	check_true(bool(again["brake"]), "finished vehicles stay parked")
	check_approx(float(again["throttle"]), 0.0)
	check_true(follower.is_finished())


func test_single_waypoint_paths_finish() -> void:
	var non_loop := TrafficPathFollower.new()
	non_loop.configure(PackedVector3Array([Vector3(5, 0, 5)]), false, 8.0, Vector3(5, 0, 5))
	check_equal(non_loop.index, 0, "single waypoint cannot advance on configure")
	non_loop.update(Vector3(5, 0, 5), FORWARD, 0.0, -1.0)
	check_true(non_loop.is_finished())

	var loop := TrafficPathFollower.new()
	loop.configure(PackedVector3Array([Vector3(5, 0, 5)]), true, 8.0, Vector3(5, 0, 5))
	loop.update(Vector3(5, 0, 5), FORWARD, 0.0, -1.0)
	check_true(loop.is_finished(), "a one-point loop has nowhere left to go")
