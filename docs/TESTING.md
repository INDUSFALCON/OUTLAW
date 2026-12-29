# Testing

What is tested, how to run it, what was verified, and what still needs a human on native Windows.

> **Platform direction (2026-12-29): native PC only.** Windows x86_64 is the only supported target. The web checks from
> v0.1.0 are kept below as a historical record only; the web export is legacy and unmaintained.

## 1. Test layers

| Layer | Location | Runs in | What it proves |
| --- | --- | --- | --- |
| Unit tests | `tests/unit/*.gd` via `tests/test_runner.gd` | Godot `--headless` script (a few seconds) | Pure logic: state transitions, signal rules, GameManager state machine |
| Integration smoke test | `tests/integration/smoke_flow.tscn` + `.gd` | Godot `--headless --fixed-fps 60` (a few seconds) | The real `main.tscn` boots and the whole menu -> loading -> gameplay -> pause -> quit flow works, plus real physics locomotion and both loading paths |
| Visual capture | `tests/visual/capture_screens.tscn` + `.gd` | Windowed desktop session (under a minute) | Every screen renders correctly; saves 7 PNGs and `perf_native.json` to `artifacts/screenshots/` |
| Manual PC QA | Checklist in section 6 | Source run and the exported `ProjectOutlaw.exe` | Real keyboard/mouse feel, pointer capture, real Windows build behaviour, visuals |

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
   This is the path every supported Windows build takes.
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
14. Legacy inline loader path (kept for the retired single-threaded web export): calling `_begin_loading(..., true)`
    enters `LOADING`, reaches `PLAYING`, spawns and lands the player, and leaves exactly one world. Windows builds never
    take this branch (`GameManager.is_web` is false), but keeping the check prevents the legacy code from rotting
    silently until it is removed.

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

## 6. Manual QA checklist (native Windows)

Run this before calling a milestone done. Automated checks cover logic and flow; the items below cover real
input and the exported build.

### 6.1 Source run (editor F5 or CLI `--path .`)

- [ ] Main menu renders, Play has focus, keyboard navigation works, **Quit to Desktop** is visible and closes the app.
- [ ] Play shows the loading screen and enters the Test Range with HUD and player visible; the mouse cursor is captured.
- [ ] Walk in all four directions relative to the camera; character model turns toward movement.
- [ ] Sprint and jump; land on the crate steps, the ramp and the platform. Walk into the barrier at the range centre
      and confirm the player stops/slides instead of passing through.
- [ ] Mouse look rotates the camera smoothly; camera does not clip through the pillars or walls.
- [ ] `F3` toggles the overlay; values update; player state/speed/position block appears.
- [ ] `Esc` or `P` pauses; the cursor is released; the world freezes; Resume continues and recaptures the mouse.
- [ ] Quit to menu works; starting a second session works.
- [ ] Gamepad: left stick moves, right stick looks, RB sprints, bottom face button jumps, Start pauses (**not yet
      tested on physical hardware**).
- [ ] Window resize (for example maximise, 1920x1080 fullscreen) keeps UI readable with no clipping.

### 6.2 Windows release build

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools/export_builds.ps1
# then run exports\windows\ProjectOutlaw.exe
```

- [ ] `ProjectOutlaw.exe` launches without a console window and shows the main menu.
- [ ] Play loads the Test Range; movement, camera, F3, pause/resume, quit-to-menu and quit-to-desktop all work as in
      the source run.
- [ ] The process exits cleanly when quitting.
- [ ] Any antivirus/SmartScreen prompt is noted (the build is unsigned).

### 6.3 Legacy web build (retired, optional)

The v0.1.0 web export could be served with `node tools/serve_web.mjs` and opened in a Chromium-based browser. It is no
longer part of acceptance testing and receives no maintenance. It had one known unverified area: pointer lock / mouse
look in a normal top-level browser tab.

## 7. What was verified

### 7.1 Native checks (maintained)

| Check | How | Result |
| --- | --- | --- |
| Unit tests | `tools/run_tests.ps1` | **12 tests, 0 failed** |
| Integration smoke test | `tools/run_tests.ps1` | **48 checks, 0 failed**, exit 0 |
| Windowed visual capture | `capture_screens.tscn` run directly, then re-run via `tools/run_tests.ps1 -WithVisualCapture` after the direction change | 7 PNGs at 1280x720, all inspected (updated native-PC main menu text confirmed); perf JSON rewritten (1311 fps uncapped, 80 draw calls) |
| Windows release build — gameplay | Launched `exports/windows/ProjectOutlaw.exe`, captured main menu, sent Enter, captured gameplay | Menu and Test Range rendered with HUD + player; process closed |
| Windows release build — current | `tools/export_builds.ps1` default target after the direction change, rebuilt `exports/windows/ProjectOutlaw.exe`; relaunched | Export exit 0; executable started with window title "Project Outlaw" (~167 MB working set), then closed |
| Debug Windows export | `tools/export_builds.ps1 -Mode debug -Target windows` (before the direction change) | `ProjectOutlaw.exe` + `ProjectOutlaw.console.exe` produced (~94.1 MiB), exit 0; not launched; deleted afterwards |
| Engine exit warning | Observed in headless runs using threaded load | `WARNING: 1 ObjectDB instance was leaked at exit` (one RefCounted); reproduced with a standalone threaded-load probe; exit code stays 0 |

### 7.2 Historical browser-first checks (v0.1.0, before the 2026-12-29 direction change; retired)

| Check | How | Result |
| --- | --- | --- |
| Web release build (single-threaded) | Served `exports/browser/` with `tools/serve_web.mjs` on port 8060, opened in the OpenCode desktop browser (Chromium, WebGL 2) | Menu rendered (Quit hidden), Play -> loading -> gameplay, F3 overlay showed FPS 60 / frame 4.2-4.4 ms / draw calls 60-64 / `gl_compatibility / opengl3`, `Esc` pause/resume worked |
| Web keyboard input | Synthetic `KeyboardEvent`s dispatched on the canvas in the browser page | Player walked (4.50 m/s, z -1.8 -> -3.5, then stopped); `Esc` toggled pause/resume |
| Web rebuild reload | Reloaded the rebuilt release export in the same browser | Booted to "Project Outlaw", canvas 1296x894, zero console errors |
| Legacy debug Web export | `tools/export_builds.ps1 -Mode debug -Target web` | Produced `exports/debug/browser/` (~31.1 MB), exit 0; not launched; deleted afterwards |
| Full release export (`-Target all`) | `tools/export_builds.ps1` (old default) | Web ~30.9 MB, Windows ~99.7 MiB |

Known unverified items from that era: pointer lock and mouse-look in a real top-level browser (the embedded test browser
rejected `requestPointerLock`; native mouse-look was verified by injecting `InputEventMouseMotion` in the capture), and
first-`Esc` behavior when a browser consumes it to release the pointer. Neither is pursued now that web is retired.

### 7.3 Not yet verified on native PC

- **Real human mouse + keyboard play** in the exported build (automation drove Play via a synthetic Enter key and
  gameplay was verified via screenshots; pointer capture in the exported exe has not been exercised by a physical mouse).
- **Physical gamepad input.**
- **Opening the project interactively in the Godot editor GUI** (the project has been loaded, imported, run and
  exported through the Godot CLI).
- **Launching the debug Windows build** (it was produced successfully but not run).
- **Low-end target hardware** (Ryzen 3 1200 / GTX 1650 / 8 GB RAM / HDD) and 1080p rendering performance; see
  [PERFORMANCE.md](PERFORMANCE.md).
- **Window resizing / fullscreen / multi-monitor / DPI scaling behavior.**

## 8. Known warnings and quirks

| Observation | Status |
| --- | --- |
| `WARNING: 1 ObjectDB instance was leaked at exit` after headless runs that use the threaded loader, including the smoke test and the raw probe | Engine-level for our usage (one `RefCounted`); documented in [ARCHITECTURE.md](ARCHITECTURE.md) section 10. Exit code is 0. Re-check after engine updates |
| Headless telemetry shows `fps=1`, `draw_calls=0`, `video_mem=0.0` | Expected: headless uses a dummy display; use the windowed capture or in-game F3 overlay for rendering numbers |
| *(Legacy web)* F3 overlay showed `Static mem 0.0 MB` | `Performance.MEMORY_STATIC` was not reported in the web build; not relevant to native PC |
| `prompt is grounded before jumping` check depends on earlier landing wait | If it fails, earlier failures usually explain it; read the first FAIL line |

## 9. Adding tests

- **Unit:** add `tests/unit/test_<thing>.gd` extending `res://tests/test_suite.gd` with `test_*` methods, then append
  its path to `SUITE_PATHS` in `tests/test_runner.gd`. Keep logic in pure classes so it can be tested this way.
- **Integration:** extend `tests/integration/smoke_flow.gd` with new `_check()` steps. Use `_wait_until()` for
  simulation-dependent conditions and `_wait_until_real()` for anything involving background threads or wall-clock time.
- **Visual:** add a `_snapshot("NN_name.png")` step in `tests/visual/capture_screens.gd` if a new screen or state
  should be reviewed.
- Never claim a check passed unless it was actually run and its output observed.
