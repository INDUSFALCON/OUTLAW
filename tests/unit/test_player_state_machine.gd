extends "res://tests/test_suite.gd"
## Unit tests for PlayerStateMachine (pure, no scene tree required).

const StateMachine := preload("res://scripts/player/player_state_machine.gd")

var IDLE := StateMachine.State.IDLE
var MOVING := StateMachine.State.MOVING
var SPRINTING := StateMachine.State.SPRINTING
var JUMPING := StateMachine.State.JUMPING
var FALLING := StateMachine.State.FALLING
var DRIVING := StateMachine.State.DRIVING


func test_starts_idle() -> void:
	var machine: RefCounted = StateMachine.new()
	check_equal(machine.current_state, IDLE)
	check_equal(machine.previous_state, IDLE)


func test_idle_to_moving_with_ground_input() -> void:
	var machine: RefCounted = StateMachine.new()
	var state: int = machine.update(true, Vector3.ZERO, true, false)
	check_equal(state, MOVING)
	check_equal(machine.current_state, MOVING)


func test_sprinting_requires_input() -> void:
	var machine: RefCounted = StateMachine.new()
	check_equal(machine.update(true, Vector3.ZERO, true, true), SPRINTING)
	check_equal(machine.update(true, Vector3.ZERO, false, true), IDLE, "sprint flag without input must not sprint")


func test_stopping_returns_to_idle() -> void:
	var machine: RefCounted = StateMachine.new()
	machine.update(true, Vector3(4.5, 0, 0), true, false)
	check_equal(machine.update(true, Vector3.ZERO, false, false), IDLE)


func test_rising_airborne_is_jumping() -> void:
	var machine: RefCounted = StateMachine.new()
	check_equal(machine.update(false, Vector3(0, 5.0, 0), true, false), JUMPING)
	check_equal(machine.update(false, Vector3(0, 5.0, 0), false, false), JUMPING, "airborne state ignores move input")


func test_airborne_zero_vertical_velocity_is_falling() -> void:
	var machine: RefCounted = StateMachine.new()
	check_equal(machine.update(false, Vector3(0, 0.0, 0), true, false), FALLING, "apex counts as falling")


func test_descending_airborne_is_falling() -> void:
	var machine: RefCounted = StateMachine.new()
	check_equal(machine.update(false, Vector3(0, -3.0, 0), true, true), FALLING)


func test_landing_returns_to_ground_state() -> void:
	var machine: RefCounted = StateMachine.new()
	machine.update(false, Vector3(0, -3.0, 0), true, false)
	check_equal(machine.update(true, Vector3(0, 0, 0), true, true), SPRINTING)
	check_equal(machine.update(true, Vector3.ZERO, false, false), IDLE)


func test_signal_emitted_only_on_real_transitions() -> void:
	var machine: RefCounted = StateMachine.new()
	var transitions: Array = []
	machine.state_changed.connect(func(previous: int, current: int) -> void:
		transitions.append([previous, current])
	)
	machine.update(true, Vector3.ZERO, false, false) # IDLE -> IDLE: no signal
	check_equal(transitions.size(), 0)
	machine.update(true, Vector3(4, 0, 0), true, false) # -> MOVING
	machine.update(true, Vector3(4, 0, 0), true, false) # MOVING -> MOVING: no signal
	machine.update(true, Vector3(7, 0, 0), true, true) # -> SPRINTING
	check_equal(transitions.size(), 2)
	check_equal(transitions[0], [IDLE, MOVING])
	check_equal(transitions[1], [MOVING, SPRINTING])
	check_equal(machine.previous_state, MOVING)
	check_equal(machine.current_state, SPRINTING)


func test_state_names_are_stable() -> void:
	check_equal(StateMachine.state_to_name(IDLE), "IDLE")
	check_equal(StateMachine.state_to_name(MOVING), "MOVING")
	check_equal(StateMachine.state_to_name(SPRINTING), "SPRINTING")
	check_equal(StateMachine.state_to_name(JUMPING), "JUMPING")
	check_equal(StateMachine.state_to_name(FALLING), "FALLING")
	check_equal(StateMachine.state_to_name(DRIVING), "DRIVING")


func test_in_vehicle_always_reports_driving() -> void:
	var machine: RefCounted = StateMachine.new()
	check_equal(machine.update(false, Vector3(0, 5.0, 0), true, true, true), DRIVING, "airborne in a vehicle is driving")
	check_equal(machine.update(true, Vector3.ZERO, true, true, true), DRIVING, "grounded with inputs in a vehicle is driving")
	check_equal(machine.update(true, Vector3.ZERO, false, false, true), DRIVING)


func test_entering_and_leaving_vehicle_transitions() -> void:
	var machine: RefCounted = StateMachine.new()
	var transitions: Array = []
	machine.state_changed.connect(func(previous: int, current: int) -> void:
		transitions.append([previous, current])
	)
	machine.update(true, Vector3.ZERO, false, false, false)
	check_equal(transitions.size(), 0)
	machine.update(true, Vector3.ZERO, false, false, true)
	machine.update(true, Vector3(0, 0, -10), true, false, true)
	check_equal(transitions.size(), 1, "staying in DRIVING emits no extra transition")
	check_equal(transitions[0], [IDLE, DRIVING])
	machine.update(true, Vector3.ZERO, false, false, false)
	check_equal(transitions.size(), 2)
	check_equal(transitions[1], [DRIVING, IDLE])
	check_equal(machine.previous_state, DRIVING)
	check_equal(machine.current_state, IDLE)


func test_leaving_vehicle_can_land_in_moving_or_falling() -> void:
	var machine: RefCounted = StateMachine.new()
	machine.update(true, Vector3.ZERO, false, false, true)
	check_equal(machine.update(true, Vector3(4, 0, 0), true, false, false), MOVING)
	machine.update(true, Vector3.ZERO, false, false, true)
	check_equal(machine.update(false, Vector3(0, -2, 0), false, false, false), FALLING, "exiting mid-air falls")
