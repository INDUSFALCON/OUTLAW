class_name PlayerStateMachine
extends RefCounted
## Explicit, testable locomotion state machine for the player character.
##
## The machine is a pure evaluator: the owning controller feeds it a snapshot
## of the physics result and it decides which state the player is in. It has
## no scene-tree dependencies, so it is unit tested headlessly.
##
## Locomotion states and the vehicle state are implemented so far. Remaining
## GDD states (entering vehicle, aiming, attacking, reloading, crouching,
## swimming, injured, dead) will be added alongside those systems so that
## every state carries real animation, input and network behaviour.

enum State {
	IDLE,
	MOVING,
	SPRINTING,
	JUMPING,
	FALLING,
	DRIVING,
}

signal state_changed(previous: State, current: State)

var current_state: State = State.IDLE
var previous_state: State = State.IDLE


## Evaluates and stores the next locomotion state, returning it.
## [param is_on_floor] should come from [method CharacterBody3D.is_on_floor]
## and [param velocity] is the body's post-move velocity. While
## [param in_vehicle] is true the player is a passenger and always reports
## [constant State.DRIVING], regardless of floor or movement inputs.
func update(is_on_floor: bool, velocity: Vector3, has_move_input: bool, wants_sprint: bool, in_vehicle: bool = false) -> State:
	var next: State
	if in_vehicle:
		next = State.DRIVING
	elif not is_on_floor:
		next = State.JUMPING if velocity.y > 0.0 else State.FALLING
	elif not has_move_input:
		next = State.IDLE
	elif wants_sprint:
		next = State.SPRINTING
	else:
		next = State.MOVING
	_set_state(next)
	return current_state


func _set_state(next: State) -> void:
	if next == current_state:
		return
	previous_state = current_state
	current_state = next
	state_changed.emit(previous_state, current_state)


static func state_to_name(value: State) -> String:
	return State.keys()[value]
