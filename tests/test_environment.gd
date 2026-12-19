extends "res://tests/test_base.gd"
## Automated tests for the winter ground and the lighting: resources, parameters, wiring and
## unchanged gameplay ground.
## Run: <godot console exe> --headless --path . --script res://tests/test_environment.gd
##
## Headless Godot does not compile shaders for a GPU: how it all looks needs human eyes.

const MATERIAL_PATH: String = "res://materials/environment/winter_ground.tres"
const LAYERS: Array[String] = ["dry_grass", "meadow", "soil", "mud", "gravel", "snow"]
## The inputs of a future weather system, with their agreed defaults.
const WEATHER: Dictionary[String, float] = {
	"snow_coverage": 0.3, "ground_wetness": 0.65, "mud_amount": 0.4,
}
const OVERCAST_PATH: String = "res://scenes/lighting/winter_overcast.tscn"
const PREVIOUS_PATH: String = "res://scenes/lighting/test_sun.tscn"


func _run() -> void:
	var material := load(MATERIAL_PATH) as ShaderMaterial
	_check(material != null and material.shader != null, "the material and its shader load")
	_test_parameters(material)
	_test_textures(material)
	_test_noise(material)
	_test_road(material)
	await _load_main()
	await _test_ground(material)
	await _test_lighting()


func _test_parameters(material: ShaderMaterial) -> void:
	var names: Array[String] = []
	for uniform: Dictionary in material.shader.get_shader_uniform_list():
		names.append(uniform.name)
	for parameter: String in WEATHER:
		_check(names.has(parameter), "the shader has '%s'" % parameter)
		var value: Variant = material.get_shader_parameter(parameter)
		_check(value != null and is_equal_approx(value, WEATHER[parameter]), "%s is %s" % [parameter, value])
	for parameter: Dictionary in material.get_property_list():
		var parameter_name: String = (parameter.name as String).trim_prefix("shader_parameter/")
		if parameter_name != parameter.name:
			_check(names.has(parameter_name), "'%s' in the material exists in the shader" % parameter_name)


func _test_textures(material: ShaderMaterial) -> void:
	for layer: String in LAYERS:
		for map: String in ["color", "surface"]:
			var label: String = "%s_%s" % [layer, map]
			var texture := material.get_shader_parameter(label) as Texture2D
			_check(texture != null, "%s is assigned" % label)
			if texture == null:
				continue
			var image: Image = texture.get_image()
			_check(image.has_mipmaps(), "%s has mipmaps" % label)
			_check(image.is_compressed(), "%s is compressed on the GPU" % label)
			# The fourth channel holds height or occlusion, so the format must keep it.
			_check(image.get_format() == Image.FORMAT_BPTC_RGBA, "%s is BC7" % label)


## Equalized noise: a share of x covers x of the area. The amounts depend on it.
func _test_noise(material: ShaderMaterial) -> void:
	var image: Image = (material.get_shader_parameter("noise_map") as Texture2D).get_image()
	for channel: int in 4:
		var below: int = 0
		for i: int in 4096:
			if image.get_pixel((i % 64) * 16, (i / 64) * 16)[channel] < 0.3:
				below += 1
		_check(absf(below / 4096.0 - 0.3) < 0.04, "noise %d is below 0.3 in 30%% of the area" % channel)


## The baked field must match the authored curve.
func _test_road(material: ShaderMaterial) -> void:
	var curve := load("res://resources/environment/rural_road_curve.tres") as Curve3D
	var field: Image = (material.get_shader_parameter("road_field") as Texture2D).get_image()
	var size: int = field.get_width()
	var tested: int = 0
	for offset: int in range(0, int(curve.get_baked_length()), 10):
		var point: Vector3 = curve.sample_baked(offset)
		if absf(point.x) > 49.0 or absf(point.z) > 49.0:
			continue
		tested += 1
		var pixel: Color = field.get_pixel(
			int((point.x / 100.0 + 0.5) * size), int((point.z / 100.0 + 0.5) * size)
		)
		_check(absf(pixel.r) < 0.3, "the road field is 0 on the curve at %d m" % offset)
	_check(tested >= 10, "the road crosses the map")


func _test_ground(material: ShaderMaterial) -> void:
	var ground := _main.get_node("Ground") as Ground
	_check(ground.material_override == material, "the main scene shows the winter ground")
	for look: Material in [material, null]:
		ground.material_override = look
		await _frame()
		var label: String = "winter" if look != null else "plain"
		_check(ground.get_aabb().size == Vector3(100, 0, 100), label + ": the size is the same")
		_check(ground.contains_point(Vector3(50, 0, -50)), label + ": the corner is on the map")
		_check(not ground.contains_point(Vector3(50.1, 0, 0)), label + ": the edge is at 50 m")
		_check(ground.get_surface_point(Vector3(9, 5, 9)) == Vector3(9, 0, 9), label + ": height 0")
		_click(_at(1))
		_right_click(_empty_ground())
		_check(_is_moving(1), label + ": units take orders")
		_stop_units()
	_check(ground.mesh.surface_get_material(0) == null, "the mesh itself is still the plain one")
	ground.material_override = material

	for parameter: String in WEATHER:
		var before: Variant = material.get_shader_parameter(parameter)
		for extreme: float in [0.0, 1.0]:
			material.set_shader_parameter(parameter, extreme)
			await _frame()
			_check(material.get_shader_parameter(parameter) == extreme, "%s takes %s" % [parameter, extreme])
		material.set_shader_parameter(parameter, before)


## The look is one scene, so replacing the Lighting node must be all it takes to change it.
func _test_lighting() -> void:
	_check(_main.get_node("Lighting").scene_file_path == OVERCAST_PATH, "the overcast lighting is active")
	var overcast: Environment = _check_lighting("overcast")
	var sky_material := overcast.sky.sky_material as ShaderMaterial
	_check(sky_material != null and sky_material.shader != null, "the overcast sky has its shader")
	var code: String = RegEx.create_from_string("//.*").sub(sky_material.shader.code, "", true)
	_check(not code.contains("TIME"), "the sky is static, so its light is computed only once")

	_main.get_node("Lighting").free()
	var previous: Node = (load(PREVIOUS_PATH) as PackedScene).instantiate()
	_main.add_child(previous)
	await _frame()
	var environment: Environment = _check_lighting("previous")
	_check(environment != overcast, "each look has its own environment")
	_check(environment.sky != overcast.sky, "each look has its own sky")
	_check(environment.sky.sky_material != sky_material, "each look has its own sky material")


## Checks that exactly one complete lighting setup is in the scene, and returns its environment.
func _check_lighting(label: String) -> Environment:
	var environments: Array[Node] = _main.find_children("*", "WorldEnvironment", true, false)
	var lights: Array[Node] = _main.find_children("*", "DirectionalLight3D", true, false)
	_check(environments.size() == 1, label + ": one WorldEnvironment")
	_check(lights.size() == 1, label + ": one sun")
	_check((lights[0] as DirectionalLight3D).shadow_enabled, label + ": the sun casts shadows")
	var environment: Environment = (environments[0] as WorldEnvironment).environment
	_check(_main.get_world_3d().environment == environment, label + ": its environment is in use")
	_check(environment.sky != null, label + ": it has a sky")
	return environment
