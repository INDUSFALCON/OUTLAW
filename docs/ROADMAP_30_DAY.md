# 30-Day Roadmap — Project Outlaw: Heat Run

Planning document for the confirmed 30-day build that turns the v0.5.0 prototype (`1cdfead`) into a complete,
proper-looking **low/medium-poly** small game, with later expansion explicitly planned for after the 30 days.

- **Status:** confirmed scope, not yet started (Day 1 starts with asset selection/audit).
- **Starting point:** v0.5.0 "Heat" (`main` @ `1cdfead`, 2027-01-02): player controller, driving, 3 weapons, guard AI,
  wanted/police response, 3-player LAN co-op, tests, capture and Windows export.
- **Target at Day 14 (midpoint, v0.6.0 "Heat Run"):** one complete district, Heat Run loop, proper low/medium-poly
  visuals and audio, solo + LAN co-op, exported Windows build.
- **Target at Day 30 (release, v0.7.0 "Heat Run"):** compact open-world crime game — 3 connected districts, 7-job chain
  plus free-roam and Heat Run modes, progression/save, police cruisers, traffic and pedestrians, full shell/audio.
- **After Day 30:** expand (see section 12); the 30-day build is designed so content is data-driven and additional
  districts, jobs, vehicles, weapons and systems can be added without rework.

> **Spec note:** `PROJECT_OUTLAW_GDD_TDD_v1.md` and `PROJECT_OUTLAW_MASTER_PROMPT_v1.md` remain absent from the
> repository. The scope below is the agreed design from the planning conversation, not a transcription of an unseen
> GDD/TDD.

## 1. Assumptions and constraints

| Item | Decision |
| --- | --- |
| Work window | 30 consecutive working days; user available for quick feedback at the checkpoints in section 9 |
| Engine / target | Godot 4.8-stable, typed GDScript, Compatibility renderer, Windows x86_64, 1280x720+ windowing, 60 FPS at 1080p on the dev machine |
| Dependencies | No new plugins/addons/paid services without approval. Pack audio plays through the built-in `AudioStreamPlayer` / audio buses |
| Asset policy | Permissively licensed low/medium-poly asset packs (**CC0 preferred**, CC-BY acceptable with credits; no NC/ND/GPL art, no ripped assets) plus original Blender work for gaps/logo/props. Every asset registered in `docs/ASSET_LICENSES.md` with source URL, author, license and modifications before committing |
| Art direction | **"San Cordova desert-neon"** — dusky teal/slate city with amber/orange neon and sodium streetlights, low/medium-poly PS2/early-HD-crime look (GTA III/Vice City-era density, modern low-poly indie cleanliness). One consistent palette, texture scale and lighting model |
| Poly / texture budgets | Characters 1.5k–5k tris; vehicles 2k–6k tris; buildings 200–1,500 tris; props 30–500 tris; textures 256–1024 px atlases/tiling; target < 150k visible tris and < 250 draw calls per view (measure, do not assume) |
| Networking | LAN only, up to 3 players (host + 2 clients), `NetRules.PROTOCOL_VERSION` bumped when RPC layout changes; host-authoritative objectives, wanted, police and world; clients own locomotion/ammo/health |
| Scope control | Anything not in sections 3–4 is out; changes require the user's approval and a swap-out of something of similar size |
| Blender | Installed locally; MCP bridge was not connected on 2027-01-02. Direct live modeling needs the user to open Blender and start the addon server; otherwise use Blender CLI (`--background --python`) or pack assets |

## 2. Definition of done (Day 30)

1. **Title → play → results → replay** works solo and with 2–3 players on LAN, from the exported Windows `.exe` played
   windowed (not only booted headlessly).
2. **No primitive placeholders in play:** no visible capsules/boxes for characters, vehicles, buildings or cash points;
   every district has buildings with facades/signs, roads, sidewalks, lighting and props.
3. **Content:** 3 connected districts, 7 jobs + free-roam + Heat Run, 6–8 vehicles, 5–6 weapons, 15–25 pedestrians,
   traffic, police cruisers, day/dusk/night lighting.
4. **Shell:** main menu with logo/hero, mission briefing, HUD (objective, wanted stars, minimap/radar, cash, timer/take),
   pause, results with rating, settings (volume, sensitivity), credits, save/continue.
5. **Audio:** every listed event has a sound; 3–5 music tracks; ambience; siren/pursuit layer.
6. **QA:** all automated layers pass (unit, smoke, 4-peer network, capture), 25–35 screenshots reviewed, perf sample
   recorded with each district and with police active, no known crash/blocker bugs, docs and `ASSET_LICENSES.md`
   updated, commit/push on `main` per the established milestone pattern.

## 3. 30-day content scope

| Area | Day 14 (v0.6.0) | Day 30 (v0.7.0) |
| --- | --- | --- |
| World | District 1 "Verano Strip" (~250x250 m): main street, neon storefronts, alley, kiosk, garage/safehouse | 3 districts (~1 km²): Verano Strip (commercial), Docks (industrial/warehouse/pier), Cielo Heights (motel strip / hills), linked by road loop and highway connectors |
| Modes / jobs | Heat Run: rob 5 cash points in Verano Strip, escape to getaway point | Story-lite **job chain of 7 jobs** across districts + **free-roam** + **Heat Run** (all districts) + mission replay |
| Player characters | Player model, guard model, police model (rigged, animated) | + 2 palette/outfit variants + civilian models (male/female variants); weapon-in-hand visuals |
| Vehicles | Player sedan "Vantage S4", police cruiser, traffic car (3D models with wheels/lights) | 6–8: sedan, sports car, pickup, van/getaway truck, taxi/traffic, police cruiser, gang car (+ optional boat prop) |
| Weapons | Pistol, shotgun, carbine (models, fire/impact FX) | 5–6: pistol, SMG, shotgun, carbine, RPG-lite (finale only), ammo/weapon pickups |
| Enemies | Guards in yard, police on foot + cruiser | + gang enemies on job sites, 2–3 police tiers (officer/trooper), roadblock-lite at 4+ stars |
| Civilians / traffic | ~10 wandering civilians | 15–25 pedestrians (wander/flee), 6–8 traffic cars on routes |
| Police / Heat | Existing 0–5 star Heat tuned for 3–6 minute runs | Cruiser pursuit + lightbar/siren, 2–3 tiers, roadblock-lite, BUSTED booking flow, escalation per job |
| Progression | None | Cash, 5 weapon unlocks, 4–5 vehicle unlocks, safehouse, local save/continue, job replay, best rating per job |
| Shell / UI | Menu with logo + hero background, briefing, HUD (objective, stars, take), results + Play Again, loading art, pause | + minimap/radar, map screen, job list, settings, credits, save slot/continue, results rating S/A/B/C |
| Audio | Core SFX + 1–2 music loops + siren + ambience | Full SFX set, 3–5 music tracks (menu, exploration, pursuit, job/finale), pursuit layer, radio bumpers |
| Lighting | Dusk preset + fog + neon | Day / dusk / night presets (per job or time of day) + improved VFX (explosions, smoke, tire smoke, blood-lite) |
| Co-op | Objectives, cash points, Heat Run, results synced | Full job chain synced, shared cash/rewards, safehouse start, join tolerance, sturdier edge cases |

## 4. District and job design

### 4.1 Districts (all original, San Cordova)

| District | Layout and landmarks | Role |
| --- | --- | --- |
| **Verano Strip** | 2-lane main street with sidewalks, 12–18 neon storefronts/motels/diner, Quick Cash kiosks, alleys, starting safehouse garage | Commercial heart; starting district; jobs 1–2; free-roam hub |
| **Docks** | Warehouse rows, shipping containers, chain-link/industrial fence, piers, cranes (static), gang yard | Industrial jobs 3–4; getaway routes; 3-star+ chases |
| **Cielo Heights** | Winding hills road, motel strip, houses, overlook, small plaza | Residential jobs 5–6; car delivery route; 4-star roadblock |

### 4.2 Job chain (7 jobs, ~25–45 minutes total)

Each job has: a briefing card in the menu/phone list, listed objectives, enemy/police setup, fail/retry, cash reward,
unlock and a results rating. All jobs are playable solo and with 3-player LAN co-op.

| # | Job | District | Objective sketch | Heat | Unlock / reward |
| --- | --- | --- | --- | --- | --- |
| 1 | **Warm-Up** | Verano Strip | Rob the Quick Cash kiosk, break line of sight until heat clears, return to the safehouse | 1–2 stars | Cash; teaches robbery + wanted + evade (solo tutorial job) |
| 2 | **Corner Store** | Verano Strip | Rob a convenience store register; police arrive; lose the cruiser in the alleys | 2 stars | SMG + ammo pickups |
| 3 | **Repo Run** | Cielo Heights → Docks | Take the marked sports car from the motel lot and deliver it to the Docks garage without wrecking it | 2 stars on arrival | Sports car; pickup/traffic access |
| 4 | **Docks Deal** | Docks | Raid the gang warehouse deal: defeat 4–6 gang guards, grab the cash case, escape through the container yard | 3 stars | Cash; shotgun access |
| 5 | **Motel Heist** | Cielo Heights | Break into the motel office safe, hold off responding officers, escape over the hill road (roadblock-lite at 4 stars) | 4 stars | Carbine; van/unlock |
| 6 | **Heat Run** | All 3 districts | Classic mode: rob 5 cash points spread across the city under escalating heat, then reach the getaway zone | 1–5 stars | RPG-lite unlock (finale only); best-run leaderboard |
| 7 | **The Big Score** | Verano Strip → Docks | Finale: hit the strip vault/office then the docks safe, 5-star response with cruisers and roadblocks, escape to the pier | 5 stars | End credits roll; free-roam keeps all unlocks |

**Modes:** Free-roam (all districts, traffic/civilians/police active, replay any unlocked job) and Heat Run (standalone
score-attack mode). Save file stores cash, unlocks, completed jobs with best rating/time, settings and last mode.

### 4.3 Police escalation model (30-day)

| Stars | Response |
| --- | --- |
| 1 | 2 officers on foot (existing) |
| 2 | 2 officers + 1 cruiser (2 officers dismount near the crime) |
| 3 | 4 officers + 2 cruisers, faster retarget |
| 4 | + roadblock-lite (a stationary cruiser across a route checkpoint) and a trooper tier (more hp/damage) |
| 5 | Maximum officers/cruisers, aggressive pursuit; escape requires distance + time (existing decay rules) |

**BUSTED booking flow:** standing near a living officer for 1 s on foot → `BUSTED` banner → cash fine (lose a
percentage or a flat fee) → respawn at the safehouse with wanted cleared. Death while wanted clears heat (existing
rule). Co-op keeps the shared team heat.

## 5. Asset plan and Day 1 candidates

All candidates below still need their license verified on the download page before import; anything whose license is
not clearly CC0/CC-BY (for example packs using the Quaternius Asset License or other custom terms) is skipped. Every
accepted asset is registered in `docs/ASSET_LICENSES.md`.

| Need | Candidate sources (CC0 unless noted) | Notes |
| --- | --- | --- |
| Animated humanoid characters (player, guards, police, gang, civilians) | Quaternius "Universal Base Characters" / "Ultimate Modular Characters" / "Animated Women", Kenney "Blocky Characters", KayKit character packs (CC0) | Prefer a rigged pack with an animation set (idle/walk/run/aim/shoot/hit/death); palette swaps for roles; fallback: one good rig retinted per role |
| Vehicles (sedan, sports car, pickup, van, taxi, police cruiser, gang car) | Kenney "Car Kit" / "Racing Kit" / "Truck Kit"-style car packs, Quaternius "Cars Pack" / lowpoly-cars | Need separate wheels/lights if possible; police cruiser from a sedan kit + custom lightbar modeled in Blender |
| City buildings and street props | Quaternius "Downtown City MegaKit" / "Modular Streets", Kenney "City Kit Commercial/Suburban/Industrial" + "City Kit Roads", Poly Haven assets (CC0) | Mixing one creator's kit preferred for consistency; retexture/retint to the desert-neon palette |
| Textures | ambientCG (CC0) tiling asphalt/brick/concrete, pack color atlases | Keep 256–1024 px; author custom neon sign textures/emissive materials |
| Weapons | Quaternius weapon packs, Kenney "Blaster Kit" (stylized), Blender-built originals if style mismatch | All CC0 |
| SFX | Kenney audio packs (Interface, UI, Impact, RPG, Sci-Fi, Casino, Digital, Music Jingles), OpenGameArt CC0 SFX | Gunshots, reload, footsteps, impacts, engine, siren, cash register, UI, stings |
| Music | OpenGameArt CC0 music tracks / original procedural synth tracks authored for the project | 3–5 tracks; avoid NC/ND; log author and license |
| HUD/UI font | An OFL font from Google Fonts (for example Barlow Condensed / Rajdhani style) or the engine default font | OFL is allowed if recorded with the license text; engine default font is the fallback |

## 6. Systems work required (code)

- **Data-driven jobs:** `JobDefinition` resources/data (`data/jobs/*.tres`) + a `JobDirector` state machine (briefing →
  objectives → fail/retry → results), objective types (rob cash point, collect, deliver vehicle, defeat enemies, reach
  zone, survive time), per-job heat/escalation parameters. Shared host-authoritative job state in a new/extended sync
  node (protocol bump).
- **City world:** 3 district scenes + road connectors, spawn/parking/waypoint/job marker data, traffic routes,
  pedestrian walk routes, district-based lighting presets, safehouse/garage, enterable-lite shop fronts.
- **Vehicles:** vehicle model scenes wired to existing `VehicleController` (rename/tuning per vehicle type via
  `VehicleData`), police cruiser AI (drive-to-target pursuit-lite and roadside park), wheel spin visuals, damage smoke.
- **Characters:** model + `AnimationPlayer` wiring driven by existing `PlayerStateMachine` / `EnemyController` state
  signals; civilian wander/flee controller; held-weapon visibility; hit/death anims.
- **Weapons:** SMG and RPG-lite `WeaponData` + projectile/explosion for the finale, pickups, per-weapon view visuals.
- **HUD/UI:** minimap radar, job/objective tracker, cash + take, wanted stars panel, briefing/results/credits/settings
  screens, map/job list, save/continue.
- **Audio:** `AudioManager` autoload (SFX pool, music crossfade, ambience, siren loop, settings volume buses).
- **Save:** `user://savegame.json` (versioned) for progress, unlocks, settings, best runs; safe defaults when missing.
- **Tests/docs:** extend unit/smoke/network suites and capture per milestone; keep `docs/*` truthful.

## 7. Week-by-week plan

### Week 1 (Days 1–7) — Art pipeline, district 1, vertical slice

| Day | Work | Done when |
| --- | --- | --- |
| 1 | License audit + download selected character/vehicle/city/texture/audio packs; enter `ASSET_LICENSES.md`; import into `assets/`; asset-import conventions doc | Packs import cleanly; license rows exist |
| 2 | Build Verano Strip blockout from real kits (roads, sidewalks, 12–18 buildings, props); lighting/fog/palette pass; **art-direction lock checkpoint** | Screenshot of district 1 with final-style assets |
| 3 | Swap player/guard/police visuals; animation wiring to state machines; police cruiser model + lightbar/siren visuals | On-foot/combat/police animations play in game |
| 4 | Cash points, getaway zone, 3 district-1 cash spots; civilian wander/flee; traffic car model on route | District alive, loop points in place |
| 5 | Heat Run mode: state machine, 5 robberies → getaway, HUD objective/timer/take, results screen + rating | Full Heat Run playable solo |
| 6 | Menu logo/hero, briefing, pause, settings-lite (volume/sensitivity), loading screen, credits | Shell runs menu → briefing → game → results → replay |
| 7 | Audio manager + all Day-14 SFX/music wired; VFX pass (muzzle flash, impacts, cash burst, smoke, shake); **vertical-slice checkpoint** | Full loop with sound; bug list triaged |

### Week 2 (Days 8–14) — Finish and ship v0.6.0 "Heat Run"

| Day | Work | Done when |
| --- | --- | --- |
| 8 | Co-op pass: Heat Run objectives/cash points/results sync; 4-peer network test updated | 3-player LAN run completes Heat Run |
| 9–10 | Polish: animation triggers, hit feedback, cruiser arrival, damage states, run balance (3–6 min), art consistency | Tuned, consistent district |
| 11 | Bug-fix day: solo + co-op edge cases (all robbers dead, host quit, late join, double robbery) | Blocker/crash list empty |
| 12 | Update unit/smoke/network tests; capture 16–20 shots; perf sample (solo + police-active if feasible) | All layers pass; screenshots reviewed |
| 13 | Windows release export; **windowed play-test of exported exe**; fix; docs (README/ARCHITECTURE/TESTING/PERFORMANCE/CHANGELOG/licenses) | Exe plays Heat Run |
| 14 | Buffer, final export, commit/push, milestone report → **v0.6.0** | Tagged/committed |

### Week 3 (Days 15–21) — City expansion and jobs

| Day | Work | Done when |
| --- | --- | --- |
| 15–16 | Districts 2 (Docks) and 3 (Cielo Heights) built from kits; road loop/highway connectors; district lighting; safehouse | All 3 districts drivable without gaps/fall-throughs |
| 17 | Traffic routes + 6–8 traffic cars; pedestrians 15–25 on walk routes with flee; day/dusk/night presets | City feels populated; presets switch in test scenes |
| 18–19 | `JobDefinition` + `JobDirector` + objective types + briefing/results/rating flow; jobs 1–4 authored | Jobs 1–4 playable solo with rewards/unlocks |
| 20 | Police cruisers: spawn/pursuit-lite/dismount, tiers, roadblock-lite at 4+ stars; gang enemies; BUSTED booking flow | Escalation works 1–5 stars |
| 21 | Jobs 5–7 authored (Motel Heist, Heat Run all-district, The Big Score) + RPG-lite finale + credits roll; **jobs checkpoint** | All 7 jobs playable solo |

### Week 4 (Days 22–30) — Progression, co-op, QA, release

| Day | Work | Done when |
| --- | --- | --- |
| 22–23 | Progression: cash, weapon/vehicle unlocks, pickups, save/continue, settings, job select/replay, map screen, minimap/radar | Save survives restart; unlocks respected |
| 24 | Audio expansion: 3–5 music tracks, ambience, pursuit layer, radio bumpers; VFX polish (explosions, tire smoke, blood-lite) | Final audio mix in place |
| 25 | Co-op job-chain sync (job state, objectives, rewards, safehouse start); 3 consecutive standalone network runs | 3-player LAN completes a 3-job chain |
| 26 | Bug-fix day 1 + balance pass across jobs/difficulty | No blockers |
| 27 | Bug-fix day 2 + performance pass: multi-district capture samples, police-active sample, draw-call/tri review | 60 FPS at 1080p on dev machine; budget checked |
| 28 | Full test suite update (unit/smoke/network); capture 25–35 shots across districts/day-night/review; exported exe windowed full-campaign play-test; docs + license audit | All green; licenses complete |
| 29 | Buffer / slips; final polish; final release export; version strings v0.7.0 | Release candidate ready |
| 30 | Final verification run, commit/push on `main`, final report → **v0.7.0** | Clean tree, pushed |

## 8. Verification and acceptance per milestone

- **Every day:** run `tools/run_tests.ps1` (unit + smoke + network) after code changes; run the windowed capture after
  visual/world changes and review the new PNGs. Record real numbers only.
- **Day 7 / Day 14 / Day 21 / Day 28 checkpoints:** capture screenshots reviewed by the agent and shared with the user
  at Day 2, 7 and 14; update docs when behaviour/limits change.
- **Day 14 acceptance:** section 2 items 1–5 for Verano Strip + Heat Run only (3 districts/jobs are Day-30 scope).
- **Day 30 acceptance:** the full section 2 list.
- **Licensing gate:** nothing from an unverified or non-permissive source is imported; `docs/ASSET_LICENSES.md` rows
  include path, source URL, author, license, date and modifications.
- **Performance gate:** measure before claiming; the current v0.5.0 baseline is a single solo sample (1154 fps,
  146 draw calls, 6,686 primitives, 371 nodes, 82.6 MB static, 35.3 MB video; no police-active or co-op sample).

## 9. Checkpoints where user feedback is needed

| Checkpoint | When | Decision |
| --- | --- | --- |
| Art-direction lock | End of Day 2 | Approve the district-1 look (palette, lighting, asset families) before mass content |
| Vertical slice | End of Day 7 | Approve Heat Run feel/length before co-op polish and v0.6.0 |
| v0.6.0 release | End of Day 14 | Accept the one-district complete game as the fallback deliverable |
| Job framework | End of Day 21 | Approve job chain content/balance before progression/QA |
| v0.7.0 release | End of Day 30 | Accept the 3-district game and decide expansion priorities |

## 10. Risks and mitigations

| Risk | Mitigation |
| --- | --- |
| Asset style clash across packs | Lock one primary kit/creator per category; retint to one palette; art-direction checkpoint Day 2 |
| Animation/rig integration time (highest risk) | Pick packs with embedded animation clips; drive clips from existing state signals; fallback to minimal clip set (idle/walk/run/aim/shoot/death) |
| License ambiguity (for example QAL/custom licenses) | Verify each pack's license page before download; skip non-CC0/CC-BY; log immediately |
| Scope creep beyond section 3–4 | Swap-out rule; cut list is a contract; new ideas go to the post-30-day list |
| Co-op bugs late in window | Job sync done Days 8 and 25; freeze protocol except critical fixes after Day 25 |
| Performance drop with city/traffic/police | Budget checks each week; capture sample with police active; LOD/instance counts; Compatibility renderer constraints |
| Exported-exe-only issues | Windowed play-test of the exe at Day 13 and Day 28, not just headless boot |
| Blender MCP unavailable | Use CLI scripts or pack assets; do not block on the MCP bridge |

## 11. What is explicitly out of scope for the 30 days

- Full San Cordova open world, city streaming, multiple large islands/regions, interiors beyond enterable-lite.
- Cinematic story, voiced dialogue, mocap, cutscene editor, radio stations with licensed music, licensed real brands.
- Online services (relay/NAT traversal, matchmaking, dedicated servers, anti-cheat), console/mobile, more than 3 players.
- Melee, cover system, inventory/shops, economy beyond job cash, side activities beyond free-roam/pickups.
- Original-from-scratch art for the whole city (custom Blender work covers gaps/logo/key props only).

## 12. After Day 30 — expansion plan (intentionally deferred)

The 30-day build keeps these extension points so expansion is additive rather than a rewrite:

- **Data-driven content:** more jobs = new `data/jobs/*.tres` + objective data; more vehicles = `VehicleData` + model
  scene; more weapons = `WeaponData` + model.
- **Modular districts:** new districts plug into the road graph/world manifest and job markers; the world is built to
  accept additional district scenes without changing the job or sync layer.
- **Sync layer:** objective/job state is a single host-authoritative node with reliable events + snapshot; new objective
  types extend it rather than add ad-hoc RPCs.
- **Save/progression:** versioned `user://savegame.json` with migrations.

Candidate expansion phases beyond Day 30 (to be prioritised later): more districts and a larger city; more jobs/acts
and a proper story-lite arc; melee + cover; more vehicles (motorcycles, boats, more traffic variety) and vehicle
tuning/repair; more weapons and a weapon wheel; shop/economy systems; interiors; radio/music stations and voice barks;
pedestrian density/behaviour; per-player heat or co-op roles; online networking (relay/lobby/reconnect); controller
remapping and accessibility; performance work against the GDD/TDD target hardware; localization.

## 13. Working log

- 2027-01-02: roadmap written and confirmed as the 30-day plan; starting from v0.5.0 (`1cdfead`). Day 1 (asset
  selection/audit) is the next action.
