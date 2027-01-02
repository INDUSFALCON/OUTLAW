class_name DebugOverlay
extends CanvasLayer
## Lightweight performance/telemetry readout (F3).
##
## Samples the engine's built-in performance monitors a few times per second
## instead of every frame, so it stays out of the way while profiling. Works
## while paused and on the web build (values unsupported by a platform read 0).

const REFRESH_INTERVAL := 0.25

@onready var _label: Label = $Panel/DebugLabel

var _time_since_refresh: float = 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_enabled(false)


func toggle() -> void:
	set_enabled(not visible)


func set_enabled(enabled: bool) -> void:
	visible = enabled
	set_process(enabled)
	if enabled:
		_refresh()


func _process(delta: float) -> void:
	_time_since_refresh += delta
	if _time_since_refresh >= REFRESH_INTERVAL:
		_time_since_refresh = 0.0
		_refresh()


func _refresh() -> void:
	var lines := PackedStringArray([
		"PERFORMANCE  [F3]",
		"FPS            %d" % Engine.get_frames_per_second(),
		"Frame          %.2f ms" % (_monitor_msec(Performance.TIME_PROCESS)),
		"Physics        %.2f ms  (%.0f Hz)" % [
			_monitor_msec(Performance.TIME_PHYSICS_PROCESS),
			float(Engine.physics_ticks_per_second),
		],
		"Draw calls     %d" % int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
		"Primitives     %d" % int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)),
		"Objects        %d" % int(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)),
		"Nodes          %d" % int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		"Static mem     %.1f MB" % (Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0),
		"Video mem      %.1f MB" % (Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0),
		"Renderer       %s / %s" % [
			RenderingServer.get_current_rendering_method(),
			RenderingServer.get_current_rendering_driver_name(),
		],
	])

	var player: PlayerController = null
	if NetworkSession.is_online():
		player = NetworkSession.get_local_player()
	else:
		player = get_tree().get_first_node_in_group("player") as PlayerController
	if player != null:
		var position := player.global_position
		lines.append("")
		lines.append("PLAYER")
		lines.append("State          %s" % player.get_state_name())
		lines.append("Speed          %.2f m/s" % player.get_horizontal_speed())
		lines.append("Position       %.1f, %.1f, %.1f" % [position.x, position.y, position.z])
		lines.append("On floor       %s" % ("yes" if player.is_on_floor() else "no"))
		lines.append("Health         %.0f / %.0f" % [player.get_health(), player.get_max_health()])
		var combat := player.get_combat()
		if combat != null:
			var data := combat.get_weapon_data()
			lines.append("")
			lines.append("COMBAT")
			lines.append("Weapon         %s  (%s)" % [
				data.display_name if data != null else "none",
				data.category if data != null else "-",
			])
			lines.append("Ammo           %d / %d" % [combat.get_magazine(), combat.get_reserve()])
			lines.append("Aiming         %s   Reloading %s" % [
				"yes" if combat.is_aiming() else "no",
				"yes" if combat.is_reloading() else "no",
			])
			lines.append("Shots          %d fired, %d hit" % [combat.get_shots_fired(), combat.get_shots_hit()])

		var encounter := get_tree().get_first_node_in_group("combat_encounter") as CombatEncounter
		if encounter != null:
			lines.append("Yard           %s  (%d/%d alive)" % [
				encounter.get_status_text(), encounter.get_alive_count(), encounter.get_total_count(),
			])
		var fx := get_tree().get_first_node_in_group("combat_fx") as CombatFx
		if fx != null:
			lines.append("Tracers        %d active" % fx.get_active_tracer_count())

		var heat := get_tree().get_first_node_in_group("wanted_director") as WantedDirector
		if heat != null:
			lines.append("")
			lines.append("WANTED")
			lines.append("Stars          %d / %d" % [heat.get_stars(), WantedState.MAX_STARS])
			lines.append("Heat           %.0f / %.0f" % [heat.get_heat(), WantedState.MAX_HEAT])
			lines.append("Officers       %d alive  /  %d target" % [
				heat.get_alive_officer_count(), heat.get_officer_target(),
			])
			lines.append("Kiosk          %.1f, %.1f" % [heat.get_kiosk_position().x, heat.get_kiosk_position().z])

		var vehicle := player.get_vehicle()
		if vehicle != null:
			lines.append("")
			lines.append("VEHICLE  %s" % vehicle.get_display_name())
			lines.append("Speed          %.1f km/h  (%s)" % [vehicle.get_speed_kmh(), vehicle.get_gear()])
			lines.append("Engine         %.0f%%   Body %.0f%%" % [
				vehicle.get_engine_health(), vehicle.get_body_health(),
			])
			lines.append("Status         %s" % vehicle.get_status_text())
			lines.append("Wheels         %d/%d in contact" % [
				vehicle.get_wheels_in_contact(), vehicle.get_wheel_count(),
			])
			lines.append("Steer          %.2f rad   Handbrake %s" % [
				vehicle.get_wheel_steer_angle(), "yes" if vehicle.is_handbrake_active() else "no",
			])

	if NetworkSession.is_online():
		lines.append("")
		lines.append("NETWORK")
		lines.append("Mode           %s   Slot %d" % [NetworkSession.get_mode_name(), NetworkSession.get_local_slot()])
		lines.append("Peers          %d / %d" % [NetworkSession.roster.size(), NetRules.MAX_PLAYERS])
		lines.append("Roster         %s" % " / ".join(NetworkSession.get_roster_names()))

	_label.text = "\n".join(lines)


func _monitor_msec(monitor: Performance.Monitor) -> float:
	return Performance.get_monitor(monitor) * 1000.0
