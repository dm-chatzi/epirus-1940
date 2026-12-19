class_name WalkableProjection
extends RefCounted
## Pure geometry of a navigation mesh in XZ (M04.3): the nearest point of each walkable polygon
## to a target, and the candidate list the planner verifies with the server. No server calls.
##
## Supported: one level only. Every vertex must share one height (is_flat()); terrain with
## several levels is refused by the planner. Polygons of a navigation mesh are convex, so the
## nearest point of a polygon is exact: the point itself if inside, else the nearest edge point.
##
## Units: metres. Heights are kept as the mesh's own height; the planner converts paths to
## ground heights afterwards.

## Vertices within this height difference (metres) count as one level.
const LEVEL_TOLERANCE: float = 0.01
## Points are compared on this grid (metres) when removing duplicate candidates: 0.1 mm.
const DUPLICATE_GRID: float = 10000.0
## Slack for the inside test (cross products of metres, so about 1 nm of error at most).
const INSIDE_EPSILON: float = 1e-9


## One candidate: a walkable point and its squared XZ distance to the target.
class Candidate extends RefCounted:
	var _point: Vector3
	var _distance_sq: float

	func _init(point: Vector3, distance_sq: float) -> void:
		_point = point
		_distance_sq = distance_sq

	func get_point() -> Vector3:
		return _point

	## Distance to the target in metres (XZ).
	func get_distance() -> float:
		return sqrt(_distance_sq)

	func get_distance_squared() -> float:
		return _distance_sq


## True if every vertex of the mesh is at one height (within LEVEL_TOLERANCE). An empty mesh
## is not flat.
static func is_flat(mesh: NavigationMesh) -> bool:
	var vertices: PackedVector3Array = mesh.get_vertices()
	if vertices.is_empty():
		return false
	var low: float = INF
	var high: float = -INF
	for vertex: Vector3 in vertices:
		low = minf(low, vertex.y)
		high = maxf(high, vertex.y)
	return high - low <= LEVEL_TOLERANCE


## The nearest point to `point` of a convex polygon given as its outline (XZ, in order).
## Returns `point` itself when it lies inside or on the outline.
static func closest_point_on_convex(outline: PackedVector2Array, point: Vector2) -> Vector2:
	var count: int = outline.size()
	var area: float = 0.0
	for index: int in count:
		area += outline[index].cross(outline[(index + 1) % count])
	var orientation: float = signf(area)
	if orientation != 0.0:
		var inside: bool = true
		for index: int in count:
			var edge_start: Vector2 = outline[index]
			var edge_end: Vector2 = outline[(index + 1) % count]
			if (edge_end - edge_start).cross(point - edge_start) * orientation < -INSIDE_EPSILON:
				inside = false
				break
		if inside:
			return point

	var best: Vector2 = outline[0]
	var best_sq: float = INF
	for index: int in count:
		var closest: Vector2 = Geometry2D.get_closest_point_to_segment(
			point, outline[index], outline[(index + 1) % count])
		var distance_sq: float = point.distance_squared_to(closest)
		if distance_sq < best_sq:
			best_sq = distance_sq
			best = closest
	return best


## The candidates for `target` (XZ): the nearest point of every polygon, without duplicates,
## sorted by distance to the target, then by ascending X, then by ascending Z. `to_world` is the
## region's transform, so the candidates are world points. Polygons with fewer than three
## vertices are skipped. The list covers every polygon: nothing is cut off.
static func build_candidates(
	mesh: NavigationMesh, to_world: Transform3D, target: Vector2
) -> Array[Candidate]:
	var vertices: PackedVector3Array = mesh.get_vertices()
	var seen: Dictionary[Vector2i, bool] = {}
	var found: Array[Candidate] = []
	for polygon_index: int in mesh.get_polygon_count():
		var indices: PackedInt32Array = mesh.get_polygon(polygon_index)
		if indices.size() < 3:
			continue
		var outline := PackedVector2Array()
		var height: float = 0.0
		for vertex_index: int in indices:
			var world: Vector3 = to_world * vertices[vertex_index]
			outline.append(Vector2(world.x, world.z))
			height = world.y
		var nearest: Vector2 = closest_point_on_convex(outline, target)
		var key := Vector2i(
			roundi(nearest.x * DUPLICATE_GRID), roundi(nearest.y * DUPLICATE_GRID))
		if seen.has(key):
			continue
		seen[key] = true
		found.append(Candidate.new(
			Vector3(nearest.x, height, nearest.y), nearest.distance_squared_to(target)))
	found.sort_custom(_nearer_first)
	return found


## Order of candidates: distance, then X, then Z. Exact comparisons: the planner handles near ties.
static func _nearer_first(a: Candidate, b: Candidate) -> bool:
	if a.get_distance_squared() != b.get_distance_squared():
		return a.get_distance_squared() < b.get_distance_squared()
	if a.get_point().x != b.get_point().x:
		return a.get_point().x < b.get_point().x
	return a.get_point().z < b.get_point().z
