extends Node
## Application-wide game state.
##
## Owns the high-level application state, the current platform facts, and
## pointer-capture policy. Gameplay, UI and (later) networking read from here
## instead of keeping their own copies of "what screen are we on".

enum State {
	BOOT,
	MAIN_MENU,
	LOADING,
	PLAYING,
	PAUSED,
}

signal state_changed(previous: State, current: State)

var state: State = State.BOOT
var is_web: bool = false


func _ready() -> void:
	# Autoloads load before the main scene; the platform feature tag is stable
	# by this point and does not change for the lifetime of the process.
	is_web = OS.has_feature("web")


## Moves the application to [param new_state]. Re-entrant calls are ignored so
## listeners only ever observe real transitions.
func set_state(new_state: State) -> void:
	if new_state == state:
		return
	var previous: State = state
	state = new_state
	state_changed.emit(previous, state)


## True while a gameplay session is active (running or paused).
func is_in_gameplay() -> bool:
	return state == State.PLAYING or state == State.PAUSED


## Requests pointer lock. On the web this must be called from, or shortly
## after, a user gesture (button click) or the browser will reject it.
func capture_mouse() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


## Releases pointer lock so menus and other UI can be used.
func release_mouse() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
