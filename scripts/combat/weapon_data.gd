class_name WeaponData
extends Resource
## Data-driven tuning for one firearm archetype (GDD/TDD section 6.2).
##
## All firearms share this interface and fire hitscan rays in the prototype.
## New weapons are authored as `.tres` resources in `data/weapons/` instead of
## new scripts. Values are metres, seconds, degrees and hit points.

@export var weapon_id: StringName = &"pistol"
@export var display_name: String = "Weapon"
@export var category: String = "handgun"

@export_group("Damage")
@export var damage: float = 20.0
## Number of hitscan rays per trigger pull (1 for firearms, several for shotguns).
@export var pellets: int = 1
@export var max_range: float = 60.0
## Full damage inside this distance, then linear falloff to `min_damage_ratio`.
@export var falloff_start: float = 25.0
@export var falloff_end: float = 50.0
@export var min_damage_ratio: float = 0.55

@export_group("Handling")
## Cone half-angle in degrees applied to every pellet.
@export var spread_degrees: float = 1.0
## Trigger pulls per second (also the minimum time between shots).
@export var fire_rate: float = 4.0
@export var automatic: bool = false
@export var magazine_size: int = 12
@export var starting_reserve: int = 48
@export var max_reserve: int = 48
@export var reload_time: float = 1.4

@export_group("Recoil")
## Upward camera kick in degrees per shot.
@export var recoil_pitch_degrees: float = 1.0
## Maximum random horizontal kick in degrees per shot.
@export var recoil_yaw_degrees: float = 0.25
