# Architecture

Status: **v0.3.0** (Milestone 01 foundation + Milestone 02 player-controller core + Milestone 03 vehicle driving
prototype + Milestone 04 combat prototype).
This document describes what exists in the repository today. Future systems are listed only where they define an
extension point or a boundary.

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
  `EnemyStateMachine`) so it can be unit tested headlessly. Scene-bound scripts gather input and present results.
- **One owner per concern.** The application root owns screen flow and pause state; `GameManager` stores the
  high-level state and platform facts; scenes emit intent signals instead of calling each other. A vehicle owns its own
  driving, damage and driver lifecycle; the player owns where the driver sits and where they step out, plus its health
  and combat; each guard owns its perception and state execution, and `CombatEncounter` owns only the yard-level
  lifecycle.
- **Data-driven tuning.** Every handling and durability number for a vehicle archetype lives in a `VehicleData`
  resource, and every damage, spread, magazine, reload and recoil number for a firearm lives in a `WeaponData`
  resource, so new vehicles and weapons are authored as data plus (for vehicles) a scene rather than new code.
- **Build the technology before the city.** v0.3.0 deliberately ships one blockout range, one character, one drivable
  sedan, one traffic car, one combat yard with three guards and three firearms. Systems are added as isolated
  prototypes when they have tests and a place in the frame budget.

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
| Application version | `0.3.0` | Shown in the main-menu footer and used by the Windows export preset |
| Autoloads | `GameManager`, `EventBus` | State/platform facts and cross-system events |

`project.godot` is saved by the editor. Prefer changing settings in the editor UI; if hand-editing is unavoidable,
keep diffs minimal and verify with the automated checks.

### Physics layers

| Layer | Bit value | Name | Used by |
| --- | --- | --- | --- |
| 1 | 1 | `world` | Static level geometry (`StaticBody3D` with mask 0), both camera spring arms (mask 1), the traffic obstacle ray (mask 19), guard vision ray (mask 1) |
| 2 | 2 | `player` | Player `CharacterBody3D` (layer 2, mask 17 = world + vehicle); collision shape disabled while driving or for two physics ticks after exiting. Enemy shots hit mask 3 (world + player) |
| 3 | 4 | `interactable` | Reserved; no objects yet |
| 4 | 8 | `npc` | `EnemyController` guards (`CharacterBody3D`, layer 8, mask 3 = world + player); the player's hitscan shots hit mask 9 (world + npc) |
| 5 | 16 | `vehicle` | `VehicleBody3D` (`VehicleController`, layer 16, mask 19 = world + player + vehicle); both sedans in the test range |
| 6-8 | 32/64/128 | `hitbox`, `trigger`, `prop` | Reserved; no objects yet |

The exit-placement shape query uses mask 17 (world + vehicle) and excludes the vehicle being left. Guard line-of-sight
rays test layer 1 only and exclude the guard itself, so guards do not block each other's view; the player is tested
analytically (range, vision cone, close-awareness radius).

## 3. Runtime structure

Autoloads are created before the main scene:

- **`GameManager`** (`scripts/systems/game_manager.gd`): `state` (`enum State { BOOT, MAIN_MENU, LOADING, PLAYING, PAUSED }`),
  `is_web` (cached `OS.has_feature("web")`; always false on native PC, kept for the legacy web export),
  `set_state()` (ignores repeats, emits `state_changed(previous, current)`),
  `is_in_gameplay()`, `capture_mouse()`, `release_mouse()`.
- **`EventBus`** (`scripts/systems/event_bus.gd`): global signals for events that genuinely cross system boundaries:
  `player_spawned(player)`, `player_removed(player)`, `game_paused(paused)` and `gunshot_fired(shooter, origin, end,
  hit, loudness)`. Keep this list small; prefer direct parent/child signals for local communication. `gunshot_fired` is
  emitted by both `PlayerCombat` and `EnemyController`; guards listen to it for hearing (GDD/TDD section 8.3, no
  per-NPC world scanning) and `CombatFx` listens to draw tracers.

Main scene (`scenes/application/main.tscn`, root script `scripts/application/main.gd`):

```text
Main (Node, PROCESS_MODE_ALWAYS)
├── WorldRoot (Node3D, PROCESS_MODE_PAUSABLE set in _ready)
│   └── <current gameplay world>        instanced at runtime from a PackedScene
├── HUD (CanvasLayer, Hud)              read-only view: location/objective, combat + vehicle panels, crosshair, enter prompt
├── MainMenu (CanvasLayer)              Play, Quit (hidden only on legacy web), version label
├── PauseMenu (CanvasLayer)             Resume, Quit to menu
├── DebugOverlay (CanvasLayer)          F3 telemetry panel (refreshes 4x per second, works while paused)
└── LoadingScreen (CanvasLayer)         progress bar + status/error label
```

The UI scenes are passive views: they emit intent signals (`play_pressed`, `resume_pressed`, `quit_to_menu_pressed`, ...)
and expose `open()` / `close()` (or `set_enabled()`). `Hud` only polls state. Only `Main` changes application state.

### 3.1 Screen flow and application state

```text
BOOT -> MAIN_MENU -> LOADING -> PLAYING <-> PAUSED
                        |          |
                        |          +-- quit to menu --> MAIN_MENU
                        +-- failure after 2.5 s error display --> MAIN_MENU
```

- `Main._ready()` enters `MAIN_MENU`, shows the menu and focuses Play.
- **Play** -> `_on_play_pressed()` -> `_begin_loading(scene_path, title, synchronous)`.
- **Loading** sets `GameManager.state = LOADING`, hides other UI and shows the loading screen.
- **Finish** (`_finish_loading`) clears `WorldRoot`, instances the world with `PROCESS_MODE_PAUSABLE`, enters `PLAYING`,
  shows the HUD and requests pointer capture.
- **Pause** (`_input` on the `pause` action: `Esc` or `P` natively): only in `PLAYING`; pauses the scene tree, enters
  `PAUSED`, shows the pause menu, releases the mouse and emits `EventBus.game_paused(true)`.
- **Resume**: only in `PAUSED`; unpauses, hides the pause menu, enters `PLAYING`, recaptures the mouse.
- **Quit to menu**: unpauses, hides gameplay UI, frees the world, releases the mouse, enters `MAIN_MENU`.
- **Quit** (desktop only): `get_tree().quit()`.
- **Failure**: `_fail_loading(message)` logs the error, shows it on the loading screen, and after 2.5 s returns to the
  main menu (if still in `LOADING`).

`Main` runs with `PROCESS_MODE_ALWAYS` and the world subtree with `PROCESS_MODE_PAUSABLE`, so `get_tree().paused = true`
freezes gameplay (including both vehicles, the traffic autopilot, the chase camera, combat, guard AI and tracer
effects) and the debug overlay explicitly keeps running (`PROCESS_MODE_ALWAYS`). Input handling in `Main._input` is
disabled while a load is in progress.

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
must not set `PROCESS_MODE_ALWAYS` on gameplay nodes.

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

Scene: `scenes/player/player.tscn` (root `CharacterBody3D`, layer 2, mask 17, script
`scripts/player/player_controller.gd`).

```text
Player (CharacterBody3D, layer 2, mask 17 = world + vehicle, floor_max_angle 46 deg)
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

`PlayerController` is the local-input version. When networking lands, the host owns movement authority and remote
copies will be driven by replicated state instead of this input path.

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
  horizontal right vector, not the root's local X axis (see section 12). The player model therefore sits left of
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
- **Exit** (`interact` again): `_choose_exit_vehicle()` asks `VehicleExit.pick()` for the first unblocked candidate
  around the vehicle: driver door, passenger door, rear, front, roof. Each candidate is tested with a 0.35 m radius,
  1.8 m capsule shape query on mask 17 (world + vehicle), excluding the vehicle's own RID; the capsule centre is lifted
  by `EXIT_CAPSULE_CENTER_Y = 1.12` so the feet clear the ground slab. `vehicle.exit_driver()` clears the driver, resets
  inputs and re-applies the parking brake (or restarts autopilot if configured), the chase camera releases, and the
  on-foot camera becomes current again.
- **Collision re-enable delay:** `_finish_exit()` sets `_collision_enable_delay = 2` instead of enabling the capsule
  immediately. Enabling the capsule while the physics server still had the `CharacterBody3D` at the driver seat inside
  the chassis overlapped the car and launched it. The capsule is re-enabled in `_physics_process()` once two ticks have
  passed and the body has been synced at the exit spot by `move_and_slide()`.
- **Vehicle destroyed or removed while driving:** the next physics tick detects `not is_instance_valid(_vehicle)` or
  that the vehicle no longer lists this player as driver, and calls `_finish_exit(global_position)`.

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

### 4.6 Combat component (`Player/Combat`)

`PlayerCombat` (section 6.2) is a child node of the player scene so it ticks with the player and pauses with the
world. It owns weapon state, input for aim/fire/reload/switch and the camera-ray hitscan; `PlayerController` only
exposes health/state/aim-camera helpers and the `get_combat()` accessor.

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
Sedan (VehicleBody3D, layer 16, mask 19, script VehicleController, data = sedan.tres)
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

### 5.3 Driving model (`VehicleController`)

**Engine conventions (verified on Godot 4.8):** a positive `VehicleWheel3D.engine_force` pushes toward +Z (reverse)
and positive `steering` turns left. `_drive()` therefore converts from forward-positive throttle and right-positive
steer input in one place and pushes commands to every wheel directly. Braking uses zero engine force on that wheel
because a wheel ignores its brake while it has engine force.

`_physics_process()` each tick: tick down the impact cooldown and apply any queued impact, clear an invalid driver,
then run exactly one mode:

| Mode | When | Behaviour |
| --- | --- | --- |
| Autopilot | `autopilot_enabled`, no driver, non-empty route | `TrafficPathFollower` command -> `_drive()` (with the service brake when the follower asks for it) |
| Driver | a player is seated | `_drive()` from input |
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
the player's brake/reverse logic.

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
scripts/ai/enemy_controller.gd  EnemyController (CharacterBody3D)  perception, state execution, firing, damage
data/weapons/pistol.tres    "Vanguard P9" WeaponData
data/weapons/shotgun.tres   "Rangeback 12" WeaponData
data/weapons/carbine.tres   "Cougar AR" WeaponData
scenes/ai/enemy.tscn        Enemy guard: capsule body, primitive figure and gun, EnemyController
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
   camera_origin)` on an `EnemyController` (or any object exposing it). The farthest pellet end is the tracer end.
   A hit sets the hit-marker timer (0.35 s) and increments `_shots_hit`; the shot starts the 0.22 s attack pulse,
   applies `recoil_pitch_degrees` / `recoil_yaw_degrees` through `PlayerController.add_recoil()`, and emits
   `EventBus.gunshot_fired(self, camera_origin, tracer_end, hit_any, 45.0)`.
- Public accessors: current weapon data/state, `get_weapon_count()`, `get_current_index()`, magazine/reserve,
  reload progress and remaining time, spread, aiming, shots fired/hit, hit-marker alpha, `get_spread_degrees()`,
  `reset_loadout()`. Units of the spread multiplier and reload/cancel rules live in `WeaponState` and are unit tested.

### 6.3 HealthPool

Pure hit-point pool used by both the player and guards: `apply_damage(amount)` returns the amount actually removed,
clamps at zero, emits `damaged(amount, remaining)` and `health_changed(current, maximum)` and fires `died()` once when
health crosses to zero. `heal(amount)` clamps to maximum and is refused while dead. `reset()` restores full health and
re-arms `died`. Non-positive damage is ignored; a zero maximum starts dead.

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

- **Tuning** (`@export`): `max_health` 60, `move_speed` 1.8, `chase_speed` 3.2, `combat_speed` 2.2, `retreat_speed`
  4.2, `vision_range` 28 m, `vision_half_angle_deg` 65, `close_awareness_radius` 3.5 m, `fire_range` 26 m,
  `fire_interval` 0.95 s, `fire_damage` 9, `aim_spread_degrees` 1.5, `preferred_range` 9 m, `min_range` 4.5 m,
  `patrol_radius` 2.5 m, `rng_seed`. Scene instances set `guard_id`, `display_name` and distinct seeds.
- **Perception** (each physics tick, only while `_engagement_enabled`): skip dead, driving or null players; compute the
  flat distance; beyond `vision_range` nothing. The player is seen when within `close_awareness_radius` or inside the
  forward vision cone (`cos(half_angle)` vs flat direction at `_facing_yaw`), AND a ray from eye height 1.55 m to
  player chest height 1.0 m on mask 1 (world only, excluding self) is unobstructed. Seeing the player calls
  `notify_seen(player position)`.
- **Hearing:** connected to `EventBus.gunshot_fired`; any shot by another shooter within the event's `loudness` of
  the guard (player shots 45 m, guard shots 40 m) calls `hear_stimulus(origin)`. With engagement disabled, hearing is
  ignored.
- **Movement:** every tick the machine updates; the controller picks a target by state (next patrol point around the
  home position, last known position, home, or a stand-off/back-away point for `ATTACK`/`RETREAT`), moves with a
  flat velocity at the state's speed, applies gravity and turns `_facing_yaw`/the visual toward the target/player.
  It is a straight-line walker over `move_and_slide()`: no navigation mesh or obstacle routing (the yard layout is open
  and crate-free on the patrol paths).
- **Firing** (`_update_combat`): in `ATTACK` only, facing a visible player within `fire_range`, the cooldown counts
  down from `FIRE_REACTION_DELAY` (0.5 s) after entering `ATTACK` and fires every `fire_interval`; each shot is a
  hitscan ray from the gun muzzle toward the player's chest with `aim_spread_degrees` of cone spread (seeded RNG) on
  mask 3. A hit on the player calls `player.apply_damage(fire_damage, global_position)`. Every shot emits `shot_fired`
  and `EventBus.gunshot_fired(self, muzzle, end, struck, 40.0)` so other guards hear it and tracers are drawn.
- **Assistance:** entering `ALERT` emits `assistance_requested(last_known_position)`; `CombatEncounter` relays it.
- **Damage and death:** `receive_hit(damage, hit_position, hit_normal, source_position)` / `apply_damage(amount,
  source_position)` reduce the `HealthPool`, call `machine.take_damage(source_position)`, emit `damaged` and, at zero
  hp, `_die()`: `_dead = true`, the collision shape is disabled, the visual tips over (90 deg roll), `died(enemy)` is
  emitted and the body stops processing AI. Dead guards ignore further hits and assistance.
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
- `_physics_process` while dormant and not cleared: reads the on-foot, alive player; if the flat distance from the
  yard centre is at most `activation_radius`, calls `_activate(player.global_position)`.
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

### 6.7 Tracers (`CombatFx`)

`CombatFx` (group `combat_fx`) listens to `EventBus.gunshot_fired` with no per-shot node allocation: each event appends
`{from, to, colour, ttl 0.09 s, hit}` (colour amber for group `player`, red otherwise), capped at 24 entries (oldest
dropped). `_process` fades and expires entries and rebuilds one `ImmediateMesh` of line primitives with unshaded
vertex-colour material, drawn by a single `MeshInstance3D` that casts no shadow. `get_active_tracer_count()` is used by
the smoke test and debug overlay.

## 7. Test range

`scenes/world/test_range.tscn` + `scripts/world/test_range.gd`.

- Scene-authored parts: `WorldEnvironment` (procedural sky, ambient light, light fog, filmic tonemap), `Sun`
  (`DirectionalLight3D`, energy 1.25, one 2048 shadow map, max distance 90 m), the `Player` instance at `(0, 0.05, 16)`,
  two sedan instances and the combat yard:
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
- Code-generated parts (`_build_environment()`): a 110 m x 0.5 m x 110 m ground box using
  `assets/environment/materials/ground_grid.gdshader` (world-space measurement grid), plus every entry in the `BOXES`
  table: perimeter walls, a 0.5 m crate staircase, a raised platform with a ramp, tall pillars for camera-collision
  checks, a crate cluster for jump tests, angled barriers for wall-slide tests, the west-side combat yard cover crates
  and back barrier (around x -44..-24, z 4..22), and visual-only desert floor/skyline boxes for depth. Colliding boxes
  become `StaticBody3D` on layer 1 with a matching `BoxShape3D` plus a `BoxMesh` child; non-colliding entries are plain
  `MeshInstance3D` nodes. Cover crates are static geometry only; there is no cover-snap system yet.
- This is a test environment only. Production districts will be authored scenes streamed by the world sector system
  (not implemented).

Why generated geometry: the obstacle course can be iterated by editing one table, and the whole range adds no imported
assets and stays tiny in the PCK.

## 8. UI and telemetry

| Scene / script | Role |
| --- | --- |
| `scenes/ui/main_menu.tscn` / `main_menu.gd` | Title, Play, Quit (hidden only on legacy web), version/build footer (`BUILD <version> ... PLAYER + VEHICLE + COMBAT PROTOTYPE`). Emits `play_pressed`, `quit_pressed`. |
| `scenes/ui/loading_screen.tscn` / `loading_screen.gd` | Progress bar and status text; `set_progress()`, `show_error()`. |
| `scenes/ui/pause_menu.tscn` / `pause_menu.gd` | Resume / Quit to menu. Emits `resume_pressed`, `quit_to_menu_pressed`. |
| `scenes/ui/hud.tscn` / `hud.gd` (`class_name Hud`) | In-game panels: top-left `TEST RANGE` header + objective, bottom-left controls list, bottom-centre enter prompt, top-right weapon panel and west-yard encounter line, bottom-right health panel, centre `Crosshair` (`scripts/ui/crosshair.gd`). Visible only in gameplay. |
| `scenes/ui/debug_overlay.tscn` / `debug_overlay.gd` | F3 performance panel. Samples engine `Performance` monitors every 0.25 s and appends PLAYER, COMBAT/Yard/Tracers and (while driving) VEHICLE blocks. |

### 8.1 HUD (`Hud`)

`Hud` is a read-only view: it polls the player group at 10 Hz (`REFRESH_INTERVAL = 0.1`) and never changes gameplay
state. It has two modes:

- **On foot:** shows the movement/combat controls list, the weapon panel (weapon name, category, `mag  /  reserve`,
  status line), the west-yard encounter line, the health panel (health value and state word), the centre crosshair and
  the bottom-centre prompt `[E]  Enter <display name>` when `player.get_nearby_vehicle()` is non-null. The vehicle
  panel is hidden.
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
`get_prompt_text()`, `is_vehicle_panel_visible()`, `get_speed_text()`, plus the combat set:
`is_weapon_panel_visible()`, `is_health_panel_visible()`, `is_combat_controls_visible()`,
`get_displayed_weapon_name()`, `get_displayed_weapon_category()`, `get_displayed_magazine()`,
`get_displayed_reserve()`, `get_weapon_status_text()`, `get_encounter_text()`, `get_displayed_health()`,
`get_health_text()`, `is_crosshair_visible()`, `get_hit_marker_alpha()`, `is_aiming_displayed()`.

### 8.2 Debug overlay

`DebugOverlay` is toggled from `Main._input` only while `GameManager.is_in_gameplay()`, so it is unavailable in menus.
It runs with `PROCESS_MODE_ALWAYS` to keep refreshing while paused. Besides the engine monitors it lists the player
(state, speed, position, on floor, health) and:

- a `COMBAT` block on foot: weapon name and category, `Ammo mag / reserve`, `Aiming yes/no  Reloading yes/no`,
  `Shots n fired, m hit`; a `Yard` line with `CombatEncounter` status and alive/total count when an encounter exists;
  and a `Tracers n active` line when `CombatFx` exists;
- while the player is seated in a vehicle, a `VEHICLE <name>` block: speed in km/h with gear, engine/body percentages,
  status, wheels in contact `n/4`, steering angle and handbrake state.

## 9. Input map

Defined in `project.godot` (`[input]`):

| Action | Keyboard / mouse | Gamepad |
| --- | --- | --- |
| `move_forward` / `move_back` / `move_left` / `move_right` | W / S / A / D and arrow keys | Left stick |
| `jump` (on foot) | Space | Button 0 (bottom face / A / Cross) |
| `handbrake` (driving) | Space | Button 0 (bottom face / A / Cross) |
| `sprint` | Shift | Button 10 (right shoulder / RB) |
| `interact` | E | Button 2 (left face / X / Square) |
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
throttle/steer, and `reset_vehicle` / `handbrake` are handled by the vehicle. `interact` is always read by
`PlayerController`.

## 10. Testing architecture

- `tests/test_suite.gd` is a small base class with `check_true/false/equal/approx`; `tests/test_runner.gd` discovers
  every `test_*` method of each suite listed in `SUITE_PATHS`, creates a fresh instance per test and exits non-zero on
  failure. No third-party test framework.
- Unit suites (`tests/unit/`, 114 tests): `test_player_state_machine.gd` (17), `test_game_manager.gd` (2),
  `test_vehicle_damage.gd` (14), `test_traffic_path_follower.gd` (19), `test_vehicle_exit.gd` (9),
  `test_weapon_state.gd` (14), `test_health_pool.gd` (8), `test_weapon_ballistics.gd` (9),
  `test_enemy_state_machine.gd` (22).
- `tests/integration/smoke_flow.gd/.tscn` runs the real `main.tscn` headless and drives the complete flow: player
  locomotion, traffic motion/obstacle stop/resume, vehicle prompt/enter/drive/steer/brake/reverse/exit/re-entry, pause
  while driving, flip + reset, handbrake, wall crash and wreck flow, a traffic-vs-parked collision, on-foot combat
  (HUD, aim camera, firing, reload, weapon switching, automatic fire, activating and clearing the yard, taking damage,
  death/respawn/regeneration), the dormant-guard gating and an ambush wake on the inline-loaded world, plus the legacy
  inline-loader path used by single-threaded web builds (311 checks).
- `tests/visual/capture_screens.gd/.tscn` runs the real `main.tscn` windowed, walks through menu, loading, on-foot
  gameplay, the driving/wreck flow and the combat sequence (aim at Guard A, fire, staged clear), writes 13 PNGs and
  `perf_native.json` into `artifacts/screenshots/` (git-ignored) and prints the same perf dictionary. The performance
  sample is taken while driving.

See [TESTING.md](TESTING.md) for commands and what is verified where.

## 11. Extension points and boundaries

| Next system | Where it plugs in | Notes / constraints |
| --- | --- | --- |
| New gameplay world | `Main.GAMEPLAY_SCENES` + a scene under `scenes/world/` | Must run under `PROCESS_MODE_PAUSABLE`; register a title for the loading screen |
| New player states | `PlayerStateMachine.State`, `update()`, unit tests, `PlayerController` | Add animation/input/network implications with the state (GDD/TDD section 4.2) |
| New vehicles | `data/vehicles/<name>.tres` (`VehicleData`) + a scene under `scenes/vehicles/` with four `VehicleWheel3D`s and the same node names | Tuning should not require controller changes; add data-specific unit tests where rules change |
| More traffic | Extra `sedan.tscn` instances with `autopilot_enabled`, `route_waypoints`, `enterable = false` | No lane graph or routing yet; routes are hand-authored world-space waypoints |
| New weapons | `data/weapons/<name>.tres` (`WeaponData`) appended to `PlayerCombat.WEAPON_PATHS` | Shared hitscan interface; no model, animation or audio per weapon yet |
| More enemies / new enemy archetypes | `EnemyStateMachine`, `EnemyController` `@export` tuning, `scenes/ai/enemy.tscn`, `CombatEncounter` | No navigation mesh or cover selection yet; guards walk straight toward targets. Hitboxes and damage flow become server/host authoritative later |
| Networking | `scripts/multiplayer/` | Host-authoritative model from the GDD/TDD; `PlayerController`, `VehicleController` and `PlayerCombat` are local-only. With native PC only, standard desktop transports (for example ENet/UDP, or a relay service) are available instead of browser WebRTC; the transport is chosen in the networking prototype and nothing in the current code assumes one |
| World streaming / save / audio | `maps/`, `data/`, `scripts/systems/` | Not implemented; add their docs (`WORLD_STREAMING.md`, `SAVE_SYSTEM.md`, `NETWORKING.md`) with the first real implementation |
| Settings / launcher UI | `scenes/ui/` | Menus are passive views driven by `Main`; keep that split |

**Performance guardrails for new code** (GDD/TDD sections 12-13): Compatibility renderer only; few dynamic shadowed
lights; reuse materials; avoid per-frame allocations and scene-tree searches in hot paths; keep gameplay logic within
the frame budget (16.67 ms at 60 FPS). Current measurements and their limits are in [PERFORMANCE.md](PERFORMANCE.md).

## 12. Known engine-level quirks and physics notes

- **ObjectDB leak warning:** in headless runs that use `ResourceLoader.load_threaded_request()` and then quit, Godot 4.8
  prints `WARNING: 1 ObjectDB instance was leaked at exit` (one `RefCounted`). A standalone probe that only calls the
  threaded loader and quits reproduces it, so it is treated as engine behaviour rather than a game leak; direct scene
  runs and runs without threaded loading do not print it. Exit codes are unaffected.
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
