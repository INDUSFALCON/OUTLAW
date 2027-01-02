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
var _parked_car: VehicleController
var _traffic_car: VehicleController
var _driver_entered_count: int = 0
var _driver_exited_count: int = 0
var _engine_failed_count: int = 0
var _wrecked_count: int = 0
var _reset_count: int = 0
var _impact_events: Array = []


func _ready() -> void:
	_main = MAIN_SCENE.instantiate()
	add_child(_main)
	await _run()
	_report()


func _run() -> void:
	print("== integration smoke: application flow + player + vehicles ==")
	await _wait_process_frames(3)

	_check(_renderer_setting_is_compatibility(), "project renderer is gl_compatibility")
	_check(GameManager.state == GameManager.State.MAIN_MENU, "boots into MAIN_MENU")
	var main_menu: CanvasLayer = _main.get_node("MainMenu")
	var loading: CanvasLayer = _main.get_node("LoadingScreen")
	var hud: Hud = _main.get_node("HUD") as Hud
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

	# --- Traffic: route motion, pedestrian obstacle stop, resume ---------------
	await _run_traffic_motion_checks(world, hud)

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

	# --- Vehicles: enter, drive, camera, HUD, damage, exit ---------------------
	await _run_vehicle_checks(world, hud, debug_label)
	await _run_traffic_collision_check()
	await _run_combat_checks(world, hud, debug_label)
	await _run_wanted_checks(world, hud, debug_label)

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
	await _run_ambush_wake_check(inline_player)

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


func _run_traffic_motion_checks(world: Node, hud: Hud) -> void:
	print("\n-- traffic: route following, pedestrian obstacle stop, resume --")
	_traffic_car = world.get_node_or_null("TrafficVehicle") as VehicleController
	_check(_traffic_car != null, "traffic vehicle exists in the test range")
	if _traffic_car == null:
		return
	var traffic := _traffic_car
	_check(traffic.is_in_group("vehicles"), "traffic vehicle is registered in the vehicles group")
	_check(not traffic.enterable and not traffic.can_enter(), "traffic vehicle cannot be entered")
	_check(traffic.is_autopilot_active(), "traffic vehicle starts on autopilot")
	var traffic_start := traffic.global_position
	await _wait_physics_frames(60)
	_check(traffic.get_forward_speed() > 5.0, "traffic accelerates along its route (%.2f m/s)" % traffic.get_forward_speed())
	_check(traffic.global_position.distance_to(traffic_start) > 2.0,
		"traffic covers ground in one second (%.2f m)" % traffic.global_position.distance_to(traffic_start))
	_check(traffic.get_wheels_in_contact() == 4 and traffic.global_transform.basis.y.y > 0.95,
		"traffic stays upright on all four wheels")
	_check(hud.get_mode() == "on_foot" and not hud.is_enter_prompt_visible(), "HUD is on foot with no prompt near the traffic lane")

	# Park the pedestrian 11 m ahead of the moving traffic car.
	var forward := _flat_forward(traffic)
	var obstacle_pos := traffic.global_position + forward * 11.0
	obstacle_pos.y = 0.15
	await _place_player(obstacle_pos)
	var player_spot := _player.global_position
	_check(_player.get_nearby_vehicle() == null, "traffic vehicle never becomes an enter target")
	var stopped: bool = await _wait_until(func() -> bool:
		return traffic.is_stopped_for_obstacle() and traffic.get_speed_mps() < 0.25, 240)
	_check(stopped, "traffic brakes to a stop for a pedestrian ahead")
	await _wait_physics_frames(20)
	var gap := (_player.global_position - traffic.global_position).dot(forward)
	_check(gap > 5.0, "stopped traffic leaves a safe gap to the pedestrian (%.2f m)" % gap)
	_check(traffic.get_speed_mps() < 0.25, "stopped traffic holds still while blocked (%.2f m/s)" % traffic.get_speed_mps())
	_check(_player.global_position.distance_to(player_spot) < 0.1, "traffic does not touch or push the pedestrian")
	_check(_player.is_on_floor(), "pedestrian stays on the floor while blocking traffic")
	print("  INFO traffic stopped: gap=%.2f m speed=%.2f m/s target_index=%d" % [gap, traffic.get_speed_mps(), traffic.get_autopilot_target_index()])

	# Step aside; the same car must resume and keep progressing around its loop.
	var index_before := traffic.get_autopilot_target_index()
	await _place_player(Vector3(0, 0.15, 16))
	var resumed: bool = await _wait_until(func() -> bool:
		return not traffic.is_stopped_for_obstacle() and traffic.get_forward_speed() > 3.0, 240)
	_check(resumed, "traffic resumes once the road is clear")
	var advanced: bool = await _wait_until(func() -> bool:
		return traffic.get_autopilot_target_index() != index_before, 900)
	_check(advanced, "traffic reaches its next waypoint after resuming (index %d -> %d)" % [index_before, traffic.get_autopilot_target_index()])
	_check(traffic.global_transform.basis.y.y > 0.95 and traffic.get_wheels_in_contact() >= 3,
		"traffic stays upright through the corner (up.y %.2f, wheels %d)" % [traffic.global_transform.basis.y.y, traffic.get_wheels_in_contact()])
	_check(traffic.get_engine_health() == 100.0 and traffic.get_body_health() == 100.0, "traffic is undamaged after the stop/go cycle")


func _run_vehicle_checks(world: Node, hud: Hud, debug_label: Label) -> void:
	print("\n-- vehicle: interaction prompt, enter, drive, steer, brake, camera, HUD --")
	_parked_car = world.get_node_or_null("ParkedVehicle") as VehicleController
	_check(_parked_car != null, "parked vehicle exists in the test range")
	if _parked_car == null:
		return
	var car := _parked_car
	car.driver_entered.connect(func(_driver: Node3D) -> void: _driver_entered_count += 1)
	car.driver_exited.connect(func(_driver: Node3D) -> void: _driver_exited_count += 1)
	car.impact_received.connect(func(speed: float, body: float, engine: float) -> void:
		_impact_events.append([speed, body, engine])
	)
	car.engine_failed.connect(func() -> void: _engine_failed_count += 1)
	car.vehicle_wrecked.connect(func() -> void: _wrecked_count += 1)
	car.reset_performed.connect(func() -> void: _reset_count += 1)

	_check(car.is_in_group("vehicles") and car.enterable and car.can_enter(), "parked car is enterable and in the vehicles group")
	_check(not car.is_autopilot_active() and not car.has_driver(), "parked car starts empty on the parking brake")
	_check(car.get_display_name() == "Vantage S4" and car.get_wheel_count() == 4, "parked car uses the sedan data and four wheels")
	_check(car.global_position.distance_to(Vector3(-5, 0, 10.5)) < 1.5, "parked car is at its configured spot (%.2f, %.2f)" % [car.global_position.x, car.global_position.z])
	_check(car.get_wheels_in_contact() == 4 and car.global_transform.basis.y.y > 0.95, "parked car rests upright on four wheels")
	_check(car.get_status_text() == "DRIVABLE" and car.get_engine_health() == 100.0 and car.get_body_health() == 100.0, "parked car starts undamaged")

	var move_label := hud.get_node("Root/ControlsPanel/ControlsBox/MoveLabel") as Label
	var throttle_label := hud.get_node("Root/ControlsPanel/ControlsBox/ThrottleLabel") as Label
	var handbrake_label := hud.get_node("Root/ControlsPanel/ControlsBox/HandbrakeLabel") as Label
	var reset_label := hud.get_node("Root/ControlsPanel/ControlsBox/ResetLabel") as Label
	var inter_act_label := hud.get_node("Root/ControlsPanel/ControlsBox/InteractLabel") as Label
	_check(hud.get_mode() == "on_foot" and not hud.is_vehicle_panel_visible(), "HUD starts in on-foot mode with the vehicle panel hidden")

	# --- Prompt near the car ---------------------------------------------------
	await _place_player(Vector3(-7.2, 0.2, 10.6))
	await _wait_physics_frames(14)
	_check(_player.get_nearby_vehicle() == car, "player detects the parked car within interaction range")
	_check(hud.is_enter_prompt_visible(), "enter prompt is visible next to the parked car")
	_check(hud.get_prompt_text() == "[E]  Enter Vantage S4", "prompt names the vehicle (\"%s\")" % hud.get_prompt_text())
	_check(move_label.visible and not throttle_label.visible, "on-foot controls are listed near the car")
	_check(inter_act_label.text.contains("Enter vehicle"), "interact hint describes entering a vehicle")

	# --- Enter -----------------------------------------------------------------
	await _tap_action("interact")
	await _wait_physics_frames(8)
	var chase := car.get_chase_camera()
	var chase_camera := car.get_node("ChaseCamera/SpringArm3D/Camera3D") as Camera3D
	var player_camera := _player.get_node("CameraPivot/SpringArm3D/Camera3D") as Camera3D
	_check(_player.is_driving() and _player.get_vehicle() == car, "E enters the parked car")
	_check(car.get_driver() == _player and car.has_driver(), "vehicle registers the player as its driver")
	_check(_driver_entered_count == 1, "driver_entered fired once")
	_check(_player.get_state_name() == "DRIVING", "player state becomes DRIVING")
	_check(not (_player.get_node("Visual") as Node3D).visible, "player model is hidden while driving")
	_check((_player.get_node("CollisionShape3D") as CollisionShape3D).disabled, "player collision is disabled while driving")
	_check(_player.global_position.distance_to(car.get_driver_seat_world()) < 0.05, "player rides the driver seat anchor")
	_check(chase != null and chase.is_active() and chase.is_current(), "vehicle chase camera is active and current")
	_check(get_viewport().get_camera_3d() == chase_camera, "viewport renders through the chase camera")
	_check(not player_camera.current, "on-foot camera is released while driving")
	await _wait_physics_frames(15)
	var cam_local := car.global_transform.affine_inverse() * chase_camera.global_position
	_check(cam_local.z > 4.0 and cam_local.y > 1.5, "chase camera sits behind and above the car (local %s)" % str(cam_local))
	_check(hud.get_mode() == "driving" and hud.is_vehicle_panel_visible(), "HUD switches to driving mode with the vehicle panel")
	_check(not hud.is_enter_prompt_visible(), "enter prompt hides while driving")
	_check(hud.get_displayed_vehicle_name() == "Vantage S4", "HUD shows the vehicle name")
	_check(hud.get_displayed_status() == "DRIVABLE", "HUD shows DRIVABLE status")
	_check(hud.get_displayed_gear() == "N" and hud.get_speed_text() == "0",
		"HUD starts at 0 km/h in neutral (speed '%s', gear %s)" % [hud.get_speed_text(), hud.get_displayed_gear()])
	_check(throttle_label.visible and handbrake_label.visible and reset_label.visible and not move_label.visible,
		"driving controls replace the on-foot list")
	_check(inter_act_label.text.contains("Exit vehicle"), "interact hint switches to exiting")
	hud.refresh()
	_check(not hud.is_weapon_panel_visible() and not hud.is_health_panel_visible() and not hud.is_crosshair_visible() and not hud.is_combat_controls_visible(),
		"driving hides the combat widgets")

	# --- Accelerate straight down the clear lane -------------------------------
	await _place_vehicle(car, Vector3(-5, 0.05, 10.5), 0.0)
	var z_start := car.global_position.z
	Input.action_press("move_forward")
	await _wait_physics_frames(120)
	var speed_after_2s := car.get_speed_mps()
	var hud_speed_kmh := 0.0
	Input.action_release("move_forward")
	_check(speed_after_2s > 9.0, "2 s of throttle exceeds 9 m/s (%.2f m/s, %.1f km/h)" % [speed_after_2s, car.get_speed_kmh()])
	var driven_distance := z_start - car.global_position.z
	_check(driven_distance > 10.0, "holding throttle drives forward along -Z (%.2f m)" % driven_distance)
	_check(car.get_gear() == "D", "gear reads D while driving forward")
	_check(car.get_wheels_in_contact() == 4 and car.global_transform.basis.y.y > 0.95, "car stays upright on four wheels under throttle")
	_check(car.get_engine_health() == 100.0 and car.get_body_health() == 100.0, "normal driving causes no damage")
	await _wait_physics_frames(12)
	hud_speed_kmh = hud.get_displayed_speed_kmh()
	_check(hud.get_displayed_gear() == "D", "HUD gear updates to D while moving")
	_check(int(hud.get_speed_text()) > 30 and absf(hud_speed_kmh - car.get_speed_kmh()) < 12.0,
		"HUD speed tracks the car (HUD %s km/h, car %.1f km/h)" % [hud.get_speed_text(), car.get_speed_kmh()])
	print("  INFO acceleration: 2s speed=%.2f m/s (%.1f km/h) distance=%.2f m hud=%s km/h (%s)" % [
		speed_after_2s, speed_after_2s * 3.6, driven_distance, hud.get_speed_text(), hud.get_displayed_gear()])

	# --- Steer right at speed in the open centre -------------------------------
	await _place_vehicle(car, Vector3(0, 0.05, 42), 0.0)
	Input.action_press("move_forward")
	await _wait_physics_frames(110)
	var yaw_before := car.rotation.y
	Input.action_press("move_right")
	await _wait_physics_frames(30)
	Input.action_release("move_right")
	var yaw_after := car.rotation.y
	Input.action_release("move_forward")
	_check(yaw_after < yaw_before - 0.2, "steering right turns the car clockwise (yaw %.2f -> %.2f)" % [yaw_before, yaw_after])
	_check(car.linear_velocity.x > 1.0, "right turn carries the car toward +X (vx %.2f)" % car.linear_velocity.x)
	_check(car.global_transform.basis.y.y > 0.9, "steering at speed keeps the car upright (up.y %.2f)" % car.global_transform.basis.y.y)
	_check(car.get_wheels_in_contact() >= 2, "wheels remain in contact while steering (%d)" % car.get_wheels_in_contact())
	_check(car.get_engine_health() == 100.0 and car.get_body_health() == 100.0, "steering causes no damage")
	print("  INFO steering: yaw %.2f -> %.2f, velocity.x=%.2f, wheels=%d" % [yaw_before, yaw_after, car.linear_velocity.x, car.get_wheels_in_contact()])

	# --- Brake to a stop, then reverse -----------------------------------------
	await _place_vehicle(car, Vector3(0, 0.05, 36), 0.0)
	Input.action_press("move_forward")
	await _wait_physics_frames(120)
	Input.action_release("move_forward")
	var v_forward := car.get_forward_speed()
	Input.action_press("move_back")
	await _wait_physics_frames(15)
	var v_braking := car.get_forward_speed()
	await _wait_physics_frames(15)
	var v_braking_more := car.get_forward_speed()
	_check(v_forward > 10.0, "car is moving forward before braking (%.2f m/s)" % v_forward)
	_check(v_braking < v_forward - 1.5 and v_braking > 0.5, "holding brake slows the car while still rolling forward (%.2f m/s)" % v_braking)
	_check(v_braking_more < v_braking - 1.5, "braking keeps shedding speed (%.2f m/s)" % v_braking_more)
	var reversed: bool = await _wait_until(func() -> bool: return car.get_forward_speed() < -1.5, 240)
	_check(reversed, "holding brake at a stop selects reverse (%.2f m/s)" % car.get_forward_speed())
	_check(car.get_gear() == "R", "gear reads R while reversing")
	await _wait_physics_frames(12)
	_check(hud.get_displayed_gear() == "R", "HUD gear shows R while reversing")
	_check(car.get_body_health() == 100.0, "braking and reversing cause no damage")
	print("  INFO brake/reverse: %.2f -> %.2f (0.25s) -> %.2f (0.5s) -> %.2f gear=%s" % [v_forward, v_braking, v_braking_more, car.get_forward_speed(), car.get_gear()])
	Input.action_release("move_back")

	# --- Exit and re-enter the intact car --------------------------------------
	await _place_vehicle(car, Vector3(0, 0.05, 34), 0.0)
	await _tap_action("interact")
	await _wait_physics_frames(25)
	_check(not _player.is_driving(), "E exits the vehicle")
	_check(_driver_exited_count == 1 and not car.has_driver(), "driver_exited fired once and the seat is empty")
	_check(_player.get_state_name() != "DRIVING", "player leaves DRIVING on exit (state %s)" % _player.get_state_name())
	_check(_player.is_on_floor(), "player lands on the floor after exiting")
	_check((_player.get_node("Visual") as Node3D).visible, "player model is visible again after exiting")
	_check(not (_player.get_node("CollisionShape3D") as CollisionShape3D).disabled, "player collision is re-enabled after exiting")
	_check(get_viewport().get_camera_3d() == player_camera and player_camera.current, "on-foot camera is restored after exiting")
	_check(not chase.is_active() and not chase.is_current(), "chase camera is released after exiting")
	var expected_exit := car.global_transform * Vector3(-1.8, 0.15, -0.2)
	_check(_player.global_position.distance_to(expected_exit) < 1.0,
		"player steps out at the driver-side door (dist %.2f m)" % _player.global_position.distance_to(expected_exit))
	_check(hud.get_mode() == "on_foot" and hud.is_enter_prompt_visible(), "HUD returns to on foot and offers re-entry")
	_check(hud.get_prompt_text() == "[E]  Enter Vantage S4", "re-entry prompt names the car")
	_check(not hud.is_vehicle_panel_visible() and move_label.visible and not throttle_label.visible, "HUD hides the vehicle panel and restores on-foot controls")
	hud.refresh()
	_check(hud.is_weapon_panel_visible() and hud.is_health_panel_visible() and hud.is_crosshair_visible() and hud.is_combat_controls_visible(),
		"on-foot combat widgets return after exiting")
	_check(car.can_enter() and car.get_body_health() == 100.0, "car stays enterable and undamaged after a clean exit")
	await _tap_action("interact")
	await _wait_physics_frames(10)
	_check(_player.is_driving() and car.get_driver() == _player, "E re-enters the intact car")
	_check(_driver_entered_count == 2, "driver_entered fired again on re-entry")
	_check(chase.is_active() and chase.is_current(), "chase camera returns on re-entry")

	# --- Pause while driving ----------------------------------------------------
	await _tap_action("pause")
	_check(GameManager.state == GameManager.State.PAUSED and get_tree().paused, "Esc/P pauses while driving")
	var frozen_pos := car.global_position
	var frozen_vel := car.linear_velocity
	Input.action_press("move_forward")
	await _wait_physics_frames(30)
	Input.action_release("move_forward")
	_check(car.global_position.distance_to(frozen_pos) < 0.001 and car.linear_velocity.distance_to(frozen_vel) < 0.001, "vehicle is frozen while paused")
	await _tap_action("pause")
	_check(GameManager.state == GameManager.State.PLAYING and not get_tree().paused, "Esc/P resumes driving")

	# --- Flip upside down, reset with R -----------------------------------------
	await _place_vehicle(car, Vector3(0, 0.05, 38), 0.0)
	await _place_vehicle(car, Vector3(0, 1.2, 38), 0.0, PI, 45)
	_check(car.global_transform.basis.y.y < -0.5, "car is upside down before reset (up.y %.2f)" % car.global_transform.basis.y.y)
	_check(car.get_engine_health() == 100.0 and car.get_body_health() == 100.0, "rolling onto the roof causes no collision damage")
	await _tap_action("reset_vehicle")
	await _wait_physics_frames(10)
	_check(_reset_count == 1, "reset_vehicle fired reset_performed")
	_check(car.global_transform.basis.y.y > 0.95, "reset restores the car upright (up.y %.2f)" % car.global_transform.basis.y.y)
	# The reset drops the car from a small height; let the suspension settle.
	var settled_after_reset: bool = await _wait_until(func() -> bool:
		return car.get_wheels_in_contact() == 4 and car.linear_velocity.length() < 0.4 and car.global_transform.basis.y.y > 0.95, 240)
	_check(settled_after_reset and absf(car.global_position.y) < 0.6,
		"reset places the car back on its wheels (y %.2f, wheels %d)" % [car.global_position.y, car.get_wheels_in_contact()])
	_check(car.get_engine_health() == 100.0 and car.get_body_health() == 100.0, "reset neither repairs nor damages the car")
	_check(_player.is_driving(), "player stays in the car through reset")

	# Reset while already upright stops the car in place.
	await _place_vehicle(car, Vector3(0, 0.05, 38), 0.0)
	Input.action_press("move_forward")
	await _wait_physics_frames(60)
	Input.action_release("move_forward")
	var moving_speed := car.get_forward_speed()
	var pre_reset_pos := car.global_position
	await _tap_action("reset_vehicle")
	await _wait_physics_frames(3)
	_check(_reset_count == 2, "reset while upright also fires reset_performed")
	_check(car.get_speed_mps() < 0.5, "reset while upright stops the car (%.2f -> %.2f m/s)" % [moving_speed, car.get_speed_mps()])
	_check(car.global_position.distance_to(pre_reset_pos) < 3.0, "reset while upright keeps the car in place")
	await _wait_physics_frames(10)

	# --- Handbrake at speed ------------------------------------------------------
	await _place_vehicle(car, Vector3(0, 0.05, 46), 0.0)
	Input.action_press("move_forward")
	await _wait_physics_frames(180)
	var pre_handbrake := car.get_forward_speed()
	Input.action_press("handbrake")
	await _wait_physics_frames(12)
	_check(car.is_handbrake_active() and car.is_braking(), "handbrake input engages the handbrake and counts as braking")
	await _wait_physics_frames(33)
	var post_handbrake := car.get_forward_speed()
	_check(pre_handbrake > 14.0, "car reaches speed before the handbrake test (%.2f m/s)" % pre_handbrake)
	_check(post_handbrake < pre_handbrake - 3.0, "handbrake sheds speed quickly (%.2f -> %.2f m/s in 0.75 s)" % [pre_handbrake, post_handbrake])
	_check(car.global_transform.basis.y.y > 0.9, "straight-line handbrake keeps the car upright")
	Input.action_release("handbrake")
	Input.action_release("move_forward")
	await _wait_physics_frames(10)
	print("  INFO handbrake: %.2f -> %.2f m/s in 0.75 s" % [pre_handbrake, post_handbrake])

	# --- High-speed crash into the far wall -------------------------------------
	await _place_vehicle(car, Vector3(-5, 0.05, 25), 0.0)
	Input.action_press("move_forward")
	var wrecked: bool = await _wait_until(func() -> bool: return car.is_wrecked(), 720)
	Input.action_release("move_forward")
	_check(wrecked, "high-speed frontal wall impact wrecks the car")
	_check(car.is_engine_disabled() and car.get_status_text() == "WRECKED", "wrecked car has a dead engine and WRECKED status")
	_check(_engine_failed_count == 1 and _wrecked_count == 1, "engine_failed and vehicle_wrecked each fired once")
	_check(_impact_events.size() >= 1 and car.get_last_impact_speed() > 20.0,
		"crash impact registered with a large delta-v (%.2f m/s, %d events)" % [car.get_last_impact_speed(), _impact_events.size()])
	_check(car.get_engine_health() == 0.0 and car.get_body_health() == 0.0, "crash depletes engine and body health")
	print("  INFO crash: last_dv=%.2f m/s events=%s pos=(%.2f, %.2f, %.2f)" % [car.get_last_impact_speed(), str(_impact_events), car.global_position.x, car.global_position.y, car.global_position.z])
	await _wait_physics_frames(30)
	var crash_pos := car.global_position
	Input.action_press("move_forward")
	await _wait_physics_frames(45)
	Input.action_release("move_forward")
	_check(car.global_position.distance_to(crash_pos) < 0.5 and car.get_speed_mps() < 0.5, "wrecked car cannot be driven any further even with throttle held")
	await _wait_physics_frames(12)
	var engine_value := hud.get_node("Root/VehiclePanel/VehicleBox/EngineRow/EngineValue") as Label
	var body_value := hud.get_node("Root/VehiclePanel/VehicleBox/BodyRow/BodyValue") as Label
	_check(hud.get_mode() == "driving" and hud.is_vehicle_panel_visible(), "HUD keeps the vehicle panel while wrecked in the seat")
	_check(hud.get_displayed_status() == "WRECKED", "HUD reports WRECKED status")
	_check(int(hud.get_speed_text()) <= 1 and hud.get_displayed_gear() == car.get_gear(),
		"HUD shows a stopped car (speed '%s', gear %s)" % [hud.get_speed_text(), hud.get_displayed_gear()])
	_check(engine_value.text == "0%" and body_value.text == "0%", "HUD health bars read 0%% (engine '%s', body '%s')" % [engine_value.text, body_value.text])
	_check(not car.can_enter(), "wrecked car refuses new drivers")

	# Debug overlay reports the driven vehicle while it is still occupied.
	await _tap_action("toggle_debug_overlay")
	_check(debug_label.text.contains("VEHICLE") and debug_label.text.contains("Vantage S4") and debug_label.text.contains("WRECKED"),
		"debug overlay renders vehicle telemetry")
	await _tap_action("toggle_debug_overlay")

	# --- Leave the wrecked car; it cannot be re-entered --------------------------
	await _tap_action("interact")
	await _wait_physics_frames(25)
	_check(not _player.is_driving() and not car.has_driver(), "E exits the wrecked car")
	_check(_driver_exited_count == 2, "driver_exited fired on leaving the wrecked car")
	_check(_player.is_on_floor(), "player lands on the floor beside the wrecked car")
	_check((_player.get_node("Visual") as Node3D).visible and not (_player.get_node("CollisionShape3D") as CollisionShape3D).disabled, "player model and collision restored after leaving the wreck")
	_check(get_viewport().get_camera_3d() == player_camera and not chase.is_active(), "on-foot camera restored after leaving the wreck")
	_check(hud.get_mode() == "on_foot" and not hud.is_enter_prompt_visible() and not hud.is_vehicle_panel_visible(), "HUD hides prompt and panel beside a wreck")
	_check(_player.get_nearby_vehicle() == null, "wrecked car is not offered as an enter target")
	await _tap_action("interact")
	await _wait_physics_frames(10)
	_check(not _player.is_driving() and not car.has_driver(), "E cannot re-enter a wrecked car")
	_check(hud.get_mode() == "on_foot" and not hud.is_enter_prompt_visible(), "HUD keeps showing on-foot mode beside the wreck")


func _run_traffic_collision_check() -> void:
	print("\n-- traffic: collision with a stationary vehicle --")
	var traffic := _traffic_car
	var parked := _parked_car
	if traffic == null or parked == null:
		_check(false, "vehicles available for the traffic collision check")
		return
	var moving: bool = await _wait_until(func() -> bool:
		return traffic.get_forward_speed() > 6.0 and _flat_distance(traffic.global_position, traffic.get_autopilot_target_waypoint()) > 12.0, 900)
	_check(moving, "traffic is moving along a straight before the collision test")
	if not moving:
		return
	var forward := _flat_forward(traffic)
	var yaw := atan2(-forward.x, -forward.z)
	var spot := traffic.global_position + forward * 4.75
	spot.y = traffic.global_position.y
	var speed_before := traffic.get_forward_speed()
	await _place_vehicle(parked, spot, yaw, 0.0, 0)
	var parked_start := parked.global_position
	var displaced: bool = await _wait_until(func() -> bool:
		return parked.global_position.distance_to(parked_start) > 0.05, 180)
	_check(displaced, "moving traffic collides with the stationary car and pushes it")
	var slowed: bool = await _wait_until(func() -> bool:
		return traffic.is_stopped_for_obstacle() or traffic.get_speed_mps() < 3.0, 120)
	await _wait_physics_frames(20)
	var parked_moved := parked.global_position.distance_to(parked_start)
	_check(traffic.get_speed_mps() < speed_before - 2.0, "traffic slows after the collision (%.2f -> %.2f m/s)" % [speed_before, traffic.get_speed_mps()])
	_check(slowed, "traffic stops or slows behind the obstructing car (%.2f m/s, stopped flag %s)" % [traffic.get_speed_mps(), str(traffic.is_stopped_for_obstacle())])
	_check(traffic.global_transform.basis.y.y > 0.9 and traffic.get_wheels_in_contact() >= 2,
		"traffic stays upright through the collision (up.y %.2f, wheels %d)" % [traffic.global_transform.basis.y.y, traffic.get_wheels_in_contact()])
	_check(parked_moved > 0.05 and parked_moved < 12.0, "stationary car is displaced a plausible distance (%.2f m)" % parked_moved)
	print("  INFO traffic collision: parked moved %.2f m, traffic %.2f -> %.2f m/s, traffic hp eng %.0f body %.0f, parked hp eng %.0f body %.0f" % [
		parked_moved, speed_before, traffic.get_speed_mps(), traffic.get_engine_health(), traffic.get_body_health(), parked.get_engine_health(), parked.get_body_health()])


func _run_combat_checks(world: Node, hud: Hud, debug_label: Label) -> void:
	print("\n-- combat: weapons, aiming, enemies, encounter, health --")
	var combat := _player.get_combat()
	var encounter := get_tree().get_first_node_in_group("combat_encounter") as CombatEncounter
	var fx := world.get_node_or_null("CombatFx") as CombatFx
	var crosshair := hud.get_node_or_null("Root/Crosshair") as Crosshair
	_check(combat != null, "player has a PlayerCombat component")
	_check(encounter != null, "test range has a CombatEncounter in the combat_encounter group")
	_check(fx != null and crosshair != null, "test range has CombatFx and the HUD has a Crosshair")
	if combat == null or encounter == null or fx == null or crosshair == null:
		return

	# --- On-foot HUD and starting loadout -----------------------------------
	var enemies: Array[EnemyController] = encounter.get_enemies()
	var pistol_data := combat.get_weapon_data()
	_check(enemies.size() == 3 and encounter.get_total_count() == 3, "combat yard holds three guards")
	_check(encounter.get_status_text() == "DORMANT" and not encounter.is_active() and not encounter.is_cleared(), "encounter starts dormant")
	_check(encounter.get_alive_count() == 3, "three guards are alive at start")
	_check(_guards_all_at(enemies, "PATROL") and _guards_all_full_health(enemies), "all guards start alive at 60 hp, patrolling and unaware")
	var guard_engagement_off := true
	var guard_leash_ok := true
	for enemy: EnemyController in enemies:
		if enemy.is_engagement_enabled():
			guard_engagement_off = false
		if _flat_distance(enemy.global_position, enemy.get_home_position()) > 4.0:
			guard_leash_ok = false
	_check(guard_engagement_off, "dormant guards have engagement disabled")
	_check(guard_leash_ok, "dormant guards stayed on their patrol loops through the vehicle session (never chased the player to the parked car)")
	_check(combat.get_weapon_count() == 3 and pistol_data != null and pistol_data.weapon_id == &"pistol", "player carries three weapons starting with the pistol")
	_check(combat.get_current_index() == 0 and pistol_data.display_name == "Vanguard P9" and pistol_data.category == "handgun", "first weapon is the Vanguard P9 handgun")
	_check(combat.get_magazine() == 12 and combat.get_reserve() == 48, "pistol starts loaded 12 / 48")
	_check(_player.get_health() == 100.0 and _player.get_max_health() == 100.0 and not _player.is_dead(), "player starts at 100 / 100 health")
	hud.refresh()
	_check(hud.get_mode() == "on_foot" and not hud.is_vehicle_panel_visible(), "HUD is on foot before combat")
	_check(hud.is_weapon_panel_visible() and hud.is_health_panel_visible() and hud.is_crosshair_visible(), "on-foot HUD shows weapon panel, health panel and crosshair")
	_check(hud.is_combat_controls_visible(), "on-foot control list includes combat controls")
	var aim_label := hud.get_node("Root/ControlsPanel/ControlsBox/CombatAimLabel") as Label
	var reload_label := hud.get_node("Root/ControlsPanel/ControlsBox/CombatReloadLabel") as Label
	_check(aim_label.visible and aim_label.text.contains("Aim") and aim_label.text.contains("Fire"), "controls list aim and fire")
	_check(reload_label.visible and reload_label.text.contains("Reload") and reload_label.text.contains("Switch"), "controls list reload and weapon switch")
	_check(hud.get_displayed_weapon_name() == "Vanguard P9" and hud.get_displayed_weapon_category() == "handgun", "HUD names the equipped weapon and category")
	_check(hud.get_displayed_magazine() == 12 and hud.get_displayed_reserve() == 48 and hud.get_weapon_status_text() == "READY", "HUD shows 12 / 48 READY")
	_check(hud.get_displayed_health() == 100.0 and hud.get_health_text() == "100 / 100", "HUD shows 100 / 100 health")
	_check(hud.get_encounter_text().contains("DORMANT"), "HUD reports the combat yard as DORMANT")
	_check(not hud.is_aiming_displayed() and hud.get_hit_marker_alpha() == 0.0, "crosshair is neutral when not aiming or hitting")

	await _tap_action("toggle_debug_overlay")
	_check(debug_label.text.contains("COMBAT") and debug_label.text.contains("Vanguard P9") and debug_label.text.contains("12 / 48") and debug_label.text.contains("Yard") and debug_label.text.contains("DORMANT"),
		"debug overlay renders combat telemetry")
	await _tap_action("toggle_debug_overlay")

	# --- Quiet corner: aim camera, weapon handling, reload ------------------
	await _place_player(Vector3(-50.0, 0.15, -45.0))
	_check(_flat_distance(_player.global_position, Vector3(-50.0, 0.0, -45.0)) < 1.0, "player moved to the quiet south-west corner")
	_check(encounter.get_status_text() == "DORMANT", "encounter stays dormant far from the yard")

	Input.action_press("aim")
	await _wait_physics_frames(14)
	var camera := _player.get_camera()
	var spring := _player.get_node("CameraPivot/SpringArm3D") as SpringArm3D
	var pivot := _player.get_node("CameraPivot") as Node3D
	_check(_player.is_aiming() and _player.get_state_name() == "AIMING", "holding aim puts the player in AIMING")
	_check(combat.get_spread_degrees() < pistol_data.spread_degrees * 0.5,
		"aiming tightens spread (%.2f -> %.2f deg)" % [pistol_data.spread_degrees, combat.get_spread_degrees()])
	_check(camera.fov < 63.0, "aiming narrows the camera FOV toward 58 (%.1f)" % camera.fov)
	_check(spring.spring_length < 3.3, "aiming pulls the camera closer (spring %.2f m)" % spring.spring_length)
	var shoulder_vec := pivot.global_position - _player.global_position
	var view_forward := -camera.global_transform.basis.z
	view_forward.y = 0.0
	view_forward = view_forward.normalized()
	var shoulder_lateral := shoulder_vec.dot(camera.global_transform.basis.x)
	var shoulder_depth := shoulder_vec.dot(view_forward)
	_check(absf(shoulder_lateral - PlayerController.AIM_SHOULDER_OFFSET) < 0.05 and absf(shoulder_depth) < 0.15,
		"aiming offsets the camera to the right of the view axis (lateral %.2f m, depth %.2f m)" % [shoulder_lateral, shoulder_depth])
	hud.refresh()
	_check(hud.is_aiming_displayed() and crosshair.aiming, "HUD crosshair switches to the aiming state")
	var aim_start := _player.global_position
	Input.action_press("move_forward")
	Input.action_press("sprint")
	await _wait_physics_frames(40)
	_check(_player.get_state_name() == "AIMING", "aiming keeps priority over moving and sprinting")
	_check(absf(_player.get_horizontal_speed() - PlayerController.AIM_SPEED) < 0.2,
		"aiming movement is capped at AIM_SPEED (%.2f m/s)" % _player.get_horizontal_speed())
	_check(_player.global_position.distance_to(aim_start) > 1.0, "player still moves while aiming")
	Input.action_release("sprint")
	Input.action_release("move_forward")
	Input.action_release("aim")
	await _wait_physics_frames(18)
	_check(not _player.is_aiming() and _player.get_state_name() == "IDLE", "releasing aim returns to IDLE")
	_check(camera.fov > 64.5 and spring.spring_length > 4.2 and Vector2(pivot.position.x, pivot.position.z).length() < 0.05,
		"releasing aim restores the follow camera (fov %.1f, spring %.2f, shoulder %.3f)" % [camera.fov, spring.spring_length, Vector2(pivot.position.x, pivot.position.z).length()])
	_check(absf(combat.get_spread_degrees() - pistol_data.spread_degrees) < 0.001, "hip-fire spread returns after releasing aim")
	hud.refresh()
	_check(not hud.is_aiming_displayed() and not crosshair.aiming, "HUD crosshair leaves the aiming state")

	# Fire one pistol round into open space.
	Input.action_press("shoot")
	await _wait_physics_frames(2)
	Input.action_release("shoot")
	_check(combat.get_shots_fired() == 1 and combat.get_magazine() == 11 and combat.get_reserve() == 48, "tapping fire spends one pistol round (11 / 48)")
	_check(combat.get_shots_hit() == 0 and combat.get_hit_marker_alpha() == 0.0, "a shot into empty space registers no hit")
	_check(fx.get_active_tracer_count() > 0, "gunshot spawns a visible tracer")
	await _wait_physics_frames(1)
	_check(_player.get_state_name() == "ATTACKING", "firing enters ATTACKING during the attack pulse (state %s)" % _player.get_state_name())
	await _wait_physics_frames(8)
	_check(_guards_all_at(enemies, "PATROL"), "distant gunfire is outside the guards' hearing range")

	# Reload: shot during reload is ignored, timer fills the magazine.
	await _press_physics_action("reload")
	_check(combat.is_reloading() and _player.is_reloading() and _player.get_state_name() == "RELOADING", "R starts a reload and enters RELOADING")
	_check(combat.get_reload_remaining() > 1.0 and combat.get_reload_progress() < 0.3, "reload begins with a 1.4 s timer")
	hud.refresh()
	_check(hud.get_weapon_status_text().begins_with("RELOADING"), "HUD reports RELOADING with time left (\"%s\")" % hud.get_weapon_status_text())
	_check(crosshair.reloading, "crosshair shows the reload ring")
	Input.action_press("shoot")
	await _wait_physics_frames(2)
	Input.action_release("shoot")
	await _wait_physics_frames(1)
	_check(combat.get_shots_fired() == 1 and combat.get_magazine() == 11, "trigger pulls are ignored during a reload")
	var reload_done: bool = await _wait_until(func() -> bool: return not combat.is_reloading(), 150)
	_check(reload_done, "reload finishes after its timer")
	_check(combat.get_magazine() == 12 and combat.get_reserve() == 47, "reload fills the magazine from reserve (12 / 47)")
	await _wait_physics_frames(1)
	_check(_player.get_state_name() == "IDLE" and not combat.is_reloading(), "player returns to IDLE after reloading")
	hud.refresh()
	_check(hud.get_displayed_magazine() == 12 and hud.get_displayed_reserve() == 47 and hud.get_weapon_status_text() == "READY" and not crosshair.reloading,
		"HUD shows 12 / 47 READY with the reload ring cleared")

	# Switching weapons during a reload cancels it; pistol keeps its ammo.
	Input.action_press("shoot")
	await _wait_physics_frames(2)
	Input.action_release("shoot")
	await _wait_physics_frames(14)
	_check(combat.get_shots_fired() == 2 and combat.get_magazine() == 11 and combat.get_reserve() == 47, "second pistol shot leaves 11 / 47")
	await _press_physics_action("reload")
	_check(combat.is_reloading(), "reload is in progress before switching")
	await _press_physics_action("weapon_next")
	_check(combat.get_current_index() == 1 and combat.get_weapon_data().weapon_id == &"shotgun", "weapon_next switches to the shotgun (index 1)")
	_check(combat.get_magazine() == 6 and combat.get_reserve() == 24, "shotgun is loaded 6 / 24")
	_check(not combat.is_reloading() and not combat.get_weapon_state(0).is_reloading(), "switching weapons cancels the pistol reload")
	_check(combat.get_weapon_state(0).get_magazine() == 11 and combat.get_weapon_state(0).get_reserve() == 47, "cancelled reload leaves the pistol at 11 / 47")
	hud.refresh()
	_check(hud.get_displayed_weapon_name() == "Rangeback 12" and hud.get_displayed_weapon_category() == "shotgun" and hud.get_displayed_magazine() == 6 and hud.get_displayed_reserve() == 24,
		"HUD updates to the shotgun 6 / 24")
	Input.action_press("shoot")
	await _wait_physics_frames(2)
	Input.action_release("shoot")
	await _wait_physics_frames(1)
	_check(combat.get_shots_fired() == 3 and combat.get_magazine() == 5 and combat.get_reserve() == 24, "shotgun fires one shell per trigger pull (5 / 24 left)")
	_check(combat.get_shots_hit() == 0, "shotgun pellets into open space register no hit")

	await _press_physics_action("weapon_prev")
	_check(combat.get_current_index() == 0 and combat.get_weapon_data().weapon_id == &"pistol", "weapon_prev returns to the pistol")
	await _press_physics_action("reload")
	var pistol_reloaded: bool = await _wait_until(func() -> bool: return not combat.is_reloading(), 150)
	_check(pistol_reloaded and combat.get_magazine() == 12 and combat.get_reserve() == 46, "pistol reload completes at 12 / 46")
	await _press_physics_action("weapon_prev")
	_check(combat.get_current_index() == 2 and combat.get_weapon_data().weapon_id == &"carbine", "weapon_prev from the first slot wraps to the carbine (index 2)")
	_check(combat.get_magazine() == 30 and combat.get_reserve() == 90, "carbine is loaded 30 / 90")
	hud.refresh()
	_check(hud.get_displayed_weapon_name() == "Cougar AR" and hud.get_displayed_weapon_category() == "carbine" and hud.get_displayed_magazine() == 30 and hud.get_displayed_reserve() == 90,
		"HUD updates to the carbine 30 / 90")
	var shots_before_auto := combat.get_shots_fired()
	Input.action_press("shoot")
	await _wait_physics_frames(30)
	Input.action_release("shoot")
	await _wait_physics_frames(2)
	var auto_shots := combat.get_shots_fired() - shots_before_auto
	_check(auto_shots >= 4, "holding fire with the automatic carbine fires multiple rounds (%d shots in 0.5 s)" % auto_shots)
	_check(combat.get_magazine() == 30 - auto_shots and combat.get_reserve() == 90, "carbine ammo drops by one per automatic shot (%d / 90)" % combat.get_magazine())
	hud.refresh()
	_check(hud.get_displayed_magazine() == 30 - auto_shots and hud.get_weapon_status_text() == "READY", "HUD tracks automatic fire (%d)" % hud.get_displayed_magazine())
	await _press_physics_action("weapon_next")
	_check(combat.get_current_index() == 0 and combat.get_weapon_data().weapon_id == &"pistol", "weapon_next from the last slot wraps back to the pistol")
	_check(combat.get_magazine() == 12 and combat.get_reserve() == 46, "pistol keeps its reloaded 12 / 46 loadout")
	_check(combat.get_shots_hit() == 0, "no weapon test shot hit anything")
	_check(_guards_all_at(enemies, "PATROL") and _guards_all_full_health(enemies), "weapon tests did not disturb the dormant yard")

	# --- Combat yard: activate, shoot, take fire, clear ---------------------
	var shots_before_combat := combat.get_shots_fired()
	var hits_before_combat := combat.get_shots_hit()
	await _place_player(Vector3(-23.0, 0.15, 14.0))
	_check(encounter.is_active() and not encounter.is_cleared() and encounter.get_status_text() == "ACTIVE", "stepping into the yard activates the encounter")
	var alerted := 0
	for enemy: EnemyController in enemies:
		if enemy.is_alerted():
			alerted += 1
	_check(alerted == 3, "all three guards are alerted when the encounter starts (%d/3)" % alerted)
	var guard_engagement_on := true
	for enemy: EnemyController in enemies:
		if not enemy.is_engagement_enabled():
			guard_engagement_on = false
	_check(guard_engagement_on, "activating the encounter enables engagement for every guard")
	hud.refresh()
	_check(hud.get_encounter_text().contains("ACTIVE") and hud.get_encounter_text().contains("3/3"), "HUD shows the yard ACTIVE with 3/3 hostiles (\"%s\")" % hud.get_encounter_text())

	var guard_a := enemies[0]
	var guard_b := enemies[1]
	var guard_c := enemies[2]
	_check(guard_a.get_guard_id() == &"guard_a" and guard_b.get_guard_id() == &"guard_b" and guard_c.get_guard_id() == &"guard_c", "guards are ordered A, B, C in the encounter")
	_check(guard_a.get_display_name() == "Yard Guard A", "guards carry display names")
	_player.look_at_point(guard_a.global_position + Vector3(0.0, 1.0, 0.0))
	await _wait_physics_frames(1)
	_check(_player_camera_hits(_player, guard_a), "gateway has a clear line of sight to Guard A")
	var shots0 := combat.get_shots_fired()
	var hits0 := combat.get_shots_hit()
	var hp0 := guard_a.get_health()
	Input.action_press("shoot")
	await _wait_physics_frames(2)
	Input.action_release("shoot")
	_check(combat.get_shots_fired() == shots0 + 1 and combat.get_shots_hit() == hits0 + 1, "aimed pistol shot fires once and hits Guard A")
	_check(combat.get_magazine() == 11 and combat.get_reserve() == 46, "pistol ammo drops to 11 / 46 after the hit")
	_check(is_equal_approx(guard_a.get_health(), hp0 - 24.0), "pistol deals 24 damage at close range (Guard A %.0f -> %.0f hp)" % [hp0, guard_a.get_health()])
	_check(combat.get_hit_marker_alpha() > 0.5 and fx.get_active_tracer_count() > 0, "hit confirms with a hit marker and tracer")
	await _wait_physics_frames(1)
	_check(_player.get_state_name() == "ATTACKING", "firing puts the player in ATTACKING (state %s)" % _player.get_state_name())
	hud.refresh()
	_check(hud.get_displayed_magazine() == 11 and hud.get_displayed_reserve() == 46, "HUD shows 11 / 46 after the first hit")
	_check(hud.get_hit_marker_alpha() > 0.0 and crosshair.hit_alpha > 0.0, "HUD crosshair shows the hit marker")

	# Guards react, shoot back and damage the player.
	var took_damage: bool = await _wait_until(func() -> bool: return _player.get_health() < 100.0, 300)
	var enemy_shots := 0
	for enemy: EnemyController in enemies:
		enemy_shots += enemy.get_shots_fired()
	_check(took_damage, "an alerted guard shoots and damages the player (health %.0f)" % _player.get_health())
	_check(enemy_shots > 0, "guards fire their weapons during the encounter (%d enemy shots)" % enemy_shots)
	hud.refresh()
	var health_state := (hud.get_node("Root/HealthPanel/HealthBox/HealthStateLabel") as Label).text
	_check(hud.get_displayed_health() < 100.0 and hud.get_health_text() != "100 / 100", "HUD health drops after enemy fire (\"%s\")" % hud.get_health_text())
	_check(health_state == "HURT" or health_state == "INJURED", "HUD health state reads HURT/INJURED (\"%s\")" % health_state)

	for enemy: EnemyController in enemies:
		if enemy.is_dead():
			continue
		var killed: bool = await _combat_kill_enemy(enemy)
		_check(killed, "%s is defeated with aimed player shots" % enemy.get_display_name())
		_check(not _player.is_dead() and _player.get_health() > 0.0, "player survives against %s (health %.0f)" % [enemy.get_display_name(), _player.get_health()])
		if _player.is_dead():
			return
	_check(guard_a.is_dead() and guard_b.is_dead() and guard_c.is_dead(), "all three guards are dead")
	_check(encounter.get_alive_count() == 0 and encounter.is_cleared() and not encounter.is_active() and encounter.get_status_text() == "CLEARED",
		"encounter reports CLEARED with zero hostiles")
	hud.refresh()
	_check(hud.get_encounter_text().contains("CLEARED"), "HUD reports the yard CLEARED (\"%s\")" % hud.get_encounter_text())
	var combat_shots := combat.get_shots_fired() - shots_before_combat
	var combat_hits := combat.get_shots_hit() - hits_before_combat
	_check(combat_shots >= 9 and combat_shots == combat_hits, "all %d combat shots hit (%d hits)" % [combat_shots, combat_hits])
	var cleared_frames: int = 0
	while cleared_frames < 30:
		cleared_frames += 1
		await get_tree().physics_frame
	_check(encounter.is_cleared() and not encounter.is_active(), "cleared encounter stays cleared")

	# --- Death, respawn and health regeneration -----------------------------
	await _press_physics_action("weapon_next")
	_check(combat.get_current_index() == 1, "equipped the shotgun before the death test")
	var death_pos := _player.global_position
	_player.apply_damage(999.0)
	await _wait_physics_frames(1)
	_check(_player.is_dead() and _player.get_health() == 0.0 and _player.get_state_name() == "DEAD", "lethal damage kills the player and enters DEAD")
	hud.refresh()
	_check(hud.get_displayed_health() == 0.0 and hud.get_health_text() == "0 / 100", "HUD shows 0 / 100 health while dead")
	var down_state := (hud.get_node("Root/HealthPanel/HealthBox/HealthStateLabel") as Label).text
	_check(down_state.begins_with("DOWN") and down_state.contains("RESPAWN"), "HUD shows the respawn countdown (\"%s\")" % down_state)
	_check(hud.is_health_panel_visible() and not hud.is_crosshair_visible(), "HUD hides the crosshair while dead but keeps the health panel")
	_check(hud.get_weapon_status_text() == "DOWN", "HUD weapon status reads DOWN while dead")
	var shots_at_death := combat.get_shots_fired()
	var shotgun_mag_at_death := combat.get_magazine()
	Input.action_press("move_forward")
	Input.action_press("shoot")
	await _wait_physics_frames(10)
	Input.action_release("shoot")
	Input.action_release("move_forward")
	_check(_player.global_position.distance_to(death_pos) < 0.5, "dead player ignores movement input")
	_check(combat.get_shots_fired() == shots_at_death and combat.get_magazine() == shotgun_mag_at_death, "dead player cannot fire or spend ammo")
	var respawned: bool = await _wait_until(func() -> bool: return not _player.is_dead(), 200)
	_check(respawned, "player respawns after the respawn delay")
	# The body reports its pre-death floor contact for a tick, then the capsule
	# is re-enabled after two ticks (see PlayerController._respawn). Let the
	# landing settle before asserting.
	await _wait_physics_frames(4)
	var respawn_landed: bool = await _wait_until(func() -> bool: return _player.is_on_floor(), 30)
	await _wait_physics_frames(2)
	_check(respawn_landed and _player.get_state_name() == "IDLE" and _player.get_health() == 100.0 and _player.is_on_floor(),
		"respawn restores 100 hp, IDLE and floor contact (landed %s, state %s, hp %.1f, on_floor %s, y %.3f)" % [
			str(respawn_landed), _player.get_state_name(), _player.get_health(), str(_player.is_on_floor()), _player.global_position.y,
		])
	_check(_flat_distance(_player.global_position, Vector3(0.0, 0.0, 16.0)) < 0.6, "respawn returns the player to the start point (%.2f m)" % _flat_distance(_player.global_position, Vector3(0.0, 0.0, 16.0)))
	var shape := _player.get_node("CollisionShape3D") as CollisionShape3D
	var visual := _player.get_node("Visual") as Node3D
	_check(not shape.disabled and visual.visible and visual.rotation.length() < 0.01, "respawn restores collision, upright model and visibility")
	_check(get_viewport().get_camera_3d() == camera and camera.current, "respawn keeps the on-foot camera current")
	_check(combat.get_current_index() == 0 and combat.get_weapon_data().weapon_id == &"pistol" and combat.get_magazine() == 12 and combat.get_reserve() == 48, "respawn resets the loadout to the pistol 12 / 48")
	var shotgun_state := combat.get_weapon_state(1)
	var carbine_state := combat.get_weapon_state(2)
	_check(shotgun_state.get_magazine() == 6 and shotgun_state.get_reserve() == 24 and carbine_state.get_magazine() == 30 and carbine_state.get_reserve() == 90,
		"respawn resupplies every carried weapon")
	hud.refresh()
	_check(hud.is_weapon_panel_visible() and hud.is_crosshair_visible() and hud.get_health_text() == "100 / 100" and hud.get_displayed_weapon_name() == "Vanguard P9" and hud.get_displayed_magazine() == 12,
		"HUD returns to full health and the pistol after respawn")

	_player.apply_damage(40.0)
	_check(_player.get_health() == 60.0 and not _player.is_dead(), "non-lethal damage leaves the player at 60 hp")
	hud.refresh()
	_check(hud.get_health_text() == "60 / 100" and (hud.get_node("Root/HealthPanel/HealthBox/HealthStateLabel") as Label).text == "HURT", "HUD shows 60 / 100 HURT")
	await _wait_physics_frames(200)
	_check(_player.get_health() == 60.0, "health does not regenerate during the 4 s delay (%.1f)" % _player.get_health())
	var regenerating: bool = await _wait_until(func() -> bool: return _player.get_health() > 62.0, 150)
	_check(regenerating, "health regenerates after the delay (%.1f hp)" % _player.get_health())
	var fully_healed: bool = await _wait_until(func() -> bool: return _player.get_health() >= 100.0, 420)
	_check(fully_healed and _player.get_health() == 100.0, "regeneration caps at full health")
	hud.refresh()
	_check(hud.get_health_text() == "100 / 100" and (hud.get_node("Root/HealthPanel/HealthBox/HealthStateLabel") as Label).text == "STABLE", "HUD returns to 100 / 100 STABLE")


## Fresh-session check on the inline-loaded world: shooting a dormant guard
## from outside the yard's activation radius must wake the whole encounter.
func _run_ambush_wake_check(hunter: PlayerController) -> void:
	print("\n-- combat: attacking a dormant guard from outside the yard wakes the encounter --")
	var encounter := get_tree().get_first_node_in_group("combat_encounter") as CombatEncounter
	_check(hunter != null and encounter != null, "fresh session has a player and a combat encounter")
	if hunter == null or encounter == null:
		return
	var guards := encounter.get_enemies()
	_check(guards.size() == 3 and encounter.get_status_text() == "DORMANT" and not encounter.is_active(), "fresh session starts with three patrolling guards and a dormant encounter")
	if guards.is_empty():
		return
	var target := guards[0]
	hunter.global_position = Vector3(-20.6, 0.15, 14.0)
	hunter.velocity = Vector3.ZERO
	await _wait_physics_frames(12)
	_check(encounter.get_status_text() == "DORMANT", "standing 13.4 m from the yard centre is outside the activation radius")
	_check(not target.is_engagement_enabled() and target.get_state_name() == "PATROL", "the target guard is still dormant and on patrol")
	hunter.look_at_point(target.global_position + Vector3(0.0, 1.0, 0.0))
	await _wait_physics_frames(1)
	_check(_player_camera_hits(hunter, target), "the spot outside the yard has a clear line of sight to Guard A")
	var hp_before := target.get_health()
	Input.action_press("shoot")
	await _wait_physics_frames(2)
	Input.action_release("shoot")
	_check(target.get_health() < hp_before, "a pistol shot from outside the yard hits the dormant guard (%.0f -> %.0f hp)" % [hp_before, target.get_health()])
	_check(encounter.is_active() and encounter.get_status_text() == "ACTIVE", "damaging a dormant guard wakes the encounter")
	var engaged := 0
	var alerted := 0
	for guard: EnemyController in guards:
		if guard.is_engagement_enabled():
			engaged += 1
		if guard.is_alerted():
			alerted += 1
	_check(engaged == 3 and alerted == 3, "waking the encounter enables engagement and alerts all three guards (%d engaged, %d alerted)" % [engaged, alerted])
	Input.action_release("shoot")


## Milestone 06 "Heat": kiosk robbery, police dispatch, BUSTED, gunfire/police
## kill heat, evade decay and death-clear. Runs after the combat checks, with
## the yard cleared and the player at spawn on foot with full health.
func _run_wanted_checks(world: Node, hud: Hud, debug_label: Label) -> void:
	print("\n-- wanted (Heat): kiosk robbery, dispatch, BUSTED, crimes, evade, death --")
	var director := get_tree().get_first_node_in_group("wanted_director") as WantedDirector
	_check(director != null and world.is_ancestor_of(director), "test range holds a WantedDirector in the wanted_director group")
	_check(hud.get_node_or_null("Root/RobPrompt/RobLabel") != null and hud.get_node_or_null("Root/BustedBanner/BustedLabel") != null, "HUD has a rob prompt and a BUSTED banner")
	if director == null:
		return
	var combat := _player.get_combat()
	var spawn_point := Vector3(0.0, 0.0, 16.0)
	var kiosk_spot := Vector3(6.5, 0.15, 16.0)
	_check(director.is_authority() and not director.is_network_replica(), "solo director is the authority, not a replica")
	_check(not director.is_wanted() and director.get_officer_count() == 0 and director.get_active_officers().is_empty(), "wanted level starts clean with no officers")
	_check(director.get_kiosk_position().is_equal_approx(Vector3(6.5, 0.0, 14.5)), "kiosk position matches the test range kiosk")
	_check(not director.is_player_near_kiosk(_player), "player at spawn is outside the kiosk prompt radius")
	hud.refresh()
	_check(not hud.is_wanted_label_visible() and not hud.is_rob_prompt_visible() and not hud.is_busted_banner_visible(), "HUD hides every Heat widget while not wanted")

	# --- Edge cases before any robbery ---------------------------------------
	await _place_player(Vector3(0.0, 0.15, 16.0))
	await _tap_action("rob")
	await _wait_physics_frames(2)
	_check(not director.is_wanted() and director.get_heat() == 0.0 and director.get_officer_count() == 0, "rob input away from the kiosk does nothing")
	Input.action_press("shoot")
	await _wait_physics_frames(2)
	Input.action_release("shoot")
	await _wait_physics_frames(2)
	_check(not director.is_wanted() and director.get_heat() == 0.0, "gunfire while not wanted adds no heat (robbery is the only trigger)")
	hud.refresh()
	_check(not hud.is_rob_prompt_visible(), "no rob prompt away from the kiosk")

	# --- Phase A: robbery, dispatch, overlay, BUSTED -------------------------
	var busted_events: Array[int] = [0]
	var player_busted: Array[int] = [0]
	director.busted.connect(func(_p: PlayerController) -> void:
		busted_events[0] += 1
	)
	_player.busted.connect(func() -> void:
		player_busted[0] += 1
	)
	await _place_player(kiosk_spot)
	_check(director.is_player_near_kiosk(_player), "player at the kiosk counter is inside the rob prompt radius")
	hud.refresh()
	_check(hud.is_rob_prompt_visible() and hud.get_rob_prompt_text() == "[F]  Rob Quick Cash", "HUD shows \"[F]  Rob Quick Cash\" near the kiosk (\"%s\")" % hud.get_rob_prompt_text())
	_check(not hud.is_enter_prompt_visible(), "no enter-vehicle prompt at the kiosk")
	await _tap_action("rob")
	var dispatched: bool = await _wait_until(func() -> bool: return director.get_officer_count() == 4, 10)
	_check(director.is_wanted() and is_equal_approx(director.get_heat(), 40.0) and director.get_stars() == 2 and director.get_wanted_text() == "WANTED [##---] 2/5",
		"robbing the kiosk starts a 2-star wanted level at 40 heat (\"%s\")" % director.get_wanted_text())
	_check(dispatched and director.get_officer_target() == 4, "two stars dispatch four officers (%d)" % director.get_officer_count())
	var officers_ok := director.get_active_officers().size() == 4
	for officer: EnemyController in director.get_active_officers():
		if not officer.is_police_officer() or not officer.is_in_group("police") or officer.is_in_group("enemies"):
			officers_ok = false
		if _flat_distance(officer.global_position, director.get_kiosk_position()) < 20.0:
			officers_ok = false
	_check(officers_ok, "officers are police-only, spawned on the dispatch ring well outside view range")
	hud.refresh()
	_check(hud.is_wanted_label_visible() and hud.get_wanted_text() == "WANTED [##---] 2/5" and hud.get_wanted_stars() == 2, "HUD shows the two-star wanted label (\"%s\")" % hud.get_wanted_text())
	_check(hud.is_rob_prompt_visible(), "rob prompt stays available at the kiosk while wanted")
	await _tap_action("toggle_debug_overlay")
	_check(debug_label.text.contains("WANTED") and debug_label.text.contains("Stars          2 / 5") and debug_label.text.contains("Heat           40 / 100")
		and debug_label.text.contains("Officers       4 alive  /  4 target") and debug_label.text.contains("Kiosk          6.5, 14.5"),
		"debug overlay renders the WANTED block")
	await _tap_action("toggle_debug_overlay")

	# Officers are alerted to the kiosk crime scene and advance on it.
	var anchor_officer: EnemyController = director.get_active_officers()[0]
	var approach_start := _flat_distance(anchor_officer.global_position, director.get_kiosk_position())
	await _wait_physics_frames(90)
	var anchor_valid := is_instance_valid(anchor_officer) and not anchor_officer.is_dead()
	_check(anchor_valid and anchor_officer.get_state_name() != "PATROL", "dispatched officers are alerted and advance on the crime scene (state %s)" % (anchor_officer.get_state_name() if anchor_valid else "gone"))
	var approach_now := _flat_distance(anchor_officer.global_position, director.get_kiosk_position()) if anchor_valid else approach_start
	_check(anchor_valid and approach_now < approach_start - 0.5, "officer closes on the kiosk crime scene (%.1f -> %.1f m)" % [approach_start, approach_now])

	# Hold the player next to a living officer until BUSTED triggers.
	var busted := false
	for i: int in 180:
		if not director.is_wanted():
			busted = true
			break
		var live: Array[EnemyController] = director.get_active_officers()
		if live.is_empty():
			break
		if _player.get_health() < 100.0:
			_player.heal(40.0)
		_player.global_position = live[0].global_position + Vector3(0.8, 0.05, 0.0)
		_player.velocity = Vector3.ZERO
		await get_tree().physics_frame
	await _wait_physics_frames(2)
	_check(busted and not director.is_wanted() and director.get_heat() == 0.0, "standing next to an officer for 1 s gets the player BUSTED and clears the wanted level")
	_check(busted_events[0] == 1 and player_busted[0] == 1, "BUSTED emits the director and player signals once each (%d / %d)" % [busted_events[0], player_busted[0]])
	_check(director.is_busted_banner_visible() and director.get_busted_banner_time() > 0.0 and director.get_banner_text() == "BUSTED", "BUSTED banner timer starts at 2.5 s")
	_check(director.get_officer_count() == 0 and director.get_active_officers().is_empty(), "BUSTED withdraws every officer")
	_check(not _player.is_dead() and _player.get_health() == 100.0 and _flat_distance(_player.global_position, spawn_point) < 0.6,
		"BUSTED respawns the player at the start point with full health (%.2f m)" % _flat_distance(_player.global_position, spawn_point))
	_check(combat != null and combat.get_current_index() == 0 and combat.get_magazine() == 12 and combat.get_reserve() == 48, "BUSTED resets the loadout to pistol 12 / 48")
	hud.refresh()
	_check(hud.is_busted_banner_visible() and not hud.is_wanted_label_visible() and not hud.is_rob_prompt_visible(), "HUD shows the BUSTED banner and clears the wanted widgets")
	await _wait_physics_frames(160)
	_check(not director.is_busted_banner_visible(), "BUSTED banner hides after its 2.5 s timer")
	hud.refresh()
	_check(not hud.is_busted_banner_visible(), "HUD hides the BUSTED banner after the timer")

	# --- Phase B: gunshot, police kill, escape and evade ---------------------
	await _place_player(kiosk_spot)
	await _tap_action("rob")
	var dispatched_b: bool = await _wait_until(func() -> bool: return director.get_officer_count() == 4, 10)
	_check(dispatched_b and is_equal_approx(director.get_heat(), 40.0) and director.get_stars() == 2, "second robbery starts wanted again (40 heat, 2 stars)")
	Input.action_press("shoot")
	await _wait_physics_frames(2)
	Input.action_release("shoot")
	await _wait_physics_frames(1)
	_check(is_equal_approx(director.get_heat(), 48.0) and director.get_stars() == 3, "firing while wanted adds a gunshot crime (48 heat, 3 stars)")
	var six: bool = await _wait_until(func() -> bool: return director.get_officer_count() == 6, 15)
	_check(six and director.get_officer_target() == 6, "three stars dispatch six officers (%d, target %d)" % [director.get_officer_count(), director.get_officer_target()])
	var victim: EnemyController = director.get_active_officers()[0]
	victim.apply_damage(999.0, _player.global_position, true)
	_check(victim.is_dead() and victim.was_killed_by_player() and victim.is_police_officer(), "the first officer dies from player-caused damage")
	var eight: bool = await _wait_until(func() -> bool: return director.get_officer_count() == 8, 15)
	_check(is_equal_approx(director.get_heat(), 73.0) and director.get_stars() == 4 and director.get_officer_target() == 8,
		"a police kill adds 25 heat (%.0f heat, %d stars, target %d)" % [director.get_heat(), director.get_stars(), director.get_officer_target()])
	_check(eight and director.get_officer_count() == 8 and director.get_alive_officer_count() == 7, "the dead officer lingers on the roster (%d officers, %d alive)" % [director.get_officer_count(), director.get_alive_officer_count()])
	if _player.get_health() < 100.0:
		_player.heal(100.0)
	await _place_player(Vector3(-48.0, 0.15, -48.0))
	_check(director.is_wanted(), "wanted level holds during the 5 s grace period")
	var grace_hold: bool = await _wait_until(func() -> bool: return director.get_heat() < 72.9, 330)
	_check(grace_hold and director.is_wanted(), "heat starts decaying after the grace period (%.1f)" % director.get_heat())
	var evaded: bool = await _wait_until(func() -> bool: return not director.is_wanted(), 900)
	_check(evaded and director.get_heat() == 0.0 and director.get_stars() == 0 and director.get_wanted_text() == "WANTED [-----] 0/5", "evading far from the police decays the wanted level to zero")
	_check(director.get_officer_count() == 0 and director.get_active_officers().is_empty() and not _player.is_dead(), "evade withdraws the police (%d officers, player alive %s)" % [director.get_officer_count(), str(not _player.is_dead())])
	hud.refresh()
	_check(not hud.is_wanted_label_visible() and not hud.is_rob_prompt_visible(), "HUD hides the wanted label after evading")

	# --- Phase C: player death clears the wanted level -----------------------
	await _place_player(kiosk_spot)
	await _tap_action("rob")
	var dispatched_c: bool = await _wait_until(func() -> bool: return director.get_officer_count() == 4, 10)
	_check(dispatched_c and director.is_wanted() and director.get_stars() == 2, "third robbery starts wanted for the death test")
	_player.apply_damage(999.0)
	await _wait_physics_frames(1)
	_check(_player.is_dead(), "lethal damage kills the player while wanted")
	var death_cleared: bool = await _wait_until(func() -> bool: return not director.is_wanted(), 10)
	_check(death_cleared and director.get_heat() == 0.0 and director.get_officer_count() == 0 and not director.is_busted_banner_visible(),
		"player death clears the wanted level and withdraws the police (no BUSTED banner)")
	hud.refresh()
	_check(not hud.is_wanted_label_visible() and not hud.is_rob_prompt_visible(), "HUD hides the wanted label while the player is dead")
	var respawned: bool = await _wait_until(func() -> bool: return not _player.is_dead(), 200)
	await _wait_physics_frames(6)
	_check(respawned and not director.is_wanted() and _flat_distance(_player.global_position, spawn_point) < 0.6 and _player.get_health() == 100.0,
		"player respawns clean at the start point after a wanted death (%.2f m)" % _flat_distance(_player.global_position, spawn_point))


# --- Helpers for the combat checks -------------------------------------------

## Taps a one-shot input action. In Godot 4.8 an action_press issued after a
## physics_frame resume is reported as is_action_just_pressed() on the NEXT
## physics tick (verified with --fixed-fps 60), so hold for two ticks.
func _press_physics_action(action: String) -> void:
	Input.action_press(action)
	await _wait_physics_frames(2)
	Input.action_release(action)
	await _wait_physics_frames(1)


func _guards_all_at(enemies: Array[EnemyController], state_name: String) -> bool:
	for enemy: EnemyController in enemies:
		if enemy.is_dead() or enemy.get_state_name() != state_name:
			return false
	return true


func _guards_all_full_health(enemies: Array[EnemyController]) -> bool:
	for enemy: EnemyController in enemies:
		if enemy.is_dead() or not is_equal_approx(enemy.get_health(), 60.0):
			return false
	return true


## True when the player's current camera centre ray first strikes [param enemy].
func _player_camera_hits(shooter: PlayerController, enemy: EnemyController) -> bool:
	var camera := shooter.get_camera()
	if camera == null:
		return false
	var from := camera.global_position
	var forward := -camera.global_transform.basis.z
	if forward.length_squared() < 0.0001:
		return false
	var query := PhysicsRayQueryParameters3D.create(from, from + forward.normalized() * 120.0, 9, [shooter.get_rid()])
	var result := shooter.get_world_3d().direct_space_state.intersect_ray(query)
	if result.is_empty():
		return false
	return result["collider"] == enemy


## Fires aimed pistol shots at [param enemy] until it dies; repositions to a
## clear firing spot if cover blocks the current line of fire.
func _combat_kill_enemy(enemy: EnemyController) -> bool:
	var combat := _player.get_combat()
	var attempts := 0
	while not enemy.is_dead() and attempts < 16:
		attempts += 1
		if _player.is_dead():
			return false
		var can_fire: bool = await _wait_until(func() -> bool: return combat.get_current_weapon().can_fire(), 40)
		if not can_fire:
			if combat.get_magazine() <= 0:
				await _press_physics_action("reload")
				await _wait_until(func() -> bool: return combat.get_current_weapon().can_fire(), 180)
			continue
		_player.look_at_point(enemy.global_position + Vector3(0.0, 1.0, 0.0))
		await _wait_physics_frames(1)
		if not _player_camera_hits(_player, enemy):
			var moved: bool = await _reposition_for_shot(enemy)
			if not moved:
				continue
			_player.look_at_point(enemy.global_position + Vector3(0.0, 1.0, 0.0))
			await _wait_physics_frames(1)
			if not _player_camera_hits(_player, enemy):
				continue
		var health_before := enemy.get_health()
		Input.action_press("shoot")
		await _wait_physics_frames(2)
		Input.action_release("shoot")
		await _wait_physics_frames(1)
		if enemy.get_health() >= health_before and not enemy.is_dead():
			await _wait_physics_frames(2)
	return enemy.is_dead()


## Teleports the player to the nearest free spot with a clear world line to
## [param enemy]. Returns true when a firing position was found.
func _reposition_for_shot(enemy: EnemyController) -> bool:
	var space := _player.get_world_3d().direct_space_state
	var center := enemy.global_position + Vector3(0.0, 1.0, 0.0)
	var radii: Array[float] = [5.0, 6.5, 4.0, 8.0]
	for radius: float in radii:
		for i: int in 12:
			var angle := TAU * float(i) / 12.0 + radius * 0.7
			var spot := enemy.global_position + Vector3(cos(angle), 0.0, sin(angle)) * radius
			spot.y = 0.15
			if absf(spot.x) > 50.0 or absf(spot.z) > 50.0:
				continue
			var shape := SphereShape3D.new()
			shape.radius = 0.45
			var shape_query := PhysicsShapeQueryParameters3D.new()
			shape_query.shape = shape
			shape_query.transform = Transform3D(Basis.IDENTITY, spot + Vector3(0.0, 1.0, 0.0))
			shape_query.collision_mask = 1
			if not space.intersect_shape(shape_query, 1).is_empty():
				continue
			var eye := spot + Vector3(0.0, 1.7, 0.0)
			var world_ray := PhysicsRayQueryParameters3D.create(eye, center, 1)
			if not space.intersect_ray(world_ray).is_empty():
				continue
			_player.global_position = spot
			_player.velocity = Vector3.ZERO
			await _wait_physics_frames(3)
			_player.look_at_point(enemy.global_position + Vector3(0.0, 1.0, 0.0))
			await _wait_physics_frames(1)
			if _player_camera_hits(_player, enemy):
				return true
	return false


# --- Helpers for the vehicle checks ------------------------------------------

func _flat_forward(vehicle: VehicleController) -> Vector3:
	var forward := -vehicle.global_transform.basis.z
	forward.y = 0.0
	if forward.length_squared() < 0.0001:
		return Vector3.FORWARD
	return forward.normalized()


func _flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _release_driving_inputs() -> void:
	for action: String in ["move_forward", "move_back", "move_left", "move_right", "handbrake", "sprint", "jump"]:
		Input.action_release(action)


## Teleports the player to [param pos] and lets them settle on the floor.
func _place_player(pos: Vector3) -> void:
	_player.global_position = pos
	_player.velocity = Vector3.ZERO
	await _wait_physics_frames(20)


## Teleports a vehicle, zeroes its motion, snaps its chase camera and waits
## [param settle_frames] physics ticks so suspension and wheels can settle.
func _place_vehicle(vehicle: VehicleController, pos: Vector3, yaw: float, roll: float = 0.0, settle_frames: int = 24) -> void:
	_release_driving_inputs()
	vehicle.global_transform = Transform3D(Basis(Vector3.UP, yaw) * Basis(Vector3(0.0, 0.0, 1.0), roll), pos)
	vehicle.linear_velocity = Vector3.ZERO
	vehicle.angular_velocity = Vector3.ZERO
	vehicle.sleeping = false
	if vehicle.has_driver() and vehicle.get_chase_camera() != null:
		vehicle.get_chase_camera().snap()
	for i: int in settle_frames:
		await get_tree().physics_frame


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
