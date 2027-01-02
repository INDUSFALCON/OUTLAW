class_name WantedState
extends RefCounted
## Pure "Heat" wanted-level rules for the Milestone 06 police-response
## prototype. No scene-tree or transport dependencies, so the crime table,
## star thresholds, dispatch targets, grace period and decay are unit tested
## headlessly.
##
## Heat runs from 0 to [constant MAX_HEAT] and maps to 0-[constant MAX_STARS]
## stars (one star per [constant HEAT_PER_STAR] heat, rounded up). A robbery is
## the only crime that starts a wanted level; while wanted, player gunfire,
## guard kills and police kills add heat. After a quiet grace period the heat
## decays until it reaches zero, which clears the wanted level (evade).

signal changed(stars: int, heat: float)
signal stars_changed(stars: int)
signal crime_committed(kind: StringName, added: float, heat: float)
signal wanted_cleared()

const MAX_HEAT := 100.0
const MAX_STARS := 5
const HEAT_PER_STAR := 20.0

## Crime kinds and the heat each adds.
const KIND_ROBBERY := &"robbery"
const KIND_GUNSHOT := &"gunshot"
const KIND_GUARD_KILL := &"guard_kill"
const KIND_POLICE_KILL := &"police_kill"

const ROBBERY_HEAT := 40.0
const GUNSHOT_HEAT := 8.0
const GUARD_KILL_HEAT := 20.0
const POLICE_KILL_HEAT := 25.0

## Rapid semi/auto fire only counts once per cooldown window.
const GUNSHOT_COOLDOWN := 0.35
## Seconds after the last crime before heat starts falling.
const DECAY_GRACE := 5.0
## Heat points lost per second once the grace period has elapsed.
const DECAY_RATE := 8.0
## Officers dispatched per wanted star (2 stars = 4 officers).
const OFFICERS_PER_STAR := 2

var _heat: float = 0.0
var _grace_remaining: float = 0.0
var _gunshot_cooldown: float = 0.0
## Client-side replica: no local crime or decay, host snapshots set the heat.
var _replica: bool = false


# --- Queries ---------------------------------------------------------------------

func get_heat() -> float:
	return _heat


func get_heat_ratio() -> float:
	return _heat / MAX_HEAT


func is_wanted() -> bool:
	return _heat > 0.0


func get_stars() -> int:
	if _heat <= 0.0:
		return 0
	return mini(int(ceilf(_heat / HEAT_PER_STAR)), MAX_STARS)


func get_officer_target() -> int:
	return get_stars() * OFFICERS_PER_STAR


func get_grace_remaining() -> float:
	return _grace_remaining


func get_gunshot_cooldown() -> float:
	return _gunshot_cooldown


func is_replica() -> bool:
	return _replica


## ASCII star meter plus count, e.g. "WANTED [##---] 2/5".
func get_wanted_text() -> String:
	return "WANTED [%s] %d/%d" % [get_stars_bar(), get_stars(), MAX_STARS]


func get_stars_bar() -> String:
	var stars := get_stars()
	return "#".repeat(stars) + "-".repeat(MAX_STARS - stars)


# --- Mutations (authoritative peers) ---------------------------------------------

## Registers [param kind] and returns true when the crime added heat. A robbery
## always starts (or escalates) the wanted level; every other crime only
## counts while already wanted. Gunshots respect [constant GUNSHOT_COOLDOWN].
func commit_crime(kind: StringName) -> bool:
	if _replica:
		return false
	var amount := 0.0
	match kind:
		KIND_ROBBERY:
			amount = ROBBERY_HEAT
		KIND_GUNSHOT:
			if not is_wanted() or _gunshot_cooldown > 0.0:
				return false
			amount = GUNSHOT_HEAT
			_gunshot_cooldown = GUNSHOT_COOLDOWN
		KIND_GUARD_KILL:
			if not is_wanted():
				return false
			amount = GUARD_KILL_HEAT
		KIND_POLICE_KILL:
			if not is_wanted():
				return false
			amount = POLICE_KILL_HEAT
		_:
			return false
	var previous_heat := _heat
	var previous_stars := get_stars()
	_heat = clampf(_heat + amount, 0.0, MAX_HEAT)
	_grace_remaining = DECAY_GRACE
	crime_committed.emit(kind, _heat - previous_heat, _heat)
	_emit_changed(previous_stars)
	return true


## Advances cooldowns, the decay grace period and heat decay. Authoritative
## peers call this once per physics tick with the frame delta.
func tick(delta: float) -> void:
	if _replica or delta <= 0.0:
		return
	if _gunshot_cooldown > 0.0:
		_gunshot_cooldown = maxf(_gunshot_cooldown - delta, 0.0)
	if not is_wanted():
		return
	if _grace_remaining > 0.0:
		_grace_remaining = maxf(_grace_remaining - delta, 0.0)
		return
	var previous_stars := get_stars()
	_heat = maxf(_heat - DECAY_RATE * delta, 0.0)
	if _heat <= 0.0:
		_heat = 0.0
		_grace_remaining = 0.0
		_gunshot_cooldown = 0.0
		_emit_changed(previous_stars)
		wanted_cleared.emit()
		return
	_emit_changed(previous_stars)


## Immediately clears the wanted level (busted, death, host reset).
func clear_wanted() -> void:
	if _replica:
		return
	if not is_wanted():
		_heat = 0.0
		_grace_remaining = 0.0
		_gunshot_cooldown = 0.0
		return
	var previous_stars := get_stars()
	_heat = 0.0
	_grace_remaining = 0.0
	_gunshot_cooldown = 0.0
	_emit_changed(previous_stars)
	wanted_cleared.emit()


## Marks this instance as a client replica driven by host snapshots.
func set_replica(enabled: bool) -> void:
	_replica = enabled
	if enabled:
		_grace_remaining = 0.0
		_gunshot_cooldown = 0.0


## Client: applies the host's authoritative heat value without local decay.
func apply_remote_heat(heat: float) -> void:
	if not is_finite(heat):
		return
	var clamped := clampf(heat, 0.0, MAX_HEAT)
	if is_equal_approx(clamped, _heat):
		return
	var was_wanted := is_wanted()
	var previous_stars := get_stars()
	_heat = clamped
	_emit_changed(previous_stars)
	if was_wanted and not is_wanted():
		wanted_cleared.emit()


func _emit_changed(previous_stars: int) -> void:
	var stars := get_stars()
	changed.emit(stars, _heat)
	if stars != previous_stars:
		stars_changed.emit(stars)
