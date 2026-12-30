# Project Outlaw

Native PC (Windows) three-player cooperative open-world crime game set in the fictional state of San Cordova.
Built with **Godot 4.8-stable**, **GDScript only**, on the **Compatibility** renderer.

> **Platform direction (2026-12-29): native PC only.**
> Development now targets **Windows x86_64 desktop** exclusively. The browser-first approach and the web export are
> retired from active development, acceptance criteria and testing; this decision supersedes the browser-first parts of
> the original GDD/TDD and master prompt. The v0.1.0 web preset, web loading fallback and `tools/serve_web.mjs` remain
> in the repository as *unmaintained legacy* until they are cleaned up; do not build new features on them.

> **Status: v0.2.0 - native-PC vehicle driving prototype (Milestone 03).**
> This is still a prototype, not a playable game. On top of the v0.1.0 foundation (one generated test range, one local
> third-person character, menu/loading/pause flow, Windows build, automated checks, telemetry) the Test Range now
> contains a drivable arcade sedan with damage and a looping traffic car. Combat, NPCs, missions, save data, audio and
> networking are not implemented.

## What works today

- **Application flow:** main menu -> loading screen -> Test Range -> pause -> resume -> quit to menu -> re-enter.
- **Third-person character:** camera-relative walk (4.5 m/s), sprint (7.5 m/s), jump (7.0 m/s launch speed), gravity,
  acceleration/braking, orbit camera with spring-arm collision, mouse look (pointer lock) and gamepad look.
- **Vehicles (new in 0.2.0):**
  - **Enter / exit:** walk up to the parked **Vantage S4** sedan; an `[E]  Enter Vantage S4` prompt appears. `E` seats
    the player (hidden passenger on the seat anchor, collision off) and hands the view to the vehicle's chase camera;
    `E` again exits at the first clear spot (driver door, passenger door, rear, front, roof fallback).
  - **Driving:** throttle / brake-reverse / steer / handbrake / reset upright on Godot's native `VehicleBody3D` with four
    raycast wheels, speed-sensitive steering, drive-force falloff toward 32 m/s top speed, handbrake that locks the rear
    wheels and lowers rear grip, and a parking brake while empty. Reset (`R`) flips an overturned car back onto its
    wheels or stops an upright car in place.
  - **Chase camera:** collision-aware spring-arm camera behind the car; mouse / right stick orbits and recentres behind
    the car while moving.
  - **Damage:** impacts above a 5.5 m/s delta-v threshold damage body (frontal bonus) and engine (frontal only). Engine
    death disables drive; body at zero wrecks the car, which then cannot be driven or entered.
  - **HUD:** driving mode shows vehicle name, speed (km/h), gear, engine/body health bars and status
    (`DRIVABLE` / `ENGINE DEAD` / `WRECKED`), and swaps the control list. F3 adds a `VEHICLE` telemetry block.
  - **Traffic:** a second, non-enterable sedan follows a looping octagon on the east side of the test range at 8 m/s,
    slows for corners, brakes to a stop behind a pedestrian or stationary car (speed-aware stop window), waits, and
    resumes when the road is clear.
- **Performance overlay (F3):** FPS, frame and physics time, draw calls, primitives, objects, nodes, memory, renderer,
  plus player telemetry and a vehicle block while driving.
- **Windows build:** x86_64 release executable with embedded PCK (`exports/windows/ProjectOutlaw.exe`).
- **Automated checks:** 57 headless unit tests, a 176-check headless integration smoke test (application flow, player,
  traffic and vehicles), and a windowed visual capture that saves 10 screenshots plus a performance JSON.
- **Legacy (not maintained):** the v0.1.0 Web export preset (`exports/browser/`) and its tooling still exist in the
  repo.

## Quick start

Prerequisites for the supported native PC target:

| Tool | Version used | Needed for |
| --- | --- | --- |
| Godot | **4.8-stable** (standard build, not .NET) | running, testing, exporting |
| Godot export templates | **4.8.stable** (added through the editor or installed in the user templates folder) | Windows export (`windows_release_x86_64.exe`, `windows_debug_x86_64.exe` and console wrappers) |
| PowerShell | 5.1+ (Windows PowerShell is sufficient) | `tools/run_tests.ps1`, `tools/export_builds.ps1` |
| Git | any recent version | version control |

Node.js 18+ is only needed if you deliberately run the legacy `tools/serve_web.mjs` helper for the unmaintained web
export.

### Run from source

- **Editor:** import `project.godot` in Godot 4.8, then press **F5** (main scene: `res://scenes/application/main.tscn`).
- **Command line:**

  ```powershell
  & 'G:\Tools\Godot\4.8-stable\Godot_v4.8-stable_win64.exe' --path .
  ```

### Controls

On foot:

| Action | Keyboard / mouse | Gamepad |
| --- | --- | --- |
| Move | `W` `A` `S` `D` or arrow keys | Left stick |
| Sprint | `Shift` | Right shoulder button (RB / R1) |
| Jump | `Space` | Bottom face button (A / Cross) |
| Interact / enter vehicle | `E` | Left face button (X / Square) |
| Camera | Mouse (pointer captured while playing) | Right stick |
| Performance overlay | `F3` | Back / Select |
| Pause / resume | `Esc` or `P` | Start |

Driving (same movement keys, re-used for the car):

| Action | Keyboard / mouse | Gamepad |
| --- | --- | --- |
| Throttle | `W` or `Up` | Left stick up |
| Brake / reverse | `S` or `Down` | Left stick down |
| Steer | `A` `D` or `Left` `Right` | Left stick left / right |
| Handbrake | `Space` | Bottom face button (A / Cross) |
| Reset upright / stop | `R` | D-pad down |
| Exit vehicle | `E` | Left face button (X / Square) |
| Look / recentre | Mouse | Right stick |
| Pause / resume | `Esc` or `P` | Start |

Pausing releases the mouse so the pause menu can be used; resuming (by button or `Esc`/`P`) captures it again.

### Run the tests

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools/run_tests.ps1
```

Add `-WithVisualCapture` to also run the windowed screenshot/performance capture (needs a desktop session).
Godot is located through `-Godot <path>`, then `$env:GODOT_BIN`, then the pinned local install, then `godot` on `PATH`.
See [docs/TESTING.md](docs/TESTING.md).

### Build

```powershell
# Release export for the supported target: exports/windows/ProjectOutlaw.exe
powershell -NoProfile -ExecutionPolicy Bypass -File tools/export_builds.ps1
```

The script defaults to `-Target windows`. The legacy Web preset can still be exported with `-Target web` or
`-Target all`, but it is not part of current acceptance testing. Exports are git-ignored build outputs. Details,
including debug exports (`-Mode debug`), output folders and manual Godot CLI commands, are in
[docs/BUILD_AND_EXPORT.md](docs/BUILD_AND_EXPORT.md).

## Repository layout

```text
project.godot            Engine/project settings (1920x1080 viewport, gl_compatibility, input map, physics layers)
export_presets.cfg       "Windows Desktop" (active) and "Web" (legacy) export presets
icon.svg                 Original Project Outlaw icon

data/
  vehicles/sedan.tres    "Vantage S4" VehicleData tuning (handling, wheels, grip, durability)

scripts/
  application/main.gd    Screen flow, world loading, pause state
  systems/               GameManager and EventBus autoloads
  player/                PlayerController (movement, camera, vehicle enter/exit) and PlayerStateMachine (pure states)
  vehicle/               VehicleController, VehicleData, VehicleDamage, VehicleExit, VehicleCamera, TrafficPathFollower
  ui/                    MainMenu, LoadingScreen, PauseMenu, Hud, DebugOverlay scripts
  world/test_range.gd    Generates the blockout test range from a declarative table
  ai/ combat/ missions/ multiplayer/   Empty placeholders for later systems

scenes/
  application/main.tscn  Root scene: WorldRoot + all UI layers
  player/player.tscn     Placeholder capsule character, segmented primitive visual, SpringArm3D camera rig
  vehicles/sedan.tscn    Vantage S4 sedan: VehicleBody3D, four wheels, primitive body, chase camera rig
  world/test_range.tscn  Test range root, sky/environment, sun, player spawn, parked + traffic sedans
  ui/*.tscn              Menu, loading, HUD, pause and debug overlay scenes
  ai/ missions/          Empty placeholders

assets/
  environment/materials/ground_grid.gdshader   World-space measurement grid shader
  animations/ audio/ buildings/ characters/ ui/ vehicles/ weapons/   Empty placeholders

resources/ maps/         Empty placeholders (interiors, roads, sectors)
tests/
  test_runner.gd, test_suite.gd   Zero-dependency unit test runner and base class
  unit/                  GameManager, PlayerStateMachine, VehicleDamage, TrafficPathFollower, VehicleExit tests
  integration/           Headless smoke test of the real main scene (app flow, player, traffic, vehicles)
  visual/                Windowed screenshot + performance capture (10 shots)
tools/
  run_tests.ps1          Runs the automated checks
  export_builds.ps1      Release/debug exports (Windows by default; legacy Web still available)
  serve_web.mjs          Legacy static server for the retired web export
docs/                    Architecture, build, testing, coding standards, performance, assets, changelog
exports/, artifacts/     Git-ignored build outputs / captures (each has a .gdignore marker)
```

## Documentation

| Document | Contents |
| --- | --- |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | Runtime structure, scene flow, loading, pause model, player design, vehicle and traffic systems, test range, extension points |
| [docs/BUILD_AND_EXPORT.md](docs/BUILD_AND_EXPORT.md) | Windows export (supported), helper scripts, manual export, legacy web export notes |
| [docs/TESTING.md](docs/TESTING.md) | Test layers, commands, coverage, native QA checklist, what was verified, legacy web notes |
| [docs/CODING_STANDARDS.md](docs/CODING_STANDARDS.md) | GDScript, scene, platform, testing and Git rules |
| [docs/PERFORMANCE.md](docs/PERFORMANCE.md) | How performance is measured and what the current numbers do (and do not) prove |
| [docs/ASSET_LICENSES.md](docs/ASSET_LICENSES.md) | Provenance and license register for every asset |
| [docs/CHANGELOG.md](docs/CHANGELOG.md) | Version history and direction changes |

Design references: `PROJECT_OUTLAW_GDD_TDD_v1.md` (GDD/TDD) and `PROJECT_OUTLAW_MASTER_PROMPT_v1.md`, superseded on
browser-first delivery by the native-PC-only decision above. System-specific documents suggested by the master prompt
(networking, world streaming, save system, performance budget) will be added when those systems exist; this repository
documents only what is implemented.

## Scope boundaries (what is intentionally not here yet)

- No combat, AI/NPC pedestrians, wanted system, missions, interiors or world streaming. Traffic is one car following a
  hand-authored waypoint loop, not a traffic system.
- No vehicle variety, tuning UI, repair interaction, vehicle audio, wheel rotation visuals or deformation.
- No networking or three-player session code. `PlayerController` is the local-input version; remote player
  representations will be separate, replicated actors. Native PC opens standard desktop transports (for example
  ENet / UDP) that were not available under the browser-first plan; the transport will be chosen in the networking prototype.
- No save system, settings menu, audio, animation rig, launcher, or online services.
- The character and the Vantage S4 are placeholders built from Godot primitives; the test range is a blockout, not San
  Cordova.
- No code license has been chosen yet; all code and assets in this repository were created for this project unless
  listed otherwise in [docs/ASSET_LICENSES.md](docs/ASSET_LICENSES.md).
