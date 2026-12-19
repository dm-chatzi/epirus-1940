extends "res://tests/test_base.gd"
## Automated tests for the developer tools (movement speed multiplier).
## Run: <godot console exe> --headless --path . --script res://tests/test_developer_tools.gd
##
## Movement tests step time by hand with Mover.advance(), so they are exact. Release
## builds are only simulated here, by changing the flag that OS.is_debug_build() sets.

const STEP: float = 0.05
const BASE_SPEED: float = 3.0
const FAR: Vector3 = Vector3(0, 0, -40)

var _tools: DeveloperTools
var _settings: DebugSettings
var _indicator: DeveloperIndicator


func _run() -> void:
	_test_settings()
	_test_mover_without_tools()
	_test_arrival_at_every_speed()

	await _load_main()
	_tools = _main.get_node("DeveloperTools") as DeveloperTools
	_settings = _tools.settings
	_indicator = _tools.indicator
	_test_start()
	_test_shortcut()
	_test_ui_input()
	_test_active_movement()
	_test_queue_and_stop()
	_test_spawned_unit()
	await _test_other_timing()
	await _test_indicator()
	await _test_indicator_input()
	await _test_indicator_options()
	await _test_removed_tools()
	await _test_release_build()
	_check(Engine.time_scale == 1.0, "Engine.time_scale is never changed")


# --- Without the main scene ---

func _test_settings() -> void:
	var settings := DebugSettings.new()
	_check(settings.is_available(), "available in a debug build")
	_check(settings.get_move_speed_multiplier() == 1.0, "the default is 1x")
	var seen: Array[float] = []
	for i: int in 5:
		settings.cycle_move_speed()
		seen.append(settings.get_move_speed_multiplier())
	_check(seen == [2.0, 3.0, 5.0, 1.0, 2.0], "cycles 2, 3, 5 and wraps to 1, got %s" % [seen])
	for property: Dictionary in settings.get_property_list():
		if property.usage & PROPERTY_USAGE_SCRIPT_VARIABLE:
			_check(not property.usage & PROPERTY_USAGE_STORAGE, "%s is not saved" % property.name)
	settings.reset()
	_check(settings.is_normal_move_speed(), "reset returns to 1x")


func _test_mover_without_tools() -> void:
	var mover: Mover = _make_mover(null)
	_check(mover.get_effective_speed() == BASE_SPEED, "no settings: normal speed")
	mover.move_to(Vector3(3, 0, 0))
	mover.advance(0.5)
	_check(mover.entity.position.is_equal_approx(Vector3(1.5, 0, 0)), "no settings: 3 m/s")
	mover.advance(0.6)
	_check(mover.entity.position == Vector3(3, 0, 0), "no settings: arrives")
	mover.entity.free()


func _test_arrival_at_every_speed() -> void:
	var settings := DebugSettings.new()
	var mover: Mover = _make_mover(settings)
	var arrivals: Array[int] = [0]
	mover.arrived.connect(func() -> void: arrivals[0] += 1)
	for multiplier: float in DebugSettings.MOVE_SPEED_MULTIPLIERS:
		var label: String = "x%s" % multiplier
		_check(is_equal_approx(mover.get_effective_speed(), BASE_SPEED * multiplier), label + " speed")
		_check(mover.move_speed == BASE_SPEED, label + ": base speed unchanged")
		mover.entity.position = Vector3.ZERO
		arrivals[0] = 0
		mover.move_to(Vector3(10, 0, 0))
		mover.advance(STEP)
		_check(
			is_equal_approx(mover.entity.position.x, BASE_SPEED * multiplier * STEP),
			label + ": distance of one step"
		)
		var furthest: float = 0.0
		while mover.is_moving() and furthest <= 10.0:
			mover.advance(STEP)
			furthest = maxf(furthest, mover.entity.position.x)
		_check(furthest == 10.0, label + ": never passes the destination")
		_check(mover.entity.position == Vector3(10, 0, 0), label + ": ends exactly on it")
		mover.advance(STEP)
		_check(arrivals[0] == 1, label + ": arrives once")

		mover.move_to(mover.entity.position)
		_check(arrivals[0] == 1, label + ": zero distance does not arrive inside move_to()")
		mover.advance(STEP)
		_check(arrivals[0] == 2 and not mover.is_moving(), label + ": zero distance arrives")

		# One step much longer than the way.
		mover.move_to(Vector3(10.2, 0, 0))
		mover.advance(1.0)
		_check(mover.entity.position == Vector3(10.2, 0, 0), label + ": a long step does not overshoot")
		settings.cycle_move_speed()
	mover.entity.free()


# --- Main scene ---

func _test_start() -> void:
	_check(_settings.get_move_speed_multiplier() == 1.0, "the game starts at 1x")
	_check(not _indicator.visible, "the indicator is hidden at the start")
	_check(ProjectSettings.has_setting("input/debug_cycle_move_speed"), "the action is in the InputMap")


func _test_shortcut() -> void:
	_check(_selection.get_selection_count() == 0, "nothing is selected")
	_key_event(KEY_F3, true)
	_check_multiplier(2.0, "F3 works without a selection")
	for i: int in 5:
		_key_event(KEY_F3, true, true)
	_check_multiplier(2.0, "holding the key changes nothing more")
	_key_event(KEY_F3, false)
	_check_multiplier(2.0, "releasing the key changes nothing")
	for expected: float in [3.0, 5.0, 1.0]:
		_key(KEY_F3)
		_check_multiplier(expected, "F3")

	_click(_at(1))
	_key(KEY_F3)
	_check_selected([1], "F3 keeps the selection")
	_start_drag(_rect_around([2, 3]))
	_key(KEY_F3)
	_check(_box.visible, "F3 does not cancel a drag")
	_key(KEY_ESCAPE)
	_set_multiplier(1.0)
	_key(KEY_X)
	_key(KEY_F8)
	_check_multiplier(1.0, "other keys do nothing")


## A control that uses the key keeps it.
func _test_ui_input() -> void:
	var control := Control.new()
	control.focus_mode = Control.FOCUS_ALL
	control.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventKey:
			control.accept_event()
	)
	root.add_child(control)
	control.grab_focus()
	_key(KEY_F3)
	_check_multiplier(1.0, "a key consumed by the UI is ignored")
	control.free()
	_key(KEY_F3)
	_check_multiplier(2.0, "and works again afterwards")
	_set_multiplier(1.0)


func _test_active_movement() -> void:
	_order([1, 2, 3], [FAR])
	for multiplier: float in [1.0, 2.0, 3.0, 5.0, 1.0]:
		_set_multiplier(multiplier)
		for number: int in [1, 2, 3]:
			_check(
				is_equal_approx(_walked(number), BASE_SPEED * multiplier * STEP),
				"unit %d, already moving, walks at x%s" % [number, multiplier]
			)
			_check(_mover(number).move_speed == BASE_SPEED, "base speed unchanged")
	_check(_target_of(1) == FAR, "the order is untouched")
	_stop_units()


func _test_queue_and_stop() -> void:
	var queue: OrderQueue = _queue(4)
	var done: Array[Vector3] = []
	var record: Callable = func(order: MoveCommand) -> void: done.append(order.get_destination())
	queue.order_completed.connect(record)
	_unit(4).global_position = Vector3.ZERO
	var points: Array[Vector3] = [
		Vector3(3, 0, 0), Vector3(3, 0, 5), Vector3(3, 0, 5), Vector3(-4, 0, 5), Vector3(-4, 0, 0)
	]
	_order([4], points)
	var steps: int = 0
	while not queue.is_idle() and steps < 1000:
		_mover(4).advance(STEP)
		steps += 1
		if steps % 4 == 0:
			_settings.cycle_move_speed()
	_check(done == points, "every waypoint once, in order, while the speed changes")
	_check(_unit(4).global_position == points.back(), "and ends on the last one")

	_set_multiplier(5.0)
	done.clear()
	_order([4], [FAR, Vector3.ZERO])
	_mover(4).advance(STEP)
	var stopped_at: Vector3 = _unit(4).global_position
	_selection.replace_selection([_selectable(4)])
	_key(KEY_X)
	_mover(4).advance(1.0)
	_check(queue.is_idle() and done.is_empty(), "stop at x5 drops all orders")
	_check(_unit(4).global_position == stopped_at, "and the unit stays where it was")

	_set_multiplier(1.0)
	_order([4], [FAR])
	_check(is_equal_approx(_walked(4), BASE_SPEED * STEP), "a new order at x1 is normal again")
	_stop_units()
	_selection.clear_selection()
	queue.order_completed.disconnect(record)


func _test_spawned_unit() -> void:
	_set_multiplier(3.0)
	var unit := (load("res://scenes/unit.tscn") as PackedScene).instantiate() as Unit
	unit.name = "Unit_11"
	_main.get_node("Units").add_child(unit)
	_order([11], [FAR])
	_check(is_equal_approx(_walked(11), BASE_SPEED * 3.0 * STEP), "a new unit has the current speed")
	_set_multiplier(5.0)
	_check(is_equal_approx(_walked(11), BASE_SPEED * 5.0 * STEP), "and follows later changes")
	unit.free()
	_set_multiplier(1.0)


## Only units get faster.
func _test_other_timing() -> void:
	var normal_zoom: float = _camera_zoom_step()
	_set_multiplier(5.0)
	_check(_camera_zoom_step() == normal_zoom, "the camera is not faster at x5")

	var start: int = Time.get_ticks_msec()
	await create_timer(0.5).timeout
	_check(absf(_seconds_since(start) - 0.5) < 0.2, "timers keep their time at x5")

	_order([1], [FAR])
	var markers: Node = _main.get_node("MoveConfirmation")
	var marker := markers.get_child(markers.get_child_count() - 1) as MoveMarker
	var lifetime: float = marker.lifetime
	start = Time.get_ticks_msec()
	while is_instance_valid(marker) and _seconds_since(start) < 5.0:
		await process_frame
	_check(absf(_seconds_since(start) - lifetime) < 0.3, "move markers keep their time at x5")

	_selection.replace_selection([_selectable(1)])
	var routes := _main.get_node("RouteOverlay") as RouteOverlay
	var duration: float = routes.transition_duration
	routes.transition_duration = 0.5
	start = Time.get_ticks_msec()
	_key_event(KEY_SHIFT, true)
	while routes.get_emphasis() < 1.0 and _seconds_since(start) < 5.0:
		await process_frame
	_check(absf(_seconds_since(start) - 0.5) < 0.2, "route emphasis keeps its time at x5")
	_key_event(KEY_SHIFT, false)
	routes.transition_duration = duration
	_check(Engine.time_scale == 1.0, "Engine.time_scale is 1 at x5")
	_stop_units()
	_selection.clear_selection()
	_set_multiplier(1.0)


func _test_indicator() -> void:
	var label := _indicator.get_node("Label") as Label
	_indicator.hide()
	_indicator.confirmation_duration = 0.3
	_indicator.fade_duration = 0.3
	for text: String in ["2", "3", "5"]:
		_key(KEY_F3)
		_check(_indicator.visible and _indicator.modulate.a == 1.0, "visible at x" + text)
		_check(label.text == "DEV  |  MOVE ×" + text, "shows '%s'" % label.text)
	await create_timer(0.8).timeout
	_check(_indicator.visible and _indicator.modulate.a == 1.0, "stays while faster than x1")

	_key(KEY_F3)
	_check(_indicator.visible and label.text == "DEV  |  MOVE ×1", "confirms the return to x1")
	await create_timer(0.45).timeout
	_check(_indicator.visible and _indicator.modulate.a < 1.0, "then fades")
	_key(KEY_F3)
	_check(_indicator.modulate.a == 1.0, "a change during the fade shows it fully")
	await create_timer(0.8).timeout
	_check(_indicator.visible, "and the old fade does not hide it")
	_set_multiplier(1.0)
	await create_timer(0.8).timeout
	_check(not _indicator.visible, "hidden after the fade")


func _test_indicator_input() -> void:
	_set_multiplier(5.0)
	await _frame()
	for size: Vector2i in [VIEWPORT_SIZE, Vector2i(1920, 1080), Vector2i(800, 600)]:
		root.content_scale_size = size
		await _frame()
		var rect: Rect2 = _indicator.get_global_rect()
		var corner := Vector2(rect.end.x, rect.position.y)
		var expected := Vector2(size.x - _indicator.screen_margin.x, _indicator.screen_margin.y)
		_check(corner.is_equal_approx(expected), "in the corner at %s, got %s" % [size, corner])
		_check(rect.size.x > 50.0 and rect.size.x < 300.0, "compact at %s: %s" % [size, rect.size])
	root.content_scale_size = VIEWPORT_SIZE
	await _frame()

	for control: Control in [_indicator, _indicator.get_node("Label") as Control]:
		_check(control.mouse_filter == Control.MOUSE_FILTER_IGNORE, "%s ignores the mouse" % control.name)
		_check(control.focus_mode == Control.FOCUS_NONE, "%s takes no focus" % control.name)
	var over: Vector2 = _indicator.get_global_rect().get_center()
	_selection.replace_selection([_selectable(1)])
	_click(over)
	_check(_selection.get_selection_count() == 0, "a click on the indicator reaches the game")
	_press(over)
	_move(over + Vector2(-100, 100))
	_check(_box.visible, "a box can start on the indicator")
	_key(KEY_ESCAPE)
	var before: float = _rig.get(&"_target_distance")
	_push_button(over, MOUSE_BUTTON_WHEEL_DOWN, false, true)
	_check(_rig.get(&"_target_distance") > before, "the wheel zooms over the indicator")


func _test_indicator_options() -> void:
	_set_multiplier(1.0)
	_indicator.hide()
	_indicator.enabled = false
	_key(KEY_F3)
	_check_multiplier(2.0, "the shortcut works with the indicator off")
	_check(not _indicator.visible, "a disabled indicator stays hidden")
	_set_multiplier(1.0)
	_check(not _indicator.visible, "also when returning to x1")
	_indicator.enabled = true
	await _frame()


func _test_removed_tools() -> void:
	_set_multiplier(5.0)
	_tools.queue_free()
	await _frame()
	_check_multiplier(1.0, "removing the tools returns to x1")
	_key(KEY_F3)
	_check_multiplier(1.0, "the shortcut is gone")
	_order([1], [FAR])
	_check(is_equal_approx(_walked(1), BASE_SPEED * STEP), "units move normally without the tools")
	_stop_units()


## Simulated: the flag is what OS.is_debug_build() would give in a release export.
func _test_release_build() -> void:
	var settings := DebugSettings.new()
	settings.set(&"_available", false)
	_check(not settings.is_available(), "the release flag is set")
	settings.cycle_move_speed()
	_check(settings.get_move_speed_multiplier() == 1.0, "release: the multiplier cannot change")

	var tools := (load("res://scenes/developer_tools.tscn") as PackedScene).instantiate() as DeveloperTools
	tools.settings = settings
	_main.add_child(tools)
	_key(KEY_F3)
	_check(settings.get_move_speed_multiplier() == 1.0, "release: the shortcut does nothing")
	_check(not tools.indicator.visible, "release: no indicator")
	var tools_ref: WeakRef = weakref(tools)
	await _frame()
	_check(tools_ref.get_ref() == null, "release: the tools remove themselves")


# --- Helpers ---

func _make_mover(settings: DebugSettings) -> Mover:
	var entity := Node3D.new()
	var mover := Mover.new()
	mover.entity = entity
	mover.debug_settings = settings
	entity.add_child(mover)
	root.add_child(entity)
	return mover


func _mover(number: int) -> Mover:
	return _queue(number).mover


## How far a unit gets in one step.
func _walked(number: int) -> float:
	var from: Vector3 = _unit(number).global_position
	_mover(number).advance(STEP)
	return from.distance_to(_unit(number).global_position)


func _order(numbers: Array[int], points: Array[Vector3]) -> void:
	var units: Array[Node3D] = []
	for number: int in numbers:
		units.append(_unit(number))
	var mode: MoveCommand.QueueMode = MoveCommand.QueueMode.REPLACE
	for point: Vector3 in points:
		(_main.get_node("CommandDispatcher") as CommandDispatcher).submit(
			MoveCommand.new(point, mode), units
		)
		mode = MoveCommand.QueueMode.APPEND


## Presses the shortcut until the multiplier is reached.
func _set_multiplier(multiplier: float) -> void:
	for i: int in DebugSettings.MOVE_SPEED_MULTIPLIERS.size():
		if _settings.get_move_speed_multiplier() == multiplier:
			return
		_key(KEY_F3)
	_check_multiplier(multiplier, "reachable with the shortcut")


func _check_multiplier(expected: float, label: String) -> void:
	var actual: float = _settings.get_move_speed_multiplier()
	_check(actual == expected, "%s (expected x%s, got x%s)" % [label, expected, actual])


## The camera distance after a fixed step of a fixed zoom.
func _camera_zoom_step() -> float:
	_rig.set(&"_distance", 20.0)
	_rig.set(&"_target_distance", 25.0)
	_rig._process(0.1)
	return _rig.get(&"_distance")


func _seconds_since(start_ms: int) -> float:
	return (Time.get_ticks_msec() - start_ms) / 1000.0
