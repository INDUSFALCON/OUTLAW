class_name VehicleDamage
extends RefCounted
## Pure durability model for one vehicle (engine and body health).
##
## No scene-tree dependencies, so the rules are unit tested headlessly.
## [VehicleController] feeds it collision delta-v values; it converts them to
## damage, clamps health at zero, and emits signals only on real changes.
##
## Impact rules (tuning lives in [VehicleData]):
## - Impact speed is the change in velocity (m/s) from one collision.
## - Impacts at or below impact_threshold are absorbed without damage.
## - Body damage scales with every excess m/s, with a frontal bonus.
## - Engine damage scales with excess m/s and how frontal the hit was
##   (frontal_ratio 1 = head-on, 0 = pure side scrape).
## - Body health at zero wrecks the vehicle; engine health at zero disables
##   the engine. A wrecked vehicle cannot be driven or entered.

signal damaged(body_damage: float, engine_damage: float, impact_speed: float)
signal health_changed(engine_health: float, body_health: float)
signal engine_disabled
signal wrecked

var data: VehicleData
var engine_health: float = 0.0
var body_health: float = 0.0

var _previous_engine_health: float = 0.0
var _previous_body_health: float = 0.0


func _init(vehicle_data: VehicleData = null) -> void:
	data = vehicle_data if vehicle_data != null else VehicleData.new()
	engine_health = maxf(data.engine_health_max, 0.0)
	body_health = maxf(data.body_health_max, 0.0)
	_previous_engine_health = engine_health
	_previous_body_health = body_health


## Applies one collision of [param impact_speed] (delta-v in m/s) with
## [param frontal_ratio] (0 = side, 1 = head-on; clamped to 0..1).
## Returns {"body_damage", "engine_damage", "applied"} with the raw damage
## amounts (before clamping at zero health).
func apply_impact(impact_speed: float, frontal_ratio: float) -> Dictionary:
	var result := {"body_damage": 0.0, "engine_damage": 0.0, "applied": false}
	if impact_speed <= data.impact_threshold or impact_speed <= 0.0:
		return result
	var excess := impact_speed - data.impact_threshold
	var frontal := clampf(frontal_ratio, 0.0, 1.0)
	var body_damage := excess * data.body_damage_scale * (1.0 + data.frontal_body_bonus * frontal)
	var engine_damage := excess * data.engine_damage_scale * frontal
	if body_damage <= 0.0 and engine_damage <= 0.0:
		return result

	body_health = maxf(0.0, body_health - body_damage)
	engine_health = maxf(0.0, engine_health - engine_damage)
	result["body_damage"] = body_damage
	result["engine_damage"] = engine_damage
	result["applied"] = true

	damaged.emit(body_damage, engine_damage, impact_speed)
	health_changed.emit(engine_health, body_health)
	if _previous_engine_health > 0.0 and engine_health <= 0.0:
		engine_disabled.emit()
	if _previous_body_health > 0.0 and body_health <= 0.0:
		wrecked.emit()
	_previous_engine_health = engine_health
	_previous_body_health = body_health
	return result


## Replica-side setter: overwrites both pools from replicated values (clamped
## to their maxima) without applying damage. Emits `health_changed` only on a
## real change and fires the one-shot engine/wrecked signals on the transition
## into a disabled state, matching the signals [method apply_impact] produces.
func sync_health(new_engine_health: float, new_body_health: float) -> void:
	var engine_value := clampf(new_engine_health, 0.0, maxf(data.engine_health_max, 0.0))
	var body_value := clampf(new_body_health, 0.0, maxf(data.body_health_max, 0.0))
	if is_equal_approx(engine_value, engine_health) and is_equal_approx(body_value, body_health):
		return
	engine_health = engine_value
	body_health = body_value
	health_changed.emit(engine_health, body_health)
	if _previous_engine_health > 0.0 and engine_health <= 0.0:
		engine_disabled.emit()
	if _previous_body_health > 0.0 and body_health <= 0.0:
		wrecked.emit()
	_previous_engine_health = engine_health
	_previous_body_health = body_health


## Restores both health pools to full and re-arms the one-shot signals.
func repair() -> void:
	engine_health = maxf(data.engine_health_max, 0.0)
	body_health = maxf(data.body_health_max, 0.0)
	_previous_engine_health = engine_health
	_previous_body_health = body_health
	health_changed.emit(engine_health, body_health)


func is_engine_disabled() -> bool:
	return engine_health <= 0.0


func is_wrecked() -> bool:
	return body_health <= 0.0


## True when the vehicle can no longer be driven (engine dead or wrecked).
func is_immobilized() -> bool:
	return is_engine_disabled() or is_wrecked()


func get_engine_ratio() -> float:
	return _ratio(engine_health, data.engine_health_max)


func get_body_ratio() -> float:
	return _ratio(body_health, data.body_health_max)


## Short human-readable condition for the HUD and debug overlay.
func get_status() -> String:
	if is_wrecked():
		return "WRECKED"
	if is_engine_disabled():
		return "ENGINE DEAD"
	return "DRIVABLE"


func _ratio(value: float, maximum: float) -> float:
	if maximum <= 0.0:
		return 0.0
	return clampf(value / maximum, 0.0, 1.0)
