class_name HealthPool
extends RefCounted
## Pure hit-point pool with one-shot death signalling (players and enemies).
##
## No regeneration or respawn policy lives here: owners decide when to heal or
## reset. Damage clamps at zero and `died` fires only when health crosses from
## above zero to zero, so repeated hits on a dead pool are harmless.

signal damaged(amount: float, remaining: float)
signal healed(amount: float, remaining: float)
signal health_changed(current: float, maximum: float)
signal died()

var max_health: float = 100.0
var health: float = 100.0
var _dead: bool = false


func _init(maximum: float = 100.0) -> void:
	max_health = maxf(maximum, 0.0)
	health = max_health
	_dead = max_health <= 0.0


## Applies incoming damage and returns the amount actually removed.
## Zero/negative damage and hits on a dead pool are ignored.
func apply_damage(amount: float) -> float:
	if _dead or amount <= 0.0:
		return 0.0
	var applied := minf(amount, health)
	health = maxf(health - applied, 0.0)
	damaged.emit(applied, health)
	health_changed.emit(health, max_health)
	if health <= 0.0:
		_dead = true
		died.emit()
	return applied


## Restores health up to the maximum and returns the amount actually healed.
## A dead pool must be revived with [method reset] first.
func heal(amount: float) -> float:
	if _dead or amount <= 0.0:
		return 0.0
	var missing := max_health - health
	var applied := minf(amount, missing)
	if applied <= 0.0:
		return 0.0
	health += applied
	healed.emit(applied, health)
	health_changed.emit(health, max_health)
	return applied


## Replica-side setter: overwrites health from a replicated value (clamped to
## 0..max_health) without emitting damage/heal/died events. Emits only
## `health_changed` and only when the value actually differs. The dead flag
## follows zero health, so a replicated death disables further local damage.
func sync_health(value: float) -> void:
	var clamped := clampf(value, 0.0, max_health)
	if is_equal_approx(clamped, health):
		return
	health = clamped
	_dead = max_health <= 0.0 or health <= 0.0
	health_changed.emit(health, max_health)


## Restores full health and re-arms the one-shot death signal.
func reset() -> void:
	health = max_health
	_dead = max_health <= 0.0
	health_changed.emit(health, max_health)


func is_dead() -> bool:
	return _dead


func get_health() -> float:
	return health


func get_max_health() -> float:
	return max_health


## Health as 0..1; a pool with zero maximum health reads 0.
func get_ratio() -> float:
	if max_health <= 0.0:
		return 0.0
	return clampf(health / max_health, 0.0, 1.0)
