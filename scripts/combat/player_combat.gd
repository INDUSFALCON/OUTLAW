class_name PlayerCombat
extends Node
## On-foot weapon handling for the local player: aim, fire, reload, switch.
##
## Camera-relative hitscan: every shot ray starts at the active camera and
## travels along its forward axis, so the crosshair at screen centre is always
## the point of aim. Pellets, spread, range falloff, recoil, hit markers and
## ammo live in the pure combat classes; this node gathers input, queries the
## physics world and publishes a gunshot event for AI hearing and tracer FX.
##
## While driving or dead the component is inert and any reload is cancelled.

signal weapon_switched(index: int, weapon_name: String)
signal shot_fired(weapon_id: StringName)
signal hit_confirmed(target: Object, damage: float)

const WEAPON_PATHS: Array[String] = [
	"res://data/weapons/pistol.tres",
	"res://data/weapons/shotgun.tres",
	"res://data/weapons/carbine.tres",
]
## World layer (1) + npc layer (8): bullets stop on level geometry and enemies.
const HIT_MASK := 9
## Spread multiplier while holding aim (tighter cone).
const AIM_SPREAD_MULTIPLIER := 0.45
## How long after a shot the player reports the ATTACKING state.
const ATTACK_PULSE := 0.22
const HIT_MARKER_DURATION := 0.35
## Radius in metres that AI can hear a player gunshot from.
const GUNSHOT_LOUDNESS := 45.0
const DEFAULT_RNG_SEED := 20261230

var _player: PlayerController = null
var _states: Array[WeaponState] = []
var _current_index: int = 0
var _aiming: bool = false
var _was_active: bool = true
var _attack_pulse: float = 0.0
var _hit_marker: float = 0.0
var _shots_fired: int = 0
var _shots_hit: int = 0
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_player = get_parent() as PlayerController
	if _player != null and _player.is_remote_proxy():
		# Remote proxies never aim or fire from this peer's input.
		set_physics_process(false)
		return
	_rng.seed = DEFAULT_RNG_SEED
	for path: String in WEAPON_PATHS:
		var data := load(path) as WeaponData
		if data != null:
			_states.append(WeaponState.new(data))


func _physics_process(delta: float) -> void:
	if _player == null or _player.is_remote_proxy():
		return
	_attack_pulse = maxf(_attack_pulse - delta, 0.0)
	_hit_marker = maxf(_hit_marker - delta, 0.0)
	for state: WeaponState in _states:
		state.tick(delta)

	var active := _player != null and not _player.is_driving() and not _player.is_dead()
	if not active:
		if _was_active:
			_aiming = false
			var weapon := get_current_weapon()
			if weapon != null:
				weapon.cancel_reload()
		_was_active = false
		return
	_was_active = true

	_aiming = Input.is_action_pressed("aim")

	if Input.is_action_just_pressed("weapon_next"):
		_cycle_weapon(1)
	if Input.is_action_just_pressed("weapon_prev"):
		_cycle_weapon(-1)

	var weapon := get_current_weapon()
	if weapon == null:
		return
	var data := weapon.get_data()
	if data == null:
		return

	if Input.is_action_just_pressed("reload"):
		weapon.start_reload()

	var wants_shoot := Input.is_action_pressed("shoot") if data.automatic else Input.is_action_just_pressed("shoot")
	if wants_shoot:
		_try_fire(weapon)


func _cycle_weapon(step: int) -> void:
	var count := _states.size()
	if count <= 1:
		return
	var current := get_current_weapon()
	if current != null:
		current.cancel_reload()
	_current_index = wrapi(_current_index + step, 0, count)
	var data := _states[_current_index].get_data()
	weapon_switched.emit(_current_index, data.display_name if data != null else "")


func _try_fire(weapon: WeaponState) -> void:
	var data := weapon.get_data()
	if data == null or not weapon.fire():
		return
	var camera := _player.get_camera()
	if camera == null:
		return
	var origin := camera.global_position
	var forward := -camera.global_transform.basis.z
	if forward.length_squared() < 0.0001:
		forward = Vector3.FORWARD
	forward = forward.normalized()
	var spread := data.spread_degrees * (AIM_SPREAD_MULTIPLIER if _aiming else 1.0)
	var muzzle := _get_muzzle_position(forward)
	var space := _player.get_world_3d().direct_space_state
	var pellets := maxi(data.pellets, 1)
	var any_hit := false
	var total_damage := 0.0
	var first_target: Object = null
	var tracer_end := origin + forward * data.max_range
	var tracer_hit := false
	var pellet_directions := PackedVector3Array()
	# Co-op: a client predicts tracers/hit markers locally but the host resolves
	# the authoritative damage from the submitted pellet directions. The host
	# and solo play resolve hits directly.
	var prediction_only := NetworkSession.is_client()

	for pellet: int in pellets:
		var dir := WeaponBallistics.spread_direction(forward, spread, _rng)
		pellet_directions.append(dir)
		var end := origin + dir * data.max_range
		var query := PhysicsRayQueryParameters3D.create(origin, end, HIT_MASK, [_player.get_rid()])
		var result := space.intersect_ray(query)
		if not result.is_empty():
			end = result["position"]
			var collider: Object = result["collider"]
			if collider != null and collider.has_method("receive_hit"):
				var damage := WeaponBallistics.compute_damage(data, origin.distance_to(end))
				var normal: Vector3 = result.get("normal", Vector3.UP)
				var applied := true
				if not prediction_only:
					applied = bool(collider.call("receive_hit", damage, end, normal, _player.global_position, true))
				if applied:
					any_hit = true
					total_damage += damage
					if first_target == null:
						first_target = collider
		if pellet == 0:
			tracer_end = end
			tracer_hit = not result.is_empty()

	_attack_pulse = ATTACK_PULSE
	_shots_fired += 1
	if any_hit:
		_shots_hit += 1
		_hit_marker = HIT_MARKER_DURATION
		hit_confirmed.emit(first_target, total_damage)
	_apply_recoil(data)
	shot_fired.emit(data.weapon_id)
	EventBus.gunshot_fired.emit(_player, muzzle, tracer_end, tracer_hit, GUNSHOT_LOUDNESS)
	if NetworkSession.is_client():
		NetworkSession.combat.submit_player_shot(data.weapon_id, origin, pellet_directions)
	elif NetworkSession.is_host():
		NetworkSession.combat.broadcast_player_shot_fx(1, muzzle, tracer_end, tracer_hit)


func _get_muzzle_position(forward: Vector3) -> Vector3:
	var right := forward.cross(Vector3.UP)
	if right.length_squared() < 0.0001:
		right = Vector3.RIGHT
	right = right.normalized()
	return _player.global_position + Vector3(0.0, 1.25, 0.0) + right * 0.28 + forward * 0.45


func _apply_recoil(data: WeaponData) -> void:
	var pitch_kick := deg_to_rad(data.recoil_pitch_degrees)
	var yaw_kick := deg_to_rad(_rng.randf_range(-data.recoil_yaw_degrees, data.recoil_yaw_degrees))
	_player.add_recoil(pitch_kick, yaw_kick)


# --- Read-only accessors (HUD, debug overlay, tests) ---------------------------

func get_current_weapon() -> WeaponState:
	if _states.is_empty():
		return null
	return _states[clampi(_current_index, 0, _states.size() - 1)]


func get_weapon_data() -> WeaponData:
	var weapon := get_current_weapon()
	return weapon.get_data() if weapon != null else null


func get_current_index() -> int:
	return _current_index


func get_weapon_count() -> int:
	return _states.size()


func get_weapon_state(index: int) -> WeaponState:
	if index < 0 or index >= _states.size():
		return null
	return _states[index]


func is_aiming() -> bool:
	return _aiming


func is_attacking() -> bool:
	return _attack_pulse > 0.0


func is_reloading() -> bool:
	var weapon := get_current_weapon()
	return weapon != null and weapon.is_reloading()


func get_magazine() -> int:
	var weapon := get_current_weapon()
	return weapon.get_magazine() if weapon != null else 0


func get_reserve() -> int:
	var weapon := get_current_weapon()
	return weapon.get_reserve() if weapon != null else 0


func get_reload_remaining() -> float:
	var weapon := get_current_weapon()
	return weapon.get_reload_remaining() if weapon != null else 0.0


func get_reload_progress() -> float:
	var weapon := get_current_weapon()
	return weapon.get_reload_progress() if weapon != null else 0.0


func get_hit_marker_alpha() -> float:
	return clampf(_hit_marker / HIT_MARKER_DURATION, 0.0, 1.0)


func get_spread_degrees() -> float:
	var data := get_weapon_data()
	if data == null:
		return 0.0
	return data.spread_degrees * (AIM_SPREAD_MULTIPLIER if _aiming else 1.0)


func get_shots_fired() -> int:
	return _shots_fired


func get_shots_hit() -> int:
	return _shots_hit


## Restores every weapon's magazine and reserve (player respawn).
func reset_loadout() -> void:
	for state: WeaponState in _states:
		state.resupply()
	_attack_pulse = 0.0
	_hit_marker = 0.0
	_aiming = false
	if _current_index != 0:
		_current_index = 0
		var data := _states[0].get_data()
		weapon_switched.emit(0, data.display_name if data != null else "")
