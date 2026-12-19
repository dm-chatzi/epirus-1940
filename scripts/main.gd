extends Node3D
## Test scene. Turns the player's input into commands for the selected units:
##   Right click ............ move there now
##   Shift + right click .... move there after the current orders
##   X (command_stop) ....... stop and forget all orders
##
## Input that belongs to a selection gesture or a camera drag never gets here:
## SelectionController and CameraRig consume it first (_input() runs before
## _unhandled_input(), and children get _unhandled_input() before their parent).

@export var selection: Selection
@export var commands: CommandDispatcher


func _ready() -> void:
	if selection == null or commands == null:
		push_error("Main needs 'selection' and 'commands'; player orders are off.")
		set_process_unhandled_input(false)


func _unhandled_input(event: InputEvent) -> void:
	if selection.get_selection_count() == 0:
		return

	var click := event as InputEventMouseButton
	if click != null:
		if click.pressed and click.button_index == MOUSE_BUTTON_RIGHT:
			_order_move(click)
	elif event.is_action_pressed(&"command_stop"): # ignores keyboard echo
		commands.submit(StopCommand.new(), selection.get_selected_entities())


func _order_move(click: InputEventMouseButton) -> void:
	var point: Variant = _ground_point(click.position)
	if point == null:
		return
	var mode: MoveCommand.QueueMode = (
		MoveCommand.QueueMode.APPEND if click.shift_pressed else MoveCommand.QueueMode.REPLACE
	)
	commands.submit(MoveCommand.new(point, mode), selection.get_selected_entities())


## Where the mouse ray hits the flat ground (y = 0), or null if it misses
## or there is no camera. The plane is infinite: CommandDispatcher checks the map
## boundaries. No physics needed: we intersect the ray with a mathematical plane.
func _ground_point(screen_pos: Vector2) -> Variant:
	# Ask the viewport for whichever camera is active (the CameraRig's).
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera == null:
		push_warning("Main: the viewport has no active Camera3D; move order ignored.")
		return null
	var origin: Vector3 = camera.project_ray_origin(screen_pos)
	var direction: Vector3 = camera.project_ray_normal(screen_pos)
	return Plane(Vector3.UP, 0.0).intersects_ray(origin, direction)
