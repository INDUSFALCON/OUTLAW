class_name WeaponState
extends RefCounted
## Pure ammunition, reload and fire-rate state for one equipped weapon.
##
## Contains no scene-tree or input code so it can be unit tested headlessly.
## [PlayerCombat] owns one instance per carried weapon and feeds it `tick()`
## every physics step.

signal fired(ammo_left: int, reserve_left: int)
signal dry_fired()
signal reload_started(duration: float)
signal reload_finished(rounds_loaded: int)
signal reload_cancelled()
signal ammo_changed(magazine: int, reserve: int)

var _data: WeaponData
var _magazine: int = 0
var _reserve: int = 0
var _cooldown: float = 0.0
var _reloading: bool = false
var _reload_remaining: float = 0.0


func _init(data: WeaponData = null) -> void:
	if data != null:
		configure(data)


## Binds this state to a weapon resource and fills magazine and reserve.
func configure(data: WeaponData) -> void:
	_data = data
	_magazine = maxi(data.magazine_size, 0)
	_reserve = clampi(data.starting_reserve, 0, maxi(data.max_reserve, 0))
	_cooldown = 0.0
	_reloading = false
	_reload_remaining = 0.0
	ammo_changed.emit(_magazine, _reserve)


func get_data() -> WeaponData:
	return _data


func get_magazine() -> int:
	return _magazine


func get_reserve() -> int:
	return _reserve


func is_reloading() -> bool:
	return _reloading


## Seconds left in the current reload, or 0 when not reloading.
func get_reload_remaining() -> float:
	return _reload_remaining if _reloading else 0.0


## Reload progress in 0..1 (0 when not reloading).
func get_reload_progress() -> float:
	if not _reloading or _data == null or _data.reload_time <= 0.0:
		return 0.0
	return clampf(1.0 - _reload_remaining / _data.reload_time, 0.0, 1.0)


## True while a trigger pull would be accepted (ignores trigger mode).
func can_fire() -> bool:
	return (
		_data != null
		and not _reloading
		and _cooldown <= 0.0
		and _magazine > 0
	)


## Consumes one round if allowed and starts the fire-rate cooldown.
func fire() -> bool:
	if _data == null:
		return false
	if not can_fire():
		if not _reloading and _cooldown <= 0.0 and _magazine <= 0:
			dry_fired.emit()
		return false
	_magazine -= 1
	_cooldown = 1.0 / maxf(_data.fire_rate, 0.01)
	fired.emit(_magazine, _reserve)
	ammo_changed.emit(_magazine, _reserve)
	return true


## Starts a reload. Fails while already reloading, with a full magazine or
## with no reserve ammunition.
func start_reload() -> bool:
	if _data == null or _reloading:
		return false
	if _magazine >= _data.magazine_size or _reserve <= 0:
		return false
	if _data.reload_time <= 0.0:
		_finish_reload()
		return true
	_reloading = true
	_reload_remaining = _data.reload_time
	reload_started.emit(_reload_remaining)
	return true


## Aborts an in-progress reload without moving any rounds.
func cancel_reload() -> void:
	if not _reloading:
		return
	_reloading = false
	_reload_remaining = 0.0
	reload_cancelled.emit()


## Advances cooldown and reload timers. Call once per physics tick.
func tick(delta: float) -> void:
	if delta <= 0.0:
		return
	_cooldown = maxf(_cooldown - delta, 0.0)
	if not _reloading:
		return
	# Small epsilon so a reload split into 0.1 s ticks cannot overshoot the
	# duration by a floating-point sliver and skip the final tick.
	_reload_remaining = maxf(_reload_remaining - delta, 0.0)
	if _reload_remaining <= 0.000001:
		_finish_reload()


## Restores full magazine and reserve (used on respawn / resupply).
func resupply() -> void:
	if _data == null:
		return
	_reloading = false
	_reload_remaining = 0.0
	_magazine = maxi(_data.magazine_size, 0)
	_reserve = clampi(_data.max_reserve, 0, maxi(_data.max_reserve, 0))
	_ammo_changed()


func _finish_reload() -> void:
	_reloading = false
	_reload_remaining = 0.0
	var missing := maxi(_data.magazine_size - _magazine, 0)
	var rounds := mini(missing, _reserve)
	_magazine += rounds
	_reserve -= rounds
	reload_finished.emit(rounds)
	_ammo_changed()


func _ammo_changed() -> void:
	ammo_changed.emit(_magazine, _reserve)
