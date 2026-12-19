class_name LegResult
extends RefCounted
## The outcome of planning one move leg for one recipient (M04.3). Keeps three things apart:
## the requested point (what the player clicked), the effective point (where this recipient
## really stops) and the verified path (the only route the queue and the Mover will use).
##
## Built by MovePlanner through the factories below and read through the getters. Values are
## not changed after creation: the path is copied when it comes in and when it goes out, because
## GDScript passes packed arrays by reference. Units: metres and seconds; distances are XZ only.

enum Outcome {
	## The requested point is reached: the path ends at it (within MovePlanner.EXACT_TOLERANCE).
	EXACT,
	## The requested point is not reachable or not walkable; the effective point is the nearest
	## walkable point this recipient can reach.
	ADJUSTED,
	## Nothing is planned. The recipient keeps its orders. get_reason() says why.
	REJECTED,
}

var _outcome: Outcome
var _origin: Vector3
var _requested: Vector3
var _path: PackedVector3Array
var _reason: String
var _queries: int


func _init(
	outcome: Outcome, origin: Vector3, requested: Vector3, path: PackedVector3Array,
	reason: String, queries: int
) -> void:
	_outcome = outcome
	_origin = origin
	_requested = requested
	_path = path.duplicate()
	_reason = reason
	_queries = queries


static func exact(origin: Vector3, requested: Vector3, path: PackedVector3Array, queries: int) -> LegResult:
	return LegResult.new(Outcome.EXACT, origin, requested, path, "", queries)


static func adjusted(origin: Vector3, requested: Vector3, path: PackedVector3Array, queries: int) -> LegResult:
	return LegResult.new(Outcome.ADJUSTED, origin, requested, path, "", queries)


static func rejected(origin: Vector3, requested: Vector3, reason: String, queries: int) -> LegResult:
	return LegResult.new(Outcome.REJECTED, origin, requested, PackedVector3Array(), reason, queries)


func get_outcome() -> Outcome:
	return _outcome


## True for EXACT and ADJUSTED: the recipient takes the order.
func is_accepted() -> bool:
	return _outcome != Outcome.REJECTED


## Where the leg starts: the unit's position (REPLACE, idle APPEND) or the end of its last
## accepted order (queued APPEND).
func get_origin() -> Vector3:
	return _origin


## The click, placed on the ground by the dispatcher.
func get_requested() -> Vector3:
	return _requested


## Where this recipient really stops: the last point of the path. A rejected leg has no
## movement, so it returns the origin.
func get_effective_point() -> Vector3:
	if _path.is_empty():
		return _origin
	return _path[-1]


## The verified ground path: origin first, then corners, then the effective point.
## Empty when rejected. A copy: changing it changes nothing.
func get_path() -> PackedVector3Array:
	return _path.duplicate()


## XZ distance from the requested point to the effective point (metres). INF when rejected.
func get_distance() -> float:
	if not is_accepted():
		return INF
	return Vector2(_requested.x, _requested.z).distance_to(
		Vector2(get_effective_point().x, get_effective_point().z))


## Why the leg was rejected, in one sentence. Empty when accepted.
func get_reason() -> String:
	return _reason


## Path queries this leg used: the direct query plus every nearest-point check.
func get_query_count() -> int:
	return _queries


## One line for the diagnostics log.
func describe() -> String:
	if not is_accepted():
		return "Leg REJECTED from %s to %s: %s (%d queries)" % [_origin, _requested, _reason, _queries]
	return "Leg %s from %s: requested %s, effective %s, %.3f m, %d queries" % [
		Outcome.find_key(_outcome), _origin, _requested, get_effective_point(), get_distance(), _queries,
	]
