extends "res://tests/test_base.gd"
## Automated tests for the navigation lab (M04.1): the clearance profile, the layout of the
## obstacles, the navigation region baked from them, and real path queries.
## Run: <godot console exe> --headless --path . --script res://tests/test_navigation.gd
##
## Every path comes from the real NavigationServer3D. Waits are bounded: a region that
## never synchronizes fails the run with a diagnostic instead of hanging.

const NavGeo = preload("res://tests/navigation_geometry.gd")
const LAB_PATH: String = "res://scenes/navigation_lab.tscn"
const MAIN_PATH: String = "res://scenes/main.tscn"
const UNIT_PATH: String = "res://scenes/unit.tscn"
## Physics frames a region may take to synchronize: a bounded wait, not a sleep.
const SYNC_FRAMES: int = 300
## Path end vs its target, metres. A navmesh cell is 0.25 m, so this allows one cell.
const END_TOLERANCE: float = 0.3
## Spawn point vs the walkable point the server returns for it, metres (XZ).
const SPAWN_TOLERANCE: float = 0.1
## Where the units stand in main.tscn: x in -6..6, z in -2..2.
const SPAWN_ZONE: Rect2 = Rect2(-7.0, -3.0, 14.0, 6.0)
const GROUND_RECT: Rect2 = Rect2(-50.0, -50.0, 100.0, 100.0)
## The courtyard interior, between its four walls (x -29..-17, z 9..21).
const COURTYARD_INNER: Rect2 = Rect2(-29.0, 9.0, 12.0, 12.0)

var _footprints: Array[NavigationFootprint] = []
var _rects: Array[Rect2] = []
var _rows: Array[String] = []


func _run() -> void:
	_footprints = NavigationLabLayout.get_footprints()
	for footprint: NavigationFootprint in _footprints:
		_rects.append(footprint.rect)
	_test_profile_matches_unit()
	_test_layout()
	_test_normal_battlefield_has_no_navigation()
	await _test_missing_region_is_safe()

	var lab: NavigationLab = await _open_lab()
	_test_region(lab)
	_test_detour(lab)
	_test_shed(lab)
	_test_courtyard(lab)
	_test_gates(lab)
	_test_solids_are_walled(lab)
	_test_render_matches_layout(lab)
	var first: Dictionary = _outcomes(lab)
	await _close_lab(lab)

	# Reopen twice: the same bake must give the same outcomes, and no map may be left behind.
	var maps_before: int = NavigationServer3D.get_maps().size()
	for cycle: int in 2:
		lab = await _open_lab()
		_check(_outcomes(lab) == first, "reopen %d gives the same outcomes as the first load" % (cycle + 1))
		await _close_lab(lab)
	_check(NavigationServer3D.get_maps().size() == maps_before,
		"reopening the lab leaves no extra navigation maps (%d before, %d after)" % [
			maps_before, NavigationServer3D.get_maps().size()])

	_print_fixture_table()


## The capsule the clearance is measured from, and the agent the bake uses, are the same.
func _test_profile_matches_unit() -> void:
	var unit: Node3D = (load(UNIT_PATH) as PackedScene).instantiate() as Node3D
	var capsule: CapsuleMesh = (unit.get_node("Body") as MeshInstance3D).mesh as CapsuleMesh
	_check(capsule != null, "the unit body is a CapsuleMesh")
	if capsule != null:
		_check(is_equal_approx(capsule.radius, NavigationProfile.CAPSULE_RADIUS),
			"CAPSULE_RADIUS matches unit.tscn (%.3f)" % capsule.radius)
		_check(is_equal_approx(capsule.height, NavigationProfile.CAPSULE_HEIGHT),
			"CAPSULE_HEIGHT matches unit.tscn (%.3f)" % capsule.height)
	unit.free()


## The footprints lie on the map, clear of the spawn area and of each other.
func _test_layout() -> void:
	for footprint: NavigationFootprint in _footprints:
		_check(GROUND_RECT.encloses(footprint.rect), "'%s' lies on the map" % footprint.label)
		_check(not footprint.rect.intersects(SPAWN_ZONE), "'%s' keeps the spawn area clear" % footprint.label)
	for index: int in _footprints.size():
		for other: int in range(index + 1, _footprints.size()):
			var a: NavigationFootprint = _footprints[index]
			var b: NavigationFootprint = _footprints[other]
			_check(not a.rect.intersects(b.rect), "'%s' and '%s' do not overlap" % [a.label, b.label])
	var wide_gap: float = _gap_between("Wide gate (west post)", "Wide gate (east post)")
	var narrow_gap: float = _gap_between("Narrow gate (west post)", "Narrow gate (east post)")
	_check(is_equal_approx(wide_gap, NavigationLabLayout.WIDE_GAP), "the wide gate gap is %.2f m" % wide_gap)
	_check(is_equal_approx(narrow_gap, NavigationLabLayout.NARROW_GAP), "the narrow gate gap is %.2f m" % narrow_gap)
	_check(wide_gap > 2.0 * NavigationProfile.get_agent_radius() + 1.0,
		"the wide gap is substantially wider than the agent diameter plus the bake margin")
	_check(narrow_gap < 2.0 * NavigationProfile.CAPSULE_RADIUS,
		"the narrow gap is narrower than a unit's diameter")


## The normal battlefield (F5) stays free of any navigation, lab props and checks.
func _test_normal_battlefield_has_no_navigation() -> void:
	var main: Node = (load(MAIN_PATH) as PackedScene).instantiate()
	_check(main.find_children("*", "NavigationRegion3D", true, false).is_empty(),
		"main.tscn (F5) has no navigation region")
	_check(main.find_children("*", "NavigationLab", true, false).is_empty(),
		"main.tscn (F5) has no navigation lab")
	main.free()


## A provider with nothing to query, or a region with no mesh, is not ready and says why.
func _test_missing_region_is_safe() -> void:
	var provider := NavigationProvider.new()
	root.add_child(provider)
	_check(not provider.is_ready(), "a provider without a region is not ready")
	_check(provider.get_problem().contains("no NavigationRegion3D"),
		"the diagnostic names the missing region (%s)" % provider.get_problem())
	_check(provider.find_path(Vector3.ZERO, Vector3(1, 0, 0)).is_empty(), "no path without a region")

	var bare := NavigationRegion3D.new()
	provider.region = bare
	root.add_child(bare)
	var became_ready: bool = await provider.wait_until_ready(10)
	_check(not became_ready, "a region without a mesh never becomes ready (bounded: 10 frames)")
	_check(provider.get_problem().contains("no navigation mesh"),
		"the diagnostic names the missing mesh (%s)" % provider.get_problem())
	root.remove_child(provider)
	provider.free()
	root.remove_child(bare)
	bare.free()


## Loads the lab: the real Main, the obstacles and the baked region. Waits until the
## server uses the region, within SYNC_FRAMES.
func _open_lab() -> NavigationLab:
	var lab: NavigationLab = (load(LAB_PATH) as PackedScene).instantiate() as NavigationLab
	root.add_child(lab)
	_check(not lab.provider.is_ready(),
		"right after loading, the region is not yet in use (%s)" % lab.provider.get_problem())
	_main = lab.main
	_rig = _main.get_node("CameraRig") as CameraRig
	_rig.edge_pan_enabled = false # the real mouse must not move the camera
	_selection = _main.get_node("Selection") as Selection
	_box = _selection.get_node("CanvasLayer/SelectionBox") as SelectionBox
	var synced: bool = await lab.provider.wait_until_ready(SYNC_FRAMES)
	_check(synced, "the region is in use within %d frames: %s" % [SYNC_FRAMES, lab.provider.get_problem()])
	return lab


func _close_lab(lab: NavigationLab) -> void:
	root.remove_child(lab)
	lab.free()
	_main = null
	_rig = null
	_selection = null
	_box = null
	await process_frame
	await process_frame


## The region: its mesh, its map, the spawns, and the erosion at the edge and at the walls.
func _test_region(lab: NavigationLab) -> void:
	var region: NavigationRegion3D = lab.region
	var mesh: NavigationMesh = region.navigation_mesh
	var map: RID = lab.get_world_3d().get_navigation_map()
	_check(mesh != null and mesh.get_polygon_count() > 0, "the region has a navigation mesh with polygons")
	var finite: bool = true
	for vertex: Vector3 in mesh.get_vertices():
		finite = finite and is_finite(vertex.x) and is_finite(vertex.y) and is_finite(vertex.z)
	_check(finite, "all navigation vertices are finite")
	_check(NavigationServer3D.region_get_map(region.get_rid()) == map,
		"the region belongs to the lab's navigation map")
	_check(is_equal_approx(mesh.agent_radius, NavigationProfile.get_agent_radius()),
		"the mesh agent radius is the profile's (%.2f m)" % mesh.agent_radius)
	_check(is_equal_approx(mesh.agent_height, NavigationProfile.CAPSULE_HEIGHT),
		"the mesh agent height is the capsule's (%.2f m)" % mesh.agent_height)

	var worst_xz: float = 0.0
	var lowest_y: float = INF
	var highest_y: float = -INF
	for number: int in range(1, 11):
		var at: Vector3 = _unit(number).global_position
		var closest: Vector3 = NavigationServer3D.map_get_closest_point(map, at)
		var owner_rid: RID = NavigationServer3D.map_get_closest_point_owner(map, at)
		worst_xz = maxf(worst_xz, NavGeo.xz(closest).distance_to(NavGeo.xz(at)))
		lowest_y = minf(lowest_y, closest.y)
		highest_y = maxf(highest_y, closest.y)
		_check(owner_rid == region.get_rid(), "spawn %d is walkable and owned by the region" % number)
	_check(worst_xz <= SPAWN_TOLERANCE,
		"all ten spawns are on the walkable mesh (worst XZ error %.3f m)" % worst_xz)
	_check(highest_y - lowest_y < 0.01, "the walkable mesh is level (Y spread %.3f m)" % (highest_y - lowest_y))
	# Navigation samples sit above the visible ground by a constant offset. It is recorded here
	# and never corrected by moving units or the Ground.
	print("NOTE: navigation mesh height above the visible ground: %.2f m (measured, constant)" % lowest_y)
	_rows.append("| Spawns (10 units) | x -6..6, z -2..2 | - | on the walkable mesh | XZ error %.3f m | - |" % worst_xz)

	var ground_bounds: AABB = lab.ground.get_bounds()
	_check(ground_bounds.position.is_equal_approx(Vector3(-50, 0, -50))
		and ground_bounds.end.is_equal_approx(Vector3(50, 0, 50)), "the Ground bounds are 100 x 100 at the origin")
	var edge: Vector3 = NavigationServer3D.map_get_closest_point(map, Vector3(49.9, 0, 0))
	var expected_edge: float = ground_bounds.end.x - NavigationProfile.get_agent_radius()
	_check(absf(edge.x - expected_edge) <= NavigationProfile.CELL_SIZE,
		"the map edge is eroded by the agent radius (walkable to x = %.2f, expected %.2f)" % [edge.x, expected_edge])
	var wall: Rect2 = _footprint("Long wall").rect
	var beside: Vector3 = NavigationServer3D.map_get_closest_point(map, Vector3(10.5, 0, 0))
	var wall_clearance: float = NavGeo.point_rect_distance(NavGeo.xz(beside), wall)
	_check(wall_clearance >= NavigationProfile.CAPSULE_RADIUS,
		"the walkable area stops from the wall at %.2f m (at least the capsule radius)" % wall_clearance)


## Round trip across the long wall: the detour is longer than the chord and keeps clear.
func _test_detour(lab: NavigationLab) -> void:
	var from: Vector3 = Vector3(0, 0, 0)
	var to: Vector3 = Vector3(22, 0, 0)
	var path: PackedVector3Array = lab.provider.find_path(from, to)
	var length: float = NavGeo.path_length(path)
	var clearance: float = NavGeo.path_clearance(path, _rects)
	_check(_arrived(path, to), "the path from (0,0) reaches (22,0) (%d points)" % path.size())
	_check(length > 22.0 + 3.0, "the path is a real detour, longer than the 22 m chord (%.2f m)" % length)
	_check(clearance >= NavigationProfile.CAPSULE_RADIUS,
		"the path keeps a capsule radius from every solid (%.3f m)" % clearance)
	_add_row("Detour around long wall", "(0, 0)", "(22, 0)", "arrives, goes around", clearance, length)


## A click inside the shed: the path must not end inside it or on its roof.
func _test_shed(lab: NavigationLab) -> void:
	var shed: Rect2 = _footprint("Solid shed").rect
	var target: Vector3 = Vector3(24, 0, -20)
	var path: PackedVector3Array = lab.provider.find_path(Vector3(0, 0, 0), target)
	_check(not _arrived(path, target), "no path arrives at a point inside the shed")
	var clearance: float = INF
	if not path.is_empty():
		var last: Vector2 = NavGeo.xz(path[-1])
		clearance = NavGeo.point_rect_distance(last, shed)
		_check(not NavGeo.point_in_rect(last, shed), "the partial path stops outside the shed")
		_check(clearance >= NavigationProfile.CAPSULE_RADIUS,
			"the partial path stops a capsule radius from the shed (%.2f m)" % clearance)
	var closest: Vector3 = NavigationServer3D.map_get_closest_point(lab.get_world_3d().get_navigation_map(), target)
	_check(NavGeo.point_rect_distance(NavGeo.xz(closest), shed) >= NavigationProfile.CAPSULE_RADIUS,
		"the walkable point nearest the shed centre is outside the shed roof")
	_add_row("Into the shed", "(0, 0)", "(24, -20)", "not reached, stops outside", clearance, NavGeo.path_length(path))


## The courtyard: its interior is routable, unreachable from outside, and walled off.
func _test_courtyard(lab: NavigationLab) -> void:
	var inside_to: Vector3 = Vector3(-20, 0, 18)
	var inside: PackedVector3Array = lab.provider.find_path(Vector3(-25, 0, 12), inside_to)
	var inside_clearance: float = NavGeo.path_clearance(inside, _rects)
	_check(_arrived(inside, inside_to), "the courtyard interior is routable inside")
	_check(inside_clearance >= NavigationProfile.CAPSULE_RADIUS,
		"the interior path keeps a capsule radius from the walls (%.2f m)" % inside_clearance)
	_add_row("Courtyard, inside", "(-25, 12)", "(-20, 18)", "arrives inside", inside_clearance, NavGeo.path_length(inside))

	var centre: Vector3 = Vector3(-23, 0, 15)
	var outside_from: Vector3 = Vector3(-23, 0, 0)
	var from_outside: PackedVector3Array = lab.provider.find_path(outside_from, centre)
	_check(not _arrived(from_outside, centre), "the courtyard interior cannot be reached from outside")
	var outside_clearance: float = INF
	if not from_outside.is_empty():
		var last: Vector2 = NavGeo.xz(from_outside[-1])
		_check(not NavGeo.point_in_rect(last, COURTYARD_INNER), "the partial path from outside stops outside the walls")
		outside_clearance = NavGeo.path_clearance(from_outside, _rects)
	_add_row("Courtyard, from outside", "(-23, 0)", "(-23, 15)", "not reached, stops outside", outside_clearance,
		NavGeo.path_length(from_outside))
	var from_inside: PackedVector3Array = lab.provider.find_path(centre, outside_from)
	_check(not _arrived(from_inside, outside_from), "the courtyard interior does not leak out")


## Both gates, each checked on its own short crossing: the wide gate is walked through,
## the narrow one is not (the path must go around the end of the fence).
func _test_gates(lab: NavigationLab) -> void:
	var wide_from: Vector3 = Vector3(-36, 0, -33)
	var wide_to: Vector3 = Vector3(-36, 0, -27)
	var wide: PackedVector3Array = lab.provider.find_path(wide_from, wide_to)
	var wide_length: float = NavGeo.path_length(wide)
	var wide_clearance: float = NavGeo.path_clearance(wide, _rects)
	_check(_arrived(wide, wide_to), "the wide gate lets a unit through")
	_check(wide_length <= 6.0 * 1.1, "the wide gate crossing is straight, not a detour (%.2f m)" % wide_length)
	_check(wide_clearance >= NavigationProfile.CAPSULE_RADIUS,
		"the wide gate keeps a capsule radius from both posts (%.2f m)" % wide_clearance)
	_add_row("Wide gate crossing (3.0 m)", "(-36, -33)", "(-36, -27)", "straight through", wide_clearance, wide_length)

	var narrow_from: Vector3 = Vector3(-12, 0, -33)
	var narrow_to: Vector3 = Vector3(-12, 0, -27)
	var narrow: PackedVector3Array = lab.provider.find_path(narrow_from, narrow_to)
	var narrow_length: float = NavGeo.path_length(narrow)
	var narrow_clearance: float = NavGeo.path_clearance(narrow, _rects)
	_check(narrow_length > 6.0 + 6.0,
		"the narrow gate is refused: the path goes around the fence (%.2f m for a 6 m crossing)" % narrow_length)
	_check(narrow_clearance >= NavigationProfile.CAPSULE_RADIUS,
		"the detour keeps a capsule radius from the fence (%.2f m)" % narrow_clearance)
	_add_row("Narrow gate crossing (0.8 m)", "(-12, -33)", "(-12, -27)", "detour around the fence", narrow_clearance,
		narrow_length)


## Every solid footprint: the walkable point nearest its centre keeps a capsule radius away.
## This catches a link through any wall, including inside the courtyard.
func _test_solids_are_walled(lab: NavigationLab) -> void:
	var map: RID = lab.get_world_3d().get_navigation_map()
	var worst: float = INF
	for footprint: NavigationFootprint in _footprints:
		var closest: Vector3 = NavigationServer3D.map_get_closest_point(map, Vector3(
			footprint.rect.get_center().x, 0.0, footprint.rect.get_center().y))
		worst = minf(worst, NavGeo.point_rect_distance(NavGeo.xz(closest), footprint.rect))
	_check(worst >= NavigationProfile.CAPSULE_RADIUS,
		"no walkable point lies within a capsule radius of any solid (worst %.2f m)" % worst)


## The visible proxies match the layout the bake used, one for one.
func _test_render_matches_layout(lab: NavigationLab) -> void:
	var proxies: Array[Node] = lab.obstacles.get_children()
	_check(proxies.size() == _footprints.size(), "one visible proxy per footprint (%d)" % proxies.size())
	for index: int in mini(proxies.size(), _footprints.size()):
		var proxy: MeshInstance3D = proxies[index] as MeshInstance3D
		var box: BoxMesh = proxy.mesh as BoxMesh
		var size: Vector2 = Vector2(box.size.x, box.size.z)
		var drawn: Rect2 = Rect2(NavGeo.xz(proxy.position) - size / 2.0, size)
		_check(drawn.is_equal_approx(_footprints[index].rect),
			"the proxy of '%s' matches its footprint" % _footprints[index].label)
		_check(is_equal_approx(box.size.y, _footprints[index].height),
			"the proxy of '%s' has the footprint's height" % _footprints[index].label)


## Outcomes that must not change between loads: counts and results, not vertex order.
func _outcomes(lab: NavigationLab) -> Dictionary:
	var detour: PackedVector3Array = lab.provider.find_path(Vector3(0, 0, 0), Vector3(22, 0, 0))
	var wide: PackedVector3Array = lab.provider.find_path(Vector3(-36, 0, -33), Vector3(-36, 0, -27))
	var narrow: PackedVector3Array = lab.provider.find_path(Vector3(-12, 0, -33), Vector3(-12, 0, -27))
	var courtyard_inside: PackedVector3Array = lab.provider.find_path(Vector3(-25, 0, 12), Vector3(-20, 0, 18))
	return {
		"polygons": lab.region.navigation_mesh.get_polygon_count(),
		"detour_m": snappedf(NavGeo.path_length(detour), 0.01),
		"wide_m": snappedf(NavGeo.path_length(wide), 0.01),
		"narrow_m": snappedf(NavGeo.path_length(narrow), 0.01),
		"courtyard_inside": _arrived(courtyard_inside, Vector3(-20, 0, 18)),
	}


func _footprint(label: String) -> NavigationFootprint:
	for footprint: NavigationFootprint in _footprints:
		if footprint.label == label:
			return footprint
	push_error("Unknown footprint '%s'" % label)
	return null


func _gap_between(west_label: String, east_label: String) -> float:
	return _footprint(east_label).rect.position.x - _footprint(west_label).rect.end.x


## True if the path ends within END_TOLERANCE of the target. A partial path is not an arrival.
func _arrived(path: PackedVector3Array, target: Vector3) -> bool:
	return not path.is_empty() and NavGeo.xz(path[-1]).distance_to(NavGeo.xz(target)) <= END_TOLERANCE


func _add_row(name: String, from: String, to: String, expected: String, clearance: float, length: float) -> void:
	var clear_text: String = "none" if is_inf(clearance) else "%.2f m" % clearance
	var length_text: String = "-" if length == 0.0 else "%.2f m" % length
	_rows.append("| %s | %s | %s | %s | %s | %s |" % [name, from, to, expected, clear_text, length_text])


func _print_fixture_table() -> void:
	print("Fixture table (clearance = closest distance of the path to any solid; capsule radius %.2f m):"
		% NavigationProfile.CAPSULE_RADIUS)
	print("| Fixture | From | To | Expected | Actual clearance | Path length |")
	print("|---|---|---|---|---|---|")
	for row: String in _rows:
		print(row)
