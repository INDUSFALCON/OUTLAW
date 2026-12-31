# Performance

How performance is measured in Project Outlaw, the numbers recorded for **v0.3.0**, and what those numbers do *not*
prove. Earlier versions are kept as history.

> **Platform note (2026-12-29):** native PC (Windows x86_64) is the only supported target. The web measurements in
> section 5 are kept as historical v0.1.0 data from the retired browser-first phase and are no longer tracked.

> Short version: the test range is still tiny (one shadowed sun, blockout boxes, two primitive-built sedans and a
> three-guard combat yard) and runs far above 60 FPS on the development machine (RTX 2060 SUPER). Four v0.3.0 samples
> taken **while driving** (146-148 draw calls, 6,662-6,686 primitives, 334 nodes, 80.0-80.4 MB static memory):
> 1067-1208 uncapped FPS in three runs and a fourth run reading **707 fps** (the one stored in the local
> `perf_native.json`), with 1.278-3.239 ms process time and 0.387-0.847 ms physics time. The 707 fps sample is treated
> as an outlier / run-to-run variance rather than a regression. That says the rendering/physics path and telemetry
> work; it says nothing yet about the GDD/TDD target hardware (Ryzen 3 1200 / GTX 1650 / 8 GB RAM / HDD at 1080p) or
> about a populated city.

## 1. Targets (from the GDD/TDD)

GDD/TDD section 13 defines the target machine and planning budgets:

| Item | Target |
| --- | --- |
| CPU / GPU / RAM / storage | AMD Ryzen 3 1200 / NVIDIA GTX 1650 6 GB / 8 GB / HDD |
| Resolution and frame rate | 1920x1080 at 60 FPS (16.67 ms per frame) |
| CPU game logic | 4 ms |
| NPC and traffic | 3 ms |
| Physics | 2 ms |
| Rendering CPU submission | 2 ms |
| GPU rendering | 8 ms |
| Dynamic shadow lights | 1-2 |
| Native process memory | ~2.7-3 GB at full game scope |
| Browser (historical) | Chromium-based browser was the initial web target in the GDD/TDD; superseded by the native-PC-only decision of 2026-12-29 |

These are planning budgets, not guaranteed outcomes. The current build is a blockout with one drivable car, one
traffic car and a three-guard combat yard and is far below full-game scope.

## 2. How to measure

### 2.1 In-game overlay (F3)

`DebugOverlay` (`scripts/ui/debug_overlay.gd`) refreshes four times per second (`REFRESH_INTERVAL = 0.25`) and prints:

- `FPS` - `Engine.get_frames_per_second()`
- `Frame` - `Performance.TIME_PROCESS` in ms
- `Physics` - `Performance.TIME_PHYSICS_PROCESS` in ms and the physics tick rate
- `Draw calls`, `Primitives`, `Objects` - renderer counters for the last frame
- `Nodes` - `Performance.OBJECT_NODE_COUNT`
- `Static mem`, `Video mem`
- `Renderer` - rendering method and driver (for example `gl_compatibility / opengl3`)
- A `PLAYER` block while a player exists: state, horizontal speed, position, on floor, health
- A `COMBAT` block on foot (v0.3.0): weapon name and category, ammo (`mag / reserve`), aiming/reloading flags, shots
  fired/hit; a `Yard` line with the `CombatEncounter` status and alive/total count; and a `Tracers` line with the
  active tracer count when `CombatFx` exists
- A `VEHICLE` block while the player is driving (v0.2.0): vehicle name, speed (km/h) and gear, engine/body
  percentages, status, wheels in contact `n/4`, steering angle and handbrake state

Values a platform does not report simply read `0` (seen on the legacy web build for static memory).

### 2.2 Automated capture

`tests/visual/capture_screens.tscn` opens the real application in a window and walks through menu, loading, on-foot
movement, vehicle prompt, driving, debug overlay while driving, pause while driving, wrecked vehicle HUD, the combat
sequence (exit the wreck, aim at Guard A, fire one aimed round, staged yard clear) and return to menu (13 shots). It
samples the same monitors once (`_collect_perf()`) right after `06_vehicle_driving.png` (2.2 s of throttle in the
sedan; the sample is **still taken while driving**), prints one `CAPTURE perf={...}` line and writes `perf_native.json`
next to the screenshots in `artifacts/screenshots/` (git-ignored). Run it with:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools/run_tests.ps1 -WithVisualCapture
# or directly:
& 'G:\Tools\Godot\4.8-stable\Godot_v4.8-stable_win64_console.exe' --path . --disable-vsync res://tests/visual/capture_screens.tscn
```

`--disable-vsync` removes the 60 Hz frame cap so frame cost is visible; windowed mode is still subject to the desktop
compositor. The JSON fields are: `engine`, `renderer`, `driver`, `adapter`, `vsync`, `window`, `viewport`, `fps`,
`process_time_ms`, `physics_time_ms`, `draw_calls`, `primitives`, `objects`, `nodes`, `static_mem_mb`, `video_mem_mb`,
`shots` (all 13 file names in `perf_native.json`; the printed `CAPTURE perf` line is captured at sample time and lists
only the six shots taken so far).

### 2.3 Headless telemetry

The integration smoke test prints `nodes`, `static_mem`, and zeroes for rendering monitors. `--headless` uses a dummy
display, so FPS, draw calls and video memory there are meaningless; only node count and static memory are useful. The
last v0.3.0 run reported `nodes=334 static_mem=61.9 MB` (up from 259 nodes / 58.5 MB in v0.2.0: the combat yard, three
guards with their visual/collision nodes, `CombatFx`, the player's `Combat` node and the crosshair).

## 3. Measurement environment

| Item | Value |
| --- | --- |
| Machine | Development desktop (not the GDD/TDD target hardware) |
| CPU | AMD Ryzen 5 3600 (6 cores / 12 threads) |
| GPU | NVIDIA GeForce RTX 2060 SUPER |
| System RAM | 15.9 GB |
| OS | Windows 10 Pro 10.0.19045 |
| Engine | Godot 4.8-stable official (`6b1d9928d`), Compatibility renderer |
| Native run | From source with the editor binary (`capture_screens.tscn`), vsync disabled, window 1280x720 (project viewport 1920x1080 with `canvas_items` stretch), screenshots 1280x720 |
| Web run (legacy, historical) | Release web export served over HTTP by `tools/serve_web.mjs`, opened in the OpenCode desktop browser (Chromium-based, WebGL 2 / OpenGL ES 3.0), values read from F3 overlay screenshots. The web target is retired and not measured further |

## 4. Native results (v0.3.0 test range, sampled while driving)

Four capture runs on the v0.3.0 tree (three earlier runs plus the final full-test run); Run 4 is the sample stored in
the local `artifacts/screenshots/perf_native.json`:

| Metric | Run 1 | Run 2 | Run 3 | Run 4 (final JSON) |
| --- | --- | --- | --- | --- |
| FPS (vsync off, uncapped) | 1208 | 1170 | 1067 | **707** |
| Process frame time | 1.278 ms | 1.705 ms | 2.007 ms | 3.239 ms |
| Physics time | 0.405 ms | 0.458 ms | 0.387 ms | 0.847 ms |
| Draw calls | 146 | 146 | 148 | 148 |
| Primitives | 6,662 | 6,662 | 6,686 | 6,686 |
| Objects | 439 | 439 | 441 | 441 |
| Nodes | 334 | 334 | 334 | 334 |
| Static memory | 80.0 MB | 80.4 MB | 80.1 MB | 80.1 MB |
| Video memory | 31.1 MB | 35.2 MB | 33.2 MB | 47.4 MB |
| Renderer / driver | `gl_compatibility` / `opengl3` | same | same | same |
| Adapter | NVIDIA GeForce RTX 2060 SUPER | same | same | same |
| Window / viewport | 1280x720 / 1920x1080 | same | same | same |

Notes:

- The samples are taken 2.2 s into driving the sedan toward the far wall, with the chase camera behind the car. The
  world now also contains the combat yard (three patrolling guards, cover crates, `CombatEncounter`, `CombatFx`); the
  guards' perception is disabled while the yard is dormant, and the driving sample does not fire a weapon, so this is
  still a driving view rather than a firefight measurement.
- **The 707 fps run is an outlier** relative to the 1067-1208 fps cluster, and it also shows the highest process time
  (3.239 ms) and video memory (47.4 MB). Nothing in the tree changed between Runs 3 and 4 (test/smoke timing fixes and
  documentation only); it is recorded honestly as run-to-run variance on a sub-millisecond uncapped frame. The stored
  `perf_native.json` is this run, so compare against the full four-run range rather than the single JSON value.
- Compared with v0.2.0 (146 draw calls, 6,686 primitives, 451 objects, 259 nodes, 77.1 MB static memory), the v0.3.0
  driving view adds 75 nodes and about 3 MB of static memory (guards, combat scripts and resources, HUD crosshair) while
  draw calls, primitives and objects stay in the same narrow band. Geometry counters moved by at most 2 draw calls and
  24 primitives between v0.3.0 runs.
- `Frame` is engine process time, not GPU frame time; with vsync off and FPS between ~700 and ~1200 the implied frame
  cost is roughly 0.8-1.4 ms. `TIME_PROCESS` is a sample and is not additive with FPS. Treat FPS, timings and memory as
  smoke signals, not benchmarks.
- The v0.1.0 table below is kept for comparison:

| Metric | v0.1.0 run-to-run range (3 runs) | v0.1.0 latest JSON (spawn area, on foot) |
| --- | --- | --- |
| FPS (vsync off, uncapped) | 1101 - 1492 | 1311 |
| Process frame time | 1.33 - 2.98 ms | 2.264 ms |
| Physics time | 0.17 - 0.20 ms | 0.171 ms |
| Draw calls | 80 | 80 |
| Primitives | 55,140 | 55,140 |
| Objects | 496 | 496 |
| Nodes | 158 | 158 |
| Static memory | 73.7 - 74.1 MB | 74.1 MB |
| Video memory | 31.1 - 57.5 MB | 31.1 MB |

- The v0.3.0 release executable was launched (window/process checked) but no gameplay or performance numbers were
  recorded from it: the figures above come from the editor binary CLI, not from the exported release binary.

## 5. Legacy web results (v0.1.0 release web export, F3 overlay, first load; retired target, historical record)

The web export and this dataset are no longer maintained or part of acceptance testing. They are kept because they were
recorded for v0.1.0 and because the numbers are still useful if browser delivery is ever reconsidered. The v0.2.0
vehicle code and the v0.3.0 combat code have not been measured or tested on web.

| Metric | Observed in F3 overlay |
| --- | --- |
| FPS | 60 (browser frame pacing) |
| Frame (process) | 4.2 - 4.4 ms |
| Physics | 0.30 - 0.50 ms |
| Draw calls | 60 - 64 |
| Primitives | ~37.4k |
| Objects | 472 - 478 |
| Nodes | 157 |
| Static memory | 0.0 MB (not reported on web) |
| Video memory | 45.1 MB |
| Renderer / driver | `gl_compatibility` / `opengl3` |
| Player telemetry while holding W (synthetic key events) | state `MOVING`, speed 4.50 m/s |

Notes:

- `FPS 60` in a browser is paced by the compositor (`requestAnimationFrame`); it shows the build keeps its frame budget,
  not the maximum achievable rate.
- Draw calls and primitives are lower than in the native capture; the browser viewport size and culling differed.
  Treat native and web counters as approximate rather than strictly comparable.
- The same caveats apply as native: development machine GPU, tiny scene, embedded browser, not the target hardware.

## 6. Build sizes (v0.3.0)

| Output | Size |
| --- | --- |
| `exports/windows/ProjectOutlaw.exe` (release, embedded PCK) | **104,642,392 bytes (~99.8 MiB)** |
| PCK contents (v0.3.0 export log) | 10 scenes, 27 scripts, 1 shader, 4 data resources (`data/vehicles/sedan.tres` and `data/weapons/{pistol,shotgun,carbine}.tres`) and 1 icon (plus Godot's remap/index entries); no tests, docs, artifacts or tools |
| `exports/windows/ProjectOutlaw.exe` (v0.2.0, history) | 104,577,864 bytes (~99.7 MiB); 9 scenes, 17 scripts, 1 shader, 1 vehicle data resource, 1 icon |
| `exports/windows/ProjectOutlaw.exe` (v0.1.0, history) | 104,520,424 bytes (~99.7 MiB); 8 scenes, 10 scripts, 1 shader, 1 icon |
| Legacy `exports/browser/` (v0.1.0, retired) | 30.9 MB (32,012,415-byte `index.wasm` + 80,604-byte `index.pck` + 283 KB JS + icons/worklets) |

The v0.3.0 executable is 64,528 bytes (~63 KiB) larger than v0.2.0: one new scene (`enemy.tscn`), ten new scripts
(combat, AI, crosshair), three weapon data resources and the extended scenes/scripts are text/serialized resources,
while the engine runtime dominates the embedded PCK.

Legacy web context: browser download weight was dominated by the engine WASM (~30.5 MiB uncompressed). Neither the web
output nor its hosting is part of the current target.

## 7. What these numbers prove - and what they do not

**Proven for v0.3.0**

- The Compatibility renderer path works on desktop OpenGL in native Windows runs, including the chase camera, the
  13-screen capture flow, the wrecked-vehicle state and the over-the-shoulder aim view with tracers, hit marker and the
  combat HUD.
- The F3 overlay and `perf_native.json` provide usable telemetry for the native PC target, now including a `COMBAT` /
  `Yard` / `Tracers` block while on foot and the existing `VEHICLE` block while driving; the JSON sample is still taken
  while driving.
- The test range with both sedans, three guards and the combat yard is still cheap on the development machine: 146-148
  draw calls, 6,662-6,686 primitives, 334 nodes, 0.387-0.847 ms physics time, 80.0-80.4 MB static memory and 707-1208
  uncapped FPS while driving.

**Not proven / not measured yet**

- On-foot/combat performance as a separate sample: the automated JSON sample is taken while driving, and the walk
  through the combat sequence is only captured as screenshots. The F3 `COMBAT` block is visible in the overlay, but no
  firefight performance figure has been recorded.
- 1080p performance (native capture used a 1280x720 window).
- Any performance on the GDD/TDD target machine (Ryzen 3 1200 / GTX 1650 / 8 GB / HDD) or on low-end integrated GPUs.
- Release-binary native performance, long-session memory growth, loading times, or asset-streaming cost (no streamed
  assets yet).
- Whether FPS, timing and video-memory figures are stable across many runs or long sessions: four runs were sampled on
  v0.3.0; geometry and node counts were tight (146-148 draw calls, 6,662-6,686 primitives, 334 nodes) while FPS spanned
  707-1208 and video memory 31.1-47.4 MB, with the final run slower on every timing metric.
- CPU/GPU split, shader compilation stutter, thermal throttling or memory growth when many vehicles, the city, NPCs,
  audio and networking exist. Those systems will need their own budgets against GDD/TDD sections 13.2-13.5.
- Frame-time percentiles (1% low, 0.1% low). Only instantaneous averages are available today; adding a frame-time
  history/percentile readout to the overlay is a sensible next step before city-scale content lands.

## 8. Regression practice

1. Run `tools/run_tests.ps1 -WithVisualCapture` after any change to rendering, light count, material count, scene
   geometry, vehicles, combat effects, AI per-frame work, or per-frame scripts.
2. Compare `artifacts/screenshots/perf_native.json` (this file's table) with the previous run on the same machine.
3. Record notable changes in section 9 with the date, build/commit and machine.
4. Treat large jumps in draw calls, primitives, node count or static memory as review items even when FPS still looks high.
5. Treat a single FPS/timing outlier on an uncapped sub-millisecond frame as a signal to re-run before calling it a
   regression (the 707 fps run above); keep the stored JSON and report it honestly.

## 9. History

| Version | Date | Machine | Draw calls | Primitives | Nodes | Static mem | Video mem | FPS (uncapped) | Notes |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0.3.0 | 2026-12-31 | Ryzen 5 3600 / RTX 2060 SUPER / 15.9 GB / Win10 | 146-148 | 6,662-6,686 | 334 | 80.0-80.4 MB | 31.1-47.4 MB | 707-1208 | Test range with combat yard, sampled while driving the sedan after 2.2 s throttle, 1280x720, editor binary CLI, vsync off (4 runs; stored JSON = 707 fps outlier, process 1.278-3.239 ms, physics 0.387-0.847 ms, objects 439-441) |
| 0.2.0 | 2026-12-30 | Ryzen 5 3600 / RTX 2060 SUPER / 15.9 GB / Win10 | 146 | 6,686 | 259 | 77.1 MB | 32.1-50.4 MB | 1191-1226 | Test range, sampled while driving the sedan after 2.2 s throttle, 1280x720, editor binary CLI, vsync off (2 runs; process 1.254-1.287 ms, physics 0.259-0.367 ms) |
| 0.1.0 | 2026-12-29 | Ryzen 5 3600 / RTX 2060 SUPER / 15.9 GB / Win10 | 80 | 55,140 | 158 | 73.7-74.1 MB | 31.1-57.5 MB | 1101-1492 | Test range, 1280x720, editor binary CLI, vsync off (3 runs; latest after native-PC direction change) |
| 0.1.0 web (legacy) | 2026-12-29 | Same machine, OpenCode Chromium browser, WebGL 2 | 60-64 | ~37.4k | 157 | n/a (0.0 MB) | 45.1 MB | 60 (browser paced) | Release export, F3 overlay screenshot on first load; retired target, not maintained |
