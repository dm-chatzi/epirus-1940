class_name MovePlanner
extends Node
## Plans and resolves one move leg on the navigation mesh (M04.2, M04.3). Scene-local component:
## CommandDispatcher asks it for each recipient's leg before accepting the order.
##
## Resolution (M04.3), for each recipient from its own origin:
##   1. EXACT: the server's path from the origin ends at the requested point. A wall in the way
##      does not matter: the path goes around it.
##   2. ADJUSTED: otherwise the requested point is inside a solid, on the eroded margin, or on
##      an island the origin cannot reach. The walkable point nearest to the click (XZ) that
##      this origin really reaches is chosen. Candidates are the nearest point of every walkable
##      polygon, nearest first, and each one is verified by a server path from the origin. A
##      partial path is never accepted.
##   3. REJECTED: nothing is planned; the recipient keeps its orders. This happens for a
##      non-finite or out-of-ground request, an unavailable or unsupported map, an origin that is
##      not on the walkable mesh, and a mesh with no reachable walkable point.
##
## There is no straight-line fallback here, and no preference for a faster, dry or road route.
## Only a scene without a MovePlanner moves units in straight segments (the F5 test scene).
##
## Units: metres. Every tolerance compares XZ only; heights are not checked here.
## Owns no RIDs: queries go through NavigationProvider.

## How far the origin may be from the first point the server returns (XZ, metres): the mesh point
## nearest the origin. A larger gap means the origin is off the mesh, and the leg is rejected.
##
## A path starts at the unit, not at that mesh point, so its first segment may leave the mesh by this
## much. It must stay below the room between the mesh and the capsule radius: in the lab the mesh
## comes as close as 0.5107 m to a solid, so 0.5007 m is left for the 0.5 m capsule
## (tests/test_navigation_hardening.gd). 1 cm covers what a unit can really be off by: float noise and
## a corner dropped by REPEAT_TOLERANCE. It was 0.25 m until M04.6A, which let paths cut corners.
const ORIGIN_TOLERANCE: float = 0.01
## How far the path's end may be from the requested point for the leg to be EXACT (XZ,
## metres). This is numerical error only: the server snaps an on-mesh point to within float
## precision. The margin of the walls (0.75 m) is far larger and is handled by ADJUSTED.
## Also the tolerance a verified candidate must meet.
const EXACT_TOLERANCE: float = 0.01
## Candidates whose XZ distances to the requested point differ by at most this (metres) are a
## tie. A tie goes to the smaller X, then the smaller Z, so the same click always gives the
## same point. 5 mm: far above float noise, far below any real clearance.
const TIE_TOLERANCE: float = 0.005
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
## Legs that needed the nearest-point search (the direct query did not reach the click).
var _search_count: int = 0
## Candidate lists built. One per distinct target: a group sharing a click reuses it.
var _build_count: int = 0
## Times the vertices of the mesh were scanned for a second level.
var _level_check_count: int = 0
var _last_rejection: String = ""

## The vertices the one-level check last looked at, and its answer. See _has_one_level().
var _checked_vertices := PackedVector3Array()
var _checked_is_flat: bool = false

## The candidate list of the last target, kept while the mesh, the region transform and the
## target stay the same (planning is per click, never per frame).
var _cache_mesh: NavigationMesh
var _cache_transform: Transform3D
var _cache_target: Vector2
var _cache_candidates: Array[WalkableProjection.Candidate] = []


## Plans one leg from `from` to `to` (world points) and resolves the destination.
## The result is EXACT, ADJUSTED or REJECTED; see LegResult.
func plan(from: Vector3, to: Vector3) -> LegResult:
	_last_rejection = ""
	var queries_before: int = _query_count
	if not from.is_finite() or not to.is_finite():
		return _reject(from, to, "a coordinate is not finite", queries_before)
	if provider == null or ground == null:
		return _reject(from, to, "the planner has no provider or no ground assigned", queries_before)
	if not ground.contains_point(to):
		return _reject(from, to, "the requested point %s is outside the ground" % to, queries_before)
	if not provider.is_ready():
		return _reject(from, to, provider.get_problem(), queries_before)
	var region: NavigationRegion3D = provider.region
	if not region.global_transform.basis.is_equal_approx(Basis.IDENTITY):
		return _reject(from, to, "the navigation region is rotated or scaled", queries_before)
	# Before any query: with several levels, a direct path that looks right may be on another one.
	if not _has_one_level(region.navigation_mesh):
		return _reject(from, to, "the navigation mesh has more than one level; not supported",
			queries_before)

	# 1. The server's own path to the requested point.
	var direct: PackedVector3Array = _query(from, to)
	if direct.is_empty():
		return _reject(from, to, "the navigation server found no path from %s" % from, queries_before)
	for point: Vector3 in direct:
		if not point.is_finite():
			return _reject(from, to, "the navigation server returned a point that is not finite", queries_before)
	var start_gap: float = _xz_distance(direct[0], from)
	if start_gap > ORIGIN_TOLERANCE:
		return _reject(from, to, "the origin %s is %.2f m off the walkable mesh" % [from, start_gap],
			queries_before)
	if path_reaches(direct, from, to, EXACT_TOLERANCE):
		return LegResult.exact(from, to, _ground_path(from, direct), _query_count - queries_before)

	# 2. The requested point is not reachable from here: the nearest reachable walkable point.
	_search_count += 1
	var chosen: WalkableProjection.Candidate = null
	var chosen_path := PackedVector3Array()
	for candidate: WalkableProjection.Candidate in _candidates_for(to):
		if chosen != null and candidate.get_distance() > chosen.get_distance() + TIE_TOLERANCE:
			break
		var point: Vector3 = candidate.get_point()
		var verified: PackedVector3Array = _query(from, point)
		if not path_reaches(verified, from, point, EXACT_TOLERANCE):
			continue
		# Sorted by distance, so a later verified candidate is never nearer. Within the tie
		# band, the smaller X, then Z, wins.
		if chosen == null or _xz_before(point, chosen.get_point()):
			chosen = candidate
			chosen_path = verified
	if chosen == null:
		return _reject(from, to, "no walkable point is reachable from %s" % from, queries_before)
	return LegResult.adjusted(from, to, _ground_path(from, chosen_path), _query_count - queries_before)


## Why the last plan() was rejected, in one sentence. Empty after an accepted plan.
func get_last_rejection() -> String:
	return _last_rejection


## Path queries sent to the server since the scene started (direct and nearest-point checks).
func get_query_count() -> int:
	return _query_count


## Legs that needed the nearest-point search since the scene started.
func get_search_count() -> int:
	return _search_count


## Candidate lists built since the scene started. A group sharing one click builds one.
func get_build_count() -> int:
	return _build_count


## Scans of the mesh for a second level since the scene started: one per mesh, not per leg.
func get_level_check_count() -> int:
	return _level_check_count


## The leg whose effective point is nearest its requested point (XZ), chosen for the one
## group marker. Ties within TIE_TOLERANCE go to the smaller X, then the smaller Z. Null for an
## empty list.
static func pick_nearest_effective(legs: Array[LegResult]) -> LegResult:
	var best: LegResult = null
	for leg: LegResult in legs:
		if best == null or _nearer_effective(leg, best):
			best = leg
	return best


## True if a server path really goes from `from` to `to`: non-empty, finite, starts within
## ORIGIN_TOLERANCE of the origin and ends within `tolerance` of the target (XZ). A partial
## path, which stops short of the target, does not pass, however long it is.
static func path_reaches(path: PackedVector3Array, from: Vector3, to: Vector3, tolerance: float) -> bool:
	if path.is_empty():
		return false
	for point: Vector3 in path:
		if not point.is_finite():
			return false
	return _xz_distance(path[0], from) <= ORIGIN_TOLERANCE and _xz_distance(path[-1], to) <= tolerance


## Appends a point to `path` itself, unless it repeats the last one (XZ, within REPEAT_TOLERANCE).
## Returns the same array, for chaining: packed arrays are passed by reference.
static func append_distinct(path: PackedVector3Array, point: Vector3) -> PackedVector3Array:
	if path.is_empty() or _xz_distance(path[-1], point) > REPEAT_TOLERANCE:
		path.append(point)
	return path


## Whether the mesh is one flat level. The scan runs only when the vertices differ from the last ones
## checked: another mesh, or the same one changed in place. The comparison is done by the engine in
## one call, so it is cheap for every leg. It looks at this region's mesh only: one region per map is
## assumed, as in the rest of the planner.
func _has_one_level(mesh: NavigationMesh) -> bool:
	var vertices: PackedVector3Array = mesh.get_vertices()
	if _level_check_count == 0 or vertices != _checked_vertices:
		_level_check_count += 1
		_checked_vertices = vertices
		_checked_is_flat = WalkableProjection.is_flat(mesh)
		_cache_mesh = null # candidates of the old vertices
	return _checked_is_flat


## The candidates for `target`: built once per target, mesh and region transform.
func _candidates_for(target: Vector3) -> Array[WalkableProjection.Candidate]:
	var region: NavigationRegion3D = provider.region
	var mesh: NavigationMesh = region.navigation_mesh
	var xz := Vector2(target.x, target.z)
	if is_same(mesh, _cache_mesh) and region.global_transform == _cache_transform and xz == _cache_target:
		return _cache_candidates
	_build_count += 1
	_cache_mesh = mesh
	_cache_transform = region.global_transform
	_cache_target = xz
	_cache_candidates = WalkableProjection.build_candidates(mesh, region.global_transform, xz)
	return _cache_candidates


## One path query, counted.
func _query(from: Vector3, to: Vector3) -> PackedVector3Array:
	_query_count += 1
	return NavigationServer3D.map_get_path(provider.get_map(), from, to, true, NAVIGATION_LAYERS)


## The ground path of a verified server path: the real origin first, then the corners and the end.
## The server's own first point is left out: it is within ORIGIN_TOLERANCE of the origin (checked by
## the caller), so it would be a repeated point.
func _ground_path(from: Vector3, raw: PackedVector3Array) -> PackedVector3Array:
	var path := PackedVector3Array()
	path = append_distinct(path, ground.get_surface_point(from))
	for index: int in range(1, raw.size()):
		path = append_distinct(path, ground.get_surface_point(raw[index]))
	return path


func _reject(from: Vector3, to: Vector3, reason: String, queries_before: int) -> LegResult:
	_last_rejection = reason
	return LegResult.rejected(from, to, reason, _query_count - queries_before)


## True if `a` is nearer than `b` to the request, with ties (within TIE_TOLERANCE) decided by X then Z.
static func _nearer_effective(a: LegResult, b: LegResult) -> bool:
	var distance_a: float = a.get_distance()
	var distance_b: float = b.get_distance()
	if absf(distance_a - distance_b) > TIE_TOLERANCE:
		return distance_a < distance_b
	return _xz_before(a.get_effective_point(), b.get_effective_point())


## Tie order of two points: the smaller X first; if the X values are within TIE_TOLERANCE,
## the smaller Z first.
static func _xz_before(a: Vector3, b: Vector3) -> bool:
	if absf(a.x - b.x) > TIE_TOLERANCE:
		return a.x < b.x
	return a.z < b.z


static func _xz_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x, a.z).distance_to(Vector2(b.x, b.z))
