extends Node
## Network integration peer: one headless process of the three-player co-op
## test. The PowerShell orchestrator (tools/run_network_test.ps1) launches four
## peers against the real application scene:
##
##   host     ALPHA hosts a LAN session on --port (peer 1, slot 0)
##   bravo    BRAVO joins, moves, drives the parked car, fights, is damaged,
##            dies, respawns, robs the Quick Cash kiosk (co-op wanted level),
##            dies wanted (clear on death) and is disconnected when the host
##            quits to menu
##   charlie  CHARLIE joins, observes BRAVO's movement / car / combat, cannot
##            take the occupied car, sees the shared Heat and police replicas,
##            has an out-of-range robbery rejected, then pauses and quits to menu
##   reject   ECHO checks menu validation, a dead-port join and a full-session
##            rejection once the host roster is full
##
## Peers coordinate through atomic flag files in --flagdir (write a .tmp file
## then rename it). A peer that records a failure writes the shared "abort"
## flag so the other peers fail fast, prints a result line and exits with
## code 1. Run through tools/run_network_test.ps1; exit code 0 = all checks
## passed.

const MAIN_SCENE: PackedScene = preload("res://scenes/application/main.tscn")

const HOST_SPAWN := Vector3(0.0, 0.05, 16.0)
const BRAVO_SPAWN := Vector3(-2.6, 0.05, 17.0)
const CHARLIE_SPAWN := Vector3(2.6, 0.05, 17.0)
const CAR_START := Vector3(-5.0, 0.0, 10.5)
const CAR_APPROACH := Vector3(-7.2, 0.2, 10.6)
## Where CHARLIE stands to watch BRAVO take the car: on open ground about 5.8 m
## from the parked car's centre (beyond its 2.2 m interaction reach) and clear
## of the yard.
const CHARLIE_WATCH := Vector3(-4.0, 0.5, 16.2)
## 11 m from the yard centre: inside the 13 m activation radius, with a clear
## line of sight to Guard A (the spot the integration smoke test uses).
const YARD_SPOT := Vector3(-23.0, 0.15, 14.0)
## In front of the Quick Cash kiosk counter: inside the 3.2 m rob prompt radius.
const KIOSK_SPOT := Vector3(6.5, 0.15, 16.0)
const WATCHDOG_SEC := 110.0

const COOP_HOST_1 := "CO-OP  ·  HOST  ·  1/3  ·  ALPHA"
const COOP_HOST_2 := "CO-OP  ·  HOST  ·  2/3  ·  ALPHA / BRAVO"
const COOP_HOST_3 := "CO-OP  ·  HOST  ·  3/3  ·  ALPHA / BRAVO / CHARLIE"
const COOP_CLIENT_2 := "CO-OP  ·  CLIENT  ·  2/3  ·  ALPHA / BRAVO"
const COOP_CLIENT_3 := "CO-OP  ·  CLIENT  ·  3/3  ·  ALPHA / BRAVO / CHARLIE"

const INVALID_PORT_TEXT := "INVALID PORT — use 1024-65535."
const INVALID_ADDRESS_TEXT := "INVALID ADDRESS — enter a host name or IP address."
const FULL_SESSION_TEXT := "JOIN FAILED — Session is full (3 players max)."
const ENCOUNTER_ACTIVE_TEXT := "WEST YARD  ·  ACTIVE  ·  3/3 HOSTILES"
const ENCOUNTER_CLEARED_TEXT := "WEST YARD  ·  CLEARED"
const PROMPT_ENTER_S4 := "[E]  Enter Vantage S4"

var _role: String = ""
var _player_name: String = ""
var _port: int = 27015
var _dead_port: int = 27016
var _address: String = "127.0.0.1"
var _flag_dir: String = ""

var _main: Node
var _world_root: Node3D
var _hud: Hud
var _menu: MainMenu
var _pause_menu: CanvasLayer
var _debug_overlay: DebugOverlay
var _debug_label: Label
var _loading: CanvasLayer
var _name_edit: LineEdit
var _address_edit: LineEdit
var _port_edit: LineEdit
var _host_button: Button
var _join_button: Button
var _status_label: Label
var _version_label: Label
var _health_state_label: Label
var _quit_to_menu_button: Button
var _watchdog: Timer

var _checks: int = 0
var _failures: Array[String] = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	Engine.max_fps = 120
	_parse_args()
	print("NET_TEST peer role=%s name=%s port=%d deadport=%d address=%s flagdir=%s" % [
		_role, _player_name, _port, _dead_port, _address, _flag_dir
	])
	if _role.is_empty() or _flag_dir.is_empty():
		push_error("net_peer: --role and --flagdir are required")
		get_tree().quit.call_deferred(2)
		return
	DirAccess.make_dir_recursive_absolute(_flag_dir)
	_start_watchdog()
	_main = MAIN_SCENE.instantiate()
	add_child(_main)
	_bind_nodes()
	await _wait_process_frames(3)
	await _run()
	_report()


func _parse_args() -> void:
	var all_args: PackedStringArray = OS.get_cmdline_args()
	all_args.append_array(OS.get_cmdline_user_args())
	for arg: String in all_args:
		if arg.begins_with("--role="):
			_role = arg.trim_prefix("--role=")
		elif arg.begins_with("--name="):
			_player_name = arg.trim_prefix("--name=")
		elif arg.begins_with("--port="):
			_port = int(arg.trim_prefix("--port="))
		elif arg.begins_with("--deadport="):
			_dead_port = int(arg.trim_prefix("--deadport="))
		elif arg.begins_with("--address="):
			_address = arg.trim_prefix("--address=")
		elif arg.begins_with("--flagdir="):
			_flag_dir = arg.trim_prefix("--flagdir=")


func _start_watchdog() -> void:
	_watchdog = Timer.new()
	_watchdog.name = "Watchdog"
	_watchdog.one_shot = true
	_watchdog.wait_time = WATCHDOG_SEC
	_watchdog.timeout.connect(_on_watchdog_timeout)
	add_child(_watchdog)
	_watchdog.start()


func _on_watchdog_timeout() -> void:
	print("NET_TEST watchdog timeout role=%s after %.0f s" % [_role, WATCHDOG_SEC])
	_checks += 1
	_failures.append("watchdog timeout")
	_write_flag("abort")
	_write_flag("%s_done" % _role)
	print("\nNET_TEST RESULT role=%s checks=%d failures=%d" % [_role, _checks, _failures.size()])
	get_tree().quit.call_deferred(2)


func _bind_nodes() -> void:
	_world_root = _main.get_node("WorldRoot") as Node3D
	_hud = _main.get_node("HUD") as Hud
	_menu = _main.get_node("MainMenu") as MainMenu
	_pause_menu = _main.get_node("PauseMenu") as CanvasLayer
	_debug_overlay = _main.get_node("DebugOverlay") as DebugOverlay
	_debug_label = _main.get_node("DebugOverlay/Panel/DebugLabel") as Label
	_loading = _main.get_node("LoadingScreen") as CanvasLayer
	_name_edit = _main.get_node("MainMenu/Root/CoopPanel/VBox/Form/NameEdit") as LineEdit
	_address_edit = _main.get_node("MainMenu/Root/CoopPanel/VBox/Form/AddressEdit") as LineEdit
	_port_edit = _main.get_node("MainMenu/Root/CoopPanel/VBox/Form/PortEdit") as LineEdit
	_host_button = _main.get_node("MainMenu/Root/CoopPanel/VBox/Buttons/HostButton") as Button
	_join_button = _main.get_node("MainMenu/Root/CoopPanel/VBox/Buttons/JoinButton") as Button
	_status_label = _main.get_node("MainMenu/Root/CoopPanel/VBox/CoopStatus") as Label
	_version_label = _main.get_node("MainMenu/Root/VersionLabel") as Label
	_health_state_label = _main.get_node("HUD/Root/HealthPanel/HealthBox/HealthStateLabel") as Label
	_quit_to_menu_button = _main.get_node("PauseMenu/Center/Panel/VBox/QuitToMenuButton") as Button


func _run() -> void:
	print("== network integration peer role=%s ==" % _role)
	_boot_checks()
	match _role:
		"host":
			await _run_host()
		"bravo":
			await _run_bravo()
		"charlie":
			await _run_charlie()
		"reject":
			await _run_reject()
		_:
			_check(false, "unknown role '%s'" % _role)


# --- Boot and shared checks ---------------------------------------------------------

func _boot_checks() -> void:
	_check(GameManager.state == GameManager.State.MAIN_MENU, "boots into MAIN_MENU")
	_check(_menu.visible and not _loading.visible and not _hud.visible, "menu visible, loading screen and HUD hidden")
	_check(_menu.get_coop_status_text() == MainMenu.DEFAULT_STATUS, "co-op status starts at the default hint")
	_check(_version_label.text.begins_with("BUILD 0.5.0") and _version_label.text.contains("HEAT & POLICE PROTOTYPE"), "version label reads BUILD 0.5.0 heat & police prototype (\"%s\")" % _version_label.text)
	_check(_name_edit.text == "OUTLAW" and _address_edit.text == "127.0.0.1" and _port_edit.text == "27015", "co-op fields default to OUTLAW / 127.0.0.1 / 27015")
	_check(_controls_enabled(), "co-op controls are enabled on the menu")
	_check(NetworkSession.mode == NetworkSession.Mode.OFFLINE and not NetworkSession.is_online() and not NetworkSession.is_joining(), "NetworkSession is OFFLINE")
	_check(NetworkSession.roster.is_empty() and NetworkSession.get_roster_names().is_empty() and NetworkSession.get_local_player() == null, "roster is empty and there is no local player")
	_check(_world_root.get_child_count() == 0, "no world is loaded at boot")
	_hud.refresh()
	_check(not _hud.is_coop_label_visible() and _hud.get_coop_text() == "", "HUD co-op label is hidden offline")


## Shared assertions after a session ended and the peer is back on the menu.
func _menu_after_session_checks(who: String, accepted_statuses: Array) -> void:
	_check(GameManager.state == GameManager.State.MAIN_MENU, "%s is back in MAIN_MENU" % who)
	_check(not get_tree().paused, "%s tree is unpaused" % who)
	_check(NetworkSession.mode == NetworkSession.Mode.OFFLINE and not NetworkSession.is_online() and not NetworkSession.is_joining(), "%s NetworkSession is OFFLINE" % who)
	_check(NetworkSession.roster.is_empty() and NetworkSession.get_roster_names().is_empty(), "%s roster is empty" % who)
	_check(NetworkSession.get_local_player() == null and NetworkSession.players.get_proxy_count() == 0, "%s has no local player or proxies" % who)
	_check(NetworkSession.players.get_world() == null and NetworkSession.vehicles.get_vehicles().is_empty() and NetworkSession.combat.get_enemy_count() == 0, "%s player/vehicle/combat sync is detached" % who)
	_check(NetworkSession.wanted.get_director() == null and NetworkSession.wanted.get_replicas().is_empty() and NetworkSession.wanted.get_officer_count() == 0, "%s wanted sync is detached with no officers or replicas" % who)
	_check(_world_root.get_child_count() == 0 and get_tree().get_nodes_in_group("player").is_empty() and get_tree().get_nodes_in_group("police").is_empty(), "%s world, player and police groups are empty" % who)
	_check(_menu.visible and not _hud.visible and not _pause_menu.visible and not _debug_overlay.visible and not _loading.visible, "%s menu visible; HUD, pause, debug and loading hidden" % who)
	_check(accepted_statuses.has(_menu.get_coop_status_text()), "%s menu status is an accepted post-session message (\"%s\")" % [who, _menu.get_coop_status_text()])
	_check(_controls_enabled(), "%s co-op controls are enabled again" % who)
	_hud.refresh()
	_check(not _hud.is_coop_label_visible() and _hud.get_coop_text() == "", "%s HUD co-op label is hidden after refresh" % who)
	_check(not _hud.is_wanted_label_visible() and not _hud.is_rob_prompt_visible() and not _hud.is_busted_banner_visible(), "%s HUD Heat widgets are hidden after refresh" % who)


func _controls_enabled() -> bool:
	return _name_edit.editable and _address_edit.editable and _port_edit.editable and not _host_button.disabled and not _join_button.disabled


func _controls_disabled() -> bool:
	return not _name_edit.editable and not _address_edit.editable and not _port_edit.editable and _host_button.disabled and _join_button.disabled


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if condition:
		print("  PASS  [%s] %s" % [_role, message])
	else:
		print("  FAIL  [%s] %s" % [_role, message])
		_failures.append(message)


func _report() -> void:
	if not _failures.is_empty():
		_write_flag("abort")
	_write_flag("%s_done" % _role)
	print("\nNET_TEST RESULT role=%s checks=%d failures=%d" % [_role, _checks, _failures.size()])
	if _watchdog != null:
		_watchdog.stop()
	if is_instance_valid(_main):
		_main.queue_free()
	get_tree().quit.call_deferred(1 if not _failures.is_empty() else 0)


# --- Flags and waiting ---------------------------------------------------------------

func _flag_path(flag: String) -> String:
	return _flag_dir.path_join(flag)


func _has_flag(flag: String) -> bool:
	return FileAccess.file_exists(_flag_dir.path_join(flag))


func _write_flag(flag: String) -> void:
	var tmp := _flag_dir.path_join(flag + ".tmp")
	var file := FileAccess.open(tmp, FileAccess.WRITE)
	if file == null:
		push_error("net_peer: cannot write flag %s (error %d)" % [flag, FileAccess.get_open_error()])
		return
	file.store_string(flag)
	file.close()
	DirAccess.rename_absolute(tmp, _flag_dir.path_join(flag))


## Real-time wait for a local condition (does not watch abort).
func _wait_until(predicate: Callable, timeout_sec: float) -> bool:
	var deadline: int = Time.get_ticks_msec() + int(timeout_sec * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if predicate.call():
			return true
		OS.delay_msec(1)
		await get_tree().process_frame
	return predicate.call()


## Real-time wait for a cross-peer flag; returns early (false) on abort.
func _wait_for_flag(flag: String, timeout_sec: float) -> bool:
	await _wait_until(func() -> bool: return _has_flag(flag) or _has_flag("abort"), timeout_sec)
	return _has_flag(flag)


## Waits for a cross-peer flag while sampling a float each frame (peak speed).
func _wait_flag_tracking(flag: String, timeout_sec: float, sample: Callable) -> float:
	var peak: float = 0.0
	var deadline: int = Time.get_ticks_msec() + int(timeout_sec * 1000.0)
	while Time.get_ticks_msec() < deadline:
		peak = maxf(peak, float(sample.call()))
		if _has_flag(flag) or _has_flag("abort"):
			break
		OS.delay_msec(1)
		await get_tree().process_frame
	return peak


func _wait_process_frames(count: int) -> void:
	for i: int in count:
		await get_tree().process_frame


func _wait_physics_frames(count: int) -> void:
	for i: int in count:
		await get_tree().physics_frame


func _tap_action(action: String) -> void:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = true
	Input.parse_input_event(event)
	await _wait_process_frames(2)
	var release := InputEventAction.new()
	release.action = action
	release.pressed = false
	Input.parse_input_event(release)
	await _wait_process_frames(2)


# --- Small helpers -------------------------------------------------------------------

func _flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _peer_for_slot(slot: int) -> int:
	for peer_id: int in NetworkSession.roster.keys():
		var info: Variant = NetworkSession.roster[peer_id]
		if info is Dictionary and int(info["slot"]) == slot:
			return peer_id
	return 0


func _name_for_slot(slot: int) -> String:
	var peer_id := _peer_for_slot(slot)
	if peer_id == 0:
		return ""
	var info: Variant = NetworkSession.roster[peer_id]
	return str(info["name"]) if info is Dictionary else ""


func _roster_matches(expected: Array) -> bool:
	if NetworkSession.roster.size() != expected.size():
		return false
	for slot: int in expected.size():
		if _name_for_slot(slot) != str(expected[slot]):
			return false
	return true


func _slot_names_match(expected: Array) -> bool:
	for slot: int in expected.size():
		if _name_for_slot(slot) != str(expected[slot]):
			return false
	return true


func _encounter() -> CombatEncounter:
	return get_tree().get_first_node_in_group("combat_encounter") as CombatEncounter


func _guard(index: int) -> EnemyController:
	return NetworkSession.combat.get_enemy_by_index(index)


func _all_guards_replica() -> bool:
	for i: int in 3:
		var guard := _guard(i)
		if guard == null or not guard.is_network_replica():
			return false
	return true


func _all_guards_dead() -> bool:
	for i: int in 3:
		var guard := _guard(i)
		if guard == null or not guard.is_dead():
			return false
	return true


func _wanted() -> WantedDirector:
	return get_tree().get_first_node_in_group("wanted_director") as WantedDirector


## Every live police officer node in the world (host spawns or client replicas).
func _police_nodes_in_world(world: Node) -> Array[EnemyController]:
	var result: Array[EnemyController] = []
	for node: Node in get_tree().get_nodes_in_group("police"):
		var officer := node as EnemyController
		if officer != null and world.is_ancestor_of(officer) and not officer.is_queued_for_deletion():
			result.append(officer)
	return result


## Client: true when four inert PoliceOfficerNet_<id> replicas exist in the
## world, are tagged as police and are still well away from the kiosk.
func _replicas_ok(officers: Array[EnemyController], origin: Vector3) -> bool:
	if officers.size() != 4:
		return false
	for officer: EnemyController in officers:
		if not officer.is_network_replica() or not officer.is_police_officer():
			return false
		if not officer.is_in_group("police") or officer.is_in_group("enemies"):
			return false
		if not officer.name.begins_with("PoliceOfficerNet_"):
			return false
		if officer.get_guard_id() != &"police" or officer.is_dead():
			return false
		if _flat_distance(officer.global_position, origin) < 5.0:
			return false
	return true


## Client: true once heat is zero, every replica is despawned and gone from the tree.
func _client_wanted_cleared(heat: WantedDirector, world: Node) -> bool:
	if heat.is_wanted() or heat.get_heat() != 0.0 or heat.get_stars() != 0 or heat.get_officer_count() != 0:
		return false
	if not NetworkSession.wanted.get_replicas().is_empty() or not _police_nodes_in_world(world).is_empty():
		return false
	return true


func _officer_positions(officers: Array[EnemyController]) -> Dictionary:
	var positions: Dictionary = {}
	for officer: EnemyController in officers:
		positions[officer.get_instance_id()] = officer.global_position
	return positions


## True when every officer is alive and has moved at least [param needed]
## metres (flat) from its recorded position; optionally requires alert AI.
func _officers_moved_from(officers: Array[EnemyController], positions: Dictionary, needed: float, require_alerted: bool) -> bool:
	if officers.is_empty():
		return false
	for officer: EnemyController in officers:
		if not is_instance_valid(officer) or officer.is_dead():
			return false
		if require_alerted and (not officer.is_alerted() or officer.get_state_name() == "PATROL"):
			return false
		if not positions.has(officer.get_instance_id()):
			return false
		var start: Vector3 = positions[officer.get_instance_id()]
		if _flat_distance(officer.global_position, start) < needed:
			return false
	return true


## Host: true once the shared wanted level is fully cleared and withdrawn.
func _host_wanted_cleared(heat: WantedDirector) -> bool:
	if heat.is_wanted() or heat.get_heat() != 0.0 or heat.get_stars() != 0:
		return false
	if heat.get_officer_count() != 0 or not heat.get_active_officers().is_empty():
		return false
	return NetworkSession.wanted.get_officer_count() == 0 and NetworkSession.wanted.get_alive_officer_count() == 0


func _debug_has_all(lines: Array) -> bool:
	for line: String in lines:
		if not _debug_label.text.contains(line):
			return false
	return true


func _debug_network_text() -> String:
	var parts := PackedStringArray()
	for line: String in _debug_label.text.split("\n"):
		if line.begins_with("Mode ") or line.begins_with("Peers ") or line.begins_with("Roster "):
			parts.append(line.strip_edges())
	return " | ".join(parts)


func _debug_begin() -> void:
	if not _debug_overlay.visible:
		await _tap_action("toggle_debug_overlay")


func _debug_end() -> void:
	if _debug_overlay.visible:
		await _tap_action("toggle_debug_overlay")


func _debug_check(expected_lines: Array, timeout_sec: float, message: String) -> void:
	await _debug_begin()
	var shown: bool = await _wait_until(func() -> bool: return _debug_has_all(expected_lines), timeout_sec)
	_check(shown, "%s (\"%s\")" % [message, _debug_network_text()])
	await _debug_end()


## Waits for a physics-frame landing (on floor and idle) on the local player.
func _settle_local(local: PlayerController, timeout_sec: float) -> bool:
	return await _wait_until(func() -> bool: return local.is_on_floor() and local.get_state_name() == "IDLE", timeout_sec)


# --- HOST / ALPHA ---------------------------------------------------------------------

func _run_host() -> void:
	print("\n-- host: hosting, local player, HUD, debug --")
	_name_edit.text = _player_name
	_host_button.pressed.emit()
	var host_status := "HOSTING on port %d — waiting for up to 2 players..." % _port
	_check(GameManager.state == GameManager.State.LOADING and _loading.visible, "HOST enters LOADING with the loading screen visible")
	_check(NetworkSession.is_host() and NetworkSession.mode == NetworkSession.Mode.HOST and NetworkSession.get_local_slot() == 0 and NetworkSession.get_local_peer_id() == 1, "host owns the session (peer 1, slot 0)")
	_check(_menu.get_coop_status_text() == host_status, "menu shows the hosting status (\"%s\")" % _menu.get_coop_status_text())
	_check(_controls_disabled() and not _menu.visible and not _hud.visible, "co-op controls disabled, menu hidden, HUD hidden while loading")
	_check(NetworkSession.roster.size() == 1 and _name_for_slot(0) == _player_name, "roster starts with the host in slot 0")

	var playing: bool = await _wait_until(func() -> bool: return GameManager.state == GameManager.State.PLAYING, 15.0)
	_check(playing, "host reaches PLAYING within 15 s")
	if not playing:
		return
	var local := NetworkSession.get_local_player()
	_check(local != null and not local.is_remote_proxy(), "host has a local (non-proxy) player")
	if local == null:
		return
	var world := _world_root.get_child(0)
	_check(_world_root.get_child_count() == 1 and world != null and world.is_ancestor_of(local), "one world is loaded and contains the host player")
	_check(local.is_in_group("player") and NetworkSession.players.get_proxy_count() == 0, "host player is in the player group and no proxies exist yet")
	var landed: bool = await _settle_local(local, 3.0)
	_check(landed and _flat_distance(local.global_position, HOST_SPAWN) < 0.6, "host player lands IDLE near slot 0 spawn (%.2f m)" % _flat_distance(local.global_position, HOST_SPAWN))
	_hud.refresh()
	_check(_hud.get_mode() == "on_foot" and _hud.is_coop_label_visible() and _hud.get_coop_text() == COOP_HOST_1, "HUD shows on-foot co-op label 1/3 ALPHA (\"%s\")" % _hud.get_coop_text())
	await _debug_begin()
	_check(_debug_overlay.visible, "F3 shows the debug overlay")
	var dbg1: bool = await _wait_until(func() -> bool: return _debug_has_all(["NETWORK", "Mode           HOST   Slot 0", "Peers          1 / 3", "Roster         ALPHA"]), 2.5)
	_check(dbg1, "debug overlay reports HOST slot 0, 1/3 peers, roster ALPHA (\"%s\")" % _debug_network_text())
	await _debug_end()

	_write_flag("host_ready")
	print("\n-- host: waiting for BRAVO and CHARLIE --")
	var bravo_ok: bool = await _wait_for_flag("bravo_joined", 30.0)
	_check(bravo_ok, "BRAVO joined the session")
	if not bravo_ok:
		return
	var charlie_ok: bool = await _wait_for_flag("charlie_joined", 30.0)
	_check(charlie_ok, "CHARLIE joined the session")
	if not charlie_ok:
		return
	var full: bool = await _wait_until(func() -> bool: return NetworkSession.roster.size() == 3 and NetworkSession.players.get_proxy_count() == 2, 5.0)
	_check(full, "host roster reaches 3 players and 2 proxies")
	if not full:
		return
	_check(_roster_matches(["ALPHA", "BRAVO", "CHARLIE"]), "roster assigns ALPHA/BRAVO/CHARLIE to slots 0/1/2")
	_check(NetworkSession.get_roster_names() == PackedStringArray(["ALPHA", "BRAVO", "CHARLIE"]), "roster names are slot-ordered")
	var bravo_id := _peer_for_slot(1)
	var charlie_id := _peer_for_slot(2)
	_check(bravo_id > 1 and charlie_id > 1 and bravo_id != charlie_id, "clients have distinct non-host peer ids (BRAVO %d, CHARLIE %d)" % [bravo_id, charlie_id])
	var bravo_proxy := NetworkSession.players.get_proxy(bravo_id)
	var charlie_proxy := NetworkSession.players.get_proxy(charlie_id)
	_check(bravo_proxy != null and charlie_proxy != null, "host spawns proxies for BRAVO and CHARLIE")
	if bravo_proxy == null or charlie_proxy == null:
		return
	_check(bravo_proxy.name == "RemotePlayer_%d" % bravo_id and charlie_proxy.name == "RemotePlayer_%d" % charlie_id, "proxy nodes are named RemotePlayer_<peer id>")
	_check(bravo_proxy.is_remote_proxy() and bravo_proxy.get_remote_peer_id() == bravo_id and charlie_proxy.is_remote_proxy() and charlie_proxy.get_remote_peer_id() == charlie_id, "proxies report remote mode and their peer ids")
	_check(bravo_proxy.is_in_group("player") and charlie_proxy.is_in_group("player") and world.is_ancestor_of(bravo_proxy) and world.is_ancestor_of(charlie_proxy), "proxies live in the world and the player group")
	var settled: bool = await _wait_until(func() -> bool: return _flat_distance(bravo_proxy.global_position, BRAVO_SPAWN) < 1.0 and _flat_distance(charlie_proxy.global_position, CHARLIE_SPAWN) < 1.0, 4.0)
	_check(settled, "proxies stand at the slot 1/2 spawns (bravo %.2f m, charlie %.2f m)" % [_flat_distance(bravo_proxy.global_position, BRAVO_SPAWN), _flat_distance(charlie_proxy.global_position, CHARLIE_SPAWN)])
	_check(get_tree().get_nodes_in_group("player").size() == 3, "player group holds host + 2 proxies")
	_hud.refresh()
	_check(_hud.is_coop_label_visible() and _hud.get_coop_text() == COOP_HOST_3, "HUD shows 3/3 ALPHA / BRAVO / CHARLIE (\"%s\")" % _hud.get_coop_text())
	await _debug_check(["Mode           HOST   Slot 0", "Peers          3 / 3", "Roster         ALPHA / BRAVO / CHARLIE"], 2.5, "debug overlay reports HOST slot 0, 3/3 peers, slot-ordered roster")
	_write_flag("host_roster_full")

	var reject_ok: bool = await _wait_for_flag("reject_rejected", 30.0)
	_check(reject_ok, "fourth peer was rejected as the session was full")
	if not reject_ok:
		return
	await _wait_physics_frames(40)
	_check(NetworkSession.roster.size() == 3 and NetworkSession.players.get_proxy_count() == 2 and get_tree().get_nodes_in_group("player").size() == 3, "host roster is unchanged after the rejected join")
	_check(GameManager.state == GameManager.State.PLAYING and NetworkSession.is_host(), "host keeps playing after the rejected join")

	# --- Movement replication ----------------------------------------------------------
	print("\n-- host: movement replication --")
	var moved_ok: bool = await _wait_for_flag("done_move_bravo", 15.0)
	_check(moved_ok, "BRAVO finished its on-foot move")
	if not moved_ok:
		return
	var bravo_moved := _flat_distance(bravo_proxy.global_position, BRAVO_SPAWN)
	_check(bravo_moved > 2.0 and bravo_proxy.global_position.z < 15.0, "host proxy for BRAVO replicated the walk (%.2f m from spawn, z %.1f)" % [bravo_moved, bravo_proxy.global_position.z])
	var charlie_hold := _flat_distance(charlie_proxy.global_position, CHARLIE_SPAWN)
	_check(charlie_hold < 0.9, "host proxy for CHARLIE stayed at slot 2 spawn (%.2f m)" % charlie_hold)
	_check(not bravo_proxy.is_driving() and not bravo_proxy.is_dead() and not charlie_proxy.is_driving() and not charlie_proxy.is_dead(), "proxies are on foot and alive after the move")
	var charlie_move_ok: bool = await _wait_for_flag("done_move_charlie", 10.0)
	_check(charlie_move_ok, "CHARLIE observed BRAVO's replicated movement")
	_write_flag("host_checked_move")

	# --- Vehicle enter / drive / exit ---------------------------------------------------
	print("\n-- host: vehicle enter, drive, exit --")
	var enter_ok: bool = await _wait_for_flag("done_enter_bravo", 20.0)
	_check(enter_ok, "BRAVO entered the parked car")
	if not enter_ok:
		return
	var parked := world.get_node_or_null("ParkedVehicle") as VehicleController
	_check(parked != null and NetworkSession.vehicles.get_vehicle_index(parked) == 0, "ParkedVehicle is network vehicle index 0")
	if parked == null:
		return
	_check(parked.get_driver() == bravo_proxy and NetworkSession.vehicles.get_driver_peer_id(parked) == bravo_id, "host car is driven by BRAVO's proxy (peer id %d)" % NetworkSession.vehicles.get_driver_peer_id(parked))
	_check(NetworkSession.vehicles.get_local_driving_index() == -1, "host itself is not driving")
	var bravo_driving: bool = await _wait_until(func() -> bool: return bravo_proxy.is_driving(), 4.0)
	_check(bravo_driving, "host proxy for BRAVO reports driving")
	var charlie_at_car: bool = await _wait_until(func() -> bool: return _flat_distance(charlie_proxy.global_position, CHARLIE_WATCH) < 1.0, 4.0)
	_check(charlie_at_car and not charlie_proxy.is_driving() and not charlie_proxy.is_dead(), "host proxy for CHARLIE walked up to watch the car and is not driving (%.2f m)" % _flat_distance(charlie_proxy.global_position, CHARLIE_WATCH))
	_check(not parked.can_enter(), "occupied car cannot be entered")
	_write_flag("host_checked_enter")

	var peak_speed: float = await _wait_flag_tracking("done_drive_bravo", 20.0, func() -> float: return parked.get_speed_mps())
	var drive_ok: bool = _has_flag("done_drive_bravo")
	_check(drive_ok, "BRAVO finished driving")
	if not drive_ok:
		return
	var car_pos := parked.global_position
	_check(_flat_distance(car_pos, CAR_START) > 2.0 and car_pos.z < 8.5, "host car drove forward (%.2f m from start, z %.1f)" % [_flat_distance(car_pos, CAR_START), car_pos.z])
	_check(peak_speed > 2.0, "host car picked up speed while BRAVO held throttle (peak %.2f m/s)" % peak_speed)
	_check(parked.global_transform.basis.y.y > 0.9, "host car stayed upright (up.y %.2f)" % parked.global_transform.basis.y.y)
	_check(parked.get_engine_health() == 100.0 and parked.get_body_health() == 100.0, "host car took no damage while driving")
	var seated: bool = await _wait_until(func() -> bool: return bravo_proxy.global_position.distance_to(parked.get_driver_seat_world()) < 1.0, 3.0)
	var seat_gap := bravo_proxy.global_position.distance_to(parked.get_driver_seat_world())
	_check(bravo_proxy.is_driving() and seated and seat_gap < 1.5, "host proxy for BRAVO rides the driver seat (%.2f m)" % seat_gap)
	_check(NetworkSession.vehicles.get_local_driving_index() == -1, "host itself is still not driving")
	_write_flag("host_checked_drive")

	var exit_ok: bool = await _wait_for_flag("done_exit_bravo", 20.0)
	_check(exit_ok, "BRAVO exited the car")
	if not exit_ok:
		return
	_check(parked.get_driver() == null and NetworkSession.vehicles.get_driver_peer_id(parked) == 0, "host car is empty and driver peer id is 0")
	var off_seat: bool = await _wait_until(func() -> bool: return not bravo_proxy.is_driving() and not bravo_proxy.is_dead() and bravo_proxy.global_position.distance_to(parked.get_driver_seat_world()) > 0.6, 4.0)
	_check(off_seat, "host proxy for BRAVO is back on foot away from the seat (%.2f m)" % bravo_proxy.global_position.distance_to(parked.get_driver_seat_world()))
	_check(charlie_proxy != null and not charlie_proxy.is_driving(), "host proxy for CHARLIE never entered the car")
	_check(parked.can_enter(), "empty car can be entered again")
	var exit_charlie_ok: bool = await _wait_for_flag("done_exit_charlie", 10.0)
	_check(exit_charlie_ok, "CHARLIE observed the exit")
	_write_flag("host_checked_exit")

	# --- Combat: staged damage, death, respawn, clear -----------------------------------
	print("\n-- host: co-op combat (activate, staged damage, respawn, clear) --")
	var encounter := _encounter()
	_check(encounter != null, "host world has the combat encounter")
	if encounter == null:
		return
	_check(not encounter.is_active() and not encounter.is_cleared() and encounter.get_status_text() == "DORMANT", "encounter is still dormant before BRAVO reaches the yard")
	var activated: bool = await _wait_until(func() -> bool: return encounter.is_active(), 10.0)
	_check(activated, "encounter activates when BRAVO's proxy steps into the yard")
	if not activated:
		return
	_check(not encounter.is_cleared() and encounter.get_alive_count() == 3 and encounter.get_total_count() == 3, "encounter starts ACTIVE with 3 hostiles")
	var guards: Array[EnemyController] = encounter.get_enemies()
	var alerted_count := 0
	for guard: EnemyController in guards:
		if guard.is_alerted():
			alerted_count += 1
	_check(guards.size() == 3 and alerted_count == 3, "all three guards are alerted on activation (%d/3)" % alerted_count)
	# Stage: hold guard fire and freeze movement (they stay alerted but inert)
	# so the staged shot / damage / respawn checks are deterministic: clients
	# aim at stationary replicas and the host resolves the same positions.
	for guard: EnemyController in guards:
		guard.set_engagement_enabled(false)
		guard.set_physics_process(false)
	_check(NetworkSession.combat.get_enemy_count() == 3 and _guard(0) == guards[0] and _guard(1) == guards[1] and _guard(2) == guards[2], "host guard order matches CombatSync index order")

	var shot_ok: bool = await _wait_for_flag("done_shot_bravo", 30.0)
	_check(shot_ok, "BRAVO landed a pistol hit on Guard A")
	if not shot_ok:
		return
	var guard_a := guards[0]
	_check(not guard_a.is_dead() and absf(guard_a.get_health() - 36.0) <= 0.5, "host Guard A health dropped 60 -> 36 from one pistol shot (%.1f)" % guard_a.get_health())
	var hp_before := bravo_proxy.get_health()
	_check(hp_before > 35.0, "host proxy reports BRAVO's health before staged damage (%.1f)" % hp_before)
	bravo_proxy.apply_damage(30.0, guard_a.global_position)
	_write_flag("damage_sent")
	var damage_ok: bool = await _wait_for_flag("done_damage_bravo", 10.0)
	_check(damage_ok, "BRAVO applied the routed 30 damage")
	if not damage_ok:
		return
	var synced: bool = await _wait_until(func() -> bool: return bravo_proxy.get_health() <= hp_before - 29.0, 4.0)
	var drop := hp_before - bravo_proxy.get_health()
	_check(synced and drop >= 29.0 and drop <= 31.0, "host proxy health synced the routed damage (drop %.1f hp)" % drop)
	bravo_proxy.apply_damage(200.0, guard_a.global_position)
	_write_flag("lethal_sent")
	var died_ok: bool = await _wait_until(func() -> bool: return bravo_proxy.is_dead(), 4.0)
	_check(died_ok, "host proxy reports BRAVO dead after lethal routed damage")
	var respawn_ok: bool = await _wait_for_flag("done_respawn_bravo", 15.0)
	_check(respawn_ok, "BRAVO respawned at slot 1")
	if not respawn_ok:
		return
	var respawn_seen: bool = await _wait_until(func() -> bool: return not bravo_proxy.is_dead() and absf(bravo_proxy.get_health() - 100.0) <= 0.5 and _flat_distance(bravo_proxy.global_position, BRAVO_SPAWN) < 1.0 and not bravo_proxy.is_driving(), 5.0)
	_check(respawn_seen, "host proxy for BRAVO is alive at slot 1 with full health (hp %.1f, %.2f m)" % [bravo_proxy.get_health(), _flat_distance(bravo_proxy.global_position, BRAVO_SPAWN)])

	for guard: EnemyController in guards:
		if not guard.is_dead():
			guard.apply_damage(999.0, guard.global_position)
	await _wait_process_frames(2)
	_check(_all_guards_dead(), "all three guards are dead on the host")
	_check(encounter.is_cleared() and not encounter.is_active() and encounter.get_alive_count() == 0 and encounter.get_status_text() == "CLEARED", "host encounter reports CLEARED with 0 alive")
	_hud.refresh()
	_check(_hud.get_encounter_text() == ENCOUNTER_CLEARED_TEXT, "host HUD reports the yard CLEARED (\"%s\")" % _hud.get_encounter_text())
	var cleared_b: bool = await _wait_for_flag("done_cleared_bravo", 12.0)
	_check(cleared_b, "BRAVO observed the cleared encounter")
	var cleared_c: bool = await _wait_for_flag("done_cleared_charlie", 12.0)
	_check(cleared_c, "CHARLIE observed the cleared encounter")

	# --- Co-op wanted level (Heat): robbery, police replication, clear on death ---------
	print("\n-- host: co-op wanted level (Heat) --")
	var heat := _wanted()
	_check(heat != null and world.is_ancestor_of(heat) and heat.is_authority() and not heat.is_network_replica() and NetworkSession.wanted.get_director() == heat,
		"host world holds the authoritative WantedDirector wired into WantedSync")
	if heat == null:
		return
	_hud.refresh()
	_check(not heat.is_wanted() and heat.get_officer_count() == 0 and not _hud.is_wanted_label_visible() and _police_nodes_in_world(world).is_empty(),
		"host starts the co-op wanted phase clean: no heat, no officers, HUD wanted label hidden")
	_write_flag("wanted_ready")

	var robbed: bool = await _wait_for_flag("done_rob_bravo", 20.0)
	_check(robbed, "BRAVO robbed the Quick Cash kiosk")
	if not robbed:
		return
	var dispatched: bool = await _wait_until(func() -> bool: return heat.is_wanted() and heat.get_officer_count() == 4 and heat.get_stars() == 2, 4.0)
	var heat_after_rob := heat.get_heat()
	_check(dispatched and heat_after_rob >= 39.0 and heat_after_rob <= 40.01 and heat.get_wanted_text() == "WANTED [##---] 2/5",
		"BRAVO's robbery drove the host wanted level to 40 heat / 2 stars (%.1f heat, \"%s\")" % [heat_after_rob, heat.get_wanted_text()])
	var host_officers := _police_nodes_in_world(world)
	_check(host_officers.size() == 4 and NetworkSession.wanted.get_officer_count() == 4 and NetworkSession.wanted.get_alive_officer_count() == 4 and heat.get_officer_target() == 4,
		"two stars dispatch four host officers (%d police nodes, %d synced, target %d)" % [host_officers.size(), NetworkSession.wanted.get_officer_count(), heat.get_officer_target()])
	var host_ring_ok := host_officers.size() == 4
	for officer: EnemyController in host_officers:
		if officer.is_network_replica() or not officer.is_police_officer() or officer.is_in_group("enemies") or officer.get_guard_id() != &"police":
			host_ring_ok = false
		var ring_gap := _flat_distance(officer.global_position, heat.get_kiosk_position())
		if ring_gap < 28.5 or ring_gap > 31.5:
			host_ring_ok = false
	_check(host_ring_ok, "host officers are local police units spawned on the 30 m ring around the kiosk")
	_check(not heat.state.is_replica(), "host wanted state stays authoritative (not a replica)")
	_hud.refresh()
	_check(_hud.is_wanted_label_visible() and _hud.get_wanted_text() == "WANTED [##---] 2/5" and _hud.get_wanted_stars() == 2,
		"host HUD shows BRAVO's crime as WANTED [##---] 2/5 (\"%s\")" % _hud.get_wanted_text())
	_check(not _hud.is_rob_prompt_visible(), "host player away from the kiosk sees no rob prompt while wanted")

	# Debug overlay WANTED block (heat decays after the grace period, so it is not pinned).
	await _debug_begin()
	var overlay_ok: bool = await _wait_until(func() -> bool: return _debug_has_all(["WANTED", "Stars          2 / 5", "Officers       4 alive  /  4 target", "Kiosk          6.5, 14.5"]), 2.5)
	_check(overlay_ok, "host debug overlay renders the co-op WANTED block (stars %d, heat %.1f, %d alive)" % [heat.get_stars(), heat.get_heat(), heat.get_alive_officer_count()])
	await _debug_end()

	var host_positions := _officer_positions(host_officers)
	var advanced: bool = await _wait_until(func() -> bool: return _officers_moved_from(host_officers, host_positions, 2.0, true), 4.0)
	_check(advanced, "all four host officers leave PATROL and advance on the crime scene")

	var invalid_seen: bool = await _wait_for_flag("done_invalid_charlie", 10.0)
	_check(invalid_seen, "CHARLIE sent an out-of-range robbery request")
	var rejected_heat := heat.get_heat()
	_check(invalid_seen and heat.get_stars() == 2 and rejected_heat < 60.0 and heat.get_officer_count() == 4 and NetworkSession.wanted.get_officer_count() == 4,
		"host rejected CHARLIE's out-of-range robbery request: heat %.1f (not 80), 2 stars, 4 officers" % rejected_heat)
	var replicas_b: bool = await _wait_for_flag("done_replicas_bravo", 10.0)
	_check(replicas_b, "BRAVO observed four replicated police officers moving on the client")
	var replicas_c: bool = await _wait_for_flag("done_replicas_charlie", 10.0)
	_check(replicas_c, "CHARLIE observed four replicated police officers moving on the client")

	# Clear the shared wanted level through BRAVO's death (reported by the owner client).
	_write_flag("wanted_clear_now")
	var proxy_died: bool = await _wait_until(func() -> bool: return bravo_proxy.is_dead(), 4.0)
	_check(proxy_died, "host proxy for BRAVO reports dead after BRAVO's wanted death")
	var cleared_host: bool = await _wait_until(func() -> bool: return _host_wanted_cleared(heat), 4.0)
	_check(cleared_host, "BRAVO's death cleared the shared wanted level on the host and withdrew every officer (heat %.1f, %d officers)" % [heat.get_heat(), heat.get_officer_count()])
	var police_gone: bool = await _wait_until(func() -> bool: return _police_nodes_in_world(world).is_empty(), 2.0)
	_check(police_gone, "host police group is empty after the withdrawal")
	_hud.refresh()
	_check(not _hud.is_wanted_label_visible() and not _hud.is_rob_prompt_visible() and heat.get_wanted_text() == "WANTED [-----] 0/5",
		"host HUD hides the wanted label after the shared level cleared")
	_check(not heat.is_busted_banner_visible() and not _hud.is_busted_banner_visible(), "a wanted death clears heat without a BUSTED banner on the host")
	await _wait_for_flag("done_wanted_death_bravo", 10.0)
	var wanted_respawn_ok: bool = await _wait_until(func() -> bool: return not bravo_proxy.is_dead() and absf(bravo_proxy.get_health() - 100.0) <= 0.5 and _flat_distance(bravo_proxy.global_position, BRAVO_SPAWN) < 1.0 and not bravo_proxy.is_driving(), 6.0)
	_check(wanted_respawn_ok, "host proxy for BRAVO respawns at slot 1 with full health after the wanted death (hp %.1f, %.2f m)" % [bravo_proxy.get_health(), _flat_distance(bravo_proxy.global_position, BRAVO_SPAWN)])
	_check(not heat.is_wanted() and heat.get_officer_count() == 0 and _police_nodes_in_world(world).is_empty(), "wanted level stays cleared after BRAVO respawns")
	var wanted_b: bool = await _wait_for_flag("done_wanted_bravo", 10.0)
	_check(wanted_b, "BRAVO confirmed the cleared wanted level and clean respawn")
	var wanted_c: bool = await _wait_for_flag("done_wanted_charlie", 10.0)
	_check(wanted_c, "CHARLIE confirmed the cleared wanted level and withdrawn police replicas")

	# --- CHARLIE leaves; host quits to menu; BRAVO follows -------------------------------
	print("\n-- host: CHARLIE leaves, host returns to menu, BRAVO follows --")
	_write_flag("start_leave")
	var leave_b: bool = await _wait_for_flag("done_leave_bravo", 15.0)
	_check(leave_b, "BRAVO saw CHARLIE leave")
	var leave_c: bool = await _wait_for_flag("done_leave_charlie", 15.0)
	_check(leave_c, "CHARLIE left (paused, quit to menu)")
	if not (leave_b and leave_c):
		return
	var two: bool = await _wait_until(func() -> bool: return NetworkSession.roster.size() == 2 and NetworkSession.players.get_proxy_count() == 1 and NetworkSession.players.get_proxy(charlie_id) == null and world.get_node_or_null("RemotePlayer_%d" % charlie_id) == null and get_tree().get_nodes_in_group("player").size() == 2, 5.0)
	_check(two, "host removed CHARLIE: roster 2, one proxy, player group 2")
	_check(NetworkSession.players.get_proxy(bravo_id) != null and NetworkSession.get_peer_ids_sorted().size() == 2, "BRAVO's proxy remains and the roster holds 2 peer ids")
	_check(_roster_matches(["ALPHA", "BRAVO"]) and NetworkSession.get_local_slot() == 0 and NetworkSession.get_local_name() == "ALPHA", "host roster is ALPHA / BRAVO with host in slot 0")
	_hud.refresh()
	_check(_hud.is_coop_label_visible() and _hud.get_coop_text() == COOP_HOST_2, "host HUD shows 2/3 ALPHA / BRAVO (\"%s\")" % _hud.get_coop_text())
	await _debug_check(["Mode           HOST   Slot 0", "Peers          2 / 3", "Roster         ALPHA / BRAVO"], 2.5, "host debug overlay reports 2/3 ALPHA / BRAVO")

	await _tap_action("pause")
	_check(GameManager.state == GameManager.State.PAUSED and get_tree().paused and _pause_menu.visible, "host pauses locally: PAUSED, tree paused, pause menu visible")
	_quit_to_menu_button.pressed.emit()
	await _wait_process_frames(3)
	_menu_after_session_checks("host", [MainMenu.DEFAULT_STATUS])
	var disconnect_b: bool = await _wait_for_flag("done_disconnect_bravo", 15.0)
	_check(disconnect_b, "BRAVO saw the host end the session")


# --- BRAVO ---------------------------------------------------------------------------

## Polls until [param node] moves less than [param tolerance] metres between
## two samples (used to let interpolated replicas settle on stationary targets).
func _wait_stationary(node: Node3D, tolerance: float, timeout_sec: float) -> bool:
	var deadline: int = Time.get_ticks_msec() + int(timeout_sec * 1000.0)
	var previous := node.global_position
	while Time.get_ticks_msec() < deadline:
		for i: int in 8:
			await get_tree().process_frame
		var current := node.global_position
		if _flat_distance(current, previous) < tolerance:
			return true
		previous = current
	return false


func _run_bravo() -> void:
	print("\n-- bravo: joining as slot 1 --")
	_name_edit.text = _player_name
	_address_edit.text = _address
	_port_edit.text = str(_port)
	_join_button.pressed.emit()
	_check(GameManager.state == GameManager.State.MAIN_MENU and NetworkSession.is_joining() and NetworkSession.mode == NetworkSession.Mode.JOINING, "join enters JOINING while the menu stays up")
	_check(_status_label.text == "Connecting to %s:%d..." % [_address, _port], "menu shows the connecting status (\"%s\")" % _status_label.text)
	_check(_controls_disabled() and _menu.visible and not _hud.visible, "co-op controls disabled, menu visible, HUD hidden while joining")
	_check(_world_root.get_child_count() == 0 and not NetworkSession.is_online(), "no world is loaded while joining")

	var joined: bool = await _wait_until(func() -> bool: return GameManager.state == GameManager.State.PLAYING and NetworkSession.is_client(), 15.0)
	_check(joined, "BRAVO joins and reaches PLAYING within 15 s")
	if not joined:
		return
	var local := NetworkSession.get_local_player()
	_check(local != null and not local.is_remote_proxy(), "client has a local (non-proxy) player")
	if local == null:
		return
	var world := _world_root.get_child(0)
	_check(_world_root.get_child_count() == 1 and world != null and world.is_ancestor_of(local), "one world is loaded and contains the local player")
	_check(NetworkSession.is_client() and NetworkSession.mode == NetworkSession.Mode.CLIENT and NetworkSession.get_local_slot() == 1 and NetworkSession.get_mode_name() == "CLIENT", "client runs as CLIENT in slot 1")
	_check(NetworkSession.get_local_peer_id() > 1 and NetworkSession.get_local_name() == "BRAVO", "client has a non-host peer id (%d) and name BRAVO" % NetworkSession.get_local_peer_id())
	var roster2: bool = await _wait_until(func() -> bool: return NetworkSession.roster.size() == 2 and NetworkSession.players.get_proxy_count() == 1 and local.is_on_floor() and local.get_state_name() == "IDLE", 8.0)
	_check(roster2, "roster reaches 2 players with the host proxy and the local player settles on the floor (state %s)" % local.get_state_name())
	_check(_roster_matches(["ALPHA", "BRAVO"]) and NetworkSession.get_roster_names() == PackedStringArray(["ALPHA", "BRAVO"]), "roster is slot-ordered ALPHA / BRAVO (\"%s\")" % " / ".join(NetworkSession.get_roster_names()))
	var host_proxy := NetworkSession.players.get_proxy(1)
	_check(host_proxy != null and host_proxy.name == "RemotePlayer_1" and host_proxy.is_remote_proxy() and host_proxy.get_remote_peer_id() == 1 and host_proxy.is_in_group("player") and world.is_ancestor_of(host_proxy), "client spawns the host proxy RemotePlayer_1 in the world and player group")
	var host_seen: bool = await _wait_until(func() -> bool: return host_proxy != null and _flat_distance(host_proxy.global_position, HOST_SPAWN) < 1.0, 4.0)
	var host_gap := _flat_distance(host_proxy.global_position, HOST_SPAWN) if host_proxy != null else -1.0
	_check(host_seen, "host proxy stands at the slot 0 spawn (%.2f m)" % host_gap)
	_check(local.is_on_floor() and _flat_distance(local.global_position, BRAVO_SPAWN) < 0.6 and absf(local.get_health() - 100.0) <= 0.5, "local player stands alive at the slot 1 spawn (%.2f m, hp %.1f)" % [_flat_distance(local.global_position, BRAVO_SPAWN), local.get_health()])
	_check(get_tree().get_nodes_in_group("player").size() == 2, "player group holds the local player and the host proxy")
	_hud.refresh()
	_check(_hud.get_mode() == "on_foot" and _hud.is_coop_label_visible() and _hud.get_coop_text() == COOP_CLIENT_2, "HUD shows the on-foot 2/3 client label (\"%s\")" % _hud.get_coop_text())
	await _debug_check(["NETWORK", "Mode           CLIENT   Slot 1", "Peers          2 / 3", "Roster         ALPHA / BRAVO"], 2.5, "debug overlay reports CLIENT slot 1, 2/3 peers, roster ALPHA / BRAVO")
	_write_flag("bravo_joined")

	print("\n-- bravo: CHARLIE joins --")
	var three: bool = await _wait_until(func() -> bool: return NetworkSession.roster.size() == 3 and NetworkSession.players.get_proxy_count() == 2, 20.0)
	_check(three, "roster reaches 3 players with 2 proxies")
	if not three:
		return
	var charlie_id := _peer_for_slot(2)
	_check(charlie_id > 1 and charlie_id != NetworkSession.get_local_peer_id(), "CHARLIE has a distinct non-host peer id (%d)" % charlie_id)
	_check(_roster_matches(["ALPHA", "BRAVO", "CHARLIE"]) and NetworkSession.get_roster_names() == PackedStringArray(["ALPHA", "BRAVO", "CHARLIE"]), "roster is slot-ordered ALPHA / BRAVO / CHARLIE")
	var charlie_proxy := NetworkSession.players.get_proxy(charlie_id)
	_check(charlie_proxy != null and charlie_proxy.name == "RemotePlayer_%d" % charlie_id and charlie_proxy.is_remote_proxy() and charlie_proxy.get_remote_peer_id() == charlie_id and charlie_proxy.is_in_group("player") and world.is_ancestor_of(charlie_proxy), "client spawns CHARLIE's proxy RemotePlayer_<id> in the world and player group")
	var placed: bool = await _wait_until(func() -> bool: return charlie_proxy != null and _flat_distance(charlie_proxy.global_position, CHARLIE_SPAWN) < 1.0 and host_proxy != null and _flat_distance(host_proxy.global_position, HOST_SPAWN) < 1.0 and _flat_distance(local.global_position, BRAVO_SPAWN) < 0.6, 5.0)
	var charlie_gap := _flat_distance(charlie_proxy.global_position, CHARLIE_SPAWN) if charlie_proxy != null else -1.0
	var host_gap2 := _flat_distance(host_proxy.global_position, HOST_SPAWN) if host_proxy != null else -1.0
	_check(placed, "proxies stand at their slot spawns and the local player stays at slot 1 (charlie %.2f m, host %.2f m)" % [charlie_gap, host_gap2])
	_check(get_tree().get_nodes_in_group("player").size() == 3, "player group holds the local player and 2 proxies")
	_hud.refresh()
	_check(_hud.is_coop_label_visible() and _hud.get_coop_text() == COOP_CLIENT_3, "HUD shows the 3/3 client label (\"%s\")" % _hud.get_coop_text())
	await _debug_check(["Mode           CLIENT   Slot 1", "Peers          3 / 3", "Roster         ALPHA / BRAVO / CHARLIE"], 2.5, "debug overlay reports CLIENT slot 1, 3/3 peers, full roster")

	# --- On-foot movement ---------------------------------------------------------------
	print("\n-- bravo: on-foot movement --")
	var roster_ready: bool = await _wait_for_flag("host_roster_full", 20.0)
	_check(roster_ready, "host confirmed the full roster")
	if not roster_ready:
		return
	var move_start := local.global_position
	Input.action_press("move_forward")
	await _wait_physics_frames(60)
	Input.action_release("move_forward")
	await _wait_physics_frames(6)
	var moved := _flat_distance(local.global_position, move_start)
	var moved_z := move_start.z - local.global_position.z
	_check(moved > 2.5 and moved_z > 2.5, "local player walked forward on the client (%.2f m, dz %.2f)" % [moved, moved_z])
	_check(local.is_on_floor() and local.get_state_name() == "IDLE" and not local.is_driving() and not local.is_dead(), "local player is on foot, idle and alive after walking (state %s)" % local.get_state_name())
	_hud.refresh()
	_check(_hud.get_mode() == "on_foot" and _hud.get_coop_text() == COOP_CLIENT_3, "HUD stays on foot with the full co-op label (\"%s\")" % _hud.get_coop_text())
	_write_flag("done_move_bravo")

	# --- Vehicle enter --------------------------------------------------------------------
	print("\n-- bravo: entering the parked car --")
	var move_seen: bool = await _wait_for_flag("host_checked_move", 15.0)
	_check(move_seen, "host confirmed BRAVO's movement replication")
	if not move_seen:
		return
	local.global_position = CAR_APPROACH
	local.velocity = Vector3.ZERO
	await _wait_physics_frames(30)
	var parked := NetworkSession.vehicles.get_vehicle_by_index(0)
	_check(parked != null and parked.name == "ParkedVehicle" and NetworkSession.vehicles.get_vehicle_index(parked) == 0, "client's parked car is network vehicle index 0")
	if parked == null:
		return
	_check(parked.is_network_replica() and parked.get_driver() == null and parked.get_network_index() == 0, "parked car is an empty replica on the client")
	var near_prompt: bool = await _wait_until(func() -> bool: return local.is_on_floor() and local.get_nearby_vehicle() == parked, 3.0)
	_check(near_prompt, "local player is on the floor and detects the parked car within range (floor %s, local %.1f, %.1f, %.1f)" % [str(local.is_on_floor()), local.global_position.x, local.global_position.y, local.global_position.z])
	_hud.refresh()
	_check(_hud.get_mode() == "on_foot" and _hud.is_enter_prompt_visible() and _hud.get_prompt_text() == PROMPT_ENTER_S4, "HUD shows the enter prompt (\"%s\")" % _hud.get_prompt_text())
	await _tap_action("interact")
	var driving: bool = await _wait_until(func() -> bool: return local.is_driving(), 3.0)
	_check(driving, "client enters the parked car after the host confirms")
	if not driving:
		return
	await _wait_process_frames(3)
	var shape := local.get_node("CollisionShape3D") as CollisionShape3D
	var visual := local.get_node("Visual") as Node3D
	var chase := parked.get_chase_camera()
	var chase_camera := parked.get_node_or_null("ChaseCamera/SpringArm3D/Camera3D") as Camera3D
	var player_camera := local.get_camera()
	_check(local.get_vehicle() == parked and parked.get_driver() == local and NetworkSession.vehicles.get_local_driving_index() == 0, "local player is the confirmed driver of vehicle 0")
	_check(local.get_state_name() == "DRIVING" and not visual.visible and shape.disabled, "client player enters DRIVING, hidden and without collision")
	_check(local.global_position.distance_to(parked.get_driver_seat_world()) < 0.2, "client player rides the driver seat anchor (%.2f m)" % local.global_position.distance_to(parked.get_driver_seat_world()))
	_check(chase != null and chase.is_active() and chase.is_current() and chase_camera != null and get_viewport().get_camera_3d() == chase_camera, "vehicle chase camera is active, current and rendered")
	_check(player_camera != null and not player_camera.current, "on-foot camera is released while driving")
	_hud.refresh()
	_check(_hud.get_mode() == "driving" and _hud.is_vehicle_panel_visible() and _hud.get_displayed_vehicle_name() == "Vantage S4" and _hud.get_displayed_gear() == "N" and _hud.get_speed_text() == "0", "HUD switches to driving mode with Vantage S4 in N at 0 km/h (gear %s, speed %s)" % [_hud.get_displayed_gear(), _hud.get_speed_text()])
	_check(not _hud.is_enter_prompt_visible() and not _hud.is_weapon_panel_visible() and not _hud.is_health_panel_visible() and not _hud.is_crosshair_visible() and not _hud.is_combat_controls_visible(), "driving hides the enter prompt and all combat widgets")
	_check(_hud.is_coop_label_visible() and _hud.get_coop_text() == COOP_CLIENT_3, "driving keeps the 3/3 co-op label (\"%s\")" % _hud.get_coop_text())
	_write_flag("done_enter_bravo")

	# --- Drive ----------------------------------------------------------------------------
	print("\n-- bravo: driving the car --")
	var enter_seen: bool = await _wait_for_flag("host_checked_enter", 15.0)
	_check(enter_seen, "host confirmed BRAVO's enter")
	if not enter_seen:
		return
	var drive_start := parked.global_position
	Input.action_press("move_forward")
	await _wait_physics_frames(75)
	Input.action_release("move_forward")
	await _wait_physics_frames(6)
	var rolled: bool = await _wait_until(func() -> bool: return _flat_distance(parked.global_position, drive_start) > 2.0, 1.0)
	var driven := _flat_distance(parked.global_position, drive_start)
	var driven_z := drive_start.z - parked.global_position.z
	var speed := parked.get_speed_mps()
	var forward_speed := parked.get_forward_speed()
	_check(rolled and driven > 2.0 and driven_z > 2.0, "replicated car drove forward on the client (%.2f m, dz %.2f)" % [driven, driven_z])
	_check(speed > 1.0 and forward_speed > 1.0 and parked.get_gear() == "D", "replicated car is rolling forward in gear D (%.2f m/s, forward %.2f)" % [speed, forward_speed])
	_check(parked.get_driver() == local and parked.is_network_replica() and local.is_driving() and local.get_vehicle() == parked, "local player still drives the replicated car")
	_check(local.global_position.distance_to(parked.get_driver_seat_world()) < 0.3, "hidden driver keeps riding the seat anchor (%.2f m)" % local.global_position.distance_to(parked.get_driver_seat_world()))
	_hud.refresh()
	_check(_hud.get_mode() == "driving" and _hud.get_displayed_gear() == "D" and _hud.is_vehicle_panel_visible(), "HUD is in driving mode and shows gear D")
	var speed_text := _hud.get_speed_text()
	var expected_speed_text := "%d" % int(roundf(parked.get_speed_kmh()))
	_check(speed_text.is_valid_int() and int(speed_text) > 10 and absi(int(speed_text) - int(expected_speed_text)) <= 1, "HUD speed text tracks the car speed (%s km/h, expected %s)" % [speed_text, expected_speed_text])
	_check(_hud.is_coop_label_visible() and _hud.get_coop_text() == COOP_CLIENT_3, "driving keeps the 3/3 co-op label (\"%s\")" % _hud.get_coop_text())
	_write_flag("done_drive_bravo")

	# --- Exit -----------------------------------------------------------------------------
	print("\n-- bravo: exiting the car --")
	var drive_seen: bool = await _wait_for_flag("host_checked_drive", 15.0)
	_check(drive_seen, "host confirmed BRAVO's drive")
	if not drive_seen:
		return
	await _tap_action("interact")
	var exited: bool = await _wait_until(func() -> bool: return not local.is_driving(), 3.0)
	_check(exited, "client exits the car after the host confirms")
	if not exited:
		return
	await _wait_process_frames(6)
	_check(local.get_state_name() != "DRIVING" and local.get_vehicle() == null and parked.get_driver() == null and NetworkSession.vehicles.get_local_driving_index() == -1, "client player is on foot and the car is empty (state %s)" % local.get_state_name())
	_check(visual.visible and local.global_position.distance_to(parked.get_driver_seat_world()) > 0.8, "client player is visible and placed outside the car (%.2f m from the seat)" % local.global_position.distance_to(parked.get_driver_seat_world()))
	_check(player_camera != null and player_camera.current and get_viewport().get_camera_3d() == player_camera, "on-foot camera is restored and rendered")
	_check(chase == null or (not chase.is_active() and not chase.is_current()), "chase camera is released")
	var reenabled: bool = await _wait_until(func() -> bool: return not shape.disabled, 1.5)
	_check(reenabled, "player collision is re-enabled after exiting")
	var exit_landed: bool = await _wait_until(func() -> bool: return local.is_on_floor(), 2.5)
	_check(exit_landed, "client player lands on the floor after exiting")
	var prompt_back: bool = await _wait_until(func() -> bool: return local.get_nearby_vehicle() == parked, 2.5)
	_check(prompt_back, "exited player detects the parked car again")
	_hud.refresh()
	_check(_hud.get_mode() == "on_foot" and _hud.is_enter_prompt_visible() and _hud.get_prompt_text() == PROMPT_ENTER_S4, "HUD returns on foot with the re-entry prompt (\"%s\")" % _hud.get_prompt_text())
	_check(_hud.is_weapon_panel_visible() and _hud.is_health_panel_visible() and not _hud.is_vehicle_panel_visible(), "HUD restores the combat panels and hides the vehicle panel")
	_check(_hud.is_coop_label_visible() and _hud.get_coop_text() == COOP_CLIENT_3, "HUD keeps the 3/3 co-op label (\"%s\")" % _hud.get_coop_text())
	_write_flag("done_exit_bravo")

	# --- Co-op combat: attack, routed damage, death, respawn -----------------------------
	print("\n-- bravo: co-op combat --")
	local.global_position = YARD_SPOT
	local.velocity = Vector3.ZERO
	await _wait_physics_frames(35)
	var encounter := _encounter()
	_check(encounter != null, "client world has the combat encounter")
	if encounter == null:
		return
	var active: bool = await _wait_until(func() -> bool: return encounter.is_active() and not encounter.is_cleared() and encounter.get_alive_count() == 3 and encounter.get_status_text() == "ACTIVE" and _all_guards_replica(), 10.0)
	_check(active, "client encounter replica is ACTIVE with 3 replicated guards (status %s, alive %d)" % [encounter.get_status_text(), encounter.get_alive_count()])
	_hud.refresh()
	_check(_hud.get_encounter_text() == ENCOUNTER_ACTIVE_TEXT, "client HUD shows the yard ACTIVE with 3/3 hostiles (\"%s\")" % _hud.get_encounter_text())
	var combat := local.get_combat()
	var pistol_data := combat.get_weapon_data() if combat != null else null
	_check(combat != null and combat.get_current_index() == 0 and pistol_data != null and pistol_data.display_name == "Vanguard P9" and combat.get_magazine() == 12 and combat.get_reserve() == 48, "local loadout starts on the Vanguard P9 with 12 / 48")
	if combat == null:
		return
	var guard_a := _guard(0)
	var guard_a_hp := guard_a.get_health() if guard_a != null else -1.0
	_check(guard_a != null and not guard_a.is_dead() and absf(guard_a_hp - 60.0) <= 0.5, "guard A replica starts alive at 60 hp (%.1f)" % guard_a_hp)
	if guard_a == null:
		return
	# The host froze the guards once they were alerted; let the 10 Hz replicas
	# settle on those stationary positions before aiming at Guard A.
	var stationary: bool = await _wait_stationary(guard_a, 0.01, 3.0)
	_check(stationary and not guard_a.is_dead() and absf(guard_a.get_health() - 60.0) <= 0.5, "guard A replica settles on the host's frozen position (%.2f, %.1f, %.2f, hp %.1f)" % [guard_a.global_position.x, guard_a.global_position.y, guard_a.global_position.z, guard_a.get_health()])
	var shots := 0
	var hit := false
	for attempt: int in 4:
		var ready: bool = await _wait_until(func() -> bool: return combat.get_current_weapon() != null and combat.get_current_weapon().can_fire(), 2.0)
		if not ready:
			break
		local.look_at_point(guard_a.global_position + Vector3(0.0, 1.0, 0.0))
		await _wait_physics_frames(1)
		Input.action_press("shoot")
		await _wait_physics_frames(2)
		Input.action_release("shoot")
		await _wait_physics_frames(1)
		shots += 1
		hit = await _wait_until(func() -> bool: return guard_a.is_dead() or guard_a.get_health() < 59.5, 1.5)
		if hit:
			break
	_check(shots >= 1 and hit, "client shot hit Guard A via host resolution (shots %d, replica hp %.1f)" % [shots, guard_a.get_health()])
	_check(not guard_a.is_dead() and absf(guard_a.get_health() - 36.0) <= 0.5, "guard A replica shows 60 -> 36 hp after one pistol hit (%.1f)" % guard_a.get_health())
	_check(combat.get_magazine() == 12 - shots and combat.get_reserve() == 48, "local ammo reflects the shots fired (%d / 48)" % combat.get_magazine())
	_hud.refresh()
	_check(_hud.get_displayed_magazine() == 12 - shots and _hud.get_displayed_reserve() == 48, "HUD shows %d / 48 after the shot (\"%d\" / \"/ %d\")" % [12 - shots, _hud.get_displayed_magazine(), _hud.get_displayed_reserve()])
	_check(_hud.is_coop_label_visible() and _hud.get_coop_text() == COOP_CLIENT_3, "combat keeps the 3/3 co-op label (\"%s\")" % _hud.get_coop_text())

	print("\n-- bravo: routed damage, death and respawn --")
	var hp_before := local.get_health()
	_check(hp_before > 35.0 and not local.is_dead(), "local player is alive before staged damage (hp %.1f)" % hp_before)
	_write_flag("done_shot_bravo")
	var hurt: bool = await _wait_until(func() -> bool: return local.is_dead() or local.get_health() <= hp_before - 29.0, 6.0)
	_check(hurt, "routed 30 damage reached the owner client (hp %.1f)" % local.get_health())
	var drop := hp_before - local.get_health()
	_check(not local.is_dead() and drop >= 29.0 and drop <= 31.0 and absf(local.get_health() - 70.0) <= 0.5, "local health dropped by the routed 30 damage (drop %.1f, hp %.1f)" % [drop, local.get_health()])
	_hud.refresh()
	_check(_hud.get_health_text() == "70 / 100" and absf(_hud.get_displayed_health() - local.get_health()) <= 0.5, "HUD shows 70 / 100 after the hit (\"%s\")" % _hud.get_health_text())
	_check(_health_state_label.text == "HURT" and _hud.is_health_panel_visible() and _hud.is_crosshair_visible() and _hud.is_weapon_panel_visible(), "HUD marks the player HURT with health, weapon and crosshair visible (\"%s\")" % _health_state_label.text)
	_write_flag("done_damage_bravo")

	var lethal: bool = await _wait_for_flag("lethal_sent", 15.0)
	_check(lethal, "host sent the lethal routed damage")
	if not lethal:
		return
	var died: bool = await _wait_until(func() -> bool: return local.is_dead(), 3.0)
	_check(died and local.get_health() == 0.0 and local.get_state_name() == "DEAD", "local player dies at 0 hp after the lethal routed damage (hp %.1f, state %s)" % [local.get_health(), local.get_state_name()])
	_hud.refresh()
	_check(_hud.get_displayed_health() == 0.0 and _hud.get_health_text() == "0 / 100" and not _hud.is_crosshair_visible(), "HUD shows 0 / 100 and hides the crosshair while dead")
	_check(_health_state_label.text.begins_with("DOWN — RESPAWN ") and _hud.get_weapon_status_text() == "DOWN" and _hud.is_health_panel_visible() and _hud.is_weapon_panel_visible(), "HUD shows the respawn countdown and DOWN weapon status (\"%s\")" % _health_state_label.text)
	_check(_hud.is_coop_label_visible() and _hud.get_coop_text() == COOP_CLIENT_3, "death keeps the 3/3 co-op label (\"%s\")" % _hud.get_coop_text())
	var dead_pos := local.global_position
	Input.action_press("move_forward")
	await _wait_physics_frames(10)
	Input.action_release("move_forward")
	_check(local.global_position.distance_to(dead_pos) < 0.05 and local.is_dead(), "dead player ignores movement input (moved %.3f m)" % local.global_position.distance_to(dead_pos))
	var respawned: bool = await _wait_until(func() -> bool: return not local.is_dead() and local.get_health() >= 99.5, 5.0)
	_check(respawned, "local player respawns after the delay (hp %.1f)" % local.get_health())
	if not respawned:
		return
	await _wait_physics_frames(4)
	var respawn_landed: bool = await _wait_until(func() -> bool: return local.is_on_floor(), 2.5)
	await _wait_physics_frames(2)
	_check(respawn_landed and local.is_on_floor() and local.get_state_name() == "IDLE" and local.get_health() == 100.0, "respawn restores 100 hp, IDLE and floor contact (landed %s, state %s, hp %.1f)" % [str(respawn_landed), local.get_state_name(), local.get_health()])
	_check(_flat_distance(local.global_position, BRAVO_SPAWN) < 0.6 and not local.is_driving() and not local.is_dead(), "respawn returns the player to the slot 1 spawn on foot (%.2f m)" % _flat_distance(local.global_position, BRAVO_SPAWN))
	var respawn_shape := local.get_node("CollisionShape3D") as CollisionShape3D
	var respawn_visual := local.get_node("Visual") as Node3D
	_check(not respawn_shape.disabled and respawn_visual.visible and respawn_visual.rotation.length() < 0.01, "respawn restores collision, upright model and visibility")
	_check(player_camera != null and player_camera.current and get_viewport().get_camera_3d() == player_camera, "respawn keeps the on-foot camera current")
	_check(combat.get_current_index() == 0 and combat.get_weapon_data().display_name == "Vanguard P9" and combat.get_magazine() == 12 and combat.get_reserve() == 48, "respawn resets the loadout to the pistol 12 / 48")
	var shotgun_state := combat.get_weapon_state(1)
	var carbine_state := combat.get_weapon_state(2)
	_check(shotgun_state != null and carbine_state != null and shotgun_state.get_magazine() == 6 and shotgun_state.get_reserve() == 24 and carbine_state.get_magazine() == 30 and carbine_state.get_reserve() == 90, "respawn resupplies every carried weapon")
	_hud.refresh()
	_check(_hud.get_health_text() == "100 / 100" and _health_state_label.text == "STABLE" and _hud.is_crosshair_visible(), "HUD returns to 100 / 100 STABLE with the crosshair (\"%s\" / \"%s\")" % [_hud.get_health_text(), _health_state_label.text])
	_check(_hud.get_displayed_weapon_name() == "Vanguard P9" and _hud.get_displayed_magazine() == 12 and _hud.get_displayed_reserve() == 48 and _hud.get_weapon_status_text() == "READY", "HUD shows the Vanguard P9 at 12 / 48 READY")
	_check(_hud.get_mode() == "on_foot" and _hud.is_coop_label_visible() and _hud.get_coop_text() == COOP_CLIENT_3, "HUD returns on foot with the 3/3 co-op label (\"%s\")" % _hud.get_coop_text())
	_write_flag("done_respawn_bravo")

	# --- Yard cleared ---------------------------------------------------------------------
	var cleared: bool = await _wait_until(func() -> bool: return encounter.is_cleared() and not encounter.is_active() and encounter.get_alive_count() == 0 and _all_guards_dead(), 12.0)
	_check(cleared, "client encounter replica reports CLEARED with 0 alive and all guards dead (status %s, alive %d)" % [encounter.get_status_text(), encounter.get_alive_count()])
	_hud.refresh()
	_check(_hud.get_encounter_text() == ENCOUNTER_CLEARED_TEXT, "client HUD reports the yard CLEARED (\"%s\")" % _hud.get_encounter_text())
	_check(_hud.is_coop_label_visible() and _hud.get_coop_text() == COOP_CLIENT_3, "clearing the yard keeps the 3/3 co-op label (\"%s\")" % _hud.get_coop_text())
	_write_flag("done_cleared_bravo")

	# --- Co-op wanted level (Heat): kiosk robbery, police replicas, clear on death -------
	print("\n-- bravo: co-op wanted level (Heat) --")
	var heat_start: bool = await _wait_for_flag("wanted_ready", 20.0)
	_check(heat_start, "host started the co-op wanted phase")
	if not heat_start:
		return
	var heat := _wanted()
	_check(heat != null and world.is_ancestor_of(heat) and heat.is_network_replica() and not heat.is_authority() and NetworkSession.wanted.get_director() == heat,
		"client WantedDirector is a passive replica wired into WantedSync")
	if heat == null:
		return
	_hud.refresh()
	_check(not heat.is_wanted() and heat.get_officer_count() == 0 and not _hud.is_wanted_label_visible() and _police_nodes_in_world(world).is_empty(),
		"client starts the wanted phase clean: no heat, no replicas, HUD wanted label hidden")

	# BRAVO walks up to the Quick Cash kiosk and robs it (the host validates the proxy).
	local.global_position = KIOSK_SPOT
	local.velocity = Vector3.ZERO
	await _wait_physics_frames(30)
	_hud.refresh()
	_check(local.is_on_floor() and heat.is_player_near_kiosk(local), "BRAVO stands on foot at the kiosk inside the rob prompt radius (%.2f m)" % _flat_distance(local.global_position, heat.get_kiosk_position()))
	_check(_hud.get_mode() == "on_foot" and _hud.is_rob_prompt_visible() and _hud.get_rob_prompt_text() == "[F]  Rob Quick Cash",
		"client HUD shows \"[F]  Rob Quick Cash\" at the kiosk (\"%s\")" % _hud.get_rob_prompt_text())
	await _tap_action("rob")
	_write_flag("done_rob_bravo")

	var wanted_seen: bool = await _wait_until(func() -> bool: return heat.is_wanted() and heat.get_stars() == 2 and heat.get_officer_count() == 4, 5.0)
	var client_heat := heat.get_heat()
	_check(wanted_seen and client_heat >= 39.0 and client_heat <= 40.5 and heat.state.is_replica(),
		"host replicated BRAVO's robbery to the client: %.1f heat / 2 stars (replica %s)" % [client_heat, str(heat.state.is_replica())])
	_hud.refresh()
	_check(_hud.is_wanted_label_visible() and _hud.get_wanted_text() == "WANTED [##---] 2/5" and _hud.get_wanted_stars() == 2,
		"client HUD shows the replicated wanted label (\"%s\")" % _hud.get_wanted_text())
	_check(_hud.is_rob_prompt_visible(), "rob prompt stays available at the kiosk on the client while wanted")

	var replicas_ok: bool = await _wait_until(func() -> bool: return _replicas_ok(_police_nodes_in_world(world), heat.get_kiosk_position()), 4.0)
	var replicas: Array[EnemyController] = _police_nodes_in_world(world)
	_check(replicas_ok and NetworkSession.wanted.get_officer_count() == 4 and NetworkSession.wanted.get_alive_officer_count() == 4,
		"client spawned four inert PoliceOfficerNet_<id> replicas in the world (%d police nodes, %d synced, %d alive)" % [replicas.size(), NetworkSession.wanted.get_officer_count(), NetworkSession.wanted.get_alive_officer_count()])
	_check(heat.get_active_officers().size() == 4 and heat.get_officer_count() == 4, "client director resolves officers through WantedSync replicas")

	var replica_positions := _officer_positions(replicas)
	var replicas_moved: bool = await _wait_until(func() -> bool: return _officers_moved_from(replicas, replica_positions, 1.5, false), 5.0)
	_check(replicas_moved, "all four police replicas replicate the host pursuit (each moved 1.5+ m from its spawn point)")

	await _debug_begin()
	var overlay_ok: bool = await _wait_until(func() -> bool: return _debug_has_all(["WANTED", "Stars          2 / 5", "Officers       4 alive  /  4 target", "Kiosk          6.5, 14.5"]), 2.5)
	_check(overlay_ok, "client debug overlay renders the replicated WANTED block (stars %d, %d alive, %d replicas)" % [heat.get_stars(), heat.get_alive_officer_count(), replicas.size()])
	await _debug_end()
	_write_flag("done_replicas_bravo")

	var clear_now: bool = await _wait_for_flag("wanted_clear_now", 15.0)
	_check(clear_now, "host started the wanted-clear step")
	if not clear_now:
		return
	local.apply_damage(999.0)
	_check(local.is_dead() and local.get_health() == 0.0 and local.get_state_name() == "DEAD", "BRAVO dies from lethal damage while wanted (hp %.1f, state %s)" % [local.get_health(), local.get_state_name()])
	var wanted_cleared: bool = await _wait_until(func() -> bool: return _client_wanted_cleared(heat, world), 3.0)
	var leftover_police := _police_nodes_in_world(world)
	_check(wanted_cleared, "BRAVO's death cleared the wanted level on the client and despawned every police replica (heat %.1f, %d police nodes left)" % [heat.get_heat(), leftover_police.size()])
	_hud.refresh()
	_check(not _hud.is_wanted_label_visible() and _hud.get_wanted_text() == "" and not _hud.is_rob_prompt_visible(), "client HUD hides the wanted label while dead after the clear")
	_check(not heat.is_busted_banner_visible() and not _hud.is_busted_banner_visible(), "the wanted death clears heat without a BUSTED banner")
	_write_flag("done_wanted_death_bravo")

	var wanted_respawn: bool = await _wait_until(func() -> bool: return not local.is_dead() and local.get_health() >= 99.5, 5.0)
	_check(wanted_respawn, "BRAVO respawns after the wanted death (hp %.1f)" % local.get_health())
	if not wanted_respawn:
		return
	await _wait_physics_frames(4)
	var wanted_landed: bool = await _wait_until(func() -> bool: return local.is_on_floor() and local.get_state_name() == "IDLE", 2.5)
	_hud.refresh()
	_check(wanted_landed and local.get_health() == 100.0 and local.get_state_name() == "IDLE" and _flat_distance(local.global_position, BRAVO_SPAWN) < 0.6 and not local.is_driving(),
		"wanted respawn returns BRAVO to the slot 1 spawn with 100 hp on foot (%.2f m, state %s, hp %.1f)" % [_flat_distance(local.global_position, BRAVO_SPAWN), local.get_state_name(), local.get_health()])
	_check(combat.get_current_index() == 0 and combat.get_weapon_data().display_name == "Vanguard P9" and combat.get_magazine() == 12 and combat.get_reserve() == 48,
		"wanted respawn resets BRAVO's loadout to the pistol 12 / 48")
	_check(_hud.get_health_text() == "100 / 100" and _health_state_label.text == "STABLE" and not _hud.is_wanted_label_visible(),
		"client HUD returns to 100 / 100 STABLE with no wanted label (\"%s\" / \"%s\")" % [_hud.get_health_text(), _health_state_label.text])
	_check(not heat.is_wanted() and heat.get_officer_count() == 0 and _police_nodes_in_world(world).is_empty() and not heat.is_busted_banner_visible(),
		"wanted level stays cleared after BRAVO respawns (heat %.1f, %d officers)" % [heat.get_heat(), heat.get_officer_count()])
	_write_flag("done_wanted_bravo")

	# --- CHARLIE leaves; the host then ends the session ----------------------------------
	print("\n-- bravo: CHARLIE leaves, then the host ends the session --")
	var leave_start: bool = await _wait_for_flag("start_leave", 20.0)
	_check(leave_start, "host started the leave sequence")
	if not leave_start:
		return
	var charlie_gone: bool = await _wait_until(func() -> bool: return NetworkSession.roster.size() == 2 and NetworkSession.players.get_proxy_count() == 1 and NetworkSession.players.get_proxy(charlie_id) == null and world.get_node_or_null("RemotePlayer_%d" % charlie_id) == null and get_tree().get_nodes_in_group("player").size() == 2, 6.0)
	_check(charlie_gone, "client removed CHARLIE: roster 2, one proxy, player group 2")
	_check(_roster_matches(["ALPHA", "BRAVO"]) and NetworkSession.get_roster_names() == PackedStringArray(["ALPHA", "BRAVO"]) and NetworkSession.get_local_slot() == 1 and NetworkSession.get_local_name() == "BRAVO", "client roster is ALPHA / BRAVO with BRAVO in slot 1 (\"%s\")" % " / ".join(NetworkSession.get_roster_names()))
	_check(NetworkSession.players.get_proxy(1) != null and NetworkSession.players.get_proxy(charlie_id) == null and not is_instance_valid(charlie_proxy), "host proxy remains and CHARLIE's proxy was freed")
	_hud.refresh()
	_check(_hud.is_coop_label_visible() and _hud.get_coop_text() == COOP_CLIENT_2, "client HUD shows 2/3 ALPHA / BRAVO (\"%s\")" % _hud.get_coop_text())
	await _debug_check(["Mode           CLIENT   Slot 1", "Peers          2 / 3", "Roster         ALPHA / BRAVO"], 2.5, "client debug overlay reports CLIENT slot 1, 2/3 peers, roster ALPHA / BRAVO")
	_write_flag("done_leave_bravo")

	var ended: bool = await _wait_until(func() -> bool: return GameManager.state == GameManager.State.MAIN_MENU and NetworkSession.mode == NetworkSession.Mode.OFFLINE and _menu.visible, 15.0)
	_check(ended, "client returns to the main menu when the host ends the session")
	if not ended:
		return
	await _wait_process_frames(2)
	_menu_after_session_checks("BRAVO", ["Host ended the session.", "Disconnected from host."])
	_write_flag("done_disconnect_bravo")


# --- CHARLIE -------------------------------------------------------------------------

func _run_charlie() -> void:
	print("\n-- charlie: joining as slot 2 --")
	_name_edit.text = _player_name
	_address_edit.text = _address
	_port_edit.text = str(_port)
	_join_button.pressed.emit()
	_check(GameManager.state == GameManager.State.MAIN_MENU and NetworkSession.is_joining() and NetworkSession.mode == NetworkSession.Mode.JOINING, "join enters JOINING while the menu stays up")
	_check(_status_label.text == "Connecting to %s:%d..." % [_address, _port], "menu shows the connecting status (\"%s\")" % _status_label.text)
	_check(_controls_disabled() and _menu.visible and not _hud.visible, "co-op controls disabled, menu visible, HUD hidden while joining")
	_check(_world_root.get_child_count() == 0 and not NetworkSession.is_online(), "no world is loaded while joining")

	var joined: bool = await _wait_until(func() -> bool: return GameManager.state == GameManager.State.PLAYING and NetworkSession.is_client(), 15.0)
	_check(joined, "CHARLIE joins and reaches PLAYING within 15 s")
	if not joined:
		return
	var local := NetworkSession.get_local_player()
	_check(local != null and not local.is_remote_proxy(), "client has a local (non-proxy) player")
	if local == null:
		return
	var world := _world_root.get_child(0)
	_check(_world_root.get_child_count() == 1 and world != null and world.is_ancestor_of(local), "one world is loaded and contains the local player")
	_check(NetworkSession.is_client() and NetworkSession.mode == NetworkSession.Mode.CLIENT and NetworkSession.get_local_slot() == 2 and NetworkSession.get_mode_name() == "CLIENT", "client runs as CLIENT in slot 2")
	var my_id := NetworkSession.get_local_peer_id()
	var bravo_id := _peer_for_slot(1)
	_check(my_id > 1 and NetworkSession.get_local_name() == "CHARLIE", "client has a non-host peer id (%d) and name CHARLIE" % my_id)
	_check(bravo_id > 1 and bravo_id != my_id, "BRAVO has a distinct non-host peer id (%d)" % bravo_id)
	var ready3: bool = await _wait_until(func() -> bool: return NetworkSession.roster.size() == 3 and NetworkSession.players.get_proxy_count() == 2 and local.is_on_floor() and local.get_state_name() == "IDLE", 10.0)
	_check(ready3, "roster reaches 3 players with 2 proxies and the local player settles on the floor (state %s)" % local.get_state_name())
	_check(_roster_matches(["ALPHA", "BRAVO", "CHARLIE"]) and NetworkSession.get_roster_names() == PackedStringArray(["ALPHA", "BRAVO", "CHARLIE"]), "roster is slot-ordered ALPHA / BRAVO / CHARLIE (\"%s\")" % " / ".join(NetworkSession.get_roster_names()))
	var host_proxy := NetworkSession.players.get_proxy(1)
	var bravo_proxy := NetworkSession.players.get_proxy(bravo_id)
	_check(host_proxy != null and host_proxy.name == "RemotePlayer_1" and host_proxy.is_remote_proxy() and host_proxy.get_remote_peer_id() == 1 and host_proxy.is_in_group("player") and world.is_ancestor_of(host_proxy), "client spawns the host proxy RemotePlayer_1 in the world and player group")
	_check(bravo_proxy != null and bravo_proxy.name == "RemotePlayer_%d" % bravo_id and bravo_proxy.is_remote_proxy() and bravo_proxy.get_remote_peer_id() == bravo_id and bravo_proxy.is_in_group("player") and world.is_ancestor_of(bravo_proxy), "client spawns BRAVO's proxy RemotePlayer_<id> in the world and player group")
	var placed: bool = await _wait_until(func() -> bool: return host_proxy != null and _flat_distance(host_proxy.global_position, HOST_SPAWN) < 1.0 and bravo_proxy != null and _flat_distance(bravo_proxy.global_position, BRAVO_SPAWN) < 1.0, 5.0)
	var host_gap := _flat_distance(host_proxy.global_position, HOST_SPAWN) if host_proxy != null else -1.0
	var bravo_gap := _flat_distance(bravo_proxy.global_position, BRAVO_SPAWN) if bravo_proxy != null else -1.0
	_check(placed, "host and BRAVO proxies stand at their slot spawns (host %.2f m, bravo %.2f m)" % [host_gap, bravo_gap])
	_check(local.is_on_floor() and _flat_distance(local.global_position, CHARLIE_SPAWN) < 0.6 and absf(local.get_health() - 100.0) <= 0.5 and not local.is_driving(), "local player stands alive on foot at the slot 2 spawn (%.2f m, hp %.1f)" % [_flat_distance(local.global_position, CHARLIE_SPAWN), local.get_health()])
	_check(get_tree().get_nodes_in_group("player").size() == 3, "player group holds the local player and 2 proxies")
	_hud.refresh()
	_check(_hud.get_mode() == "on_foot" and _hud.is_coop_label_visible() and _hud.get_coop_text() == COOP_CLIENT_3, "HUD shows the on-foot 3/3 client label (\"%s\")" % _hud.get_coop_text())
	await _debug_check(["NETWORK", "Mode           CLIENT   Slot 2", "Peers          3 / 3", "Roster         ALPHA / BRAVO / CHARLIE"], 2.5, "debug overlay reports CLIENT slot 2, 3/3 peers, full roster")
	_write_flag("charlie_joined")
	var full: bool = await _wait_for_flag("host_roster_full", 15.0)
	_check(full, "host confirmed the full roster")
	if not full:
		return

	# --- Observes BRAVO's on-foot movement -----------------------------------------------
	print("\n-- charlie: observes BRAVO's movement --")
	var host_start := host_proxy.global_position if host_proxy != null else Vector3.ZERO
	var bravo_start := bravo_proxy.global_position if bravo_proxy != null else Vector3.ZERO
	var local_start := local.global_position
	var move_done: bool = await _wait_for_flag("done_move_bravo", 25.0)
	_check(move_done, "BRAVO finished its on-foot move")
	if not move_done:
		return
	if bravo_proxy == null:
		_check(false, "BRAVO's proxy exists for the movement check")
		return
	var bravo_walked: bool = await _wait_until(func() -> bool: return bravo_start.z - bravo_proxy.global_position.z > 1.5, 3.0)
	var bravo_moved := _flat_distance(bravo_proxy.global_position, bravo_start)
	var bravo_dz := bravo_start.z - bravo_proxy.global_position.z
	_check(bravo_walked and bravo_moved > 1.5 and bravo_dz > 1.5, "BRAVO's proxy replicated the walk on CHARLIE (%.2f m, dz %.2f)" % [bravo_moved, bravo_dz])
	_check(host_proxy != null and _flat_distance(host_proxy.global_position, host_start) < 0.5, "host proxy stayed put during BRAVO's walk (%.2f m)" % (_flat_distance(host_proxy.global_position, host_start) if host_proxy != null else -1.0))
	_check(_flat_distance(local.global_position, local_start) < 0.1, "local player stayed put during BRAVO's walk (%.2f m)" % _flat_distance(local.global_position, local_start))
	_write_flag("done_move_charlie")
	var move_seen: bool = await _wait_for_flag("host_checked_move", 15.0)
	_check(move_seen, "host confirmed the movement results")
	if not move_seen:
		return

	# --- Observes BRAVO taking the car ----------------------------------------------------
	print("\n-- charlie: observes BRAVO taking the car --")
	local.global_position = CHARLIE_WATCH
	local.velocity = Vector3.ZERO
	await _wait_physics_frames(30)
	var parked := NetworkSession.vehicles.get_vehicle_by_index(0)
	_check(parked != null and parked.name == "ParkedVehicle" and NetworkSession.vehicles.get_vehicle_index(parked) == 0 and parked.is_network_replica() and parked.get_network_index() == 0, "client's parked car is an empty network vehicle 0 replica")
	if parked == null:
		return
	_check(local.is_on_floor() and local.get_nearby_vehicle() == null, "CHARLIE's watch spot is on the floor and out of interaction range of the parked car (nearby %s)" % str(local.get_nearby_vehicle() != null))
	var enter_done: bool = await _wait_for_flag("done_enter_bravo", 25.0)
	_check(enter_done, "BRAVO entered the parked car")
	if not enter_done:
		return
	# The seat change is reliable while the proxy's DRIVING flag arrives with the
	# 20 Hz player snapshot, so wait for both before asserting.
	var bravo_driver: bool = await _wait_until(func() -> bool: return bravo_proxy != null and parked.get_driver() == bravo_proxy and bravo_proxy.is_driving(), 5.0)
	_check(bravo_driver and bravo_proxy != null and bravo_proxy.is_driving() and not local.is_driving() and NetworkSession.vehicles.get_local_driving_index() == -1, "replica seats BRAVO's proxy as the driver; CHARLIE stays on foot")
	if bravo_proxy == null:
		return
	await _tap_action("interact")
	await _wait_process_frames(3)
	_check(not local.is_driving() and NetworkSession.vehicles.get_local_driving_index() == -1 and parked.get_driver() == bravo_proxy and local.get_nearby_vehicle() == null, "pressing interact away from the occupied car does nothing for CHARLIE")
	_hud.refresh()
	_check(_hud.get_mode() == "on_foot" and not _hud.is_enter_prompt_visible() and _hud.is_weapon_panel_visible() and _hud.is_coop_label_visible() and _hud.get_coop_text() == COOP_CLIENT_3, "CHARLIE's HUD stays on foot without a prompt (\"%s\")" % _hud.get_coop_text())
	var requested: bool = NetworkSession.vehicles.request_enter(parked)
	await _wait_physics_frames(24)
	_check(requested, "an enter request for the occupied car is sent to the host")
	_check(not local.is_driving() and NetworkSession.vehicles.get_local_driving_index() == -1 and parked.get_driver() == bravo_proxy and local.get_nearby_vehicle() == null, "the host rejects CHARLIE's enter request while BRAVO drives")
	_hud.refresh()
	_check(_hud.get_mode() == "on_foot" and not _hud.is_enter_prompt_visible() and _hud.get_coop_text() == COOP_CLIENT_3, "CHARLIE's HUD remains on foot after the rejected request")
	_write_flag("done_enter_charlie")

	# --- Observes BRAVO driving -----------------------------------------------------------
	print("\n-- charlie: observes BRAVO driving --")
	var car_start := parked.global_position
	var peak: float = await _wait_flag_tracking("done_drive_bravo", 25.0, func() -> float: return parked.get_speed_mps())
	_check(_has_flag("done_drive_bravo"), "BRAVO finished driving")
	if not _has_flag("done_drive_bravo"):
		return
	var car_moved: bool = await _wait_until(func() -> bool: return _flat_distance(parked.global_position, car_start) > 1.5 and car_start.z - parked.global_position.z > 1.5, 3.0)
	var moved_car := _flat_distance(parked.global_position, car_start)
	var moved_car_z := car_start.z - parked.global_position.z
	_check(car_moved and moved_car > 1.5 and moved_car_z > 1.5, "car replica moved forward on CHARLIE (%.2f m, dz %.2f)" % [moved_car, moved_car_z])
	_check(peak > 0.8, "car replica rolled during the drive on CHARLIE (peak %.2f m/s)" % peak)
	_check(parked.get_driver() == bravo_proxy and bravo_proxy.is_driving() and not local.is_driving(), "replica keeps BRAVO's proxy as the driver; CHARLIE is not driving")
	_hud.refresh()
	_check(_hud.get_mode() == "on_foot" and not _hud.is_enter_prompt_visible() and _hud.is_coop_label_visible() and _hud.get_coop_text() == COOP_CLIENT_3, "CHARLIE's HUD stays on foot without a prompt while BRAVO drives")
	_write_flag("done_drive_charlie")

	# --- Observes BRAVO exiting -----------------------------------------------------------
	print("\n-- charlie: observes BRAVO exiting --")
	var exit_done: bool = await _wait_for_flag("done_exit_bravo", 25.0)
	_check(exit_done, "BRAVO exited the car")
	if not exit_done:
		return
	var vacated: bool = await _wait_until(func() -> bool: return parked.get_driver() == null and not bravo_proxy.is_driving() and parked.can_enter(), 5.0)
	_check(vacated, "replica vacates the car: no driver, BRAVO on foot, car enterable again")
	_check(not local.is_driving() and NetworkSession.vehicles.get_local_driving_index() == -1 and local.get_nearby_vehicle() == null, "CHARLIE is still on foot and out of range")
	_hud.refresh()
	_check(_hud.get_mode() == "on_foot" and not _hud.is_enter_prompt_visible() and _hud.get_coop_text() == COOP_CLIENT_3, "CHARLIE's HUD stays on foot without a prompt after the exit")
	_write_flag("done_exit_charlie")

	# --- Observes the co-op combat --------------------------------------------------------
	print("\n-- charlie: observes the co-op combat --")
	var encounter := _encounter()
	_check(encounter != null, "client world has the combat encounter")
	if encounter == null:
		return
	var active: bool = await _wait_until(func() -> bool: return encounter.is_active() and not encounter.is_cleared() and encounter.get_alive_count() == 3 and encounter.get_status_text() == "ACTIVE" and _all_guards_replica(), 15.0)
	_check(active, "CHARLIE's encounter replica turns ACTIVE with 3 replicated guards (status %s, alive %d)" % [encounter.get_status_text(), encounter.get_alive_count()])
	_hud.refresh()
	_check(_hud.get_encounter_text() == ENCOUNTER_ACTIVE_TEXT, "CHARLIE's HUD shows the yard ACTIVE with 3/3 hostiles (\"%s\")" % _hud.get_encounter_text())
	var guard_a := _guard(0)
	var guard_a_hp := guard_a.get_health() if guard_a != null else -1.0
	_check(guard_a != null and not guard_a.is_dead() and absf(guard_a_hp - 60.0) <= 0.5, "guard A replica is alive at 60 hp before the shot (%.1f)" % guard_a_hp)
	var shot_done: bool = await _wait_for_flag("done_shot_bravo", 30.0)
	_check(shot_done, "BRAVO's shot was resolved by the host")
	if not shot_done:
		return
	if guard_a == null or bravo_proxy == null:
		return
	var hit_seen: bool = await _wait_until(func() -> bool: return guard_a.is_dead() or guard_a.get_health() < 59.5, 5.0)
	_check(hit_seen and not guard_a.is_dead() and absf(guard_a.get_health() - 36.0) <= 0.5, "CHARLIE's guard A replica shows 60 -> 36 hp after BRAVO's pistol hit (%.1f)" % guard_a.get_health())
	var lethal: bool = await _wait_for_flag("lethal_sent", 15.0)
	_check(lethal, "host sent the lethal routed damage")
	if not lethal:
		return
	var bravo_dead: bool = await _wait_until(func() -> bool: return bravo_proxy.is_dead(), 3.0)
	_check(bravo_dead, "BRAVO's proxy reports dead on CHARLIE after the lethal damage")
	var bravo_respawned: bool = await _wait_until(func() -> bool: return not bravo_proxy.is_dead() and absf(bravo_proxy.get_health() - 100.0) <= 0.5 and _flat_distance(bravo_proxy.global_position, BRAVO_SPAWN) < 1.0 and not bravo_proxy.is_driving(), 10.0)
	_check(bravo_respawned, "BRAVO's proxy respawns alive at full health at the slot 1 spawn (hp %.1f, %.2f m)" % [bravo_proxy.get_health(), _flat_distance(bravo_proxy.global_position, BRAVO_SPAWN)])
	var cleared: bool = await _wait_until(func() -> bool: return encounter.is_cleared() and not encounter.is_active() and encounter.get_alive_count() == 0 and _all_guards_dead(), 15.0)
	_check(cleared, "CHARLIE's encounter replica reports CLEARED with 0 alive and all guards dead (status %s, alive %d)" % [encounter.get_status_text(), encounter.get_alive_count()])
	_hud.refresh()
	_check(_hud.get_encounter_text() == ENCOUNTER_CLEARED_TEXT, "CHARLIE's HUD reports the yard CLEARED (\"%s\")" % _hud.get_encounter_text())
	_check(_hud.is_coop_label_visible() and _hud.get_coop_text() == COOP_CLIENT_3, "CHARLIE keeps the 3/3 co-op label (\"%s\")" % _hud.get_coop_text())
	_write_flag("done_cleared_charlie")

	# --- Observes the co-op wanted level (Heat) -------------------------------------------
	print("\n-- charlie: observes the co-op wanted level (Heat) --")
	var heat_start: bool = await _wait_for_flag("wanted_ready", 25.0)
	_check(heat_start, "host started the co-op wanted phase")
	if not heat_start:
		return
	var heat := _wanted()
	_check(heat != null and world.is_ancestor_of(heat) and heat.is_network_replica() and not heat.is_authority() and NetworkSession.wanted.get_director() == heat,
		"CHARLIE's WantedDirector is a passive replica wired into WantedSync")
	if heat == null:
		return
	var robbed: bool = await _wait_for_flag("done_rob_bravo", 15.0)
	_check(robbed, "BRAVO robbed the Quick Cash kiosk")
	if not robbed:
		return
	var wanted_seen: bool = await _wait_until(func() -> bool: return heat.is_wanted() and heat.get_stars() == 2 and heat.get_officer_count() == 4 and _replicas_ok(_police_nodes_in_world(world), heat.get_kiosk_position()), 5.0)
	var charlie_heat := heat.get_heat()
	_check(wanted_seen and charlie_heat >= 38.0 and charlie_heat <= 40.5,
		"CHARLIE sees BRAVO's robbery replicated as 2 stars / 4 police replicas (%.1f heat)" % charlie_heat)
	_hud.refresh()
	_check(_hud.is_wanted_label_visible() and _hud.get_wanted_text() == "WANTED [##---] 2/5" and _hud.get_wanted_stars() == 2,
		"CHARLIE's HUD shows the shared wanted label (\"%s\")" % _hud.get_wanted_text())
	_check(not _hud.is_rob_prompt_visible() and not heat.is_player_near_kiosk(local),
		"CHARLIE stands far from the kiosk with no rob prompt (%.2f m)" % _flat_distance(local.global_position, heat.get_kiosk_position()))

	# An out-of-range robbery request from CHARLIE must be rejected by the host.
	NetworkSession.wanted.request_robbery()
	await _wait_process_frames(60)
	var after_invalid := heat.get_heat()
	_check(heat.get_stars() == 2 and after_invalid < 60.0 and heat.get_officer_count() == 4 and not heat.is_player_near_kiosk(local),
		"CHARLIE's out-of-range robbery request added no heat on the client (%.1f heat, %d stars, %d officers)" % [after_invalid, heat.get_stars(), heat.get_officer_count()])
	_write_flag("done_invalid_charlie")

	var replicas: Array[EnemyController] = _police_nodes_in_world(world)
	var replica_positions := _officer_positions(replicas)
	var replicas_moved: bool = await _wait_until(func() -> bool: return _officers_moved_from(replicas, replica_positions, 1.5, false), 5.0)
	_check(replicas_moved and replicas.size() == 4, "CHARLIE's four police replicas replicate the host pursuit (each moved 1.5+ m)")
	_write_flag("done_replicas_charlie")

	var clear_now: bool = await _wait_for_flag("wanted_clear_now", 15.0)
	_check(clear_now, "host started the wanted-clear step")
	if not clear_now:
		return
	var wanted_cleared: bool = await _wait_until(func() -> bool: return _client_wanted_cleared(heat, world), 4.0)
	var leftover_police := _police_nodes_in_world(world)
	_check(wanted_cleared, "CHARLIE sees the wanted level cleared and every police replica despawned (heat %.1f, %d police nodes left)" % [heat.get_heat(), leftover_police.size()])
	_hud.refresh()
	_check(not _hud.is_wanted_label_visible() and not _hud.is_rob_prompt_visible() and not _hud.is_busted_banner_visible() and heat.get_wanted_text() == "WANTED [-----] 0/5",
		"CHARLIE's HUD hides the wanted label and the BUSTED banner never showed")
	_check(not heat.is_busted_banner_visible() and not local.is_dead(), "CHARLIE stays alive when BRAVO's death clears the shared wanted level")
	_write_flag("done_wanted_charlie")

	# --- Pauses and quits to menu ---------------------------------------------------------
	print("\n-- charlie: pauses and quits to menu --")
	var leave_start: bool = await _wait_for_flag("start_leave", 35.0)
	_check(leave_start, "host started the leave sequence")
	if not leave_start:
		return
	await _tap_action("pause")
	_check(GameManager.state == GameManager.State.PAUSED and get_tree().paused and _pause_menu.visible, "CHARLIE pauses locally: PAUSED, tree paused, pause menu visible")
	_quit_to_menu_button.pressed.emit()
	await _wait_process_frames(3)
	_menu_after_session_checks("CHARLIE", [MainMenu.DEFAULT_STATUS])
	_write_flag("done_leave_charlie")


# --- REJECT (menu validation, dead port, full session) --------------------------------

func _run_reject() -> void:
	print("\n-- reject: menu validation --")
	_name_edit.text = _player_name
	_address_edit.text = _address
	_port_edit.text = "abc"
	_join_button.pressed.emit()
	await _wait_process_frames(1)
	_check(_status_label.text == INVALID_PORT_TEXT, "non-numeric port is rejected in the menu (\"%s\")" % _status_label.text)
	_check(GameManager.state == GameManager.State.MAIN_MENU and NetworkSession.mode == NetworkSession.Mode.OFFLINE and not NetworkSession.is_online() and not NetworkSession.is_joining(), "invalid port leaves the session OFFLINE on MAIN_MENU")
	_check(_menu.visible and _controls_enabled() and _world_root.get_child_count() == 0 and not _hud.visible, "invalid port keeps the menu up, controls enabled and no world loaded")
	_port_edit.text = "80"
	_join_button.pressed.emit()
	await _wait_process_frames(1)
	_check(_status_label.text == INVALID_PORT_TEXT, "out-of-range port is rejected in the menu (\"%s\")" % _status_label.text)
	_check(GameManager.state == GameManager.State.MAIN_MENU and NetworkSession.mode == NetworkSession.Mode.OFFLINE and _controls_enabled() and _menu.visible and _world_root.get_child_count() == 0, "out-of-range port leaves the menu usable and offline")
	_port_edit.text = str(_port)
	_address_edit.text = ""
	_join_button.pressed.emit()
	await _wait_process_frames(1)
	_check(_status_label.text == INVALID_ADDRESS_TEXT, "empty address is rejected in the menu (\"%s\")" % _status_label.text)
	_check(GameManager.state == GameManager.State.MAIN_MENU and NetworkSession.mode == NetworkSession.Mode.OFFLINE and _controls_enabled() and _menu.visible and _world_root.get_child_count() == 0, "empty address leaves the menu usable and offline")

	print("\n-- reject: unreachable host --")
	_address_edit.text = _address
	_port_edit.text = str(_dead_port)
	_join_button.pressed.emit()
	_check(_status_label.text == "Connecting to %s:%d..." % [_address, _dead_port] and NetworkSession.is_joining() and _controls_disabled(), "join to the unused port shows the connecting status and disables controls (\"%s\")" % _status_label.text)
	_check(GameManager.state == GameManager.State.MAIN_MENU and _menu.visible and _world_root.get_child_count() == 0 and not _hud.visible, "connecting to an unreachable host keeps the menu up with no world")
	var failed: bool = await _wait_until(func() -> bool: return _status_label.text.begins_with("JOIN FAILED — "), 8.0)
	var expected_a := "JOIN FAILED — Could not reach host at %s:%d." % [_address, _dead_port]
	var expected_b := "JOIN FAILED — Connection timed out."
	_check(failed and (_status_label.text == expected_a or _status_label.text == expected_b), "dead-port join fails with a helpful message within 8 s (\"%s\")" % _status_label.text)
	await _wait_process_frames(1)
	_check(_controls_enabled(), "co-op controls are re-enabled after the failed join")
	_check(GameManager.state == GameManager.State.MAIN_MENU and NetworkSession.mode == NetworkSession.Mode.OFFLINE and not NetworkSession.is_online() and not NetworkSession.is_joining(), "failed join returns the session to OFFLINE on MAIN_MENU")
	_check(NetworkSession.roster.is_empty() and NetworkSession.get_roster_names().is_empty() and _world_root.get_child_count() == 0, "failed join leaves the roster and world empty")
	_check(_menu.visible and not _hud.visible and NetworkSession.get_local_player() == null, "failed join keeps the menu visible, HUD hidden and no local player")
	_hud.refresh()
	_check(not _hud.is_coop_label_visible() and _hud.get_coop_text() == "", "HUD co-op label stays hidden after the failed join")

	print("\n-- reject: full session --")
	var full_ready: bool = await _wait_for_flag("host_roster_full", 30.0)
	_check(full_ready, "host reported a full 3-player roster")
	if not full_ready:
		return
	_port_edit.text = str(_port)
	_join_button.pressed.emit()
	_check(_status_label.text == "Connecting to %s:%d..." % [_address, _port] and NetworkSession.is_joining() and _controls_disabled(), "join to the full session shows the connecting status and disables controls (\"%s\")" % _status_label.text)
	var rejected: bool = await _wait_until(func() -> bool: return _status_label.text == FULL_SESSION_TEXT, 8.0)
	_check(rejected and NetworkSession.mode == NetworkSession.Mode.OFFLINE and not NetworkSession.is_online() and not NetworkSession.is_joining(), "full-session join is rejected with the session-is-full message (\"%s\")" % _status_label.text)
	await _wait_process_frames(1)
	_check(GameManager.state == GameManager.State.MAIN_MENU and _menu.visible and not _hud.visible and _world_root.get_child_count() == 0, "rejected join stays on the menu with no world or HUD")
	_check(_controls_enabled() and NetworkSession.roster.is_empty() and NetworkSession.get_local_player() == null, "rejected join re-enables the controls and leaves no roster or local player")
	_hud.refresh()
	_check(not _hud.is_coop_label_visible() and _hud.get_coop_text() == "", "HUD co-op label stays hidden after the rejection")
	_write_flag("reject_rejected")
	await _wait_process_frames(20)
