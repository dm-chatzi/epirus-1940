extends SceneTree
## Offline tool: makes the textures of the winter ground. The game never runs it.
##
## Run: <godot console exe> --headless --path . --script res://tools/bake_ground_textures.gd -- [what] [sources]
##   what: "all" (default), "layers", "noise" or "road"
##   sources: folder with the downloaded originals, see docs/ASSET_SOURCES.md
## Afterwards run the same exe with --import.
##
## layers: packs each scanned material into two textures, so the shader reads 2 maps
##         instead of 4: albedo + height, and normal x, y + roughness + ambient occlusion.
## noise:  four tiling noises. Each is equalized, so "noise < 0.3" covers 30% of the area.
## road:   for each point of the map, the distance in metres across (red, signed) and along
##         (green) the curve in rural_road_curve.tres. The shader draws the road from these.

const DEFAULT_SOURCES: String = "C:/Dev/Epirus1940_AssetSources/ground"
const LAYERS_PATH: String = "res://assets/environment/ground/%s/%s_%s.png"
const MASKS_PATH: String = "res://assets/environment/masks/"
const ROAD_CURVE: String = "res://resources/environment/rural_road_curve.tres"

## Folder in the project -> folder of the download.
const LAYERS: Dictionary[String, String] = {
	"dry_grass": "withered_grass",
	"meadow": "forrest_ground_01",
	"soil": "brown_mud_02",
	"mud": "brown_mud_03",
	"gravel": "brown_mud_rocks_01",
	"snow": "snow_02",
}
## 1024 over 1.3 to 2 m is 2 mm per texel or finer; the closest camera sees about 1 cm per pixel.
const LAYER_SIZE: int = 1024
const NOISE_SIZE: int = 1024
const ROAD_SIZE: int = 512
## Must match `map_size` of the shader.
const MAP_SIZE: float = 100.0

var _sources: String = DEFAULT_SOURCES


func _initialize() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var what: String = args[0] if args.size() > 0 else "all"
	if args.size() > 1:
		_sources = args[1]
	if what in ["all", "layers"]:
		var group: int = WorkerThreadPool.add_group_task(_bake_layer, LAYERS.size())
		WorkerThreadPool.wait_for_group_task_completion(group)
	if what in ["all", "noise"]:
		_bake_noise()
	if what in ["all", "road"]:
		_bake_road()
	quit()


# --- Layers ---

func _bake_layer(index: int) -> void:
	var layer: String = LAYERS.keys()[index]
	var folder: String = "%s/%s/" % [_sources, LAYERS[layer]]
	var albedo: PackedByteArray = _load_pixels(folder + "Diffuse.jpg")
	var normal: PackedByteArray = _load_pixels(folder + "nor_gl.jpg")
	var arm: PackedByteArray = _load_pixels(folder + "arm.jpg") # occlusion, roughness, metal
	var height: PackedByteArray = _load_pixels(folder + "Displacement.jpg")
	if albedo.is_empty() or normal.is_empty() or arm.is_empty() or height.is_empty():
		return

	# Heights are centred on 0.5 with the same spread, so layers can be compared.
	var pixels: int = LAYER_SIZE * LAYER_SIZE
	var sum: float = 0.0
	var squares: float = 0.0
	for i: int in pixels:
		var value: float = height[i * 3]
		sum += value
		squares += value * value
	var mean: float = sum / pixels
	var spread: float = maxf(sqrt(squares / pixels - mean * mean), 0.5)

	var color_height := PackedByteArray()
	var surface := PackedByteArray()
	color_height.resize(pixels * 4)
	surface.resize(pixels * 4)
	for i: int in pixels:
		for channel: int in 3:
			color_height[i * 4 + channel] = albedo[i * 3 + channel]
		color_height[i * 4 + 3] = clampi(roundi(127.5 + (height[i * 3] - mean) / spread * 42.0), 0, 255)
		surface[i * 4] = normal[i * 3]
		surface[i * 4 + 1] = normal[i * 3 + 1]
		surface[i * 4 + 2] = arm[i * 3 + 1]
		surface[i * 4 + 3] = arm[i * 3]
	_save_rgba(color_height, LAYER_SIZE, LAYERS_PATH % [layer, layer, "albedo_height"])
	_save_rgba(surface, LAYER_SIZE, LAYERS_PATH % [layer, layer, "normal_rough_ao"])


func _load_pixels(path: String) -> PackedByteArray:
	var image: Image = Image.load_from_file(path)
	if image == null or image.is_empty():
		printerr("Cannot load ", path)
		return PackedByteArray()
	image.convert(Image.FORMAT_RGB8)
	image.resize(LAYER_SIZE, LAYER_SIZE, Image.INTERPOLATE_LANCZOS)
	return image.get_data()


func _save_rgba(data: PackedByteArray, size: int, path: String) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	var error: Error = Image.create_from_data(size, size, false, Image.FORMAT_RGBA8, data).save_png(path)
	print("%s: %s" % [path, error_string(error)])


# --- Noise ---

func _bake_noise() -> void:
	# Number of features across the texture. Red and green are broad and independent,
	# blue is fine, alpha is clumps.
	var channels: Array[PackedByteArray] = [
		_noise(1, 5.0, 5), _noise(2, 5.0, 5), _noise(3, 24.0, 5), _noise(4, 48.0, 2)
	]
	var data := PackedByteArray()
	data.resize(NOISE_SIZE * NOISE_SIZE * 4)
	for i: int in NOISE_SIZE * NOISE_SIZE:
		for channel: int in 4:
			data[i * 4 + channel] = channels[channel][i]
	_save_rgba(data, NOISE_SIZE, MASKS_PATH + "ground_noise.png")


func _noise(noise_seed: int, features: float, octaves: int) -> PackedByteArray:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.seed = noise_seed
	noise.frequency = features / NOISE_SIZE
	noise.fractal_octaves = octaves
	var image: Image = noise.get_seamless_image(NOISE_SIZE, NOISE_SIZE, false, false, 0.2)
	image.convert(Image.FORMAT_L8)
	var values: PackedByteArray = image.get_data()

	# Histogram equalization: replace each value by the share of pixels below it.
	var counts: Array[int] = []
	counts.resize(256)
	counts.fill(0)
	for value: int in values:
		counts[value] += 1
	var below: int = 0
	var remap := PackedByteArray()
	for count: int in counts:
		remap.append(roundi(255.0 * (below + count * 0.5) / values.size()))
		below += count
	for i: int in values.size():
		values[i] = remap[values[i]]
	return values


# --- Road ---

func _bake_road() -> void:
	var curve := load(ROAD_CURVE) as Curve3D
	var points := PackedVector2Array()
	for point: Vector3 in curve.tessellate_even_length(5, 1.0):
		points.append(Vector2(point.x, point.z))
	var rows: Array[PackedFloat32Array] = []
	rows.resize(ROAD_SIZE)
	var group: int = WorkerThreadPool.add_group_task(_bake_road_row.bind(points, rows), ROAD_SIZE)
	WorkerThreadPool.wait_for_group_task_completion(group)
	var data := PackedFloat32Array()
	for row: PackedFloat32Array in rows:
		data.append_array(row)
	var image: Image = Image.create_from_data(
		ROAD_SIZE, ROAD_SIZE, false, Image.FORMAT_RGF, data.to_byte_array()
	)
	var path: String = MASKS_PATH + "rural_road_field.exr"
	print("%s: %s" % [path, error_string(image.save_exr(path))])


func _bake_road_row(row: int, points: PackedVector2Array, rows: Array[PackedFloat32Array]) -> void:
	var values := PackedFloat32Array()
	for column: int in ROAD_SIZE:
		var place: Vector2 = (Vector2(column, row) + Vector2(0.5, 0.5)) / ROAD_SIZE * MAP_SIZE
		place -= Vector2(MAP_SIZE, MAP_SIZE) * 0.5
		var best: float = INF
		var side: float = 1.0
		var along: float = 0.0
		var walked: float = 0.0
		for i: int in points.size() - 1:
			var leg: Vector2 = points[i + 1] - points[i]
			var length: float = leg.length()
			var t: float = clampf((place - points[i]).dot(leg) / (length * length), 0.0, 1.0)
			var distance: float = place.distance_squared_to(points[i] + leg * t)
			if distance < best:
				best = distance
				side = 1.0 if leg.cross(place - points[i]) >= 0.0 else -1.0
				along = walked + t * length
			walked += length
		values.append(side * sqrt(best))
		values.append(along)
	rows[row] = values
