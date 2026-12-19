extends SceneTree
## Automated tests for selection and for the move orders that depend on it.
## Exit code is 1 if a check fails or the engine reports an unexpected error or warning.
## Run: <godot console exe> --headless --path . --script res://tests/test_selection.gd
##
## State tests use bare nodes. Input tests load the real main scene and push
## synthetic events through the viewport, so they cover the scene wiring too.

## The tests click at screen positions, so they set their own viewport size instead
## of depending on the window or on project.godot.
const VIEWPORT_SIZE: Vector2i = Vector2i(1280, 720)


## Records engine errors and warnings, which do not fail a run by themselves.
class ErrorRecorder extends Logger:
	var messages: Array[String] = []
	var _mutex: Mutex = Mutex.new() # the engine may log from any thread

	func _log_error(
		_function: String, file: String, line: int, code: String, rationale: String,
		_editor_notify: bool, _error_type: int, _backtraces: Array[ScriptBacktrace]
	) -> void:
		_mutex.lock()
		messages.append("%s (%s:%d)" % [rationale if rationale != "" else code, file, line])
		_mutex.unlock()


var _recorder: ErrorRecorder = ErrorRecorder.new()
var _checks: int = 0
var _failures: int = 0
var _notifications: int = 0

# Main scene under test, set by _load_main().
var _main: Node3D
var _rig: CameraRig
var _selection: Selection
var _box: SelectionBox


func _initialize() -> void:
	OS.add_logger(_recorder)
	await _set_up_viewport()
	if root.get_visible_rect().size != Vector2(VIEWPORT_SIZE):
		printerr("Test viewport is %s, expected %s; stopping." % [
			root.get_visible_rect().size, VIEWPORT_SIZE
		])
		quit(1)
		return
	await _test_state()
	await _load_main()
	await _test_clicks()
	await _test_boxes()
	await _test_cancellation()
	await _test_preview()
	await _test_preview_cancellation()
	await _test_preview_moving_world()
	await _test_ui()
	await _test_camera_angles()
	await _test_orders_during_gestures()
	await _test_map_boundaries()
	await _test_missing_camera()
	await _test_movement_and_removal()
	_check(_recorder.messages.is_empty(), "no engine errors, got %s" % [_recorder.messages])
	OS.remove_logger(_recorder)
	print("%d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


## Fixes the logical size, whatever the real window size is.
func _set_up_viewport() -> void:
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_KEEP
	root.content_scale_size = VIEWPORT_SIZE
	await process_frame
	var corner := Control.new()
	corner.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(corner)
	_check(corner.size == Vector2(VIEWPORT_SIZE), "UI uses the test viewport size")
	corner.free()


# --- Selection state ---

func _test_state() -> void:
	var state := Selection.new()
	root.add_child(state)
	state.selection_changed.connect(func(_entities: Array[Node3D]) -> void: _notifications += 1)
	var items: Array[Selectable] = []
	for i: int in 20:
		items.append(_make_selectable())
	var a: Selectable = items[0]
	var b: Selectable = items[1]

	state.clear_selection()
	_check_notified(0, "clearing an empty selection is silent")
	state.replace_selection([a])
	_check(state.is_selected(a) and state.get_selection_count() == 1, "replace an empty selection")
	_check_notified(1, "replace notifies once")
	state.replace_selection([a])
	_check_notified(0, "identical replace is silent")
	state.add_to_selection([a, b, b])
	_check(state.get_selection_count() == 2, "add ignores duplicates")
	_check_notified(1, "add notifies once")
	state.remove_from_selection([a])
	_check(not state.is_selected(a) and state.is_selected(b), "remove one")
	state.toggle_selection(a)
	_check(state.is_selected(a), "toggle on")
	state.toggle_selection(a)
	_check(not state.is_selected(a), "toggle off")

	_notifications = 0
	state.replace_selection(items)
	_check(state.get_selection_count() == 20, "select 20")
	_check_notified(1, "a batch of 20 notifies once")
	state.get_selected_entities().clear()
	_check(state.get_selection_count() == 20, "the returned array is a copy")

	a.enabled = false
	_check(not state.is_selected(a), "disabling deselects")
	_check_notified(1, "disabling notifies once")
	state.add_to_selection([a])
	_check(not state.is_selected(a), "disabled candidates are ignored")

	b.entity.queue_free()
	state.replace_selection([b, items[2]])
	_check(not state.is_selected(b), "candidates queued for deletion are ignored")
	state.add_to_selection([items[3]])
	items[3].entity.queue_free()
	await process_frame
	_check(state.get_selection_count() == 1, "a freed entity leaves the selection")
	var stale: Array[Selectable] = [items[2], null]
	stale.append(items[4])
	items[4].entity.free()
	state.replace_selection(stale)
	_check(state.get_selection_count() == 1, "freed and null candidates are ignored")
	state.free()


func _make_selectable() -> Selectable:
	var entity := Node3D.new()
	var selectable := Selectable.new()
	selectable.entity = entity
	entity.add_child(selectable)
	root.add_child(entity)
	return selectable


# --- Input, on the real main scene ---

func _load_main() -> void:
	for leftover: Node in get_nodes_in_group(Selectable.GROUP):
		(leftover as Selectable).entity.free()
	_main = (load("res://scenes/main.tscn") as PackedScene).instantiate() as Node3D
	root.add_child(_main)
	_rig = _main.get_node("CameraRig") as CameraRig
	_rig.edge_pan_enabled = false # the real mouse must not move the camera
	_selection = _main.get_node("Selection") as Selection
	_box = _selection.get_node("CanvasLayer/SelectionBox") as SelectionBox
	await process_frame
	await process_frame


func _test_clicks() -> void:
	_click(_at(1))
	_check_selected([1], "click selects")
	_check(_ring_visible(1) and not _ring_visible(2), "only the selected ring shows")
	_click(_at(2))
	_check_selected([2], "click replaces")
	_click(_at(3), true)
	_check_selected([2, 3], "shift-click adds")
	_click(_at(2), true)
	_check_selected([3], "shift-click removes")
	_check(not _ring_visible(2), "ring hides on removal")
	_click(_empty_ground(), true)
	_check_selected([3], "shift-click on ground keeps")
	_click(_empty_ground())
	_check_selected([], "click on ground clears")

	_press(_at(4))
	_check_selected([], "nothing is selected before release")
	_move(_at(4) + Vector2(4, 3))
	_check(not _box.visible, "small movement is not a drag")
	_release(_at(4) + Vector2(4, 3))
	_check_selected([4], "small movement still clicks")
	_press(_at(5), MOUSE_BUTTON_RIGHT)
	_release(_at(5), MOUSE_BUTTON_RIGHT)
	_check_selected([4], "right click does not select")
	_stop_units()


func _test_boxes() -> void:
	var area: Rect2 = _rect_around([1, 2, 3])
	var corners: Array[Vector2] = [
		area.position, area.end,
		Vector2(area.end.x, area.position.y), Vector2(area.position.x, area.end.y)
	]
	for start: Vector2 in corners:
		_click(_at(10))
		_drag(start, area.position + area.end - start)
		_check_selected([1, 2, 3], "box from %s" % start)
	_check(not _box.visible, "box hides after release")

	area = _rect_around([3, 4])
	_drag(area.position, area.end, true)
	_check_selected([1, 2, 3, 4], "shift-box adds without toggling")
	_drag(Vector2(5, 5), Vector2(40, 40), true)
	_check_selected([1, 2, 3, 4], "empty shift-box keeps")
	_drag(Vector2(5, 5), Vector2(40, 40))
	_check_selected([], "empty box clears")
	_drag(_at(1), _at(1) + Vector2(30, 30))
	_check_selected([1], "drag can start on a unit")


func _test_cancellation() -> void:
	_click(_at(1))
	var area: Rect2 = _rect_around([6, 7, 8])

	_start_drag(area)
	_check(_box.visible, "box shows while dragging")
	_key(KEY_ESCAPE)
	_check_cancelled(area, "Escape")
	_start_drag(area)
	_key(KEY_ALT)
	_check_cancelled(area, "Alt")
	_start_drag(area)
	_press(area.end, MOUSE_BUTTON_MIDDLE)
	_release(area.end, MOUSE_BUTTON_MIDDLE)
	_check_cancelled(area, "middle button")
	_start_drag(area)
	root.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	_check_cancelled(area, "focus loss")
	_start_drag(area)
	_move(area.end, 0)
	_check_cancelled(area, "missed release")

	_key(KEY_ESCAPE)
	_check_selected([], "Escape clears when idle")


func _test_preview() -> void:
	_click(_at(1))
	var changes: Array[String] = []
	var on_selection := func(_entities: Array[Node3D]) -> void: changes.append("selection")
	var on_unit := func(_is_selected: bool) -> void: changes.append("unit")
	_selection.selection_changed.connect(on_selection)
	for number: int in range(1, 11):
		_selectable(number).selected_changed.connect(on_unit)

	var area: Rect2 = _rect_around([2, 3])
	_press(area.position)
	await _frame()
	_check_rings([1], [], "no preview before the drag threshold")
	_move(area.end)
	await _frame()
	_check_rings([], [2, 3], "preview shows the result, old selection is hidden")
	_check_selected([1], "preview leaves the selection alone")
	_move(_at(2) + Vector2(12, 12))
	await _frame()
	_check_rings([], [2], "a unit that leaves the box loses its preview")
	_move(area.position - Vector2(20, 20))
	await _frame()
	_check_rings([], [], "an empty box previews an empty selection")

	_move(area.end)
	_key_event(KEY_SHIFT, true)
	await _frame()
	_check_rings([1], [2, 3], "pressing Shift without moving keeps the selection shown")
	_key_event(KEY_SHIFT, false)
	await _frame()
	_check_rings([], [2, 3], "releasing Shift hides it again")
	_check(changes.is_empty(), "preview emits no selection signals")

	_release(area.end)
	_check_rings([2, 3], [], "release confirms with no frame in between")
	_check_selected([2, 3], "release selects what was previewed")
	_check(changes.count("selection") == 1, "release notifies once")
	_check(not _selection.get_node("Controller").is_processing(), "no processing when idle")
	_selection.selection_changed.disconnect(on_selection)
	for number: int in range(1, 11):
		_selectable(number).selected_changed.disconnect(on_unit)

	area = _rect_around([3, 4])
	_press(area.position, MOUSE_BUTTON_LEFT, true)
	_move(area.end, MOUSE_BUTTON_MASK_LEFT, true)
	await _frame()
	_check_rings([2, 3], [4], "Shift previews only new units")
	_release(area.end, MOUSE_BUTTON_LEFT, true)
	_check_rings([2, 3, 4], [], "Shift release confirms")

	area = _rect_around([1, 2])
	for start: Vector2 in [
		area.position, area.end,
		Vector2(area.end.x, area.position.y), Vector2(area.position.x, area.end.y)
	]:
		_press(start)
		_move(area.position + area.end - start)
		await _frame()
		_check_rings([], [1, 2], "preview when dragging from %s" % start)
		_key(KEY_ESCAPE)


func _test_preview_cancellation() -> void:
	_click(_at(1))
	var area: Rect2 = _rect_around([6, 7])
	var cancels: Dictionary[String, Callable] = {
		"Escape": _key.bind(KEY_ESCAPE),
		"Alt": _key.bind(KEY_ALT),
		"middle button": _press.bind(area.end, MOUSE_BUTTON_MIDDLE),
		"focus loss": root.propagate_notification.bind(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT),
		"missed release": _move.bind(area.end, 0),
	}
	for reason: String in cancels:
		_start_drag(area)
		await _frame()
		_check_rings([], [6, 7], "preview before %s" % reason)
		cancels[reason].call()
		_check_rings([1], [], "%s restores the rings" % reason)
		await _frame()
		_check_rings([1], [], "%s leaves no late preview" % reason)
		_check_selected([1], "%s keeps the selection under preview" % reason)


## Units, the camera and the set of units change while the mouse stays still.
func _test_preview_moving_world() -> void:
	_click(_at(1))
	_start_drag(_rect_around([6, 7]))
	await _frame()
	var home: Vector3 = _unit(7).global_position
	_unit(7).global_position += Vector3(0, 0, 10)
	await _frame()
	_check_rings([], [6], "a unit that walks out loses its preview")
	_unit(7).global_position = home
	await _frame()
	_check_rings([], [6, 7], "a unit that walks in gains a preview")

	_rig.position.x += 20.0
	await _frame()
	_check_rings([], [], "the preview follows camera movement")
	_rig.position.x -= 20.0
	await _frame()

	_selectable(6).enabled = false
	await _frame()
	_check_rings([], [7], "a disabled unit loses its preview")
	_selectable(6).enabled = true

	var extra: Unit = (load("res://scenes/unit.tscn") as PackedScene).instantiate() as Unit
	extra.name = "Unit_11"
	_main.get_node("Units").add_child(extra)
	extra.global_position = home + Vector3(0.1, 0, 0)
	await _frame()
	_check(_ring(11).get_state() == SelectionRing.State.PREVIEW, "a new unit is previewed")
	extra.free()
	await _frame()
	_check_rings([], [6, 7], "removing a previewed unit is safe")
	_selectable(1).enabled = false
	await _frame()
	_key(KEY_ESCAPE)
	_check_rings([], [], "a unit disabled mid-drag does not come back on cancel")
	_selectable(1).enabled = true


func _test_ui() -> void:
	var panel := Panel.new()
	panel.position = _at(3) - Vector2(30, 30)
	panel.size = Vector2(60, 60)
	root.add_child(panel)
	await process_frame
	_click(_at(1))
	_click(_at(3))
	_check_selected([1], "a press on UI does not select")
	_press(_at(2))
	_move(_at(3))
	_check(_box.visible, "a drag continues over UI")
	_release(_at(3))
	_check(not _box.visible, "a release over UI ends the drag")
	panel.free()


func _test_camera_angles() -> void:
	for yaw: float in [0.0, 90.0, 180.0, 37.0]:
		for distance: float in [_rig.zoom_min_distance, _rig.zoom_max_distance]:
			for tilt: float in [-40.0, 40.0]:
				_set_camera(yaw, distance, tilt)
				await process_frame
				var label: String = "yaw %d, distance %d, tilt %d" % [yaw, distance, tilt]
				var picked_all: bool = true
				var tested: int = 0
				for number: int in range(1, 11):
					if not root.get_visible_rect().grow(-5.0).has_point(_at(number)):
						continue
					tested += 1
					_drag(_at(number) - Vector2(6, 6), _at(number) + Vector2(6, 6))
					picked_all = picked_all and _selected_numbers().has(number)
				_check(picked_all and tested > 0, "box picks at " + label)
				# Unit 8 is in the front row at yaw 0 and near the view centre.
				if root.get_visible_rect().has_point(_at(8)):
					_click(_at(8))
					_check(_selection.get_selection_count() == 1, "click picks at " + label)
	_set_camera(0.0, _rig.zoom_start_distance, 0.0)
	await process_frame


func _test_orders_during_gestures() -> void:
	_stop_units()
	_click(_at(1))
	var area: Rect2 = _rect_around([2, 3])
	var ground_point: Vector2 = _empty_ground()

	_press(_at(2))
	_right_click(ground_point)
	_check(not _is_moving(1), "no order during a pending click")
	_release(_at(2))
	_check_selected([2], "the pending click still completes")
	_right_click(ground_point)
	_check(_is_moving(2) and not _is_moving(1), "orders work after a completed click")
	_stop_units()

	_click(_at(1))
	_start_drag(area)
	_right_click(ground_point)
	_check(not _is_moving(1), "no order during a box drag")
	_check(_box.visible, "a right click does not end the drag")
	_release(area.end)
	_check_selected([2, 3], "the drag still completes")
	_right_click(ground_point)
	_check(_is_moving(2) and _is_moving(3), "orders work after a completed box")
	_stop_units()

	_start_drag(area)
	_key(KEY_ESCAPE)
	_right_click(ground_point)
	_check(_is_moving(2) and _is_moving(3), "orders work after a cancelled drag")
	_stop_units()

	_push_button(ground_point, MOUSE_BUTTON_RIGHT, false, true, 0, true)
	_check(not _is_moving(2), "no order while Alt rotates the camera")
	_push_button(ground_point, MOUSE_BUTTON_RIGHT, false, true, MOUSE_BUTTON_MASK_MIDDLE)
	_check(not _is_moving(2), "no order while the middle button pans")
	_start_drag(area)
	_press(area.end, MOUSE_BUTTON_MIDDLE)
	_push_button(ground_point, MOUSE_BUTTON_RIGHT, false, true, MOUSE_BUTTON_MASK_MIDDLE)
	_check(not _is_moving(2), "no order when a pan has cancelled the drag")
	_right_click(ground_point)
	_check(_is_moving(2), "orders work again after the camera lets go")
	_stop_units()


func _test_map_boundaries() -> void:
	var ground: Ground = _main.get_node("Ground") as Ground
	_click(_at(1))
	for direction: Vector3 in [Vector3.LEFT, Vector3.RIGHT, Vector3.FORWARD, Vector3.BACK]:
		_stop_units()
		_rig.position = direction * 45.0
		await _frame()
		_right_click(_screen(direction * 48.0))
		_check(_is_moving(1), "order inside the edge at %s" % direction)
		var target: Vector3 = _target_of(1)
		_check(target.distance_to(direction * 48.0) < 0.05, "destination is where clicked")
		_right_click(_screen(direction * 52.0))
		_check(
			_is_moving(1) and _target_of(1) == target,
			"order outside the edge at %s is ignored, the old one stays" % direction
		)
		_check(ground.contains_point(direction * 50.0), "the edge itself is inside")
		_check(not ground.contains_point(direction * 50.01), "just past the edge is outside")

		_rig.call("_move", direction * 100.0)
		_check(_rig.position == direction * 50.0, "the camera stops at the same edge")
	_check(ground.contains_point(Vector3(50, 0, -50)), "a corner is inside")

	var mesh := ground.mesh as PlaneMesh
	mesh.size = Vector2(60, 100)
	_check(not ground.contains_point(Vector3(31, 0, 0)), "boundaries follow the ground mesh")
	mesh.size = Vector2(100, 100)
	_rig.position = Vector3.ZERO
	_stop_units()
	await _frame()


func _test_missing_camera() -> void:
	var camera: Camera3D = root.get_camera_3d()
	var ground_point: Vector2 = _empty_ground()
	camera.clear_current(false)
	_check(root.get_camera_3d() == null, "the camera is off")
	print("(One warning about a missing Camera3D is expected here.)")
	_right_click(ground_point)
	_check(not _is_moving(1), "no order without a camera")
	_check(
		_recorder.messages.size() == 1 and _recorder.messages[0].contains("no active Camera3D"),
		"a missing camera gives one clear warning, got %s" % [_recorder.messages]
	)
	_recorder.messages.clear()
	camera.make_current()
	_right_click(ground_point)
	_check(_is_moving(1), "orders work once the camera is back")
	_stop_units()


func _test_movement_and_removal() -> void:
	_key(KEY_ESCAPE)
	var start: Vector3 = _unit(1).global_position
	_press(_empty_ground(), MOUSE_BUTTON_RIGHT)
	_release(_empty_ground(), MOUSE_BUTTON_RIGHT)
	await create_timer(0.2).timeout
	_check(_unit(1).global_position == start, "right click without selection does nothing")

	_click(_at(1))
	_click(_at(2), true)
	var start_3: Vector3 = _unit(3).global_position
	_press(_empty_ground(), MOUSE_BUTTON_RIGHT)
	_release(_empty_ground(), MOUSE_BUTTON_RIGHT)
	await create_timer(0.3).timeout
	_check(_unit(1).global_position != start, "selected units move")
	_check(_unit(3).global_position == start_3, "unselected units stay")
	_check_selected([1, 2], "orders keep the selection")
	_click(_at(2))
	_check_selected([2], "a moving unit can be clicked")
	_stop_units()

	# Same screen position, different depth: the one in front wins.
	_unit(8).global_position = Vector3(0, 0, 3)
	_unit(3).global_position = Vector3(0, 0, 2.4)
	_click(_at(8))
	_check_selected([8], "overlap picks the unit in front")

	_unit(8).queue_free()
	await process_frame
	_check_selected([], "a removed unit leaves the selection")


# --- Helpers ---

func _unit(number: int) -> Unit:
	return _main.get_node_or_null("Units/Unit_%02d" % number) as Unit


func _at(number: int) -> Vector2:
	var anchor: Node3D = _unit(number).get_node("Selectable") as Node3D
	return root.get_camera_3d().unproject_position(anchor.global_position)


func _selectable(number: int) -> Selectable:
	return _unit(number).get_node("Selectable") as Selectable


func _ring(number: int) -> SelectionRing:
	return _unit(number).get_node("SelectionRing") as SelectionRing


func _ring_visible(number: int) -> bool:
	return _ring(number).visible


## Waits until a full frame of _process() has run (the signal fires just before it).
func _frame() -> void:
	await process_frame
	await process_frame


func _screen(world_position: Vector3) -> Vector2:
	return root.get_camera_3d().unproject_position(world_position)


func _empty_ground() -> Vector2:
	return _screen(Vector3(1.5, 0, 6))


func _is_moving(number: int) -> bool:
	return _unit(number).get("_moving")


func _target_of(number: int) -> Vector3:
	return _unit(number).get("_target")


func _rect_around(numbers: Array[int]) -> Rect2:
	var rect := Rect2(_at(numbers[0]), Vector2.ZERO)
	for number: int in numbers:
		rect = rect.expand(_at(number))
	return rect.grow(12.0)


func _stop_units() -> void:
	for number: int in range(1, 11):
		_unit(number).move_to(_unit(number).global_position)
		_unit(number).set("_moving", false) # now, not on the next frame


## Jumps the camera straight to a pose, skipping its smoothing.
func _set_camera(yaw_deg: float, distance: float, tilt_deg: float) -> void:
	_rig.rotation.y = deg_to_rad(yaw_deg)
	_rig.set("_target_yaw", deg_to_rad(yaw_deg))
	_rig.set("_distance", distance)
	_rig.set("_target_distance", distance)
	_rig.set("_tilt_offset_deg", tilt_deg)
	_rig.set("_target_tilt_offset_deg", tilt_deg)


func _press(at: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT, shift: bool = false) -> void:
	_push_button(at, button, shift, true)


func _release(at: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT, shift: bool = false) -> void:
	_push_button(at, button, shift, false)


func _right_click(at: Vector2) -> void:
	_press(at, MOUSE_BUTTON_RIGHT)
	_release(at, MOUSE_BUTTON_RIGHT)


## `held` is the mask of other buttons that are down at the same time.
func _push_button(
	at: Vector2, button: MouseButton, shift: bool, pressed: bool,
	held: int = 0, alt: bool = false
) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = button
	event.button_mask = held | ((1 << (button - 1)) if pressed else 0)
	event.alt_pressed = alt
	event.position = at
	event.shift_pressed = shift
	event.pressed = pressed
	root.push_input(event, true)


func _move(to: Vector2, mask: int = MOUSE_BUTTON_MASK_LEFT, shift: bool = false) -> void:
	var event := InputEventMouseMotion.new()
	event.shift_pressed = shift
	event.position = to
	event.button_mask = mask
	root.push_input(event, true)


func _key(keycode: Key) -> void:
	_key_event(keycode, true)
	_key_event(keycode, false)


func _key_event(keycode: Key, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.pressed = pressed
	root.push_input(event, true)


func _click(at: Vector2, shift: bool = false) -> void:
	_press(at, MOUSE_BUTTON_LEFT, shift)
	_release(at, MOUSE_BUTTON_LEFT, shift)


func _drag(from: Vector2, to: Vector2, shift: bool = false) -> void:
	_press(from, MOUSE_BUTTON_LEFT, shift)
	_move(to, MOUSE_BUTTON_MASK_LEFT, shift)
	_release(to, MOUSE_BUTTON_LEFT, shift)


func _start_drag(area: Rect2) -> void:
	_press(area.position)
	_move(area.end)


func _selected_numbers() -> Array[int]:
	var numbers: Array[int] = []
	for entity: Node3D in _selection.get_selected_entities():
		numbers.append(String(entity.name).trim_prefix("Unit_").to_int())
	numbers.sort()
	return numbers


## The box is gone, and a late release must not change the selection.
func _check_cancelled(area: Rect2, reason: String) -> void:
	_check(not _box.visible, "%s hides the box" % reason)
	_release(area.end)
	_check_selected([1], "%s keeps the selection" % reason)


func _check_selected(expected: Array[int], label: String) -> void:
	var actual: Array[int] = _selected_numbers()
	_check(actual == expected, "%s (expected %s, got %s)" % [label, expected, actual])


## Compares every ring with the expected confirmed and previewed units.
func _check_rings(selected: Array[int], previewed: Array[int], label: String) -> void:
	var actual_selected: Array[int] = []
	var actual_previewed: Array[int] = []
	for number: int in range(1, 11):
		var state: SelectionRing.State = _ring(number).get_state()
		if state == SelectionRing.State.SELECTED:
			actual_selected.append(number)
		elif state == SelectionRing.State.PREVIEW:
			actual_previewed.append(number)
	_check(
		actual_selected == selected and actual_previewed == previewed,
		"%s (expected %s + preview %s, got %s + preview %s)" % [
			label, selected, previewed, actual_selected, actual_previewed
		]
	)


func _check_notified(expected: int, label: String) -> void:
	_check(_notifications == expected, "%s (got %d)" % [label, _notifications])
	_notifications = 0


func _check(passed: bool, label: String) -> void:
	_checks += 1
	if not passed:
		_failures += 1
		printerr("FAIL: ", label)
