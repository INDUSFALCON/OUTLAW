# Build and Export

How to run Project Outlaw from source and produce the Web and Windows Desktop builds.

## 1. Toolchain

| Item | Version / location used for v0.1.0 | Notes |
| --- | --- | --- |
| Godot engine | **4.8-stable** (`6b1d9928d`, official) | Standard build (not .NET). CLI examples use the console executable so stdout and exit codes are available: `G:\Tools\Godot\4.8-stable\Godot_v4.8-stable_win64_console.exe` |
| Export templates | **4.8.stable** (`%APPDATA%\Godot\export_templates\4.8.stable\`) | Installed through the editor's *Manage Export Templates* dialog. Required files: `web_nothreads_release.zip`, `web_nothreads_debug.zip`, `windows_release_x86_64.exe`, `windows_debug_x86_64.exe`, and their console wrappers |
| Node.js | v26.13.0 on this machine (any 18+ works) | Only for `tools/serve_web.mjs`; not needed to build or play natively |
| PowerShell | Windows PowerShell 5.1+ | Runs `tools/run_tests.ps1` and `tools/export_builds.ps1` |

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

`export_presets.cfg` is tracked. It defines two presets, both with `export_filter="all_resources"` and
`exclude_filter="tests/*, docs/*, artifacts/*, exports/*, tools/*"`, so tests, docs and tooling never ship in a build.

### 3.1 Web

| Setting | Value | Reason |
| --- | --- | --- |
| Preset name | `Web` | Used by the CLI: `--export-release "Web" <output>` |
| Export path (in editor) | `exports/browser/index.html` | Static folder ready to serve |
| `variant/thread_support` | `false` | Single-threaded build: no `SharedArrayBuffer`, therefore **no** COOP/COEP headers needed. Also matches the single-threaded web build the GDD/TDD targets first. `index.html` contains `const GODOT_THREADS_ENABLED = false;` |
| `variant/extensions_support` | `false` | No GDExtensions |
| `vram_texture_compression/for_desktop` | `true` | Desktop-oriented web target (S3TC/BPTC) |
| `html/canvas_resize_policy` | `2` (adaptive) | Canvas fills the page and follows window size |
| `html/focus_canvas_on_start` | `true` | Keyboard input reaches the game without an extra click |
| PWA | disabled | Not needed for the prototype |

Consequences of `thread_support=false` for game code: no `WorkerThreadPool`-based logic, no threaded `ResourceLoader`
in web builds. `Main._on_play_pressed()` detects this at runtime with `GameManager.is_web and not OS.has_feature("threads")`
and uses its inline loading path. A future web build that enables threads would need
`Cross-Origin-Opener-Policy: same-origin` and `Cross-Origin-Embedder-Policy: require-corp` headers on the host; the
current build does not.

### 3.2 Windows Desktop

| Setting | Value | Reason |
| --- | --- | --- |
| Preset name | `Windows Desktop` | `--export-release "Windows Desktop" <output>` |
| Export path (in editor) | `exports/windows/ProjectOutlaw.exe` | Single-file build |
| Architecture | `x86_64` | Standard desktop target |
| `binary_format/embed_pck` | `true` | PCK is embedded in the executable (one ~100 MB file) |
| `texture_format/s3tc_bptc` | `true` | Matches project import settings |
| `application/*` | Product name, version `0.1.0`, description | Shown in file properties / Windows |
| `debug/export_console_wrapper` | `1` | Console wrapper allowed for debugging output |
| Code signing | disabled | Not configured; local prototype builds only |

The Windows preset also defaults to the Compatibility renderer because the project setting `rendering/renderer/rendering_method`
is `gl_compatibility`.

## 4. Building with the helper script

```powershell
# Release exports for both presets, then a pass/fail summary
powershell -NoProfile -ExecutionPolicy Bypass -File tools/export_builds.ps1

# Other options
powershell -NoProfile -ExecutionPolicy Bypass -File tools/export_builds.ps1 -Target web
powershell -NoProfile -ExecutionPolicy Bypass -File tools/export_builds.ps1 -Target windows -Clean
powershell -NoProfile -ExecutionPolicy Bypass -File tools/export_builds.ps1 -Mode debug -Target web
powershell -NoProfile -ExecutionPolicy Bypass -File tools/export_builds.ps1 -Godot 'C:\path\to\Godot_v4.8-stable_win64_console.exe'
```

| Parameter | Values | Default | Meaning |
| --- | --- | --- | --- |
| `-Godot` | path or command | `$env:GODOT_BIN`, pinned local install, then `godot` on `PATH` | Godot executable (console build recommended) |
| `-Mode` | `release`, `debug` | `release` | Debug exports keep readable script stack traces |
| `-Target` | `all`, `web`, `windows` | `all` | Which preset(s) to export |
| `-Clean` | switch | off | Delete existing files (except `.gitkeep`) in each target folder before exporting |

Output locations:

| Mode | Preset | Directory | Main file |
| --- | --- | --- | --- |
| release | Web | `exports/browser/` | `index.html` (+ `.js`, `.wasm`, `.pck`, icons, worklets) |
| release | Windows Desktop | `exports/windows/` | `ProjectOutlaw.exe` |
| debug | Web | `exports/debug/browser/` | `index.html` |
| debug | Windows Desktop | `exports/debug/windows/` | `ProjectOutlaw.exe` |

The script creates output folders first (Godot does not create missing export directories), runs each export headless,
checks Godot's exit code, verifies the required output files exist and are non-empty, prints file sizes, and exits
non-zero on any failure. Everything under `exports/` is ignored by Git except the `.gitkeep` files.

## 5. Manual export commands

Equivalent to what the script runs (paths may be absolute or relative to the project):

```powershell
$godot = 'G:\Tools\Godot\4.8-stable\Godot_v4.8-stable_win64_console.exe'
New-Item -ItemType Directory -Force exports\browser, exports\windows | Out-Null

& $godot --headless --path . --export-release "Web" "exports/browser/index.html"
& $godot --headless --path . --export-release "Windows Desktop" "exports/windows/ProjectOutlaw.exe"

# Debug variants
& $godot --headless --path . --export-debug "Web" "exports/debug/browser/index.html"
& $godot --headless --path . --export-debug "Windows Desktop" "exports/debug/windows/ProjectOutlaw.exe"
```

In the editor, use **Project > Export...**, choose a preset and **Export Project**. On the first run Godot may import
resources (creating `.godot/`), which takes a few seconds.

## 6. Running and hosting the builds

### 6.1 Web

```powershell
node tools/serve_web.mjs                 # http://localhost:8060/ serving exports/browser
node tools/serve_web.mjs 8080            # custom port
node tools/serve_web.mjs 8080 exports   # custom port and root directory
```

`tools/serve_web.mjs` is a zero-dependency Node static server bound to `127.0.0.1`. It maps `/` to `/index.html`,
blocks path traversal, sends `Cache-Control: no-store`, and sets correct MIME types including `application/wasm` for
`.wasm` files and `application/octet-stream` for `.pck`.

For any other static host (GitHub Pages, itch.io, Netlify, an object store, ...):

- Upload the **contents** of `exports/browser/` so `index.html` is at the site root (or adapt the paths).
- Serve over **HTTPS** (or `http://localhost`) - browsers restrict pointer lock and some APIs on insecure origins.
- The host must return `Content-Type: application/wasm` for `.wasm`; a wrong type causes a streaming-compile error.
- Do **not** open `index.html` from `file://`; fetch of the `.wasm`/`.pck` files fails.
- No COOP/COEP or SharedArrayBuffer headers are required for this single-threaded export.
- Enable compression (gzip/brotli) for `.wasm`, `.js`, `.pck` on real hosts; the local server leaves bodies uncompressed
  for simplicity.

Build size (release, v0.1.0): about 30.9 MB total, dominated by `index.wasm` (32,012,415 bytes). `index.pck` is ~80 KB.

### 6.2 Windows

Run `exports\windows\ProjectOutlaw.exe` directly (double-click or from a shell). The release build needs no console
window and has the PCK embedded. It was built with code signing disabled, so Windows SmartScreen may warn about an
unknown publisher on other machines.

## 7. Verification status for v0.1.0

The following were actually performed (see [TESTING.md](TESTING.md) and [PERFORMANCE.md](PERFORMANCE.md) for details):

| Check | Result |
| --- | --- |
| `tools/run_tests.ps1` (unit + integration) | Pass: 12 unit tests, 48 integration checks |
| `tools/export_builds.ps1` (release, both presets) | Pass: `exports/browser/` ~30.9 MB, `exports/windows/ProjectOutlaw.exe` ~99.7 MiB |
| Web build served with `tools/serve_web.mjs` and opened over HTTP in a Chromium-based browser | Main menu rendered, Play -> loading -> Test Range gameplay, keyboard movement and pause/resume worked (details and limitations in TESTING.md) |
| Windows release executable launched and played | Main menu rendered; Enter on Play loaded the Test Range with HUD and player; process closed afterwards |
| Debug export variant (`tools/export_builds.ps1 -Mode debug`) | Pass for both presets: `exports/debug/browser/` (~31.1 MB, larger debug `index.js`) and `exports/debug/windows/` (`ProjectOutlaw.exe` + `ProjectOutlaw.console.exe`, ~94.1 MiB). The debug outputs were produced, not launched, and were deleted after the check (they are git-ignored and regenerated on demand) |

## 8. Troubleshooting

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| Export stops with "No export template found" | Templates missing or version mismatch | Install 4.8.stable templates via the editor |
| Export writes nothing and returns non-zero | Output directory does not exist | Use `tools/export_builds.ps1` or create the folder first |
| Web page stays on a black canvas / "Failed loading file" | Served from `file://`, wrong `.wasm` MIME type, or mixed content | Serve over HTTP(S) with `application/wasm` |
| Blank page after changing the web preset | Browser cache / stale debug export | Run `tools/export_builds.ps1 -Target web -Clean` and hard-refresh |
| Game starts in single-threaded web mode but polling threaded loader state | `_threaded_load_active` not respected | Use `_begin_loading(..., true)` on web single-threaded builds; the smoke test covers this path |
| Pointer lock rejected in a browser or embedded webview | Not a top-level user gesture, or the embedding page blocks the Pointer Lock API | Test in a normal top-level tab; click the game view during gameplay; the browser must allow pointer lock |
| `-WithVisualCapture` or windowed runs fail on a headless machine | No display available | Run on a desktop session or omit the visual capture |
