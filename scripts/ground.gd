class_name Ground
extends MeshInstance3D
## The playable ground: the single source of truth for the map boundaries and the
## height of the surface.
##
## Both come from the mesh itself, so resizing or moving it is enough. The surface is
## flat and level: the node may be moved, scaled or turned around Y, but not tilted.
## Temporary flat version. Real terrain will replace it, together with the flat
## y = 0 ray in main.gd.


## True if the point is above or below the ground. Edges count as inside; height is ignored.
func contains_point(point: Vector3) -> bool:
	return clamp_point(point) == point


## The nearest point inside the boundaries, at the same height.
func clamp_point(point: Vector3) -> Vector3:
	var bounds: AABB = _get_bounds()
	return Vector3(
		clampf(point.x, bounds.position.x, bounds.end.x),
		point.y,
		clampf(point.z, bounds.position.z, bounds.end.z)
	)


## The point of the surface directly above or below this one. Real terrain will look
## up its height here. The point must be inside the boundaries.
func get_surface_point(point: Vector3) -> Vector3:
	return Vector3(point.x, _get_bounds().end.y, point.z)


## The map boundaries in world space (an AABB). Navigation uses it for its own ground rectangle.
func get_bounds() -> AABB:
	return _get_bounds()


func _get_bounds() -> AABB:
	return global_transform * get_aabb()
