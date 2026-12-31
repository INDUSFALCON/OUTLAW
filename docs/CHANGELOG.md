# Changelog

All notable changes to Project Outlaw. Format loosely follows Keep a Changelog; versions follow the project version in
`project.godot` (`application/config/version`).

## [0.3.0] - 2026-12-30

Milestone 04: native-PC combat prototype. The Test Range gains a gated west-side combat yard with three patrolling
guards, three data-driven hitscan firearms, an over-the-shoulder aim camera, reloading, player health, death and
respawn, combat HUD and a dormant/active/cleared encounter. Acceptance: a complete combat encounter works without
errors.

### Added

- **Weapon data** (`scripts/combat/weapon_data.gd`, `data/weapons/*.tres`): `WeaponData` resource (identity, category,
  damage, pellets, range, falloff, spread, fire rate, automatic flag, magazine, starting/max reserve, reload time,
  recoil). Three instances: **Vanguard P9** pistol (handgun, 24 damage, 12 / 48, 0.7 deg spread, 1.4 s reload,
  semi-auto), **Rangeback 12** shotgun (shotgun, 8 pellets x 11 damage, 6 / 24, 4.2 deg spread, 2.2 s reload,
  semi-auto) and **Cougar AR** carbine (carbine, 17 damage, 30 / 90, 1.1 deg spread, 1.9 s reload, automatic).
- **Weapon state** (`scripts/combat/weapon_state.gd`, pure `RefCounted`): per-weapon magazine/reserve, fire cooldown,
  timed reload that transfers missing rounds from reserve only on completion, partial reload with a short reserve,
  `cancel_reload()`, `resupply()`, and the reload-finish epsilon (reload completes at `maxf(time - delta, 0)` within
  1e-6 s, so accumulated small ticks neither double-count rounds nor hang).
- **Ballistics** (`scripts/combat/weapon_ballistics.gd`, pure `RefCounted`): deterministic cone-spread direction
  (uniform over the cone projection, seeded `RandomNumberGenerator`, vertical-forward safe) and linear range damage
  falloff clamped at `min_damage_ratio`.
- **Health pool** (`scripts/combat/health_pool.gd`, pure `RefCounted`): hit points with one-shot `died`, `damaged`,
  `healed`, `health_changed`; damage clamps at zero; dead pools cannot be healed until `reset()`; zero/negative damage
  ignored; `reset()` re-arms `died`.
- **Player combat** (`scripts/combat/player_combat.gd`, `PlayerCombat`, child node `Player/Combat`): gathers aim/shoot/
  reload/weapon switch input, resolves camera-centre hitscan rays against mask 9 (world + npc), applies spread with the
  x0.45 aim multiplier, falloff and per-pellet damage, applies upward/random-horizontal camera recoil, tracks shots
  fired/hit, hit markers, a 0.22 s `ATTACKING` pulse, and publishes `EventBus.gunshot_fired(self, origin, end, hit, 45 m)`.
  Inert while driving or dead (cancels reloads, drops aim); `reset_loadout()` restores the pistol and refills all three
  weapons. Public read-only accessors for HUD, overlay and tests.
- **Player health, death, respawn and aim camera** (`scripts/player/player_controller.gd`): 100 hp via `HealthPool`,
  `damaged`/`died`/`respawned` signals, damage ignored while driving or dead, regeneration 8 hp/s after 4 s without
  damage, death zeroes movement, disables the capsule and hides the model, respawn after 2 s at the start point with
  100 hp, restored collision/visual at the two-tick post-teleport settle, and a fresh loadout. Aiming (on foot, alive)
  blends the camera to a 2.6 m spring arm, 58 deg FOV and a 0.55 m shoulder offset along the camera's yaw-relative
  right vector; `look_at_point()` accounts for the shoulder offset; `add_recoil(pitch, yaw)` feeds shot recoil into
  the camera. Aim movement is capped at 2.6 m/s.
- **Player states** (`scripts/player/player_state_machine.gd`): new `AIMING`, `ATTACKING`, `RELOADING`, `DEAD` states.
  Priority: `DEAD` > `DRIVING` > `RELOADING` > `ATTACKING` > `AIMING` > the existing air/ground locomotion rules.
  `update()` takes the four new flags with default `false`, so existing callers are unchanged.
- **Enemy state machine** (`scripts/combat/enemy_state_machine.gd`, pure `RefCounted`): `PATROL`, `ALERT`, `ATTACK`,
  `RETREAT`, `SEARCH`, `RETURN`; `notify_seen`, `hear_stimulus` (alerts unaware/searching/returning guards, never
  interrupts attack/retreat), `take_damage` (turns unaware guards toward the attacker, restarts the reaction timer in
  alert), timed alert reaction (0.6 s), lost-sight grace (2 s), retreat below 35% health with a 9 s cooldown, search at
  the last known position (4.5 s look-around, 12 s hard cap), return home and resume patrol. Entering `ALERT` emits
  `assistance_requested(position)` once per transition.
- **Enemy controller and scene** (`scripts/ai/enemy_controller.gd`, `scenes/ai/enemy.tscn`): layer 8 `CharacterBody3D`
  with a capsule, placeholder primitive figure and gun. 60 hp; vision 28 m range, 65 deg half-angle cone, 3.5 m close
  awareness, world-only line-of-sight ray; hears gunshots through `EventBus.gunshot_fired` within 40 m; patrols a
  square loop of 2.5 m radius around its home; moves at per-state speeds; fires hitscan shots every 0.95 s after a
  0.5 s reaction delay (9 damage, 1.5 deg spread, 26 m range) against world + player; `receive_hit`/`apply_damage`/
  `receive_assistance`; death disables collision, tips the visual over and emits `died`. Entering `ALERT` emits
  `assistance_requested(last_known_position)`. `set_engagement_enabled()` / `is_engagement_enabled()` gate perception
  and gunshot hearing while the encounter is dormant; `CombatEncounter` relays the assistance request to the others.
- **Combat encounter** (`scripts/combat/combat_encounter.gd`, `CombatEncounter`, group `combat_encounter`): yard centre
  `(-34, 0, 14)`, activation radius 13 m (flat, on-foot player), `DORMANT -> ACTIVE -> CLEARED`. On ready it collects
  its guard children, disables their engagement and connects their signals. `_activate()` enables engagement on every
  survivor first, then sends assistance to all of them. A guard entering `ALERT` while the encounter is dormant wakes
  the encounter (so shooting a dormant guard from outside the radius alerts the whole yard); while active it relays
  assistance among the other guards. Reports `get_status_text()` (`DORMANT`/`ACTIVE`/`CLEARED`), alive/total counts and
  `is_active()` / `is_cleared()`.
- **Combat effects** (`scripts/combat/combat_fx.gd`, `CombatFx`, group `combat_fx`): listens to `EventBus.gunshot_fired`
  and batches short-lived tracer lines (0.09 s lifetime, max 24) into one `ImmediateMesh`; amber for the player, red for
  guards.
- **Test range combat yard** (`scenes/world/test_range.tscn`, `scripts/world/test_range.gd`): west side around
  x -44..-24, z 4..22 with cover crates and a back barrier. `CombatEncounter` holds `GuardA` at `(-29, 0.05, 14)` (seed
  1101), `GuardB` at `(-35, 0.05, 9)` (seed 2203) and `GuardC` at `(-40, 0.05, 19)` (seed 3307); `CombatFx` draws
  tracers. The gateway `(-23, 0.15, 14)` is 11 m from the yard centre and has clear line of sight to all three guards.
- **Input actions** (`project.godot`): `aim` (right mouse button, left trigger axis 4), `shoot` (left mouse button,
  right trigger axis 5), `reload` (R, gamepad button 3), `weapon_next` (Q, wheel down, gamepad button 14),
  `weapon_prev` (wheel up, gamepad button 13).
- **HUD** (`scenes/ui/hud.tscn`, `scripts/ui/hud.gd`, `scripts/ui/crosshair.gd`): on foot shows the weapon panel
  (name, category, magazine / reserve, status `READY` / `RELOADING  x.xS` / `LOW AMMO` / `EMPTY ...` / `EMPTY` / `DOWN`),
  health panel (value and `STABLE` / `HURT` / `INJURED` / `DOWN - RESPAWN x.xS`), the `WEST YARD` encounter line
  (`DORMANT` / `ACTIVE  n/3 HOSTILES` / `CLEARED`), combat controls and a centre `Crosshair` control (ticks that
  tighten when aiming and follow weapon spread, centre dot, red X hit marker, reload progress ring). Driving hides the
  combat widgets and shows the vehicle panel; dead hides the crosshair. Read-only accessors for tests.
- **Debug overlay** (`scripts/ui/debug_overlay.gd`): PLAYER block gains health; new `COMBAT` block (weapon and
  category, ammo, aiming/reloading flags, shots fired/hit), `Yard` status with alive/total count and `Tracers` active
  count.
- **Unit tests**: `test_weapon_state.gd` (14), `test_health_pool.gd` (8), `test_weapon_ballistics.gd` (9) and
  `test_enemy_state_machine.gd` (22); `test_player_state_machine.gd` grew from 13 to 17 tests (AIMING, ATTACKING,
  RELOADING, DEAD priority, combat transitions and default flags). 9 suites, 114 tests total.
- **Integration coverage** (`tests/integration/smoke_flow.gd`, 176 -> 311 checks): on-foot combat HUD and debug
  overlay; aim camera (FOV, spring length, shoulder offset, spread, aim speed, state priority, release restore);
  firing into open space, reload timer/blocked fire/ammo transfer, reload cancel on weapon switch, weapon cycling and
  wrap-around, shotgun shell, automatic carbine fire, HUD/crosshair sync; walking into the yard activates the encounter
  and alerts all three guards; aimed pistol hit deals 24 damage with hit marker and tracer; guards fire back and damage
  the player; clearing all three guards with aimed shots (9 shots, 9 hits) reports `CLEARED`; death, input lockout,
  respawn at the start point with full health and fresh loadout; regeneration delay/rate/cap; dormant-guard engagement
  gating and patrol leash through the vehicle session; and a fresh-session `_run_ambush_wake_check` that shoots a
  dormant guard from 13.4 m (outside the activation radius) and asserts the encounter wakes, all three guards become
  engaged and all three are alerted. Includes a note on the two-frame input rule used by the helper.
- **Visual capture** (`tests/visual/capture_screens.gd`): now 13 shots. After the wrecked-car capture the player exits,
  teleports to the gateway, aims at Guard A, fires one aimed round and stages the yard clear via `apply_damage(999)`,
  writing `10_combat_aiming.png`, `11_combat_firing.png`, `12_combat_cleared.png` and `13_main_menu_after_session.png`.

### Changed

- `project.godot` version `0.3.0`; `export_presets.cfg` Windows product/file version `0.3.0` / `0.3.0.0`; main menu footer
  `PLAYER + VEHICLE + COMBAT PROTOTYPE` and `BUILD 0.3.0`; HUD objective `Milestone 04 - combat encounter (west yard)`
  and footer `v0.3.0 - COMBAT PROTOTYPE`.
- `EventBus` gains `gunshot_fired(shooter, origin, end, hit, loudness)`, emitted by both `PlayerCombat` and
  `EnemyController`, heard by guards (not a world scan) and drawn by `CombatFx`.
- Physics layer 4 (`npc`) is now used: guards are layer 8, mask 3 (world + player); player shots hit mask 9 (world +
  npc); guard shots hit mask 3; guard vision tests world layer 1 only.
- `scenes/player/player.tscn` gains the `Combat` child node; `scenes/world/test_range.tscn` gains the combat yard's
  `CombatEncounter`, guards and `CombatFx`; `tests/test_runner.gd` registers the four new suites.
- Documentation updated to v0.3.0: README, `ARCHITECTURE.md` (new combat section, AI, HUD, input, layers), `TESTING.md`,
  `CHANGELOG.md`; plus refreshed figures in `PERFORMANCE.md`, `BUILD_AND_EXPORT.md`, `ASSET_LICENSES.md`,
  `CODING_STANDARDS.md`.

### Fixed (found during Milestone 04 verification)

- **Over-the-shoulder offset was in the wrong space:** `PlayerController._update_aim_camera()` wrote the 0.55 m offset
  into `CameraPivot.position.x` (the player root's local X). The player root never rotates, so when facing along world
  X the offset became camera depth and the player model stayed centred under the reticle, hiding the target (seen in
  the first capture). The offset is now blended into a scalar and applied as `_base_pivot_position + camera_right *
  offset`, where `camera_right = Vector3(cos(yaw), 0, -sin(yaw))`; `look_at_point()` solves yaw so the offset camera's
  centre ray passes through the requested point.
- **Dormant guards engaged the player across the range:** guard perception ran even while `CombatEncounter` was
  dormant, so during the vehicle capture Guard A left its patrol and chased the player to the parked car (and was in
  `SEARCH` before the yard was ever entered). Guards now start with engagement disabled while dormant; activating the
  encounter enables all survivors before alerting them; a guard entering `ALERT` while dormant activates the encounter.
- **Smoke-test input timing:** under `--fixed-fps 60`, an `Input.action_press` issued after resuming from
  `await physics_frame` is seen by `is_action_pressed` on that tick but by `is_action_just_pressed` only on the next
  physics tick, so semi-auto shots and the respawn wait needed two-frame holds and a landing settle. Test-only changes.

### Verified

- `tools/run_tests.ps1` (+ `-WithVisualCapture` full run, see [TESTING.md](TESTING.md) section 7.1): unit tests **114
  run / 0 failed** (17 + 2 + 14 + 19 + 9 + 14 + 8 + 9 + 22); integration smoke **311 checks / 0 failed**; windowed
  capture wrote **13 PNGs at 1280x720** plus `perf_native.json`. As in v0.2.0, the headless smoke run prints the
  engine's `WARNING: 1 ObjectDB instance was leaked at exit` (one `RefCounted`; also on the v0.2.0 baseline) on stderr,
  and the windowed capture in the full run printed the same warning after `CAPTURE done shots=13`; Godot's own exit
  codes are 0 and the run reports 311 checks, 0 failed.
- Recorded smoke-test combat telemetry: aim spread 0.70 -> 0.32 deg, FOV 58.7, shoulder lateral 0.52 m / depth 0.00 m,
  aim speed 2.60 m/s; first aimed pistol hit 60 -> 36 hp; guards' return fire brought the player to 82 hp before the
  first kill and 73 hp by the end; all 9 pistol combat shots hit; health regenerated 60 -> 100 at the recorded delay
  and rate; ambush wake at 13.4 m enabled engagement for 3/3 guards and alerted 3/3.
- All 13 capture images inspected; the three new combat shots show the over-the-shoulder aim view with Guard A under
  the reticle (12 / 48, `ACTIVE 3/3`), the firing frame with the hit marker (11 / 48), and the cleared yard
  (`CLEARED`).
- Native performance samples while driving (four runs on the same tree, RTX 2060 SUPER, 1280x720, vsync off):
  707-1208 fps (three runs read 1067-1208; the stored final JSON sample reads 707 fps and is treated as an outlier),
  146-148 draw calls, 6,662-6,686 primitives, 334 nodes, 439-441 objects, 80.0-80.4 MB static memory, 31.1-47.4 MB
  video memory, 1.278-3.239 ms process time, 0.387-0.847 ms physics time (see [PERFORMANCE.md](PERFORMANCE.md)).
- Windows release export rebuilt at v0.3.0 (104,642,392 bytes, exit 0) and launched: window title `Project Outlaw`,
  responding; gameplay inside the exported exe was not exercised by a person (see
  [BUILD_AND_EXPORT.md](BUILD_AND_EXPORT.md)).

### Known limitations

- One enemy archetype (yard guard) with fixed stats; no squads, reinforcements, sniper/melee enemies, NPCs outside the
  yard, or navigation mesh/pathfinding (guards walk straight toward targets and rely on the yard layout being open).
- No melee attack, no dedicated cover system (crates are static geometry; `RETREAT` backs away from the player rather
  than picking cover), no crouch, swim or injured states, no animation, and no weapon/guard audio.
- Gunfire does not damage vehicles, and guards do not target vehicles or a driving player; the player cannot fire while
  driving or dead. Guards do not shoot while moving unless in `ATTACK` within range, and their shots are hitscan with a
  fixed 1.5 deg spread.
- Ammo is only replenished by respawning (`reset_loadout()`); there are no pickups, crates or resupply points.
- Weapon switching is a three-slot cycle (`pistol -> shotgun -> carbine`); there is no inventory UI, attachment system
  or per-weapon model.
- The combat HUD is still placeholder text and vector drawing; no damage vignette, hit direction indicator, kill feed
  or mission logic beyond the yard's `DORMANT` / `ACTIVE` / `CLEARED` status.

## [0.2.0] - 2026-12-30

Milestone 03: native-PC vehicle driving prototype. One data-driven arcade sedan (the "Vantage S4") can be entered,
driven, damaged and wrecked in the Test Range, and a second sedan drives a looping traffic route with pedestrian-obstacle
stopping. Also includes the platform direction change made after v0.1.0.

### Changed

- **Platform direction (2026-12-29): native PC (Windows x86_64) only.** The browser-first approach and the web export
  are retired from active development, acceptance criteria and testing. This supersedes the browser-first/browser
  delivery parts of the GDD/TDD and master prompt for future work. The v0.1.0 Web preset, the inline web loading
  fallback in `Main`, `tools/serve_web.mjs` and related web code remain in the repository as **unmaintained legacy**
  until a deliberate cleanup removes them.
- `tools/export_builds.ps1` now defaults to `-Target windows` (previously `all`). `-Target web` and `-Target all` still
  work for legacy web builds but are no longer part of acceptance testing.
- Main menu tagline/hint (`scenes/ui/main_menu.tscn`) and the project description (`project.godot`) now describe a
  native PC prototype instead of a browser-first one. The hint mentions the native pause/release-mouse keys. The footer
  reads `BUILD 0.2.0 ... PLAYER + VEHICLE PROTOTYPE` (version read from `project.godot`).
- Documentation updated to the native-PC-only direction: README, `ARCHITECTURE.md`, `BUILD_AND_EXPORT.md`,
  `TESTING.md`, `CODING_STANDARDS.md`, `PERFORMANCE.md`, `ASSET_LICENSES.md`. v0.1.0 web measurements and browser
  checks are retained as historical records.
- GitHub repository `INDUSFALCON/OUTLAW` connected as `origin` and used as the project's remote.
- `project.godot`: version `0.2.0`; three new input actions - `interact` (E / gamepad button 2), `handbrake`
  (Space / gamepad button 0) and `reset_vehicle` (R / gamepad button 12).
- Player (`scripts/player/player_controller.gd`, `scripts/player/player_state_machine.gd`): new `DRIVING` state, vehicle
  enter/exit flow, camera hand-off to/from the vehicle chase camera, and capsule collision re-enabled two physics ticks
  after exiting (enabling it earlier registered the capsule at the driver seat inside the chassis and launched the car).
- HUD (`scenes/ui/hud.tscn`, `scripts/ui/hud.gd`): now a scripted read-only view with on-foot / driving modes, a
  vehicle panel (name, km/h, gear, engine and body bars, status) and a bottom-centre `[E]  Enter ...` prompt.
- `DebugOverlay` adds a `VEHICLE` block (speed, gear, health, status, wheels in contact, steer angle, handbrake) while
  the player is driving.
- `tests/unit/test_player_state_machine.gd` extended for the `DRIVING` state; `tests/visual/capture_screens.gd` now
  produces 10 shots.

### Added

- **Vehicle data** (`scripts/vehicle/vehicle_data.gd`, `data/vehicles/sedan.tres`): `VehicleData` resource holding all
  handling, wheel/suspension, grip and durability tuning for one archetype. The "Vantage S4" sedan data is the single
  source of truth for the prototype car.
- **Vehicle scene** (`scenes/vehicles/sedan.tscn`): `VehicleBody3D` with a 2.0 x 0.8 x 4.4 m chassis box, four
  `VehicleWheel3D`s (front steering, rear traction), a placeholder body built from Godot primitives, and a `ChaseCamera`
  rig (`SpringArm3D` 6.2 m, FOV 72, world-mask collision).
- **Vehicle controller** (`scripts/vehicle/vehicle_controller.gd`, `class_name VehicleController`): arcade driving on
  Godot's native `VehicleBody3D` from keyboard/gamepad input, parking brake when empty, autopilot hook, collision damage
  capture via `_integrate_forces`, enter/exit driver lifecycle, reset-upright, interaction range test and telemetry
  accessors. All wheel forces are pushed per wheel so front/rear brakes and rear grip can differ; speed-sensitive
  steering, drive-force falloff, handbrake (locked rear wheels + reduced rear grip) and service braking.
- **Vehicle damage** (`scripts/vehicle/vehicle_damage.gd`, `class_name VehicleDamage`, pure `RefCounted`): impact
  threshold, body damage scaling with a frontal bonus, engine damage scaled by how frontal the hit is, one-shot
  `engine_disabled` / `wrecked` signals, `repair()`, status strings `DRIVABLE` / `ENGINE DEAD` / `WRECKED`.
- **Vehicle exit** (`scripts/vehicle/vehicle_exit.gd`, `class_name VehicleExit`, pure `RefCounted`): ordered exit
  candidates (driver door, passenger door, rear, front, roof fallback) in vehicle space.
- **Traffic path follower** (`scripts/vehicle/traffic_path_follower.gd`, `class_name TrafficPathFollower`, pure
  `RefCounted`): nearest-waypoint configuration, pure-pursuit-style heading steering, corner and heading-error
  slowdown, loop/non-loop paths, and obstacle stop/resume hysteresis with a speed-aware stop window
  (`STOP_DISTANCE + v^2 / (2 * COMFORT_DECELERATION)`, `COMFORT_DECELERATION = 6.0`).
- **Vehicle chase camera** (`scripts/vehicle/vehicle_camera.gd`, `class_name VehicleCamera`): top-level collision-aware
  chase camera; smooths position/heading, mouse/right-stick orbit with pitch clamp, recentres behind the vehicle after
  1.1 s without look input while moving, snaps on activation, only the active vehicle's camera is current.
- **Test range vehicles** (`scenes/world/test_range.tscn`, `scripts/world/test_range.gd`): `ParkedVehicle` at
  `(-5, 0.03, 10.5)`; `TrafficVehicle` (not enterable, autopilot, cruise 8 m/s) on a looping octagon on the east side of
  the range (x 25..46, z -40..40) so it never crosses the central test corridor or vehicle lanes.
  `scripts/world/test_range.gd` documents that layout in its header.
- **Unit tests**: `tests/unit/test_vehicle_damage.gd` (14), `tests/unit/test_traffic_path_follower.gd` (19) and
  `tests/unit/test_vehicle_exit.gd` (9); registered in `tests/test_runner.gd`.
- **Integration coverage** (`tests/integration/smoke_flow.gd`, 48 -> 176 checks): traffic motion, pedestrian obstacle
  stop and resume; vehicle prompt, enter, seat anchor, chase camera, HUD, acceleration, steering, brake/reverse, exit
  and re-entry, pause while driving, flip and reset upright (plus reset while upright), handbrake, high-speed wall crash
  and wrecked-car HUD/telemetry/exit/refusal, and moving traffic colliding with a stationary car.
- **Visual capture** (`tests/visual/capture_screens.gd`): shots 05-09 added (enter prompt, driving HUD, debug overlay
  while driving, pause while driving, wrecked vehicle after crashing into the far wall); performance is sampled while
  driving.

### Fixed (found during Milestone 03 verification)

- **Exit launch:** enabling the player capsule in `_finish_exit()` collided with the chassis at the driver seat and
  launched the car (`velocity (-16.1, -15.5, 1.0)`); exit placement capsule lifted to `EXIT_CAPSULE_CENTER_Y = 1.12`
  and the capsule is re-enabled two physics ticks after exit.
- **Reset reverted:** writing `global_transform` from input handling was undone by the physics server, so
  `reset_upright()` now requests a teleport applied inside `_integrate_forces`.
- **Autopilot never braked:** the controller ignored the follower's `brake` flag and only dropped throttle; autopilot
  now applies a real service brake (`engine_force = 0`, `brake_pedal = 1`).
- **Traffic could not stop from cruise speed:** obstacle window was a fixed 5 m; it is now speed-aware, so the car
  comes to rest at the ~5 m gap (observed gap 6.07 m, speed 0.02 m/s at the stop check) instead of hitting the
  pedestrian. Obstacle ray also sets `hit_from_inside = true`.
- **Traffic loop crossed the test lanes:** moved to the east-side octagon (see above).

### Verified

- `tools/run_tests.ps1 -WithVisualCapture`: unit tests **57 run / 0 failed** (13 + 2 + 14 + 19 + 9); integration smoke
  **176 checks / 0 failed**; windowed capture wrote 10 PNGs at 1280x720 and `perf_native.json`; exit code 0.
  Recorded integration telemetry: acceleration 13.18 m/s (47.5 km/h) and 13.67 m in 2 s (HUD 48 km/h, gear D); steering
  yaw 0.00 -> -0.35 with `velocity.x = 5.74`; brake/reverse 13.18 -> 11.26 (0.25 s) -> 9.11 (0.5 s) -> -2.38 m/s
  (gear R); handbrake 18.31 -> 13.46 m/s in 0.75 s; crash delta-v 26.86 m/s, single damage event body 176.21 /
  engine 192.22, wrecked at (-4.99, -0.23, -52.83); traffic collision parked moved 0.95 m, traffic 8.41 -> 1.19 m/s
  (traffic undamaged, parked car 0/0 after the rear-end hit).
- All 10 capture images inspected (menu, loading, spawn, moving jump, enter prompt, driving HUD, debug overlay while
  driving, pause while driving, wrecked vehicle HUD, menu after session).
- Native performance samples while driving (RTX 2060 SUPER, 1280x720, vsync off, two capture runs): 1191-1226 fps,
  146 draw calls, 6,686 primitives, 451 objects, 259 nodes, process 1.254-1.287 ms, physics 0.259-0.367 ms, static
  memory 77.1 MB, video memory 32.1-50.4 MB (see [PERFORMANCE.md](PERFORMANCE.md)).
- Windows release export rebuilt at v0.2.0 (104,577,864 bytes, exit 0) and launched: main menu rendered with
  `BUILD 0.2.0 ... PLAYER + VEHICLE PROTOTYPE`; clicking Play loaded the Test Range with HUD and parked Vantage S4;
  the process was then closed. Driving inside the exported executable was not exercised by a person (see
  [BUILD_AND_EXPORT.md](BUILD_AND_EXPORT.md)).

### Known limitations

- One placeholder sedan archetype, one traffic car on a hand-authored loop. No lane network, traffic lights, other
  traffic vehicles, AI pedestrians or NPC drivers; the traffic driver is implicit (empty vehicle + autopilot).
- Traffic obeys the follower + obstacle ray only; it does not route around obstacles and never reverses.
- Vehicle-body primitive visual only: no rotating wheel meshes, no lights, no audio, no engine/tyre effects, no
  detachable panels, no deformation. Wrecked cars simply stop driving.
- Vehicle damage is a simple two-pool model; a hard rear-end hit from the 8 m/s traffic car wrecks a parked sedan
  (observed, not tuned). There is no vehicle-to-player damage, no vehicle explosion, no repair interaction.
- Vehicle physics values were tuned against the test range and verified by automated checks; real human
  keyboard/gamepad feel (including the handbrake slide and chase camera) has not been verified by a person yet.
- Low-end target hardware performance, physical gamepad, and the exported build's driving flow were not manually
  exercised in this milestone (see [TESTING.md](TESTING.md)).

## [0.1.0] - 2026-12-29

First milestone: technical foundation (Milestone 01) and the core of the player controller (Milestone 02).
The project is runnable from source, exports to Web and Windows Desktop (the web export has since been retired; see
Unreleased), and is covered by automated checks.

### Added

- **Project configuration** (`project.godot`): Godot 4.8-stable, GDScript, `gl_compatibility` renderer, 1920x1080 viewport
  with 1280x720 window override, `canvas_items` stretch + `expand`, S3TC/BPTC import, 2048 shadow atlases, version `0.1.0`.
- **Input map**: `move_forward/back/left/right` (WASD, arrows, left stick), `jump` (Space, bottom face button),
  `sprint` (Shift, right shoulder), `pause` (Esc, P, Start), `toggle_debug_overlay` (F3, Back/Select),
  `camera_left/right/up/down` (right stick).
- **Physics layers**: `world`, `player`, `interactable`, `npc`, `vehicle`, `hitbox`, `trigger`, `prop`.
- **Autoloads**: `GameManager` (application state, web flag, pointer-capture policy, `state_changed` signal) and
  `EventBus` (`player_spawned`, `player_removed`, `game_paused`).
- **Application shell** (`scenes/application/main.tscn`, `scripts/application/main.gd`): main menu -> loading screen ->
  gameplay -> pause -> resume / quit to menu, with world swapping under `WorldRoot`.
- **Loading system**: threaded background loading polled from `_process()` on native builds; inline loading path for
  single-threaded web builds; loading progress and error fallback back to the main menu.
- **UI scenes** (`scenes/ui/`): main menu (Quit hidden on web), loading screen, pause menu, HUD, and an F3 performance
  overlay (FPS, frame ms, physics ms, draw calls, primitives, objects, nodes, memory, renderer, plus player telemetry).
- **Test range** (`scenes/world/test_range.tscn`, `scripts/world/test_range.gd`): environment with procedural sky and one
  shadowed directional light; 110 m ground using `assets/environment/materials/ground_grid.gdshader`; walls, crate
  steps, raised platform and ramp, pillars for camera collision, crate cluster, and barriers generated from a
  declarative `BOXES` table.
- **Third-person player** (`scenes/player/player.tscn`, `scripts/player/player_controller.gd`,
  `scripts/player/player_state_machine.gd`): camera-relative locomotion (walk 4.5 m/s, sprint 7.5 m/s, jump 7.0 m/s,
  gravity 22 m/s^2, acceleration/braking), `SpringArm3D` collision camera (4.6 m, FOV 70, pitch clamp -68..+24 degrees),
  mouse look while pointer-locked, gamepad look, click-to-recapture in browsers, placeholder figure built from
  primitives, pure locomotion state machine (`IDLE`, `MOVING`, `SPRINTING`, `JUMPING`, `FALLING`).
- **Export presets** (`export_presets.cfg`): `Web` (single-threaded, no GDExtension, adaptive canvas) and
  `Windows Desktop` (x86_64, embedded PCK).
- **Tools**: `tools/run_tests.ps1`, `tools/export_builds.ps1` (release/debug, Web/Windows, `-Clean`), and
  `tools/serve_web.mjs` (zero-dependency static server with correct wasm MIME type).
- **Tests**: zero-dependency unit runner and suites (`tests/unit/`, 12 tests), windowed visual capture
  (`tests/visual/`), and a headless integration smoke test of the real main scene (`tests/integration/`, 48 checks).
- **Documentation**: `README.md`, `docs/ARCHITECTURE.md`, `docs/BUILD_AND_EXPORT.md`, `docs/TESTING.md`,
  `docs/CODING_STANDARDS.md`, `docs/PERFORMANCE.md`, `docs/ASSET_LICENSES.md`, this changelog.
- **Repository hygiene**: `.gitignore` (Godot cache, exports, artifacts, logs), `.gitattributes` (LF normalization,
  binary markers), `.gdignore` markers for `exports/` and `artifacts/`, placeholder folder structure per GDD/TDD
  section 14.2.

### Fixed

- **Single-threaded web play flow:** `Main._process()` used to poll the threaded loader even while the inline web loader
  was running, which reports `THREAD_LOAD_INVALID_RESOURCE` and sent the game into its failure path. Loading is now
  gated by `_threaded_load_active` (only set for real threaded requests) and `_on_play_pressed()` picks the inline path
  when `GameManager.is_web and not OS.has_feature("threads")`. Covered by the inline-loader checks in the smoke test.
- **Smoke test under `--fixed-fps`:** threaded loading completes in wall-clock time, so the test now waits on a
  wall-clock deadline (`_wait_until_real`) instead of frame counts.
- Removed a duplicate `check_false` definition in `tests/unit/test_game_manager.gd`.

### Verified

- `tools/run_tests.ps1`: unit tests 12 run / 0 failed; integration smoke test 48 checks / 0 failed; exit code 0.
- Visual capture: 7 screenshots at 1280x720 produced and inspected; native performance JSON recorded (see
  [PERFORMANCE.md](PERFORMANCE.md)).
- Release exports built with `tools/export_builds.ps1`; Windows executable launched and played from the menu into the
  test range; web build served and played in a Chromium-based browser (menu, loading, gameplay, keyboard movement,
  F3 overlay, pause/resume).
- Debug exports produced successfully with `tools/export_builds.ps1 -Mode debug` for both presets (exported only, not
  launched; outputs deleted afterwards).

### Known limitations

- Placeholder capsule/primitive character, no animation rig, no audio, no save system, no settings menu, no launcher.
- No vehicles, combat, AI, missions, traffic, interiors, world streaming or multiplayer yet.
- Web pointer lock and mouse-look were not verifiable in the embedded test browser and still need a manual check in a
  normal browser tab; `Esc`-to-pause may require a second press when the browser consumes the first one to release
  pointer lock (`P` always pauses).
- Performance has only been measured on the development machine, not on the GDD/TDD target low-end hardware.
- Debug export builds were not launched, and physical gamepad input was not exercised in this version.
- Headless runs that use threaded loading print Godot's `1 ObjectDB instance was leaked at exit` warning (engine-level
  for this usage; exit code unaffected).
