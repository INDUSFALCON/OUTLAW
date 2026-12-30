class_name Hud
extends CanvasLayer
## In-gameplay HUD (top-left location panel, bottom-left controls, bottom-centre
## enter prompt and top-right vehicle panel).
##
## The HUD is a read-only view: it polls the player group at 10 Hz and never
## changes gameplay state. While on foot it shows movement controls and, when
## an enterable vehicle is in range, an "[E] Enter ..." prompt. While driving it
## swaps the control list and shows speed, gear, engine/body health bars and
## the vehicle status.

const REFRESH_INTERVAL := 0.1

const ACCENT_COLOR := Color(0.94902, 0.639216, 0.227451, 1.0)
const TEXT_COLOR := Color(0.86, 0.89, 0.93, 1.0)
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

var _refresh_timer: float = 0.0
var _mode: String = ""
var _displayed_speed_kmh: float = 0.0
var _displayed_gear: String = "N"
var _displayed_status: String = ""
var _displayed_vehicle_name: String = ""
var _prompt_vehicle_name: String = ""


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
	var player := get_tree().get_first_node_in_group("player") as PlayerController
	if player == null:
		_apply_on_foot(null, null)
		return
	var vehicle := player.get_vehicle()
	if vehicle != null:
		_apply_driving(vehicle)
	else:
		_apply_on_foot(player, player.get_nearby_vehicle())


# --- Read-only accessors for tests and telemetry ---------------------------------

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


func _apply_driving(vehicle: VehicleController) -> void:
	_mode = "driving"
	_enter_prompt.visible = false
	_prompt_vehicle_name = ""
	_vehicle_panel.visible = true

	_controls_title.text = "CONTROLS  —  DRIVING"
	_move_label.visible = false
	_sprint_label.visible = false
	_jump_label.visible = false
	_throttle_label.visible = true
	_handbrake_label.visible = true
	_reset_label.visible = true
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
