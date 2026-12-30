class_name VehicleData
extends Resource
## Data-driven tuning for one vehicle archetype (GDD section 5 / 14.3).
##
## [VehicleController] reads every handling and durability value from this
## resource so new vehicles are authored as data plus a scene, not new code.
## Units: metres, seconds, radians, newtons and metres per second.

@export_group("Identity")
## Stable identifier used by save data and future spawn tables.
@export var vehicle_id: StringName = &"vehicle"
## Name shown in the HUD and interaction prompt.
@export var display_name: String = "Vehicle"

@export_group("Body and drivetrain")
@export var mass: float = 1200.0
## Top forward speed in m/s (drive force fades to zero as speed approaches it).
@export var max_speed: float = 32.0
## Top reverse speed in m/s.
@export var reverse_speed: float = 8.0
## Forward acceleration in m/s^2 at low speed.
@export var acceleration: float = 7.2
## Reverse acceleration in m/s^2 at low speed.
@export var reverse_acceleration: float = 4.5
## Shape of the drive-force falloff toward max_speed (2 = concave arcade curve).
@export var engine_falloff_exponent: float = 2.0
## Wheel brake strength while holding brake/reverse against motion.
@export var braking: float = 42.0
## Rear-wheel brake strength while the handbrake is held.
@export var handbrake_braking: float = 64.0
## Light rear brake drag when coasting with no throttle input.
@export var engine_braking: float = 2.0
## Brake applied to every wheel while parked or wrecked.
@export var parking_brake: float = 40.0
## Centre of mass relative to the vehicle root. A low centre resists rollover.
@export var center_of_mass: Vector3 = Vector3(0.0, 0.32, 0.0)
## Linear drag (1/s), applied as a replacement for the project default.
@export var linear_damp: float = 0.02
## Angular drag (1/s), applied as a replacement for the project default.
@export var angular_damp: float = 0.2

@export_group("Steering")
## Maximum road-wheel angle in radians at standstill.
@export var max_steer_angle: float = 0.52
## How fast the road wheels turn toward the target angle (rad/s).
@export var steering_rate: float = 3.2
## Steering feel reference speed (m/s): higher = tighter steering at speed.
@export var steering_falloff_speed: float = 9.0
## Curve shape of the speed-sensitive steering falloff.
@export var steering_falloff_exponent: float = 2.0
## Lower bound of the speed-sensitive steering multiplier.
@export var min_steer_factor: float = 0.05

@export_group("Wheels and suspension")
@export var wheel_radius: float = 0.36
## Distance from the wheel hardpoint down to the fully relaxed wheel.
@export var wheel_rest_length: float = 0.12
@export var suspension_travel: float = 0.18
@export var suspension_stiffness: float = 40.0
@export var suspension_max_force: float = 6000.0
@export var damping_compression: float = 0.5
@export var damping_relaxation: float = 0.9
## Tyre grip (friction slip) for steering wheels.
@export var front_grip: float = 2.8
## Tyre grip (friction slip) for driven rear wheels.
@export var rear_grip: float = 3.0
## Rear grip multiplier while the handbrake is held (lower = more slide).
@export var handbrake_rear_grip: float = 0.45
@export var wheel_roll_influence: float = 0.1

@export_group("Durability")
@export var engine_health_max: float = 100.0
@export var body_health_max: float = 100.0
## Contact speed change (m/s) below which an impact causes no damage.
@export var impact_threshold: float = 5.5
## Body damage per m/s of impact speed above the threshold.
@export var body_damage_scale: float = 5.5
## Engine damage per m/s above the threshold for a fully frontal impact.
@export var engine_damage_scale: float = 9.0
## Extra body damage fraction for a fully frontal impact (0 = none).
@export var frontal_body_bonus: float = 0.5
