extends Node
## Application root: owns screen flow, world swapping and pause state.
##
## Screen flow: MainMenu -> Loading -> Playing <-> Paused -> MainMenu.
## Gameplay worlds are added under WorldRoot and run as PAUSABLE; this node
## runs as ALWAYS so it can keep driving the UI while the tree is paused.

const GAMEPLAY_SCENES := {
	"test_range": {
		"path": "res://scenes/world/test_range.tscn",
		"title": "Test Range",
	},
}
const DEFAULT_GAMEPLAY_KEY := "test_range"

@onready var _world_root: Node3D = $WorldRoot
@onready var _loading_screen: LoadingScreen = $LoadingScreen
@onready var _main_menu: MainMenu = $MainMenu
@onready var _hud: Hud = $HUD
@onready var _pause_menu: PauseMenu = $PauseMenu
@onready var _debug_overlay: DebugOverlay = $DebugOverlay

var _loading_scene_path: String = ""
var _loading_title: String = ""
var _is_loading: bool = false
## True only while a ResourceLoader.load_threaded_request() is outstanding.
## _process polls threaded loads; the single-threaded web path loads inline
## and must not be polled (an unrequested path reports THREAD_LOAD_INVALID).
var _threaded_load_active: bool = false
var _load_progress: Array = []


func _ready() -> void:
	# Main keeps processing while the tree is paused (UI + transitions).
	process_mode = Node.PROCESS_MODE_ALWAYS
	_world_root.process_mode = Node.PROCESS_MODE_PAUSABLE
	get_tree().paused = false

	_main_menu.play_pressed.connect(_on_play_pressed)
	_main_menu.quit_pressed.connect(_on_quit_pressed)
	_main_menu.host_pressed.connect(_on_host_pressed)
	_main_menu.join_pressed.connect(_on_join_pressed)
	_pause_menu.resume_pressed.connect(_resume_game)
	_pause_menu.quit_to_menu_pressed.connect(_on_quit_to_menu_pressed)
	NetworkSession.session_started.connect(_on_network_session_started)
	NetworkSession.join_failed.connect(_on_network_join_failed)
	NetworkSession.session_ended.connect(_on_network_session_ended)

	_loading_screen.visible = false
	_hud.visible = false
	_debug_overlay.set_enabled(false)
	GameManager.release_mouse()
	GameManager.set_state(GameManager.State.MAIN_MENU)
	_main_menu.open()


func _input(event: InputEvent) -> void:
	if _is_loading:
		return
	if event.is_action_pressed("toggle_debug_overlay") and GameManager.is_in_gameplay():
		_debug_overlay.toggle()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("pause"):
		if GameManager.state == GameManager.State.PLAYING:
			_pause_game()
			get_viewport().set_input_as_handled()
		elif GameManager.state == GameManager.State.PAUSED:
			_resume_game()
			get_viewport().set_input_as_handled()


func _process(_delta: float) -> void:
	if not _is_loading or not _threaded_load_active:
		return
	var status := ResourceLoader.load_threaded_get_status(_loading_scene_path, _load_progress)
	match status:
		ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			var ratio := 0.0
			if not _load_progress.is_empty():
				ratio = float(_load_progress[0])
			_loading_screen.set_progress(ratio, "Loading %s... %d%%" % [_loading_title, int(ratio * 100.0)])
		ResourceLoader.THREAD_LOAD_LOADED:
			_is_loading = false
			_finish_loading(ResourceLoader.load_threaded_get(_loading_scene_path) as PackedScene)
		ResourceLoader.THREAD_LOAD_FAILED, ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			_is_loading = false
			_fail_loading("Could not load %s." % _loading_scene_path)


func _on_play_pressed() -> void:
	if _is_loading or NetworkSession.is_online() or NetworkSession.is_joining():
		return
	_main_menu.set_coop_status("")
	_start_gameplay(DEFAULT_GAMEPLAY_KEY)


## Loads the gameplay world registered under [param key].
func _start_gameplay(key: String) -> void:
	if _is_loading:
		return
	var scene: Dictionary = GAMEPLAY_SCENES[key]
	# Single-threaded web builds have no worker threads, so they use the
	# inline loader instead of ResourceLoader's threaded request.
	var synchronous: bool = GameManager.is_web and not OS.has_feature("threads")
	_begin_loading(scene["path"], scene["title"], synchronous)


# --- Co-op session flow (Milestone 05) ---------------------------------------------

func _on_host_pressed(_address: String, port: int, player_name: String) -> void:
	if _is_loading or NetworkSession.is_online() or NetworkSession.is_joining():
		return
	var err := NetworkSession.host_game(port, player_name, DEFAULT_GAMEPLAY_KEY)
	if err != OK:
		_main_menu.set_coop_controls_enabled(true)
		_main_menu.set_coop_status("HOST FAILED — could not open port %d (error %d)." % [port, err], true)
		return
	_main_menu.set_coop_controls_enabled(false)
	_main_menu.set_coop_status("HOSTING on port %d — waiting for up to 2 players..." % port)
	_start_gameplay(DEFAULT_GAMEPLAY_KEY)


func _on_join_pressed(address: String, port: int, player_name: String) -> void:
	if _is_loading or NetworkSession.is_online() or NetworkSession.is_joining():
		return
	var err := NetworkSession.join_game(address, port, player_name)
	if err != OK:
		_main_menu.set_coop_controls_enabled(true)
		_main_menu.set_coop_status("JOIN FAILED — could not start the connection (error %d)." % err, true)
		return
	_main_menu.set_coop_controls_enabled(false)
	_main_menu.set_coop_status("Connecting to %s:%d..." % [address, port])


func _on_network_session_started(world_key: String, _slot: int) -> void:
	if _is_loading or GameManager.is_in_gameplay():
		return
	if not GAMEPLAY_SCENES.has(world_key):
		NetworkSession.end_session()
		_main_menu.set_coop_controls_enabled(true)
		_main_menu.set_coop_status("JOIN FAILED — host chose an unknown world '%s'." % world_key, true)
		return
	_start_gameplay(world_key)


func _on_network_join_failed(reason: String) -> void:
	_main_menu.set_coop_controls_enabled(true)
	_main_menu.set_coop_status("JOIN FAILED — %s" % reason, true)


func _on_network_session_ended(reason: String) -> void:
	var was_active := GameManager.is_in_gameplay() or _is_loading or GameManager.state == GameManager.State.LOADING
	if was_active:
		_return_to_main_menu()
	if not reason.is_empty():
		_main_menu.set_coop_status(reason, true)


func _on_quit_pressed() -> void:
	NetworkSession.end_session()
	get_tree().quit()


func _on_quit_to_menu_pressed() -> void:
	_return_to_main_menu()


## Loads [param scene_path] as the next gameplay world. With [param synchronous]
## the scene is loaded inline after a brief loading screen (single-threaded web
## builds); otherwise a background threaded load is polled from _process().
func _begin_loading(scene_path: String, title: String, synchronous: bool = false) -> void:
	GameManager.release_mouse()
	_main_menu.close()
	_pause_menu.close()
	_debug_overlay.set_enabled(false)
	_hud.visible = false

	_loading_scene_path = scene_path
	_loading_title = title
	_load_progress = []
	_is_loading = true
	_threaded_load_active = false
	GameManager.set_state(GameManager.State.LOADING)
	_loading_screen.open(title)

	if synchronous:
		# Show the loading screen for a couple of frames, then load inline.
		_load_synchronously()
		return

	_threaded_load_active = true
	var err := ResourceLoader.load_threaded_request(scene_path, "PackedScene")
	if err != OK:
		_threaded_load_active = false
		_fail_loading("Could not start loading %s (error %d)." % [title, err])


func _load_synchronously() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	if not _is_loading:
		return
	_loading_screen.set_progress(0.5, "Loading %s..." % _loading_title)
	var packed := ResourceLoader.load(_loading_scene_path, "PackedScene") as PackedScene
	if packed == null:
		_fail_loading("Could not load %s." % _loading_scene_path)
		return
	_finish_loading(packed)


func _finish_loading(packed: PackedScene) -> void:
	if packed == null:
		_fail_loading("The gameplay scene is missing.")
		return
	_is_loading = false
	_threaded_load_active = false
	_clear_world()
	var world := packed.instantiate()
	world.process_mode = Node.PROCESS_MODE_PAUSABLE
	_world_root.add_child(world)
	# Co-op: once the world exists, start player/vehicle/combat replication
	# (and on the host tell already-connected clients to load it too).
	if NetworkSession.is_online():
		NetworkSession.attach_world(world as Node3D)

	_loading_screen.set_progress(1.0)
	_loading_screen.visible = false
	_hud.visible = true
	GameManager.set_state(GameManager.State.PLAYING)
	# Captures the pointer on desktop. In browsers, the request is honoured when
	# it lands inside the user-activation window; otherwise the first click on
	# the game view locks it (handled by PlayerController).
	GameManager.capture_mouse()


func _fail_loading(message: String) -> void:
	push_error(message)
	_is_loading = false
	_threaded_load_active = false
	if NetworkSession.is_online() or NetworkSession.is_joining():
		# Ending the session routes through _on_network_session_ended, which
		# returns to the main menu and hides the loading screen.
		NetworkSession.end_session()
		_main_menu.set_coop_status(message, true)
		return
	_loading_screen.show_error(message)
	await get_tree().create_timer(2.5).timeout
	if GameManager.state != GameManager.State.LOADING:
		return
	_loading_screen.visible = false
	_clear_world()
	GameManager.set_state(GameManager.State.MAIN_MENU)
	_main_menu.open()


func _clear_world() -> void:
	if NetworkSession.is_online():
		NetworkSession.detach_world()
	for child in _world_root.get_children():
		_world_root.remove_child(child)
		child.queue_free()


func _pause_game() -> void:
	if GameManager.state != GameManager.State.PLAYING:
		return
	get_tree().paused = true
	GameManager.set_state(GameManager.State.PAUSED)
	_pause_menu.open()
	GameManager.release_mouse()
	EventBus.game_paused.emit(true)


func _resume_game() -> void:
	if GameManager.state != GameManager.State.PAUSED:
		return
	get_tree().paused = false
	_pause_menu.close()
	GameManager.set_state(GameManager.State.PLAYING)
	GameManager.capture_mouse()
	EventBus.game_paused.emit(false)


func _return_to_main_menu() -> void:
	get_tree().paused = false
	_is_loading = false
	_threaded_load_active = false
	_loading_screen.visible = false
	_pause_menu.close()
	_debug_overlay.set_enabled(false)
	_hud.visible = false
	_clear_world()
	GameManager.release_mouse()
	GameManager.set_state(GameManager.State.MAIN_MENU)
	_main_menu.open()
	# Leaving gameplay ends any co-op session (the host notifies its clients).
	NetworkSession.end_session()
