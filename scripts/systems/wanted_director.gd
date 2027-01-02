class_name WantedDirector
extends Node3D
## Milestone 06 "Heat" director: owns the wanted level, the Quick Cash kiosk
## robbery, police dispatch / pursuit, BUSTED arrest and evade withdrawal.
##
## Solo and co-op host are authoritative: they tick [WantedState], dispatch
## [EnemyController] police officers around the crime scene, listen for player
## crimes and resolve BUSTED. On a co-op client the director becomes a passive
## replica ([method set_network_replica]): [WantedSync] feeds it the host heat
## while police replicas are spawned and interpolated by the sync node.
##
## Rules (prototype tuning, see docs/ARCHITECTURE.md):
##   * A robbery at the Quick Cash kiosk is the only way to start a wanted
##     level (2 stars, 4 officers).
##   * While wanted, player gunfire, guard kills and police kills add heat.
##   * Officers are dispatched to the last crime scene and pursue by sight and
##     gunfire hearing - they are not given the player's live position.
##   * Standing next to a living officer on foot for [constant BUSTED_TIME]
##     seconds gets the player BUSTED: respawn at the slot spawn, wanted
##     cleared and police withdrawn.
##   * After [constant WantedState.DECAY_GRACE] quiet seconds the heat decays;
##     reaching zero clears the wanted level and withdraws the police.
##   * Player death also clears the wanted level.

signal busted(player: PlayerController)
signal officers_changed()

const POLICE_SCENE: PackedScene = preload("res://scenes/ai/police_officer.tscn")

const ROB_PROMPT_TEXT := "[F]  Rob Quick Cash"
const BUSTED_TEXT := "BUSTED"
## Flat distance from the kiosk within which the prompt shows / robbery works.
const KIOSK_PROMPT_RADIUS := 3.2
## Host-side tolerance for client robbery requests (snapshot/interp lag).
const ROB_RANGE_TOLERANCE := 2.0
## Flat distance to a living officer for BUSTED; hold it for BUSTED_TIME.
const BUSTED_RADIUS := 2.2
const BUSTED_TIME := 1.0
const BUSTED_BANNER_TIME := 2.5
## Officers dispatched around the crime scene, well outside view distance.
const POLICE_SPAWN_RADIUS := 30.0
const MAP_LIMIT := 50.0
## Dead officers linger this long before the corpse is removed.
const CORPSE_LINGER := 4.0
## How often officers are re-alerted to the crime scene (not the live player).
const RETARGET_INTERVAL := 2.0

const RING_DIRECTIONS: Array[Vector3] = [
	Vector3(1.0, 0.0, 0.0),
	Vector3(-1.0, 0.0, 0.0),
	Vector3(0.0, 0.0, 1.0),
	Vector3(0.0, 0.0, -1.0),
	Vector3(0.7071, 0.0, 0.7071),
	Vector3(-0.7071, 0.0, 0.7071),
	Vector3(0.7071, 0.0, -0.7071),
	Vector3(-0.7071, 0.0, -0.7071),
]

## World position of the Quick Cash kiosk counter (matches test_range BOXES).
@export var kiosk_position: Vector3 = Vector3(6.5, 0.0, 14.5)

var state: WantedState = WantedState.new()

var _replica: bool = false
var _officers: Array[EnemyController] = []
## officer instance id -> seconds since death (corpse cleanup / replacement).
var _dead_elapsed: Dictionary = {}
## Flat player instance id -> seconds spent next to a living officer.
var _busted_elapsed: Dictionary = {}
var _dispatch_origin: Vector3 = Vector3.ZERO
var _retarget_accum: float = 0.0
var _banner_time: float = 0.0
var _next_serial: int = 0
var _spawn_cursor: int = 0
var _enemies_hooked: bool = false


func _ready() -> void:
	add_to_group("wanted_director")
	_dispatch_origin = Vector3(kiosk_position.x, 0.15, kiosk_position.z)
	EventBus.gunshot_fired.connect(_on_gunshot_fired)
	state.wanted_cleared.connect(_on_wanted_cleared)


func _process(delta: float) -> void:
	if _banner_time > 0.0:
		_banner_time = maxf(_banner_time - delta, 0.0)


func _physics_process(delta: float) -> void:
	if not is_authority():
		return
	if not _enemies_hooked:
		_hook_world_enemies()
	state.tick(delta)
	if not state.is_wanted():
		return
	_update_dispatch(delta)
	_update_busted(delta)


# --- Authority / replication ------------------------------------------------------

## True on solo and on the co-op host; false on a co-op client replica.
func is_authority() -> bool:
	if _replica:
		return false
	return not NetworkSession.is_online() or NetworkSession.is_host()


func is_network_replica() -> bool:
	return _replica


## Client: stops local dispatch/decay and mirrors host heat.
func set_network_replica(enabled: bool) -> void:
	_replica = enabled
	state.set_replica(enabled)
	if enabled:
		_withdraw_officers()
		_busted_elapsed.clear()
		_dead_elapsed.clear()
		set_physics_process(false)
	else:
		set_physics_process(true)


## Client: applies the host's authoritative heat value.
func apply_remote_heat(heat: float) -> void:
	state.apply_remote_heat(heat)


# --- Robbery / kiosk --------------------------------------------------------------

func get_kiosk_position() -> Vector3:
	return kiosk_position


func get_rob_prompt_text() -> String:
	return ROB_PROMPT_TEXT


## True when [param player] is on foot, alive and within prompt range of the kiosk.
func is_player_near_kiosk(player: PlayerController) -> bool:
	if player == null:
		return false
	if player.is_dead() or player.is_driving():
		return false
	var dx := player.global_position.x - kiosk_position.x
	var dz := player.global_position.z - kiosk_position.z
	return Vector2(dx, dz).length() <= KIOSK_PROMPT_RADIUS


## Local (solo / host) robbery request from [PlayerController].
func request_robbery(player: PlayerController) -> bool:
	if not is_authority():
		return false
	if not is_player_near_kiosk(player):
		return false
	_begin_robbery()
	return true


## Host validation of a client robbery request against that peer's proxy.
func host_request_robbery(proxy: PlayerController) -> bool:
	if not is_authority():
		return false
	if proxy == null or proxy.is_dead() or proxy.is_driving():
		return false
	var dx := proxy.global_position.x - kiosk_position.x
	var dz := proxy.global_position.z - kiosk_position.z
	if Vector2(dx, dz).length() > KIOSK_PROMPT_RADIUS + ROB_RANGE_TOLERANCE:
		return false
	_begin_robbery()
	return true


func _begin_robbery() -> void:
	_dispatch_origin = Vector3(kiosk_position.x, 0.15, kiosk_position.z)
	_retarget_accum = RETARGET_INTERVAL
	state.commit_crime(WantedState.KIND_ROBBERY)


# --- Crime events -----------------------------------------------------------------

func _on_gunshot_fired(shooter: Node3D, _origin: Vector3, _end: Vector3, _hit: bool, _loudness: float) -> void:
	if not is_authority() or not state.is_wanted():
		return
	if shooter is PlayerController:
		state.commit_crime(WantedState.KIND_GUNSHOT)


func _hook_world_enemies() -> void:
	_enemies_hooked = true
	for node: Node in get_tree().get_nodes_in_group("enemies"):
		var enemy := node as EnemyController
		if enemy == null:
			continue
		if not enemy.died.is_connected(_on_enemy_died):
			enemy.died.connect(_on_enemy_died)


func _on_enemy_died(enemy: EnemyController) -> void:
	if not is_authority() or enemy == null:
		return
	if enemy.is_police_officer():
		# Start the corpse linger timer so _update_dispatch removes the body
		# after CORPSE_LINGER and refills the roster up to the star target.
		_dead_elapsed[enemy.get_instance_id()] = 0.0
	if not enemy.was_killed_by_player():
		return
	if enemy.is_police_officer():
		state.commit_crime(WantedState.KIND_POLICE_KILL)
	else:
		state.commit_crime(WantedState.KIND_GUARD_KILL)


# --- Death / BUSTED / clear -------------------------------------------------------

## Host/solo: local player death clears the wanted level. Co-op client deaths
## arrive through [WantedSync] (which calls this on the host).
func host_clear_wanted() -> void:
	if not is_authority():
		return
	state.clear_wanted()


func _on_wanted_cleared() -> void:
	if not is_authority():
		return
	_withdraw_officers()
	_busted_elapsed.clear()


func show_busted_banner() -> void:
	_banner_time = BUSTED_BANNER_TIME


func is_busted_banner_visible() -> bool:
	return _banner_time > 0.0


func get_busted_banner_time() -> float:
	return _banner_time


func get_banner_text() -> String:
	return BUSTED_TEXT


func _update_busted(delta: float) -> void:
	var near: Dictionary = {}
	for node: Node in get_tree().get_nodes_in_group("player"):
		var player := node as PlayerController
		if player == null or player.is_dead() or player.is_driving():
			continue
		for officer: EnemyController in _officers:
			if not is_instance_valid(officer) or officer.is_dead():
				continue
			if _flat_distance(player.global_position, officer.global_position) <= BUSTED_RADIUS:
				near[player.get_instance_id()] = player
				break
	for id: int in _busted_elapsed.keys():
		if not near.has(id):
			_busted_elapsed.erase(id)
	for id: int in near.keys():
		var player: PlayerController = near[id]
		var elapsed := float(_busted_elapsed.get(id, 0.0)) + delta
		if elapsed >= BUSTED_TIME:
			_busted_elapsed.erase(id)
			_bust_player(player)
			return
		_busted_elapsed[id] = elapsed
	# Local player death clears the wanted level (proxy deaths are reported by
	# the owning client through WantedSync).
	var local := _get_local_player()
	if local != null and local.is_dead() and state.is_wanted():
		state.clear_wanted()


func _bust_player(player: PlayerController) -> void:
	state.clear_wanted()
	show_busted_banner()
	busted.emit(player)
	if player.is_remote_proxy():
		NetworkSession.wanted.notify_player_busted(player.get_remote_peer_id())
	else:
		player.apply_busted()


func _get_local_player() -> PlayerController:
	if NetworkSession.is_online():
		return NetworkSession.get_local_player()
	return get_tree().get_first_node_in_group("player") as PlayerController


# --- Police dispatch --------------------------------------------------------------

func _update_dispatch(delta: float) -> void:
	# Remove lingering corpses so the dispatch target can refill.
	for id: int in _dead_elapsed.keys():
		_dead_elapsed[id] = float(_dead_elapsed[id]) + delta
		if float(_dead_elapsed[id]) >= CORPSE_LINGER:
			_remove_officer_by_instance_id(id)

	var target := state.get_officer_target()
	var changed := false
	while _officers.size() < target:
		if not _spawn_officer():
			break
		changed = true
	while _officers.size() > target:
		# Stars dropped during decay: withdraw the oldest extra officer.
		var removed := false
		for i: int in range(_officers.size() - 1, -1, -1):
			var extra: EnemyController = _officers[i]
			if is_instance_valid(extra) and extra.is_dead():
				_remove_officer_by_instance_id(extra.get_instance_id())
				removed = true
				break
		if not removed:
			var last: EnemyController = _officers[_officers.size() - 1]
			_officers.remove_at(_officers.size() - 1)
			if is_instance_valid(last):
				_dead_elapsed.erase(last.get_instance_id())
				last.queue_free()
		changed = true

	if _officers.is_empty():
		return
	_retarget_accum += delta
	if _retarget_accum >= RETARGET_INTERVAL:
		_retarget_accum = 0.0
		for officer: EnemyController in _officers:
			if is_instance_valid(officer) and not officer.is_dead():
				officer.receive_assistance(_dispatch_origin)
	if changed:
		officers_changed.emit()


func _spawn_officer() -> bool:
	var officer := POLICE_SCENE.instantiate() as EnemyController
	if officer == null:
		return false
	_next_serial += 1
	officer.name = "PoliceOfficer_%d" % _next_serial
	officer.position = _pick_spawn_point()
	add_child(officer)
	officer.died.connect(_on_enemy_died)
	_officers.append(officer)
	# Dispatch them to the crime scene; they must find the player by sight and
	# gunfire hearing like any other guard.
	officer.receive_assistance(_dispatch_origin)
	return true


func _pick_spawn_point() -> Vector3:
	var direction: Vector3 = RING_DIRECTIONS[_spawn_cursor % RING_DIRECTIONS.size()]
	_spawn_cursor += 1
	var point := _dispatch_origin + direction * POLICE_SPAWN_RADIUS
	point.x = clampf(point.x, -MAP_LIMIT, MAP_LIMIT)
	point.z = clampf(point.z, -MAP_LIMIT, MAP_LIMIT)
	point.y = 0.15
	return point


func _remove_officer_by_instance_id(id: int) -> void:
	_dead_elapsed.erase(id)
	for i: int in range(_officers.size() - 1, -1, -1):
		var officer: EnemyController = _officers[i]
		if not is_instance_valid(officer):
			_officers.remove_at(i)
			continue
		if officer.get_instance_id() == id:
			_officers.remove_at(i)
			officer.queue_free()
			return


func _withdraw_officers() -> void:
	var had_officers := not _officers.is_empty()
	for officer: EnemyController in _officers:
		if is_instance_valid(officer):
			officer.queue_free()
	_officers.clear()
	_dead_elapsed.clear()
	_retarget_accum = 0.0
	if had_officers:
		officers_changed.emit()


# --- Accessors (HUD, debug overlay, tests) ----------------------------------------

func is_wanted() -> bool:
	return state.is_wanted()


func get_heat() -> float:
	return state.get_heat()


func get_stars() -> int:
	return state.get_stars()


func get_officer_target() -> int:
	return state.get_officer_target()


func get_wanted_text() -> String:
	return state.get_wanted_text()


## Officers owned locally (solo / host) or replicated on a client.
func get_active_officers() -> Array[EnemyController]:
	if _replica and NetworkSession.is_online():
		return NetworkSession.wanted.get_replicas()
	return _officers


func get_officer_count() -> int:
	if _replica and NetworkSession.is_online():
		return NetworkSession.wanted.get_officer_count()
	return _officers.size()


func get_alive_officer_count() -> int:
	if _replica and NetworkSession.is_online():
		return NetworkSession.wanted.get_alive_officer_count()
	var alive := 0
	for officer: EnemyController in _officers:
		if is_instance_valid(officer) and not officer.is_dead():
			alive += 1
	return alive


func _flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()
