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
