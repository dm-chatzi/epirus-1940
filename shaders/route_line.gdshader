// Dashed line for planned routes. Each MultiMesh instance is a 1 x 1 m plane,
// stretched to the length of one straight leg by route_overlay.gd. Colour and width
// are uniforms, so changing the emphasis does not touch the instances.
shader_type spatial;
render_mode unshaded, depth_draw_never;
// Draw each screen pixel once, so overlapping lines do not add up to a darker one.
stencil_mode read, write, compare_not_equal, 1;

uniform vec4 line_color : source_color = vec4(1.0);
uniform float line_width = 0.1;
uniform float dash_length = 0.6;
uniform float gap_length = 0.4;

// Lines never get thinner than this on screen, so they survive zooming out.
const float MIN_PIXEL_WIDTH = 2.0;

varying float leg_length;

void vertex() {
	leg_length = length(MODEL_MATRIX[2].xyz);
	float view_depth = -(MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).z;
	float metres_per_pixel = 2.0 * view_depth / abs(PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y);
	VERTEX.x *= max(line_width, MIN_PIXEL_WIDTH * metres_per_pixel);
}

void fragment() {
	// Metres from the destination end, so dashes stay still while the unit walks
	// and the leg gets shorter from the other end.
	float along = UV.y * leg_length;
	float period = dash_length + gap_length;
	float from_center = abs(mod(along, period) - 0.5 * dash_length);
	from_center = min(from_center, period - from_center);
	float edge = fwidth(along);
	float dash = 1.0 - smoothstep(0.5 * dash_length - edge, 0.5 * dash_length + edge, from_center);
	// Far away the dashes are smaller than a pixel: fade to their average instead.
	dash = mix(dash, dash_length / period, smoothstep(0.25, 0.5, edge / period));
	// Gaps must not claim the pixel in the stencil.
	if (dash < 0.05) {
		discard;
	}
	ALBEDO = line_color.rgb;
	ALPHA = line_color.a * dash;
}
