class_name Mover
extends Node
## Component that walks its entity along a path: a polyline of ground points.
##
## OrderQueue gives it the path of the active order, already planned and checked by
## CommandDispatcher. Mover owns only the progress along that path. It does not look for
## routes and does not choose the next order.
##
## Each advance(delta) has one distance budget: move_speed (with the developer multiplier)
## times delta. The budget is spent across the corners of the same path, so a long step
## does not stop at the first bend. Reaching the last point is the only completion; a
## corner is passed silently. Units: metres and seconds.

## Emitted once when the last point of the path is reached. Never emitted by stop(), by
## follow(), or when a new path replaces the old one.
signal arrived

## Emitted when one advance() passed one or more corners and the walk goes on (the path's last
## point is not reached in that step). The remaining route got shorter; no order was completed,
## so OrderQueue does not report it as one. A step that reaches the end emits arrived instead.
signal corner_passed

## The object that is moved.
@export var entity: Node3D
## Will move to a balance Resource later.
@export_range(0.1, 50.0, 0.1, "suffix:m/s") var move_speed: float = 3.0
## Optional. Speeds up movement while testing; without it, units move at move_speed.
@export var debug_settings: DebugSettings

## The points of the active path. Element 0 is where the path starts; the entity walks
## from its own position towards element 1, then on.
var _path: PackedVector3Array = PackedVector3Array()
## Index of the point being walked to. Element 0 is never a target.
var _next: int = 0
var _moving: bool = false


func _ready() -> void:
	if entity == null:
		push_error("Mover '%s' has no entity assigned; it cannot move." % get_path())
	set_process(_moving)


func _process(delta: float) -> void:
	advance(delta)


## Starts walking `path` (ground points, element 0 is the start). It replaces any path in
## progress, without an arrival. The Mover keeps its own copy: later changes of `path` do nothing.
## Arrival is always reported by a later advance(), never from inside this call, even for a path
## with no distance in it.
func follow(path: PackedVector3Array) -> void:
	if entity == null:
		return
	if path.is_empty():
		push_error("Mover '%s' was given an empty path; it stops." % entity.name)
		stop()
		return
	_path = path.duplicate()
	_next = 1
	_moving = true
	set_process(true)


## One straight segment from where the entity stands to `destination`, without any checks.
## Only for navigation-free tests and tools: orders go through OrderQueue.
func move_to(destination: Vector3) -> void:
	if entity == null:
		return
	follow(PackedVector3Array([entity.global_position, destination]))


## Stops where it stands and forgets the path. No arrival is reported.
func stop() -> void:
	_path = PackedVector3Array()
	_next = 0
	_moving = false
	set_process(false)


func is_moving() -> bool:
	return _moving


## Where the walk ends: the last point of the active path. Idle: where the entity stands.
## OrderQueue's accepted order must agree with this (tested).
func get_destination() -> Vector3:
	if not _moving:
		return entity.global_position
	return _path[-1]


## The ground points still to walk: where the entity stands now, then the corners and the end
## of the active path. Empty when not moving. A copy: changing it changes nothing.
func get_remaining_path() -> PackedVector3Array:
	if not _moving:
		return PackedVector3Array()
	var remaining := PackedVector3Array([entity.global_position])
	remaining.append_array(_path.slice(_next))
	return remaining


## move_speed with the developer multiplier applied. Read again on every step, so a
## change also affects a unit that is already moving.
func get_effective_speed() -> float:
	if debug_settings == null:
		return move_speed
	return move_speed * debug_settings.get_move_speed_multiplier()


## One simulation step of `delta` seconds. Called every frame while moving.
## Never moves more than the budget, never overshoots a corner, and turns only towards a
## segment with a real length.
func advance(delta: float) -> void:
	if not _moving:
		return

	var budget: float = get_effective_speed() * delta
	var passed_corner: bool = false
	while _next < _path.size():
		var target: Vector3 = _path[_next]
		var here: Vector3 = entity.global_position
		var to_target := Vector3(target.x - here.x, 0.0, target.z - here.z)
		var distance: float = to_target.length()
		if distance <= budget:
			# A corner (or the end) within the budget: snap to it and spend its distance.
			# Zero-length legs also land here, without any division.
			budget -= distance
			entity.global_position = target
			_next += 1
			# The last point is an arrival, not a corner: it is reported below, by arrived.
			passed_corner = _next < _path.size()
			continue

		# The budget ends before the corner, so distance > budget >= 0: no zero division.
		var direction: Vector3 = to_target / distance
		entity.global_position = Vector3(
			here.x + direction.x * budget, target.y, here.z + direction.z * budget
		)
		entity.look_at(entity.global_position + direction, Vector3.UP)
		# Once per step, however many corners the step passed.
		if passed_corner:
			corner_passed.emit()
		return

	# Every point is reached. Stop before the signal: a listener may start a new path.
	stop()
	arrived.emit()
