extends Node
## Lightweight, game-wide event hub (see docs/ARCHITECTURE.md).
##
## Use this only for events that genuinely cross system boundaries. Direct
## parent/child signals are preferred for local communication. Keep the list
## of signals here small and documented.

## Emitted by a player after it has entered the scene tree and is ready.
signal player_spawned(player: Node3D)

## Emitted by a player just before it leaves the scene tree.
signal player_removed(player: Node3D)

## Emitted by the application when the pause state changes.
signal game_paused(paused: bool)

## Emitted whenever a firearm fires, whether by the player or an NPC.
## [param shooter] fired from [param origin] toward [param end]; [param hit]
## tells tracer effects whether the ray struck something. [param loudness] is
## the radius in metres that AI hearing can perceive the shot from.
## AI listens to this shared event instead of scanning the world (GDD 8.3);
## CombatFx listens to draw tracers.
signal gunshot_fired(shooter: Node3D, origin: Vector3, end: Vector3, hit: bool, loudness: float)
