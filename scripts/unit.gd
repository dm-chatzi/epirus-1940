class_name Unit
extends Node3D
## One soldier (later: one squad). For now it only knows how to walk
## in a straight line to a point on the ground.

## Metres per second. Will move to a balance Resource later.
@export var move_speed: float = 3.0

var _target: Vector3
var _moving: bool = false


## Order the unit to walk to a point on the ground.
func move_to(target: Vector3) -> void:
	_target = target
	_moving = true


func _process(delta: float) -> void:
	if not _moving:
		return

	var to_target: Vector3 = _target - global_position
	to_target.y = 0.0
	var distance: float = to_target.length()
	var step: float = move_speed * delta

	if distance <= step:
		global_position = Vector3(_target.x, global_position.y, _target.z)
		_moving = false
		return

	var direction: Vector3 = to_target / distance
	global_position += direction * step
	look_at(global_position + direction, Vector3.UP)
