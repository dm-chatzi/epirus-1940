class_name SelectionPreview
extends RefCounted
## Temporary highlights that show what releasing the drag box would select.
##
## Presentation only: it reads Selection but never changes it. It remembers what
## it has shown, so entities are notified only when their own preview changes.

## Entities whose preview is not NONE.
var _shown: Dictionary[Selectable, Selectable.Preview] = {}


## Show the result of selecting `picked`. `additive` means the current selection
## is kept (Shift), so what is already selected needs no preview.
func update(picked: Array[Selectable], selection: Selection, additive: bool) -> void:
	var next: Dictionary[Selectable, Selectable.Preview] = {}
	if not additive:
		for selectable: Selectable in selection.get_selected():
			next[selectable] = Selectable.Preview.EXCLUDED
	for selectable: Selectable in picked:
		if not (additive and selection.is_selected(selectable)):
			next[selectable] = Selectable.Preview.INCLUDED
	_apply(next)


func clear() -> void:
	var next: Dictionary[Selectable, Selectable.Preview] = {}
	_apply(next)


func _apply(next: Dictionary[Selectable, Selectable.Preview]) -> void:
	var previous: Dictionary[Selectable, Selectable.Preview] = _shown
	_shown = next
	# An entity may have been freed since the last update. Hence Variant, and keys():
	# iterating the dictionary itself fails on a freed key.
	for selectable: Variant in previous.keys():
		if is_instance_valid(selectable) and not next.has(selectable):
			(selectable as Selectable).preview_changed.emit(Selectable.Preview.NONE)
	for selectable: Selectable in next:
		if previous.get(selectable, Selectable.Preview.NONE) != next[selectable]:
			selectable.preview_changed.emit(next[selectable])
