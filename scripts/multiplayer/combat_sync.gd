class_name CombatSync
extends Node
## Replicates combat: guard state, encounter status, shot FX and hit
## resolution (Milestone 05).
##
## The host is authoritative for guard AI, hit resolution and the encounter
## lifecycle. Clients run guards and the encounter as inert replicas that
## receive 10 Hz guard snapshots and reliable encounter state. Client shots
## are predicted locally for tracers and the hit marker, but the host resolves
## the authoritative damage from the submitted pellet directions and sprays the
## resulting player-shot FX back to every client; guard shots are forwarded as
## FX-only events so every peer draws the same tracers and hears the gunfire.

var _world: Node3D = null
var _encounter: CombatEncounter = null
var _enemies: Array[EnemyController] = []
## StringName weapon_id -> WeaponData (host-side validation of client shots).
var _weapon_data: Dictionary = {}

var _snapshot_accum: float = 0.0
var _heartbeat_accum: float = 0.0
## Last encounter status code the host broadcast: -1 = never, 0 dormant, 1 active, 2 cleared.
var _last_encounter_state: int = -1


func _ready() -> void:
	for path: String in PlayerCombat.WEAPON_PATHS:
		var data := load(path) as WeaponData
		if data != null:
			_weapon_data[data.weapon_id] = data


# --- World lifecycle -----------------------------------------------------------------

func setup_world(world: Node3D) -> void:
	_world = world
	_encounter = null
	_enemies.clear()
	_snapshot_accum = 0.0
	_heartbeat_accum = 0.0
	_last_encounter_state = -1
	if world == null:
		return
	var encounter_node := get_tree().get_first_node_in_group("combat_encounter") as CombatEncounter
	if encounter_node != null and world.is_ancestor_of(encounter_node):
		_encounter = encounter_node
	if _encounter != null:
		_enemies = _encounter.get_enemies().duplicate()
	else:
		var found: Array[EnemyController] = []
		for node: Node in get_tree().get_nodes_in_group("enemies"):
			var enemy := node as EnemyController
			if enemy != null and world.is_ancestor_of(enemy):
				found.append(enemy)
		found.sort_custom(func(a: EnemyController, b: EnemyController) -> bool:
			return String(a.name) < String(b.name)
		)
		_enemies = found

	if NetworkSession.is_host():
		for i: int in _enemies.size():
			var enemy := _enemies[i]
			if enemy != null and not enemy.shot_fired.is_connected(_on_enemy_shot_fired):
				enemy.shot_fired.connect(_on_enemy_shot_fired.bind(i))
	else:
		if _encounter != null:
			_encounter.set_network_replica(true)
		for enemy: EnemyController in _enemies:
			if enemy != null:
				enemy.set_network_replica(true)


func detach_world() -> void:
	_world = null
	_encounter = null
	_enemies.clear()
	_snapshot_accum = 0.0
	_heartbeat_accum = 0.0
	_last_encounter_state = -1


func reset() -> void:
	detach_world()


## Host: the roster changed; push the encounter state right away so a new
## client converges without waiting for the heartbeat.
func on_roster_updated() -> void:
	if not NetworkSession.is_host() or _world == null or _encounter == null:
		return
	_broadcast_encounter_state()


# --- Accessors -----------------------------------------------------------------------

func get_enemy_by_index(index: int) -> EnemyController:
	if index < 0 or index >= _enemies.size():
		return null
	var enemy := _enemies[index]
	return enemy if is_instance_valid(enemy) else null


func get_enemy_count() -> int:
	return _enemies.size()


# --- Host tick -----------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if _world == null or not NetworkSession.is_online() or not NetworkSession.is_host():
		return
	_snapshot_accum += delta
	if _snapshot_accum >= NetRules.ENEMY_SYNC_INTERVAL:
		_snapshot_accum = 0.0
		for i: int in _enemies.size():
			var enemy := get_enemy_by_index(i)
			if enemy == null:
				continue
			_enemy_snapshot.rpc(i, enemy.global_position, enemy.get_facing_yaw(), enemy.get_health(), enemy.is_dead())

	if _encounter == null:
		return
	_heartbeat_accum += delta
	var status := _current_encounter_code()
	if status != _last_encounter_state or _heartbeat_accum >= NetRules.STATE_HEARTBEAT_INTERVAL:
		_heartbeat_accum = 0.0
		_last_encounter_state = status
		_encounter_state.rpc(status, _encounter.get_alive_count())


func _current_encounter_code() -> int:
	if _encounter == null:
		return 0
	if _encounter.is_cleared():
		return 2
	if _encounter.is_active():
		return 1
	return 0


func _broadcast_encounter_state() -> void:
	if _encounter == null:
		return
	_heartbeat_accum = 0.0
	_last_encounter_state = _current_encounter_code()
	_encounter_state.rpc(_last_encounter_state, _encounter.get_alive_count())


func _on_enemy_shot_fired(origin: Vector3, end: Vector3, hit: bool, index: int) -> void:
	if not NetworkSession.is_host():
		return
	_fx_enemy_shot.rpc(index, origin, end, hit)


# --- Guard / encounter replication (host -> clients) ----------------------------------

@rpc("authority", "call_remote", "unreliable_ordered")
func _enemy_snapshot(index: int, pos: Vector3, facing_yaw: float, health: float, dead: bool) -> void:
	if not NetworkSession.is_client() or _world == null:
		return
	var enemy := get_enemy_by_index(index)
	if enemy != null:
		enemy.apply_network_state(pos, facing_yaw, health, dead)


## [param status_code]: 0 dormant, 1 active, 2 cleared.
@rpc("authority", "call_remote", "reliable")
func _encounter_state(status_code: int, alive: int) -> void:
	if not NetworkSession.is_client() or _world == null or _encounter == null:
		return
	_encounter.apply_network_state(status_code == 1, status_code == 2, alive)


# --- Player shots ---------------------------------------------------------------------

## Client: submits a shot to the host for authoritative hit resolution.
func submit_player_shot(weapon_id: StringName, origin: Vector3, directions: PackedVector3Array) -> void:
	if not NetworkSession.is_client():
		return
	_submit_player_shot.rpc_id(1, weapon_id, origin, directions)


@rpc("any_peer", "call_remote", "reliable")
func _submit_player_shot(weapon_id: StringName, origin: Vector3, directions: PackedVector3Array) -> void:
	if not NetworkSession.is_host() or _world == null:
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender == 1 or not NetworkSession.roster.has(sender):
		return
	var proxy := NetworkSession.players.get_proxy(sender)
	if proxy == null or proxy.is_dead() or proxy.is_driving():
		return
	if not origin.is_finite():
		return
	if origin.distance_to(proxy.global_position) > NetRules.MAX_SHOT_ORIGIN_OFFSET:
		return
	var data := _weapon_data.get(weapon_id) as WeaponData
	if data == null:
		return
	var dirs := NetRules.clamp_pellet_directions(directions, data.pellets)
	if dirs.is_empty():
		return

	var space := _world.get_world_3d().direct_space_state
	var exclude: Array[RID] = [proxy.get_rid()]
	var tracer_end := origin + dirs[0] * data.max_range
	var tracer_hit := false
	for i: int in dirs.size():
		var dir := dirs[i]
		var end := origin + dir * data.max_range
		var query := PhysicsRayQueryParameters3D.create(origin, end, PlayerCombat.HIT_MASK, exclude)
		var result := space.intersect_ray(query)
		if not result.is_empty():
			end = result["position"]
			var collider: Object = result["collider"]
			if collider != null and collider.has_method("receive_hit"):
				var damage := WeaponBallistics.compute_damage(data, origin.distance_to(end))
				var normal: Vector3 = result.get("normal", Vector3.UP)
				collider.call("receive_hit", damage, end, normal, proxy.global_position, true)
		if i == 0:
			tracer_end = end
			tracer_hit = not result.is_empty()

	# Host-local effects: guards hear the shot (proxy as shooter) and draw the
	# tracer; clients get the authoritative FX event.
	EventBus.gunshot_fired.emit(proxy, origin, tracer_end, tracer_hit, PlayerCombat.GUNSHOT_LOUDNESS)
	_fx_player_shot.rpc(sender, origin, tracer_end, tracer_hit)


## Host: broadcasts the host player's own shot FX to every client.
func broadcast_player_shot_fx(shooter_peer: int, origin: Vector3, end: Vector3, hit: bool) -> void:
	if not NetworkSession.is_host():
		return
	_fx_player_shot.rpc(shooter_peer, origin, end, hit)


## Host -> clients: a player fired; draw the tracer and publish the gunshot.
@rpc("authority", "call_remote", "reliable")
func _fx_player_shot(shooter_peer: int, origin: Vector3, end: Vector3, hit: bool) -> void:
	if not NetworkSession.is_client():
		return
	if shooter_peer == NetworkSession.get_local_peer_id():
		return
	var shooter := NetworkSession.players.get_player_node(shooter_peer)
	if shooter == null:
		return
	EventBus.gunshot_fired.emit(shooter, origin, end, hit, PlayerCombat.GUNSHOT_LOUDNESS)


## Host -> clients: a guard fired; draw the tracer (clients' guards are inert).
@rpc("authority", "call_remote", "reliable")
func _fx_enemy_shot(index: int, origin: Vector3, end: Vector3, hit: bool) -> void:
	if not NetworkSession.is_client():
		return
	var enemy := get_enemy_by_index(index)
	if enemy == null:
		return
	EventBus.gunshot_fired.emit(enemy, origin, end, hit, EnemyController.GUNSHOT_LOUDNESS)
