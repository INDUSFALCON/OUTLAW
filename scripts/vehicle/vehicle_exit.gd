class_name VehicleExit
extends RefCounted
## Pure exit-point selection for leaving a vehicle.
##
## Candidates are tried in a fixed order around the vehicle: driver-side door
## (left), passenger-side door (right), rear, front, then the roof as a last
## resort so the player is never placed inside solid geometry. The caller
## supplies an [param is_blocked] callable that tests a world position; keeping
## the search pure makes every branch unit testable without physics.
##
## Vehicle convention: the vehicle faces -Z, so local -X is its left side,
## +X its right side, +Z its rear and -Z its front.

const SIDES: Array[StringName] = [&"left", &"right", &"rear", &"front", &"roof"]
## Height above the vehicle root for the four ground-level exit candidates.
const GROUND_OFFSET := 0.15
## Height above the vehicle root for the roof fallback.
const ROOF_OFFSET := 2.35
## Door candidates sit slightly forward of centre, near the front seats.
const DOOR_Z_OFFSET := -0.2
const DEFAULT_MARGIN := 0.75


## Returns the exit candidates in priority order. Each entry is
## {"side": StringName, "position": Vector3} in world space.
static func candidates(vehicle_transform: Transform3D, half_extents: Vector3, margin: float = DEFAULT_MARGIN) -> Array[Dictionary]:
	var local_offsets: Array[Vector3] = [
		Vector3(-half_extents.x - margin, GROUND_OFFSET, DOOR_Z_OFFSET),
		Vector3(half_extents.x + margin, GROUND_OFFSET, DOOR_Z_OFFSET),
		Vector3(0.0, GROUND_OFFSET, half_extents.z + margin),
		Vector3(0.0, GROUND_OFFSET, -half_extents.z - margin),
		Vector3(0.0, ROOF_OFFSET, 0.0),
	]
	var result: Array[Dictionary] = []
	for i: int in SIDES.size():
		result.append({"side": SIDES[i], "position": vehicle_transform * local_offsets[i]})
	return result


## Picks the first unblocked candidate. Returns
## {"side": StringName, "position": Vector3, "found": bool}. When every
## candidate is blocked, found is false and the roof candidate is returned so
## the caller still has a safe best-effort placement.
static func pick(vehicle_transform: Transform3D, half_extents: Vector3, is_blocked: Callable, margin: float = DEFAULT_MARGIN) -> Dictionary:
	var options := candidates(vehicle_transform, half_extents, margin)
	for option: Dictionary in options:
		var position: Vector3 = option["position"]
		if not bool(is_blocked.call(position)):
			return {"side": option["side"], "position": position, "found": true}
	var roof: Dictionary = options[options.size() - 1]
	return {"side": roof["side"], "position": roof["position"], "found": false}
