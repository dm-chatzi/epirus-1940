class_name MoveMarker
extends MeshInstance3D
## Short-lived mark on the ground where a move order was given. Animates once and
## frees itself. The mesh and material are shared; only per-instance values change.

@export var color: Color = Color(0.2, 0.62, 0.28, 0.95)
@export_range(0.1, 5.0, 0.05, "suffix:m") var radius: float = 0.9
## Size at the start, relative to radius. Above 1 the marker closes in on the point.
@export_range(0.1, 3.0, 0.05) var start_scale: float = 1.35
@export_range(0.1, 5.0, 0.05, "suffix:s") var lifetime: float = 0.75
## The last part of the lifetime, spent fading out.
@export_range(0.0, 5.0, 0.05, "suffix:s") var fade_duration: float = 0.45
## Height above the ground, against z-fighting.
@export_range(0.0, 1.0, 0.01, "suffix:m") var vertical_offset: float = 0.06


func _ready() -> void:
	position.y += vertical_offset
	_set_color(color)
	var end_scale := Vector3(radius, 1.0, radius)
	scale = Vector3(radius * start_scale, 1.0, radius * start_scale)

	var fade: float = minf(fade_duration, lifetime)
	var tween: Tween = create_tween().set_parallel()
	tween.tween_property(self, ^"scale", end_scale, lifetime).set_trans(
		Tween.TRANS_CUBIC
	).set_ease(Tween.EASE_OUT)
	tween.tween_method(_set_color, color, Color(color, 0.0), fade).set_delay(lifetime - fade)
	tween.finished.connect(queue_free)


func _set_color(value: Color) -> void:
	set_instance_shader_parameter(&"marker_color", value)
