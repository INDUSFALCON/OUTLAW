# Project Outlaw

Native PC (Windows) three-player cooperative open-world crime game set in the fictional state of San Cordova.
Built with **Godot 4.8-stable**, **GDScript only**, on the **Compatibility** renderer.

> **Platform direction (2026-12-29): native PC only.**
> Development now targets **Windows x86_64 desktop** exclusively. The browser-first approach and the web export are
> retired from active development, acceptance criteria and testing; this decision supersedes the browser-first parts of
> the original GDD/TDD and master prompt. The v0.1.0 web preset, web loading fallback and `tools/serve_web.mjs` remain
> in the repository as *unmaintained legacy* until they are cleaned up; do not build new features on them.

> **Status: v0.5.0 - wanted level & police response prototype (Milestone 06, "Heat").**
> This is still a prototype, not a playable game. On top of the v0.1.0 foundation (one generated test range, one local
> third-person character, menu/loading/pause flow, Windows build, automated checks, telemetry), the v0.2.0 vehicle
> prototype (drivable arcade sedan with damage and a looping traffic car), the v0.3.0 combat prototype (west-side
> combat yard, guards, firearms, health) and the v0.4.0 **LAN co-op session for up to three players** (host + two
> clients over Godot's built-in ENet multiplayer, host-authoritative guard AI, vehicle physics, hit resolution and
> encounter), the Test Range now has a **wanted level and police response**: rob the Quick Cash kiosk to earn heat and
> stars, get chased by dispatched police officers, get `BUSTED` or evade the heat, with the wanted level replicated in
> co-op. Melee, a cover system, missions, save data, audio, matchmaking, relay/NAT traversal and a dedicated server are
> not implemented.

## What works today

- **Application flow:** main menu -> loading screen -> Test Range -> pause -> resume -> quit to menu -> re-enter.
  Solo **PLAY** is unchanged and never touches the network code.
- **Co-op networking (new in 0.4.0):**
  - **LAN session for up to 3 players:** the main menu has a `CO-OP SESSION · LAN · UP TO 3 PLAYERS` panel (callsign
    default `OUTLAW`, host address default `127.0.0.1`, port default `27015`, `HOST CO-OP SESSION` / `JOIN SESSION`).
    One player hosts (slot 0) and up to two clients join slots 1 and 2; a fourth joiner is cleanly refused with
    `JOIN FAILED — Session is full (3 players max).` All peers must run the same build/protocol. Built on Godot's
    high-level multiplayer API and `ENetMultiplayerPeer` (no new dependency).
  - **Authority:** the host owns guard AI, the encounter lifecycle, vehicle physics/drivers, the wanted level and
    police AI, and hit resolution. Each peer owns its own player's locomotion, ammo/recoil, fire-rate and health pool;
    the host validates client shots (sender in roster, alive and on foot, known weapon id, finite origin within 6 m of
    the shooter, at most 16 pellets per shot, directions near unit length), kiosk robbery requests (proxy on foot near
    the kiosk) and resolves their damage.
  - **Replication:** player snapshots at 20 Hz (position, velocity, yaw, dead/driving/aiming/moving/sprinting flags,
    vehicle index, health), vehicle snapshots at 20 Hz (transform, velocities, engine/body health) with 30 Hz drive
    input for remote drivers (0.3 s timeout), guard snapshots at 10 Hz, police officer snapshots at 10 Hz, wanted heat
    reliably on change (stars/wanted or ≥1 heat point) with a 0.5 s heartbeat, and a 0.5 s heartbeat for slow state
    (encounter status, vehicle drivers, police spawns, roster). Remote players appear as interpolated
    `RemotePlayer_<peer id>` proxies; client vehicles are frozen `STATIC` replicas; guards, police officers and the
    encounter are inert replicas that mirror the host. Protocol version is **2** (v0.4.0 was 1).
  - **Damage:** guard hits on a remote proxy are routed to the owning client (`PlayerSync.route_damage_to_owner`),
    which applies them to its own health pool and replicates the result. Vehicle health replicates to client replicas
    through `VehicleDamage.sync_health`.
  - **Co-op UI:** the HUD shows `CO-OP  ·  HOST/CLIENT  ·  n/3  ·  NAME / NAME` while a session is active; F3 adds a
    `NETWORK` block (mode, slot, peers, roster). Join errors, full sessions, protocol mismatches, timeouts
    (`Connection timed out.` after 6 s), a closed host and returns to the menu are reported on the menu status line.
- **Wanted level & police response (new in 0.5.0, "Heat"):**
  - **Quick Cash kiosk:** a kiosk sits just east of the spawn at `(6.5, 14.5)`. Standing on foot within 3.2 m shows
    `[F]  Rob Quick Cash`; pressing `F` robs it and starts a wanted level at 40 heat / 2 stars.
  - **Heat and stars:** heat runs 0-100, stars are `ceil(heat / 20)` (0-5) and the police target is 2 officers per
    star. Robbery is the only crime that starts a wanted level; while wanted, player gunfire adds +8 (once per 0.35 s),
    guard kills +20 and police kills +25. After 5 s without a crime, heat decays at 8/s; reaching 0 clears the wanted
    level and withdraws the police ("evade"). Player death also clears it.
  - **Police:** dispatches the target number of officers (`Police Officer`, blue placeholder figure, 70 hp) on a 30 m
    ring around the crime scene. They pursue by sight and gunfire hearing like guards, are re-alerted to the crime
    scene every 2 s, and dead officers are removed after 4 s and replaced up to the star target. Excess officers are
    withdrawn when stars drop.
  - **BUSTED:** standing on foot within 2.2 m of a living officer for 1 s gets the player `BUSTED`: a 2.5 s `BUSTED`
    banner, wanted level cleared, police withdrawn and a respawn at the slot spawn with full health and a fresh loadout.
  - **Heat HUD:** a `WANTED [##---] 2/5` label in the location panel (amber at 1-2 stars, red at 3+), the rob prompt,
    and the `BUSTED` banner; F3 adds a `WANTED` block (stars, heat, officers alive/target, kiosk position).
  - **Co-op:** the host owns heat and police AI; clients see the wanted label, officer replicas, police tracers and
    the `BUSTED` banner, can rob from the kiosk (validated on the host against their proxy), and a client's death
    clears the shared wanted level.
- **Third-person character:** camera-relative walk (4.5 m/s), sprint (7.5 m/s), jump (7.0 m/s launch speed), gravity,
  acceleration/braking, orbit camera with spring-arm collision, mouse look (pointer lock) and gamepad look.
- **Combat (since 0.3.0):**
  - **Weapons:** three data-driven hitscan firearms with a shared `WeaponData` / `WeaponState` interface - **Vanguard
    P9** pistol (12 / 48, semi-auto), **Rangeback 12** shotgun (6 / 24, 8 pellets per shell) and **Cougar AR** carbine
    (30 / 90, automatic). Each shot is a camera-centre hitscan ray with deterministic cone spread, range damage falloff
    and camera recoil. Switching weapons (`Q` / mouse wheel) cancels a reload and keeps each weapon's ammo state.
  - **Aiming:** hold right mouse button (or left trigger) for an over-the-shoulder aim view: shorter spring arm,
    narrower FOV, shoulder offset along the camera's right vector, tighter spread (x0.45), slower movement and the
    `AIMING` player state.
  - **Firing and reloading:** `R` reloads from reserve over the weapon's reload time (1.4 / 1.9 / 2.2 s); the HUD and
    crosshair show a reload ring and timer, and firing is blocked while reloading. Reload is rejected with a full
    magazine or empty reserve. Hit markers and short-lived tracers confirm hits.
  - **Health:** the player has 100 hp, regenerates 8 hp/s after 4 s without damage, and dies at 0 hp (`DEAD`). Two
    seconds later the player respawns at the start point with full health and a fresh loadout. Aim/reload/shoot are
    inert while driving or dead.
  - **Combat yard (west side):** three guards (`Yard Guard A/B/C`, 60 hp each) patrol around their spawn points with a
    vision cone + line-of-sight check and hearing through the shared `EventBus.gunshot_fired` event. They use a
    lightweight state machine: patrol, alert (requests assistance), attack (hitscan fire with reaction delay),
    retreat when badly hurt, search the last known position, return home. The yard's `CombatEncounter` stays dormant
    (guards do not engage) until the player comes within 13 m of the yard centre `(-34, 0, 14)`, or until a dormant
    guard is damaged - shooting one wakes the whole yard. Defeating all three reports `CLEARED`.
  - **Combat HUD:** weapon panel (name, category, magazine / reserve, status), health panel, spread-aware crosshair
    with hit marker and reload ring, combat control hints, and encounter status (`DORMANT` / `ACTIVE n/3` / `CLEARED`).
    F3 adds a `COMBAT` block (weapon, ammo, shots, yard status, active tracers).
- **Vehicles (since 0.2.0):**
  - **Enter / exit:** walk up to the parked **Vantage S4** sedan; an `[E]  Enter Vantage S4` prompt appears. `E` seats
    the player (hidden passenger on the seat anchor, collision off) and hands the view to the vehicle's chase camera;
    `E` again exits at the first clear spot (driver door, passenger door, rear, front, roof fallback).
  - **Driving:** throttle / brake-reverse / steer / handbrake / reset upright on Godot's native `VehicleBody3D` with four
    raycast wheels, speed-sensitive steering, drive-force falloff toward 32 m/s top speed, handbrake that locks the rear
    wheels and lowers rear grip, and a parking brake while empty. Reset (`R`) flips an overturned car back onto its
    wheels or stops an upright car in place.
  - **Chase camera:** collision-aware spring-arm camera behind the car; mouse / right stick orbits and recentres behind
    the car while moving.
  - **Damage:** impacts above a 5.5 m/s delta-v threshold damage body (frontal bonus) and engine (frontal only). Engine
    death disables drive; body at zero wrecks the car, which then cannot be driven or entered.
  - **Traffic:** a second, non-enterable sedan follows a looping octagon on the east side of the test range at 8 m/s,
    slows for corners, brakes to a stop behind a pedestrian or stationary car (speed-aware stop window), waits, and
    resumes when the road is clear.
- **Performance overlay (F3):** FPS, frame and physics time, draw calls, primitives, objects, nodes, memory, renderer,
  plus player telemetry, a vehicle block while driving, a combat/yard block on foot, a `WANTED` block (stars, heat,
  officers alive/target, kiosk) and a `NETWORK` block in a co-op session (mode, local slot, peers `n / 3`, roster
  names in slot order).
- **Windows build:** x86_64 release executable with embedded PCK (`exports/windows/ProjectOutlaw.exe`).
- **Automated checks:** 134 headless unit tests across 11 suites, a 357-check headless integration smoke test
  (application flow, player, traffic, vehicles, combat and enemy AI, wanted/police response), a 4-peer headless LAN
  network integration test (403 checks: host, two clients and a rejected joiner, 0 failures) and a windowed visual
  capture that saves 14 screenshots plus a performance JSON.
- **Legacy (not maintained):** the v0.1.0 Web export preset (`exports/browser/`) and its tooling still exist in the
  repo.

## Quick start

Prerequisites for the supported native PC target:

| Tool | Version used | Needed for |
| --- | --- | --- |
| Godot | **4.8-stable** (standard build, not .NET) | running, testing, exporting |
| Godot export templates | **4.8.stable** (added through the editor or installed in the user templates folder) | Windows export (`windows_release_x86_64.exe`, `windows_debug_x86_64.exe` and console wrappers) |
| PowerShell | 5.1+ (Windows PowerShell is sufficient) | `tools/run_tests.ps1`, `tools/export_builds.ps1` |
| Git | any recent version | version control |

Node.js 18+ is only needed if you deliberately run the legacy `tools/serve_web.mjs` helper for the unmaintained web
export.

### Run from source

- **Editor:** import `project.godot` in Godot 4.8, then press **F5** (main scene: `res://scenes/application/main.tscn`).
- **Command line:**

  ```powershell
  & 'G:\Tools\Godot\4.8-stable\Godot_v4.8-stable_win64.exe' --path .
  ```

### Controls

On foot:

| Action | Keyboard / mouse | Gamepad |
| --- | --- | --- |
| Move | `W` `A` `S` `D` or arrow keys | Left stick |
| Sprint | `Shift` | Right shoulder button (RB / R1) |
| Jump | `Space` | Bottom face button (A / Cross) |
| Interact / enter vehicle | `E` | Left face button (X / Square) |
| Rob Quick Cash kiosk | `F` (near the kiosk) | D-pad up |
| Aim / fire | Right mouse button / left mouse button | Left trigger / right trigger |
| Reload | `R` | Top face button (Y / Triangle) |
| Next / previous weapon | `Q` or mouse wheel down / mouse wheel up | D-pad right / D-pad left |
| Camera | Mouse (pointer captured while playing) | Right stick |
| Performance overlay | `F3` | Back / Select |
| Pause / resume | `Esc` or `P` | Start |

Driving (same movement keys, re-used for the car):

| Action | Keyboard / mouse | Gamepad |
| --- | --- | --- |
| Throttle | `W` or `Up` | Left stick up |
| Brake / reverse | `S` or `Down` | Left stick down |
| Steer | `A` `D` or `Left` `Right` | Left stick left / right |
| Handbrake | `Space` | Bottom face button (A / Cross) |
| Reset upright / stop | `R` | D-pad down |
| Exit vehicle | `E` | Left face button (X / Square) |
| Look / recentre | Mouse | Right stick |
| Pause / resume | `Esc` or `P` | Start |

Pausing releases the mouse so the pause menu can be used; resuming (by button or `Esc`/`P`) captures it again.

### Play co-op (LAN, up to 3 players)

1. Every player runs the **same build** (same version and network protocol). All players need a copy of the project
   (or exported exe) on the same LAN; there is no matchmaking, lobby or relay in this prototype.
2. One player presses **`HOST CO-OP SESSION`** on the main menu. The host loads the Test Range immediately and can
   play while waiting; up to two clients can join at any time. Hosting uses UDP port `27015` by default.
3. Each other player enters the host's LAN IP address (or `127.0.0.1` for a second instance on the same PC) and the
   same port, sets a callsign, and presses **`JOIN SESSION`**. The client loads the Test Range once the host accepts.
4. A fourth joiner is rejected with `Session is full (3 players max).` A wrong protocol/build is rejected with a
   protocol-mismatch message; an unreachable host fails with `Could not reach host at ...` or `Connection timed out.`
   Windows Firewall may ask to allow the app on private networks the first time it hosts.
5. On the same PC you can test locally with two or three Godot instances (`--path .` in separate terminals or the
   editor plus one CLI run) joining `127.0.0.1`; the automated network test does exactly this headlessly.

The host controls guards, vehicles, hit resolution, the encounter, the wanted level and police AI, so clients see the
host's world state (interpolated). Quitting to the menu on the host ends the session for everyone: the host flushes
the reliable close notice for 0.25 s before closing ENet, so a normal quit reports `Host ended the session.` on
clients; an abrupt host process death still falls back to ENet's disconnect timeout (`Disconnected from host.`).
**Pause is local
only** in this prototype: pausing on one peer does not freeze the others. Client movement, ammo, fire-rate and health
regeneration are client-authoritative (only the shot, vehicle and kiosk-robbery requests listed above are validated by
the host), so treat this as a LAN prototype, not an anti-cheat design. The wanted level is shared by the whole team,
and a client's death report is trusted by the host once that client has a player proxy.

### Run the tests

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools/run_tests.ps1
```

By default this runs the headless unit tests, the integration smoke test **and** the four-peer headless network
integration test (`tools/run_network_test.ps1`). Use `-SkipNetwork` to omit the network test, or
`tools/run_network_test.ps1 -Port 27015 -TimeoutSeconds 120` to run it alone. Add `-WithVisualCapture` to also run
the windowed screenshot/performance capture (needs a desktop session).
Godot is located through `-Godot <path>`, then `$env:GODOT_BIN`, then the pinned local install, then `godot` on `PATH`.
See [docs/TESTING.md](docs/TESTING.md).

### Build

```powershell
# Release export for the supported target: exports/windows/ProjectOutlaw.exe
powershell -NoProfile -ExecutionPolicy Bypass -File tools/export_builds.ps1
```

The script defaults to `-Target windows`. The legacy Web preset can still be exported with `-Target web` or
`-Target all`, but it is not part of current acceptance testing. Exports are git-ignored build outputs. Details,
including debug exports (`-Mode debug`), output folders and manual Godot CLI commands, are in
[docs/BUILD_AND_EXPORT.md](docs/BUILD_AND_EXPORT.md).

## Repository layout

```text
project.godot            Engine/project settings (1920x1080 viewport, gl_compatibility, input map, physics layers)
export_presets.cfg       "Windows Desktop" (active) and "Web" (legacy) export presets
icon.svg                 Original Project Outlaw icon

data/
  vehicles/sedan.tres    "Vantage S4" VehicleData tuning (handling, wheels, grip, durability)
  weapons/               WeaponData tuning: pistol.tres (Vanguard P9), shotgun.tres (Rangeback 12), carbine.tres (Cougar AR)

scripts/
  application/main.gd    Screen flow, world loading, pause state, co-op host/join session flow
  systems/               GameManager and EventBus autoloads; WantedState (pure heat/star rules) and WantedDirector (Heat authority)
  multiplayer/           NetRules (pure session/shot rules), NetworkSession autoload (ENet host/join, roster, RPC protocol),
                         PlayerSync, VehicleSync, CombatSync, WantedSync (replication nodes owned by NetworkSession)
  player/                PlayerController (movement, camera, vehicles, health, kiosk robbery, BUSTED, remote-proxy and client-driving modes) and PlayerStateMachine (pure states)
  combat/                PlayerCombat, WeaponData, WeaponState, WeaponBallistics, HealthPool, EnemyStateMachine, CombatEncounter, CombatFx
  ai/enemy_controller.gd Guard/police AI: perception (all players), combat, EnemyStateMachine execution, engagement gating, kill attribution, network replica mode
  vehicle/               VehicleController, VehicleData, VehicleDamage, VehicleExit, VehicleCamera, TrafficPathFollower
  ui/                    MainMenu (solo + co-op panel), LoadingScreen, PauseMenu, Hud (incl. co-op line and Heat widgets), Crosshair, DebugOverlay scripts
  world/test_range.gd    Generates the blockout test range from a declarative table (incl. the Quick Cash kiosk)
  missions/              Empty placeholder for later systems

scenes/
  application/main.tscn  Root scene: WorldRoot + all UI layers
  player/player.tscn     Placeholder capsule character, segmented primitive visual, SpringArm3D camera rig, Combat node
  ai/enemy.tscn          Placeholder guard: capsule body, primitive figure and gun, EnemyController
  ai/police_officer.tscn Placeholder police officer: same rig with blue jacket/cyan visor, EnemyController with is_police = true
  vehicles/sedan.tscn    Vantage S4 sedan: VehicleBody3D, four wheels, primitive body, chase camera rig
  world/test_range.tscn  Test range root, env/sun, player spawn, parked + traffic sedans, CombatEncounter (guards), CombatFx, WantedDirector
  ui/*.tscn              Menu (with co-op panel), loading, HUD (weapon/health/crosshair/encounter/wanted/rob prompt/BUSTED/co-op line), pause and debug overlay scenes
  missions/              Empty placeholder

assets/
  environment/materials/ground_grid.gdshader   World-space measurement grid shader
  animations/ audio/ buildings/ characters/ ui/ vehicles/ weapons/   Empty placeholders

resources/ maps/         Empty placeholders (interiors, roads, sectors)
tests/
  test_runner.gd, test_suite.gd   Zero-dependency unit test runner and base class
  unit/                  11 suites: PlayerStateMachine, GameManager, VehicleDamage, TrafficPathFollower, VehicleExit,
                         WeaponState, HealthPool, WeaponBallistics, EnemyStateMachine, SessionRules (NetRules + replicas),
                         WantedState (heat, stars, crimes, grace, decay, replica)
  integration/           Headless smoke test of the real main scene (app flow, player, traffic, vehicles, combat, AI, Heat)
  network/               4-role headless LAN test (net_peer.tscn/.gd) run by tools/run_network_test.ps1 (incl. co-op Heat)
  visual/                Windowed screenshot + performance capture (14 shots)
tools/
  run_tests.ps1          Runs the automated checks (unit, integration, network; optional visual capture)
  run_network_test.ps1   Launches the four headless network peers and reports per-peer check totals
  export_builds.ps1      Release/debug exports (Windows by default; legacy Web still available)
  serve_web.mjs          Legacy static server for the retired web export
docs/                    Architecture, build, testing, coding standards, performance, assets, changelog
exports/, artifacts/     Git-ignored build outputs / captures (each has a .gdignore marker)
```

## Documentation

| Document | Contents |
| --- | --- |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | Runtime structure, scene flow, loading, pause model, player design, vehicles, combat and enemy AI, wanted level/police response ("Heat"), co-op networking, test range, extension points |
| [docs/BUILD_AND_EXPORT.md](docs/BUILD_AND_EXPORT.md) | Windows export (supported), helper scripts, manual export, legacy web export notes |
| [docs/TESTING.md](docs/TESTING.md) | Test layers, commands, unit/smoke/network coverage, native QA checklist, what was verified, legacy web notes |
| [docs/CODING_STANDARDS.md](docs/CODING_STANDARDS.md) | GDScript, scene, platform, multiplayer, testing and Git rules |
| [docs/PERFORMANCE.md](docs/PERFORMANCE.md) | How performance is measured and what the current numbers do (and do not) prove |
| [docs/ASSET_LICENSES.md](docs/ASSET_LICENSES.md) | Provenance and license register for every asset |
| [docs/CHANGELOG.md](docs/CHANGELOG.md) | Version history and direction changes |
| [docs/ROADMAP_30_DAY.md](docs/ROADMAP_30_DAY.md) | Confirmed 30-day plan to turn v0.5.0 into a complete low/medium-poly small game (v0.6.0 at Day 14, v0.7.0 at Day 30), plus the later-expansion plan |

Design references: `PROJECT_OUTLAW_GDD_TDD_v1.md` (GDD/TDD) and `PROJECT_OUTLAW_MASTER_PROMPT_v1.md`, superseded on
browser-first delivery by the native-PC-only decision above. (Both reference files are absent from this repository.)
The v0.5.0 "Heat" wanted-level/police-response prototype is documented in
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) section 6.8 (rules and director) and section 7.8 (co-op replication); the
v0.4.0 co-op networking prototype is in section 7. The agreed next phase is the 30-day build described in
[docs/ROADMAP_30_DAY.md](docs/ROADMAP_30_DAY.md) (a complete compact low/medium-poly game by Day 30, with a one-district
v0.6.0 at Day 14 and later expansion planned after Day 30). System-specific documents suggested by the master prompt
(world streaming, save system, performance budget) will be added when those systems exist; this repository documents
only what is implemented.

## Scope boundaries (what is intentionally not here yet)

- **Co-op networking prototype limits (v0.4.0, updated in v0.5.0):** LAN only (no relay, NAT traversal, matchmaking,
  lobby, ready-up, chat, voice, dedicated server or reconnect/resume); all peers must run the same build and protocol
  version (**2** since v0.5.0); at most 3 players (host + 2 clients); pause is local only and does not freeze remote
  peers; client movement, ammo/fire-rate and health regeneration are client-authoritative and not host-validated (the
  host validates shot sender/roster/alive/on-foot/weapon id/origin <= 6 m/pellet cap 16/direction length, vehicle
  enter/exit/reset requests with 30 Hz drive input and a 0.3 s timeout, and kiosk robbery requests against the proxy);
  remote proxies are non-colliding and hidden while driving or dead; client hit markers/tracers use local replica
  positions before the host's authoritative result; late joiners converge from heartbeats rather than a full state
  snapshot; a normal host quit pumps the multiplayer API and keeps the transport open for 0.25 s (`CLOSE_FLUSH_SECONDS`)
  so the close notice is flushed before ENet closes (a delay, not an acknowledgement), while an abrupt host process
  death still falls back to ENet's disconnect timeout; no co-op/network performance or bandwidth/latency measurements
  exist yet.
- **Wanted level / police response prototype limits (v0.5.0, "Heat"):** one **shared team wanted level** on the host
  (no per-player heat; any player's death clears it for everyone); heat broadcasts are coarse (reliable update on
  star/wanted change or a whole heat point, plus a 0.5 s heartbeat, so clients can lag by up to ~1 heat point); the
  host trusts a client's death report once the sender has a proxy; police officers reuse the guard AI (straight-line
  pursuit by sight and gunfire hearing) with no unique tactics, patrol routes, vehicles, sirens or reinforcements
  beyond the star target; only the Quick Cash kiosk can be robbed (no cooldown, animation, cash reward or persistent
  state), and there are no other crimes, missions or witnesses; police spawn on a fixed 30 m ring clamped to +/-50 m,
  not geometry-checked; co-op BUSTED (banner/arrest RPCs) and police-shot FX replication are not covered by the
  automated network test, and a host-local BUSTED shows the banner on the host only.
- **Combat prototype limits:** no melee, no dedicated cover-snap/take-cover system (guards retreat away from the player
  and cover crates exist in the yard as geometry but are not read as tactical cover), no weapon pickup/inventory, no
  weapon models, animations or audio, and no player-vs-vehicle gunfire damage. Guards are one archetype with fixed
  stats; there are no reinforcements, squads, patrol routes beyond the yard loop, or NPCs outside the yard.
- No missions, interiors, world streaming, or civilian pedestrians. Traffic is one car following a hand-authored
  waypoint loop, not a traffic system.
- No vehicle variety, tuning UI, repair interaction, vehicle audio, wheel rotation visuals or deformation.
- No save system, settings menu, audio, animation rig, launcher, or online services.
- The character, guards, police officers and the Vantage S4 are placeholders built from Godot primitives; the test
  range is a blockout, not San Cordova.
- No code license has been chosen yet; all code and assets in this repository were created for this project unless
  listed otherwise in [docs/ASSET_LICENSES.md](docs/ASSET_LICENSES.md).
