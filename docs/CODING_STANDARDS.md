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
| `class_name` types | `PascalCase`, only when referenced from other scripts | `PlayerController`, `PlayerStateMachine`, `VehicleController`, `VehicleData`, `VehicleDamage`, `Hud`, `WeaponData`, `WeaponState`, `PlayerCombat`, `EnemyController`, `EnemyStateMachine`, `CombatEncounter`, `NetRules`, `PlayerSync`, `VehicleSync`, `CombatSync`, `WantedState`, `WantedDirector`, `WantedSync` |
| Autoload singletons | `PascalCase` global name, script has no `class_name` | `GameManager`, `EventBus`, `NetworkSession` |
| Scene tree nodes | `PascalCase`, descriptive | `WorldRoot`, `CameraPivot`, `PlayButton` |
| Functions, variables, signals | `snake_case`; signals name a past event or a request | `state_changed`, `play_pressed`, `_build_environment` |
| Constants and enum values | `UPPER_SNAKE_CASE` | `WALK_SPEED`, `GameManager.State.PLAYING` |
| Private members | leading underscore | `_world_root`, `_load_synchronously()` |
| Folders | domain folders as laid out in the GDD/TDD repository structure | `scripts/player/`, `scenes/ui/`, `tests/unit/` |

One script has one main responsibility. Put pure logic in its own `RefCounted` class when it can be tested without the
scene tree (see `player_state_machine.gd`, `enemy_state_machine.gd`, `vehicle_damage.gd`, `vehicle_exit.gd`,
`traffic_path_follower.gd`, `weapon_state.gd`, `health_pool.gd`, `weapon_ballistics.gd`, `net_rules.gd`,
`wanted_state.gd`). Vehicle and weapon tuning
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
  current exceptions all render in the bundled font and are asserted as-is by tests and docs: since v0.3.0 the combat
  HUD encounter lines use the middle dot `·` and the respawn/empty notices use an em dash `—`; since v0.4.0 the co-op
  HUD line and debug `NETWORK` block use `·`, the menu co-op statuses and reject reasons use `—` (for example
  `INVALID PORT — use 1024-65535.`, `HOSTING on port 27015 — waiting for up to 2 players...`,
  `JOIN FAILED — Session is full (3 players max).`, `Protocol mismatch — host is running a different build.`), and the
  menu footer uses `·` separators. Since v0.5.0 the wanted HUD is pure ASCII: `WANTED [##---] 2/5`, the rob prompt
  `[F]  Rob Quick Cash` (two spaces after `[F]`) and the `BUSTED` banner. Prefer ASCII for new strings; when editing
  these strings, update the source, tests and docs together and quote them with the exact Unicode punctuation. Source
  files are UTF-8.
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

- Three autoloads exist: `GameManager` (application state, platform facts, pointer-capture policy), `EventBus`, and
  since v0.4.0 `NetworkSession` (LAN co-op session lifecycle, roster and the `Players` / `Vehicles` / `Combat` /
  `Wanted` sync children, the last added in v0.5.0). `NetworkSession` stays `OFFLINE` and inert in solo play; gameplay
  scripts only call it through its read-only `is_online()` / `is_host()` / `is_client()` checks and accessors. Do not
  add a fourth autoload when a child node or plain `RefCounted` helper will do.
- `EventBus` carries only events that genuinely cross system boundaries (`player_spawned`, `player_removed`,
  `game_paused`, and since v0.3.0 `gunshot_fired(shooter, origin, end, hit, loudness)`). `gunshot_fired` is emitted by
  both `PlayerCombat` and `EnemyController` (and re-emitted on clients by `CombatSync` from host FX RPCs); guards listen
  for it to hear shots within range (GDD/TDD section 8.3, shared events instead of each NPC scanning the world) and
  `CombatFx` listens for it to draw tracers. Local communication uses direct parent/child signals (for example
  `EnemyController.died` / `assistance_requested` to `CombatEncounter`, which relays only what needs to cross guards).
  Networking state does **not** go through `EventBus`; it uses RPCs on the sync nodes. Adding a signal to `EventBus`
  requires a one-line `##` comment explaining who emits it and why a direct signal is not enough.

## 6. Multiplayer rules (LAN co-op prototype)

- **Transport:** only Godot's built-in high-level multiplayer API with `ENetMultiplayerPeer` (`NetworkSession`). No
  addon, relay, matchmaking service or new dependency. LAN only, up to `NetRules.MAX_PLAYERS` (3) players, same build
  and `NetRules.PROTOCOL_VERSION` on every peer.
- **Session ownership:** `NetworkSession` is the only script that touches `multiplayer.multiplayer_peer` and the
  session/roster signals. The menu stays a passive view (`host_pressed` / `join_pressed`) and `Main` calls
  `NetworkSession`; gameplay scripts never poll `multiplayer` directly.
- **Sync nodes:** `PlayerSync`, `VehicleSync`, `CombatSync` and (since v0.5.0) `WantedSync` are created as fixed-name
  children (`Players`, `Vehicles`, `Combat`, `Wanted`) in `NetworkSession._ready()` before any world exists, so every
  peer resolves the same RPC paths. They inherit `PROCESS_MODE_ALWAYS` from the autoload and must tolerate a detached
  world (`_world == null`) because the session outlives a loaded world.
- **Authority:** the host is authoritative for guard AI, hit resolution, encounter lifecycle, all vehicle physics and
  (since v0.5.0) the wanted level and police AI (heat, officer dispatch/pursuit, BUSTED and officer death); each peer
  is authoritative for its own player's locomotion, ammo/fire-rate and health pool. Client kiosk robbery requests are
  validated on the host against the sender's proxy position (`ROB_RANGE_TOLERANCE`), and a client's death report
  (`_report_local_death`) clears the shared wanted level when the sender has a proxy. Do not describe or assume
  client-authoritative state as host-validated unless host validation is actually implemented.
- **Solo path unchanged:** guard every co-op branch with `NetworkSession.is_online()` / `is_host()` / `is_client()`;
  with `mode == OFFLINE` gameplay must behave exactly as before, and the solo smoke test must keep passing.
- **RPC declarations:** `@rpc(mode, "call_remote", channel)` with explicit mode and channel. Host-to-client RPCs use
  `"authority"`; client-to-host requests use `"any_peer"` and MUST start with `if not NetworkSession.is_host(): return`,
  then validate `multiplayer.get_remote_sender_id()` against `NetworkSession.roster`, proxy ownership and driver
  state, and reject non-finite vectors and out-of-range values. RPC methods are private (`_name`) with a public
  wrapper on the sending side (`submit_player_shot`, `request_enter`, ...). Use reliable for requests and state
  changes, `unreliable_ordered` for high-frequency snapshots and inputs.
- **Validation lives in `NetRules`:** caps, ranges, pellet clamping, flags, spawn points, cadences and
  `PROTOCOL_VERSION` are constants/pure functions in `NetRules`, covered by unit tests. Bump `PROTOCOL_VERSION`
  whenever the RPC layout or payload semantics change (it is **2** since v0.5.0, bumped from 1 for `WantedSync`).
  Heat rules (crimes, star thresholds, grace/decay, officer target, clamping, replica flag) live in the pure
  `WantedState` class and are unit tested in `tests/unit/test_wanted_state.gd`; keep gameplay tuning constants there
  rather than inline in `WantedSync` or `WantedDirector`.
- **Replication model:** snapshots are small fixed payloads applied by replica functions
  (`PlayerController.apply_remote_state`, `VehicleController.apply_network_snapshot`,
  `EnemyController.apply_network_state`, `CombatEncounter.apply_network_state`; for Heat,
  `WantedDirector.apply_remote_heat` / the replication setters driven by `WantedSync` and
  `EnemyController.apply_network_state` on inert `PoliceOfficerNet_<id>` replicas). Replicated health goes through
  `HealthPool.sync_health` / `VehicleDamage.sync_health`, which clamp, emit `health_changed` only on a real change,
  fire one-shot disabled/wrecked signals on transitions, and never emit `damaged`/`healed`/`died`. Proxies and
  replicas run no local AI, input, gunfire or vehicle physics (a client `WantedDirector` is a replica: it ignores
  local crimes/ticks and only displays what the host replicates). Slow-changing state must be re-broadcast
  periodically (`STATE_HEARTBEAT_INTERVAL`; `WantedSync` adds a 0.5 s state heartbeat and a 10 Hz officer snapshot)
  so a late joiner converges without a dedicated snapshot handshake. When a peer closes a transport right after
  sending a reliable RPC, flush it first (see `NetworkSession._close_peer_after_flush`, the 0.25 s
  `CLOSE_FLUSH_SECONDS` delay).
- **Physics layers:** local player layer 2, mask 25; remote proxies layer 2, mask 0 (seen by guard vision/hits, never
  collide); vehicles `COLLISION_MASK_VEHICLE = 17` (world + vehicle); the traffic obstacle ray keeps mask 19. Do not
  re-add proxies to the vehicle mask without re-testing client car enter/drive/exit.
- **Debug output:** no `print()` instrumentation in game scripts; the network test coordinates through flag files.
  Architecture and the RPC table live in [ARCHITECTURE.md](ARCHITECTURE.md) section 7; update it when adding an RPC.

## 7. Platform rules (native PC)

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

## 8. Performance rules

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

## 9. Error handling and logging

- Validate anything external or deserialized; fail with a clear message instead of continuing in an invalid state.
- Use `push_error()` for unexpected runtime failures (see `Main._fail_loading()`) and surface recoverable problems in
  the UI (loading screen error text, 2.5 s fallback to the menu).
- Do not use `assert()` for runtime validation of user input or resources; keep assertions for invariants in tests.
- `print()` is reserved for test/tool output and deliberate telemetry; remove debug prints before finishing a task.

## 10. Testing rules

- Pure logic (state machines, rules, data transforms) belongs in `RefCounted` classes covered by unit tests in
  `tests/unit/`. Register new suites in `tests/test_runner.gd`. Current pure pieces: `PlayerStateMachine`,
  `EnemyStateMachine`, `VehicleDamage`, `TrafficPathFollower`, `VehicleExit`, `WeaponState`, `HealthPool`,
  `WeaponBallistics`, `NetRules` and (since v0.5.0) `WantedState` (covered by `tests/unit/test_wanted_state.gd`);
  `WeaponData` and `VehicleData` are plain data resources. Replica health setters (`HealthPool.sync_health`,
  `VehicleDamage.sync_health`) are unit tested in `tests/unit/test_session_rules.gd`.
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
  ticks (see `_press_physics_action()` in `smoke_flow.gd` and [ARCHITECTURE.md](ARCHITECTURE.md) section 13); one tick
  is not enough for `is_action_just_pressed()`.
- **Co-op tests:** `tests/network/net_peer.gd` runs one headless peer against the real `main.tscn`; the four roles
  (`host`, `reject`, `bravo`, `charlie`) are launched by `tools/run_network_test.ps1`. Peers run in real time (never
  `--fixed-fps`), coordinate through atomic flag files in `--flagdir` (not stdout, which is block-buffered when
  redirected), write an `abort` flag on any failure for fail-fast, arm an 85 s watchdog and print a final
  `RESULT role=... checks=N failures=M` line. Extend the role coroutines when replication, RPCs or co-op UI change,
  and run the script standalone plus through `tools/run_tests.ps1`. New host-side validation logic belongs in
  `NetRules` with unit tests.
- **Freed references and lambdas:** a freed object reference is not equal to `null` in GDScript; assert cleanup with
  `not is_instance_valid(ref)` or the accessor that returns `null` (`get_proxy(peer_id) == null`). Lambdas capture
  local scalars by value; put counters mutated by a signal lambda in a `Dictionary` or array.
- Tests must exercise the real scene or script; do not duplicate logic in the test.
- Report only checks that were actually run and observed. State clearly what was not verified.
- Add `tests/visual/capture_screens.gd` steps for new screens or visual states, and extend its `_fail()` checks when a
  new shot depends on a game state (for example the encounter reading `CLEARED`, or the kiosk rob prompt and
  `WANTED [##---] 2/5` HUD for the v0.5.0 Heat shot). The capture currently covers solo screens only (the Heat step
  runs solo after the combat step; the performance sample is still taken while driving, before Heat).

## 11. Git and change hygiene

- Commit small, focused changes with imperative messages, for example:
  `Add test range blockout geometry`, `Fix single-threaded inline loading path`.
- Never commit `.godot/`, `exports/`, `artifacts/` or local logs; they are ignored by `.gitignore`.
- Keep the project runnable after every commit: run `tools/run_tests.ps1` before committing gameplay or tooling changes.
- Per the project master prompt, do not commit or push unless the developer authorizes it. The initial v0.1.0 commit was
  created because the first milestone explicitly requires Git tracking; that exception was disclosed in the milestone
  report.
- Do not rewrite or reformat unrelated files, and do not delete existing files without checking whether they are user work.
