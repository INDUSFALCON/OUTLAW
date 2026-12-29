# Coding Standards

Conventions for Project Outlaw (Godot 4.8-stable, GDScript only, Compatibility renderer). They describe the code that
exists today; follow them for new work.

## 1. Language and dependencies

- **GDScript only**, written for Godot 4.8. No C#, no GDExtension, no engine forks.
- **No new dependencies** (addons, plugins, packages, paid services) without a stated reason and the developer's
  approval. The test harness, web server and helper scripts are intentionally zero-dependency.
- **Browser-first:** any feature must work in the single-threaded WebGL 2 export and on native Windows.
- **Assets:** original or permissively licensed only; record every new asset in [ASSET_LICENSES.md](ASSET_LICENSES.md)
  before committing it.

## 2. Files and naming

| Kind | Convention | Examples |
| --- | --- | --- |
| GDScript / scene files | `snake_case` | `player_controller.gd`, `test_range.tscn`, `ground_grid.gdshader` |
| `class_name` types | `PascalCase`, only when referenced from other scripts | `PlayerController`, `PlayerStateMachine`, `MainMenu`, `DebugOverlay` |
| Autoload singletons | `PascalCase` global name, script has no `class_name` | `GameManager`, `EventBus` |
| Scene tree nodes | `PascalCase`, descriptive | `WorldRoot`, `CameraPivot`, `PlayButton` |
| Functions, variables, signals | `snake_case`; signals name a past event or a request | `state_changed`, `play_pressed`, `_build_environment` |
| Constants and enum values | `UPPER_SNAKE_CASE` | `WALK_SPEED`, `GameManager.State.PLAYING` |
| Private members | leading underscore | `_world_root`, `_load_synchronously()` |
| Folders | domain folders as laid out in the GDD/TDD repository structure | `scripts/player/`, `scenes/ui/`, `tests/unit/` |

One script has one main responsibility. Put pure logic in its own `RefCounted` class when it can be tested without the
scene tree (see `player_state_machine.gd`).

## 3. GDScript style

- Indent with **tabs**; LF line endings; UTF-8.
- Typed GDScript everywhere:
  - type every function parameter and return (`func update(...) -> State:`),
  - type variables where the type is not obvious from the right-hand side, and use `:=` when it is,
  - use typed arrays where practical (`Array[String]`, `PackedStringArray`),
  - avoid `Variant` outside the test harness; cast explicitly (`as PackedScene`, `as PlayerController`).
- Script order:
  1. `extends ...` (and `class_name ...` if needed), followed by a `##` doc comment describing the script's role;
  2. constants;
  3. `@onready` and member variables;
  4. Godot lifecycle callbacks (`_ready`, `_input`, `_unhandled_input`, `_process`, `_physics_process`, `_exit_tree`);
  5. public methods;
  6. private helpers (leading underscore).
- Use `##` doc comments for classes, signals and public methods; use `#` inside functions to explain *why* a decision
  was made (for example why the web path must not poll the threaded loader). Keep comments truthful when code changes.
- Prefer explicit state and small functions over deep inheritance. No `class_name` on scripts that nothing references.
- Strings shown in the UI use plain ASCII punctuation (`-`, `...`) to stay identical in every font and console.
- Keep functions short enough to read in one screen; extract helpers when a callback grows past roughly 40 lines.

## 4. Scenes and nodes

- `main.tscn` is the composition root. Application state transitions live only in `scripts/application/main.gd`.
- UI scenes are **passive views**: they emit intent signals (`play_pressed`, `resume_pressed`, ...) and expose
  `open()` / `close()` / `set_enabled()`. They do not change `GameManager.state`, load scenes, or pause the tree.
- Gameplay worlds are added under `WorldRoot` and run as `PROCESS_MODE_PAUSABLE`. Do not mark gameplay nodes
  `PROCESS_MODE_ALWAYS`; only application-level UI/debug nodes may keep processing while paused.
- Scene nodes are wired in `_ready()` through `@onready` references; avoid string `get_node()` lookups in per-frame code.
- `project.godot` and `.tscn` files are normally edited through the Godot editor. Hand edits are acceptable when
  necessary (for example `export_presets.cfg`), but keep them minimal, review the diff, and run the automated checks.
- Generate repetitive blockout geometry from data tables in code (see `test_range.gd`) instead of hand-placing dozens
  of near-identical nodes. Production content will be authored scenes.

## 5. Autoloads and events

- Only two autoloads exist: `GameManager` (application state, platform facts, pointer-capture policy) and `EventBus`.
- `EventBus` carries only events that genuinely cross system boundaries (`player_spawned`, `player_removed`,
  `game_paused`). Local communication uses direct parent/child signals. Adding a signal to `EventBus` requires a
  one-line `##` comment explaining who emits it and why a direct signal is not enough.

## 6. Browser compatibility rules

- Never assume worker threads exist. `ResourceLoader.load_threaded_request()` is only used when
  `OS.has_feature("threads")` is true; the web preset ships with `variant/thread_support=false`.
- Platform branches use `GameManager.is_web` (cached `OS.has_feature("web")`) or `OS.has_feature("threads")`, never
  user-agent sniffing.
- Do not expect pointer lock to be granted on load; browsers grant it only from a user gesture. Re-request capture on a
  click inside gameplay and check `Input.mouse_mode == Input.MOUSE_MODE_CAPTURED` before applying mouse motion.
- Do not show "Quit application" style actions on web (the main menu hides its Quit button when `GameManager.is_web`).
- Gameplay scripts must not read or write host filesystem paths; use `res://` for game data and `user://` for anything
  that must persist (none yet). Tools and tests may use absolute paths.
- Any change to input, loading, rendering or audio must be re-checked in the web export (see [TESTING.md](TESTING.md)).

## 7. Performance rules

- Target 60 FPS at 1080p within the frame budgets in GDD/TDD section 13.2 (16.67 ms per frame).
- No node lookups, scene-tree searches or avoidable allocations in per-frame paths. `DebugOverlay` intentionally samples
  performance monitors and looks up the player only at its 4 Hz refresh rate.
- Reuse materials and meshes; prefer primitive shapes and a few shared materials for blockouts.
- Compatibility renderer only: avoid features listed in GDD/TDD section 12.2 (real-time GI, volumetric lighting,
  expensive reflections, many transparent materials or shadowed lights).
- When a change plausibly affects frame time, draw calls or memory, run the visual capture and update
  [PERFORMANCE.md](PERFORMANCE.md) with measured numbers and the machine they came from.

## 8. Error handling and logging

- Validate anything external or deserialized; fail with a clear message instead of continuing in an invalid state.
- Use `push_error()` for unexpected runtime failures (see `Main._fail_loading()`) and surface recoverable problems in
  the UI (loading screen error text, 2.5 s fallback to the menu).
- Do not use `assert()` for runtime validation of user input or resources; keep assertions for invariants in tests.
- `print()` is reserved for test/tool output and deliberate telemetry; remove debug prints before finishing a task.

## 9. Testing rules

- Pure logic (state machines, rules, data transforms) belongs in `RefCounted` classes covered by unit tests in
  `tests/unit/`. Register new suites in `tests/test_runner.gd`.
- User-visible flow changes extend `tests/integration/smoke_flow.gd` with `_check()` steps.
- Use `_wait_until()` (simulation frames) for physics-dependent conditions and `_wait_until_real()` (wall clock) for
  anything involving worker threads.
- Tests must exercise the real scene or script; do not duplicate logic in the test.
- Report only checks that were actually run and observed. State clearly what was not verified.
- Add `tests/visual/capture_screens.gd` steps for new screens or visual states.

## 10. Git and change hygiene

- Commit small, focused changes with imperative messages, for example:
  `Add test range blockout geometry`, `Fix web inline loading path`.
- Never commit `.godot/`, `exports/`, `artifacts/` or local logs; they are ignored by `.gitignore`.
- Keep the project runnable after every commit: run `tools/run_tests.ps1` before committing gameplay or tooling changes.
- Per the project master prompt, do not commit or push unless the developer authorizes it. The initial v0.1.0 commit was
  created because the first milestone explicitly requires Git tracking; that exception was disclosed in the milestone
  report.
- Do not rewrite or reformat unrelated files, and do not delete existing files without checking whether they are user work.
