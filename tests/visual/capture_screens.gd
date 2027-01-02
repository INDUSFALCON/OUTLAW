extends Node
## Windowed visual capture: runs the real application with rendering on,
## walks through the screens, saves PNG screenshots and a performance JSON.
##
## Run with (needs a display, not --headless):
##   godot --path . --disable-vsync res://tests/visual/capture_screens.tscn
## Optional user arg: -- --out=C:/some/dir
## Output defaults to artifacts/screenshots/ (git-ignored).

const MAIN_SCENE := preload("res://scenes/application/main.tscn")

var _main: Node
var _out_dir: String = ""
var _failed: bool = false
var _perf: Dictionary = {}
var _shots: Array[String] = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_out_dir = ProjectSettings.globalize_path("res://artifacts/screenshots")
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			_out_dir = arg.trim_prefix("--out=")
	DirAccess.make_dir_recursive_absolute(_out_dir)
	_ensure_not_scanned_by_godot()
	_main = MAIN_SCENE.instantiate()
	add_child(_main)
	await _run()
	_write_perf()
	if is_instance_valid(_main):
		_main.queue_free()
	get_tree().quit.call_deferred(1 if _failed else 0)


func _run() -> void:
	print("CAPTURE out_dir=%s" % _out_dir)
	await _wait_seconds(0.6)
	await _snapshot("01_main_menu.png")

	# --- Play ---------------------------------------------------------------
	var play_button: Button = _main.get_node("MainMenu/Root/Buttons/PlayButton") as Button
	play_button.pressed.emit()
	await get_tree().process_frame
	if GameManager.state == GameManager.State.LOADING:
		await _snapshot("02_loading.png")
	if not await _wait_for_state(GameManager.State.PLAYING, 15000):
		_fail("gameplay did not start")
		return
	await _wait_seconds(0.8)
	await _snapshot("03_gameplay_spawn.png")

	# --- Move, look, jump ----------------------------------------------------
	Input.action_press("move_forward")
	await _wait_seconds(0.5)
	var motion := InputEventMouseMotion.new()
	motion.relative = Vector2(-160.0, -10.0)
	Input.parse_input_event(motion)
	await _wait_seconds(0.35)
	Input.action_press("jump")
	await _wait_seconds(0.24)
	Input.action_release("jump")
	await _snapshot("04_gameplay_moving_jump.png")
	Input.action_release("move_forward")
	await _wait_seconds(0.6)

	# --- Vehicle: interaction prompt, enter, drive ---------------------------
	var player := get_tree().get_first_node_in_group("player") as PlayerController
	var world_root: Node = _main.get_node("WorldRoot")
	var world: Node = world_root.get_child(0)
	var car := world.get_node("ParkedVehicle") as VehicleController
	var hud := _main.get_node("HUD") as Hud
	if player == null or car == null:
		_fail("player or parked vehicle missing in the test range")
		return
	# Stand behind the parked car (the camera faces -Z by default).
	player.global_position = Vector3(-5.0, 0.2, 13.4)
	player.velocity = Vector3.ZERO
	await _wait_seconds(0.8)
	if not hud.is_enter_prompt_visible():
		_fail("enter prompt did not appear next to the parked car")
	await _snapshot("05_vehicle_prompt.png")

	await _tap_action("interact")
	await _wait_seconds(0.8)
	if not player.is_driving():
		_fail("interact did not enter the parked car")
		return
	Input.action_press("move_forward")
	await _wait_seconds(2.2)
	await _snapshot("06_vehicle_driving.png")
	_collect_perf()

	# --- Debug overlay while driving -----------------------------------------
	Input.action_release("move_forward")
	await _tap_action("toggle_debug_overlay")
	await _wait_seconds(0.6)
	await _snapshot("07_vehicle_debug_overlay.png")

	# --- Pause while driving -------------------------------------------------
	await _tap_action("toggle_debug_overlay")
	await _tap_action("pause")
	await _wait_seconds(0.35)
	if GameManager.state == GameManager.State.PAUSED:
		await _snapshot("08_pause_menu.png")
	else:
		_fail("pause input did not pause the game while driving")
	await _tap_action("pause")
	await _wait_seconds(0.25)

	# --- Crash into the far wall and show the wrecked vehicle HUD ------------
	Input.action_press("move_forward")
	var wrecked := await _wait_for_wreck(car, 14000)
	Input.action_release("move_forward")
	if not wrecked:
		_fail("vehicle did not wreck on the far wall impact")
	await _wait_seconds(1.0)
	await _snapshot("09_vehicle_wrecked.png")

	# --- Combat: exit the wreck, defend the west yard gateway ----------------
	var encounter := get_tree().get_first_node_in_group("combat_encounter") as CombatEncounter
	if encounter == null or encounter.get_enemies().is_empty():
		_fail("combat encounter or guards missing in the test range")
	else:
		await _tap_action("interact")
		await _wait_seconds(0.8)
		if player.is_driving():
			_fail("could not exit the wrecked car before the combat capture")
		await _run_combat_capture(player, hud, encounter)

	# --- Heat: robbery, wanted HUD and police response -----------------------
	await _run_wanted_capture(player, hud)

	# --- Back to menu --------------------------------------------------------
	_main.call("_return_to_main_menu")
	await _wait_seconds(0.5)
	await _snapshot("14_main_menu_after_session.png")
	print("CAPTURE done shots=%d" % _shots.size())


func _run_combat_capture(player: PlayerController, hud: Hud, encounter: CombatEncounter) -> void:
	var combat := player.get_combat()
	var guards: Array[EnemyController] = encounter.get_enemies()
	if combat == null:
		_fail("player has no combat component")
		return
	# Gateway spot with a clear line to the guards.
	player.global_position = Vector3(-23.0, 0.15, 14.0)
	player.velocity = Vector3.ZERO
	await _wait_seconds(0.25)
	var guard_a := guards[0]
	var aim_point := guard_a.global_position + Vector3(0.0, 1.1, 0.0)
	player.look_at_point(aim_point)

	Input.action_press("aim")
	await _wait_seconds(0.45)
	player.look_at_point(aim_point)
	await _wait_seconds(0.12)
	await _snapshot("10_combat_aiming.png")

	# Fire one aimed round; the snapshot lands while the tracer and hit marker live.
	Input.action_press("shoot")
	await get_tree().physics_frame
	await get_tree().physics_frame
	Input.action_release("shoot")
	await _snapshot("11_combat_firing.png")
	Input.action_release("aim")

	# Stage the end of the encounter: defeat every remaining guard.
	for guard: EnemyController in guards:
		if not guard.is_dead():
			guard.apply_damage(999.0, player.global_position)
	await _wait_seconds(0.1)
	player.look_at_point(guards[0].global_position + Vector3(0.0, 0.4, 0.0))
	await _wait_seconds(0.35)
	hud.refresh()
	if hud.get_encounter_text().contains("CLEARED"):
		await _snapshot("12_combat_cleared.png")
	else:
		_fail("encounter did not read CLEARED after the staged defeat (%s)" % hud.get_encounter_text())


## Milestone 06 capture: stand at the Quick Cash kiosk, rob it and show the
## wanted HUD with the police response live in the world.
func _run_wanted_capture(player: PlayerController, hud: Hud) -> void:
	var director := get_tree().get_first_node_in_group("wanted_director") as WantedDirector
	if director == null:
		_fail("wanted director missing in the test range")
		return
	player.global_position = Vector3(6.5, 0.15, 16.0)
	player.velocity = Vector3.ZERO
	player.look_at_point(Vector3(6.5, 1.35, 14.25))
	await _wait_seconds(0.6)
	hud.refresh()
	if not hud.is_rob_prompt_visible():
		_fail("rob prompt did not appear at the Quick Cash kiosk")
		return
	await _tap_action("rob")
	var deadline: int = Time.get_ticks_msec() + 4000
	while Time.get_ticks_msec() < deadline:
		hud.refresh()
		if director.is_wanted() and director.get_officer_count() == 4 and hud.is_wanted_label_visible():
			break
		await get_tree().process_frame
	if not (director.is_wanted() and director.get_officer_count() == 4 and hud.is_wanted_label_visible()):
		_fail("kiosk robbery did not start the wanted response (heat %.0f, officers %d)" % [director.get_heat(), director.get_officer_count()])
		return
	await _wait_seconds(0.35)
	player.look_at_point(Vector3(6.5, 1.35, 14.25))
	await _wait_seconds(0.1)
	hud.refresh()
	await _snapshot("13_wanted_response.png")


func _collect_perf() -> void:
	var window_size: Vector2i = DisplayServer.window_get_size()
	var viewport_size: Vector2 = get_viewport().get_visible_rect().size
	_perf = {
		"engine": str(Engine.get_version_info()["string"]),
		"renderer": RenderingServer.get_current_rendering_method(),
		"driver": RenderingServer.get_current_rendering_driver_name(),
		"adapter": RenderingServer.get_video_adapter_name(),
		"vsync": DisplayServer.window_get_vsync_mode(),
		"window": [window_size.x, window_size.y],
		"viewport": [viewport_size.x, viewport_size.y],
		"fps": Engine.get_frames_per_second(),
		"process_time_ms": snappedf(Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0, 0.001),
		"physics_time_ms": snappedf(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0, 0.001),
		"draw_calls": int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
		"primitives": int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)),
		"objects": int(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)),
		"nodes": int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		"static_mem_mb": snappedf(Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0, 0.1),
		"video_mem_mb": snappedf(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0, 0.1),
		"shots": _shots,
	}
	print("CAPTURE perf=%s" % JSON.stringify(_perf))


## Screenshots are build artifacts, not game resources. A `.gdignore` file in
## artifacts/ keeps Godot's resource scanner (and exports) away from them.
func _ensure_not_scanned_by_godot() -> void:
	var artifacts_dir := _out_dir
	var idx := artifacts_dir.rfind("/artifacts")
	if idx != -1:
		artifacts_dir = artifacts_dir.substr(0, idx + "/artifacts".length())
		var marker := artifacts_dir.path_join(".gdignore")
		if not FileAccess.file_exists(marker):
			var file := FileAccess.open(marker, FileAccess.WRITE)
			if file != null:
				file.close()


func _write_perf() -> void:
	var perf_path := _out_dir.path_join("perf_native.json")
	var file := FileAccess.open(perf_path, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(_perf, "\t"))
		file.close()


func _snapshot(file_name: String) -> void:
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	var path := _out_dir.path_join(file_name)
	var err := image.save_png(path)
	if err != OK:
		_fail("could not save %s (error %d)" % [path, err])
		return
	_shots.append(file_name)
	print("CAPTURE shot %s %dx%d" % [file_name, image.get_width(), image.get_height()])


func _wait_for_wreck(vehicle: VehicleController, timeout_msec: int) -> bool:
	var deadline: int = Time.get_ticks_msec() + timeout_msec
	while Time.get_ticks_msec() < deadline:
		if vehicle.is_wrecked():
			return true
		await get_tree().process_frame
	return vehicle.is_wrecked()


func _wait_for_state(target: int, timeout_msec: int) -> bool:
	var deadline: int = Time.get_ticks_msec() + timeout_msec
	while Time.get_ticks_msec() < deadline:
		if GameManager.state == target:
			return true
		await get_tree().process_frame
	return GameManager.state == target


func _wait_seconds(seconds: float) -> void:
	var deadline: int = Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < deadline:
		await get_tree().process_frame


func _tap_action(action: String) -> void:
	var press := InputEventAction.new()
	press.action = action
	press.pressed = true
	Input.parse_input_event(press)
	await _wait_seconds(0.08)
	var release := InputEventAction.new()
	release.action = action
	release.pressed = false
	Input.parse_input_event(release)
	await _wait_seconds(0.08)


func _fail(message: String) -> void:
	_failed = true
	print("CAPTURE FAIL %s" % message)
