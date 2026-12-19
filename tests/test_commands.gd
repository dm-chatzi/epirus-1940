extends "res://tests/test_base.gd"
## Automated tests for commands, order queues and movement.
## Run: <godot console exe> --headless --path . --script res://tests/test_commands.gd
##
## Gameplay tests build bare entities with no scene, camera, selection or visuals,
## and step time by hand, so they are exact and independent of the frame rate.
## Input tests use the real main scene.

## Simulated seconds per step.
const STEP: float = 0.05
const REPLACE: MoveCommand.QueueMode = MoveCommand.QueueMode.REPLACE
const APPEND: MoveCommand.QueueMode = MoveCommand.QueueMode.APPEND

# Gameplay world under test, set by _make_world().
var _world: Node3D
var _commands: CommandDispatcher
var _accepted: Array[int] = [] # recipient count of each accepted command
var _last_accepted: Command # as announced by the dispatcher


func _run() -> void:
	for test: Callable in [
		_test_basic_movement, _test_queued_movement, _test_many_waypoints, _test_stop,
		_test_independent_recipients, _test_invalid_commands, _test_listeners_that_submit,
		_test_read_only_commands, _test_shared_orders, _test_accepted_signals,
		_test_destination_height, _test_moved_ground,
	]:
		_make_world()
		test.call()
		_world.free()
	_make_world()
	await _test_removal()
	_world.free()

	await _load_main()
	await _test_player_orders()
	await _test_stop_key()
	await _test_suppressed_input()
	await _test_confirmation()
	await _test_visuals_on_moved_ground()
	await _test_routes()
	await _test_route_cleanup()
	await _test_passive_routes()
	await _test_emphasis_transition()
	await _test_passive_cleanup()
	await _test_without_visuals()


# --- Gameplay, without input or visuals ---

func _test_basic_movement() -> void:
	_check(root.get_camera_3d() == null, "gameplay tests run without a camera")
	var a: Node3D = _make_entity(Vector3.ZERO)
	var b: Node3D = _make_entity(Vector3(0, 0, 5))
	_check(_submit_move(Vector3(3, 0, 0), [a]) == 1, "one recipient accepts")
	_check(not _queue_of(a).is_idle() and _queue_of(b).is_idle(), "only the recipient is ordered")
	_simulate(0.5)
	_check(a.global_position.is_equal_approx(Vector3(1.5, 0, 0)), "moves in a line at 3 m/s")
	_check((-a.global_basis.z).is_equal_approx(Vector3.RIGHT), "faces the way it walks")
	_simulate(1.0)
	_check(a.global_position == Vector3(3, 0, 0), "stops exactly at the destination")
	_check(_queue_of(a).is_idle() and _queue_of(a).get_active_order() == null, "idle after arrival")

	_check(_submit_move(Vector3(9, 0, 0), [a, b]) == 2, "several recipients accept")
	_check(_accepted == [1, 2], "one notification per command")
	_simulate(0.5)
	_submit_move(Vector3(0, 0, 0), [a, b])
	_check(_queue_of(a).get_order_count() == 1, "replacing leaves one order")
	_simulate(10.0)
	_check(a.global_position == Vector3.ZERO and b.global_position == Vector3.ZERO, "replaced")
	_check(_submit_move(Vector3.ONE, []) == 0, "no recipients: rejected")
	_check(_accepted.size() == 3, "no recipients: no notification")


func _test_queued_movement() -> void:
	var a: Node3D = _make_entity(Vector3.ZERO)
	var queue: OrderQueue = _queue_of(a)
	var done: Array[Vector3] = []
	queue.order_completed.connect(func(order: MoveCommand) -> void:
		done.append(order.get_destination())
	)
	var points: Array[Vector3] = [
		Vector3(1, 0, 0), Vector3(1, 0, 2), Vector3(1, 0, 2), Vector3(-1, 0, 2), Vector3.ZERO
	]
	_submit_move(points[0], [a], APPEND)
	_check(queue.get_active_order().get_destination() == points[0], "append while idle starts at once")
	for i: int in range(1, points.size()):
		_submit_move(points[i], [a], APPEND)
	_check(queue.get_active_order().get_destination() == points[0], "append keeps the active order")
	_check(queue.get_pending_orders().size() == 4, "four pending")
	queue.get_pending_orders().clear()
	_check(queue.get_order_count() == 5, "pending orders are returned as a copy")
	_simulate(0.5)
	_check(queue.get_active_order().get_destination() == points[1], "arrival starts the next order")
	_simulate(10.0)
	_check(done == points, "every waypoint once, in order, even identical ones")
	_check(queue.is_idle() and a.global_position == Vector3.ZERO, "idle at the last waypoint")

	for point: Vector3 in points:
		_submit_move(point, [a], APPEND)
	_submit_move(Vector3(0, 0, -2), [a])
	_check(queue.get_order_count() == 1, "replace clears the pending orders")
	done.clear()
	_simulate(10.0)
	_check(done == [Vector3(0, 0, -2)], "dropped orders never run or complete")


func _test_many_waypoints() -> void:
	var a: Node3D = _make_entity(Vector3.ZERO)
	var queue: OrderQueue = _queue_of(a)
	var counter: Array[int] = [0]
	queue.order_completed.connect(func(_order: MoveCommand) -> void: counter[0] += 1)
	for i: int in 2000:
		_submit_move(Vector3.ZERO, [a], APPEND)
	_check(counter[0] == 0, "zero-distance orders do not complete inside submit()")
	_mover_of(a).advance(STEP)
	_check(counter[0] == 1, "at most one completion per step, so no recursion")
	for i: int in 1999:
		_mover_of(a).advance(STEP)
	_check(counter[0] == 2000 and queue.is_idle(), "2000 zero-distance orders finish")

	counter[0] = 0
	for i: int in 200:
		_submit_move(Vector3(0.1 * (i % 2 + 1), 0, 0), [a], APPEND)
	_simulate(30.0)
	_check(counter[0] == 200 and queue.is_idle(), "200 short legs finish")


func _test_stop() -> void:
	var a: Node3D = _make_entity(Vector3.ZERO)
	var b: Node3D = _make_entity(Vector3.ZERO)
	var queue: OrderQueue = _queue_of(a)
	var events: Array[String] = []
	queue.order_completed.connect(func(_order: MoveCommand) -> void: events.append("completed"))
	queue.orders_changed.connect(func() -> void: events.append("changed"))
	_check(_stop([a]) == 1 and events.is_empty(), "stopping an idle unit is silent")

	_submit_move(Vector3(5, 0, 0), [a, b])
	_submit_move(Vector3(9, 0, 0), [a, b], APPEND)
	_simulate(0.5)
	events.clear()
	var stopped_at: Vector3 = a.global_position
	_stop([a])
	_check(queue.is_idle() and queue.get_pending_orders().is_empty(), "stop drops all orders")
	_check(events == ["changed"], "stop notifies once and completes nothing")
	_stop([a])
	_stop([a])
	_check(events == ["changed"], "repeated stops are silent")
	_simulate(10.0)
	_check(a.global_position == stopped_at, "no movement after stop")
	_check(b.global_position == Vector3(9, 0, 0), "others are not affected")
	_submit_move(Vector3(0, 0, 1), [a], APPEND)
	_simulate(5.0)
	_check(a.global_position == Vector3(0, 0, 1), "new orders work after stop")


func _test_independent_recipients() -> void:
	var near: Node3D = _make_entity(Vector3(1, 0, 0))
	var far: Node3D = _make_entity(Vector3(8, 0, 0))
	_submit_move(Vector3.ZERO, [near, far])
	_submit_move(Vector3(0, 0, 3), [near, far], APPEND)
	_simulate(0.5)
	_check(_queue_of(near).get_order_count() == 1, "the near one is on its second order")
	_check(_queue_of(far).get_order_count() == 2, "the far one is still on its first")
	_submit_move(Vector3(8, 0, 8), [far])
	_check(
		_queue_of(near).get_active_order().get_destination() == Vector3(0, 0, 3),
		"queues are separate"
	)
	_stop([near])
	_check(not _queue_of(far).is_idle(), "stopping one keeps the other going")
	_simulate(10.0)
	_check(far.global_position == Vector3(8, 0, 8), "the other arrives")


func _test_invalid_commands() -> void:
	var a: Node3D = _make_entity(Vector3.ZERO)
	_submit_move(Vector3(5, 0, 0), [a])
	_submit_move(Vector3(5, 0, 5), [a], APPEND)
	var before: Array[MoveCommand] = _orders_of(a)
	_accepted.clear()
	for bad: Vector3 in [Vector3(50.1, 0, 0), Vector3(0, 0, -51), Vector3(NAN, 0, 0), Vector3(INF, 0, 0)]:
		for mode: MoveCommand.QueueMode in [REPLACE, APPEND]:
			_check(_submit_move(bad, [a], mode) == 0, "%s is rejected" % bad)
	_check(_orders_of(a) == before, "rejected orders change nothing")
	_check(_accepted.is_empty(), "rejected orders are not announced")
	_check(_submit_move(Vector3(50, 0, 50), [a], APPEND) == 1, "the map corner is valid")

	var plain := Node3D.new()
	_world.add_child(plain)
	_check(_submit_move(Vector3.ZERO, [plain]) == 0, "an entity that cannot move is skipped")
	var dying: Node3D = _make_entity(Vector3.ZERO)
	dying.queue_free()
	var freed: Node3D = _make_entity(Vector3.ZERO)
	var mixed: Array[Node3D] = [plain, null, dying, freed, a, a]
	freed.free()
	_check(_submit_move(Vector3.ONE, mixed, REPLACE) == 1, "only valid recipients, each once")
	_submit_move(Vector3.ZERO, mixed, APPEND)
	_check(_queue_of(a).get_order_count() == 2, "a duplicate recipient gets one order")

	print("(One error about an unknown command is expected here.)")
	_check(_commands.submit(null, [a]) == 0, "a null command is rejected")
	_check(_recorder.messages.size() == 1, "a null command is reported")
	_recorder.messages.clear()


## Listeners may give new orders from inside a signal.
func _test_listeners_that_submit() -> void:
	var a: Node3D = _make_entity(Vector3.ZERO)
	var queue: OrderQueue = _queue_of(a)
	var done: Array[Vector3] = []
	var react: Array[Callable] = [func() -> void: pass]
	queue.order_completed.connect(func(order: MoveCommand) -> void:
		done.append(order.get_destination())
		react[0].call()
	)
	react[0] = func() -> void:
		if done.size() == 1:
			_submit_move(Vector3(0, 0, 4), [a])
	_submit_move(Vector3(1, 0, 0), [a])
	_submit_move(Vector3(2, 0, 0), [a], APPEND)
	_simulate(10.0)
	_check(done == [Vector3(1, 0, 0), Vector3(0, 0, 4)], "replacing on arrival drops the old queue")

	done.clear()
	react[0] = func() -> void: _stop([a])
	_submit_move(Vector3(1, 0, 4), [a])
	_submit_move(Vector3(2, 0, 4), [a], APPEND)
	_simulate(10.0)
	_check(done == [Vector3(1, 0, 4)] and queue.is_idle(), "stopping on arrival holds")

	done.clear()
	react[0] = func() -> void: pass
	for i: int in 50:
		_submit_move(Vector3(9, 0, 9), [a])
		_submit_move(Vector3(9, 0, 8), [a], APPEND)
		_stop([a])
	_submit_move(a.global_position + Vector3(0.3, 0, 0), [a])
	_simulate(5.0)
	_check(done.size() == 1, "rapid replace and stop leave no stale arrivals")


func _test_removal() -> void:
	var a: Node3D = _make_entity(Vector3.ZERO)
	var b: Node3D = _make_entity(Vector3(0, 0, 5))
	var command := MoveCommand.new(Vector3(9, 0, 0))
	_commands.submit(command, [a, b])
	_submit_move(Vector3(9, 0, 9), [a, b], APPEND)
	var queue: WeakRef = weakref(_queue_of(a))
	a.queue_free()
	await _frame()
	_check(queue.get_ref() == null, "removing a moving unit frees its queue")
	_check(_submit_move(Vector3(0, 0, 9), [b]) == 1, "the others still take orders")
	_check(command.get_reference_count() == 1, "dropped commands are not kept alive")


# --- Accepted orders cannot be changed ---

## Tries to change a command the way a careless caller would. A plain assignment stops
## with a script error, so this uses set(), which ignores unknown names silently.
func _tamper(order: MoveCommand) -> void:
	order.set(&"destination", Vector3(90, 0, 2))
	order.set(&"queue_mode", REPLACE if order.get_queue_mode() == APPEND else APPEND)


func _test_read_only_commands() -> void:
	for command: Command in [MoveCommand.new(Vector3.ONE), StopCommand.new()]:
		var script: Script = command.get_script()
		for property: Dictionary in script.get_script_property_list():
			if property.usage & PROPERTY_USAGE_SCRIPT_VARIABLE:
				_check(
					(property.name as String).begins_with("_"),
					"commands have no public variables, found '%s'" % property.name
				)
	var move := MoveCommand.new(Vector3(1, 2, 3), APPEND)
	_tamper(move)
	_check(move.get_destination() == Vector3(1, 2, 3), "a destination cannot be assigned")
	_check(move.get_queue_mode() == APPEND, "a queue mode cannot be assigned")
	var point: Vector3 = move.get_destination()
	point.x = 90.0
	_check(move.get_destination() == Vector3(1, 2, 3), "a read destination is a copy")


## Reproduces the review finding: one unit's pending order sent two units to (90, 0, 2).
func _test_shared_orders() -> void:
	var a: Node3D = _make_entity(Vector3.ZERO)
	var b: Node3D = _make_entity(Vector3(0, 0, 2))
	var first := MoveCommand.new(Vector3(2, 0, 0))
	var second := MoveCommand.new(Vector3(2, 0, 2), APPEND)
	_commands.submit(first, [a, b])
	_commands.submit(second, [a, b])
	_check(_orders_of(a) == _orders_of(b), "recipients share the accepted commands")
	_check(not first in _orders_of(a) and not second in _orders_of(a), "but not the sender's own")

	# Even a sender that ignores the rules and writes a private field only changes
	# the object it kept.
	first.set(&"_destination", Vector3(90, 0, 2))
	second.set(&"_destination", Vector3(90, 0, 2))
	second.set(&"_queue_mode", REPLACE)
	_check(first.get_destination() == Vector3(90, 0, 2), "the sender's own object did change")
	_tamper(_queue_of(a).get_active_order())
	_tamper(_queue_of(a).get_pending_orders()[0])

	var exposed: Array[MoveCommand] = _queue_of(a).get_pending_orders()
	exposed[0] = MoveCommand.new(Vector3(90, 0, 2))
	exposed.append(exposed[0])
	exposed.reverse()
	for entity: Node3D in [a, b]:
		var queue: OrderQueue = _queue_of(entity)
		_check(queue.get_active_order().get_destination() == Vector3(2, 0, 0), "active order kept")
		_check(queue.get_pending_orders().size() == 1, "pending list kept")
		var pending: MoveCommand = queue.get_pending_orders()[0]
		_check(pending.get_destination() == Vector3(2, 0, 2), "pending order kept")
		_check(pending.get_queue_mode() == APPEND, "pending queue mode kept")
	_simulate(1.0)
	_check(_queue_of(b).get_order_count() > 0, "still on the way")
	_simulate(10.0)
	for entity: Node3D in [a, b]:
		_check(entity.global_position == Vector3(2, 0, 2), "both arrive where they were sent")

	# A command can be sent again: every submission is checked on its own.
	_check(_commands.submit(first, [a]) == 0, "a changed command is checked again when resent")
	var reused := MoveCommand.new(Vector3(4, 0, 0), APPEND)
	_commands.submit(reused, [a])
	_commands.submit(reused, [a])
	_check(_queue_of(a).get_order_count() == 2, "an unchanged command can be sent twice")

	var accepted: WeakRef = weakref(_queue_of(a).get_active_order())
	_last_accepted = null
	_stop([a])
	_check(accepted.get_ref() == null, "dropped accepted commands are not kept alive")


func _test_accepted_signals() -> void:
	var a: Node3D = _make_entity(Vector3.ZERO)
	var b: Node3D = _make_entity(Vector3(0, 0, 2))
	var completed: Array[MoveCommand] = []
	_commands.command_accepted.connect(func(command: Command, _count: int) -> void:
		if command is MoveCommand:
			_tamper(command as MoveCommand)
	)
	_queue_of(a).order_completed.connect(func(order: MoveCommand) -> void:
		completed.append(order)
		_tamper(order)
	)
	_submit_move(Vector3(3, 0, 0), [a, b])
	_check(_last_accepted == _queue_of(a).get_active_order(), "the units' own order is announced")
	_submit_move(Vector3(3, 0, 3), [a, b], APPEND)
	var orders: Array[MoveCommand] = _orders_of(a)
	_check(_last_accepted == orders[1], "also when it is appended")
	_simulate(10.0)
	_check(completed == orders, "completed orders are the accepted ones")
	_check(completed[0].get_destination() == Vector3(3, 0, 0), "and cannot be changed by listeners")
	_check(a.global_position == Vector3(3, 0, 3), "listeners cannot redirect the unit")
	_check(b.global_position == Vector3(3, 0, 3), "or another recipient")
	_stop([a])
	_check(_last_accepted is StopCommand, "stop is announced too")


# --- Destinations are on the ground ---

func _test_destination_height() -> void:
	var a: Node3D = _make_entity(Vector3.ZERO)
	for height: float in [100.0, -100.0, 0.0]:
		for mode: MoveCommand.QueueMode in [REPLACE, APPEND]:
			var sent := MoveCommand.new(Vector3(1, height, 2), mode)
			_check(_commands.submit(sent, [a]) == 1, "height %s is accepted" % height)
			_check(
				_orders_of(a).back().get_destination() == Vector3(1, 0, 2),
				"height %s is placed on the ground" % height
			)
			_check(
				(_last_accepted as MoveCommand).get_destination() == Vector3(1, 0, 2),
				"height %s: the placed destination is announced" % height
			)
			_check(sent.get_destination().y == height, "the sender's command is not changed")

	var before: Array[MoveCommand] = _orders_of(a)
	_accepted.clear()
	for value: float in [NAN, INF, -INF]:
		for axis: int in 3:
			var bad := Vector3.ZERO
			bad[axis] = value
			for mode: MoveCommand.QueueMode in [REPLACE, APPEND]:
				_check(_submit_move(bad, [a], mode) == 0, "%s is rejected, not corrected" % bad)
	_check(_submit_move(Vector3(51, 100, 0), [a]) == 0, "height does not help outside the map")
	_check(_orders_of(a) == before and _accepted.is_empty(), "rejected ones change nothing")


func _test_moved_ground() -> void:
	_commands.ground.position = Vector3(20, 2.5, 0)
	var a: Node3D = _make_entity(Vector3(60, 2.5, 0))
	_check(_submit_move(Vector3(65, 0, 0), [a]) == 1, "the boundaries move with the ground")
	_check(_submit_move(Vector3(65, 100, 3), [a], APPEND) == 1, "for any height")
	_check(_submit_move(Vector3(-31, 2.5, 0), [a]) == 0, "the old boundaries are gone")
	var points: Array[Vector3] = []
	for order: MoveCommand in _orders_of(a):
		points.append(order.get_destination())
	_check(points == [Vector3(65, 2.5, 0), Vector3(65, 2.5, 3)], "orders are on the moved ground")
	_simulate(10.0)
	_check(a.global_position == points[1], "the unit ends exactly at the accepted destination")


# --- Player input, on the real main scene ---

func _test_player_orders() -> void:
	var p: Array[Vector3] = [Vector3(1, 0, 6), Vector3(4, 0, 6), Vector3(-4, 0, 6)]
	_right_click(_screen(p[0]))
	_check(_is_moving(1) == false, "right click without selection does nothing")

	_click(_at(1))
	_click(_at(2), true)
	_right_click(_screen(p[0]), true)
	_right_click(_screen(p[1]), true)
	_check(_near(1, [p[0], p[1]]) and _near(2, [p[0], p[1]]), "shift + right click appends")
	_right_click(_screen(p[2]))
	_check(_near(1, [p[2]]) and _near(2, [p[2]]), "right click replaces")
	_right_click(_screen(p[0]), true)
	_right_click(_screen(Vector3(0, 0, -60)), true)
	_right_click(_screen(Vector3(0, 0, -60)))
	_check(_near(1, [p[2], p[0]]), "clicks outside the map change nothing")
	_check_selected([1, 2], "orders keep the selection")

	_key_event(KEY_SHIFT, true)
	_key_event(KEY_SHIFT, false)
	_click(_at(3))
	_right_click(_screen(p[1]))
	_check(_near(1, [p[2], p[0]]), "a deselected unit keeps its own orders")
	_check(_near(3, [p[1]]), "the new selection gets the new order")
	_rig.position.x += 10.0
	await _frame()
	_check(_near(1, [p[2], p[0]]), "moving the camera does not change orders")
	_rig.position.x = 0.0
	await _frame()
	_stop_units()


func _test_stop_key() -> void:
	_key(KEY_X)
	_click(_at(1))
	_click(_at(2), true)
	_order_away([1, 2, 3])
	_key(KEY_X)
	_check(not _is_moving(1) and not _is_moving(2), "X stops the selected units")
	_check(_is_moving(3), "X leaves the others alone")
	_check_selected([1, 2], "X keeps the selection")

	_order_away([1])
	_key_event(KEY_X, true, true)
	_check(_is_moving(1), "keyboard echo does not stop")
	var greek := InputEventKey.new()
	greek.keycode = 0x03A7 as Key # capital chi, what X types on a Greek layout
	greek.physical_keycode = KEY_X
	greek.pressed = true
	root.push_input(greek, true)
	_check(not _is_moving(1), "X works on a Greek layout")

	_order_away([1])
	var edit := LineEdit.new()
	root.add_child(edit)
	edit.grab_focus()
	edit.edit()
	var typed := InputEventKey.new()
	typed.keycode = KEY_X
	typed.physical_keycode = KEY_X
	typed.unicode = "x".unicode_at(0)
	typed.pressed = true
	root.push_input(typed, true)
	_check(edit.text == "x" and _is_moving(1), "typing X in a text field does not stop units")
	edit.free()
	_stop_units()


func _test_suppressed_input() -> void:
	_click(_at(1))
	var point: Vector2 = _empty_ground()
	for shift: bool in [false, true]:
		_start_drag(_rect_around([2, 3]))
		_right_click(point, shift)
		_check(not _is_moving(1), "no order during a drag, shift %s" % shift)
		_key(KEY_ESCAPE)
		_press(_at(2))
		_right_click(point, shift)
		_check(not _is_moving(1), "no order during a pending click, shift %s" % shift)
		_key(KEY_ESCAPE)
		_push_button(point, MOUSE_BUTTON_RIGHT, shift, true, 0, true)
		_check(not _is_moving(1), "no order during camera rotation, shift %s" % shift)
		_push_button(point, MOUSE_BUTTON_RIGHT, shift, true, MOUSE_BUTTON_MASK_MIDDLE)
		_check(not _is_moving(1), "no order during camera pan, shift %s" % shift)

	_order_away([1])
	_start_drag(_rect_around([2, 3]))
	_key(KEY_X)
	_check(_is_moving(1), "X is ignored during a drag")
	_key(KEY_ESCAPE)
	_key(KEY_X)
	_check(not _is_moving(1), "X works again after the drag")

	var panel := Panel.new()
	panel.position = point - Vector2(20, 20)
	panel.size = Vector2(40, 40)
	root.add_child(panel)
	await process_frame
	_right_click(point)
	_check(not _is_moving(1), "right click on UI gives no order")
	panel.free()


# --- Visualization logic (what is drawn; how it looks needs human eyes) ---

func _test_confirmation() -> void:
	var markers: Node = _main.get_node("MoveConfirmation")
	await _wait_until_empty(markers)
	_key(KEY_ESCAPE)
	_right_click(_empty_ground())
	_check(markers.get_child_count() == 0, "no marker without a selection")
	_click(_at(1))
	_click(_at(2), true)
	_right_click(_empty_ground())
	_check(markers.get_child_count() == 1, "one marker for a group order")
	var marker := markers.get_child(0) as MoveMarker
	var order: MoveCommand = _queue(1).get_active_order()
	_check(
		is_zero_approx((marker.global_position - order.get_destination()).length() - marker.vertical_offset),
		"the marker is at the destination"
	)
	_right_click(_screen(Vector3(4, 0, 6)), true)
	_check(markers.get_child_count() == 2, "an appended order gets a marker too")
	_right_click(_screen(Vector3(0, 0, -60)))
	_key(KEY_X)
	_check(markers.get_child_count() == 2, "no marker for rejected orders or stop")
	var lifetime: float = marker.lifetime
	var start: int = Time.get_ticks_msec()
	await _wait_until_empty(markers)
	var waited: float = (Time.get_ticks_msec() - start) / 1000.0
	_check(markers.get_child_count() == 0, "markers remove themselves")
	_check(absf(waited - lifetime) < 0.3, "after their lifetime, took %.2f s" % waited)


## Orders, routes and markers must all use the accepted destination.
func _test_visuals_on_moved_ground() -> void:
	var routes := _main.get_node("RouteOverlay") as RouteOverlay
	var markers: Node = _main.get_node("MoveConfirmation")
	var ground := _main.get_node("Ground") as Ground
	_selection.replace_selection([_selectable(1)])
	for height: float in [0.0, 1.5]:
		ground.position.y = height
		await _wait_until_empty(markers)
		_order([1], [Vector3(-6, 100, 20), Vector3(0, -100, 25)])
		var expected: Array[Vector3] = [Vector3(-6, height, 20), Vector3(0, height, 25)]
		for i: int in 2:
			var label: String = "ground at %s, destination %d" % [height, i]
			var marker := markers.get_child(i) as MoveMarker
			var on_ground: Vector3 = marker.position - Vector3.UP * marker.vertical_offset
			_check(_orders_of(_unit(1))[i].get_destination() == expected[i], "%s: order" % label)
			_check(on_ground.is_equal_approx(expected[i]), "%s: marker" % label)
		await _frame()
		_check(routes.get_waypoints() == expected, "ground at %s: route" % height)
		_key(KEY_X)
	ground.position.y = 0.0
	await _wait_until_empty(markers)


## With passive routes off, the overlay works only while Shift is held.
func _test_routes() -> void:
	var routes := _main.get_node("RouteOverlay") as RouteOverlay
	routes.show_passive_routes = false
	var a := Vector3(-6, 0, 20)
	var b := Vector3(0, 0, 25)
	var c := Vector3(6, 0, 20)
	var d := Vector3(-6, 0, 40)
	_click(_at(1))
	_click(_at(2), true)
	_key_event(KEY_SHIFT, false)
	_order([1, 2], [a, b, c])
	await _settle(routes)
	_check(not routes.visible and not routes.is_processing(), "hidden and idle without Shift")
	_check(not _queue(3).orders_changed.has_connections(), "unselected: not watched")

	_key_event(KEY_SHIFT, true)
	await _frame()
	_check(routes.visible, "Shift shows routes")
	_check(routes.get_waypoints() == [a, b, c], "active and pending waypoints, shared ones once")
	_check(routes.get_leg_count() == 4, "one own leg per unit, two shared")
	_order([1], [b], APPEND)
	await _frame()
	_check(routes.get_leg_count() == 5, "appending updates the route")

	_unit(1).global_position = a
	_unit(2).global_position = a
	await _frame()
	await _frame()
	_check(routes.get_waypoints() == [b, c], "a reached waypoint disappears")
	_order([1, 2], [d])
	await _frame()
	_check(routes.get_waypoints() == [d] and routes.get_leg_count() == 2, "replacing redraws")
	_order([3], [c])
	await _frame()
	_check(routes.get_waypoints() == [d], "unselected units show no route")
	_click(_at(3), true)
	_key_event(KEY_SHIFT, true)
	await _frame()
	_check(routes.get_waypoints().has(c), "selecting while Shift is held shows the route")
	_click(_at(3), true)
	_key_event(KEY_SHIFT, true)
	await _frame()
	_check(not routes.get_waypoints().has(c), "deselecting hides the route")
	_key(KEY_X)
	await _frame()
	_check(routes.get_waypoints().is_empty() and routes.get_leg_count() == 0, "stop clears it")

	_order([1], [d, b])
	await _frame()
	_key_event(KEY_SHIFT, false)
	await _settle(routes)
	_check(not routes.visible and routes.get_waypoints().is_empty(), "releasing Shift hides routes")
	_check(not routes.is_processing(), "and stops processing")
	_check(_queue(1).get_order_count() == 2, "and keeps the orders")


func _test_route_cleanup() -> void:
	var routes := _main.get_node("RouteOverlay") as RouteOverlay
	_key_event(KEY_SHIFT, true)
	await _frame()
	root.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	await _settle(routes)
	_check(not routes.visible, "losing focus hides routes")
	_key_event(KEY_SHIFT, true)
	await _frame()
	_move(_empty_ground(), 0)
	await _settle(routes)
	_check(not routes.visible, "a missed Shift release is corrected by the mouse")

	_key_event(KEY_SHIFT, true)
	var waypoint := Vector3(9, 0, 30)
	_order([1], [waypoint, Vector3(9, 0, 35)])
	await _frame()
	_check(routes.get_waypoints().has(waypoint), "route before removal")
	_unit(1).queue_free()
	await _frame()
	_check(not routes.get_waypoints().has(waypoint), "a removed unit takes its route with it")
	_key_event(KEY_SHIFT, false)
	await _settle(routes)
	routes.show_passive_routes = true


func _test_passive_routes() -> void:
	var routes := _main.get_node("RouteOverlay") as RouteOverlay
	var a := Vector3(-6, 0, 30)
	var b := Vector3(0, 0, 35)
	var c := Vector3(6, 0, 30)
	_order([2, 3], [Vector3.ZERO])
	_click(_at(2))
	_click(_at(3), true)
	_key(KEY_X)
	_click(_at(2))
	await _settle(routes)
	_check(not routes.visible and not routes.is_processing(), "a selected idle unit has no route")

	_order([2], [a, b])
	_order([3], [c])
	await _frame()
	_check(routes.visible and routes.get_emphasis() == 0.0, "passive route without Shift")
	_check(routes.get_waypoints() == [a, b], "passive shows the whole route, selected units only")
	_order([2], [c], APPEND)
	await _frame()
	_check(routes.get_waypoints() == [a, b, c] and routes.get_leg_count() == 3, "append extends it")
	_unit(2).global_position = a
	await _frame()
	_check(routes.get_waypoints() == [b, c], "a reached waypoint disappears from it")
	_order([2], [b])
	await _frame()
	_check(routes.get_waypoints() == [b] and routes.get_leg_count() == 1, "replace updates it")

	_click(_at(3))
	await _frame()
	_check(routes.get_waypoints() == [c], "selecting a moving unit shows its route")
	_check(not _queue(2).orders_changed.has_connections(), "a deselected unit is not watched")
	_check(_is_moving(2), "deselecting keeps the orders")
	_selection.clear_selection()
	await _frame()
	_check(not routes.visible and not routes.is_processing(), "no selection, no route, no work")
	_selection.replace_selection([_selectable(2)])
	await _frame()
	_check(routes.get_waypoints() == [b], "reselecting restores the route")

	_start_drag(_rect_around([3, 4]))
	await _frame()
	_check(routes.get_waypoints() == [b], "a selection preview does not change the routes")
	_key(KEY_ESCAPE)
	_key(KEY_X)
	await _frame()
	_check(not routes.visible and _queue(2).is_idle(), "stop removes the route")


func _test_emphasis_transition() -> void:
	var routes := _main.get_node("RouteOverlay") as RouteOverlay
	var a := Vector3(-6, 0, 45)
	var b := Vector3(0, 0, 40)
	_order([2], [a, b])
	await _settle(routes)
	var orders: Array[MoveCommand] = _orders_of(_unit(2))

	# Long, so that the checks land inside the transition at any frame rate.
	var duration: float = routes.transition_duration
	routes.transition_duration = 30.0
	_key_event(KEY_SHIFT, true)
	await _frame()
	await _frame()
	var rising: float = routes.get_emphasis()
	_check(rising > 0.0 and rising < 0.5, "Shift starts a gradual transition at once")
	_check(routes.visible and routes.get_waypoints() == [a, b], "same route during the transition")
	_key_event(KEY_SHIFT, false)
	_check(routes.get_emphasis() == rising, "reversing starts from the current look")
	await _frame()
	_check(routes.get_emphasis() < rising and routes.visible, "and goes back without hiding")

	routes.transition_duration = duration
	_key_event(KEY_SHIFT, true)
	await _settle(routes)
	_check(routes.get_emphasis() == 1.0, "Shift ends fully emphasized")
	_check(routes.get_waypoints() == [a, b] and routes.get_leg_count() == 2, "with the same route")
	for i: int in 21:
		_key_event(KEY_SHIFT, i % 2 == 1)
		if i % 4 == 0:
			await process_frame
	_check(routes.visible, "rapid Shift never hides the route")
	await _settle(routes)
	_check(routes.get_emphasis() == 0.0 and routes.visible, "rapid Shift ends in the last state")

	_key_event(KEY_SHIFT, true)
	await _settle(routes)
	_selection.replace_selection([_selectable(3)])
	_selection.replace_selection([_selectable(2)])
	await _frame()
	_check(routes.get_emphasis() == 1.0, "reselecting keeps the Shift state")
	root.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	await _settle(routes)
	_check(routes.get_emphasis() == 0.0 and routes.visible, "losing focus returns to passive")
	_check(_orders_of(_unit(2)) == orders, "none of this touched the orders")

	routes.transition_duration = 0.0
	_key_event(KEY_SHIFT, true)
	await _frame()
	_check(routes.get_emphasis() == 1.0, "a zero duration switches at once")
	_key_event(KEY_SHIFT, false)
	await _frame()
	routes.transition_duration = duration


func _test_passive_cleanup() -> void:
	var routes := _main.get_node("RouteOverlay") as RouteOverlay
	_check(routes.visible, "passive route before removal")
	_unit(2).queue_free()
	await _frame()
	_check(not routes.visible and routes.get_waypoints().is_empty(), "removal takes the route too")
	_check(not routes.is_processing(), "and nothing keeps running")


func _test_without_visuals() -> void:
	_main.get_node("MoveConfirmation").free()
	_main.get_node("RouteOverlay").free()
	_click(_at(4))
	_right_click(_empty_ground(), true)
	_right_click(_empty_ground(), true)
	_check(_queue(4).get_order_count() == 2, "orders work without any visuals")
	_key(KEY_X)
	_check(_queue(4).is_idle(), "stop works without any visuals")
	await _frame()


# --- Helpers ---

## Gives main-scene units exact orders, without using input.
func _order(
	numbers: Array[int], points: Array[Vector3], mode: MoveCommand.QueueMode = REPLACE
) -> void:
	var dispatcher := _main.get_node("CommandDispatcher") as CommandDispatcher
	var units: Array[Node3D] = []
	for number: int in numbers:
		units.append(_unit(number))
	for point: Vector3 in points:
		dispatcher.submit(MoveCommand.new(point, mode), units)
		mode = APPEND


## Waits until a Shift transition has finished.
func _settle(routes: RouteOverlay) -> void:
	await _frame()
	await create_timer(routes.transition_duration + 0.05).timeout
	await _frame()


## Gives up after a few seconds, so a marker that never ends fails its check.
func _wait_until_empty(parent: Node) -> void:
	var deadline: int = Time.get_ticks_msec() + 3000
	while parent.get_child_count() > 0 and Time.get_ticks_msec() < deadline:
		await process_frame


## Ground and dispatcher only: the minimum gameplay needs.
func _make_world() -> void:
	_world = Node3D.new()
	var ground := Ground.new()
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(100, 100)
	ground.mesh = mesh
	_world.add_child(ground)
	_commands = CommandDispatcher.new()
	_commands.ground = ground
	_accepted.clear()
	_last_accepted = null
	_commands.command_accepted.connect(
		func(command: Command, recipient_count: int) -> void:
			_accepted.append(recipient_count)
			_last_accepted = command
	)
	_world.add_child(_commands)
	root.add_child(_world)


func _make_entity(at: Vector3) -> Node3D:
	var entity := Node3D.new()
	var mover := Mover.new()
	mover.entity = entity
	var queue := OrderQueue.new()
	queue.mover = mover
	entity.add_child(mover)
	entity.add_child(queue)
	_world.add_child(entity)
	entity.global_position = at
	return entity


func _queue_of(entity: Node3D) -> OrderQueue:
	return OrderQueue.find_for(entity)


func _mover_of(entity: Node3D) -> Mover:
	return _queue_of(entity).mover


func _orders_of(entity: Node3D) -> Array[MoveCommand]:
	var orders: Array[MoveCommand] = [_queue_of(entity).get_active_order()]
	orders.append_array(_queue_of(entity).get_pending_orders())
	return orders


func _submit_move(
	to: Vector3, recipients: Array[Node3D], mode: MoveCommand.QueueMode = REPLACE
) -> int:
	return _commands.submit(MoveCommand.new(to, mode), recipients)


func _stop(recipients: Array[Node3D]) -> int:
	return _commands.submit(StopCommand.new(), recipients)


## Advances every entity of the gameplay world by hand.
func _simulate(seconds: float) -> void:
	for i: int in roundi(seconds / STEP):
		for child: Node in _world.get_children():
			var queue: OrderQueue = OrderQueue.find_for(child)
			if queue != null:
				queue.mover.advance(STEP)


func _order_away(numbers: Array[int]) -> void:
	_order(numbers, [Vector3(0, 0, -40)])


## True if a main-scene unit's orders go to these points (within click precision).
func _near(number: int, points: Array[Vector3]) -> bool:
	var orders: Array[MoveCommand] = _orders_of(_unit(number))
	if orders.size() != points.size():
		return false
	for i: int in points.size():
		if orders[i].get_destination().distance_to(points[i]) > 0.05:
			return false
	return true
