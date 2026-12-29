# Testing

What is tested, how to run it, what was verified for v0.1.0, and what still needs a human in a real browser.

## 1. Test layers

| Layer | Location | Runs in | What it proves |
| --- | --- | --- | --- |
| Unit tests | `tests/unit/*.gd` via `tests/test_runner.gd` | Godot `--headless` script (a few seconds) | Pure logic: state transitions, signal rules, GameManager state machine |
| Integration smoke test | `tests/integration/smoke_flow.tscn` + `.gd` | Godot `--headless --fixed-fps 60` (a few seconds) | The real `main.tscn` boots and the whole menu -> loading -> gameplay -> pause -> quit flow works, plus real physics locomotion and both loading paths |
| Visual capture | `tests/visual/capture_screens.tscn` + `.gd` | Windowed desktop session (under a minute) | Every screen renders correctly; saves 7 PNGs and `perf_native.json` to `artifacts/screenshots/` |
| Manual / browser QA | Checklist in section 5 | Real browser, Windows build | Pointer lock, mouse look, real keyboard input, platform visuals |

There is no third-party test framework or addon. `tests/test_suite.gd` provides `check_true`, `check_false`,
`check_equal`, `check_approx`; `tests/test_runner.gd` lists suites in `SUITE_PATHS`, runs every `test_*` method on a
fresh instance, prints PASS/FAIL per test and exits 1 if anything failed. Add new suites to `SUITE_PATHS`.

## 2. Running the automated checks

```powershell
# Everything headless (unit + integration smoke) with a pass/fail summary and proper exit code
powershell -NoProfile -ExecutionPolicy Bypass -File tools/run_tests.ps1

# Also run the windowed capture (briefly opens a game window; needs a desktop session)
powershell -NoProfile -ExecutionPolicy Bypass -File tools/run_tests.ps1 -WithVisualCapture

# Individual groups
powershell -NoProfile -ExecutionPolicy Bypass -File tools/run_tests.ps1 -SkipIntegration
powershell -NoProfile -ExecutionPolicy Bypass -File tools/run_tests.ps1 -SkipUnit
```

`-Godot <path>` (or `$env:GODOT_BIN`) selects the engine executable; otherwise the script tries the pinned local
install and then `godot` on `PATH`.

Direct commands, equivalent to what the script runs:

```powershell
$godot = 'G:\Tools\Godot\4.8-stable\Godot_v4.8-stable_win64_console.exe'

# Unit tests
& $godot --headless --path . --script res://tests/test_runner.gd

# Integration smoke test
& $godot --headless --fixed-fps 60 --path . res://tests/integration/smoke_flow.tscn

# Visual capture + perf JSON (optional user arg: -- --out=C:/some/dir)
& $godot --path . --disable-vsync res://tests/visual/capture_screens.tscn
```

All commands return exit code 0 on success and 1 on failure.

## 3. Unit test coverage (12 tests, 34 checks)

`tests/unit/test_player_state_machine.gd` (10 tests):

- starts in `IDLE` with `previous_state == IDLE`
- ground + input -> `MOVING`
- sprint requires move input (`sprint` alone stays `IDLE`)
- releasing input on the ground -> `IDLE`
- airborne with upward velocity -> `JUMPING` regardless of input
- airborne with zero vertical velocity counts as `FALLING`
- descending airborne -> `FALLING`
- landing with input + sprint -> `SPRINTING`, then idle
- `state_changed` fires only on real transitions and carries correct previous/current values
- `state_to_name()` returns stable uppercase names (`IDLE`, `MOVING`, `SPRINTING`, `JUMPING`, `FALLING`)

`tests/unit/test_game_manager.gd` (2 tests):

- initial state is `BOOT`, not in gameplay
- `set_state()` emits `state_changed(previous, current)` only on real transitions; `is_in_gameplay()` is true only in
  `PLAYING` / `PAUSED`

## 4. Integration smoke test coverage (48 checks)

`tests/integration/smoke_flow.gd` instantiates the real `main.tscn` inside a test root and drives it without a window:

1. Project setting `rendering/renderer/rendering_method == "gl_compatibility"`.
2. Boots into `MAIN_MENU` with menu visible, loading + HUD hidden.
3. Pressing Play (emitting the button's `pressed` signal) enters `LOADING`, shows the loading screen, hides the menu.
4. Threaded load finishes in real time (wall-clock wait helper) and enters `PLAYING`; loading hidden, HUD visible.
5. `WorldRoot` holds exactly one world, which runs `PROCESS_MODE_PAUSABLE`; player is in group `player`, spawns at
   `(0, 0.05, 16)` (within 0.5 m), lands on the floor and starts `IDLE`.
6. Walk: holding `move_forward` for 60 physics ticks reaches `MOVING`, horizontal speed 4.5 +/- 0.2 m/s, covers > 3.5 m
   and moves toward -Z (camera forward).
7. Release: brakes below 0.05 m/s and returns to `IDLE`.
8. Sprint: `move_forward` + `sprint` reaches `SPRINTING`, 7.5 +/- 0.2 m/s; releasing returns to `IDLE`.
9. Jump: leaves the floor with positive vertical velocity, state `JUMPING`, lands again and returns to `IDLE`.
10. Pause via the real `pause` action: state `PAUSED`, tree paused, pause menu visible, player position frozen even
    while `move_forward` is pressed. Pause again resumes: `PLAYING`, tree unpaused, menu hidden.
11. `toggle_debug_overlay` action shows the overlay, its label contains `FPS` and `PLAYER`; toggling again hides it.
12. Pause -> emit Quit to menu button: state `MAIN_MENU`, tree unpaused, world cleared, menu/HUD/pause visibility
    correct, player removed from the tree.
13. Second Play: loads `PLAYING` again, respawns the player, still exactly one world.
14. Inline loader path used by single-threaded web builds: calling `_begin_loading(..., true)` enters `LOADING`,
    reaches `PLAYING`, spawns and lands the player, and leaves exactly one world. This path does **not** use the
    threaded loader and therefore avoids the web-only polling bug fixed in v0.1.0.

It also prints a headless telemetry snapshot (nodes, static memory, and zeroes for rendering monitors, which need a
display).

Notes:

- `--fixed-fps 60` makes game time advance faster than wall-clock time. Threaded loading finishes on a worker thread in
  real time, so the smoke test waits for `PLAYING` with `_wait_until_real()` (wall-clock deadline + `OS.delay_msec(1)`)
  rather than counting frames. Physics behaviour itself is frame-counted (`_wait_physics_frames`).
- A single-run `--headless --check-only --script <file>` is not a useful check here because the script refers to
  autoloads (`GameManager`, `EventBus`) that only exist when the project runs; use the test runner instead.
- `--headless` with `--fixed-fps` still runs physics at 60 ticks per simulated second, which is what the speed
  assertions rely on.

## 5. Visual capture (`tests/visual/capture_screens.gd`)

Windowed run of the real application. It creates `artifacts/screenshots/` and ensures `artifacts/.gdignore` exists so
Godot's resource scanner and exports ignore captures. It writes:

| File | When |
| --- | --- |
| `01_main_menu.png` | after boot |
| `02_loading.png` | while the loading screen is visible |
| `03_gameplay_spawn.png` | shortly after entering gameplay |
| `04_gameplay_moving_jump.png` | while holding forward, after injecting a mouse-motion event and pressing jump |
| `05_gameplay_debug_overlay.png` | F3 overlay enabled; perf dictionary sampled |
| `06_pause_menu.png` | after toggling pause |
| `07_main_menu_after_session.png` | after quitting to menu |
| `perf_native.json` | final performance dictionary (see [PERFORMANCE.md](PERFORMANCE.md)) |

The capture fails (exit 1) if gameplay does not start or the pause input does not pause. Inspect the PNGs after
running it; the images are the assertion for layout and rendering.

## 6. Manual QA checklist

Run this before calling a milestone done, on the machine(s) you care about. Automated checks cover logic and flow;
the items marked **manual** below cannot be proven by the headless suite.

### 6.1 Source run (editor F5 or CLI `--path .`)

- [ ] Main menu renders, Play has focus, keyboard navigation works.
- [ ] Play shows the loading screen and enters the Test Range with HUD and player visible.
- [ ] Walk in all four directions relative to the camera; character model turns toward movement.
- [ ] Sprint and jump; land on the crate steps, the ramp and the platform.
- [ ] Mouse look rotates the camera smoothly; camera does not clip through the pillars or walls (**manual**).
- [ ] `F3` toggles the overlay; values update; player state/speed/position block appears.
- [ ] `Esc` or `P` pauses; the world freezes; Resume continues; Quit to menu works; starting a second session works.
- [ ] `Quit` in the main menu closes the application.
- [ ] Gamepad: left stick moves, right stick looks, RB sprints, bottom face button jumps, Start pauses (**manual**;
      not tested on physical hardware for v0.1.0).

### 6.2 Web build

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools/export_builds.ps1 -Target web
node tools/serve_web.mjs
# open http://localhost:8060/ in a normal (top-level) browser tab
```

- [ ] Main menu renders; **Quit** button is not shown on web.
- [ ] Play -> brief loading screen -> Test Range with HUD and player.
- [ ] First click on the game view grants pointer lock (cursor disappears); mouse look rotates the camera (**manual**).
- [ ] `W A S D`, `Shift`, `Space` move/sprint/jump; `F3` overlay shows FPS, frame/physics ms, draw calls, renderer
      `gl_compatibility / opengl3`.
- [ ] `Esc` (browser may consume the first press to release pointer lock) or `P` pauses; Resume continues; Quit to
      menu returns to the title; a second session loads.
- [ ] No errors in the browser console other than expected pointer-lock rejections when the page is embedded or
      not focused.

### 6.3 Exported builds

- [ ] `exports/windows/ProjectOutlaw.exe` launches, shows the main menu, plays, pauses and quits.
- [ ] Reloading the web page after a hard refresh works (no stale cache issues).

## 7. What was verified for v0.1.0

| Check | How | Result |
| --- | --- | --- |
| Unit tests | `tools/run_tests.ps1` | 12 tests, 0 failed |
| Integration smoke test | `tools/run_tests.ps1` | 48 checks, 0 failed, exit 0 |
| Windowed visual capture | `capture_screens.tscn` run directly | 7 PNGs at 1280x720, all inspected; perf JSON written |
| Windows release build | Launched `exports/windows/ProjectOutlaw.exe`, captured main menu, sent Enter, captured gameplay | Menu and Test Range rendered; process closed |
| Web release build | Served `exports/browser/` with `tools/serve_web.mjs` on port 8060, opened in the OpenCode desktop browser (Chromium, WebGL 2) | Menu rendered (no Quit button), Play -> loading -> gameplay, F3 overlay, pause/resume worked; see limitations below |
| Web keyboard input | Synthetic `KeyboardEvent`s dispatched on the canvas in the browser page | Player walked (4.50 m/s, position moved from z=-1.8 to z=-3.5 then stopped); `Escape` toggled pause/resume |
| Debug export variant | `tools/export_builds.ps1 -Mode debug` for both presets | Exported to `exports/debug/browser/` (~31.1 MB) and `exports/debug/windows/` (`ProjectOutlaw.exe` + console wrapper, ~94.1 MiB), exit code 0; outputs were not launched and were deleted afterwards |
| Engine exit warning | Observed in headless runs using threaded load | `WARNING: 1 ObjectDB instance was leaked at exit` (one RefCounted); reproduced with a standalone threaded-load probe; exit code stays 0 |

### Not verified for v0.1.0 (needs a human in a normal browser / on hardware)

- **Pointer lock and mouse-look in the web build.** The embedded OpenCode browser rejected `requestPointerLock` with
  `WrongDocumentError` / `SecurityError: The root document of this element is not valid for pointer lock`, so the
  browser test could not exercise mouse-look. Mouse-look was verified natively (injected `InputEventMouseMotion` rotated
  the camera in `04_gameplay_moving_jump.png`), and the web code path for mouse-look is the same script, but the browser
  pointer-lock grant itself remains to be confirmed in a normal browser tab.
- **Real `Esc` handling in browsers.** Browsers may use the first `Esc` to exit pointer lock without delivering a
  key event to the page. `P` always toggles pause, and the pause menu's Resume button works with the mouse; confirm the
  exact `Esc` behaviour in your target browsers. No `pointerlockchange` handler exists yet.
- **Physical gamepad input**, high-DPI touch devices, Safari/Firefox, and mobile browsers.
- **Low-end target hardware** (Ryzen 3 1200 / GTX 1650 / 8 GB RAM / HDD). All measurements so far are on the
  development machine; see [PERFORMANCE.md](PERFORMANCE.md).
- **Opening the project interactively in the Godot editor GUI** (the project has been loaded, imported, run and
  exported through the Godot CLI).
- **Launching the debug export builds** (they were produced successfully but not run; see the table above).

## 8. Known warnings and quirks

| Observation | Status |
| --- | --- |
| `WARNING: 1 ObjectDB instance was leaked at exit` after headless runs that use the threaded loader, including the smoke test and the raw probe | Engine-level for our usage (one `RefCounted`); documented in [ARCHITECTURE.md](ARCHITECTURE.md) section 10. Exit code is 0. Re-check after engine updates |
| Headless telemetry shows `fps=1`, `draw_calls=0`, `video_mem=0.0` | Expected: headless uses a dummy display; use the windowed capture or in-game F3 overlay for rendering numbers |
| Web F3 overlay shows `Static mem 0.0 MB` | `Performance.MEMORY_STATIC` is not reported in this web build; other web telemetry (frame ms, physics ms, draw calls, primitives, objects, nodes, video mem) is populated |
| `Static mem` / draw call values differ between web and native | Different platform baselines and rendering paths; compare like with like |
| Smoke test prints `player is grounded before jumping` only after landing waits | If this fails, earlier failures usually explain it; read the first FAIL line |

## 9. Adding tests

- **Unit:** add `tests/unit/test_<thing>.gd` extending `res://tests/test_suite.gd` with `test_*` methods, then append
  its path to `SUITE_PATHS` in `tests/test_runner.gd`. Keep logic in pure classes so it can be tested this way.
- **Integration:** extend `tests/integration/smoke_flow.gd` with new `_check()` steps. Use `_wait_until()` for
  simulation-dependent conditions and `_wait_until_real()` for anything involving background threads or wall-clock time.
- **Visual:** add a `_snapshot("NN_name.png")` step in `tests/visual/capture_screens.gd` if a new screen or state
  should be reviewed.
- Never claim a check passed unless it was actually run and its output observed.
