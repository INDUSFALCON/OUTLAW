# Build and Export

How to run Project Outlaw from source and produce the supported **Windows x86_64** build.

> **Platform direction (2026-12-29): native PC only.** Windows Desktop is the only supported export target. The Web
> export from v0.1.0 is **legacy and unmaintained**; its preset and helper script options still exist in the repository
> (sections 3.2 and 6.2) but it is not part of current acceptance criteria or testing.

## 1. Toolchain

| Item | Version / location used | Notes |
| --- | --- | --- |
| Godot engine | **4.8-stable** (`6b1d9928d`, official) | Standard build (not .NET). CLI examples use the console executable so stdout and exit codes are available: `G:\Tools\Godot\4.8-stable\Godot_v4.8-stable_win64_console.exe` |
| Export templates | **4.8.stable** (`%APPDATA%\Godot\export_templates\4.8.stable\`) | Installed through the editor's *Manage Export Templates* dialog. Windows export needs `windows_release_x86_64.exe` and `windows_debug_x86_64.exe` (plus their console wrappers). The `web_nothreads_*` templates are only needed for the legacy Web preset |
| PowerShell | Windows PowerShell 5.1+ | Runs `tools/run_tests.ps1` and `tools/export_builds.ps1` |
| Node.js | v26.13.0 on this machine (any 18+ works) | **Legacy only:** needed solely for `tools/serve_web.mjs`, the static server for the retired web export |
| Git | any recent version | Version control |

Pinning rules (GDD/TDD section 12.1): the engine version is fixed at 4.8-stable for this milestone; do not upgrade it
casually. Export templates must match the engine version exactly.

The project is GDScript only, uses no GDExtensions, no C# and no editor plugins.

## 2. Running from source

```powershell
# Editor: import project.godot, then press F5.
# CLI (windowed):
& 'G:\Tools\Godot\4.8-stable\Godot_v4.8-stable_win64.exe' --path .

# CLI (headless, for tests):
& 'G:\Tools\Godot\4.8-stable\Godot_v4.8-stable_win64_console.exe' --headless --path . --script res://tests/test_runner.gd
```

Main scene: `res://scenes/application/main.tscn`.

## 3. Export presets

`export_presets.cfg` is tracked. Both presets use `export_filter="all_resources"` and
`exclude_filter="tests/*, docs/*, artifacts/*, exports/*, tools/*"`, so tests, docs and tooling never ship in a build.

### 3.1 Windows Desktop (supported)

| Setting | Value | Reason |
| --- | --- | --- |
| Preset name | `Windows Desktop` | Used by the CLI: `--export-release "Windows Desktop" <output>` |
| Export path (in editor) | `exports/windows/ProjectOutlaw.exe` | Single-file build |
| Architecture | `x86_64` | Standard 64-bit Windows desktop target |
| `binary_format/embed_pck` | `true` | PCK is embedded in the executable (one ~100 MB file) |
| `texture_format/s3tc_bptc` | `true` | Matches project import settings |
| `application/*` | Product name, version `0.5.0` (FileVersion `0.5.0.0`), description `Project Outlaw - native PC co-op open-world prototype` | Shown in file properties / Windows |
| `debug/export_console_wrapper` | `1` | Console wrapper allowed for debugging output |
| Code signing | disabled | Not configured; local prototype builds only |

The Windows preset uses the Compatibility renderer because the project setting `rendering/renderer/rendering_method`
is `gl_compatibility`. Staying on Compatibility is deliberate: it matches the GDD/TDD target low-end hardware
(GTX 1650 class) and keeps the rendering path unchanged after the platform decision. Moving to another renderer, if ever
wanted, is a separate project-wide decision with its own measurements.

### 3.2 Web (legacy, unmaintained)

Kept from the browser-first v0.1.0 milestone. It still exports, but it is no longer a supported target, is not covered
by ongoing QA, and should not receive new features. Remove the preset or the web code paths in a dedicated cleanup if
the legacy scaffolding is no longer wanted.

| Setting | Value | Reason (historical) |
| --- | --- | --- |
| Preset name | `Web` | `--export-release "Web" <output>` |
| Export path (in editor) | `exports/browser/index.html` | Static folder ready to serve |
| `variant/thread_support` | `false` | Single-threaded build: no `SharedArrayBuffer` and no COOP/COEP headers needed |
| `variant/extensions_support` | `false` | No GDExtensions |
| `vram_texture_compression/for_desktop` | `true` | Desktop-oriented web target (S3TC/BPTC) |
| `html/canvas_resize_policy` | `2` (adaptive) | Canvas fills the page and follows window size |
| `html/focus_canvas_on_start` | `true` | Keyboard input reaches the game without an extra click |
| PWA | disabled | Not needed for the prototype |

Legacy code that exists only for this preset: `GameManager.is_web`, the inline loading branch in
`Main._begin_loading()` (selected when `GameManager.is_web and not OS.has_feature("threads")`), the hidden Quit button on
web, the click-to-recapture pointer-lock path, the `Web` preset, the web branch of `tools/export_builds.ps1`, and
`tools/serve_web.mjs`. Native desktop builds always use the threaded loader and never enter the web branches.

## 4. Building with the helper script

```powershell
# Release export for the supported target (Windows Desktop)
powershell -NoProfile -ExecutionPolicy Bypass -File tools/export_builds.ps1

# Other options
powershell -NoProfile -ExecutionPolicy Bypass -File tools/export_builds.ps1 -Clean
powershell -NoProfile -ExecutionPolicy Bypass -File tools/export_builds.ps1 -Mode debug
powershell -NoProfile -ExecutionPolicy Bypass -File tools/export_builds.ps1 -Godot 'C:\path\to\Godot_v4.8-stable_win64_console.exe'

# Legacy web target (unmaintained, still functional)
powershell -NoProfile -ExecutionPolicy Bypass -File tools/export_builds.ps1 -Target web
powershell -NoProfile -ExecutionPolicy Bypass -File tools/export_builds.ps1 -Target all
```

| Parameter | Values | Default | Meaning |
| --- | --- | --- | --- |
| `-Godot` | path or command | `$env:GODOT_BIN`, pinned local install, then `godot` on `PATH` | Godot executable (console build recommended) |
| `-Mode` | `release`, `debug` | `release` | Debug exports keep readable script stack traces |
| `-Target` | `windows`, `web`, `all` | `windows` | `windows` = supported target; `web` and `all` are legacy combinations kept for compatibility |
| `-Clean` | switch | off | Delete existing files (except `.gitkeep`) in each target folder before exporting |

Output locations:

| Mode | Preset | Directory | Main file | Status |
| --- | --- | --- | --- | --- |
| release | Windows Desktop | `exports/windows/` | `ProjectOutlaw.exe` (PCK embedded) | **Supported** |
| debug | Windows Desktop | `exports/debug/windows/` | `ProjectOutlaw.exe` + `ProjectOutlaw.console.exe` | Supported for debugging |
| release | Web | `exports/browser/` | `index.html` (+ `.js`, `.wasm`, `.pck`, icons, worklets) | Legacy |
| debug | Web | `exports/debug/browser/` | `index.html` | Legacy |

The script creates output folders first (Godot does not create missing export directories), runs each export headless,
checks Godot's exit code, verifies the required output files exist and are non-empty, prints file sizes, and exits
non-zero on any failure. Everything under `exports/` is ignored by Git except the `.gitkeep` files.

## 5. Manual export commands

### 5.1 Windows Desktop (supported)

```powershell
$godot = 'G:\Tools\Godot\4.8-stable\Godot_v4.8-stable_win64_console.exe'
New-Item -ItemType Directory -Force exports\windows | Out-Null

& $godot --headless --path . --export-release "Windows Desktop" "exports/windows/ProjectOutlaw.exe"

# Debug variant
New-Item -ItemType Directory -Force exports\debug\windows | Out-Null
& $godot --headless --path . --export-debug "Windows Desktop" "exports/debug/windows/ProjectOutlaw.exe"
```

In the editor, use **Project > Export...**, choose **Windows Desktop** and **Export Project**. On the first run Godot
may import resources (creating `.godot/`), which takes a few seconds.

### 5.2 Legacy web export (optional)

```powershell
New-Item -ItemType Directory -Force exports\browser | Out-Null
& $godot --headless --path . --export-release "Web" "exports/browser/index.html"
```

## 6. Running the builds

### 6.1 Windows (supported)

Run `exports\windows\ProjectOutlaw.exe` directly (double-click or from a shell). The release build needs no console
window and has the PCK embedded. It is built with code signing disabled, so Windows SmartScreen may warn about an
unknown publisher on other machines. The build targets 64-bit Windows and the Compatibility (OpenGL 3.3 class) renderer.

Build size (release, v0.5.0): `ProjectOutlaw.exe` is **104,727,480 bytes (~99.9 MiB)**, PCK embedded, with Windows file
properties FileVersion 0.5.0.0 / ProductVersion 0.5.0 and description
`Project Outlaw - native PC co-op open-world prototype`. The export log lists 11 scenes (the new
`scenes/ai/police_officer.tscn`), 35 scripts (29 game scripts plus 6 multiplayer scripts in `scripts/multiplayer/`,
including the new `wanted_sync.gd`), 1 shader, 4 data resources (`data/vehicles/sedan.tres` plus
`data/weapons/pistol.tres`, `shotgun.tres` and `carbine.tres`) and 1 icon (plus Godot's remap/index entries); tests,
docs, artifacts and tools are excluded. That is 34,168 bytes (~33 KiB) larger than v0.4.0 (104,693,312 bytes, 10
scenes, 32 scripts = 27 + 5 multiplayer, 1 shader, 4 data resources, 1 icon); the increase is the new police scene,
the three new Heat scripts (`wanted_state.gd`, `wanted_director.gd`, `wanted_sync.gd`) and the extended scripts,
while the engine runtime still dominates the embedded PCK. For comparison, v0.3.0 was 104,642,392 bytes (10 scenes,
27 scripts, 1 shader, 4 data resources, 1 icon), v0.2.0 was 104,577,864 bytes (9 scenes, 17 scripts, 1 shader, 1
vehicle data resource, 1 icon) and v0.1.0 was 104,520,424 bytes (8 scenes, 10 scripts, 1 shader, 1 icon).

The build is unsigned. Co-op networking uses Godot's built-in ENet transport (UDP, default port `27015`) inside the same
executable - there is no separate server binary, installer or runtime dependency. On Windows, allow the exe (or UDP
27015) through Windows Firewall on private networks when hosting for other PCs.

### 6.2 Web (legacy, unmaintained)

The v0.1.0 web build could be served locally with `node tools/serve_web.mjs` (default `http://localhost:8060/`, serving
`exports/browser`) and hosted as a static site with `application/wasm` for `.wasm` and HTTPS. That output is no longer
part of acceptance testing; see the v0.1.0 entry in [CHANGELOG.md](CHANGELOG.md) and [TESTING.md](TESTING.md) for the
historical record.

## 7. Verification status

History: v0.1.0 was built and verified while the project was still browser-first; the platform direction changed to
native PC only on 2026-12-29. v0.2.0 (2026-12-30) added the vehicle prototype, v0.3.0 (2026-12-31) added the combat
prototype, v0.4.0 (2027-01-01) added the three-player LAN co-op networking prototype and v0.5.0 (2027-01-02) adds the
wanted level / police response prototype ("Heat") and its co-op replication on the same native-only Windows build.
The table separates what was verified for v0.5.0, what was verified for earlier versions (historical), and what has
not been run. Milestone 05/06 scope note: the referenced `PROJECT_OUTLAW_GDD_TDD_v1.md` and
`PROJECT_OUTLAW_MASTER_PROMPT_v1.md` are not in the repository and no M05/M06 direction answer was received, so
v0.5.0 verifies a designed **wanted-level / police-response prototype** whose limits are listed in
[ARCHITECTURE.md](ARCHITECTURE.md) sections 6.8, 7.7 and 7.8.

| Check | When | Result |
| --- | --- | --- |
| `tools/run_tests.ps1 -WithVisualCapture` (unit + integration smoke + 4-peer network test + capture) | v0.5.0, 2027-01-02 | Pass for all four layers (`artifacts/full_test_run.log`): **134** unit tests (0 failed, 11 suites), **357** integration checks (0 failed), **4-peer network test 403 checks (0 failures)** (host 130, reject 31, bravo 150, charlie 92), all four peers exit 0, no timeouts; capture wrote 14 PNGs + `perf_native.json`. BRAVO's menu status after the host quit was `Host ended the session.` |
| `tools/run_network_test.ps1` alone (three consecutive runs on the final code, before the full run above) | v0.5.0, 2027-01-02 | Each run: **403 checks, 0 failures**, all four peers exit 0, no timeouts; BRAVO's log read `Host ended the session.` after the 0.25 s close flush (`CLOSE_FLUSH_SECONDS`) |
| `tools/run_tests.ps1` (unit + integration smoke + 4-peer network test, no capture, run directly without a logging pipeline) | v0.5.0, 2027-01-02 (final exit-code check) | Pass, **exit code 0** (`artifacts/exit_code_check.log`): **134** unit tests / 0 failed, **357** integration checks / 0 failed, **403** network checks / 0 failures (host 130, reject 31, bravo 150, charlie 92), all peers exit 0; BRAVO's menu status `Host ended the session.` |
| `tools/export_builds.ps1 -Clean` default target (`windows`, release) | v0.5.0, 2027-01-02 | Pass, exit 0 (`artifacts/export_v050.log`): `exports/windows/ProjectOutlaw.exe` rebuilt, **104,727,480 bytes** (~99.9 MiB), FileVersion 0.5.0.0 / ProductVersion 0.5.0; PCK lists 11 scenes, 35 scripts (29 game + 6 multiplayer), 1 shader, 4 data resources, 1 icon |
| Windows release executable — headless boot | v0.5.0, 2027-01-02 | `exports/windows/ProjectOutlaw.exe --headless --quit` exited 0 (~1.1 s wall clock, stdout engine banner, empty stderr). **Only the headless boot was checked**: windowed launch, menu, gameplay, Heat and co-op inside the exported exe were not exercised (the tests run the source project). No performance numbers were recorded from the exe |
| Engine exit warning | v0.5.0, 2027-01-02 (observed in test logs) | `WARNING: 1 ObjectDB instance was leaked at exit` appears in the headless smoke, windowed capture and the host/bravo/charlie network peer logs (the reject peer that never loads a world has none); documented in [ARCHITECTURE.md](ARCHITECTURE.md) section 13, exit codes stay 0 |
| `tools/run_tests.ps1` (headless: unit + integration smoke + 4-peer network test) | v0.4.0, 2027-01-01 (historical) | Pass, exit 0: 123 unit tests (0 failed, 10 suites), 311 integration checks (0 failed), 4-peer network test 339 checks (0 failures) (host 104, reject 31, bravo 126, charlie 78), all four peers exit 0, no timeouts |
| Capture only (`-WithVisualCapture` capture group) | v0.4.0, 2027-01-01 (historical) | Pass, exit 0: 13 capture PNGs + `perf_native.json` (1112 fps, 146 draw calls, 6,694 primitives, 354 nodes, 81.4 MB static / 55.6 MB video memory, 3.214 ms process, 0.678 ms physics; solo sample taken while driving). Only `01_main_menu.png` and `03_gameplay_spawn.png` were visually inspected; the other 11 images were regenerated but not individually reviewed |
| `tools/export_builds.ps1 -Clean` default target (`windows`, release) | v0.4.0, 2027-01-01 (historical) | Pass, exit 0: `exports/windows/ProjectOutlaw.exe` rebuilt, 104,693,312 bytes (~99.8 MiB), FileVersion 0.4.0.0 / ProductVersion 0.4.0; PCK lists 10 scenes, 32 scripts (27 + 5 multiplayer), 1 shader, 4 data resources, 1 icon |
| Windows release executable — headless boot | v0.4.0, 2027-01-01 (historical) | `exports/windows/ProjectOutlaw.exe --headless --quit` exited 0 within 20 s. Only the headless boot was checked |
| `tools/run_tests.ps1 -WithVisualCapture` | v0.3.0, 2026-12-31 (historical) | Pass, exit 0: 114 unit tests (0 failed, 9 suites), 311 integration checks (0 failed), 13 capture PNGs + `perf_native.json` (707-1208 fps across four runs while driving) |
| `tools/export_builds.ps1` default target (`windows`, release) | v0.3.0, 2026-12-31 (historical) | Pass, exit 0: `exports/windows/ProjectOutlaw.exe` rebuilt, 104,642,392 bytes (~99.8 MiB), FileVersion 0.3.0.0 / ProductVersion 0.3.0; PCK lists 10 scenes, 27 scripts, 1 shader, 4 data resources, 1 icon |
| Windows release executable — launch | v0.3.0, 2026-12-31 (historical) | Launched `exports/windows/ProjectOutlaw.exe`; window title "Project Outlaw", responding; process closed. Only the launch was checked; gameplay inside the exported exe was not exercised |
| `tools/run_tests.ps1 -WithVisualCapture` | v0.2.0, 2026-12-30 (historical) | Pass, exit 0: 57 unit tests (0 failed, 5 suites), 176 integration checks (0 failed), 10 capture PNGs + `perf_native.json` |
| `tools/export_builds.ps1` default target (`windows`, release) | v0.2.0, 2026-12-30 (historical) | Pass, exit 0: `exports/windows/ProjectOutlaw.exe` rebuilt, 104,577,864 bytes (~99.7 MiB), FileVersion 0.2.0.0 / ProductVersion 0.2.0 |
| Windows release executable — launch and gameplay load | v0.2.0, 2026-12-30 (historical) | Launched `exports/windows/ProjectOutlaw.exe`; window title "Project Outlaw", responding; main menu rendered with `BUILD 0.2.0 ... PLAYER + VEHICLE PROTOTYPE`; **PLAY — TEST RANGE** clicked with the mouse; the Test Range loaded with the HUD (`TEST RANGE`, Milestone 03 subtitle), on-foot controls, parked Vantage S4 beside the player and the `v0.2.0` footer; process closed. Driving inside the exported exe was not exercised by a human |
| `tools/run_tests.ps1` (unit + integration) | v0.1.0, re-run 2026-12-29 (historical) | Pass: 12 unit tests, 48 integration checks |
| `tools/export_builds.ps1` default target (`windows`, release) | v0.1.0, after the direction change 2026-12-29 (historical) | Pass: `exports/windows/ProjectOutlaw.exe` rebuilt, 104,520,424 bytes (~99.7 MiB), exit 0 |
| Windows release executable launched and played | v0.1.0, relaunched after rebuild 2026-12-29 (historical) | Menu rendered; Enter loaded the Test Range with HUD and player; rebuilt exe launched with window title "Project Outlaw"; process closed |
| `tools/export_builds.ps1 -Mode debug -Target windows` | v0.1.0 (historical) | Pass: `exports/debug/windows/ProjectOutlaw.exe` + console wrapper (~94.1 MiB); not launched; deleted afterwards (not rebuilt for v0.2.0, v0.3.0, v0.4.0 or v0.5.0) |
| Release exports for both presets (`-Target all`) and debug Web export | v0.1.0, before the direction change (historical) | Pass: Web ~30.9 MB (release) / ~31.1 MB (debug, deleted), Windows ~99.7 MiB. The v0.2.0 vehicle code, v0.3.0 combat code and v0.4.0 co-op code have not been exported or tested for web |
| Web build played in a Chromium-based browser | v0.1.0, before the direction change (historical) | Worked for menu, loading, gameplay, keyboard movement, overlay, pause/resume; pointer lock and mouse-look were never verified in a top-level browser and are no longer pursued |

## 8. Troubleshooting

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| Export stops with "No export template found" | Templates missing or version mismatch | Install 4.8.stable templates via the editor |
| Export writes nothing and returns non-zero | Output directory does not exist | Use `tools/export_builds.ps1` or create the folder first |
| Windows build shows an OpenGL / driver warning on launch | Old GPU driver or a machine without OpenGL 3.3 support | Update the graphics driver; the Compatibility renderer needs OpenGL 3.3 class hardware |
| Export includes files that should not ship | `exclude_filter` or `include_filter` edited | Keep `tests/*, docs/*, artifacts/*, exports/*, tools/*` excluded and review the export log |
| Windows SmartScreen warning on another PC | Executable is unsigned | Expected for local prototype builds; code signing is a later distribution task |
| `-WithVisualCapture` or windowed runs fail on a headless machine | No display available | Run on a desktop session or omit the visual capture |
| Co-op client shows `JOIN FAILED — Could not reach host at <addr>:<port>.` or `Connection timed out.` | Host not hosting yet, wrong address/port, or UDP 27015 blocked | Host first; confirm the host's LAN IPv4 address and port (`27015` by default); allow the app or UDP 27015 through Windows Firewall on private networks |
| Co-op client shows `JOIN FAILED — Protocol mismatch — host is running a different build.` | Peers run different builds or different `NetRules.PROTOCOL_VERSION` values | Run the same build (source or exported) on every PC |
| Co-op client shows `JOIN FAILED — Session is full (3 players max).` | Three players are already connected (host + 2 clients) | The cap is `NetRules.MAX_PLAYERS = 3`; retry after someone leaves |
| Host menu shows `HOST FAILED — could not open port <port> (error <n>).` | Port in use by another host or process, or port outside 1024-65535 | Close the other host/process or enter another port in 1024-65535 |
| Menu shows `INVALID PORT — use 1024-65535.` or `INVALID ADDRESS — enter a host name or IP address.` | The port field is not an integer in range, or the address field is blank/invalid/over 64 characters | Fix the field; validation happens before any connection is attempted |
| LAN players cannot join the host, but `127.0.0.1` works on the host PC | Firewall prompt declined, different subnet/VLAN, or router AP isolation | Allow the app / UDP 27015 on private networks; keep PCs on the same LAN; co-op is LAN only (no relay or NAT traversal) |
| `tools/run_network_test.ps1` fails with peer timeouts or a peer exiting non-zero | UDP ports `Port` and `Port + 1` (default 27015/27016) in use, another Godot instance running, or a stale firewall prompt | Free the ports or pass another `-Port`; inspect `artifacts/network_test/logs/<role>.{out,err}.log`; the object-leak stderr warning by itself is harmless |
| Wanted level vanishes right after respawning | By design: being **BUSTED** (standing next to a living officer for 1 s) or dying while wanted clears the wanted level and withdraws the police. A host-local BUSTED shows the `BUSTED` banner on the host only | Not a bug; see [ARCHITECTURE.md](ARCHITECTURE.md) section 6.8/7.8 |
| Co-op client shows `Disconnected from host.` instead of `Host ended the session.` | The host process died/was closed abruptly, or the reliable close notice did not arrive within the 0.25 s flush (`CLOSE_FLUSH_SECONDS`) | Normal quit-to-menu flushes the notice for 0.25 s and reports `Host ended the session.`; an abrupt kill cannot be flushed (ENet disconnect timeout). The network test accepts either message |
| *(Legacy)* Web page stays on a black canvas | Served from `file://`, wrong `.wasm` MIME type, or mixed content | Legacy target; if it must be revived, serve over HTTP(S) with `application/wasm` and `tools/serve_web.mjs` |
| *(Legacy)* Web pointer lock rejected | Embedded webview or non-gesture request | Legacy target; not maintained |
