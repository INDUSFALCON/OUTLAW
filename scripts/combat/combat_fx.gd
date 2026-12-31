class_name CombatFx
extends Node3D
## Short-lived tracer lines drawn from shared gunshot events.
##
## Listens to [EventBus.gunshot_fired] so player and enemy firearms share one
## effect path. All active tracers are batched into a single ImmediateMesh of
## line primitives and fade out over a fraction of a second.

const TRACER_LIFETIME := 0.09
const MAX_TRACERS := 24
const PLAYER_TRACER_COLOR := Color(1.0, 0.78, 0.35, 1.0)
const ENEMY_TRACER_COLOR := Color(1.0, 0.32, 0.24, 1.0)

var _mesh: ImmediateMesh
var _material: StandardMaterial3D
var _tracers: Array[Dictionary] = []


func _ready() -> void:
	add_to_group("combat_fx")
	_mesh = ImmediateMesh.new()
	_material = StandardMaterial3D.new()
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_material.vertex_color_use_as_albedo = true
	_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	var instance := MeshInstance3D.new()
	instance.name = "TracerMesh"
	instance.mesh = _mesh
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(instance)
	EventBus.gunshot_fired.connect(_on_gunshot_fired)


func _on_gunshot_fired(shooter: Node3D, origin: Vector3, end: Vector3, hit: bool, _loudness: float) -> void:
	if shooter == null or not is_instance_valid(shooter):
		return
	var color := PLAYER_TRACER_COLOR if shooter.is_in_group("player") else ENEMY_TRACER_COLOR
	_tracers.append({
		"from": origin,
		"to": end,
		"color": color,
		"ttl": TRACER_LIFETIME,
		"hit": hit,
	})
	if _tracers.size() > MAX_TRACERS:
		_tracers.pop_front()


func _process(delta: float) -> void:
	if _tracers.is_empty():
		if _mesh.get_surface_count() > 0:
			_mesh.clear_surfaces()
		return
	var kept: Array[Dictionary] = []
	for tracer: Dictionary in _tracers:
		var ttl: float = float(tracer["ttl"]) - delta
		if ttl > 0.0:
			tracer["ttl"] = ttl
			kept.append(tracer)
	_tracers = kept

	_mesh.clear_surfaces()
	if _tracers.is_empty():
		return
	_mesh.surface_begin(Mesh.PRIMITIVE_LINES, _material)
	for tracer: Dictionary in _tracers:
		var color: Color = tracer["color"]
		var alpha := clampf(float(tracer["ttl"]) / TRACER_LIFETIME, 0.0, 1.0)
		var from: Vector3 = tracer["from"]
		var to: Vector3 = tracer["to"]
		_mesh.surface_set_color(Color(color.r, color.g, color.b, alpha))
		_mesh.surface_add_vertex(from)
		_mesh.surface_set_color(Color(color.r, color.g, color.b, alpha * 0.55))
		_mesh.surface_add_vertex(to)
	_mesh.surface_end()


## Number of tracers still being drawn (tests/telemetry).
func get_active_tracer_count() -> int:
	return _tracers.size()
