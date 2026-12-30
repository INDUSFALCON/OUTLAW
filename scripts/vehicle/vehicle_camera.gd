class_name VehicleCamera
extends Node3D
## Collision-aware chase camera for a driven vehicle.
##
## Lives under the vehicle scene with [code]top_level = true[/code] so it can
## follow the physics body smoothly without inheriting its roll and pitch:
## the rig tracks the vehicle position and flattened heading, while the child
## [SpringArm3D] keeps the view out of world geometry. Mouse or right stick
## orbits the view; it recentres behind the vehicle while driving after a
## short idle period. Only the active vehicle's chase camera is current.

const MOUSE_SENSITIVITY := 0.0028 # radians per pixel
const GAMEPAD_LOOK_SPEED := 2.6 # radians per second at full stick deflection
const PITCH_MIN := deg_to_rad(-60.0)
const PITCH_MAX := deg_to_rad(10.0)
const INITIAL_PITCH := deg_to_rad(-15.0)
## Seconds without look input before the orbit recentres behind the vehicle.
const RECENTER_DELAY := 1.1
const RECENTER_RATE := 2.2
## Exponential smoothing rates (1/s) for rig position and heading.
const POSITION_SMOOTHING := 20.0
const YAW_SMOOTHING := 9.0
## Speed above which the camera recentres its orbit while moving (m/s).
const MOVING_SPEED_THRESHOLD := 1.5

## Height above the vehicle root that the camera orbits around (metres).
@export var pivot_height: float = 1.3

@onready var _spring_arm: SpringArm3D = $SpringArm3D
@onready var _camera: Camera3D = $SpringArm3D/Camera3D

var _active: bool = false
var _rig_position: Vector3 = Vector3.ZERO
var _rig_yaw: float = 0.0
var _orbit_yaw: float = 0.0
var _pitch: float = INITIAL_PITCH
var _time_since_look: float = 0.0


func _ready() -> void:
	top_level = true
	set_process(false)
	_spring_arm.rotation.x = _pitch
	_camera.current = false
	_snap_to_vehicle()


func _unhandled_input(event: InputEvent) -> void:
	if not _active:
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var motion := event as InputEventMouseMotion
		# Same feel as the on-foot camera: drag right orbits right, drag down
		# raises the camera angle.
		_orbit_yaw -= motion.relative.x * MOUSE_SENSITIVITY
		_pitch = clampf(_pitch - motion.relative.y * MOUSE_SENSITIVITY, PITCH_MIN, PITCH_MAX)
		_time_since_look = 0.0


func _process(delta: float) -> void:
	var body := _vehicle()
	if body == null:
		return
	var look := Input.get_vector("camera_left", "camera_right", "camera_up", "camera_down")
	if look.length_squared() > 0.0:
		_orbit_yaw += look.x * GAMEPAD_LOOK_SPEED * delta
		_pitch = clampf(_pitch - look.y * GAMEPAD_LOOK_SPEED * delta, PITCH_MIN, PITCH_MAX)
		_time_since_look = 0.0
	_time_since_look += delta

	if GameManager.is_in_gameplay() and _time_since_look >= RECENTER_DELAY and _orbit_yaw != 0.0:
		var forward := -body.global_transform.basis.z
		var forward_speed := body.linear_velocity.dot(forward)
		if absf(forward_speed) > MOVING_SPEED_THRESHOLD:
			_orbit_yaw = lerp_angle(_orbit_yaw, 0.0, 1.0 - exp(-RECENTER_RATE * delta))

	_rig_position = _rig_position.lerp(_target_position(), 1.0 - exp(-POSITION_SMOOTHING * delta))
	_rig_yaw = lerp_angle(_rig_yaw, _vehicle_yaw(), 1.0 - exp(-YAW_SMOOTHING * delta))
	_apply_rig()


## Makes this the active gameplay camera (or releases it). Activating snaps
## the rig behind the vehicle and resets the orbit.
func set_active(active: bool) -> void:
	if _active == active:
		if active:
			_camera.make_current()
		return
	_active = active
	set_process(active)
	if active:
		_orbit_yaw = 0.0
		_pitch = INITIAL_PITCH
		_time_since_look = RECENTER_DELAY
		_snap_to_vehicle()
		_camera.make_current()
	elif _camera.current:
		_camera.current = false


func is_active() -> bool:
	return _active


## True while this chase camera is the viewport's current camera.
func is_current() -> bool:
	return _camera.current


## Snaps position and heading to the vehicle immediately (used on activation
## and after teleports).
func snap() -> void:
	_snap_to_vehicle()


func get_orbit_yaw() -> float:
	return _orbit_yaw


func get_pitch() -> float:
	return _pitch


func _snap_to_vehicle() -> void:
	var body := _vehicle()
	if body == null:
		return
	_rig_position = _target_position()
	_rig_yaw = _vehicle_yaw()
	_apply_rig()


func _apply_rig() -> void:
	global_transform = Transform3D(Basis(Vector3.UP, _rig_yaw + _orbit_yaw), _rig_position)
	_spring_arm.rotation.x = _pitch


func _target_position() -> Vector3:
	var body := _vehicle()
	if body == null:
		return _rig_position
	return body.global_position + Vector3.UP * pivot_height


func _vehicle_yaw() -> float:
	var body := _vehicle()
	if body == null:
		return _rig_yaw
	var forward := -body.global_transform.basis.z
	var flat := Vector2(forward.x, forward.z)
	if flat.length_squared() < 0.0001:
		return _rig_yaw
	return atan2(-forward.x, -forward.z)


func _vehicle() -> VehicleBody3D:
	return get_parent() as VehicleBody3D
