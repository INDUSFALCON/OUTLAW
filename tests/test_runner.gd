extends SceneTree
## Headless unit-test runner (no third-party test framework required).
##
## Usage:
##   godot --headless --path . --script res://tests/test_runner.gd
## Exits with code 0 when every test passes, 1 otherwise.

const SUITE_PATHS := [
	"res://tests/unit/test_player_state_machine.gd",
	"res://tests/unit/test_game_manager.gd",
	"res://tests/unit/test_vehicle_damage.gd",
	"res://tests/unit/test_traffic_path_follower.gd",
	"res://tests/unit/test_vehicle_exit.gd",
	"res://tests/unit/test_weapon_state.gd",
	"res://tests/unit/test_health_pool.gd",
	"res://tests/unit/test_weapon_ballistics.gd",
	"res://tests/unit/test_enemy_state_machine.gd",
	"res://tests/unit/test_session_rules.gd",
	"res://tests/unit/test_wanted_state.gd",
]


func _init() -> void:
	var total_tests := 0
	var failed_tests := 0

	for path: String in SUITE_PATHS:
		var script := load(path) as GDScript
		if script == null:
			printerr("Could not load suite: %s" % path)
			failed_tests += 1
			continue
		print("\n== %s ==" % path.get_file())
		for method: Dictionary in script.get_script_method_list():
			var method_name: String = method["name"]
			if not method_name.begins_with("test_"):
				continue
			total_tests += 1
			# A fresh instance per test keeps tests isolated from each other.
			var suite: Variant = script.new()
			suite.call(method_name)
			var failures: Array = suite.get("failures")
			if failures.is_empty():
				print("  PASS  %s (%d checks)" % [method_name, int(suite.get("assertions"))])
			else:
				failed_tests += 1
				print("  FAIL  %s" % method_name)
				for failure: String in failures:
					print("        - %s" % failure)

	print("\n%d tests run, %d failed" % [total_tests, failed_tests])
	quit(1 if failed_tests > 0 else 0)
