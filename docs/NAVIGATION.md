# Navigation (Milestone 04)

Durable decisions and measurements for the navigation work. Status of each stage: `docs/PROJECT_STATUS.md`.

## M04.1: navigation lab (built; movement unchanged)

**Scene:** `scenes/navigation_lab.tscn` (F6 in the editor). It instances `main.tscn` once, so the
camera, selection, ten units, Ground, dispatcher and presentation are the real ones. It adds the
obstacles, one `NavigationRegion3D` and one `NavigationProvider`. Units still move in straight lines.

**Files**
- `scripts/navigation/navigation_profile.gd`: the one clearance profile (capsule, margin, agent radius, cells).
- `scripts/navigation/navigation_footprint.gd`: one obstacle: XZ rectangle, height, colour.
- `scripts/navigation/navigation_lab_layout.gd`: the lab's obstacles, in metres. Edit here to move a blocker.
- `scripts/navigation/navigation_builder.gd`: bakes the navigation mesh from the Ground and the footprints.
- `scripts/navigation/navigation_provider.gd`: readiness, map access and path queries for one region.
- `scripts/navigation/navigation_lab.gd`: builds the visible proxies and calls the bake once on load.
- `tests/navigation_geometry.gd`: independent geometry (segment and path distances to rectangles).
- `tests/test_navigation.gd`: the M04.1 suite.

### Units and clearance
- Metres on the ground plane. Units use XZ; height is only a check.
- Capsule radius 0.5 m, height 2.0 m (`unit.tscn`, Body > CapsuleMesh). The test fails if the mesh changes.
- The bake erodes by the agent radius 0.75 m (capsule + 0.25 m margin). Cells are 0.25 m horizontally and vertically.
- Obstacles keep their real footprints. Only the bake erodes, so the clearance is applied once.

### Bake: measured choices
- `NavigationServer3D.bake_from_source_geometry_data`, synchronous, once per lab load. Never per frame,
  per unit or per camera change. No baked resource file: the layout is the source, and reopening the
  scene rebuilds it (measured: about 27 ms, headless, one frame).
- Ground: `add_faces` with **clockwise** triangles seen from above. The other winding bakes zero polygons.
- Obstacles: `add_projected_obstruction(..., carve = false)`. Measured with a single wall:
  - `carve = true`: the walkable area reaches 0.1 m from the wall face. Units would touch walls.
  - `carve = false`: the walkable area stops 0.75 m from the face, like the map edge (x = 49.25 at x = 50).
  - Both: the inside of a solid is not walkable (the nearest walkable point is outside it).
- The region has the identity transform. The builder converts positions into region space anyway, and
  refuses a rotated or scaled region.

### Height
- The navigation mesh is 0.50 m above the visible ground, the same at every sample (measured).
- Compare in XZ. Never raise units or the Ground to match the mesh.

### Readiness (NavigationProvider)
A region is ready only when all of these hold, checked in order:
1. It has a mesh with polygons and is enabled, and it is inside a World3D.
2. The map has synchronized: `map_get_iteration_id(map) > 0`. The server logs an engine error for any
   query before this, so the check comes first.
3. The server's closest owner of a known point (the centroid of the first polygon) is this region.

`wait_until_ready(max_frames)` is bounded (the lab uses 300 physics frames). `get_problem()` returns the
reason as text, for diagnostics. A timeout fails the test; it does not hang.

### Results (test suite, headless)
- Corner clearance: the walkable chord at a rounded corner of the erosion is about 0.75 · cos 45° ≈ 0.53 m.
  The threshold is the capsule radius (0.5 m), so the margin there is 3 cm. This is the closest a path
  comes to a solid in the lab.
- Narrow gate (0.8 m): refused. The path goes around the end of the fence.
- Wide gate (3.0 m): crossed straight, 1.50 m from both posts.

### How to change the lab
1. Edit a footprint in `navigation_lab_layout.gd` (centre, size, height). Keep the spawn zone free
   (x -7..7, z -3..3) and the footprints apart; the layout test checks both.
2. Reopen `scenes/navigation_lab.tscn` (F6). There is no bake file to refresh.
3. Run `tests/test_navigation.gd`. Update its fixture expectations only if the design changed, and say so.

### Limits (M04.1)
- No dynamic rebake, no destructible objects, no formations, no local avoidance, no RVO.
- Units are not yet moved along these paths. `scripts/mover.gd` is unchanged.
- One clearance profile (infantry). Unit-specific passability is undecided.
- Visual review was done by the project owner for M04.1: navmesh, obstacle exclusion, isolated courtyard,
  wide passage and blocked narrow passage all looked correct.
