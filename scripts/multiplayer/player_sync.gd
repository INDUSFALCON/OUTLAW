class_name PlayerSync
extends Node
## Replicates player state between the host and clients (Milestone 05).
##
## Every peer owns its own player's locomotion, health pool and ammo: the
## local player both simulates and sends its state at 20 Hz. Clients send
## state to the host, which applies it to that peer's proxy and relays it to
## the other clients; the host relays its own state to every client. Remote
## bodies are non-authoritative [PlayerController] proxies (see
## [method PlayerController.configure_remote]) that interpolate toward the
## latest snapshot.
##
## Damage decided by the host (guard hitscan) is routed to the owner client
## with a reliable RPC; the proxy itself never loses health locally.

const PLAYER_SCENE: PackedScene = preload("res://scenes/player/player.tscn")
## Snapshot position differences beyond this snap instead of interpolating.
const PROXY_SNAP_DISTANCE := 8.0

var _world: Node3D = null
var _local_player: PlayerController = null
## remote peer id (int) -> proxy PlayerController (node name RemotePlayer_<id>)
var _proxies: Dictionary = {}
var _send_accum: float = 0.0


# --- World lifecycle ---------------------------------------------------------------

## Binds the sync module to a freshly loaded world: the scene's Player node is
## the local player, moved to this peer's slot spawn, and proxies are created
## for every other peer already in the roster.
func setup_world(world: Node3D) -> void:
	_world = world
	_local_player = world.get_node_or_null("Player") as PlayerController if world != null else null
	_proxies.clear()
	_send_accum = 0.0
	if _local_player == null:
		push_warning("PlayerSync: world has no Player node; co-op player sync disabled.")
		return
	_local_player.apply_network_spawn(NetRules.spawn_position(NetworkSession.get_local_slot()))
	sync_roster()


## Called by NetworkSession after the world is about to be freed.
func detach_world() -> void:
	_proxies.clear()
	_world = null
	_local_player = null
	_send_accum = 0.0


## Full reset after the session closes.
func reset() -> void:
	detach_world()


## Reconciles proxies with the current roster: spawns missing ones, removes
## any whose peer left.
func sync_roster() -> void:
	if _world == null or not is_instance_valid(_world):
		return
	var local_id := NetworkSession.get_local_peer_id()
	var desired: Array[int] = []
	for peer_id: int in NetworkSession.get_peer_ids_sorted():
		if peer_id != local_id:
			desired.append(peer_id)
	for peer_id: int in _proxies.keys():
		if not desired.has(peer_id):
			var old := _proxies[peer_id] as PlayerController
			_proxies.erase(peer_id)
			if is_instance_valid(old):
				old.queue_free()
	for peer_id: int in desired:
		if _proxies.has(peer_id):
			continue
		var proxy := PLAYER_SCENE.instantiate() as PlayerController
		if proxy == null:
			continue
		proxy.name = "RemotePlayer_%d" % peer_id
		proxy.configure_remote(peer_id)
		_world.add_child(proxy)
		var info: Variant = NetworkSession.roster.get(peer_id, null)
		var slot := int(info["slot"]) if info is Dictionary else 0
		proxy.global_position = NetRules.spawn_position(slot)
		_proxies[peer_id] = proxy


func on_roster_updated() -> void:
	if _world != null and is_instance_valid(_world):
		sync_roster()


## Host: the peer disconnected; its proxy is removed here (vehicles driven by
## that peer are released first by [method VehicleSync.on_peer_left]).
func on_peer_left(peer_id: int) -> void:
	var proxy := _proxies.get(peer_id) as PlayerController
	_proxies.erase(peer_id)
	if is_instance_valid(proxy):
		proxy.queue_free()


# --- Accessors -----------------------------------------------------------------------

func get_local_player() -> PlayerController:
	return _local_player if _local_player != null and is_instance_valid(_local_player) else null


func get_proxy(peer_id: int) -> PlayerController:
	var proxy := _proxies.get(peer_id) as PlayerController
	return proxy if proxy != null and is_instance_valid(proxy) else null


## Player node for [param peer_id]: the local player for our own peer, or the
## remote proxy otherwise.
func get_player_node(peer_id: int) -> PlayerController:
	if peer_id == NetworkSession.get_local_peer_id():
		return get_local_player()
	return get_proxy(peer_id)


func peer_id_of_node(node: Node) -> int:
	if node == null:
		return 0
	if node == _local_player:
		return NetworkSession.get_local_peer_id()
	for peer_id: int in _proxies.keys():
		if _proxies[peer_id] == node:
			return peer_id
	return 0


func get_proxy_count() -> int:
	return _proxies.size()


func get_world() -> Node3D:
	return _world if _world != null and is_instance_valid(_world) else null


# --- 20 Hz state replication ----------------------------------------------------------

func _physics_process(delta: float) -> void:
	if _world == null or not NetworkSession.is_online():
		return
	if _local_player == null or not is_instance_valid(_local_player):
		return
	_send_accum += delta
	if _send_accum < NetRules.PLAYER_SYNC_INTERVAL:
		return
	_send_accum = 0.0

	var pos := _local_player.global_position
	var vehicle_index := -1
	if _local_player.is_driving():
		vehicle_index = NetworkSession.vehicles.get_local_driving_index()
		if vehicle_index >= 0:
			var vehicle := NetworkSession.vehicles.get_vehicle_by_index(vehicle_index)
			if vehicle != null:
				pos = vehicle.get_driver_seat_world()
	var vel := _local_player.velocity
	var visual_yaw := _local_player.get_visual_yaw()
	var flags := NetRules.pack_flags(
		_local_player.is_dead(),
		_local_player.is_driving(),
		_local_player.is_aiming(),
		_local_player.get_horizontal_speed() > 0.5,
		_local_player.is_sprinting()
	)
	var health := _local_player.get_health()

	if NetworkSession.is_client():
		_submit_state.rpc_id(1, pos, vel, visual_yaw, flags, vehicle_index, health)
	else:
		# The host is the RPC authority, so a plain broadcast reaches clients.
		_relay_state.rpc(1, pos, vel, visual_yaw, flags, vehicle_index, health)


## Client -> host: this client's authoritative state for its own player.
@rpc("any_peer", "call_remote", "unreliable_ordered")
func _submit_state(pos: Vector3, vel: Vector3, visual_yaw: float, flags: int, vehicle_index: int, health: float) -> void:
	if not NetworkSession.is_host() or _world == null:
		return
	var sender := multiplayer.get_remote_sender_id()
	if not NetworkSession.roster.has(sender):
		return
	if not pos.is_finite() or not vel.is_finite() or not is_finite(visual_yaw):
		return
	_apply_to_proxy(sender, pos, vel, visual_yaw, flags, vehicle_index, health)
	for peer_id: int in NetworkSession.get_peer_ids_sorted():
		if peer_id == 1 or peer_id == sender:
			continue
		if multiplayer.get_peers().has(peer_id):
			_relay_state.rpc_id(peer_id, sender, pos, vel, visual_yaw, flags, vehicle_index, health)


## Host -> clients: state of [param peer_id]'s player (host itself is peer 1).
@rpc("authority", "call_remote", "unreliable_ordered")
func _relay_state(peer_id: int, pos: Vector3, vel: Vector3, visual_yaw: float, flags: int, vehicle_index: int, health: float) -> void:
	if not NetworkSession.is_client() or _world == null:
		return
	_apply_to_proxy(peer_id, pos, vel, visual_yaw, flags, vehicle_index, health)


func _apply_to_proxy(peer_id: int, pos: Vector3, vel: Vector3, visual_yaw: float, flags: int, vehicle_index: int, health: float) -> void:
	var proxy := get_proxy(peer_id)
	if proxy == null:
		return
	proxy.apply_remote_state(pos, vel, visual_yaw, flags, vehicle_index, health)


# --- Damage routing ------------------------------------------------------------------

## Host -> owner client: applies damage the host resolved against the proxy.
@rpc("authority", "call_remote", "reliable")
func _receive_damage(amount: float, source: Vector3) -> void:
	if not NetworkSession.is_client():
		return
	var local := get_local_player()
	if local == null:
		return
	local.apply_damage(amount, source)


## Host-side entry point for a proxy hit: forwards the hit to the owner client,
## which applies it to its own health pool and replicates the result.
func route_damage_to_owner(peer_id: int, amount: float, source: Vector3) -> void:
	if not NetworkSession.is_host() or peer_id == 1 or amount <= 0.0:
		return
	if not NetworkSession.roster.has(peer_id):
		return
	if not source.is_finite():
		source = Vector3.ZERO
	_receive_damage.rpc_id(peer_id, amount, source)
