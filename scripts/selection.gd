class_name Selection
extends Node
## What the player has selected: the single source of truth.
##
## This is local player interaction state, not simulation state. Gameplay code
## and the AI must not depend on it. It knows nothing about input or visuals.

## Emitted once per effective change, however many entities it involves.
signal selection_changed(entities: Array[Node3D])

## Used as an ordered set: the keys are the selected items, the values are unused.
var _selected: Dictionary[Selectable, bool] = {}


func clear_selection() -> void:
	var next: Dictionary[Selectable, bool] = {}
	_apply(next)


func replace_selection(candidates: Array[Selectable]) -> void:
	var next: Dictionary[Selectable, bool] = {}
	_insert_eligible(next, candidates)
	_apply(next)


func add_to_selection(candidates: Array[Selectable]) -> void:
	var next: Dictionary[Selectable, bool] = _selected.duplicate()
	_insert_eligible(next, candidates)
	_apply(next)


func remove_from_selection(candidates: Array[Selectable]) -> void:
	var next: Dictionary[Selectable, bool] = _selected.duplicate()
	for candidate: Variant in candidates:
		if is_instance_valid(candidate):
			next.erase(candidate)
	_apply(next)


func toggle_selection(candidate: Selectable) -> void:
	if is_selected(candidate):
		remove_from_selection([candidate])
	else:
		add_to_selection([candidate])


## The selected gameplay objects, in selection order. A new array each call,
## so callers cannot change the selection by editing it.
func get_selected_entities() -> Array[Node3D]:
	var entities: Array[Node3D] = []
	for selectable: Selectable in _selected:
		entities.append(selectable.entity)
	return entities


## Like get_selected_entities(), but the components themselves.
func get_selected() -> Array[Selectable]:
	return _selected.keys()


func is_selected(selectable: Selectable) -> bool:
	return _selected.has(selectable)


func get_selection_count() -> int:
	return _selected.size()


## The loop variable is a Variant because assigning an already freed object to a
## typed variable is a runtime error; here freed candidates are just skipped.
func _insert_eligible(target: Dictionary[Selectable, bool], candidates: Array[Selectable]) -> void:
	for candidate: Variant in candidates:
		if is_instance_valid(candidate) and (candidate as Selectable).can_be_selected():
			target[candidate] = true


## The only place that changes the state. Compares old and new, then notifies
## only what really changed, after the new state is fully in place.
func _apply(next: Dictionary[Selectable, bool]) -> void:
	var removed: Array[Selectable] = []
	for selectable: Selectable in _selected:
		if not next.has(selectable):
			removed.append(selectable)
	var added: Array[Selectable] = []
	for selectable: Selectable in next:
		if not _selected.has(selectable):
			added.append(selectable)
	if removed.is_empty() and added.is_empty():
		return

	_selected = next
	for selectable: Selectable in removed:
		selectable.became_unselectable.disconnect(_on_became_unselectable)
		selectable.selected_changed.emit(false)
	for selectable: Selectable in added:
		selectable.became_unselectable.connect(_on_became_unselectable)
		selectable.selected_changed.emit(true)
	selection_changed.emit(get_selected_entities())


func _on_became_unselectable(selectable: Selectable) -> void:
	remove_from_selection([selectable])
