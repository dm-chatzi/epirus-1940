class_name MoveConfirmation
extends Node3D
## Shows one MoveMarker per accepted move, however many units received it. The marker sits at
## the effective point of the accepting unit nearest the click (CommandDispatcher.move_accepted),
## so it shows where a unit really stops. Purely visual; the game works the same without it.

@export var commands: CommandDispatcher
@export var marker_scene: PackedScene


func _ready() -> void:
	if commands == null or marker_scene == null:
		push_error("MoveConfirmation needs 'commands' and 'marker_scene'; markers are off.")
		return
	commands.move_accepted.connect(_on_move_accepted)


func _on_move_accepted(_command: MoveCommand, marker_point: Vector3) -> void:
	var marker := marker_scene.instantiate() as MoveMarker
	marker.position = marker_point
	add_child(marker)
