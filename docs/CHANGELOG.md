# Changelog

All notable changes to Project Outlaw. Format loosely follows Keep a Changelog; versions follow the project version in
`project.godot` (`application/config/version`).

## [0.5.0] - 2027-01-02

Milestone 06: wanted level and police response ("Heat") prototype. The Test Range gains a **Quick Cash** kiosk to rob,
a 0-100 heat / 0-5 star wanted level with decay ("evade"), police officers dispatched around the crime scene, a
`BUSTED` arrest/respawn rule, wanted HUD widgets (wanted label, rob prompt, BUSTED banner) and an F3 `WANTED` block.
In co-op the host owns heat and police AI: a fourth sync node (`WantedSync`) replicates heat, officers, spawns,
BUSTED and police gunfire FX to clients, and clients can request the robbery from the kiosk. Protocol version is bumped
to 2. The milestone also fixes two Milestone 05 test races (host-close flush and the CHARLIE driver-seat check).

> Scope note: `PROJECT_OUTLAW_GDD_TDD_v1.md` and `PROJECT_OUTLAW_MASTER_PROMPT_v1.md` are not present in the repository
> and no Milestone 06 direction/spec answer was received, so this milestone implements a designed **wanted-level and
> police-response prototype** with its limits listed below rather than a claim of matching an unseen M06 spec.

### Added

- **Heat rules** (`scripts/systems/wanted_state.gd`, pure `RefCounted` `WantedState`): heat `0..MAX_HEAT (100)`, stars
  `ceil(heat / HEAT_PER_STAR (20))` capped at `MAX_STARS (5)`, `get_officer_target()` = stars × `OFFICERS_PER_STAR (2)`;
  crime table `robbery +40` (the only crime that starts a wanted level), `gunshot +8` (while wanted only, once per
  `GUNSHOT_COOLDOWN (0.35 s)`), `guard_kill +20`, `police_kill +25` (both while wanted only); decay grace
  `DECAY_GRACE (5.0 s)`, then `DECAY_RATE (8.0 heat/s)`; `tick(delta)`, `clear_wanted()`, replica mode
  (`set_replica`, `apply_remote_heat`, ignores local crimes/decay, ignores non-finite heat), `get_wanted_text()`
  (`WANTED [##---] 2/5`), signals `changed`, `stars_changed`, `crime_committed`, `wanted_cleared`.
- **Wanted director** (`scripts/systems/wanted_director.gd`, `WantedDirector` `Node3D` in group `wanted_director`,
  authored in `test_range.tscn` at `kiosk_position (6.5, 0, 14.5)`): solo/host authoritative, client passive replica
  (`set_network_replica`, `apply_remote_heat`, `is_authority`, `is_network_replica`); `request_robbery(player)` and
  host-validated `host_request_robbery(proxy)` (proxy alive, on foot, within `KIOSK_PROMPT_RADIUS 3.2` +
  `ROB_RANGE_TOLERANCE 2.0` m of the kiosk); dispatches `OFFICERS_PER_STAR × stars` officers from
  `scenes/ai/police_officer.tscn` on a `POLICE_SPAWN_RADIUS 30 m` ring around the crime origin (8 directions, clamped
  to ±`MAP_LIMIT 50`, re-alerted to the crime scene every `RETARGET_INTERVAL 2.0 s` - they are not given the player's
  live position); policies for crimes (`robbery`, `gunshot` from `EventBus.gunshot_fired` by a `PlayerController`,
  `guard_kill`/`police_kill` only when `EnemyController.was_killed_by_player()`); dead officers are removed after
  `CORPSE_LINGER 4.0 s` and replaced up to the star target; excess officers are withdrawn when stars drop; BUSTED:
  on foot within `BUSTED_RADIUS 2.2 m` of a living officer for `BUSTED_TIME 1.0 s` clears the wanted level, withdraws
  every officer, shows the `BUSTED` banner for `BUSTED_BANNER_TIME 2.5 s` and calls `apply_busted()` on the player (or
  asks `WantedSync` to tell the proxy's owner); player death also clears the wanted level (no BUSTED banner); evading
  (heat decay to 0) withdraws the police; signals `busted(player)`, `officers_changed`; accessors for HUD/overlay/tests.
- **Police officer scene** (`scenes/ai/police_officer.tscn`): reuses `EnemyController` with `is_police = true`
  (blue jacket, cyan visor, `guard_id = &"police"`, `display_name = "Police Officer"`), `max_health 70`,
  `move_speed 2.1`, `chase_speed 4.0`, `combat_speed 2.8`, `vision_range 32` / `70°`, `fire_range 22`,
  `fire_interval 1.1 s`, `fire_damage 8`, `aim_spread_degrees 2.0`, `rng_seed 4040`, layer 8 / mask 3.
- **Enemy attribution** (`scripts/ai/enemy_controller.gd`): `@export is_police` (joins group `police` instead of
  `enemies`), `receive_hit(..., from_player := false)` / `apply_damage(..., from_player := false)` track
  `_killed_by_player`, accessors `was_killed_by_player()` and `is_police_officer()`. `PlayerCombat` and the host's
  `CombatSync._submit_player_shot` pass `from_player = true`.
- **Player robbery and BUSTED** (`scripts/player/player_controller.gd`): `signal busted()`, `apply_busted()` (respawns
  at the slot spawn with full health and a fresh loadout, emits `busted`), `_try_rob_kiosk()` on the new `rob` action
  (F / gamepad D-pad up): solo/host calls `WantedDirector.request_robbery(self)`, client calls
  `WantedSync.request_robbery()`; rejected while dead, driving, away from the kiosk or with no director.
- **Heat HUD and overlay:** `hud.tscn` gains `WantedLabel` (`WANTED [##---] 2/5`, amber at 1-2 stars, red at 3+),
  `RobPrompt` (`[F]  Rob Quick Cash` near the kiosk on foot) and `BustedBanner` (`BUSTED`, top-centre, 2.5 s);
  accessors `get_wanted_text()`, `is_wanted_label_visible()`, `get_wanted_stars()`, `is_rob_prompt_visible()`,
  `get_rob_prompt_text()`, `is_busted_banner_visible()`; all Heat widgets hide when a world has no `WantedDirector`.
  F3 overlay gains a `WANTED` block (`Stars n / 5`, `Heat n / 100`, `Officers n alive / n target`, `Kiosk x, z`).
- **Test range:** Quick Cash kiosk geometry (counter, back wall, canopy, non-colliding sign; teal/orange materials) at
  `(6.5, 14.25..14.5)`, and the `WantedDirector` node in `test_range.tscn`.
- **Co-op wanted sync** (`scripts/multiplayer/wanted_sync.gd`, `WantedSync`, fourth child `Wanted` of `NetworkSession`):
  host authoritative; reliable heat broadcast on stars/wanted change or ≥`HEAT_BROADCAST_STEP (1.0)` heat plus a 0.5 s
  state+spawn heartbeat; officers get stable unit ids, reliable `_police_spawn` / `_police_despawn`, 10 Hz
  unreliable_ordered `_police_snapshot`, and FX-only `_fx_police_shot`; clients spawn inert
  `PoliceOfficerNet_<id>` replicas and mirror the host heat through their replica `WantedDirector`; client robbery
  request validated against the sender's proxy; client alive→dead transition reported to the host
  (`_report_local_death`, cleared only when the sender has a proxy); BUSTED on a **remote proxy** broadcasts the
  banner to all clients (`_busted_banner`) and respawns the arrested player's owner client (`_player_busted`); a
  host-local BUSTED shows the banner on the host only (clients still see the wanted level clear and the officers
  withdraw). Host unit maps hold integer instance ids resolved through `instance_from_id()` + `is_instance_valid()`,
  never dangling object casts.
- **Unit tests:** new `tests/unit/test_wanted_state.gd` (11 tests): initial state, robbery, crimes requiring wanted,
  gunshot cooldown, kill heat/cap, star thresholds, grace period, crime resets grace, decay clears wanted, explicit
  clear, replica ignores local changes. 11 suites, 134 tests total.
- **Smoke coverage:** `smoke_flow.gd` adds a Heat phase (kiosk prompt, robbery, 2 stars/4 officers on the ring, HUD and
  F3 WANTED block, officer approach, BUSTED and respawn/loadout, banner timer, gunshot +8 / police kill +25, officer
  refill after corpse linger, evade decay and withdrawal, death clear without banner) - 357 checks total.
- **Network coverage:** `net_peer.gd` adds co-op Heat phases for host, BRAVO and CHARLIE: client robbery validated on
  host (and an out-of-range client request rejected), replicated heat/HUD/officers moving on both clients, F3 WANTED
  block, wanted death reported by the owner clears the shared wanted level and despawns replicas, clean respawn -
  403 checks total (host 130, reject 31, bravo 150, charlie 92).
- **Capture:** new `13_wanted_response.png` (kiosk rob prompt -> robbery -> wanted HUD with four dispatched police
  live); the final menu shot is now `14_main_menu_after_session.png` (14 PNGs at 1280x720).

### Changed

- `NetRules.PROTOCOL_VERSION` bumped **1 -> 2** (new `WantedSync` RPCs); peers on different protocol versions are
  rejected by the existing handshake check.
- `project.godot` version `0.5.0` and input action `rob` (F / joypad button 11); `export_presets.cfg` Windows
  product/file version `0.5.0` / `0.5.0.0`; main menu footer `BUILD 0.5.0   ·   GODOT 4.8-stable (official)   ·   HEAT
  & POLICE PROTOTYPE`; HUD objective `Milestone 06 — wanted level & police response (Heat)`, footer
  `v0.5.0 · HEAT & POLICE PROTOTYPE`.
- `NetworkSession` creates and owns four fixed-path sync children (`Players`, `Vehicles`, `Combat`, `Wanted`) and calls
  `wanted.setup_world()` / `detach_world()` / `on_roster_updated()` alongside the others.
- Documentation updated to v0.5.0: README, `ARCHITECTURE.md` (new Heat/`WantedState`/`WantedDirector` section, co-op
  wanted replication section, RPC table, HUD/input/testing), `TESTING.md`, `CHANGELOG.md`, `PERFORMANCE.md`,
  `BUILD_AND_EXPORT.md`, `CODING_STANDARDS.md`, `ASSET_LICENSES.md`.

### Fixed (found during Milestone 06 verification)

- **Host-close race (Milestone 05):** `NetworkSession.end_session()` closed ENet in the same call that queued the
  reliable `_host_closed` RPC, so the notice could be lost and clients reported `Disconnected from host.` instead of
  `Host ended the session.`. When at least one client was notified, the host now pumps `multiplayer.poll()` and keeps
  the transport open for `CLOSE_FLUSH_SECONDS = 0.25` s of real time (`_close_peer_after_flush`) before closing, so
  the reliable notice is flushed first. (A first attempt waiting 2 process frames still lost the race at headless
  frame rates and was replaced.) The network test still accepts either message; after the time-based flush BRAVO's
  log read `Host ended the session.` in three standalone runs, the full suite run and a final non-capture run. The
  flush is a delay, not an
  acknowledgement: an abrupt host process death without `_host_closed` still falls back to ENet's disconnect timeout
  and `Disconnected from host.`.
- **CHARLIE driver-check race (Milestone 05 test):** CHARLIE's check for BRAVO's driver seat could observe the reliable
  seat change before the 20 Hz player snapshot delivered the proxy's `DRIVING` flag. The network test now waits until
  the parked replica's driver is BRAVO's proxy **and** that proxy reports `is_driving()`.

### Verified

- `tools/run_tests.ps1 -WithVisualCapture` (2027-01-02, final code with the 0.25 s close flush): all four layers
  passed; unit tests **134 run / 0 failed** across 11 suites; integration smoke **357 checks / 0 failed**; network
  integration **403 checks / 0 failures** (host 130, reject 31, bravo 150, charlie 92), all four peers exit 0; visual
  capture **14 PNGs at 1280x720** plus `perf_native.json` (single solo sample while driving: 1154 fps / 146 draw
  calls / 6,686 primitives / 371 nodes / 451 objects / 82.6 MB static / 35.3 MB video / 1.844 ms process / 0.511 ms
  physics); headless smoke telemetry `nodes=371 static_mem=65.2 MB fps=3364`. BRAVO's menu status after the host
  quit was `Host ended the session.` The network test alone was also run 3 consecutive times on the same code:
  `403/0` each time, no timeouts, and `Host ended the session.` in BRAVO's log each time. After the docs were updated,
  a final non-capture `tools/run_tests.ps1` run (unit + smoke + network, no `Tee-Object`) exited **0** with
  `134 tests run, 0 failed`, `357 checks run, 0 failed`, `TOTAL peers=4 checks=403 failures=0` and the same BRAVO
  status (`artifacts/exit_code_check.log`); the full `-WithVisualCapture` invocation itself was only observed through
  its PASS lines because the logging pipeline wrapper reported a non-zero status.
- Windows release export `tools/export_builds.ps1 -Clean`: exit 0, `exports/windows/ProjectOutlaw.exe`
  **104,727,480 bytes (~99.9 MiB)**, FileVersion 0.5.0.0 / ProductVersion 0.5.0; PCK lists 11 scenes, 35 scripts
  (29 game + 6 multiplayer), 1 shader, 4 data resources, 1 icon. The exported exe was only booted with
  `--headless --quit` (exit 0, ~1.1 s, empty stderr).
- Engine exit warning unchanged: headless smoke/capture and the host/bravo/charlie peer logs still contain the known
  non-fatal `WARNING: 1 ObjectDB instance was leaked at exit` where applicable; exit codes stay 0.

### Known limitations

- The wanted level is **shared by the co-op team** (one `WantedState` on the host); there is no per-player heat. Any
  player's death clears it for everyone.
- Heat broadcasts from the host are coarse: immediate reliable updates trigger on star/wanted changes or a whole heat
  point (`HEAT_BROADCAST_STEP`), with a 0.5 s heartbeat, so clients can lag by up to ~1 heat point between updates.
- The host trusts a client's `_report_local_death` as long as the sender is a roster client with a proxy (no further
  validation); client robbery requests are validated against the proxy's position.
- Police officers reuse the guard `EnemyController` AI (straight-line pursuit, sight + gunfire hearing) with no unique
  tactics, patrol routes, vehicles, sirens or reinforcements beyond the star target.
- Only the Quick Cash kiosk can be robbed; there are no other crimes, missions or witnesses. Kiosk robbery has no
  cooldown, animation, cash reward or persistent state.
- Police spawn points are on a fixed 30 m ring clamped to ±50 m and are not geometry-checked.
- Co-op BUSTED is not covered by the automated network test (solo BUSTED is); a host-local BUSTED shows the banner
  on the host only, and the host's `_busted_banner` is only sent when a client proxy is arrested.
- The host-close flush is a 0.25 s delay rather than an acknowledgement; an abrupt host process death still yields
  `Disconnected from host.` on clients.
- Milestone 05 limits that remain: LAN only, local-only pause, client-authoritative movement/ammo/regen,
  non-colliding proxies, no full snapshot handshake, no co-op performance/bandwidth measurements, guard-shot FX not
  deterministically asserted (police-shot FX replication is forwarded but also not asserted by the network test).

## [0.4.0] - 2027-01-01

Milestone 05: native-PC three-player LAN co-op networking prototype. The Test Range can now be played by up to three
players (host + two clients) over Godot's built-in high-level multiplayer API and ENet (no new dependency). The host
owns guard AI, the encounter, vehicle physics and hit resolution; every peer owns its own player's locomotion, ammo,
fire-rate and health pool. Remote players, vehicles, guards and the encounter replicate to all peers, the HUD/F3
overlay show the session state, and a four-peer headless test exercises hosting, joining, rejection, driving, combat,
damage routing, death/respawn, leaving and host shutdown.

> Scope note: `PROJECT_OUTLAW_GDD_TDD_v1.md` and `PROJECT_OUTLAW_MASTER_PROMPT_v1.md` are not present in the repository
> and the Milestone 05 direction question was not answered, so this milestone implements a designed **LAN co-op
> networking prototype** with clearly documented limits rather than a claim of matching an unseen M05 spec.

### Added

- **Network rules** (`scripts/multiplayer/net_rules.gd`, pure `class_name NetRules`): `MAX_PLAYERS = 3`,
  `DEFAULT_PORT = 27015`, `DEFAULT_ADDRESS = "127.0.0.1"`, `PROTOCOL_VERSION = 1`, `DEFAULT_NAME = "OUTLAW"`, port
  range 1024-65535, name limit 16 chars; `next_free_slot`, `sanitize_player_name` (strips control characters, trims,
  truncates, falls back to `OUTLAW`), `parse_port` / `is_valid_port`, `is_valid_address`, three per-slot spawn points
  (`(0, 0.05, 16)`, `(-2.6, 0.05, 17)`, `(2.6, 0.05, 17)`), state-flag packing (dead/driving/aiming/moving/sprinting),
  shot-direction clamping and cadence constants: player/vehicle snapshots 20 Hz, guard snapshots 10 Hz, drive input
  30 Hz with `DRIVE_INPUT_TTL = 0.3` s, state heartbeat 0.5 s, `MAX_PELLETS = 16`, `MAX_SHOT_ORIGIN_OFFSET = 6.0` m,
  `MIN_DIRECTION_LENGTH = 0.5`.
- **Session autoload** (`scripts/multiplayer/network_session.gd`, autoload `NetworkSession`): `Mode { OFFLINE, JOINING,
  HOST, CLIENT }`, signals `session_started(world_key, slot)`, `session_ended(reason)`, `join_failed(reason)`,
  `roster_changed`; `host_game(port, name, key)` opens an `ENetMultiplayerPeer` with `create_server(port, MAX_PLAYERS)`
  (so a fourth joiner reaches the roster check instead of an opaque transport error) and reserves peer 1 / slot 0;
  `join_game(address, port, name)` connects and sends `_hello(name, PROTOCOL_VERSION)`; 6 s `JOIN_TIMEOUT_SEC`; host
  rejects protocol mismatch (`Protocol mismatch — host is running a different build.`) and a full session
  (`Session is full (3 players max).`) via `_join_rejected`, then disconnects the rejected peer 0.25 s later;
  `_roster_sync`, `_start_session(key, slot, roster)`, `_host_closed(reason)`, `attach_world` / `detach_world` /
  `end_session`, `_on_peer_disconnected` releases the departed peer's vehicle/proxy state before broadcasting the
  roster; unreachable/dead port reports `Could not reach host at <addr>:<port>.` or `Connection timed out.`; host
  closing reports `Host ended the session.` (or `Disconnected from host.` if the transport disconnect arrives first).
  Owns the three fixed-path sync child nodes `Players`, `Vehicles` and `Combat`; solo play never calls into it.
- **Player replication** (`scripts/multiplayer/player_sync.gd`, `PlayerSync`): 20 Hz snapshots from each peer to the
  host, relayed to the other peers; `RemotePlayer_<peer_id>` proxy nodes (`PlayerController.configure_remote` + append
  to roster order) spawned at the slot spawn point, removed when the peer leaves; host applies remote health through
  `HealthPool.sync_health`; `route_damage_to_owner(peer_id, amount, source)` sends host-decided damage to the owning
  client with a reliable `_receive_damage` RPC, which applies it to the real local health pool.
- **Vehicle replication** (`scripts/multiplayer/vehicle_sync.gd`, `VehicleSync`): deterministic network index (vehicles
  sorted by node name, identical on all peers); host broadcasts 20 Hz transform/velocity/engine/body-health snapshots;
  clients freeze cars into replicas; clients send reliable enter/exit/reset requests; host validates enter (sender in
  roster, has an alive on-foot proxy, vehicle enterable/not wrecked/empty, and the proxy is within the vehicle's
  interaction range + `ENTER_RANGE_TOLERANCE = 1.5` m), answers with `_driver_changed` / `_driver_exited`;
  driver state re-broadcast every 0.5 s; clients send 30 Hz throttle/steer/handbrake packets for the car they drive,
  host applies them through `VehicleController.set_remote_drive_input` and drives with zero input after 0.3 s without
  packets; host assigns a remote driver's exit position with the normal `VehicleExit` placement.
- **Combat replication** (`scripts/multiplayer/combat_sync.gd`, `CombatSync`): host broadcasts 10 Hz guard snapshots
  (position, facing yaw, health, dead) and reliable encounter status/alive-count (with 0.5 s heartbeat); clients run
  guards and the encounter as inert replicas; client shots are predicted locally for tracers/hit marker and submitted
  to the host (`submit_player_shot(weapon_id, origin, directions)`), which validates the sender, weapon id, pellet
  budget and origin offset, resolves spread directions against guards/geometry, applies authoritative `receive_hit`
  damage and broadcasts the resulting player-shot FX; guard shots are forwarded as FX-only events to all peers.
- **Co-op player mode** (`scripts/player/player_controller.gd`): `configure_remote`, `apply_remote_state`,
  `apply_network_spawn`, `begin_network_drive` / `end_network_drive` (client hidden passenger riding a host-driven
  car's seat anchor, chase camera and HUD driving view), `choose_exit_position`, `get_visual_yaw`, `is_sprinting`,
  `is_remote_proxy` / `get_remote_peer_id`; client `interact` asks the host (`VehicleSync.request_enter` /
  `request_exit`); proxies have `collision_mask = 0` (stay on layer 2 for guard sight/shots), interpolate at 18/s and
  snap to the target when farther than 8 m or while driving; proxies never take local damage (routed to the owner).
- **Co-op vehicle mode** (`scripts/vehicle/vehicle_controller.gd`): `set_network_replica(enabled)` freezes a client car
  (`FREEZE_MODE_STATIC`), `set_network_index` / `get_network_index`, `apply_network_snapshot`, replica interpolation at
  18/s with a 4 m snap distance, `set_network_replica_driver`, `set_remote_drive_input` / `clear_remote_drive_input`
  (clamped, finite, 0.3 s expiry), client `reset_vehicle` routed as a reset request; `COLLISION_MASK_VEHICLE` is now 17
  (world + vehicle); the traffic obstacle ray keeps mask 19.
- **Co-op combat/AI modes:** `EnemyController.set_network_replica` / `apply_network_state` (inert replica, hearing
  disconnected, physics off, 16/s interpolation, 6 m snap, replicated death pose), guard perception now considers every
  living on-foot player in group `player` and targets the nearest visible one, guard shots damage whichever
  `PlayerController` they hit; `CombatEncounter.set_network_replica` / `apply_network_state` (clients mirror the
  host's status/alive count and emit the same lifecycle signals); `HealthPool.sync_health` and
  `VehicleDamage.sync_health` replica setters (clamp, emit `health_changed` only on change, one-shot engine/wrecked
  signals on transitions, never emit `died`/damage signals).
- **Co-op UI and flow:** main-menu `CoopPanel` (`CO-OP SESSION   ·   LAN   ·   UP TO 3 PLAYERS`, callsign / host address
  / port fields defaulting to `OUTLAW` / `127.0.0.1` / `27015`, `HOST CO-OP SESSION` and `JOIN SESSION` buttons, status
  line, same-build/LAN hint) emitting `host_pressed(address, port, player_name)` / `join_pressed(...)`; `Main` connects
  the session signals, loads the world on session start, calls `NetworkSession.attach_world()` after instancing and
  `detach_world()` when clearing, returns to the menu with the reason when a session ends, and ends the session on
  quit; menu validation strings `INVALID PORT — use 1024-65535.` and `INVALID ADDRESS — enter a host name or IP
  address.`, status `Solo: press PLAY. Co-op: host or join a LAN session.`, `HOSTING on port <n> — waiting for up to 2
  players...`, `Connecting to <addr>:<port>...`, `JOIN FAILED — <reason>`; HUD `CoopLabel` shows
  `CO-OP  ·  HOST/CLIENT  ·  n/3  ·  NAME / NAME` while online (hidden offline) with `get_coop_text()` /
  `is_coop_label_visible()`; F3 overlay gains a `NETWORK` block (`Mode ... Slot ...`, `Peers n / 3`, `Roster ...`).
- **Unit tests:** new `tests/unit/test_session_rules.gd` (9 tests): slot assignment and the 3-player cap, name
  sanitization, port validation/parsing, address validation, spawn points/transforms, state flag packing/reading,
  pellet-direction clamping/normalizing, `HealthPool.sync_health` and `VehicleDamage.sync_health`. 10 suites, 123
  tests total.
- **Network integration test:** `tests/network/net_peer.gd` + `.tscn` (one headless process per role, real
  `main.tscn`, flag-file coordination in `--flagdir`, 85 s per-peer watchdog, shared `abort` fail-fast flag) and
  `tools/run_network_test.ps1` (`-Godot`, `-Port` default 27015, `-TimeoutSeconds` default 120; probes dead port
  `Port + 1`; logs in `artifacts/network_test/logs`, flags in `artifacts/network_test/flags`). Roles: `host` (ALPHA,
  104 checks), `reject` (ECHO, 31 checks: menu validation, dead port, full session), `bravo` (BRAVO, 126 checks:
  join, movement, drive, combat, damage, death/respawn, host quit), `charlie` (CHARLIE, 78 checks: observe BRAVO,
  rejected occupied car, combat, pause + quit) — **339 checks, 0 failures**. `tools/run_tests.ps1` adds the network
  step by default and a `-SkipNetwork` switch.

### Changed

- `project.godot` version `0.4.0` and autoload `NetworkSession="*res://scripts/multiplayer/network_session.gd"`;
  `export_presets.cfg` Windows product/file version `0.4.0` / `0.4.0.0`; main menu footer
  `BUILD 0.4.0   ·   GODOT 4.8-stable (official)   ·   CO-OP NETWORKING PROTOTYPE`; HUD objective
  `Milestone 05 — three-player co-op networking (LAN)`, footer `v0.4.0 · CO-OP NETWORKING PROTOTYPE`.
- Physics layers: `scenes/player/player.tscn` player mask is now **25** (world + npc + vehicle) while remaining layer
  2; remote proxies keep layer 2 with mask 0; the sedan scene/controller uses `COLLISION_MASK_VEHICLE = 17` (world +
  vehicle) while the traffic obstacle ray still tests mask 19; the exit shape query uses `EXIT_BLOCK_MASK = 17`.
- `PlayerCombat` runs inert on remote proxies; on a client a shot is still predicted locally (tracer, hit marker,
  ammo, recoil) but damage is resolved only by the host from the submitted pellet directions; the host broadcasts
  player-shot FX for its own shots.
- `VehicleController` signals/flow unchanged in solo play; `EnemyController` perception/encounter activation now
  iterate group `player` (with one player this behaves exactly as before).
- `scenes/ui/main_menu.tscn` gains the co-op panel; `scenes/ui/hud.tscn` gains `CoopLabel` and the new objective/footer.
- Documentation updated to v0.4.0: README, `ARCHITECTURE.md` (new section 7 co-op networking, physics layers,
  replicas, HUD/NETWORK block, quirks; later sections renumbered), `TESTING.md`, `CHANGELOG.md`; plus refreshed figures
  in `PERFORMANCE.md`, `BUILD_AND_EXPORT.md`, `ASSET_LICENSES.md`, `CODING_STANDARDS.md`.

### Fixed (found during Milestone 05 verification)

- **Remote proxies collided with the host-authoritative car:** a proxy interpolating across or into the parked sedan
  hit it as a `CharacterBody3D` on the vehicle mask (19) and could shove or wreck the car on the host. Proxies now have
  `collision_mask = 0` and the vehicle mask is 17 (world + vehicle); players still collide with cars because the player
  mask includes the vehicle layer.
- **Client vehicle replicas stalled with NaN wheel transforms:** a `VehicleBody3D` frozen as `FREEZE_MODE_KINEMATIC`
  still received body-state syncs. Replicas now use `FREEZE_MODE_STATIC`, which never syncs and keeps the wheels in
  their resting pose while riding the replicated body transform.
- **Seat/enter checks raced proxy interpolation:** the host now tolerates 1.5 m (`ENTER_RANGE_TOLERANCE`) when
  validating enter requests from a client's proxy, and hidden driving proxies snap exactly to the vehicle seat anchor
  so guard targeting and host checks see the true seat position.

### Verified

- `tools/run_tests.ps1` (full headless runner, 2027-01-01): exit 0; unit tests **123 run / 0 failed** across 10 suites
  (17 + 2 + 14 + 19 + 9 + 14 + 8 + 9 + 22 + 9); integration smoke **311 checks / 0 failed**; network integration
  **339 checks / 0 failed** (host 104, reject 31, bravo 126, charlie 78), all four peers exit 0.
- Capture-only run `tools/run_tests.ps1 -SkipUnit -SkipIntegration -SkipNetwork -WithVisualCapture`: exit 0, **13 PNGs
  at 1280x720** regenerated plus `perf_native.json` (1112 fps / 146 draw calls / 6,694 primitives / 354 nodes / 455
  objects / 81.4 MB static / 55.6 MB video / 3.214 ms process / 0.678 ms physics). The main menu (co-op panel) and
  gameplay HUD captures were visually inspected; the other 11 were regenerated but not individually reviewed.
- Windows release export `tools/export_builds.ps1 -Clean`: exit 0, `exports/windows/ProjectOutlaw.exe` **104,693,312
  bytes (99.8 MB)**, FileVersion 0.4.0.0 / ProductVersion 0.4.0, PCK lists 10 scenes, 32 scripts (27 existing + 5
  multiplayer scripts), 1 shader, 4 data resources, 1 icon. The exported exe was only booted with `--headless --quit`
  (exit 0 within 20 s); windowed launch and co-op gameplay inside the exported exe were not exercised.
- Engine exit warning: the host, bravo and charlie network peer stderr logs each contain the known
  `WARNING: 1 ObjectDB instance was leaked at exit` (non-fatal, exit code 0); the reject peer (which never loads the
  world) has none. The headless smoke and capture runs show the same warning as before.

### Known limitations

- LAN only; no relay/NAT traversal, matchmaking, lobby, ready-up, chat, voice, dedicated server, reconnect or
  mid-session resume. All peers must run the same build and protocol version.
- Pause is local only and does not freeze remote peers.
- Client movement/speed, ammo/fire-rate and health regeneration are client-authoritative; only the shot request,
  vehicle requests and drive input are validated on the host. Not an anti-cheat design.
- Client hit markers/tracers are predicted from local replicas before the host resolves damage; the authoritative
  result replicates back with the guard snapshot.
- Remote proxies do not collide with world geometry/cars/other players and are hidden while driving or dead.
- No reconnect; late joiners converge through heartbeats rather than a full state snapshot.
- The host-close notice can race the transport disconnect, so a client's return status may read
  `Disconnected from host.` instead of `Host ended the session.` (the network test accepts either).
- Guard shot FX replication is forwarded but not deterministically asserted by the network test.
- No co-op/network performance, bandwidth, latency or jitter measurements exist yet.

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

- `tools/run_tests.ps1` (+ `-WithVisualCapture` full run, see [TESTING.md](TESTING.md) section 8.1): unit tests **114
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
