class_name PlayerStateMachine
extends RefCounted
## Explicit, testable player state machine (GDD/TDD section 4.2).
##
## The machine is a pure evaluator: the owning controller feeds it a snapshot
## of the physics result and combat flags, and it decides which state the player
## is in. It has no scene-tree dependencies, so it is unit tested headlessly.
##
## Implemented states: locomotion (IDLE, MOVING, SPRINTING, JUMPING, FALLING),
## vehicle (DRIVING) and combat (AIMING, ATTACKING, RELOADING, DEAD).
## Remaining GDD states (entering vehicle, crouching, swimming, injured) will be
## added alongside those systems so every state carries real behaviour.

enum State {
	IDLE,
	MOVING,
	SPRINTING,
	JUMPING,
	FALLING,
	DRIVING,
	AIMING,
	ATTACKING,
	RELOADING,
	DEAD,
}

signal state_changed(previous: State, current: State)

var current_state: State = State.IDLE
var previous_state: State = State.IDLE


## Evaluates and stores the next state, returning it.
##
## Priority (highest first): DEAD, DRIVING, RELOADING, ATTACKING, AIMING, then
## the original floor/air locomotion rules. [param is_on_floor] should come
## from [method CharacterBody3D.is_on_floor] and [param velocity] is the body's
## post-move velocity. Combat flags default to false so existing callers only
## need to pass the locomotion arguments.
func update(
	is_on_floor: bool,
	velocity: Vector3,
	has_move_input: bool,
	wants_sprint: bool,
	in_vehicle: bool = false,
	is_dead: bool = false,
	is_reloading: bool = false,
	is_attacking: bool = false,
	is_aiming: bool = false
) -> State:
	var next: State
	if is_dead:
		next = State.DEAD
	elif in_vehicle:
		next = State.DRIVING
	elif is_reloading:
		next = State.RELOADING
	elif is_attacking:
		next = State.ATTACKING
	elif is_aiming:
		next = State.AIMING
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
