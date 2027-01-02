extends Node
## Autoload "NetworkSession": LAN session lifecycle for the three-player co-op
## prototype (Godot high-level multiplayer over ENet; no new dependency).
##
## One peer hosts (peer id 1, slot 0) and up to two clients join. The host
## owns the roster, the guard AI, vehicle physics, combat resolution and the
## wanted level; the child sync nodes ([PlayerSync], [VehicleSync],
## [CombatSync], [WantedSync]) carry the gameplay RPCs under fixed paths so
## every peer addresses the same nodes.
##
## Flow:
##   host:  host_game() -> Main loads the world -> attach_world() -> client
##          hellos are answered with a roster sync and _start_session.
##   join:  join_game() -> _hello -> roster sync + _start_session -> Main loads
##          the world -> attach_world().
## Solo play never calls into this node: is_online() stays false and every
## existing single-player path is unchanged.

## Emitted on a client when the host accepts it and the world should load.
signal session_started(world_key: String, slot: int)
## Emitted whenever a session ends, locally or remotely, with a reason (empty
## for a local, deliberate shutdown).
signal session_ended(reason: String)
## Emitted on the joining client when the connection is refused or times out.
signal join_failed(reason: String)
signal roster_changed

enum Mode { OFFLINE, JOINING, HOST, CLIENT }

const JOIN_TIMEOUT_SEC := 6.0
## Rejected peers are disconnected after this delay so the reliable rejection
## message has time to reach them first.
const REJECT_DISCONNECT_DELAY := 0.25
## Seconds the host keeps its transport open after queueing the deliberate
## [_host_closed] RPCs, so ENet flushes the reliable notice before the socket
## closes. A frame count is too short at high frame rates (headless runs can
## exceed 1000 fps), which let the transport disconnect race the RPC.
const CLOSE_FLUSH_SECONDS := 0.25

var mode: Mode = Mode.OFFLINE
## peer_id (int) -> {"slot": int, "name": String}
var roster: Dictionary = {}
var world_key: String = ""
var local_slot: int = -1

var players: PlayerSync
var vehicles: VehicleSync
var combat: CombatSync
var wanted: WantedSync

var _pending_name: String = ""
var _pending_address: String = ""
var _pending_port: int = 0
var _join_elapsed: float = 0.0
var _host_world_ready: bool = false
## peer_id -> seconds left before the rejected peer is disconnected.
var _pending_kicks: Dictionary = {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	players = PlayerSync.new()
	players.name = "Players"
	add_child(players)
	vehicles = VehicleSync.new()
	vehicles.name = "Vehicles"
	add_child(vehicles)
	combat = CombatSync.new()
	combat.name = "Combat"
	add_child(combat)
	wanted = WantedSync.new()
	wanted.name = "Wanted"
	add_child(wanted)

	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)
	roster_changed.connect(_on_roster_changed)


func _process(delta: float) -> void:
	if mode == Mode.JOINING:
		_join_elapsed += delta
		if _join_elapsed >= JOIN_TIMEOUT_SEC:
			_abort_join("Connection timed out.")
	if not _pending_kicks.is_empty():
		for peer_id: int in _pending_kicks.keys():
			_pending_kicks[peer_id] = float(_pending_kicks[peer_id]) - delta
			if float(_pending_kicks[peer_id]) <= 0.0:
				_pending_kicks.erase(peer_id)
				_disconnect_peer(peer_id)


# --- Public API -----------------------------------------------------------------

## Opens a LAN session on [param port] and reserves slot 0 for the local host.
## Returns OK or an error from ENet (for example the port is already in use).
func host_game(port: int, player_name: String, key: String = "test_range") -> Error:
	if mode != Mode.OFFLINE:
		return ERR_ALREADY_IN_USE
	if not NetRules.is_valid_port(port) or key.is_empty():
		return ERR_INVALID_PARAMETER
	var peer := ENetMultiplayerPeer.new()
	# The transport allows MAX_PLAYERS client connections so a fourth joiner
	# reaches the roster check and gets a clean "session is full" rejection
	# instead of an opaque transport failure.
	var err := peer.create_server(port, NetRules.MAX_PLAYERS)
	if err != OK:
		return err
	multiplayer.multiplayer_peer = peer
	mode = Mode.HOST
	world_key = key
	local_slot = 0
	roster = {1: {"slot": 0, "name": NetRules.sanitize_player_name(player_name)}}
	_host_world_ready = false
	_pending_kicks.clear()
	roster_changed.emit()
	return OK


## Starts connecting to [param address]:[param port]. Connection progress is
## reported through [signal session_started] / [signal join_failed].
func join_game(address: String, port: int, player_name: String) -> Error:
	if mode != Mode.OFFLINE:
		return ERR_ALREADY_IN_USE
	if not NetRules.is_valid_address(address) or not NetRules.is_valid_port(port):
		return ERR_INVALID_PARAMETER
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(address.strip_edges(), port)
	if err != OK:
		return err
	multiplayer.multiplayer_peer = peer
	mode = Mode.JOINING
	_pending_name = NetRules.sanitize_player_name(player_name)
	_pending_address = address.strip_edges()
	_pending_port = port
	_join_elapsed = 0.0
	return OK


## Called by Main once the gameplay world is in the tree and gameplay sync can
## begin. On the host this also starts every client that is already connected.
func attach_world(world: Node3D) -> void:
	if not is_online() or world == null:
		return
	players.setup_world(world)
	vehicles.setup_world(world)
	combat.setup_world(world)
	wanted.setup_world(world)
	if mode == Mode.HOST:
		_host_world_ready = true
		var connected := multiplayer.get_peers()
		for peer_id: int in roster.keys():
			if peer_id == 1:
				continue
			if connected.has(peer_id):
				_start_session.rpc_id(peer_id, world_key, int(roster[peer_id]["slot"]), roster)


## Called by Main before the world is freed (leaving to menu, re-entering).
func detach_world() -> void:
	players.detach_world()
	vehicles.detach_world()
	combat.detach_world()
	wanted.detach_world()
	_host_world_ready = false


## Closes the session (host notifies clients first) and resets all state.
## Emits [signal session_ended] with an empty reason.
func end_session() -> void:
	if mode == Mode.OFFLINE and not is_joining():
		return
	var was_host := mode == Mode.HOST
	var notified_peers := false
	detach_world()
	if was_host and multiplayer.multiplayer_peer != null:
		for peer_id: int in roster.keys():
			if peer_id != 1 and multiplayer.get_peers().has(peer_id):
				_host_closed.rpc_id(peer_id, "Host ended the session.")
				notified_peers = true
	if notified_peers:
		# Closing ENet in the same call can drop the reliable RPCs before they
		# are flushed; keep the transport alive a couple of frames first.
		_close_peer_after_flush(multiplayer.multiplayer_peer)
	else:
		_close_peer()
	mode = Mode.OFFLINE
	roster.clear()
	local_slot = -1
	world_key = ""
	_pending_kicks.clear()
	players.reset()
	vehicles.reset()
	combat.reset()
	wanted.reset()
	roster_changed.emit()
	session_ended.emit("")


func is_online() -> bool:
	return mode == Mode.HOST or mode == Mode.CLIENT


func is_host() -> bool:
	return mode == Mode.HOST


func is_client() -> bool:
	return mode == Mode.CLIENT


func is_joining() -> bool:
	return mode == Mode.JOINING


func get_local_peer_id() -> int:
	if mode == Mode.OFFLINE or mode == Mode.JOINING:
		return 0
	return multiplayer.get_unique_id()


func get_mode_name() -> String:
	match mode:
		Mode.HOST:
			return "HOST"
		Mode.CLIENT:
			return "CLIENT"
		Mode.JOINING:
			return "JOINING"
	return "OFFLINE"


## Local player's slot, or 0 when offline.
func get_local_slot() -> int:
	return local_slot if local_slot >= 0 else 0


func get_local_name() -> String:
	if not is_online():
		return ""
	var info: Variant = roster.get(get_local_peer_id(), null)
	return str(info["name"]) if info is Dictionary else ""


func get_local_player() -> PlayerController:
	if not is_online():
		return null
	return players.get_local_player()


func get_peer_ids_sorted() -> Array[int]:
	var ids: Array[int] = []
	for peer_id: int in roster.keys():
		ids.append(peer_id)
	ids.sort()
	return ids


## Player names in slot order (ALPHA / BRAVO / CHARLIE), so HUD and debug
## readouts stay stable even though ENet client peer ids are random.
func get_roster_names() -> PackedStringArray:
	var entries: Array = []
	for peer_id: int in roster.keys():
		var info: Variant = roster[peer_id]
		if info is Dictionary:
			entries.append({"slot": int(info["slot"]), "name": str(info["name"])})
	entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["slot"]) < int(b["slot"]))
	var names := PackedStringArray()
	for entry: Dictionary in entries:
		names.append(str(entry["name"]))
	return names


# --- Session protocol RPCs --------------------------------------------------------

## Client -> host: first message after the transport connects. The host assigns
## a slot and answers with a roster sync (and _start_session when the world is
## already running).
@rpc("any_peer", "call_remote", "reliable")
func _hello(player_name: String, protocol: int) -> void:
	if mode != Mode.HOST:
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender <= 0 or roster.has(sender):
		return
	if protocol != NetRules.PROTOCOL_VERSION:
		_reject_peer(sender, "Protocol mismatch — host is running a different build.")
		return
	var occupied: Array[int] = []
	for info: Variant in roster.values():
		if info is Dictionary:
			occupied.append(int(info["slot"]))
	var slot := NetRules.next_free_slot(occupied)
	if roster.size() >= NetRules.MAX_PLAYERS or slot < 0:
		_reject_peer(sender, "Session is full (%d players max)." % NetRules.MAX_PLAYERS)
		return
	roster[sender] = {"slot": slot, "name": NetRules.sanitize_player_name(player_name)}
	roster_changed.emit()
	_broadcast_roster()
	if _host_world_ready and is_instance_valid(players.get_world()):
		_start_session.rpc_id(sender, world_key, slot, roster)


## Host -> client: the authoritative roster after every join/leave. A joining
## client (mode JOINING, not online yet) keeps the roster too: its first
## snapshot can arrive before [_start_session] is processed.
@rpc("authority", "call_remote", "reliable")
func _roster_sync(new_roster: Dictionary) -> void:
	if not is_online() and not is_joining():
		return
	roster = new_roster.duplicate(true)
	roster_changed.emit()


## Host -> accepted client: start loading the session's world. Carries the
## roster so the client has it even if the earlier _roster_sync was dropped
## while it was still in JOINING mode.
@rpc("authority", "call_remote", "reliable")
func _start_session(key: String, slot: int, new_roster: Dictionary) -> void:
	if mode != Mode.JOINING:
		return
	roster = new_roster.duplicate(true)
	world_key = key
	local_slot = slot
	mode = Mode.CLIENT
	_join_elapsed = 0.0
	session_started.emit(world_key, slot)


## Host -> rejected client: explains why the join did not succeed.
@rpc("authority", "call_remote", "reliable")
func _join_rejected(reason: String) -> void:
	if mode != Mode.JOINING:
		return
	_close_peer()
	mode = Mode.OFFLINE
	_pending_kicks.clear()
	join_failed.emit(reason)


## Host -> client: deliberate shutdown with a human-readable reason.
@rpc("authority", "call_remote", "reliable")
func _host_closed(reason: String) -> void:
	if not is_online() and not is_joining():
		return
	_close_peer()
	_drop_to_offline()
	session_ended.emit(reason if not reason.is_empty() else "Host ended the session.")


# --- Transport signal handlers ----------------------------------------------------

func _on_peer_connected(_peer_id: int) -> void:
	# Host: wait for _hello before touching the roster. Client: nothing.
	pass


func _on_peer_disconnected(peer_id: int) -> void:
	if mode != Mode.HOST:
		return
	_pending_kicks.erase(peer_id)
	if not roster.has(peer_id):
		return
	roster.erase(peer_id)
	# Release gameplay state owned by the departed peer before the roster
	# broadcast so proxies and vehicles are already consistent everywhere.
	vehicles.on_peer_left(peer_id)
	players.on_peer_left(peer_id)
	roster_changed.emit()
	_broadcast_roster()


func _on_connected_to_server() -> void:
	if mode != Mode.JOINING:
		return
	_hello.rpc_id(1, _pending_name, NetRules.PROTOCOL_VERSION)


func _on_connection_failed() -> void:
	if mode != Mode.JOINING:
		return
	_abort_join("Could not reach host at %s:%d." % [_pending_address, _pending_port])


func _on_server_disconnected() -> void:
	if mode == Mode.JOINING:
		_close_peer()
		mode = Mode.OFFLINE
		join_failed.emit("Host closed the connection during join.")
		return
	if mode != Mode.CLIENT:
		return
	_close_peer()
	_drop_to_offline()
	session_ended.emit("Disconnected from host.")


# --- Internals ---------------------------------------------------------------------

func _on_roster_changed() -> void:
	if not is_online():
		return
	players.on_roster_updated()
	vehicles.on_roster_updated()
	combat.on_roster_updated()
	wanted.on_roster_updated()


func _broadcast_roster() -> void:
	if mode != Mode.HOST:
		return
	for peer_id: int in roster.keys():
		if peer_id != 1 and multiplayer.get_peers().has(peer_id):
			_roster_sync.rpc_id(peer_id, roster)


func _reject_peer(peer_id: int, reason: String) -> void:
	_join_rejected.rpc_id(peer_id, reason)
	_pending_kicks[peer_id] = REJECT_DISCONNECT_DELAY


func _disconnect_peer(peer_id: int) -> void:
	var peer := multiplayer.multiplayer_peer as ENetMultiplayerPeer
	if peer != null:
		peer.disconnect_peer(peer_id, false)


func _abort_join(reason: String) -> void:
	_close_peer()
	mode = Mode.OFFLINE
	_join_elapsed = 0.0
	join_failed.emit(reason)


## Drops local state after the transport already went away. Sync nodes detach
## here so they stop touching the world Main is about to free.
func _drop_to_offline() -> void:
	mode = Mode.OFFLINE
	players.detach_world()
	vehicles.detach_world()
	combat.detach_world()
	wanted.detach_world()
	roster.clear()
	local_slot = -1
	world_key = ""
	_join_elapsed = 0.0
	_pending_kicks.clear()
	roster_changed.emit()


## Lets queued reliable packets (the host's shutdown notice) leave through ENet
## before closing the transport: pumps the multiplayer API once and keeps the
## peer open for [constant CLOSE_FLUSH_SECONDS] of real time. Bails out if the
## session already moved on to another peer.
func _close_peer_after_flush(peer: MultiplayerPeer) -> void:
	if is_instance_valid(peer) and multiplayer.multiplayer_peer == peer:
		multiplayer.poll()
	var deadline := Time.get_ticks_msec() + int(CLOSE_FLUSH_SECONDS * 1000.0)
	while Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		if not is_instance_valid(peer) or multiplayer.multiplayer_peer != peer:
			return
	_close_peer()


func _close_peer() -> void:
	var peer := multiplayer.multiplayer_peer
	if peer != null and not (peer is OfflineMultiplayerPeer):
		peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
