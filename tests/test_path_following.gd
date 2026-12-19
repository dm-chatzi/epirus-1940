extends "res://tests/test_base.gd"
## Automated tests for path following (M04.2) and reachable destinations (M04.3): planned paths,
## the Mover along them, the dispatcher's accept and reject rules, nearest reachable points on the
## lab and on analytic meshes, group markers, the lab's wiring and the F5 control.
## Run: <godot console exe> --headless --path . --script res://tests/test_path_following.gd
##
## Movement is stepped by hand with Mover.advance() where exactness matters. Each expected
## position comes from the geometry alone (arc length along the planned path), not from the
## Mover's own arithmetic. Frame-driven tests use the real lab and bounded waits only.

const NavGeo = preload("res://tests/navigation_geometry.gd")
const LAB_PATH: String = "res://scenes/navigation_lab.tscn"
const UNIT_PATH: String = "res://scenes/unit.tscn"
const SETTINGS_PATH: String = "res://resources/debug_settings.tres"
## Physics frames a region may take to synchronize: a bounded wait, not a sleep.
const SYNC_FRAMES: int = 300
## Real frames a lab movement may take before the test fails: bounded, never a hang.
const MOVE_FRAMES: int = 3000
## Simulated seconds per hand-stepped step.
const STEP: float = 0.05
## Mover vs geometry, metres (XZ). Float noise only: nothing here is a sampling error.
const POSITION_TOLERANCE: float = 0.001
const REPLACE: MoveCommand.QueueMode = MoveCommand.QueueMode.REPLACE
const APPEND: MoveCommand.QueueMode = MoveCommand.QueueMode.APPEND
const WALL_CENTRE: Vector3 = Vector3(12, 0, 0)
## Points used by the lab checks. Each is walkable and was checked against the layout.
const ORIGIN: Vector3 = Vector3(0, 0, -2)
const BEHIND_WALL: Vector3 = Vector3(22, 0, 0)
const BEHIND_WALL_NEAR_FACE: Vector3 = Vector3(13.6, 0, 0)
const WALL_FACE: Vector3 = Vector3(13.0, 0, 0)
const IN_SHED: Vector3 = Vector3(24, 0, -20)
const WEST_OF_WALL: Vector3 = Vector3(-4, 0, 10)
const EAST_OF_WALL: Vector3 = Vector3(20, 0, 12)

# M04.3: nearest reachable destinations. Lab expectations are analytic: the footprints offset by
# the erosion (0.75 m), checked within one navigation cell because the bake works on a 0.25 m grid.
const RASTER_TOLERANCE: float = 0.25
## Synthetic meshes have no bake: only float noise is tolerated.
const EXACT_EPSILON: float = 0.01
const COURTYARD_CLICK: Vector3 = Vector3(-19, 0, 15)
const COURTYARD_EAST_FACE: Vector3 = Vector3(-14.25, 0, 15)
const INSIDE_COURTYARD: Vector3 = Vector3(-25, 0, 12)
const COURTYARD_EXIT_CLICK: Vector3 = Vector3(-10, 0, 15)
const COURTYARD_EAST_INSIDE: Vector3 = Vector3(-17.75, 0, 15)
const SHED_CENTRE: Vector3 = Vector3(24, 0, -20)
const SHED_NORTH_FACE: Vector3 = Vector3(24, 0, -16.25)
const SHED_SOUTH_FACE: Vector3 = Vector3(24, 0, -23.75)
const SHED_OFF_CENTRE: Vector3 = Vector3(21, 0, -18.5)
const SHED_WEST_FACE: Vector3 = Vector3(19.25, 0, -18.5)
const WALL_FACE_WALKABLE: Vector3 = Vector3(13.75, 0, 0)
const WALL_WEST_FACE: Vector3 = Vector3(10.25, 0, 0)
const MAP_EDGE_CLICK: Vector3 = Vector3(49.9, 0, 0)
const MAP_EDGE_WALKABLE: Vector3 = Vector3(49.25, 0, 0)

var _lab: NavigationLab
var _rects: Array[Rect2] = []
var _shared_settings: DebugSettings
## One row per planned case, printed at the end of the M04.3 tests (the report table).
var _fixture_rows: PackedStringArray = []


func _run() -> void:
	_rects = []
	for footprint: NavigationFootprint in NavigationLabLayout.get_footprints():
		_rects.append(footprint.rect)
	_shared_settings = load(SETTINGS_PATH) as DebugSettings

	_test_mover_budget_across_a_bend()
	_test_mover_same_distance_any_schedule()
	_test_mover_edge_cases()
	_test_mover_speed_change()
	await _test_navigation_free_scene_is_straight()
	await _test_planner_without_a_usable_map()
	await _test_unsynchronized_lab()

	_lab = await _open_lab()
	_test_wiring(_lab)
	_test_planned_paths()
	_test_rejections_keep_orders()
	_test_chain_of_shift_waypoints()
	_test_replacement_and_short_legs()
	_test_gates_at_five_times_speed()
	_test_two_recipients_from_opposite_sides()
	_test_removal_mid_leg()
	await _test_detour_through_input()
	await _test_stop_and_deselection_in_motion()
	await _test_late_spawn_and_visual_free()
	await _test_stop_while_navigation_is_unavailable()
	_test_query_count()
	_test_reachable_lab()
	_test_group_marker_and_endpoints()
	_test_adjusted_waypoint_then_stop()
	_print_fixture_table()
	await _close_lab(_lab)
	await _test_reachable_synthetic_islands()
	await _test_reachable_synthetic_tie()


# --- Mover, without navigation ---

## One step of 5 m: a 3 m leg then 2 m of the next one (budget past a bend, exact).
func _test_mover_budget_across_a_bend() -> void:
	var mover: Mover = _bare_mover(Vector3.ZERO, 5.0)
	var arrivals: Array[int] = _watch_arrivals(mover)
	mover.follow(PackedVector3Array([Vector3.ZERO, Vector3(3, 0, 0), Vector3(3, 0, 4)]))
	mover.advance(1.0)
	var at: Vector3 = mover.entity.global_position
	_check(_near_xz(at, Vector3(3, 0, 2)), "5 m budget: 3 m to the bend, then 2 m on the second leg (%s)" % at)
	_check((-mover.entity.global_basis.z).is_equal_approx(Vector3.BACK),
		"after the bend the unit faces the second leg")
	_check(arrivals[0] == 0 and mover.is_moving(), "a bend is not an arrival")
	mover.advance(1.0)
	_check(_near_xz(mover.entity.global_position, Vector3(3, 0, 4)) and arrivals[0] == 1 and not mover.is_moving(),
		"the last point is reached once, and the unit stops there")
	_free_bare(mover)


## A 20 m zigzag walked at x1 and at x5 with three schedules: regular steps, irregular steps,
## and one step that spans several bends. All end on the same point; every stop matches the
## geometry.
func _test_mover_same_distance_any_schedule() -> void:
	var zigzag := PackedVector3Array([
		Vector3(0, 0, 0), Vector3(4, 0, 0), Vector3(4, 0, 3), Vector3(0, 0, 3),
		Vector3(0, 0, -2), Vector3(6, 0, -2),
	])
	var regular: Array[float] = []
	for i: int in 20:
		regular.append(STEP)
	var irregular: Array[float] = [0.013, 0.2, 0.031, 0.0005, 0.4, 0.1, 0.2555]
	var single: Array[float] = [1.0]
	var mover_regular: Vector3 = _walk_schedule(zigzag, 15.0, regular, "regular steps")
	var mover_irregular: Vector3 = _walk_schedule(zigzag, 15.0, irregular, "irregular steps")
	var mover_single: Vector3 = _walk_schedule(zigzag, 15.0, single, "one 1 s step over several bends")
	_check(_near_xz(mover_regular, mover_irregular) and _near_xz(mover_irregular, mover_single),
		"the three schedules end at the same point after 1 s (%s, %s, %s)" % [mover_regular, mover_irregular, mover_single])
	_check(_near_xz(mover_single, _arc_point(zigzag, 15.0)), "that point is 15 m along the zigzag")


## Zero-length paths, repeats, a long run of zero corners, reversal, and a stop before the end.
func _test_mover_edge_cases() -> void:
	var mover: Mover = _bare_mover(Vector3(1, 0, 1), 3.0)
	var arrivals: Array[int] = _watch_arrivals(mover)
	mover.follow(PackedVector3Array([Vector3(1, 0, 1)]))
	_check(arrivals[0] == 0, "a zero-length path does not arrive inside follow()")
	mover.advance(STEP)
	_check(arrivals[0] == 1 and not mover.is_moving(), "a zero-length path arrives at the next advance")

	var repeats := PackedVector3Array([Vector3.ZERO, Vector3.ZERO, Vector3(2, 0, 0), Vector3(2, 0, 0)])
	mover.entity.global_position = Vector3.ZERO
	mover.follow(repeats)
	mover.advance(1.0)
	_check(_near_xz(mover.entity.global_position, Vector3(2, 0, 0)) and arrivals[0] == 2,
		"repeated points are passed safely, and one arrival comes with the last one")

	var long_run := PackedVector3Array([Vector3.ZERO])
	for i: int in 2000:
		long_run.append(Vector3(1, 0, 0))
	long_run.append(Vector3(2, 0, 0))
	mover.entity.global_position = Vector3.ZERO
	mover.follow(long_run)
	mover.advance(1.0) # 3 m: passes the 2000 repeats in this one call, ends at x = 2
	_check(_near_xz(mover.entity.global_position, Vector3(2, 0, 0)) and arrivals[0] == 3,
		"2000 repeated points in one step: one arrival, no loop")

	mover.entity.global_position = Vector3.ZERO
	mover.move_speed = 5.0
	mover.follow(PackedVector3Array([Vector3.ZERO, Vector3(5, 0, 0), Vector3.ZERO]))
	mover.advance(1.5) # 7.5 m at 5 m/s: 5 m out, then 2.5 m back from x = 5
	_check(_near_xz(mover.entity.global_position, Vector3(2.5, 0, 0)), "reversal: 2.5 m back from the turn")
	_check((-mover.entity.global_basis.z).is_equal_approx(Vector3.LEFT), "reversal: faces the way back")
	mover.advance(1.0)
	_check(_near_xz(mover.entity.global_position, Vector3.ZERO) and arrivals[0] == 4 and not mover.is_moving(),
		"reversal ends at the start, with the leftover budget not carried on")

	mover.entity.global_position = Vector3.ZERO
	mover.follow(PackedVector3Array([Vector3.ZERO, Vector3(3, 0, 0), Vector3(3, 0, 4)]))
	mover.advance(1.0)
	var stopped_at: Vector3 = mover.entity.global_position
	mover.stop()
	mover.advance(1.0)
	_check(mover.entity.global_position == stopped_at and arrivals[0] == 4,
		"stop in the middle of a bend: no movement and no arrival afterwards")
	_free_bare(mover)


## F3 in motion: the speed read on every step. Start at x1, then x2, then x3.
func _test_mover_speed_change() -> void:
	var settings := DebugSettings.new()
	var mover: Mover = _bare_mover(Vector3.ZERO, 3.0)
	mover.debug_settings = settings
	mover.follow(PackedVector3Array([Vector3.ZERO, Vector3(30, 0, 0)]))
	mover.advance(STEP)
	settings.cycle_move_speed()
	mover.advance(STEP)
	settings.cycle_move_speed()
	mover.advance(STEP)
	_check(_near_xz(mover.entity.global_position, Vector3(0.15 + 0.3 + 0.45, 0, 0)),
		"speed changes apply to the step after they are made (%s)" % mover.entity.global_position)
	_free_bare(mover)


# --- Scenes and planners that must not move through walls ---

## F5 (main.tscn): no planner, so a move is one straight segment, as before.
func _test_navigation_free_scene_is_straight() -> void:
	await _load_main()
	var dispatch := _main.get_node("CommandDispatcher") as CommandDispatcher
	_check(dispatch.planner == null, "F5 (main.tscn) has no planner: its moves are straight segments")
	var unit: Node3D = _unit(3)
	_check(dispatch.submit(MoveCommand.new(Vector3(0, 0, 9), REPLACE), [unit]) == 1,
		"F5: a move is accepted without navigation")
	var paths: Array[PackedVector3Array] = _queue(3).get_planned_paths()
	_check(paths.size() == 1 and paths[0].size() == 2 and _near_xz(paths[0][0], unit.global_position),
		"F5: the path is one straight segment from where the unit stands")
	_queue(3).cancel_orders()
	root.remove_child(_main)
	_main.free()
	_main = null


## A planner whose region is missing, has no mesh or has an empty mesh refuses every move.
func _test_planner_without_a_usable_map() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var ground := Ground.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(100, 100)
	ground.mesh = plane
	world.add_child(ground)
	var dispatch := CommandDispatcher.new()
	dispatch.ground = ground
	world.add_child(dispatch)
	var planner := MovePlanner.new()
	planner.ground = ground
	var provider := NavigationProvider.new()
	planner.provider = provider
	world.add_child(planner)
	dispatch.planner = planner
	var mover: Mover = _make_bare_unit(world, Vector3(0, 0, 0))

	for case: Array in [["no region", null], ["no mesh", NavigationRegion3D.new()]]:
		var region: NavigationRegion3D = case[1]
		provider.region = region
		if region != null:
			world.add_child(region)
		var label: String = case[0]
		_check(dispatch.submit(MoveCommand.new(Vector3(-4, 0, 0), REPLACE), [mover.entity]) == 0,
			"%s: a move is rejected, not drawn in a straight line" % label)
		_check(OrderQueue.find_for(mover.entity).is_idle(), "%s: the unit has no order" % label)
		_check(not planner.get_last_rejection().is_empty(), "%s: the reason is kept (%s)" % [label, planner.get_last_rejection()])
		if region != null:
			world.remove_child(region)
			region.free()

	var empty_region := NavigationRegion3D.new()
	empty_region.navigation_mesh = NavigationMesh.new()
	world.add_child(empty_region)
	provider.region = empty_region
	_check(dispatch.submit(MoveCommand.new(Vector3(-4, 0, 0), REPLACE), [mover.entity]) == 0,
		"an empty navigation mesh: a move is rejected")
	_check(planner.get_last_rejection().contains("no polygons"), "an empty mesh is named (%s)" % planner.get_last_rejection())
	_check(planner.get_query_count() == 0, "no path is queried from a map that is not ready")
	world.remove_child(empty_region)
	empty_region.free()
	root.remove_child(world)
	world.free()
	provider.free() # not in the tree: freed by hand
	await process_frame


## The lab before its map synchronizes: moves are refused, nothing is queried, and a later
## wait makes it usable.
func _test_unsynchronized_lab() -> void:
	var lab := (load(LAB_PATH) as PackedScene).instantiate() as NavigationLab
	root.add_child(lab)
	_adopt(lab)
	_check(not lab.provider.is_ready(), "a fresh lab is not ready before its first frames")
	var unit: Node3D = _unit(3)
	_check(lab.commands.submit(MoveCommand.new(BEHIND_WALL, REPLACE), [unit]) == 0,
		"before the map synchronizes, a move is refused")
	_check(_queue(3).is_idle(), "the refused unit has no order and does not walk")
	_check(lab.planner.get_query_count() == 0, "nothing is queried before the map is ready")
	_check(lab.planner.get_last_rejection().contains("synchronized"),
		"the reason says the map is not synchronized (%s)" % lab.planner.get_last_rejection())
	_check(await lab.provider.wait_until_ready(SYNC_FRAMES), "the lab becomes ready within %d frames" % SYNC_FRAMES)
	await _close_lab(lab)


# --- The lab: wiring and planned paths (synchronous after the map is ready) ---

func _test_wiring(lab: NavigationLab) -> void:
	_check(lab.commands == lab.main.get_node("CommandDispatcher"), "the lab's commands are the battlefield's dispatcher")
	_check(lab.commands.planner == lab.planner, "the dispatcher uses the lab's planner")
	_check(lab.planner.provider == lab.provider and lab.planner.ground == lab.ground,
		"the planner uses the lab's provider and ground")
	_check(lab.planner.get_query_count() == 0, "no path query before the first order")
	_check(lab.region.navigation_layers == MovePlanner.NAVIGATION_LAYERS,
		"the planner queries the layers the region is in (%d)" % lab.region.navigation_layers)


## The planned path of one order: real origin, real end, clearance, bounds, and no repeats.
func _test_planned_paths() -> void:
	var unit := _bare_unit_in_lab(_lab, ORIGIN)
	_check(_lab.commands.submit(MoveCommand.new(BEHIND_WALL, REPLACE), [unit]) == 1,
		"a walkable target behind the wall is accepted")
	var path: PackedVector3Array = _planned(unit)[0]
	var length: float = NavGeo.path_length(path)
	_check(_near_xz(path[0], ORIGIN), "the plan starts at the real origin")
	_check(_near_xz(path[-1], BEHIND_WALL), "the plan ends at the requested point")
	_check(_queue_of(unit).mover.get_destination() == path[-1],
		"the accepted order and the Mover agree on the destination")
	_check(length > 22.0 + 3.0, "the plan goes around the wall (%.2f m)" % length)
	_check(NavGeo.path_clearance(path, _rects) >= NavigationProfile.CAPSULE_RADIUS,
		"the plan keeps a capsule radius from every solid")
	_check(_inside_ground(path), "every point of the plan is on the ground")
	_check(_no_repeats(path), "no two consecutive points of the plan are the same")
	_queue_entity_clear(unit)

	var near_face: Node3D = _bare_unit_in_lab(_lab, ORIGIN)
	_check(_lab.commands.submit(MoveCommand.new(BEHIND_WALL_NEAR_FACE, REPLACE), [near_face]) == 1,
		"a point 0.15 m from the walkable area is accepted")
	var near_path: PackedVector3Array = _planned(near_face)[0]
	_check(near_path[-1].x >= 13.7 and NavGeo.path_clearance(near_path, _rects) >= NavigationProfile.CAPSULE_RADIUS,
		"the near point ends on the walkable side and the wall is not cut (ends at x %.2f)" % near_path[-1].x)
	_queue_entity_clear(near_face)

	# M04.3 (changed): an in-map blocked point is adjusted to the nearest point the unit can
	# reach, not rejected. The analytic cases are in _test_reachable_lab().
	var face: Node3D = _bare_unit_in_lab(_lab, ORIGIN)
	_check(_lab.commands.submit(MoveCommand.new(WALL_FACE, REPLACE), [face]) == 1,
		"a point on the wall face is adjusted and accepted (M04.3)")
	_check(_near_xz_within(_planned(face)[0][-1], WALL_FACE_WALKABLE, RASTER_TOLERANCE),
		"the wall face goes to the walkable point beside it (%s)" % _planned(face)[0][-1])
	_check(_lab.commands.submit(MoveCommand.new(IN_SHED, REPLACE), [face]) == 1,
		"a point inside the shed is adjusted and accepted (M04.3)")
	_check(_near_either_xz(_planned(face)[0][-1], SHED_NORTH_FACE, SHED_SOUTH_FACE, RASTER_TOLERANCE),
		"the shed centre goes to one of its two nearest faces (%s)" % _planned(face)[0][-1])
	_free_entity(face)
	_check(_lab.commands.submit(MoveCommand.new(Vector3(NAN, 0, 0), REPLACE), [unit]) == 0,
		"a NaN destination is rejected before planning")
	_check(_lab.commands.submit(MoveCommand.new(Vector3(60, 0, 0), REPLACE), [unit]) == 0,
		"a destination outside the Ground is rejected before planning")

	var inside: Node3D = _bare_unit_in_lab(_lab, IN_SHED)
	_check(_lab.commands.submit(MoveCommand.new(Vector3(0, 0, 0), REPLACE), [inside]) == 0,
		"a unit standing inside a solid cannot be sent out (its origin is off the mesh)")
	_check(_lab.commands.submit(MoveCommand.new(IN_SHED, REPLACE), [inside]) == 0,
		"a zero-length order from inside a solid is not a success")

	var stay: Node3D = _bare_unit_in_lab(_lab, Vector3(0, 0, 0))
	_check(_lab.commands.submit(MoveCommand.new(Vector3(0, 0, 0), REPLACE), [stay]) == 1,
		"a zero-length order on the mesh is accepted")
	_check(_planned(stay)[0].size() == 1 and not _queue_of(stay).is_idle(),
		"it has one point, and arrives at the next advance, not inside submit")
	_queue_entity_clear(stay)

	for entity: Node3D in [unit, near_face, inside, stay]:
		_free_entity(entity)


## Rejected orders leave active orders, progress and markers untouched. Only requests that are
## not finite or lie outside the ground are refused here. A blocked point inside the map is
## adjusted now (M04.3), so it is no longer a rejection.
func _test_rejections_keep_orders() -> void:
	var unit := _bare_unit_in_lab(_lab, ORIGIN)
	_lab.commands.submit(MoveCommand.new(BEHIND_WALL, REPLACE), [unit])
	var before: Array[PackedVector3Array] = _planned(unit)
	var end_before: Vector3 = unit.global_position
	var queries_before: int = _lab.planner.get_query_count()
	_check(_lab.commands.submit(MoveCommand.new(Vector3(NAN, 0, 6), REPLACE), [unit]) == 0,
		"a NaN replacement is rejected")
	_check(_lab.commands.submit(MoveCommand.new(Vector3(NAN, 0, 6), APPEND), [unit]) == 0,
		"a NaN append is rejected")
	_check(_lab.commands.submit(MoveCommand.new(Vector3(60, 0, 6), REPLACE), [unit]) == 0,
		"an outside replacement is rejected")
	_check(_lab.commands.submit(MoveCommand.new(Vector3(60, 0, 6), APPEND), [unit]) == 0,
		"an outside append is rejected")
	_check(_planned(unit) == before, "the rejected orders leave the valid route unchanged")
	_check(unit.global_position == end_before, "and the unit has not moved")
	_check(_lab.planner.get_query_count() == queries_before, "rejected before planning: no path query")
	_queue_entity_clear(unit)
	_free_entity(unit)


## Shift waypoints A, B, C on alternating sides of the wall: each planned from the end of the
## one before, three completions, none for corners, no end teleport at ×5 with F3 changes.
func _test_chain_of_shift_waypoints() -> void:
	var unit: Node3D = _bare_unit_in_lab(_lab, ORIGIN, _shared_settings)
	var queue: OrderQueue = _queue_of(unit)
	_shared_settings.reset()
	_shared_settings.cycle_move_speed()
	_shared_settings.cycle_move_speed()
	_shared_settings.cycle_move_speed()
	_check(_shared_settings.get_move_speed_multiplier() == 5.0, "the chain starts at x5")
	_lab.commands.submit(MoveCommand.new(BEHIND_WALL, REPLACE), [unit])
	_lab.commands.submit(MoveCommand.new(WEST_OF_WALL, APPEND), [unit])
	_lab.commands.submit(MoveCommand.new(EAST_OF_WALL, APPEND), [unit])
	var paths: Array[PackedVector3Array] = _planned(unit)
	_check(paths.size() == 3, "three orders are queued")
	_check(_near_xz(paths[0][0], ORIGIN), "order A starts at the unit")
	_check(_near_xz(paths[1][0], paths[0][-1]), "order B starts where A ends")
	_check(_near_xz(paths[2][0], paths[1][-1]), "order C starts where B ends")

	var combined := PackedVector3Array(paths[0])
	for index: int in range(1, 3):
		for point: Vector3 in paths[index].slice(1):
			combined.append(point)
	var lengths: Array[float] = []
	for path: PackedVector3Array in paths:
		lengths.append(NavGeo.path_length(path))

	# Model: each order walks its own path; the rest of a step is not carried into the next
	# order (one completion per step, as the queue promises).
	var order: int = 0
	var along: float = 0.0
	var completed_at: Array[int] = []
	var expected_completed_at: Array[int] = []
	var worst: float = 0.0
	var durations: Array[float] = [0.05, 0.013, 0.2, 0.0005, 0.12, 0.05, 0.3]
	var step: int = 0
	var most_per_step: int = 0
	while order < 3 and step < 5000:
		if step == 12:
			_shared_settings.cycle_move_speed() # x5 -> x1 while walking
		if step == 40:
			_shared_settings.cycle_move_speed() # x1 -> x2 while walking
		var seconds: float = durations[step % durations.size()]
		var budget: float = unit.get_node("Mover").get_effective_speed() * seconds
		var before_count: int = queue.get_order_count()
		queue.mover.advance(seconds)
		var completed_now: int = before_count - queue.get_order_count()
		most_per_step = maxi(most_per_step, completed_now)
		if completed_now == 1:
			completed_at.append(step)
		along += budget
		if along >= lengths[order] - 0.000001:
			expected_completed_at.append(step)
			along = 0.0
			order += 1
		var model_point: Vector3 = _arc_point(paths[mini(order, 2)], along) if order < 3 else paths[2][-1]
		worst = maxf(worst, NavGeo.xz(unit.global_position).distance_to(NavGeo.xz(model_point)))
		step += 1

	_check(most_per_step <= 1, "at most one completion in any step (most seen: %d)" % most_per_step)
	_check(order == 3 and queue.is_idle(), "all three orders done after %d steps" % step)
	_check(completed_at == expected_completed_at and completed_at.size() == 3,
		"three completions, at the steps the geometry predicts (%s)" % [completed_at])
	_check(worst <= POSITION_TOLERANCE,
		"every step lands on the planned geometry, no teleport (worst %.5f m)" % worst)
	_check(_near_xz(unit.global_position, EAST_OF_WALL), "the unit ends at C")
	_check(_polyline_gap(unit.global_position, combined) <= POSITION_TOLERANCE, "it ends on the combined plan")
	_shared_settings.reset()
	_free_entity(unit)


## The M04.1 gates through the real planner, queue and mover, at x5. The wide gate is crossed
## directly; the narrow gate needs a detour. Every step is checked against the obstacles: the
## piece of the plan walked in that step keeps a capsule radius from every solid, and the unit
## stays on the plan (no chord across a bend).
func _test_gates_at_five_times_speed() -> void:
	var settings := DebugSettings.new()
	settings.cycle_move_speed()
	settings.cycle_move_speed()
	settings.cycle_move_speed()
	_check(settings.get_move_speed_multiplier() == 5.0, "the gate walk runs at x5")

	var wide: PackedVector3Array = _walk_checked(
		Vector3(-36, 0, -33), Vector3(-36, 0, -27), settings, "wide gate")
	_check(not wide.is_empty() and NavGeo.path_length(wide) <= 6.0 * 1.1,
		"the wide gate is crossed directly, not around (%.2f m)" % NavGeo.path_length(wide))

	var narrow: PackedVector3Array = _walk_checked(
		Vector3(-12, 0, -33), Vector3(-12, 0, -27), settings, "narrow gate")
	_check(not narrow.is_empty() and NavGeo.path_length(narrow) > 6.0 + 6.0 and narrow.size() > 2,
		"the narrow gate needs a detour around the fence (%.2f m, %d points)" % [
			NavGeo.path_length(narrow), narrow.size()])
	settings.reset()


## One order from `start` to `target`, walked step by step at the speed of `settings`.
## Returns the planned path (empty if the planner refused it).
func _walk_checked(start: Vector3, target: Vector3, settings: DebugSettings, label: String) -> PackedVector3Array:
	var unit: Node3D = _bare_unit_in_lab(_lab, start, settings)
	var queue: OrderQueue = _queue_of(unit)
	var mover: Mover = queue.mover
	if _lab.commands.submit(MoveCommand.new(target, REPLACE), [unit]) != 1:
		_check(false, "%s: the planner accepts the order" % label)
		_free_entity(unit)
		return PackedVector3Array()
	var path: PackedVector3Array = _planned(unit)[0]
	var total: float = NavGeo.path_length(path)
	var speed: float = mover.get_effective_speed()
	_check(_path_clear(path), "%s: the plan keeps a capsule radius from every solid" % label)

	var along: float = 0.0
	var worst_clearance: float = INF
	var worst_plan_gap: float = 0.0
	var steps: int = 0
	while not queue.is_idle() and steps < 2000:
		mover.advance(STEP)
		steps += 1
		var next: float = minf(along + speed * STEP, total)
		# The piece of the plan walked in this step, bends included: the only ground travelled.
		var piece: PackedVector3Array = _sub_polyline(path, along, next)
		if piece.size() > 1:
			worst_clearance = minf(worst_clearance, NavGeo.path_clearance(piece, _rects))
		worst_plan_gap = maxf(worst_plan_gap, _polyline_gap(unit.global_position, path))
		along = next
	_check(queue.is_idle() and _near_xz(unit.global_position, target),
		"%s: arrives at the target after %d steps" % [label, steps])
	_check(worst_clearance >= NavigationProfile.CAPSULE_RADIUS,
		"%s at x5: every travelled piece keeps a capsule radius from the obstacles (worst %.3f m)" % [
			label, worst_clearance])
	_check(worst_plan_gap <= POSITION_TOLERANCE,
		"%s at x5: the unit never leaves the plan (worst %.5f m)" % [label, worst_plan_gap])
	_check(_inside_map_bounds(path), "%s: every point of the plan is on the map" % label)
	_free_entity(unit)
	return path


func _path_clear(path: PackedVector3Array) -> bool:
	return NavGeo.path_clearance(path, _rects) >= NavigationProfile.CAPSULE_RADIUS


## The polyline from arc length `from_arc` to `to_arc`: its own end points and every corner
## of the path between them.
func _sub_polyline(path: PackedVector3Array, from_arc: float, to_arc: float) -> PackedVector3Array:
	var piece := PackedVector3Array([_arc_point(path, from_arc)])
	var walked: float = 0.0
	for index: int in range(1, path.size()):
		walked += NavGeo.xz(path[index - 1]).distance_to(NavGeo.xz(path[index]))
		if walked > from_arc and walked < to_arc:
			piece.append(path[index])
	piece.append(_arc_point(path, to_arc))
	return piece


func _inside_map_bounds(path: PackedVector3Array) -> bool:
	var bounds: AABB = _lab.ground.get_bounds()
	for point: Vector3 in path:
		if not (point.x >= bounds.position.x and point.x <= bounds.end.x \
				and point.z >= bounds.position.z and point.z <= bounds.end.z):
			return false
	return true


## Replacement after a bend, idle appends, 200 repeated endpoints, very short legs and a
## reversal, all through the dispatcher. Old orders never announce a completion when they
## are replaced; every appended leg completes once.
func _test_replacement_and_short_legs() -> void:
	var unit: Node3D = _bare_unit_in_lab(_lab, ORIGIN)
	var queue: OrderQueue = _queue_of(unit)
	var mover: Mover = queue.mover
	var completions: Array[int] = [0]
	queue.order_completed.connect(func(_order: MoveCommand) -> void: completions[0] += 1)

	_lab.commands.submit(MoveCommand.new(BEHIND_WALL, REPLACE), [unit])
	for index: int in 30:
		mover.advance(STEP) # 4.5 m at x1: past the first bend of the detour
	var replaced_at: Vector3 = unit.global_position
	_check(_polyline_gap(replaced_at, _planned(unit)[0]) <= POSITION_TOLERANCE and replaced_at != ORIGIN,
		"the unit is walking the detour when it is replaced")
	_check(_lab.commands.submit(MoveCommand.new(Vector3(-6, 0, 6), REPLACE), [unit]) == 1,
		"a replacement mid-turn is accepted")
	_check(_near_xz(_planned(unit)[0][0], replaced_at), "the new route starts where the unit stands")
	_check(completions[0] == 0, "replacing mid-turn announces no completion for the old order")
	_run_until_idle(queue, mover)
	_check(completions[0] == 1 and _near_xz(unit.global_position, Vector3(-6, 0, 6)),
		"the replacement completes once, at its own end")

	_check(_lab.commands.submit(MoveCommand.new(Vector3(-5.98, 0, 6), APPEND), [unit]) == 1,
		"an idle append is accepted")
	_check(not queue.is_idle() and _near_xz(_planned(unit)[0][0], Vector3(-6, 0, 6)),
		"an idle append starts at once, from where the unit stands")
	_run_until_idle(queue, mover)
	completions[0] = 0
	for index: int in 50:
		var leg := Vector3(-6 + 0.02 * (index + 1), 0, 6)
		_lab.commands.submit(MoveCommand.new(leg, APPEND), [unit])
	_check(queue.get_order_count() == 50, "fifty legs 2 cm apart are queued")
	var steps: int = _run_until_idle(queue, mover)
	_check(completions[0] == 50 and _near_xz(unit.global_position, Vector3(-5.0, 0, 6)),
		"very short legs each complete once, in order (%d steps)" % steps)

	for index: int in 200:
		_lab.commands.submit(MoveCommand.new(Vector3(-5.0, 0, 6), APPEND), [unit])
	completions[0] = 0
	steps = _run_until_idle(queue, mover)
	_check(completions[0] == 200 and steps >= 200,
		"200 repeated endpoints: one completion per step, none in one step (%d steps)" % steps)

	_lab.commands.submit(MoveCommand.new(Vector3(0, 0, -2), APPEND), [unit])
	_lab.commands.submit(MoveCommand.new(Vector3(-6, 0, 6), APPEND), [unit])
	completions[0] = 0
	_run_until_idle(queue, mover)
	_check(completions[0] == 2 and _near_xz(unit.global_position, Vector3(-6, 0, 6)),
		"a reversal: out and back, two completions, back at the start")
	_free_entity(unit)


## Advances one step at a time until the queue is idle (bounded). Returns the steps taken.
func _run_until_idle(queue: OrderQueue, mover: Mover) -> int:
	var steps: int = 0
	while not queue.is_idle() and steps < 5000:
		mover.advance(STEP)
		steps += 1
	return steps


## Two units approaching one point from opposite sides: independent progress, and a stop
## for one of them leaves the other to arrive.
func _test_two_recipients_from_opposite_sides() -> void:
	var target: Vector3 = Vector3(0, 0, -15)
	var north: Node3D = _bare_unit_in_lab(_lab, Vector3(-2, 0, -20))
	var south: Node3D = _bare_unit_in_lab(_lab, Vector3(2, 0, -10))
	var before: int = _lab.planner.get_query_count()
	_check(_lab.commands.submit(MoveCommand.new(target, REPLACE), [north, south]) == 2,
		"both units take the order")
	_check(_lab.planner.get_query_count() == before + 2, "one plan per recipient")
	_check(_planned(north)[0][0] != _planned(south)[0][0], "each unit has its own path from where it stands")
	for index: int in 6:
		north.get_node("Mover").advance(STEP)
		south.get_node("Mover").advance(STEP)
	var stopped_at: Vector3 = north.global_position
	_queue_of(north).cancel_orders()
	for index: int in 200:
		south.get_node("Mover").advance(STEP)
	_check(north.global_position == stopped_at and _queue_of(north).is_idle(), "the stopped unit stays where it stopped")
	_check(_near_xz(south.global_position, target) and _queue_of(south).is_idle(),
		"the other unit arrives at the target")
	_free_entity(north)
	_free_entity(south)


## A removed unit mid-leg: the dispatcher skips it, the others get the order.
func _test_removal_mid_leg() -> void:
	var gone: Node3D = _bare_unit_in_lab(_lab, ORIGIN)
	var other: Node3D = _bare_unit_in_lab(_lab, Vector3(-3, 0, -6))
	_lab.commands.submit(MoveCommand.new(BEHIND_WALL_NEAR_FACE, REPLACE), [gone])
	gone.get_node("Mover").advance(STEP)
	gone.free()
	# A freed unit cannot be put into a typed recipient list, so the list holds only the
	# living one. The removed unit's own mover never reports an arrival.
	_check(_lab.commands.submit(MoveCommand.new(Vector3(-8, 0, -6), REPLACE), [other]) == 1,
		"after a unit is removed mid-leg, the others still take orders")
	_free_entity(other)


## The real input path: select a unit, right-click behind the wall, and walk the real frames.
## Every frame's position must lie on the planned path, and it must arrive exactly at its end.
func _test_detour_through_input() -> void:
	var unit: Node3D = _unit(3)
	_click(_at(3))
	await _frame()
	_check_selected([3], "unit 3 is selected by a real click")
	var target_screen: Vector2 = _screen(BEHIND_WALL)
	_check(root.get_visible_rect().has_point(target_screen),
		"the target behind the wall is on screen (%s)" % target_screen)
	var markers_before: int = _lab.main.get_node("MoveConfirmation").get_child_count()
	_right_click(target_screen)
	await _frame()
	_check(_is_moving(3), "the real right click gives the order")
	_check(_lab.main.get_node("MoveConfirmation").get_child_count() == markers_before + 1,
		"one marker is shown for the accepted order")
	var path: PackedVector3Array = _planned(unit)[0]
	_check(NavGeo.path_clearance(path, _rects) >= NavigationProfile.CAPSULE_RADIUS,
		"the real order's path keeps a capsule radius from every solid")
	_print_example(path)

	var queries: int = _lab.planner.get_query_count()
	var frames: int = 0
	var worst_gap: float = 0.0
	while _is_moving(3) and frames < MOVE_FRAMES:
		await _frame_once()
		frames += 1
		worst_gap = maxf(worst_gap, _polyline_gap(unit.global_position, path))
	print("NOTE: the real detour behind the wall took %d frames for a %.2f m plan" % [
		frames, NavGeo.path_length(path)])
	_check(not _is_moving(3), "the unit arrives within %d frames (took %d)" % [MOVE_FRAMES, frames])
	_check(worst_gap <= POSITION_TOLERANCE, "every frame lies on the planned path (worst %.5f m)" % worst_gap)
	_check(unit.global_position == path[-1] or _near_xz(unit.global_position, BEHIND_WALL),
		"it arrives at the requested point behind the wall")
	_check(_lab.planner.get_query_count() == queries, "walking the real frames queries no path")
	_click(_empty_ground())
	await _frame()
	_check_selected([], "an empty click clears the selection")


## Stop (X) in the middle of a real route, and deselecting, never stops a walking unit.
func _test_stop_and_deselection_in_motion() -> void:
	_lab.commands.submit(MoveCommand.new(Vector3(-8, 0, -6), REPLACE), [_unit(5)])
	_click(_at(5))
	await _frame()
	_lab.commands.submit(MoveCommand.new(Vector3(-12, 0, -6), APPEND), [_unit(5)])
	await _frame()
	var seen: Vector3 = _unit(5).global_position
	_click(_empty_ground())
	for index: int in 30:
		await _frame_once()
	_check(_is_moving(5) and _unit(5).global_position.distance_to(seen) > 0.01,
		"deselecting does not stop a walking unit")
	_click(_at(5))
	await _frame()
	_key(KEY_X)
	await _frame()
	var stopped: Vector3 = _unit(5).global_position
	_check(not _is_moving(5) and _queue(5).is_idle(), "X stops the unit and drops its orders")
	for index: int in 30:
		await _frame_once()
	_check(_unit(5).global_position == stopped, "it stays where it stopped")
	_click(_empty_ground())
	await _frame()


## Late spawns use the same dispatcher and planner; a unit without visuals moves too.
func _test_late_spawn_and_visual_free() -> void:
	var spawned: Node3D = (load(UNIT_PATH) as PackedScene).instantiate() as Node3D
	spawned.name = "Unit_Late"
	spawned.position = Vector3(0, 0, -6)
	_main.get_node("Units").add_child(spawned)
	await _frame()
	_check(_lab.commands.submit(MoveCommand.new(Vector3(-10, 0, -6), REPLACE), [spawned]) == 1,
		"a unit spawned after the lab loaded takes orders")
	_queue_entity_clear(spawned)
	spawned.get_parent().remove_child(spawned)
	spawned.free()

	var bare: Node3D = _bare_unit_in_lab(_lab, Vector3(0, 0, -6))
	_check(bare.get_child_count() == 2 and bare.get_node_or_null("Body") == null,
		"a unit without visuals is only a Mover and an OrderQueue")
	_check(_lab.commands.submit(MoveCommand.new(Vector3(-10, 0, -6), REPLACE), [bare]) == 1,
		"a visual-free unit takes orders through the same dispatcher")
	for index: int in 3:
		await _frame_once()
	_check(bare.global_position.x < 0.0, "and it walks without any camera, selection or visuals")
	_free_entity(bare)


## Stop works while the map is unavailable; moves are refused and the orders are kept.
func _test_stop_while_navigation_is_unavailable() -> void:
	var unit: Node3D = _bare_unit_in_lab(_lab, ORIGIN)
	_lab.commands.submit(MoveCommand.new(BEHIND_WALL_NEAR_FACE, REPLACE), [unit])
	var kept: Array[PackedVector3Array] = _planned(unit)
	_lab.region.enabled = false
	_check(not _lab.provider.is_ready(), "the region is disabled, so the map is unavailable")
	_check(_lab.commands.submit(MoveCommand.new(BEHIND_WALL, APPEND), [unit]) == 0,
		"while the map is unavailable, a move is refused")
	_check(_lab.commands.submit(MoveCommand.new(COURTYARD_CLICK, REPLACE), [unit]) == 0,
		"while the map is unavailable, a blocked click is refused too (no adjustment without a map)")
	_check(_planned(unit) == kept, "and the existing plan is kept")
	_check(_lab.commands.submit(StopCommand.new(), [unit]) == 1 and _queue_of(unit).is_idle(),
		"stop still works while the map is unavailable")
	_lab.region.enabled = true
	_check(await _lab.provider.wait_until_ready(SYNC_FRAMES), "the map is usable again after re-enabling")
	_free_entity(unit)


## Path queries: one per recipient per move, none while idle, none while walking.
func _test_query_count() -> void:
	var unit: Node3D = _bare_unit_in_lab(_lab, ORIGIN)
	var before: int = _lab.planner.get_query_count()
	_lab.commands.submit(MoveCommand.new(Vector3(-4, 0, 6), REPLACE), [unit])
	_check(_lab.planner.get_query_count() == before + 1, "one path query for one recipient")
	var idle_count: int = _lab.planner.get_query_count()
	for index: int in 50:
		unit.get_node("Mover").advance(STEP)
	_check(_lab.planner.get_query_count() == idle_count, "walking queries no path")
	_free_entity(unit)


# --- M04.3: nearest reachable destinations (lab, analytic expectations) ---

## Each in-map blocked click resolves to the nearest walkable point this unit can reach. The
## expectations are the footprints offset by the erosion; the tolerance is one navigation cell.
func _test_reachable_lab() -> void:
	var outside: Node3D = _bare_unit_in_lab(_lab, ORIGIN)
	var searches: int = _lab.planner.get_search_count()
	var queries: int = _lab.planner.get_query_count()
	_check(_lab.commands.submit(MoveCommand.new(COURTYARD_CLICK, REPLACE), [outside]) == 1,
		"a click inside the closed courtyard is accepted from outside")
	var end: Vector3 = _planned(outside)[0][-1]
	_check(_near_xz_within(end, COURTYARD_EAST_FACE, RASTER_TOLERANCE),
		"from outside it goes to the east face of the courtyard (%s)" % end)
	var exterior: Array[Vector3] = [COURTYARD_EAST_FACE, Vector3(-19, 0, 6.25), Vector3(-19, 0, 23.75),
		Vector3(-31.75, 0, 15)]
	var nearest_exterior: Vector3 = _nearest_xz(COURTYARD_CLICK, exterior)
	_check(_near_xz_within(end, nearest_exterior, RASTER_TOLERANCE),
		"that is the nearest outside point of the eroded walls (analytic %s)" % nearest_exterior)
	_check(absf(_xz_gap(end, COURTYARD_CLICK) - 4.75) <= RASTER_TOLERANCE,
		"the distance from the click is 4.75 m within one cell (%.2f m)" % _xz_gap(end, COURTYARD_CLICK))
	_check(_lab.planner.get_search_count() == searches + 1,
		"the blocked click needed the nearest-point search, once")
	_fixture_row("Courtyard click, from outside", COURTYARD_CLICK, ORIGIN, end, "ADJUSTED",
		_lab.planner.get_query_count() - queries)
	_check(_lab.planner.get_query_count() - queries > 1,
		"the closest walkable points inside the courtyard were checked and refused (%d queries)" % (
			_lab.planner.get_query_count() - queries))
	_free_entity(outside)

	# From inside the closed courtyard: the courtyard itself is reachable, the outside is not.
	var inside: Node3D = _bare_unit_in_lab(_lab, INSIDE_COURTYARD)
	searches = _lab.planner.get_search_count()
	_check(_lab.commands.submit(MoveCommand.new(COURTYARD_CLICK, REPLACE), [inside]) == 1,
		"a click inside the courtyard, from inside, is accepted")
	_check(_near_xz_within(_planned(inside)[0][-1], COURTYARD_CLICK, EXACT_EPSILON),
		"a reachable point inside is reached exactly")
	_check(_lab.planner.get_search_count() == searches, "an exact leg needs no nearest-point search")
	_fixture_row("Courtyard click, from inside", COURTYARD_CLICK, INSIDE_COURTYARD, COURTYARD_CLICK,
		"EXACT", 1)
	_check(_lab.commands.submit(MoveCommand.new(COURTYARD_EXIT_CLICK, REPLACE), [inside]) == 1,
		"a click outside the courtyard, from inside, is accepted")
	end = _planned(inside)[0][-1]
	_check(_near_xz_within(end, COURTYARD_EAST_INSIDE, RASTER_TOLERANCE)
		and end.x < -15.0, "from inside it goes to the inner east wall, not through it (%s)" % end)
	_free_entity(inside)

	# Shed centre: two faces are equally near (3.75 m). The result is one of them, by the tie rule.
	var shed: Node3D = _bare_unit_in_lab(_lab, ORIGIN)
	var shed_queries: int = _lab.planner.get_query_count()
	_check(_lab.commands.submit(MoveCommand.new(SHED_CENTRE, REPLACE), [shed]) == 1,
		"the centre of the solid shed is accepted")
	end = _planned(shed)[0][-1]
	_check(_near_either_xz(end, SHED_NORTH_FACE, SHED_SOUTH_FACE, RASTER_TOLERANCE),
		"the shed centre goes to one of its two nearest faces (%s)" % end)
	_check(absf(_xz_gap(end, SHED_CENTRE) - 3.75) <= RASTER_TOLERANCE,
		"that face is 3.75 m from the centre within one cell (%.2f m)" % _xz_gap(end, SHED_CENTRE))
	_fixture_row("Shed centre", SHED_CENTRE, ORIGIN, end, "ADJUSTED", _lab.planner.get_query_count() - shed_queries)
	_free_entity(shed)

	# Off-centre footprint point: one nearest face (the west one, 1.75 m away).
	var off: Node3D = _bare_unit_in_lab(_lab, ORIGIN)
	var off_queries: int = _lab.planner.get_query_count()
	_check(_lab.commands.submit(MoveCommand.new(SHED_OFF_CENTRE, REPLACE), [off]) == 1,
		"a point inside the shed, off its centre, is accepted")
	end = _planned(off)[0][-1]
	_check(_near_xz_within(end, SHED_WEST_FACE, RASTER_TOLERANCE),
		"off-centre, it goes to the west face, the nearest one (%s)" % end)
	_fixture_row("Shed, off centre", SHED_OFF_CENTRE, ORIGIN, end, "ADJUSTED",
		_lab.planner.get_query_count() - off_queries)
	_free_entity(off)

	# A click in the middle of the long (thin, 2 m) wall: both faces are 1.75 m away. The tie goes to
	# the smaller X, the west face, which the unit reaches directly from the origin.
	var middle: Node3D = _bare_unit_in_lab(_lab, ORIGIN)
	var middle_before: int = _lab.planner.get_query_count()
	_check(_lab.commands.submit(MoveCommand.new(WALL_CENTRE, REPLACE), [middle]) == 1,
		"a click in the middle of the thin wall is accepted")
	end = _planned(middle)[0][-1]
	_check(_near_xz_within(end, WALL_WEST_FACE, RASTER_TOLERANCE),
		"the wall's two faces tie at 1.75 m: the smaller X, the west face (%s)" % end)
	_fixture_row("Thin wall, middle", WALL_CENTRE, ORIGIN, end, "ADJUSTED",
		_lab.planner.get_query_count() - middle_before)
	# Walked to the end in bounded steps, on its path, clear of the wall, arriving once.
	var middle_queue: OrderQueue = _queue_of(middle)
	var middle_path: PackedVector3Array = _planned(middle)[0]
	var arrivals: Array[int] = [0]
	middle_queue.order_completed.connect(func(_order: MoveCommand) -> void: arrivals[0] += 1)
	var walk_steps: int = _run_until_idle(middle_queue, middle_queue.mover)
	_check(walk_steps < 5000 and arrivals[0] == 1, "the leg ends in bounded steps, with one completion (%d steps)" % walk_steps)
	_check(_near_xz_within(middle.global_position, end, POSITION_TOLERANCE) and _path_clear(middle_path),
		"the unit stops at the chosen point, and its path keeps clear of the wall")
	_free_entity(middle)

	# The wall face (0.15 m inside the wall, 0.75 m from walkable): the walkable point beside it.
	var face: Node3D = _bare_unit_in_lab(_lab, ORIGIN)
	_check(_lab.commands.submit(MoveCommand.new(WALL_FACE, REPLACE), [face]) == 1,
		"a point on the long wall's face is accepted")
	end = _planned(face)[0][-1]
	_check(_near_xz_within(end, WALL_FACE_WALKABLE, RASTER_TOLERANCE),
		"the face goes to the walkable side of the wall (%s)" % end)
	_free_entity(face)

	# Map edge: the in-bounds margin is eroded like a wall; outside the ground nothing is queried.
	var edge: Node3D = _bare_unit_in_lab(_lab, ORIGIN)
	var edge_before: int = _lab.planner.get_query_count()
	_check(_lab.commands.submit(MoveCommand.new(MAP_EDGE_CLICK, REPLACE), [edge]) == 1,
		"a click on the map edge margin is accepted")
	end = _planned(edge)[0][-1]
	_check(_near_xz_within(end, MAP_EDGE_WALKABLE, RASTER_TOLERANCE),
		"it goes to the walkable point 0.75 m inside the edge (%s)" % end)
	_fixture_row("Map edge margin", MAP_EDGE_CLICK, ORIGIN, end, "ADJUSTED",
		_lab.planner.get_query_count() - edge_before)
	var edge_queries: int = _lab.planner.get_query_count()
	_check(_lab.commands.submit(MoveCommand.new(Vector3(50.5, 0, 0), REPLACE), [edge]) == 0,
		"a point just outside the map is rejected")
	_check(_lab.planner.get_query_count() == edge_queries, "and nothing is queried for it")
	_check(_planned(edge)[0][-1] == end, "the unit keeps its previous route")
	_free_entity(edge)

	# Height: every point of every path lies on the ground surface, the endpoint included.
	var surface: float = _lab.ground.get_bounds().end.y
	var heights_ok: bool = true
	var sample: PackedVector3Array = _lab.planner.plan(ORIGIN, COURTYARD_CLICK).get_path()
	for point: Vector3 in sample:
		heights_ok = heights_ok and absf(point.y - surface) <= 0.000001
	_check(not sample.is_empty() and heights_ok,
		"every point of a resolved path is at the ground surface height")
	var reached_again: LegResult = _lab.planner.plan(ORIGIN, COURTYARD_CLICK)
	_check(reached_again.get_outcome() == LegResult.Outcome.ADJUSTED,
		"the same click from the same origin gives the same outcome again")
	_check(_near_xz_within(reached_again.get_effective_point(), COURTYARD_EAST_FACE, RASTER_TOLERANCE),
		"and the same point (repeatable): %s" % reached_again.get_effective_point())


## One click, several units: each resolves it from its own origin, one marker at the nearest
## effective point, one candidate list for the group, and each unit keeps its own endpoint.
func _test_group_marker_and_endpoints() -> void:
	# A click no other test used, so its candidate list is built here, once.
	var click := Vector3(-19.5, 0, 15)
	var inside: Node3D = _bare_unit_in_lab(_lab, INSIDE_COURTYARD)
	var outside_a: Node3D = _bare_unit_in_lab(_lab, ORIGIN)
	var outside_b: Node3D = _bare_unit_in_lab(_lab, Vector3(-4, 0, -6))
	var markers: Array[Vector3] = []
	var listener := func(_command: MoveCommand, point: Vector3) -> void: markers.append(point)
	var confirmation: Node = _lab.main.get_node("MoveConfirmation")
	var markers_before: int = confirmation.get_child_count()
	_lab.commands.move_accepted.connect(listener)
	var builds: int = _lab.planner.get_build_count()
	var queries: int = _lab.planner.get_query_count()
	var accepted: int = _lab.commands.submit(MoveCommand.new(click, REPLACE),
		[inside, outside_a, outside_b])
	_lab.commands.move_accepted.disconnect(listener)
	var group_queries: int = _lab.planner.get_query_count() - queries

	_check(accepted == 3, "a mixed group of three takes the click (%d)" % accepted)
	_check(markers.size() == 1, "one group acceptance gives one marker point (%d)" % markers.size())
	_check(confirmation.get_child_count() == markers_before + 1, "and one marker is shown")
	_check(markers.size() == 1 and _near_xz_within(markers[0], click, EXACT_EPSILON),
		"the marker is at the endpoint nearest the click: the inside unit's (%s)" % [markers])
	var end_inside: Vector3 = _planned(inside)[0][-1]
	var end_a: Vector3 = _planned(outside_a)[0][-1]
	var end_b: Vector3 = _planned(outside_b)[0][-1]
	_check(_near_xz_within(end_inside, click, EXACT_EPSILON),
		"the inside unit arrives at the click")
	_check(_near_xz_within(end_a, COURTYARD_EAST_FACE, RASTER_TOLERANCE)
		and _near_xz_within(end_b, COURTYARD_EAST_FACE, RASTER_TOLERANCE),
		"both outside units arrive at the courtyard's east face, each from its own origin")
	_check(_xz_gap(end_inside, end_a) > 4.0, "so the arrival points are separate (%.2f m apart)" % _xz_gap(end_inside, end_a))
	_check(_lab.planner.get_build_count() == builds + 1,
		"the candidate list was built once for the group, not per unit (%d builds)" % (
			_lab.planner.get_build_count() - builds))
	_fixture_row("Group: inside unit", click, INSIDE_COURTYARD, end_inside, "EXACT", "in group")
	_fixture_row("Group: outside unit A", click, ORIGIN, end_a, "ADJUSTED", "in group")
	_fixture_row("Group: outside unit B", click, Vector3(-4, 0, -6), end_b, "ADJUSTED", "in group")
	_fixture_row("Group total (3 units, 1 click)", click, ORIGIN,
		markers[0] if markers.size() == 1 else click, "one marker", group_queries)
	_free_entity(inside)
	_free_entity(outside_a)
	_free_entity(outside_b)


## The M04.3 flow: an adjusted waypoint, then an exact Shift waypoint from the corrected endpoint,
## then X during the first detour. No later order starts, and no completion is announced.
func _test_adjusted_waypoint_then_stop() -> void:
	var unit: Node3D = _bare_unit_in_lab(_lab, ORIGIN)
	var queue: OrderQueue = _queue_of(unit)
	var mover: Mover = queue.mover
	var completions: Array[int] = [0]
	queue.order_completed.connect(func(_order: MoveCommand) -> void: completions[0] += 1)

	_check(_lab.commands.submit(MoveCommand.new(COURTYARD_CLICK, REPLACE), [unit]) == 1,
		"the first order, into the courtyard, is adjusted and accepted")
	var corrected: Vector3 = _planned(unit)[0][-1]
	var after: Vector3 = Vector3(-10, 0, 15)
	_check(_lab.commands.submit(MoveCommand.new(after, APPEND), [unit]) == 1,
		"a Shift waypoint after the corrected point is accepted")
	_check(_planned(unit).size() == 2 and _near_xz_within(_planned(unit)[1][0], corrected, EXACT_EPSILON),
		"the Shift order starts at the corrected endpoint, not at the requested click")
	_check(_near_xz_within(_planned(unit)[1][-1], after, EXACT_EPSILON),
		"and it ends exactly at its own point (%s)" % _planned(unit)[1][-1])
	var first_path: PackedVector3Array = _planned(unit)[0]

	# Walk into the first detour (bounded), staying on its path and clear of the solids.
	var walked: Vector3 = unit.global_position
	var steps: int = 0
	var worst_gap: float = 0.0
	while steps < 40:
		mover.advance(STEP)
		steps += 1
		worst_gap = maxf(worst_gap, _polyline_gap(unit.global_position, first_path))
	_check(worst_gap <= POSITION_TOLERANCE and completions[0] == 0 and queue.get_order_count() == 2,
		"still walking the first order, on its path (worst %.5f m)" % worst_gap)
	_check(_path_clear(first_path), "the first order's path keeps a capsule radius from every solid")
	_check(unit.global_position.distance_to(walked) > 0.5, "and the unit has moved")

	_check(_lab.commands.submit(StopCommand.new(), [unit]) == 1, "X is accepted during the first detour")
	var stopped: Vector3 = unit.global_position
	_check(queue.is_idle() and not mover.is_moving(), "X drops every order, the Shift one included")
	for index: int in 30:
		mover.advance(STEP)
	_check(unit.global_position == stopped and completions[0] == 0,
		"the unit stays where X stopped it, with no later order and no completion")
	_free_entity(unit)


# --- M04.3: synthetic meshes with exact answers (no bake) ---

## Two islands A = [0, 10]^2 and B = [12.5, 20] x [0, 10], with a 2.5 m gap that has no polygon.
func _test_reachable_synthetic_islands() -> void:
	var world: Dictionary = _build_synthetic([_square(0, 0, 10, 10), _square(12.5, 0, 20, 10)])
	var ready: bool = await _synthetic_ready(world, "islands")
	if not ready:
		_close_synthetic(world)
		return
	var planner: MovePlanner = world["planner"]
	var dispatch: CommandDispatcher = world["dispatch"]
	var provider: NavigationProvider = world["provider"]
	var ground: Ground = world["ground"]
	var a := Vector3(2, 0, 5)
	var b := Vector3(15, 0, 5)
	var tolerance: float = EXACT_EPSILON
	_check_leg(planner, a, Vector3(-5, 0, 5), LegResult.Outcome.ADJUSTED, Vector3(0, 0, 5), 5.0, tolerance,
		"islands: west of A, the west edge")
	_check_leg(planner, a, Vector3(-3, 0, -4), LegResult.Outcome.ADJUSTED, Vector3(0, 0, 0), 5.0, tolerance,
		"islands: beyond a corner of A, the corner")
	_check_leg(planner, a, Vector3(10, 0, 10), LegResult.Outcome.EXACT, Vector3(10, 0, 10), 0.0, tolerance,
		"islands: the corner of A itself is exact")
	_check_leg(planner, a, Vector3(14, 0, 5), LegResult.Outcome.ADJUSTED, Vector3(10, 0, 5), 4.0, tolerance,
		"islands: inside B, from A, goes to A's edge (B is unreachable)")
	_check_leg(planner, b, Vector3(2, 0, 5), LegResult.Outcome.ADJUSTED, Vector3(12.5, 0, 5), 10.5, tolerance,
		"islands: from B, the same click goes to B's edge")
	_check_leg(planner, a, Vector3(11, 0, 5), LegResult.Outcome.ADJUSTED, Vector3(10, 0, 5), 1.0, tolerance,
		"islands: in the gap, from A, A's edge")
	_check_leg(planner, b, Vector3(11, 0, 5), LegResult.Outcome.ADJUSTED, Vector3(12.5, 0, 5), 1.5, tolerance,
		"islands: in the gap, from B, B's edge (another answer for the same click)")

	# The origin is already the nearest point: a zero-length leg, still a valid order.
	var on_edge: LegResult = _check_leg(planner, Vector3(10, 0, 5), Vector3(14, 0, 5),
		LegResult.Outcome.ADJUSTED, Vector3(10, 0, 5), 4.0, tolerance, "islands: the origin is the nearest point")
	_check(on_edge.is_accepted() and on_edge.get_path().size() == 1,
		"islands: its path is one point, so the unit arrives at the next step")

	# Invalid starts: inside the gap, and far off the mesh. Nothing is teleported.
	_check_rejected(planner, Vector3(11, 0, 5), Vector3(2, 0, 5), "islands: origin in the gap")
	_check_rejected(planner, Vector3(30, 0, 30), Vector3(2, 0, 5), "islands: origin far off the mesh")
	var queries: int = planner.get_query_count()
	_check_rejected(planner, a, Vector3(NAN, 0, 5), "islands: NaN destination")
	_check_rejected(planner, a, Vector3(5, 0, INF), "islands: infinite destination")
	_check_rejected(planner, a, Vector3(150, 0, 5), "islands: destination outside the ground")
	_check(planner.get_query_count() == queries, "non-finite and outside requests make no path query")

	# A non-empty partial path is not a proof: the server's path to B stops on A's edge.
	var partial: PackedVector3Array = NavigationServer3D.map_get_path(
		provider.get_map(), a, Vector3(14, 0, 5), true, MovePlanner.NAVIGATION_LAYERS)
	_check(not partial.is_empty() and not MovePlanner.path_reaches(partial, a, Vector3(14, 0, 5), EXACT_EPSILON),
		"islands: the server's partial path to B is not accepted as arrival (%d points)" % partial.size())

	# One click, two islands: each unit goes to its own nearest point; one marker at the nearest.
	var unit_a: Node3D = _make_bare_unit(world["viewport"], a).entity
	var unit_b: Node3D = _make_bare_unit(world["viewport"], b).entity
	var markers: Array[Vector3] = []
	var listener := func(_command: MoveCommand, point: Vector3) -> void: markers.append(point)
	dispatch.move_accepted.connect(listener)
	var builds: int = planner.get_build_count()
	_check(dispatch.submit(MoveCommand.new(Vector3(11, 0, 5), REPLACE), [unit_a, unit_b]) == 2,
		"islands: both units take the click, each from its own island")
	dispatch.move_accepted.disconnect(listener)
	_check(_near_xz_within(_planned(unit_a)[0][-1], Vector3(10, 0, 5), EXACT_EPSILON)
		and _near_xz_within(_planned(unit_b)[0][-1], Vector3(12.5, 0, 5), EXACT_EPSILON),
		"islands: each unit keeps its own arrival point")
	_check(markers.size() == 1 and _near_xz_within(markers[0], Vector3(10, 0, 5), EXACT_EPSILON),
		"islands: one marker, at the arrival point nearest the click (%s)" % [markers])
	_check(planner.get_build_count() == builds + 1, "islands: one candidate list for the group")

	# Repeatable: the same leg twice gives the same answer.
	var first: LegResult = planner.plan(a, Vector3(14, 0, 5))
	var second: LegResult = planner.plan(a, Vector3(14, 0, 5))
	_check(first.get_effective_point() == second.get_effective_point(), "islands: a repeated leg gives the same point")
	_check(first.describe().contains("ADJUSTED") and first.describe().contains("queries"),
		"islands: the diagnostic line names the outcome and the query count (%s)" % first.describe())
	_check(first.get_effective_point().y == ground.get_surface_point(Vector3.ZERO).y,
		"islands: the effective point is on the ground surface")
	_close_synthetic(world)


## A ring of eight squares around the hole [4, 6]^2. The four edges of the hole are equally near
## a click in the hole: the tie goes to the smallest X, whichever side the unit comes from.
func _test_reachable_synthetic_tie() -> void:
	var cells: Array = [
		_square(0, 0, 4, 4), _square(4, 0, 6, 4), _square(6, 0, 10, 4), _square(0, 4, 4, 6),
		_square(6, 4, 10, 6), _square(0, 6, 4, 10), _square(4, 6, 6, 10), _square(6, 6, 10, 10),
	]
	var world: Dictionary = _build_synthetic(cells)
	var ready: bool = await _synthetic_ready(world, "ring")
	if not ready:
		_close_synthetic(world)
		return
	var planner: MovePlanner = world["planner"]
	var click := Vector3(5, 0, 5)
	_check_leg(planner, Vector3(1, 0, 5), click, LegResult.Outcome.ADJUSTED, Vector3(4, 0, 5), 1.0, EXACT_EPSILON,
		"tie: a click in the hole, from the west, goes to the smallest X")
	_check_leg(planner, Vector3(9, 0, 5), click, LegResult.Outcome.ADJUSTED, Vector3(4, 0, 5), 1.0, EXACT_EPSILON,
		"tie: the same click from the east goes to the same point")
	_check_leg(planner, Vector3(5, 0, 9), click, LegResult.Outcome.ADJUSTED, Vector3(4, 0, 5), 1.0, EXACT_EPSILON,
		"tie: and from the north")
	_check_leg(planner, Vector3(1, 0, 5), Vector3(3, 0, 3), LegResult.Outcome.EXACT, Vector3(3, 0, 3), 0.0,
		EXACT_EPSILON, "ring: a walkable point of the ring is reached exactly")
	_check_leg(planner, Vector3(1, 0, 5), Vector3(-2, 0, 5), LegResult.Outcome.ADJUSTED, Vector3(0, 0, 5), 2.0,
		EXACT_EPSILON, "ring: a point outside the ring goes to its outer edge")
	_close_synthetic(world)


# --- Helpers ---

## Opens a lab and waits until its map is used.
func _open_lab() -> NavigationLab:
	var lab := (load(LAB_PATH) as PackedScene).instantiate() as NavigationLab
	root.add_child(lab)
	_adopt(lab)
	_check(await lab.provider.wait_until_ready(SYNC_FRAMES),
		"the lab is in use within %d frames: %s" % [SYNC_FRAMES, lab.provider.get_problem()])
	return lab


func _close_lab(lab: NavigationLab) -> void:
	root.remove_child(lab)
	lab.free()
	_main = null
	_rig = null
	_selection = null
	_box = null
	await process_frame
	await process_frame


## Makes the test helpers of test_base point at this lab's battlefield.
func _adopt(lab: NavigationLab) -> void:
	_main = lab.main
	_rig = _main.get_node("CameraRig") as CameraRig
	_rig.edge_pan_enabled = false
	_selection = _main.get_node("Selection") as Selection
	_box = _selection.get_node("CanvasLayer/SelectionBox") as SelectionBox


func _bare_mover(at: Vector3, speed: float) -> Mover:
	var entity := Node3D.new()
	var mover := Mover.new()
	mover.entity = entity
	mover.move_speed = speed
	entity.add_child(mover)
	root.add_child(entity)
	entity.global_position = at
	return mover


func _free_bare(mover: Mover) -> void:
	mover.entity.get_parent().remove_child(mover.entity)
	mover.entity.free()


## An entity with a Mover and an OrderQueue and no visuals, in `parent`.
func _make_bare_unit(parent: Node, at: Vector3, settings: DebugSettings = null) -> Mover:
	var entity := Node3D.new()
	var mover := Mover.new()
	mover.name = "Mover"
	mover.entity = entity
	mover.debug_settings = settings
	var queue := OrderQueue.new()
	queue.name = "OrderQueue"
	queue.mover = mover
	entity.add_child(mover)
	entity.add_child(queue)
	parent.add_child(entity)
	entity.global_position = at
	return mover


## A visual-free unit inside the lab's world, with its own queue.
func _bare_unit_in_lab(lab: NavigationLab, at: Vector3, settings: DebugSettings = null) -> Node3D:
	return _make_bare_unit(lab.main, at, settings).entity


func _free_entity(entity: Node3D) -> void:
	if is_instance_valid(entity):
		entity.get_parent().remove_child(entity)
		entity.free()


func _queue_entity_clear(entity: Node3D) -> void:
	OrderQueue.find_for(entity).cancel_orders()


func _queue_of(entity: Node3D) -> OrderQueue:
	return OrderQueue.find_for(entity)


func _planned(entity: Node3D) -> Array[PackedVector3Array]:
	return _queue_of(entity).get_planned_paths()


func _watch_arrivals(mover: Mover) -> Array[int]:
	var counter: Array[int] = [0]
	mover.arrived.connect(func() -> void: counter[0] += 1)
	return counter


## Walks a path with the given step durations at a fixed speed and checks every step
## against the geometry. Returns the final position.
func _walk_schedule(path: PackedVector3Array, speed: float, durations: Array[float], label: String) -> Vector3:
	var mover: Mover = _bare_mover(path[0], speed)
	mover.follow(path)
	var along: float = 0.0
	var worst: float = 0.0
	for seconds: float in durations:
		mover.advance(seconds)
		along += speed * seconds
		var expected: Vector3 = _arc_point(path, along)
		worst = maxf(worst, NavGeo.xz(mover.entity.global_position).distance_to(NavGeo.xz(expected)))
	_check(worst <= POSITION_TOLERANCE, "%s: every stop is on the path (worst %.5f m)" % [label, worst])
	var end: Vector3 = mover.entity.global_position
	_free_bare(mover)
	return end


## The point `arc` metres along a polyline, in XZ (heights of the path are kept).
func _arc_point(path: PackedVector3Array, arc: float) -> Vector3:
	var remaining: float = maxf(arc, 0.0)
	for index: int in range(1, path.size()):
		var a: Vector3 = path[index - 1]
		var b: Vector3 = path[index]
		var length: float = NavGeo.xz(a).distance_to(NavGeo.xz(b))
		if length > 0.0 and remaining <= length:
			return a.lerp(b, remaining / length)
		remaining -= length
	return path[-1]


## The smallest XZ distance from a point to a polyline (metres).
func _polyline_gap(point: Vector3, path: PackedVector3Array) -> float:
	var best: float = INF
	var p: Vector2 = NavGeo.xz(point)
	if path.size() == 1:
		return p.distance_to(NavGeo.xz(path[0]))
	for index: int in range(1, path.size()):
		var closest: Vector2 = Geometry2D.get_closest_point_to_segment(
			p, NavGeo.xz(path[index - 1]), NavGeo.xz(path[index]))
		best = minf(best, p.distance_to(closest))
	return best


func _near_xz(a: Vector3, b: Vector3) -> bool:
	return NavGeo.xz(a).distance_to(NavGeo.xz(b)) <= POSITION_TOLERANCE


func _near_xz_within(a: Vector3, b: Vector3, tolerance: float) -> bool:
	return _xz_gap(a, b) <= tolerance


func _near_either_xz(point: Vector3, first: Vector3, second: Vector3, tolerance: float) -> bool:
	return _near_xz_within(point, first, tolerance) or _near_xz_within(point, second, tolerance)


func _xz_gap(a: Vector3, b: Vector3) -> float:
	return NavGeo.xz(a).distance_to(NavGeo.xz(b))


## The point of `options` nearest `point` (XZ). `options` must not be empty.
func _nearest_xz(point: Vector3, options: Array[Vector3]) -> Vector3:
	var best: Vector3 = options[0]
	for option: Vector3 in options:
		if _xz_gap(point, option) < _xz_gap(point, best):
			best = option
	return best


## Adds one row of the report table: requested, origin, effective, distance, outcome, queries.
## `queries` is a number, or a short text when the count belongs to a whole group.
func _fixture_row(label: String, requested: Vector3, origin: Vector3, effective: Vector3,
		outcome: String, queries: Variant) -> void:
	_fixture_rows.append("| %s | (%.2f, %.2f) | (%.2f, %.2f) | (%.2f, %.2f) | %.2f m | %s | %s |" % [
		label, requested.x, requested.z, origin.x, origin.z, effective.x, effective.z,
		_xz_gap(requested, effective), outcome, str(queries)])


func _print_fixture_table() -> void:
	print("Reachable destinations (requested XZ, origin, effective XZ, XZ distance from the click, outcome, path queries):")
	print("| Case | Requested | Origin | Effective | Distance | Outcome | Queries |")
	print("|---|---|---|---|---|---|---|")
	for row: String in _fixture_rows:
		print(row)
	_fixture_rows = []


## Plans one leg through the planner and checks its outcome, its effective point and its distance.
func _check_leg(planner: MovePlanner, origin: Vector3, requested: Vector3,
		outcome: LegResult.Outcome, expected: Vector3, distance: float, tolerance: float,
		label: String) -> LegResult:
	var leg: LegResult = planner.plan(origin, requested)
	_check(leg.get_outcome() == outcome, "%s: outcome %s (%s)" % [
		label, LegResult.Outcome.find_key(outcome), leg.describe()])
	if leg.is_accepted():
		_check(_near_xz_within(leg.get_effective_point(), expected, tolerance),
			"%s: effective point %s, expected %s" % [label, leg.get_effective_point(), expected])
		_check(absf(leg.get_distance() - distance) <= tolerance,
			"%s: %.3f m from the click, expected %.3f m" % [label, leg.get_distance(), distance])
	return leg


func _check_rejected(planner: MovePlanner, origin: Vector3, requested: Vector3, label: String) -> LegResult:
	var leg: LegResult = planner.plan(origin, requested)
	_check(not leg.is_accepted(), "%s: rejected (%s)" % [label, leg.describe()])
	_check(not leg.get_reason().is_empty(), "%s: the reason is kept" % label)
	return leg


## A square outline in XZ, counter-clockwise.
func _square(x0: float, z0: float, x1: float, z1: float) -> PackedVector2Array:
	return PackedVector2Array([Vector2(x0, z0), Vector2(x1, z0), Vector2(x1, z1), Vector2(x0, z1)])


## A small, separate world: a Ground and one navigation region with the given polygons (XZ,
## shared corners are shared vertices). The mesh is analytic: no bake, so the answers are exact.
## Returns the nodes by name; _close_synthetic() frees them all.
func _build_synthetic(cells: Array) -> Dictionary:
	var viewport := SubViewport.new()
	viewport.world_3d = World3D.new()
	root.add_child(viewport)
	var ground := Ground.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(100, 100)
	ground.mesh = plane
	viewport.add_child(ground)

	var mesh := NavigationMesh.new()
	var vertices := PackedVector3Array()
	var index_of: Dictionary = {}
	var polygons: Array[PackedInt32Array] = []
	for cell: PackedVector2Array in cells:
		var indices := PackedInt32Array()
		for corner: Vector2 in cell:
			if not index_of.has(corner):
				index_of[corner] = vertices.size()
				vertices.append(Vector3(corner.x, 0.0, corner.y))
			indices.append(index_of[corner])
		polygons.append(indices)
	mesh.set_vertices(vertices)
	for indices: PackedInt32Array in polygons:
		mesh.add_polygon(indices)
	var region := NavigationRegion3D.new()
	region.navigation_mesh = mesh
	viewport.add_child(region)

	var provider := NavigationProvider.new()
	provider.region = region
	viewport.add_child(provider)
	var planner := MovePlanner.new()
	planner.ground = ground
	planner.provider = provider
	viewport.add_child(planner)
	var dispatch := CommandDispatcher.new()
	dispatch.ground = ground
	dispatch.planner = planner
	viewport.add_child(dispatch)
	return {"viewport": viewport, "ground": ground, "provider": provider, "planner": planner,
		"dispatch": dispatch}


## Waits (bounded) until the synthetic map is in use; reports the reason if it is not.
func _synthetic_ready(world: Dictionary, label: String) -> bool:
	var provider: NavigationProvider = world["provider"]
	var ready: bool = await provider.wait_until_ready(SYNC_FRAMES)
	_check(ready, "%s: the synthetic map is in use within %d frames (%s)" % [
		label, SYNC_FRAMES, provider.get_problem()])
	return ready


## Frees the synthetic world at once: the region, the planner and the units are its children.
func _close_synthetic(world: Dictionary) -> void:
	var viewport: SubViewport = world["viewport"]
	root.remove_child(viewport)
	viewport.free()


func _inside_ground(path: PackedVector3Array) -> bool:
	for point: Vector3 in path:
		if not _lab.commands.ground.contains_point(point):
			return false
	return true


func _no_repeats(path: PackedVector3Array) -> bool:
	for index: int in range(1, path.size()):
		if NavGeo.xz(path[index - 1]).distance_to(NavGeo.xz(path[index])) < 0.001:
			return false
	return true


func _frame_once() -> void:
	await process_frame


## Prints one real planned order: the user's waypoint and the automatic corners.
func _print_example(path: PackedVector3Array) -> void:
	var corners: PackedStringArray = []
	for index: int in range(1, path.size() - 1):
		corners.append("(%.2f, %.2f)" % [path[index].x, path[index].z])
	print("EXAMPLE user waypoint: (%.2f, %.2f) [the click]; automatic corners: %s; plan length %.2f m"
		% [path[-1].x, path[-1].z, ", ".join(corners), NavGeo.path_length(path)])
