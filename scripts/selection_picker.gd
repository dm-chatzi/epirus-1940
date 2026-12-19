class_name SelectionPicker
extends RefCounted
## Screen-space selection queries. Stateless: everything comes in as arguments.
##
## All positions are viewport coordinates, the same space as mouse events and
## Camera3D.unproject_position(), so camera angle, zoom and window size need no
## special handling. No physics is involved (units are not physics bodies).
##
## Occlusion: entities are not hidden by terrain or buildings yet. Anything the
## camera is pointing at can be selected, even through an obstacle.


## The entity under a click, or null.
## An exact hit on the projected capsule wins, nearest to the camera first (the one
## drawn in front). Otherwise the closest capsule within min_radius_px wins, which
## keeps tiny, zoomed-out units clickable. Exact ties go to the first candidate.
static func pick_at(
	camera: Camera3D, candidates: Array[Selectable], point: Vector2, min_radius_px: float
) -> Selectable:
	var best_hit: Selectable = null
	var best_hit_depth: float = INF
	var best_near: Selectable = null
	var best_near_distance: float = min_radius_px

	for candidate: Selectable in candidates:
		if not candidate.can_be_selected():
			continue
		var anchor: Vector3 = candidate.global_position
		# The capsule is a line segment with a radius around it.
		var half_segment: Vector3 = (
			Vector3.UP * maxf(candidate.pick_height * 0.5 - candidate.pick_radius, 0.0)
		)
		var top: Vector3 = anchor + half_segment
		var bottom: Vector3 = anchor - half_segment
		if camera.is_position_behind(top) or camera.is_position_behind(bottom):
			continue

		var closest: Vector2 = Geometry2D.get_closest_point_to_segment(
			point, camera.unproject_position(bottom), camera.unproject_position(top)
		)
		var distance: float = point.distance_to(closest)
		var side: Vector3 = anchor + camera.global_basis.x * candidate.pick_radius
		var radius_px: float = camera.unproject_position(anchor).distance_to(
			camera.unproject_position(side)
		)

		if distance <= radius_px:
			var depth: float = -camera.to_local(anchor).z
			if depth < best_hit_depth:
				best_hit = candidate
				best_hit_depth = depth
		elif distance < best_near_distance:
			best_near = candidate
			best_near_distance = distance

	return best_hit if best_hit != null else best_near


## Every entity whose anchor is visible to the camera and inside the rectangle.
static func pick_in_rect(
	camera: Camera3D, candidates: Array[Selectable], rect: Rect2
) -> Array[Selectable]:
	var picked: Array[Selectable] = []
	for candidate: Selectable in candidates:
		if not candidate.can_be_selected():
			continue
		var anchor: Vector3 = candidate.global_position
		# The frustum test also rejects points behind the camera.
		if not camera.is_position_in_frustum(anchor):
			continue
		if rect.has_point(camera.unproject_position(anchor)):
			picked.append(candidate)
	return picked
