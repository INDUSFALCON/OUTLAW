extends Node3D
## Blockout test range for validating player movement, camera collision and
## baseline rendering on the Compatibility renderer.
##
## Geometry is generated from the declarative tables below, so iterating on the
## obstacle course never means hand-editing dozens of nodes. This is a test
## environment only: production districts will be authored scenes streamed by
## the world sector system.
##
## The traffic sedan in [code]test_range.tscn[/code] loops around an octagon on
## the east side of the range (x 25..46, z -40..40), clear of the central test
## corridor and the vehicle lanes so autopilot traffic never crosses them.
##
## The west side (around x -44..-24, z 4..22) is the Milestone 04 combat yard:
## three patrolling guards and cover crates sit inside a dormant
## [CombatEncounter] that wakes when the player walks in. It is clear of the
## central corridor (x ~ -5) and the east-side traffic loop so existing vehicle
## and traffic checks never trigger it.
##
## Milestone 06 adds the Quick Cash kiosk just east of the spawn (around
## x 6.5, z 14): a counter, back wall, canopy and a visual-only sign. The
## [WantedDirector] node in [code]test_range.tscn[/code] uses the same kiosk
## position for the rob prompt, robbery and police dispatch.

## Physics layer 1 ("world") from project.godot layer_names.
const WORLD_LAYER := 1

const GROUND_SIZE := 110.0
const GROUND_THICKNESS := 0.5
const WALL_HEIGHT := 3.0
const WALL_THICKNESS := 0.6
const GROUND_SHADER := preload("res://assets/environment/materials/ground_grid.gdshader")

## Colour palette (original, project-owned placeholder materials).
const MATERIAL_COLORS := {
	"wall": Color(0.42, 0.44, 0.46),
	"step_a": Color(0.72, 0.55, 0.34),
	"step_b": Color(0.62, 0.46, 0.28),
	"platform": Color(0.36, 0.45, 0.52),
	"ramp": Color(0.55, 0.52, 0.46),
	"pillar": Color(0.55, 0.30, 0.24),
	"crate": Color(0.78, 0.45, 0.20),
	"crate_alt": Color(0.20, 0.48, 0.50),
	"barrier": Color(0.62, 0.63, 0.62),
	"desert": Color(0.52, 0.45, 0.36),
	"skyline": Color(0.30, 0.36, 0.44),
	"kiosk": Color(0.16, 0.52, 0.56),
	"kiosk_trim": Color(0.92, 0.62, 0.22),
}

## Static boxes. "position" is the box centre in metres, "size" its full
## extents, "material" a key in MATERIAL_COLORS. "rotation" (degrees) and
## "collision" (default true) are optional.
const BOXES := [
	# --- Distant scenery: desert floor and a loose skyline for depth cues ---
	{"position": Vector3(0, -0.08, 0), "size": Vector3(500, 0.1, 500), "material": "desert", "collision": false},
	{"position": Vector3(-45, 12, -85), "size": Vector3(18, 24, 18), "material": "skyline", "collision": false},
	{"position": Vector3(-10, 18, -95), "size": Vector3(22, 36, 20), "material": "skyline", "collision": false},
	{"position": Vector3(28, 14, -88), "size": Vector3(16, 28, 16), "material": "skyline", "collision": false},
	{"position": Vector3(12, 8, -78), "size": Vector3(10, 16, 10), "material": "skyline", "collision": false},
	{"position": Vector3(66, 9, -72), "size": Vector3(14, 18, 14), "material": "skyline", "collision": false},
	{"position": Vector3(-78, 10, -62), "size": Vector3(16, 20, 16), "material": "skyline", "collision": false},
	{"position": Vector3(86, 8, 8), "size": Vector3(16, 16, 16), "material": "skyline", "collision": false},
	{"position": Vector3(-86, 9, 12), "size": Vector3(18, 18, 18), "material": "skyline", "collision": false},

	# --- Perimeter walls ---
	{"position": Vector3(0, 1.5, -55.3), "size": Vector3(110.6, 3.0, 0.6), "material": "wall"},
	{"position": Vector3(0, 1.5, 55.3), "size": Vector3(110.6, 3.0, 0.6), "material": "wall"},
	{"position": Vector3(-55.3, 1.5, 0), "size": Vector3(0.6, 3.0, 110.6), "material": "wall"},
	{"position": Vector3(55.3, 1.5, 0), "size": Vector3(0.6, 3.0, 110.6), "material": "wall"},

	# --- Crate steps (left of spawn): 0.5 m risers up to a 2.0 m stack ---
	{"position": Vector3(-8, 0.25, 5.05), "size": Vector3(3, 0.5, 2.4), "material": "step_a"},
	{"position": Vector3(-8, 0.5, 2.65), "size": Vector3(3, 1.0, 2.4), "material": "step_b"},
	{"position": Vector3(-8, 0.75, 0.25), "size": Vector3(3, 1.5, 2.4), "material": "step_a"},
	{"position": Vector3(-8, 1.0, -2.15), "size": Vector3(3, 2.0, 2.4), "material": "step_b"},

	# --- Raised platform and ramp (right of spawn) ---
	{"position": Vector3(8, 0.75, -4.0), "size": Vector3(7, 1.5, 7), "material": "platform"},
	{"position": Vector3(8, 0.61, 2.99), "size": Vector3(4, 0.3, 7.2), "material": "ramp", "rotation": Vector3(11.86, 0, 0)},

	# --- Tall pillars: camera collision / spring-arm test ---
	{"position": Vector3(-16, 3.0, -6), "size": Vector3(1.2, 6, 1.2), "material": "pillar"},
	{"position": Vector3(-12, 3.0, -9), "size": Vector3(1.2, 6, 1.2), "material": "pillar"},
	{"position": Vector3(-17, 3.0, -12), "size": Vector3(1.2, 6, 1.2), "material": "pillar"},
	{"position": Vector3(-13, 3.0, -15), "size": Vector3(1.2, 6, 1.2), "material": "pillar"},

	# --- Crate cluster (far right of spawn): jump and mantling tests ---
	{"position": Vector3(18, 0.75, 9), "size": Vector3(1.5, 1.5, 1.5), "material": "crate"},
	{"position": Vector3(18, 1.9, 9), "size": Vector3(0.8, 0.8, 0.8), "material": "crate_alt"},
	{"position": Vector3(20.2, 0.5, 9.4), "size": Vector3(1.0, 1.0, 1.0), "material": "crate_alt"},
	{"position": Vector3(17.6, 0.5, 11.2), "size": Vector3(1.0, 1.0, 1.0), "material": "crate"},
	{"position": Vector3(18, 1.0, 13.4), "size": Vector3(2.0, 2.0, 2.0), "material": "crate_alt"},

	# --- Barriers: wall-slide and collision tests ---
	{"position": Vector3(0, 0.6, -10.5), "size": Vector3(6, 1.2, 0.5), "material": "barrier"},
	{"position": Vector3(-3, 0.6, -15), "size": Vector3(0.5, 1.2, 5), "material": "barrier"},
	{"position": Vector3(14, 0.5, -15), "size": Vector3(4, 1.0, 1.0), "material": "barrier", "rotation": Vector3(0, 35, 0)},
	{"position": Vector3(-13, 0.75, 7), "size": Vector3(5, 1.5, 0.8), "material": "barrier", "rotation": Vector3(0, -25, 0)},

	# --- Combat yard (west side): cover crates and a back barrier ---------------
	{"position": Vector3(-27, 0.6, 18.0), "size": Vector3(1.8, 1.2, 1.8), "material": "crate"},
	{"position": Vector3(-33, 0.6, 5.5), "size": Vector3(1.8, 1.2, 1.8), "material": "crate_alt"},
	{"position": Vector3(-38, 0.6, 14.0), "size": Vector3(1.8, 1.2, 1.8), "material": "crate"},
	{"position": Vector3(-25.5, 0.5, 10.2), "size": Vector3(1.0, 1.0, 1.0), "material": "crate_alt"},
	{"position": Vector3(-44.5, 0.8, 14.0), "size": Vector3(0.8, 1.6, 6.0), "material": "barrier"},

	# --- Quick Cash kiosk (east of spawn): Milestone 06 robbery spot --------
	{"position": Vector3(6.5, 0.55, 14.25), "size": Vector3(2.6, 1.1, 0.8), "material": "kiosk"},
	{"position": Vector3(6.5, 1.65, 13.85), "size": Vector3(2.8, 2.3, 0.2), "material": "kiosk"},
	{"position": Vector3(6.5, 2.86, 14.15), "size": Vector3(3.2, 0.16, 1.7), "material": "kiosk_trim"},
	{"position": Vector3(6.5, 2.2, 14.0), "size": Vector3(2.0, 0.42, 0.08), "material": "kiosk_trim", "collision": false},
]


func _ready() -> void:
	_build_environment()


func _build_environment() -> void:
	var environment_root := Node3D.new()
	environment_root.name = "Environment"
	add_child(environment_root)

	var materials := _create_materials()
	_add_box(
		{"position": Vector3(0, -GROUND_THICKNESS * 0.5, 0), "size": Vector3(GROUND_SIZE, GROUND_THICKNESS, GROUND_SIZE)},
		materials["ground"], environment_root
	)
	for spec: Dictionary in BOXES:
		var material: Material = materials[spec["material"]]
		var collide: bool = spec.get("collision", true)
		_add_box(spec, material, environment_root, collide)


func _create_materials() -> Dictionary:
	var materials := {"ground": ShaderMaterial.new()}
	(materials["ground"] as ShaderMaterial).shader = GROUND_SHADER
	for key: String in MATERIAL_COLORS:
		materials[key] = _make_material(MATERIAL_COLORS[key])
	return materials


func _make_material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.9
	material.metallic = 0.0
	return material


## Adds a box to [param parent]. With collision enabled the box becomes a
## StaticBody3D on the world layer with a matching BoxShape3D; otherwise it is
## a visual-only MeshInstance3D (used for distant scenery).
func _add_box(spec: Dictionary, material: Material, parent: Node3D, collide: bool = true) -> void:
	var size: Vector3 = spec["size"]
	var mesh_instance := MeshInstance3D.new()
	var box_mesh := BoxMesh.new()
	box_mesh.size = size
	box_mesh.material = material
	mesh_instance.mesh = box_mesh

	if collide:
		var body := StaticBody3D.new()
		body.collision_layer = WORLD_LAYER
		body.collision_mask = 0
		body.position = spec["position"]
		body.rotation_degrees = spec.get("rotation", Vector3.ZERO)
		var collision := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = size
		collision.shape = shape
		body.add_child(mesh_instance)
		body.add_child(collision)
		parent.add_child(body)
	else:
		mesh_instance.position = spec["position"]
		mesh_instance.rotation_degrees = spec.get("rotation", Vector3.ZERO)
		parent.add_child(mesh_instance)
