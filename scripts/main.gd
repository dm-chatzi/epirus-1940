extends Node3D
## Test scene: right-click on the ground and the selected units walk there.
##
## Right clicks made during a selection gesture or a camera drag never get here:
## SelectionController and CameraRig consume them first (_input() runs before
## _unhandled_input(), and children get _unhandled_input() before their parent).

@export var selection: Selection
@export var ground: Ground

@export_group("Debug")
## Print movement orders to the Output panel.
@export var debug_logging: bool = false


func _ready() -> void:
	if selection == null or ground == null:
		push_error("Main needs 'selection' and 'ground'; right-click movement is off.")
		set_process_unhandled_input(false)


func _unhandled_input(event: InputEvent) -> void:
	var click := event as InputEventMouseButton
	if click == null or not click.pressed or click.button_index != MOUSE_BUTTON_RIGHT:
		return
	if selection.get_selection_count() == 0:
		return

	var point: Variant = _ground_point(click.position)
	if point == null:
		return
	if not ground.contains_point(point):
		_log("Order rejected, outside the map: %s" % point)
		return
	_issue_move_order(selection.get_selected_entities(), point)


## Temporary: the one place that turns a click into movement. Will create a
## MoveCommand once the command system exists.
func _issue_move_order(entities: Array[Node3D], destination: Vector3) -> void:
	var recipients: int = 0
	for entity: Node3D in entities:
		var unit := entity as Unit
		if unit != null:
			unit.move_to(destination)
			recipients += 1
	_log("Order issued to %d units, destination %s" % [recipients, destination])


## Where the mouse ray hits the flat ground (y = 0), or null if it misses
## or there is no camera. The plane is infinite: check the map boundaries separately.
## No physics needed: we intersect the ray with a mathematical plane.
func _ground_point(screen_pos: Vector2) -> Variant:
	# Ask the viewport for whichever camera is active (the CameraRig's).
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera == null:
		push_warning("Main: the viewport has no active Camera3D; move order ignored.")
		return null
	var origin: Vector3 = camera.project_ray_origin(screen_pos)
	var direction: Vector3 = camera.project_ray_normal(screen_pos)
	return Plane(Vector3.UP, 0.0).intersects_ray(origin, direction)


func _log(message: String) -> void:
	if debug_logging:
		print("[Movement] ", message)
