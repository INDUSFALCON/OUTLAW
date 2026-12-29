extends "res://tests/test_suite.gd"
## Unit tests for GameManager state handling.

const GameManagerScript := preload("res://scripts/systems/game_manager.gd")


func test_initial_state_is_boot() -> void:
	var manager: Node = GameManagerScript.new()
	check_equal(manager.state, manager.State.BOOT)
	check_false(manager.is_in_gameplay())
	manager.free()


func test_state_transitions_emit_and_ignore_repeats() -> void:
	var manager: Node = GameManagerScript.new()
	var observed: Array = []
	manager.state_changed.connect(func(previous: int, current: int) -> void:
		observed.append([previous, current])
	)

	manager.set_state(manager.State.MAIN_MENU)
	manager.set_state(manager.State.LOADING)
	manager.set_state(manager.State.PLAYING)
	check_equal(observed.size(), 3)
	check_equal(observed[0], [manager.State.BOOT, manager.State.MAIN_MENU])
	check_equal(observed[1], [manager.State.MAIN_MENU, manager.State.LOADING])
	check_equal(observed[2], [manager.State.LOADING, manager.State.PLAYING])
	check_true(manager.is_in_gameplay())

	manager.set_state(manager.State.PLAYING) # repeat: must be ignored
	check_equal(observed.size(), 3, "repeat transition must not emit")

	manager.set_state(manager.State.PAUSED)
	manager.set_state(manager.State.MAIN_MENU)
	check_equal(observed.size(), 5)
	check_false(manager.is_in_gameplay(), "main menu is outside gameplay")

	manager.free()
