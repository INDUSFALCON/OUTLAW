class_name EnemyController
extends CharacterBody3D
## Lightweight hostile guard driven by [EnemyStateMachine].
##
## Perception is intentionally cheap: a vision cone + world-only line-of-sight
## ray while the player is on foot, and hearing through the shared
## [EventBus.gunshot_fired] event (GDD/TDD section 8.3) rather than scanning the
## world. The controller executes the machine's state: patrol a loop around the
## spawn point, react/investigate, advance or back off and fire hitscan shots
## in ATTACK, retreat when badly hurt, sweep the last known position in SEARCH
## and walk home in RETURN. Guards call nearby allies for help on entering
## ALERT; [CombatEncounter] relays that request to the other guards.
##
## Engagement gating: a guard in a [CombatEncounter] starts with engagement
## disabled so it only patrols its loop (ignoring sight and distant gunfire)
## until the encounter activates; damage and direct assistance calls still
## alert it. Standalone guards are engaged by default.

signal damaged(amount: float, remaining: float)
signal died(enemy: EnemyController)
## Emitted when this guard enters ALERT; the encounter relays it as assistance.
signal assistance_requested(position: Vector3)
signal shot_fired(origin: Vector3, end: Vector3, hit: bool)

const WORLD_LAYER := 1
const PLAYER_LAYER := 2
## Shots stop on world geometry (1) or the player (2).
const SHOT_MASK := 3
## Vision only tests world geometry; the player is checked analytically.
const VISION_MASK := 1
const GUNSHOT_LOUDNESS := 40.0
const FIRE_REACTION_DELAY := 0.5
const ARRIVAL_RADIUS := 0.6
const SEARCH_ARRIVAL_RADIUS := 1.0
const GRAVITY := 22.0

@export var guard_id: StringName = &"guard"
@export var display_name: String = "Yard Guard"
@export var max_health: float = 60.0
@export var move_speed: float = 1.8
@export var chase_speed: float = 3.2
@export var combat_speed: float = 2.2
@export var retreat_speed: float = 4.2
@export var vision_range: float = 28.0
@export var vision_half_angle_deg: float = 65.0
@export var close_awareness_radius: float = 3.5
@export var fire_range: float = 26.0
@export var fire_interval: float = 0.95
@export var fire_damage: float = 9.0
@export var aim_spread_degrees: float = 1.5
@export var preferred_range: float = 9.0
@export var min_range: float = 4.5
@export var patrol_radius: float = 2.5
@export var rng_seed: int = 1337

@onready var _collision_shape: CollisionShape3D = $CollisionShape3D
@onready var _visual: Node3D = $Visual

var _machine := EnemyStateMachine.new()
var _health: HealthPool = null
var _player: PlayerController = null
var _home_position: Vector3 = Vector3.ZERO
var _patrol_points: Array[Vector3] = []
var _patrol_index: int = 0
var _facing_yaw: float = 0.0
var _sees_player: bool = false
var _distance_to_player: float = INF
var _fire_cooldown: float = 0.0
var _engagement_enabled: bool = true
var _dead: bool = false
var _shots_fired: int = 0
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	add_to_group("enemies")
	_health = HealthPool.new(max_health)
	_home_position = global_position
	_rng.seed = rng_seed
	_machine.last_known_position = _home_position
	_machine.state_changed.connect(_on_state_changed)
	EventBus.gunshot_fired.connect(_on_gunshot_fired)
	var radius := maxf(patrol_radius, 0.5)
	_patrol_points = [
		_home_position + Vector3(radius, 0.0, 0.0),
		_home_position + Vector3(0.0, 0.0, radius),
		_home_position + Vector3(-radius, 0.0, 0.0),
		_home_position + Vector3(0.0, 0.0, -radius),
	]
	_face_toward(_patrol_points[0] - _home_position, 1.0)


func _physics_process(delta: float) -> void:
	if _dead:
		return
	if _player == null or not is_instance_valid(_player):
		_player = get_tree().get_first_node_in_group("player") as PlayerController
	if _engagement_enabled:
		_update_perception()
	else:
		_sees_player = false
		_distance_to_player = INF
	var arrived := _is_arrived(_machine.current_state)
	var state := _machine.update(delta, _sees_player, _distance_to_player, _health.get_ratio(), arrived)
	_move_for_state(state, delta, arrived)
	_update_combat(delta, state)


func _update_perception() -> void:
	_sees_player = false
	_distance_to_player = INF
	if _player == null or _player.is_dead() or _player.is_driving():
		return
	_distance_to_player = global_position.distance_to(_player.global_position)
	if _distance_to_player > vision_range:
		return
	var eye := global_position + Vector3(0.0, 1.55, 0.0)
	var target := _player.global_position + Vector3(0.0, 1.0, 0.0)
	var flat := Vector3(target.x - eye.x, 0.0, target.z - eye.z)
	if flat.length_squared() > 0.0001 and _distance_to_player > close_awareness_radius:
		var forward := Basis(Vector3.UP, _facing_yaw) * Vector3.FORWARD
		if forward.dot(flat.normalized()) < cos(deg_to_rad(vision_half_angle_deg)):
			return
	var query := PhysicsRayQueryParameters3D.create(eye, target, VISION_MASK, [get_rid()])
	var result := get_world_3d().direct_space_state.intersect_ray(query)
	if result.is_empty():
		_sees_player = true
		_machine.notify_seen(_player.global_position)


func _is_arrived(state: EnemyStateMachine.State) -> bool:
	match state:
		EnemyStateMachine.State.PATROL:
			if _patrol_points.is_empty():
				return true
			return _flat_distance_to(_patrol_points[_patrol_index]) <= ARRIVAL_RADIUS
		EnemyStateMachine.State.SEARCH:
			return _flat_distance_to(_machine.last_known_position) <= SEARCH_ARRIVAL_RADIUS
		EnemyStateMachine.State.RETURN:
			return _flat_distance_to(_home_position) <= ARRIVAL_RADIUS
	return false


func _move_for_state(state: EnemyStateMachine.State, delta: float, arrived: bool) -> void:
	var desired := Vector3.ZERO
	var speed := 0.0
	var face_direction := Vector3.ZERO
	var sweep := false

	match state:
		EnemyStateMachine.State.PATROL:
			if not _patrol_points.is_empty():
				var to := _flat_to(_patrol_points[_patrol_index])
				if to.length() <= ARRIVAL_RADIUS:
					_patrol_index = (_patrol_index + 1) % _patrol_points.size()
					to = _flat_to(_patrol_points[_patrol_index])
				if to.length_squared() > 0.0001:
					desired = to.normalized()
					speed = move_speed
					face_direction = desired
		EnemyStateMachine.State.ALERT:
			face_direction = _flat_to(_machine.last_known_position)
		EnemyStateMachine.State.ATTACK:
			var target_pos := _player.global_position if (_sees_player and _player != null) else _machine.last_known_position
			var to := _flat_to(target_pos)
			if to.length_squared() > 0.0001:
				face_direction = to.normalized()
				if _sees_player and _player != null:
					if _distance_to_player > preferred_range + 2.0:
						desired = to.normalized()
						speed = combat_speed
					elif _distance_to_player < min_range:
						desired = -to.normalized()
						speed = combat_speed
				elif to.length() > 1.0:
					desired = to.normalized()
					speed = combat_speed * 0.6
		EnemyStateMachine.State.RETREAT:
			var threat_pos := _player.global_position if _player != null else _machine.last_known_position
			var away := _flat_to(threat_pos)
			if away.length_squared() > 0.0001:
				face_direction = away.normalized()
				desired = -away.normalized()
				speed = retreat_speed
		EnemyStateMachine.State.SEARCH:
			var to := _flat_to(_machine.last_known_position)
			if arrived or to.length() <= SEARCH_ARRIVAL_RADIUS:
				sweep = true
			else:
				desired = to.normalized()
				speed = chase_speed
				face_direction = desired
		EnemyStateMachine.State.RETURN:
			var to := _flat_to(_home_position)
			if not arrived and to.length_squared() > 0.0001:
				desired = to.normalized()
				speed = chase_speed
				face_direction = desired

	# Facing (the vision cone follows the visual yaw).
	if sweep:
		_facing_yaw = wrapf(_facing_yaw + delta * 1.3, -PI, PI)
	elif face_direction.length_squared() > 0.0001:
		_face_toward(face_direction, delta)
	_visual.rotation.y = _facing_yaw

	# Horizontal acceleration + gravity, then move_and_slide.
	var horizontal := Vector3(velocity.x, 0.0, velocity.z)
	if desired.length_squared() > 0.0001:
		horizontal = horizontal.move_toward(desired * speed, 22.0 * delta)
	else:
		horizontal = horizontal.move_toward(Vector3.ZERO, 28.0 * delta)
	if is_on_floor():
		if velocity.y < 0.0:
			velocity.y = 0.0
	else:
		velocity.y = maxf(velocity.y - GRAVITY * delta, -45.0)
	velocity.x = horizontal.x
	velocity.z = horizontal.z
	move_and_slide()


func _face_toward(direction: Vector3, delta: float) -> void:
	var flat := Vector3(direction.x, 0.0, direction.z)
	if flat.length_squared() < 0.0001:
		return
	var target_yaw := atan2(-flat.x, -flat.z)
	_facing_yaw = lerp_angle(_facing_yaw, target_yaw, 1.0 - exp(-10.0 * delta))


func _update_combat(delta: float, state: EnemyStateMachine.State) -> void:
	_fire_cooldown = maxf(_fire_cooldown - delta, 0.0)
	if state != EnemyStateMachine.State.ATTACK:
		return
	if not _sees_player or _player == null or _distance_to_player > fire_range:
		return
	if _fire_cooldown > 0.0:
		return
	_fire_cooldown = fire_interval
	_shoot_player()


func _shoot_player() -> void:
	var facing_basis := Basis(Vector3.UP, _facing_yaw)
	var muzzle := global_position + facing_basis * Vector3(0.34, 1.2, -0.5)
	var target := _player.global_position + Vector3(0.0, 1.0, 0.0)
	var dir := (target - muzzle).normalized()
	dir = WeaponBallistics.spread_direction(dir, aim_spread_degrees, _rng)
	var end := muzzle + dir * fire_range
	var query := PhysicsRayQueryParameters3D.create(muzzle, end, SHOT_MASK, [get_rid()])
	var result := get_world_3d().direct_space_state.intersect_ray(query)
	var struck := false
	var hit_player := false
	if not result.is_empty():
		struck = true
		end = result["position"]
		var collider: Object = result["collider"]
		if collider == _player:
			hit_player = true
			_player.apply_damage(fire_damage, global_position)
	_shots_fired += 1
	shot_fired.emit(muzzle, end, hit_player)
	EventBus.gunshot_fired.emit(self, muzzle, end, struck, GUNSHOT_LOUDNESS)


func _on_gunshot_fired(shooter: Node3D, origin: Vector3, _end: Vector3, _hit: bool, loudness: float) -> void:
	if _dead or shooter == self or not _engagement_enabled:
		return
	if global_position.distance_to(origin) <= loudness:
		_machine.hear_stimulus(origin)


func _on_state_changed(previous: int, current: int) -> void:
	if current == EnemyStateMachine.State.ATTACK:
		_fire_cooldown = FIRE_REACTION_DELAY
	elif current == EnemyStateMachine.State.ALERT and previous != EnemyStateMachine.State.ALERT:
		assistance_requested.emit(_machine.last_known_position)


func _flat_to(target: Vector3) -> Vector3:
	return Vector3(target.x - global_position.x, 0.0, target.z - global_position.z)


func _flat_distance_to(target: Vector3) -> float:
	return _flat_to(target).length()


# --- Damage and public interface ------------------------------------------------

## Bullet hit entry point used by [PlayerCombat]. Returns true if damage landed.
func receive_hit(damage: float, _hit_position: Vector3, _hit_normal: Vector3, source_position: Vector3 = Vector3.ZERO) -> bool:
	if _dead or damage <= 0.0 or _health == null:
		return false
	var applied := _health.apply_damage(damage)
	if applied <= 0.0:
		return false
	_machine.take_damage(source_position)
	damaged.emit(applied, _health.get_health())
	if _health.is_dead():
		_die()
	return true


## Direct damage helper (tests, staged captures, future explosions).
func apply_damage(amount: float, source_position: Vector3 = Vector3.ZERO) -> bool:
	return receive_hit(amount, global_position + Vector3(0.0, 1.0, 0.0), Vector3.UP, source_position)


## Called by [CombatEncounter] when another guard asks for assistance.
func receive_assistance(position: Vector3) -> void:
	if _dead:
		return
	_machine.hear_stimulus(position)


## Enables or suspends sight and hearing for this guard (see class docs). The
## encounter keeps its guards disengaged while dormant so they stay on their
## patrol loops instead of chasing the player across the rest of the range.
func set_engagement_enabled(enabled: bool) -> void:
	_engagement_enabled = enabled
	if not enabled:
		_sees_player = false
		_distance_to_player = INF


func is_engagement_enabled() -> bool:
	return _engagement_enabled


func _die() -> void:
	_dead = true
	velocity = Vector3.ZERO
	_collision_shape.set_deferred("disabled", true)
	_visual.rotation = Vector3(0.0, _facing_yaw, PI * 0.5)
	_visual.position.y = 0.2
	died.emit(self)


func get_guard_id() -> StringName:
	return guard_id


func get_display_name() -> String:
	return display_name


func get_health() -> float:
	return _health.get_health() if _health != null else 0.0


func get_max_health() -> float:
	return _health.get_max_health() if _health != null else max_health


func get_health_ratio() -> float:
	return _health.get_ratio() if _health != null else 0.0


func is_dead() -> bool:
	return _dead


func get_state_name() -> String:
	return EnemyStateMachine.state_to_name(_machine.current_state)


func is_seeing_player() -> bool:
	return _sees_player


func is_alerted() -> bool:
	return _machine.is_alerted()


func get_shots_fired() -> int:
	return _shots_fired


func get_home_position() -> Vector3:
	return _home_position


func get_last_known_position() -> Vector3:
	return _machine.last_known_position
