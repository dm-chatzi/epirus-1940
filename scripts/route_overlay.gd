class_name RouteOverlay
extends Node3D
## Shows the route of every selected unit that is moving: the ground it still has to cross,
## along the paths the dispatcher accepted, and a mark at each destination that was ordered.
## It is subtle by default (passive) and stands out while Shift is held (emphasized).
##
## Purely visual: it reads Selection, OrderQueue and Mover and never changes them. It queries no
## navigation: every line comes from the plans already accepted (OrderQueue.get_remaining_routes()).
##
## What is drawn (M04.4):
## - Lines: one flat quad per straight piece of route. The first piece of a moving unit starts at
##   the unit's ground position and is moved every frame. The other pieces are fixed and are only
##   rebuilt when orders, the selection or a corner change. Pieces that several units share are
##   drawn once. An automatic corner is a plain bend: it gets no mark.
## - Marks: one per ordered destination, at the point where that order really ends (the effective
##   point of a corrected click). A diamond for an intermediate destination, a ring with a centre
##   for a unit's final destination. Destinations shared by several units are drawn once. When
##   symbols coincide, the final ring wins over the diamond; the active one only changes colour and
##   size.
##
## Each kind of shape is one MultiMesh: one mesh drawn many times, each time with its own
## transform. A line is a stretched flat quad, because engine line primitives have no thickness.
## Order, selection and corner changes only mark the overlay for a new layout, which runs at most
## once per frame. A walking unit changes just the transform of its own first piece.
##
## Both looks share the same geometry. They differ only in shader parameters, which are blended by
## one number, the emphasis. It processes only while a selected unit is moving or the look is
## changing. Units: metres and seconds; distances in the ground plane (XZ).

## Run after the units have moved, so lines start at this frame's positions.
const PROCESS_PRIORITY: int = 100
## Pieces shorter than this (XZ, metres) are not drawn.
const MIN_LEG_LENGTH: float = 0.01
## Fixed pieces that match to this grid (1 mm, XZ) are the same piece: far below any visible
## difference, far above float noise. Shared pieces are only saved work; a repeat would not be brighter.
const KEY_GRID: float = 1000.0
## Destinations this close (XZ, metres) are one mark. Several units given one click end up within
## about 1 cm of each other (the server's snapping), and a mark is 0.25 m or more across.
const MARK_MERGE: float = 0.05
## The marks sit this far above the ground, on top of the lines.
const MARK_LIFT: float = 0.01


## What is drawn at one destination, possibly shared by several units.
class Waypoint:
	var point: Vector3
	## Position in the order the marks were first met, so ties always pick the same one.
	var index: int
	var is_active: bool = false ## Someone is walking here now.
	var is_final: bool = false ## Someone's route ends here.

	func _init(at: Vector3, order: int) -> void:
		point = at
		index = order


@export var selection: Selection
## Heights of the lines and marks come from here, not from the baked mesh or the units.
@export var ground: Ground
@export var legs: MultiMeshInstance3D
@export var markers: MultiMeshInstance3D

@export_group("General")
## When off, routes are shown only while Shift is held.
@export var show_passive_routes: bool = true:
	set(value):
		show_passive_routes = value
		# A look change only: the geometry is still right, so nothing is laid out again.
		_appearance_dirty = true
		set_process(true)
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

## The queues of the selected entities, idle ones included. Freed ones are dropped by _watch_queues().
var _queues: Array[OrderQueue] = []
## The queues that are moving, in layout order. Instance i of the legs is _moving[i]'s first piece.
var _moving: Array[OrderQueue] = []
## For each moving unit: where its first piece ends (its next corner, or its own position).
var _leading_to: PackedVector3Array = PackedVector3Array()
## Fixed pieces of the last layout, as pairs of points (from, to), each shared piece once.
var _fixed: PackedVector3Array = PackedVector3Array()
var _fixed_seen: Dictionary[Array, bool] = {}
## What was handed to the two MultiMeshes, kept on the CPU. A headless renderer stores no MultiMesh
## data, so reading a MultiMesh back gives identity there; tests read these inputs instead.
var _leg_inputs: Array[Transform3D] = []
var _mark_inputs: Array[Transform3D] = []
var _mark_flags: PackedColorArray = PackedColorArray()
## The marks of the last layout, in the order they were first met.
var _waypoints: Array[Waypoint] = []
## The same marks by MARK_MERGE cell, so finding a mark looks at nine cells, not every mark.
var _waypoint_cells: Dictionary[Vector2i, Array] = {}

var _geometry_dirty: bool = false
var _appearance_dirty: bool = false
## How many times the geometry was laid out. Tests use it to show that a look change or Shift
## does not rebuild anything.
var _layout_count: int = 0

## Whether Shift is held.
var _emphasized: bool = false
## What is shown now: 0 is passive, 1 is emphasized. Moves towards _emphasized at a
## constant rate, so a change of mind simply turns it around where it is.
var _emphasis: float = 0.0


func _ready() -> void:
	process_priority = PROCESS_PRIORITY
	hide()
	set_process(false)
	if selection == null or ground == null or legs == null or markers == null:
		push_error("RouteOverlay needs 'selection', 'ground', 'legs' and 'markers'; routes are off.")
		set_process_input(false)
		return
	# The look is applied once here, and then only when it changes (passive toggle, Shift transition).
	# Without this the shaders keep their own defaults (white) until the first change.
	_appearance_dirty = true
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
	if _geometry_dirty:
		_geometry_dirty = false
		_lay_out()
	if _appearance_dirty:
		_appearance_dirty = false
		_apply_appearance()
	_place_first_pieces()

	visible = not _moving.is_empty() and (show_passive_routes or _emphasis > 0.0)
	if not visible and not _is_in_transition():
		set_process(false)


## The destinations drawn now, each once even if several units share it, in the order they were
## first met. Empty while hidden.
func get_waypoints() -> Array[Vector3]:
	var points: Array[Vector3] = []
	if visible:
		for waypoint: Waypoint in _waypoints:
			points.append(waypoint.point)
	return points


## The number of line pieces drawn now.
func get_leg_count() -> int:
	return maxi(legs.multimesh.visible_instance_count, 0) if visible else 0


## The line pieces handed to the GPU, as pairs of ground points (from, to, from, to, ...), without
## the zero-length ones. These are the MultiMesh inputs of the last layout and the moving pieces
## since: valid while the overlay is visible (a hidden one keeps no moving piece up to date).
func get_drawn_legs() -> PackedVector3Array:
	var pieces := PackedVector3Array()
	for placed: Transform3D in _leg_inputs:
		var back: Vector3 = placed.basis.z
		if back.length() < MIN_LEG_LENGTH:
			continue # a zero scale: nothing drawn
		var centre: Vector3 = placed.origin - Vector3.UP * ground_offset
		pieces.append(centre + back * 0.5)
		pieces.append(centre - back * 0.5)
	return pieces


## The marks handed to the GPU: { point, active, final } for each. Same limits as get_drawn_legs().
func get_drawn_markers() -> Array[Dictionary]:
	var marks: Array[Dictionary] = []
	for index: int in _mark_inputs.size():
		var flags: Color = _mark_flags[index]
		marks.append({
			"point": _mark_inputs[index].origin - Vector3.UP * (ground_offset + MARK_LIFT),
			"active": flags.r > 0.5,
			"final": flags.g > 0.5,
		})
	return marks


## How many times the geometry has been laid out since the scene started.
func get_layout_count() -> int:
	return _layout_count


## 0 is the passive look, 1 the emphasized one, anything between a transition.
func get_emphasis() -> float:
	return _emphasis


func _set_emphasized(emphasized: bool) -> void:
	if emphasized == _emphasized:
		return
	_emphasized = emphasized
	# Only the look changes here. The geometry is kept current by its own events (orders, the
	# selection, corners), even while hidden, so there is nothing to rebuild on Shift.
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


## Watches the live queues of the selection. Only these are connected: an unselected unit
## has no listener here, and a freed one is dropped.
func _watch_queues(entities: Array[Node3D]) -> void:
	for entry: Variant in _queues:
		if is_instance_valid(entry):
			_disconnect_queue(entry as OrderQueue)
	_queues.clear()
	for entity: Node3D in entities:
		var queue: OrderQueue = OrderQueue.find_for(entity)
		if queue != null:
			_queues.append(queue)
			_connect_queue(queue)
	_mark_geometry_dirty()


func _connect_queue(queue: OrderQueue) -> void:
	queue.orders_changed.connect(_mark_geometry_dirty)
	queue.route_advanced.connect(_mark_geometry_dirty)


func _disconnect_queue(queue: OrderQueue) -> void:
	queue.orders_changed.disconnect(_mark_geometry_dirty)
	queue.route_advanced.disconnect(_mark_geometry_dirty)


## Several changes in one frame cost one layout: it runs in _process().
func _mark_geometry_dirty() -> void:
	_geometry_dirty = true
	set_process(true)


## Rebuilds everything that depends on orders: the fixed pieces, the marks and the
## per-unit starting data. Reads the owners' current state, so it is right whatever
## happened in this frame.
func _lay_out() -> void:
	_layout_count += 1
	_moving.clear()
	_leading_to.clear()
	_waypoints.clear()
	_waypoint_cells.clear()
	_fixed.clear()
	_fixed_seen.clear()

	for entry: Variant in _queues:
		if not is_instance_valid(entry):
			continue
		var queue := entry as OrderQueue
		if queue.is_idle():
			continue
		var routes: Array[PackedVector3Array] = queue.get_remaining_routes()
		if routes.is_empty() or routes[0].is_empty():
			continue # the mover is not walking, so nothing ahead to show
		_moving.append(queue)
		var first: PackedVector3Array = routes[0]
		_leading_to.append(first[1] if first.size() > 1 else first[0])
		_add_fixed_pieces(first, 1)
		for index: int in range(1, routes.size()):
			_add_fixed_pieces(routes[index], 0)
		for index: int in routes.size():
			var waypoint := _waypoint_at(routes[index][-1])
			if index == 0:
				waypoint.is_active = true
			if index == routes.size() - 1:
				waypoint.is_final = true

	var fixed_count: int = int(_fixed.size() / 2.0) # pairs of points
	_resize(legs.multimesh, _moving.size() + fixed_count)
	_leg_inputs.resize(_moving.size() + fixed_count)
	_place_first_pieces()
	for index: int in fixed_count:
		_set_leg(_moving.size() + index, _leg_transform(_fixed[2 * index], _fixed[2 * index + 1]))

	_resize(markers.multimesh, _waypoints.size())
	_mark_inputs.resize(_waypoints.size())
	_mark_flags.resize(_waypoints.size())
	for index: int in _waypoints.size():
		_place_marker(index, _waypoints[index])


## Adds the pieces of `route` from point `first` on, each one once per layout. Zero-length
## pieces (a repeated point) are skipped, so no join gets a duplicate.
func _add_fixed_pieces(route: PackedVector3Array, first: int) -> void:
	for index: int in range(first, route.size() - 1):
		var from: Vector3 = route[index]
		var to: Vector3 = route[index + 1]
		if Vector2(from.x - to.x, from.z - to.z).length() < MIN_LEG_LENGTH:
			continue
		var key: Array = [_key(from), _key(to)]
		if _fixed_seen.has(key):
			continue
		_fixed_seen[key] = true
		_fixed.append(from)
		_fixed.append(to)


## The first piece of every moving unit: from where it stands now to its next corner. Runs every
## frame, so it stays on the unit while it walks, and it is also part of each layout.
func _place_first_pieces() -> void:
	for index: int in _moving.size():
		var queue: Variant = _moving[index]
		if not is_instance_valid(queue):
			_mark_geometry_dirty() # a freed unit: laid out again next frame
			continue
		var start: Vector3 = _ground_point((queue as OrderQueue).mover.entity.global_position)
		_set_leg(index, _leg_transform(start, _leading_to[index]))


## The mark for this destination: an existing one within MARK_MERGE (the earliest met, on a tie),
## or a new one. The nine cells around the point hold every candidate.
func _waypoint_at(point: Vector3) -> Waypoint:
	var cell: Vector2i = Vector2i(floori(point.x / MARK_MERGE), floori(point.z / MARK_MERGE))
	var found: Waypoint = null
	for x: int in range(cell.x - 1, cell.x + 2):
		for z: int in range(cell.y - 1, cell.y + 2):
			var candidates: Array = _waypoint_cells.get(Vector2i(x, z), [])
			for candidate: Waypoint in candidates:
				if Vector2(candidate.point.x - point.x, candidate.point.z - point.z).length() <= MARK_MERGE:
					if found == null or candidate.index < found.index:
						found = candidate
	if found == null:
		found = Waypoint.new(_ground_point(point), _waypoints.size())
		_waypoints.append(found)
		if not _waypoint_cells.has(cell):
			_waypoint_cells[cell] = []
		_waypoint_cells[cell].append(found)
	return found


## Grows in powers of two, so adding waypoints rarely reallocates the buffer.
func _resize(multimesh: MultiMesh, count: int) -> void:
	if count > multimesh.instance_count:
		multimesh.instance_count = nearest_po2(count)
	multimesh.visible_instance_count = count


## Stretches the 1 x 1 m quad between two points; the shader sets its width. Its local -Z edge, where the shader
## starts counting dashes, is at the destination (`to`).
func _leg_transform(from: Vector3, to: Vector3) -> Transform3D:
	var back: Vector3 = from - to
	back.y = 0.0
	var length: float = back.length()
	if length < MIN_LEG_LENGTH:
		return Transform3D(Basis.from_scale(Vector3.ZERO), to)
	var side: Vector3 = Vector3.UP.cross(back / length)
	var center: Vector3 = to + back * 0.5 + Vector3.UP * ground_offset
	return Transform3D(Basis(side, Vector3.UP, back), center)


func _place_marker(index: int, waypoint: Waypoint) -> void:
	var place: Vector3 = waypoint.point + Vector3.UP * (ground_offset + MARK_LIFT)
	var flags := Color(float(waypoint.is_active), float(waypoint.is_final), 0.0)
	markers.multimesh.set_instance_transform(index, Transform3D(Basis.IDENTITY, place))
	markers.multimesh.set_instance_custom_data(index, flags)
	_mark_inputs[index] = Transform3D(Basis.IDENTITY, place)
	_mark_flags[index] = flags


## Hands one line piece to the GPU, and keeps the same input on the CPU.
func _set_leg(index: int, placed: Transform3D) -> void:
	legs.multimesh.set_instance_transform(index, placed)
	_leg_inputs[index] = placed


## The height of the surface under a point: the only height the overlay uses.
func _ground_point(point: Vector3) -> Vector3:
	return ground.get_surface_point(point)


## Points that are equal on the map grid (XZ, to one millimetre) share a key.
func _key(point: Vector3) -> Vector2i:
	return Vector2i(roundi(point.x * KEY_GRID), roundi(point.z * KEY_GRID))
