extends "res://tests/test_suite.gd"
## Unit tests for PlayerStateMachine (pure, no scene tree required).

const StateMachine := preload("res://scripts/player/player_state_machine.gd")

var IDLE := StateMachine.State.IDLE
var MOVING := StateMachine.State.MOVING
var SPRINTING := StateMachine.State.SPRINTING
var JUMPING := StateMachine.State.JUMPING
var FALLING := StateMachine.State.FALLING
var DRIVING := StateMachine.State.DRIVING
var AIMING := StateMachine.State.AIMING
var ATTACKING := StateMachine.State.ATTACKING
var RELOADING := StateMachine.State.RELOADING
var DEAD := StateMachine.State.DEAD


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
	check_equal(StateMachine.state_to_name(AIMING), "AIMING")
	check_equal(StateMachine.state_to_name(ATTACKING), "ATTACKING")
	check_equal(StateMachine.state_to_name(RELOADING), "RELOADING")
	check_equal(StateMachine.state_to_name(DEAD), "DEAD")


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


func test_aiming_overrides_ground_locomotion() -> void:
	var machine: RefCounted = StateMachine.new()
	var state: int = machine.update(true, Vector3(4, 0, 0), true, true, false, false, false, false, true)
	check_equal(state, AIMING, "aiming wins over sprinting/moving")
	check_equal(machine.update(false, Vector3(0, 5, 0), true, false, false, false, false, false, true), AIMING, "aiming wins over airborne")


func test_combat_flag_priority_attacking_then_reloading() -> void:
	var machine: RefCounted = StateMachine.new()
	check_equal(machine.update(true, Vector3.ZERO, false, false, false, false, false, true, true), ATTACKING, "attack pulse wins over aiming")
	check_equal(machine.update(true, Vector3.ZERO, false, false, false, false, true, true, true), RELOADING, "reload wins over attack")
	check_equal(machine.update(true, Vector3.ZERO, false, false, false, false, true, false, true), RELOADING, "reload wins over aim")
	check_equal(machine.update(true, Vector3.ZERO, false, false, true, false, true, true, true), DRIVING, "driving wins over reload")
	check_equal(machine.update(true, Vector3.ZERO, false, false, true, true, true, true, true), DEAD, "dead wins over everything")
	check_equal(machine.update(false, Vector3(0, 5, 0), true, true, true, true, true, true, true), DEAD, "dead wins even in vehicle/air")


func test_combat_state_transitions_emit_signals() -> void:
	var machine: RefCounted = StateMachine.new()
	var transitions: Array = []
	machine.state_changed.connect(func(previous: int, current: int) -> void:
		transitions.append([previous, current])
	)
	machine.update(true, Vector3.ZERO, false, false, false, false, false, false, true)
	machine.update(true, Vector3.ZERO, false, false, false, false, false, true, true)
	machine.update(true, Vector3.ZERO, false, false, false, false, true, false, false)
	machine.update(true, Vector3.ZERO, false, false, false, true, false, false, false)
	machine.update(true, Vector3.ZERO, false, false, false, false, false, false, false)
	check_equal(transitions, [
		[IDLE, AIMING],
		[AIMING, ATTACKING],
		[ATTACKING, RELOADING],
		[RELOADING, DEAD],
		[DEAD, IDLE],
	])


func test_combat_flags_default_false_for_legacy_callers() -> void:
	var machine: RefCounted = StateMachine.new()
	check_equal(machine.update(true, Vector3.ZERO, false, false), IDLE)
	check_equal(machine.update(true, Vector3(4, 0, 0), true, false), MOVING)
	check_equal(machine.update(true, Vector3.ZERO, false, false, true), DRIVING)
