class_name SelectionRing
extends MeshInstance3D
## Ring on the ground around an entity. Purely visual: the scene connects the
## signals of Selectable to set_selected() and set_preview(), so it can be swapped
## for another visual without touching the selection code.
##
## The mesh and material are shared by all rings. The settings below only change
## this node's scale and per-instance shader values, never the shared resources.

enum State { NORMAL, PREVIEW, SELECTED }

@export_group("Selected")
@export var color: Color = Color(0.1, 0.75, 0.25):
	set(value):
		color = value
		_update_appearance()

@export_group("Preview")
## Ring colour while the drag box would select this entity.
@export_color_no_alpha var preview_color: Color = Color(0.35, 1.0, 0.15):
	set(value):
		preview_color = value
		_update_appearance()
@export_range(0.0, 1.0, 0.05) var preview_opacity: float = 0.8:
	set(value):
		preview_opacity = value
		_update_appearance()
## Thicker than the confirmed ring, to stand out through the drag box.
@export_range(0.01, 2.0, 0.01, "suffix:m") var preview_thickness: float = 0.2:
	set(value):
		preview_thickness = value
		_update_appearance()

@export_group("Shape")
## Outer radius.
@export_range(0.1, 20.0, 0.05, "suffix:m") var radius: float = 0.9:
	set(value):
		radius = value
		_update_appearance()
## The shader draws it thicker when needed to stay visible from far away.
@export_range(0.01, 2.0, 0.01, "suffix:m") var thickness: float = 0.1:
	set(value):
		thickness = value
		_update_appearance()
## Height above the ground, so the ring does not flicker against it (z-fighting).
@export_range(0.0, 1.0, 0.01, "suffix:m") var vertical_offset: float = 0.03:
	set(value):
		vertical_offset = value
		_update_appearance()

# The two inputs. What is drawn is always derived from them, see _resolve_state().
var _is_selected: bool = false
var _preview: Selectable.Preview = Selectable.Preview.NONE

var _state: State = State.NORMAL


func _ready() -> void:
	_update_appearance()


func set_selected(is_selected: bool) -> void:
	_is_selected = is_selected
	_refresh_state()


func set_preview(preview: Selectable.Preview) -> void:
	_preview = preview
	_refresh_state()


func get_state() -> State:
	return _state


## A preview temporarily overrides the confirmed look.
func _resolve_state() -> State:
	match _preview:
		Selectable.Preview.INCLUDED:
			return State.PREVIEW
		Selectable.Preview.EXCLUDED:
			return State.NORMAL
	return State.SELECTED if _is_selected else State.NORMAL


func _refresh_state() -> void:
	var new_state: State = _resolve_state()
	if new_state == _state:
		return
	_state = new_state
	_update_appearance()


func _update_appearance() -> void:
	if not is_node_ready():
		return
	visible = _state != State.NORMAL
	position.y = vertical_offset
	scale = Vector3(radius, 1.0, radius)
	var ring_color: Color = color
	var ring_thickness: float = thickness
	if _state == State.PREVIEW:
		ring_color = Color(preview_color, preview_opacity)
		ring_thickness = preview_thickness
	set_instance_shader_parameter(&"ring_color", ring_color)
	set_instance_shader_parameter(&"inner_ratio", clampf(1.0 - ring_thickness / radius, 0.0, 1.0))
