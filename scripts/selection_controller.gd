class_name SelectionController
extends Node
## Turns mouse and keyboard input into selection changes.
##
## Controls:
##   Left click ............ select one; on empty ground, clear
##   Shift + left click .... add / remove one; on empty ground, nothing
##   Left drag ............. select everything in the box
##   Shift + left drag ..... add everything in the box
##   Escape ................ cancel the current press or drag, else clear
##
## Input ownership:
##   - A gesture starts in _unhandled_input(), so a press on UI never starts one.
##   - While a gesture is active it listens in _input(), before the UI, so a
##     control under the cursor cannot swallow the release.
##   - An active gesture consumes right clicks and the stop key, so they cannot become
##     orders while the player is still choosing units.
##   - Nothing is selected until release. Shift is read at release, for both
##     clicks and drags. During a drag, a preview shows what release would select.
##   - Escape, Alt (camera look), the middle button (camera pan), losing focus and
##     pausing all cancel the gesture and leave the selection as it was.

enum Gesture { NONE, PRESSED, DRAGGING }

## Run after the camera and the units have moved, so the preview uses this frame's
## positions.
const PROCESS_PRIORITY: int = 100

@export var selection: Selection
@export var selection_box: SelectionBox

@export_group("Tuning")
## The mouse must move further than this, in viewport pixels, to turn a click into a drag.
@export_range(1.0, 50.0, 1.0, "suffix:px") var drag_threshold: float = 8.0
## Clicks this close to a unit count as hits, even if the unit is smaller on screen.
@export_range(0.0, 50.0, 1.0, "suffix:px") var min_pick_radius: float = 10.0

@export_group("Debug")
## Print selection actions to the Output panel.
@export var debug_logging: bool = false

var _gesture: Gesture = Gesture.NONE
var _press_position: Vector2
var _drag_position: Vector2
var _additive: bool = false
var _preview: SelectionPreview = SelectionPreview.new()


func _ready() -> void:
	process_priority = PROCESS_PRIORITY
	set_process(false) # only needed during a drag
	set_process_input(false) # only needed during a gesture
	if selection == null or selection_box == null:
		push_error("SelectionController needs 'selection' and 'selection_box'; selection is off.")
		set_process_unhandled_input(false)
		return
	selection.selection_changed.connect(_on_selection_changed)


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_PAUSED:
			_cancel_gesture("interrupted")


func _unhandled_input(event: InputEvent) -> void:
	var button := event as InputEventMouseButton
	if button != null:
		if button.button_index == MOUSE_BUTTON_LEFT and button.pressed:
			_begin_gesture(button)
		return

	if _is_key_press(event, KEY_ESCAPE) and selection.get_selection_count() > 0:
		_log("Clear (Escape)")
		selection.clear_selection()
		get_viewport().set_input_as_handled()


## Runs only during a drag. Every frame, not only when the mouse moves, because
## units and the camera can move under a still mouse.
func _process(_delta: float) -> void:
	var camera: Camera3D = _active_camera()
	if camera == null:
		_cancel_gesture("no camera")
		return
	_preview.update(_pick_in_box(camera), selection, _additive)


## Runs only while a gesture is active.
func _input(event: InputEvent) -> void:
	var motion := event as InputEventMouseMotion
	if motion != null:
		if _is_camera_look(motion):
			_cancel_gesture("camera look")
		elif (motion.button_mask & MOUSE_BUTTON_MASK_LEFT) == 0:
			_cancel_gesture("release was missed")
		else:
			_update_drag(motion.position, motion.shift_pressed)
		return

	var button := event as InputEventMouseButton
	if button != null:
		if button.button_index == MOUSE_BUTTON_LEFT:
			if button.pressed:
				_cancel_gesture("release was missed")
			else:
				_finish_gesture(button.position, button.shift_pressed)
		elif button.button_index == MOUSE_BUTTON_MIDDLE and button.pressed:
			_cancel_gesture("camera pan")
		elif button.button_index == MOUSE_BUTTON_RIGHT:
			get_viewport().set_input_as_handled()
		return

	var key := event as InputEventKey
	if key != null and key.keycode == KEY_SHIFT:
		_additive = key.pressed
	elif _is_key_press(event, KEY_ALT):
		_cancel_gesture("camera look")
	elif _is_key_press(event, KEY_ESCAPE):
		_cancel_gesture("Escape")
		# Otherwise the same key press would go on to clear the selection.
		get_viewport().set_input_as_handled()
	elif event.is_action(&"command_stop"):
		get_viewport().set_input_as_handled()


func _begin_gesture(press: InputEventMouseButton) -> void:
	if _is_camera_look(press) or (press.button_mask & MOUSE_BUTTON_MASK_MIDDLE) != 0:
		return
	_gesture = Gesture.PRESSED
	_press_position = press.position
	set_process_input(true)


func _update_drag(mouse_position: Vector2, additive: bool) -> void:
	_drag_position = mouse_position
	_additive = additive
	if _gesture == Gesture.PRESSED:
		if _press_position.distance_to(mouse_position) <= drag_threshold:
			return
		_gesture = Gesture.DRAGGING
		set_process(true)
	selection_box.show_rect(_drag_rect())


func _finish_gesture(release_position: Vector2, additive: bool) -> void:
	_update_drag(release_position, additive)
	# Commit before clearing the preview, so each ring changes look only once.
	if _gesture == Gesture.DRAGGING:
		_select_in_box()
	else:
		_select_at_click()
	_end_gesture()


func _cancel_gesture(reason: String) -> void:
	if _gesture == Gesture.NONE:
		return
	_end_gesture()
	_log("Gesture cancelled: %s" % reason)


func _end_gesture() -> void:
	_gesture = Gesture.NONE
	set_process(false)
	set_process_input(false)
	selection_box.hide()
	_preview.clear()


func _select_at_click() -> void:
	var camera: Camera3D = _active_camera()
	if camera == null:
		return
	var picked: Selectable = SelectionPicker.pick_at(
		camera, _candidates(), _press_position, min_pick_radius
	)
	if picked == null:
		if not _additive:
			_log("Clear (empty ground)")
			selection.clear_selection()
	elif _additive:
		_log("Toggle: %s" % picked.entity.name)
		selection.toggle_selection(picked)
	else:
		_log("Replace: %s" % picked.entity.name)
		selection.replace_selection([picked])


func _select_in_box() -> void:
	var camera: Camera3D = _active_camera()
	if camera == null:
		return
	var picked: Array[Selectable] = _pick_in_box(camera)
	_log("Box %s, %s -> %s: %d units" % [
		"add" if _additive else "replace", _press_position, _drag_position, picked.size()
	])
	if _additive:
		selection.add_to_selection(picked)
	else:
		selection.replace_selection(picked)


## The one box query, used by both the preview and the final selection.
func _pick_in_box(camera: Camera3D) -> Array[Selectable]:
	return SelectionPicker.pick_in_rect(camera, _candidates(), _drag_rect())


## abs() gives a positive size, so dragging works in every direction.
func _drag_rect() -> Rect2:
	return Rect2(_press_position, _drag_position - _press_position).abs()


func _active_camera() -> Camera3D:
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera == null:
		push_warning("SelectionController: the viewport has no active Camera3D.")
	return camera


## Called when a gesture completes, and per frame only during a drag.
func _candidates() -> Array[Selectable]:
	var candidates: Array[Selectable] = []
	candidates.assign(get_tree().get_nodes_in_group(Selectable.GROUP))
	return candidates


## CameraRig captures the mouse while Alt is held.
func _is_camera_look(event: InputEventMouse) -> bool:
	return event.alt_pressed or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED


func _is_key_press(event: InputEvent, keycode: Key) -> bool:
	var key := event as InputEventKey
	return key != null and key.pressed and not key.echo and key.keycode == keycode


func _on_selection_changed(entities: Array[Node3D]) -> void:
	if not debug_logging:
		return
	var names: PackedStringArray = []
	for entity: Node3D in entities:
		names.append(entity.name)
	_log("Count: %d [%s]" % [entities.size(), ", ".join(names)])


func _log(message: String) -> void:
	if debug_logging:
		print("[Selection] ", message)
