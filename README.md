# Project Outlaw

Browser-first, three-player cooperative open-world crime game set in the fictional state of San Cordova.
Built with **Godot 4.8-stable**, **GDScript only**, on the **Compatibility** renderer (WebGL 2 / OpenGL ES 3.0 class hardware).

> **Status: v0.1.0 - technical foundation + player controller core.**
> This is not a playable game yet. It is the smallest verified foundation the full game can grow from:
> one generated test range, one local third-person character, a menu/loading/pause flow, a web build, a Windows build,
> automated checks and performance telemetry. Vehicles, combat, NPCs, missions, save data, audio and networking are not implemented.

## What works today

- **Application flow:** main menu -> loading screen -> Test Range -> pause -> resume -> quit to menu -> re-enter.
- **Third-person character:** camera-relative walk (4.5 m/s), sprint (7.5 m/s), jump (7.0 m/s launch speed), gravity,
  acceleration/braking, orbit camera with spring-arm collision, mouse look (pointer lock) and gamepad look.
- **Performance overlay (F3):** FPS, frame and physics time, draw calls, primitives, objects, nodes, memory, renderer, and player state.
- **Browser build:** single-threaded WebAssembly (no `SharedArrayBuffer`, no cross-origin isolation headers, no GDExtension).
- **Windows build:** x86_64 release executable with embedded PCK.
- **Automated checks:** 12 headless unit tests, a 48-check headless integration smoke test, and a windowed visual capture
  that saves screenshots plus a performance JSON.

## Quick start

Prerequisites:

| Tool | Version used | Needed for |
| --- | --- | --- |
| Godot | **4.8-stable** (standard build, not .NET) | running, testing, exporting |
| Godot export templates | **4.8.stable** (added through the editor or installed in the user templates folder) | exports |
| Node.js | 18+ (verified with v26.13.0) | `tools/serve_web.mjs`, the zero-dependency local web server |
| PowerShell | 5.1+ (Windows PowerShell is sufficient) | `tools/run_tests.ps1`, `tools/export_builds.ps1` |
| Git | any recent version | version control |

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
| Camera | Mouse (pointer locked) | Right stick |
| Performance overlay | `F3` | Back / Select |
| Pause / resume | `Esc` or `P` | Start |

**Browser note:** browsers only grant pointer lock from a user gesture and may consume the first `Esc` to release it.
If `Esc` does not open the pause menu, press it again, use the pause menu's Resume button, or press `P` (which always toggles pause).
While playing with pointer lock released, clicking the game view re-captures the mouse.

### Run the tests

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools/run_tests.ps1
```

Add `-WithVisualCapture` to also run the windowed screenshot/performance capture (needs a desktop session).
Godot is located through `-Godot <path>`, then `$env:GODOT_BIN`, then the pinned local install, then `godot` on `PATH`.
See [docs/TESTING.md](docs/TESTING.md).

### Build and serve

```powershell
# Release exports: exports/browser/ (Web) and exports/windows/ProjectOutlaw.exe (Windows Desktop)
powershell -NoProfile -ExecutionPolicy Bypass -File tools/export_builds.ps1

# Serve the web export at http://localhost:8060/
node tools/serve_web.mjs
```

Open `http://localhost:8060/` in a Chromium-based browser (or any modern browser with WebGL 2).
The exports are git-ignored build outputs. Details, including debug exports and manual Godot CLI commands, are in
[docs/BUILD_AND_EXPORT.md](docs/BUILD_AND_EXPORT.md).

## Repository layout

```text
project.godot            Engine/project settings (1920x1080 viewport, gl_compatibility, input map, physics layers)
export_presets.cfg       "Windows Desktop" and "Web" export presets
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
  export_builds.ps1      Release/debug exports for Web and Windows Desktop
  serve_web.mjs          Static file server for exports/browser
docs/                    Architecture, build, testing, coding standards, performance, assets, changelog
exports/, artifacts/     Git-ignored build outputs / captures (each has a .gdignore marker)
```

## Documentation

| Document | Contents |
| --- | --- |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | Runtime structure, scene flow, loading, pause model, player design, extension points |
| [docs/BUILD_AND_EXPORT.md](docs/BUILD_AND_EXPORT.md) | Export presets, helper scripts, manual export, web hosting requirements |
| [docs/TESTING.md](docs/TESTING.md) | Test layers, commands, manual QA checklist, known test-environment quirks |
| [docs/CODING_STANDARDS.md](docs/CODING_STANDARDS.md) | GDScript, scene, testing, Git and browser-compatibility rules |
| [docs/PERFORMANCE.md](docs/PERFORMANCE.md) | How performance is measured and what the current numbers do (and do not) prove |
| [docs/ASSET_LICENSES.md](docs/ASSET_LICENSES.md) | Provenance and license register for every asset |
| [docs/CHANGELOG.md](docs/CHANGELOG.md) | Version history |

Design references: `PROJECT_OUTLAW_GDD_TDD_v1.md` (GDD/TDD) and `PROJECT_OUTLAW_MASTER_PROMPT_v1.md`.
System-specific documents suggested by the master prompt (networking, world streaming, save system, performance
budget) will be added when those systems exist; this repository documents only what is implemented.

## Scope boundaries (what is intentionally not here yet)

- No vehicles, combat, AI/NPCs, traffic, wanted system, missions, interiors or world streaming.
- No networking or three-player session code. `PlayerController` is the local-input version; remote player
  representations will be separate, replicated actors.
- No save system, settings menu, audio, animation rig, or browser launcher (guest login, lobbies, invite codes, asset streaming).
- The character is a placeholder built from Godot primitives; the test range is a blockout, not San Cordova.
- No code license has been chosen yet; all code and assets in this repository were created for this project unless
  listed otherwise in [docs/ASSET_LICENSES.md](docs/ASSET_LICENSES.md).
