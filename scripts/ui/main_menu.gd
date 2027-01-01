class_name MainMenu
extends CanvasLayer
## Title screen. Emits intent signals; the application root decides what happens.
##
## Besides the solo PLAY button, the CoopPanel hosts the three-player LAN
## session controls: callsign, host address, port and HOST/JOIN buttons. The
## panel validates the fields with [NetRules] and shows session status; the
## actual session handling lives in [NetworkSession] and the application root.

signal play_pressed
signal quit_pressed
signal host_pressed(address: String, port: int, player_name: String)
signal join_pressed(address: String, port: int, player_name: String)

const STATUS_COLOR := Color(0.6, 0.66, 0.74, 1.0)
const STATUS_OK_COLOR := Color(0.58, 0.86, 0.62, 1.0)
const ERROR_COLOR := Color(1.0, 0.48, 0.4, 1.0)
const DEFAULT_STATUS := "Solo: press PLAY. Co-op: host or join a LAN session."

@onready var _play_button: Button = $Root/Buttons/PlayButton
@onready var _quit_button: Button = $Root/Buttons/QuitButton
@onready var _version_label: Label = $Root/VersionLabel
@onready var _name_edit: LineEdit = $Root/CoopPanel/VBox/Form/NameEdit
@onready var _address_edit: LineEdit = $Root/CoopPanel/VBox/Form/AddressEdit
@onready var _port_edit: LineEdit = $Root/CoopPanel/VBox/Form/PortEdit
@onready var _host_button: Button = $Root/CoopPanel/VBox/Buttons/HostButton
@onready var _join_button: Button = $Root/CoopPanel/VBox/Buttons/JoinButton
@onready var _status_label: Label = $Root/CoopPanel/VBox/CoopStatus


func _ready() -> void:
	_play_button.pressed.connect(_on_play_button_pressed)
	_quit_button.pressed.connect(_on_quit_button_pressed)
	_host_button.pressed.connect(_on_host_button_pressed)
	_join_button.pressed.connect(_on_join_button_pressed)
	# Browsers cannot close the tab on request; hide the option there.
	_quit_button.visible = not GameManager.is_web
	_name_edit.text = NetRules.DEFAULT_NAME
	_address_edit.text = NetRules.DEFAULT_ADDRESS
	_port_edit.text = str(NetRules.DEFAULT_PORT)
	var version: String = str(ProjectSettings.get_setting("application/config/version", "0.0.0"))
	_version_label.text = "BUILD %s   ·   GODOT %s   ·   CO-OP NETWORKING PROTOTYPE" % [
		version, Engine.get_version_info()["string"]
	]
	set_coop_status(DEFAULT_STATUS)


func open() -> void:
	visible = true
	set_coop_controls_enabled(true)
	set_coop_status(DEFAULT_STATUS)
	_play_button.grab_focus()


func close() -> void:
	visible = false


## Shows [param text] under the co-op controls (red when [param is_error]).
func set_coop_status(text: String, is_error: bool = false) -> void:
	_status_label.text = text
	var color := STATUS_COLOR
	if is_error:
		color = ERROR_COLOR
	elif not text.is_empty():
		color = STATUS_OK_COLOR
	_status_label.add_theme_color_override("font_color", color)


func get_coop_status_text() -> String:
	return _status_label.text


## Enables or disables the callsign/address/port fields and both buttons while
## a host or join attempt is in progress.
func set_coop_controls_enabled(enabled: bool) -> void:
	_name_edit.editable = enabled
	_address_edit.editable = enabled
	_port_edit.editable = enabled
	_host_button.disabled = not enabled
	_join_button.disabled = not enabled


func _on_play_button_pressed() -> void:
	play_pressed.emit()


func _on_quit_button_pressed() -> void:
	quit_pressed.emit()


func _on_host_button_pressed() -> void:
	_submit(true)


func _on_join_button_pressed() -> void:
	_submit(false)


func _submit(is_host: bool) -> void:
	var port := NetRules.parse_port(_port_edit.text)
	if port < 0:
		set_coop_status("INVALID PORT — use %d-%d." % [NetRules.PORT_MIN, NetRules.PORT_MAX], true)
		return
	var address := _address_edit.text.strip_edges()
	if not NetRules.is_valid_address(address):
		set_coop_status("INVALID ADDRESS — enter a host name or IP address.", true)
		return
	var player_name := NetRules.sanitize_player_name(_name_edit.text)
	if is_host:
		host_pressed.emit(address, port, player_name)
	else:
		join_pressed.emit(address, port, player_name)
