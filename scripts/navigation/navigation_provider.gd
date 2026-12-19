class_name NavigationProvider
extends Node
## Scene-local access to one navigation region: is it usable yet, and where can a unit go.
## Future path queries go through here. It owns no RIDs and makes no connections.
##
## "Ready" means the server uses this region for a known point of its own mesh. A bake
## callback, a map iteration number or one elapsed frame is not proof, so readiness is
## checked against the server's answer instead.

## The region whose navigation mesh is queried.
@export var region: NavigationRegion3D


## Empty when ready; otherwise one sentence saying what is missing. Use it in diagnostics.
func get_problem() -> String:
	if region == null:
		return "no NavigationRegion3D is assigned to the NavigationProvider"
	var mesh: NavigationMesh = region.navigation_mesh
	if mesh == null:
		return "region '%s' has no navigation mesh; bake it or assign one" % region.name
	if mesh.get_polygon_count() == 0:
		return "region '%s' has a navigation mesh with no polygons" % region.name
	if not region.is_enabled():
		return "region '%s' is disabled" % region.name
	var map: RID = region.get_navigation_map()
	if not map.is_valid():
		return "region '%s' is not in a World3D, so it has no navigation map" % region.name
	# The server logs an engine error for any query before the map's first synchronization,
	# so this check must come before the queries below.
	if NavigationServer3D.map_get_iteration_id(map) == 0:
		return "the navigation map has not synchronized yet"
	var sample: Vector3 = _sample_point(mesh)
	var closest: Vector3 = NavigationServer3D.map_get_closest_point(map, sample)
	var owner_rid: RID = NavigationServer3D.map_get_closest_point_owner(map, sample)
	if owner_rid != region.get_rid() or closest.distance_to(sample) > 0.05:
		return ("the navigation server does not use region '%s' yet (sync pending, or another "
			+ "region owns the point)") % region.name
	return ""


func is_ready() -> bool:
	return get_problem().is_empty()


## Waits up to `max_frames` physics frames for readiness. Returns whether it became ready.
## Bounded on purpose: a region that never synchronizes makes this return false.
func wait_until_ready(max_frames: int) -> bool:
	for frame: int in max_frames:
		if is_ready():
			return true
		await get_tree().physics_frame
	return is_ready()


## The navigation map the region is in, for direct server queries. Check is_ready() first.
func get_map() -> RID:
	return region.get_navigation_map()


## The path from one point to another, as world points. Empty if not ready. If the target
## cannot be reached, the path ends at the nearest reachable point: check the last point,
## a non-empty path is not an arrival.
func find_path(from: Vector3, to: Vector3) -> PackedVector3Array:
	if not is_ready():
		return PackedVector3Array()
	return NavigationServer3D.map_get_path(get_map(), from, to, true)


## A point that lies on the mesh: the centroid of its first polygon (polygons are convex).
func _sample_point(mesh: NavigationMesh) -> Vector3:
	var vertices: PackedVector3Array = mesh.get_vertices()
	var polygon: PackedInt32Array = mesh.get_polygon(0)
	var sum: Vector3 = Vector3.ZERO
	for index: int in polygon:
		sum += vertices[index]
	return sum / float(polygon.size())
