extends RefCounted
## Minimal zero-dependency test-suite base for headless GDScript tests.
## Suites extend this file and define `test_*` methods; see tests/test_runner.gd.

var failures: Array[String] = []
var assertions: int = 0


func check_true(condition: bool, message: String = "") -> void:
	assertions += 1
	if not condition:
		failures.append("expected true%s" % _suffix(message))


func check_false(condition: bool, message: String = "") -> void:
	assertions += 1
	if condition:
		failures.append("expected false%s" % _suffix(message))


func check_equal(actual: Variant, expected: Variant, message: String = "") -> void:
	assertions += 1
	if actual != expected:
		failures.append("expected %s, got %s%s" % [str(expected), str(actual), _suffix(message)])


func check_approx(actual: float, expected: float, tolerance: float = 0.0001, message: String = "") -> void:
	assertions += 1
	if absf(actual - expected) > tolerance:
		failures.append("expected %.6f +/- %.6f, got %.6f%s" % [expected, tolerance, actual, _suffix(message)])


func _suffix(message: String) -> String:
	return "" if message.is_empty() else " (%s)" % message
