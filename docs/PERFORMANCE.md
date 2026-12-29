# Performance

How performance is measured in Project Outlaw, the numbers recorded for **v0.1.0**, and what those numbers do *not* prove.

> **Platform note (2026-12-29):** native PC (Windows x86_64) is the only supported target. The web measurements in
> section 5 are kept as historical v0.1.0 data from the retired browser-first phase and are no longer tracked.

> Short version: the test range is tiny (one light, ~80 box meshes, 80 draw calls) and runs far above 60 FPS on the
> development machine (RTX 2060 SUPER). That says the rendering path and telemetry work; it says nothing yet about the
> GDD/TDD target hardware (Ryzen 3 1200 / GTX 1650 / 8 GB RAM / HDD at 1080p) or about a populated city.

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

These are planning budgets, not guaranteed outcomes. The current build is a blockout and is far below full-game scope.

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
- A `PLAYER` block while a player exists: state, horizontal speed, position, on floor

Values a platform does not report simply read `0` (seen on the legacy web build for static memory).

### 2.2 Automated capture

`tests/visual/capture_screens.tscn` opens the real application in a window, enables the overlay, samples the same
monitors once (`_collect_perf()`), prints one `CAPTURE perf={...}` line and writes `perf_native.json` next to the
screenshots in `artifacts/screenshots/` (git-ignored). Run it with:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools/run_tests.ps1 -WithVisualCapture
# or directly:
& 'G:\Tools\Godot\4.8-stable\Godot_v4.8-stable_win64_console.exe' --path . --disable-vsync res://tests/visual/capture_screens.tscn
```

`--disable-vsync` removes the 60 Hz frame cap so frame cost is visible; windowed mode is still subject to the desktop
compositor. The JSON fields are: `engine`, `renderer`, `driver`, `adapter`, `vsync`, `window`, `viewport`, `fps`,
`process_time_ms`, `physics_time_ms`, `draw_calls`, `primitives`, `objects`, `nodes`, `static_mem_mb`, `video_mem_mb`,
`shots`.

### 2.3 Headless telemetry

The integration smoke test prints `nodes`, `static_mem`, and zeroes for rendering monitors. `--headless` uses a dummy
display, so FPS, draw calls and video memory there are meaningless; only node count and static memory are useful.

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

## 4. Native results (v0.1.0 test range, spawn area)

Three capture runs on 2026-12-29; the latest (after the native-PC direction change) is the one stored in the local
`artifacts/screenshots/perf_native.json`:

| Metric | Run-to-run range (3 runs) | Latest JSON |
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
| Renderer / driver | `gl_compatibility` / `opengl3` | same |
| Adapter | NVIDIA GeForce RTX 2060 SUPER | same |

Notes:

- `Frame` is engine process time, not GPU frame time; with vsync off and FPS above 1000 the true frame cost is about
  0.7-0.9 ms. The `TIME_PROCESS` value is a sample and is not additive with FPS.
- The uncapped 1000+ FPS figure mostly reflects how small the scene is: one directional shadowed light, 23 colliding
  blockout boxes plus 9 visual-only scenery boxes on one 110 m ground box, rendered into a 1280x720 window (the
  1920x1080 project viewport is the UI design size, scaled by `canvas_items` stretch).
- The release executable was launched and played, but performance numbers above were recorded from the editor binary CLI
  run, not from the exported release binary.

## 5. Legacy web results (v0.1.0 release web export, F3 overlay, first load; retired target, historical record)

The web export and this dataset are no longer maintained or part of acceptance testing. They are kept because they were
recorded for v0.1.0 and because the numbers are still useful if browser delivery is ever reconsidered.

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

## 6. Build sizes (v0.1.0)

| Output | Size |
| --- | --- |
| `exports/browser/` total (legacy, release, single-threaded, no GDExtension) | 30.9 MB (32,012,415-byte `index.wasm` + 80,604-byte `index.pck` + 283 KB JS + icons/worklets) |
| `exports/windows/ProjectOutlaw.exe` (release, embedded PCK) | 104,520,424 bytes (~99.7 MiB) |
| PCK contents | The export log lists 8 scenes, 10 scripts, 1 shader and 1 icon (plus Godot's remap/index entries); no tests, docs, artifacts or tools |

Legacy web context: browser download weight was dominated by the engine WASM (~30.5 MiB uncompressed); gzip/brotli on a
real host would reduce transfer size. Neither the web output nor its hosting is part of the current target.

## 7. What these numbers prove - and what they do not

**Proven for v0.1.0**

- The Compatibility renderer path works on desktop OpenGL in native Windows runs. (v0.1.0 also demonstrated it in
  browser WebGL 2; that target is now retired.)
- The F3 overlay and `perf_native.json` provide usable, repeatable telemetry for the native PC target.
- The test range scene is cheap: ~80 draw calls, ~55k primitives, < 100 MB static memory, roughly 0.2 ms physics on
  the dev machine.

**Not proven / not measured yet**

- 1080p performance (native capture used a 1280x720 window).
- Any performance on the GDD/TDD target machine (Ryzen 3 1200 / GTX 1650 / 8 GB / HDD) or on low-end integrated GPUs.
- Release-binary native performance, long-session memory growth, loading times, or asset-streaming cost (no streamed
  assets yet).
- CPU/GPU split, shader compilation stutter, thermal throttling or memory growth when the city, NPCs, traffic,
  audio and networking exist. Those systems will need their own budgets against GDD/TDD sections 13.2-13.5.
- Frame-time percentiles (1% low, 0.1% low). Only instantaneous averages are available today; adding a frame-time
  history/percentile readout to the overlay is a sensible next step before city-scale content lands.

## 8. Regression practice

1. Run `tools/run_tests.ps1 -WithVisualCapture` after any change to rendering, light count, material count, scene
   geometry, or per-frame scripts.
2. Compare `artifacts/screenshots/perf_native.json` (this file's table) with the previous run on the same machine.
3. Record notable changes in section 9 with the date, build/commit and machine.
4. Treat large jumps in draw calls, primitives, node count or static memory as review items even when FPS still looks high.

## 9. History

| Version | Date | Machine | Draw calls | Primitives | Nodes | Static mem | Video mem | FPS (uncapped) | Notes |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0.1.0 | 2026-12-29 | Ryzen 5 3600 / RTX 2060 SUPER / 15.9 GB / Win10 | 80 | 55,140 | 158 | 73.7-74.1 MB | 31.1-57.5 MB | 1101-1492 | Test range, 1280x720, editor binary CLI, vsync off (3 runs; latest after native-PC direction change) |
| 0.1.0 web (legacy) | 2026-12-29 | Same machine, OpenCode Chromium browser, WebGL 2 | 60-64 | ~37.4k | 157 | n/a (0.0 MB) | 45.1 MB | 60 (browser paced) | Release export, F3 overlay screenshot on first load; retired target, not maintained |
