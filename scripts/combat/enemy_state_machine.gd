class_name EnemyStateMachine
extends RefCounted
## Pure, lightweight enemy behaviour state machine (GDD/TDD section 6.3).
##
## Behaviours map onto six states driven by perception snapshots from
## [EnemyController]:
##   PATROL  - walk the local patrol loop, unaware
##   ALERT   - detect / react to a sighting, sound or hit; requests assistance
##   ATTACK  - engage a visible target, fall back when badly hurt
##   RETREAT - take cover / disengage while low on health, then re-engage
##   SEARCH  - investigate the last known position, then look around
##   RETURN  - go back to the patrol home and resume patrol
##
## No scene-tree dependencies, so every transition is unit tested headlessly.

enum State {
	PATROL,
	ALERT,
	ATTACK,
	RETREAT,
	SEARCH,
	RETURN,
}

signal state_changed(previous: State, current: State)
## Emitted when entering ALERT (once per transition): the guard calls for help.
signal assistance_requested(position: Vector3)

const ALERT_DURATION := 0.6
const LOST_SIGHT_GRACE := 2.0
const RETREAT_DURATION := 2.5
const RETREAT_COOLDOWN := 9.0
const RETREAT_HEALTH_RATIO := 0.35
## Look-around time at the last known position after arriving.
const SEARCH_DURATION := 4.5
## Hard cap on a SEARCH state even if the last known position is unreachable.
const SEARCH_MAX_DURATION := 12.0

var current_state: State = State.PATROL
var previous_state: State = State.PATROL
var last_known_position: Vector3 = Vector3.ZERO
## Targets beyond this distance are not engaged even if visible.
var attack_range: float = 30.0

var _state_time: float = 0.0
var _lost_sight_time: float = 0.0
var _search_timer: float = 0.0
var _retreat_cooldown: float = 0.0


## Records a visible target position without changing state. The transition
## decision happens in [method update].
func notify_seen(position: Vector3) -> void:
	last_known_position = position


## Reacts to a noise (gunshot loudness handled by the owner) or an ally's
## request for assistance. Unaware or searching guards go to ALERT; guards
## already fighting keep their combat state.
func hear_stimulus(position: Vector3) -> void:
	last_known_position = position
	if current_state == State.PATROL or current_state == State.SEARCH or current_state == State.RETURN:
		_transition(State.ALERT)


## Reacts to being hit. Aware guards only update the source position; others
## turn toward the attacker in ALERT.
func take_damage(from_position: Vector3 = Vector3.ZERO) -> void:
	if from_position != Vector3.ZERO:
		last_known_position = from_position
	if current_state == State.PATROL or current_state == State.SEARCH or current_state == State.RETURN:
		_transition(State.ALERT)
	elif current_state == State.ALERT:
		_state_time = 0.0


## Advances timers and evaluates the next state from a perception snapshot.
## [param arrived] means the controller reached the active state's move target
## (patrol point, last known position or home).
func update(delta: float, sees_target: bool, distance_to_target: float, health_ratio: float, arrived: bool = false) -> State:
	_retreat_cooldown = maxf(_retreat_cooldown - delta, 0.0)
	_state_time += delta
	if sees_target:
		_lost_sight_time = 0.0
	var next: State = current_state

	match current_state:
		State.PATROL:
			if sees_target and distance_to_target <= attack_range:
				next = State.ALERT
		State.ALERT:
			if _state_time >= ALERT_DURATION:
				if sees_target and distance_to_target <= attack_range:
					next = State.ATTACK
				else:
					next = State.SEARCH
		State.ATTACK:
			if health_ratio <= RETREAT_HEALTH_RATIO and _retreat_cooldown <= 0.0:
				next = State.RETREAT
			elif not sees_target:
				_lost_sight_time += delta
				if _lost_sight_time >= LOST_SIGHT_GRACE:
					next = State.SEARCH
		State.RETREAT:
			if _state_time >= RETREAT_DURATION:
				_retreat_cooldown = RETREAT_COOLDOWN
				if sees_target and distance_to_target <= attack_range:
					next = State.ATTACK
				else:
					next = State.SEARCH
		State.SEARCH:
			if sees_target and distance_to_target <= attack_range:
				next = State.ATTACK
			else:
				if arrived:
					_search_timer -= delta
				if _search_timer <= 0.0 or _state_time >= SEARCH_MAX_DURATION:
					next = State.RETURN
		State.RETURN:
			if sees_target and distance_to_target <= attack_range:
				next = State.ALERT
			elif arrived:
				next = State.PATROL

	if next != current_state:
		_transition(next)
	return current_state


## True while the guard is reacting, fighting, retreating or searching.
func is_alerted() -> bool:
	return current_state != State.PATROL and current_state != State.RETURN


## Seconds spent in the current state (for telemetry/tests).
func get_state_time() -> float:
	return _state_time


func get_retreat_cooldown() -> float:
	return _retreat_cooldown


func _transition(next: State) -> void:
	previous_state = current_state
	current_state = next
	_state_time = 0.0
	_lost_sight_time = 0.0
	if next == State.SEARCH:
		_search_timer = SEARCH_DURATION
	state_changed.emit(previous_state, current_state)
	if next == State.ALERT:
		assistance_requested.emit(last_known_position)


static func state_to_name(value: State) -> String:
	return State.keys()[value]
