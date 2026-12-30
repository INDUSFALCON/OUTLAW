extends "res://tests/test_suite.gd"
## Unit tests for VehicleDamage (pure durability rules, no scene tree).


func _data() -> VehicleData:
	return VehicleData.new()


func test_starts_full_and_drivable() -> void:
	var damage := VehicleDamage.new(_data())
	check_approx(damage.engine_health, 100.0)
	check_approx(damage.body_health, 100.0)
	check_approx(damage.get_engine_ratio(), 1.0)
	check_approx(damage.get_body_ratio(), 1.0)
	check_equal(damage.get_status(), "DRIVABLE")
	check_false(damage.is_engine_disabled())
	check_false(damage.is_wrecked())
	check_false(damage.is_immobilized())


func test_defaults_when_no_data_supplied() -> void:
	var damage := VehicleDamage.new()
	check_true(damage.data != null, "falls back to default VehicleData")
	check_approx(damage.body_health, damage.data.body_health_max)
	check_approx(damage.engine_health, damage.data.engine_health_max)


func test_impacts_at_or_below_threshold_do_nothing() -> void:
	var damage := VehicleDamage.new(_data())
	var events: Array = []
	damage.damaged.connect(func(_b: float, _e: float, _s: float) -> void: events.append("damaged"))
	for speed: float in [0.0, -3.0, 2.0, 5.5, 5.49]:
		var result := damage.apply_impact(speed, 1.0)
		check_false(bool(result["applied"]), "no damage at %.2f m/s" % speed)
		check_approx(float(result["body_damage"]), 0.0)
		check_approx(float(result["engine_damage"]), 0.0)
	check_approx(damage.body_health, 100.0)
	check_approx(damage.engine_health, 100.0)
	check_equal(events.size(), 0)


func test_side_impact_damages_body_only() -> void:
	var damage := VehicleDamage.new(_data())
	var result := damage.apply_impact(15.5, 0.0)
	check_true(bool(result["applied"]))
	check_approx(float(result["body_damage"]), 55.0, 0.001)
	check_approx(float(result["engine_damage"]), 0.0, 0.001)
	check_approx(damage.body_health, 45.0, 0.001)
	check_approx(damage.engine_health, 100.0, 0.001)
	check_equal(damage.get_status(), "DRIVABLE")
	check_false(damage.is_engine_disabled())


func test_frontal_impact_adds_body_bonus_and_engine_damage() -> void:
	var damage := VehicleDamage.new(_data())
	var result := damage.apply_impact(10.5, 1.0)
	check_approx(float(result["body_damage"]), 41.25, 0.001)
	check_approx(float(result["engine_damage"]), 45.0, 0.001)
	check_approx(damage.body_health, 58.75, 0.001)
	check_approx(damage.engine_health, 55.0, 0.001)


func test_partial_frontal_scales_both_channels() -> void:
	var damage := VehicleDamage.new(_data())
	var result := damage.apply_impact(12.0, 0.5)
	check_approx(float(result["body_damage"]), 44.6875, 0.001)
	check_approx(float(result["engine_damage"]), 29.25, 0.001)


func test_frontal_ratio_is_clamped() -> void:
	var high := VehicleDamage.new(_data())
	var full := VehicleDamage.new(_data())
	var over := high.apply_impact(10.5, 3.0)
	var exact := full.apply_impact(10.5, 1.0)
	check_approx(float(over["body_damage"]), float(exact["body_damage"]), 0.001)
	check_approx(float(over["engine_damage"]), float(exact["engine_damage"]), 0.001)
	var low := VehicleDamage.new(_data())
	var negative := low.apply_impact(15.5, -2.0)
	check_approx(float(negative["engine_damage"]), 0.0, 0.001)
	check_approx(float(negative["body_damage"]), 55.0, 0.001, "negative frontal gets no bonus")


func test_damaged_and_health_changed_signal_payloads() -> void:
	var damage := VehicleDamage.new(_data())
	var damaged_events: Array = []
	var health_events: Array = []
	damage.damaged.connect(func(body: float, engine: float, speed: float) -> void:
		damaged_events.append([body, engine, speed])
	)
	damage.health_changed.connect(func(engine: float, body: float) -> void:
		health_events.append([engine, body])
	)
	damage.apply_impact(10.5, 1.0)
	check_equal(damaged_events.size(), 1)
	check_approx(float(damaged_events[0][0]), 41.25, 0.001)
	check_approx(float(damaged_events[0][1]), 45.0, 0.001)
	check_approx(float(damaged_events[0][2]), 10.5, 0.001)
	check_equal(health_events.size(), 1)
	check_approx(float(health_events[0][0]), 55.0, 0.001, "engine health first")
	check_approx(float(health_events[0][1]), 58.75, 0.001, "body health second")


func test_engine_disabled_before_wrecked_window() -> void:
	var damage := VehicleDamage.new(_data())
	var engine_failures: Array = []
	var wrecks: Array = []
	damage.engine_disabled.connect(func() -> void: engine_failures.append(true))
	damage.wrecked.connect(func() -> void: wrecks.append(true))
	var result := damage.apply_impact(17.0, 1.0)
	check_true(bool(result["applied"]))
	check_approx(damage.engine_health, 0.0, 0.001)
	check_approx(damage.body_health, 5.125, 0.001)
	check_true(damage.is_engine_disabled())
	check_false(damage.is_wrecked())
	check_true(damage.is_immobilized())
	check_equal(damage.get_status(), "ENGINE DEAD")
	check_equal(engine_failures.size(), 1)
	check_equal(wrecks.size(), 0)
	check_approx(damage.get_engine_ratio(), 0.0)
	check_approx(damage.get_body_ratio(), 0.05125, 0.0001)


func test_second_impact_wrecks_without_repeating_engine_signal() -> void:
	var damage := VehicleDamage.new(_data())
	var engine_failures: Array = []
	var wrecks: Array = []
	damage.engine_disabled.connect(func() -> void: engine_failures.append(true))
	damage.wrecked.connect(func() -> void: wrecks.append(true))
	damage.apply_impact(17.0, 1.0)
	damage.apply_impact(8.0, 1.0)
	check_approx(damage.body_health, 0.0, 0.001, "body health clamps at zero")
	check_approx(damage.engine_health, 0.0, 0.001)
	check_true(damage.is_wrecked())
	check_true(damage.is_immobilized())
	check_equal(damage.get_status(), "WRECKED")
	check_equal(engine_failures.size(), 1, "engine_disabled fires once")
	check_equal(wrecks.size(), 1)
	check_approx(damage.get_body_ratio(), 0.0)


func test_massive_impact_and_further_hits_fire_signals_once() -> void:
	var damage := VehicleDamage.new(_data())
	var engine_failures: Array = []
	var wrecks: Array = []
	damage.engine_disabled.connect(func() -> void: engine_failures.append(true))
	damage.wrecked.connect(func() -> void: wrecks.append(true))
	damage.apply_impact(60.0, 1.0)
	damage.apply_impact(25.0, 1.0)
	damage.apply_impact(25.0, 0.0)
	check_approx(damage.engine_health, 0.0)
	check_approx(damage.body_health, 0.0)
	check_equal(engine_failures.size(), 1)
	check_equal(wrecks.size(), 1)
	check_equal(damage.get_status(), "WRECKED")


func test_repair_restores_health_and_rearms_signals() -> void:
	var damage := VehicleDamage.new(_data())
	var wrecks: Array = []
	var health_events: Array = []
	damage.wrecked.connect(func() -> void: wrecks.append(true))
	damage.health_changed.connect(func(engine: float, body: float) -> void:
		health_events.append([engine, body])
	)
	damage.apply_impact(60.0, 1.0)
	damage.repair()
	check_approx(damage.engine_health, 100.0)
	check_approx(damage.body_health, 100.0)
	check_equal(damage.get_status(), "DRIVABLE")
	check_false(damage.is_immobilized())
	check_equal(health_events.size(), 2, "damage update + repair update")
	check_approx(float(health_events[1][0]), 100.0)
	check_approx(float(health_events[1][1]), 100.0)
	damage.apply_impact(60.0, 1.0)
	check_equal(wrecks.size(), 2, "wrecked signal re-armed by repair")


func test_custom_data_scales_are_respected() -> void:
	var data := _data()
	data.engine_health_max = 50.0
	data.body_health_max = 80.0
	data.impact_threshold = 2.0
	data.body_damage_scale = 1.0
	data.engine_damage_scale = 2.0
	data.frontal_body_bonus = 0.0
	var damage := VehicleDamage.new(data)
	check_approx(damage.get_engine_ratio(), 1.0)
	check_approx(damage.get_body_ratio(), 1.0)
	var result := damage.apply_impact(4.0, 1.0)
	check_approx(float(result["body_damage"]), 2.0, 0.001)
	check_approx(float(result["engine_damage"]), 4.0, 0.001)
	check_approx(damage.body_health, 78.0, 0.001)
	check_approx(damage.engine_health, 46.0, 0.001)
	check_approx(damage.get_engine_ratio(), 0.92, 0.001)
	check_approx(damage.get_body_ratio(), 0.975, 0.001)
	damage.apply_impact(3.0, 0.0)
	check_approx(damage.get_body_ratio(), 0.9625, 0.001)


func test_zero_max_health_yields_zero_ratios() -> void:
	var data := _data()
	data.engine_health_max = 0.0
	data.body_health_max = 0.0
	var damage := VehicleDamage.new(data)
	check_approx(damage.get_engine_ratio(), 0.0)
	check_approx(damage.get_body_ratio(), 0.0)
	check_equal(damage.get_status(), "WRECKED")
