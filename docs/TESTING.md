# Testing

What is tested, how to run it, what was verified, and what still needs a human on native Windows.

> **Platform direction (2026-12-29): native PC only.** Windows x86_64 is the only supported target. The web checks from
> v0.1.0 are kept below as a historical record only; the web export is legacy and unmaintained.
>
> **Current status: v0.5.0** (Milestone 06, wanted level and police response prototype, "Heat", on top of the
> three-player LAN co-op networking prototype). Figures in sections 3-6 and 8.1 describe the v0.5.0 tree; numbers from
> earlier milestones are noted only where they help show growth or as a historical record. Milestone 05/06 scope note:
> `PROJECT_OUTLAW_GDD_TDD_v1.md` and `PROJECT_OUTLAW_MASTER_PROMPT_v1.md` are not in the repository and no M05/M06
> direction answer was received, so v0.5.0 verifies a designed **wanted-level / police-response prototype** and its
> co-op replication with the limits listed in [ARCHITECTURE.md](ARCHITECTURE.md) sections 6.8, 7.7, 7.8 and in 8.3
> below.

## 1. Test layers

| Layer | Location | Runs in | What it proves |
| --- | --- | --- | --- |
| Unit tests | `tests/unit/*.gd` via `tests/test_runner.gd` | Godot `--headless` script (a few seconds) | Pure logic: state transitions, signal rules, GameManager state machine, vehicle damage rules, traffic path/obstacle follower, vehicle exit selection, weapon ammo/reload rules, health pool, spread/falloff ballistics, enemy state machine, network rules (`NetRules`: slots, names, port, address, spawns, flags, pellet clamping), replica health setters (`HealthPool.sync_health`, `VehicleDamage.sync_health`) and wanted/Heat rules (`WantedState`: crimes, stars, grace, decay, replica) |
| Integration smoke test | `tests/integration/smoke_flow.tscn` + `.gd` | Godot `--headless --fixed-fps 60` (roughly 15-25 seconds) | The real `main.tscn` boots and the whole menu -> loading -> gameplay -> pause -> quit flow works, plus real physics locomotion, traffic autopilot/obstacle stop, vehicle enter/drive/steer/brake/reverse/handbrake/reset/exit, crash damage and wrecking, a traffic-vs-parked collision, on-foot combat (aim, fire, reload, weapon switch, yard activation/clear, damage, death/respawn/regeneration, dormant-guard wake), the Heat loop (kiosk rob prompt/robbery, wanted HUD/F3, dispatched police, BUSTED + respawn, gunshot/guard/police kill heat, corpse linger, evade decay, death clear), and both loading paths - all solo (offline) |
| Network integration test | `tests/network/net_peer.tscn` + `.gd` via `tools/run_network_test.ps1` | Four headless Godot peers on loopback, real time (roughly 30-60 seconds, 120 s orchestrator timeout) | The real `main.tscn` in host + two clients + a rejected fourth peer: LAN session creation/join, roster/slots/spawns, 3-player cap and protocol rejection, remote proxies on every peer, player movement replication, vehicle enter/occupied-car rejection/remote driving/exit, client shot submission and host-resolved guard damage, routed player damage, death/respawn, encounter replication/`CLEARED`, leave, local pause, host quit-to-menu, and (v0.5.0) co-op Heat: host-owned wanted level, validated client robbery, replicated heat/HUD/officers, F3 wanted block, client-death clear and replica despawn |
| Visual capture | `tests/visual/capture_screens.tscn` + `.gd` | Windowed desktop session (under a minute) | Every solo screen renders correctly; saves 14 PNGs (incl. `13_wanted_response.png`) and `perf_native.json` to `artifacts/screenshots/`. No co-op capture is taken (co-op is covered headlessly by the network test) |
| Manual PC QA | Checklist in section 7 | Source run and the exported `ProjectOutlaw.exe` | Real keyboard/mouse feel, pointer capture, driving and combat feel, human LAN co-op sessions, real Windows build behaviour, visuals |

There is no third-party test framework or addon. `tests/test_suite.gd` provides `check_true`, `check_false`,
`check_equal`, `check_approx`; `tests/test_runner.gd` lists suites in `SUITE_PATHS`, runs every `test_*` method on a
fresh instance, prints PASS/FAIL per test and exits 1 if anything failed. Add new suites to `SUITE_PATHS`.

## 2. Running the automated checks

```powershell
# Everything headless (unit + integration smoke + 4-peer network test) with a pass/fail summary and exit code
powershell -NoProfile -ExecutionPolicy Bypass -File tools/run_tests.ps1

# Headless without the network test (unit + smoke only)
powershell -NoProfile -ExecutionPolicy Bypass -File tools/run_tests.ps1 -SkipNetwork

# Also run the windowed capture (briefly opens a game window; needs a desktop session)
powershell -NoProfile -ExecutionPolicy Bypass -File tools/run_tests.ps1 -WithVisualCapture

# Individual groups
powershell -NoProfile -ExecutionPolicy Bypass -File tools/run_tests.ps1 -SkipIntegration
powershell -NoProfile -ExecutionPolicy Bypass -File tools/run_tests.ps1 -SkipUnit
powershell -NoProfile -ExecutionPolicy Bypass -File tools/run_tests.ps1 -SkipUnit -SkipIntegration -WithVisualCapture

# Network test alone (options: -Godot <path>, -Port <n> default 27015, -TimeoutSeconds <n> default 120)
powershell -NoProfile -ExecutionPolicy Bypass -File tools/run_network_test.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tools/run_network_test.ps1 -Port 27015 -TimeoutSeconds 120
```

`-Godot <path>` (or `$env:GODOT_BIN`) selects the engine executable; otherwise the script tries the pinned local
install and then `godot` on `PATH`.

The network test launches four independent Godot processes (host, bravo, charlie, reject) against the real
`main.tscn` on loopback (`127.0.0.1`). It needs UDP ports `Port` (hosting) and `Port + 1` free; the reject peer probes
`Port + 1` as a dead port. Peers coordinate through flag files in `artifacts/network_test/flags/` and each peer's
stdout/stderr is captured under `artifacts/network_test/logs/<role>.{out,err}.log` (both git-ignored). Each peer has
an 85 s watchdog and an `abort` fail-fast flag; the orchestrator fails the run if a peer times out, exits non-zero,
reports failures or misses its `RESULT` line. No `--fixed-fps` is used - the four processes run in real time.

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

## 3. Unit test coverage (134 tests, 11 suites)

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

`tests/unit/test_session_rules.gd` (9 tests, new in v0.4.0):

- **`next_free_slot`:** empty roster -> slot 0, `[0]` -> 1, `[0, 2]` fills the gap with 1, `[0, 1, 2]` -> -1,
  `[1, 2]` reuses slot 0; `MAX_PLAYERS == 3`
- **`sanitize_player_name`:** blank/whitespace falls back to `OUTLAW`; surrounding whitespace trimmed; control
  characters removed (`BAD\nNAME\t!` -> `BADNAME!`); truncated to 16 chars with trailing spaces trimmed after
  truncation; normal names preserved
- **port validation/parsing:** 0, 1023, 65536 and negative rejected; 1024, 27015 and 65535 accepted; `parse_port`
  accepts plain/padded integer text and rejects out-of-range, non-numeric, empty and fractional text with -1
- **address validation:** `127.0.0.1`, padded `localhost` and LAN IPv4 accepted; empty/blank, embedded space, embedded
  control character and over-long (> 64) addresses rejected
- **spawn points/transforms:** one spawn per slot (3), all distinct, `y = 0.05`, near the south start area;
  `spawn_transform` carries the slot position with identity basis; negative and large slots clamp to first/last
- **state flags:** each of dead/driving/aiming/moving/sprinting packs to its bit, all five pack to 31, `flags_has`
  reads set bits and reports unset bits/zero as false
- **pellet clamping:** zero and sub-half-length directions dropped; kept directions normalized (`(3,4,0)` ->
  `(0.6,0.8,0)`); capped to the weapon pellet budget and to the hard `MAX_PELLETS` (16); zero budget and empty input
  yield nothing; a `NAN` component is dropped; length 0.51 (just above minimum) kept
- **`HealthPool.sync_health`:** overwrites health and emits `health_changed` once; unchanged value emits nothing;
  zero marks the pool dead without emitting `died`; a synced-dead pool ignores `apply_damage`; clamps to max and to
  zero (negative); revives the dead flag when positive health returns; respects a custom 80 max and ratio
- **`VehicleDamage.sync_health`:** overwrites engine/body pools with one `health_changed`; unchanged value emits
  nothing; zero engine disables the engine once (repeated dead-engine sync does not re-emit); zero body wrecks and
  emits `wrecked` once while restoring the engine; values clamp to max and make the car drivable again; negative
  values clamp to zero and re-fire the one-shot engine/wreck transitions

`tests/unit/test_wanted_state.gd` (11 tests, new in v0.5.0):

- **initial state:** 0 heat, 0 stars, not wanted, `WANTED [-----] 0/5`, 0 officer target, no `changed`/`wanted_cleared`
  emissions
- **robbery:** `commit_crime(&"robbery")` adds 40 heat, enters wanted with 2 stars (`WANTED [##---] 2/5`), emits
  `changed`, `stars_changed(2)` and `crime_committed(&"robbery", 40, 40)`
- **crimes require a wanted level:** gunshot, guard kill and police kill while clean add no heat, keep stars at 0 and
  do not emit `crime_committed`
- **gunshot cooldown:** while wanted, repeated gunshots within `GUNSHOT_COOLDOWN` (0.35 s) add +8 only once; the
  cooldown is measured in simulated time passed to `tick()`
- **kill heat and cap:** guard kill +20 and police kill +25 while wanted; heat clamps at `MAX_HEAT` (100) and 5 stars
- **star thresholds:** `stars_for_heat` / `set_heat` map 0 -> 0, 1..20 -> 1, 21..40 -> 2, 41..60 -> 3, 61..80 -> 4,
  81..100 -> 5; officer target is stars x 2
- **grace period:** `DECAY_GRACE` (5 s) blocks decay while wanted; after grace, heat decays at 8 /s
- **crime resets grace:** a new accepted crime during/after grace resets the decay timer
- **decay clears wanted:** sustained decay reaches 0, clears wanted, emits `wanted_cleared` once and resets stars
- **explicit clear:** `clear_wanted()` drops to 0 immediately and emits `wanted_cleared` only when it was wanted
- **replica ignores local changes:** `set_replica(true)` makes `commit_crime`, `tick` and `clear_wanted` no-ops;
  `apply_remote_heat` clamps to 0..100, ignores non-finite values and clears wanted on a wanted -> 0 edge

## 4. Integration smoke test coverage (357 checks)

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
8. **Wanted level / police response ("Heat", v0.5.0)** (`_run_wanted_checks`). Runs solo after the combat phase.
   - **Initial state:** the world holds a `WantedDirector` (group `wanted_director`), authority and not a replica;
     the HUD has a `RobPrompt/RobLabel` and a `BustedBanner/BustedLabel`; the wanted level starts clean (0 heat, no
     officers, empty roster); the kiosk position is `(6.5, 0, 14.5)`; the player at spawn is outside the prompt
     radius; every Heat widget (wanted label, rob prompt, BUSTED banner) is hidden. Pressing `rob` away from the
     kiosk does nothing; gunfire while not wanted adds no heat (robbery is the only trigger); no rob prompt appears
     away from the kiosk.
   - **Robbery and dispatch:** standing at the kiosk counter is inside the prompt radius and the HUD shows
     `[F]  Rob Quick Cash` with no enter-vehicle prompt. After `rob`: wanted with 40 heat, 2 stars, text
     `WANTED [##---] 2/5`; the officer target is 4 and four officers spawn on the 30 m dispatch ring around the
     kiosk as police-only nodes (group `police`, `is_police_officer()`, not in group `enemies`); the HUD wanted label
     shows `WANTED [##---] 2/5` (2 stars) and the rob prompt stays available at the kiosk; the F3 overlay contains
     `WANTED`, `Stars          2 / 5`, `Heat           40 / 100`, `Officers       4 alive  /  4 target` and
     `Kiosk          6.5, 14.5`. A dispatched officer leaves `PATROL`, is alerted and closes on the kiosk crime
     scene (distance drops by more than 0.5 m).
   - **BUSTED:** standing next to a living officer on foot for 1 s resolves BUSTED: the `busted` signal fires once
     on the director and once on the player, the wanted level clears (0 heat), the BUSTED banner shows with its
     2.5 s timer, and every officer is withdrawn (0 officers). The player respawns at the start point with 100 hp
     (within 0.6 m) and the loadout resets to the pistol 12 / 48; the HUD shows the BUSTED banner and hides the
     wanted label/prompt; the banner then hides on the director and HUD after its timer.
   - **Crimes, higher stars and corpse linger:** a second robbery returns to 40 heat / 2 stars. Firing while wanted
     adds a gunshot crime (48 heat, 3 stars) and the officer target becomes 6. Killing the first officer with
     player-caused damage (`was_killed_by_player()`, `is_police_officer()`) adds 25 heat: 73 heat, 4 stars, target 8;
     the dead officer lingers on the roster (`get_officer_count() == 8`, `get_alive_officer_count() == 7`) while the
     director dispatches a replacement up to the target.
   - **Grace, decay and evade:** the wanted level holds through the 5 s grace period, then heat starts decaying;
     once the player is far from the police, decay reaches 0 (stars 0, `WANTED [-----] 0/5`), the police are
     withdrawn (0 officers, player alive) and the HUD hides the wanted label/prompt.
   - **Wanted death:** a third robbery starts wanted again; lethal damage while wanted kills the player, clears
     the wanted level (0 heat), withdraws the police with **no** BUSTED banner and hides the HUD wanted widgets
     while dead; the player respawns clean at the start point (100 hp, within 0.6 m) and the director stays not
     wanted.
9. **Quit to menu and re-enter.** Quit-to-menu returns to `MAIN_MENU`, unpauses, clears the world, hides HUD/pause,
   shows menu, removes the player; a second Play loads `PLAYING`, respawns the player and leaves exactly one world.
10. **Legacy inline loader path + ambush wake** (the loader path is kept for the retired single-threaded web export):
   calling `_begin_loading(..., true)` enters `LOADING`, reaches `PLAYING`, spawns and lands the player, and leaves
   exactly one world. Windows builds never take this branch (`GameManager.is_web` is false), but keeping the check
   prevents the legacy code from rotting silently until it is removed. On this fresh inline-loaded world the
   **ambush wake check** then runs: three guards are patrolling and the encounter is `DORMANT`; the player is placed at
   `(-20.6, 0.15, 14)`, 13.4 m from the yard centre (outside the 13 m activation radius), where the encounter stays
   `DORMANT` and the target guard is still in `PATROL` with engagement disabled, with a clear camera line of sight to
   Guard A; one pistol shot hits the dormant guard (60 -> 36 hp), the encounter becomes `ACTIVE`, and all three guards
   have engagement enabled and are alerted (3/3).

The smoke test runs **solo** (no network session) and is unaffected by the co-op additions except for the extra
menu/HUD/autoload nodes. It also prints a headless telemetry snapshot (nodes, static memory, and zeroes for rendering
monitors, which need a display). Last recorded headless snapshot (v0.5.0 full run; single sample, not a budget):
`nodes=371 static_mem=65.2 MB video_mem=0.0 MB fps=3364 draw_calls=0 primitives=0` (v0.4.0 read `nodes=354
static_mem=63.3 MB ... fps=3092`).

Notes:

- `--fixed-fps 60` makes game time advance faster than wall-clock time. Threaded loading finishes on a worker thread in
  real time, so the smoke test waits for `PLAYING` with `_wait_until_real()` (wall-clock deadline + `OS.delay_msec(1)`)
  rather than counting frames. Physics behaviour itself is frame-counted (`_wait_physics_frames`).
- **Two-frame input rule:** in Godot 4.8 under `--fixed-fps 60`, an `Input.action_press()` issued after resuming from
  `await physics_frame` is visible to `is_action_pressed()` on that tick but to `is_action_just_pressed()` only on the
  NEXT physics tick. One-shot actions (semi-auto shots, reload, weapon switch, respawn settle) therefore hold the
  action for two physics ticks via `_press_physics_action()`; real input events do not have this delay. The Heat
  checks' kiosk `rob` presses use `_tap_action()` (a parsed `InputEventAction` held across two process frames, like
  the `pause`, `interact`, `reset_vehicle` and overlay-toggle presses).
- A single-run `--headless --check-only --script <file>` is not a useful check here because the script refers to
  autoloads (`GameManager`, `EventBus`, `NetworkSession`) that only exist when the project runs; use the test runner
  instead.
- `--headless` with `--fixed-fps` still runs physics at 60 ticks per simulated second, which is what the speed
  assertions rely on.
- Vehicle physics is tuned for automated determinism in the headless fixed-step run; values may differ slightly in a
  real-time windowed run.
- The combat checks use real input actions and camera rays, but they teleport the player between staged positions
  (quiet corner, gateway, respawn) and fire with synthetic `shoot` presses; aim is set through the same
  `look_at_point()` entry point the mouse uses.

## 5. Network integration coverage (403 checks)

`tests/network/net_peer.gd` (attached to `tests/network/net_peer.tscn`) is one headless peer process launched and
supervised by `tools/run_network_test.ps1`. The test runs the **real** `main.tscn` and drives it through the real
menu co-op panel (fields, buttons, host/join signals, status line) and real input actions - not a mock transport.
All figures below are from the v0.5.0 full run (`artifacts/network_test/logs/*.out.log`):

| Role | Name | Checks | Covers |
| --- | --- | --- | --- |
| `host` | ALPHA (slot 0) | 130 | boot/menu defaults and offline state; hosting on `--port` and entering the Test Range; roster/`HUD CO-OP · HOST · n/3 · ...`/F3 `NETWORK` block; proxies `RemotePlayer_<peer>` for BRAVO and CHARLIE at their slot spawns; 4th peer (ECHO) cleanly rejected while the roster stays at 3; BRAVO's proxy walking forward (replicated distance > 2 m); BRAVO's car enter request accepted (index 0, host car driven by the BRAVO proxy, host itself not driving); CHARLIE's proxy walks to the watch spot and stays on foot; BRAVO driving the car from 30 Hz drive input (host car moves > 2 m, peak speed > 2 m/s, upright, no damage, proxy rides the seat); BRAVO's exit request (car empty, proxy on foot off the seat, car enterable again); encounter activates when BRAVO's proxy steps into the yard (3/3 guards alerted); Guard A 60 -> 36 hp from BRAVO's submitted shot; routed 30 hp damage reaches the proxy (health drop 29-31); lethal routed damage -> proxy dead -> respawn alive at slot 1 with full health; all guards dead -> `CLEARED` + HUD; CHARLIE leaving (roster 2, one proxy, HUD 2/3); local pause while hosting; quit to menu ends the session (menu reset to default status, world/proxies cleared) and BRAVO sees the host end it; **v0.5.0 co-op Heat:** host world holds the authoritative `WantedDirector` wired into `WantedSync`, starts clean (no heat, no officers, HUD label hidden); BRAVO's validated kiosk robbery drives the host to 40 heat / 2 stars (`WANTED [##---] 2/5`) and dispatches four local host officers (police group, 30 m ring, target 4) with the host state still authoritative; host HUD shows the wanted label while the host player away from the kiosk sees no rob prompt; F3 renders the `WANTED` block (stars 2, heat 40, 4 alive); all four host officers leave `PATROL` and advance on the crime scene; CHARLIE's out-of-range robbery request is rejected by the host (heat stays 40, 2 stars, 4 officers); BRAVO and CHARLIE each observe four replicated police officers moving; BRAVO's wanted death marks the host proxy dead and clears the shared wanted level (0 heat, 0 officers, empty `police` group, HUD label hidden, no BUSTED banner), the proxy respawns at slot 1 with full health and the level stays cleared (confirmed back by BRAVO and CHARLIE) |
| `reject` | ECHO | 31 | menu validation before any session (`INVALID PORT — use 1024-65535.` for non-numeric and out-of-range port text, `INVALID ADDRESS — enter a host name or IP address.` for blank/invalid address); joining a dead port (`Port + 1`) fails within 8 s with `JOIN FAILED — ...` and re-enables the controls with the session offline and no world; joining the full 3-player session shows `Connecting ...`, is rejected with the exact full-session message within 8 s, and leaves the peer offline on the menu with controls enabled, no roster/world/HUD; HUD co-op label stays hidden after both failures |
| `bravo` | BRAVO (slot 1) | 150 | menu field entry and `Connecting to ...` status while `JOINING`; join accepted -> loads the Test Range at slot 1; HUD `CO-OP · CLIENT · 2/3 ...` then `3/3` after CHARLIE joins; host proxy `RemotePlayer_1` and CHARLIE's proxy at their slot spawns; local movement replicated (walked > 2.5 m, host confirms); parked car is an empty network index 0 replica; walking to the car, prompt, and enter request accepted -> local player is confirmed driver, hidden, capsule off, riding the seat anchor, chase camera active/current, on-foot camera released, HUD driving mode (`Vantage S4`, `N`, `0 km/h`); replicated driving (moves forward, gear `D`, HUD speed tracks within 1 km/h); exit request restores visible on-foot state, on-foot camera, collision and prompt; encounter replica turns `ACTIVE` with 3 guards and HUD `ACTIVE ... 3/3`; loadout starts Vanguard P9 12/48; a client shot is resolved by the host and the guard replica drops 60 -> 36 hp while local ammo/HUD track the shots fired; host-routed 30 damage drops local health to 70 hp with HUD `70 / 100`, `HURT`; lethal routed damage -> `DEAD` 0 hp, `0 / 100`, respawn countdown, `DOWN` weapon status, movement ignored; respawn at 100 hp, `IDLE`, slot 1 spawn, collision/model/camera restored, loadout and all three weapons resupplied, HUD `STABLE`; `CLEARED` and HUD replicate; host quits -> client returns to the main menu (unpaused, offline, roster/world cleared) showing `Host ended the session.` (the test also accepts `Disconnected from host.`; since the 0.25 s close flush every recorded run reports `Host ended the session.`); **v0.5.0 co-op Heat:** client `WantedDirector` is a passive replica wired into `WantedSync` and starts clean; BRAVO stands at the kiosk (1.50 m) with the HUD `[F]  Rob Quick Cash` prompt; the robbery is replicated to the client (40.0 heat / 2 stars, HUD `WANTED [##---] 2/5`, rob prompt stays); four inert `PoliceOfficerNet_<id>` replicas spawn and the director resolves them through `WantedSync`; all four replicas replicate host pursuit (each moved 1.5+ m); F3 renders the replicated `WANTED` block; lethal damage while wanted clears the level on the client, despawns every police replica, hides the HUD wanted label with no BUSTED banner; BRAVO respawns at the slot 1 spawn (100 hp, `IDLE`, on foot, 0.00 m), loadout resets to pistol 12 / 48, HUD `100 / 100` `STABLE`, and the level stays cleared |
| `charlie` | CHARLIE (slot 2) | 92 | menu field entry and `Connecting ...`; joins as slot 2; host and BRAVO proxies at their spawns; HUD `3/3` client label; watches BRAVO's proxy walk (replicated > 1.5 m) while host proxy and local player stay put; at the watch spot, out of range of the parked car; pressing interact there does nothing; an enter request for the occupied car is sent but rejected by the host (CHARLIE stays on foot, BRAVO's proxy stays driver, HUD on foot without prompt); observes the car replica drive forward (> 1.5 m, peak > 0.8 m/s) and BRAVO exit (replica vacated, car enterable again); sees guard A replica 60 -> 36 after BRAVO's shot; sees BRAVO's proxy dead after lethal damage and respawned at slot 1 with full health; sees `CLEARED` in the encounter and HUD; local pause while a client, then quit to menu -> offline menu (default status, world/proxy cleared); **v0.5.0 co-op Heat:** CHARLIE's director is a passive replica; sees BRAVO's robbery replicated (40.0 heat, 2 stars, 4 police replicas) and the shared HUD `WANTED [##---] 2/5`; stands 10.64 m from the kiosk with no rob prompt; CHARLIE's own out-of-range robbery request adds no heat on the client (40.0 heat, 2 stars, 4 officers); four police replicas replicate the host pursuit (each moved 1.5+ m); sees the shared wanted level cleared and every replica despawned (0 police nodes), the HUD wanted label hidden with the BUSTED banner never shown, and CHARLIE stays alive when BRAVO's death clears the level |

**Total: 4 peers, 403 checks, 0 failures**, all four exit 0. Edge and failure paths covered by the test: a fourth
joiner on a full session, a dead/unreachable port, menu validation errors, entering a car another player drives,
an out-of-range kiosk robbery request from a client (rejected by the host, no heat added), a client dying while
wanted (shared clear for the whole team, no BUSTED banner), leaving mid-session, host quitting while clients are
in-game, a client dying and respawning, and a local pause in both host and client roles. Not covered by the
automated network test: protocol-version mismatch rejection (the constant is shared by the single build; `_hello`
compares `protocol != NetRules.PROTOCOL_VERSION`), non-finite/hostile packet payloads, co-op BUSTED banner/arrest
(only solo BUSTED is asserted), police shot FX replication, real network/firewall conditions, human-driven sessions,
and co-op inside the exported exe.

How the peers are driven and synchronised:

- The orchestrator creates `artifacts/network_test/flags` and `artifacts/network_test/logs`, clears old files, starts
  the four peers with `--headless --path . res://tests/network/net_peer.tscn -- --role=<r> --name=<NAME>
  --port=<port> --probe-port=<port+1> --flagdir=<dir>` (no `--fixed-fps`; real-time waits only), then polls until
  all exit or `-TimeoutSeconds` (default 120) elapses.
- Peers coordinate by writing/reading flag files (`write_flag`, `wait_flag`) rather than relying on stdout ordering:
  `print()` is block-buffered when redirected, so stdout is only used for the final `RESULT role=... checks=N
  failures=M` line. On any failed check a peer writes the shared `abort` flag so the other peers stop waiting early
  and fail fast; each peer also arms an 85 s watchdog that fails the role if the scenario stalls.
- The script parses each peer's `RESULT` line, prints a per-peer summary and exits 1 if any peer failed, exited
  non-zero, timed out or missed its result.
- Freed objects are checked with `not is_instance_valid(node)` / `get_proxy(peer_id) == null`; lambdas in the test
  capture scalars by value (counters live in a `Dictionary`).

## 6. Visual capture (`tests/visual/capture_screens.gd`)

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
| `13_wanted_response.png` | at the Quick Cash kiosk after robbing it: the two-star `WANTED [##---] 2/5` HUD line and the `[F]  Rob Quick Cash` prompt, with four police officers dispatched on the 30 m ring (mostly behind/around the kiosk in this framing) (v0.5.0) |
| `14_main_menu_after_session.png` | after returning to the main menu (v0.5.0 renumber; v0.4.0 wrote `13_main_menu_after_session.png`) |
| `perf_native.json` | final performance dictionary listing all 14 shots (see [PERFORMANCE.md](PERFORMANCE.md)) |

The capture fails (exit 1) if gameplay does not start, the player or parked vehicle is missing, the enter prompt does
not appear next to the parked car, `interact` does not enter the car, the pause input does not pause while driving,
the car does not wreck on the far-wall impact, the combat encounter or its guards are missing, the player cannot exit
the wrecked car before the combat capture, the player has no combat component, the encounter does not read `CLEARED`
after the staged defeat, or (v0.5.0) the `WantedDirector`/kiosk is missing, the rob prompt does not appear at the
kiosk, robbing does not produce a wanted level with dispatched police, or the wanted HUD is not visible for
`13_wanted_response.png`. Inspect the PNGs after running it; the images are the assertion for layout and rendering.
The 14 PNGs are regenerated by the run; only the images actually reviewed by a human/agent should be claimed as
visually inspected (v0.5.0: `01_main_menu.png`, `13_wanted_response.png`, `14_main_menu_after_session.png` were
inspected in this session's review; the rest were regenerated but not individually re-reviewed).

## 7. Manual QA checklist (native Windows)

Run this before calling a milestone done. Automated checks cover logic and flow; the items below cover real input and
the exported build. Items marked *(not yet done by a human)* have not been exercised by a person yet. The v0.3.0 solo
items in 7.1 still apply; the v0.4.0 co-op items are listed at the end of 7.1 and in 7.2/7.3.

### 7.1 Source run (editor F5 or CLI `--path .`)

- [ ] Main menu renders, Play has focus, keyboard navigation works, **Quit to Desktop** is visible and closes the app.
- [ ] Main menu shows the `CO-OP SESSION · LAN · UP TO 3 PLAYERS` panel with fields `OUTLAW` / `127.0.0.1` / `27015`,
      buttons `HOST CO-OP SESSION` / `JOIN SESSION`, the default status hint and the `BUILD 0.5.0 ... HEAT &
      POLICE PROTOTYPE` footer; layout is readable at 1280x720 and when maximised. *(not yet done by a human)*
- [ ] Entering a bad port or blank address shows the red `INVALID PORT — ...` / `INVALID ADDRESS — ...` status and stays
      on the menu. *(not yet done by a human)*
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
- [ ] Walk to the teal/orange **Quick Cash kiosk** just east of the spawn: `[F]  Rob Quick Cash` appears near the
      counter and disappears outside it; `F` robs it (v0.5.0, no cooldown): the HUD shows the amber `WANTED [##---]
      2/5` line, four police officers in blue jackets with cyan visors are dispatched ~30 m out and converge on the
      kiosk, and F3 shows the `WANTED` block (stars, heat, officers alive/target, kiosk). *(not yet done by a human)*
- [ ] While wanted, fire a shot (+8 heat, 3 stars, 6 officers); kill a police officer (+25 heat, 4 stars, 8 officers);
      the killed officer's body stays ~4 s before it is removed and replaced. *(not yet done by a human)*
- [ ] Let a living officer stand next to you on foot for ~1 s: the `BUSTED` banner appears at the top, the player
      respawns at the spawn with 100 hp and the pistol 12 / 48, the officers withdraw, and the banner hides after
      ~2.5 s. *(not yet done by a human)*
- [ ] Evade: stay away from the police; the heat holds for the 5 s grace period, then decays to 0 (~8/s from 4
      stars), the wanted HUD clears and the officers withdraw. *(not yet done by a human)*
- [ ] Die while wanted (guard or police fire, or a lethal fall): the wanted level clears immediately with no BUSTED
      banner, the officers withdraw, and the normal respawn follows. *(not yet done by a human)*
- [ ] **Co-op on one PC (2-3 source instances):** launch the project in three Godot instances (`--path .`); in one
      press `HOST CO-OP SESSION` (HUD shows `CO-OP · HOST · 1/3 · OUTLAW` and the host loads the Test Range at once);
      in the other two press `JOIN SESSION` with `127.0.0.1` and port `27015` (HUD shows `CO-OP · CLIENT · 2/3` then
      `3/3` with the roster names in slot order). Confirm each peer sees the other players as figures that move
      smoothly, walking uses allocated slot spawns, and F3 shows the `NETWORK` block with mode/slot/peers/roster.
      *(not yet done by a human)*
- [ ] Enter the parked car from one client: it appears driven on the host and the other client (hidden driver, car
      moves with replicated physics), the client sees the chase camera and driving HUD, a second player cannot enter
      the occupied car, and exiting places the driver beside the car on every peer. *(not yet done by a human)*
- [ ] Walk into the west yard from a client: the encounter turns `ACTIVE` on all peers, guards chase/shoot the
      nearest visible player, a client's shots damage guards (hit marker predicted locally, guard health bar updates
      on all peers), a client taking guard fire sees its own health drop and HUD state change, death shows the
      respawn countdown and respawns at that client's slot spawn, and clearing all guards shows `CLEARED` everywhere.
      *(not yet done by a human)*
- [ ] A fourth instance joining the full session is rejected with `JOIN FAILED — Session is full (3 players max).`
      and returns to a usable menu. *(not yet done by a human)*
- [ ] **Co-op Heat:** one client robs the kiosk; every peer shows the shared wanted label, the host's officers appear
      as moving replicas on the clients, and F3 shows the `WANTED` block on every peer. A client robbing from far
      away does nothing. A client dying while wanted clears the shared level everywhere and withdraws the officers.
      A host-local BUSTED or a client BUSTED: verify the banner appears on the arrested client (host-local BUSTED is
      documented as host-only). *(not yet done by a human)*
- [ ] While hosting, quit to menu (or close the window): the clients return to the main menu showing `Host ended the
      session.` (normal quit; an abrupt host kill shows `Disconnected from host.`) and usable controls. While a
      client, leave via pause -> Quit to menu: the host and remaining client see that player disappear and the
      vehicle it drove become empty. *(not yet done by a human)*
- [ ] Pause on the host while a client keeps playing: only the host's own view freezes (documented local-only pause).
      *(not yet done by a human)*

### 7.2 LAN co-op checklist (human, 2-3 PCs)

Not yet exercised by a human on real hardware - the automated test runs all four peers headlessly on loopback.

- [ ] Two or three Windows PCs on the same LAN, all running the same build (source or exported exe; note the source
      version and the exported version share protocol 2).
- [ ] Host PC: Windows Firewall prompted to allow the app on private networks (or UDP 27015 allowed); host shows
      `HOSTING on port 27015 — waiting for up to 2 players...` and plays normally.
- [ ] Client PCs enter the host's LAN IPv4 address (for example `192.168.1.20`) and port `27015`, join within a few
      seconds, and see the host and each other's proxies moving smoothly with acceptable latency on LAN.
- [ ] A wrong address shows `JOIN FAILED — Could not reach host at <addr>:<port>.` (or times out after 6 s with
      `Connection timed out.`) and re-enables the controls; a second host on the same port shows `HOST FAILED — ...`.
- [ ] A peer running a different build/protocol is rejected with the protocol-mismatch reason.
- [ ] Full co-op loop over LAN: walk together, one client drives the parked car with a passenger observing, yard
      fight from two positions, guard damage and player damage/respawn, cleared yard, a client robs the kiosk and
      everyone sees the shared wanted level and police replicas, a wanted death clears the team heat, client leaves,
      host quits (client menu shows `Host ended the session.`).
- [ ] Rough feel check: client driving latency, proxy interpolation smoothness, hit-marker accuracy versus guard
      health on the host, and whether any firewall/NAT/router configuration is needed on the test network.

### 7.3 Windows release build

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
- [ ] Host and join a co-op session from the exported exe (two or three runs on one PC over `127.0.0.1`, or across a
      LAN): the menu co-op panel, lobby-free immediate host load, client join, HUD co-op line, proxy movement, car
      enter/drive, combat replication and host quit/disconnect work as in the source run. *(not yet done by a human;
      the exported exe v0.5.0 was only booted with `--headless --quit`)*
- [ ] The Heat loop in the exported build: rob the Quick Cash kiosk, see the wanted HUD and police response, get
      BUSTED, evade and die while wanted, as in the source run. *(not yet done by a human; automated checks cover the
      source run only)*
- [ ] The process exits cleanly when quitting.
- [ ] Any antivirus/SmartScreen prompt is noted (the build is unsigned).

### 7.4 Legacy web build (retired, optional)

The v0.1.0 web export could be served with `node tools/serve_web.mjs` and opened in a Chromium-based browser. It is no
longer part of acceptance testing and receives no maintenance. It had one known unverified area: pointer lock / mouse
look in a normal top-level browser tab. The v0.2.0 vehicle work, v0.3.0 combat work and v0.4.0 co-op networking work
have not been tested on web (the retired web build predates all three; ENet co-op is desktop-only).

## 8. What was verified

### 8.1 Native checks (maintained, v0.5.0)

Full run on 2027-01-02: `powershell -NoProfile -ExecutionPolicy Bypass -File tools/run_tests.ps1 -WithVisualCapture`
(headless unit + integration smoke + 4-peer network test + windowed capture), graded PASS for all four steps
(unit, smoke, network and capture each passed their own checks; the run log is `artifacts/full_test_run.log`). That
full run was piped through `Tee-Object`, whose wrapper reported a non-zero pipeline status, so the unit + smoke +
network runner (`tools/run_tests.ps1` without capture) was run once more directly after the docs update: **exit code
0**, `134 tests run, 0 failed`, `357 checks run, 0 failed`, `TOTAL peers=4 checks=403 failures=0`, and BRAVO's menu
status again `Host ended the session.` (`artifacts/exit_code_check.log`).

| Check | How | Result |
| --- | --- | --- |
| Unit tests | full run (headless) | **134 tests, 0 failed** across 11 suites (17 + 2 + 14 + 19 + 9 + 14 + 8 + 9 + 22 + 9 + 11); new `test_wanted_state.gd` passes all 11 tests |
| Integration smoke test | same full run (headless `--fixed-fps 60`) | **357 checks, 0 failed**; solo flow from v0.3.0/v0.4.0 plus the v0.5.0 Heat phase (section 4, item 8); headless telemetry `nodes=371 static_mem=65.2 MB video_mem=0.0 MB fps=3364 draw_calls=0 primitives=0` |
| Network integration test | same full run (`tools/run_network_test.ps1` invoked by the runner) + three standalone `tools/run_network_test.ps1` runs on the final code before it + one final non-capture `tools/run_tests.ps1` run after the docs were updated | **4 peers, 403 checks, 0 failures**, all peers exit 0 (host 130, reject 31, bravo 150, charlie 92), no timeouts; in all five recorded runs BRAVO's menu status after the host quit was `Host ended the session.` (coverage in section 5) |
| Windowed visual capture | same full run (`-WithVisualCapture`) | **14 PNGs at 1280x720** + `perf_native.json`; `01_main_menu.png`, `13_wanted_response.png` and `14_main_menu_after_session.png` were visually inspected (menu shows `BUILD 0.5.0 ... HEAT & POLICE PROTOTYPE`; the wanted shot shows `WANTED [##---] 2/5` and the kiosk rob prompt); the other 11 images were regenerated but not individually re-reviewed this milestone; perf sample (single solo sample taken while driving): **1154 fps**, 146 draw calls, 6,686 primitives, 371 nodes, 451 objects, 82.6 MB static memory, 35.3 MB video memory, 1.844 ms process time, 0.511 ms physics; see [PERFORMANCE.md](PERFORMANCE.md) |
| Windows release export | `tools/export_builds.ps1 -Clean` (default target, release) on the final code | Exit 0; `exports/windows/ProjectOutlaw.exe` rebuilt at **v0.5.0**, **104,727,480 bytes** (~99.9 MiB), FileVersion 0.5.0.0 / ProductVersion 0.5.0; PCK lists 11 scenes, 35 scripts (29 game + 6 multiplayer scripts, including `wanted_state.gd`, `wanted_director.gd`, `wanted_sync.gd`), 1 shader, 4 data resources (1 vehicle + 3 weapons), 1 icon |
| Windows release build - boot | `exports/windows/ProjectOutlaw.exe --headless --quit` | Exit 0, ~1.1 s wall-clock, stdout `Godot Engine v4.8.stable.official...`, empty stderr. The exported exe was **only booted headlessly**; windowed launch, gameplay, Heat and co-op inside the exported build were **not** exercised this milestone |
| Engine exit warning | Observed in headless smoke, windowed capture, and network peer logs | `WARNING: 1 ObjectDB instance was leaked at exit` (one `RefCounted`) on the three network peers that load the world (host, bravo, charlie; reject has none) and in the smoke/capture runs; Godot's own exit code stays 0 |

v0.5.0 performance context: the capture sample is a single solo run while driving (the capture exercises no co-op);
the previous v0.4.0 stored sample read 1112 fps / 3.214 ms process / 55.6 MB video memory on the same machine, and the
sample varies run to run (see [PERFORMANCE.md](PERFORMANCE.md)). The v0.5.0 build is 34,168 bytes larger than v0.4.0's
104,693,312 bytes.

### 8.2 Historical checks

**v0.4.0 native checks (2027-01-01).** Full run: `powershell -NoProfile -ExecutionPolicy Bypass -File
tools/run_tests.ps1`, exit code 0, summary `PASS` for all three steps: unit **123 tests, 0 failed** across 10 suites;
integration smoke **311 checks, 0 failed** (`nodes=354 static_mem=63.3 MB video_mem=0.0 MB fps=3092`); network test
**4 peers, 339 checks, 0 failures** (host 104, reject 31, bravo 126, charlie 78); a separate capture-only run wrote
**13 PNGs** + `perf_native.json` (1112 fps, 146 draw calls, 6,694 primitives, 354 nodes, 455 objects, 81.4 MB static,
55.6 MB video, 3.214 ms process, 0.678 ms physics); Windows release export **104,693,312 bytes** at v0.4.0 (10 scenes,
32 scripts = 27 + 5 multiplayer, 1 shader, 4 data resources, 1 icon), headless boot exit 0. In that milestone the
client menu after a host quit read `Disconnected from host.` because the reliable notice raced the transport close
(fixed in v0.5.0 by the 0.25 s close flush, section 5).

**v0.3.0 native checks (2026-12-31).** Full run: `powershell -NoProfile -ExecutionPolicy Bypass -File
tools/run_tests.ps1 -WithVisualCapture`, exit code 0, summary `PASS` for all three steps.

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

Earlier v0.2.0/v0.1.0 evidence: **v0.2.0** (2026-12-30) - unit tests 57 / 0 across 5 suites, integration smoke 176 / 0,
windowed capture 10 PNGs, Windows release export 104,577,864 bytes at v0.2.0 and launched (menu/gameplay load clicked
through, driving in the exe not exercised by a human). **v0.1.0** - unit tests 12 / 0, integration 48 / 0, 7 PNGs,
debug Windows export produced and deleted, Windows release launch.

**v0.1.0 web-era checks (retired, historical).** The table below is the older, web-era record.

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
is retired. The v0.2.0 vehicle, v0.3.0 combat and v0.4.0 co-op code have not been exported or tested for web.

### 8.3 Not yet verified on native PC

- **Real human co-op on a LAN**: every network path has only been exercised by four headless processes on loopback
  (`127.0.0.1`). Real multi-PC LAN sessions, Windows Firewall prompts, router/switch behaviour, latency/jitter and
  human co-op feel (movement smoothing, driving latency, aiming at moving proxies) have **not** been verified.
- **Real human mouse + keyboard driving**: driving feel, steering response, handbrake slide behaviour, chase camera
  orbit/recentre by hand and exit placement by hand have only been exercised through injected input in automated runs,
  not by a person (solo; driving as a co-op client is verified only by the headless network test).
- **Real human mouse + keyboard combat**: aiming and firing feel, recoil, reload/weapon-switch feel, and reading
  tracers, hit markers and health in motion have only been exercised through injected input in automated runs, not by
  a person.
- **Physical gamepad input** (on foot, driving, combat, or the D-pad `rob` binding).
- **Human play of the Heat loop**: kiosk robbery by hand, the feel of police pursuit/aim/damage, the BUSTED 1 s
  proximity rule (including whether the 2.2 m radius feels fair), the 5 s grace / 8 heat/s decay pace, and reading
  the wanted HUD, F3 `WANTED` block and BUSTED banner in motion have only been exercised through automated checks
  with teleported/staged positions and synthetic input. Co-op BUSTED (banner on the arrested client, host-only local
  banner) is not covered by the automated network test at all.
- **Co-op Heat visual capture / performance**: there are no co-op screenshots and no measurements of the extra
  `WantedSync` traffic (heat/spawn/despawn/snapshot RPCs).
- **Gameplay inside the exported `ProjectOutlaw.exe`**: the v0.5.0 build was only booted with `--headless --quit`
  (exit 0, ~1.1 s); its window, menu, solo gameplay, Heat and co-op were not exercised. v0.3.0's exe was only launched
  (window observed). All gameplay is verified in source runs (smoke test, headless network test, windowed capture).
- **Co-op visual capture / performance**: there are no co-op screenshots and no co-op performance, bandwidth, latency
  or jitter measurements; the capture is a solo run (see [PERFORMANCE.md](PERFORMANCE.md)).
- **Protocol-mismatch rejection with a genuinely different build** and hostile/malformed network payloads: the
  mismatch string and validation code exist, but the network test runs a single build so it does not trigger a
  mismatch end-to-end; malformed-packet handling is verified only by unit tests of the pure validators.
- **Opening the project interactively in the Godot editor GUI** (the project has been loaded, imported, run, tested
  and exported through the Godot CLI).
- **Launching the debug Windows build** at v0.5.0 (not rebuilt for this milestone; the v0.1.0 one was not run either).
- **Low-end target hardware** (Ryzen 3 1200 / GTX 1650 / 8 GB RAM / HDD) and 1080p rendering performance; see
  [PERFORMANCE.md](PERFORMANCE.md).
- **Window resizing / fullscreen / multi-monitor / DPI scaling behavior.**

## 9. Known warnings and quirks

| Observation | Status |
| --- | --- |
| `WARNING: 1 ObjectDB instance was leaked at exit` after runs that use the threaded loader - the headless smoke test, the windowed capture and the host/bravo/charlie network peers (the reject peer that never loads a world has none) | Engine-level for our usage (one `RefCounted`); documented in [ARCHITECTURE.md](ARCHITECTURE.md) section 13. Godot's own exit code is 0. Re-check after engine updates |
| PowerShell prints a `NativeCommandError` / `RemoteException` wrapper around that stderr warning when Godot's stderr is redirected (`2>&1` or `2>`) | Cosmetic: the wrapper is the leaked-object warning text, not a failed command; the test scripts ignore stderr text and judge the exit code plus the `RESULT` line |
| Network peer stdout redirected to a file looks empty or truncated while running (and `print()` ordering differs) | `print()` is block-buffered when stdout is redirected; the four peers therefore coordinate through atomic flag files in `artifacts/network_test/flags/` and only print their final `RESULT` line |
| Host-close notice race (fixed in v0.5.0) | Earlier builds could show `Disconnected from host.` instead of `Host ended the session.` when the host quit to menu, because closing ENet in the same call could drop the reliable `_host_closed` RPC. The first fix (wait 2 process frames) still failed in a headless run (>1000 fps makes 2 frames ~2 ms). `NetworkSession.end_session()` now pumps the multiplayer API once and keeps the transport open for `CLOSE_FLUSH_SECONDS = 0.25` s of real time; the network test still accepts either message, and BRAVO's log read `Host ended the session.` in three standalone runs, the full run and a final non-capture run after the change. An abrupt host process death still resolves as `Disconnected from host.` (section 7.2 of [ARCHITECTURE.md](ARCHITECTURE.md)) |
| Headless telemetry shows `draw_calls=0`, `video_mem=0.0`, `primitives=0` (and a meaningless `fps`) | Expected: headless uses a dummy display; use the windowed capture or in-game F3 overlay for rendering numbers |
| Traffic collision check ends with the parked car at 0/0 health after being rear-ended at 8.4 m/s | Observed and reported by the smoke test as INFO, not asserted as a tuning goal; damage scales are not tuned for a rear-end from the traffic car yet |
| `prompt is grounded before jumping` / order-dependent checks | If one fails, earlier failures usually explain it; read the first FAIL line |
| Full test run log shows `CAPTURE perf` with only the first six shots listed | The printed line is captured right after `06_vehicle_driving.png`; `perf_native.json` is written at the end and lists all 14 shots |
| v0.3.0 final-run capture sample read 707 fps while three earlier v0.3.0-tree runs read 1067-1208 fps | Historical run-to-run variance on an uncapped sub-millisecond frame; recorded in [PERFORMANCE.md](PERFORMANCE.md). The single v0.4.0 sample read 1112 fps and the single v0.5.0 sample reads 1154 fps; neither is treated as a like-for-like comparison because only one sample was taken per milestone |
| Stale `artifacts/screenshots/13_main_menu_after_session.png` from v0.4.0 | v0.5.0 renumbered the final menu shot to `14_main_menu_after_session.png` and inserted `13_wanted_response.png`; `artifacts/` is git-ignored, so an old `13_main_menu_after_session.png` can remain beside the current files after upgrading and should be ignored or deleted |
| Network peers must not use `--fixed-fps` | The four peers run in real time; `--fixed-fps` would desynchronise the wall-clock waits and the 30 Hz/20 Hz cadence assumptions of the network test |
| *(Legacy web)* F3 overlay showed `Static mem 0.0 MB` | `Performance.MEMORY_STATIC` was not reported in the web build; not relevant to native PC |

## 10. Adding tests

- **Unit:** add `tests/unit/test_<thing>.gd` extending `res://tests/test_suite.gd` with `test_*` methods, then append
  its path to `SUITE_PATHS` in `tests/test_runner.gd`. Keep logic in pure classes so it can be tested this way.
- **Integration:** extend `tests/integration/smoke_flow.gd` with new `_check()` steps. Use `_wait_until()` for
  simulation-dependent conditions and `_wait_until_real()` for anything involving background threads or wall-clock time.
  For physics bodies, teleport through the body's `_integrate_forces` path (or wait for it to settle) rather than
  writing `global_transform` directly from a test coroutine. For one-shot input actions under `--fixed-fps 60`, hold
  the action for two physics ticks (see `_press_physics_action()`), not one.
- **Network:** extend `tests/network/net_peer.gd` role coroutines or add a new role in `tools/run_network_test.ps1`
  (`New-PeerArgs` / the peer table) and add the peer's expected check count / `RESULT` parsing. Peers run the real
  `main.tscn` headlessly in real time (never `--fixed-fps`), wait for each other with flag files
  (`write_flag` / `wait_flag` in `--flagdir`, atomic tmp+rename) rather than stdout, and fail fast through the shared
  `abort` flag. Every new RPC should validate its sender and arguments on the host and be covered by a unit test if
  the validation is pure (`NetRules`); bump `NetRules.PROTOCOL_VERSION` when the RPC layout changes.
- **Replica / health checks:** freed nodes and proxies cannot be compared reliably with `!= null` (a freed object
  reference is not `null` in GDScript); use `not is_instance_valid(ref)` or the null-returning accessors such as
  `NetworkSession.players.get_proxy(peer_id) == null`. Lambdas capture local scalars by value, so signal counters
  observed from a lambda must live in a `Dictionary` or an array. GDScript here uses no backslash line continuation.
- `--headless --check-only --script <file>` is not a reliable syntax check for scripts that reference autoloads
  (`GameManager`, `EventBus`, `NetworkSession`); run the unit suite or the boot test instead.
- **Visual:** add a `_snapshot("NN_name.png")` step in `tests/visual/capture_screens.gd` if a new screen or state
  should be reviewed; extend the `_fail()` conditions when the new shot depends on a game state.
- Never claim a check passed unless it was actually run and its output observed.
