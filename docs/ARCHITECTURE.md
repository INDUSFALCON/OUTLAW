# Architecture

Status: **v0.5.0** (Milestone 01 foundation + Milestone 02 player-controller core + Milestone 03 vehicle driving
prototype + Milestone 04 combat prototype + Milestone 05 three-player LAN co-op networking prototype + Milestone 06
wanted level and police response prototype, "Heat").
This document describes what exists in the repository today. Future systems are listed only where they define an
extension point or a boundary.

> **Milestone 06 scope note:** the referenced `PROJECT_OUTLAW_GDD_TDD_v1.md` and `PROJECT_OUTLAW_MASTER_PROMPT_v1.md`
> are not present in the repository and no Milestone 06 specification answer was received, so v0.5.0 implements a
> designed **wanted-level and police-response prototype** (sections 6.8 and 7.8) with its limits stated explicitly;
> it does not claim to match an unseen Milestone 06 spec. The v0.4.0 co-op prototype scope note (section 7) still
> applies to the networking layer.

> **Platform direction (2026-12-29): native PC (Windows x86_64) only.** v0.1.0 was built browser-first; the developer
> has retired the browser-first approach and the web export. This supersedes the browser-first parts of the GDD/TDD and
> master prompt. Web-specific pieces that already exist (the `Web` export preset, `GameManager.is_web`, the inline
> loading branch in `Main`, `tools/serve_web.mjs`) are **unmaintained legacy**: they remain in code until a deliberate
> cleanup removes them, and no new feature may depend on them.

## 1. Principles

- **Native PC (Windows x86_64) is the only supported target.** Features must work in the Windows Desktop export on the
  Compatibility renderer. Worker threads, GDExtension and desktop-only APIs are allowed when justified; paid services
  still need approval. Legacy web code paths must not be extended.
- **Small, explicit, testable pieces.** Pure logic lives in plain `RefCounted` classes (`PlayerStateMachine`,
  `VehicleDamage`, `VehicleExit`, `TrafficPathFollower`, `WeaponState`, `HealthPool`, `WeaponBallistics`,
  `EnemyStateMachine`, `NetRules`, `WantedState`) so it can be unit tested headlessly. Scene-bound scripts gather
  input and present results.
- **One owner per concern.** The application root owns screen flow and pause state; `GameManager` stores the
  high-level state and platform facts; `NetworkSession` owns the co-op session/roster; scenes emit intent signals
  instead of calling each other. A vehicle owns its own driving, damage and driver lifecycle; the player owns where
  the driver sits and where they step out, plus its health and combat; each guard owns its perception and state
  execution, and `CombatEncounter` owns only the yard-level lifecycle; `WantedDirector` owns the wanted level,
  police dispatch and the BUSTED/evade rules on solo and the co-op host. In co-op the host is authoritative for
  guards, vehicles, the encounter, the wanted level, police AI and hit resolution; each peer owns its own player's
  locomotion, ammo and health (section 7).
- **Data-driven tuning.** Every handling and durability number for a vehicle archetype lives in a `VehicleData`
  resource, and every damage, spread, magazine, reload and recoil number for a firearm lives in a `WeaponData`
  resource, so new vehicles and weapons are authored as data plus (for vehicles) a scene rather than new code.
- **Build the technology before the city.** v0.5.0 deliberately ships one blockout range, one character, one
  drivable sedan, one traffic car, one combat yard with three guards, three firearms, a LAN session for up to three
  players, one robbable Quick Cash kiosk and a prototype wanted level with dispatched police officers. Systems are
  added as isolated prototypes when they have tests and a place in the frame budget.

## 2. Engine configuration

| Setting | Value | Why |
| --- | --- | --- |
| Engine | Godot 4.8-stable (pinned) | GDD/TDD section 12.1: pin one stable 4.x release |
| Language | GDScript only (typed) | One language for the whole project; no C# |
| Renderer | `gl_compatibility` (desktop and mobile) | GDD/TDD section 12.2 restrictions and low-end target hardware; kept unchanged after the native-PC-only decision |
| Physics | Godot Physics, 60 Hz | GDD/TDD section 12.1 |
| Viewport | 1920x1080, window override 1280x720, stretch `canvas_items`, aspect `expand` | 1080p target with a comfortable desktop window |
| Texture import | S3TC/BPTC VRAM compression enabled | Desktop export texture format |
| Shadows | Atlas size 2048 for directional and positional lights | Limited dynamic shadows; one shadowed sun in the test range |
| Application version | `0.5.0` | Shown in the main-menu footer and used by the Windows export preset |
| Autoloads | `GameManager`, `EventBus`, `NetworkSession` | State/platform facts, cross-system events, co-op session/roster (section 7) |

`project.godot` is saved by the editor. Prefer changing settings in the editor UI; if hand-editing is unavoidable,
keep diffs minimal and verify with the automated checks.

### Physics layers

| Layer | Bit value | Name | Used by |
| --- | --- | --- | --- |
| 1 | 1 | `world` | Static level geometry (`StaticBody3D` with mask 0), both camera spring arms (mask 1), the traffic obstacle ray (mask 19), guard vision ray (mask 1) |
| 2 | 2 | `player` | Local player `CharacterBody3D` (layer 2, **mask 25 = world + npc + vehicle**, set in `player.tscn`); collision shape disabled while driving, dead or for two physics ticks after exiting. Remote co-op proxies are also layer 2 but **mask 0** (`configure_remote`), so they are seen by guard vision/shots without colliding with cars or the world. Enemy shots hit mask 3 (world + player) |
| 3 | 4 | `interactable` | Reserved; no objects yet |
| 4 | 8 | `npc` | `EnemyController` guards and police officers (`CharacterBody3D`, layer 8, mask 3 = world + player); the player's hitscan shots hit mask 9 (world + npc). Guards join group `enemies`, police officers join group `police` (`is_police = true`) |
| 5 | 16 | `vehicle` | `VehicleBody3D` (`VehicleController`, layer 16, **mask 17 = world + vehicle**); both sedans in the test range. Players always collide with cars through the player mask 25; remote proxies (mask 0) deliberately do not |
| 6-8 | 32/64/128 | `hitbox`, `trigger`, `prop` | Reserved; no objects yet |

The exit-placement shape query uses `EXIT_BLOCK_MASK = 17` (world + vehicle) and excludes the vehicle being left. The
traffic obstacle ray keeps its own mask 19 (world + player + vehicle). Guard line-of-sight rays test layer 1 only and
exclude the guard itself, so guards do not block each other's view; each candidate player is tested analytically
(range, vision cone, close-awareness radius).

## 3. Runtime structure

Autoloads are created before the main scene:

- **`GameManager`** (`scripts/systems/game_manager.gd`): `state` (`enum State { BOOT, MAIN_MENU, LOADING, PLAYING, PAUSED }`),
  `is_web` (cached `OS.has_feature("web")`; always false on native PC, kept for the legacy web export),
  `set_state()` (ignores repeats, emits `state_changed(previous, current)`),
  `is_in_gameplay()`, `capture_mouse()`, `release_mouse()`.
- **`EventBus`** (`scripts/systems/event_bus.gd`): global signals for events that genuinely cross system boundaries:
  `player_spawned(player)`, `player_removed(player)`, `game_paused(paused)` and `gunshot_fired(shooter, origin, end,
  hit, loudness)`. Keep this list small; prefer direct parent/child signals for local communication. `gunshot_fired` is
  emitted by both `PlayerCombat` and `EnemyController`; guards and the host's `WantedDirector` listen to it for
  hearing and gunfire heat (GDD/TDD section 8.3, no per-NPC world scanning) and `CombatFx` listens to draw tracers.
  On a co-op client the guard replicas are not connected to it and guard-shot FX arrive from the host over
  `CombatSync`; police replicas get their tracer events from `WantedSync`.
- **`NetworkSession`** (`scripts/multiplayer/network_session.gd`, `PROCESS_MODE_ALWAYS`): LAN co-op session lifecycle
  and roster; creates and owns the four child sync nodes `Players` (`PlayerSync`), `Vehicles` (`VehicleSync`),
  `Combat` (`CombatSync`) and `Wanted` (`WantedSync`). It stays `OFFLINE` and touches nothing in solo play; see
  section 7.

Main scene (`scenes/application/main.tscn`, root script `scripts/application/main.gd`):

```text
Main (Node, PROCESS_MODE_ALWAYS)
├── WorldRoot (Node3D, PROCESS_MODE_PAUSABLE set in _ready)
│   └── <current gameplay world>        instanced at runtime from a PackedScene
├── HUD (CanvasLayer, Hud)              read-only view: location/objective/co-op/wanted line, combat + vehicle panels, crosshair, enter/rob prompts, BUSTED banner
├── MainMenu (CanvasLayer)              solo Play, co-op panel (callsign/address/port, HOST/JOIN, status), Quit (hidden only on legacy web), version label
├── PauseMenu (CanvasLayer)             Resume, Quit to menu
├── DebugOverlay (CanvasLayer)          F3 telemetry panel (refreshes 4x per second, works while paused)
└── LoadingScreen (CanvasLayer)         progress bar + status/error label
```

Autoload nodes appear before `Main` in the tree; `NetworkSession`'s children are always present
(`NetworkSession/Players`, `/Vehicles`, `/Combat`, `/Wanted`) so every peer resolves the same RPC paths.

The UI scenes are passive views: they emit intent signals (`play_pressed`, `resume_pressed`, `quit_to_menu_pressed`, ...)
and expose `open()` / `close()` (or `set_enabled()`). `Hud` only polls state. Only `Main` changes application state.

### 3.1 Screen flow and application state

```text
BOOT -> MAIN_MENU -> LOADING -> PLAYING <-> PAUSED
                        |          |
                        |          +-- quit to menu --> MAIN_MENU
                        +-- failure after 2.5 s error display --> MAIN_MENU
```

- `Main._ready()` enters `MAIN_MENU`, shows the menu and focuses Play. It also connects
  `NetworkSession.session_started`, `join_failed` and `session_ended`.
- **Play** -> `_on_play_pressed()` -> `_start_gameplay("test_range")` -> `_begin_loading(scene_path, title, synchronous)`.
  Solo play is ignored while a co-op host/join is already in progress or online.
- **Host co-op** -> `_on_host_pressed(address, port, name)` -> `NetworkSession.host_game(port, name, "test_range")`,
  disables the co-op controls, shows `HOSTING on port <n> — waiting for up to 2 players...` and starts the same
  loading path. If ENet cannot open the port, the menu shows `HOST FAILED — could not open port <n> (error <err>).`
- **Join co-op** -> `_on_join_pressed(address, port, name)` -> `NetworkSession.join_game(...)`, shows
  `Connecting to <addr>:<port>...` and waits on the menu. `session_started(world_key, slot)` loads the host's world
  key (unknown key: ends the session and reports `JOIN FAILED — host chose an unknown world '<key>'.`);
  `join_failed(reason)` re-enables the controls and shows `JOIN FAILED — <reason>`.
- **Session ended** (`_on_network_session_ended(reason)`): if in gameplay/loading, returns to the main menu (which
  also tears the world down); a non-empty reason is displayed in red on the menu status line.
- **Loading** sets `GameManager.state = LOADING`, hides other UI and shows the loading screen.
- **Finish** (`_finish_loading`) clears `WorldRoot`, instances the world with `PROCESS_MODE_PAUSABLE`, enters `PLAYING`,
  shows the HUD and requests pointer capture. When `NetworkSession.is_online()` it then calls
  `NetworkSession.attach_world(world)`; on the host this also sends `_start_session` to every already-connected
  roster client.
- **Pause** (`_input` on the `pause` action: `Esc` or `P` natively): only in `PLAYING`; pauses the local scene tree,
  enters `PAUSED`, shows the pause menu, releases the mouse and emits `EventBus.game_paused(true)`. **In co-op the
  pause is local only** (section 7.7): pausing a peer freezes only that peer's own scene tree; the host and other
  clients keep simulating.
- **Resume**: only in `PAUSED`; unpauses, hides the pause menu, enters `PLAYING`, recaptures the mouse.
- **Quit to menu**: unpauses, hides gameplay UI, frees the world (after `NetworkSession.detach_world()`), releases the
  mouse, enters `MAIN_MENU`, and calls `NetworkSession.end_session()` (which notifies clients on a host).
- **Quit** (desktop only): ends any session, then `get_tree().quit()`.
- **Failure**: `_fail_loading(message)` logs the error; in a session it ends the session (which routes through
  `_on_network_session_ended` back to the menu and shows the message as the menu status); in solo it shows the error
  on the loading screen and after 2.5 s returns to the main menu (if still in `LOADING`).

`Main` runs with `PROCESS_MODE_ALWAYS` and the world subtree with `PROCESS_MODE_PAUSABLE`, so `get_tree().paused = true`
freezes the local gameplay subtree (including both vehicles, the traffic autopilot, the chase camera, combat, guard
AI and tracer effects) and the debug overlay explicitly keeps running (`PROCESS_MODE_ALWAYS`). Input handling in
`Main._input` is disabled while a load is in progress. `NetworkSession` and its sync children inherit
`PROCESS_MODE_ALWAYS` from the autoload, so join timeouts, rejection kicks, RPCs and sync ticks keep being serviced
while the local tree is paused; the paused peer's world itself stays frozen (local-only pause, section 7.7).

### 3.2 Loading strategy (desktop threaded; legacy inline fallback)

| Build | Path | Mechanism |
| --- | --- | --- |
| Native PC (Windows Desktop, all supported builds) | threaded | `ResourceLoader.load_threaded_request()`, progress polled in `Main._process()` until `THREAD_LOAD_LOADED`, then `load_threaded_get()` |
| Legacy: Web preset (`variant/thread_support=false`) | inline | waits two process frames so the loading screen draws, then `ResourceLoader.load()` on the main thread |

`_on_play_pressed()` selects the path with `GameManager.is_web and not OS.has_feature("threads")`. On the supported
Windows target `GameManager.is_web` is always false, so gameplay always loads through the threaded path; the inline
branch exists only for the retired single-threaded web export.

Two rules keep this safe:

1. `_threaded_load_active` is true **only** while a threaded request is outstanding. `_process()` never polls a path
   that was not requested (an unrequested path reports `THREAD_LOAD_INVALID_RESOURCE`, which broke the legacy
   single-threaded web flow during development; the inline path is still covered by the smoke test so the legacy code
   does not rot silently).
2. `_is_loading` guards re-entrancy. A failure sets both flags before returning to the menu.

Gameplay worlds are registered in `Main.GAMEPLAY_SCENES`:

```gdscript
const GAMEPLAY_SCENES := {
    "test_range": {"path": "res://scenes/world/test_range.tscn", "title": "Test Range"},
}
```

A new world is a `PackedScene` whose nodes work under `PROCESS_MODE_PAUSABLE`. Gameplay logic that pauses with the tree
must not set `PROCESS_MODE_ALWAYS` on gameplay nodes. Co-op loads the same registered world key on every peer; the
host loads it immediately on hosting and each accepted client loads it on `session_started` (its own load finishes
independently of the host's).

### 3.3 Mouse capture policy

- `GameManager.capture_mouse()` / `release_mouse()` wrap `Input.mouse_mode`.
- Natively, capture succeeds whenever the game requests it: entering gameplay captures the mouse, pausing and returning
  to menus releases it, and resuming captures it again.
- Mouse-look is event driven in `PlayerController._unhandled_input` (on foot) and `VehicleCamera._unhandled_input`
  (while driving) and only applied while `Input.mouse_mode == Input.MOUSE_MODE_CAPTURED`.
- Legacy web note: browsers only grant pointer lock from a user gesture, so `PlayerController` also re-requests capture
  on a left click on the game view while `PLAYING` if the mouse is not captured. On native PC that branch is effectively
  dead code kept for the legacy export.

## 4. Player

Scene: `scenes/player/player.tscn` (root `CharacterBody3D`, layer 2, **mask 25 = world + npc + vehicle**, script
`scripts/player/player_controller.gd`).

```text
Player (CharacterBody3D, layer 2, mask 25 = world + npc + vehicle, floor_max_angle 46 deg)
├── CollisionShape3D     CapsuleShape3D radius 0.35 m, height 1.8 m, centred at y = 0.9
├── Visual               Placeholder figure built from primitives (all original/project-owned)
│   ├── Torso, Head, Visor
│   └── ArmLeft, ArmRight, LegLeft, LegRight     (facing -Z, Godot forward)
├── CameraPivot (Node3D, y = 1.55)      yaw; position shifts along the camera right vector while aiming
│   └── SpringArm3D (length 4.6 m, margin 0.15, mask 1 = world; aim 2.6 m)
│       └── Camera3D (FOV 70, far 400; aim FOV 58)
├── Combat (Node, script PlayerCombat)  aim/fire/reload/weapon switch, camera-centre hitscan
└── (script) PlayerController
```

The scene's `Player` node is always the **local** player, driven by local input (solo, host or client). Other peers
are separate copies of the same scene created at runtime by `PlayerSync` named `RemotePlayer_<peer_id>` and put in
**remote mode** through `configure_remote(peer_id)` before entering the tree: `collision_mask = 0` (layer 2 stays so
guard vision/shots still see them), no input/camera/health ownership, the on-foot camera is released and `PlayerCombat`
is inert. In remote mode `PlayerController` runs `_physics_process_remote()` only: the body glides toward the last
replicated snapshot (`apply_remote_state`: position, velocity, visual yaw, state flags, vehicle index, health) at an
18/s exponential rate, snaps when farther than 8 m or while driving, hides `Visual` and disables the capsule while
driving, shows the tipped-over pose while dead, and mirrors the replicated flags into its `PlayerStateMachine`.
`apply_damage()` on a proxy never changes local health; it routes the amount to the owning client through
`PlayerSync.route_damage_to_owner()` (section 7.5). When a client drives, the host confirms the seat and the hidden
local player enters `_network_driving` (`begin_network_drive(vehicle)`): it rides the vehicle's seat anchor each tick
and reports `DRIVING`, while the host-driven car remains authoritative; `end_network_drive(exit_position)` places it
at the host-chosen exit spot with the normal two-tick collision delay. `apply_network_spawn(point)` moves the local
player to its slot spawn once when the world attaches. See section 7.

Milestone 06 additions on the local player: the `rob` action calls `_try_rob_kiosk()` (section 4.4) and
`apply_busted()` (section 4.5) applies the director's arrest. Neither has any effect on a remote proxy
(`apply_busted()` returns immediately on proxies; `_try_rob_kiosk()` only runs for the local player's input).

### 4.1 Movement model

| Constant | Value | Meaning |
| --- | --- | --- |
| `WALK_SPEED` | 4.5 m/s | target horizontal speed without sprint |
| `SPRINT_SPEED` | 7.5 m/s | target horizontal speed with sprint + move input |
| `GROUND_ACCELERATION` / `GROUND_DECELERATION` | 45 / 55 m/s^2 | horizontal acceleration and braking on the floor |
| `AIR_ACCELERATION` / `AIR_DECELERATION` | 12 / 6 m/s^2 | reduced air control |
| `GRAVITY` / `MAX_FALL_SPEED` | 22 m/s^2 / 45 m/s | fall acceleration and terminal speed |
| `JUMP_VELOCITY` | 7.0 m/s | instant upward velocity on jump when on the floor |
| `TURN_SPEED` | 12 | exponential smoothing rate for visual yaw toward movement direction |

Each physics tick (`_physics_process`):

1. Re-enable the capsule if the post-exit delay has elapsed (see 4.4).
2. If dead, tick the respawn timer and return (no movement, no vehicle interaction, combat stays inert). On expiry
   `_respawn()` restores the player at the start point with 100 hp; the capsule is re-enabled two ticks later.
3. If driving a valid vehicle, ride the seat anchor (position = `vehicle.get_driver_seat_world()`, zero velocity,
   report `DRIVING`) and return. If the vehicle vanished, fall out to a ground-level exit.
4. Account for damage-regen delay and, after `REGEN_DELAY` (4 s) without damage, heal `REGEN_RATE * delta` (8 hp/s)
   up to the maximum.
5. Build `input_vector` from `move_left/right/forward/back`.
6. Convert it to a world direction relative to camera yaw (pivot Y rotation), flattened to the XZ plane.
7. Choose target speed: `AIM_SPEED` (2.6 m/s) while aiming (aim overrides sprint), else sprint when `sprint` is held
   together with move input, else walk.
8. Vertical motion: jump if `jump` was just pressed on the floor; zero downward drift on the floor; otherwise apply gravity.
9. Horizontal motion: accelerate toward target velocity, or brake toward zero when there is no input.
10. `move_and_slide()`.
11. Rotate `Visual` toward the movement direction; the body itself never rotates, so the camera stays independent.
12. Feed the post-move snapshot to `PlayerStateMachine.update(...)` with the combat flags (`is_dead`, `is_reloading`,
    `is_attacking`, `is_aiming`).
13. Refresh the nearby-vehicle candidate (`_find_nearby_vehicle()`); the camera update (`_process`) blends the aim view.

Co-op additions to this path (all no-ops in solo): while a client rides a host-confirmed car (`_network_driving`) step 3
rides that car's seat anchor as a hidden passenger; `apply_network_spawn()` runs once at `attach_world()` to move the
local player to the slot's `NetRules.SPAWN_POINTS` entry (slot 0 is the scene start point); damage routed from the host
calls the normal local `apply_damage()` so regeneration, death and respawn (at the slot spawn) behave identically.
Remote proxies skip this whole path and run `_physics_process_remote()` instead.

### 4.2 State machine

`scripts/player/player_state_machine.gd` (`class_name PlayerStateMachine`, extends `RefCounted`) is a pure evaluator with
no scene-tree dependencies:

| Condition (checked top to bottom; first match wins) | State |
| --- | --- |
| `is_dead` (also blocks movement, combat and vehicles in `PlayerController`) | `DEAD` |
| `in_vehicle` (regardless of floor or input) | `DRIVING` |
| `is_reloading` | `RELOADING` |
| `is_attacking` (0.22 s pulse after a shot) | `ATTACKING` |
| `is_aiming` (regardless of floor, movement or sprint; aim speed cap applies) | `AIMING` |
| not on floor and `velocity.y > 0` | `JUMPING` |
| not on floor and `velocity.y <= 0` (apex counts as falling) | `FALLING` |
| on floor and no move input | `IDLE` |
| on floor, move input, sprint held | `SPRINTING` |
| on floor, move input, sprint not held | `MOVING` |

`state_changed(previous, current)` is emitted only on real transitions. `PlayerController.get_state_name()` exposes the
state name for the HUD, debug overlay and telemetry. `update()` accepts the combat flags as optional arguments that
default to `false`, so locomotion-only callers need no changes.

**Scope:** locomotion states plus `DRIVING`, `AIMING`, `ATTACKING`, `RELOADING` and `DEAD` are implemented. Remaining
GDD/TDD section 4.2 states (`ENTERING_VEHICLE`, `CROUCHING`, `SWIMMING`, `INJURED`) are added together with the systems
that give them animation, input and network meaning.

### 4.3 Camera

- `CameraPivot.rotation.y` = yaw; `SpringArm3D.rotation.x` = pitch. Pitch is clamped to -68..+24 degrees, initial -14 degrees.
- Mouse: `MOUSE_SENSITIVITY` = 0.0025 rad/px, applied only while the mouse is captured and the player is on foot.
- Gamepad: right stick via `camera_left/right/up/down` actions, 2.6 rad/s at full deflection.
- Collision: the `SpringArm3D` pulls the camera in front of world geometry (mask = layer 1).
- While driving, the on-foot camera node is released and the vehicle's `ChaseCamera` becomes the current camera (5.6).
- **Aim blend** (`_update_aim_camera`, in `_process`): while the player is on foot, alive and `PlayerCombat.is_aiming()`,
  three values ease exponentially (`AIM_BLEND_SPEED` 12/s) toward their aim targets and back when aim is released:
  spring length 4.6 -> `AIM_SPRING_LENGTH` 2.6 m, camera FOV 70 -> `AIM_FOV` 58, and a shoulder offset 0 ->
  `AIM_SHOULDER_OFFSET` 0.55 m. The offset is applied as `CameraPivot.position = _base_pivot_position +
  _camera_right() * _aim_shoulder` with `_camera_right() = Vector3(cos(_yaw), 0, -sin(_yaw))`, i.e. along the camera's
  horizontal right vector, not the root's local X axis (see section 13). The player model therefore sits left of
  centre while aiming, in every facing direction.
- **`look_at_point(point)`** solves the camera angles so the camera's centre ray passes through a world point: yaw is
  the flat bearing to the point plus `asin(clamp(shoulder / radius, -1, 1))` when a shoulder offset is active, and
  pitch is measured from the offset camera position. Used by tests and screenshot capture to aim deterministically.
- **Recoil** (`add_recoil` from a shot): adds upward pitch (`recoil_pitch_degrees`) and random yaw
  (`recoil_yaw_degrees`) to the camera, clamped to the pitch limits.

### 4.4 Vehicle interaction

- **Finding a vehicle** (`_find_nearby_vehicle`): every physics tick on foot, the closest node in group `vehicles` that
  reports `can_enter()` (enterable, not wrecked, empty) and passes `is_position_in_interaction_range(player_position)`.
  Range is measured to the body's side in the vehicle's local XZ frame (`exit_half_extents` = 1.05, 0.9, 2.35) with a
  default reach of 2.2 m, so standing beside the doors works without touching the body centre.
- **Enter** (`interact` action, `_unhandled_input`): `vehicle.enter(self)` seats the driver, activates the chase camera
  and emits `driver_entered`. The player hides `Visual`, disables the collision shape, teleports to the seat anchor,
  zeroes velocity and reports `DRIVING`. Rejected (with no state change) for traffic, wrecked or occupied vehicles.
  **Co-op client:** `interact` does not call `vehicle.enter()` locally; it sends `VehicleSync.request_enter(vehicle)` to
  the host, which validates the request and answers with `_driver_changed`; only then does the client call
  `begin_network_drive(vehicle)` (hidden body, capsule off, chase camera active, HUD switches to driving). While the
  client drives, it sends throttle/steer/handbrake to the host at 30 Hz and the host drives the real car.
- **Exit** (`interact` again): `_choose_exit_vehicle()` asks `VehicleExit.pick()` for the first unblocked candidate
  around the vehicle: driver door, passenger door, rear, front, roof. Each candidate is tested with a 0.35 m radius,
  1.8 m capsule shape query on mask 17 (`EXIT_BLOCK_MASK`, world + vehicle), excluding the vehicle's own RID; the
  capsule centre is lifted by `EXIT_CAPSULE_CENTER_Y = 1.12` so the feet clear the ground slab.
  `vehicle.exit_driver()` clears the driver, resets inputs and re-applies the parking brake (or restarts autopilot if
  configured), the chase camera releases, and the on-foot camera becomes current again. **Co-op client:** exit is
  requested from the host (`request_exit`); the host picks the exit spot with `choose_exit_position()` on the client's
  proxy, clears the driver on the replicated car and sends `_driver_exited(index, peer_id, exit_position)`, which calls
  `end_network_drive(exit_position)` on the client and moves the proxy on every other peer. `reset_vehicle` on a
  client-owned car is likewise a request (`request_reset`).
- **Collision re-enable delay:** `_finish_exit()` sets `_collision_enable_delay = 2` instead of enabling the capsule
  immediately. Enabling the capsule while the physics server still had the `CharacterBody3D` at the driver seat inside
  the chassis overlapped the car and launched it. The capsule is re-enabled in `_physics_process()` once two ticks have
  passed and the body has been synced at the exit spot by `move_and_slide()`.
- **Vehicle destroyed or removed while driving:** the next physics tick detects `not is_instance_valid(_vehicle)` or
  that the vehicle no longer lists this player as driver, and calls `_finish_exit(global_position)`.
- **Quick Cash kiosk robbery (v0.5.0):** on foot, `rob` (`F` / D-pad up) calls `_try_rob_kiosk()`. It refuses while
  dead, driving, when the world has no `WantedDirector`, or when `WantedDirector.is_player_near_kiosk(self)` is
  false (flat distance to the kiosk counter at `(6.5, 0, 14.5)` must be within `KIOSK_PROMPT_RADIUS = 3.2` m). Solo
  and host call `WantedDirector.request_robbery(self)` directly. A co-op client instead sends
  `WantedSync.request_robbery()` to the host and returns true (the host validates the sender's proxy and broadcasts
  the resulting heat). There is no cooldown, cash reward, animation or persistent kiosk state.

### 4.5 Health, death and respawn

`PlayerController` owns a `HealthPool` with `MAX_HEALTH = 100`. `apply_damage(amount, source)` ignores non-positive
amounts and is refused while driving or already dead; otherwise it reduces health, records the damage time (which
restarts the regeneration delay) and emits `damaged`. `heal(amount)` is also available for future pickups (refused while
dead).

- **Regeneration:** once `REGEN_DELAY` (4 s) has passed since the last damage, health rises at `REGEN_RATE` (8 hp/s)
  until full. Any new damage restarts the delay.
- **Death:** at 0 hp `died` is emitted; the controller sets `_respawn_timer = RESPAWN_DELAY` (2 s), hides `Visual`,
  disables the capsule and reports `DEAD`. The player cannot move, enter vehicles or fire while dead: `PlayerCombat`
  cancels any reload and drops aim, and `PlayerController._unhandled_input` ignores movement/interact handling.
- **Respawn:** after 2 s `_respawn()` places the player at `_spawn_position` with zero velocity, restores 100 hp,
  re-shows `Visual`, emits `respawned` and calls `combat.reset_loadout()` (pistol selected, 12 / 48, shotgun 6 / 24,
  carbine 30 / 90). The capsule is re-enabled with the same two-tick post-teleport settle used after leaving a
  vehicle (see 4.4), so the body lands cleanly on the floor.
- Damage received while driving is ignored; vehicle collisions do not hurt the on-foot player.
- **BUSTED (v0.5.0):** `apply_busted()` is called by `WantedDirector` (solo/host local player) or by
  `WantedSync._player_busted()` on the arrested remote player's owner client. It is refused on remote proxies and
  while driving; otherwise it calls the same `_respawn()` as death (slot spawn, zero velocity, 100 hp, full loadout,
  two-tick capsule settle) and emits `signal busted()`. Unlike death it has no 2 s down time and no `died` signal:
  the arrest takes effect immediately when `WantedDirector` resolves it.
- **Co-op:** each player owns its own health pool and regeneration; there is no shared/team health. The host resolves
  guard hitscan shots against player bodies; a hit on a client's proxy is forwarded to that client with
  `PlayerSync._receive_damage(amount, source)`, which calls the client's local `apply_damage()` and lets its normal
  shield/death/respawn logic run, then replicates the resulting health back to the proxy. Respawn uses the player's
  slot spawn point. A dead peer's proxy is shown lying down and disables its capsule; a driving proxy is hidden and
  has its capsule disabled.

### 4.6 Combat component (`Player/Combat`)

`PlayerCombat` (section 6.2) is a child node of the player scene so it ticks with the player and pauses with the
world. It owns weapon state, input for aim/fire/reload/switch and the camera-ray hitscan; `PlayerController` only
exposes health/state/aim-camera helpers and the `get_combat()` accessor. It disables itself on remote proxies; on a
co-op client it still predicts tracers/hit markers/ammo locally and submits the shot to the host for authoritative
damage (section 7.5).

## 5. Vehicles

```text
scripts/vehicle/
  vehicle_data.gd             VehicleData (Resource)     tuning for one archetype
  vehicle_controller.gd       VehicleController (VehicleBody3D)  driving, damage capture, driver lifecycle, telemetry
  vehicle_damage.gd           VehicleDamage (RefCounted) pure engine/body durability rules
  vehicle_exit.gd             VehicleExit (RefCounted)   pure exit-candidate order and selection
  vehicle_camera.gd           VehicleCamera (Node3D)     top-level collision-aware chase camera
  traffic_path_follower.gd    TrafficPathFollower (RefCounted) pure waypoint + obstacle driving command
data/vehicles/sedan.tres      "Vantage S4" VehicleData instance
scenes/vehicles/sedan.tscn    VehicleBody3D scene: chassis, four wheels, primitive body, ChaseCamera
```

### 5.1 VehicleData (tuning)

`VehicleData` is the single source of truth for one vehicle archetype. `sedan.tres` uses all defaults:

| Group | Values |
| --- | --- |
| Identity | `vehicle_id = "sedan"`, `display_name = "Vantage S4"` |
| Body / drivetrain | mass 1200 kg, `max_speed` 32 m/s, `reverse_speed` 8 m/s, `acceleration` 7.2 m/s^2, `reverse_acceleration` 4.5 m/s^2, `engine_falloff_exponent` 2.0, `braking` 42, `handbrake_braking` 64, `engine_braking` 2.0, `parking_brake` 40, `center_of_mass` (0, 0.32, 0), `linear_damp` 0.02, `angular_damp` 0.2 |
| Steering | `max_steer_angle` 0.52 rad, `steering_rate` 3.2 rad/s, `steering_falloff_speed` 9.0 m/s, `steering_falloff_exponent` 2.0, `min_steer_factor` 0.05 |
| Wheels / suspension | radius 0.36 m, rest length 0.12 m, travel 0.18 m, stiffness 40, max force 6000 N, damping compression 0.5 / relaxation 0.9, `front_grip` 2.8, `rear_grip` 3.0, `handbrake_rear_grip` 0.45, roll influence 0.1 |
| Durability | engine 100, body 100, `impact_threshold` 5.5 m/s, `body_damage_scale` 5.5, `engine_damage_scale` 9.0, `frontal_body_bonus` 0.5 |

Drag is applied with `DAMP_MODE_REPLACE` on both rigid-body damp values so the project defaults cannot silently add to
them. Wheel and suspension values are copied from the resource onto every `VehicleWheel3D` at `_ready()`.

### 5.2 Sedan scene

```text
Sedan (VehicleBody3D, layer 16, mask 17 = world + vehicle, script VehicleController, data = sedan.tres)
├── CollisionShape3D     BoxShape3D 2.0 x 0.8 x 4.4 m, centred at y = 0.78 (bottom at 0.38)
├── Body (Node3D)        Primitive placeholder visual: lower/upper body, trim stripe, cabin, roof, pillars,
│                        bumpers, grille, head/tail lights, mirrors (original colours, no textures)
├── WheelFL / WheelFR    VehicleWheel3D at (±0.86, 0.52, -1.38): steering, not traction, grip 2.8 (+ tire/rim meshes)
├── WheelRL / WheelRR    VehicleWheel3D at (±0.86, 0.52, +1.38): traction, not steering, grip 3.0 (+ tire/rim meshes)
└── ChaseCamera (Node3D, top_level = true, script VehicleCamera, y = 1.3)
    └── SpringArm3D (spring_length 6.2, margin 0.25, SphereShape3D radius 0.3, mask 1 = world)
        └── Camera3D (FOV 72, near 0.1, far 400)
```

The vehicle faces -Z like the rest of the project. `VehicleController` collects its `VehicleWheel3D` children in
`_ready()`, so a new archetype only needs the same node layout and a `VehicleData` resource. Physical setup in
`_ready()`: contact monitor with 8 max contacts, continuous collision detection, `can_sleep = false`, and the chase
camera is deactivated until someone enters.

**Co-op replicas (v0.4.0):** in a co-op session the host owns every vehicle (parked and traffic). On clients
`VehicleSync` freezes each car with `set_network_replica(true)` (`freeze_mode = FREEZE_MODE_STATIC`, `freeze = true`,
velocities and wheel commands zeroed); `apply_network_snapshot(transform, linear_velocity, angular_velocity,
engine_hp, body_hp)` sets the target and `_physics_process` runs `_process_network_replica()` instead of any physics:
it slerps/lerps the transform toward the target at `REPLICA_LERP_RATE` 18/s, snaps when more than
`REPLICA_SNAP_DISTANCE` 4 m away, copies the velocities for HUD/chase-camera use and syncs health through
`VehicleDamage.sync_health`. A frozen static body receives no body-state sync, so the wheels keep their resting pose
and ride along with the replicated body transform (a frozen `KINEMATIC` body did not - see section 13). Driver changes
arrive through `set_network_replica_driver(driver_or_null)`, which seats/clears the driver without touching the local
chase camera. `COLLISION_MASK_VEHICLE` is 17 (world + vehicle): players still collide with the car via their own mask
25, while remote proxies (mask 0) never push or wreck a host-authoritative car.

### 5.3 Driving model (`VehicleController`)

**Engine conventions (verified on Godot 4.8):** a positive `VehicleWheel3D.engine_force` pushes toward +Z (reverse)
and positive `steering` turns left. `_drive()` therefore converts from forward-positive throttle and right-positive
steer input in one place and pushes commands to every wheel directly. Braking uses zero engine force on that wheel
because a wheel ignores its brake while it has engine force.

`_physics_process()` each tick: tick down the impact cooldown and apply any queued impact, clear an invalid driver,
then run exactly one mode:

| Mode | When | Behaviour |
| --- | --- | --- |
| Replica (client only) | `_network_replica` is true | `_process_network_replica()`: no driving at all; the frozen body follows host snapshots |
| Autopilot | host: `autopilot_enabled`, no driver, non-empty route | `TrafficPathFollower` command -> `_drive()` (with the service brake when the follower asks for it) |
| Driver | host: a player (local player or remote proxy) is seated | local driver: `_drive()` from local input; remote proxy driver: `_drive()` from the latest remote input packet (`set_remote_drive_input`, throttled at 30 Hz, expires after `NetRules.DRIVE_INPUT_TTL` 0.3 s of silence, then zero input) |
| Parked | otherwise | zero throttle/steer, `parking_brake` on all four wheels, steering returns to centre |

`_drive(throttle, steer, handbrake, delta, service_brake)`:

- **Wrecked:** steering centres, `parking_brake` on every wheel, no engine force.
- **Steering:** target angle = `-steer * steer_limit`, approached at `steering_rate` rad/s. The limit shrinks with
  speed: `steer_limit = max_steer_angle * max(min_steer_factor, 1 / (1 + (|v| / steering_falloff_speed)^exponent))`.
- **Throttle > 0:** while rolling backward faster than 0.8 m/s it brakes; otherwise, if the engine is alive, each
  traction wheel gets `-traction_force(acceleration) * throttle * power_ratio(v / max_speed)`.
- **Throttle < 0:** while rolling forward faster than 0.8 m/s it brakes; otherwise it drives in reverse with
  `reverse_acceleration` and `power_ratio(-v / reverse_speed)`.
- `traction_force(a) = mass * a / traction_wheel_count` (two rear wheels on the sedan);
  `power_ratio(f) = clamp(1 - clamp(f, 0, 1)^engine_falloff_exponent, 0, 1)`.
- **Service brake** (autopilot only): overrides drive to `engine_force = 0`, `brake_pedal = 1`.
- **Handbrake:** rear brake at least `handbrake_braking`, rear grip multiplied by `handbrake_rear_grip` (0.45), engine
  force zeroed; front wheels keep steering and normal grip.
- **Coasting** (no throttle, no handbrake): light rear `engine_braking` drag.
- **Wheel command push:** steering wheels get the steer angle and front brake, traction wheels get engine force, rear
  brake and rear grip; each wheel's `brake` is the max of the roles it has.

Driver input mapping: throttle = `move_back`..`move_forward` axis, steer = `move_left`..`move_right` axis, handbrake =
`handbrake` action. Brake/reverse is one key: hold it while moving forward to brake, keep holding at a stop to reverse.

### 5.4 Collision damage

`VehicleController._integrate_forces()` reads the rigid body's contacts for the tick (up to 8): it sums the contact
impulse magnitudes and the frontal part (`impulse * |local_normal.z|`), converts to a delta-v
(`total_impulse / mass`), and if that exceeds `impact_threshold` queues `{speed, frontal}`. The queue is drained in
`_physics_process()` (`_process_pending_impacts`): at most one damage event per `IMPACT_COOLDOWN` (0.25 s), so a
multi-contact crash is one event. This split exists because contact impulses are only valid inside `_integrate_forces`
while signals and tests run outside it.

`VehicleDamage` applies the rules (pure, unit-tested):

- `impact_speed <= impact_threshold` -> no damage.
- `excess = impact_speed - impact_threshold`, `frontal = clamp(frontal_ratio, 0, 1)`.
- `body_damage = excess * body_damage_scale * (1 + frontal_body_bonus * frontal)`.
- `engine_damage = excess * engine_damage_scale * frontal`.
- Health clamps at zero. `engine_disabled` fires on the first transition of engine health to zero, `wrecked` on the
  first transition of body health to zero, each once until `repair()`. `VehicleController` re-emits the engine and
  wreck signals as `engine_failed` / `vehicle_wrecked` and emits `impact_received(speed, body_damage, engine_damage)`.
- Status text: `WRECKED` (body 0, checked first), `ENGINE DEAD` (engine 0), otherwise `DRIVABLE`.
- A wrecked car cannot be driven (parking brake forced, throttle ignored) and `can_enter()` returns false. An
  engine-dead car still rolls and steers but cannot accelerate.

`apply_collision_damage(impact_speed, frontal_ratio)` exposes the same path without cooldown for deterministic tests.
On co-op clients `VehicleDamage.sync_health(engine_health, body_health)` overwrites both pools from host snapshots
(clamped, no damage applied), emits `health_changed` only on a real change and fires the one-shot
`engine_disabled` / `wrecked` signals on the transition into a disabled state, so wrecked cars refuse entry and stop
being drivable on every peer. Collision damage itself is only computed on the host, which owns the physics.

### 5.5 Reset upright

`reset_upright()` is bound to `reset_vehicle` while a driver is seated. Every 0.2 s the controller records a safe pose
(position and yaw) when the car is upright (`up.y > 0.85`), has at least two wheels on the ground and is below top
speed.

- Already upright with at least two wheels down: the car is simply stopped in place (zero linear and angular velocity).
- Otherwise: the target is the recorded safe pose if it is within 15 m (flat distance) of the current position, else
  the current XZ at the safe height; target y is `safe_origin.y + 0.35`, yaw is the recorded yaw.

The teleport is stored as `_teleport_transform` with `_pending_teleport = true` and applied at the top of the next
`_integrate_forces()`: write `state.transform`, zero both velocities, drop queued impacts and return. Writing
`global_transform` directly from input handling was undone by the physics server. Because the target is slightly above
the ground, the car drops, bounces on its suspension and settles in about a second; the smoke test waits for
`wheels == 4`, low linear velocity and an upright basis before asserting. Reset neither repairs nor damages the car.
In co-op a client pressing `reset_vehicle` while driving does not call `reset_upright()` on its replica; it sends
`VehicleSync.request_reset(vehicle)` and the host validates it (sender currently drives that car) and calls
`reset_upright()` on the real body, whose next snapshot carries the new pose to every client. Replicas also ignore
`reset_upright()` called locally.

### 5.6 Chase camera (`VehicleCamera`)

- The `ChaseCamera` node is `top_level = true` and processes only while active, so it follows the body's position and
  flattened heading without inheriting its roll or pitch.
- Rig position tracks `vehicle position + (0, pivot_height 1.3, 0)` with exponential smoothing (position rate 20/s,
  yaw rate 9/s via `lerp_angle`).
- Mouse look (0.0028 rad/px while captured) or right stick (2.6 rad/s) orbits yaw and pitch; pitch is clamped to
  -60..+10 degrees, initial -15 degrees.
- After `RECENTER_DELAY` (1.1 s) without look input, if forward speed exceeds 1.5 m/s, the orbit yaw eases back behind
  the vehicle at 2.2/s.
- `set_active(true)` resets the orbit, snaps the rig behind the vehicle and makes the camera current; `set_active(false)`
  clears `current`. `snap()` is available for teleports.
- The `SpringArm3D` keeps the camera out of world geometry (mask 1, sphere radius 0.3, margin 0.25, length 6.2).

### 5.7 Traffic (`TrafficPathFollower` + autopilot)

The traffic car is the same `sedan.tscn`: `enterable = false`, `autopilot_enabled = true`, `cruise_speed = 8.0`,
`route_loop = true`. Autopilot runs while enabled, empty and given a non-empty route; it never drives backwards.
When a driver exits a car that has autopilot configured, the follower is re-configured from the current position.

`TrafficPathFollower` (pure, unit-tested) returns `{"throttle", "steer", "brake"}`:

- **Configure:** stores the path/loop/cruise speed (clamped to at least 1 m/s), picks the nearest waypoint to the start
  position, and advances one step if already inside `ARRIVAL_RADIUS` (3.5 m). That is why the test-range traffic car
  starts 3 m from the first waypoint: it immediately targets index 0.
- **Advancing:** inside 3.5 m the target advances; looping wraps to 0, non-looping finishes and requests brake.
- **Steering:** heading error to the target is scaled by `MAX_STEER_ERROR` (0.65 rad) to `-1..1` (right-positive), so
  positive error (target to the left) steers negative (left); steering continues even while stopped for an obstacle.
- **Desired speed:** corner slowdown near the active waypoint (turn angle above 0.2 rad drops speed up to 75% for a
  180-degree corner, minimum 35% of cruise speed, applied within `SLOWDOWN_DISTANCE` 15 m), plus speed limiting for large
  heading errors.
- **Longitudinal:** `brake = true` when faster than desired + 0.4 m/s; otherwise throttle
  `clamp((desired - speed) / 2.0 + 0.3, 0, 1)`.
- **Obstacle stop/resume:** `stopped_for_obstacle` with hysteresis. With forward speed `v`:
  `stop_distance = STOP_DISTANCE + v^2 / (2 * COMFORT_DECELERATION)` (5 m, `COMFORT_DECELERATION` 6 m/s^2) and
  `resume_distance = stop_distance + (RESUME_DISTANCE - STOP_DISTANCE)` (so +2 m above the moving threshold); a negative
  obstacle distance (clear) clears the flag. Both speed and obstacle distance shrink as the car brakes, so the flag
  holds until the obstacle is genuinely gone, and the car comes to rest near the 5 m gap instead of hitting it.

`VehicleController._drive_autopilot()` senses obstacles with one ray from the front bumper
(`exit_half_extents.z + 0.1` ahead, `obstacle_ray_height` 0.8 above the root) along the flattened forward direction;
reach is `clamp(3.0 + speed * 1.1, 3.0, 12.0)` m; mask 19 (world + player + vehicle); the car excludes itself and sets
`hit_from_inside = true` so a bumper already touching an obstacle still reads as blocked. The follower's `brake` flag is
passed to `_drive()` as `service_brake`, giving real foot braking (`engine_force = 0`, `brake_pedal = 1.0`) instead of
the player's brake/reverse logic. In co-op only the host runs the traffic autopilot and its obstacle sensing; clients
see the traffic car as a frozen replica driven by 20 Hz host snapshots.

## 6. Combat and enemy AI

```text
scripts/combat/
  weapon_data.gd            WeaponData (Resource)        tuning for one firearm archetype
  weapon_state.gd           WeaponState (RefCounted)     pure magazine / cooldown / reload / resupply rules
  weapon_ballistics.gd      WeaponBallistics (RefCounted) pure pellet spread and range damage falloff
  health_pool.gd            HealthPool (RefCounted)      pure hit points, one-shot died, reset
  player_combat.gd          PlayerCombat (Node)          player aim/fire/reload/switch, camera-centre hitscan
  enemy_state_machine.gd    EnemyStateMachine (RefCounted) pure guard behaviour states
  combat_encounter.gd       CombatEncounter (Node3D)     dormant -> active -> cleared yard controller
  combat_fx.gd              CombatFx (Node3D)            batched ImmediateMesh tracers from gunshot events
scripts/ai/enemy_controller.gd  EnemyController (CharacterBody3D)  perception, state execution, firing, damage, police flag
scripts/systems/wanted_state.gd    WantedState (RefCounted)    pure heat/star/crime/decay rules (6.8)
scripts/systems/wanted_director.gd WantedDirector (Node3D)     wanted level, kiosk robbery, police dispatch, BUSTED
data/weapons/pistol.tres    "Vanguard P9" WeaponData
data/weapons/shotgun.tres   "Rangeback 12" WeaponData
data/weapons/carbine.tres   "Cougar AR" WeaponData
scenes/ai/enemy.tscn        Enemy guard: capsule body, primitive figure and gun, EnemyController
scenes/ai/police_officer.tscn  Police officer: same rig with blue jacket/cyan visor, EnemyController with is_police = true
```

### 6.1 WeaponData (tuning)

All firearms share one interface and fire hitscan rays. New weapons are `.tres` resources in `data/weapons/` listed in
`PlayerCombat.WEAPON_PATHS` (slot order pistol, shotgun, carbine).

| Weapon | `weapon_id` / category | Damage | Pellets | Mag / reserve | Spread | Reload | Fire | Recoil |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Vanguard P9 | `pistol` / `handgun` | 24 | 1 | 12 / 48 | 0.7 deg | 1.4 s | semi-auto | 1.0 deg pitch / 0.25 yaw |
| Rangeback 12 | `shotgun` / `shotgun` | 11 per pellet | 8 | 6 / 24 | 4.2 deg | 2.2 s | semi-auto | per `shotgun.tres` |
| Cougar AR | `carbine` / `carbine` | 17 | 1 | 30 / 90 | 1.1 deg | 1.9 s | automatic | per `carbine.tres` |

Common fields: `display_name`, `max_range` (60 / 35 / 80 m), `falloff_start` / `falloff_end` (22-45 / 8-22 / 30-65 m),
`min_damage_ratio` (0.55 / 0.3 / 0.6), `fire_rate`, `starting_reserve`, `max_reserve`, `recoil_pitch_degrees`,
`recoil_yaw_degrees`. `WeaponData` supplies defaults for every field, so a partially filled resource still loads.

### 6.2 Player combat (`PlayerCombat`)

`PlayerCombat` ticks in `_physics_process`:

1. Advance the attack pulse, hit-marker timer and every weapon's `WeaponState.tick(delta)`.
2. If the player is driving or dead the component is inert: on the transition it drops aim, cancels the current
   reload and returns (ammo is kept).
3. Read aim (`Input.is_action_pressed("aim")`), weapon cycle (`weapon_next` / `weapon_prev`, cancelling the current
   reload and wrapping through the three slots), reload (`reload` -> `WeaponState.start_reload()`) and fire: held
   `shoot` for automatic weapons, just-pressed `shoot` for semi-auto.
4. **Firing** (`_try_fire`): `WeaponState.fire()` consumes one round and starts the cooldown; the ray starts at the
   active `Camera3D` position and travels along its forward axis (`-basis.z`) with spread `spread_degrees *
   (0.45 while aiming)`. Each pellet calls `WeaponBallistics.spread_direction`, casts against mask 9 (world + npc),
   applies `WeaponBallistics.compute_damage` at the hit distance and calls `receive_hit(damage, position, normal,
   camera_origin, true)` on an `EnemyController` (or any object exposing it); the trailing `from_player = true`
   (v0.5.0) is what lets a killed guard or police officer count toward the wanted level (section 6.5/6.8). The
   farthest pellet end is the tracer end.
   A hit sets the hit-marker timer (0.35 s) and increments `_shots_hit`; the shot starts the 0.22 s attack pulse,
   applies `recoil_pitch_degrees` / `recoil_yaw_degrees` through `PlayerController.add_recoil()`, and emits
   `EventBus.gunshot_fired(self, camera_origin, tracer_end, hit_any, 45.0)`.
   - **Co-op:** on a client (`NetworkSession.is_client()`) the raycast is **prediction only** - it still spends ammo,
     starts the pulse/recoil, draws a local tracer and hit marker from local replica positions, but does not call
     `receive_hit`; the same pellet directions are sent to the host via
     `CombatSync.submit_player_shot(weapon_id, origin, directions)`, and the host resolves the authoritative damage
     and broadcasts FX. On the host (and in solo) hits resolve immediately as above; when hosting, the host also
     broadcasts its own shot FX through `CombatSync.broadcast_player_shot_fx(1, ...)`. Firing is disabled entirely on
     remote proxies (`PlayerCombat` turns itself off in co-op client worlds).
- Public accessors: current weapon data/state, `get_weapon_count()`, `get_current_index()`, magazine/reserve,
  reload progress and remaining time, spread, aiming, shots fired/hit, hit-marker alpha, `get_spread_degrees()`,
  `reset_loadout()`. Units of the spread multiplier and reload/cancel rules live in `WeaponState` and are unit tested.

### 6.3 HealthPool

Pure hit-point pool used by both the player and guards: `apply_damage(amount)` returns the amount actually removed,
clamps at zero, emits `damaged(amount, remaining)` and `health_changed(current, maximum)` and fires `died()` once when
health crosses to zero. `heal(amount)` clamps to maximum and is refused while dead. `reset()` restores full health and
re-arms `died`. Non-positive damage is ignored; a zero maximum starts dead. `sync_health(value)` (v0.4.0) is the
replica setter: it clamps to `0..max_health`, overwrites `health` without emitting `damaged`/`healed`/`died`, emits
only `health_changed` and only when the value differs, and sets the dead flag from zero health so a synced-dead pool
ignores local damage; it is unit tested in `test_session_rules.gd`.

### 6.4 Guard behaviour (`EnemyStateMachine`)

Pure state machine with six states (GDD/TDD section 6.3). The controller feeds it perception facts each tick through
`update(delta, sees_target, distance_to_target, health_ratio, arrived)` and notifies it through `notify_seen`,
`hear_stimulus(position)` and `take_damage(from_position)`.

| State | Meaning | Transitions |
| --- | --- | --- |
| `PATROL` | walk the local patrol loop, unaware | sight within `attack_range` (30 m) or stimulus -> `ALERT` |
| `ALERT` | react to a sighting, sound or hit; emits `assistance_requested` once on entry | after `ALERT_DURATION` 0.6 s: visible target -> `ATTACK`, otherwise -> `SEARCH` |
| `ATTACK` | engage a visible target, back away if too close | target lost -> `SEARCH` after `LOST_SIGHT_GRACE` 2 s; health ratio below `RETREAT_HEALTH_RATIO` 0.35 (with cooldown) -> `RETREAT` |
| `RETREAT` | disengage while badly hurt | after `RETREAT_DURATION` 2.5 s: visible target -> `ATTACK`, otherwise -> `SEARCH`; sets a 9 s retreat cooldown |
| `SEARCH` | move to the last known position, look around (`SEARCH_DURATION` 4.5 s) | visible target -> `ATTACK`; look-around or `SEARCH_MAX_DURATION` 12 s cap -> `RETURN` |
| `RETURN` | walk home and resume patrol | arrived -> `PATROL`; sight -> `ALERT` (assistance is requested again) |

`hear_stimulus` only moves unaware/searching/returning guards to `ALERT`; guards in `ATTACK` or `RETREAT` update
`last_known_position` without being interrupted. `take_damage` turns unaware guards to `ALERT` toward the source
(restarting the alert timer if already in `ALERT`) and keeps the previous last-known position when no source is given.

### 6.5 Guard controller (`EnemyController`)

Scene `scenes/ai/enemy.tscn`: `CharacterBody3D` on layer 8 with mask 3, capsule (radius 0.38 m, height 1.8 m), a
primitive figure (jacket, head, visor, limbs, gun block) and `EnemyController`. Guards are in group `enemies`.
Police officers (`scenes/ai/police_officer.tscn`, v0.5.0) use the same scene structure and script with
`is_police = true`, a blue jacket / cyan visor, `guard_id = &"police"`, `display_name = "Police Officer"`, and join
group `police` instead of `enemies` (section 6.8).

- **Tuning** (`@export`): `max_health` 60, `move_speed` 1.8, `chase_speed` 3.2, `combat_speed` 2.2, `retreat_speed`
  4.2, `vision_range` 28 m, `vision_half_angle_deg` 65, `close_awareness_radius` 3.5 m, `fire_range` 26 m,
  `fire_interval` 0.95 s, `fire_damage` 9, `aim_spread_degrees` 1.5, `preferred_range` 9 m, `min_range` 4.5 m,
  `patrol_radius` 2.5 m, `rng_seed`. Scene instances set `guard_id`, `display_name` and distinct seeds.
- **Perception** (each physics tick, only while `_engagement_enabled`): iterates every node in group `player` (in
  co-op that is the local player plus the remote proxies), skipping dead, driving or non-player nodes and players
  beyond `vision_range`. A candidate is seen when within `close_awareness_radius` or inside the forward vision cone
  (`cos(half_angle)` vs flat direction at `_facing_yaw`), AND a ray from eye height 1.55 m to the candidate's chest
  height 1.0 m on mask 1 (world only, excluding self) is unobstructed. The nearest visible candidate becomes the
  current target (`_player`) and calls `notify_seen(candidate position)`; with a single player this is identical to
  the pre-0.4.0 behaviour.
- **Hearing:** connected to `EventBus.gunshot_fired`; any shot by another shooter within the event's `loudness` of
  the guard (player shots 45 m, guard/police shots 40 m) calls `hear_stimulus(origin)`. With engagement disabled,
  hearing is ignored. In co-op only the host's real guards/officers run this path (replicas disconnect the signal).
- **Movement:** every tick the machine updates; the controller picks a target by state (next patrol point around the
  home position, last known position, home, or a stand-off/back-away point for `ATTACK`/`RETREAT`), moves with a
  flat velocity at the state's speed, applies gravity and turns `_facing_yaw`/the visual toward the target/player.
  It is a straight-line walker over `move_and_slide()`: no navigation mesh or obstacle routing (the yard layout is open
  and crate-free on the patrol paths).
- **Firing** (`_update_combat`): in `ATTACK` only, facing a visible player within `fire_range`, the cooldown counts
  down from `FIRE_REACTION_DELAY` (0.5 s) after entering `ATTACK` and fires every `fire_interval`; each shot is a
  hitscan ray from the gun muzzle toward the player's chest with `aim_spread_degrees` of cone spread (seeded RNG) on
  mask 3. A hit on any `PlayerController` calls `victim.apply_damage(fire_damage, global_position)`; on a co-op host
  that hits the host's local player directly or routes damage from a client's proxy to its owner (section 7.5). Every
  shot emits `shot_fired` and `EventBus.gunshot_fired(self, muzzle, end, struck, 40.0)` so other guards hear it and
  tracers are drawn; in co-op `CombatSync` listens to `shot_fired` on the host and forwards an FX-only `_fx_enemy_shot`
  event to clients for guards (whose guard replicas have their hearing disconnected and physics off), while
  `WantedSync` listens to `shot_fired` for police officers and forwards `_fx_police_shot` (section 7.8).
- **Network replica (co-op client):** `set_network_replica(true)` marks the guard inert: it disconnects
  `EventBus.gunshot_fired`, disables `_physics_process` (no AI, no firing, no engagement) and clears the current
  target. `apply_network_state(pos, facing_yaw, health, dead)` (10 Hz from the host) syncs health via
  `HealthPool.sync_health`, stores the target pose and interpolates in `_process` at 16/s (snap when more than 6 m
  away), updating `_facing_yaw` and the visual; a replicated death snaps to the same tipped-over pose as
  `_die()` (capsule disabled, no `died` signal emitted). Accessors: `is_network_replica()`, `get_facing_yaw()`.
- **Assistance:** entering `ALERT` emits `assistance_requested(last_known_position)`; `CombatEncounter` relays it.
- **Damage and death:** `receive_hit(damage, hit_position, hit_normal, source_position, from_player := false)` /
  `apply_damage(amount, source_position, from_player := false)` reduce the `HealthPool`, call
  `machine.take_damage(source_position)`, emit `damaged` and, at zero hp, `_die()`: `_dead = true`, the collision
  shape is disabled, the visual tips over (90 deg roll), `died(enemy)` is emitted and the body stops processing AI.
  Dead guards ignore further hits and assistance. The `from_player` flag (v0.5.0) is recorded once as
  `_killed_by_player` when the killing blow arrives with `from_player = true` (player shots in `PlayerCombat` and the
  host's `CombatSync._submit_player_shot` pass it); `was_killed_by_player()` exposes it to `WantedDirector`, so
  guard/police kills only add heat when a player actually caused them. `is_police_officer()` returns the exported
  `is_police` flag; `@export var is_police` makes the instance join group `police` instead of `enemies` in `_ready()`.
- **Engagement gating:** `_engagement_enabled` defaults to `true` (standalone guards). `CombatEncounter` sets it
  `false` on its guards at `_ready()`, so a dormant yard only patrols its loops and ignores the player and gunfire
  elsewhere in the range. `set_engagement_enabled(false)` clears `_sees_player` and sets the distance to `INF`.
  Damage still reaches `take_damage` directly, so shooting a dormant guard wakes the encounter via the assistance
  relay. Accessors: `is_engagement_enabled()`, `get_guard_id()`, `get_display_name()`, `get_health()`,
  `get_max_health()`, `is_dead()`, `get_state_name()`, `is_seeing_player()`, `is_alerted()`, `get_shots_fired()`,
  `get_home_position()`, `get_last_known_position()`.

### 6.6 Encounter lifecycle (`CombatEncounter`)

`CombatEncounter` (group `combat_encounter`) is a `Node3D` in the test range with `yard_center = (-34, 0, 14)` and
`activation_radius = 13.0` m.

- `_ready()`: adds itself to the group, gathers its `EnemyController` children (in scene order A, B, C), disables their
  engagement, connects `assistance_requested` and `died`, and caches the alive count.
- `_physics_process` while dormant and not cleared: scans group `player` for any living, on-foot player (local player
  or remote proxy, so any teammate walking into the yard wakes it) whose flat distance from the yard centre is at
  most `activation_radius`, and calls `_activate(candidate.global_position)`.
- `_activate(intrusion_position)`: sets active, emits `combat_started`, enables engagement on every living guard
  **first**, then calls `receive_assistance(intrusion_position)` on each of them. The two passes matter: the first
  guard entering `ALERT` emits an assistance request that must reach the others, which requires their engagement to
  be on already.
- `_on_assistance_requested(position, source)`: if cleared, ignore; if still dormant (a dormant guard was shot from
  outside the radius), `_activate(position)` and return; otherwise relay `receive_assistance(position)` to the other
  living guards.
- `_on_enemy_died(enemy)`: updates the alive count, emits `enemy_killed`; at zero alive, marks cleared (not active)
  and emits `combat_cleared`.
- Read-only API: `is_active()`, `is_cleared()`, `get_alive_count()`, `get_total_count()`, `get_enemies()`,
  `get_status_text()` (one word: `"DORMANT"`, `"ACTIVE"` or `"CLEARED"` - the HUD and debug overlay format their own
  lines from these).
- **Network replica (co-op client):** `set_network_replica(true)` disables local activation (`_physics_process` off,
  target cleared, `is_network_replica()` true). `apply_network_state(active, cleared, alive_count)` mirrors the host's
  lifecycle (carried reliably with a 0.5 s heartbeat): it updates the flags and alive count and emits `combat_started`
  or `combat_cleared` on the same transitions the host would, without any local guard dying logic. The HUD, debug
  overlay and tests read the same read-only API on clients.

### 6.7 Tracers (`CombatFx`)

`CombatFx` (group `combat_fx`) listens to `EventBus.gunshot_fired` with no per-shot node allocation: each event appends
`{from, to, colour, ttl 0.09 s, hit}` (colour amber for group `player`, red otherwise), capped at 24 entries (oldest
dropped). `_process` fades and expires entries and rebuilds one `ImmediateMesh` of line primitives with unshaded
vertex-colour material, drawn by a single `MeshInstance3D` that casts no shadow. `get_active_tracer_count()` is used by
the smoke test and debug overlay.

### 6.8 Wanted level and police response ("Heat", v0.5.0)

Milestone 06 adds a prototype **Heat** loop: rob the Quick Cash kiosk, get a wanted level with stars, face dispatched
police officers, and either get `BUSTED` or evade by letting the heat decay. Solo and the co-op host are
authoritative; a co-op client runs the same scene as a passive replica fed by `WantedSync` (section 7.8).

```text
scripts/systems/wanted_state.gd     WantedState (RefCounted)   pure heat / star / crime / decay rules (unit tested)
scripts/systems/wanted_director.gd  WantedDirector (Node3D)     kiosk robbery, crime events, police dispatch, BUSTED, evade
scenes/ai/police_officer.tscn       EnemyController (CharacterBody3D)  placeholder police officer, is_police = true
scripts/multiplayer/wanted_sync.gd  WantedSync (Node)           co-op replication of heat, officers, BUSTED, police FX
```

**WantedState (`scripts/systems/wanted_state.gd`, pure `RefCounted`).**

| Rule | Value |
| --- | --- |
| Heat range / stars | `MAX_HEAT = 100`, `MAX_STARS = 5`, `HEAT_PER_STAR = 20`; `stars = 0` at 0 heat, else `ceil(heat / 20)` capped at 5 (so 1..20 -> 1 star, 40 -> 2 stars) |
| Officer target | `get_officer_target() = stars * OFFICERS_PER_STAR (2)` (0..10) |
| `robbery` (`KIND_ROBBERY`) | `+40` heat; the only crime that starts a wanted level from 0 |
| `gunshot` (`KIND_GUNSHOT`) | `+8` heat, only while already wanted, at most once per `GUNSHOT_COOLDOWN = 0.35 s` |
| `guard_kill` / `police_kill` | `+20` / `+25` heat, only while already wanted |
| Grace / decay | every accepted crime resets `_grace_remaining = DECAY_GRACE (5.0 s)`; while wanted and grace is 0, `tick(delta)` removes `DECAY_RATE (8.0 heat/s)`; reaching 0 clears the wanted level (`wanted_cleared`) |
| Cap | heat clamps to `0..100`; `clear_wanted()` drops to 0 immediately and emits `wanted_cleared` when it was wanted |
| Display | `get_wanted_text()` = `WANTED [##---] 2/5` (`get_stars_bar()` = `#` × stars + `-` × remaining) |
| Replica mode | `set_replica(true)` makes `commit_crime()`, `tick()` and `clear_wanted()` no-ops; `apply_remote_heat(heat)` clamps finite heat into `0..100` (ignores non-finite values), emits `changed`/`stars_changed` on real changes and `wanted_cleared` on the wanted -> not wanted edge |
| Signals | `changed(stars, heat)`, `stars_changed(stars)`, `crime_committed(kind, added, heat)`, `wanted_cleared()` |

**WantedDirector (`scripts/systems/wanted_director.gd`, `Node3D`, group `wanted_director`, `@export kiosk_position =
(6.5, 0, 14.5)`).** Authored as `WantedDirector` in `test_range.tscn`.

- **Authority:** `is_authority()` is true in solo and on the co-op host, false on a client replica
  (`set_network_replica(true)` turns `state.set_replica(true)`, withdraws local officers, clears timers and disables
  physics processing). Only the authority ticks the state, dispatches, resolves BUSTED and clears on death. On a
  client `apply_remote_heat(heat)` mirrors the host heat into its `WantedState`.
- **Kiosk / robbery:** `is_player_near_kiosk(player)` is true for a living, on-foot `PlayerController` within
  `KIOSK_PROMPT_RADIUS = 3.2` m (flat XZ) of `kiosk_position`. `request_robbery(player)` (solo/host local player)
  requires authority and proximity; `host_request_robbery(proxy)` (host validating a client request) requires the
  proxy alive, on foot and within `3.2 + ROB_RANGE_TOLERANCE (2.0)` m - then commits `KIND_ROBBERY`, sets the
  dispatch origin to the kiosk and resets the retarget timer. There is no cooldown, reward or state change on the
  kiosk.
- **Crime events:** `EventBus.gunshot_fired` from a `PlayerController` while wanted -> `KIND_GUNSHOT`. Every guard in
  group `enemies` in the world is hooked once (`died`): when a guard/police officer with `was_killed_by_player()` dies
  it commits `KIND_GUARD_KILL` / `KIND_POLICE_KILL`; a police death (player-caused or not) also starts its corpse
  linger timer. Guards already dead before the hook are not retroactively counted.
- **Police dispatch:** while wanted, every physics tick `_update_dispatch(delta)` removes corpses that lingered
  `CORPSE_LINGER = 4.0` s, spawns officers from `scenes/ai/police_officer.tscn` until `_officers.size()` reaches
  `get_officer_target()` (2 per star), and withdraws excess officers oldest-first when stars drop (dead ones first).
  A new officer is named `PoliceOfficer_<n>`, placed on a `POLICE_SPAWN_RADIUS = 30` m ring around the crime origin
  (eight `RING_DIRECTIONS`, spawn cursor advances each spawn; x and z clamped to `MAP_LIMIT = 50`, y = 0.15; no
  geometry check), added as a child of the director and sent `receive_assistance(crime_origin)`. Officers are
  re-alerted to the **crime origin** every `RETARGET_INTERVAL = 2.0` s - they are not given the player's live
  position and must find the player by sight (32 m / 70 deg) and gunfire hearing like any guard. `officers_changed` is
  emitted when the roster size changes.
- **BUSTED:** while wanted, a living, on-foot player in group `player` (local player or a co-op proxy) within
  `BUSTED_RADIUS = 2.2` m (flat) of a living officer accumulates time in that officer's presence; leaving the radius
  resets that player's timer. Holding it for `BUSTED_TIME = 1.0` s calls `_bust_player(player)`: `state.clear_wanted()`,
  `show_busted_banner()` (banner visible `BUSTED_BANNER_TIME = 2.5` s, `get_banner_text()` = `BUSTED`), emit
  `busted(player)`, and either `player.apply_busted()` (solo/host local player) or
  `NetworkSession.wanted.notify_player_busted(peer_id)` (co-op proxy). Death does not cause BUSTED; it clears the
  wanted level instead (next bullet).
- **Evade / death:** heat decay to 0 emits `wanted_cleared` on `WantedState`; `_on_wanted_cleared()` withdraws every
  officer (freeing them and clearing corpse timers). A dead local player also clears the wanted level (no banner);
  in co-op a client player's death is reported by the owner client through `WantedSync._report_local_death` and the
  host calls `host_clear_wanted()`. `host_clear_wanted()` is the authority entry point (ignored on clients).
- **Accessors (HUD, F3 overlay, tests):** `is_authority()`, `is_network_replica()`, `is_wanted()`, `get_heat()`,
  `get_stars()`, `get_officer_target()`, `get_wanted_text()`, `get_rob_prompt_text()` (`[F]  Rob Quick Cash`),
  `get_kiosk_position()`, `is_busted_banner_visible()`, `get_busted_banner_time()`, `get_banner_text()`,
  `get_active_officers()` (local `_officers`, or the `WantedSync` replicas on a client), `get_officer_count()`,
  `get_alive_officer_count()`. `state` is the public `WantedState`.
- **Co-op:** `WantedSync.setup_world()` finds the director inside the world, makes it a replica on clients and
  replicates heat, officer spawns/despawns/snapshots, the BUSTED banner and police FX (section 7.8).

**Police officer tuning (`scenes/ai/police_officer.tscn`).** Same rig as the guard (placeholder capsules/boxes: blue
jacket, dark pants, cyan emissive visor and chest plate, dark gun), `EnemyController` on layer 8 / mask 3, group
`police`, `guard_id = &"police"`, `display_name = "Police Officer"`, `is_police = true`, `max_health 70`,
`move_speed 2.1`, `chase_speed 4.0`, `combat_speed 2.8`, `retreat_speed 4.4`, `vision_range 32`, `vision_half_angle_deg
70`, `fire_range 22`, `fire_interval 1.1`, `fire_damage 8`, `aim_spread_degrees 2.0`, `rng_seed 4040`; other tuning
fields keep the guard defaults. They are not part of `CombatEncounter` (it only gathers its own guard children), so
spawning police never wakes or clears the west yard. In a co-op client world a replicated officer is named
`PoliceOfficerNet_<unit id>` and runs the same inert `EnemyController` replica mode as a guard (`set_network_replica`,
`apply_network_state`).

## 7. Co-op networking (v0.4.0, extended in v0.5.0)

Milestone 05 adds a **LAN co-op session for up to three players** (host + two clients) on top of the single-player
prototype. It uses Godot's built-in high-level multiplayer API with `ENetMultiplayerPeer` - no addon, plugin or
external service. Solo play never enters this code: `NetworkSession` stays `OFFLINE`, every `is_online()` branch is
false and every gameplay path behaves exactly as in solo play. Milestone 06 (v0.5.0) extends the layer with a fourth
sync node, `WantedSync` (section 7.8), bumps `NetRules.PROTOCOL_VERSION` to **2**, and adds host-side validation of
kiosk robbery requests; the 0.4.0 pieces below are otherwise unchanged except where marked.

> Scope note: the referenced `PROJECT_OUTLAW_GDD_TDD_v1.md` and `PROJECT_OUTLAW_MASTER_PROMPT_v1.md` are not in the
> repository, so this is a designed **prototype** scope with explicit limits (sections 7.7 and 7.8), not a claim of
> matching an unseen Milestone 05/06 specification.

### 7.1 Transport, limits and authority

| Concern | Decision |
| --- | --- |
| Transport | `ENetMultiplayerPeer` over UDP; default port `NetRules.DEFAULT_PORT = 27015`, default address `127.0.0.1` (hostname or IPv4 text accepted, `NetRules.is_valid_address`) |
| Players | `NetRules.MAX_PLAYERS = 3`: host is peer id 1 / slot 0, clients get the lowest free slot (1, 2). The host calls `create_server(port, MAX_PLAYERS)` so a fourth joiner reaches the roster check and receives a clean `_join_rejected("Session is full (3 players max).")` instead of an opaque transport error |
| Build match | `NetRules.PROTOCOL_VERSION = 2` (v0.4.0 was 1; bumped for the `WantedSync` RPCs) is sent in `_hello`; a different value is rejected with `Protocol mismatch — host is running a different build.` Bump the version whenever the RPC layout changes |
| Names | `NetRules.sanitize_player_name`: strips control characters, trims, truncates to `MAX_NAME_LENGTH = 16`, falls back to `DEFAULT_NAME = "OUTLAW"` |
| Spawns | `NetRules.SPAWN_POINTS = [(0, 0.05, 16), (-2.6, 0.05, 17), (2.6, 0.05, 17)]`, one per slot; slot 0 is the solo player start. `spawn_position(slot)` / `spawn_transform(slot)` clamp the slot |
| Network index | Vehicles and guards are indexed by **node name** (sorted `String(a.name) < String(b.name)`) so every peer agrees on index 0, 1, ... without hashing |
| Solo | `NetworkSession.mode == OFFLINE`, `is_online()` false, no sync nodes touch the world |

**Authority model.** The host is authoritative for guard AI, guard hitscan damage, the encounter lifecycle, all
vehicle physics (parked cars, traffic autopilot, remote drivers), the wanted level and police AI (v0.5.0), and hit
resolution for client shots. Each peer is authoritative for **its own player's** locomotion, ammo/current weapon,
fire-rate, recoil and health regeneration: those are simulated locally and reported in the 20 Hz player snapshot,
not re-simulated by the host. The host validates what clients ask it to do (table below) and never trusts a client's
claim of damage dealt to guards.

Host-side validation of client requests:

- **Player state** (`PlayerSync._submit_state`): sender must be in the roster; position, velocity and yaw must be
  finite; otherwise the packet is dropped. The host applies it to the sender's proxy and relays it to the other
  clients.
- **Shot** (`CombatSync._submit_player_shot`): sender is a roster client (not peer 1), its proxy exists, is alive and
  on foot; origin is finite and within `NetRules.MAX_SHOT_ORIGIN_OFFSET = 6.0` m of the proxy; weapon id is one of
  the loaded `WeaponData` resources; pellet directions go through `NetRules.clamp_pellet_directions` (drops
  non-finite or shorter-than-`MIN_DIRECTION_LENGTH = 0.5` vectors, normalizes the rest, caps the count at
  `min(weapon.pellets, MAX_PELLETS = 16)`); an empty result is dropped. The host raycasts mask
  `PlayerCombat.HIT_MASK` excluding the shooter's proxy and calls `receive_hit` on whatever is hit.
- **Vehicle enter** (`VehicleSync._request_enter`): sender in roster, has a proxy, proxy alive and not already
  driving, vehicle index valid, `vehicle.can_enter()` (enterable, not wrecked, empty), and the proxy is on foot
  within `2.2 + ENTER_RANGE_TOLERANCE (1.5)` m of the car (`vehicle.is_position_in_interaction_range`). The
  tolerance absorbs proxy interpolation/snapshot lag.
- **Vehicle exit / reset / drive input** (`_request_exit`, `_request_reset`, `_drive_input`): sender's proxy must
  currently be the driver of that vehicle; throttle/steer must be finite; `VehicleController.set_remote_drive_input`
  clamps them. A remote driver with no fresh input for `NetRules.DRIVE_INPUT_TTL = 0.3` s is driven with zero input
  (coast/brake to rest), so a client that pauses or stalls cannot leave a car accelerating forever.
- **Guard damage to players** is decided only on the host and routed to the owner (section 7.5); a client never
  applies damage to another peer.
- **Kiosk robbery** (`WantedSync._request_robbery`, v0.5.0): sender must be a roster client (not peer 1) with a
  proxy in the world; the host calls `WantedDirector.host_request_robbery(proxy)`, which requires the proxy to be
  alive, on foot and within `KIOSK_PROMPT_RADIUS + ROB_RANGE_TOLERANCE = 5.2` m (flat) of the kiosk. Silently ignored
  otherwise. The host does not rate-limit robbery requests (the kiosk has no cooldown, so a repeated request just
  adds +40 heat again, capped at 100).
- **Client death report** (`WantedSync._report_local_death`, v0.5.0): sender must be a roster client with a proxy;
  the host then clears the shared wanted level. This is trusted once the sender has a proxy - there is no further
  health verification (section 7.8 limitations).

### 7.2 Session lifecycle and roster

`NetworkSession` (`scripts/multiplayer/network_session.gd`, autoload, `PROCESS_MODE_ALWAYS`) owns the session:

- `enum Mode { OFFLINE, JOINING, HOST, CLIENT }`, `mode`, `roster` (`peer_id -> {slot, name}`), `world_key`,
  `local_slot`; signals `session_started(world_key, slot)`, `session_ended(reason)`, `join_failed(reason)`,
  `roster_changed`.
- `host_game(port, player_name, key = "test_range") -> Error`: validates the port/key, creates the `ENetMultiplayerPeer`
  server, sets `mode = HOST`, `local_slot = 0`, seeds the roster with `{1: {slot: 0, name}}`. A failed
  `create_server` (for example port in use) returns the ENet error to `Main`, which shows it on the menu.
- `join_game(address, port, player_name) -> Error`: validates address/port, creates the ENet client, sets
  `mode = JOINING`. On `connected_to_server` it sends `_hello(name, PROTOCOL_VERSION)`.
- `_hello` (host): rejects a protocol mismatch or a full session with `_reject_peer(sender, reason)` (reliable
  `_join_rejected(reason)`, then `disconnect_peer` after `REJECT_DISCONNECT_DELAY = 0.25` s so the reason arrives
  first). Otherwise assigns the lowest free slot via `NetRules.next_free_slot`, broadcasts `_roster_sync`, and if
  the host world is already running sends `_start_session(world_key, slot, roster)` to the new client.
- `_start_session` (client, only while `JOINING`): stores roster/world/slot, switches to `CLIENT`, emits
  `session_started(world_key, slot)`; `Main` loads that world key (an unknown key ends the session and reports
  `JOIN FAILED — host chose an unknown world '<key>'.`).
- `attach_world(world)`: called by `Main._finish_loading` while online; calls `setup_world` on `Players`, `Vehicles`,
  `Combat` and `Wanted`. On the host it marks the world ready and sends `_start_session` to every roster client
  already connected (clients that joined before the host finished loading). `detach_world()` is called before the
  world is freed and resets all four sync nodes.
- **Failure paths:** `connection_failed` during `JOINING` -> `join_failed("Could not reach host at <addr>:<port>.")`;
  no answer within `JOIN_TIMEOUT_SEC = 6.0` s -> `join_failed("Connection timed out.")`; `server_disconnected` during
  `JOINING` -> `join_failed("Host closed the connection during join.")`.
- **End paths:** the host's `end_session()` sends reliable `_host_closed("Host ended the session.")` to every
  connected client, resets sync nodes and emits `session_ended("")`; clients drop their sync state and emit
  `session_ended(reason)`. `_host_closed` emits `Host ended the session.`; a transport-level `server_disconnected`
  while `CLIENT` emits `Disconnected from host.` **Close flush (v0.5.0 fix):** when at least one client was sent
  `_host_closed`, the host pumps the multiplayer API once (`multiplayer.poll()`) and keeps the ENet peer open for
  `CLOSE_FLUSH_SECONDS = 0.25` s of real time (`_close_peer_after_flush(peer)`, which bails out if the session
  already replaced the peer) before closing it, so the reliable notice is flushed first. An earlier 2-process-frame
  flush was too short at headless frame rates (>1000 fps) and still lost the race. Disconnecting with no client to
  notify (or after a failed host start) closes immediately. In the recorded runs after the time-based flush every
  client reported `Host ended the session.`; it is a delay, not an acknowledgement, so an abrupt host process death
  (no `_host_closed` sent) still falls back to ENet's disconnect timeout and `Disconnected from host.`.
- **Peer leave:** on `_on_peer_disconnected` the host removes the peer from the roster, releases any vehicle it was
  driving (`VehicleSync.on_peer_left` -> `exit_driver`, broadcast empty driver), removes its proxy
  (`PlayerSync.on_peer_left`), then broadcasts the new roster. Remaining vehicles return to the host's next
  snapshot stream. The freed slot is reused by the next joiner (`next_free_slot`).
- **Resume:** none. There is no reconnect or mid-session handshake; a late joiner receives the roster and then
  converges through the periodic state (encounter status / vehicle drivers every `STATE_HEARTBEAT_INTERVAL = 0.5` s,
  guard snapshots at 10 Hz, vehicle snapshots at 20 Hz, player snapshots as soon as it spawns; since v0.5.0 also the
  wanted heat and every live police officer spawn on the same 0.5 s heartbeat and on `roster_changed`). The host
  pushes encounter state and every vehicle's driver immediately on `roster_changed`.
- **Pause:** local only. `Main`'s pause pauses the local scene tree as before; it does not pause other peers or the
  host's simulation. `NetworkSession` and its sync children keep processing while the local tree is paused
  (`PROCESS_MODE_ALWAYS` is inherited from the autoload) so RPCs and session timers stay serviced.

### 7.3 Sync nodes and RPC protocol

`NetworkSession._ready()` creates four fixed-name children so every peer resolves the same RPC paths:
`NetworkSession/Players` (`PlayerSync`), `NetworkSession/Vehicles` (`VehicleSync`),
`NetworkSession/Combat` (`CombatSync`) and `NetworkSession/Wanted` (`WantedSync`, v0.5.0). All RPC methods start with
`_` and are declared with explicit `@rpc(mode, call_remote, channel)` annotations; `authority` RPCs are host-to-client
only and `any_peer` RPCs always validate the remote sender (`multiplayer.get_remote_sender_id()`) on the host.
Clients call host RPCs with `rpc_id(1, ...)`; the host calls clients with `rpc_id(peer_id, ...)` or broadcasts with
`rpc(...)` (the host is the authority, so a plain broadcast reaches clients).

| Node | RPC | Direction | Transfer | Purpose |
| --- | --- | --- | --- | --- |
| `NetworkSession` | `_hello(name, protocol)` | client -> host | reliable | join request + protocol version |
| | `_roster_sync(roster)` | host -> clients | reliable | authoritative roster after changes |
| | `_start_session(world_key, slot, roster)` | host -> client | reliable | accepted: load world, enter CLIENT |
| | `_join_rejected(reason)` | host -> client | reliable | protocol mismatch / session full |
| | `_host_closed(reason)` | host -> client | reliable | deliberate host shutdown |
| `PlayerSync` | `_submit_state(pos, vel, yaw, flags, vehicle_index, health)` | client -> host | unreliable_ordered | this client's own player state |
| | `_relay_state(peer_id, pos, vel, yaw, flags, vehicle_index, health)` | host -> clients | unreliable_ordered | one peer's state (host itself is peer 1) |
| | `_receive_damage(amount, source)` | host -> owner | reliable | apply host-resolved damage to the local player |
| `VehicleSync` | `_request_enter(index)` / `_request_exit()` / `_request_reset(index)` | client -> host | reliable | driver requests, validated on the host |
| | `_drive_input(index, throttle, steer, handbrake)` | client -> host | unreliable_ordered | 30 Hz driving input from a remote driver |
| | `_driver_changed(index, driver_peer)` | host -> clients | reliable | authoritative driver (peer id, 0 = empty); re-sent every 0.5 s and on roster change |
| | `_driver_exited(index, peer_id, exit_position)` | host -> clients | reliable | host-chosen exit spot for the owner client |
| | `_vehicle_snapshot(index, transform, lin_vel, ang_vel, engine_hp, body_hp)` | host -> clients | unreliable_ordered | 20 Hz vehicle state |
| `CombatSync` | `_enemy_snapshot(index, pos, facing_yaw, health, dead)` | host -> clients | unreliable_ordered | 10 Hz guard state |
| | `_encounter_state(status_code, alive)` | host -> clients | reliable | 0 dormant / 1 active / 2 cleared + alive count; on change and 0.5 s heartbeat |
| | `_submit_player_shot(weapon_id, origin, directions)` | client -> host | reliable | shot for authoritative hit resolution |
| | `_fx_player_shot(shooter_peer, origin, end, hit)` | host -> clients | reliable | player-shot tracer/gunshot event for other peers |
| | `_fx_enemy_shot(index, origin, end, hit)` | host -> clients | reliable | guard-shot tracer/gunshot event (FX only) |
| `WantedSync` (v0.5.0) | `_wanted_state(heat)` | host -> clients | reliable | authoritative heat; on star/wanted change, >= `HEAT_BROADCAST_STEP` (1.0) heat, 0.5 s heartbeat and roster change |
| | `_police_spawn(unit_id, pos, facing_yaw, health)` | host -> clients | reliable | new officer replica (`PoliceOfficerNet_<unit_id>`); re-sent on roster change and 0.5 s heartbeat |
| | `_police_despawn(unit_id)` | host -> clients | reliable | officer withdrawn/corpse removed |
| | `_police_snapshot(unit_id, pos, facing_yaw, health, dead)` | host -> clients | unreliable_ordered | 10 Hz (`ENEMY_SYNC_INTERVAL`) officer state |
| | `_fx_police_shot(unit_id, origin, end, hit)` | host -> clients | reliable | police-shot tracer/gunshot event (FX only, re-emits `EventBus.gunshot_fired`) |
| | `_busted_banner()` | host -> clients | reliable | show the `BUSTED` banner on every client |
| | `_player_busted()` | host -> owner | reliable | the owner client calls `apply_busted()` on its local player |
| | `_request_robbery()` | client -> host | reliable | kiosk robbery request, validated against the sender's proxy |
| | `_report_local_death()` | client -> host | reliable | owner reports its alive -> dead transition; host clears the shared wanted level |

Cadence constants live in `NetRules`: `PLAYER_SYNC_INTERVAL = 0.05` (20 Hz), `VEHICLE_SYNC_INTERVAL = 0.05`
(20 Hz), `ENEMY_SYNC_INTERVAL = 0.1` (10 Hz), `STATE_HEARTBEAT_INTERVAL = 0.5`, `DRIVE_INPUT_TTL = 0.3`; a client
sends drive input at `VehicleSync.DRIVE_INPUT_INTERVAL = 1 / 30` s. `WantedSync` uses `ENEMY_SYNC_INTERVAL` for
police snapshots, `STATE_HEARTBEAT_INTERVAL` for its heartbeat and its own `HEAT_BROADCAST_STEP = 1.0`.

Accessors used by tests and UI: `NetworkSession` `is_online()`, `is_host()`, `is_client()`, `is_joining()`,
`get_local_peer_id()`, `get_mode_name()` (`"HOST"` / `"CLIENT"` / `"JOINING"` / `"OFFLINE"`), `get_local_slot()`,
`get_local_name()`, `get_local_player()`, `get_peer_ids_sorted()`, `get_roster_names()` (names in slot order);
`PlayerSync` `get_proxy(peer_id)`, `get_player_node(peer_id)`, `get_proxy_count()`, `peer_id_of_node(node)`,
`get_local_player()`, `get_world()`; `VehicleSync` `get_vehicle_index()`, `get_vehicle_by_index()`, `get_vehicles()`,
`get_local_driving_index()`, `get_driver_peer_id()`; `CombatSync` `get_enemy_by_index()`, `get_enemy_count()`;
`WantedSync` `get_director()`, `get_replicas()`, `get_officer_count()`, `get_alive_officer_count()`.

### 7.4 Player and vehicle replication

**Player (`PlayerSync`).** Every peer samples its **local** `Player` at 20 Hz: position (for a driver, the
vehicle's `get_driver_seat_world()`), velocity, visual yaw, packed flags (`NetRules.pack_flags`: dead, driving,
aiming, moving, sprinting), `vehicle_index` (-1 unless driving) and health. Clients send `_submit_state`;
the host applies it to the sender's proxy and relays it to the remaining clients; the host broadcasts its own
state as peer 1. Snapshots are never acknowledged or replayed - the proxy simply interpolates toward the latest
target (`apply_remote_state`).

- `setup_world(world)` takes `world.get_node_or_null("Player")` as the local player, calls
  `apply_network_spawn(NetRules.spawn_position(local_slot))` (slot 0 is the scene start; clients move to their
  slot spawn once) and then `sync_roster()`.
- `sync_roster()` / `on_roster_updated()` reconciles proxies with the roster: for every other peer id it instances
  `scenes/player/player.tscn`, names it `RemotePlayer_<peer_id>`, calls `configure_remote(peer_id)` **before**
  adding it to the world, places it at that peer's slot spawn, and frees proxies whose peer left. Proxies live in
  the world subtree (`PROCESS_MODE_PAUSABLE`) and are created on every peer (on a client, a proxy exists for the
  host and for the other client). The host's slot-0 player is a normal local player, not a proxy.
- Proxy bodies are `PlayerController` in remote mode (section 4): layer 2, mask 0, no input/camera/health, inert
  `PlayerCombat`, snapshot interpolation at 18/s, snap when more than `PROXY_SNAP_DISTANCE = 8.0` m away or while
  driving. A driving proxy is hidden and rides its vehicle's seat; a dead proxy lies tipped over with its capsule
  disabled.
- **Damage routing:** the host calls `route_damage_to_owner(peer_id, amount, source)` (for example from
  `EnemyController` hitting a proxy); it validates host role, non-host peer, non-positive amounts and non-finite
  sources, then sends reliable `_receive_damage(amount, source)` to that client, which calls
  `local.apply_damage(amount, source)` on its own `HealthPool`. Regeneration, death and respawn therefore run in the
  owner's normal code, and the resulting health (or death flag) comes back to the proxy in the next 20 Hz snapshot.

**Vehicle (`VehicleSync`).** `setup_world(world)` collects the world's `VehicleController` nodes in group `vehicles`
sorted by node name, assigns each a network index and (on clients) freezes it into a replica
(`set_network_replica(true)` plus `set_network_replica_driver(null)` - section 5.2).

- **Host tick:** every 0.5 s or on any change, and on every roster update, the host broadcasts
  `_driver_changed(index, driver_peer)` where `driver_peer` is 1 for the host's local player, a client peer id for
  a proxy, or 0 when empty. It broadcasts `_vehicle_snapshot` at 20 Hz for every vehicle (parked, traffic,
  player-driven): transform, linear/angular velocity, engine and body health. Clients apply snapshots in
  `apply_network_snapshot` (validated finite); the frozen static replica follows at 18/s with a 4 m snap and mirrors
  engine/body health through `VehicleDamage.sync_health`. A client replica never runs vehicle physics, autopilot,
  obstacle sensing or collision damage.
- **Client enter:** `PlayerController` on a client does not call `vehicle.enter()`; `interact` calls
  `VehicleSync.request_enter(vehicle)`. The host validates (section 7.1), resets remote input, seats the client's
  **proxy** as driver of the real car (`set_network_replica_driver(proxy)`), and broadcasts
  `_driver_changed(index, sender)`. On the owner client `_driver_changed` sees itself as driver, calls
  `vehicle.enter(local)` on its own replica (so the car's driver slot points at the local player for HUD/camera) and
  `local.begin_network_drive(vehicle)`: the local body hides, disables its capsule, snaps to the seat anchor each
  tick, activates the chase camera and reports `DRIVING`. On other clients `_driver_changed` seats that peer's proxy
  in the replica. If the car is occupied, wrecked, not enterable or too far, the host ignores the request; the
  client stays on foot (there is no rejection message).
- **Remote driving:** while driving, the owner client sends `_drive_input(index, throttle, steer, handbrake)` at
  30 Hz from the `move_*`/`handbrake` actions. The host stores it with `VehicleController.set_remote_drive_input`;
  the vehicle's driver branch in `_drive()` uses it exactly like local input, and expires to zero after 0.3 s
  without a packet. The car stays a normal host-simulated `VehicleBody3D`; all peers see its result through the
  20 Hz snapshots.
- **Client exit:** `interact` while driving calls `request_exit()`. The host finds the vehicle the proxy drives,
  chooses the exit spot with `proxy.choose_exit_position(vehicle)` (the normal `VehicleExit` placement), calls
  `vehicle.exit_driver()` on the real car, clears `_broadcast_driver_ids[i]`, broadcasts `_driver_changed(i, 0)`
  then reliable `_driver_exited(i, sender, exit_position)`. On the owner client `_driver_exited` leaves the local
  replica roadworthy seat and calls `local.end_network_drive(exit_position)`, which places the local player at the
  host-chosen spot with the normal two-tick capsule re-enable; other clients clear the proxy from the replica via
  `_driver_changed`. On a client, `reset_vehicle` while driving sends `request_reset(index)` instead of calling
  `reset_upright()` locally; the host validates that the sender drives that car and resets it, and the next
  snapshots carry the new pose. Replicas ignore local `reset_upright()`.
- **Disconnect:** `on_peer_left(peer_id)` on the host calls `exit_driver()` on any car that peer was driving and
  broadcasts `_driver_changed(index, 0)`; the next snapshot shows it empty and parked/autopiloting.

### 7.5 Combat replication and damage routing

**Guards (`CombatSync` + `EnemyController` replica).** `setup_world(world)` resolves the encounter
(`combat_encounter` group inside the world) and the guard list (`encounter.get_enemies()`, else group `enemies`
sorted by node name inside the world). On the host it connects every guard's `shot_fired` to
`_on_enemy_shot_fired`, which forwards reliable `_fx_enemy_shot(index, origin, end, hit)` to clients. On clients
the guards are switched to `set_network_replica(true)` (inert: `_physics_process` off, hearing disconnected, no
target/AI/firing) and the encounter to `set_network_replica(true)`.

- Host `_physics_process`: every `ENEMY_SYNC_INTERVAL` (0.1 s) broadcasts `_enemy_snapshot(index, position,
  facing_yaw, health, dead)` for each guard; the encounter state is sent reliably whenever its status code changes
  or every 0.5 s, and immediately on a roster change.
- Client guards apply snapshots in `EnemyController.apply_network_state(pos, facing_yaw, health, dead)`: health goes
  through `HealthPool.sync_health` (clamped, `health_changed` only, never `died`), the pose interpolates in
  `_process` at 16/s (snap beyond 6 m), and a replicated death snaps to the normal tipped-over pose with the capsule
  disabled. Clients read the same HUD/overlay accessors as the host.
- Client encounter `apply_network_state(active, cleared, alive_count)` mirrors the host status and alive count and
  emits `combat_started` / `combat_cleared` on the same transitions the host would. No client-side guard death
  logic runs.

**Player shots.** On a client (`NetworkSession.is_client()`), `PlayerCombat` still spends ammo, rolls spread,
applies recoil, starts the attack pulse, and raycasts local replicas **for prediction only** (tracer end, hit
marker, `_shots_hit`); it does not apply damage. It then calls
`CombatSync.submit_player_shot(weapon_id, origin, directions)` with the camera origin and the per-pellet directions.
The host validates and clamps the request (section 7.1), raycasts each direction with `PlayerCombat.HIT_MASK`
excluding the shooter's proxy, applies `WeaponBallistics.compute_damage(data, distance)` through
`collider.receive_hit(damage, end, normal, proxy.global_position, true)` (so guards/police lose health on the host,
call their normal `receive_hit` and - since v0.5.0 - attribute the kill to the player via `from_player = true`),
emits `EventBus.gunshot_fired(proxy, origin, tracer_end, tracer_hit, GUNSHOT_LOUDNESS)` for
guard/police hearing and the host's own tracer, and broadcasts the first pellet's `_fx_player_shot(sender, origin,
tracer_end, tracer_hit)`. On the host `broadcast_player_shot_fx(1, ...)` does the same for the host's own shots
right after local resolution; the guard-hearing event for host shots is the normal local `gunshot_fired`.

**Guard shots and damage to players.** The host's guards fire and raycast normally against any `PlayerController`
(local player or proxy). A hit on a proxy calls `PlayerController.apply_damage` on the host, which in remote mode
routes the amount to the owner through `PlayerSync.route_damage_to_owner`; a hit on the host's own player applies
locally. Clients never run guard hitscan and never apply guard damage themselves.

**FX.** `_fx_player_shot` and `_fx_enemy_shot` on clients re-emit `EventBus.gunshot_fired` with the shooter node
resolved by peer id or guard index, so `CombatFx` draws the same tracers on every peer. A client ignores its own
echoed `_fx_player_shot` (it already drew its prediction). Guard shots on clients are marksmanship-independent FX:
the client's guard replica never fires, so the host's `_fx_enemy_shot` is the only source of guard tracers there.
Likewise police shot FX arrive through `WantedSync._fx_police_shot` (section 7.8) and are forwarded as FX-only
tracer events; neither guard-shot nor police-shot FX replication is deterministically asserted by the network test.

**Replica setters (pure, unit tested).** `HealthPool.sync_health(value)` and `VehicleDamage.sync_health(engine,
body)` overwrite replica values from snapshots: clamp to `0..max`, emit `health_changed` only on an actual change,
emit `engine_disabled` / `wrecked` once on a transition into the disabled state, and never emit `damaged`,
`healed` or `died` (see sections 6.3 and 5.4).

### 7.6 Co-op UI and status strings

- **Main menu (`scenes/ui/main_menu.tscn` + `scripts/ui/main_menu.gd`):** a `CoopPanel` titled
  `CO-OP SESSION   ·   LAN   ·   UP TO 3 PLAYERS` with `Callsign` (default `OUTLAW`), `Host address` (default
  `127.0.0.1`), `Port` (default `27015`), buttons `HOST CO-OP SESSION` and `JOIN SESSION`, a status line and the
  hint `Host first, then have up to two players join the same address and port. All players need the same build.
  LAN only in this prototype.` The footer reads `BUILD 0.5.0   ·   GODOT 4.8-stable (official)   ·   HEAT &
  POLICE PROTOTYPE` (v0.4.0 read `CO-OP NETWORKING PROTOTYPE`). Signals: `host_pressed(address, port, player_name)`,
  `join_pressed(address, port, player_name)`; accessors: `get_coop_status_text()`,
  `set_coop_controls_enabled(enabled)`. The menu validates with `NetRules` (`parse_port`, `is_valid_address`,
  `sanitize_player_name`) before emitting. Status line colours: neutral grey (default), green (non-error status),
  red (error).
- **Menu status strings** (UTF-8 source; em dash `—` and middle dot `·` are intentional, see
  [CODING_STANDARDS.md](CODING_STANDARDS.md)): default `Solo: press PLAY. Co-op: host or join a LAN session.`;
  validation `INVALID PORT — use 1024-65535.`, `INVALID ADDRESS — enter a host name or IP address.`; host failures
  `HOST FAILED — could not open port <port> (error <n>).`; hosting `HOSTING on port <port> — waiting for up to 2
  players...`; join start `Connecting to <addr>:<port>...`; join errors `JOIN FAILED — could not start the
  connection (error <n>).`, `JOIN FAILED — host chose an unknown world '<key>'.`, `JOIN FAILED — <reason>`; end
  reasons shown after returning to the menu: `Host ended the session.`, `Disconnected from host.`,
  `Host closed the connection during join.`, `Connection timed out.`, `Could not reach host at <addr>:<port>.`,
  `JOIN FAILED — Protocol mismatch — host is running a different build.`, `JOIN FAILED — Session is full (3 players
  max).` The menu's `open()` resets the status line to the default and re-enables the co-op controls; a non-empty
  `session_ended(reason)` is written after `open()` so the reason stays visible.
- **HUD:** `CoopLabel` in the `InfoPanel` (objective line `Milestone 06 — wanted level & police response (Heat)`,
  footer `v0.5.0 · HEAT & POLICE PROTOTYPE`; v0.4.0 read `Milestone 05 — three-player co-op networking (LAN)` /
  `v0.4.0 · CO-OP NETWORKING PROTOTYPE`). While `NetworkSession.is_online()` it is visible and shows
  `CO-OP  ·  HOST|CLIENT  ·  n/3  ·  NAME / NAME` (names in slot order, `get_roster_names()`), refreshed with the
  HUD's 10 Hz poll; offline it is hidden with empty text. Accessors: `get_coop_text()`, `is_coop_label_visible()`.
  While online the HUD resolves the local player through `NetworkSession.get_local_player()` instead of the
  group lookup, so every peer's HUD reports its own health/weapon/vehicle state. Driving a host-confirmed car on a
  client shows the same vehicle panel (speed, gear, health, status) because the replica mirrors the host's
  vehicles.
- **F3 debug overlay:** in a session it appends a `NETWORK` block after the existing blocks:
  `Mode           <mode>   Slot <slot>`, `Peers          <roster size> / 3`, `Roster         NAME / NAME`. It also
  reads the local player through `NetworkSession.get_local_player()` while online. Since v0.5.0 the overlay also has
  a `WANTED` block (section 9.2) fed by the local `WantedDirector` / its replica, so every peer sees the shared heat
  and officer counts.
- **Heat widgets on a client:** `WantedLabel`, `RobPrompt` and `BustedBanner` read the local `WantedDirector` on every
  peer. On a client that director is a replica whose heat comes from `_wanted_state`, whose officers are the
  `WantedSync` replicas, and whose banner is triggered by `_busted_banner`; the rob prompt is computed locally from
  the client's own player position near the kiosk (pressing `F` sends a request the host validates).

### 7.7 Limitations and boundaries

- **LAN only:** no relay, NAT traversal, matchmaking, lobby, ready-up, chat, voice, dedicated server, reconnect or
  mid-session resume. Everyone runs the same build/protocol version; a mismatch is rejected.
- **Three players** (host + 2 clients) by `NetRules.MAX_PLAYERS`; the transport allows three client connections so
  a fourth joiner gets the clean full-session rejection.
- **Pause is local only;** pausing does not freeze other peers or the host's simulation. There is no shared pause
  or vote-to-pause.
- **Client-authoritative movement/ammo/fire-rate/regeneration:** the host validates the listed requests (shot
  sender/state/weapon/origin/pellet cap/directions, vehicle enter/exit/reset range and driver identity, finite drive
  input with a 0.3 s expiry) but does not simulate client locomotion, ammo counts or regeneration. This is not an
  anti-cheat design.
- **Predicted client feedback:** hit markers and tracers on a shooting client come from its local replicas before
  the host's authoritative damage result arrives via guard health snapshots.
- **Non-colliding proxies:** remote players are layer 2 with mask 0 so they cannot push or wreck host-authoritative
  vehicles or collide with world geometry; they are visible to guard vision/shots. A proxy interpolating across the
  world is not blocked by walls.
- **No full state snapshot handshake:** late joiners converge from the periodic snapshots/heartbeats; a new client
  sees the current encounter status, guard poses/health, vehicle drivers/poses and (since v0.5.0) the wanted heat
  and live police officers shortly after loading, but there is no replay of shot FX/events from before it joined.
- **Deliberate host close flushes the notice (v0.5.0 fix):** the host pumps `multiplayer.poll()` and keeps ENet open
  for `CLOSE_FLUSH_SECONDS = 0.25` s after queueing `_host_closed`, so a normal quit reports
  `Host ended the session.` on clients (every recorded run after the switch to a time-based flush did). This is a
  time delay rather than an acknowledgement, so it is not a hard guarantee under a stalled transport; the network
  test still accepts either `Host ended the session.` or `Disconnected from host.`. An abrupt host process death
  (no `_host_closed` was ever sent) falls back to ENet's disconnect timeout and reports `Disconnected from host.`.
- **Guard and police shot FX** are forwarded to clients as FX-only events and are not deterministically asserted by
  the network integration test. Player shot FX, hit submission and damage are asserted.
- **No co-op performance measurements:** the automated network test runs four headless peers on loopback; there
  are no bandwidth, latency, jitter or co-op rendering measurements (see [PERFORMANCE.md](PERFORMANCE.md)).
- **Single world:** only the existing `test_range` world is registered; the session stores `world_key` so another
  world can be added to `Main.GAMEPLAY_SCENES` later.
- **Co-op Heat limits (v0.5.0):** one shared team wanted level on the host (no per-player heat; any player's death
  clears it for everyone); heat updates are coarse (a reliable update on star/wanted change or >= 1 heat point, plus
  the 0.5 s heartbeat, so clients can lag by up to about one heat point); the host trusts a client's
  `_report_local_death` once the sender has a proxy; a client's BUSTED respawn is applied through `_player_busted`
  without host-side position verification; police are not simulated on clients at all. Details in section 7.8.

### 7.8 Wanted replication and co-op Heat (v0.5.0)

`WantedSync` (`scripts/multiplayer/wanted_sync.gd`, `class_name WantedSync`, `NetworkSession/Wanted`) replicates the
`WantedDirector` state. It keeps the 0.4.0 pattern: only the host runs the authoritative simulation and clients run
inert replicas. All state is cleared on `detach_world()` / `reset()` (unit ids, host unit maps, replicas, last
broadcast heat/stars, local dead flag).

- **World setup:** `setup_world(world)` resolves the `wanted_director` node inside the world (ignored if outside the
  world); on a client it calls `director.set_network_replica(true)` so the client director stops ticking heat,
  dispatch, decay and BUSTED detection and mirrors host heat instead.
- **Host heat broadcast:** `_host_tick(delta)` accumulates `STATE_HEARTBEAT_INTERVAL` (0.5 s) for a full state push
  (`_broadcast_state(true)`: `_wanted_state(heat)` plus one `_police_spawn` per live officer so late joiners and
  clients that missed a spawn converge) and resets the heartbeat. Between heartbeats it broadcasts `_wanted_state`
  whenever the wanted/not-wanted flag changes, the star count changes, or the heat differs from the last broadcast
  by at least `HEAT_BROADCAST_STEP = 1.0`; any of those resets the heartbeat accumulator. `on_roster_updated()` (host)
  also calls `_broadcast_state(true)` immediately so a new joiner does not wait for the heartbeat.
- **Host officer units:** `_sync_host_units()` lists `director.get_active_officers()`, assigns each new officer the
  next `unit_id`, stores integer `instance_id -> unit_id` maps (never object references, because officers are freed
  on withdrawal/corpse cleanup), connects its `shot_fired` to `_fx_police_shot` bound to that unit id, broadcasts
  `_police_spawn(unit_id, position, facing_yaw, health)` (reliable), and broadcasts `_police_despawn(unit_id)` for
  units no longer present. `_officer_for_unit(unit_id)` resolves `instance_from_id()` and checks
  `is_instance_valid()` before casting. `_host_tick` sends `_police_snapshot(unit_id, pos, facing_yaw, health, dead)`
  every `NetRules.ENEMY_SYNC_INTERVAL` (0.1 s) as `unreliable_ordered`.
- **Client replicas:** `_police_spawn` ignores non-finite data, instantiates `scenes/ai/police_officer.tscn` as
  `PoliceOfficerNet_<unit_id>`, adds it to the world (`PROCESS_MODE_PAUSABLE`), places it, calls
  `set_network_replica(true)` (inert: no AI, no firing, no hearing, `_physics_process` off) and
  `apply_network_state(pos, facing_yaw, health, false)`. A duplicate spawn for an existing unit just refreshes its
  state. `_police_snapshot` updates the replica (interpolated by `EnemyController`, health via `sync_health`; a
  replicated death snaps to the tipped-over pose). `_police_despawn` frees the replica. Clients never run
  `WantedDirector` dispatch, decay, crime accounting or BUSTED detection; their director reads the host heat and the
  replica officers through `get_active_officers()`/`get_officer_count()`/`get_alive_officer_count()`.
- **Client robbery:** pressing `rob` near the kiosk on a client calls `WantedSync.request_robbery()` ->
  `_request_robbery.rpc_id(1)`. The host validates the sender (roster client with a proxy) and calls
  `director.host_request_robbery(proxy)` (section 7.1). The resulting heat and dispatch reach every peer through the
  normal heat broadcast and officer spawn/snapshot stream.
- **Client death:** `_client_tick()` watches `NetworkSession.get_local_player()`; on an alive -> dead transition
  (once per death, re-armed after respawn) it sends `_report_local_death.rpc_id(1)`. The host accepts it from a
  roster client with a proxy and calls `director.host_clear_wanted()` (shared team heat drops to 0, officers are
  withdrawn on every peer through the despawn stream). The host's own local death is handled directly by
  `WantedDirector`.
- **BUSTED:** when the host's director resolves BUSTED it clears the wanted level, shows the banner locally and
  emits `busted(player)`. For a remote proxy `_bust_player` also calls
  `NetworkSession.wanted.notify_player_busted(peer_id)`, which broadcasts `_busted_banner()` to every client (each
  shows the 2.5 s banner on its replica director) and sends `_player_busted()` to the arrested peer, whose client
  calls `apply_busted()` on its local player (respawn at slot spawn, full health, fresh loadout). For the host's own
  local player the director calls `apply_busted()` directly and the banner is shown on the host only (clients still
  see the wanted level clear and the officers withdraw through the normal heat/despawn stream).
- **Police shot FX:** `_on_officer_shot_fired(origin, end, hit, unit_id)` (host) broadcasts
  `_fx_police_shot(unit_id, origin, end, hit)`; clients look up the replica and re-emit
  `EventBus.gunshot_fired(officer, origin, end, hit, EnemyController.GUNSHOT_LOUDNESS)` so `CombatFx` draws the same
  red tracer. FX only: clients never run police hitscan or damage.
- **Known boundaries:** the wanted level is one shared team value (no per-player stars/heat, no "most wanted"
  player); heat updates can lag on clients by up to about one heat point between reliable updates; `_report_local_death`
  is trusted once the sender has a proxy; `_player_busted()` is trusted by the receiving client; police spawn/despawn
  are reliable, but a snapshot for an unknown unit (for example one despawned a moment earlier) is dropped; police
  shot FX are not asserted by the network test; a client leaving mid-wanted does not change the shared heat.

## 8. Test range

`scenes/world/test_range.tscn` + `scripts/world/test_range.gd`.

- Scene-authored parts: `WorldEnvironment` (procedural sky, ambient light, light fog, filmic tonemap), `Sun`
  (`DirectionalLight3D`, energy 1.25, one 2048 shadow map, max distance 90 m), the `Player` instance at `(0, 0.05, 16)`
  (slot 0 spawn; co-op clients 1 and 2 are moved to `NetRules.SPAWN_POINTS[1]` `(-2.6, 0.05, 17)` and
  `NetRules.SPAWN_POINTS[2]` `(2.6, 0.05, 17)` by `PlayerSync.setup_world`), two sedan instances and the combat yard:
  - `ParkedVehicle` at `(-5, 0.03, 10.5)` facing -Z: enterable, starts empty on the parking brake.
  - `TrafficVehicle`: `enterable = false`, `autopilot_enabled = true`, `cruise_speed = 8.0`, `route_loop = true`, starts
    at `(25, 0.03, -30)` facing +Z (`rotation.y = PI`). Its `route_waypoints` form an octagon on the **east side** of the
    range (x 25..46, z -40..40): `(25,0,33) (32,0,40) (38,0,40) (46,0,33) (46,0,-33) (38,0,-40) (32,0,-40) (25,0,-33)`.
    The start point is 3 m from the wrap waypoint `(25,0,-33)` so `configure()` selects index 0 `(25,0,33)`.
    Keeping the loop on the east side means autopilot traffic never crosses the central test corridor or the vehicle
    lanes used by the parked-car checks.
  - `CombatEncounter` at the origin with children `GuardA` `(-29, 0.05, 14)` (seed 1101), `GuardB` `(-35, 0.05, 9)`
    (seed 2203) and `GuardC` `(-40, 0.05, 19)` (seed 3307), plus `CombatFx`. The yard's centre is `(-34, 0, 14)`; the
    gateway spot used by tests and captures is `(-23, 0.15, 14)`, 11 m from the centre (inside the 13 m activation
    radius) with clear line of sight to all three guards. Guards start dormant and on patrol.
  - `WantedDirector` (v0.5.0, `kiosk_position = (6.5, 0, 14.5)`): the Heat authority/replica for the range, a child
    of the world root so it pauses with the world (section 6.8).
- Code-generated parts (`_build_environment()`): a 110 m x 0.5 m x 110 m ground box using
  `assets/environment/materials/ground_grid.gdshader` (world-space measurement grid), plus every entry in the `BOXES`
  table: perimeter walls, a 0.5 m crate staircase, a raised platform with a ramp, tall pillars for camera-collision
  checks, a crate cluster for jump tests, angled barriers for wall-slide tests, the west-side combat yard cover crates
  and back barrier (around x -44..-24, z 4..22), the **Quick Cash kiosk** just east of the spawn (v0.5.0: counter
  box at `(6.5, 0.55, 14.25)` size 2.6 x 1.1 x 0.8, back wall at `(6.5, 1.65, 13.85)` size 2.8 x 2.3 x 0.2, canopy
  trim at `(6.5, 2.86, 14.15)` size 3.2 x 0.16 x 1.7 in teal `kiosk` / orange `kiosk_trim` materials, plus a
  non-colliding sign box at `(6.5, 2.2, 14.0)` size 2.0 x 0.42 x 0.08), and visual-only desert floor/skyline boxes
  for depth. Colliding boxes become `StaticBody3D` on layer 1 with a matching `BoxShape3D` plus a `BoxMesh` child;
  non-colliding entries are plain `MeshInstance3D` nodes. Cover crates are static geometry only; there is no
  cover-snap system yet.
- This is a test environment only. Production districts will be authored scenes streamed by the world sector system
  (not implemented).

Why generated geometry: the obstacle course can be iterated by editing one table, and the whole range adds no imported
assets and stays tiny in the PCK.

## 9. UI and telemetry

| Scene / script | Role |
| --- | --- |
| `scenes/ui/main_menu.tscn` / `main_menu.gd` | Title, solo Play, `CoopPanel` (callsign / host address / port, HOST CO-OP SESSION / JOIN SESSION, status line, same-build LAN hint), Quit (hidden only on legacy web), version/build footer (`BUILD <version>   ·   GODOT <engine>   ·   HEAT & POLICE PROTOTYPE` since v0.5.0; v0.4.0 read `CO-OP NETWORKING PROTOTYPE`). Emits `play_pressed`, `host_pressed(address, port, player_name)`, `join_pressed(address, port, player_name)`, `quit_pressed`. |
| `scenes/ui/loading_screen.tscn` / `loading_screen.gd` | Progress bar and status text; `set_progress()`, `show_error()`. |
| `scenes/ui/pause_menu.tscn` / `pause_menu.gd` | Resume / Quit to menu. Emits `resume_pressed`, `quit_to_menu_pressed`. |
| `scenes/ui/hud.tscn` / `hud.gd` (`class_name Hud`) | In-game panels: top-left `TEST RANGE` header + objective + `CoopLabel` + `WantedLabel`, bottom-left controls list, bottom-centre enter prompt + `RobPrompt`, top-right weapon panel and west-yard encounter line, top-centre `BustedBanner`, bottom-right health panel, centre `Crosshair` (`scripts/ui/crosshair.gd`). Visible only in gameplay. |
| `scenes/ui/debug_overlay.tscn` / `debug_overlay.gd` | F3 performance panel. Samples engine `Performance` monitors every 0.25 s and appends PLAYER, COMBAT/Yard/Tracers, WANTED (v0.5.0), (while driving) VEHICLE and (while online) NETWORK blocks. |

### 9.1 HUD (`Hud`)

`Hud` is a read-only view: it polls the local player (group `player` offline, `NetworkSession.get_local_player()`
online) at 10 Hz (`REFRESH_INTERVAL = 0.1`) and never changes gameplay state. It has two modes:

- **On foot:** shows the movement/combat controls list, the weapon panel (weapon name, category, `mag  /  reserve`,
  status line), the west-yard encounter line, the health panel (health value and state word), the centre crosshair and
  the bottom-centre prompt `[E]  Enter <display name>` when `player.get_nearby_vehicle()` is non-null. The vehicle
  panel is hidden.
  - **Co-op line:** while `NetworkSession.is_online()`, `CoopLabel` is visible under the objective and reads
    `CO-OP  ·  HOST|CLIENT  ·  n/3  ·  NAME / NAME` (e.g. `CO-OP  ·  HOST  ·  2/3  ·  ALPHA / BRAVO`); names are in slot
    order (`NetworkSession.get_roster_names()`), so client peer ids never affect the display. Offline the label is
    hidden with empty text.
  - **Heat widgets (v0.5.0):** fed by the world's `WantedDirector` (or its replica), refreshed on the same 10 Hz poll,
    hidden when the world has no director.
    - `WantedLabel` (in `InfoPanel` under the co-op line): visible while wanted, text `WANTED [##---] 2/5` from
      `WantedState.get_wanted_text()`; amber (`WARN_COLOR`) at 1-2 stars, red (`DANGER_COLOR`) at 3+ stars.
    - `RobPrompt` (bottom-centre, above the enter prompt area): visible on foot, alive, while the local player is
      within `KIOSK_PROMPT_RADIUS` of the kiosk; text `[F]  Rob Quick Cash`.
    - `BustedBanner` (top-centre panel): visible while `WantedDirector.is_busted_banner_visible()`; text `BUSTED`;
      the director's own 2.5 s timer drives it on every peer (host locally, clients on `_busted_banner`).
    - Accessors: `get_wanted_text()`, `is_wanted_label_visible()`, `get_wanted_stars()`, `is_rob_prompt_visible()`,
      `get_rob_prompt_text()`, `is_busted_banner_visible()`.
  - Weapon status strings: `READY`, `RELOADING  x.xS`, `LOW AMMO` (magazine at or below a quarter), `EMPTY — R TO
    RELOAD` (reserve available), `EMPTY` (no reserve), `DOWN` (dead).
  - Encounter line: `WEST YARD  ·  DORMANT`, `WEST YARD  ·  ACTIVE  ·  n/3 HOSTILES`, `WEST YARD  ·  CLEARED`
    (built from `CombatEncounter.get_status_text()` and counts).
  - Health state: `STABLE` (full health), `HURT` (below full, above 35%), `INJURED` (35% or less), `DOWN — RESPAWN
    x.xS` (dead). The health value shown is `ceil` of current health, e.g. `82 / 100`.
  - The `Crosshair` control is pushed the aiming flag, spread, hit-marker alpha and reload state/progress; it draws
    four ticks whose gap grows with spread and shrinks when aiming, a centre dot, a red X hit marker and a reload
    progress ring. It is hidden while driving.
- **Driving:** hides the prompt and combat widgets, shows the vehicle panel with the vehicle name (upper-case), speed
  in whole km/h, gear (`D` / `R` / `N`), engine and body health bars with percentages, and the status text coloured
  green (`DRIVABLE`), amber (`ENGINE DEAD`) or red (`WRECKED`). The controls panel swaps to the driving list.

Read-only accessors used by tests: `get_mode()` (`"on_foot"` / `"driving"`), `get_displayed_speed_kmh()`,
`get_displayed_gear()`, `get_displayed_status()`, `get_displayed_vehicle_name()`, `is_enter_prompt_visible()`,
`get_prompt_text()`, `is_vehicle_panel_visible()`, `get_speed_text()`, `get_coop_text()`, `is_coop_label_visible()`,
plus the combat set: `is_weapon_panel_visible()`, `is_health_panel_visible()`, `is_combat_controls_visible()`,
`get_displayed_weapon_name()`, `get_displayed_weapon_category()`, `get_displayed_magazine()`,
`get_displayed_reserve()`, `get_weapon_status_text()`, `get_encounter_text()`, `get_displayed_health()`,
`get_health_text()`, `is_crosshair_visible()`, `get_hit_marker_alpha()`, `is_aiming_displayed()`, and the Heat set
listed above.

### 9.2 Debug overlay

`DebugOverlay` is toggled from `Main._input` only while `GameManager.is_in_gameplay()`, so it is unavailable in menus.
It runs with `PROCESS_MODE_ALWAYS` to keep refreshing while paused. Besides the engine monitors it lists the player
(state, speed, position, on floor, health) and:

- a `COMBAT` block on foot: weapon name and category, `Ammo mag / reserve`, `Aiming yes/no  Reloading yes/no`,
  `Shots n fired, m hit`; a `Yard` line with `CombatEncounter` status and alive/total count when an encounter exists;
  and a `Tracers n active` line when `CombatFx` exists;
- a `WANTED` block (v0.5.0) whenever a `WantedDirector` is in the scene (every peer, host or replica):
  `Stars          n / 5`, `Heat           n / 100`, `Officers       n alive  /  n target`, `Kiosk          x, z`;
- while the player is seated in a vehicle, a `VEHICLE <name>` block: speed in km/h with gear, engine/body percentages,
  status, wheels in contact `n/4`, steering angle and handbrake state;
- while `NetworkSession.is_online()`, a `NETWORK` block (v0.4.0): `Mode           <HOST|CLIENT>   Slot <slot>`,
  `Peers          <roster size> / 3`, `Roster         NAME / NAME` (names in slot order).

## 10. Input map

Defined in `project.godot` (`[input]`):

| Action | Keyboard / mouse | Gamepad |
| --- | --- | --- |
| `move_forward` / `move_back` / `move_left` / `move_right` | W / S / A / D and arrow keys | Left stick |
| `jump` (on foot) | Space | Button 0 (bottom face / A / Cross) |
| `handbrake` (driving) | Space | Button 0 (bottom face / A / Cross) |
| `sprint` | Shift | Button 10 (right shoulder / RB) |
| `interact` | E | Button 2 (left face / X / Square) |
| `rob` (v0.5.0, near the Quick Cash kiosk) | F | Button 11 (D-pad up) |
| `aim` | Right mouse button | Axis 4 (left trigger) |
| `shoot` | Left mouse button | Axis 5 (right trigger) |
| `reload` | R | Button 3 (top face / Y / Triangle) |
| `weapon_next` | Q and mouse wheel down | Button 14 (D-pad right) |
| `weapon_prev` | Mouse wheel up | Button 13 (D-pad left) |
| `reset_vehicle` | R | Button 12 (D-pad down) |
| `pause` | Escape and P | Button 6 (Start) |
| `toggle_debug_overlay` | F3 | Button 4 (Back/Select) |
| `camera_left/right/up/down` | none (mouse is handled as motion events) | Right stick axes 2/3 |

On foot, `move_*` drives the character; `aim`, `shoot`, `reload`, `weapon_next` and `weapon_prev` are read by
`PlayerCombat` (and ignored while driving or dead). Note `R` is shared: on foot it reloads, while driving the vehicle
handles `reset_vehicle`. While driving, `VehicleController._drive_from_input()` reads the same `move_*` axes as
throttle/steer, and `reset_vehicle` / `handbrake` are handled by the vehicle. `interact` and `rob` are always read by
`PlayerController` (`rob` only on foot and is ignored while dead or driving).

## 11. Testing architecture

- `tests/test_suite.gd` is a small base class with `check_true/false/equal/approx`; `tests/test_runner.gd` discovers
  every `test_*` method of each suite listed in `SUITE_PATHS`, creates a fresh instance per test and exits non-zero on
  failure. No third-party test framework.
- Unit suites (`tests/unit/`, 134 tests in 11 suites): `test_player_state_machine.gd` (17), `test_game_manager.gd`
  (2), `test_vehicle_damage.gd` (14), `test_traffic_path_follower.gd` (19), `test_vehicle_exit.gd` (9),
  `test_weapon_state.gd` (14), `test_health_pool.gd` (8), `test_weapon_ballistics.gd` (9),
  `test_enemy_state_machine.gd` (22), `test_session_rules.gd` (9: `NetRules` slot/name/port/address/spawn/flag/pellet
  rules plus `HealthPool.sync_health` and `VehicleDamage.sync_health`), and `test_wanted_state.gd` (11, v0.5.0:
  initial state, robbery, crimes requiring a wanted level, gunshot cooldown, kill heat/cap, star thresholds, grace
  period, crime resets grace, decay clears wanted, explicit clear, replica ignores local changes).
- `tests/integration/smoke_flow.gd/.tscn` runs the real `main.tscn` headless and drives the complete flow: player
  locomotion, traffic motion/obstacle stop/resume, vehicle prompt/enter/drive/steer/brake/reverse/exit/re-entry, pause
  while driving, flip + reset, handbrake, wall crash and wreck flow, a traffic-vs-parked collision, on-foot combat
  (HUD, aim camera, firing, reload, weapon switching, automatic fire, activating and clearing the yard, taking damage,
  death/respawn/regeneration), the dormant-guard gating and an ambush wake on the inline-loaded world, the legacy
  inline-loader path used by single-threaded web builds, and (v0.5.0) the Heat phase (kiosk prompt/robbery, 2 stars /
  4 officers on the ring, HUD/F3 WANTED, officer approach, BUSTED + respawn/loadout, banner timer, gunshot +8 and
  police kill +25, corpse linger refill, evade decay/withdrawal, death clear) - 357 checks.
- `tests/network/net_peer.gd/.tscn` + `tools/run_network_test.ps1` (v0.4.0, extended v0.5.0) run the real `main.tscn`
  in **four headless processes** on loopback: `host` (ALPHA, slot 0), `bravo` (BRAVO, slot 1), `charlie` (CHARLIE,
  slot 2) and `reject` (ECHO, the 4th joiner and menu/error probes). Peers coordinate through flag files in `--flagdir`
  (not stdout, which is block-buffered when redirected), run in real time (no `--fixed-fps`), have an 85 s per-peer
  watchdog and a shared `abort` fail-fast flag; the orchestrator times out after 120 s by default and parses each
  peer's `RESULT` line. 403 checks total (host 130, reject 31, bravo 150, charlie 92): menu validation, host/join, 4th
  peer rejection, roster/HUD/overlay (version label `BUILD 0.5.0`), proxies on every peer, movement, car
  enter/occupied-car rejection/drive/exit/re-entry, replicated driving, shot ammo and guard damage (60 -> 36), routed
  player damage (30 hp, HUD `HURT`), death/respawn, encounter `CLEARED`, pause (local), leave/disconnect and host
  quit-to-menu (accepts either `Host ended the session.` or `Disconnected from host.`; the recorded runs after the
  0.25 s close flush all reported `Host ended the session.`); plus (v0.5.0) co-op Heat phases on host, BRAVO and
  CHARLIE: kiosk robbery validated on the host (and an out-of-range client request rejected), replicated
  heat/HUD/officers moving on both clients, F3 WANTED block, a client's own death reported by its owner clearing the
  shared wanted level and removing replicas, clean respawn and loadout reset, and clean detach of the fourth sync
  node. Co-op BUSTED (the banner and arrest RPCs) is exercised in solo smoke tests only, not by the network test.
- `tests/visual/capture_screens.gd/.tscn` runs the real `main.tscn` windowed, walks through menu, loading, on-foot
  gameplay, the driving/wreck flow, the combat sequence (aim at Guard A, fire, staged clear) and the Heat sequence
  (kiosk rob prompt, robbery, wanted HUD with four dispatched police live), writes 14 PNGs and `perf_native.json`
  into `artifacts/screenshots/` (git-ignored) and prints the same perf dictionary. The performance sample is taken
  while driving. It exercises solo play only (no co-op capture).

See [TESTING.md](TESTING.md) for commands and what is verified where.

## 12. Extension points and boundaries

| Next system | Where it plugs in | Notes / constraints |
| --- | --- | --- |
| New gameplay world | `Main.GAMEPLAY_SCENES` + a scene under `scenes/world/` | Must run under `PROCESS_MODE_PAUSABLE`; register a title for the loading screen. Co-op clients load whatever `world_key` the host sends, so the key must exist on every peer |
| New player states | `PlayerStateMachine.State`, `update()`, unit tests, `PlayerController` | Add animation/input/network implications with the state (GDD/TDD section 4.2); replicated flags live in `NetRules.pack_flags` / `PlayerController.apply_remote_state` |
| New vehicles | `data/vehicles/<name>.tres` (`VehicleData`) + a scene under `scenes/vehicles/` with four `VehicleWheel3D`s and the same node names | Tuning should not require controller changes; add data-specific unit tests where rules change. In co-op every `VehicleController` in group `vehicles` is replicated automatically via `VehicleSync` (deterministic name-sorted index); replica physics lives in `VehicleController` |
| More traffic | Extra `sedan.tscn` instances with `autopilot_enabled`, `route_waypoints`, `enterable = false` | No lane graph or routing yet; routes are hand-authored world-space waypoints. In co-op autopilot runs on the host only; clients see replicas |
| New weapons | `data/weapons/<name>.tres` (`WeaponData`) appended to `PlayerCombat.WEAPON_PATHS` | Shared hitscan interface; no model, animation or audio per weapon yet. `CombatSync` loads the same `WEAPON_PATHS` at startup to validate client shots, so a new weapon is automatically accepted; pellet count is capped at `NetRules.MAX_PELLETS` per shot |
| More enemies / new enemy archetypes | `EnemyStateMachine`, `EnemyController` `@export` tuning, `scenes/ai/enemy.tscn`, `CombatEncounter` | No navigation mesh or cover selection yet; guards walk straight toward targets. In co-op the host is authoritative for guard AI and damage; clients run replicas via `CombatSync` (index-sorted guards) |
| Networking | `scripts/multiplayer/` (`NetRules`, `NetworkSession`, `PlayerSync`, `VehicleSync`, `CombatSync`, `WantedSync`) | The v0.4.0/v0.5.0 LAN prototype uses ENet via Godot's high-level multiplayer. Extend by adding a sync child to `NetworkSession` plus validated RPCs and bump `NetRules.PROTOCOL_VERSION`; future work: relay/NAT traversal, reconnect, full state snapshot, host validation of client movement, lobby/chat, dedicated server. See section 7 |
| More crimes / wanted-level tuning | `WantedState` constants and `commit_crime` table, `WantedDirector` crime hooks (it already listens to `EventBus.gunshot_fired` and `EnemyController.died`), `PlayerController._try_rob_kiosk` | Heat numbers, star thresholds, decay and officer ratio are pure rules in `WantedState` with unit tests; new crime kinds need a `KIND_*` constant, a heat amount and a caller. Per-player heat would require an owner-peer map in `WantedDirector` and `WantedSync` (currently one shared team value) |
| More police behaviour | `scripts/ai/police_officer.tscn` (`EnemyController` tuning), `WantedDirector._pick_spawn_point` / `_update_dispatch`, `WantedSync` for replication | A new archetype is a scene variant with `is_police = true`; patrol routes, vehicles, sirens, navigation-mesh pursuit or reinforcements are not implemented yet. Record any scene with a police flag in group `police` and keep it outside `CombatEncounter` children |
| World streaming / save / audio | `maps/`, `data/`, `scripts/systems/` | Not implemented; add their docs (`WORLD_STREAMING.md`, `SAVE_SYSTEM.md`, `NETWORKING.md`) with the first real implementation |
| Settings / launcher UI | `scenes/ui/` | Menus are passive views driven by `Main`; keep that split |

**Performance guardrails for new code** (GDD/TDD sections 12-13): Compatibility renderer only; few dynamic shadowed
lights; reuse materials; avoid per-frame allocations and scene-tree searches in hot paths; keep gameplay logic within
the frame budget (16.67 ms at 60 FPS). Current measurements and their limits are in [PERFORMANCE.md](PERFORMANCE.md).

## 13. Known engine-level quirks and physics notes

- **ObjectDB leak warning:** in headless runs that use `ResourceLoader.load_threaded_request()` and then quit, Godot 4.8
  prints `WARNING: 1 ObjectDB instance was leaked at exit` (one `RefCounted`). A standalone probe that only calls the
  threaded loader and quits reproduces it, so it is treated as engine behaviour rather than a game leak; direct scene
  runs and runs without threaded loading do not print it. Exit codes are unaffected. The v0.5.0 network peer logs
  show the same single warning on the three peers that load the world (host, bravo, charlie); the reject peer that
  never loads the world has none. The headless smoke test and the visual capture show it as well.
- **Host-close RPC vs. ENet close (fixed in v0.5.0):** `rpc_id` only queues a reliable packet; closing the peer in
  the same call could drop `_host_closed`, so a client reported the transport-level `Disconnected from host.` instead
  of `Host ended the session.`. A first fix that waited `CLOSE_FLUSH_FRAMES = 2` process frames still failed in a
  headless run (>1000 fps makes 2 frames about 2 ms). `NetworkSession.end_session()` now calls `multiplayer.poll()`
  and waits `CLOSE_FLUSH_SECONDS = 0.25` s of real time via `_close_peer_after_flush()` when at least one client was
  notified; after that change BRAVO's log read `Host ended the session.` in three standalone network runs, the full
  suite run and a final non-capture run. Any code that closes the multiplayer peer right after sending a reliable RPC needs a similar flush
  (or must not rely on that RPC arriving); a time delay is not an acknowledgement.
- **Deferred officer references:** `WantedDirector` withdraws officers with `queue_free()` and `WantedSync` frees
  replicas the same way, so both use integer `instance_id` keys and `instance_from_id()` + `is_instance_valid()`
  rather than holding typed object references across frames. `WantedDirector._officers` is re-checked with
  `is_instance_valid()` on every access.
- **Co-op test timing (v0.5.0):** `net_peer.gd` waits for CHARLIE's driver-seat check until the parked replica's
  driver is BRAVO's proxy **and** that proxy reports `is_driving()`; the reliable seat change can arrive before the
  20 Hz player snapshot carrying the proxy's `DRIVING` flag. The smoke test's kiosk robbery checks drive `rob` with
  `_tap_action()` (parsed `InputEventAction` across process frames, like the other prompt actions).
- **Co-op proxy collisions:** remote player proxies are `CharacterBody3D` on layer 2. With mask 0 they never collide
  with world geometry or vehicles, so a client's interpolated body cannot push about the host-authoritative car it is
  entering or drive through it. The player mask 25 keeps local players colliding with cars and guards. Vehicle mask
  17 (world + vehicle) replaced 19 (world + player + vehicle) when this was fixed.
- **Freezing client vehicle replicas:** a `VehicleBody3D` frozen with `FREEZE_MODE_KINEMATIC` still receives physics
  body-state syncs from the physics server and produced NaN wheel transforms. Replicas use `FREEZE_MODE_STATIC`,
  which never receives body syncs; the scripted transform is applied only through `apply_network_snapshot` /
  `_process_network_replica`. Replicas also refuse local `reset_upright()` and input.
- **Rigid body teleports:** a `RigidBody3D` transform written from input/physics callbacks is reverted by the physics
  server. Any teleport of a vehicle (reset, tests) must be applied inside `_integrate_forces()` through the body state.
- **Character body collision after teleport:** disabling and re-enabling a `CollisionShape3D` in the same frame as a
  teleport registers the shape at the physics body's previous transform. After exiting a vehicle (or respawning) the
  capsule stays disabled for two physics ticks.
- **VehicleWheel3D conventions:** positive `engine_force` pushes toward +Z and positive `steering` turns left; a wheel
  applies its `brake` only while its `engine_force` is zero. The controller converts and enforces both in one place.
- **Autopilot braking:** the autopilot needs real wheel braking (`brake_pedal`) rather than the player's brake/reverse
  path, which is why `_drive()` has a `service_brake` parameter driven by the follower's `brake` flag.
- **Shoulder offset space:** the player root never rotates (the camera pivot carries yaw), so an aim-camera offset must
  be expressed along the camera's yaw-relative right vector (`Vector3(cos(yaw), 0, -sin(yaw))`), never the root's local
  X axis. The original local-X version turned into depth when facing along world X and left the player model under
  the reticle; fixed in `_update_aim_camera()` / `_camera_right()` and covered by the smoke test (lateral ~0.52 m,
  depth ~0.00 m).
- **Input timing under `--fixed-fps`:** in Godot 4.8 an `Input.action_press()` issued after resuming from
  `await physics_frame` is visible to `is_action_pressed()` on that tick but to `is_action_just_pressed()` only on the
  next physics tick. Semi-auto fire and other one-shot actions therefore need a two-tick hold in tests
  (`_press_physics_action` in `smoke_flow.gd`); real input events do not have this delay.
