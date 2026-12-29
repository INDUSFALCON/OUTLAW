# Project Outlaw

Native PC (Windows) three-player cooperative open-world crime game set in the fictional state of San Cordova.
Built with **Godot 4.8-stable**, **GDScript only**, on the **Compatibility** renderer.

> **Platform direction (2026-12-29): native PC only.**
> Development now targets **Windows x86_64 desktop** exclusively. The browser-first approach and the web export are
> retired from active development, acceptance criteria and testing; this decision supersedes the browser-first parts of
> the original GDD/TDD and master prompt. The v0.1.0 web preset, web loading fallback and `tools/serve_web.mjs` remain
> in the repository as *unmaintained legacy* until they are cleaned up; do not build new features on them.

> **Status: v0.1.0 - technical foundation + player controller core.**
> This is not a playable game yet. It is the smallest verified foundation the full game can grow from:
> one generated test range, one local third-person character, a menu/loading/pause flow, a Windows build,
> automated checks and performance telemetry. Vehicles, combat, NPCs, missions, save data, audio and networking are not
> implemented.

## What works today

- **Application flow:** main menu -> loading screen -> Test Range -> pause -> resume -> quit to menu -> re-enter.
- **Third-person character:** camera-relative walk (4.5 m/s), sprint (7.5 m/s), jump (7.0 m/s launch speed), gravity,
  acceleration/braking, orbit camera with spring-arm collision, mouse look (pointer lock) and gamepad look.
- **Performance overlay (F3):** FPS, frame and physics time, draw calls, primitives, objects, nodes, memory, renderer, and player state.
- **Windows build:** x86_64 release executable with embedded PCK (`exports/windows/ProjectOutlaw.exe`), verified by
  launching, entering the test range and playing.
- **Automated checks:** 12 headless unit tests, a 48-check headless integration smoke test, and a windowed visual capture
  that saves screenshots plus a performance JSON.
- **Legacy (not maintained):** the v0.1.0 Web export (`exports/browser/`) and its tooling still exist in the repo.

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

| Action | Keyboard / mouse | Gamepad |
| --- | --- | --- |
| Move | `W` `A` `S` `D` or arrow keys | Left stick |
| Sprint | `Shift` | Right shoulder button (RB / R1) |
| Jump | `Space` | Bottom face button (A / Cross) |
| Camera | Mouse (pointer captured while playing) | Right stick |
| Performance overlay | `F3` | Back / Select |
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

scripts/
  application/main.gd    Screen flow, world loading, pause state
  systems/               GameManager and EventBus autoloads
  player/                PlayerController (movement + camera) and PlayerStateMachine (pure locomotion states)
  ui/                    MainMenu, LoadingScreen, PauseMenu, DebugOverlay scripts
  world/test_range.gd    Generates the blockout test range from a declarative table
  vehicle/ ai/ combat/ missions/ multiplayer/   Empty placeholders for later systems

scenes/
  application/main.tscn  Root scene: WorldRoot + all UI layers
  player/player.tscn     Placeholder capsule character, segmented primitive visual, SpringArm3D camera rig
  world/test_range.tscn  Test range root, sky/environment, sun, player spawn
  ui/*.tscn              Menu, loading, HUD, pause and debug overlay scenes
  vehicles/ ai/ missions/                      Empty placeholders

assets/
  environment/materials/ground_grid.gdshader   World-space measurement grid shader
  animations/ audio/ buildings/ characters/ ui/ vehicles/ weapons/   Empty placeholders

data/ resources/ maps/   Empty placeholders (characters, missions, vehicles, weapons / interiors, roads, sectors)
tests/
  test_runner.gd, test_suite.gd   Zero-dependency unit test runner and base class
  unit/                  GameManager and PlayerStateMachine tests
  integration/           Headless smoke test of the real main scene
  visual/                Windowed screenshot + performance capture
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
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | Runtime structure, scene flow, loading, pause model, player design, extension points, legacy web notes |
| [docs/BUILD_AND_EXPORT.md](docs/BUILD_AND_EXPORT.md) | Windows export (supported), helper scripts, manual export, legacy web export notes |
| [docs/TESTING.md](docs/TESTING.md) | Test layers, commands, native QA checklist, what was verified, legacy web notes |
| [docs/CODING_STANDARDS.md](docs/CODING_STANDARDS.md) | GDScript, scene, platform, testing and Git rules |
| [docs/PERFORMANCE.md](docs/PERFORMANCE.md) | How performance is measured and what the current numbers do (and do not) prove |
| [docs/ASSET_LICENSES.md](docs/ASSET_LICENSES.md) | Provenance and license register for every asset |
| [docs/CHANGELOG.md](docs/CHANGELOG.md) | Version history and direction changes |

Design references: `PROJECT_OUTLAW_GDD_TDD_v1.md` (GDD/TDD) and `PROJECT_OUTLAW_MASTER_PROMPT_v1.md`, superseded on
browser-first delivery by the native-PC-only decision above. System-specific documents suggested by the master prompt
(networking, world streaming, save system, performance budget) will be added when those systems exist; this repository
documents only what is implemented.

## Scope boundaries (what is intentionally not here yet)

- No vehicles, combat, AI/NPCs, traffic, wanted system, missions, interiors or world streaming.
- No networking or three-player session code. `PlayerController` is the local-input version; remote player
  representations will be separate, replicated actors. Native PC opens standard desktop transports (for example
  ENet / UDP) that were not available under the browser-first plan; the transport will be chosen in the networking prototype.
- No save system, settings menu, audio, animation rig, launcher, or online services.
- The character is a placeholder built from Godot primitives; the test range is a blockout, not San Cordova.
- No code license has been chosen yet; all code and assets in this repository were created for this project unless
  listed otherwise in [docs/ASSET_LICENSES.md](docs/ASSET_LICENSES.md).
