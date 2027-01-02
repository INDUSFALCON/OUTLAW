# Performance

How performance is measured in Project Outlaw, the numbers recorded for **v0.5.0**, and what those numbers do *not*
prove. Earlier versions are kept as history.

> **Platform note (2026-12-29):** native PC (Windows x86_64) is the only supported target. The web measurements in
> section 5 are kept as historical v0.1.0 data from the retired browser-first phase and are no longer tracked.

> Short version: the test range is still tiny (one shadowed sun, blockout boxes, two primitive-built sedans, a
> three-guard combat yard and a primitive Quick Cash kiosk) and runs far above 60 FPS on the development machine
> (RTX 2060 SUPER). The single v0.5.0 capture sample, taken **while driving solo** (146 draw calls, 6,686 primitives,
> 371 nodes, 82.6 MB static memory, 35.3 MB video memory), reads **1154 uncapped FPS**, 1.844 ms process time and
> 0.511 ms physics time. v0.5.0 is a **single sample** (not a repeated range) and it exercises **solo play only** -
> co-op is not rendered or measured here: the automated network test runs four headless peers on loopback, and the
> Heat shot (`13_wanted_response.png`) is captured after the driving sample, so no frame rate is recorded with police
> active. That says the rendering/physics path and telemetry work; it says nothing yet about the GDD/TDD target
> hardware (Ryzen 3 1200 / GTX 1650 / 8 GB RAM / HDD at 1080p), about a populated city, or about network bandwidth,
> latency and co-op rendering cost.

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
- A `WANTED` block whenever a `WantedDirector` exists in the world, solo or co-op (v0.5.0): `Stars n / 5`, `Heat
  n / 100`, `Officers n alive / n target`, `Kiosk x, z` (on a co-op client the values come from the replica director
  and the replicated officers)
- A `NETWORK` block while a co-op session is active (v0.4.0): `Mode` (`HOST` / `CLIENT`) and local `Slot`, `Peers`
  (connected players / `3`), and the `Roster` names in slot order. In solo play the block is absent

Values a platform does not report simply read `0` (seen on the legacy web build for static memory).

### 2.2 Automated capture

`tests/visual/capture_screens.tscn` opens the real application in a window and walks through **solo** menu, loading,
on-foot movement, vehicle prompt, driving, debug overlay while driving, pause while driving, wrecked vehicle HUD, the
combat sequence (exit the wreck, aim at Guard A, fire one aimed round, staged yard clear), the Heat step (walk to the
Quick Cash kiosk, check the rob prompt, rob it, wait for `WANTED [##---] 2/5` with officers dispatched) and return to
menu (14 shots; the final menu shot is `14_main_menu_after_session.png`, new in v0.5.0 is `13_wanted_response.png`).
It samples the same monitors once (`_collect_perf()`) right after `06_vehicle_driving.png` (2.2 s of throttle in the
sedan; the sample is **still taken while driving** and before the Heat step), prints one `CAPTURE perf={...}` line and
writes `perf_native.json` next to the screenshots in `artifacts/screenshots/` (git-ignored). There is no co-op capture,
no sample with police active, and the performance sample never includes a second player, proxies or network snapshots.
Run it with:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools/run_tests.ps1 -SkipUnit -SkipIntegration -SkipNetwork -WithVisualCapture
# or directly:
& 'G:\Tools\Godot\4.8-stable\Godot_v4.8-stable_win64_console.exe' --path . --disable-vsync res://tests/visual/capture_screens.tscn
```

`--disable-vsync` removes the 60 Hz frame cap so frame cost is visible; windowed mode is still subject to the desktop
compositor. The JSON fields are: `engine`, `renderer`, `driver`, `adapter`, `vsync`, `window`, `viewport`, `fps`,
`process_time_ms`, `physics_time_ms`, `draw_calls`, `primitives`, `objects`, `nodes`, `static_mem_mb`, `video_mem_mb`,
`shots` (all 14 file names in `perf_native.json`; the printed `CAPTURE perf` line is captured at sample time and lists
only the six shots taken so far).

### 2.3 Headless telemetry

The integration smoke test prints `nodes`, `static_mem`, and zeroes for rendering monitors. `--headless` uses a dummy
display, so FPS, draw calls and video memory there are meaningless; only node count and static memory are useful. The
v0.5.0 full run reported **`nodes=371 static_mem=65.2 MB video_mem=0.0 MB fps=3364 draw_calls=0 primitives=0`**
(smoke test runs solo; v0.4.0 read 354 nodes / 63.3 MB, v0.3.0 334 nodes / 61.9 MB, v0.2.0 259 nodes / 58.5 MB). The
17 extra nodes over v0.4.0 come from the new Heat UI (wanted label, rob prompt, BUSTED banner), the Quick Cash kiosk
geometry, the `WantedDirector` node and the fourth sync child `NetworkSession/Wanted`; the Heat scripts and scene add
about 1.9 MB of static memory. The `fps=3364` value is meaningless headless telemetry, not a performance measurement.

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

## 4. Native results (solo test range, sampled while driving)

**v0.5.0 - single capture sample (2027-01-02)**, stored in the local `artifacts/screenshots/perf_native.json`. The
capture ran solo (no co-op session); it is one sample, not a run-to-run range:

| Metric | v0.5.0 (single sample) |
| --- | --- |
| FPS (vsync off, uncapped) | **1,154** |
| Process frame time | 1.844 ms |
| Physics time | 0.511 ms |
| Draw calls | 146 |
| Primitives | 6,686 |
| Objects | 451 |
| Nodes | 371 |
| Static memory | 82.6 MB |
| Video memory | 35.3 MB |
| Renderer / driver | `gl_compatibility` / `opengl3` |
| Adapter | NVIDIA GeForce RTX 2060 SUPER |
| Window / viewport | 1280x720 / 1920x1080 |

Notes:

- The sample is taken 2.2 s into driving the sedan toward the far wall, with the chase camera behind the car - the same
  capture step as v0.3.0 and v0.4.0, and **before the v0.5.0 Heat step**. The world contains the dormant combat yard
  (three guards, cover crates, `CombatEncounter`, `CombatFx`), the Quick Cash kiosk geometry and the idle
  `WantedDirector`; the sample fires no weapon, has no wanted level and no police active, and has no second player,
  proxies or network snapshots. The 14-shot capture writes the wanted-response screenshot (`13_wanted_response.png`)
  after this sample, so no FPS figure exists with police spawned.
- Compared with the v0.4.0 stored JSON (354 nodes, 81.4 MB static memory, 455 objects, 146 draw calls, 6,694
  primitives), the v0.5.0 driving view adds 17 nodes (Heat HUD widgets - wanted label, rob prompt, BUSTED banner -,
  the kiosk geometry, the `WantedDirector` node and the fourth sync child `NetworkSession/Wanted`) and about 1.2 MB of
  static memory, with 4 fewer objects, the same 146 draw calls and 8 fewer primitives (6,686, the same primitive count
  as v0.3.0). Those nodes are counted even in solo because the HUD, kiosk, director and autoload exist offline.
- Video memory reads 35.3 MB (v0.4.0 55.6 MB, v0.3.0 range 31.1-47.4 MB) and process time 1.844 ms (v0.4.0
  3.214 ms): both are noisy across runs, and one sample cannot separate drift from variance. The 1,154 fps value sits
  inside the v0.3.0 cluster's 707-1208 fps spread and near the v0.4.0 sample, so there is no sign of a rendering
  regression from the Heat addition - but this is one sample, not a benchmark, and **no co-op/networked or
  police-active frame cost has been measured**.
- `Frame` is engine process time, not GPU frame time. `TIME_PROCESS` is a sample and is not additive with FPS. Treat
  FPS, timings and memory as smoke signals, not benchmarks.

**v0.4.0 history (2027-01-01) - single capture sample**, the stored JSON at v0.4.0: FPS **1,112**, process 3.214 ms,
physics 0.678 ms, 146 draw calls, 6,694 primitives, 455 objects, 354 nodes, 81.4 MB static memory, 55.6 MB video
memory, `gl_compatibility` / `opengl3`, RTX 2060 SUPER, 1280x720 / 1920x1080. Sample taken 2.2 s into driving the
sedan (before any co-op activity), with the dormant combat yard; solo only, single sample. Compared with the v0.3.0
stored JSON (334 nodes, 80.1 MB static memory, 441 objects, 148 draw calls, 6,686 primitives), it added 20 nodes
(main-menu co-op panel, HUD `CoopLabel`, `NetworkSession` with `Players` / `Vehicles` / `Combat`) and about 1.3 MB of
static memory, with 14 more objects, 2 fewer draw calls and 8 more primitives.

**v0.3.0 history (2026-12-31).** Four capture runs on the v0.3.0 tree (three earlier runs plus the final full-test
run); Run 4 is the sample that was stored in `perf_native.json` at v0.3.0:

| Metric | Run 1 | Run 2 | Run 3 | Run 4 (v0.3.0 final JSON) |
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

- The v0.3.0 707 fps run was treated as an outlier relative to the 1067-1208 fps cluster (highest process time and
  video memory too, with nothing in the tree changed between Runs 3 and 4).
- Compared with v0.2.0 (146 draw calls, 6,686 primitives, 451 objects, 259 nodes, 77.1 MB static memory), the v0.3.0
  driving view added 75 nodes and about 3 MB of static memory (guards, combat scripts and resources, HUD crosshair)
  while draw calls, primitives and objects stayed in the same narrow band.
- v0.1.0 table (kept for comparison):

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

- The v0.5.0 release executable was only booted headlessly (`--headless --quit`, exit 0 in ~1.1 s), the v0.4.0 one
  was only booted the same way (exit 0 within 20 s) and the v0.3.0 one was only launched (window/process checked); no
  gameplay or performance numbers were recorded from any exported binary. All figures above come from the editor
  binary CLI, not from the exported release binary.

## 5. Legacy web results (v0.1.0 release web export, F3 overlay, first load; retired target, historical record)

The web export and this dataset are no longer maintained or part of acceptance testing. They are kept because they were
recorded for v0.1.0 and because the numbers are still useful if browser delivery is ever reconsidered. The v0.2.0
vehicle code, the v0.3.0 combat code, the v0.4.0 co-op networking code and the v0.5.0 Heat code have not been
measured or tested on web (the ENet co-op transport is desktop-only, and the web target is retired).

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

## 6. Build sizes (v0.5.0)

| Output | Size |
| --- | --- |
| `exports/windows/ProjectOutlaw.exe` (release, embedded PCK) | **104,727,480 bytes (~99.9 MiB)** |
| PCK contents (v0.5.0 export log) | 11 scenes, 35 scripts (29 game scripts + 6 multiplayer scripts), 1 shader, 4 data resources (`data/vehicles/sedan.tres` and `data/weapons/{pistol,shotgun,carbine}.tres`) and 1 icon (plus Godot's remap/index entries); no tests, docs, artifacts or tools |
| `exports/windows/ProjectOutlaw.exe` (v0.4.0, history) | 104,693,312 bytes (~99.8 MiB); 10 scenes, 32 scripts (27 + 5 multiplayer), 1 shader, 4 data resources, 1 icon |
| `exports/windows/ProjectOutlaw.exe` (v0.3.0, history) | 104,642,392 bytes (~99.8 MiB); 10 scenes, 27 scripts, 1 shader, 4 data resources, 1 icon |
| `exports/windows/ProjectOutlaw.exe` (v0.2.0, history) | 104,577,864 bytes (~99.7 MiB); 9 scenes, 17 scripts, 1 shader, 1 vehicle data resource, 1 icon |
| `exports/windows/ProjectOutlaw.exe` (v0.1.0, history) | 104,520,424 bytes (~99.7 MiB); 8 scenes, 10 scripts, 1 shader, 1 icon |
| Legacy `exports/browser/` (v0.1.0, retired) | 30.9 MB (32,012,415-byte `index.wasm` + 80,604-byte `index.pck` + 283 KB JS + icons/worklets) |

The v0.5.0 executable is 34,168 bytes (~33 KiB) larger than v0.4.0: the new police officer scene
(`scenes/ai/police_officer.tscn`), three new scripts (`scripts/systems/wanted_state.gd`,
`scripts/systems/wanted_director.gd`, `scripts/multiplayer/wanted_sync.gd`), the Quick Cash kiosk geometry in the test
range and the extended HUD/menu/network scripts are text/serialized resources, while the engine runtime and embedded
PCK still dominate the file size. No new assets, libraries or export templates were added.

Legacy web context: browser download weight was dominated by the engine WASM (~30.5 MiB uncompressed). Neither the web
output nor its hosting is part of the current target.

## 7. What these numbers prove - and what they do not

**Proven for v0.5.0**

- The Compatibility renderer path still works on desktop OpenGL in native Windows runs: the 14-shot capture flow
  (menu, loading, locomotion, vehicle, combat and the new wanted response with its HUD and kiosk) renders, and the
  overlay gained the `WANTED` block while the JSON sample is still taken solo while driving (unchanged capture path).
- The F3 overlay and `perf_native.json` provide usable telemetry for the native PC target: the v0.5.0 overlay shows
  the `WANTED` block in solo and co-op (the network test asserts its text on host, BRAVO and CHARLIE), and the JSON
  still records all monitor fields plus the 14-shot list.
- The solo test range with both sedans, three guards, the combat yard, the Quick Cash kiosk geometry, the idle
  `WantedDirector` and the co-op and Heat code loaded but inactive is still cheap on the development machine in the
  single v0.5.0 sample: 146 draw calls, 6,686 primitives, 371 nodes, 0.511 ms physics time, 1.844 ms process time,
  82.6 MB static memory, 35.3 MB video memory and 1,154 uncapped FPS while driving.
- Adding the Heat UI, kiosk geometry, `WantedDirector` and the `WantedSync` child therefore did not show a measurable
  rendering-cost regression in that sample (+17 nodes, +1.2 MB static memory, 4 fewer objects, draw calls unchanged at
  146, 8 fewer primitives).

**Not proven / not measured yet**

- **Police-active performance:** the capture sample is taken before the Heat step, so there is no frame-rate, draw
  call or memory figure with police officers spawned and pursuing. The four dispatched officers, their AI, damage
  routing and any shot FX are unmeasured.
- **Co-op / networked performance:** no frame rate, frame time, draw-call or memory sample has been recorded with a
  live session, second/third players, proxies, guard/police proxies, a client-driven car or replicated traffic. The
  four-peer network test is headless on loopback and measures correctness, not performance.
- **Network cost:** no bandwidth (bytes/s per peer), latency, jitter, packet-loss or snapshot-size measurements exist
  for the 20 Hz player/vehicle snapshots, 10 Hz guard snapshots, 30 Hz drive input, 0.5 s heartbeats, the 10 Hz
  police snapshot, the 0.5 s `WantedSync` state heartbeat or its heat/spawn/despawn events. A populated co-op session
  on a real LAN should be profiled before those cadences are tuned.
- On-foot/combat/Heat performance as separate samples: the automated JSON sample is taken while driving, and the
  walk through the combat and Heat sequences is only captured as screenshots. The F3 `COMBAT` and `WANTED` blocks are
  visible in the overlay, but no firefight or police-response performance figure has been recorded.
- Run-to-run stability on v0.5.0: only **one** capture sample was taken (1,154 fps / 35.3 MB video memory / 1.844 ms
  process time); the v0.3.0 four-run spread (707-1208 fps, 31.1-47.4 MB video memory) shows how noisy single samples
  are on this uncapped frame. The v0.4.0 stored sample read 1,112 fps / 55.6 MB / 3.214 ms.
- 1080p performance (native capture used a 1280x720 window).
- Any performance on the GDD/TDD target machine (Ryzen 3 1200 / GTX 1650 / 8 GB / HDD) or on low-end integrated GPUs.
- Release-binary native performance, long-session memory growth, loading times, or asset-streaming cost (no streamed
  assets yet).
- CPU/GPU split, shader compilation stutter, thermal throttling or memory growth when many vehicles, the city, NPCs,
  audio and larger networked sessions exist. Those systems will need their own budgets against GDD/TDD sections
  13.2-13.5.
- Frame-time percentiles (1% low, 0.1% low). Only instantaneous averages are available today; adding a frame-time
  history/percentile readout to the overlay is a sensible next step before city-scale content lands.

## 8. Regression practice

1. Run `tools/run_tests.ps1 -WithVisualCapture` after any change to rendering, light count, material count, scene
   geometry, vehicles, combat effects, AI per-frame work, Heat/police visuals or per-frame scripts. Run
   `tools/run_tests.ps1` (which includes the 4-peer network test) after any change to multiplayer scripts, RPCs, sync
   cadences (including `WantedSync`), physics layers or co-op UI. The 14-shot capture now includes the Heat step, so
   a capture failure can also come from the kiosk/police path ([TESTING.md](TESTING.md) section 6).
2. Compare `artifacts/screenshots/perf_native.json` (this file's table) with the previous run on the same machine.
3. Record notable changes in section 9 with the date, build/commit and machine.
4. Treat large jumps in draw calls, primitives, node count or static memory as review items even when FPS still looks
   high.
5. Treat a single FPS/timing outlier on an uncapped sub-millisecond frame as a signal to re-run before calling it a
   regression (the v0.3.0 707 fps run); keep the stored JSON and report it honestly. With one sample per milestone,
   do not compare FPS across versions as if it were a benchmark.
6. When co-op performance is finally measured, record session size, role (host/client), peer count, network condition
   and whether measurements are taken on the host or a client.

## 9. History

| Version | Date | Machine | Draw calls | Primitives | Nodes | Static mem | Video mem | FPS (uncapped) | Notes |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0.5.0 | 2027-01-02 | Ryzen 5 3600 / RTX 2060 SUPER / 15.9 GB / Win10 | 146 | 6,686 | 371 | 82.6 MB | 35.3 MB | 1154 | Test range solo with quick-cash kiosk geometry and idle `WantedDirector` (co-op and Heat code loaded but inactive), sampled while driving the sedan after 2.2 s throttle and before the Heat capture step, 1280x720, editor binary CLI, vsync off (**single sample**; process 1.844 ms, physics 0.511 ms, objects 451, 14 shots; no police-active or co-op/networked measurement) |
| 0.4.0 | 2027-01-01 | Ryzen 5 3600 / RTX 2060 SUPER / 15.9 GB / Win10 | 146 | 6,694 | 354 | 81.4 MB | 55.6 MB | 1112 | Test range solo (co-op code loaded but offline), sampled while driving the sedan after 2.2 s throttle, 1280x720, editor binary CLI, vsync off (**single sample**; process 3.214 ms, physics 0.678 ms, objects 455; no co-op/networked measurement) |
| 0.3.0 | 2026-12-31 | Ryzen 5 3600 / RTX 2060 SUPER / 15.9 GB / Win10 | 146-148 | 6,662-6,686 | 334 | 80.0-80.4 MB | 31.1-47.4 MB | 707-1208 | Test range with combat yard, sampled while driving the sedan after 2.2 s throttle, 1280x720, editor binary CLI, vsync off (4 runs; stored JSON = 707 fps outlier, process 1.278-3.239 ms, physics 0.387-0.847 ms, objects 439-441) |
| 0.2.0 | 2026-12-30 | Ryzen 5 3600 / RTX 2060 SUPER / 15.9 GB / Win10 | 146 | 6,686 | 259 | 77.1 MB | 32.1-50.4 MB | 1191-1226 | Test range, sampled while driving the sedan after 2.2 s throttle, 1280x720, editor binary CLI, vsync off (2 runs; process 1.254-1.287 ms, physics 0.259-0.367 ms) |
| 0.1.0 | 2026-12-29 | Ryzen 5 3600 / RTX 2060 SUPER / 15.9 GB / Win10 | 80 | 55,140 | 158 | 73.7-74.1 MB | 31.1-57.5 MB | 1101-1492 | Test range, 1280x720, editor binary CLI, vsync off (3 runs; latest after native-PC direction change) |
| 0.1.0 web (legacy) | 2026-12-29 | Same machine, OpenCode Chromium browser, WebGL 2 | 60-64 | ~37.4k | 157 | n/a (0.0 MB) | 45.1 MB | 60 (browser paced) | Release export, F3 overlay screenshot on first load; retired target, not maintained |
