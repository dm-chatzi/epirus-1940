class_name Ground
extends MeshInstance3D
## The playable ground: the single source of truth for the map boundaries.
##
## The boundaries come from the mesh itself, so resizing the mesh is enough.
## Temporary flat version. Real terrain will replace it, together with the flat
## y = 0 ray in main.gd.


## True if the point is above or below the ground. Edges count as inside; height is ignored.
func contains_point(point: Vector3) -> bool:
	return clamp_point(point) == point


## The nearest point inside the boundaries, at the same height.
func clamp_point(point: Vector3) -> Vector3:
	var bounds: AABB = global_transform * get_aabb()
	return Vector3(
		clampf(point.x, bounds.position.x, bounds.end.x),
		point.y,
		clampf(point.z, bounds.position.z, bounds.end.z)
	)
