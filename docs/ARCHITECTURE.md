# Architecture

Status: **v0.2.0** (Milestone 01 foundation + Milestone 02 player-controller core + Milestone 03 vehicle driving
prototype).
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
  `VehicleDamage`, `VehicleExit`, `TrafficPathFollower`) so it can be unit tested headlessly. Scene-bound scripts gather
  input and present results.
- **One owner per concern.** The application root owns screen flow and pause state; `GameManager` stores the
  high-level state and platform facts; scenes emit intent signals instead of calling each other. A vehicle owns its own
  driving, damage and driver lifecycle; the player owns where the driver sits and where they step out.
- **Data-driven tuning.** Every handling and durability number for a vehicle archetype lives in a `VehicleData`
  resource, so new vehicles are authored as data plus a scene rather than new code.
- **Build the technology before the city.** v0.2.0 deliberately ships one blockout range, one character, one drivable
  sedan and one traffic car. Systems are added as isolated prototypes when they have tests and a place in the frame
  budget.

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
| Application version | `0.2.0` | Shown in the main-menu footer and used by the Windows export preset |
| Autoloads | `GameManager`, `EventBus` | State/platform facts and cross-system events |

`project.godot` is saved by the editor. Prefer changing settings in the editor UI; if hand-editing is unavoidable,
keep diffs minimal and verify with the automated checks.

### Physics layers

| Layer | Bit value | Name | Used by |
| --- | --- | --- | --- |
| 1 | 1 | `world` | Static level geometry (`StaticBody3D` with mask 0), both camera spring arms (mask 1), the traffic obstacle ray (mask 19) |
| 2 | 2 | `player` | Player `CharacterBody3D` (layer 2, mask 17 = world + vehicle); collision shape disabled while driving or for two physics ticks after exiting |
| 3 | 4 | `interactable` | Reserved; no objects yet |
| 4 | 8 | `npc` | Reserved; no objects yet |
| 5 | 16 | `vehicle` | `VehicleBody3D` (`VehicleController`, layer 16, mask 19 = world + player + vehicle); both sedans in the test range |
| 6-8 | 32/64/128 | `hitbox`, `trigger`, `prop` | Reserved; no objects yet |

The exit-placement shape query uses mask 17 (world + vehicle) and excludes the vehicle being left.

## 3. Runtime structure

Autoloads are created before the main scene:

- **`GameManager`** (`scripts/systems/game_manager.gd`): `state` (`enum State { BOOT, MAIN_MENU, LOADING, PLAYING, PAUSED }`),
  `is_web` (cached `OS.has_feature("web")`; always false on native PC, kept for the legacy web export),
  `set_state()` (ignores repeats, emits `state_changed(previous, current)`),
  `is_in_gameplay()`, `capture_mouse()`, `release_mouse()`.
- **`EventBus`** (`scripts/systems/event_bus.gd`): global signals for events that genuinely cross system boundaries:
  `player_spawned(player)`, `player_removed(player)`, `game_paused(paused)`. Keep this list small; prefer direct
  parent/child signals for local communication.

Main scene (`scenes/application/main.tscn`, root script `scripts/application/main.gd`):

```text
Main (Node, PROCESS_MODE_ALWAYS)
├── WorldRoot (Node3D, PROCESS_MODE_PAUSABLE set in _ready)
│   └── <current gameplay world>        instanced at runtime from a PackedScene
├── HUD (CanvasLayer, Hud)              read-only view: location panel, controls, enter prompt, vehicle panel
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
freezes gameplay (including both vehicles, the traffic autopilot and the chase camera) and the debug overlay explicitly
keeps running (`PROCESS_MODE_ALWAYS`). Input handling in `Main._input` is disabled while a load is in progress.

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
├── CameraPivot (Node3D, y = 1.55)      yaw
│   └── SpringArm3D (length 4.6 m, margin 0.15, mask 1 = world)
│       └── Camera3D (FOV 70, far 400)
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
2. If driving a valid vehicle, ride the seat anchor (position = `vehicle.get_driver_seat_world()`, zero velocity,
   report `DRIVING`) and return. If the vehicle vanished, fall out to a ground-level exit.
3. Build `input_vector` from `move_left/right/forward/back`.
4. Convert it to a world direction relative to camera yaw (pivot Y rotation), flattened to the XZ plane.
5. Choose walk or sprint target speed (`sprint` only counts together with move input).
6. Vertical motion: jump if `jump` was just pressed on the floor; zero downward drift on the floor; otherwise apply gravity.
7. Horizontal motion: accelerate toward target velocity, or brake toward zero when there is no input.
8. `move_and_slide()`.
9. Rotate `Visual` toward the movement direction; the body itself never rotates, so the camera stays independent.
10. Feed the post-move snapshot to `PlayerStateMachine.update(is_on_floor, velocity, has_move_input, wants_sprint, in_vehicle)`.
11. Refresh the nearby-vehicle candidate (`_find_nearby_vehicle()`).

### 4.2 State machine

`scripts/player/player_state_machine.gd` (`class_name PlayerStateMachine`, extends `RefCounted`) is a pure evaluator with
no scene-tree dependencies:

| Condition | State |
| --- | --- |
| `in_vehicle` is true (checked first, regardless of floor or input) | `DRIVING` |
| not on floor and `velocity.y > 0` | `JUMPING` |
| not on floor and `velocity.y <= 0` (apex counts as falling) | `FALLING` |
| on floor and no move input | `IDLE` |
| on floor, move input, sprint held | `SPRINTING` |
| on floor, move input, sprint not held | `MOVING` |

`state_changed(previous, current)` is emitted only on real transitions. `PlayerController.get_state_name()` exposes the
state name for the HUD, debug overlay and telemetry.

**Scope:** locomotion states plus `DRIVING` are implemented. Remaining GDD/TDD section 4.2 states (`ENTERING_VEHICLE`,
`AIMING`, `ATTACKING`, `RELOADING`, `CROUCHING`, `SWIMMING`, `INJURED`, `DEAD`) are added together with the systems that
give them animation, input and network meaning.

### 4.3 Camera

- `CameraPivot.rotation.y` = yaw; `SpringArm3D.rotation.x` = pitch. Pitch is clamped to -68..+24 degrees, initial -14 degrees.
- Mouse: `MOUSE_SENSITIVITY` = 0.0025 rad/px, applied only while the mouse is captured and the player is on foot.
- Gamepad: right stick via `camera_left/right/up/down` actions, 2.6 rad/s at full deflection.
- Collision: the `SpringArm3D` pulls the camera in front of world geometry (mask = layer 1).
- While driving, the on-foot camera node is released and the vehicle's `ChaseCamera` becomes the current camera (5.6).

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

## 6. Test range

`scenes/world/test_range.tscn` + `scripts/world/test_range.gd`.

- Scene-authored parts: `WorldEnvironment` (procedural sky, ambient light, light fog, filmic tonemap), `Sun`
  (`DirectionalLight3D`, energy 1.25, one 2048 shadow map, max distance 90 m), the `Player` instance at `(0, 0.05, 16)`,
  and two sedan instances:
  - `ParkedVehicle` at `(-5, 0.03, 10.5)` facing -Z: enterable, starts empty on the parking brake.
  - `TrafficVehicle`: `enterable = false`, `autopilot_enabled = true`, `cruise_speed = 8.0`, `route_loop = true`, starts
    at `(25, 0.03, -30)` facing +Z (`rotation.y = PI`). Its `route_waypoints` form an octagon on the **east side** of the
    range (x 25..46, z -40..40): `(25,0,33) (32,0,40) (38,0,40) (46,0,33) (46,0,-33) (38,0,-40) (32,0,-40) (25,0,-33)`.
    The start point is 3 m from the wrap waypoint `(25,0,-33)` so `configure()` selects index 0 `(25,0,33)`.
    Keeping the loop on the east side means autopilot traffic never crosses the central test corridor or the vehicle
    lanes used by the parked-car checks.
- Code-generated parts (`_build_environment()`): a 110 m x 0.5 m x 110 m ground box using
  `assets/environment/materials/ground_grid.gdshader` (world-space measurement grid), plus every entry in the `BOXES`
  table: perimeter walls, a 0.5 m crate staircase, a raised platform with a ramp, tall pillars for camera-collision
  checks, a crate cluster for jump tests, angled barriers for wall-slide tests, and visual-only desert floor/skyline
  boxes for depth. Colliding boxes become `StaticBody3D` on layer 1 with a matching `BoxShape3D` plus a `BoxMesh`
  child; non-colliding entries are plain `MeshInstance3D` nodes.
- This is a test environment only. Production districts will be authored scenes streamed by the world sector system
  (not implemented).

Why generated geometry: the obstacle course can be iterated by editing one table, and the whole range adds no imported
assets and stays tiny in the PCK.

## 7. UI and telemetry

| Scene / script | Role |
| --- | --- |
| `scenes/ui/main_menu.tscn` / `main_menu.gd` | Title, Play, Quit (hidden only on legacy web), version/build footer (`BUILD <version> ... PLAYER + VEHICLE PROTOTYPE`). Emits `play_pressed`, `quit_pressed`. |
| `scenes/ui/loading_screen.tscn` / `loading_screen.gd` | Progress bar and status text; `set_progress()`, `show_error()`. |
| `scenes/ui/pause_menu.tscn` / `pause_menu.gd` | Resume / Quit to menu. Emits `resume_pressed`, `quit_to_menu_pressed`. |
| `scenes/ui/hud.tscn` / `hud.gd` (`class_name Hud`) | Static in-game panels: top-left `TEST RANGE` header, bottom-left controls list, bottom-centre enter prompt, top-right vehicle panel. Visible only in gameplay. |
| `scenes/ui/debug_overlay.tscn` / `debug_overlay.gd` | F3 performance panel. Samples engine `Performance` monitors every 0.25 s and appends a PLAYER block (and a VEHICLE block while driving). |

### 7.1 HUD (`Hud`)

`Hud` is a read-only view: it polls the player group at 10 Hz (`REFRESH_INTERVAL = 0.1`) and never changes gameplay
state. It has two modes:

- **On foot:** shows movement controls, hides the vehicle panel, and shows the bottom-centre prompt
  `[E]  Enter <display name>` when `player.get_nearby_vehicle()` is non-null (and updates the interact hint).
- **Driving:** hides the prompt, shows the vehicle panel with the vehicle name (upper-case), speed in whole km/h, gear
  (`D` / `R` / `N`), engine and body health bars with percentages, and the status text coloured green
  (`DRIVABLE`), amber (`ENGINE DEAD`) or red (`WRECKED`). The controls panel swaps to the driving list.

Read-only accessors used by tests: `get_mode()` (`"on_foot"` / `"driving"`), `get_displayed_speed_kmh()`,
`get_displayed_gear()`, `get_displayed_status()`, `get_displayed_vehicle_name()`, `is_enter_prompt_visible()`,
`get_prompt_text()`, `is_vehicle_panel_visible()`, `get_speed_text()`.

### 7.2 Debug overlay

`DebugOverlay` is toggled from `Main._input` only while `GameManager.is_in_gameplay()`, so it is unavailable in menus.
It runs with `PROCESS_MODE_ALWAYS` to keep refreshing while paused. Besides the engine monitors it lists the player
(state, speed, position, on floor) and, while the player is seated in a vehicle, a `VEHICLE <name>` block: speed in
km/h with gear, engine/body percentages, status, wheels in contact `n/4`, steering angle and handbrake state.

## 8. Input map

Defined in `project.godot` (`[input]`):

| Action | Keyboard | Gamepad |
| --- | --- | --- |
| `move_forward` / `move_back` / `move_left` / `move_right` | W / S / A / D and arrow keys | Left stick |
| `jump` (on foot) | Space | Button 0 (bottom face / A / Cross) |
| `handbrake` (driving) | Space | Button 0 (bottom face / A / Cross) |
| `sprint` | Shift | Button 10 (right shoulder / RB) |
| `interact` | E | Button 2 (left face / X / Square) |
| `reset_vehicle` | R | Button 12 (D-pad down) |
| `pause` | Escape and P | Button 6 (Start) |
| `toggle_debug_overlay` | F3 | Button 4 (Back/Select) |
| `camera_left/right/up/down` | none (mouse is handled as motion events) | Right stick axes 2/3 |

On foot, `move_*` drives the character. While driving, `VehicleController._drive_from_input()` reads the same `move_*`
axes as throttle/steer, and `reset_vehicle` / `handbrake` are handled by the vehicle. `interact` is always read by
`PlayerController`.

## 9. Testing architecture

- `tests/test_suite.gd` is a small base class with `check_true/false/equal/approx`; `tests/test_runner.gd` discovers
  every `test_*` method of each suite listed in `SUITE_PATHS`, creates a fresh instance per test and exits non-zero on
  failure. No third-party test framework.
- Unit suites (`tests/unit/`, 57 tests): `test_player_state_machine.gd` (13), `test_game_manager.gd` (2),
  `test_vehicle_damage.gd` (14), `test_traffic_path_follower.gd` (19), `test_vehicle_exit.gd` (9).
- `tests/integration/smoke_flow.gd/.tscn` runs the real `main.tscn` headless and drives the complete flow, player
  locomotion, traffic motion/obstacle stop/resume, vehicle prompt/enter/drive/steer/brake/reverse/exit/re-entry,
  pause while driving, flip + reset, handbrake, wall crash and wreck flow, and a traffic-vs-parked collision (176 checks),
  including the legacy inline-loader path used by single-threaded web builds.
- `tests/visual/capture_screens.gd/.tscn` runs the real `main.tscn` windowed, walks through menu, loading, on-foot
  gameplay and the driving/wreck flow, writes 10 PNGs and `perf_native.json` into `artifacts/screenshots/` (git-ignored)
  and prints the same perf dictionary. The performance sample is taken while driving.

See [TESTING.md](TESTING.md) for commands and what is verified where.

## 10. Extension points and boundaries

| Next system | Where it plugs in | Notes / constraints |
| --- | --- | --- |
| New gameplay world | `Main.GAMEPLAY_SCENES` + a scene under `scenes/world/` | Must run under `PROCESS_MODE_PAUSABLE`; register a title for the loading screen |
| New player states | `PlayerStateMachine.State`, `update()`, unit tests, `PlayerController` | Add animation/input/network implications with the state (GDD/TDD section 4.2) |
| New vehicles | `data/vehicles/<name>.tres` (`VehicleData`) + a scene under `scenes/vehicles/` with four `VehicleWheel3D`s and the same node names | Tuning should not require controller changes; add data-specific unit tests where rules change |
| More traffic | Extra `sedan.tscn` instances with `autopilot_enabled`, `route_waypoints`, `enterable = false` | No lane graph or routing yet; routes are hand-authored world-space waypoints |
| Combat | `scripts/combat/`, layer 6 `hitbox` | Hitboxes and damage flow are server/host authoritative later |
| Networking | `scripts/multiplayer/` | Host-authoritative model from the GDD/TDD; `PlayerController` and `VehicleController` are local-only. With native PC only, standard desktop transports (for example ENet/UDP, or a relay service) are available instead of browser WebRTC; the transport is chosen in the networking prototype and nothing in the current code assumes one |
| World streaming / save / audio | `maps/`, `data/`, `scripts/systems/` | Not implemented; add their docs (`WORLD_STREAMING.md`, `SAVE_SYSTEM.md`, `NETWORKING.md`) with the first real implementation |
| Settings / launcher UI | `scenes/ui/` | Menus are passive views driven by `Main`; keep that split |

**Performance guardrails for new code** (GDD/TDD sections 12-13): Compatibility renderer only; few dynamic shadowed
lights; reuse materials; avoid per-frame allocations and scene-tree searches in hot paths; keep gameplay logic within
the frame budget (16.67 ms at 60 FPS). Current measurements and their limits are in [PERFORMANCE.md](PERFORMANCE.md).

## 11. Known engine-level quirks and physics notes

- **ObjectDB leak warning:** in headless runs that use `ResourceLoader.load_threaded_request()` and then quit, Godot 4.8
  prints `WARNING: 1 ObjectDB instance was leaked at exit` (one `RefCounted`). A standalone probe that only calls the
  threaded loader and quits reproduces it, so it is treated as engine behaviour rather than a game leak; direct scene
  runs and runs without threaded loading do not print it. Exit codes are unaffected.
- **Rigid body teleports:** a `RigidBody3D` transform written from input/physics callbacks is reverted by the physics
  server. Any teleport of a vehicle (reset, tests) must be applied inside `_integrate_forces()` through the body state.
- **Character body collision after teleport:** disabling and re-enabling a `CollisionShape3D` in the same frame as a
  teleport registers the shape at the physics body's previous transform. After exiting a vehicle the capsule stays
  disabled for two physics ticks.
- **VehicleWheel3D conventions:** positive `engine_force` pushes toward +Z and positive `steering` turns left; a wheel
  applies its `brake` only while its `engine_force` is zero. The controller converts and enforces both in one place.
- **Autopilot braking:** the autopilot needs real wheel braking (`brake_pedal`) rather than the player's brake/reverse
  path, which is why `_drive()` has a `service_brake` parameter driven by the follower's `brake` flag.
