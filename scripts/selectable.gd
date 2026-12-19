class_name Selectable
extends Node3D
## Component that makes its entity selectable by the player.
##
## Add it as a child of the entity and place it at the entity's visual centre:
## its own position is the selection anchor (box selection tests this point).
## It knows nothing about input, and it does not store whether it is selected;
## Selection owns that.

## Emitted by Selection when this entity enters or leaves the selection.
## Visuals (such as SelectionRing) connect to it.
signal selected_changed(is_selected: bool)
## Emitted by SelectionPreview during a box drag. Temporary and visual only: it says
## nothing about the real selection.
signal preview_changed(preview: Preview)
## Emitted when this can no longer be selected: disabled, or leaving the scene tree.
signal became_unselectable(selectable: Selectable)

## What releasing the drag box now would do to this entity.
enum Preview {
	NONE, ## No change to show.
	INCLUDED, ## It would be selected.
	EXCLUDED, ## It is selected now, and would be deselected.
}

## Every usable Selectable is in this group, so candidates are found without
## searching the scene tree.
const GROUP: StringName = &"selectables"

## The gameplay object this component represents.
@export var entity: Node3D
@export var enabled: bool = true:
	set(value):
		if enabled == value:
			return
		enabled = value
		if not enabled:
			became_unselectable.emit(self)

@export_group("Click bounds")
## The clickable shape is an upright capsule centred on this node.
@export_range(0.1, 20.0, 0.05, "suffix:m") var pick_radius: float = 0.5
@export_range(0.1, 20.0, 0.05, "suffix:m") var pick_height: float = 2.0


func _ready() -> void:
	if entity == null:
		push_error("Selectable '%s' has no entity assigned; it cannot be selected." % get_path())
		return
	add_to_group(GROUP)


func _exit_tree() -> void:
	became_unselectable.emit(self)


func can_be_selected() -> bool:
	return (
		enabled
		and is_inside_tree()
		and not is_queued_for_deletion()
		and is_instance_valid(entity)
		and not entity.is_queued_for_deletion()
	)
