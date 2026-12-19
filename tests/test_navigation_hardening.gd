extends "res://tests/test_base.gd"
## Regression tests of the navigation hardening (M04.6A), one group per finding of the external review:
##   A: a start slightly off the mesh must not give a first segment that cuts the clearance;
##   B: nobody outside may change an accepted route through a shared array;
##   C: a map with walls never walks straight, however its scene is wired;
##   D: a mesh with several levels is refused before any move is accepted.
## Run: <godot console exe> --headless --path . --script res://tests/test_navigation_hardening.gd
##
## Clearances are measured against the footprints, without the navigation server. Walks are stepped by hand.

const Stress = preload("res://tests/navigation_stress.gd")
const NavGeo = preload("res://tests/navigation_geometry.gd")
const LAB_PATH: String = "res://scenes/navigation_lab.tscn"
const REPLACE: MoveCommand.QueueMode = MoveCommand.QueueMode.REPLACE
const APPEND: MoveCommand.QueueMode = MoveCommand.QueueMode.APPEND
const SYNC_FRAMES: int = 300
const STEP: float = 1.0 / 60.0
const RADIUS: float = NavigationProfile.CAPSULE_RADIUS
## The reviewer's case: the capsule stands clear of the wide gate's fence, but off the mesh.
const OFF_MESH_START: Vector3 = Vector3(-43.08249, 0.0, -30.99945)
const OFF_MESH_TARGET: Vector3 = Vector3(-41.62459, 0.0, -28.5485)
const OPEN_START: Vector3 = Vector3(0, 0, -2)
const BEHIND_WALL: Vector3 = Vector3(22, 0, 0)

var _lab: NavigationLab
var _stress: Stress


func _run() -> void:
	await _open_lab()
	_test_reviewed_start()
	_test_tolerance_fits_the_clearance()
	_test_starts_around_every_solid()
	_test_starts_on_and_near_the_boundary()
	_test_refused_start_keeps_orders()
	_test_leg_result_owns_its_path()
	_test_queue_owns_its_paths()
	_test_mover_owns_its_path()
	await _test_levels()
	await _close_lab()
	await _test_wiring()
	await _test_normal_scenes()


# --- A: starts off the mesh ---

func _test_reviewed_start() -> void:
	_check(_clearance_at(OFF_MESH_START) >= RADIUS, "A: the reviewed start is clear of every solid (%.4f m)" % _clearance_at(OFF_MESH_START))
	for speed: int in [1, 5]:
		_set_speed(speed)
		_stress.spawn([OFF_MESH_START])
		var accepted: int = _stress.move(OFF_MESH_TARGET)
		var planned: float = INF
		if accepted > 0:
			planned = NavGeo.path_clearance(_stress.queues[0].get_planned_paths()[0], _stress.rects)
		var walked: float = _walk_clearance()
		_check(planned >= RADIUS and walked >= RADIUS,
			"A: the reviewed move at x%d keeps the capsule radius (planned %.4f m, walked %.4f m)" % [speed, planned, walked])
		_check(accepted == 0 and _stress.units[0].global_position == OFF_MESH_START,
			"A: a start off the mesh is refused at x%d, and the unit is not moved" % speed)
		_check(_lab.planner.get_last_rejection().contains("off the walkable mesh"), "A: the reason is kept")
	_set_speed(1)


## Why the tolerance is safe: the mesh itself stays farther from the solids than the capsule
## radius plus the tolerance, so a start inside the tolerance cannot bring the capsule to a wall.
func _test_tolerance_fits_the_clearance() -> void:
	var mesh: NavigationMesh = _lab.region.navigation_mesh
	var closest: float = INF
	for polygon: int in mesh.get_polygon_count():
		var outline := PackedVector3Array()
		for index: int in mesh.get_polygon(polygon):
			outline.append(mesh.get_vertices()[index])
		outline.append(outline[0])
		closest = minf(closest, NavGeo.path_clearance(outline, _stress.rects))
	_check(closest - MovePlanner.ORIGIN_TOLERANCE >= RADIUS,
		"A: mesh clearance %.4f m minus the origin tolerance %.4f m is at least the capsule radius" % [
			closest, MovePlanner.ORIGIN_TOLERANCE])


## Starts all around every solid, from touching it to well on the mesh, towards both sides.
func _test_starts_around_every_solid() -> void:
	var accepted: int = 0
	var refused: int = 0
	var worst: float = INF
	for rect: Rect2 in _stress.rects:
		for distance: float in [0.505, 0.6, 0.7, 0.76]:
			for turn: int in 16:
				var out := Vector2.from_angle(TAU * turn / 16.0 + 0.1)
				# The corner that lies in this direction, then straight out from it.
				var corner := Vector2(rect.end.x if out.x > 0.0 else rect.position.x, rect.end.y if out.y > 0.0 else rect.position.y)
				var at: Vector2 = corner + out * distance
				var start := Vector3(at.x, 0, at.y)
				if _clearance_at(start) < RADIUS:
					continue
				var across: Vector2 = corner - out * 3.0
				for target: Vector3 in [Vector3(across.x, 0, across.y), Vector3(corner.x + out.y * 3.0, 0, corner.y - out.x * 3.0)]:
					var leg: LegResult = _lab.planner.plan(start, target)
					if leg.is_accepted():
						accepted += 1
						worst = minf(worst, _path_clearance(leg.get_path()))
					else:
						refused += 1
	_check(worst >= RADIUS, "A: every accepted path around the solids keeps the capsule radius (worst %.4f m)" % worst)
	_check(accepted > 50 and refused > 50, "A: the starts cover both answers (%d accepted, %d refused)" % [accepted, refused])


## Points of the mesh's own outline are valid. From a straight edge: a few millimetres out still is,
## more is not.
func _test_starts_on_and_near_the_boundary() -> void:
	var starts := PackedVector3Array()
	var refused: int = 0
	var worst: float = INF
	for vertex: Vector3 in _lab.region.navigation_mesh.get_vertices():
		var leg: LegResult = _lab.planner.plan(Vector3(vertex.x, 0, vertex.z), OPEN_START)
		if not leg.is_accepted():
			refused += 1
			continue
		worst = minf(worst, _path_clearance(leg.get_path()))
		if starts.size() < 12 and leg.get_outcome() == LegResult.Outcome.EXACT and leg.get_path().size() > 2:
			starts.append(Vector3(vertex.x, 0, vertex.z))
	_check(refused == 0, "A: every corner of the mesh is a valid start (%d refused)" % refused)
	_check(worst >= RADIUS, "A: paths from the corners of the mesh keep the capsule radius (worst %.4f m)" % worst)

	var edge: Vector3 = NavigationServer3D.map_get_closest_point(_lab.provider.get_map(), Vector3(10.6, 0, 0.5))
	for case: Array in [[-0.1, true], [0.0, true], [0.005, true], [0.02, false], [0.1, false], [0.24, false]]:
		var out: float = case[0]
		var start := Vector3(edge.x + out, 0, edge.z)
		_check(_lab.planner.plan(start, BEHIND_WALL).is_accepted() == case[1],
			"A: a start %.3f m out from a wall's walkable edge is %s" % [out, "accepted" if case[1] else "refused"])
		if case[1]:
			starts.append(start)

	for speed: int in [1, 5]:
		_set_speed(speed)
		_stress.spawn(starts)
		for unit: int in starts.size():
			var target: Vector3 = BEHIND_WALL if starts[unit].x > 5.0 else OPEN_START
			_check(_lab.commands.submit(MoveCommand.new(target, REPLACE), [_stress.units[unit]]) == 1, "A: a boundary start is accepted")
			_lab.commands.submit(MoveCommand.new(OPEN_START, APPEND), [_stress.units[unit]])
		var walked: float = _walk_clearance()
		_check(walked >= RADIUS, "A: walking from the boundary at x%d keeps the capsule radius (%.4f m)" % [speed, walked])
		_check(_stress.idle_count() == starts.size(), "A: and everyone arrives")
	_set_speed(1)


func _test_refused_start_keeps_orders() -> void:
	_stress.spawn([OPEN_START, Vector3(-3, 0, -2)])
	_stress.move(Vector3(4, 0, 4))
	_stress.move(BEHIND_WALL, APPEND)
	_stress.advance_all(0.5)
	var unit: Node3D = _stress.units[0]
	var queue: OrderQueue = _stress.queues[0]
	unit.global_position = OFF_MESH_START # put there by the test; no order can do this
	var plans: Array[PackedVector3Array] = queue.get_planned_paths()
	var routes: Array[PackedVector3Array] = queue.get_remaining_routes()
	_check(_lab.commands.submit(MoveCommand.new(OFF_MESH_TARGET, REPLACE), [unit]) == 0, "A: REPLACE from off the mesh is refused")
	_check(queue.get_planned_paths() == plans and queue.get_order_count() == 2, "A: the orders and waypoints are kept")
	_check(queue.get_remaining_routes() == routes and unit.global_position == OFF_MESH_START, "A: so is the progress, and nobody is moved")
	_check(_stress.move(OFF_MESH_TARGET) == 1 and _stress.queues[1].get_order_count() == 1 and queue.get_order_count() == 2,
		"A: in a group, only the unit off the mesh is refused")
	_check(_lab.commands.submit(MoveCommand.new(OPEN_START, APPEND), [unit]) == 1 and queue.get_order_count() == 3,
		"A: APPEND starts at the last waypoint, which is on the mesh, so it is accepted")
	queue.cancel_orders()
	_check(_lab.commands.submit(MoveCommand.new(OFF_MESH_TARGET, APPEND), [unit]) == 0 and queue.is_idle(),
		"A: APPEND of an idle unit starts where it stands, so it is refused")


# --- B: who owns a path ---

func _test_leg_result_owns_its_path() -> void:
	var given := PackedVector3Array([Vector3.ZERO, Vector3(1, 0, 0), Vector3(2, 0, 0)])
	var kept: PackedVector3Array = given.duplicate()
	for leg: LegResult in [LegResult.exact(Vector3.ZERO, Vector3(2, 0, 0), given, 1), LegResult.adjusted(Vector3.ZERO, Vector3(2, 0, 0), given, 1)]:
		given[2] = Vector3(9, 0, 9)
		_check(leg.get_path() == kept, "B: a LegResult ignores later changes of the array it was given")
		given[2] = kept[2]
		var got: PackedVector3Array = leg.get_path()
		got[2] = Vector3(9, 0, 9)
		got.append(Vector3(9, 0, 9))
		_check(leg.get_path() == kept and leg.get_effective_point() == kept[2], "B: changing a returned LegResult path changes nothing")


func _test_queue_owns_its_paths() -> void:
	# The reviewer's case, through the real dispatcher.
	_stress.spawn([OPEN_START])
	var queue: OrderQueue = _stress.queues[0]
	_stress.move(BEHIND_WALL)
	_stress.move(Vector3(-4, 0, 10), APPEND)
	_stress.advance_all(STEP)
	var plans: Array[PackedVector3Array] = _deep_copy(queue.get_planned_paths())
	var routes: Array[PackedVector3Array] = _deep_copy(queue.get_remaining_routes())
	var last: Vector3 = queue.get_last_end_point()
	queue.get_planned_paths()[0][1] = Vector3(12, 0, 0)
	queue.get_planned_paths()[1][0] = Vector3(12, 0, 0)
	_check(queue.get_planned_paths() == plans, "B: changing a returned plan does not change the queue")
	_check(queue.get_remaining_routes() == routes, "B: nor what the Mover walks")
	var remaining: Array[PackedVector3Array] = queue.get_remaining_routes()
	remaining[0][1] = Vector3(12, 0, 0)
	remaining[1][remaining[1].size() - 1] = Vector3(12, 0, 0)
	_check(queue.get_planned_paths() == plans and queue.get_remaining_routes() == routes, "B: changing a returned remaining route changes nothing")
	_check(queue.get_last_end_point() == last, "B: the end of the pending order stays (%s)" % queue.get_last_end_point())
	_check(_walk_clearance() >= RADIUS, "B: the unit still walks the accepted route")
	_check(_stress.completions[0] == 2 and NavGeo.xz(_stress.units[0].global_position).distance_to(Vector2(-4, 10)) < 0.01,
		"B: and arrives at the accepted end (%s)" % _stress.units[0].global_position)

	# Arrays the caller keeps after handing them in.
	var first := PackedVector3Array([Vector3.ZERO, Vector3(1, 0, 0)])
	var second := PackedVector3Array([Vector3(1, 0, 0), Vector3(1, 0, 1)])
	_stress.spawn([Vector3.ZERO])
	queue = _stress.queues[0]
	queue.replace_orders(MoveCommand.new(first[1], REPLACE), first)
	queue.append_order(MoveCommand.new(second[1], APPEND), second)
	first[1] = Vector3(9, 0, 0)
	second[1] = Vector3(9, 0, 9)
	second.clear()
	_walk_clearance()
	_check(_stress.units[0].global_position.is_equal_approx(Vector3(1, 0, 1)),
		"B: arrays changed by the caller do not change the walk (%s)" % _stress.units[0].global_position)


func _test_mover_owns_its_path() -> void:
	_stress.spawn([Vector3.ZERO])
	var mover: Mover = _stress.queues[0].mover
	var given := PackedVector3Array([Vector3.ZERO, Vector3(1, 0, 0), Vector3(2, 0, 0)])
	mover.follow(given)
	given[2] = Vector3(9, 0, 9)
	var got: PackedVector3Array = mover.get_remaining_path()
	got[1] = Vector3(9, 0, 9)
	_check(mover.get_destination() == Vector3(2, 0, 0), "B: a Mover ignores changes of the array it was given (%s)" % mover.get_destination())
	mover.advance(10.0)
	_check(_stress.units[0].global_position == Vector3(2, 0, 0) and not mover.is_moving(), "B: and arrives at its own end")


# --- C: scenes that need navigation ---

func _test_wiring() -> void:
	print("(Errors about the lab's missing 'commands' or 'planner', and about refused moves, are expected here.)")
	for case: String in ["no dispatcher", "another dispatcher", "no planner"]:
		var lab := (load(LAB_PATH) as PackedScene).instantiate() as NavigationLab
		var stray := CommandDispatcher.new()
		match case:
			"no dispatcher":
				lab.commands = null
			"another dispatcher":
				lab.commands = stray
			"no planner":
				lab.planner = null
		await _open_lab(lab)
		var real := _main.get_node("CommandDispatcher") as CommandDispatcher
		_stress.spawn([Vector3.ZERO])
		_check(real.submit(MoveCommand.new(BEHIND_WALL, REPLACE), _stress.units) == 0, "C, %s: the move through the wall is refused" % case)
		_check(_stress.queues[0].is_idle(), "C, %s: the unit gets no order" % case)
		# Orders that exist survive a refusal, and Stop works.
		var path := PackedVector3Array([Vector3.ZERO, Vector3(-4, 0, 0)])
		_stress.queues[0].replace_orders(MoveCommand.new(path[1], REPLACE), path)
		for mode: MoveCommand.QueueMode in [REPLACE, APPEND]:
			real.submit(MoveCommand.new(BEHIND_WALL, mode), _stress.units)
		_check(_stress.queues[0].get_planned_paths() == [path], "C, %s: a refused move keeps the orders" % case)
		_check(real.submit(StopCommand.new(), _stress.units) == 1 and _stress.queues[0].is_idle(), "C, %s: Stop works" % case)
		var refusals: int = _recorder.messages.filter(func(m: String) -> bool: return m.contains("requires navigation")).size()
		var at_load: int = _recorder.messages.filter(func(m: String) -> bool: return m.contains("Navigation lab needs")).size()
		_check(refusals == 3, "C, %s: every refusal is reported (%d)" % [case, refusals])
		_check(at_load == (0 if case == "another dispatcher" else 1), "C, %s: the lab reports what is missing at load" % case)
		_check(_recorder.messages.size() == refusals + at_load, "C, %s: nothing else is reported: %s" % [case, _recorder.messages])
		_recorder.messages.clear()
		await _close_lab()
		stray.free()


func _test_normal_scenes() -> void:
	await _open_lab()
	_stress.spawn([Vector3.ZERO])
	_check(_lab.commands.navigation_required and _lab.commands.planner == _lab.planner, "C: F6 requires navigation and has its planner")
	_check(_stress.move(BEHIND_WALL) == 1 and _stress.queues[0].get_planned_paths()[0].size() > 2, "C: F6 goes around the wall")
	await _close_lab()
	await _load_main()
	var dispatch := _main.get_node("CommandDispatcher") as CommandDispatcher
	_check(not dispatch.navigation_required and dispatch.planner == null, "C: F5 requires no navigation")
	_check(dispatch.submit(MoveCommand.new(BEHIND_WALL, REPLACE), [_unit(3)]) == 1 and _queue(3).get_planned_paths()[0].size() == 2,
		"C: F5 still moves in a straight line")
	_main.free()
	await _frame()


# --- D: meshes with several levels ---

func _test_levels() -> void:
	var flat: NavigationMesh = _lab.region.navigation_mesh
	_stress.spawn_field(&"west", 20)
	_stress.move(BEHIND_WALL)
	var checks: int = _lab.planner.get_level_check_count()
	_stress.move(BEHIND_WALL)
	_stress.move(Stress.COURTYARD_CLICK)
	_check(_lab.planner.get_level_check_count() == checks, "D: an unchanged mesh is not checked again")
	var plans: Array = _stress._all_plans()

	# The same object, changed in place after it was found flat: the remembered answer must not be used.
	# (The server still has the old mesh, so only the check itself can refuse.)
	var changed: NavigationMesh = flat.duplicate() as NavigationMesh
	_lab.region.navigation_mesh = changed
	await _until_planned(OPEN_START, Vector3(-4, 0, 6), true)
	_add_upper_level(changed)
	_check(not _lab.planner.plan(OPEN_START, Vector3(-4, 0, 6)).is_accepted(), "D: a mesh changed in place is checked again")

	var levels: NavigationMesh = flat.duplicate() as NavigationMesh
	_add_upper_level(levels)
	_check(not WalkableProjection.is_flat(levels), "D: the test mesh has two levels")
	_lab.region.navigation_mesh = levels
	for frame: int in 10:
		await physics_frame
	_check(_lab.provider.is_ready(), "D: the server uses the mesh with two levels")
	var queries: int = _lab.planner.get_query_count()
	for target: Vector3 in [Vector3(-4, 0, 6), BEHIND_WALL, Stress.COURTYARD_CLICK, Stress.SHED_CLICK]:
		_check(_lab.planner.plan(OPEN_START, target).get_outcome() == LegResult.Outcome.REJECTED,
			"D: %s is refused on two levels, reachable or not" % target)
	_check(_lab.planner.get_last_rejection().contains("more than one level"), "D: the reason says so")
	_check(_stress.move(Vector3(-4, 0, 6)) == 0 and _stress.move(Vector3(-4, 0, 6), APPEND) == 0, "D: the dispatcher accepts no move either")
	_check(_stress._all_plans() == plans, "D: the units keep their orders")
	_check(_lab.planner.get_query_count() == queries, "D: no path is asked for")
	_check(_stress.stop_all() == 20, "D: Stop works")

	_lab.region.navigation_mesh = flat
	_check(await _until_planned(OPEN_START, BEHIND_WALL, true), "D: with the flat mesh back, moves are accepted again")


## A separate square 3 m up, over open ground.
func _add_upper_level(mesh: NavigationMesh) -> void:
	var vertices: PackedVector3Array = mesh.get_vertices()
	var first: int = vertices.size()
	vertices.append_array([Vector3(30, 3.5, 30), Vector3(34, 3.5, 30), Vector3(34, 3.5, 34), Vector3(30, 3.5, 34)])
	mesh.set_vertices(vertices)
	mesh.add_polygon(PackedInt32Array([first, first + 1, first + 2, first + 3]))


func _until_planned(from: Vector3, to: Vector3, wanted: bool) -> bool:
	for frame: int in SYNC_FRAMES:
		await physics_frame
		if _lab.planner.plan(from, to).is_accepted() == wanted:
			return true
	return false


# --- Helpers ---

func _clearance_at(point: Vector3) -> float:
	var best: float = INF
	for rect: Rect2 in _stress.rects:
		best = minf(best, NavGeo.point_rect_distance(NavGeo.xz(point), rect))
	return best


## A path of one point (already there) has no segment: its point is measured.
func _path_clearance(path: PackedVector3Array) -> float:
	return minf(NavGeo.path_clearance(path, _stress.rects), _clearance_at(path[0]))


## Walks everyone to the end in 1/60 s steps; the smallest distance to a solid after any step.
func _walk_clearance() -> float:
	var worst: float = INF
	for step: int in 6000: # 100 s: more than any walk here needs
		if _stress.idle_count() == _stress.units.size():
			break
		_stress.advance_all(STEP)
		for unit: Node3D in _stress.units:
			worst = minf(worst, _clearance_at(unit.global_position))
	_check(_stress.idle_count() == _stress.units.size(), "the walk ends")
	return worst


func _deep_copy(paths: Array[PackedVector3Array]) -> Array[PackedVector3Array]:
	var copies: Array[PackedVector3Array] = []
	for path: PackedVector3Array in paths:
		copies.append(path.duplicate())
	return copies


func _set_speed(multiplier: int) -> void:
	var settings := load("res://resources/debug_settings.tres") as DebugSettings
	settings.reset()
	while settings.get_move_speed_multiplier() < multiplier:
		settings.cycle_move_speed()


func _open_lab(prepared: NavigationLab = null) -> void:
	_lab = prepared if prepared != null else (load(LAB_PATH) as PackedScene).instantiate() as NavigationLab
	root.add_child(_lab)
	_main = _lab.main
	_rig = _main.get_node("CameraRig") as CameraRig
	_rig.edge_pan_enabled = false
	_selection = _main.get_node("Selection") as Selection
	_check(await _lab.provider.wait_until_ready(SYNC_FRAMES), "the lab is ready: %s" % _lab.provider.get_problem())
	_stress = Stress.new(_lab)


func _close_lab() -> void:
	_stress.clear()
	_stress = null
	_lab.free()
	_lab = null
	_main = null
	_rig = null
	_selection = null
	await _frame()
