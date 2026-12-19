class_name RouteOverlay
extends Node3D
## Shows where the selected units are going: a dashed line through their destinations,
## with a mark on each one. It is subtle by default (passive) and stands out while
## Shift is held (emphasized).
##
## Purely visual: it only reads Selection and OrderQueue. Straight lines, because
## that is how units move today; it draws the order of destinations, not a path.
##
## Each kind of shape is one MultiMesh: one mesh drawn many times, each time with its
## own transform. A leg is a stretched flat quad, because engine line primitives
## have no thickness. Order and selection changes only mark the overlay dirty, and
## it is laid out again at most once per frame. A walking unit changes just the
## transform of its own first leg.
##
## Both looks share the same geometry. They differ only in shader parameters, which are
## blended by one number, the emphasis. It processes only while a selected unit is
## moving or the emphasis is changing.

## Run after the units have moved, so lines start at this frame's positions.
const PROCESS_PRIORITY: int = 100
## Legs shorter than this are not drawn.
const MIN_LEG_LENGTH: float = 0.01


## What is drawn at one destination, possibly shared by several units.
class Waypoint:
	var is_active: bool = false ## Someone is walking here now.
	var is_final: bool = false ## Someone's route ends here.


@export var selection: Selection
@export var legs: MultiMeshInstance3D
@export var markers: MultiMeshInstance3D

@export_group("General")
## When off, routes are shown only while Shift is held.
@export var show_passive_routes: bool = true:
	set(value):
		show_passive_routes = value
		_mark_dirty()
@export_range(0.05, 5.0, 0.05, "suffix:m") var dash_length: float = 0.6
@export_range(0.0, 5.0, 0.05, "suffix:m") var gap_length: float = 0.4
## Height above the ground, against z-fighting. Waypoints are drawn slightly higher.
@export_range(0.0, 1.0, 0.01, "suffix:m") var ground_offset: float = 0.04

@export_group("Passive Route", "passive_")
@export_color_no_alpha var passive_color: Color = Color(0.1, 0.38, 0.17)
@export_range(0.0, 1.0, 0.01) var passive_opacity: float = 0.35
@export_range(0.02, 1.0, 0.01, "suffix:m") var passive_thickness: float = 0.09
## Sizes are from centre to edge.
@export_range(0.05, 3.0, 0.05, "suffix:m") var passive_waypoint_size: float = 0.25
@export_range(0.05, 3.0, 0.05, "suffix:m") var passive_final_size: float = 0.3

@export_group("Emphasized Route", "emphasized_")
@export_color_no_alpha var emphasized_color: Color = Color(0.16, 0.42, 0.2)
@export_range(0.0, 1.0, 0.01) var emphasized_opacity: float = 0.85
@export_range(0.02, 1.0, 0.01, "suffix:m") var emphasized_thickness: float = 0.12
@export_range(0.05, 3.0, 0.05, "suffix:m") var emphasized_waypoint_size: float = 0.4
@export_range(0.05, 3.0, 0.05, "suffix:m") var emphasized_final_size: float = 0.55
## The waypoint a unit is walking to right now stands out only in this state.
@export_color_no_alpha var emphasized_active_color: Color = Color(0.1, 0.55, 0.2)
@export_range(0.05, 3.0, 0.05, "suffix:m") var emphasized_active_size: float = 0.55

@export_group("Transition")
@export_range(0.0, 2.0, 0.01, "suffix:s") var transition_duration: float = 0.15

var _dirty: bool = false
## Queues of the selected entities, idle ones included.
var _queues: Array[OrderQueue] = []
## The queues that are moving. Queue i owns leg instance i.
var _moving: Array[OrderQueue] = []
var _waypoints: Dictionary[Vector3, Waypoint] = {}

## Whether Shift is held.
var _emphasized: bool = false
## What is shown now: 0 is passive, 1 is emphasized. Moves towards _emphasized at a
## constant rate, so a change of mind simply turns it around where it is.
var _emphasis: float = 0.0


func _ready() -> void:
	process_priority = PROCESS_PRIORITY
	hide()
	set_process(false)
	if selection == null or legs == null or markers == null:
		push_error("RouteOverlay needs 'selection', 'legs' and 'markers'; routes are off.")
		set_process_input(false)
		return
	selection.selection_changed.connect(_watch_queues)
	_watch_queues(selection.get_selected_entities())


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_WINDOW_FOCUS_OUT:
			_set_emphasized(false)


## Only watches Shift, and never consumes anything. Mouse events carry the state
## of Shift too, which corrects a press or release that was missed.
func _input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key != null:
		if key.keycode == KEY_SHIFT:
			_set_emphasized(key.pressed)
		return
	var mouse := event as InputEventMouse
	if mouse != null:
		_set_emphasized(mouse.shift_pressed)


func _process(delta: float) -> void:
	_advance_emphasis(delta)
	if _dirty:
		_dirty = false
		_lay_out()
		_apply_appearance()

	for i: int in _moving.size():
		legs.multimesh.set_instance_transform(i, _leg_transform(
			_moving[i].mover.entity.global_position, _moving[i].get_active_order().get_destination()
		))
	visible = not _moving.is_empty() and (show_passive_routes or _emphasis > 0.0)
	if not visible and not _is_in_transition():
		set_process(false)


## The destinations drawn now, each once even if several units share it.
func get_waypoints() -> Array[Vector3]:
	var none: Array[Vector3] = []
	return _waypoints.keys() if visible else none


## The number of line segments drawn now.
func get_leg_count() -> int:
	return maxi(legs.multimesh.visible_instance_count, 0) if visible else 0


## 0 is the passive look, 1 the emphasized one, anything between a transition.
func get_emphasis() -> float:
	return _emphasis


func _set_emphasized(emphasized: bool) -> void:
	if emphasized == _emphasized:
		return
	_emphasized = emphasized
	# If passive routes are off, nothing was kept up to date while hidden.
	if not visible:
		_dirty = true
	set_process(true)


func _is_in_transition() -> bool:
	return _emphasis != float(_emphasized)


func _advance_emphasis(delta: float) -> void:
	if not _is_in_transition():
		return
	var step: float = delta / transition_duration if transition_duration > 0.0 else 1.0
	_emphasis = move_toward(_emphasis, float(_emphasized), step)
	_apply_appearance()


## Blends the two looks. Each material belongs to this overlay alone, so changing it
## affects nothing else.
func _apply_appearance() -> void:
	var weight: float = smoothstep(0.0, 1.0, _emphasis)
	var passive := Color(passive_color, passive_opacity if show_passive_routes else 0.0)
	var line_color: Color = passive.lerp(Color(emphasized_color, emphasized_opacity), weight)

	var line := legs.material_override as ShaderMaterial
	line.set_shader_parameter(&"line_color", line_color)
	line.set_shader_parameter(&"line_width", lerpf(passive_thickness, emphasized_thickness, weight))
	line.set_shader_parameter(&"dash_length", dash_length)
	line.set_shader_parameter(&"gap_length", gap_length)

	var mark := markers.material_override as ShaderMaterial
	mark.set_shader_parameter(&"waypoint_color", line_color)
	mark.set_shader_parameter(
		&"active_color", passive.lerp(Color(emphasized_active_color, emphasized_opacity), weight)
	)
	mark.set_shader_parameter(
		&"waypoint_size", lerpf(passive_waypoint_size, emphasized_waypoint_size, weight)
	)
	mark.set_shader_parameter(
		&"active_size", lerpf(passive_waypoint_size, emphasized_active_size, weight)
	)
	mark.set_shader_parameter(
		&"final_size", lerpf(passive_final_size, emphasized_final_size, weight)
	)


func _watch_queues(entities: Array[Node3D]) -> void:
	for queue: Variant in _queues:
		if is_instance_valid(queue):
			(queue as OrderQueue).orders_changed.disconnect(_mark_dirty)
	_queues.clear()
	for entity: Node3D in entities:
		var queue: OrderQueue = OrderQueue.find_for(entity)
		if queue != null:
			_queues.append(queue)
			queue.orders_changed.connect(_mark_dirty)
	_mark_dirty()


func _mark_dirty() -> void:
	_dirty = true
	set_process(true)


## Rewrites the instance lists: first one leg per moving unit, which _process()
## keeps up to date, then the legs between waypoints, which do not move.
func _lay_out() -> void:
	_moving.clear()
	_waypoints.clear()
	# Used as a set of [from, to], so that units with the same orders share legs
	# instead of drawing them on top of each other.
	var fixed_legs: Dictionary[Array, bool] = {}
	for queue: OrderQueue in _queues:
		if queue.is_idle():
			continue
		_moving.append(queue)
		var previous: Vector3 = queue.get_active_order().get_destination()
		_waypoint_at(previous).is_active = true
		for order: MoveCommand in queue.get_pending_orders():
			if previous.distance_to(order.get_destination()) >= MIN_LEG_LENGTH:
				fixed_legs[[previous, order.get_destination()]] = true
			previous = order.get_destination()
			_waypoint_at(previous)
		_waypoint_at(previous).is_final = true

	_resize(legs.multimesh, _moving.size() + fixed_legs.size())
	var index: int = _moving.size()
	for leg: Array in fixed_legs:
		legs.multimesh.set_instance_transform(index, _leg_transform(leg[0], leg[1]))
		index += 1

	_resize(markers.multimesh, _waypoints.size())
	index = 0
	for point: Vector3 in _waypoints:
		_place_marker(index, point, _waypoints[point])
		index += 1


func _waypoint_at(point: Vector3) -> Waypoint:
	if not _waypoints.has(point):
		_waypoints[point] = Waypoint.new()
	return _waypoints[point]


## Grows in powers of two, so adding waypoints rarely reallocates the buffer.
func _resize(multimesh: MultiMesh, count: int) -> void:
	if count > multimesh.instance_count:
		multimesh.instance_count = nearest_po2(count)
	multimesh.visible_instance_count = count


## Stretches the 1 x 1 m quad between two points; the shader sets its width. Its local -Z edge, where the shader
## starts counting dashes, is at the destination.
func _leg_transform(from: Vector3, to: Vector3) -> Transform3D:
	var back: Vector3 = from - to
	back.y = 0.0
	var length: float = back.length()
	if length < MIN_LEG_LENGTH:
		return Transform3D(Basis.from_scale(Vector3.ZERO), to)
	var side: Vector3 = Vector3.UP.cross(back / length)
	var center: Vector3 = to + back * 0.5 + Vector3.UP * ground_offset
	return Transform3D(Basis(side, Vector3.UP, back), center)


func _place_marker(index: int, point: Vector3, waypoint: Waypoint) -> void:
	var place: Vector3 = point + Vector3.UP * (ground_offset + 0.01)
	markers.multimesh.set_instance_transform(index, Transform3D(Basis.IDENTITY, place))
	markers.multimesh.set_instance_custom_data(
		index, Color(float(waypoint.is_active), float(waypoint.is_final), 0.0)
	)
