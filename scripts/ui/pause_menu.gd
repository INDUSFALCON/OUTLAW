class_name PauseMenu
extends CanvasLayer
## Pause overlay. Emits intent signals; the application root owns pause state.

signal resume_pressed
signal quit_to_menu_pressed

@onready var _resume_button: Button = $Center/Panel/VBox/ResumeButton
@onready var _quit_to_menu_button: Button = $Center/Panel/VBox/QuitToMenuButton


func _ready() -> void:
	_resume_button.pressed.connect(_on_resume_pressed)
	_quit_to_menu_button.pressed.connect(_on_quit_to_menu_pressed)
	close()


func open() -> void:
	visible = true
	_resume_button.grab_focus()


func close() -> void:
	visible = false


func _on_resume_pressed() -> void:
	resume_pressed.emit()


func _on_quit_to_menu_pressed() -> void:
	quit_to_menu_pressed.emit()
