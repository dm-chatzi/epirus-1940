// Overcast winter sky: a pale horizon, darker and cooler above, with broad soft clouds.
//
// Static on purpose: it does not use TIME, so Godot renders the sky's light and reflections
// (the radiance map) once, and not on every frame.
//
// There is no sun disc. The clouds are a little brighter around the direction of the
// DirectionalLight3D, so the sky, the reflections and the shadows agree on where the sun is.
shader_type sky;

group_uniforms sky;
uniform vec3 horizon_color : source_color = vec3(0.735, 0.75, 0.765);
uniform vec3 top_color : source_color = vec3(0.50, 0.535, 0.575);
// Lower: the pale horizon reaches higher up.
uniform float sky_curve : hint_range(0.1, 2.0) = 0.6;
// How much brighter the clouds are around the hidden sun.
uniform float sun_glow : hint_range(0.0, 1.0) = 0.25;

group_uniforms lighting;
// How strongly the sky lights the scene and shows in reflections. It does not change how bright
// the sky itself looks. Environment > Ambient Light > Energy has no effect while all of the
// ambient light comes from the sky, so this is the control for the soft fill light.
uniform float fill_light : hint_range(0.0, 4.0) = 1.7;

group_uniforms clouds;
uniform float cloud_contrast : hint_range(0.0, 1.0) = 0.22;
uniform float cloud_scale : hint_range(0.2, 5.0) = 1.1;

group_uniforms below_horizon;
// What the camera sees past the edges of the map: mist that gets deeper further down.
uniform vec3 mist_color : source_color = vec3(0.44, 0.465, 0.49);
uniform float mist_curve : hint_range(0.05, 2.0) = 0.5;
// What lights the units from below and shows in reflections: the ground, not the mist.
uniform vec3 ground_bounce_color : source_color = vec3(0.30, 0.285, 0.25);

float random(vec2 cell) {
	vec3 p = fract(vec3(cell.xyx) * 0.1031);
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

float noise(vec2 p) {
	vec2 cell = floor(p);
	vec2 f = fract(p);
	f = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	return mix(
		mix(random(cell), random(cell + vec2(1.0, 0.0)), f.x),
		mix(random(cell + vec2(0.0, 1.0)), random(cell + vec2(1.0, 1.0)), f.x), f.y
	);
}

// 0 to 1, around 0.5. The rotation between octaves hides the grid of the noise.
float clouds(vec2 p) {
	float sum = 0.0;
	float weight = 0.5;
	for (int i = 0; i < 4; i++) {
		sum += noise(p) * weight;
		p = mat2(vec2(1.6, 1.2), vec2(-1.2, 1.6)) * p + 17.0;
		weight *= 0.5;
	}
	return sum / 0.9375;
}

void sky() {
	float up = EYEDIR.y;
	vec3 color;
	if (up >= 0.0) {
		color = mix(horizon_color, top_color, pow(up, sky_curve));
		// A flat cloud layer seen from below. The constant keeps it finite at the horizon,
		// where the clouds also fade into haze.
		vec2 layer = EYEDIR.xz / (up + 0.22) * cloud_scale;
		float cover = clouds(layer * vec2(1.0, 1.5) + 5.0) * 2.0 - 1.0;
		color *= 1.0 + cover * cloud_contrast * smoothstep(0.0, 0.35, up);
	} else if (AT_CUBEMAP_PASS) {
		color = mix(horizon_color, ground_bounce_color, smoothstep(0.0, 0.12, -up));
	} else {
		color = mix(horizon_color, mist_color, pow(-up, mist_curve));
	}
	if (LIGHT0_ENABLED && !(AT_CUBEMAP_PASS && up < 0.0)) {
		float towards_sun = max(dot(EYEDIR, LIGHT0_DIRECTION), 0.0);
		color *= 1.0 + sun_glow * pow(towards_sun, 3.0) * smoothstep(-0.1, 0.3, up);
	}
	if (AT_CUBEMAP_PASS) {
		color *= fill_light;
	} else {
		// Less than one 8-bit step of noise, against visible bands in the slow gradients.
		color += (fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715)))) - 0.5) / 255.0 * 0.6;
	}
	COLOR = color;
}
