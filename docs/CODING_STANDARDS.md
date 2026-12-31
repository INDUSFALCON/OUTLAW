# Coding Standards

Conventions for Project Outlaw (Godot 4.8-stable, GDScript only, Compatibility renderer). They describe the code that
exists today; follow them for new work.

## 1. Language and dependencies

- **GDScript only**, written for Godot 4.8. No C#, no GDExtension, no engine forks.
- **No new dependencies** (addons, plugins, packages, paid services) without a stated reason and the developer's
  approval. The test harness and helper scripts are intentionally zero-dependency (the legacy web server helper likewise).
- **Native PC only (Windows x86_64):** features must work on the 64-bit Windows desktop build, which is the only
  supported target since the 2026-12-29 direction change (superseding the earlier browser-first constraint). The legacy
  web code paths from v0.1.0 may remain in the tree but must not be extended, and new features do not need web
  compatibility.
- **Assets:** original or permissively licensed only; record every new asset in [ASSET_LICENSES.md](ASSET_LICENSES.md)
  before committing it.

## 2. Files and naming

| Kind | Convention | Examples |
| --- | --- | --- |
| GDScript / scene files | `snake_case` | `player_controller.gd`, `test_range.tscn`, `ground_grid.gdshader` |
| `class_name` types | `PascalCase`, only when referenced from other scripts | `PlayerController`, `PlayerStateMachine`, `VehicleController`, `VehicleData`, `VehicleDamage`, `Hud`, `WeaponData`, `WeaponState`, `PlayerCombat`, `EnemyController`, `EnemyStateMachine`, `CombatEncounter` |
| Autoload singletons | `PascalCase` global name, script has no `class_name` | `GameManager`, `EventBus` |
| Scene tree nodes | `PascalCase`, descriptive | `WorldRoot`, `CameraPivot`, `PlayButton` |
| Functions, variables, signals | `snake_case`; signals name a past event or a request | `state_changed`, `play_pressed`, `_build_environment` |
| Constants and enum values | `UPPER_SNAKE_CASE` | `WALK_SPEED`, `GameManager.State.PLAYING` |
| Private members | leading underscore | `_world_root`, `_load_synchronously()` |
| Folders | domain folders as laid out in the GDD/TDD repository structure | `scripts/player/`, `scenes/ui/`, `tests/unit/` |

One script has one main responsibility. Put pure logic in its own `RefCounted` class when it can be tested without the
scene tree (see `player_state_machine.gd`, `enemy_state_machine.gd`, `vehicle_damage.gd`, `vehicle_exit.gd`,
`traffic_path_follower.gd`, `weapon_state.gd`, `health_pool.gd`, `weapon_ballistics.gd`). Vehicle and weapon tuning
belongs in data resources (`VehicleData` in `data/vehicles/*.tres`, `WeaponData` in `data/weapons/*.tres`), not in
script constants, so new vehicles and weapons are data plus a scene or loadout entry. Scene-bound behaviour (input,
physics, raycasts, signals) stays in the controller/component scripts that own it (`PlayerController`, `PlayerCombat`,
`EnemyController`, `CombatEncounter`, `CombatFx`).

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
  was made (for example why the threaded loader is only polled while a real threaded request is outstanding). Keep
  comments truthful when code changes.
- Prefer explicit state and small functions over deep inheritance. No `class_name` on scripts that nothing references.
- Strings shown in the UI use plain ASCII punctuation (`-`, `...`) to stay identical in every font and console. The
  v0.3.0 combat HUD strings are the current exception: encounter lines use the middle dot `·` and the respawn/empty
  notices use an em dash `—` (these render in the bundled font and are asserted as-is by tests and docs). Prefer ASCII
  for new strings and quote existing HUD strings exactly when documenting or testing them.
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
- **Rigid bodies (`VehicleBody3D`, `RigidBody3D`):** never teleport one by writing `global_transform` from input
  handling, `_process` or a test coroutine; the physics server reverts it. Queue a teleport and apply it inside
  `_integrate_forces()` through the body state (see `VehicleController.reset_upright()`).
- **`CharacterBody3D` collision after teleport:** after moving a character body, leave its collision shape disabled
  for a physics tick or two before re-enabling it (see the two-tick post-exit delay in `PlayerController`); enabling it
  in the same frame registers the shape at the old position.
- **`VehicleWheel3D` commands:** per-wheel `engine_force`, `brake`, `steering` and wheel friction follow Godot's
  native conventions (positive `engine_force` pushes toward +Z, positive `steering` turns left, a wheel ignores its
  brake while it has engine force). Convert from gameplay conventions in one place (`VehicleController._drive()`).

## 5. Autoloads and events

- Only two autoloads exist: `GameManager` (application state, platform facts, pointer-capture policy) and `EventBus`.
- `EventBus` carries only events that genuinely cross system boundaries (`player_spawned`, `player_removed`,
  `game_paused`, and since v0.3.0 `gunshot_fired(shooter, origin, end, hit, loudness)`). `gunshot_fired` is emitted by
  both `PlayerCombat` and `EnemyController`; guards listen for it to hear shots within range (GDD/TDD section 8.3,
  shared events instead of each NPC scanning the world) and `CombatFx` listens for it to draw tracers. Local
  communication uses direct parent/child signals (for example `EnemyController.died` / `assistance_requested` to
  `CombatEncounter`, which relays only what needs to cross guards). Adding a signal to `EventBus` requires a one-line
  `##` comment explaining who emits it and why a direct signal is not enough.

## 6. Platform rules (native PC)

- **Target:** 64-bit Windows desktop (`Windows Desktop` preset, Compatibility renderer). Do not spend effort on web,
  mobile or console compatibility unless the developer changes the platform direction again.
- **Threads and extensions are allowed on native PC** when there is a concrete need: worker threads, threaded resource
  loading and (with justification and approval, per section 1) GDExtension are no longer off-limits. Prefer pure GDScript
  and built-in engine features first; every added dependency must earn its maintenance and distribution cost.
- **Legacy web code paths** (`GameManager.is_web`, the inline loading branch in `Main`, the hidden Quit button condition,
  the `Web` export preset, `tools/serve_web.mjs`) stay as unmaintained legacy until a deliberate cleanup removes them.
  Do not add new `is_web` branches or web-only workarounds, and do not leave them half-broken when editing adjacent code.
- **Mouse capture on native:** gameplay captures the pointer (`GameManager.capture_mouse()`); pause and menus release it
  (`release_mouse()`); resuming recaptures it. Apply mouse motion only while `Input.mouse_mode == Input.MOUSE_MODE_CAPTURED`.
- **File paths:** game scripts use `res://` for game data and `user://` for anything that must persist (none yet); do not
  hard-code developer machine paths in game scripts. Tool scripts may use absolute paths and document their fallbacks.
- **Project-wide settings:** the renderer stays `gl_compatibility` for now because it matches the GDD/TDD target low-end
  hardware; changing renderer, resolution policy, physics engine or version is a deliberate, measured decision, not a
  drive-by edit.
- Any change to input, loading, rendering or audio must be re-checked with the automated checks and, when visual, the
  windowed capture on native Windows (see [TESTING.md](TESTING.md)).

## 7. Performance rules

- Target 60 FPS at 1080p within the frame budgets in GDD/TDD section 13.2 (16.67 ms per frame).
- No node lookups, scene-tree searches or avoidable allocations in per-frame paths. `DebugOverlay` intentionally samples
  performance monitors and looks up the player only at its 4 Hz refresh rate.
- Reuse materials and meshes; prefer primitive shapes and a few shared materials for blockouts.
- Batch transient effects: `CombatFx` draws every tracer line into one `ImmediateMesh` (capped at 24 concurrent
  tracers) rather than spawning a node per shot, and the crosshair is drawn by one `Control`.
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
  `tests/unit/`. Register new suites in `tests/test_runner.gd`. Current pure pieces: `PlayerStateMachine`,
  `EnemyStateMachine`, `VehicleDamage`, `TrafficPathFollower`, `VehicleExit`, `WeaponState`, `HealthPool` and
  `WeaponBallistics`; `WeaponData` and `VehicleData` are plain data resources.
- Vehicle, weapon and enemy behaviour is unit-tested through its pure pieces and integration-tested through the real
  scene (`VehicleController`, `PlayerController`, `PlayerCombat`, `EnemyController`, `CombatEncounter`, `Hud`). Avoid
  asserting exact tuned speeds or damage numbers in unit tests where the rule itself is the subject; integration checks
  exercise the real `WeaponData` resources and record observed telemetry with INFO lines or check messages.
- Keep randomness deterministic in tests: `WeaponBallistics` takes a seeded `RandomNumberGenerator`, and enemy patrol
  points are generated from per-guard `patrol_seed` values; do not rely on unseeded global randomness.
- User-visible flow changes extend `tests/integration/smoke_flow.gd` with `_check()` steps. Use the real input actions
  and camera rays rather than calling combat internals directly where the flow is what is being proven.
- Use `_wait_until()` (simulation frames) for physics-dependent conditions and `_wait_until_real()` (wall clock) for
  anything involving worker threads. For one-shot input actions under `--fixed-fps 60`, hold the action for two physics
  ticks (see `_press_physics_action()` in `smoke_flow.gd` and [ARCHITECTURE.md](ARCHITECTURE.md) section 12); one tick
  is not enough for `is_action_just_pressed()`.
- Tests must exercise the real scene or script; do not duplicate logic in the test.
- Report only checks that were actually run and observed. State clearly what was not verified.
- Add `tests/visual/capture_screens.gd` steps for new screens or visual states, and extend its `_fail()` checks when a
  new shot depends on a game state (for example the encounter reading `CLEARED`).

## 10. Git and change hygiene

- Commit small, focused changes with imperative messages, for example:
  `Add test range blockout geometry`, `Fix single-threaded inline loading path`.
- Never commit `.godot/`, `exports/`, `artifacts/` or local logs; they are ignored by `.gitignore`.
- Keep the project runnable after every commit: run `tools/run_tests.ps1` before committing gameplay or tooling changes.
- Per the project master prompt, do not commit or push unless the developer authorizes it. The initial v0.1.0 commit was
  created because the first milestone explicitly requires Git tracking; that exception was disclosed in the milestone
  report.
- Do not rewrite or reformat unrelated files, and do not delete existing files without checking whether they are user work.
