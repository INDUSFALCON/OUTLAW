# Asset Licenses and Provenance

Register of every asset that ships with, or is embedded into, a Project Outlaw build. The project uses **only original,
project-owned assets** at v0.5.0 (since v0.1.0). No third-party art, audio, fonts, models or textures have been
imported, and nothing from existing games or franchises (including GTA, Watch Dogs or any other commercial series) is
used. San Cordova is an original fictional setting, the "Vantage S4" sedan is an original fictional vehicle name and
design, and the Vanguard P9, Rangeback 12 and Cougar AR weapons are original fictional names invented for this
project; the yard guards and the police officers are generic placeholder figures built from engine primitives.
**v0.4.0 (three-player LAN co-op) added no art, audio, model, texture or font assets and no new library or
dependency:** it is GDScript-only networking on Godot's built-in high-level multiplayer/ENet support, and remote
players/vehicles/guards reuse the existing project scenes and primitives listed below. **v0.5.0 (wanted level and
police response, "Heat") likewise added no imported art, audio, texture, font or dependency assets:** the police
officer is a new placeholder scene assembled from engine primitives, the Quick Cash kiosk is blockout geometry
generated in the test-range script, and the wanted HUD widgets/`BUSTED` banner are `Control` nodes with
`StyleBoxFlat` styling and the engine's bundled font.

> **Platform direction (2026-12-29): native PC (Windows x86_64) only.** The Windows Desktop build is the only supported
> output. Web export files and the Node.js web server helper are legacy from the browser-first v0.1.0 milestone and are
> not maintained.

## 1. Project assets (original work)

All items below were created specifically for Project Outlaw and are owned by the project. Until a
project-wide license is chosen, treat them as all-rights-reserved project property; record any future license decision
in this file.

| Asset | Path | Type | Source / author | Notes |
| --- | --- | --- | --- | --- |
| Game icon | `icon.svg` (`icon.svg.import`) | Vector icon, 256x256 | Original, authored for this project (hand-written SVG: amber frontier star on desert-night slate) | Project-owned. Set as `application/config/icon`; embedded in the Windows export (and in legacy web exports) |
| Ground grid shader | `assets/environment/materials/ground_grid.gdshader` | Spatial shader | Original, authored for this project | Project-owned. World-space grid used by the test range ground |
| Test range blockout | `scripts/world/test_range.gd`, `scenes/world/test_range.tscn` | Procedural geometry + scene resources | Original, authored for this project | Project-owned. Boxes, colours, sky, environment and sun settings are generated/defined in project files; no external textures or meshes. The v0.3.0 west-side combat yard (back barrier, cover crates, guard placement) and the v0.5.0 Quick Cash kiosk (teal `kiosk` counter/back panel, orange `kiosk_trim` roof and non-colliding sign, centred on x 6.5 around z 13.75-14.65) are part of the same blockout |
| Placeholder player visual | `scenes/player/player.tscn` (`Visual` node, standard materials) | Engine primitive meshes (`CapsuleMesh`, `SphereMesh`, `BoxMesh`) and plain `StandardMaterial3D` colours | Original assembly, authored for this project | Project-owned. Built in the Godot editor from engine primitives; there is no imported model or texture. Hidden while the player is seated in a vehicle (v0.2.0) and while dead (v0.3.0) |
| Placeholder guard visual | `scenes/ai/enemy.tscn` (`Visual` node, standard materials) | Engine primitive meshes (`CapsuleMesh`, `SphereMesh`, `BoxMesh`) and plain `StandardMaterial3D` colours, plus a `CapsuleShape3D` collision shape | Original assembly, authored for this project (v0.3.0) | Project-owned. Generic placeholder figure with a simple gun shape built from engine primitives; no imported model or texture, no real or fictional character likeness. Tips over on death |
| Placeholder police officer visual | `scenes/ai/police_officer.tscn` (`Visual` node, standard materials; root uses `EnemyController` with `is_police = true`, `guard_id = &"police"`, `display_name = "Police Officer"`) | Engine primitive meshes and plain `StandardMaterial3D` colours (blue jacket, cyan visor, chest plate), plus a `CapsuleShape3D` collision shape | Original assembly, authored for this project (v0.5.0) | Project-owned. Generic placeholder officer figure built from engine primitives; no imported model or texture, no real or fictional character likeness, no real police insignia. Reuses the guard `EnemyController` AI; no new animation or audio assets |
| Placeholder sedan visual ("Vantage S4") | `scenes/vehicles/sedan.tscn` (`Body`, `WheelFL/FR/RL/RR` meshes, standard materials) | Engine primitive meshes (`BoxMesh`, `CylinderMesh`) and plain `StandardMaterial3D` colours, plus `BoxShape3D` / `SphereShape3D` collision shapes | Original assembly, authored for this project (v0.2.0) | Project-owned. Boxy placeholder body, pillars, bumpers, lights, mirrors and cylindrical wheels built from engine primitives; no imported model or texture. Not based on any real or fictional vehicle |
| Vehicle tuning data ("Vantage S4") | `data/vehicles/sedan.tres` (`VehicleData` resource) | Hand-tuned numeric resource | Original, authored for this project (v0.2.0) | Project-owned. Handling, wheel/suspension, grip and durability values created and tuned for this prototype |
| Weapon tuning data ("Vanguard P9", "Rangeback 12", "Cougar AR") | `data/weapons/pistol.tres`, `shotgun.tres`, `carbine.tres` (`WeaponData` resources) | Hand-tuned numeric resources | Original, authored for this project (v0.3.0) | Project-owned. Damage, pellets, range/falloff, spread, fire rate, automatic flag, magazine/reserve, reload time and recoil values created and tuned for this prototype. Fictional names only; no real firearm branding, model or likeness |
| Combat effects and crosshair | `scripts/combat/combat_fx.gd` (`ImmediateMesh` tracer lines drawn at runtime), `scripts/ui/crosshair.gd` (vector-drawn ticks, dot, hit marker, reload ring) | Procedural geometry generated in GDScript | Original, authored for this project (v0.3.0) | Project-owned. No textures, sprites, particle assets or audio; colours come from script constants |
| UI layout and styling | `scenes/ui/*.tscn`, `scenes/application/main.tscn` (`hud.tscn` extended in v0.2.0 with the vehicle panel and enter prompt, in v0.3.0 with the weapon panel, health panel, encounter line, combat controls and `Crosshair` control, in v0.4.0 with the `CoopLabel` line, and in v0.5.0 with the `WantedLabel`, bottom-centre `RobPrompt` (`[F]  Rob Quick Cash`) and top-centre `BustedBanner` (`BUSTED`); `main_menu.tscn` gained the `CoopPanel` with callsign/address/port fields, host/join buttons and status line in v0.4.0 and the `BUILD 0.5.0 ... HEAT & POLICE PROTOTYPE` labels in v0.5.0) | Engine `Control` nodes, `StyleBoxFlat` sub-resources, colour/size overrides | Original, authored for this project | Project-owned. No custom theme file or font files; placeholder text only (fictional callsign/address defaults) |
| Scripts and tests | `scripts/**/*.gd` (including `scripts/multiplayer/` since v0.4.0 and `scripts/systems/wanted_state.gd` / `wanted_director.gd` since v0.5.0), `tests/**/*.gd`, `tests/**/*.tscn` | GDScript / text scenes | Original, authored for this project | Project-owned. The v0.4.0/v0.5.0 networking scripts (including `scripts/multiplayer/wanted_sync.gd`) call Godot's built-in multiplayer API (`ENetMultiplayerPeer`) only; no third-party networking library or service |
| Tooling | `tools/run_tests.ps1`, `tools/run_network_test.ps1` (v0.4.0: 4-peer LAN co-op network test orchestrator), `tools/export_builds.ps1`, `tools/serve_web.mjs` (legacy web helper) | PowerShell / Node.js scripts | Original, authored for this project | Project-owned |
| Documentation | `README.md`, `docs/*.md` | Markdown text | Original, authored for this project | Project-owned |

## 2. Engine-provided content (not project assets)

These are supplied by Godot 4.8-stable and are not stored in the repository, but they are present in exported builds:

| Component | Where it appears | License / terms | Action required |
| --- | --- | --- | --- |
| Godot Engine runtime and export templates | Embedded in `exports/windows/ProjectOutlaw.exe` (supported build). Legacy web builds (`exports/browser/`, retired) also contain the web runtime: `index.wasm`, `index.js`, `index.html` shell, audio worklets | Godot Engine is MIT-licensed. Export templates also bundle third-party components under their own licenses (see the Godot license page and the `COPYRIGHT.txt` / license information shipped with the engine) | Before distributing builds publicly, add the Godot Engine and third-party license notices to a credits/license screen or an accompanying file as required by the engine's license documentation. No credits screen exists yet at v0.4.0 |
| ENet networking (ENet library, exposed through Godot's `ENetMultiplayerPeer` / high-level multiplayer API) | Built into the Godot runtime embedded in every export; used by Project Outlaw's LAN co-op session (v0.4.0) over UDP port 27015 by default | Shipped and compiled as part of Godot 4.8-stable; covered by Godot's engine license notices (ENet is MIT-licensed and listed among Godot's bundled third-party components) | No separate file, binary or dependency is added to this repository. Nothing beyond the engine notices above (the same credits/license screen requirement applies) |
| Default theme font and theme icons | Embedded inside the engine binary / export templates; used by all `Label`, `Button`, `PanelContainer` and other `Control` nodes | Part of the Godot engine's bundled content, covered by the engine's license notices | No font files are added to this repository. If the project later vendors a custom font, register it here with its license (for example SIL OFL 1.1) |
| Default environment sky shader / `ProceduralSkyMaterial` | Referenced by `WorldEnvironment` in `test_range.tscn` | Part of the Godot engine (MIT) | None beyond engine notices |

## 3. Development tools (not distributed with the game)

| Tool | Version used | Role | License / cost |
| --- | --- | --- | --- |
| Godot Engine | 4.8-stable (`6b1d9928d`) | Editor, runtime, exporter | MIT, free |
| Godot export templates | 4.8.stable | Export targets | Bundled engine components, free |
| Node.js | v26.13.0 on this machine | Legacy web helper only: static server (`tools/serve_web.mjs`) for the retired web export | MIT, free |
| Git | 2.55.0.windows.5 | Version control | GPL-2.0, free |
| Windows PowerShell | 5.1+ | Helper scripts | Ships with Windows |

No paid services, paid plugins, asset-store purchases or AI-generated media are used in this repository. The v0.4.0
co-op prototype (unchanged in v0.5.0) uses no external service of any kind - sessions run directly between peers over
LAN (ENet/UDP built into Godot).

## 4. Rules for adding new assets

1. **Prefer original work** created inside the project (procedural geometry, shaders, simple primitives, hand-authored SVG).
2. If an external asset is used, it must be free and permissively licensed for commercial use and modification (for
   example CC0, CC-BY, SIL OFL for fonts, MIT/Apache for code and tools), or explicitly commissioned/owned by the project.
   No "free for non-commercial use", "editorial only", ripped or unclear-license assets.
3. Before committing an asset, add a row to the table in section 1 (or a new section for third-party assets) with:
   - file path(s) and what it is;
   - author / creator and source URL;
   - license name and where the license text is kept (for example `docs/licenses/<name>.txt` or a URL);
   - date obtained and whether it was modified (and how);
   - attribution text, if the license requires one.
4. Keep the original license file or a link to it. If attribution is required, surface it in the game's credits screen
   (to be added with the first third-party asset) and in this file.
5. Do not import content that resembles protected characters, logos, vehicles, music or locations from existing games
   or other franchises.
6. When an asset is removed, remove or mark its row in the same change.

## 5. Current third-party asset count

Zero. The repository and the supported Windows build (as well as the legacy v0.1.0 web build) contain no third-party
art, audio, font, model, texture, or code files beyond the Godot engine's own runtime content listed in section 2.
v0.3.0 added no audio, weapon/character models, textures, fonts or animations: all combat visuals are engine
primitives, procedural tracers and `Control` drawing. v0.4.0 added **no new assets at all** - only GDScript scripts,
test scenes, PowerShell tooling and documentation. Remote players, vehicles and guards are instances of the existing
original scenes (`scenes/player/player.tscn`, `scenes/vehicles/sedan.tscn`, `scenes/ai/enemy.tscn`); the co-op menu
panel and HUD line are built from the same engine `Control` nodes and `StyleBoxFlat` styling as the rest of the UI,
with the engine's bundled default font. Nothing in v0.4.0 requires a new license entry, attribution or asset
download, and no new dependency was added (ENet is part of the pinned Godot 4.8-stable runtime). v0.5.0 added **no
art, audio, texture, font or dependency assets** either: the police officer scene is engine primitives, the Quick Cash
kiosk is blockout geometry, and the wanted HUD/`BUSTED` banner reuse the existing `Control`/`StyleBoxFlat` styling and
engine default font. Nothing in v0.5.0 requires a new license entry or attribution.
