extends SceneTree
## Shared base of the test scripts: engine error recording, a fixed viewport,
## synthetic input and helpers for the main scene. Subclasses implement _run().
## Exit code is 1 if a check fails or the engine reports an unexpected error or warning.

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
	await _run()
	_check(_recorder.messages.is_empty(), "no engine errors, got %s" % [_recorder.messages])
	OS.remove_logger(_recorder)
	print("%d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


## The tests of one script.
func _run() -> void:
	pass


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


func _unit(number: int) -> Unit:
	return _main.get_node_or_null("Units/Unit_%02d" % number) as Unit


func _at(number: int) -> Vector2:
	var anchor: Node3D = _unit(number).get_node("Selectable") as Node3D
	return root.get_camera_3d().unproject_position(anchor.global_position)


func _selectable(number: int) -> Selectable:
	return _unit(number).get_node("Selectable") as Selectable


## Waits until a full frame of _process() has run (the signal fires just before it).
func _frame() -> void:
	await process_frame
	await process_frame


func _screen(world_position: Vector3) -> Vector2:
	return root.get_camera_3d().unproject_position(world_position)


func _empty_ground() -> Vector2:
	return _screen(Vector3(1.5, 0, 6))


func _queue(number: int) -> OrderQueue:
	return OrderQueue.find_for(_unit(number))


func _is_moving(number: int) -> bool:
	return not _queue(number).is_idle()


func _target_of(number: int) -> Vector3:
	return _queue(number).get_active_order().get_destination()


func _rect_around(numbers: Array[int]) -> Rect2:
	var rect := Rect2(_at(numbers[0]), Vector2.ZERO)
	for number: int in numbers:
		rect = rect.expand(_at(number))
	return rect.grow(12.0)


func _stop_units() -> void:
	for number: int in range(1, 11):
		_queue(number).cancel_orders()


func _press(at: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT, shift: bool = false) -> void:
	_push_button(at, button, shift, true)


func _release(at: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT, shift: bool = false) -> void:
	_push_button(at, button, shift, false)


func _right_click(at: Vector2, shift: bool = false) -> void:
	_press(at, MOUSE_BUTTON_RIGHT, shift)
	_release(at, MOUSE_BUTTON_RIGHT, shift)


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


func _key_event(keycode: Key, pressed: bool, echo: bool = false) -> void:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.physical_keycode = keycode
	event.echo = echo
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


func _check_selected(expected: Array[int], label: String) -> void:
	var actual: Array[int] = _selected_numbers()
	_check(actual == expected, "%s (expected %s, got %s)" % [label, expected, actual])


func _check(passed: bool, label: String) -> void:
	_checks += 1
	if not passed:
		_failures += 1
		printerr("FAIL: ", label)
