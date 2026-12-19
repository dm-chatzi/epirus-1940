class_name MoveCommand
extends Command
## Go to a point in the world.
##
## The sender's command is only a request. CommandDispatcher checks it and gives the
## units its own command, with the destination placed on the ground.

enum QueueMode {
	REPLACE, ## Drop all current orders and go now.
	APPEND, ## Go after finishing the current orders.
}

var _destination: Vector3
var _queue_mode: QueueMode


func _init(to: Vector3, mode: QueueMode = QueueMode.REPLACE) -> void:
	_destination = to
	_queue_mode = mode


func get_destination() -> Vector3:
	return _destination


func get_queue_mode() -> QueueMode:
	return _queue_mode
