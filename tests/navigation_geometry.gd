extends RefCounted
## Independent geometry for the navigation tests, in the ground plane (XZ, metres).
## It does not use the navigation server: it measures a returned path against the
## footprints from the layout. Reusable for the later M04 stages.
## Not a test suite: test_navigation.gd preloads it.


static func xz(point: Vector3) -> Vector2:
	return Vector2(point.x, point.z)


static func path_length(path: PackedVector3Array) -> float:
	var total: float = 0.0
	for index: int in range(1, path.size()):
		total += xz(path[index - 1]).distance_to(xz(path[index]))
	return total


## The smallest distance from the polyline to any of the rectangles: every segment is
## measured against every rectangle, including its corners, so a thin wall cannot slip
## between sampled frames or path vertices. 0 means the path touches or crosses a solid.
static func path_clearance(path: PackedVector3Array, rects: Array[Rect2]) -> float:
	var best: float = INF
	for index: int in range(1, path.size()):
		for rect: Rect2 in rects:
			best = minf(best, segment_rect_distance(xz(path[index - 1]), xz(path[index]), rect))
	return best


## Distance from a point to a rectangle; 0 if the point is inside or on its edge.
static func point_rect_distance(point: Vector2, rect: Rect2) -> float:
	if point_in_rect(point, rect):
		return 0.0
	var corner_a: Vector2 = rect.position
	var corner_b: Vector2 = Vector2(rect.end.x, rect.position.y)
	var corner_c: Vector2 = rect.end
	var corner_d: Vector2 = Vector2(rect.position.x, rect.end.y)
	return minf(
		minf(point.distance_to(Geometry2D.get_closest_point_to_segment(point, corner_a, corner_b)),
			point.distance_to(Geometry2D.get_closest_point_to_segment(point, corner_b, corner_c))),
		minf(point.distance_to(Geometry2D.get_closest_point_to_segment(point, corner_c, corner_d)),
			point.distance_to(Geometry2D.get_closest_point_to_segment(point, corner_d, corner_a))))


static func point_in_rect(point: Vector2, rect: Rect2) -> bool:
	return point.x >= rect.position.x and point.x <= rect.end.x \
		and point.y >= rect.position.y and point.y <= rect.end.y


## Distance from a segment to a rectangle; 0 if they touch or the segment enters it.
static func segment_rect_distance(a: Vector2, b: Vector2, rect: Rect2) -> float:
	if point_in_rect(a, rect) or point_in_rect(b, rect):
		return 0.0
	var corner_a: Vector2 = rect.position
	var corner_b: Vector2 = Vector2(rect.end.x, rect.position.y)
	var corner_c: Vector2 = rect.end
	var corner_d: Vector2 = Vector2(rect.position.x, rect.end.y)
	return minf(
		minf(segment_segment_distance(a, b, corner_a, corner_b), segment_segment_distance(a, b, corner_b, corner_c)),
		minf(segment_segment_distance(a, b, corner_c, corner_d), segment_segment_distance(a, b, corner_d, corner_a)))


## Distance between two segments; 0 if they cross or touch.
static func segment_segment_distance(a0: Vector2, a1: Vector2, b0: Vector2, b1: Vector2) -> float:
	if Geometry2D.segment_intersects_segment(a0, a1, b0, b1) != null:
		return 0.0
	return minf(
		minf(a0.distance_to(Geometry2D.get_closest_point_to_segment(a0, b0, b1)),
			a1.distance_to(Geometry2D.get_closest_point_to_segment(a1, b0, b1))),
		minf(b0.distance_to(Geometry2D.get_closest_point_to_segment(b0, a0, a1)),
			b1.distance_to(Geometry2D.get_closest_point_to_segment(b1, a0, a1))))
