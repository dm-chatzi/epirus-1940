// Confirmation mark for a move order: a ring with four chevrons pointing inward,
// on a 2 x 2 m plane. Set per marker by move_marker.gd, so all markers share one
// mesh and one material.
shader_type spatial;
render_mode unshaded, depth_draw_never;

instance uniform vec4 marker_color : source_color = vec4(1.0);

const float RING_RADIUS = 0.45;
const float CHEVRON_TIP = 0.62;
const float CHEVRON_SIZE = 0.2;
const float HALF_WIDTH = 0.05;

void fragment() {
	vec2 p = abs(UV * 2.0 - 1.0);
	// About one screen pixel. Lines are at least that wide, to survive zooming out.
	float edge = fwidth(length(p));
	float half_width = max(HALF_WIDTH, edge);

	float ring = abs(length(p) - RING_RADIUS);

	// Fold the four directions onto one: x along the arm, y across it.
	vec2 arm = p.x > p.y ? p.xy : p.yx;
	float chevron = abs(arm.x - CHEVRON_TIP - arm.y) * 0.7071;
	chevron = max(chevron, arm.y - CHEVRON_SIZE + half_width);

	float shape = min(ring, chevron);
	ALBEDO = marker_color.rgb;
	ALPHA = marker_color.a * (1.0 - smoothstep(half_width - edge, half_width, shape));
}
