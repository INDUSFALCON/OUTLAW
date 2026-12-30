class_name PlayerController
extends CharacterBody3D
## Third-person player locomotion, camera rig and vehicle interaction.
##
## Camera-relative movement with acceleration, sprinting, jumping and a
## collision-aware orbit camera. Locomotion state is owned by
## [PlayerStateMachine]; this node only gathers input, moves the body and
## presents the result. It can also enter and leave [VehicleController]s:
## while driving, the player body is hidden and parked on the seat anchor and
## the vehicle's chase camera takes over.
##
## Multiplayer note: this script is the single-player/local-control version.
## When networking lands, the host will own movement authority and remote
## copies will be driven by replicated state instead of this input path.

# --- Movement tuning (metres, seconds) --------------------------------------
const WALK_SPEED := 4.5
const SPRINT_SPEED := 7.5
const GROUND_ACCELERATION := 45.0
const GROUND_DECELERATION := 55.0
const AIR_ACCELERATION := 12.0
const AIR_DECELERATION := 6.0
const GRAVITY := 22.0
const MAX_FALL_SPEED := 45.0
const JUMP_VELOCITY := 7.0
const TURN_SPEED := 12.0

# --- Camera tuning -----------------------------------------------------------
const MOUSE_SENSITIVITY := 0.0025 # radians per pixel
const GAMEPAD_LOOK_SPEED := 2.6 # radians per second at full stick deflection
const PITCH_MIN := deg_to_rad(-68.0)
const PITCH_MAX := deg_to_rad(24.0)
const INITIAL_PITCH := deg_to_rad(-14.0)

# --- Exit placement ------------------------------------------------------------
## Capsule used to test exit candidates against world + vehicle geometry.
## Exit candidates sit near ground level (world y ~ 0.15), so the capsule is
## lifted enough that its feet clear the floor slab instead of rejecting every
## ground-side spot and falling back to the roof.
const EXIT_CAPSULE_RADIUS := 0.35
const EXIT_CAPSULE_HEIGHT := 1.8
const EXIT_CAPSULE_CENTER_Y := 1.12
## World layer (1) + vehicle layer (16): things that can block an exit spot.
const EXIT_BLOCK_MASK := 17

@onready var _visual: Node3D = $Visual
@onready var _collision_shape: CollisionShape3D = $CollisionShape3D
@onready var _camera_pivot: Node3D = $CameraPivot
@onready var _spring_arm: SpringArm3D = $CameraPivot/SpringArm3D
@onready var _camera: Camera3D = $CameraPivot/SpringArm3D/Camera3D

var _state_machine := PlayerStateMachine.new()
var _yaw: float = 0.0
var _pitch: float = INITIAL_PITCH
var _vehicle: VehicleController = null
var _nearby_vehicle: VehicleController = null
## Physics ticks to wait before re-enabling the capsule after exiting a vehicle.
var _collision_enable_delay: int = 0


func _ready() -> void:
	add_to_group("player")
	_camera_pivot.rotation.y = _yaw
	_spring_arm.rotation.x = _pitch
	EventBus.player_spawned.emit(self)


func _exit_tree() -> void:
	EventBus.player_removed.emit(self)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("interact"):
		if _vehicle != null:
			if _try_exit_vehicle():
				get_viewport().set_input_as_handled()
		else:
			_nearby_vehicle = _find_nearby_vehicle()
			if _nearby_vehicle != null and _try_enter_vehicle(_nearby_vehicle):
				get_viewport().set_input_as_handled()
		return
	if _vehicle != null:
		# While driving, the chase camera owns the look input.
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var motion := event as InputEventMouseMotion
		_yaw -= motion.relative.x * MOUSE_SENSITIVITY
		_pitch = clampf(_pitch - motion.relative.y * MOUSE_SENSITIVITY, PITCH_MIN, PITCH_MAX)
	elif event is InputEventMouseButton:
		# Browsers drop pointer lock on Esc or tab switches. A click on the game
		# view during gameplay re-acquires it (a valid user gesture).
		var button := event as InputEventMouseButton
		if button.pressed and button.button_index == MOUSE_BUTTON_LEFT:
			if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED and GameManager.state == GameManager.State.PLAYING:
				GameManager.capture_mouse()


func _process(delta: float) -> void:
	if _vehicle != null:
		return
	# Gamepad right stick; mouse look is event driven in _unhandled_input.
	var look := Input.get_vector("camera_left", "camera_right", "camera_up", "camera_down")
	if look.length_squared() > 0.0:
		_yaw += look.x * GAMEPAD_LOOK_SPEED * delta
		_pitch = clampf(_pitch - look.y * GAMEPAD_LOOK_SPEED * delta, PITCH_MIN, PITCH_MAX)
	_camera_pivot.rotation.y = _yaw
	_spring_arm.rotation.x = _pitch


func _physics_process(delta: float) -> void:
	if _collision_enable_delay > 0:
		# After exiting, the capsule is only re-enabled once the physics body
		# has been synced at the exit spot by a move_and_slide tick. Enabling
		# it while the server still has the body at the driver seat overlaps
		# the chassis and launches the car.
		_collision_enable_delay -= 1
		if _collision_enable_delay == 0:
			_collision_shape.disabled = false
	if _vehicle != null:
		if not is_instance_valid(_vehicle) or _vehicle.get_driver() != self:
			_finish_exit(global_position)
		else:
			# Hidden passenger: ride the seat anchor and report DRIVING.
			global_position = _vehicle.get_driver_seat_world()
			velocity = Vector3.ZERO
			_state_machine.update(true, Vector3.ZERO, false, false, true)
			return

	var input_vector := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var has_move_input := input_vector.length_squared() > 0.0
	var move_direction := Vector3.ZERO
	if has_move_input:
		# Move relative to where the camera is looking, flattened to the ground.
		move_direction = (Basis(Vector3.UP, _yaw) * Vector3(input_vector.x, 0.0, input_vector.y)).normalized()

	var wants_sprint := has_move_input and Input.is_action_pressed("sprint")
	var target_speed := SPRINT_SPEED if wants_sprint else WALK_SPEED

	# Vertical motion.
	if is_on_floor():
		if Input.is_action_just_pressed("jump"):
			velocity.y = JUMP_VELOCITY
		elif velocity.y < 0.0:
			velocity.y = 0.0
	else:
		velocity.y = maxf(velocity.y - GRAVITY * delta, -MAX_FALL_SPEED)

	# Horizontal motion: accelerate toward the target velocity, or brake to rest.
	var horizontal := Vector3(velocity.x, 0.0, velocity.z)
	if has_move_input:
		var acceleration := GROUND_ACCELERATION if is_on_floor() else AIR_ACCELERATION
		horizontal = horizontal.move_toward(move_direction * target_speed, acceleration * delta)
	else:
		var deceleration := GROUND_DECELERATION if is_on_floor() else AIR_DECELERATION
		horizontal = horizontal.move_toward(Vector3.ZERO, deceleration * delta)
	velocity.x = horizontal.x
	velocity.z = horizontal.z

	move_and_slide()

	if has_move_input:
		_turn_visual_toward(move_direction, delta)

	# Evaluate state from the post-move snapshot.
	_state_machine.update(is_on_floor(), velocity, has_move_input, wants_sprint, false)
	_nearby_vehicle = _find_nearby_vehicle()


func _turn_visual_toward(direction: Vector3, delta: float) -> void:
	# The placeholder model faces -Z, matching Godot's forward convention.
	var target_yaw := atan2(-direction.x, -direction.z)
	var weight := 1.0 - exp(-TURN_SPEED * delta)
	_visual.rotation.y = lerp_angle(_visual.rotation.y, target_yaw, weight)


# --- Vehicles ------------------------------------------------------------------

## The vehicle currently being driven, or null while on foot.
func get_vehicle() -> VehicleController:
	return _vehicle if _vehicle != null and is_instance_valid(_vehicle) else null


## Closest enterable, unoccupied, non-wrecked vehicle within interaction range.
func get_nearby_vehicle() -> VehicleController:
	if _nearby_vehicle != null and not is_instance_valid(_nearby_vehicle):
		_nearby_vehicle = null
	return _nearby_vehicle


func is_driving() -> bool:
	return _vehicle != null


func _find_nearby_vehicle() -> VehicleController:
	var best: VehicleController = null
	var best_distance := INF
	for node: Node in get_tree().get_nodes_in_group("vehicles"):
		var vehicle := node as VehicleController
		if vehicle == null or not vehicle.can_enter():
			continue
		if not vehicle.is_position_in_interaction_range(global_position):
			continue
		var distance := global_position.distance_squared_to(vehicle.global_position)
		if distance < best_distance:
			best = vehicle
			best_distance = distance
	return best


func _try_enter_vehicle(vehicle: VehicleController) -> bool:
	if vehicle == null or not vehicle.enter(self):
		return false
	_vehicle = vehicle
	_nearby_vehicle = null
	velocity = Vector3.ZERO
	_visual.visible = false
	_collision_enable_delay = 0
	_collision_shape.disabled = true
	global_position = vehicle.get_driver_seat_world()
	_state_machine.update(true, Vector3.ZERO, false, false, true)
	return true


func _try_exit_vehicle() -> bool:
	if _vehicle == null:
		return false
	var vehicle := _vehicle
	var exit_choice := _choose_exit_vehicle(vehicle)
	vehicle.exit_driver()
	var exit_position: Vector3 = exit_choice["position"]
	_finish_exit(exit_position)
	return true


## Picks the first exit candidate that does not overlap world or vehicle geometry.
func _choose_exit_vehicle(vehicle: VehicleController) -> Dictionary:
	var space := get_world_3d().direct_space_state
	var shape := CapsuleShape3D.new()
	shape.radius = EXIT_CAPSULE_RADIUS
	shape.height = EXIT_CAPSULE_HEIGHT
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.collision_mask = EXIT_BLOCK_MASK
	query.exclude = [vehicle.get_rid()]
	var is_blocked := func(candidate: Vector3) -> bool:
		query.transform = Transform3D(Basis.IDENTITY, candidate + Vector3(0.0, EXIT_CAPSULE_CENTER_Y, 0.0))
		return not space.intersect_shape(query, 1).is_empty()
	return VehicleExit.pick(vehicle.global_transform, vehicle.exit_half_extents, is_blocked)


func _finish_exit(exit_position: Vector3) -> void:
	_vehicle = null
	global_position = exit_position
	velocity = Vector3.ZERO
	_visual.visible = true
	# The capsule stays off for two physics ticks: it must not be enabled while
	# the physics body is still at the driver seat inside the chassis.
	_collision_enable_delay = 2
	if _camera != null:
		_camera.make_current()
	_nearby_vehicle = _find_nearby_vehicle()


## Name of the current locomotion state, for HUD/debug/telemetry consumers.
func get_state_name() -> String:
	return PlayerStateMachine.state_to_name(_state_machine.current_state)


## Horizontal speed in metres per second (vertical motion excluded).
func get_horizontal_speed() -> float:
	return Vector2(velocity.x, velocity.z).length()
