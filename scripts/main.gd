extends Node3D
## Test scene: right-click on the ground and the unit walks there.

@onready var _unit: Unit = $Unit


func _unhandled_input(event: InputEvent) -> void:
	var click := event as InputEventMouseButton
	if click == null or not click.pressed or click.button_index != MOUSE_BUTTON_RIGHT:
		return

	var point: Variant = _ground_point(click.position)
	if point != null:
		_unit.move_to(point)


## Where the mouse ray hits the flat ground (y = 0), or null if it misses.
## No physics needed: we intersect the ray with a mathematical plane.
func _ground_point(screen_pos: Vector2) -> Variant:
	# Ask the viewport for whichever camera is active (the CameraRig's).
	var camera: Camera3D = get_viewport().get_camera_3d()
	var origin: Vector3 = camera.project_ray_origin(screen_pos)
	var direction: Vector3 = camera.project_ray_normal(screen_pos)
	return Plane(Vector3.UP, 0.0).intersects_ray(origin, direction)
