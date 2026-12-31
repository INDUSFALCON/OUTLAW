# Testing

What is tested, how to run it, what was verified, and what still needs a human on native Windows.

> **Platform direction (2026-12-29): native PC only.** Windows x86_64 is the only supported target. The web checks from
> v0.1.0 are kept below as a historical record only; the web export is legacy and unmaintained.
>
> **Current status: v0.3.0** (Milestone 04, combat prototype). Figures in sections 3-5 and 7.1 describe the v0.3.0
> tree; numbers from earlier milestones are noted only where they help show growth or as a historical record.

## 1. Test layers

| Layer | Location | Runs in | What it proves |
| --- | --- | --- | --- |
| Unit tests | `tests/unit/*.gd` via `tests/test_runner.gd` | Godot `--headless` script (a few seconds) | Pure logic: state transitions, signal rules, GameManager state machine, vehicle damage rules, traffic path/obstacle follower, vehicle exit selection, weapon ammo/reload rules, health pool, spread/falloff ballistics, enemy state machine |
| Integration smoke test | `tests/integration/smoke_flow.tscn` + `.gd` | Godot `--headless --fixed-fps 60` (roughly 10-15 seconds) | The real `main.tscn` boots and the whole menu -> loading -> gameplay -> pause -> quit flow works, plus real physics locomotion, traffic autopilot/obstacle stop, vehicle enter/drive/steer/brake/reverse/handbrake/reset/exit, crash damage and wrecking, a traffic-vs-parked collision, on-foot combat (aim, fire, reload, weapon switch, yard activation/clear, damage, death/respawn/regeneration, dormant-guard wake), and both loading paths |
| Visual capture | `tests/visual/capture_screens.tscn` + `.gd` | Windowed desktop session (under a minute) | Every screen renders correctly; saves 13 PNGs and `perf_native.json` to `artifacts/screenshots/` |
| Manual PC QA | Checklist in section 6 | Source run and the exported `ProjectOutlaw.exe` | Real keyboard/mouse feel, pointer capture, driving and combat feel, real Windows build behaviour, visuals |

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

## 3. Unit test coverage (114 tests, 9 suites)

`tests/unit/test_player_state_machine.gd` (17 tests):

- starts in `IDLE` with `previous_state == IDLE`
- ground + input -> `MOVING`
- sprint requires move input (`sprint` alone stays `IDLE`)
- releasing input on the ground -> `IDLE`
- airborne with upward velocity -> `JUMPING` regardless of input
- airborne with zero vertical velocity counts as `FALLING`
- descending airborne -> `FALLING`
- landing with input + sprint -> `SPRINTING`, then idle
- `state_changed` fires only on real transitions and carries correct previous/current values
- `state_to_name()` returns stable uppercase names for all ten states (`IDLE`, `MOVING`, `SPRINTING`, `JUMPING`,
  `FALLING`, `DRIVING`, `AIMING`, `ATTACKING`, `RELOADING`, `DEAD`)
- `in_vehicle = true` always reports `DRIVING`, regardless of floor, input or vertical velocity
- entering and leaving a vehicle emits `DRIVING` transitions, and leaving while airborne/grounded lands in the right
  ground or air state
- aiming overrides ground locomotion and airborne states
- combat flag priority: `DEAD` > `DRIVING` > `RELOADING` > `ATTACKING` > `AIMING`
- combat state transitions emit the expected `state_changed` sequence (`IDLE -> AIMING -> ATTACKING -> RELOADING ->
  DEAD -> IDLE`)
- the four combat flags default to `false`, so legacy callers of `update()` are unchanged

`tests/unit/test_game_manager.gd` (2 tests):

- initial state is `BOOT`, not in gameplay
- `set_state()` emits `state_changed(previous, current)` only on real transitions; `is_in_gameplay()` is true only in
  `PLAYING` / `PAUSED`

`tests/unit/test_vehicle_damage.gd` (14 tests):

- starts full and `DRIVABLE`; defaults work when no `VehicleData` is supplied
- impacts at or below `impact_threshold` do no damage
- a side impact damages body only; a frontal impact adds the frontal body bonus and engine damage; a partial frontal
  hit scales both channels; `frontal_ratio` is clamped to 0..1
- `damaged` and `health_changed` carry the expected payloads
- engine can be disabled before the body is wrecked; a second impact wrecks without repeating `engine_disabled`
- a massive impact and further hits fire each of `engine_disabled` / `wrecked` once
- `repair()` restores health and re-arms the one-shot signals
- custom `body_damage_scale` / `engine_damage_scale` are respected; zero max health yields zero ratios

`tests/unit/test_traffic_path_follower.gd` (19 tests):

- empty path produces no motion; `configure()` picks the nearest waypoint, advances when starting inside one, keeps a
  non-loop path on its last waypoint, clamps cruise speed to at least 1 m/s and resets flags
- steering: left target steers left, right target steers right, straight-ahead target steers zero, magnitude scales with
  heading error
- throttle maps speed error on a straight; corner slowdown brakes near a turn, straight waypoints do not slow down, a
  full reversal slows to the minimum, and large heading errors reduce desired speed
- obstacle stop/resume hysteresis (including the speed-aware stop window): stops for an obstacle, resumes only past the
  wider resume distance, and still steers toward the waypoint while stopped
- loop paths advance and wrap without finishing; non-loop paths and single-waypoint paths finish at the last waypoint

`tests/unit/test_vehicle_exit.gd` (9 tests):

- candidates are in priority order: driver door, passenger door, rear, front, roof
- identity positions match the door / rear / front / roof offsets
- candidates follow vehicle rotation and translation
- `pick()` chooses the driver side when clear, skips blocked candidates in order, falls back to the roof when everything
  is blocked, and tests candidates in world space
- custom margin only moves the ground candidates; default margin and zero extents behave correctly

`tests/unit/test_weapon_state.gd` (14 tests):

- `configure()` fills the magazine and clamps the starting reserve to the maximum; an empty constructor is inert
- firing consumes one round and respects the fire cooldown; tick ignores non-positive deltas
- dry fire on an empty magazine; cannot fire while reloading
- reload takes the full duration and moves missing rounds from reserve only on completion; small accumulated ticks
  neither double-count rounds nor hang the timer
- reload fails with a full magazine or an empty reserve; a partial reload loads only the available reserve
- `cancel_reload()` keeps ammo and restores firing; `resupply()` restores the full loadout and cancels a reload
- a zero reload time completes immediately

`tests/unit/test_health_pool.gd` (8 tests):

- starts full and alive; defaults and a zero maximum behave correctly
- damage reduces health and returns the amount applied; zero and negative damage are ignored
- `died` fires exactly once; a dead pool cannot be healed until `reset()`
- healing clamps to the maximum and returns the amount applied
- `reset()` re-arms `died`

`tests/unit/test_weapon_ballistics.gd` (9 tests):

- damage is full inside the falloff start distance and falls off linearly to the minimum ratio; invalid falloff ranges
  clamp after the start distance; null data deals zero
- zero spread returns the forward direction; a degenerate forward falls back to the forward axis
- spread directions stay inside the cone and are unit length; spread is deterministic per seed; vertical forward works

`tests/unit/test_enemy_state_machine.gd` (22 tests):

- starts in `PATROL` with stable state names; patrol stays unaware without sight and ignores targets beyond attack range
- sight within range enters `ALERT` and requests assistance; `ALERT` waits for the reaction delay, then attacks if the
  target is still visible, or searches if the target is lost
- `ATTACK` does not retreat above the health threshold; at low health it retreats (with cooldown), then returns or
  searches; `RETREAT` without sight falls to `SEARCH`
- lost sight in `ATTACK` goes through the grace timer to `SEARCH`; the timer resets when the target reappears
- `SEARCH` re-attacks a visible target; it looks around at the last known position then returns; it times out even if
  it never arrives
- `RETURN` resumes patrol, or re-alerts on sight and goes through `ALERT`
- hearing a stimulus alerts only unaware states (patrol/search/return) and never interrupts attack or retreat
- taking damage from patrol turns the guard toward the attacker; taking damage in alert restarts the reaction timer;
  damage without a source keeps the last known position

## 4. Integration smoke test coverage (311 checks)

`tests/integration/smoke_flow.gd` instantiates the real `main.tscn` inside a test root and drives it without a window.
Checks are grouped by phase:

1. **Boot and application flow.** `rendering/renderer/rendering_method == "gl_compatibility"`; boots into `MAIN_MENU`
   with menu visible, loading + HUD hidden; pressing Play enters `LOADING` and shows the loading screen; the threaded
   load finishes in real time (wall-clock wait helper) and enters `PLAYING` with loading hidden and HUD visible; world
   root holds exactly one world which is `PROCESS_MODE_PAUSABLE`; the player is in group `player`, spawns at
   `(0, 0.05, 16)` (within 0.5 m), lands on the floor and starts `IDLE`.
2. **Traffic vehicle.** `TrafficVehicle` exists, is in group `vehicles`, is not enterable (`enterable = false`,
   `can_enter() = false`) and starts on autopilot; it accelerates along its route (6.68 m/s at the sample), covers
   ground (3.27 m in one second), stays upright on all four wheels, and is never offered as an enter target or an
   interact prompt near its lane. A pedestrian (the player) standing in its path makes it brake to a stop with a safe
   gap (6.07 m, speed 0.02 m/s), hold still while blocked, and not touch or push the pedestrian; once the pedestrian
   steps aside the traffic resumes, reaches its next waypoint (index 0 -> 1), stays upright through the corner and
   remains undamaged after the stop/go cycle.
3. **Player locomotion.** Walking, releasing to idle, sprinting (7.50 m/s), and jumping/landing all behave as in
   v0.1.0 (states, speeds and directions asserted).
4. **Pause and debug overlay.** Pause via the real `pause` action freezes the tree and the player; resuming unfreezes;
   F3 toggles the overlay and its label shows live `FPS` and `PLAYER` telemetry.
5. **Vehicle interaction and driving.** `ParkedVehicle` exists, is enterable, starts empty on the parking brake, uses
   the sedan `VehicleData` with four wheels, rests upright at `(-5.00, 10.50)` and is undamaged. The HUD starts on
   foot with no vehicle panel; standing beside the car makes the player detect it and the HUD shows
   `[E]  Enter Vantage S4`, on-foot controls and an enter hint. Pressing `interact`:
   - enters the car: the vehicle registers the player as driver, `driver_entered` fires once, the player state becomes
     `DRIVING`, the player model is hidden and the capsule collision disabled, the player rides the seat anchor, the
     vehicle chase camera becomes active and current (viewport renders through it, sitting behind and above the car),
     and the on-foot camera is released;
   - the HUD switches to driving mode with the vehicle panel, hides the prompt, shows the vehicle name, `DRIVABLE`,
     0 km/h in neutral (`N`), the driving controls and an exit hint.
   Driving checks (recorded INFO telemetry in brackets):
   - **Acceleration:** 2 s of throttle exceeds 9 m/s and drives along -Z [13.18 m/s = 47.5 km/h, 13.67 m]; gear reads
     `D`; the car stays upright on four wheels with no damage; HUD speed tracks the car (48 km/h) and gear updates to `D`.
   - **Steering:** holding right turns the car clockwise [yaw 0.00 -> -0.35] and carries it toward +X [velocity.x 5.74];
     it stays upright, wheels remain in contact (4) and no damage occurs.
   - **Brake and reverse:** from 13.18 m/s, holding brake slows the car while still rolling forward [11.26 at 0.25 s,
     9.11 m/s at 0.5 s]; continuing to hold at low speed selects reverse [-2.38 m/s], gear and HUD gear read `R`, no
     damage occurs.
   - **Exit and re-entry:** pressing `interact` exits: `driver_exited` fires once and the seat is empty, the player
     leaves `DRIVING` (state `IDLE`), lands on the floor at the driver-side door, the model becomes visible again,
     collision is re-enabled, the on-foot camera is restored and the chase camera released; the car stays enterable
     and undamaged. The HUD returns to on foot and shows the re-entry prompt with vehicle panel hidden and on-foot
     controls restored. Pressing `interact` again re-enters the intact car (`driver_entered` again, chase camera
     returns).
   - **Pause while driving:** `pause` freezes the vehicle, `pause` again resumes driving.
   - **Flip and reset:** rolling the car onto its roof causes no collision damage; `reset_vehicle` fires
     `reset_performed`, restores the car upright on all four wheels at `y -0.30`, neither repairs nor damages it and
     keeps the player seated. Resetting an upright moving car also fires `reset_performed` and stops it in place
     (6.91 -> 0.01 m/s).
   - **Handbrake:** holding `handbrake` engages the handbrake (counts as braking) and sheds speed quickly
     [18.31 -> 13.46 m/s in 0.75 s]; the car stays upright.
   - **Crash and wreck:** at high speed the car hits the far wall, wrecks, has a dead engine and `WRECKED` status;
     `engine_failed` and `vehicle_wrecked` fire once; a single impact event is recorded [delta-v 26.86 m/s; body
     176.21, engine 192.22; wrecked at (-4.99, -0.23, -52.83)]. Throttle held afterwards cannot move the car; the HUD
     keeps the vehicle panel showing `WRECKED`, 0 km/h, gear `N` and 0% health bars. The wreck refuses a new driver,
     the debug overlay still renders vehicle telemetry, and `interact` exits the wreck (player lands beside it, model
     and collision restored, on-foot camera back, HUD hides prompt and panel and does not offer the wreck as an enter
     target; pressing `interact` again cannot re-enter).
6. **Moving traffic collides with a stationary car.** The traffic car is moving along a straight when it hits the
   parked car placed across its path; the traffic car slows (8.41 -> 1.19 m/s, stopped flag true), stays upright, and
   the stationary car is pushed a plausible distance (0.95 m). Recorded INFO: traffic stays at engine/body 100/100,
   the parked car ends at 0/0 after the rear-end hit (observed, not tuned; see Known limitations).
7. **On-foot combat** (`_run_combat_checks`). Checks that the player has `PlayerCombat`, the test range has a
   `CombatEncounter`, `CombatFx` and the HUD has a `Crosshair`.
   - **Dormant yard and starting loadout:** the yard holds 3 guards, all alive at 60 hp, in `PATROL` and unaware; the
     encounter is `DORMANT` with 3 alive. The guards' engagement is disabled and they stayed on their patrol loops
     (within 4 m of home) through the vehicle session, never chasing the player to the parked car. The player carries
     three weapons starting with the **Vanguard P9** handgun, loaded 12 / 48, and starts at 100 / 100 health.
   - **HUD and debug overlay:** on foot the HUD shows the weapon panel, health panel and crosshair, the combat controls
     (aim/fire and reload/switch), `Vanguard P9` / `handgun`, `12` / `/ 48` with status `READY`, `100 / 100` health, and
     an encounter line containing `DORMANT`; the crosshair is neutral (not aiming, no hit marker). The debug overlay
     contains `COMBAT`, the weapon and ammo, `Yard`, and `DORMANT`.
   - **Quiet corner (south-west, away from the yard):** the encounter stays `DORMANT`. Holding aim puts the player in
     `AIMING`, tightens spread 0.70 -> 0.32 deg, narrows FOV to 58.7, pulls the spring arm to 2.72 m, offsets the
     camera laterally by ~0.52 m with ~0.00 m depth (shoulder offset), and switches the HUD crosshair to aiming.
     Aiming keeps priority while moving and sprinting; aim movement stays capped at 2.60 m/s while still moving.
     Releasing aim returns to `IDLE`, restores the follow camera (FOV 69.7, spring 4.55, shoulder offset back under
     0.05 m), hip-fire spread and the neutral crosshair. Tapping fire spends one pistol round (11 / 48), registers no
     hit in empty space, spawns a tracer and puts the player in `ATTACKING` during the attack pulse; distant gunfire
     does not alert the guards. `R` starts a 1.4 s reload and enters `RELOADING`; the HUD status begins `RELOADING`
     and the crosshair shows its reload ring; trigger pulls are ignored during the reload; the reload finishes at
     12 / 47, returns to `IDLE` with HUD `READY`. A second shot leaves 11 / 47; a reload started next is cancelled by
     switching weapons, leaving the pistol at 11 / 47. `weapon_next` switches to the **Rangeback 12** shotgun (6 / 24)
     with HUD sync; one shell is fired per trigger pull (5 / 24, no hits). `weapon_prev` returns to the pistol and its
     reload completes at 12 / 46. `weapon_prev` from the first slot wraps to the **Cougar AR** carbine (30 / 90) with
     HUD sync; holding fire fires multiple rounds (5 shots in 0.5 s), ammo drops by one per shot and the HUD tracks it.
     `weapon_next` from the last slot wraps to the pistol, which keeps its 12 / 46 loadout. No weapon-test shot hit
     anything and the guards are still patrolling at 60 hp with the yard still dormant.
   - **Yard activation, firefight and clear:** teleporting to the gateway `(-23, 0.15, 14)` activates the encounter
     (`ACTIVE`, 3/3 alerted, HUD `ACTIVE` and `3/3`, HUD encounter line includes `ACTIVE`). Guards are ordered A, B, C
     with ids `guard_a`/`guard_b`/`guard_c` and display name `Yard Guard A`; the gateway has a clear line of sight to
     Guard A. One aimed pistol shot hits Guard A: ammo 11 / 46, 24 damage at close range (60 -> 36 hp), hit marker and
     tracer, `ATTACKING` state, HUD 11 / 46 and hit marker. Alerted guards fire back (2 enemy shots recorded in the
     final run) and damage the player (health 82); HUD health drops and reads `HURT`/`INJURED`. Clearing all three
     guards with aimed pistol shots (repositioning when cover blocks the line of fire) leaves all three dead, the
     encounter `CLEARED` with 0 alive and inactive, the HUD line containing `CLEARED`, and all 9 combat shots hit. The
     cleared encounter stays cleared.
   - **Death, respawn and health regeneration:** the shotgun is equipped, then lethal damage kills the player (`DEAD`,
     0 hp): HUD shows `0 / 100`, a `DOWN ... RESPAWN` countdown, the weapon status `DOWN`, and hides the crosshair
     while keeping the health panel; the dead player ignores movement input and cannot fire or spend ammo. After the
     respawn delay the player respawns at the start point (0.00 m), lands in `IDLE` at 100 hp, with collision restored,
     the model upright and visible, the on-foot camera still current, the loadout reset to the pistol 12 / 48 and all
     three weapons resupplied, and the HUD showing full health with the pistol. Non-lethal damage leaves the player at
     60 hp: HUD shows `60 / 100` with state `HURT`; health does not regenerate during the 4 s delay, then regenerates
     and caps at 100, with HUD `100 / 100` and `STABLE`.
8. **Quit to menu and re-enter.** Quit-to-menu returns to `MAIN_MENU`, unpauses, clears the world, hides HUD/pause,
   shows menu, removes the player; a second Play loads `PLAYING`, respawns the player and leaves exactly one world.
9. **Legacy inline loader path + ambush wake** (the loader path is kept for the retired single-threaded web export):
   calling `_begin_loading(..., true)` enters `LOADING`, reaches `PLAYING`, spawns and lands the player, and leaves
   exactly one world. Windows builds never take this branch (`GameManager.is_web` is false), but keeping the check
   prevents the legacy code from rotting silently until it is removed. On this fresh inline-loaded world the
   **ambush wake check** then runs: three guards are patrolling and the encounter is `DORMANT`; the player is placed at
   `(-20.6, 0.15, 14)`, 13.4 m from the yard centre (outside the 13 m activation radius), where the encounter stays
   `DORMANT` and the target guard is still in `PATROL` with engagement disabled, with a clear camera line of sight to
   Guard A; one pistol shot hits the dormant guard (60 -> 36 hp), the encounter becomes `ACTIVE`, and all three guards
   have engagement enabled and are alerted (3/3).

It also prints a headless telemetry snapshot (nodes, static memory, and zeroes for rendering monitors, which need a
display). Last recorded headless snapshot (v0.3.0 final run): `nodes=334 static_mem=61.9 MB video_mem=0.0 MB fps=1068
draw_calls=0 primitives=0`.

Notes:

- `--fixed-fps 60` makes game time advance faster than wall-clock time. Threaded loading finishes on a worker thread in
  real time, so the smoke test waits for `PLAYING` with `_wait_until_real()` (wall-clock deadline + `OS.delay_msec(1)`)
  rather than counting frames. Physics behaviour itself is frame-counted (`_wait_physics_frames`).
- **Two-frame input rule:** in Godot 4.8 under `--fixed-fps 60`, an `Input.action_press()` issued after resuming from
  `await physics_frame` is visible to `is_action_pressed()` on that tick but to `is_action_just_pressed()` only on the
  NEXT physics tick. One-shot actions (semi-auto shots, reload, weapon switch, respawn settle) therefore hold the
  action for two physics ticks via `_press_physics_action()`; real input events do not have this delay.
- A single-run `--headless --check-only --script <file>` is not a useful check here because the script refers to
  autoloads (`GameManager`, `EventBus`) that only exist when the project runs; use the test runner instead.
- `--headless` with `--fixed-fps` still runs physics at 60 ticks per simulated second, which is what the speed
  assertions rely on.
- Vehicle physics is tuned for automated determinism in the headless fixed-step run; values may differ slightly in a
  real-time windowed run.
- The combat checks use real input actions and camera rays, but they teleport the player between staged positions
  (quiet corner, gateway, respawn) and fire with synthetic `shoot` presses; aim is set through the same
  `look_at_point()` entry point the mouse uses.

## 5. Visual capture (`tests/visual/capture_screens.gd`)

Windowed run of the real application. It creates `artifacts/screenshots/` and ensures `artifacts/.gdignore` exists so
Godot's resource scanner and exports ignore captures. It writes:

| File | When |
| --- | --- |
| `01_main_menu.png` | after boot |
| `02_loading.png` | while the loading screen is visible |
| `03_gameplay_spawn.png` | shortly after entering gameplay (player + parked sedan + traffic in the distance) |
| `04_gameplay_moving_jump.png` | while holding forward, after injecting a mouse-motion event and pressing jump |
| `05_vehicle_prompt.png` | on foot next to the parked sedan with the `[E]  Enter Vantage S4` prompt visible |
| `06_vehicle_driving.png` | after holding throttle for 2.2 s in the sedan (driving HUD + chase view); perf dictionary sampled here |
| `07_vehicle_debug_overlay.png` | F3 overlay enabled while driving (includes the `VEHICLE` block) |
| `08_pause_menu.png` | pause while driving (pause menu over the driving HUD) |
| `09_vehicle_wrecked.png` | after driving into the far wall until the car is wrecked (HUD: 0 km/h, gear N, 0% health, `WRECKED`) |
| `10_combat_aiming.png` | after exiting the wreck, standing at the yard gateway, aiming at Guard A (over-the-shoulder aim view, 12 / 48, `ACTIVE 3/3`) |
| `11_combat_firing.png` | right after one aimed shot (tracer, hit marker on the crosshair) |
| `12_combat_cleared.png` | after staging the defeat of every remaining guard; HUD encounter line shows `CLEARED` |
| `13_main_menu_after_session.png` | after returning to the main menu |
| `perf_native.json` | final performance dictionary listing all 13 shots (see [PERFORMANCE.md](PERFORMANCE.md)) |

The capture fails (exit 1) if gameplay does not start, the player or parked vehicle is missing, the enter prompt does
not appear next to the parked car, `interact` does not enter the car, the pause input does not pause while driving,
the car does not wreck on the far-wall impact, the combat encounter or its guards are missing, the player cannot exit
the wrecked car before the combat capture, the player has no combat component, or the encounter does not read
`CLEARED` after the staged defeat. Inspect the PNGs after running it; the images are the assertion for layout and
rendering.

## 6. Manual QA checklist (native Windows)

Run this before calling a milestone done. Automated checks cover logic and flow; the items below cover real input and
the exported build. Items marked *(not yet done by a human)* have not been exercised by a person yet.

### 6.1 Source run (editor F5 or CLI `--path .`)

- [ ] Main menu renders, Play has focus, keyboard navigation works, **Quit to Desktop** is visible and closes the app.
- [ ] Play shows the loading screen and enters the Test Range with HUD and player visible; the mouse cursor is captured.
- [ ] Walk in all four directions relative to the camera; character model turns toward movement.
- [ ] Sprint and jump; land on the crate steps, the ramp and the platform. Walk into the barrier at the range centre
      and confirm the player stops/slides instead of passing through.
- [ ] Mouse look rotates the camera smoothly; camera does not clip through the pillars or walls.
- [ ] `F3` toggles the overlay; values update; player state/speed/position and the `COMBAT` block appear.
- [ ] `Esc` or `P` pauses; the cursor is released; the world freezes; Resume continues and recaptures the mouse.
- [ ] Quit to menu works; starting a second session works.
- [ ] Gamepad: left stick moves, right stick looks, RB sprints, bottom face button jumps, Start pauses (**not yet
      tested on physical hardware**).
- [ ] Window resize (for example maximise, 1920x1080 fullscreen) keeps UI readable with no clipping.
- [ ] Walk to the parked **Vantage S4**; the `[E]  Enter Vantage S4` prompt appears; `E` seats the player and switches
      to the chase camera and driving HUD. *(not yet done by a human)*
- [ ] Drive with `W`/`A`/`S`/`D`: acceleration feels controllable, steering is responsive but stable at speed, `S`
      brakes then reverses after stopping, the HUD speed/gear track the car. *(not yet done by a human)*
- [ ] Handbrake (`Space`) while turning produces a controllable slide and the car recovers. *(not yet done by a
      human)*
- [ ] Mouse orbits the chase camera while driving and recentres behind the car after a moment; camera does not clip
      through walls. *(not yet done by a human)*
- [ ] `R` resets an overturned car back onto its wheels and stops an upright car in place. *(not yet done by a human)*
- [ ] Crash into a wall at speed: damage triggers, the HUD bars drop, the engine can fail, and a wrecked car cannot be
      driven or re-entered. *(not yet done by a human)*
- [ ] `E` exits at the driver door (or the first clear side), the player lands cleanly and can walk around the car and
      re-enter. *(not yet done by a human)*
- [ ] The traffic sedan loops the east side of the range, slows for corners, stops behind the player without hitting
      them, and resumes when the way is clear. *(not yet done by a human)*
- [ ] Pause while driving freezes the car and the traffic; Resume continues. *(not yet done by a human)*
- [ ] On foot, the starting weapon is the **Vanguard P9** handgun (12 / 48); holding right mouse aims (camera moves
      over the shoulder and zooms in, crosshair tightens, movement slows) and releasing it restores the follow camera.
      *(not yet done by a human)*
- [ ] Left click fires: the pistol and shotgun fire once per click, the Cougar AR keeps firing while held; recoil
      kicks the camera and tracers / hit markers are visible. *(not yet done by a human)*
- [ ] `Q` and mouse wheel cycle pistol -> shotgun -> carbine and wrap; the weapon panel name, category and ammo track
      the active weapon. Wheel up cycles in reverse. *(not yet done by a human)*
- [ ] `R` reloads on foot (HUD status and crosshair ring show progress); firing is blocked during the reload; switching
      weapons cancels it. *(not yet done by a human)*
- [ ] Walking into the west yard activates the encounter (`ACTIVE  3/3 HOSTILES`); guards react and shoot back, the
      player's health drops, and hit markers confirm hits. *(not yet done by a human)*
- [ ] All three guards can be defeated with aimed shots; the encounter reads `CLEARED`. Shooting a patrolling guard
      from outside the yard wakes the yard. *(not yet done by a human)*
- [ ] Letting a guard kill the player shows `0 / 100` and the respawn countdown, locks out movement and firing, then
      respawns the player at the start point with 100 hp and the starting loadout. *(not yet done by a human)*
- [ ] Non-lethal damage shows `HURT`/`INJURED`, and health regenerates after a few seconds without taking damage.
      *(not yet done by a human)*
- [ ] Gamepad combat: right trigger fires, left trigger aims, top face button (Y / Triangle) reloads, D-pad cycles
      weapons. *(not yet tested on physical hardware)*

### 6.2 Windows release build

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools/export_builds.ps1
# then run exports\windows\ProjectOutlaw.exe
```

- [ ] `ProjectOutlaw.exe` launches without a console window and shows the main menu.
- [ ] Play loads the Test Range; movement, camera, F3, pause/resume, quit-to-menu and quit-to-desktop all work as in
      the source run.
- [ ] The vehicle flow (prompt, enter, drive, handbrake, reset, crash/wreck, exit) works in the exported build exactly
      as in the source run. *(not yet done by a human in the exported build; automated checks cover the source run)*
- [ ] The combat flow (aim, fire, reload, weapon switch, yard activation/clear, damage/respawn) works in the exported
      build exactly as in the source run. *(not yet done by a human in the exported build; automated checks cover the
      source run)*
- [ ] The process exits cleanly when quitting.
- [ ] Any antivirus/SmartScreen prompt is noted (the build is unsigned).

### 6.3 Legacy web build (retired, optional)

The v0.1.0 web export could be served with `node tools/serve_web.mjs` and opened in a Chromium-based browser. It is no
longer part of acceptance testing and receives no maintenance. It had one known unverified area: pointer lock / mouse
look in a normal top-level browser tab. The v0.2.0 vehicle work and v0.3.0 combat work have not been tested on web.

## 7. What was verified

### 7.1 Native checks (maintained, v0.3.0)

Full run on 2026-12-31: `powershell -NoProfile -ExecutionPolicy Bypass -File tools/run_tests.ps1 -WithVisualCapture`,
exit code 0, summary `PASS` for all three steps.

| Check | How | Result |
| --- | --- | --- |
| Unit tests | full run | **114 tests, 0 failed** across 9 suites (17 + 2 + 14 + 19 + 9 + 14 + 8 + 9 + 22) |
| Integration smoke test | same full run | **311 checks, 0 failed**, exit 0; recorded check telemetry matches section 4 (aim spread 0.70 -> 0.32 deg, FOV 58.7, spring 2.72 m, aim speed 2.60 m/s, pistol 60 -> 36 hp, player health 82 after guard fire, 9/9 combat shots hit, respawn at 0.00 m, regen 60 -> 100, ambush wake 3/3 engaged and alerted) |
| Windowed visual capture | same full run, plus three earlier capture runs on the same tree | **13 PNGs at 1280x720** + `perf_native.json`, exit 0; all 13 images inspected; perf sampled while driving: four samples 707-1208 fps (the stored final JSON reads 707; the three earlier runs read 1208, 1170, 1067), 146-148 draw calls, 6,662-6,686 primitives, 334 nodes, 439-441 objects, 80.0-80.4 MB static memory, 31.1-47.4 MB video memory; see [PERFORMANCE.md](PERFORMANCE.md) |
| Windows release export | `tools/export_builds.ps1` (default target, release); final run and a repeat on 2026-12-31 | Exit 0; `exports/windows/ProjectOutlaw.exe` rebuilt at **v0.3.0**, **104,642,392 bytes** (~99.8 MiB), FileVersion 0.3.0.0 / ProductVersion 0.3.0; PCK lists 10 scenes, 27 scripts, 1 shader, 4 data resources (1 vehicle + 3 weapons), 1 icon |
| Windows release build — launch | `Start-Process exports/windows/ProjectOutlaw.exe`, waited, checked window/process, closed | Window title "Project Outlaw", responding; the v0.3.0 build was **only launched**. Loading the Test Range, driving and combat inside the exported exe were **not** exercised; those flows are verified in source runs only |
| Engine exit warning | Observed in the headless smoke run and in the windowed capture of the full run | `WARNING: 1 ObjectDB instance was leaked at exit` (one RefCounted); reproduced with a standalone threaded-load probe; Godot's own exit code stays 0 |

Earlier v0.3.0-tree capture samples (same tree, before the final run): 1208 fps / 146 draw calls / 6,662 primitives /
439 objects / 80.0 MB static / 31.1 MB video / 1.278 ms process / 0.405 ms physics; 1170 fps / 146 / 6,662 / 439 /
80.4 MB / 35.2 MB / 1.705 ms / 0.458 ms; 1067 fps / 148 / 6,686 / 441 / 80.1 MB / 33.2 MB / 2.007 ms / 0.387 ms. The
final full-run JSON: 707 fps / 148 / 6,686 / 441 / 80.1 MB / 47.4 MB / 3.239 ms / 0.847 ms.

Earlier evidence (historical): **v0.2.0** (2026-12-30) - unit tests 57 / 0 across 5 suites, integration smoke 176 / 0,
windowed capture 10 PNGs, Windows release export 104,577,864 bytes at v0.2.0 and launched (menu/gameplay load clicked
through, driving in the exe not exercised by a human). **v0.1.0** - unit tests 12 / 0, integration 48 / 0, 7 PNGs,
debug Windows export produced and deleted, Windows release launch.

### 7.2 History: v0.1.0 checks (before the vehicle and combat work)

The v0.2.0 vehicle evidence is summarised in section 7.1. The table below is the older, web-era record.

| Check | How | Result |
| --- | --- | --- |
| Web release build (single-threaded, retired) | Served `exports/browser/` with `tools/serve_web.mjs` on port 8060, opened in the OpenCode desktop browser (Chromium, WebGL 2) | Menu rendered (Quit hidden), Play -> loading -> gameplay, F3 overlay showed FPS 60 / frame 4.2-4.4 ms / draw calls 60-64 / `gl_compatibility / opengl3`, `Esc` pause/resume worked |
| Web keyboard input | Synthetic `KeyboardEvent`s dispatched on the canvas in the browser page | Player walked (4.50 m/s, z -1.8 -> -3.5, then stopped); `Esc` toggled pause/resume |
| Web rebuild reload | Reloaded the rebuilt release export in the same browser | Booted to "Project Outlaw", canvas 1296x894, zero console errors |
| Legacy debug Web export | `tools/export_builds.ps1 -Mode debug -Target web` | Produced `exports/debug/browser/` (~31.1 MB), exit 0; not launched; deleted afterwards |
| Full release export (`-Target all`) | `tools/export_builds.ps1` (old default) | Web ~30.9 MB, Windows ~99.7 MiB |
| Debug Windows export | `tools/export_builds.ps1 -Mode debug -Target windows` | Produced `exports/debug/windows/ProjectOutlaw.exe` + console wrapper (~94.1 MiB), exit 0; not launched; deleted afterwards |

Known unverified items from the web era: pointer lock and mouse-look in a real top-level browser (the embedded test
browser rejected `requestPointerLock`; native mouse-look was verified by injecting `InputEventMouseMotion` in the
capture), and first-`Esc` behavior when a browser consumes it to release the pointer. Neither is pursued now that web
is retired. The v0.2.0 vehicle code and v0.3.0 combat code have not been exported or tested for web.

### 7.3 Not yet verified on native PC

- **Real human mouse + keyboard driving**: driving feel, steering response, handbrake slide behaviour, chase camera
  orbit/recentre by hand and exit placement by hand have only been exercised through injected input in automated runs,
  not by a person.
- **Real human mouse + keyboard combat**: aiming and firing feel, recoil, reload/weapon-switch feel, and reading
  tracers, hit markers and health in motion have only been exercised through injected input in automated runs, not by
  a person.
- **Physical gamepad input** (on foot, driving, or combat).
- **Gameplay inside the exported `ProjectOutlaw.exe`**: the v0.3.0 build was launched only (process and window title
  observed). Loading the Test Range and the vehicle or combat flow in the exported build were not exercised; driving
  and combat are verified in the source-run smoke test and windowed capture only.
- **Opening the project interactively in the Godot editor GUI** (the project has been loaded, imported, run, tested
  and exported through the Godot CLI).
- **Launching the debug Windows build** at v0.3.0 (not rebuilt for this milestone; the v0.1.0 one was not run either).
- **Low-end target hardware** (Ryzen 3 1200 / GTX 1650 / 8 GB RAM / HDD) and 1080p rendering performance; see
  [PERFORMANCE.md](PERFORMANCE.md).
- **Window resizing / fullscreen / multi-monitor / DPI scaling behavior.**

## 8. Known warnings and quirks

| Observation | Status |
| --- | --- |
| `WARNING: 1 ObjectDB instance was leaked at exit` after runs that use the threaded loader - the headless smoke test, the raw probe, and the windowed capture in the final full run (seen after `CAPTURE done shots=13`) | Engine-level for our usage (one `RefCounted`); documented in [ARCHITECTURE.md](ARCHITECTURE.md) section 12. Godot's own exit code is 0. Re-check after engine updates |
| Headless telemetry shows `draw_calls=0`, `video_mem=0.0`, `primitives=0` (and a meaningless `fps`) | Expected: headless uses a dummy display; use the windowed capture or in-game F3 overlay for rendering numbers |
| Traffic collision check ends with the parked car at 0/0 health after being rear-ended at 8.4 m/s | Observed and reported by the smoke test as INFO, not asserted as a tuning goal; damage scales are not tuned for a rear-end from the traffic car yet |
| `prompt is grounded before jumping` / order-dependent checks | If one fails, earlier failures usually explain it; read the first FAIL line |
| Full test run log shows `CAPTURE perf` with only the first six shots listed | The printed line is captured right after `06_vehicle_driving.png`; `perf_native.json` is written at the end and lists all 13 shots |
| Final-run capture sample reads 707 fps while three earlier runs on the same tree read 1067-1208 fps | Run-to-run variance on an uncapped sub-millisecond frame (the stored JSON sample is instantaneous and also shows higher video memory, 47.4 MB); not treated as a regression. All four samples are recorded in [PERFORMANCE.md](PERFORMANCE.md) |
| *(Legacy web)* F3 overlay showed `Static mem 0.0 MB` | `Performance.MEMORY_STATIC` was not reported in the web build; not relevant to native PC |

## 9. Adding tests

- **Unit:** add `tests/unit/test_<thing>.gd` extending `res://tests/test_suite.gd` with `test_*` methods, then append
  its path to `SUITE_PATHS` in `tests/test_runner.gd`. Keep logic in pure classes so it can be tested this way.
- **Integration:** extend `tests/integration/smoke_flow.gd` with new `_check()` steps. Use `_wait_until()` for
  simulation-dependent conditions and `_wait_until_real()` for anything involving background threads or wall-clock time.
  For physics bodies, teleport through the body's `_integrate_forces` path (or wait for it to settle) rather than
  writing `global_transform` directly from a test coroutine. For one-shot input actions under `--fixed-fps 60`, hold
  the action for two physics ticks (see `_press_physics_action()`), not one.
- **Visual:** add a `_snapshot("NN_name.png")` step in `tests/visual/capture_screens.gd` if a new screen or state
  should be reviewed; extend the `_fail()` conditions when the new shot depends on a game state.
- Never claim a check passed unless it was actually run and its output observed.
