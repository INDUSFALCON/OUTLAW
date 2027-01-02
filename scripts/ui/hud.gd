class_name Hud
extends CanvasLayer
## In-gameplay HUD: location panel (top-left), controls (bottom-left), enter
## prompt (bottom-centre), vehicle panel (top-right, driving) and weapon/health
## panels plus the aiming crosshair (on foot).
##
## The HUD is a read-only view: it polls the player group at 10 Hz and never
## changes gameplay state. While on foot it shows movement and combat controls,
## health, the current weapon's ammo/status, the combat-encounter status and,
## when an enterable vehicle is in range, an "[E] Enter ..." prompt. While
## driving it swaps the control list, hides the combat widgets and shows speed,
## gear, engine/body health bars and the vehicle status.
##
## Milestone 06 (Heat): the location panel also shows the wanted level
## ("WANTED [##---] 2/5"), a "[F] Rob Quick Cash" prompt appears near the
## kiosk and a BUSTED banner flashes at the top-centre while
## [WantedDirector.is_busted_banner_visible] is true.

const REFRESH_INTERVAL := 0.1

const ACCENT_COLOR := Color(0.94902, 0.639216, 0.227451, 1.0)
const TEXT_COLOR := Color(0.86, 0.89, 0.93, 1.0)
const BRIGHT_COLOR := Color(0.95, 0.97, 1.0, 1.0)
const MUTED_COLOR := Color(0.6, 0.66, 0.74, 1.0)
const OK_COLOR := Color(0.58, 0.86, 0.62, 1.0)
const WARN_COLOR := Color(1.0, 0.72, 0.32, 1.0)
const DANGER_COLOR := Color(1.0, 0.42, 0.36, 1.0)

@onready var _controls_title: Label = $Root/ControlsPanel/ControlsBox/ControlsTitle
@onready var _move_label: Label = $Root/ControlsPanel/ControlsBox/MoveLabel
@onready var _sprint_label: Label = $Root/ControlsPanel/ControlsBox/SprintLabel
@onready var _jump_label: Label = $Root/ControlsPanel/ControlsBox/JumpLabel
@onready var _throttle_label: Label = $Root/ControlsPanel/ControlsBox/ThrottleLabel
@onready var _handbrake_label: Label = $Root/ControlsPanel/ControlsBox/HandbrakeLabel
@onready var _reset_label: Label = $Root/ControlsPanel/ControlsBox/ResetLabel
@onready var _combat_aim_label: Label = $Root/ControlsPanel/ControlsBox/CombatAimLabel
@onready var _combat_reload_label: Label = $Root/ControlsPanel/ControlsBox/CombatReloadLabel
@onready var _look_label: Label = $Root/ControlsPanel/ControlsBox/LookLabel
@onready var _interact_label: Label = $Root/ControlsPanel/ControlsBox/InteractLabel
@onready var _debug_label: Label = $Root/ControlsPanel/ControlsBox/DebugLabel
@onready var _pause_label: Label = $Root/ControlsPanel/ControlsBox/PauseLabel
@onready var _enter_prompt: PanelContainer = $Root/EnterPrompt
@onready var _enter_label: Label = $Root/EnterPrompt/EnterLabel
@onready var _vehicle_panel: PanelContainer = $Root/VehiclePanel
@onready var _vehicle_name: Label = $Root/VehiclePanel/VehicleBox/VehicleName
@onready var _speed_label: Label = $Root/VehiclePanel/VehicleBox/SpeedRow/SpeedLabel
@onready var _gear_label: Label = $Root/VehiclePanel/VehicleBox/SpeedRow/SpeedSide/GearLabel
@onready var _engine_bar: ProgressBar = $Root/VehiclePanel/VehicleBox/EngineRow/EngineBar
@onready var _engine_value: Label = $Root/VehiclePanel/VehicleBox/EngineRow/EngineValue
@onready var _body_bar: ProgressBar = $Root/VehiclePanel/VehicleBox/BodyRow/BodyBar
@onready var _body_value: Label = $Root/VehiclePanel/VehicleBox/BodyRow/BodyValue
@onready var _status_label: Label = $Root/VehiclePanel/VehicleBox/StatusRow/StatusLabel
@onready var _crosshair: Crosshair = $Root/Crosshair
@onready var _weapon_panel: PanelContainer = $Root/WeaponPanel
@onready var _weapon_name: Label = $Root/WeaponPanel/WeaponBox/WeaponHeader/WeaponName
@onready var _weapon_category: Label = $Root/WeaponPanel/WeaponBox/WeaponHeader/WeaponCategory
@onready var _magazine_label: Label = $Root/WeaponPanel/WeaponBox/AmmoRow/MagazineLabel
@onready var _reserve_label: Label = $Root/WeaponPanel/WeaponBox/AmmoRow/ReserveLabel
@onready var _weapon_status_label: Label = $Root/WeaponPanel/WeaponBox/WeaponStatusLabel
@onready var _encounter_label: Label = $Root/WeaponPanel/WeaponBox/EncounterLabel
@onready var _health_panel: PanelContainer = $Root/HealthPanel
@onready var _health_bar: ProgressBar = $Root/HealthPanel/HealthBox/HealthRow/HealthBar
@onready var _health_value: Label = $Root/HealthPanel/HealthBox/HealthRow/HealthValue
@onready var _health_state_label: Label = $Root/HealthPanel/HealthBox/HealthStateLabel
@onready var _coop_label: Label = $Root/InfoPanel/InfoBox/CoopLabel
@onready var _wanted_label: Label = $Root/InfoPanel/InfoBox/WantedLabel
@onready var _rob_prompt: PanelContainer = $Root/RobPrompt
@onready var _rob_label: Label = $Root/RobPrompt/RobLabel
@onready var _busted_banner: PanelContainer = $Root/BustedBanner

var _refresh_timer: float = 0.0
var _coop_text: String = ""
var _mode: String = ""
var _displayed_speed_kmh: float = 0.0
var _displayed_gear: String = "N"
var _displayed_status: String = ""
var _displayed_vehicle_name: String = ""
var _prompt_vehicle_name: String = ""
var _displayed_weapon_name: String = ""
var _displayed_weapon_category: String = ""
var _displayed_magazine: int = 0
var _displayed_reserve: int = 0
var _weapon_status_text: String = ""
var _encounter_text: String = ""
var _displayed_health: float = 0.0
var _health_text: String = ""
var _crosshair_visible: bool = false
var _aiming_displayed: bool = false
var _hit_marker_alpha: float = 0.0
var _wanted_text: String = ""
var _wanted_visible: bool = false
var _wanted_stars: int = 0
var _rob_prompt_text: String = ""
var _rob_prompt_visible: bool = false
var _busted_banner_visible: bool = false


func _ready() -> void:
	_refresh_timer = REFRESH_INTERVAL
	refresh()


func _process(delta: float) -> void:
	if not visible:
		return
	_refresh_timer += delta
	if _refresh_timer >= REFRESH_INTERVAL:
		_refresh_timer = 0.0
		refresh()


## Re-reads the player and vehicle state and updates every HUD element.
func refresh() -> void:
	if _enter_prompt == null:
		return
	_update_coop_label()
	# Co-op: always show the local player; solo keeps the original group lookup.
	var player: PlayerController = null
	if NetworkSession.is_online():
		player = NetworkSession.get_local_player()
	else:
		player = get_tree().get_first_node_in_group("player") as PlayerController
	if player == null:
		_apply_on_foot(null, null)
		_apply_wanted(null)
		return
	var vehicle := player.get_vehicle()
	if vehicle != null:
		_apply_driving(vehicle)
	else:
		_apply_on_foot(player, player.get_nearby_vehicle())
	_apply_wanted(player)


## Shows "CO-OP · MODE · n/3 · NAME / NAME" while a session is active and
## hides the line in solo play.
func _update_coop_label() -> void:
	if not NetworkSession.is_online():
		_coop_text = ""
		_coop_label.visible = false
		_coop_label.text = ""
		return
	var names := NetworkSession.get_roster_names()
	_coop_text = "CO-OP  ·  %s  ·  %d/%d  ·  %s" % [
		NetworkSession.get_mode_name(), names.size(), NetRules.MAX_PLAYERS, " / ".join(names)
	]
	_coop_label.text = _coop_text
	_coop_label.visible = true


# --- Read-only accessors for tests and telemetry ---------------------------------

func get_coop_text() -> String:
	return _coop_text


func is_coop_label_visible() -> bool:
	return _coop_label.visible


func get_mode() -> String:
	return _mode


func get_displayed_speed_kmh() -> float:
	return _displayed_speed_kmh


func get_displayed_gear() -> String:
	return _displayed_gear


func get_displayed_status() -> String:
	return _displayed_status


func get_displayed_vehicle_name() -> String:
	return _displayed_vehicle_name


func is_enter_prompt_visible() -> bool:
	return _enter_prompt.visible


func get_prompt_text() -> String:
	return _enter_label.text


func is_vehicle_panel_visible() -> bool:
	return _vehicle_panel.visible


func get_speed_text() -> String:
	return _speed_label.text


func is_weapon_panel_visible() -> bool:
	return _weapon_panel.visible


func is_health_panel_visible() -> bool:
	return _health_panel.visible


func is_combat_controls_visible() -> bool:
	return _combat_aim_label.visible


func get_displayed_weapon_name() -> String:
	return _displayed_weapon_name


func get_displayed_weapon_category() -> String:
	return _displayed_weapon_category


func get_displayed_magazine() -> int:
	return _displayed_magazine


func get_displayed_reserve() -> int:
	return _displayed_reserve


func get_weapon_status_text() -> String:
	return _weapon_status_text


func get_encounter_text() -> String:
	return _encounter_text


func get_displayed_health() -> float:
	return _displayed_health


func get_health_text() -> String:
	return _health_text


func is_crosshair_visible() -> bool:
	return _crosshair_visible


func get_hit_marker_alpha() -> float:
	return _hit_marker_alpha


func is_aiming_displayed() -> bool:
	return _aiming_displayed


func get_wanted_text() -> String:
	return _wanted_text


func is_wanted_label_visible() -> bool:
	return _wanted_visible


func get_wanted_stars() -> int:
	return _wanted_stars


func is_rob_prompt_visible() -> bool:
	return _rob_prompt_visible


func get_rob_prompt_text() -> String:
	return _rob_prompt_text


func is_busted_banner_visible() -> bool:
	return _busted_banner_visible


# --- Presentation ---------------------------------------------------------------

func _apply_on_foot(player: PlayerController, nearby: VehicleController) -> void:
	_mode = "on_foot"
	_vehicle_panel.visible = false
	_displayed_speed_kmh = 0.0
	_displayed_gear = "N"
	_displayed_status = ""
	_displayed_vehicle_name = ""

	_controls_title.text = "CONTROLS  —  ON FOOT"
	_move_label.visible = true
	_sprint_label.visible = true
	_jump_label.visible = true
	_throttle_label.visible = false
	_handbrake_label.visible = false
	_reset_label.visible = false
	_combat_aim_label.visible = true
	_combat_reload_label.visible = true
	_look_label.text = "Mouse / right stick  —  Camera"
	_interact_label.visible = true
	_interact_label.text = "E  —  Enter vehicle" if nearby != null else "E  —  Interact / enter vehicle"

	if player != null and nearby != null and nearby.data != null:
		_prompt_vehicle_name = nearby.get_display_name()
		_enter_label.text = "[E]  Enter %s" % _prompt_vehicle_name
		_enter_prompt.visible = true
	else:
		_prompt_vehicle_name = ""
		_enter_prompt.visible = false

	_apply_combat(player)


func _apply_driving(vehicle: VehicleController) -> void:
	_mode = "driving"
	_enter_prompt.visible = false
	_prompt_vehicle_name = ""
	_vehicle_panel.visible = true
	_clear_combat_widgets()

	_controls_title.text = "CONTROLS  —  DRIVING"
	_move_label.visible = false
	_sprint_label.visible = false
	_jump_label.visible = false
	_throttle_label.visible = true
	_handbrake_label.visible = true
	_reset_label.visible = true
	_combat_aim_label.visible = false
	_combat_reload_label.visible = false
	_look_label.text = "Mouse / right stick  —  Look / recentre"
	_interact_label.visible = true
	_interact_label.text = "E  —  Exit vehicle"

	_displayed_vehicle_name = vehicle.get_display_name()
	_vehicle_name.text = _displayed_vehicle_name.to_upper()
	_displayed_speed_kmh = vehicle.get_speed_kmh()
	_displayed_gear = vehicle.get_gear()
	_speed_label.text = "%d" % int(roundf(_displayed_speed_kmh))
	_gear_label.text = "GEAR  %s" % _displayed_gear

	var damage := vehicle.get_damage()
	var engine_ratio := damage.get_engine_ratio() if damage != null else 0.0
	var body_ratio := damage.get_body_ratio() if damage != null else 0.0
	_engine_bar.value = engine_ratio * 100.0
	_body_bar.value = body_ratio * 100.0
	_engine_value.text = "%d%%" % int(roundf(engine_ratio * 100.0))
	_body_value.text = "%d%%" % int(roundf(body_ratio * 100.0))

	_displayed_status = vehicle.get_status_text()
	_status_label.text = _displayed_status
	match _displayed_status:
		"WRECKED":
			_status_label.add_theme_color_override("font_color", DANGER_COLOR)
		"ENGINE DEAD":
			_status_label.add_theme_color_override("font_color", WARN_COLOR)
		_:
			_status_label.add_theme_color_override("font_color", OK_COLOR)


## Milestone 06: mirrors the [WantedDirector] state into the wanted label, the
## kiosk rob prompt and the BUSTED banner. Missing director (other worlds) hides
## every Heat widget.
func _apply_wanted(player: PlayerController) -> void:
	var director := get_tree().get_first_node_in_group("wanted_director") as WantedDirector
	if director == null:
		_wanted_visible = false
		_wanted_text = ""
		_wanted_stars = 0
		_wanted_label.visible = false
		_wanted_label.text = ""
		_rob_prompt_visible = false
		_rob_prompt_text = ""
		_rob_label.text = ""
		_rob_prompt.visible = false
		_busted_banner_visible = false
		_busted_banner.visible = false
		return
	_wanted_visible = director.is_wanted()
	_wanted_stars = director.get_stars() if _wanted_visible else 0
	_wanted_text = director.get_wanted_text() if _wanted_visible else ""
	_wanted_label.visible = _wanted_visible
	_wanted_label.text = _wanted_text
	if _wanted_visible:
		_wanted_label.add_theme_color_override("font_color", DANGER_COLOR if _wanted_stars >= 3 else WARN_COLOR)
	_rob_prompt_visible = (
		player != null and _mode == "on_foot" and not player.is_dead()
		and not player.is_driving() and director.is_player_near_kiosk(player)
	)
	_rob_prompt_text = director.get_rob_prompt_text() if _rob_prompt_visible else ""
	_rob_label.text = _rob_prompt_text
	_rob_prompt.visible = _rob_prompt_visible
	_busted_banner_visible = director.is_busted_banner_visible()
	_busted_banner.visible = _busted_banner_visible


func _clear_combat_widgets() -> void:
	_weapon_panel.visible = false
	_health_panel.visible = false
	_crosshair.visible = false
	_crosshair_visible = false
	_aiming_displayed = false
	_hit_marker_alpha = 0.0
	_displayed_weapon_name = ""
	_displayed_weapon_category = ""
	_displayed_magazine = 0
	_displayed_reserve = 0
	_weapon_status_text = ""
	_encounter_text = ""
	_displayed_health = 0.0
	_health_text = ""


func _apply_combat(player: PlayerController) -> void:
	if player == null:
		_clear_combat_widgets()
		return
	_weapon_panel.visible = true
	_health_panel.visible = true
	var dead := player.is_dead()
	_crosshair.visible = not dead
	_crosshair_visible = not dead

	# --- Weapon ---
	var combat := player.get_combat()
	if combat != null:
		var data := combat.get_weapon_data()
		_displayed_weapon_name = data.display_name if data != null else ""
		_displayed_weapon_category = data.category if data != null else ""
		_weapon_name.text = _displayed_weapon_name.to_upper()
		_weapon_category.text = _displayed_weapon_category.to_upper()
		_displayed_magazine = combat.get_magazine()
		_displayed_reserve = combat.get_reserve()
		_magazine_label.text = "%d" % _displayed_magazine
		_reserve_label.text = "/ %d" % _displayed_reserve
		_magazine_label.add_theme_color_override("font_color", DANGER_COLOR if _displayed_magazine == 0 else BRIGHT_COLOR)

		var mag_size := data.magazine_size if data != null else 1
		if dead:
			_weapon_status_text = "DOWN"
			_weapon_status_label.add_theme_color_override("font_color", DANGER_COLOR)
		elif combat.is_reloading():
			_weapon_status_text = "RELOADING  %.1fS" % combat.get_reload_remaining()
			_weapon_status_label.add_theme_color_override("font_color", WARN_COLOR)
		elif _displayed_magazine == 0 and _displayed_reserve == 0:
			_weapon_status_text = "EMPTY"
			_weapon_status_label.add_theme_color_override("font_color", DANGER_COLOR)
		elif _displayed_magazine == 0:
			_weapon_status_text = "EMPTY — R TO RELOAD"
			_weapon_status_label.add_theme_color_override("font_color", DANGER_COLOR)
		elif _displayed_magazine * 4 <= mag_size:
			_weapon_status_text = "LOW AMMO"
			_weapon_status_label.add_theme_color_override("font_color", WARN_COLOR)
		else:
			_weapon_status_text = "READY"
			_weapon_status_label.add_theme_color_override("font_color", OK_COLOR)
		_weapon_status_label.text = _weapon_status_text

		var aiming := combat.is_aiming() and not dead
		var hit := combat.get_hit_marker_alpha() if not dead else 0.0
		var reloading := combat.is_reloading() and not dead
		_crosshair.set_state(aiming, combat.get_spread_degrees(), hit, reloading, combat.get_reload_progress())
		_aiming_displayed = aiming
		_hit_marker_alpha = hit
	else:
		_displayed_weapon_name = ""
		_displayed_weapon_category = ""
		_displayed_magazine = 0
		_displayed_reserve = 0
		_weapon_status_text = ""
		_weapon_name.text = ""
		_weapon_category.text = ""
		_magazine_label.text = "0"
		_reserve_label.text = "/ 0"
		_weapon_status_label.text = ""
		_aiming_displayed = false
		_hit_marker_alpha = 0.0
		_crosshair.set_state(false, 0.0, 0.0, false, 0.0)

	# --- Combat encounter (shared status, if the level has one) ---
	var encounter := get_tree().get_first_node_in_group("combat_encounter") as CombatEncounter
	if encounter == null:
		_encounter_text = ""
		_encounter_label.text = ""
	else:
		var status := encounter.get_status_text()
		if status == "ACTIVE":
			_encounter_text = "WEST YARD  ·  ACTIVE  ·  %d/%d HOSTILES" % [
				encounter.get_alive_count(), encounter.get_total_count()
			]
			_encounter_label.add_theme_color_override("font_color", WARN_COLOR)
		elif status == "CLEARED":
			_encounter_text = "WEST YARD  ·  CLEARED"
			_encounter_label.add_theme_color_override("font_color", OK_COLOR)
		else:
			_encounter_text = "WEST YARD  ·  DORMANT"
			_encounter_label.add_theme_color_override("font_color", MUTED_COLOR)
		_encounter_label.text = _encounter_text

	# --- Health ---
	var health := player.get_health()
	var max_health := player.get_max_health()
	var ratio := player.get_health_ratio()
	_displayed_health = health
	_health_bar.value = ratio * 100.0
	var health_now := int(ceilf(maxf(health, 0.0)))
	_health_text = "%d / %d" % [health_now, int(roundf(max_health))]
	_health_value.text = _health_text
	if dead:
		_health_state_label.text = "DOWN — RESPAWN %.1fS" % player.get_respawn_time_left()
		_health_state_label.add_theme_color_override("font_color", DANGER_COLOR)
	elif ratio <= 0.35:
		_health_state_label.text = "INJURED"
		_health_state_label.add_theme_color_override("font_color", DANGER_COLOR)
	elif ratio < 0.999:
		_health_state_label.text = "HURT"
		_health_state_label.add_theme_color_override("font_color", WARN_COLOR)
	else:
		_health_state_label.text = "STABLE"
		_health_state_label.add_theme_color_override("font_color", OK_COLOR)
