extends Node
## Integration smoke test: boots the real application scene and drives the
## whole screen flow plus player locomotion without opening a window.
##
## Run with:
##   godot --headless --fixed-fps 60 --path . res://tests/integration/smoke_flow.tscn
## Exits with code 0 when every check passes, 1 otherwise.

const MAIN_SCENE := preload("res://scenes/application/main.tscn")

var _failures: Array[String] = []
var _checks: int = 0
var _main: Node
var _player: PlayerController


func _ready() -> void:
	_main = MAIN_SCENE.instantiate()
	add_child(_main)
	await _run()
	_report()


func _run() -> void:
	print("== integration smoke: application flow + player ==")
	await _wait_process_frames(3)

	_check(_renderer_setting_is_compatibility(), "project renderer is gl_compatibility")
	_check(GameManager.state == GameManager.State.MAIN_MENU, "boots into MAIN_MENU")
	var main_menu: CanvasLayer = _main.get_node("MainMenu")
	var loading: CanvasLayer = _main.get_node("LoadingScreen")
	var hud: CanvasLayer = _main.get_node("HUD")
	var pause_menu: CanvasLayer = _main.get_node("PauseMenu")
	var debug_overlay: CanvasLayer = _main.get_node("DebugOverlay")
	var world_root: Node3D = _main.get_node("WorldRoot")
	_check(main_menu.visible and not loading.visible and not hud.visible, "menu visible, loading + HUD hidden")

	# --- Main menu -> loading -> playing -------------------------------------
	var play_button: Button = _main.get_node("MainMenu/Root/Buttons/PlayButton") as Button
	play_button.pressed.emit()
	_check(GameManager.state == GameManager.State.LOADING, "Play enters LOADING")
	_check(loading.visible and not main_menu.visible, "loading screen shown while loading")
	var entered_play: bool = await _wait_until_real(func() -> bool: return GameManager.state == GameManager.State.PLAYING, 15000)
	_check(entered_play, "world finishes loading and enters PLAYING")
	await _wait_process_frames(2)
	_check(not loading.visible and hud.visible, "loading hidden, HUD visible in gameplay")
	_check(world_root.get_child_count() == 1, "world root holds exactly one world")
	if world_root.get_child_count() != 1:
		return
	var world: Node = world_root.get_child(0)
	_check(world.process_mode == Node.PROCESS_MODE_PAUSABLE, "world is PAUSABLE")

	_player = get_tree().get_first_node_in_group("player") as PlayerController
	_check(_player != null, "player spawned and registered in group")
	if _player == null:
		return
	_check(_player.global_position.distance_to(Vector3(0, 0.05, 16)) < 0.5, "player spawned at the configured start")

	var settled: bool = await _wait_until(func() -> bool: return _player.is_on_floor(), 180)
	_check(settled, "player lands on the ground")
	_check(_player.get_state_name() == "IDLE", "player starts in idle state")

	# --- Walk -----------------------------------------------------------------
	var start_pos: Vector3 = _player.global_position
	Input.action_press("move_forward")
	await _wait_physics_frames(60)
	_check(_player.get_state_name() == "MOVING", "holding forward enters moving state")
	_check(absf(_player.get_horizontal_speed() - PlayerController.WALK_SPEED) < 0.2,
		"walk speed reaches %.1f m/s (got %.2f)" % [PlayerController.WALK_SPEED, _player.get_horizontal_speed()])
	var walked: float = start_pos.distance_to(_player.global_position)
	_check(walked > 3.5, "walking covers ground in one second (%.2f m)" % walked)
	_check(_player.global_position.z < start_pos.z, "forward moves along the camera's facing direction")
	Input.action_release("move_forward")

	# --- Brake to idle ---------------------------------------------------------
	await _wait_physics_frames(40)
	_check(_player.get_horizontal_speed() < 0.05, "releasing input brakes to a stop")
	_check(_player.get_state_name() == "IDLE", "stopped player returns to idle")

	# --- Sprint ----------------------------------------------------------------
	Input.action_press("move_forward")
	Input.action_press("sprint")
	await _wait_physics_frames(60)
	_check(_player.get_state_name() == "SPRINTING", "forward + sprint enters sprinting state")
	_check(absf(_player.get_horizontal_speed() - PlayerController.SPRINT_SPEED) < 0.2,
		"sprint speed reaches %.1f m/s (got %.2f)" % [PlayerController.SPRINT_SPEED, _player.get_horizontal_speed()])
	Input.action_release("sprint")
	Input.action_release("move_forward")
	await _wait_physics_frames(40)
	_check(_player.get_state_name() == "IDLE", "player idles again after sprint")

	# --- Jump ------------------------------------------------------------------
	_check(_player.is_on_floor(), "player is grounded before jumping")
	Input.action_press("jump")
	await _wait_physics_frames(5)
	Input.action_release("jump")
	_check(_player.velocity.y > 0.0 and not _player.is_on_floor(), "jump launches the player upward")
	_check(_player.get_state_name() == "JUMPING", "rising player enters jumping state")
	var landed: bool = await _wait_until(func() -> bool: return _player.is_on_floor(), 240)
	_check(landed, "jumped player lands again")
	await _wait_physics_frames(2)
	_check(_player.get_state_name() == "IDLE", "landing returns the player to idle")

	# --- Pause / resume through the real input path ----------------------------
	await _tap_action("pause")
	_check(GameManager.state == GameManager.State.PAUSED, "Esc/P enters PAUSED")
	_check(get_tree().paused, "scene tree is paused")
	_check(pause_menu.visible, "pause menu is visible")

	var pos_before_pause: Vector3 = _player.global_position
	Input.action_press("move_forward")
	await _wait_physics_frames(30)
	Input.action_release("move_forward")
	_check(_player.global_position.distance_to(pos_before_pause) < 0.001, "player is frozen while paused")

	await _tap_action("pause")
	_check(GameManager.state == GameManager.State.PLAYING, "Esc/P while paused resumes PLAYING")
	_check(not get_tree().paused and not pause_menu.visible, "resume unpauses tree and hides pause menu")

	# --- Debug overlay ---------------------------------------------------------
	await _tap_action("toggle_debug_overlay")
	_check(debug_overlay.visible, "F3 shows the debug overlay during gameplay")
	var debug_label := _main.get_node("DebugOverlay/Panel/DebugLabel") as Label
	_check(debug_label.text.contains("FPS") and debug_label.text.contains("PLAYER"), "debug overlay renders live telemetry")
	await _tap_action("toggle_debug_overlay")
	_check(not debug_overlay.visible, "F3 again hides the debug overlay")

	# --- Quit to main menu and re-enter ----------------------------------------
	await _tap_action("pause")
	var quit_to_menu: Button = _main.get_node("PauseMenu/Center/Panel/VBox/QuitToMenuButton") as Button
	quit_to_menu.pressed.emit()
	await _wait_process_frames(2)
	_check(GameManager.state == GameManager.State.MAIN_MENU, "quit-to-menu returns to MAIN_MENU")
	_check(not get_tree().paused, "returning to menu unpauses the tree")
	_check(world_root.get_child_count() == 0, "returning to menu clears the world")
	_check(main_menu.visible and not hud.visible and not pause_menu.visible, "menu visible, HUD + pause hidden")
	_check(get_tree().get_first_node_in_group("player") == null, "player removed from the tree")

	play_button.pressed.emit()
	var reentered: bool = await _wait_until_real(func() -> bool: return GameManager.state == GameManager.State.PLAYING, 15000)
	_check(reentered, "a second session loads PLAYING again")
	await _wait_physics_frames(5)
	_check(get_tree().get_first_node_in_group("player") != null, "player respawns on re-entry")
	_check(world_root.get_child_count() == 1, "exactly one world exists after re-entry")

	# --- Inline loading path (used by single-threaded web builds) -------------
	_main.call("_return_to_main_menu")
	await _wait_process_frames(2)
	_main.call("_begin_loading", "res://scenes/world/test_range.tscn", "Test Range", true)
	_check(GameManager.state == GameManager.State.LOADING, "inline loader enters LOADING")
	var inline_entered: bool = await _wait_until_real(func() -> bool: return GameManager.state == GameManager.State.PLAYING, 15000)
	_check(inline_entered, "inline loader (single-threaded web path) reaches PLAYING")
	await _wait_physics_frames(5)
	var inline_player := get_tree().get_first_node_in_group("player") as PlayerController
	_check(inline_player != null and inline_player.is_on_floor(), "player spawns and lands through the inline loader")
	_check(world_root.get_child_count() == 1, "exactly one world exists after inline loading")

	# Performance snapshot (headless rendering monitors read 0; nodes + memory
	# are still meaningful and logged for the test record).
	print("\n-- telemetry snapshot (headless) --")
	print("nodes=%d  static_mem=%.1f MB  video_mem=%.1f MB  fps=%d  draw_calls=%d  primitives=%d" % [
		int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0,
		Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0,
		Engine.get_frames_per_second(),
		int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
		int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)),
	])


func _renderer_setting_is_compatibility() -> bool:
	return str(ProjectSettings.get_setting("rendering/renderer/rendering_method")) == "gl_compatibility"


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


func _wait_process_frames(count: int) -> void:
	for i: int in count:
		await get_tree().process_frame


func _wait_physics_frames(count: int) -> void:
	for i: int in count:
		await get_tree().physics_frame


## Waits up to [param max_frames] physics ticks (game time) for [param predicate].
func _wait_until(predicate: Callable, max_frames: int) -> bool:
	for i: int in max_frames:
		if predicate.call():
			return true
		await get_tree().physics_frame
	return predicate.call()


## Waits up to [param timeout_msec] of wall-clock time for [param predicate].
## Use this for threaded loading, which finishes on a worker thread in real
## time (game time can run faster than real time under --fixed-fps).
func _wait_until_real(predicate: Callable, timeout_msec: int) -> bool:
	var deadline: int = Time.get_ticks_msec() + timeout_msec
	while Time.get_ticks_msec() < deadline:
		if predicate.call():
			return true
		OS.delay_msec(1)
		await get_tree().process_frame
	return predicate.call()


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if condition:
		print("  PASS  %s" % message)
	else:
		print("  FAIL  %s" % message)
		_failures.append(message)


func _report() -> void:
	print("\n%d checks run, %d failed" % [_checks, _failures.size()])
	# Tear the application down before quitting so nothing outlives the tree.
	if is_instance_valid(_main):
		_main.queue_free()
	# Quit deferred: we may be resuming inside a physics/process frame signal.
	get_tree().quit.call_deferred(1 if not _failures.is_empty() else 0)
