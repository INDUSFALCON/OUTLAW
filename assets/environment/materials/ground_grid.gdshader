shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

// World-space measurement grid used by blockout/test environments.
// Because it is projected from world XZ, the grid stays glued to the ground
// regardless of mesh size, which makes speed, scale and alignment easy to read.

uniform vec3 base_color : source_color = vec3(0.32, 0.34, 0.36);
uniform vec3 line_color : source_color = vec3(0.22, 0.24, 0.26);
uniform vec3 major_line_color : source_color = vec3(0.62, 0.64, 0.66);
uniform float cell_size = 2.0;
uniform float major_every = 5.0;
uniform float minor_line_width = 1.0;
uniform float major_line_width = 2.0;
uniform float roughness : hint_range(0.0, 1.0) = 0.92;
uniform float checker_contrast : hint_range(0.0, 0.2) = 0.045;

varying vec3 world_position;

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float grid_line(vec2 coord, float width_px) {
	vec2 derivative = max(fwidth(coord), vec2(1e-5));
	vec2 grid = abs(fract(coord - 0.5) - 0.5) / derivative;
	float line = min(grid.x, grid.y);
	return 1.0 - clamp(line / width_px, 0.0, 1.0);
}

void fragment() {
	vec2 cell = world_position.xz / cell_size;
	vec2 major_cell = cell / major_every;
	float checker = mod(floor(cell.x) + floor(cell.y), 2.0);
	vec3 color = base_color * mix(1.0 - checker_contrast, 1.0 + checker_contrast, checker);
	color = mix(color, line_color, grid_line(cell, minor_line_width) * 0.85);
	color = mix(color, major_line_color, grid_line(major_cell, major_line_width) * 0.9);
	ALBEDO = color;
	ROUGHNESS = roughness;
	SPECULAR = 0.25;
}
