class_name PlayerController
extends CharacterBody3D
## Third-person player locomotion, camera rig, vehicle interaction, health.
##
## Camera-relative movement with acceleration, sprinting, jumping and a
## collision-aware orbit camera. State is owned by [PlayerStateMachine]; this
## node only gathers input, moves the body and presents the result. It can
## enter and leave [VehicleController]s: while driving, the player body is
## hidden and parked on the seat anchor and the vehicle's chase camera takes
## over. On foot it also owns health, damage, regeneration, death and respawn;
## aim/fire/reload/switch handling lives in the child [PlayerCombat] node and
## the aim camera blend (shorter spring arm, tighter FOV, shoulder offset).
##
## Multiplayer (Milestone 05): the scene's Player node is always the local
## player. Other peers appear as proxies (RemotePlayer_<peer_id>) that share
## this script in remote mode: no input, camera or local health; their body
## interpolates replicated snapshots and their damage is routed to the owner.
## On a co-op client, entering/exiting a vehicle is requested from the host
## and the local player stays hidden while the host-authoritative vehicle is
## driven ([method begin_network_drive] / [method end_network_drive]).

signal damaged(amount: float, remaining: float)
signal died()
signal respawned()
signal busted()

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

# --- Combat / aim tuning --------------------------------------------------------
const MAX_HEALTH := 100.0
## Health regenerates after this many seconds without taking damage.
const REGEN_DELAY := 4.0
const REGEN_RATE := 8.0 # hit points per second
const RESPAWN_DELAY := 2.0
const AIM_SPEED := 2.6
const AIM_SPRING_LENGTH := 2.6
const AIM_FOV := 58.0
const AIM_SHOULDER_OFFSET := 0.55
const AIM_BLEND_SPEED := 12.0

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
@onready var _combat: PlayerCombat = $Combat

var _state_machine := PlayerStateMachine.new()
var _health := HealthPool.new(MAX_HEALTH)
var _yaw: float = 0.0
var _pitch: float = INITIAL_PITCH
var _vehicle: VehicleController = null
var _nearby_vehicle: VehicleController = null
## Physics ticks to wait before re-enabling the capsule after exiting a vehicle.
var _collision_enable_delay: int = 0
var _base_spring_length: float = 4.6
var _base_fov: float = 70.0
var _base_pivot_position: Vector3 = Vector3.ZERO
## Current shoulder shift along the camera's right vector (0 = centred follow).
var _aim_shoulder: float = 0.0
var _spawn_position: Vector3 = Vector3.ZERO
var _time_since_damage: float = 0.0
var _respawn_timer: float = 0.0

# --- Multiplayer (Milestone 05) -------------------------------------------------
## True for a remote peer's proxy: no input, camera, physics or local damage.
var _is_remote_proxy: bool = false
var _remote_peer_id: int = 0
var _net_target_position: Vector3 = Vector3.ZERO
var _net_velocity: Vector3 = Vector3.ZERO
var _net_visual_yaw: float = 0.0
var _net_flags: int = 0
var _net_driving: bool = false
var _net_has_target: bool = false
## Client only: the local player is hidden and riding a host-authoritative car.
var _network_driving: bool = false
var _network_vehicle: VehicleController = null


func _ready() -> void:
	add_to_group("player")
	_spawn_position = global_position
	_base_spring_length = _spring_arm.spring_length
	_base_fov = _camera.fov
	_base_pivot_position = _camera_pivot.position
	_camera_pivot.rotation.y = _yaw
	_spring_arm.rotation.x = _pitch
	if _is_remote_proxy:
		# Proxies follow replicated snapshots and never own the view or input.
		_camera.current = false
		set_process(false)
		return
	_health.died.connect(_on_health_died)
	EventBus.player_spawned.emit(self)


func _exit_tree() -> void:
	if not _is_remote_proxy:
		EventBus.player_removed.emit(self)


func _unhandled_input(event: InputEvent) -> void:
	if _is_remote_proxy or is_dead():
		return
	if event.is_action_pressed("interact"):
		if NetworkSession.is_client():
			# Clients ask the host to enter/exit; the host answers with the
			# authoritative driver state (VehicleSync._driver_changed).
			if _network_driving:
				NetworkSession.vehicles.request_exit()
				get_viewport().set_input_as_handled()
			elif _vehicle == null:
				_nearby_vehicle = _find_nearby_vehicle()
				if _nearby_vehicle != null and NetworkSession.vehicles.request_enter(_nearby_vehicle):
					get_viewport().set_input_as_handled()
			return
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
	if event.is_action_pressed("rob"):
		if _try_rob_kiosk():
			get_viewport().set_input_as_handled()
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
	if _is_remote_proxy:
		return
	_update_aim_camera(delta)
	if _vehicle != null:
		return
	# Gamepad right stick; mouse look is event driven in _unhandled_input.
	if not is_dead():
		var look := Input.get_vector("camera_left", "camera_right", "camera_up", "camera_down")
		if look.length_squared() > 0.0:
			_yaw += look.x * GAMEPAD_LOOK_SPEED * delta
			_pitch = clampf(_pitch - look.y * GAMEPAD_LOOK_SPEED * delta, PITCH_MIN, PITCH_MAX)
	_camera_pivot.rotation.y = _yaw
	_spring_arm.rotation.x = _pitch


## Blends the orbit camera between the default follow view and the tighter
## over-the-shoulder aim view (shorter spring arm, narrower FOV, shoulder offset).
func _update_aim_camera(delta: float) -> void:
	var aiming := _vehicle == null and not is_dead() and _combat != null and _combat.is_aiming()
	var target_length := AIM_SPRING_LENGTH if aiming else _base_spring_length
	var target_fov := AIM_FOV if aiming else _base_fov
	var target_shoulder := AIM_SHOULDER_OFFSET if aiming else 0.0
	var weight := 1.0 - exp(-AIM_BLEND_SPEED * delta)
	_spring_arm.spring_length = lerpf(_spring_arm.spring_length, target_length, weight)
	_camera.fov = lerpf(_camera.fov, target_fov, weight)
	_aim_shoulder = lerpf(_aim_shoulder, target_shoulder, weight)
	# Shift along the camera's yaw-relative right vector, not the root's local X
	# axis: otherwise the offset turns into depth when facing along world X and
	# the player model stays centred under the reticle.
	_camera_pivot.position = _base_pivot_position + _camera_right() * _aim_shoulder


## Horizontal right vector of the camera for the current yaw.
func _camera_right() -> Vector3:
	return Vector3(cos(_yaw), 0.0, -sin(_yaw))


func _physics_process(delta: float) -> void:
	if _is_remote_proxy:
		_physics_process_remote(delta)
		return
	if _collision_enable_delay > 0:
		# After exiting, the capsule is only re-enabled once the physics body
		# has been synced at the exit spot by a move_and_slide tick. Enabling
		# it while the server still has the body at the driver seat overlaps
		# the chassis and launches the car.
		_collision_enable_delay -= 1
		if _collision_enable_delay == 0:
			_collision_shape.disabled = false

	if _health.is_dead():
		_respawn_timer -= delta
		velocity = Vector3.ZERO
		_state_machine.update(true, Vector3.ZERO, false, false, false, true)
		if _respawn_timer <= 0.0:
			_respawn()
		return

	# Health regeneration after a quiet period.
	_time_since_damage += delta
	if _time_since_damage >= REGEN_DELAY and _health.get_health() < _health.get_max_health():
		_health.heal(REGEN_RATE * delta)

	if _network_driving:
		if _network_vehicle != null and is_instance_valid(_network_vehicle) and _network_vehicle.get_driver() == self:
			# Hidden passenger of a host-driven car: ride the seat anchor.
			global_position = _network_vehicle.get_driver_seat_world()
			velocity = Vector3.ZERO
			_state_machine.update(true, Vector3.ZERO, false, false, true)
			return
		# The vehicle vanished without an exit message; recover on foot in place.
		end_network_drive(global_position)

	if _vehicle != null:
		if not is_instance_valid(_vehicle) or _vehicle.get_driver() != self:
			_finish_exit(global_position)
		else:
			# Hidden passenger: ride the seat anchor and report DRIVING.
			global_position = _vehicle.get_driver_seat_world()
			velocity = Vector3.ZERO
			_state_machine.update(true, Vector3.ZERO, false, false, true)
			return

	var aiming := _combat != null and _combat.is_aiming()
	var input_vector := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var has_move_input := input_vector.length_squared() > 0.0
	var move_direction := Vector3.ZERO
	if has_move_input:
		# Move relative to where the camera is looking, flattened to the ground.
		move_direction = (Basis(Vector3.UP, _yaw) * Vector3(input_vector.x, 0.0, input_vector.y)).normalized()

	var wants_sprint := has_move_input and Input.is_action_pressed("sprint") and not aiming
	var target_speed := AIM_SPEED if aiming else (SPRINT_SPEED if wants_sprint else WALK_SPEED)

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

	var attacking := _combat != null and _combat.is_attacking()
	if aiming or attacking:
		_turn_visual_toward(Basis(Vector3.UP, _yaw) * Vector3.FORWARD, delta)
	elif has_move_input:
		_turn_visual_toward(move_direction, delta)

	# Evaluate state from the post-move snapshot.
	_state_machine.update(
		is_on_floor(), velocity, has_move_input, wants_sprint, false, false,
		_combat != null and _combat.is_reloading(), attacking, aiming
	)
	_nearby_vehicle = _find_nearby_vehicle()


## Remote proxy tick: glide toward the latest replicated state and present the
## dead / driving / moving look. Nothing here reads local input.
func _physics_process_remote(delta: float) -> void:
	if _net_has_target:
		var distance := global_position.distance_to(_net_target_position)
		if distance > 8.0 or _net_driving:
			# A hidden proxy riding a vehicle seat follows the seat exactly so
			# guard targeting and host checks never see an interpolated lag.
			global_position = _net_target_position
		else:
			global_position = global_position.lerp(_net_target_position, 1.0 - exp(-18.0 * delta))
	velocity = _net_velocity

	var dead := NetRules.flags_has(_net_flags, NetRules.FLAG_DEAD)
	var driving := _net_driving
	_visual.visible = not driving
	_collision_shape.set_deferred("disabled", driving or dead)
	if dead and not driving:
		_visual.position.y = 0.0
		_visual.rotation = Vector3(0.0, _net_visual_yaw, PI * 0.5)
	else:
		_visual.position.y = 0.0
		_visual.rotation = Vector3(0.0, _net_visual_yaw, 0.0)

	var moving := not dead and not driving and NetRules.flags_has(_net_flags, NetRules.FLAG_MOVING)
	var sprinting := moving and NetRules.flags_has(_net_flags, NetRules.FLAG_SPRINTING)
	var aiming := not dead and not driving and NetRules.flags_has(_net_flags, NetRules.FLAG_AIMING)
	_state_machine.update(
		not driving, _net_velocity if not driving else Vector3.ZERO, moving, sprinting,
		driving, dead, false, false, aiming
	)


# --- Multiplayer plumbing ---------------------------------------------------------

## Turns this instance into a remote peer proxy. Must be called before the
## node enters the tree. [param peer_id] is the owning peer's id (roster key).
func configure_remote(peer_id: int) -> void:
	_is_remote_proxy = true
	_remote_peer_id = peer_id
	# Proxies follow replicated snapshots instead of move_and_slide, so they never
	# scan the world for collisions. Staying on the player layer (2) keeps them
	# visible to enemy sight and shots, while clearing the mask stops a proxy
	# interpolating across a host-authoritative vehicle from colliding with and
	# shoving or wrecking it.
	collision_mask = 0


func is_remote_proxy() -> bool:
	return _is_remote_proxy


func get_remote_peer_id() -> int:
	return _remote_peer_id


## Applies one replicated snapshot to a proxy ([PlayerSync] calls this).
func apply_remote_state(pos: Vector3, vel: Vector3, visual_yaw: float, flags: int, vehicle_index: int, health: float) -> void:
	if not _is_remote_proxy:
		return
	_net_target_position = pos
	_net_velocity = vel
	_net_visual_yaw = visual_yaw
	_net_flags = flags
	_net_driving = NetRules.flags_has(flags, NetRules.FLAG_DRIVING)
	# While a remote player drives, the hidden proxy rides the seat anchor so
	# it reappears at the right place when the driver exits.
	if _net_driving and vehicle_index >= 0:
		var vehicle := NetworkSession.vehicles.get_vehicle_by_index(vehicle_index)
		if vehicle != null:
			_net_target_position = vehicle.get_driver_seat_world()
	_net_has_target = true
	if _health != null:
		_health.sync_health(health)


## Moves the local player to its co-op slot spawn (called once after attach).
func apply_network_spawn(spawn: Vector3) -> void:
	global_position = spawn
	_spawn_position = spawn
	velocity = Vector3.ZERO
	_yaw = 0.0
	_pitch = INITIAL_PITCH
	_camera_pivot.rotation.y = _yaw
	_spring_arm.rotation.x = _pitch
	_visual.rotation = Vector3.ZERO
	_visual.visible = true


## Client: the host confirmed the local player is now driving [param vehicle].
## The local body is hidden and parked; the vehicle's chase camera takes over.
func begin_network_drive(vehicle: VehicleController) -> void:
	if _is_remote_proxy or vehicle == null:
		return
	_network_driving = true
	_network_vehicle = vehicle
	_vehicle = null
	_nearby_vehicle = null
	velocity = Vector3.ZERO
	_visual.visible = false
	_collision_enable_delay = 0
	_collision_shape.set_deferred("disabled", true)
	global_position = vehicle.get_driver_seat_world()
	_state_machine.update(true, Vector3.ZERO, false, false, true)


## Client: the host placed the local player at [param exit_position]; return to
## on-foot control there with the normal post-exit collision delay.
func end_network_drive(exit_position: Vector3) -> void:
	if _is_remote_proxy or not _network_driving:
		return
	_network_driving = false
	_network_vehicle = null
	global_position = exit_position
	velocity = Vector3.ZERO
	_visual.visible = true
	_visual.rotation = Vector3(0.0, _visual.rotation.y, 0.0)
	_collision_enable_delay = 2
	if _camera != null:
		_camera.make_current()
	_state_machine.update(true, Vector3.ZERO, false, false, false)


func get_visual_yaw() -> float:
	return _visual.rotation.y


func is_sprinting() -> bool:
	return _state_machine.current_state == PlayerStateMachine.State.SPRINTING


## Exit spot the host would use for this player leaving [param vehicle]; also
## used host-side to place a remote driver when it exits via request.
func choose_exit_position(vehicle: VehicleController) -> Vector3:
	if vehicle == null:
		return global_position
	return _choose_exit_vehicle(vehicle)["position"]


func _turn_visual_toward(direction: Vector3, delta: float) -> void:
	# The placeholder model faces -Z, matching Godot's forward convention.
	var target_yaw := atan2(-direction.x, -direction.z)
	var weight := 1.0 - exp(-TURN_SPEED * delta)
	_visual.rotation.y = lerp_angle(_visual.rotation.y, target_yaw, weight)


# --- Vehicles ------------------------------------------------------------------

## The vehicle currently being driven, or null while on foot. On a co-op client
## this includes the host-authoritative car the local player is riding in.
func get_vehicle() -> VehicleController:
	if _network_driving and _network_vehicle != null and is_instance_valid(_network_vehicle):
		return _network_vehicle
	return _vehicle if _vehicle != null and is_instance_valid(_vehicle) else null


## Closest enterable, unoccupied, non-wrecked vehicle within interaction range.
func get_nearby_vehicle() -> VehicleController:
	if _nearby_vehicle != null and not is_instance_valid(_nearby_vehicle):
		_nearby_vehicle = null
	return _nearby_vehicle


func is_driving() -> bool:
	if _is_remote_proxy:
		return _net_driving
	return _vehicle != null or _network_driving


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


# --- Health, death and respawn -------------------------------------------------

## Applies damage while on foot. Driving a vehicle shields the player in this
## prototype; dead players ignore further damage.
func apply_damage(amount: float, _source_position: Vector3 = Vector3.ZERO) -> void:
	if _is_remote_proxy:
		# Proxies never own health: the host forwards the hit to the owner
		# client, which applies it to its own pool and replicates the result.
		if _health.is_dead() or is_driving() or amount <= 0.0:
			return
		NetworkSession.players.route_damage_to_owner(_remote_peer_id, amount, _source_position)
		return
	if _health.is_dead() or is_driving() or amount <= 0.0:
		return
	var applied := _health.apply_damage(amount)
	if applied <= 0.0:
		return
	_time_since_damage = 0.0
	damaged.emit(applied, _health.get_health())


## Heals immediately (used by pickups/tests); ignored while dead.
func heal(amount: float) -> void:
	if _health.is_dead() or amount <= 0.0:
		return
	_health.heal(amount)


func _on_health_died() -> void:
	_respawn_timer = RESPAWN_DELAY
	velocity = Vector3.ZERO
	_nearby_vehicle = null
	_visual.rotation = Vector3(0.0, _visual.rotation.y, PI * 0.5)
	_collision_shape.disabled = true
	_state_machine.update(true, Vector3.ZERO, false, false, false, true)
	died.emit()


func _respawn() -> void:
	global_position = _spawn_position
	velocity = Vector3.ZERO
	_pitch = INITIAL_PITCH
	_yaw = 0.0
	_camera_pivot.rotation.y = _yaw
	_spring_arm.rotation.x = _pitch
	_visual.rotation = Vector3.ZERO
	_visual.visible = true
	_health.reset()
	_time_since_damage = 0.0
	_collision_shape.disabled = true
	_collision_enable_delay = 2
	if _camera != null:
		_camera.make_current()
	if _combat != null:
		_combat.reset_loadout()
	_state_machine.update(true, Vector3.ZERO, false, false, false)
	respawned.emit()


## Milestone 06: the host/solo director got the player BUSTED. Respawning at
## the slot spawn restores health and loadout; the wanted level is already
## cleared by [WantedDirector].
func apply_busted() -> void:
	if _is_remote_proxy or is_driving():
		return
	_respawn()
	busted.emit()


## Tries the Quick Cash kiosk robbery at the current location. On a co-op client
## the request goes to the host, which validates the proxy near the kiosk.
func _try_rob_kiosk() -> bool:
	if is_dead() or is_driving():
		return false
	var director := get_tree().get_first_node_in_group("wanted_director") as WantedDirector
	if director == null or not director.is_player_near_kiosk(self):
		return false
	if NetworkSession.is_client():
		NetworkSession.wanted.request_robbery()
		return true
	return director.request_robbery(self)


## Adds a recoil kick in radians: positive pitch looks up, yaw is signed.
func add_recoil(pitch_kick: float, yaw_kick: float) -> void:
	_pitch = clampf(_pitch + pitch_kick, PITCH_MIN, PITCH_MAX)
	_yaw += yaw_kick
	_camera_pivot.rotation.y = _yaw
	_spring_arm.rotation.x = _pitch


## Points the camera so its centre ray passes through a world position (used by
## tests and future aim helpers). With an active shoulder offset the yaw is
## rotated so the offset camera — not the player pivot — looks at the point.
func look_at_point(point: Vector3) -> void:
	var base := global_position + _base_pivot_position
	var to_point := point - base
	var flat := Vector2(to_point.x, to_point.z)
	var radius := flat.length()
	if radius < 0.0001 and absf(to_point.y) < 0.0001:
		return
	var yaw := _yaw
	if radius >= 0.0001:
		yaw = atan2(-to_point.x, -to_point.z)
		if _aim_shoulder > 0.0001:
			yaw += asin(clampf(_aim_shoulder / radius, -1.0, 1.0))
	_yaw = yaw
	var offset := Vector3(cos(yaw), 0.0, -sin(yaw)) * _aim_shoulder
	var dir := (point - (base + offset)).normalized()
	_pitch = clampf(asin(clampf(dir.y, -1.0, 1.0)), PITCH_MIN, PITCH_MAX)
	_camera_pivot.position = _base_pivot_position + offset
	_camera_pivot.rotation.y = _yaw
	_spring_arm.rotation.x = _pitch


func get_combat() -> PlayerCombat:
	return _combat


func get_camera() -> Camera3D:
	return _camera


func get_health() -> float:
	return _health.get_health()


func get_max_health() -> float:
	return _health.get_max_health()


func get_health_ratio() -> float:
	return _health.get_ratio()


func is_dead() -> bool:
	return _health.is_dead()


func is_aiming() -> bool:
	return _combat != null and _combat.is_aiming()


func is_reloading() -> bool:
	return _combat != null and _combat.is_reloading()


func get_respawn_time_left() -> float:
	return maxf(_respawn_timer, 0.0) if _health.is_dead() else 0.0


func get_spawn_position() -> Vector3:
	return _spawn_position


## Name of the current locomotion/combat state, for HUD/debug/telemetry consumers.
func get_state_name() -> String:
	return PlayerStateMachine.state_to_name(_state_machine.current_state)


## Horizontal speed in metres per second (vertical motion excluded).
func get_horizontal_speed() -> float:
	return Vector2(velocity.x, velocity.z).length()
