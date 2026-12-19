class_name MoveConfirmation
extends Node3D
## Shows a MoveMarker for every accepted move command: one per command, however
## many units received it. Purely visual; the game works the same without it.

@export var commands: CommandDispatcher
@export var marker_scene: PackedScene


func _ready() -> void:
	if commands == null or marker_scene == null:
		push_error("MoveConfirmation needs 'commands' and 'marker_scene'; markers are off.")
		return
	commands.command_accepted.connect(_on_command_accepted)


func _on_command_accepted(command: Command, _recipient_count: int) -> void:
	var move := command as MoveCommand
	if move == null:
		return
	var marker := marker_scene.instantiate() as MoveMarker
	marker.position = move.get_destination()
	add_child(marker)
