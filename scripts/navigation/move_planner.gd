class_name MovePlanner
extends Node
## Plans the path of one move leg on the navigation mesh (M04.2). Scene-local component:
## CommandDispatcher asks it for each recipient's leg before accepting the order.
##
## A leg is accepted only if a real path starts at the actual origin, reaches the walkable
## point requested and has no gap. Anything else returns an empty path, and the recipient
## keeps its orders. There is no straight-line fallback here: a scene that has a planner
## rejects moves while its map is missing, empty or not synchronized yet. Only a scene
## without a MovePlanner moves units in straight segments (the F5 test scene).
##
## Units: metres. Every tolerance compares XZ only; heights are not checked here.
## Owns no RIDs: queries go through NavigationProvider.

## How far the origin may be from the first point the server returns (XZ, metres). Units
## stand on walkable ground, so a larger gap means the origin is off the mesh.
const ORIGIN_TOLERANCE: float = 0.25
## How far the requested destination may be from the walkable point the path ends at (XZ,
## metres). Larger means the destination is inside a solid or across a wall. Blocked
## destinations are rejected here; M04.3 replaces that policy.
const DESTINATION_TOLERANCE: float = 0.25
## Consecutive points closer than this (XZ, metres) count as one point.
const REPEAT_TOLERANCE: float = 0.01
## Navigation layers queried. Must equal the region's navigation_layers (its default, 1):
## tests/test_path_following.gd fails if they differ.
const NAVIGATION_LAYERS: int = 1

## The region this planner queries. Check is_ready() of the provider; the planner does too.
@export var provider: NavigationProvider
## Heights of the path come from here: every point ends up on the ground surface.
@export var ground: Ground

## Path queries sent to the server since the scene started. Used by tests to show that
## nothing is queried while idle or while units walk.
var _query_count: int = 0
var _last_rejection: String = ""


## The path of one leg, as ground points: the real origin first, then the corners and the
## walkable point reached. Empty if the leg is rejected; get_last_rejection() says why.
func plan(from: Vector3, to: Vector3) -> PackedVector3Array:
	_last_rejection = ""
	if not from.is_finite() or not to.is_finite():
		return _reject("a coordinate is not finite")
	if provider == null or ground == null:
		return _reject("the planner has no provider or no ground assigned")
	if not provider.is_ready():
		return _reject(provider.get_problem())

	_query_count += 1
	var raw: PackedVector3Array = NavigationServer3D.map_get_path(
		provider.get_map(), from, to, true, NAVIGATION_LAYERS
	)
	if raw.is_empty():
		return _reject("the navigation server returned no path")
	for point: Vector3 in raw:
		if not point.is_finite():
			return _reject("the navigation server returned a point that is not finite")

	var start_gap: float = _xz_distance(raw[0], from)
	if start_gap > ORIGIN_TOLERANCE:
		return _reject("the origin %s is %.2f m off the walkable mesh" % [from, start_gap])
	var end_gap: float = _xz_distance(raw[-1], to)
	if end_gap > DESTINATION_TOLERANCE:
		return _reject("the destination %s is blocked or unreachable: the path stops %.2f m short"
			% [to, end_gap])

	# The real origin is the first point, not the server's nearby one: the unit starts
	# exactly where it stands.
	var path := PackedVector3Array()
	path = append_distinct(path, ground.get_surface_point(from))
	for index: int in range(1, raw.size()):
		path = append_distinct(path, ground.get_surface_point(raw[index]))
	return path


## Why the last plan() was rejected, in one sentence. Empty after an accepted plan.
func get_last_rejection() -> String:
	return _last_rejection


func get_query_count() -> int:
	return _query_count


## Appends a point unless it repeats the last one (XZ, within REPEAT_TOLERANCE). Returns
## the new path: a packed array is a value, so the caller must keep the result.
static func append_distinct(path: PackedVector3Array, point: Vector3) -> PackedVector3Array:
	if path.is_empty() or _xz_distance(path[-1], point) > REPEAT_TOLERANCE:
		path.append(point)
	return path


func _reject(reason: String) -> PackedVector3Array:
	_last_rejection = reason
	return PackedVector3Array()


static func _xz_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x, a.z).distance_to(Vector2(b.x, b.z))
