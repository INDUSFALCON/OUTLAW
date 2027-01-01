class_name VehicleController
extends VehicleBody3D
## Arcade vehicle controller built on Godot's native [VehicleBody3D] and
## [VehicleWheel3D] nodes (GDD section 5).
##
## Owns three behaviours for one vehicle: driving (player input, traffic
## autopilot or parked brake), collision damage via [VehicleDamage], and the
## driver lifecycle (enter/exit/reset) used by [PlayerController]. All tuning
## comes from [VehicleData]; all wheel forces are pushed to the wheels
## directly so per-wheel brakes and rear grip can differ.
##
## Engine conventions (verified on Godot 4.8): a positive wheel engine_force
## pushes toward +Z (reverse) and positive steering turns left, so this script
## converts from "throttle forward-positive / steer right-positive" input in
## one place. Braking uses zero engine force on that wheel, because a wheel
## ignores its brake while it has engine force.

signal driver_entered(driver: Node3D)
signal driver_exited(driver: Node3D)
signal impact_received(impact_speed: float, body_damage: float, engine_damage: float)
signal engine_failed
signal vehicle_wrecked
signal reset_performed

## Physics layer 5 ("vehicle") and layers world(1) + vehicle(16). Players still
## collide with cars because the player mask includes the vehicle layer; remote
## co-op proxies (mask 0, layer 2) deliberately stay out of the vehicle mask so
## an interpolating proxy can never shove or wreck a host-authoritative car.
const COLLISION_LAYER_VEHICLE := 16
const COLLISION_MASK_VEHICLE := 17
## Minimum seconds between two damage-applying impacts.
const IMPACT_COOLDOWN := 0.25
## How often a grounded, upright pose is recorded as the reset target.
const SAFE_POSE_INTERVAL := 0.2

@export var data: VehicleData
## Parked vehicles can be entered by a player; traffic vehicles cannot.
@export var enterable: bool = true
## When true (and no driver) the vehicle follows [member route_waypoints].
@export var autopilot_enabled: bool = false
## Traffic cruise speed in m/s.
@export var cruise_speed: float = 8.0
@export var route_loop: bool = true
## World-space traffic waypoints, visited in order.
@export var route_waypoints: PackedVector3Array = PackedVector3Array()
## Where the hidden driver sits, in vehicle-local space.
@export var driver_seat_offset: Vector3 = Vector3(-0.38, 0.74, -0.25)
## Approximate half extents of the body used for exit-point placement.
@export var exit_half_extents: Vector3 = Vector3(1.05, 0.9, 2.35)
## Height of the autopilot obstacle ray above the vehicle root.
@export var obstacle_ray_height: float = 0.8
@export var obstacle_ray_reach_base: float = 3.0
@export var obstacle_ray_reach_per_speed: float = 1.1
@export var obstacle_ray_reach_max: float = 12.0
## Layers the autopilot reacts to: world(1) + player(2) + vehicle(16).
@export var obstacle_collision_mask: int = 19

var damage: VehicleDamage
var _driver: Node3D = null
var _steer_value: float = 0.0
var _throttle_command: float = 0.0
var _steer_command: float = 0.0
var _handbrake_active: bool = false
var _is_braking: bool = false
var _wheels: Array[VehicleWheel3D] = []
var _steering_wheels: Array[VehicleWheel3D] = []
var _traction_wheels: Array[VehicleWheel3D] = []
var _follower := TrafficPathFollower.new()
var _chase_camera: VehicleCamera = null
var _pending_impacts: Array[Dictionary] = []
var _impact_cooldown: float = 0.0
var _last_impact_speed: float = 0.0
var _safe_origin: Vector3 = Vector3.ZERO
var _safe_yaw: float = 0.0
var _has_safe_transform: bool = false
var _safe_timer: float = 0.0
## Teleport requested by [method reset_upright]; applied inside
## [method _integrate_forces] because moving a RigidBody3D transform during
## input handling is reverted by the physics server.
var _pending_teleport: bool = false
var _teleport_transform: Transform3D = Transform3D.IDENTITY

# --- Multiplayer (Milestone 05) -------------------------------------------------
## Snap distance (m): larger corrections teleport instead of interpolating.
const REPLICA_SNAP_DISTANCE := 4.0
const REPLICA_LERP_RATE := 18.0
## Co-op client: frozen kinematic copy driven by host snapshots.
var _network_replica: bool = false
var _network_index: int = -1
var _has_replica_snapshot: bool = false
var _replica_target_transform: Transform3D = Transform3D.IDENTITY
var _replica_linear_velocity: Vector3 = Vector3.ZERO
var _replica_angular_velocity: Vector3 = Vector3.ZERO
## Host: latest 30 Hz driving input from a remote proxy driver.
var _remote_throttle: float = 0.0
var _remote_steer: float = 0.0
var _remote_handbrake: bool = false
var _remote_input_age: float = 0.0
var _has_remote_input: bool = false


func _ready() -> void:
	add_to_group("vehicles")
	collision_layer = COLLISION_LAYER_VEHICLE
	collision_mask = COLLISION_MASK_VEHICLE
	contact_monitor = true
	max_contacts_reported = 8
	continuous_cd = true
	can_sleep = false

	if data == null:
		push_warning("Vehicle '%s' has no VehicleData; using defaults." % name)
		data = VehicleData.new()

	_collect_wheels()
	_apply_data()

	damage = VehicleDamage.new(data)
	damage.damaged.connect(_on_damaged)
	damage.engine_disabled.connect(_on_engine_disabled)
	damage.wrecked.connect(_on_wrecked)

	_safe_origin = global_position
	_safe_yaw = _vehicle_yaw()
	_has_safe_transform = false

	if autopilot_enabled and not route_waypoints.is_empty():
		_follower.configure(route_waypoints, route_loop, cruise_speed, global_position)

	_chase_camera = get_node_or_null("ChaseCamera") as VehicleCamera
	if _chase_camera != null:
		_chase_camera.set_active(false)


# --- Driver lifecycle ---------------------------------------------------------

## True when a player may enter: the vehicle is enterable, not wrecked and empty.
func can_enter() -> bool:
	return enterable and damage != null and not damage.is_wrecked() and _driver == null


## Seats [param driver]. Returns false when the vehicle is not enterable.
func enter(driver: Node3D) -> bool:
	if driver == null or not can_enter():
		return false
	_driver = driver
	_steer_value = 0.0
	sleeping = false
	if _chase_camera != null:
		_chase_camera.set_active(true)
	driver_entered.emit(driver)
	return true


## Removes and returns the current driver, or null when unoccupied. The next
## physics tick applies the parking brake (or resumes autopilot if enabled).
func exit_driver() -> Node3D:
	if _driver == null:
		return null
	var driver := _driver
	_driver = null
	_steer_value = 0.0
	_throttle_command = 0.0
	_steer_command = 0.0
	_handbrake_active = false
	_is_braking = false
	clear_remote_drive_input()
	if _chase_camera != null:
		_chase_camera.set_active(false)
	if autopilot_enabled and not route_waypoints.is_empty():
		_follower.configure(route_waypoints, route_loop, cruise_speed, global_position)
	driver_exited.emit(driver)
	return driver


## Network-side seat change: seats [param driver] (or clears with null) without
## touching the local chase camera. Used on the host for remote proxy drivers
## and on clients for other peers' drivers; the host broadcasts the change so
## every peer reaches the same driver state.
func set_network_replica_driver(driver: Node3D) -> void:
	if driver == _driver:
		return
	var previous := _driver
	_driver = driver
	_steer_value = 0.0
	if driver == null:
		clear_remote_drive_input()
		_throttle_command = 0.0
		_steer_command = 0.0
		_handbrake_active = false
		_is_braking = false
		if autopilot_enabled and not route_waypoints.is_empty():
			_follower.configure(route_waypoints, route_loop, cruise_speed, global_position)
		if previous != null:
			driver_exited.emit(previous)
	else:
		sleeping = false
		clear_remote_drive_input()
		driver_entered.emit(driver)


## Host: latest driving input from a remote proxy driver (clamped, expires
## after [constant NetRules.DRIVE_INPUT_TTL] without a fresh packet).
func set_remote_drive_input(throttle: float, steer: float, handbrake: bool) -> void:
	if not is_finite(throttle) or not is_finite(steer):
		return
	_remote_throttle = clampf(throttle, -1.0, 1.0)
	_remote_steer = clampf(steer, -1.0, 1.0)
	_remote_handbrake = handbrake
	_remote_input_age = 0.0
	_has_remote_input = true


func clear_remote_drive_input() -> void:
	_has_remote_input = false
	_remote_throttle = 0.0
	_remote_steer = 0.0
	_remote_handbrake = false
	_remote_input_age = 0.0


# --- Network replica (co-op client) ----------------------------------------------

## Client: freezes the body into a kinematic copy of the host's vehicle.
func set_network_replica(enabled: bool) -> void:
	if _network_replica == enabled:
		return
	_network_replica = enabled
	if enabled:
		# STATIC freeze: a frozen KINEMATIC VehicleBody3D still receives body
		# state syncs, which produced NaN wheel transforms and stalled the
		# client physics step. A static body never syncs, so the wheel nodes
		# keep their resting pose and ride along with the body transform.
		freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
		freeze = true
		sleeping = false
		_has_replica_snapshot = false
		linear_velocity = Vector3.ZERO
		angular_velocity = Vector3.ZERO
		clear_remote_drive_input()
		for wheel: VehicleWheel3D in _wheels:
			wheel.engine_force = 0.0
			wheel.brake = 0.0
			wheel.steering = 0.0
	else:
		freeze = false
		_has_replica_snapshot = false


func is_network_replica() -> bool:
	return _network_replica


func set_network_index(index: int) -> void:
	_network_index = index


func get_network_index() -> int:
	return _network_index


## Client: applies one 20 Hz host snapshot; [method _physics_process] glides
## the frozen body toward it. Health changes replicate through VehicleDamage.
func apply_network_snapshot(snapshot_transform: Transform3D, lin_vel: Vector3, ang_vel: Vector3, engine_hp: float, body_hp: float) -> void:
	if not _network_replica:
		return
	_replica_target_transform = snapshot_transform
	_replica_linear_velocity = lin_vel
	_replica_angular_velocity = ang_vel
	if not _has_replica_snapshot:
		_has_replica_snapshot = true
		global_transform = snapshot_transform
	if damage != null:
		damage.sync_health(engine_hp, body_hp)


func _process_network_replica(delta: float) -> void:
	if _driver != null and not is_instance_valid(_driver):
		_driver = null
	if not _has_replica_snapshot:
		return
	if global_position.distance_to(_replica_target_transform.origin) > REPLICA_SNAP_DISTANCE:
		global_transform = _replica_target_transform
	else:
		var weight := 1.0 - exp(-REPLICA_LERP_RATE * delta)
		var basis := global_transform.basis.orthonormalized().slerp(_replica_target_transform.basis.orthonormalized(), weight)
		global_transform = Transform3D(basis.orthonormalized(), global_position.lerp(_replica_target_transform.origin, weight))
	# The chase camera and HUD read linear_velocity for speed/recentre.
	linear_velocity = _replica_linear_velocity
	angular_velocity = _replica_angular_velocity


func get_driver() -> Node3D:
	return _driver


func has_driver() -> bool:
	return _driver != null


## World position of the driver seat anchor.
func get_driver_seat_world() -> Vector3:
	return global_transform * driver_seat_offset


## True when a pedestrian at [param player_position] is close enough to the
## body (not the centre point) to be offered the enter prompt.
func is_position_in_interaction_range(player_position: Vector3, reach: float = 2.2) -> bool:
	var local := to_local(player_position)
	var dx := maxf(absf(local.x) - exit_half_extents.x, 0.0)
	var dz := maxf(absf(local.z) - exit_half_extents.z, 0.0)
	return Vector2(dx, dz).length() <= reach


## Autopilot runs when enabled, the vehicle is empty and a route exists.
func is_autopilot_active() -> bool:
	return autopilot_enabled and _driver == null and not route_waypoints.is_empty()


## Teleports an upright copy of the vehicle behind its current position (or
## stops it in place when already upright on its wheels). Only the driver can
## use it, bound to the reset_vehicle action.
func reset_upright() -> void:
	if _driver == null or _network_replica:
		return
	_steer_value = 0.0
	_pending_impacts.clear()
	_impact_cooldown = 0.4
	if _is_upright() and get_wheels_in_contact() >= 2:
		linear_velocity = Vector3.ZERO
		angular_velocity = Vector3.ZERO
		reset_performed.emit()
		return

	var target := Vector3(global_position.x, _safe_origin.y + 0.35, global_position.z)
	var yaw := _safe_yaw
	if _has_safe_transform and _flat_distance(global_position, _safe_origin) <= 15.0:
		target = Vector3(_safe_origin.x, _safe_origin.y + 0.35, _safe_origin.z)
	_teleport_transform = Transform3D(Basis(Vector3.UP, yaw), target)
	_pending_teleport = true
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	sleeping = false
	reset_performed.emit()


func _unhandled_input(event: InputEvent) -> void:
	if _driver == null or not event.is_action_pressed("reset_vehicle"):
		return
	if _driver is PlayerController and (_driver as PlayerController).is_remote_proxy():
		# A remote proxy's driver resets through its own input request.
		return
	if _network_replica:
		if NetworkSession.is_client():
			NetworkSession.vehicles.request_reset(self)
			get_viewport().set_input_as_handled()
		return
	reset_upright()
	get_viewport().set_input_as_handled()


# --- Public telemetry (HUD, debug overlay, tests) -----------------------------

## Signed speed along the vehicle's forward (-Z) axis in m/s.
func get_forward_speed() -> float:
	return linear_velocity.dot(-global_transform.basis.z)


## Magnitude of forward speed in m/s.
func get_speed_mps() -> float:
	return absf(get_forward_speed())


func get_speed_kmh() -> float:
	return get_speed_mps() * 3.6


func get_gear() -> String:
	var forward_speed := get_forward_speed()
	if forward_speed > 0.4:
		return "D"
	if forward_speed < -0.4:
		return "R"
	return "N"


func get_steering_command() -> float:
	return _steer_command


func get_wheel_steer_angle() -> float:
	return _steer_value


func is_handbrake_active() -> bool:
	return _handbrake_active


func is_braking() -> bool:
	return _is_braking


func get_wheel_count() -> int:
	return _wheels.size()


func get_wheels_in_contact() -> int:
	var count := 0
	for wheel: VehicleWheel3D in _wheels:
		if wheel.is_in_contact():
			count += 1
	return count


func get_last_impact_speed() -> float:
	return _last_impact_speed


func get_damage() -> VehicleDamage:
	return damage


func get_engine_health() -> float:
	return damage.engine_health if damage != null else 0.0


func get_body_health() -> float:
	return damage.body_health if damage != null else 0.0


func is_engine_disabled() -> bool:
	return damage != null and damage.is_engine_disabled()


func is_wrecked() -> bool:
	return damage != null and damage.is_wrecked()


func is_immobilized() -> bool:
	return damage != null and damage.is_immobilized()


func get_status_text() -> String:
	return damage.get_status() if damage != null else "DRIVABLE"


func get_display_name() -> String:
	return data.display_name if data != null else name


func get_chase_camera() -> VehicleCamera:
	return _chase_camera


func get_autopilot_target_index() -> int:
	return _follower.index


func get_autopilot_target_waypoint() -> Vector3:
	return _follower.get_target_waypoint()


func is_stopped_for_obstacle() -> bool:
	return _follower.stopped_for_obstacle


## Applies a collision directly to the durability model (no cooldown). Used by
## real contacts and by tests that need a deterministic damage amount.
func apply_collision_damage(impact_speed: float, frontal_ratio: float) -> Dictionary:
	_last_impact_speed = impact_speed
	return damage.apply_impact(impact_speed, frontal_ratio)


# --- Physics -------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if _network_replica:
		_process_network_replica(delta)
		return
	_impact_cooldown = maxf(_impact_cooldown - delta, 0.0)
	_process_pending_impacts()

	if _driver != null and not is_instance_valid(_driver):
		_driver = null
		if _chase_camera != null:
			_chase_camera.set_active(false)

	if _has_remote_input:
		_remote_input_age += delta
		if _remote_input_age > NetRules.DRIVE_INPUT_TTL:
			clear_remote_drive_input()

	if is_autopilot_active():
		_drive_autopilot(delta)
	elif _driver != null:
		_drive_from_input(delta)
	else:
		_drive_parked(delta)

	_update_safe_pose(delta)


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if _pending_teleport:
		_pending_teleport = false
		_pending_impacts.clear()
		state.transform = _teleport_transform
		state.linear_velocity = Vector3.ZERO
		state.angular_velocity = Vector3.ZERO
		return
	var contact_count := state.get_contact_count()
	if contact_count == 0 or damage == null:
		return
	var total_impulse := 0.0
	var frontal_impulse := 0.0
	for i: int in contact_count:
		var impulse: Vector3 = state.get_contact_impulse(i)
		var magnitude := impulse.length()
		if magnitude <= 0.0:
			continue
		var normal: Vector3 = state.get_contact_local_normal(i)
		total_impulse += magnitude
		frontal_impulse += magnitude * absf(normal.z)
	if total_impulse <= 0.0:
		return
	var delta_v := total_impulse / maxf(mass, 1.0)
	if delta_v <= data.impact_threshold:
		return
	_pending_impacts.append({
		"speed": delta_v,
		"frontal": clampf(frontal_impulse / total_impulse, 0.0, 1.0),
	})


func _process_pending_impacts() -> void:
	if _pending_impacts.is_empty():
		return
	if _impact_cooldown > 0.0:
		_pending_impacts.clear()
		return
	var entry: Dictionary = _pending_impacts[0]
	_pending_impacts.clear()
	_impact_cooldown = IMPACT_COOLDOWN
	apply_collision_damage(float(entry["speed"]), float(entry["frontal"]))


func _drive_from_input(delta: float) -> void:
	var driver := _driver as PlayerController
	if driver != null and driver.is_remote_proxy():
		# Host: a remote proxy driver's 30 Hz input packets, zero on timeout.
		if _has_remote_input:
			_drive(_remote_throttle, _remote_steer, _remote_handbrake, delta)
		else:
			_drive(0.0, 0.0, false, delta)
		return
	var throttle := Input.get_axis("move_back", "move_forward")
	var steer := Input.get_axis("move_left", "move_right")
	var handbrake := Input.is_action_pressed("handbrake")
	_drive(throttle, steer, handbrake, delta)


func _drive_autopilot(delta: float) -> void:
	var forward_speed := maxf(get_forward_speed(), 0.0)
	var obstacle_distance := _sense_obstacle(forward_speed)
	var command := _follower.update(
		global_position, -global_transform.basis.z, forward_speed, obstacle_distance, delta
	)
	_drive(
		float(command["throttle"]), float(command["steer"]), false, delta, bool(command["brake"])
	)


func _drive_parked(delta: float) -> void:
	_throttle_command = 0.0
	_steer_command = 0.0
	_handbrake_active = false
	_is_braking = true
	_steer_value = move_toward(_steer_value, 0.0, data.steering_rate * delta)
	_push_wheel_commands(0.0, data.parking_brake, data.parking_brake, 1.0)


## Core driving logic. [param throttle_in] is forward-positive (-1..1),
## [param steer_in] is right-positive (-1..1). [param service_brake] applies
## the foot brake without reversing (used by the autopilot, which never drives
## backwards).
func _drive(throttle_in: float, steer_in: float, handbrake: bool, delta: float, service_brake: bool = false) -> void:
	_throttle_command = clampf(throttle_in, -1.0, 1.0)
	_steer_command = clampf(steer_in, -1.0, 1.0)
	_handbrake_active = handbrake

	var forward_speed := get_forward_speed()

	if damage.is_wrecked():
		_steer_value = move_toward(_steer_value, 0.0, data.steering_rate * delta)
		_is_braking = true
		_push_wheel_commands(0.0, data.parking_brake, data.parking_brake, 1.0)
		return

	# Steering angle limit shrinks with speed so high-speed inputs stay stable.
	var falloff := 1.0 + pow(absf(forward_speed) / maxf(data.steering_falloff_speed, 0.1), data.steering_falloff_exponent)
	var steer_limit := data.max_steer_angle * maxf(data.min_steer_factor, 1.0 / falloff)
	# Engine steering is left-positive, player input is right-positive.
	_steer_value = move_toward(_steer_value, -_steer_command * steer_limit, data.steering_rate * delta)

	var engine_force := 0.0
	var brake_pedal := 0.0
	var rear_grip_factor := 1.0
	var engine_works := not damage.is_engine_disabled()

	if _throttle_command > 0.0:
		if forward_speed < -0.8:
			brake_pedal = _throttle_command
		elif engine_works:
			var ratio := _power_ratio(forward_speed / maxf(data.max_speed, 0.1))
			engine_force = -_traction_force(data.acceleration) * _throttle_command * ratio
	elif _throttle_command < 0.0:
		var back := -_throttle_command
		if forward_speed > 0.8:
			brake_pedal = back
		elif engine_works:
			var ratio := _power_ratio(-forward_speed / maxf(data.reverse_speed, 0.1))
			engine_force = _traction_force(data.reverse_acceleration) * back * ratio

	if service_brake:
		engine_force = 0.0
		brake_pedal = 1.0

	var front_brake := brake_pedal * data.braking
	var rear_brake := brake_pedal * data.braking

	if handbrake:
		# Lock the rear wheels: strong rear brake, reduced rear grip, no drive.
		rear_brake = maxf(rear_brake, data.handbrake_braking)
		rear_grip_factor = data.handbrake_rear_grip
		engine_force = 0.0
	elif _throttle_command == 0.0:
		rear_brake = maxf(rear_brake, data.engine_braking)

	_is_braking = brake_pedal > 0.0 or handbrake
	_push_wheel_commands(engine_force, front_brake, rear_brake, rear_grip_factor)


## Force per traction wheel (newtons) for a target acceleration.
func _traction_force(acceleration: float) -> float:
	var driven_wheels := maxi(_traction_wheels.size(), 1)
	return data.mass * acceleration / float(driven_wheels)


## Drive-force multiplier (0..1) for a speed as a fraction of the speed cap.
func _power_ratio(speed_fraction: float) -> float:
	var clamped := clampf(speed_fraction, 0.0, 1.0)
	return clampf(1.0 - pow(clamped, data.engine_falloff_exponent), 0.0, 1.0)


func _push_wheel_commands(traction_force: float, front_brake: float, rear_brake: float, rear_grip_factor: float) -> void:
	for wheel: VehicleWheel3D in _wheels:
		var steers := wheel.use_as_steering
		var drives := wheel.use_as_traction
		wheel.steering = _steer_value if steers else 0.0
		wheel.engine_force = traction_force if drives else 0.0
		var brake := 0.0
		if steers:
			brake = front_brake
		if drives:
			brake = maxf(brake, rear_brake)
		if not steers and not drives:
			brake = maxf(front_brake, rear_brake)
		wheel.brake = brake
		if steers:
			wheel.wheel_friction_slip = data.front_grip
		if drives and not steers:
			wheel.wheel_friction_slip = data.rear_grip * rear_grip_factor


## Distance (metres) from the front bumper to the first solid obstacle on the
## vehicle's forward ray, or -1.0 when the way ahead is clear.
func _sense_obstacle(forward_speed: float) -> float:
	var world := get_world_3d()
	if world == null:
		return -1.0
	var reach := clampf(
		obstacle_ray_reach_base + forward_speed * obstacle_ray_reach_per_speed,
		obstacle_ray_reach_base,
		obstacle_ray_reach_max
	)
	var forward := -global_transform.basis.z
	var from := global_transform * Vector3(0.0, obstacle_ray_height, -(exit_half_extents.z + 0.1))
	var query := PhysicsRayQueryParameters3D.create(from, from + forward * reach, obstacle_collision_mask)
	query.exclude = [get_rid()]
	# A bumper already inside an obstacle (very close contact) still counts as
	# blocked instead of reading as a clear road.
	query.hit_from_inside = true
	var hit := world.direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return -1.0
	var hit_position: Vector3 = hit["position"]
	return from.distance_to(hit_position)


func _update_safe_pose(delta: float) -> void:
	_safe_timer += delta
	if _safe_timer < SAFE_POSE_INTERVAL:
		return
	_safe_timer = 0.0
	if _is_upright() and get_wheels_in_contact() >= 2 and get_forward_speed() < data.max_speed:
		_safe_origin = global_position
		_safe_yaw = _vehicle_yaw()
		_has_safe_transform = true


func _is_upright() -> bool:
	return global_transform.basis.y.y > 0.85


# --- Setup and damage callbacks -------------------------------------------------

func _collect_wheels() -> void:
	_wheels.clear()
	_steering_wheels.clear()
	_traction_wheels.clear()
	for child: Node in get_children():
		if child is VehicleWheel3D:
			var wheel := child as VehicleWheel3D
			_wheels.append(wheel)
			if wheel.use_as_steering:
				_steering_wheels.append(wheel)
			if wheel.use_as_traction:
				_traction_wheels.append(wheel)


func _apply_data() -> void:
	mass = data.mass
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = data.center_of_mass
	# Replace (not combine with) the project defaults so the data resource is
	# the single source of truth for drag.
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	linear_damp = data.linear_damp
	angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	angular_damp = data.angular_damp
	for wheel: VehicleWheel3D in _wheels:
		wheel.wheel_radius = data.wheel_radius
		wheel.wheel_rest_length = data.wheel_rest_length
		wheel.suspension_travel = data.suspension_travel
		wheel.suspension_stiffness = data.suspension_stiffness
		wheel.suspension_max_force = data.suspension_max_force
		wheel.damping_compression = data.damping_compression
		wheel.damping_relaxation = data.damping_relaxation
		wheel.wheel_friction_slip = data.front_grip if wheel.use_as_steering else data.rear_grip
		wheel.wheel_roll_influence = data.wheel_roll_influence


func _vehicle_yaw() -> float:
	var forward := -global_transform.basis.z
	if Vector2(forward.x, forward.z).length_squared() < 0.0001:
		return 0.0
	return atan2(-forward.x, -forward.z)


func _flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _on_damaged(body_damage: float, engine_damage: float, impact_speed: float) -> void:
	impact_received.emit(impact_speed, body_damage, engine_damage)


func _on_engine_disabled() -> void:
	engine_failed.emit()


func _on_wrecked() -> void:
	vehicle_wrecked.emit()
