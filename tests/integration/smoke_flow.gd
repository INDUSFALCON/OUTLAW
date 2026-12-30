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
