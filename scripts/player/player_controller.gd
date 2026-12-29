class_name PlayerController
extends CharacterBody3D
## Third-person player locomotion and camera rig.
##
## Camera-relative movement with acceleration, sprinting, jumping and a
## collision-aware orbit camera. Locomotion state is owned by
## [PlayerStateMachine]; this node only gathers input, moves the body and
## presents the result.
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

@onready var _visual: Node3D = $Visual
@onready var _camera_pivot: Node3D = $CameraPivot
@onready var _spring_arm: SpringArm3D = $CameraPivot/SpringArm3D

var _state_machine := PlayerStateMachine.new()
var _yaw: float = 0.0
var _pitch: float = INITIAL_PITCH


func _ready() -> void:
	add_to_group("player")
	_camera_pivot.rotation.y = _yaw
	_spring_arm.rotation.x = _pitch
	EventBus.player_spawned.emit(self)


func _exit_tree() -> void:
	EventBus.player_removed.emit(self)


func _unhandled_input(event: InputEvent) -> void:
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
	# Gamepad right stick; mouse look is event driven in _unhandled_input.
	var look := Input.get_vector("camera_left", "camera_right", "camera_up", "camera_down")
	if look.length_squared() > 0.0:
		_yaw += look.x * GAMEPAD_LOOK_SPEED * delta
		_pitch = clampf(_pitch - look.y * GAMEPAD_LOOK_SPEED * delta, PITCH_MIN, PITCH_MAX)
	_camera_pivot.rotation.y = _yaw
	_spring_arm.rotation.x = _pitch


func _physics_process(delta: float) -> void:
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
	_state_machine.update(is_on_floor(), velocity, has_move_input, wants_sprint)


func _turn_visual_toward(direction: Vector3, delta: float) -> void:
	# The placeholder model faces -Z, matching Godot's forward convention.
	var target_yaw := atan2(-direction.x, -direction.z)
	var weight := 1.0 - exp(-TURN_SPEED * delta)
	_visual.rotation.y = lerp_angle(_visual.rotation.y, target_yaw, weight)


## Name of the current locomotion state, for HUD/debug/telemetry consumers.
func get_state_name() -> String:
	return PlayerStateMachine.state_to_name(_state_machine.current_state)


## Horizontal speed in metres per second (vertical motion excluded).
func get_horizontal_speed() -> float:
	return Vector2(velocity.x, velocity.z).length()
