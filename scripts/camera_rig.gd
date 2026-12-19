class_name CameraRig
extends Node3D
## RTS camera. The rig sits on the ground at the point the camera looks at.
## Rotating the rig (yaw) orbits the camera around that point; the Arm child
## tilts (pitch) and the Camera3D sits at the end of the arm (z = distance).
##
## Controls:
##   Wheel / PageUp / PageDown ... zoom in / out
##   Middle mouse + drag ......... pan (grab the ground)
##   Arrow keys (and WASD) ....... pan
##   Mouse at screen edge ........ pan
##   Alt + mouse left/right ...... rotate around the look-at point
##   Alt + mouse up/down ......... change tilt
##   Backspace ................... reset tilt
##   Backspace twice ............. reset rotation, tilt and zoom
##   Home ........................ fly back to the starting position
##
## While Alt or the middle button is held, the camera owns the mouse: it consumes
## right clicks, so they cannot become orders.

# --- Tuning (all numbers live here) ---
@export_group("Pan")
## Keyboard / edge pan speed in metres per second, per metre of camera distance
## (so panning feels the same when zoomed out).
@export var pan_speed: float = 1.2
## Middle-drag pan, metres per pixel, per metre of camera distance.
@export var pan_drag_sensitivity: float = 0.002
## Mouse this close (pixels) to a window edge pans the camera.
@export var edge_margin: float = 12.0
@export var edge_pan_enabled: bool = true
## Higher = faster return to the start position (Home).
@export var home_smoothing: float = 6.0

@export_group("Rotation and tilt")
## Alt + mouse: radians per pixel. Negate to flip the direction.
@export var rotate_sensitivity: float = 0.006
@export var tilt_sensitivity: float = 0.004
## Higher = snappier rotation and tilt.
@export var rotate_smoothing: float = 10.0
## Manual tilt may differ from the zoom-based tilt by at most this many degrees.
@export var tilt_offset_limit_deg: float = 40.0
## Absolute tilt limits (degrees below horizontal) after zoom tilt + manual tilt.
@export_range(5.0, 89.0) var pitch_min_deg: float = 15.0
@export_range(5.0, 89.0) var pitch_max_deg: float = 85.0
## Two Backspace presses within this many seconds count as a double press.
@export var double_press_time: float = 0.4

@export_group("Zoom")
@export var zoom_start_distance: float = 25.0
@export var zoom_min_distance: float = 8.0
@export var zoom_max_distance: float = 60.0
## Each wheel notch / PageUp press multiplies the distance by this (below 1 = zoom in).
@export var zoom_step: float = 0.88
@export var zoom_smoothing: float = 8.0
## Tilt below horizontal, in degrees, when fully zoomed in / fully zoomed out.
@export_range(10.0, 89.0) var pitch_near_deg: float = 30.0
@export_range(10.0, 89.0) var pitch_far_deg: float = 70.0

@export_group("Bounds")
## The look-at point stays on this ground.
@export var ground: Ground

var _target_yaw: float = 0.0
var _target_distance: float = 25.0
var _distance: float = 25.0
var _tilt_offset_deg: float = 0.0
var _target_tilt_offset_deg: float = 0.0
var _home_position: Vector3
var _returning_home: bool = false
var _last_backspace_ms: int = -100000

@onready var _arm: Node3D = $Arm
@onready var _camera: Camera3D = $Arm/Camera3D


func _ready() -> void:
	if ground == null:
		push_warning("CameraRig has no 'ground' assigned; the camera can leave the map.")
	_home_position = position
	_target_distance = clampf(zoom_start_distance, zoom_min_distance, zoom_max_distance)
	_distance = _target_distance
	_target_yaw = rotation.y
	_apply_zoom()


func _process(delta: float) -> void:
	_update_look_mode()
	_pan(delta)

	if _returning_home:
		position = position.lerp(_home_position, 1.0 - exp(-home_smoothing * delta))
		if position.distance_to(_home_position) < 0.01:
			position = _home_position
			_returning_home = false

	# Smooth rotation, tilt and zoom (frame-rate independent exponential easing).
	var rot_t: float = 1.0 - exp(-rotate_smoothing * delta)
	rotation.y = lerpf(rotation.y, _target_yaw, rot_t)
	_tilt_offset_deg = lerpf(_tilt_offset_deg, _target_tilt_offset_deg, rot_t)
	_distance = lerpf(_distance, _target_distance, 1.0 - exp(-zoom_smoothing * delta))
	_apply_zoom()


func _unhandled_input(event: InputEvent) -> void:
	var button := event as InputEventMouseButton
	if button != null and button.pressed:
		if button.button_index == MOUSE_BUTTON_RIGHT and _is_using_mouse(button):
			get_viewport().set_input_as_handled()
		elif button.button_index == MOUSE_BUTTON_WHEEL_UP:
			_zoom_by(zoom_step)
		elif button.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom_by(1.0 / zoom_step)
		return

	var motion := event as InputEventMouseMotion
	if motion != null:
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			# Alt held: mouse look.
			_target_yaw += motion.relative.x * rotate_sensitivity
			_target_tilt_offset_deg = clampf(
				_target_tilt_offset_deg + rad_to_deg(motion.relative.y * tilt_sensitivity),
				-tilt_offset_limit_deg, tilt_offset_limit_deg)
		elif (motion.button_mask & MOUSE_BUTTON_MASK_MIDDLE) != 0:
			# Grab the ground: it follows the mouse, so the camera moves the other way.
			var per_pixel: float = pan_drag_sensitivity * _distance
			_move(-basis.x * motion.relative.x * per_pixel - basis.z * motion.relative.y * per_pixel)
		return

	var key := event as InputEventKey
	if key == null or not key.pressed:
		return
	match key.keycode:
		KEY_PAGEUP:
			_zoom_by(zoom_step)
		KEY_PAGEDOWN:
			_zoom_by(1.0 / zoom_step)
		KEY_HOME:
			if not key.echo:
				_returning_home = true
		KEY_BACKSPACE:
			if not key.echo:
				_on_backspace()


## Alt is also checked on the event, because capture only starts on the next frame.
func _is_using_mouse(event: InputEventMouse) -> bool:
	return (
		Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
		or event.alt_pressed
		or (event.button_mask & MOUSE_BUTTON_MASK_MIDDLE) != 0
	)


func _on_backspace() -> void:
	_target_tilt_offset_deg = 0.0
	var now: int = Time.get_ticks_msec()
	if now - _last_backspace_ms <= int(double_press_time * 1000.0):
		# Second press: also reset rotation (shortest way to north) and zoom.
		_target_yaw = roundf(_target_yaw / TAU) * TAU
		_target_distance = clampf(zoom_start_distance, zoom_min_distance, zoom_max_distance)
		_last_backspace_ms = -100000
	else:
		_last_backspace_ms = now


## While Alt is held the mouse is captured (hidden, unlimited movement) so that
## Alt + mouse can rotate and tilt without the cursor hitting the window edge.
func _update_look_mode() -> void:
	var want_look: bool = Input.is_physical_key_pressed(KEY_ALT) and get_window().has_focus()
	var captured: bool = Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	if want_look and not captured:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif not want_look and captured:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _pan(delta: float) -> void:
	var input := Vector2.ZERO
	if Input.is_physical_key_pressed(KEY_UP) or Input.is_physical_key_pressed(KEY_W):
		input.y -= 1.0
	if Input.is_physical_key_pressed(KEY_DOWN) or Input.is_physical_key_pressed(KEY_S):
		input.y += 1.0
	if Input.is_physical_key_pressed(KEY_LEFT) or Input.is_physical_key_pressed(KEY_A):
		input.x -= 1.0
	if Input.is_physical_key_pressed(KEY_RIGHT) or Input.is_physical_key_pressed(KEY_D):
		input.x += 1.0
	input += _edge_input()
	if input == Vector2.ZERO:
		return

	# Diagonals are normalised, so corners are not faster than edges.
	input = input.limit_length(1.0)
	# The rig is only yawed, so its basis gives ground-plane "right" and "back".
	_move((basis.x * input.x + basis.z * input.y) * pan_speed * _distance * delta)


## Move the look-at point, staying on the ground.
func _move(offset: Vector3) -> void:
	_returning_home = false # the player took over
	position += offset
	if ground != null:
		position = ground.clamp_point(position)


## Direction the mouse pushes at the window edge, or zero.
## Top edge = forward, bottom = back, left/right = sideways; corners combine two.
func _edge_input() -> Vector2:
	if not edge_pan_enabled or not get_window().has_focus():
		return Vector2.ZERO
	if Input.mouse_mode != Input.MOUSE_MODE_VISIBLE:
		return Vector2.ZERO
	if Input.is_mouse_button_pressed(MOUSE_BUTTON_MIDDLE):
		return Vector2.ZERO
	var viewport := get_viewport()
	var size: Vector2 = viewport.get_visible_rect().size
	var mouse: Vector2 = viewport.get_mouse_position()
	if mouse.x < 0.0 or mouse.y < 0.0 or mouse.x > size.x or mouse.y > size.y:
		return Vector2.ZERO # mouse is outside the window

	var edge := Vector2.ZERO
	if mouse.x <= edge_margin:
		edge.x -= 1.0
	elif mouse.x >= size.x - edge_margin:
		edge.x += 1.0
	if mouse.y <= edge_margin:
		edge.y -= 1.0
	elif mouse.y >= size.y - edge_margin:
		edge.y += 1.0
	return edge


func _zoom_by(factor: float) -> void:
	_target_distance = clampf(_target_distance * factor, zoom_min_distance, zoom_max_distance)


## Place the camera on the arm and tilt it: steeper the further away it is,
## plus the player's manual tilt offset.
func _apply_zoom() -> void:
	var t: float = clampf(inverse_lerp(zoom_min_distance, zoom_max_distance, _distance), 0.0, 1.0)
	var pitch_deg: float = lerpf(pitch_near_deg, pitch_far_deg, t) + _tilt_offset_deg
	pitch_deg = clampf(pitch_deg, pitch_min_deg, pitch_max_deg)
	_arm.rotation.x = -deg_to_rad(pitch_deg)
	_camera.position = Vector3(0.0, 0.0, _distance)
