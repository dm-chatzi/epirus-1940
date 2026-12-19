// Waypoint marks on a 2 x 2 m plane, one MultiMesh instance per waypoint: a diamond
// outline, or a ring with a solid centre at the end of a route. The instance says
// only what the waypoint is (custom data x = active, y = final); colours and sizes
// are uniforms, so changing the emphasis does not touch the instances.
shader_type spatial;
render_mode unshaded, depth_draw_never;

uniform vec4 waypoint_color : source_color = vec4(1.0);
uniform vec4 active_color : source_color = vec4(1.0);
// Centre to edge, in metres.
uniform float waypoint_size = 0.4;
uniform float active_size = 0.5;
uniform float final_size = 0.5;

const float LINE_WIDTH = 0.28;
const float CENTER_SIZE = 0.45;
// Marks never get smaller than this on screen, centre to edge.
const float MIN_PIXEL_RADIUS = 6.0;

varying flat float is_active;
varying flat float is_final;

void vertex() {
	is_active = INSTANCE_CUSTOM.x;
	is_final = INSTANCE_CUSTOM.y;
	float size = max(waypoint_size, max(is_active * active_size, is_final * final_size));
	float view_depth = -(MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).z;
	float metres_per_pixel = 2.0 * view_depth / abs(PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y);
	VERTEX.xz *= max(size, MIN_PIXEL_RADIUS * metres_per_pixel);
}

void fragment() {
	vec2 p = abs(UV * 2.0 - 1.0);
	float from_center = mix(p.x + p.y, length(p), is_final);
	float edge = fwidth(from_center);
	float inner = min(1.0 - LINE_WIDTH, 1.0 - 2.0 * edge);
	float outline = smoothstep(inner - edge, inner, from_center);
	float center = is_final * (1.0 - smoothstep(CENTER_SIZE - edge, CENTER_SIZE, from_center));
	float inside = 1.0 - smoothstep(1.0 - edge, 1.0, from_center);
	vec4 color = mix(waypoint_color, active_color, is_active);
	ALBEDO = color.rgb;
	ALPHA = color.a * max(outline, center) * inside;
}
