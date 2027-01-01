class_name VehicleSync
extends Node
## Replicates vehicles between the host and clients (Milestone 05).
##
## The host owns vehicle physics (parked and traffic). Every vehicle gets a
## deterministic network index (sorted by node name, identical on all peers).
## The host broadcasts driver changes (reliable, with a periodic heartbeat for
## late joiners) and 20 Hz transform/velocity/health snapshots (unreliable).
## Clients freeze their local vehicles into kinematic replicas that interpolate
## the received snapshots.
##
## Entering, exiting and resetting are requests: a client asks the host, the
## host validates the request against its proxy for that player and answers
## with [_driver_changed] / [_driver_exited]. While a client drives, it sends
## its throttle/steer/handbrake inputs at 30 Hz and the host applies them to the
## vehicle's remote input buffer.

## Host-side tolerance (metres) for "the proxy is still next to the car" when
## validating a client's enter request; absorbs snapshot/interpolation lag.
const ENTER_RANGE_TOLERANCE := 1.5
## How often a client sends its driving inputs while driving.
const DRIVE_INPUT_INTERVAL := 1.0 / 30.0

var _world: Node3D = null
var _vehicles: Array[VehicleController] = []
var _broadcast_driver_ids: Array[int] = []
## Host: accumulated time toward the next driver heartbeat.
var _heartbeat_accum: float = 0.0
var _snapshot_accum: float = 0.0
## Client: index of the vehicle the local player is driving, or -1.
var _local_driving_index: int = -1
var _input_accum: float = 0.0


# --- World lifecycle -----------------------------------------------------------------

## Collects the world's vehicles in deterministic order and initialises the
## role-specific replica state.
func setup_world(world: Node3D) -> void:
	_world = world
	_vehicles.clear()
	_broadcast_driver_ids.clear()
	_local_driving_index = -1
	_heartbeat_accum = 0.0
	_snapshot_accum = 0.0
	_input_accum = 0.0
	if world == null:
		return
	var found: Array[VehicleController] = []
	for node: Node in get_tree().get_nodes_in_group("vehicles"):
		var vehicle := node as VehicleController
		if vehicle != null and world.is_ancestor_of(vehicle):
			found.append(vehicle)
	found.sort_custom(func(a: VehicleController, b: VehicleController) -> bool:
		return String(a.name) < String(b.name)
	)
	_vehicles = found
	for i: int in _vehicles.size():
		var vehicle := _vehicles[i]
		vehicle.set_network_index(i)
		_broadcast_driver_ids.append(-1)
		if NetworkSession.is_client():
			vehicle.set_network_replica(true)
			vehicle.set_network_replica_driver(null)


func detach_world() -> void:
	_vehicles.clear()
	_broadcast_driver_ids.clear()
	_world = null
	_local_driving_index = -1
	_heartbeat_accum = 0.0
	_snapshot_accum = 0.0
	_input_accum = 0.0


func reset() -> void:
	detach_world()


## Host: a peer disconnected; release any vehicle it was driving and tell the
## remaining clients.
func on_peer_left(peer_id: int) -> void:
	if not NetworkSession.is_host():
		return
	for i: int in _vehicles.size():
		var vehicle := _vehicles[i]
		if vehicle == null or not is_instance_valid(vehicle):
			continue
		if get_driver_peer_id(vehicle) == peer_id:
			vehicle.exit_driver()
			_broadcast_driver_ids[i] = 0
			_driver_changed.rpc(i, 0)


## Host: re-send the authoritative driver of every vehicle (new roster member).
func on_roster_updated() -> void:
	if not NetworkSession.is_host() or _world == null:
		return
	if _vehicles.is_empty():
		return
	_heartbeat_accum = 0.0
	for i: int in _vehicles.size():
		var current := _current_driver_peer(i)
		_broadcast_driver_ids[i] = current
		_driver_changed.rpc(i, current)


# --- Accessors -----------------------------------------------------------------------

func get_vehicle_index(vehicle: VehicleController) -> int:
	if vehicle == null:
		return -1
	return _vehicles.find(vehicle)


func get_vehicle_by_index(index: int) -> VehicleController:
	if index < 0 or index >= _vehicles.size():
		return null
	var vehicle := _vehicles[index]
	return vehicle if is_instance_valid(vehicle) else null


func get_vehicles() -> Array[VehicleController]:
	return _vehicles.duplicate()


## Vehicle the local player is driving, or -1 (on the host this is derived from
## the actual driver; on a client from the confirmed driver state).
func get_local_driving_index() -> int:
	if NetworkSession.is_host():
		var local := NetworkSession.players.get_local_player()
		for i: int in _vehicles.size():
			var vehicle := get_vehicle_by_index(i)
			if vehicle != null and local != null and vehicle.get_driver() == local:
				return i
		return -1
	return _local_driving_index if _local_driving_index >= 0 else -1


## Peer id driving [param vehicle] on the host (1 = host, 0 = empty).
func get_driver_peer_id(vehicle: VehicleController) -> int:
	if vehicle == null or vehicle.get_driver() == null:
		return 0
	var driver := vehicle.get_driver() as PlayerController
	if driver != null and driver.is_remote_proxy():
		return driver.get_remote_peer_id()
	return 1


func _current_driver_peer(index: int) -> int:
	return get_driver_peer_id(get_vehicle_by_index(index))


# --- Client requests -----------------------------------------------------------------

## Client: asks the host to put the local player into [param vehicle].
## Returns true when the request was sent.
func request_enter(vehicle: VehicleController) -> bool:
	if not NetworkSession.is_client() or _local_driving_index >= 0:
		return false
	var index := get_vehicle_index(vehicle)
	if index < 0:
		return false
	_request_enter.rpc_id(1, index)
	return true


## Client: asks the host to let the local player out of the vehicle.
func request_exit() -> void:
	if not NetworkSession.is_client() or _local_driving_index < 0:
		return
	_request_exit.rpc_id(1)


## Client: asks the host to reset [param vehicle] upright (driver only).
func request_reset(vehicle: VehicleController) -> void:
	if not NetworkSession.is_client() or _local_driving_index < 0:
		return
	var index := get_vehicle_index(vehicle)
	if index != _local_driving_index:
		return
	_request_reset.rpc_id(1, index)


# --- Tick -----------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if _world == null or not NetworkSession.is_online():
		return
	if NetworkSession.is_host():
		_host_tick(delta)
	else:
		_client_tick(delta)


func _host_tick(delta: float) -> void:
	# Driver changes (host-local enter/exit, remote releases) + heartbeat.
	_heartbeat_accum += delta
	var heartbeat := _heartbeat_accum >= NetRules.STATE_HEARTBEAT_INTERVAL
	if heartbeat:
		_heartbeat_accum = 0.0
	for i: int in _vehicles.size():
		var current := _current_driver_peer(i)
		if current != _broadcast_driver_ids[i] or heartbeat:
			_broadcast_driver_ids[i] = current
			_driver_changed.rpc(i, current)

	# Transform/velocity/health snapshots at 20 Hz.
	_snapshot_accum += delta
	if _snapshot_accum < NetRules.VEHICLE_SYNC_INTERVAL:
		return
	_snapshot_accum = 0.0
	for i: int in _vehicles.size():
		var vehicle := get_vehicle_by_index(i)
		if vehicle == null:
			continue
		_vehicle_snapshot.rpc(
			i, vehicle.global_transform, vehicle.linear_velocity, vehicle.angular_velocity,
			vehicle.get_engine_health(), vehicle.get_body_health()
		)


func _client_tick(delta: float) -> void:
	if _local_driving_index < 0:
		_input_accum = 0.0
		return
	var local := NetworkSession.players.get_local_player()
	if local == null or not local.is_driving():
		return
	_input_accum += delta
	if _input_accum < DRIVE_INPUT_INTERVAL:
		return
	_input_accum = 0.0
	_drive_input.rpc_id(
		1, _local_driving_index,
		Input.get_axis("move_back", "move_forward"),
		Input.get_axis("move_left", "move_right"),
		Input.is_action_pressed("handbrake")
	)


# --- Host-authoritative RPCs (client -> host requests) -------------------------------

@rpc("any_peer", "call_remote", "reliable")
func _request_enter(index: int) -> void:
	if not NetworkSession.is_host():
		return
	var sender := multiplayer.get_remote_sender_id()
	if not NetworkSession.roster.has(sender):
		return
	var proxy := NetworkSession.players.get_proxy(sender)
	var vehicle := get_vehicle_by_index(index)
	if proxy == null or vehicle == null or proxy.is_dead() or proxy.is_driving():
		return
	if not vehicle.can_enter():
		return
	if not vehicle.is_position_in_interaction_range(proxy.global_position, 2.2 + ENTER_RANGE_TOLERANCE):
		return
	vehicle.set_remote_drive_input(0.0, 0.0, false)
	vehicle.set_network_replica_driver(proxy)
	_broadcast_driver_ids[index] = sender
	_heartbeat_accum = 0.0
	_driver_changed.rpc(index, sender)


@rpc("any_peer", "call_remote", "reliable")
func _request_exit() -> void:
	if not NetworkSession.is_host():
		return
	var sender := multiplayer.get_remote_sender_id()
	var proxy := NetworkSession.players.get_proxy(sender)
	if proxy == null:
		return
	for i: int in _vehicles.size():
		var vehicle := get_vehicle_by_index(i)
		if vehicle == null or vehicle.get_driver() != proxy:
			continue
		var exit_position := proxy.choose_exit_position(vehicle)
		vehicle.exit_driver()
		_broadcast_driver_ids[i] = 0
		_heartbeat_accum = 0.0
		_driver_changed.rpc(i, 0)
		_driver_exited.rpc(i, sender, exit_position)
		return


@rpc("any_peer", "call_remote", "reliable")
func _request_reset(index: int) -> void:
	if not NetworkSession.is_host():
		return
	var sender := multiplayer.get_remote_sender_id()
	var proxy := NetworkSession.players.get_proxy(sender)
	var vehicle := get_vehicle_by_index(index)
	if proxy == null or vehicle == null or vehicle.get_driver() != proxy:
		return
	vehicle.reset_upright()


@rpc("any_peer", "call_remote", "unreliable_ordered")
func _drive_input(index: int, throttle: float, steer: float, handbrake: bool) -> void:
	if not NetworkSession.is_host():
		return
	var sender := multiplayer.get_remote_sender_id()
	var proxy := NetworkSession.players.get_proxy(sender)
	var vehicle := get_vehicle_by_index(index)
	if proxy == null or vehicle == null or vehicle.get_driver() != proxy:
		return
	if not is_finite(throttle) or not is_finite(steer):
		return
	vehicle.set_remote_drive_input(throttle, steer, handbrake)


# --- Host-authoritative RPCs (host -> clients) ---------------------------------------

## Authoritative driver for vehicle [param index]: a peer id (1 = host, client
## peer ids) or 0 for empty. Sent on every change and as a 0.5 s heartbeat.
@rpc("authority", "call_remote", "reliable")
func _driver_changed(index: int, driver_peer: int) -> void:
	if not NetworkSession.is_client():
		return
	var vehicle := get_vehicle_by_index(index)
	if vehicle == null:
		return
	var local_peer := NetworkSession.get_local_peer_id()
	var local := NetworkSession.players.get_local_player()
	if driver_peer == local_peer:
		if _local_driving_index == index:
			return
		if local == null or local.is_driving():
			return
		if vehicle.get_driver() != null:
			vehicle.set_network_replica_driver(null)
		if vehicle.enter(local):
			_local_driving_index = index
			_input_accum = 0.0
			local.begin_network_drive(vehicle)
		return
	if _local_driving_index == index:
		# The host released us (authoritative exit); _driver_exited places us.
		vehicle.exit_driver()
		_local_driving_index = -1
		return
	if driver_peer == 0:
		if vehicle.get_driver() != null:
			vehicle.set_network_replica_driver(null)
		return
	var proxy := NetworkSession.players.get_proxy(driver_peer)
	if proxy != null:
		vehicle.set_network_replica_driver(proxy)
	elif vehicle.get_driver() != null:
		# Proxy not spawned yet (roster sync in flight); heartbeat re-sends.
		vehicle.set_network_replica_driver(null)


## Tells the owner client where it was placed after an authoritative exit.
@rpc("authority", "call_remote", "reliable")
func _driver_exited(index: int, peer_id: int, exit_position: Vector3) -> void:
	if not NetworkSession.is_client() or peer_id != NetworkSession.get_local_peer_id():
		return
	var local := NetworkSession.players.get_local_player()
	if local == null:
		return
	var vehicle := get_vehicle_by_index(index)
	if vehicle != null and vehicle.get_driver() == local:
		vehicle.exit_driver()
	_local_driving_index = -1
	if not exit_position.is_finite():
		exit_position = local.global_position
	local.end_network_drive(exit_position)


## 20 Hz authoritative vehicle state.
@rpc("authority", "call_remote", "unreliable_ordered")
func _vehicle_snapshot(index: int, vehicle_transform: Transform3D, lin_vel: Vector3, ang_vel: Vector3, engine_hp: float, body_hp: float) -> void:
	if not NetworkSession.is_client():
		return
	var vehicle := get_vehicle_by_index(index)
	if vehicle == null:
		return
	if not vehicle_transform.is_finite() or not lin_vel.is_finite() or not ang_vel.is_finite():
		return
	vehicle.apply_network_snapshot(vehicle_transform, lin_vel, ang_vel, engine_hp, body_hp)
