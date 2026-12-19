extends "res://tests/test_base.gd"
## Quick regression of the whole navigation chain with groups (M04.5): the workloads A to G with 10
## and 50 units, x1 against x5, a group right click through the real input, repeated spawning and
## teardown, and the rule that a map which needs navigation never falls back to straight lines.
## Run: <godot console exe> --headless --path . --script res://tests/test_navigation_stress.gd
##
## Larger counts and all timings are in benchmarks/navigation_benchmark.gd.

const Stress = preload("res://tests/navigation_stress.gd")
const LAB_PATH: String = "res://scenes/navigation_lab.tscn"
const SETTINGS_PATH: String = "res://resources/debug_settings.tres"
const SYNC_FRAMES: int = 300
const COUNTS: Array[int] = [10, 50]
const LIFECYCLE_ROUNDS: int = 6

var _lab: NavigationLab
var _stress: Stress
var _rows: PackedStringArray = []


func _run() -> void:
	await _open_lab()
	_test_cases()
	_test_same_result_at_five_times_speed()
	await _test_idle_frames()
	await _test_group_click_through_input()
	_test_navigation_required()
	await _test_without_blockers()
	await _close_lab()
	await _test_lifecycle()
	print("| Case | Units | Accepted | Adjusted | Rejected | Queries | Completed | Cancelled | Worst step error | Clearance | Longest / shortest way |")
	print("|---|---|---|---|---|---|---|---|---|---|---|")
	for row: String in _rows:
		print(row)


func _test_cases() -> void:
	for count: int in COUNTS:
		for name: StringName in Stress.CASES:
			var trial: Stress.Trial = _stress.run_case(name, count)
			_check(trial.problems.is_empty(), "%s, %d units: %d problems, first: %s" % [
				name, count, trial.problems.size(), trial.problems.slice(0, 3)])
			_rows.append("| %s | %d | %d | %d | %d | %d | %d | %d | %.4f m | %s | %s |" % [
				name, count, trial.accepted, trial.adjusted, trial.rejected, trial.queries,
				trial.completed, trial.cancelled, trial.max_error,
				"%.3f m" % trial.min_clearance if is_finite(trial.min_clearance) else "N/A",
				"%.2f" % trial.detour_ratio if trial.detour_ratio > 0.0 else "N/A"])


## F3 changes the speed of the units and nothing else: same plans, same end points.
func _test_same_result_at_five_times_speed() -> void:
	var settings := load(SETTINGS_PATH) as DebugSettings
	var normal: Stress.Trial = _stress.run_case(&"C wall", 10)
	var overlay := _main.get_node("RouteOverlay") as RouteOverlay
	var camera: Transform3D = root.get_camera_3d().global_transform
	var look_at_normal: float = _emphasis_after_shift(overlay)
	for press: int in 3:
		_key(KEY_F3)
	_check(settings.get_move_speed_multiplier() == 5.0, "three presses of F3 give x5")
	_check(Engine.time_scale == 1.0, "F3 leaves the engine's time scale alone")
	_check(root.get_camera_3d().global_transform == camera, "F3 leaves the camera alone")
	_check(is_equal_approx(_emphasis_after_shift(overlay), look_at_normal),
		"F3 leaves the Shift transition time alone")
	var fast: Stress.Trial = _stress.run_case(&"C wall", 10)
	_key(KEY_F3)
	_check(settings.is_normal_move_speed(), "the fourth press is x1 again")
	_check(fast.problems.is_empty(), "x5 passes the same checks: %s" % fast.problems.slice(0, 3))
	_check(normal.plans == fast.plans, "x5 walks the same planned paths")
	_check(normal.end_points == fast.end_points, "x5 ends on the same points")
	_check(fast.steps < normal.steps / 4.0, "x5 really is faster (%d and %d steps)" % [fast.steps, normal.steps])


## How far the emphasized look gets in 50 ms after Shift goes down. Leaves the passive look behind.
func _emphasis_after_shift(overlay: RouteOverlay) -> float:
	_key_event(KEY_SHIFT, true)
	overlay._process(0.05)
	var reached: float = overlay.get_emphasis()
	_key_event(KEY_SHIFT, false)
	overlay._process(10.0)
	_check(reached > 0.0 and reached < 1.0, "Shift is in transition after 50 ms")
	return reached


## Real frames with idle units, with and without a selection: nothing asks for a path.
func _test_idle_frames() -> void:
	_check(_stress.spawn_field(&"west", 50) == "", "50 units are spawned")
	var queries: int = _lab.planner.get_query_count()
	for frame: int in 30:
		await process_frame
	_check(_lab.planner.get_query_count() == queries, "idle frames ask for no path")
	var walking: int = 0
	for queue: OrderQueue in _stress.queues:
		walking += int(queue.mover.is_processing())
	_check(walking == 0, "idle movers do not process")
	_stress.clear()


## A box over the screen and one right click behind the wall, through the real input.
func _test_group_click_through_input() -> void:
	_check(_stress.spawn_field(&"west", 50) == "", "50 units are spawned")
	var rect := Rect2(_screen(_stress.units[0].global_position + Vector3.UP), Vector2.ZERO)
	for unit: Node3D in _stress.units:
		rect = rect.expand(_screen(unit.global_position + Vector3.UP))
	_drag(rect.grow(4.0).position, rect.grow(4.0).end)
	await _frame()
	_check(_selection.get_selection_count() == 50, "the box selects all 50 (got %d)" % _selection.get_selection_count())
	var queries: int = _lab.planner.get_query_count()
	_right_click(_screen(Stress.EAST_SIDE))
	_check(_lab.planner.get_query_count() - queries == 50, "one right click asks for 50 paths")
	for queue: OrderQueue in _stress.queues:
		_check(queue.get_order_count() == 1, "every selected unit has one order")
	var overlay := _main.get_node("RouteOverlay") as RouteOverlay
	await _frame()
	_key_event(KEY_SHIFT, true)
	for frame: int in 10:
		await process_frame
	_key_event(KEY_SHIFT, false)
	_check(overlay.visible and overlay.get_leg_count() >= 50, "the routes of the group are drawn")
	_check(_lab.planner.get_query_count() - queries == 50, "walking and Shift ask for nothing more")
	_key(KEY_X)
	await _frame()
	_check(_stress.idle_count() == 50 and not overlay.visible, "X stops all 50 and clears the routes")
	_selection.clear_selection()
	_stress.clear()
	await _frame()


## The planner is gone, on a map that needs it: a move is refused, never walked through a wall.
func _test_navigation_required() -> void:
	_check(_stress.spawn_field(&"west", 3) == "", "3 units are spawned")
	_stress.move(Stress.WEST_SIDE)
	var plans: Array = _stress._all_plans()
	var planner: MovePlanner = _lab.commands.planner
	_lab.commands.planner = null
	print("(the next error, about a missing planner, is expected)")
	_check(_stress.move(Stress.EAST_SIDE) == 0, "without its planner, the lab refuses a move")
	_check(_recorder.messages.size() == 1 and _recorder.messages[0].contains("requires navigation"),
		"and reports why: %s" % [_recorder.messages])
	_recorder.messages.clear()
	_check(_stress._all_plans() == plans, "and the units keep their orders")
	_check(_stress.stop_all() == 3 and _stress.idle_count() == 3, "stop still works")
	_lab.commands.planner = planner
	_check(_stress.move(Stress.EAST_SIDE) == 3, "with the planner back, moves are accepted again")
	_stress.clear()


## A bake that was given no blockers: a valid map on which paths are straight, through the visible
## walls too. The bake's list is therefore the only source of the blockers. Last test of this lab.
func _test_without_blockers() -> void:
	_check(_stress.spawn(PackedVector3Array([Vector3(0, 0, -2)])) == "", "one unit is spawned")
	var nothing: Array[NavigationFootprint] = []
	_lab.region.navigation_mesh = NavigationBuilder.bake(_lab.ground, _lab.region, nothing)
	var planned: int = 0
	for frame: int in SYNC_FRAMES: # until the server uses the new mesh
		await physics_frame
		if _lab.provider.is_ready():
			planned = _lab.planner.plan(_stress.units[0].global_position, Stress.EAST_SIDE).get_path().size()
			if planned == 2:
				break
	_check(planned == 2, "without blockers the path is one straight segment (%d points)" % planned)
	_stress.clear()


## Select, move, remove, spawn, and close the whole lab, several times. The counts after each round
## must not grow. This shows symptoms of something left behind; it is not a proof about memory.
func _test_lifecycle() -> void:
	var nodes: Array[int] = []
	var orphans: Array[int] = []
	var objects: Array[int] = []
	for lap: int in LIFECYCLE_ROUNDS:
		await _open_lab()
		var listeners: int = _selection.selection_changed.get_connections().size()
		for wave: int in 3:
			_check(_stress.spawn_field(&"west", 20) == "", "20 units are spawned")
			_selection.replace_selection(_selectables())
			_stress.move(Stress.EAST_SIDE)
			await _frame()
			for index: int in 10: # half of them disappear while selected and walking
				_stress.units[index].free()
			await _frame()
			_check(_selection.get_selection_count() == 10, "removed units leave the selection")
			_check(_selection.selection_changed.get_connections().size() == listeners,
				"the selection keeps its %d listeners" % listeners)
			_stress.units = _stress.units.slice(10)
			_stress.queues = _stress.queues.slice(10)
			_check(_stress.stop_all() == 10, "the others still take orders")
			for queue: OrderQueue in _stress.queues:
				_check(queue.orders_changed.get_connections().size() == 1,
					"one overlay connection per selected unit")
			_selection.clear_selection()
			for queue: OrderQueue in _stress.queues:
				_check(queue.orders_changed.get_connections().is_empty(),
					"no overlay connection after deselecting")
		await _close_lab()
		_check(get_nodes_in_group(Selectable.GROUP).is_empty(), "no selectable is left after closing")
		nodes.append(int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)))
		orphans.append(int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)))
		objects.append(int(Performance.get_monitor(Performance.OBJECT_COUNT)))
	# The first round loads and caches things, so rounds are compared from the second on.
	_check(nodes[1] == nodes[-1], "the node count does not grow: %s" % [nodes])
	_check(orphans[-1] == orphans[1], "the orphan count does not grow: %s" % [orphans])
	_check(objects[1] == objects[-1], "the object count does not grow: %s" % [objects])
	print("After each closed lab: nodes %s, orphans %s, objects %s" % [nodes, orphans, objects])


func _selectables() -> Array[Selectable]:
	var found: Array[Selectable] = []
	for unit: Node3D in _stress.units:
		found.append(unit.get_node("Selectable") as Selectable)
	return found


func _open_lab() -> void:
	_lab = (load(LAB_PATH) as PackedScene).instantiate() as NavigationLab
	var rig := _lab.get_node("Main/CameraRig") as CameraRig
	rig.zoom_start_distance = rig.zoom_max_distance # the whole start field is on screen
	root.add_child(_lab)
	_main = _lab.main
	_rig = rig
	_rig.edge_pan_enabled = false
	_selection = _main.get_node("Selection") as Selection
	_check(await _lab.provider.wait_until_ready(SYNC_FRAMES), "the lab is ready: %s" % _lab.provider.get_problem())
	_stress = Stress.new(_lab)


func _close_lab() -> void:
	_stress.clear()
	_stress = null
	root.remove_child(_lab)
	_lab.free()
	_lab = null
	_main = null
	_rig = null
	_selection = null
	await process_frame
	await process_frame
