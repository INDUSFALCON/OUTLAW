class_name NetRules
extends RefCounted
## Pure rules for the Milestone 05 co-op networking prototype.
##
## Milestone 06 bumped the protocol for the wanted-level sync node.
## No scene-tree or transport dependencies, so slot assignment, name and
## address validation, spawn placement and shot validation are unit tested
## headlessly. [NetworkSession] and the sync nodes use these helpers on every
## peer so all peers agree on the same limits and spawn points.

## Host plus two clients (three-player co-op, GDD/TDD section 7).
const MAX_PLAYERS := 3
const DEFAULT_PORT := 27015
const DEFAULT_ADDRESS := "127.0.0.1"
## Bumped whenever the RPC layout changes; mismatched peers are rejected.
## 1: Milestone 05 co-op session; 2: Milestone 06 wanted sync node added.
const PROTOCOL_VERSION := 2
const MAX_NAME_LENGTH := 16
const DEFAULT_NAME := "OUTLAW"
const PORT_MIN := 1024
const PORT_MAX := 65535
const MAX_ADDRESS_LENGTH := 64

## Player state flags carried in the 20 Hz player snapshot.
const FLAG_DEAD := 1
const FLAG_DRIVING := 2
const FLAG_AIMING := 4
const FLAG_MOVING := 8
const FLAG_SPRINTING := 16

## One on-foot spawn per slot; slot 0 is the single-player start point. They
## sit on the south side of the range, clear of the parked car (x -5, z 10.5)
## and the central test corridor.
const SPAWN_POINTS: Array[Vector3] = [
	Vector3(0.0, 0.05, 16.0),
	Vector3(-2.6, 0.05, 17.0),
	Vector3(2.6, 0.05, 17.0),
]

## Snapshot cadence. Player and vehicle snapshots run at 20 Hz, guard
## snapshots at 10 Hz (the host owns their simulation).
const PLAYER_SYNC_INTERVAL := 0.05
const VEHICLE_SYNC_INTERVAL := 0.05
const ENEMY_SYNC_INTERVAL := 0.1
## Remote driving inputs expire after this long without a fresh packet.
const DRIVE_INPUT_TTL := 0.3
## Heartbeat for slow-changing state (encounter status, vehicle drivers) so a
## late joiner converges without a dedicated catch-up handshake.
const STATE_HEARTBEAT_INTERVAL := 0.5
## Upper bound on pellets a client may ask the host to resolve in one shot.
const MAX_PELLETS := 16
## Client shot origins further than this from the shooter's body are dropped.
const MAX_SHOT_ORIGIN_OFFSET := 6.0
## Incoming client shot directions must be at least this close to unit length.
const MIN_DIRECTION_LENGTH := 0.5


## Lowest free slot in [code]0..MAX_PLAYERS-1[/code], or -1 when the session
## is full. [param occupied] lists the slots already assigned in the roster.
static func next_free_slot(occupied: Array[int]) -> int:
	for slot: int in range(MAX_PLAYERS):
		if not occupied.has(slot):
			return slot
	return -1


## Trims control characters and whitespace, caps the length and falls back to
## [constant DEFAULT_NAME] so a blank or hostile name can never reach the HUD
## as empty text.
static func sanitize_player_name(raw: String) -> String:
	var cleaned := ""
	for i: int in raw.length():
		var code := raw.unicode_at(i)
		if code < 32 or code == 127:
			continue
		cleaned += raw[i]
	cleaned = cleaned.strip_edges()
	if cleaned.length() > MAX_NAME_LENGTH:
		cleaned = cleaned.substr(0, MAX_NAME_LENGTH).strip_edges()
	if cleaned.is_empty():
		return DEFAULT_NAME
	return cleaned


static func is_valid_port(port: int) -> bool:
	return port >= PORT_MIN and port <= PORT_MAX


## Parses the port text box: -1 when it is not an integer or out of range.
static func parse_port(text: String) -> int:
	var trimmed := text.strip_edges()
	if not trimmed.is_valid_int():
		return -1
	var port := trimmed.to_int()
	return port if is_valid_port(port) else -1


## Accepts hostnames and IPv4 literals (anything printable without spaces up
## to 64 characters); the transport reports unreachable addresses.
static func is_valid_address(raw: String) -> bool:
	var trimmed := raw.strip_edges()
	if trimmed.is_empty() or trimmed.length() > MAX_ADDRESS_LENGTH:
		return false
	for i: int in trimmed.length():
		var code := trimmed.unicode_at(i)
		if code <= 32 or code == 127:
			return false
	return true


## Spawn point for [param slot], clamped to the defined slots.
static func spawn_position(slot: int) -> Vector3:
	return SPAWN_POINTS[clampi(slot, 0, SPAWN_POINTS.size() - 1)]


static func spawn_transform(slot: int) -> Transform3D:
	return Transform3D(Basis.IDENTITY, spawn_position(slot))


## Packs the player state into the snapshot flag bits.
static func pack_flags(dead: bool, driving: bool, aiming: bool, moving: bool, sprinting: bool) -> int:
	var flags := 0
	if dead:
		flags |= FLAG_DEAD
	if driving:
		flags |= FLAG_DRIVING
	if aiming:
		flags |= FLAG_AIMING
	if moving:
		flags |= FLAG_MOVING
	if sprinting:
		flags |= FLAG_SPRINTING
	return flags


static func flags_has(flags: int, flag: int) -> bool:
	return (flags & flag) != 0


## Host-side validation of a client shot request: normalizes each direction,
## drops degenerate vectors and caps the count to the weapon's pellets (and
## [constant MAX_PELLETS]). Returns the directions the host will resolve.
static func clamp_pellet_directions(directions: PackedVector3Array, max_pellets: int) -> PackedVector3Array:
	var result := PackedVector3Array()
	var limit := mini(max_pellets, MAX_PELLETS)
	for direction: Vector3 in directions:
		if result.size() >= limit:
			break
		if direction.length() < MIN_DIRECTION_LENGTH or not direction.is_finite():
			continue
		result.append(direction.normalized())
	return result
