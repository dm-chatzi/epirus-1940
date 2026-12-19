class_name NavigationBuilder
extends RefCounted
## Bakes a navigation mesh from authoritative geometry: the Ground rectangle and the
## footprints of the obstacles. Called once per lab build, never per frame or per unit.
##
## Geometry is given in world metres and converted into the region's local space, so the
## region may sit anywhere. The region must not be scaled or tilted: heights are not converted.

## Returns the baked mesh, or null if nothing walkable came out (the caller reports it).
static func bake(
	ground: Ground, region: NavigationRegion3D, footprints: Array[NavigationFootprint]
) -> NavigationMesh:
	if ground == null or region == null:
		push_error("NavigationBuilder needs a Ground and a NavigationRegion3D.")
		return null
	var region_basis: Basis = region.global_transform.basis
	if not region_basis.is_equal_approx(Basis.IDENTITY):
		push_error("NavigationBuilder: the navigation region must not be rotated or scaled.")
		return null

	var to_region: Transform3D = region.global_transform.affine_inverse()
	var source := NavigationMeshSourceGeometryData3D.new()
	_add_ground(source, ground, to_region)
	for footprint: NavigationFootprint in footprints:
		# carve = false: the bake erodes the walls like the map edge, so the clearance is
		# applied once. carve = true cut the holes without erosion (units would touch walls;
		# measured in M04.1).
		source.add_projected_obstruction(
			_footprint_corners(footprint, to_region), 0.0, footprint.height, false
		)

	var mesh := NavigationMesh.new()
	mesh.cell_size = NavigationProfile.CELL_SIZE
	mesh.cell_height = NavigationProfile.CELL_HEIGHT
	mesh.agent_radius = NavigationProfile.get_agent_radius()
	mesh.agent_height = NavigationProfile.CAPSULE_HEIGHT
	mesh.agent_max_climb = NavigationProfile.MAX_CLIMB
	NavigationServer3D.bake_from_source_geometry_data(mesh, source)
	if mesh.get_polygon_count() == 0:
		return null
	return mesh


## The walkable rectangle: the Ground's world bounds, at its surface height.
static func _add_ground(
	source: NavigationMeshSourceGeometryData3D, ground: Ground, to_region: Transform3D
) -> void:
	var bounds: AABB = ground.get_bounds()
	var y: float = bounds.end.y # same surface height as Ground.get_surface_point()
	var min_x: float = bounds.position.x
	var max_x: float = bounds.end.x
	var min_z: float = bounds.position.z
	var max_z: float = bounds.end.z
	var a: Vector3 = to_region * Vector3(min_x, y, min_z)
	var b: Vector3 = to_region * Vector3(max_x, y, min_z)
	var c: Vector3 = to_region * Vector3(max_x, y, max_z)
	var d: Vector3 = to_region * Vector3(min_x, y, max_z)
	# add_faces wants clockwise triangles seen from above (the opposite of the right-hand
	# rule). With the other winding the bake returns no polygons at all (measured in M04.1).
	source.add_faces(PackedVector3Array([a, b, c, a, c, d]), Transform3D.IDENTITY)


## The four corners of a footprint at ground level, in region space.
static func _footprint_corners(footprint: NavigationFootprint, to_region: Transform3D) -> PackedVector3Array:
	var rect: Rect2 = footprint.rect
	var corners := PackedVector3Array()
	corners.append(to_region * Vector3(rect.position.x, 0.0, rect.position.y))
	corners.append(to_region * Vector3(rect.end.x, 0.0, rect.position.y))
	corners.append(to_region * Vector3(rect.end.x, 0.0, rect.end.y))
	corners.append(to_region * Vector3(rect.position.x, 0.0, rect.end.y))
	return corners
