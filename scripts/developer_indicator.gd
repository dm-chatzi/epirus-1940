class_name DeveloperIndicator
extends PanelContainer
## A small line of text in the upper-right corner, for developer tools. Purely visual:
## it shows what it is told to and ignores the mouse.

## When off, nothing is ever shown. The developer tools still work.
@export var enabled: bool = true
## Distance from the right and top edges of the screen.
@export var screen_margin: Vector2 = Vector2(16, 16)

@export_group("Colors")
@export var text_color: Color = Color(0.87, 0.74, 0.48)
@export var background_color: Color = Color(0.07, 0.075, 0.06, 0.72)
@export var border_color: Color = Color(0.62, 0.54, 0.36, 0.45)

@export_group("Timing")
## How long show_briefly() stays fully visible before it fades.
@export_range(0.0, 10.0, 0.1, "suffix:s") var confirmation_duration: float = 1.2
@export_range(0.0, 5.0, 0.05, "suffix:s") var fade_duration: float = 0.4

var _fade: Tween

@onready var _label: Label = $Label


func _ready() -> void:
	hide()
	# Anchored to the top-right corner and growing to the left, so it follows the window.
	offset_left = -screen_margin.x
	offset_right = -screen_margin.x
	offset_top = screen_margin.y
	offset_bottom = screen_margin.y
	_label.add_theme_color_override(&"font_color", text_color)
	var style := get_theme_stylebox(&"panel") as StyleBoxFlat
	style.bg_color = background_color
	style.border_color = border_color


## Shows the text until the next call.
func show_text(text: String) -> void:
	if _fade != null:
		_fade.kill()
	_label.text = text
	modulate.a = 1.0
	visible = enabled


## Shows the text for a moment, then fades out.
func show_briefly(text: String) -> void:
	show_text(text)
	if not enabled:
		return
	# A Tween changes a property over time; this one waits, fades, then hides.
	_fade = create_tween()
	_fade.tween_interval(confirmation_duration)
	_fade.tween_property(self, ^"modulate:a", 0.0, fade_duration)
	_fade.tween_callback(hide)
