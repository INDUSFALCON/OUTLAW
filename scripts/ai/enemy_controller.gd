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
## Police officers join the "police" group instead of "enemies" and are
## dispatched by [WantedDirector] with the blue police scene materials.
@export var is_police: bool = false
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
var _killed_by_player: bool = false
var _rng := RandomNumberGenerator.new()
# --- Network replica (co-op client) -------------------------------------------
var _network_replica: bool = false
var _replica_target_position: Vector3 = Vector3.ZERO
var _replica_target_yaw: float = 0.0
var _replica_has_target: bool = false


func _ready() -> void:
	if is_police:
		add_to_group("police")
	else:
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
	if _player != null and not is_instance_valid(_player):
		_player = null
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
	# Co-op: every living, on-foot player in the group is a candidate; the
	# nearest one inside the cone with clear line of sight becomes the target.
	var best: PlayerController = null
	var best_distance := INF
	for node: Node in get_tree().get_nodes_in_group("player"):
		var candidate := node as PlayerController
		if candidate == null or candidate.is_dead() or candidate.is_driving():
			continue
		var distance := global_position.distance_to(candidate.global_position)
		if distance > vision_range or distance >= best_distance:
			continue
		if not _has_line_of_sight(candidate):
			continue
		best = candidate
		best_distance = distance
	if best == null:
		return
	_player = best
	_sees_player = true
	_distance_to_player = best_distance
	_machine.notify_seen(best.global_position)


## Vision cone check plus the world-only line-of-sight ray to [param candidate].
func _has_line_of_sight(candidate: PlayerController) -> bool:
	var eye := global_position + Vector3(0.0, 1.55, 0.0)
	var target := candidate.global_position + Vector3(0.0, 1.0, 0.0)
	var flat := Vector3(target.x - eye.x, 0.0, target.z - eye.z)
	var distance := global_position.distance_to(candidate.global_position)
	if flat.length_squared() > 0.0001 and distance > close_awareness_radius:
		var forward := Basis(Vector3.UP, _facing_yaw) * Vector3.FORWARD
		if forward.dot(flat.normalized()) < cos(deg_to_rad(vision_half_angle_deg)):
			return false
	var query := PhysicsRayQueryParameters3D.create(eye, target, VISION_MASK, [get_rid()])
	var result := get_world_3d().direct_space_state.intersect_ray(query)
	return result.is_empty()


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
		if collider is PlayerController:
			var victim := collider as PlayerController
			victim.apply_damage(fire_damage, global_position)
			hit_player = victim == _player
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


# --- Network replica (co-op client) --------------------------------------------

## Replica tick: glide toward the latest host snapshot; the vision cone and
## facing follow the replicated yaw so the pose matches the host.
func _process(delta: float) -> void:
	if not _network_replica or not _replica_has_target:
		return
	var weight := 1.0 - exp(-16.0 * delta)
	if global_position.distance_to(_replica_target_position) > 6.0:
		global_position = _replica_target_position
	else:
		global_position = global_position.lerp(_replica_target_position, weight)
	if not _dead:
		_facing_yaw = lerp_angle(_facing_yaw, _replica_target_yaw, weight)
		_visual.rotation.y = _facing_yaw
		_visual.position.y = 0.0


## Turns this guard into an inert copy of the host's guard: hearing is
## disconnected, physics is off and [method apply_network_state] drives it.
func set_network_replica(enabled: bool) -> void:
	_network_replica = enabled
	if enabled:
		if EventBus.gunshot_fired.is_connected(_on_gunshot_fired):
			EventBus.gunshot_fired.disconnect(_on_gunshot_fired)
		_replica_has_target = false
		set_physics_process(false)
	else:
		set_physics_process(true)


func is_network_replica() -> bool:
	return _network_replica


## Client: applies one 10 Hz host snapshot. Position/facing are interpolated in
## [method _process]; a replicated death snaps to the regular dead pose.
func apply_network_state(pos: Vector3, facing_yaw: float, health: float, dead: bool) -> void:
	if not _network_replica or not pos.is_finite() or not is_finite(facing_yaw):
		return
	if _health != null:
		_health.sync_health(health)
	_replica_target_position = pos
	_replica_target_yaw = facing_yaw
	if not _replica_has_target:
		_replica_has_target = true
		global_position = pos
		_facing_yaw = facing_yaw
		if not dead:
			_visual.rotation.y = facing_yaw
	if dead:
		if not _dead:
			_dead = true
			velocity = Vector3.ZERO
			_collision_shape.set_deferred("disabled", true)
		_facing_yaw = facing_yaw
		_apply_dead_pose(facing_yaw)


func _apply_dead_pose(yaw: float) -> void:
	_visual.rotation = Vector3(0.0, yaw, PI * 0.5)
	_visual.position.y = 0.2


# --- Damage and public interface ------------------------------------------------

## Bullet hit entry point used by [PlayerCombat]. Returns true if damage landed.
## [param from_player] marks player-caused damage so [WantedDirector] can tell
## whether a kill counts toward the wanted level.
func receive_hit(damage: float, _hit_position: Vector3, _hit_normal: Vector3, source_position: Vector3 = Vector3.ZERO, from_player: bool = false) -> bool:
	if _dead or damage <= 0.0 or _health == null:
		return false
	var applied := _health.apply_damage(damage)
	if applied <= 0.0:
		return false
	if from_player:
		_killed_by_player = true
	_machine.take_damage(source_position)
	damaged.emit(applied, _health.get_health())
	if _health.is_dead():
		_die()
	return true


## Direct damage helper (tests, staged captures, future explosions).
func apply_damage(amount: float, source_position: Vector3 = Vector3.ZERO, from_player: bool = false) -> bool:
	return receive_hit(amount, global_position + Vector3(0.0, 1.0, 0.0), Vector3.UP, source_position, from_player)


## True when the killing (or any) damage came from a player weapon.
func was_killed_by_player() -> bool:
	return _killed_by_player


func is_police_officer() -> bool:
	return is_police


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
	_apply_dead_pose(_facing_yaw)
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


func get_facing_yaw() -> float:
	return _facing_yaw
