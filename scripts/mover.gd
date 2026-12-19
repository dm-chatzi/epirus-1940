class_name Mover
extends Node
## Component that moves its entity in a straight line to one destination.
##
## It knows nothing about orders or queues; OrderQueue tells it where to go and
## should be its only user. A navigation-based version can replace it by keeping
## move_to(), stop() and the arrived signal.

## Emitted once when the destination is reached. Never emitted by stop() or when
## move_to() replaces the destination.
signal arrived

## The object that is moved.
@export var entity: Node3D
## Will move to a balance Resource later.
@export_range(0.1, 50.0, 0.1, "suffix:m/s") var move_speed: float = 3.0
## Optional. Speeds up movement while testing; without it, units move at move_speed.
@export var debug_settings: DebugSettings

var _destination: Vector3
var _moving: bool = false


func _ready() -> void:
	if entity == null:
		push_error("Mover '%s' has no entity assigned; it cannot move." % get_path())
	set_process(_moving)


func _process(delta: float) -> void:
	advance(delta)


## Replaces the current destination, if any. Arrival is always reported by a later
## advance(), never from inside this call, even if the entity is already there.
func move_to(destination: Vector3) -> void:
	if entity == null:
		return
	_destination = destination
	_moving = true
	set_process(true)


func stop() -> void:
	_moving = false
	set_process(false)


func is_moving() -> bool:
	return _moving


## move_speed with the developer multiplier applied. Read again on every step, so a
## change also affects a unit that is already moving.
func get_effective_speed() -> float:
	if debug_settings == null:
		return move_speed
	return move_speed * debug_settings.get_move_speed_multiplier()


## One simulation step of `delta` seconds. Called every frame while moving.
func advance(delta: float) -> void:
	if not _moving:
		return

	var to_destination: Vector3 = _destination - entity.global_position
	to_destination.y = 0.0
	var distance: float = to_destination.length()
	var step: float = get_effective_speed() * delta

	if distance <= step:
		entity.global_position = Vector3(_destination.x, entity.global_position.y, _destination.z)
		stop()
		arrived.emit()
		return

	var direction: Vector3 = to_destination / distance
	entity.global_position += direction * step
	entity.look_at(entity.global_position + direction, Vector3.UP)
