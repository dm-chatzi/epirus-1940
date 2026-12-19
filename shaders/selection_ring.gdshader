// Draws a flat ring on a 2 x 2 m plane. The instance uniforms are set per unit by
// selection_ring.gd, so every ring can share one mesh and one material.
shader_type spatial;
render_mode unshaded, depth_draw_never;

instance uniform vec4 ring_color : source_color = vec4(1.0);
// Inner radius as a fraction of the outer radius.
instance uniform float inner_ratio = 0.85;

void fragment() {
	float distance_from_center = length(UV * 2.0 - 1.0);
	// About one screen pixel, for smooth edges at every zoom level.
	float edge = fwidth(distance_from_center);
	// Keep the line at least two pixels wide, so it stays visible when zoomed out.
	float inner = min(inner_ratio, 1.0 - 2.0 * edge);
	float outside_inner = smoothstep(inner - edge, inner, distance_from_center);
	float inside_outer = 1.0 - smoothstep(1.0 - edge, 1.0, distance_from_center);
	ALBEDO = ring_color.rgb;
	ALPHA = ring_color.a * outside_inner * inside_outer;
}
