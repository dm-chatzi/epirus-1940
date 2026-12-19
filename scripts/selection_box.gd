class_name SelectionBox
extends Control
## Draws the drag rectangle. Purely visual: it ignores the mouse and only draws
## what it is told to. Must cover the viewport, so that its local coordinates
## are viewport coordinates.

@export var fill_color: Color = Color(0.25, 0.55, 0.25, 0.15)
@export var border_color: Color = Color(0.12, 0.42, 0.16, 0.95)
@export_range(0.5, 8.0, 0.5, "suffix:px") var border_width: float = 2.0

var _rect: Rect2


func show_rect(rect: Rect2) -> void:
	show()
	if rect == _rect:
		return
	_rect = rect
	queue_redraw()


func _draw() -> void:
	draw_rect(_rect, fill_color)
	draw_rect(_rect, border_color, false, border_width)
