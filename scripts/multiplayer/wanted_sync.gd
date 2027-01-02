class_name WantedSync
extends Node
## Replicates the Milestone 06 wanted level ("Heat") and police response.
##
## The host is authoritative for heat and police AI: the world's
## [WantedDirector] ticks [WantedState] and dispatches [EnemyController]
## officers. This node mirrors that state onto clients:
##
##   * heat: reliable broadcast on change (stars or one whole heat point) plus
##     a 0.5 s heartbeat; clients turn their director into a passive replica
##     ([method WantedDirector.set_network_replica]) and apply the host value;
##   * officers: the host assigns every dispatched officer a stable unit id,
##     broadcasts spawns/despawns (reliable) and 10 Hz snapshots (unreliable
##     ordered); spawns are re-sent on the heartbeat so late joiners converge.
##     Clients spawn inert [code]PoliceOfficerNet_&lt;id&gt;[/code] replicas in
##     the world and feed them [method EnemyController.apply_network_state];
##   * robbery: a client asks the host from the kiosk; the host validates the
##     request against that peer's proxy and commits the crime;
##   * BUSTED: the host shows the banner on every client and tells the owner
##     client of an arrested remote player to respawn at its slot spawn;
##   * client deaths: the owner client reports its alive -> dead transition so
##     the host can clear the shared wanted level;
##   * police gunfire: forwarded as FX-only events so every peer draws the
##     same red tracers and hears the shots.

const POLICE_SCENE: PackedScene = preload("res://scenes/ai/police_officer.tscn")
## Minimum heat change (whole points) before the host re-broadcasts mid-change.
const HEAT_BROADCAST_STEP := 1.0

var _world: Node3D = null
var _director: WantedDirector = null
## Host: unit id -> locally simulated officer instance id (ints only; officers
## can be freed at any time, so they are resolved through [method instance_from_id]).
var _host_units: Dictionary = {}
## Host: officer instance id -> unit id.
var _unit_by_instance: Dictionary = {}
var _next_unit_id: int = 0
var _last_broadcast_heat: float = -1.0
var _last_broadcast_stars: int = -1
var _heartbeat_accum: float = 0.0
var _snapshot_accum: float = 0.0
## Client: unit id -> replicated EnemyController.
var _replicas: Dictionary = {}
## Client: last seen local player dead flag for death reporting.
var _local_was_dead: bool = false


# --- World lifecycle -----------------------------------------------------------------

func setup_world(world: Node3D) -> void:
	detach_world()
	_world = world
	if world == null:
		return
	var node := get_tree().get_first_node_in_group("wanted_director") as WantedDirector
	if node != null and world.is_ancestor_of(node):
		_director = node
	if _director == null:
		return
	if NetworkSession.is_client():
		_director.set_network_replica(true)
		_local_was_dead = false


func detach_world() -> void:
	_world = null
	_director = null
	_host_units.clear()
	_unit_by_instance.clear()
	_next_unit_id = 0
	_last_broadcast_heat = -1.0
	_last_broadcast_stars = -1
	_heartbeat_accum = 0.0
	_snapshot_accum = 0.0
	_replicas.clear()
	_local_was_dead = false


func reset() -> void:
	detach_world()


## Host: the roster changed (a client joined/left); re-push heat and officer
## spawns right away so a new client converges without waiting for the
## heartbeat (the client may still have been loading when the last tick ran).
func on_roster_updated() -> void:
	if not NetworkSession.is_host() or _world == null or _director == null:
		return
	_broadcast_state(true)


# --- Accessors -----------------------------------------------------------------------

## Client: replicated officers (valid instances only).
func get_replicas() -> Array[EnemyController]:
	var result: Array[EnemyController] = []
	for unit_id: int in _replicas.keys():
		var officer := _replicas[unit_id] as EnemyController
		if officer != null and is_instance_valid(officer):
			result.append(officer)
		else:
			_replicas.erase(unit_id)
	return result


func get_officer_count() -> int:
	if NetworkSession.is_client():
		return get_replicas().size()
	if _director != null and is_instance_valid(_director):
		return _director.get_officer_count()
	return _host_units.size()


func get_alive_officer_count() -> int:
	if NetworkSession.is_client():
		var alive := 0
		for officer: EnemyController in get_replicas():
			if not officer.is_dead():
				alive += 1
		return alive
	if _director != null and is_instance_valid(_director):
		return _director.get_alive_officer_count()
	return 0


func get_director() -> WantedDirector:
	return _director if _director != null and is_instance_valid(_director) else null


# --- Tick ----------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if _world == null or not is_instance_valid(_world) or not NetworkSession.is_online():
		return
	if _director == null or not is_instance_valid(_director):
		return
	if NetworkSession.is_host():
		_host_tick(delta)
	elif NetworkSession.is_client():
		_client_tick()


## Host: discovers newly dispatched or withdrawn officers, streams 10 Hz
## snapshots and broadcasts the wanted heat.
func _host_tick(delta: float) -> void:
	_sync_host_units()
	_snapshot_accum += delta
	if _snapshot_accum >= NetRules.ENEMY_SYNC_INTERVAL:
		_snapshot_accum = 0.0
		for unit_id: int in _host_units.keys():
			var officer := _officer_for_unit(unit_id)
			if officer == null:
				continue
			_police_snapshot.rpc(
				unit_id, officer.global_position, officer.get_facing_yaw(),
				officer.get_health(), officer.is_dead()
			)
	_heartbeat_accum += delta
	if _heartbeat_accum >= NetRules.STATE_HEARTBEAT_INTERVAL:
		# State push plus every live officer spawn so late joiners converge.
		_broadcast_state(true)
		return
	var heat := _director.get_heat()
	var stars := _director.get_stars()
	var wanted := _director.is_wanted()
	var last_wanted := _last_broadcast_heat > 0.0
	if wanted != last_wanted or stars != _last_broadcast_stars or absf(heat - _last_broadcast_heat) >= HEAT_BROADCAST_STEP:
		_last_broadcast_heat = heat
		_last_broadcast_stars = stars
		_heartbeat_accum = 0.0
		_wanted_state.rpc(heat)


## Host: reliable state push (heat + every current officer spawn so a client
## that missed a spawn while loading converges). Also resets the heartbeat.
func _broadcast_state(resend_spawns: bool) -> void:
	if _director == null:
		return
	_heartbeat_accum = 0.0
	_last_broadcast_heat = _director.get_heat()
	_last_broadcast_stars = _director.get_stars()
	_wanted_state.rpc(_last_broadcast_heat)
	if not resend_spawns:
		return
	for unit_id: int in _host_units.keys():
		var officer := _officer_for_unit(unit_id)
		if officer == null:
			continue
		_police_spawn.rpc(
			unit_id, officer.global_position, officer.get_facing_yaw(), officer.get_health()
		)


## Host: resolves a synced unit id to its live officer, or null once the
## officer has been freed (withdrawn, despawned or the world changed).
func _officer_for_unit(unit_id: int) -> EnemyController:
	var iid := int(_host_units.get(unit_id, 0))
	if iid == 0:
		return null
	var object := instance_from_id(iid)
	if object == null or not is_instance_valid(object):
		return null
	return object as EnemyController


## Host: assigns unit ids to new officers, sends spawns, removes gone ones.
func _sync_host_units() -> void:
	var current: Dictionary = {}
	for officer: EnemyController in _director.get_active_officers():
		if officer == null or not is_instance_valid(officer):
			continue
		var iid := officer.get_instance_id()
		current[iid] = true
		if _unit_by_instance.has(iid):
			continue
		_next_unit_id += 1
		var unit_id := _next_unit_id
		_unit_by_instance[iid] = unit_id
		_host_units[unit_id] = iid
		if not officer.shot_fired.is_connected(_on_officer_shot_fired):
			officer.shot_fired.connect(_on_officer_shot_fired.bind(unit_id))
		_police_spawn.rpc(unit_id, officer.global_position, officer.get_facing_yaw(), officer.get_health())
	for unit_id: int in _host_units.keys():
		var iid := int(_host_units[unit_id])
		if current.has(iid):
			continue
		_unit_by_instance.erase(iid)
		_host_units.erase(unit_id)
		_police_despawn.rpc(unit_id)


## Client: reports the local player's alive -> dead transition once per death.
func _client_tick() -> void:
	if _local_was_dead:
		# Wait for the respawn before arming the next report.
		var current := NetworkSession.get_local_player()
		# The local player may be temporarily null while the world swaps; the
		# next tick re-evaluates is_dead().
		if current == null or not current.is_dead():
			_local_was_dead = false
		return
	var local := NetworkSession.get_local_player()
	if local == null:
		return
	if local.is_dead():
		_local_was_dead = true
		_report_local_death.rpc_id(1)


# --- RPCs: host -> clients -------------------------------------------------------------

@rpc("authority", "call_remote", "reliable")
func _wanted_state(heat: float) -> void:
	if not NetworkSession.is_client() or _director == null or not is_instance_valid(_director):
		return
	_director.apply_remote_heat(heat)


@rpc("authority", "call_remote", "reliable")
func _police_spawn(unit_id: int, pos: Vector3, facing_yaw: float, health: float) -> void:
	if not NetworkSession.is_client() or _world == null or not is_instance_valid(_world):
		return
	if _replicas.has(unit_id):
		var existing := _replicas[unit_id] as EnemyController
		if existing != null and is_instance_valid(existing):
			existing.apply_network_state(pos, facing_yaw, health, existing.is_dead())
		else:
			_replicas.erase(unit_id)
		return
	if not pos.is_finite() or not is_finite(facing_yaw):
		return
	var officer := POLICE_SCENE.instantiate() as EnemyController
	if officer == null:
		return
	officer.name = "PoliceOfficerNet_%d" % unit_id
	_world.add_child(officer)
	officer.global_position = pos
	officer.set_network_replica(true)
	officer.apply_network_state(pos, facing_yaw, health, false)
	_replicas[unit_id] = officer


@rpc("authority", "call_remote", "reliable")
func _police_despawn(unit_id: int) -> void:
	if not NetworkSession.is_client():
		return
	var officer := _replicas.get(unit_id) as EnemyController
	_replicas.erase(unit_id)
	if officer != null and is_instance_valid(officer):
		officer.queue_free()


@rpc("authority", "call_remote", "unreliable_ordered")
func _police_snapshot(unit_id: int, pos: Vector3, facing_yaw: float, health: float, dead: bool) -> void:
	if not NetworkSession.is_client():
		return
	var officer := _replicas.get(unit_id) as EnemyController
	if officer != null and is_instance_valid(officer):
		officer.apply_network_state(pos, facing_yaw, health, dead)


@rpc("authority", "call_remote", "reliable")
func _fx_police_shot(unit_id: int, origin: Vector3, end: Vector3, hit: bool) -> void:
	if not NetworkSession.is_client():
		return
	var officer := _replicas.get(unit_id) as EnemyController
	if officer == null or not is_instance_valid(officer):
		return
	EventBus.gunshot_fired.emit(officer, origin, end, hit, EnemyController.GUNSHOT_LOUDNESS)


@rpc("authority", "call_remote", "reliable")
func _busted_banner() -> void:
	if not NetworkSession.is_client():
		return
	if _director != null and is_instance_valid(_director):
		_director.show_busted_banner()


@rpc("authority", "call_remote", "reliable")
func _player_busted() -> void:
	if not NetworkSession.is_client():
		return
	var local := NetworkSession.get_local_player()
	if local != null:
		local.apply_busted()


# --- RPCs: client -> host --------------------------------------------------------------

## Client: asks the host to commit the kiosk robbery. The host checks that the
## sender's proxy is alive, on foot and near the kiosk.
func request_robbery() -> void:
	if not NetworkSession.is_client():
		return
	_request_robbery.rpc_id(1)


@rpc("any_peer", "call_remote", "reliable")
func _request_robbery() -> void:
	if not NetworkSession.is_host() or _world == null or _director == null:
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender == 1 or not NetworkSession.roster.has(sender):
		return
	var proxy := NetworkSession.players.get_proxy(sender)
	if proxy == null:
		return
	_director.host_request_robbery(proxy)


## Host: the owner client reports its local player died; clear the shared
## wanted level (death clears heat, same as the host/solo local player).
@rpc("any_peer", "call_remote", "reliable")
func _report_local_death() -> void:
	if not NetworkSession.is_host() or _director == null:
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender == 1 or not NetworkSession.roster.has(sender):
		return
	if NetworkSession.players.get_proxy(sender) == null:
		return
	_director.host_clear_wanted()


# --- Host plumbing ---------------------------------------------------------------------

## Host: a remote player was BUSTED. Every client shows the banner; the owner
## client respawns at its slot spawn (arranged by [WantedDirector]).
func notify_player_busted(peer_id: int) -> void:
	if not NetworkSession.is_host() or peer_id <= 1:
		return
	_busted_banner.rpc()
	_player_busted.rpc_id(peer_id)


func _on_officer_shot_fired(origin: Vector3, end: Vector3, hit: bool, unit_id: int) -> void:
	if not NetworkSession.is_host():
		return
	_fx_police_shot.rpc(unit_id, origin, end, hit)
