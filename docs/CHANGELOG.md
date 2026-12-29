# Changelog

All notable changes to Project Outlaw. Format loosely follows Keep a Changelog; versions follow the project version in
`project.godot` (`application/config/version`).

## [Unreleased]

### Changed

- **Platform direction (2026-12-29): native PC (Windows x86_64) only.** The browser-first approach and the web export
  are retired from active development, acceptance criteria and testing. This supersedes the browser-first/browser
  delivery parts of the GDD/TDD and master prompt for future work. The v0.1.0 Web preset, the inline web loading
  fallback in `Main`, `tools/serve_web.mjs` and related web code remain in the repository as **unmaintained legacy**
  until a deliberate cleanup removes them.
- `tools/export_builds.ps1` now defaults to `-Target windows` (previously `all`). `-Target web` and `-Target all` still
  work for legacy web builds but are no longer part of acceptance testing.
- Main menu tagline/hint (`scenes/ui/main_menu.tscn`) and the project description (`project.godot`) now describe a
  native PC prototype instead of a browser-first one. The hint mentions the native pause/release-mouse keys.
- Documentation updated to the native-PC-only direction: README, `ARCHITECTURE.md`, `BUILD_AND_EXPORT.md`,
  `TESTING.md`, `CODING_STANDARDS.md`, `PERFORMANCE.md`, `ASSET_LICENSES.md`. v0.1.0 web measurements and browser
  checks are retained as historical records.
- GitHub repository `INDUSFALCON/OUTLAW` connected as `origin` and used as the project's remote.

## [0.1.0] - 2026-12-29

First milestone: technical foundation (Milestone 01) and the core of the player controller (Milestone 02).
The project is runnable from source, exports to Web and Windows Desktop (the web export has since been retired; see
Unreleased), and is covered by automated checks.

### Added

- **Project configuration** (`project.godot`): Godot 4.8-stable, GDScript, `gl_compatibility` renderer, 1920x1080 viewport
  with 1280x720 window override, `canvas_items` stretch + `expand`, S3TC/BPTC import, 2048 shadow atlases, version `0.1.0`.
- **Input map**: `move_forward/back/left/right` (WASD, arrows, left stick), `jump` (Space, bottom face button),
  `sprint` (Shift, right shoulder), `pause` (Esc, P, Start), `toggle_debug_overlay` (F3, Back/Select),
  `camera_left/right/up/down` (right stick).
- **Physics layers**: `world`, `player`, `interactable`, `npc`, `vehicle`, `hitbox`, `trigger`, `prop`.
- **Autoloads**: `GameManager` (application state, web flag, pointer-capture policy, `state_changed` signal) and
  `EventBus` (`player_spawned`, `player_removed`, `game_paused`).
- **Application shell** (`scenes/application/main.tscn`, `scripts/application/main.gd`): main menu -> loading screen ->
  gameplay -> pause -> resume / quit to menu, with world swapping under `WorldRoot`.
- **Loading system**: threaded background loading polled from `_process()` on native builds; inline loading path for
  single-threaded web builds; loading progress and error fallback back to the main menu.
- **UI scenes** (`scenes/ui/`): main menu (Quit hidden on web), loading screen, pause menu, HUD, and an F3 performance
  overlay (FPS, frame ms, physics ms, draw calls, primitives, objects, nodes, memory, renderer, plus player telemetry).
- **Test range** (`scenes/world/test_range.tscn`, `scripts/world/test_range.gd`): environment with procedural sky and one
  shadowed directional light; 110 m ground using `assets/environment/materials/ground_grid.gdshader`; walls, crate
  steps, raised platform and ramp, pillars for camera collision, crate cluster, and barriers generated from a
  declarative `BOXES` table.
- **Third-person player** (`scenes/player/player.tscn`, `scripts/player/player_controller.gd`,
  `scripts/player/player_state_machine.gd`): camera-relative locomotion (walk 4.5 m/s, sprint 7.5 m/s, jump 7.0 m/s,
  gravity 22 m/s^2, acceleration/braking), `SpringArm3D` collision camera (4.6 m, FOV 70, pitch clamp -68..+24 degrees),
  mouse look while pointer-locked, gamepad look, click-to-recapture in browsers, placeholder figure built from
  primitives, pure locomotion state machine (`IDLE`, `MOVING`, `SPRINTING`, `JUMPING`, `FALLING`).
- **Export presets** (`export_presets.cfg`): `Web` (single-threaded, no GDExtension, adaptive canvas) and
  `Windows Desktop` (x86_64, embedded PCK).
- **Tools**: `tools/run_tests.ps1`, `tools/export_builds.ps1` (release/debug, Web/Windows, `-Clean`), and
  `tools/serve_web.mjs` (zero-dependency static server with correct wasm MIME type).
- **Tests**: zero-dependency unit runner and suites (`tests/unit/`, 12 tests), windowed visual capture
  (`tests/visual/`), and a headless integration smoke test of the real main scene (`tests/integration/`, 48 checks).
- **Documentation**: `README.md`, `docs/ARCHITECTURE.md`, `docs/BUILD_AND_EXPORT.md`, `docs/TESTING.md`,
  `docs/CODING_STANDARDS.md`, `docs/PERFORMANCE.md`, `docs/ASSET_LICENSES.md`, this changelog.
- **Repository hygiene**: `.gitignore` (Godot cache, exports, artifacts, logs), `.gitattributes` (LF normalization,
  binary markers), `.gdignore` markers for `exports/` and `artifacts/`, placeholder folder structure per GDD/TDD
  section 14.2.

### Fixed

- **Single-threaded web play flow:** `Main._process()` used to poll the threaded loader even while the inline web loader
  was running, which reports `THREAD_LOAD_INVALID_RESOURCE` and sent the game into its failure path. Loading is now
  gated by `_threaded_load_active` (only set for real threaded requests) and `_on_play_pressed()` picks the inline path
  when `GameManager.is_web and not OS.has_feature("threads")`. Covered by the inline-loader checks in the smoke test.
- **Smoke test under `--fixed-fps`:** threaded loading completes in wall-clock time, so the test now waits on a
  wall-clock deadline (`_wait_until_real`) instead of frame counts.
- Removed a duplicate `check_false` definition in `tests/unit/test_game_manager.gd`.

### Verified

- `tools/run_tests.ps1`: unit tests 12 run / 0 failed; integration smoke test 48 checks / 0 failed; exit code 0.
- Visual capture: 7 screenshots at 1280x720 produced and inspected; native performance JSON recorded (see
  [PERFORMANCE.md](PERFORMANCE.md)).
- Release exports built with `tools/export_builds.ps1`; Windows executable launched and played from the menu into the
  test range; web build served and played in a Chromium-based browser (menu, loading, gameplay, keyboard movement,
  F3 overlay, pause/resume).
- Debug exports produced successfully with `tools/export_builds.ps1 -Mode debug` for both presets (exported only, not
  launched; outputs deleted afterwards).

### Known limitations

- Placeholder capsule/primitive character, no animation rig, no audio, no save system, no settings menu, no launcher.
- No vehicles, combat, AI, missions, traffic, interiors, world streaming or multiplayer yet.
- Web pointer lock and mouse-look were not verifiable in the embedded test browser and still need a manual check in a
  normal browser tab; `Esc`-to-pause may require a second press when the browser consumes the first one to release
  pointer lock (`P` always pauses).
- Performance has only been measured on the development machine, not on the GDD/TDD target low-end hardware.
- Debug export builds were not launched, and physical gamepad input was not exercised in this version.
- Headless runs that use threaded loading print Godot's `1 ObjectDB instance was leaked at exit` warning (engine-level
  for this usage; exit code unaffected).
