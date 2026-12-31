class_name WeaponBallistics
extends RefCounted
## Pure hitscan helpers: deterministic pellet spread and range damage falloff.
##
## [PlayerCombat] and [EnemyController] call these with their own seeded
## [RandomNumberGenerator] so tests can reproduce exact shot patterns.

## Random direction inside a cone of [param spread_degrees] half-angle around
## [param forward]. The distribution is uniform over the cone's solid angle
## projection (sqrt on the radius keeps pellets from clustering at the centre).
static func spread_direction(forward: Vector3, spread_degrees: float, rng: RandomNumberGenerator) -> Vector3:
	var base := forward.normalized()
	if base.length_squared() < 0.5 or spread_degrees <= 0.0:
		return base if base.length_squared() > 0.5 else Vector3.FORWARD
	var up := Vector3.UP if absf(base.dot(Vector3.UP)) < 0.95 else Vector3.RIGHT
	var right := base.cross(up).normalized()
	var true_up := right.cross(base).normalized()
	var max_radius := tan(deg_to_rad(spread_degrees))
	var angle := rng.randf_range(0.0, TAU)
	var radius := sqrt(rng.randf()) * max_radius
	var offset := right * (cos(angle) * radius) + true_up * (sin(angle) * radius)
	return (base + offset).normalized()


## Damage of one pellet at [param distance]: full damage up to `falloff_start`,
## linear falloff down to `damage * min_damage_ratio` at `falloff_end`, then
## clamped at that minimum.
static func compute_damage(data: WeaponData, distance: float) -> float:
	if data == null:
		return 0.0
	if distance <= data.falloff_start:
		return data.damage
	if data.falloff_end <= data.falloff_start:
		return data.damage * data.min_damage_ratio
	var t := clampf((distance - data.falloff_start) / (data.falloff_end - data.falloff_start), 0.0, 1.0)
	return data.damage * lerpf(1.0, data.min_damage_ratio, t)
