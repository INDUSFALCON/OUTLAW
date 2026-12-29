class_name LoadingScreen
extends CanvasLayer
## Full-screen loading presentation driven by the application root.

const ERROR_COLOR := Color(1.0, 0.48, 0.42)

@onready var _progress_bar: ProgressBar = $Center/VBox/ProgressBar
@onready var _status_label: Label = $Center/VBox/StatusLabel


func _ready() -> void:
	visible = false


func open(display_name: String) -> void:
	visible = true
	_progress_bar.value = 0.0
	_status_label.remove_theme_color_override("font_color")
	_status_label.text = "Preparing %s..." % display_name


func set_progress(ratio: float, status: String = "") -> void:
	_progress_bar.value = clampf(ratio, 0.0, 1.0)
	if not status.is_empty():
		_status_label.text = status


func show_error(message: String) -> void:
	_status_label.text = message
	_status_label.add_theme_color_override("font_color", ERROR_COLOR)
