// Winter ground: grass, soil, gravel, mud and snow on one opaque surface, with a dirt road.
//
// How a pixel is made:
//   1. Masks:   tiling noise, the road field and the parameters decide how much of each
//               layer is wanted here. Everything is measured in world metres.
//   2. Layers:  only the layers that are visible here are sampled, then stacked from the
//               bottom up. Heights shape the borders, so soil fills the gaps of the grass.
//   3. Weather: moisture darkens and smooths the result, puddles flatten it, snow covers it.
//
// Presentation only. Gameplay must never read anything back from here: a weather system
// owns its own values and sends them in (snow_coverage, ground_wetness, mud_amount).
// The textures are made by tools/bake_ground_textures.gd.
shader_type spatial;

group_uniforms composition;
// Shares are roughly the part of the open field that is covered. Grass takes the rest.
uniform float soil_amount : hint_range(0.0, 1.0) = 0.26;
uniform float gravel_amount : hint_range(0.0, 1.0) = 0.1;
uniform float mud_amount : hint_range(0.0, 1.0) = 0.4;
// 0 is all straw, 1 is all olive meadow.
uniform float meadow_amount : hint_range(0.0, 1.0) = 0.5;
uniform float color_variation : hint_range(0.0, 1.0) = 0.5;

group_uniforms snow;
// Moves one fixed pattern up and down, so patches grow and shrink where they are.
uniform float snow_coverage : hint_range(0.0, 1.0) = 0.3;
uniform float snow_edge_softness : hint_range(0.01, 0.3) = 0.06;
uniform vec3 snow_tint : source_color = vec3(0.95, 0.965, 0.98);
uniform float snow_roughness : hint_range(0.0, 1.0) = 0.72;
uniform float snow_detail : hint_range(0.0, 2.0) = 0.8;

group_uniforms moisture;
uniform float ground_wetness : hint_range(0.0, 1.0) = 0.65;
uniform float wet_darkening : hint_range(0.0, 1.0) = 0.55;
uniform float wet_roughness : hint_range(0.0, 1.0) = 0.45;
uniform float puddle_amount : hint_range(0.0, 1.0) = 0.5;
// Silt makes the water pale and opaque.
uniform vec3 puddle_color : source_color = vec3(0.43, 0.41, 0.38);

group_uniforms road;
uniform bool road_enabled = true;
uniform float road_width : hint_range(1.0, 10.0) = 3.6;
uniform float road_edge_softness : hint_range(0.05, 3.0) = 0.7;
uniform float rut_separation : hint_range(0.5, 4.0) = 1.7;
uniform float road_mud : hint_range(0.0, 1.0) = 0.85;
uniform float road_gravel : hint_range(0.0, 1.0) = 0.4;
uniform float road_wetness : hint_range(0.0, 1.0) = 0.6;
uniform float road_snow_reduction : hint_range(0.0, 1.0) = 0.8;

group_uniforms texture_scale;
// Metres covered by one repeat. The scans are 2 m (grasses, snow) and 1.3 m (the rest).
uniform float dry_grass_scale : hint_range(0.5, 10.0) = 2.6;
uniform float meadow_scale : hint_range(0.5, 10.0) = 2.6;
uniform float soil_scale : hint_range(0.5, 10.0) = 1.7;
uniform float mud_scale : hint_range(0.5, 10.0) = 1.7;
uniform float gravel_scale : hint_range(0.5, 10.0) = 1.5;
uniform float snow_scale : hint_range(0.5, 10.0) = 2.6;
// One repeat of the pattern that places the materials. The map is 100 m.
uniform float macro_scale : hint_range(20.0, 400.0) = 110.0;

group_uniforms surface;
uniform float normal_strength : hint_range(0.0, 2.0) = 1.0;
uniform float occlusion_strength : hint_range(0.0, 1.0) = 0.7;
uniform vec3 dry_grass_tint : source_color = vec3(0.66, 0.655, 0.535);
uniform vec3 meadow_tint : source_color = vec3(0.7, 0.67, 0.5);
uniform vec3 soil_tint : source_color = vec3(1.0, 0.94, 0.86);
uniform vec3 mud_tint : source_color = vec3(1.0, 0.92, 0.82);
uniform vec3 gravel_tint : source_color = vec3(1.0, 0.98, 0.94);

group_uniforms map;
// Snow is thinner and soil more common within this distance of the map centre.
uniform float clearing_radius : hint_range(0.0, 100.0) = 26.0;
uniform float map_size = 100.0; // of the road field

group_uniforms textures;
// rgb = albedo, a = height
uniform sampler2D dry_grass_color : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D meadow_color : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D soil_color : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D mud_color : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D gravel_color : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D snow_color : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
// rg = normal (OpenGL), b = roughness, a = ambient occlusion
uniform sampler2D dry_grass_surface : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D meadow_surface : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D soil_surface : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D mud_surface : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D gravel_surface : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D snow_surface : filter_linear_mipmap_anisotropic, repeat_enable;
// rg = two broad noises, b = fine noise, a = clumps
uniform sampler2D noise_map : filter_linear_mipmap, repeat_enable;
// r = metres across the road, signed; g = metres along it
uniform sampler2D road_field : filter_linear, repeat_disable;

// Layers below this share are skipped.
const float VISIBLE = 0.01;

struct Layer {
	vec3 albedo;
	float height;
	vec2 slope; // world x and z of the normal
	float roughness;
	float occlusion;
};

varying vec3 world_position;
varying vec3 world_normal;

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

// Samples a material without visible repeats: the variation (a smooth noise) picks one of
// eight offsets of the same texture, and neighbouring regions are blended.
// Explicit gradients, because the jumps between offsets and the branches break automatic ones.
Layer sample_layer(sampler2D color_map, sampler2D surface_map, vec2 uv, float variation) {
	vec2 dx = dFdx(uv);
	vec2 dy = dFdy(uv);
	float region = floor(variation * 8.0);
	float position = fract(variation * 8.0);
	vec2 uv_a = uv + sin(vec2(3.0, 7.0) * region);
	vec2 uv_b = uv + sin(vec2(3.0, 7.0) * (region + 1.0));
	vec4 color_a = textureGrad(color_map, uv_a, dx, dy);
	vec4 color_b = textureGrad(color_map, uv_b, dx, dy);
	float blend = smoothstep(0.3, 0.7, position + (color_b.a - color_a.a) * 0.3);
	vec4 color = mix(color_a, color_b, blend);
	vec4 surface = mix(
		textureGrad(surface_map, uv_a, dx, dy), textureGrad(surface_map, uv_b, dx, dy), blend
	);
	// v grows towards +z, and green points to the top of the texture, which is -z.
	vec2 slope = (surface.rg * 2.0 - 1.0) * vec2(1.0, -1.0);
	return Layer(color.rgb, color.a, slope, surface.b, surface.a);
}

// How much of the upper layer shows: high parts of either material win at the border.
float height_blend(float amount, float lower, float upper) {
	float undecided = 4.0 * amount * (1.0 - amount);
	return smoothstep(0.25, 0.75, amount + (upper - lower) * undecided * 1.1);
}

Layer stack(Layer lower, Layer upper, float amount) {
	return Layer(
		mix(lower.albedo, upper.albedo, amount),
		mix(lower.height, upper.height, amount),
		mix(lower.slope, upper.slope, amount),
		mix(lower.roughness, upper.roughness, amount),
		mix(lower.occlusion, upper.occlusion, amount)
	);
}

// Covers about `share` of the area: everywhere the pattern (0 to 1) is below it.
float cover(float pattern, float share, float softness) {
	float limit = mix(-softness, 1.0 + softness, share);
	return 1.0 - smoothstep(limit - softness, limit + softness, pattern);
}

// Mixing noises pulls values towards 0.5; this spreads them out again.
float spread(float value, float contrast) {
	return clamp((value - 0.5) * contrast + 0.5, 0.0, 1.0);
}

// The slope of a height in metres, from its screen derivatives.
vec2 slope_of(float height, vec2 place) {
	vec2 px = dFdx(place);
	vec2 py = dFdy(place);
	float hx = dFdx(height);
	float hy = dFdy(height);
	float area = px.x * py.y - px.y * py.x;
	if (abs(area) < 1e-9) {
		return vec2(0.0);
	}
	vec2 gradient = vec2(hx * py.y - hy * px.y, hy * px.x - hx * py.x) / area;
	return clamp(-gradient, vec2(-0.8), vec2(0.8));
}

void fragment() {
	vec2 place = world_position.xz;

	// --- 1. Masks ---
	vec4 broad = texture(noise_map, place / macro_scale);
	vec4 medium = texture(noise_map, place.yx / (macro_scale * 0.29) + 0.37);
	vec4 fine = texture(noise_map, place / (macro_scale * 0.07) + 0.71);
	float rough_edge = (medium.b - 0.5) * 0.22 + (fine.b - 0.5) * 0.22;
	// Metres per pixel: small bumps fade out before they get smaller than a pixel and sparkle.
	float pixel_size = length(fwidth(place));
	float near = 1.0 - smoothstep(0.015, 0.06, pixel_size);
	float clearing = 1.0 - smoothstep(0.5, 1.5, length(place) / max(clearing_radius, 0.01));

	// Road: how much of it, and of its wheel tracks, is here.
	float road = 0.0;
	float rut = 0.0;
	float rut_depth = 0.0; // like rut, but smooth
	float strip = 0.0;
	float along_noise = 0.0;
	if (road_enabled) {
		vec2 field = texture(road_field, place / map_size + 0.5).rg;
		float across = field.r + (medium.r - 0.5) * 0.9;
		float half_width = road_width * 0.5 * (0.8 + 0.4 * medium.g);
		float edge = abs(across) + (fine.b - 0.5) * road_edge_softness + (medium.b - 0.5) * 0.5;
		road = 1.0 - smoothstep(half_width - road_edge_softness * 0.5, half_width + road_edge_softness * 0.5, edge);
		float from_rut = abs(abs(across) - rut_separation * 0.5) + (fine.b - 0.5) * 0.22;
		rut = (1.0 - smoothstep(0.12, 0.48, from_rut)) * road;
		rut_depth = (1.0 - smoothstep(0.0, 0.6, abs(abs(across) - rut_separation * 0.5))) * road;
		strip = (1.0 - smoothstep(0.1, rut_separation * 0.5, abs(across) + (fine.b - 0.5) * 0.5)) * road;
		// Breaks the tracks up along the road, and differently in each one.
		along_noise = texture(noise_map, vec2(field.g / 110.0, 0.3 + 0.2 * step(0.0, across))).b;
	}

	float soil_pattern = spread(mix(broad.r, medium.r, 0.4), 1.25) + rough_edge - clearing * 0.06;
	float soil_mask = cover(soil_pattern, soil_amount, 0.18);
	// Mud lies in the wettest part of the soil.
	float mud_mask = cover(soil_pattern + 0.1 + rough_edge, soil_amount * mud_amount * 1.3, 0.1);
	float gravel_pattern = spread(mix(medium.r, 1.0 - broad.g, 0.5), 1.25) + rough_edge * 1.5;
	float gravel_mask = cover(gravel_pattern, gravel_amount, 0.1) * 0.9;

	soil_mask = max(soil_mask, road * (1.0 - strip * 0.75));
	float road_mud_here = road * (0.35 + 0.65 * rut) * (1.0 - strip * 0.8);
	mud_mask = max(mud_mask, road_mud_here * road_mud * smoothstep(0.0, 0.4, mud_amount + 0.1));
	gravel_mask = max(gravel_mask, road * (1.0 - rut * 0.8) * road_gravel * smoothstep(0.35, 0.75, medium.b + fine.a * 0.2));

	// --- 2. Layers ---
	float variation = medium.g;
	Layer ground = sample_layer(dry_grass_color, dry_grass_surface, place / dry_grass_scale, variation);
	ground.albedo *= dry_grass_tint;
	float meadow_mask = cover(spread(mix(broad.b, medium.r, 0.6), 1.2) + rough_edge, meadow_amount, 0.3);
	if (meadow_mask > VISIBLE) {
		Layer meadow = sample_layer(meadow_color, meadow_surface, place / meadow_scale, variation);
		// The scan is fresh spring green; winter takes most of that away.
		meadow.albedo = mix(vec3(dot(meadow.albedo, vec3(0.3, 0.55, 0.15))), meadow.albedo, 0.5) * meadow_tint;
		// Both grasses grow through each other everywhere, so no hard borders here.
		ground = stack(ground, meadow, clamp(meadow_mask * 0.85 + 0.05 + (meadow.height - ground.height) * 0.6, 0.0, 1.0));
	}
	// Tufts and flattened patches, larger than the scans can show.
	float clumps = texture(dry_grass_color, place / (dry_grass_scale * 4.3) + 0.5).a;
	float tufts = (fine.a - 0.5) * 0.35 + (fine.b - 0.5) * 0.4 + (clumps - 0.5) * 0.8;
	ground.albedo *= 1.0 + tufts * color_variation * 1.3;
	float relief = tufts * 0.022 * near;

	if (soil_mask > VISIBLE) {
		Layer soil = sample_layer(soil_color, soil_surface, place / soil_scale, variation);
		soil.albedo *= soil_tint;
		float amount = height_blend(soil_mask, ground.height, soil.height);
		ground = stack(ground, soil, amount);
		relief *= 1.0 - 0.6 * amount;
	}
	if (gravel_mask > VISIBLE) {
		Layer gravel = sample_layer(gravel_color, gravel_surface, place / gravel_scale, variation);
		gravel.albedo *= gravel_tint;
		ground = stack(ground, gravel, height_blend(gravel_mask, ground.height, gravel.height));
	}
	if (mud_mask > VISIBLE) {
		Layer mud = sample_layer(mud_color, mud_surface, place / mud_scale, variation);
		mud.albedo *= mud_tint;
		ground = stack(ground, mud, height_blend(mud_mask, ground.height, mud.height));
	}
	ground.albedo *= 1.0 + (broad.b + medium.b - 1.0) * color_variation * 0.5;
	relief -= rut_depth * 0.1;
	ground.occlusion *= 1.0 - rut * 0.25;

	// --- 3. Weather ---
	// Snow. A low pattern value means snow comes early and stays long.
	float snow_shape = spread(mix(broad.g, medium.g, 0.45), 1.3) + clearing * 0.3 - 0.08;
	snow_shape += (road * 0.35 + rut_depth * 0.45) * road_snow_reduction;
	float snow_pattern = snow_shape + rough_edge * 1.3 + (ground.height - 0.5) * 0.25;
	// The power makes the covered area follow the parameter more closely at low values.
	float snow_limit = mix(-0.35, 1.35, pow(snow_coverage, 0.75));
	float snow = 1.0 - smoothstep(snow_limit - snow_edge_softness, snow_limit + snow_edge_softness, snow_pattern);
	// Deeper away from the edge, and meltwater just outside it.
	float snow_depth = 1.0 - smoothstep(snow_limit - 0.3, snow_limit, snow_pattern);
	// For the relief only: without the fine detail, which would turn into noise.
	float snow_relief = (1.0 - smoothstep(snow_limit - 0.3, snow_limit + 0.1, snow_shape)) * 0.12;
	float melting = (1.0 - smoothstep(0.0, 0.14, snow_pattern - snow_limit)) * step(0.001, snow_coverage);

	// Moisture. Bare ground holds water, low spots hold most.
	float bare = max(max(soil_mask, mud_mask), road);
	float damp = ground_wetness * (0.4 + 0.3 * (1.0 - medium.r) + 0.4 * bare);
	damp += (road * road_wetness * 0.3 + melting * 0.3) * ground_wetness;
	damp = clamp(damp - (ground.height - 0.5) * 0.5 * ground_wetness, 0.0, 1.0);

	// Puddles: along the wheel tracks, and a few in the muddiest hollows.
	float hollow = max(
		rut_depth * smoothstep(0.4, 0.75, along_noise) * (0.8 + 0.4 * fine.b),
		mud_mask * (1.0 - road) * smoothstep(0.7, 0.95, medium.b)
	);
	float water_level = min(ground_wetness * puddle_amount * 3.0, 1.6);
	float puddle = smoothstep(0.42, 0.54, hollow * water_level - (ground.height - 0.5) * 0.3);

	ground.albedo *= 1.0 - damp * wet_darkening;
	ground.roughness = mix(max(ground.roughness, 0.6), wet_roughness, damp * damp * mix(0.35, 1.0, bare));

	ground.albedo = mix(ground.albedo, puddle_color * mix(0.75, 1.0, medium.b), puddle * 0.75);
	// The water is already flat where it starts to shine, or its edge would glitter.
	ground.roughness = mix(ground.roughness, 0.1, smoothstep(0.5, 1.0, puddle));
	float flatness = smoothstep(0.0, 0.5, puddle);
	ground.slope *= 1.0 - flatness;
	ground.occlusion = mix(ground.occlusion, 1.0, puddle);

	if (snow > VISIBLE) {
		Layer cover_layer = sample_layer(snow_color, snow_surface, place / snow_scale, variation);
		// Lighter than the scan, whose few dark marks would repeat; dirty where it is thin.
		vec3 clean = mix(vec3(0.74), cover_layer.albedo * 1.3, 0.35) * snow_tint;
		float dirt = (1.0 - snow_depth) * 0.45 + (1.0 - snow_depth) * (fine.a - 0.5) * 0.3;
		cover_layer.albedo = mix(clean, clean * vec3(0.62, 0.56, 0.48), clamp(dirt, 0.0, 1.0));
		cover_layer.slope = cover_layer.slope * snow_detail + ground.slope * (1.0 - snow_depth) * 0.5;
		cover_layer.roughness = snow_roughness * mix(0.75, 1.0, snow_depth);
		ground = stack(ground, cover_layer, snow);
	}
	relief = relief * (1.0 - snow * 0.5) + snow_relief;

	// --- Output ---
	vec2 slope = ground.slope * normal_strength * mix(0.5, 1.0, near) + slope_of(relief, place) * (1.0 - flatness);
	// On real terrain the detail follows the shape of the hill.
	vec3 normal = normalize(vec3(world_normal.x + slope.x, world_normal.y, world_normal.z + slope.y));
	NORMAL = normalize((VIEW_MATRIX * vec4(normal, 0.0)).xyz);
	ALBEDO = ground.albedo;
	ROUGHNESS = clamp(ground.roughness, 0.04, 1.0);
	METALLIC = 0.0;
	SPECULAR = 0.35;
	AO = mix(1.0, ground.occlusion, occlusion_strength);
	AO_LIGHT_AFFECT = 0.2;
}
