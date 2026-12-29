# Architecture

Status: **v0.1.0** (Milestone 01 foundation + Milestone 02 player-controller core).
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
- **Small, explicit, testable pieces.** Pure logic lives in plain `RefCounted` classes (for example
  `PlayerStateMachine`) so it can be unit tested headlessly. Scene-bound scripts gather input and present results.
- **One owner per concern.** The application root owns screen flow and pause state; `GameManager` stores the
  high-level state and platform facts; scenes emit intent signals instead of calling each other.
- **Build the technology before the city.** v0.1.0 deliberately ships one blockout range, one character and zero
  gameplay systems beyond movement. Systems are added as isolated prototypes when they have tests and a place in the
  frame budget.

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
| Autoloads | `GameManager`, `EventBus` | State/platform facts and cross-system events |

`project.godot` is saved by the editor. Prefer changing settings in the editor UI; if hand-editing is unavoidable,
keep diffs minimal and verify with the automated checks.

### Physics layers

| Layer | Name | Used by |
| --- | --- | --- |
| 1 | `world` | Static level geometry (`StaticBody3D` with mask 0), camera spring arm mask |
| 2 | `player` | Player `CharacterBody3D` (layer 2, mask 1) |
| 3-8 | `interactable`, `npc`, `vehicle`, `hitbox`, `trigger`, `prop` | Reserved; no objects yet |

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
├── HUD (CanvasLayer)                   static in-game labels (location, region, objective, controls, build tag)
├── MainMenu (CanvasLayer)              Play, Quit (hidden only on legacy web), version label
├── PauseMenu (CanvasLayer)             Resume, Quit to menu
├── DebugOverlay (CanvasLayer)          F3 telemetry panel (refreshes 4x per second, works while paused)
└── LoadingScreen (CanvasLayer)         progress bar + status/error label
```

The UI scenes are passive views: they emit intent signals (`play_pressed`, `resume_pressed`, `quit_to_menu_pressed`, ...)
and expose `open()` / `close()` (or `set_enabled()`). Only `Main` changes application state.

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
freezes gameplay and the debug overlay explicitly keeps running (`PROCESS_MODE_ALWAYS`). Input handling in `Main._input`
is disabled while a load is in progress.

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
- Mouse-look is event driven in `PlayerController._unhandled_input` and only applied while
  `Input.mouse_mode == Input.MOUSE_MODE_CAPTURED`.
- Legacy web note: browsers only grant pointer lock from a user gesture, so `PlayerController` also re-requests capture
  on a left click on the game view while `PLAYING` if the mouse is not captured. On native PC that branch is effectively
  dead code kept for the legacy export.

## 4. Player

Scene: `scenes/player/player.tscn` (root `CharacterBody3D`, script `scripts/player/player_controller.gd`).

```text
Player (CharacterBody3D, layer 2, mask 1, floor_max_angle 46 deg)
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

1. Build `input_vector` from `move_left/right/forward/back`.
2. Convert it to a world direction relative to camera yaw (pivot Y rotation), flattened to the XZ plane.
3. Choose walk or sprint target speed (`sprint` only counts together with move input).
4. Vertical motion: jump if `jump` was just pressed on the floor; zero downward drift on the floor; otherwise apply gravity.
5. Horizontal motion: accelerate toward target velocity, or brake toward zero when there is no input.
6. `move_and_slide()`.
7. Rotate `Visual` toward the movement direction; the body itself never rotates, so the camera stays independent.
8. Feed the post-move snapshot to `PlayerStateMachine.update(is_on_floor, velocity, has_move_input, wants_sprint)`.

### 4.2 State machine

`scripts/player/player_state_machine.gd` (`class_name PlayerStateMachine`, extends `RefCounted`) is a pure evaluator with
no scene-tree dependencies:

| Condition | State |
| --- | --- |
| not on floor and `velocity.y > 0` | `JUMPING` |
| not on floor and `velocity.y <= 0` (apex counts as falling) | `FALLING` |
| on floor and no move input | `IDLE` |
| on floor, move input, sprint held | `SPRINTING` |
| on floor, move input, sprint not held | `MOVING` |

`state_changed(previous, current)` is emitted only on real transitions. `PlayerController.get_state_name()` exposes the
state name for the HUD, debug overlay and telemetry.

**Scope:** only locomotion states from the GDD list are implemented (GDD/TDD section 4.2 lists 13 states). Combat and
vehicle states (`AIMING`, `ATTACKING`, `RELOADING`, `CROUCHING`, `ENTERING_VEHICLE`, `DRIVING`, `SWIMMING`, `INJURED`,
`DEAD`) are added together with the systems that give them animation, input and network meaning.

### 4.3 Camera

- `CameraPivot.rotation.y` = yaw; `SpringArm3D.rotation.x` = pitch. Pitch is clamped to -68..+24 degrees, initial -14 degrees.
- Mouse: `MOUSE_SENSITIVITY` = 0.0025 rad/px, applied only while the mouse is captured.
- Gamepad: right stick via `camera_left/right/up/down` actions, 2.6 rad/s at full deflection.
- Collision: the `SpringArm3D` pulls the camera in front of world geometry (mask = layer 1).

## 5. Test range

`scenes/world/test_range.tscn` + `scripts/world/test_range.gd`.

- Scene-authored parts: `WorldEnvironment` (procedural sky, ambient light, light fog, filmic tonemap), `Sun`
  (`DirectionalLight3D`, energy 1.25, one 2048 shadow map, max distance 90 m), and the `Player` instance at
  `(0, 0.05, 16)`.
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

## 6. UI and telemetry

| Scene / script | Role |
| --- | --- |
| `scenes/ui/main_menu.tscn` / `main_menu.gd` | Title, Play, Quit (hidden only on legacy web), version/build footer. Emits `play_pressed`, `quit_pressed`. |
| `scenes/ui/loading_screen.tscn` / `loading_screen.gd` | Progress bar and status text; `set_progress()`, `show_error()`. |
| `scenes/ui/pause_menu.tscn` / `pause_menu.gd` | Resume / Quit to menu. Emits `resume_pressed`, `quit_to_menu_pressed`. |
| `scenes/ui/hud.tscn` | Static in-game labels: `TEST RANGE`, region, objective, controls, build tag. Visible only in gameplay. |
| `scenes/ui/debug_overlay.tscn` / `debug_overlay.gd` | F3 performance panel. Samples engine `Performance` monitors every 0.25 s and appends a PLAYER block (state, speed, position, on floor) when a node in group `player` exists. |

`DebugOverlay` is toggled from `Main._input` only while `GameManager.is_in_gameplay()`, so it is unavailable in menus.
It runs with `PROCESS_MODE_ALWAYS` to keep refreshing while paused.

## 7. Input map

Defined in `project.godot` (`[input]`):

| Action | Keyboard | Gamepad |
| --- | --- | --- |
| `move_forward` / `move_back` / `move_left` / `move_right` | W / S / A / D and arrow keys | Left stick |
| `jump` | Space | Button 0 (bottom face) |
| `sprint` | Shift | Button 10 (right shoulder / RB) |
| `pause` | Escape and P | Button 6 (Start) |
| `toggle_debug_overlay` | F3 | Button 4 (Back/Select) |
| `camera_left/right/up/down` | none (mouse is handled as motion events) | Right stick axes 2/3 |

## 8. Testing architecture

- `tests/test_suite.gd` is a 34-line base class with `check_true/false/equal/approx`; `tests/test_runner.gd` discovers
  every `test_*` method of each suite listed in `SUITE_PATHS`, creates a fresh instance per test and exits non-zero on
  failure. No third-party test framework.
- `tests/integration/smoke_flow.gd/.tscn` runs the real `main.tscn` headless and drives the complete flow and
  locomotion (48 checks), including the legacy inline-loader path used by single-threaded web builds.
- `tests/visual/capture_screens.gd/.tscn` runs the real `main.tscn` windowed, walks through every screen, writes PNGs
  and `perf_native.json` into `artifacts/screenshots/` (git-ignored) and prints the same perf dictionary.

See [TESTING.md](TESTING.md) for commands and what is verified where.

## 9. Extension points and boundaries

| Next system | Where it plugs in | Notes / constraints |
| --- | --- | --- |
| New gameplay world | `Main.GAMEPLAY_SCENES` + a scene under `scenes/world/` | Must run under `PROCESS_MODE_PAUSABLE`; register a title for the loading screen |
| New player states | `PlayerStateMachine.State`, `update()`, unit tests, `PlayerController` | Add animation/input/network implications with the state (GDD/TDD section 4.2) |
| Vehicles | `scripts/vehicle/`, `scenes/vehicles/`, `data/vehicles/` | Local physics prototype first; keyboard/gamepad input and camera modes need their own tests |
| Combat | `scripts/combat/`, layer 6 `hitbox` | Hitboxes and damage flow are server/host authoritative later |
| Networking | `scripts/multiplayer/` | Host-authoritative model from the GDD/TDD; `PlayerController` is local-only. With native PC only, standard desktop transports (for example ENet/UDP, or a relay service) are available instead of browser WebRTC; the transport is chosen in the networking prototype and nothing in the current code assumes one |
| World streaming / save / audio | `maps/`, `data/`, `scripts/systems/` | Not implemented; add their docs (`WORLD_STREAMING.md`, `SAVE_SYSTEM.md`, `NETWORKING.md`) with the first real implementation |
| Settings / launcher UI | `scenes/ui/` | Menus are passive views driven by `Main`; keep that split |

**Performance guardrails for new code** (GDD/TDD sections 12-13): Compatibility renderer only; few dynamic shadowed
lights; reuse materials; avoid per-frame allocations and scene-tree searches in hot paths; keep gameplay logic within
the frame budget (16.67 ms at 60 FPS). Current measurements and their limits are in [PERFORMANCE.md](PERFORMANCE.md).

## 10. Known engine-level quirk

In headless runs that use `ResourceLoader.load_threaded_request()` and then quit, Godot 4.8 prints
`WARNING: 1 ObjectDB instance was leaked at exit` (one `RefCounted`). A standalone probe that only calls the threaded
loader and quits reproduces it, so it is treated as engine behaviour rather than a game leak; direct scene runs and
runs without threaded loading do not print it. Exit codes are unaffected.
