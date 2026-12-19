class_name NavigationFootprint
extends RefCounted
## One static obstacle seen from above: a rectangle on the ground and its height.
## Plain data. NavigationBuilder turns it into a hole in the navigation mesh, and the lab
## draws the same rectangle as its visible proxy.

## Name for the lab and the tests, e.g. "Long wall".
var label: String
## Rectangle in world XZ, in metres: position = (min X, min Z), size = (width X, depth Z).
var rect: Rect2
## Height above the ground in metres.
var height: float
## Colour of the visible proxy.
var color: Color


func _init(p_label: String, p_rect: Rect2, p_height: float, p_color: Color) -> void:
	label = p_label
	rect = p_rect
	height = p_height
	color = p_color
