extends "res://tests/test_suite.gd"
## Unit tests for the Milestone 05 co-op rules: NetRules pure helpers plus the
## replica health setters on HealthPool and VehicleDamage.

const NetRulesScript := preload("res://scripts/multiplayer/net_rules.gd")
const HealthPoolScript := preload("res://scripts/combat/health_pool.gd")
const VehicleDamageScript := preload("res://scripts/vehicle/vehicle_damage.gd")
const VehicleDataScript := preload("res://scripts/vehicle/vehicle_data.gd")


func test_next_free_slot() -> void:
	var none: Array[int] = []
	check_equal(NetRulesScript.next_free_slot(none), 0, "empty roster gets slot 0")
	var host: Array[int] = [0]
	check_equal(NetRulesScript.next_free_slot(host), 1, "second player gets slot 1")
	var gap: Array[int] = [0, 2]
	check_equal(NetRulesScript.next_free_slot(gap), 1, "lowest free slot fills the gap")
	var full: Array[int] = [0, 1, 2]
	check_equal(NetRulesScript.next_free_slot(full), -1, "full roster has no slot")
	var leftovers: Array[int] = [1, 2]
	check_equal(NetRulesScript.next_free_slot(leftovers), 0, "host slot is reusable")
	check_equal(NetRulesScript.MAX_PLAYERS, 3, "three-player co-op cap")


func test_sanitize_player_name() -> void:
	check_equal(NetRulesScript.sanitize_player_name(""), NetRulesScript.DEFAULT_NAME, "blank name falls back")
	check_equal(NetRulesScript.sanitize_player_name("   "), NetRulesScript.DEFAULT_NAME, "whitespace-only name falls back")
	check_equal(NetRulesScript.sanitize_player_name("  ALPHA  "), "ALPHA", "surrounding whitespace trimmed")
	check_equal(NetRulesScript.sanitize_player_name("BAD\nNAME\t!"), "BADNAME!", "control characters removed")
	check_equal(NetRulesScript.sanitize_player_name("ABCDEFGHIJKLMNOPQRSTUVWXYZ"), "ABCDEFGHIJKLMNOP", "name truncated to 16 characters")
	check_equal(NetRulesScript.sanitize_player_name("ABCDEFGHIJKLMNOPQRST"), "ABCDEFGHIJKLMNOP", "trailing spaces after truncation trimmed")
	check_equal(NetRulesScript.sanitize_player_name("  CHARLIE  "), "CHARLIE", "normal name preserved")


func test_port_validation_and_parsing() -> void:
	check_false(NetRulesScript.is_valid_port(0), "port 0 rejected")
	check_false(NetRulesScript.is_valid_port(1023), "port below 1024 rejected")
	check_true(NetRulesScript.is_valid_port(1024), "port 1024 accepted")
	check_true(NetRulesScript.is_valid_port(NetRulesScript.DEFAULT_PORT), "default port accepted")
	check_true(NetRulesScript.is_valid_port(65535), "port 65535 accepted")
	check_false(NetRulesScript.is_valid_port(65536), "port above 65535 rejected")
	check_false(NetRulesScript.is_valid_port(-1), "negative port rejected")
	check_equal(NetRulesScript.parse_port("27015"), 27015, "plain port text parses")
	check_equal(NetRulesScript.parse_port("  27015  "), 27015, "padded port text parses")
	check_equal(NetRulesScript.parse_port("1024"), 1024, "smallest valid port parses")
	check_equal(NetRulesScript.parse_port("1023"), -1, "out-of-range port text rejected")
	check_equal(NetRulesScript.parse_port("65536"), -1, "too-large port text rejected")
	check_equal(NetRulesScript.parse_port("abc"), -1, "non-numeric port text rejected")
	check_equal(NetRulesScript.parse_port(""), -1, "empty port text rejected")
	check_equal(NetRulesScript.parse_port("27015.5"), -1, "fractional port text rejected")


func test_address_validation() -> void:
	check_true(NetRulesScript.is_valid_address("127.0.0.1"), "loopback IPv4 accepted")
	check_true(NetRulesScript.is_valid_address("  localhost  "), "hostname accepted with padding")
	check_true(NetRulesScript.is_valid_address("192.168.1.20"), "LAN IPv4 accepted")
	check_false(NetRulesScript.is_valid_address(""), "empty address rejected")
	check_false(NetRulesScript.is_valid_address("   "), "blank address rejected")
	check_false(NetRulesScript.is_valid_address("host name"), "address with a space rejected")
	check_false(NetRulesScript.is_valid_address("bad\naddr"), "address with a control character rejected")
	check_false(NetRulesScript.is_valid_address("A".repeat(NetRulesScript.MAX_ADDRESS_LENGTH + 1)), "over-long address rejected")


func test_spawn_points_and_transforms() -> void:
	check_equal(NetRulesScript.SPAWN_POINTS.size(), NetRulesScript.MAX_PLAYERS, "one spawn per slot")
	var a := NetRulesScript.spawn_position(0)
	var b := NetRulesScript.spawn_position(1)
	var c := NetRulesScript.spawn_position(2)
	check_true(a != b and b != c and a != c, "spawn points are distinct")
	check_approx(a.y, 0.05, 0.0001, "spawn sits just above the ground")
	check_approx(b.y, 0.05, 0.0001, "spawn 1 sits just above the ground")
	check_true(absf(a.x) < 3.0 and absf(b.x) < 3.0 and absf(c.x) < 3.0, "spawns stay near the south start area")
	var t := NetRulesScript.spawn_transform(1)
	check_equal(t.origin, b, "spawn transform carries the slot position")
	check_equal(t.basis, Basis.IDENTITY, "spawn transform faces forward")
	check_equal(NetRulesScript.spawn_position(-4), a, "negative slot clamps to slot 0")
	check_equal(NetRulesScript.spawn_position(99), c, "large slot clamps to the last slot")


func test_state_flags() -> void:
	check_equal(NetRulesScript.pack_flags(false, false, false, false, false), 0, "all clear packs to zero")
	check_equal(NetRulesScript.pack_flags(true, false, false, false, false), NetRulesScript.FLAG_DEAD, "dead bit")
	check_equal(NetRulesScript.pack_flags(false, true, false, false, false), NetRulesScript.FLAG_DRIVING, "driving bit")
	check_equal(NetRulesScript.pack_flags(false, false, true, false, false), NetRulesScript.FLAG_AIMING, "aiming bit")
	check_equal(NetRulesScript.pack_flags(false, false, false, true, false), NetRulesScript.FLAG_MOVING, "moving bit")
	check_equal(NetRulesScript.pack_flags(false, false, false, false, true), NetRulesScript.FLAG_SPRINTING, "sprinting bit")
	var all := NetRulesScript.pack_flags(true, true, true, true, true)
	check_equal(all, 31, "all flags pack to 31")
	check_true(NetRulesScript.flags_has(all, NetRulesScript.FLAG_DEAD), "dead readable")
	check_true(NetRulesScript.flags_has(all, NetRulesScript.FLAG_SPRINTING), "sprinting readable")
	check_false(NetRulesScript.flags_has(NetRulesScript.FLAG_MOVING, NetRulesScript.FLAG_AIMING), "unset flag not reported")
	check_false(NetRulesScript.flags_has(0, NetRulesScript.FLAG_DEAD), "zero has no flags")


func test_clamp_pellet_directions() -> void:
	var dirs := PackedVector3Array([Vector3(0, 0, -2), Vector3(3, 4, 0), Vector3.ZERO, Vector3(0.1, 0, 0)])
	var clamped := NetRulesScript.clamp_pellet_directions(dirs, 8)
	check_equal(clamped.size(), 2, "zero and sub-half-length directions dropped")
	check_approx(clamped[0].length(), 1.0, 0.0001, "first direction normalized")
	check_approx(clamped[1].x, 0.6, 0.0001, "second direction normalized (x)")
	check_approx(clamped[1].y, 0.8, 0.0001, "second direction normalized (y)")
	var many := PackedVector3Array()
	for i: int in 40:
		many.append(Vector3(0, 0, -1))
	check_equal(NetRulesScript.clamp_pellet_directions(many, 3).size(), 3, "capped to the weapon pellet count")
	check_equal(NetRulesScript.clamp_pellet_directions(many, 99).size(), NetRulesScript.MAX_PELLETS, "capped to the hard pellet limit")
	check_equal(NetRulesScript.clamp_pellet_directions(many, 0).size(), 0, "zero pellet budget yields nothing")
	check_equal(NetRulesScript.clamp_pellet_directions(PackedVector3Array(), 4).size(), 0, "empty input yields nothing")
	var nan_dir := PackedVector3Array([Vector3(NAN, 0.0, -1.0), Vector3(0, 0, -1)])
	check_equal(NetRulesScript.clamp_pellet_directions(nan_dir, 4).size(), 1, "non-finite direction dropped")
	var skewed := PackedVector3Array([Vector3(0.0, 0.0, -0.51), Vector3(0.0, 0.0, -1.0)])
	check_equal(NetRulesScript.clamp_pellet_directions(skewed, 4).size(), 2, "direction just above minimum length kept")


func test_health_pool_sync_health() -> void:
	var pool: HealthPool = HealthPoolScript.new(100.0)
	var events: Array = []
	var died_events: Array = []
	pool.health_changed.connect(func(current: float, maximum: float) -> void:
		events.append([current, maximum])
	)
	pool.died.connect(func() -> void:
		died_events.append(true)
	)
	pool.sync_health(65.0)
	check_approx(pool.get_health(), 65.0, 0.0001, "health overwritten by sync")
	check_false(pool.is_dead(), "positive synced health is alive")
	check_equal(events.size(), 1, "sync emits health_changed once")
	pool.sync_health(65.0)
	check_equal(events.size(), 1, "unchanged sync emits nothing")
	pool.sync_health(0.0)
	check_approx(pool.get_health(), 0.0, 0.0001, "zero synced health applied")
	check_true(pool.is_dead(), "zero synced health marks the pool dead")
	check_equal(events.size(), 2, "second change emits health_changed")
	check_equal(died_events.size(), 0, "sync never emits died")
	check_approx(pool.apply_damage(10.0), 0.0, 0.0001, "damage ignored on a synced-dead pool")
	pool.sync_health(250.0)
	check_approx(pool.get_health(), 100.0, 0.0001, "sync clamps to max health")
	check_false(pool.is_dead(), "restored synced health revives the pool flag")
	pool.sync_health(-40.0)
	check_approx(pool.get_health(), 0.0, 0.0001, "negative sync clamps to zero")
	check_true(pool.is_dead(), "clamped negative sync is dead")
	var small: HealthPool = HealthPoolScript.new(80.0)
	small.sync_health(40.0)
	check_approx(small.get_health(), 40.0, 0.0001, "sync respects the pool maximum")
	check_approx(small.get_ratio(), 0.5, 0.0001, "ratio follows synced health")


func test_vehicle_damage_sync_health() -> void:
	var data: VehicleData = VehicleDataScript.new()
	var damage: VehicleDamage = VehicleDamageScript.new(data)
	var engine_max := data.engine_health_max
	var body_max := data.body_health_max
	# Lambdas capture scalars by value, so the signal counters live in a Dictionary.
	var counts := {"health": 0, "engine": 0, "wrecked": 0}
	damage.health_changed.connect(func(_engine: float, _body: float) -> void:
		counts["health"] += 1
	)
	damage.engine_disabled.connect(func() -> void:
		counts["engine"] += 1
	)
	damage.wrecked.connect(func() -> void:
		counts["wrecked"] += 1
	)

	damage.sync_health(engine_max * 0.5, body_max * 0.5)
	check_approx(damage.engine_health, engine_max * 0.5, 0.0001, "engine health synced")
	check_approx(damage.body_health, body_max * 0.5, 0.0001, "body health synced")
	check_equal(counts["health"], 1, "sync emits health_changed once")
	damage.sync_health(engine_max * 0.5, body_max * 0.5)
	check_equal(counts["health"], 1, "unchanged sync emits nothing")

	damage.sync_health(0.0, body_max * 0.5)
	check_true(damage.is_engine_disabled(), "zero synced engine health disables the engine")
	check_false(damage.is_wrecked(), "body still intact")
	check_equal(counts["engine"], 1, "engine_disabled emitted once on transition")
	check_equal(counts["health"], 2, "engine change emits health_changed")
	damage.sync_health(0.0, body_max * 0.5)
	check_equal(counts["engine"], 1, "repeated dead-engine sync does not re-emit")

	damage.sync_health(engine_max * 0.5, 0.0)
	check_true(damage.is_wrecked(), "zero synced body health wrecks the vehicle")
	check_false(damage.is_engine_disabled(), "engine restored by the same sync")
	check_equal(counts["wrecked"], 1, "wrecked emitted once on transition")
	check_equal(counts["health"], 3, "body change emits health_changed")

	damage.sync_health(engine_max + 100.0, body_max + 100.0)
	check_approx(damage.engine_health, engine_max, 0.0001, "engine sync clamps to max")
	check_approx(damage.body_health, body_max, 0.0001, "body sync clamps to max")
	check_false(damage.is_immobilized(), "clamped-to-max vehicle is drivable again")
	check_equal(counts["health"], 4, "clamped change emits once")

	damage.sync_health(-10.0, -10.0)
	check_true(damage.is_engine_disabled() and damage.is_wrecked(), "negative sync clamps to zero")
	check_equal(counts["engine"], 2, "engine transition fires again")
	check_equal(counts["wrecked"], 2, "wreck transition fires again")
