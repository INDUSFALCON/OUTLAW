class_name MainMenu
extends CanvasLayer
## Title screen. Emits intent signals; the application root decides what happens.

signal play_pressed
signal quit_pressed

@onready var _play_button: Button = $Root/Buttons/PlayButton
@onready var _quit_button: Button = $Root/Buttons/QuitButton
@onready var _version_label: Label = $Root/VersionLabel


func _ready() -> void:
	_play_button.pressed.connect(_on_play_button_pressed)
	_quit_button.pressed.connect(_on_quit_button_pressed)
	# Browsers cannot close the tab on request; hide the option there.
	_quit_button.visible = not GameManager.is_web
	var version: String = str(ProjectSettings.get_setting("application/config/version", "0.0.0"))
	_version_label.text = "BUILD %s   ·   GODOT %s   ·   PLAYER + VEHICLE + COMBAT PROTOTYPE" % [
		version, Engine.get_version_info()["string"]
	]


func open() -> void:
	visible = true
	_play_button.grab_focus()


func close() -> void:
	visible = false


func _on_play_button_pressed() -> void:
	play_pressed.emit()


func _on_quit_button_pressed() -> void:
	quit_pressed.emit()
