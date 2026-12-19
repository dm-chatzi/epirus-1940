class_name DeveloperTools
extends Node
## Keyboard shortcuts for testing, in debug builds only:
##   F3 (debug_cycle_move_speed) .... unit movement speed x1 > x2 > x3 > x5 > x1
##
## Changes the shared DebugSettings and shows the result. Gameplay does not know this
## node exists: without it, everything runs at normal speed.

@export var settings: DebugSettings
@export var indicator: DeveloperIndicator


func _ready() -> void:
	if settings == null or indicator == null:
		push_error("DeveloperTools needs 'settings' and 'indicator'; developer tools are off.")
		set_process_unhandled_key_input(false)
	elif not settings.is_available():
		set_process_unhandled_key_input(false)
		queue_free()


## The settings can outlive this node, for example when the scene is reloaded.
func _exit_tree() -> void:
	if settings != null:
		settings.reset()


## Only gets keys that the UI and the game did not use.
func _unhandled_key_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"debug_cycle_move_speed"): # ignores keyboard echo
		settings.cycle_move_speed()
		_show_move_speed()
		get_viewport().set_input_as_handled()


func _show_move_speed() -> void:
	var multiplier: String = str(settings.get_move_speed_multiplier()).trim_suffix(".0")
	var text: String = "DEV  |  MOVE ×%s" % multiplier
	if settings.is_normal_move_speed():
		indicator.show_briefly(text)
	else:
		indicator.show_text(text)
