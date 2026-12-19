class_name NavigationLabLayout
extends RefCounted
## The static obstacles of the navigation lab: the one place where their metres are written.
##
## Coordinates are world metres on the ground: centre (X, Z) and size (width X, depth Z).
## Every obstacle feeds both its visible proxy and the navigation bake, so the two cannot
## disagree. Lab only: the normal battlefield (main.tscn) has none of these.
##
## The layout is checked by tests/test_navigation.gd: inside the map, clear of the spawn
## area, and no two footprints overlap.

const WALL_HEIGHT: float = 2.5
const SHED_HEIGHT: float = 3.5
const FENCE_HEIGHT: float = 1.5
## Depth (Z) of the gate fences.
const FENCE_THICKNESS: float = 1.0
## Total length of one gate fence, gap included.
const FENCE_LENGTH: float = 14.0
## Gap of the wide gate: well above the agent diameter plus the bake margin (1.0 + 0.5).
const WIDE_GAP: float = 3.0
## Gap of the narrow gate: below the capsule diameter (1.0 m), so no unit may pass.
const NARROW_GAP: float = 0.8
## Centre of each gate on the line Z = -30, far from the spawn area.
const WIDE_GATE_CENTER: Vector2 = Vector2(-36.0, -30.0)
const NARROW_GATE_CENTER: Vector2 = Vector2(-12.0, -30.0)

const WALL_COLOR: Color = Color(0.46, 0.43, 0.38)
const SHED_COLOR: Color = Color(0.36, 0.27, 0.19)
const FENCE_COLOR: Color = Color(0.25, 0.26, 0.27)


## Every static obstacle of the lab, in a fixed order.
static func get_footprints() -> Array[NavigationFootprint]:
	var list: Array[NavigationFootprint] = []
	# A long wall across the straight line from (0, 0) to (22, 0): the detour test.
	list.append(_box("Long wall", Vector2(12.0, 0.0), Vector2(2.0, 16.0), WALL_HEIGHT, WALL_COLOR))
	# A solid shed: carved out of the navigation mesh, no walkable roof.
	list.append(_box("Solid shed", Vector2(24.0, -20.0), Vector2(8.0, 6.0), SHED_HEIGHT, SHED_COLOR))
	# A walled courtyard, closed on all four sides. Its inside is an isolated island.
	list.append(_box("Courtyard north", Vector2(-23.0, 8.0), Vector2(16.0, 2.0), WALL_HEIGHT, WALL_COLOR))
	list.append(_box("Courtyard south", Vector2(-23.0, 22.0), Vector2(16.0, 2.0), WALL_HEIGHT, WALL_COLOR))
	list.append(_box("Courtyard west", Vector2(-30.0, 15.0), Vector2(2.0, 12.0), WALL_HEIGHT, WALL_COLOR))
	list.append(_box("Courtyard east", Vector2(-16.0, 15.0), Vector2(2.0, 12.0), WALL_HEIGHT, WALL_COLOR))
	# Two straight gates in clear ground: one wide enough to pass, one too narrow.
	list.append_array(_gate("Wide gate", WIDE_GATE_CENTER, WIDE_GAP))
	list.append_array(_gate("Narrow gate", NARROW_GATE_CENTER, NARROW_GAP))
	return list


## One rectangle as a footprint, from its centre and size.
static func _box(
	label: String, center: Vector2, size: Vector2, height: float, color: Color
) -> NavigationFootprint:
	return NavigationFootprint.new(label, Rect2(center - size / 2.0, size), height, color)


## A fence line along X with a gap in the middle. The two inner ends of the fence are
## the gate posts: they are the pair the gap runs between.
static func _gate(label: String, center: Vector2, gap: float) -> Array[NavigationFootprint]:
	var piece_width: float = (FENCE_LENGTH - gap) / 2.0
	var piece_size: Vector2 = Vector2(piece_width, FENCE_THICKNESS)
	var west_x: float = center.x - gap / 2.0 - piece_width / 2.0
	var east_x: float = center.x + gap / 2.0 + piece_width / 2.0
	var pieces: Array[NavigationFootprint] = []
	pieces.append(_box(label + " (west post)", Vector2(west_x, center.y), piece_size, FENCE_HEIGHT, FENCE_COLOR))
	pieces.append(_box(label + " (east post)", Vector2(east_x, center.y), piece_size, FENCE_HEIGHT, FENCE_COLOR))
	return pieces
