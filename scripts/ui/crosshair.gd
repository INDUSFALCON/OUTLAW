class_name Crosshair
extends Control
## On-foot aiming reticle drawn at screen centre.
##
## Purely presentational: [Hud] pushes the player's combat readout into
## [method set_state] at 10 Hz and the control redraws when a value changes.
## Draws four ticks whose gap grows with weapon spread, a centre dot, an X hit
## marker while [member hit_alpha] is positive and a reload progress ring.

const TICK_COLOR := Color(0.95, 0.97, 1.0, 0.92)
const DOT_COLOR := Color(0.95, 0.97, 1.0, 0.95)
const HIT_COLOR := Color(1.0, 0.45, 0.36, 1.0)
const RELOAD_COLOR := Color(0.94902, 0.639216, 0.227451, 1.0)
const RELOAD_TRACK_COLOR := Color(0.95, 0.97, 1.0, 0.18)

var aiming: bool = false
var spread_degrees: float = 1.0
var hit_alpha: float = 0.0
var reloading: bool = false
var reload_progress: float = 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(false)


## Pushes the current combat readout; only redraws when something changed.
func set_state(
	p_aiming: bool,
	p_spread_degrees: float,
	p_hit_alpha: float,
	p_reloading: bool,
	p_reload_progress: float
) -> void:
	var s := "%s|%.2f|%.3f|%s|%.3f" % [p_aiming, p_spread_degrees, p_hit_alpha, p_reloading, p_reload_progress]
	if s == _last_state:
		return
	_last_state = s
	aiming = p_aiming
	spread_degrees = p_spread_degrees
	hit_alpha = clampf(p_hit_alpha, 0.0, 1.0)
	reloading = p_reloading
	reload_progress = clampf(p_reload_progress, 0.0, 1.0)
	queue_redraw()


## Snapshot of the last pushed state (tests/telemetry).
func get_state() -> Dictionary:
	return {
		"aiming": aiming,
		"spread_degrees": spread_degrees,
		"hit_alpha": hit_alpha,
		"reloading": reloading,
		"reload_progress": reload_progress,
	}


var _last_state: String = ""


func _draw() -> void:
	var center := size * 0.5
	# Ticks: closer while aiming, spread out with wider weapon cones.
	var gap := (5.0 if aiming else 8.0) + clampf(spread_degrees, 0.0, 8.0) * 1.35
	var tick := 7.0 if aiming else 9.0
	var width := 2.0
	for dir: Vector2 in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
		draw_line(center + dir * gap, center + dir * (gap + tick), TICK_COLOR, width, true)
	draw_circle(center, 1.6, DOT_COLOR, true, -1.0, true)

	if reloading:
		var radius := 22.0
		draw_arc(center, radius, 0.0, TAU, 32, RELOAD_TRACK_COLOR, 3.0, true)
		if reload_progress > 0.001:
			draw_arc(center, radius, -PI * 0.5, -PI * 0.5 + TAU * reload_progress, 32, RELOAD_COLOR, 3.0, true)

	if hit_alpha > 0.0:
		var inner := 9.0
		var outer := 17.0
		var color := Color(HIT_COLOR.r, HIT_COLOR.g, HIT_COLOR.b, hit_alpha)
		for diag: Vector2 in [Vector2(1, 1), Vector2(1, -1), Vector2(-1, 1), Vector2(-1, -1)]:
			var dir := diag.normalized()
			draw_line(center + dir * inner, center + dir * outer, color, 2.6, true)
