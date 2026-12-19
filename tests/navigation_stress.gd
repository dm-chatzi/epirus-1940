extends RefCounted
## Shared fixtures of the navigation stress work (M04.5): deterministic groups of real units in the
## navigation lab, the workloads A to G, and an independent check of every step they walk.
## Used by tests/test_navigation_stress.gd (quick) and benchmarks/navigation_benchmark.gd (heavy).
## Not a test suite.
##
## Everything here is synchronous: no frame passes inside a case, so units move only through
## Mover.advance() with a fixed step. Units: metres and seconds, distances in XZ.

const NavGeo = preload("res://tests/navigation_geometry.gd")
const UNIT_PATH: String = "res://scenes/unit.tscn"
const REPLACE: MoveCommand.QueueMode = MoveCommand.QueueMode.REPLACE
const APPEND: MoveCommand.QueueMode = MoveCommand.QueueMode.APPEND

## Order and jitter of the start slots. The first N slots are the same for every count.
const SEED: int = 1940
const SPACING: float = 2.0
## Starts are moved at most this far from their slot on each axis, so they stay 1.5 m apart.
const JITTER: float = 0.25
## Fixed step of the correctness walks (30 Hz, 0.1 m at x1).
const STEP: float = 1.0 / 30.0
## Mover against the independent prediction. Float noise of up to about 2000 added steps.
const POSITION_TOLERANCE: float = 0.005
## Adjusted end points against the analytic offset of a footprint: one navigation cell.
const RASTER_TOLERANCE: float = 0.25
## Extra steps allowed above the predicted number before a walk counts as stalled.
const STEP_SLACK: int = 10
## How much longer than the shortest way round a path may be before it counts as wrong. The server
## does not promise the shortest path: it sometimes takes the longer side of an obstacle (measured:
## up to 1.29 times, docs/NAVIGATION_BENCHMARK.md). This only catches senseless routes.
const DETOUR_LIMIT: float = 1.5

## Start areas, as slot rectangles: first slot (X, Z) and number of columns and rows.
## All of them lie on walkable ground, checked by spawn().
const FIELDS: Dictionary[StringName, Array] = {
	&"open": [Vector2(-48, 28), Vector2i(20, 10)], # south strip: no obstacle up to its east end
	&"west": [Vector2(-12, -20), Vector2i(11, 21)], # west of the long wall
	&"north": [Vector2(-48, -48), Vector2i(25, 8)], # north of both gate fences
	&"courtyard": [Vector2(-27, 11), Vector2i(5, 5)], # inside the closed courtyard
}

const OPEN_TARGET: Vector3 = Vector3(48, 0, 37)
## Close behind the wall, so every start of the west field has the wall in between.
const BEHIND_WALL: Vector3 = Vector3(14.5, 0, 0)
const EAST_SIDE: Vector3 = Vector3(22, 0, 0)
const WEST_SIDE: Vector3 = Vector3(2, 0, 0)
const SHED_CLICK: Vector3 = Vector3(24, 0, -20)
const SHED_EXPECTED: Vector3 = Vector3(24, 0, -23.75)
const COURTYARD_CLICK: Vector3 = Vector3(-19, 0, 15)
const COURTYARD_EXPECTED: Vector3 = Vector3(-14.25, 0, 15)
const OUTSIDE_CLICK: Vector3 = Vector3(60, 0, 0)
const WIDE_GATE_TARGET: Vector3 = Vector3(-36, 0, -27)
const NARROW_GATE_TARGET: Vector3 = Vector3(-12, 0, -27)
## Five destinations on alternating sides of the wall: every leg bends around one of its ends.
const ROUTE: Array[Vector3] = [
	Vector3(22, 0, 0), Vector3(4, 0, 0), Vector3(18, 0, -3), Vector3(6, 0, 3), Vector3(20, 0, 2),
]

const CASES: Array[StringName] = [
	&"A idle", &"B open", &"C wall", &"D shed", &"D courtyard", &"D courtyard split", &"D outside",
	&"E route", &"F burst + X", &"G wide gate", &"G narrow gate",
]


## What one case did. `problems` is empty when everything was as expected.
class Trial extends RefCounted:
	var name: StringName
	var recipients: int
	var orders: int = 0 ## recipient orders asked for: recipients x moves
	var accepted: int = 0
	var adjusted: int = 0 ## accepted, but ending more than 1 cm from the click
	var rejected: int = 0
	var queries: int = 0
	var searches: int = 0 ## legs that needed the nearest-point search
	var builds: int = 0 ## candidate lists built
	var cancelled: int = 0 ## accepted orders dropped by a stop or a replacement
	var completed: int = 0
	var idle_final: int = 0
	var wrong_endpoints: int = 0
	var stalled: int = 0
	var max_error: float = 0.0 ## unit against the independent prediction, every step
	var min_clearance: float = INF ## planned segments against the solids
	var detour_ratio: float = 0.0 ## longest path against the shortest way round; 0 if not checked
	var setup_queries: int = 0 ## queries that prepare the case and are not part of it
	var violations: int = 0 ## planned paths closer than the capsule radius
	var steps: int = 0
	var step_cap: int = 0
	var end_points: PackedVector3Array = PackedVector3Array()
	var plans: Array = []
	var problems: PackedStringArray = []

	func expect(passed: bool, what: String) -> void:
		if not passed:
			problems.append(what)


## The independent prediction for one unit: where it must be after each step, from its planned
## paths alone. Budget is spent along one order; what is left at its end is dropped.
class Track extends RefCounted:
	var legs: Array[PackedVector3Array]
	var leg: int = 0
	var next: int = 1
	var offset: float = 0.0 ## metres walked on the current segment
	var at: Vector2

	func _init(planned: Array[PackedVector3Array], start: Vector2) -> void:
		legs = planned
		at = start

	func is_done() -> bool:
		return leg >= legs.size()

	func step(budget: float) -> Vector2:
		if is_done():
			return at
		var path: PackedVector3Array = legs[leg]
		offset += budget
		while next < path.size():
			var a := Vector2(path[next - 1].x, path[next - 1].z)
			var b := Vector2(path[next].x, path[next].z)
			var length: float = a.distance_to(b)
			if offset < length:
				at = a + (b - a) * (offset / length)
				return at
			offset -= length
			next += 1
		at = Vector2(path[-1].x, path[-1].z)
		leg += 1
		next = 1
		offset = 0.0
		return at

	## Steps needed at most: each order's length, rounded up.
	func predicted_steps(budget: float) -> int:
		var total: int = 0
		for path: PackedVector3Array in legs:
			total += ceili(NavGeo.path_length(path) / budget) + 1
		return total


var lab: NavigationLab
var units: Array[Node3D] = []
var queues: Array[OrderQueue] = []
var rects: Array[Rect2] = []
## Orders completed by each unit since spawn(), when watching.
var completions: Array[int] = []


func _init(opened_lab: NavigationLab) -> void:
	lab = opened_lab
	for footprint: NavigationFootprint in NavigationLabLayout.get_footprints():
		rects.append(footprint.rect)


## Frees every unit of the lab, its default ten included, and the move markers still on screen.
func clear() -> void:
	units.clear()
	queues.clear()
	completions.clear()
	for child: Node in lab.main.get_node("Units").get_children():
		child.free()
	clear_markers()


## Markers free themselves after a while, but no frame passes inside a case.
func clear_markers() -> void:
	for marker: Node in lab.main.get_node("MoveConfirmation").get_children():
		marker.free()


## The first `count` start points of a field, always the same ones.
static func slots(field: StringName, count: int) -> PackedVector3Array:
	var first: Vector2 = FIELDS[field][0]
	var grid: Vector2i = FIELDS[field][1]
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var all := PackedVector3Array()
	for column: int in grid.x:
		for row: int in grid.y:
			all.append(Vector3(
				first.x + column * SPACING + rng.randf_range(-JITTER, JITTER), 0.0,
				first.y + row * SPACING + rng.randf_range(-JITTER, JITTER)))
	for index: int in range(all.size() - 1, 0, -1): # Fisher-Yates with the same seeded generator
		var other: int = rng.randi_range(0, index)
		var kept: Vector3 = all[index]
		all[index] = all[other]
		all[other] = kept
	return all.slice(0, count)


## Replaces all units with instances of unit.tscn at these points. Returns a problem, or "".
func spawn(points: PackedVector3Array, watch_completions: bool = true) -> String:
	clear()
	var scene := load(UNIT_PATH) as PackedScene
	var parent: Node = lab.main.get_node("Units")
	for index: int in points.size():
		var unit := scene.instantiate() as Node3D
		unit.name = "Stress_%03d" % index
		unit.position = points[index]
		parent.add_child(unit)
		units.append(unit)
		var queue: OrderQueue = OrderQueue.find_for(unit)
		if queue == null or queue.mover.entity != unit:
			return "unit %d has no working queue" % index
		queues.append(queue)
		completions.append(0)
		if watch_completions:
			queue.order_completed.connect(
				func(_order: MoveCommand) -> void: completions[index] += 1)
	var live: int = lab.get_tree().get_nodes_in_group(Selectable.GROUP).size()
	if live != points.size():
		return "%d live units, expected %d" % [live, points.size()]
	for point: Vector3 in points:
		var on_mesh: Vector3 = NavigationServer3D.map_get_closest_point(lab.provider.get_map(), point)
		if NavGeo.xz(on_mesh).distance_to(NavGeo.xz(point)) > 0.01:
			return "start %s is not walkable" % point
	return ""


func spawn_field(field: StringName, count: int, watch_completions: bool = true) -> String:
	return spawn(slots(field, count), watch_completions)


## Puts every unit back on its start point, idle. Not part of any timing.
func reset(points: PackedVector3Array) -> void:
	for index: int in units.size():
		queues[index].cancel_orders()
		units[index].global_position = points[index]
		completions[index] = 0
	clear_markers()


func move(target: Vector3, mode: MoveCommand.QueueMode = REPLACE) -> int:
	return lab.commands.submit(MoveCommand.new(target, mode), units)


func stop_all() -> int:
	return lab.commands.submit(StopCommand.new(), units)


## One fixed step for every unit.
func advance_all(delta: float) -> void:
	for queue: OrderQueue in queues:
		queue.mover.advance(delta)


func idle_count() -> int:
	var count: int = 0
	for queue: OrderQueue in queues:
		if queue.is_idle():
			count += 1
	return count


# --- Cases ---

## Runs one workload once, with every check. `step` is the fixed step in seconds.
func run_case(name: StringName, count: int, step: float = STEP) -> Trial:
	var trial := Trial.new()
	trial.name = name
	trial.recipients = count
	var planner: MovePlanner = lab.planner
	var queries: int = planner.get_query_count()
	var searches: int = planner.get_search_count()
	var builds: int = planner.get_build_count()
	match name:
		&"A idle":
			trial.expect(spawn_field(&"west", count) == "", "spawn")
			_walk(trial, _tracks(), step, 100)
			_expect_queries(trial, queries, 0)
			trial.expect(trial.max_error == 0.0, "idle units moved")
		&"B open":
			_single_move(trial, &"open", OPEN_TARGET, OPEN_TARGET, 0.01, step)
			_expect_queries(trial, queries, count)
			for plan: PackedVector3Array in trial.plans:
				trial.expect(
					NavGeo.path_length(plan) <= NavGeo.xz(plan[0]).distance_to(NavGeo.xz(plan[-1])) + 0.01,
					"an open move is not straight")
		&"C wall":
			_single_move(trial, &"west", BEHIND_WALL, BEHIND_WALL, 0.01, step)
			_expect_queries(trial, queries, count)
			_expect_detours(trial, [rects[0]])
		&"D shed":
			_single_move(trial, &"west", SHED_CLICK, SHED_EXPECTED, RASTER_TOLERANCE, step)
			trial.expect(trial.adjusted == count, "every recipient is adjusted")
			trial.expect(planner.get_build_count() - builds == 1, "one candidate list per click")
		&"D courtyard":
			_single_move(trial, &"west", COURTYARD_CLICK, COURTYARD_EXPECTED, RASTER_TOLERANCE, step)
			trial.expect(trial.adjusted == count, "every recipient is adjusted")
			trial.expect(planner.get_build_count() - builds == 1, "one candidate list per click")
		&"D courtyard split":
			_courtyard_split(trial, step)
		&"D outside":
			_outside(trial)
		&"E route":
			_route(trial, step)
			_expect_queries(trial, queries, count * 5 + _part(1).size())
		&"F burst + X":
			_burst(trial, step)
			_expect_queries(trial, queries, count * 10)
		&"G wide gate":
			_single_move(trial, &"north", WIDE_GATE_TARGET, WIDE_GATE_TARGET, 0.01, step)
			_expect_queries(trial, queries, count)
			_expect_detours(trial, rects.slice(6, 10))
		&"G narrow gate":
			_single_move(trial, &"north", NARROW_GATE_TARGET, NARROW_GATE_TARGET, 0.01, step)
			_expect_queries(trial, queries, count)
			_expect_detours(trial, rects.slice(6, 10))
		_:
			trial.problems.append("unknown case")
	trial.queries = planner.get_query_count() - queries - trial.setup_queries
	trial.searches = planner.get_search_count() - searches
	trial.builds = planner.get_build_count() - builds
	trial.rejected = trial.orders - trial.accepted
	for index: int in completions.size():
		trial.completed += completions[index]
	trial.expect(trial.accepted == trial.completed + trial.cancelled,
		"every accepted order is completed or cancelled (%d, %d, %d)" % [
			trial.accepted, trial.completed, trial.cancelled])
	trial.idle_final = idle_count()
	trial.expect(trial.idle_final == units.size(), "all units end idle")
	trial.expect(trial.violations == 0, "%d paths closer than the capsule radius (%.3f m)" % [
		trial.violations, trial.min_clearance])
	for unit: Node3D in units:
		trial.end_points.append(unit.global_position)
	clear()
	return trial


## One group click from one field; every unit must walk its plan and stop at `expected`.
func _single_move(
	trial: Trial, field: StringName, click: Vector3, expected: Vector3, tolerance: float, step: float
) -> void:
	trial.expect(spawn_field(field, trial.recipients) == "", "spawn")
	_order(trial, click)
	trial.expect(trial.accepted == trial.recipients, "every recipient accepts")
	_walk(trial, _tracks(), step)
	_expect_ends(trial, range(units.size()), expected, tolerance)
	trial.expect(completions.min() == 1 and completions.max() == 1, "one completion per unit")


## Intentionally split group: one in ten stands inside the courtyard and reaches the click; the
## others stop at the outside of its east wall.
func _courtyard_split(trial: Trial, step: float) -> void:
	var inside: int = maxi(1, int(trial.recipients / 10.0))
	var points: PackedVector3Array = slots(&"courtyard", inside)
	points.append_array(slots(&"west", trial.recipients - inside))
	trial.expect(spawn(points) == "", "spawn")
	_order(trial, COURTYARD_CLICK)
	trial.expect(trial.accepted == trial.recipients, "every recipient accepts")
	trial.expect(trial.adjusted == trial.recipients - inside, "only the units outside are adjusted")
	_walk(trial, _tracks(), step)
	_expect_ends(trial, range(inside), COURTYARD_CLICK, 0.01)
	_expect_ends(trial, range(inside, units.size()), COURTYARD_EXPECTED, RASTER_TOLERANCE)


## A click outside the Ground while units are already walking: refused, and nothing changes.
func _outside(trial: Trial) -> void:
	trial.expect(spawn_field(&"west", trial.recipients) == "", "spawn")
	move(BEHIND_WALL) # the orders to keep; not counted as part of the case
	advance_all(STEP)
	var plans: Array = _all_plans()
	var queries: int = lab.planner.get_query_count()
	trial.setup_queries = units.size()
	for mode: MoveCommand.QueueMode in [REPLACE, APPEND]:
		trial.orders += units.size()
		trial.accepted += move(OUTSIDE_CLICK, mode)
	trial.expect(trial.accepted == 0, "nobody accepts a click outside the map")
	trial.expect(lab.planner.get_query_count() == queries, "a click outside asks for no path")
	trial.expect(_all_plans() == plans, "a refused click leaves every queue alone")
	stop_all()


## Five destinations, then a third of the group is stopped and a third replaced on the way.
func _route(trial: Trial, step: float) -> void:
	trial.expect(spawn_field(&"west", trial.recipients) == "", "spawn")
	for index: int in ROUTE.size():
		_order(trial, ROUTE[index], REPLACE if index == 0 else APPEND)
	trial.expect(trial.accepted == units.size() * ROUTE.size(), "every leg is accepted")
	var tracks: Array[Track] = _tracks()
	_walk(trial, tracks, step, ceili(60.0 / (queues[0].mover.get_effective_speed() * step)))

	var stopped: Array[int] = _part(0)
	var replaced: Array[int] = _part(1)
	var finishing: Array[int] = _part(2)
	for index: int in stopped + replaced:
		trial.cancelled += queues[index].get_order_count()
		trial.expect(queues[index].get_order_count() > 0, "still on the way when interrupted")
	var kept: Array = _all_plans()
	var halted := PackedVector3Array()
	for index: int in stopped:
		halted.append(units[index].global_position)
	trial.expect(lab.commands.submit(StopCommand.new(), _units_of(stopped)) == stopped.size(), "stop")
	var accepted: int = lab.commands.submit(MoveCommand.new(WEST_SIDE, REPLACE), _units_of(replaced))
	trial.orders += replaced.size()
	trial.accepted += accepted
	trial.expect(accepted == replaced.size(), "every replacement is accepted")
	var before: Array[int] = completions.duplicate()
	var now: Array = _all_plans()
	for index: int in finishing:
		trial.expect(now[index] == kept[index], "orders to others leave unit %d alone" % index)
	for index: int in stopped + replaced:
		_measure_plans(trial, queues[index].get_planned_paths())
		tracks[index] = _track(index)
	_walk(trial, tracks, step)

	for order: int in stopped.size():
		trial.expect(units[stopped[order]].global_position == halted[order], "a stopped unit stays")
		trial.expect(completions[stopped[order]] == before[stopped[order]], "no completion after X")
	_expect_ends(trial, replaced, WEST_SIDE, 0.01)
	for index: int in replaced:
		trial.expect(completions[index] == before[index] + 1, "a replaced unit completes one more")
	_expect_ends(trial, finishing, ROUTE[-1], 0.01)
	for index: int in finishing:
		trial.expect(completions[index] == ROUTE.size(), "a finishing unit completes five")


## Ten replacements to alternating sides, one step after each, then X: nothing may restart.
func _burst(trial: Trial, step: float) -> void:
	trial.expect(spawn_field(&"west", trial.recipients) == "", "spawn")
	for click: int in 10:
		trial.cancelled += units.size() if click > 0 else 0
		_order(trial, EAST_SIDE if click % 2 == 0 else WEST_SIDE)
		_walk(trial, _tracks(), step, 1)
		for queue: OrderQueue in queues:
			trial.expect(queue.get_order_count() == 1, "one order after a replacement")
	trial.expect(trial.accepted == units.size() * 10, "every replacement is accepted")
	trial.cancelled += units.size()
	trial.expect(stop_all() == units.size(), "X reaches everyone")
	_walk(trial, _tracks(), step, 60) # idle tracks: any movement is an error
	trial.expect(completions.max() == 0, "no replaced order is ever completed")


# --- Checks ---

func _order(trial: Trial, click: Vector3, mode: MoveCommand.QueueMode = REPLACE) -> void:
	trial.orders += units.size()
	trial.accepted += move(click, mode)
	for queue: OrderQueue in queues:
		if queue.is_idle():
			continue
		var plan: PackedVector3Array = queue.get_planned_paths()[-1]
		trial.plans.append(plan)
		if NavGeo.xz(plan[-1]).distance_to(NavGeo.xz(click)) > MovePlanner.EXACT_TOLERANCE:
			trial.adjusted += 1
		_measure_plans(trial, [plan])


## Every segment against every solid, independent of the navigation server.
func _measure_plans(trial: Trial, plans: Array[PackedVector3Array]) -> void:
	for plan: PackedVector3Array in plans:
		var clearance: float = NavGeo.path_clearance(plan, rects)
		trial.min_clearance = minf(trial.min_clearance, clearance)
		if clearance < NavigationProfile.CAPSULE_RADIUS:
			trial.violations += 1


func _track(index: int) -> Track:
	return Track.new(queues[index].get_planned_paths(), NavGeo.xz(units[index].global_position))


## Predictions for every unit. A plan must start where its own unit stands.
func _tracks() -> Array[Track]:
	var tracks: Array[Track] = []
	for index: int in units.size():
		tracks.append(_track(index))
	return tracks


## Walks until all are idle, or for `limit` steps. Each unit must be at its predicted point after
## every step: that excludes stalls, jumps and leaving the plan. Bounded by the predicted steps.
func _walk(trial: Trial, tracks: Array[Track], step: float, limit: int = -1) -> void:
	var budget: float = queues[0].mover.get_effective_speed() * step
	var cap: int = limit
	if limit < 0:
		for index: int in tracks.size():
			trial.expect(tracks[index].is_done() == queues[index].is_idle(), "unit and prediction agree")
			cap = maxi(cap, tracks[index].predicted_steps(budget) + STEP_SLACK)
		trial.step_cap += cap
	for walked: int in cap:
		if limit < 0 and idle_count() == units.size():
			break
		trial.steps += 1
		for index: int in units.size():
			queues[index].mover.advance(step)
			var expected: Vector2 = tracks[index].step(budget)
			trial.max_error = maxf(
				trial.max_error, expected.distance_to(NavGeo.xz(units[index].global_position)))
	trial.expect(trial.max_error <= POSITION_TOLERANCE,
		"a unit is %.4f m off its predicted point" % trial.max_error)
	if limit < 0:
		trial.stalled += units.size() - idle_count()
		trial.expect(trial.stalled == 0, "%d units still walking after the step cap" % trial.stalled)


func _expect_ends(trial: Trial, indices: Array, expected: Vector3, tolerance: float) -> void:
	for index: int in indices:
		if NavGeo.xz(units[index].global_position).distance_to(NavGeo.xz(expected)) > tolerance:
			trial.wrong_endpoints += 1
			trial.expect(false, "unit %d ends at %s, expected %s" % [
				index, units[index].global_position, expected])


func _expect_queries(trial: Trial, before: int, expected: int) -> void:
	var used: int = lab.planner.get_query_count() - before
	trial.expect(used == expected, "%d path queries, expected %d" % [used, expected])


## Each plan against the analytic way round: never shorter than the taut line around the bare
## solids, and not senselessly longer than the one around the solids grown by the clearance.
func _expect_detours(trial: Trial, solids: Array[Rect2]) -> void:
	var roomy: Array[Rect2] = []
	for solid: Rect2 in solids:
		roomy.append(solid.grow(NavigationProfile.get_agent_radius()))
	for plan: PackedVector3Array in trial.plans:
		var from: Vector2 = NavGeo.xz(plan[0])
		var to: Vector2 = NavGeo.xz(plan[-1])
		var length: float = NavGeo.path_length(plan)
		var shortest: float = shortest_around(from, to, solids)
		trial.expect(length >= shortest - 0.01, "a path of %.2f m cuts through a solid (%.2f m)" % [length, shortest])
		var ratio: float = length / shortest_around(from, to, roomy)
		trial.detour_ratio = maxf(trial.detour_ratio, ratio)
		trial.expect(ratio > 0.9 and ratio <= DETOUR_LIMIT, "a path %.2f times the shortest detour" % ratio)


## Length of the shortest line from `a` to `b` around rectangles: a small visibility graph of
## their corners. INF if an end lies inside one of them.
static func shortest_around(a: Vector2, b: Vector2, solids: Array[Rect2]) -> float:
	var nodes := PackedVector2Array([a, b])
	var inner: Array[Rect2] = []
	for solid: Rect2 in solids:
		nodes.append_array([solid.position, Vector2(solid.end.x, solid.position.y),
			solid.end, Vector2(solid.position.x, solid.end.y)])
		inner.append(solid.grow(-0.001)) # corners and edges may be touched
	var best := PackedFloat64Array()
	best.resize(nodes.size())
	best.fill(INF)
	best[0] = 0.0
	var open: Array = range(nodes.size())
	while not open.is_empty():
		var here: int = open[0]
		for index: int in open:
			if best[index] < best[here]:
				here = index
		open.erase(here)
		if here == 1 or best[here] == INF:
			break
		for other: int in open:
			var length: float = best[here] + nodes[here].distance_to(nodes[other])
			if length < best[other] and _is_open(nodes[here], nodes[other], inner):
				best[other] = length
	return best[1]


static func _is_open(a: Vector2, b: Vector2, inner: Array[Rect2]) -> bool:
	for rect: Rect2 in inner:
		if NavGeo.segment_rect_distance(a, b, rect) == 0.0:
			return false
	return true


func _all_plans() -> Array:
	var plans: Array = []
	for queue: OrderQueue in queues:
		plans.append(queue.get_planned_paths())
	return plans


## Every third unit, starting with `which`.
func _part(which: int) -> Array[int]:
	var part: Array[int] = []
	for index: int in range(which, units.size(), 3):
		part.append(index)
	return part


func _units_of(indices: Array[int]) -> Array[Node3D]:
	var chosen: Array[Node3D] = []
	for index: int in indices:
		chosen.append(units[index])
	return chosen
