extends "res://tests/test_base.gd"
## Automated tests for the route overlay (M04.4): what is drawn is the remaining route on the paths
## the dispatcher accepted, starting where each unit really stands, with one mark per ordered
## destination and none on an automatic corner.
## Run: <godot console exe> --headless --path . --script res://tests/test_route_overlay.gd
##
## The checks read what is handed to the GPU: the MultiMesh inputs, as the overlay keeps them on the CPU
## (RouteOverlay.get_drawn_legs() and get_drawn_markers()). A headless renderer cannot read a MultiMesh
## back, and that is why the inputs are kept. They are compared with the plans the queues hold
## (OrderQueue.get_planned_paths()) and with the unit positions, never with the overlay's own data.
## What the GPU does with them is checked by screenshots (docs/NAVIGATION.md), not here.
## Movement is stepped by hand: each step calls Mover.advance(STEP) on a fixed clock and then lets the
## frame run, with the units frozen in between. So nothing depends on the frame rate.

const NavGeo = preload("res://tests/navigation_geometry.gd")
const LAB_PATH: String = "res://scenes/navigation_lab.tscn"
const SETTINGS_PATH: String = "res://resources/debug_settings.tres"
const SYNC_FRAMES: int = 300
const STEP: float = 1.0 / 60.0
## Longest walk the tests allow while waiting for an event (steps). Bounded, so a broken route fails.
const MAX_STEPS: int = 1200
## Drawn against planned, in metres (XZ). The geometry is copied exactly, so this is float noise only.
const MATCH_TOLERANCE: float = 0.01
## Destinations this close are one mark (the rule of RouteOverlay.MARK_MERGE, written here again).
const MARK_MERGE: float = 0.05
const REPLACE: MoveCommand.QueueMode = MoveCommand.QueueMode.REPLACE
const APPEND: MoveCommand.QueueMode = MoveCommand.QueueMode.APPEND

## Lab points. The long wall is x 11..13, z -8..8; the courtyard is x -29..-17, z 9..21.
const BEHIND_WALL: Vector3 = Vector3(22, 0, 0)
const EAST_OF_WALL: Vector3 = Vector3(20, 0, 8)
const NORTH_OPEN: Vector3 = Vector3(-6, 0, 20)
const NORTH_EAST: Vector3 = Vector3(6, 0, 20)
const WEST_OF_COURTYARD: Vector3 = Vector3(-6, 0, 12)
const INSIDE_COURTYARD: Vector3 = Vector3(-25, 0, 12)
const COURTYARD_CLICK: Vector3 = Vector3(-19, 0, 15)
const COURTYARD_EAST_FACE: Vector3 = Vector3(-14.25, 0, 15)
## Where the units of the scene stand (main.tscn).
const START: Dictionary = {
	1: Vector3(-6, 0, -2), 2: Vector3(-3, 0, -2), 3: Vector3(0, 0, -2), 4: Vector3(3, 0, -2),
	6: Vector3(-6, 0, 2), 7: Vector3(-3, 0, 2), 8: Vector3(0, 0, 2), 9: Vector3(3, 0, 2),
	10: Vector3(6, 0, 2),
}

var _lab: NavigationLab
var _overlay: RouteOverlay
var _rects: Array[Rect2] = []
var _settings: DebugSettings
## One row per checked state (not per step), printed at the end: the numerical comparison.
var _rows: PackedStringArray = []


func _run() -> void:
	for footprint: NavigationFootprint in NavigationLabLayout.get_footprints():
		_rects.append(footprint.rect)
	_settings = load(SETTINGS_PATH) as DebugSettings

	_test_mover_corner_signal()
	_test_queue_remaining_routes()

	_lab = await _open_lab()
	_overlay = _lab.main.get_node("RouteOverlay") as RouteOverlay
	await _test_idle_selection_draws_nothing()
	await _test_detour_is_drawn_along_the_plan()
	await _test_bend_passed_with_a_still_active()
	await _test_large_advance_in_one_step()
	await _test_replacement_at_a_bend()
	await _test_shift_chain_adjusted_repeated_goal_and_loop()
	await _test_one_intent_from_opposite_sides()
	await _test_group_inside_and_outside_the_courtyard()
	await _test_speed_changes_keep_the_route()
	await _test_removal_mid_drag()
	await _test_deselect_reselect_and_stop()
	await _test_queries_and_layouts_on_presentation()
	await _test_without_overlay_same_movement()
	_settings.reset()
	_print_table()
	await _close_lab(_lab)


# --- Mover and OrderQueue, without navigation (synchronous) ---

## Corner signals: one per step that passes corners, never for the arrival step.
func _test_mover_corner_signal() -> void:
	var mover: Mover = _bare_mover(5.0)
	var corners: Array[int] = _count(mover.corner_passed)
	var arrivals: Array[int] = _count(mover.arrived)
	var path := PackedVector3Array([Vector3.ZERO, Vector3(3, 0, 0), Vector3(3, 0, 4)])
	mover.follow(path)
	mover.advance(1.0)
	_check(corners[0] == 1 and arrivals[0] == 0, "one bend inside a step: one corner signal, no arrival")
	var remaining: PackedVector3Array = mover.get_remaining_path()
	_check(remaining.size() == 2 and remaining[1] == Vector3(3, 0, 4),
		"after the bend the remaining path is the unit, then the last point")
	mover.advance(1.0)
	_check(corners[0] == 1 and arrivals[0] == 1, "the arrival step emits arrived, not a corner")
	_check(mover.get_remaining_path().is_empty(), "idle: nothing remains to walk")
	_free_bare(mover.entity)

	mover = _bare_mover(5.0)
	corners = _count(mover.corner_passed)
	arrivals = _count(mover.arrived)
	mover.follow(PackedVector3Array([Vector3.ZERO, Vector3(2, 0, 0), Vector3(2, 0, 2), Vector3(4, 0, 2)]))
	mover.advance(1.0)
	_check(corners[0] == 1, "two bends in one step: one signal for the step")
	_check(arrivals[0] == 0 and mover.is_moving(), "and the walk goes on")
	_free_bare(mover.entity)

	mover = _bare_mover(5.0)
	corners = _count(mover.corner_passed)
	arrivals = _count(mover.arrived)
	mover.follow(PackedVector3Array([Vector3.ZERO, Vector3(2, 0, 0), Vector3(2, 0, 2)]))
	mover.advance(1.0)
	_check(corners[0] == 0 and arrivals[0] == 1, "a bend and the end inside one step: arrived only")
	_free_bare(mover.entity)

	mover = _bare_mover(5.0)
	mover.follow(PackedVector3Array([Vector3.ZERO, Vector3(3, 0, 0), Vector3(3, 0, 4)]))
	mover.advance(0.5)
	remaining = mover.get_remaining_path()
	_check(remaining.size() == 3 and remaining[0] == mover.entity.global_position
		and remaining[1] == Vector3(3, 0, 0) and remaining[2] == Vector3(3, 0, 4),
		"mid-leg: the unit's own position, then the corners still ahead")
	_free_bare(mover.entity)


## The queue's route view: the active order starts at the unit, pending orders are their plans, and
## only a corner emits route_advanced. An order completion is not a route change.
func _test_queue_remaining_routes() -> void:
	var queue: OrderQueue = _bare_queue()
	var changed: Array[int] = _count(queue.orders_changed)
	var advanced: Array[int] = _count(queue.route_advanced)
	var completed: Array[int] = _count_completions(queue)
	_check(queue.get_remaining_routes().is_empty(), "idle queue: no route")
	var first := PackedVector3Array([Vector3.ZERO, Vector3(3, 0, 0), Vector3(3, 0, 4)])
	var second := PackedVector3Array([Vector3(3, 0, 4), Vector3(7, 0, 4)])
	queue.replace_orders(MoveCommand.new(Vector3(3, 0, 4)), first)
	queue.append_order(MoveCommand.new(Vector3(7, 0, 4)), second)
	var routes: Array[PackedVector3Array] = queue.get_remaining_routes()
	_check(routes.size() == 2 and routes[1] == second, "a pending order's route is its planned path")
	_check(routes[0][0] == queue.mover.entity.global_position and routes[0][1] == Vector3(3, 0, 0),
		"the active route starts where the unit stands")
	_check(changed[0] == 2, "replace and append each announce one change")
	queue.mover.advance(1.0) # 3 m: exactly to the bend
	_check(advanced[0] == 1 and changed[0] == 2 and completed.is_empty(),
		"a passed corner: route_advanced only, no order change, no completion")
	queue.mover.advance(2.0) # 6 m: 4 m to the end, which completes the first order
	_check(completed.size() == 1 and changed[0] == 3 and advanced[0] == 1,
		"the arrival completes the order once, and only that announces it")
	_free_bare(queue.get_parent())


# --- Lab: what the overlay draws ---

## No selection, and idle selected units: nothing is drawn, and nothing runs.
func _test_idle_selection_draws_nothing() -> void:
	# The look is applied from the start, not left at the shaders' own defaults (white).
	_check(_line_colour().is_equal_approx(Color(_overlay.passive_color, _overlay.passive_opacity)),
		"the passive look is applied from the start (%s)" % _line_colour())
	_check(_mark_colour().is_equal_approx(Color(_overlay.passive_color, _overlay.passive_opacity)),
		"the marks use the passive look from the start")
	_selection.replace_selection([_selectable(1), _selectable(2)])
	await _frame()
	_check(not _overlay.visible and _overlay.get_drawn_legs().is_empty(),
		"idle selected units show no route")
	_check(not _overlay.is_processing(), "and the overlay does no work")
	_selection.clear_selection()
	await _frame()


## One unit ordered behind the wall: the drawn route is the accepted plan, from the unit's own
## position, with one mark at its destination and nothing else.
func _test_detour_is_drawn_along_the_plan() -> void:
	_selection.replace_selection([_selectable(3)])
	_order([3], [BEHIND_WALL])
	await _frame()
	_check(_is_moving(3) and _overlay.visible, "the detour is moving and shown")
	var plan: PackedVector3Array = _planned_of(3)
	_check(plan.size() >= 4, "the plan has automatic corners (%d points)" % plan.size())
	_check_drawn_routes("detour, start")
	var marks: Array[Dictionary] = _overlay.get_drawn_markers()
	_check(marks.size() == 1 and marks[0]["final"] and marks[0]["active"]
		and _same_xz(marks[0]["point"], BEHIND_WALL, MATCH_TOLERANCE),
		"one mark, at the destination, final: no mark on the corners")
	await _walk(30, 10, "detour")


## One bend passed while the order stays active: the passed piece goes, the marks stay, and no order
## is reported as completed.
func _test_bend_passed_with_a_still_active() -> void:
	var queue: OrderQueue = _queue(3)
	var completed: Array[int] = _count_completions(queue)
	var changed: Array[int] = _count(queue.orders_changed)
	var advanced: Array[int] = _count(queue.route_advanced)
	var marks_before: Array[Dictionary] = _overlay.get_drawn_markers()
	var pieces_before: int = _piece_count()
	var guard: int = 0
	while advanced[0] == 0 and guard < MAX_STEPS:
		await _walk(1)
		guard += 1
	_check(advanced[0] == 1, "the unit passed a bend within %d steps" % MAX_STEPS)
	_check(completed.is_empty() and changed[0] == 0, "a bend is not an order change or a completion")
	_check(queue.get_order_count() == 1 and _is_moving(3), "the same order is still active")
	_check(_same_marks(marks_before, _overlay.get_drawn_markers()), "the destination mark stays")
	_check(_piece_count() == pieces_before - 1,
		"the passed piece is gone (%d -> %d pieces)" % [pieces_before, _piece_count()])
	_check_drawn_routes("one bend passed")


## A long step that passes several bends at once: one route signal, the route is the rest of the plan.
func _test_large_advance_in_one_step() -> void:
	var queue: OrderQueue = _queue(3)
	var completed: Array[int] = _count_completions(queue)
	var changed: Array[int] = _count(queue.orders_changed)
	var advanced: Array[int] = _count(queue.route_advanced)
	var pieces_before: int = _piece_count()
	queue.mover.advance(5.0) # 15 m at 3 m/s: several bends in one call
	await _frame()
	_check(advanced[0] == 1, "several bends in one step: one route signal")
	_check(completed.is_empty() and changed[0] == 0 and _is_moving(3), "still walking, nothing completed")
	_check(_piece_count() < pieces_before, "the passed pieces are gone (%d -> %d)" % [pieces_before, _piece_count()])
	_check_drawn_routes("large advance across several bends")


## A replacement in the same frame as a bend: the overlay shows the new route from where the unit is,
## and the replaced order is not reported as completed.
func _test_replacement_at_a_bend() -> void:
	var queue: OrderQueue = _queue(3)
	var completed: Array[int] = _count_completions(queue)
	var advanced: Array[int] = _count(queue.route_advanced)
	var changed: Array[int] = _count(queue.orders_changed)
	var guard: int = 0
	while advanced[0] == 0 and guard < MAX_STEPS:
		_advance_units()
		guard += 1
	_check(advanced[0] >= 1, "the unit reached a bend")
	_order([3], [EAST_OF_WALL]) # same frame as the bend, before the overlay has run
	await _frame()
	_check(changed[0] >= 1 and completed.is_empty(), "the replacement is a change, not a completion")
	_check(queue.get_order_count() == 1 and _last_end(3).distance_to(EAST_OF_WALL) < 0.01,
		"the new order is the only one")
	_check_drawn_routes("replaced at a bend")
	var marks: Array[Dictionary] = _overlay.get_drawn_markers()
	_check(marks.size() == 1 and marks[0]["final"], "one mark, for the new destination")


## A shift chain with an adjusted target, a repeated goal and a loop. Each order leaves a mark at its
## own end: diamonds for the intermediate ones, the ring at the last. A corrected click shows at its
## effective point, never at the click.
func _test_shift_chain_adjusted_repeated_goal_and_loop() -> void:
	_stop_all()
	_selection.replace_selection([_selectable(6), _selectable(7)])
	_order([6], [NORTH_OPEN, NORTH_EAST, START[6], NORTH_OPEN], REPLACE)
	_order([7], [WEST_OF_COURTYARD, COURTYARD_CLICK], REPLACE)
	await _frame()
	_check(_last_end(7).distance_to(COURTYARD_EAST_FACE) < 0.01,
		"the courtyard click is corrected to the east face")
	_check_drawn_routes("chain: loop, repeated goal and corrected click")
	var marks: Array[Dictionary] = _overlay.get_drawn_markers()
	var at_click: bool = false
	for mark: Dictionary in marks:
		if _same_xz(mark["point"], COURTYARD_CLICK, MATCH_TOLERANCE):
			at_click = true
	_check(not at_click, "no mark at the courtyard click itself")
	var finals: int = 0
	for mark: Dictionary in marks:
		if mark["final"]:
			finals += 1
	# Unit 6 ends at NORTH_OPEN (repeated goal, final), unit 7 at the east face (final).
	_check(finals == 2, "two rings: one per unit's final goal (%d)" % finals)
	await _walk(20, 10, "chain")
	_stop_all()
	_selection.clear_selection()
	await _frame()


## Two units with one accepted intent approach from opposite sides of the wall: each drawn route is its
## own, and the shared destination gets one ring, not two.
func _test_one_intent_from_opposite_sides() -> void:
	_stop_all()
	_restart(3, START[3])
	_restart(10, EAST_OF_WALL)
	_selection.replace_selection([_selectable(3), _selectable(10)])
	_order([3, 10], [BEHIND_WALL])
	await _frame()
	_check(_is_moving(3) and _is_moving(10), "both units take the order")
	_check_drawn_routes("one intent from both sides")
	var marks: Array[Dictionary] = _overlay.get_drawn_markers()
	_check(marks.size() == 1 and marks[0]["final"],
		"one ring for the shared destination (%d marks)" % marks.size())
	await _walk(60, 20, "opposite sides")
	_stop_all()
	_selection.clear_selection()
	await _frame()


## Two units with different outcomes for one click: the one inside the courtyard reaches it, the one
## outside stops at the east face. Each has its own final mark and its own route.
func _test_group_inside_and_outside_the_courtyard() -> void:
	_stop_all()
	_restart(1, INSIDE_COURTYARD)
	_restart(2, START[2])
	_selection.replace_selection([_selectable(1), _selectable(2)])
	_order([1, 2], [COURTYARD_CLICK])
	await _frame()
	_check_drawn_routes("group: inside reaches the click, outside stops at the face")
	var marks: Array[Dictionary] = _overlay.get_drawn_markers()
	var rings: int = 0
	for mark: Dictionary in marks:
		if mark["final"]:
			rings += 1
	_check(rings == 2, "two rings, one per effective point (%d)" % rings)
	_stop_all()
	_selection.clear_selection()
	await _frame()


## F3 five times while units walk: the route keeps following the unit at each speed.
func _test_speed_changes_keep_the_route() -> void:
	_stop_all()
	_restart(9, START[9])
	_selection.replace_selection([_selectable(9)])
	_order([9], [NORTH_EAST])
	await _frame()
	for press: int in 5:
		_key(KEY_F3)
	_check(_settings.get_move_speed_multiplier() == 2.0, "five presses: x2")
	await _walk(90, 15, "at x2")
	_settings.reset()
	await _walk(60, 20, "back at x1")
	_key(KEY_X)
	await _frame()
	_check(not _overlay.visible and _overlay.get_drawn_markers().is_empty(),
		"X clears the route and its marks")
	_check(_queue(9).is_idle(), "and the unit stops")


## A unit freed during a box drag: the route goes with it, nothing else breaks, and the drag can be cancelled.
func _test_removal_mid_drag() -> void:
	_stop_all()
	_restart(8, START[8])
	_restart(4, START[4])
	_selection.replace_selection([_selectable(8), _selectable(4)])
	_order([8, 4], [NORTH_OPEN])
	await _walk(30)
	_start_drag(_rect_around([8, 4]))
	await _frame()
	_check_drawn_routes("box drag in progress")
	_unit(8).queue_free()
	await _frame()
	_check(_selected_numbers() == [4], "the freed unit leaves the selection")
	_check_drawn_routes("after removal during the drag")
	_key(KEY_ESCAPE)
	await _frame()
	_check_drawn_routes("after the drag is cancelled")
	_stop_all()
	_selection.clear_selection()
	await _frame()


## Deselecting hides the route without stopping the unit; reselecting shows its progress; X clears it.
func _test_deselect_reselect_and_stop() -> void:
	_stop_all()
	_restart(4, START[4])
	_selection.replace_selection([_selectable(4)])
	_order([4], [NORTH_EAST])
	await _frame()
	_selection.clear_selection()
	await _frame()
	_check(not _overlay.visible and not _overlay.is_processing(), "deselected: hidden and idle")
	_check(_is_moving(4), "deselecting keeps the order")
	await _walk(60)
	_selection.replace_selection([_selectable(4)])
	await _frame()
	_check_drawn_routes("reselected after walking unselected")
	_key(KEY_X)
	await _frame()
	_check(not _overlay.visible and _queue(4).is_idle(), "X clears the route, the unit stops")


## Holding Shift, changing the selection, moving the camera and toggling the look must not query the
## navigation server or rebuild the geometry. Shift and the look only change the presentation.
func _test_queries_and_layouts_on_presentation() -> void:
	_stop_all()
	_restart(9, START[9])
	_selection.replace_selection([_selectable(9)])
	_order([9], [NORTH_EAST])
	await _frame()
	var queries: int = _lab.planner.get_query_count()
	var layouts: int = _overlay.get_layout_count()

	_key_event(KEY_SHIFT, true)
	await _frame()
	_check(_overlay.get_emphasis() > 0.0, "Shift starts the emphasized look")
	var waited: int = 0
	while _overlay.get_emphasis() < 1.0 and waited < 120:
		await process_frame
		waited += 1
	_check(_line_colour().is_equal_approx(Color(_overlay.emphasized_color, _overlay.emphasized_opacity)),
		"Shift ends on the emphasized look (%s)" % _line_colour())
	for toggle: int in 10:
		_key_event(KEY_SHIFT, toggle % 2 == 0)
		await _frame()
	_key_event(KEY_SHIFT, false)
	await _frame()
	_check(_overlay.get_layout_count() == layouts, "rapid Shift does not lay out again")
	_check(_lab.planner.get_query_count() == queries, "rapid Shift queries no path")

	_selection.clear_selection()
	await _frame()
	_selection.replace_selection([_selectable(9)])
	await _frame()
	_check(_lab.planner.get_query_count() == queries, "reselecting queries no path")

	_push_button(Vector2(640, 360), MOUSE_BUTTON_MIDDLE, false, true)
	_move(Vector2(700, 380), MOUSE_BUTTON_MASK_MIDDLE)
	_push_button(Vector2(700, 380), MOUSE_BUTTON_MIDDLE, false, false)
	await _frame()
	_check(_lab.planner.get_query_count() == queries, "a camera pan queries no path")

	# Shift was let go a few frames ago: wait until the look has settled (bounded), not for a fixed time.
	var settling: int = 0
	while _overlay.get_emphasis() > 0.0 and settling < 120:
		await process_frame
		settling += 1
	var layouts_of_the_look: int = _overlay.get_layout_count()
	_overlay.show_passive_routes = false
	await _frame()
	_check(not _overlay.visible, "passive routes off: hidden without Shift")
	_overlay.show_passive_routes = true
	await _frame()
	_check(_overlay.visible, "passive routes on: shown again")
	_check(_overlay.get_layout_count() == layouts_of_the_look, "toggling the look does not lay out again")
	_check(_lab.planner.get_query_count() == queries, "toggling the look queries no path")
	await _walk(30)
	_check(_lab.planner.get_query_count() == queries, "walking queries no path")

	_key_event(KEY_SHIFT, true)
	await _frame()
	var layouts_at_focus: int = _overlay.get_layout_count()
	root.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	await _frame()
	_check(_overlay.get_layout_count() == layouts_at_focus, "losing focus does not lay out again")
	_key_event(KEY_SHIFT, false)
	_stop_all()
	_selection.clear_selection()
	await _frame()


## Without the overlay, the same orders walk the same way: the overlay never changes movement.
func _test_without_overlay_same_movement() -> void:
	var first: Array[Vector3] = await _scripted_walk()
	_overlay.free()
	_overlay = null
	var second: Array[Vector3] = await _scripted_walk()
	var same: bool = first.size() == second.size()
	for index: int in first.size():
		same = same and first[index].distance_to(second[index]) < 0.000001
	_check(same, "the units end on the same points without the overlay")
	_check(first[0].distance_to(START[2]) > 5.0,
		"the scripted walk actually moved the unit (ended at %s)" % first[0])


## Two units walk the same scripted route; returns where they stand afterwards.
func _scripted_walk() -> Array[Vector3]:
	_stop_all()
	_restart(2, START[2])
	_restart(7, START[7])
	_selection.replace_selection([_selectable(2), _selectable(7)])
	_order([2, 7], [NORTH_EAST, NORTH_OPEN], REPLACE)
	for step: int in 240:
		_advance_units()
		_freeze_units()
		await _frame()
	var ends: Array[Vector3] = [_unit(2).global_position, _unit(7).global_position]
	_stop_all()
	_selection.clear_selection()
	await _frame()
	return ends


# --- The checks ---

## Checks what is drawn for the selected units against their accepted plans:
## - the drawn pieces are exactly the remaining route of each moving unit (its own piece from where
##   it stands, then its plan), with pieces that several units share drawn once;
## - the marks are exactly the ends of the ordered destinations, the final and active flags included;
## - every drawn piece keeps a capsule radius from every solid, and every transform is finite.
func _check_drawn_routes(label: String) -> void:
	var expected_pieces: Array = []
	var expected_marks: Array = []
	var shared: Dictionary = {}
	var any_moving: bool = false
	for number: int in _selected_numbers():
		var queue: OrderQueue = _queue(number)
		if queue.is_idle():
			continue
		any_moving = true
		var plans: Array[PackedVector3Array] = queue.get_planned_paths()
		var unit: Node3D = _unit(number)
		var first: PackedVector3Array = plans[0]
		var next: int = _next_index(first, unit.global_position)
		# The first piece runs from the unit to its next corner; nothing if it stands on it.
		if next < first.size() and _xz(unit.global_position).distance_to(_xz(first[next])) >= 0.01:
			expected_pieces.append([unit.global_position, first[next]])
		for index: int in range(next, first.size() - 1):
			_add_shared(expected_pieces, shared, first[index], first[index + 1])
		for plan_index: int in range(1, plans.size()):
			var plan: PackedVector3Array = plans[plan_index]
			for index: int in plan.size() - 1:
				_add_shared(expected_pieces, shared, plan[index], plan[index + 1])
		for plan_index: int in plans.size():
			_add_mark(expected_marks, plans[plan_index][-1], plan_index == 0,
				plan_index == plans.size() - 1)

	var shown: bool = any_moving and (_overlay.show_passive_routes or _overlay.get_emphasis() > 0.0)
	_check(_overlay.visible == shown, "%s: shown only while a selected unit moves (%s)" % [label, shown])
	if not shown:
		return

	var drawn: Array = _pairs(_overlay.get_drawn_legs())
	_check(drawn.size() == expected_pieces.size(),
		"%s: %d pieces drawn, %d on the plans" % [label, drawn.size(), expected_pieces.size()])
	_check(_match_pairs(drawn, expected_pieces),
		"%s: the drawn pieces are the remaining planned route (drawn %s, planned %s)" % [
			label, _describe_pairs(drawn), _describe_pairs(expected_pieces)])

	var marks: Array[Dictionary] = _overlay.get_drawn_markers()
	_check(marks.size() == expected_marks.size(),
		"%s: %d marks drawn, %d destinations" % [label, marks.size(), expected_marks.size()])
	_check(_match_marks(marks, expected_marks),
		"%s: marks at the ordered destinations only, flags right (drawn %s, planned %s)" % [
			label, _describe_marks(marks), _describe_marks(expected_marks)])

	var worst: float = INF
	var finite: bool = true
	for pair: Array in drawn:
		finite = finite and pair[0].is_finite() and pair[1].is_finite()
		for rect: Rect2 in _rects:
			worst = minf(worst, NavGeo.segment_rect_distance(_xz(pair[0]), _xz(pair[1]), rect))
	_check(finite, "%s: every drawn point is finite" % label)
	_check(worst >= NavigationProfile.CAPSULE_RADIUS - 0.001,
		"%s: no drawn piece touches a solid (closest %.3f m)" % [label, worst])
	if " step " not in label:
		var closest: String = "-" if drawn.is_empty() else "%.2f m" % worst
		_rows.append("| %s | %d | %d | %d | %d | %s |" % [label, expected_pieces.size(), drawn.size(),
			expected_marks.size(), marks.size(), closest])


## The comparison of the checked states: planned and drawn pieces and marks, and the closest drawn
## piece to any solid (XZ). The planned counts come from the accepted plans, not from the overlay.
func _print_table() -> void:
	print("| Checked state | Planned pieces | Drawn pieces | Planned marks | Drawn marks | Closest to a solid |")
	print("|---|---|---|---|---|---|")
	for row: String in _rows:
		print(row)


## Where a unit stands on its plan, in terms of the next point it has not reached yet: the first point
## whose arc length is beyond the unit's own arc length. Uses only the plan and the position.
func _next_index(path: PackedVector3Array, at: Vector3) -> int:
	# The arc length of the unit: its nearest point on the plan, measured from the start.
	var arc_of_unit: float = 0.0
	var best_gap: float = INF
	var arc: float = 0.0
	for index: int in range(1, path.size()):
		var a: Vector2 = _xz(path[index - 1])
		var b: Vector2 = _xz(path[index])
		var closest: Vector2 = Geometry2D.get_closest_point_to_segment(_xz(at), a, b)
		var gap: float = _xz(at).distance_to(closest)
		if gap < best_gap:
			best_gap = gap
			arc_of_unit = arc + a.distance_to(closest)
		arc += a.distance_to(b)
	# The first point strictly ahead of the unit.
	arc = 0.0
	for index: int in range(1, path.size()):
		arc += _xz(path[index - 1]).distance_to(_xz(path[index]))
		if arc > arc_of_unit + 0.001:
			return index
	return path.size()


## Adds one piece unless an identical one (to the millimetre) is already there.
func _add_shared(pieces: Array, shared: Dictionary, from: Vector3, to: Vector3) -> void:
	if _xz(from).distance_to(_xz(to)) < 0.01:
		return
	var key: Array = [_grid(from), _grid(to)]
	if shared.has(key):
		return
	shared[key] = true
	pieces.append([from, to])


func _add_mark(marks: Array, point: Vector3, active: bool, final: bool) -> void:
	for mark: Dictionary in marks:
		if _same_xz(mark["point"], point, MARK_MERGE):
			mark["active"] = mark["active"] or active
			mark["final"] = mark["final"] or final
			return
	marks.append({"point": point, "active": active, "final": final})


## Short text of pieces and marks, for a failure message only.
func _describe_pairs(pairs: Array) -> String:
	var text: PackedStringArray = []
	for pair: Array in pairs:
		text.append("(%.2f,%.2f)>(%.2f,%.2f)" % [pair[0].x, pair[0].z, pair[1].x, pair[1].z])
	return "[%s]" % ", ".join(text)


func _describe_marks(marks: Array) -> String:
	var text: PackedStringArray = []
	for mark: Dictionary in marks:
		var point: Vector3 = mark["point"]
		text.append("(%.2f,%.2f)%s%s" % [point.x, point.z,
			" active" if mark["active"] else "", " final" if mark["final"] else ""])
	return "[%s]" % ", ".join(text)


## Pairs of points drawn by the overlay, as arrays [from, to].
func _pairs(points: PackedVector3Array) -> Array:
	var pairs: Array = []
	for index: int in range(0, points.size() - 1, 2):
		pairs.append([points[index], points[index + 1]])
	return pairs


## Every expected piece matched by one drawn piece, and no drawn piece left over (greedy, in XZ).
func _match_pairs(drawn: Array, expected: Array) -> bool:
	if drawn.size() != expected.size():
		return false
	var used: PackedByteArray = PackedByteArray()
	used.resize(drawn.size())
	for want: Array in expected:
		var found: bool = false
		for index: int in drawn.size():
			if used[index] == 0 and _same_xz(drawn[index][0], want[0], MATCH_TOLERANCE) \
					and _same_xz(drawn[index][1], want[1], MATCH_TOLERANCE):
				used[index] = 1
				found = true
				break
		if not found:
			return false
	return true


func _match_marks(drawn: Array[Dictionary], expected: Array) -> bool:
	for mark: Dictionary in drawn:
		var found: bool = false
		for want: Dictionary in expected:
			if _same_xz(mark["point"], want["point"], MATCH_TOLERANCE) \
					and mark["active"] == want["active"] and mark["final"] == want["final"]:
				found = true
				break
		if not found:
			return false
	return true


func _same_marks(a: Array[Dictionary], b: Array[Dictionary]) -> bool:
	if a.size() != b.size():
		return false
	for mark: Dictionary in a:
		var found: bool = false
		for other: Dictionary in b:
			if _same_xz(mark["point"], other["point"], MATCH_TOLERANCE) \
					and mark["active"] == other["active"] and mark["final"] == other["final"]:
				found = true
		if not found:
			return false
	return true


# --- Helpers ---

## Opens the lab and waits until its map is in use.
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
	_overlay = null
	await process_frame
	await process_frame


## Makes the test helpers of test_base point at this lab's battlefield.
func _adopt(lab: NavigationLab) -> void:
	_main = lab.main
	_rig = _main.get_node("CameraRig") as CameraRig
	_rig.edge_pan_enabled = false
	_selection = _main.get_node("Selection") as Selection
	_box = _selection.get_node("CanvasLayer/SelectionBox") as SelectionBox


## Makes the unit's Mover stop on its own clock: only _walk() and the tests move units.
func _freeze_units() -> void:
	for number: int in range(1, 11):
		var mover: Mover = _mover_of(number)
		if mover != null:
			mover.set_process(false)


## One fixed step for every walking unit, without waiting for a frame.
func _advance_units() -> void:
	for number: int in range(1, 11):
		var mover: Mover = _mover_of(number)
		if mover != null:
			mover.advance(STEP)
	_freeze_units()


## Walks `steps` fixed steps, one frame each. With `check_every` > 0 the drawn routes are checked
## every that many steps.
func _walk(steps: int, check_every: int = 0, label: String = "walk") -> void:
	for step: int in steps:
		_advance_units()
		await _frame()
		if check_every > 0 and (step + 1) % check_every == 0:
			_check_drawn_routes("%s, step %d" % [label, step + 1])


func _mover_of(number: int) -> Mover:
	var unit: Node3D = _unit(number)
	if unit == null:
		return null
	return OrderQueue.find_for(unit).mover


## Gives orders to the lab's units through the real dispatcher, then freezes them.
func _order(numbers: Array[int], points: Array[Vector3], mode: MoveCommand.QueueMode = REPLACE) -> void:
	var units: Array[Node3D] = []
	for number: int in numbers:
		units.append(_unit(number))
	for point: Vector3 in points:
		var accepted: int = _lab.commands.submit(MoveCommand.new(point, mode), units)
		_check(accepted == units.size(), "%d of %d units take the order to %s" % [accepted, units.size(), point])
		mode = APPEND
	_freeze_units()


## Cancels every order of the lab's units (without a frame).
func _stop_all() -> void:
	for number: int in range(1, 11):
		var unit: Node3D = _unit(number)
		if unit != null:
			OrderQueue.find_for(unit).cancel_orders()
	_freeze_units()


## Cancels a unit's orders and puts it at a point (no frame).
func _restart(number: int, at: Vector3) -> void:
	var unit: Node3D = _unit(number)
	OrderQueue.find_for(unit).cancel_orders()
	unit.global_position = at


## The plan of the active order: the accepted planner output.
func _planned_of(number: int) -> PackedVector3Array:
	return OrderQueue.find_for(_unit(number)).get_planned_paths()[0]


## Where the last accepted order of a unit ends (its effective point).
func _last_end(number: int) -> Vector3:
	var plans: Array[PackedVector3Array] = OrderQueue.find_for(_unit(number)).get_planned_paths()
	return plans[-1][-1]


## How many pieces the GPU draws now.
func _piece_count() -> int:
	return _overlay.get_drawn_legs().size() >> 1


func _free_bare(entity: Node) -> void:
	if is_instance_valid(entity):
		entity.get_parent().remove_child(entity)
		entity.free()


func _count(signal_source: Signal) -> Array[int]:
	var counter: Array[int] = [0]
	signal_source.connect(func() -> void: counter[0] += 1)
	return counter


## Completions of one queue, as a list (only its size matters).
func _count_completions(queue: OrderQueue) -> Array[int]:
	var completed: Array[int] = []
	queue.order_completed.connect(func(_finished: MoveCommand) -> void: completed.append(1))
	return completed


func _bare_mover(speed: float) -> Mover:
	var entity := Node3D.new()
	var mover := Mover.new()
	mover.entity = entity
	mover.move_speed = speed
	entity.add_child(mover)
	root.add_child(entity)
	return mover


## A visual-free entity with a Mover and an OrderQueue, at the origin.
func _bare_queue() -> OrderQueue:
	var entity := Node3D.new()
	var mover := Mover.new()
	mover.name = "Mover"
	mover.entity = entity
	mover.move_speed = 3.0
	var queue := OrderQueue.new()
	queue.name = "OrderQueue"
	queue.mover = mover
	entity.add_child(mover)
	entity.add_child(queue)
	root.add_child(entity)
	return queue


## The colour the line shader was given (the material of this overlay alone).
func _line_colour() -> Color:
	return (_overlay.legs.material_override as ShaderMaterial).get_shader_parameter(&"line_color")


func _mark_colour() -> Color:
	return (_overlay.markers.material_override as ShaderMaterial).get_shader_parameter(&"waypoint_color")


func _xz(point: Vector3) -> Vector2:
	return Vector2(point.x, point.z)


func _same_xz(a: Vector3, b: Vector3, tolerance: float) -> bool:
	return _xz(a).distance_to(_xz(b)) <= tolerance


func _grid(point: Vector3) -> Vector2i:
	return Vector2i(roundi(point.x * 1000.0), roundi(point.z * 1000.0))
