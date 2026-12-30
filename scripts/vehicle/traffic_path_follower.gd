class_name TrafficPathFollower
extends RefCounted
## Pure waypoint follower for one traffic vehicle (GDD section 8.4).
##
## No scene-tree dependencies: the owning [VehicleController] feeds it the
## vehicle pose, speed and sensed obstacle distance, and it returns a driving
## command. Keeping the decision logic here makes lane following, corner
## slowdown, obstacle stopping and resuming unit testable headlessly.
##
## Command dictionary keys:
## - "throttle": 0..1 forward drive request
## - "steer": -1..1, positive = steer right (same convention as player input)
## - "brake": true = apply the service brake

## A waypoint counts as reached inside this horizontal radius (metres).
const ARRIVAL_RADIUS := 3.5
## Distance from the active waypoint where corner slowdown begins.
const SLOWDOWN_DISTANCE := 15.0
## Obstacles closer than this stop the vehicle (metres from the front bumper).
const STOP_DISTANCE := 5.0
## Once stopped, the vehicle only resumes when the obstacle is farther than this.
const RESUME_DISTANCE := 7.0
## Comfortable braking deceleration (m/s^2) used to widen the stop window with
## speed: the vehicle starts braking a stopping-distance early so it comes to
## rest at STOP_DISTANCE instead of standing on the brakes.
const COMFORT_DECELERATION := 6.0
## Heading error (radians) that requests full steering.
const MAX_STEER_ERROR := 0.65
## Slowest fraction of cruise speed allowed in sharp corners.
const MIN_CORNER_SPEED_RATIO := 0.35
## Turn angle (radians) below which a corner needs no slowdown.
const TURN_SLOWDOWN_START := 0.2
## Fraction of cruise speed removed for a 180-degree corner.
const CORNER_SPEED_DROP := 0.75
## Heading error (radians) tolerated before turn speed limiting starts.
const TURN_ERROR_FREE := 0.25
## Speed (m/s) above desired speed that triggers braking.
const BRAKE_MARGIN := 0.4
## Speed error (m/s) that maps to full throttle.
const THROTTLE_SPAN := 2.0
## Feed-forward throttle fraction at exactly the desired speed.
const THROTTLE_TRIM := 0.3

var waypoints: PackedVector3Array = PackedVector3Array()
var loop: bool = true
var cruise_speed: float = 8.0
## Index of the waypoint currently being driven toward.
var index: int = 0
## True while stopped or braking for a sensed obstacle.
var stopped_for_obstacle: bool = false
## True once the end of a non-looping path has been reached.
var finished: bool = false


## Sets the path and places [member index] on the nearest waypoint to
## [param start_position] (advancing one step if already inside it).
func configure(path: PackedVector3Array, path_loop: bool, path_speed: float, start_position: Vector3) -> void:
	waypoints = path
	loop = path_loop
	cruise_speed = maxf(path_speed, 1.0)
	stopped_for_obstacle = false
	finished = false
	index = 0
	if waypoints.is_empty():
		return
	var nearest_index := 0
	var nearest_distance := INF
	for i: int in waypoints.size():
		var distance := _flat_distance(start_position, waypoints[i])
		if distance < nearest_distance:
			nearest_distance = distance
			nearest_index = i
	index = nearest_index
	if nearest_distance <= ARRIVAL_RADIUS and waypoints.size() > 1:
		index = _next_index(index)


## Computes the driving command for this tick.
## [param forward] is the vehicle's forward direction, [param speed] its signed
## forward speed (m/s) and [param obstacle_distance] the sensed distance to an
## obstacle ahead, or a negative value when the path ahead is clear.
func update(position: Vector3, forward: Vector3, speed: float, obstacle_distance: float, _delta: float = 0.0) -> Dictionary:
	if waypoints.is_empty():
		return {"throttle": 0.0, "steer": 0.0, "brake": false}
	if finished:
		return {"throttle": 0.0, "steer": 0.0, "brake": true}

	var target: Vector3 = waypoints[index]
	var to_target := _flat(target - position)
	if to_target.length() <= ARRIVAL_RADIUS:
		var advanced := _advance()
		if not advanced:
			finished = true
			return {"throttle": 0.0, "steer": 0.0, "brake": true}
		target = waypoints[index]
		to_target = _flat(target - position)

	var distance := to_target.length()
	var forward_flat := _flat(forward)
	if forward_flat.length_squared() < 0.000001:
		forward_flat = Vector3.FORWARD
	forward_flat = forward_flat.normalized()
	var direction := to_target.normalized() if distance > 0.001 else forward_flat
	# Positive heading error means the target is to the left of forward.
	var heading_error := forward_flat.signed_angle_to(direction, Vector3.UP)
	var steer := clampf(-heading_error / MAX_STEER_ERROR, -1.0, 1.0)

	_update_obstacle_stop(obstacle_distance, speed)
	if stopped_for_obstacle:
		return {"throttle": 0.0, "steer": steer, "brake": true}

	var desired_speed := _desired_speed(distance, heading_error)
	var throttle := 0.0
	var brake := false
	if speed > desired_speed + BRAKE_MARGIN:
		brake = true
	else:
		throttle = clampf((desired_speed - speed) / THROTTLE_SPAN + THROTTLE_TRIM, 0.0, 1.0)
	return {"throttle": throttle, "steer": steer, "brake": brake}


## World-space position of the waypoint currently targeted.
func get_target_waypoint() -> Vector3:
	if waypoints.is_empty():
		return Vector3.ZERO
	return waypoints[index]


## Horizontal distance from [param position] to the active waypoint.
func get_distance_to_target(position: Vector3) -> float:
	if waypoints.is_empty():
		return 0.0
	return _flat_distance(position, waypoints[index])


func is_finished() -> bool:
	return finished


func _advance() -> bool:
	if index < waypoints.size() - 1:
		index += 1
		return true
	if loop and waypoints.size() > 1:
		index = 0
		return true
	return false


func _next_index(from_index: int) -> int:
	if from_index < waypoints.size() - 1:
		return from_index + 1
	if loop and waypoints.size() > 1:
		return 0
	return from_index


func _update_obstacle_stop(obstacle_distance: float, speed: float) -> void:
	if obstacle_distance < 0.0:
		stopped_for_obstacle = false
		return
	# At speed the stop window grows by the distance needed to brake
	# comfortably; the hysteresis offset above STOP_DISTANCE is kept on top.
	var forward_speed := maxf(speed, 0.0)
	var stop_distance := STOP_DISTANCE + forward_speed * forward_speed / (2.0 * COMFORT_DECELERATION)
	var resume_distance := stop_distance + (RESUME_DISTANCE - STOP_DISTANCE)
	if obstacle_distance < stop_distance:
		stopped_for_obstacle = true
	elif stopped_for_obstacle and obstacle_distance < resume_distance:
		stopped_for_obstacle = true
	else:
		stopped_for_obstacle = false


func _desired_speed(distance: float, heading_error: float) -> float:
	# Slow for the corner at the active waypoint, easing back to cruise speed
	# as the vehicle gets farther from it.
	var turn_angle := _turn_angle_at(index)
	var corner_speed := cruise_speed
	if absf(turn_angle) > TURN_SLOWDOWN_START:
		var drop := absf(turn_angle) / PI * CORNER_SPEED_DROP
		corner_speed = cruise_speed * clampf(1.0 - drop, MIN_CORNER_SPEED_RATIO, 1.0)
	var closeness := clampf((distance - ARRIVAL_RADIUS) / maxf(SLOWDOWN_DISTANCE - ARRIVAL_RADIUS, 0.01), 0.0, 1.0)
	var corner_limited := lerpf(corner_speed, cruise_speed, closeness)
	# Large heading errors (for example right after a disturbance) also ask the
	# vehicle to slow down so it can turn back onto the path.
	var error_factor := clampf(1.0 - maxf(absf(heading_error) - TURN_ERROR_FREE, 0.0) * 0.5, MIN_CORNER_SPEED_RATIO, 1.0)
	return minf(corner_limited, cruise_speed * error_factor)


## Signed turn (radians, + = left) at waypoint [param waypoint_index] from the
## incoming segment to the outgoing segment. Zero for straight or open ends.
func _turn_angle_at(waypoint_index: int) -> float:
	if waypoints.size() < 2:
		return 0.0
	var has_previous := waypoint_index > 0 or (loop and waypoint_index == 0)
	var has_next := waypoint_index < waypoints.size() - 1 or (loop and waypoint_index == waypoints.size() - 1)
	if not has_previous or not has_next:
		return 0.0
	var previous_index := waypoint_index - 1 if waypoint_index > 0 else waypoints.size() - 1
	var next_index := waypoint_index + 1 if waypoint_index < waypoints.size() - 1 else 0
	var incoming := _flat(waypoints[waypoint_index] - waypoints[previous_index]).normalized()
	var outgoing := _flat(waypoints[next_index] - waypoints[waypoint_index]).normalized()
	return incoming.signed_angle_to(outgoing, Vector3.UP)


static func _flat(value: Vector3) -> Vector3:
	return Vector3(value.x, 0.0, value.z)


static func _flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()
