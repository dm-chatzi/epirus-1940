# Navigation (Milestone 04)

Durable decisions and measurements for the navigation work. Status of each stage: `docs/PROJECT_STATUS.md`.

## M04.2: path following (built in the lab; F5 stays straight)

**Flow.** `CommandDispatcher.submit()` plans each recipient's leg before it accepts anything:
REPLACE starts at the unit's position, APPEND starts at the end of the last accepted order (its
pending orders included). `MovePlanner.plan()` asks `NavigationServer3D.map_get_path` (optimize on,
layer 1, the region's default) and checks the answer. Accepted plans go to `OrderQueue`, which keeps
each order with its path and gives the active path to `Mover`. The queue starts the next order when
the mover reports arrival. Nothing else queries the server: not per frame, per redraw or while idle.

**Files**
- `scripts/navigation/move_planner.gd`: plans one leg; the tolerances and their units are its constants.
- `scripts/command_dispatcher.gd`: plans every recipient, then applies the successful plans. A recipient
  whose leg fails keeps its orders, progress and markers. `planner == null` means one straight segment,
  for navigation-free scenes only.
- `scripts/order_queue.gd`: one list of `PlannedOrder` (command + path). Stop, replace and cancel drop the
  old path before anything is announced.
- `scripts/mover.gd`: walks one path. Owns only the progress.
- `tests/test_path_following.gd`: the M04.2 suite (117 checks, headless).

**Rules (measured or chosen)**
- Units: metres and seconds. Tolerances compare XZ only: origin 0.25 m, destination 0.25 m (one cell),
  consecutive points 0.01 m. The path's heights come from `Ground.get_surface_point`.
- A leg is accepted only if: the server's path starts within 0.25 m of the real origin; it ends within
  0.25 m of the requested point; every coordinate is finite. Off-mesh origins, blocked destinations,
  partial paths and missing or unsynchronized maps are refused. Refused means nothing changes.
- The first point of a plan is the real origin, not the server's nearby point, so a unit never jumps.
- A click up to 0.25 m off the walkable area is accepted; the unit stops at the walkable point it
  reached. The wall face itself (0.75 m off the walkable area) is refused.
- Mover: one budget per step (speed × multiplier × delta), spent across the corners of one order. Each
  corner is reached exactly, its distance subtracted. Zero-length corners cost nothing and divide nothing.
  The rest of a step after an order's last point is dropped: the next order starts at the next step.
  That is at most one step of pause per waypoint (about 0.25 m at ×5, 60 fps).
- Facing: only the current segment's XZ direction is used.

**Measured (headless, lab)**
- Detour, real input: unit 3 at (0, -2) to (22, 0) behind the wall: 27.57 m plan, 9 automatic corners.
  Walked in 1332 headless frames; at 3 m/s that is 9.2 s of game time. The frame count depends on the
  machine's frame rate, so the test only bounds it (3000 frames); every frame lies on the plan.
- Example (test output): user waypoint (22.00, 0.00); automatic corners (2.72, -3.71), (9.94, -8.24),
  (10.05, -8.31), (10.67, -8.70), (10.75, -8.75), (13.25, -8.75), (13.86, -8.14), (13.91, -8.09),
  (19.43, -2.57). The corners sit on the rounded erosion around the wall's south end.
- Chain of three Shift waypoints across the wall at ×5 with F3 changes: each leg starts at the previous
  end, three completions at the predicted steps, every step on the geometry (worst error < 0.001 m).

**Limits (M04.2), resolved later**
- Blocked destinations are refused. M04.3 chooses the nearest physically reachable point for each order
  origin, as the final policy. Until then a click inside a solid or behind a wall does nothing.
- Route lines are still straight chords between destinations (intent, not the path). M04.4 draws the
  routed paths. The lab's notice says so.
- F5 (main.tscn) still moves in straight lines by design; it has no walls. The game's real move path
  comes with its navigation region later.
- Units overlap and do not avoid each other (no local avoidance, no formations, no squads).
- The unit ends at the planned point, which may be up to 0.25 m from the click (the marker shows the click).

## M04.1: navigation lab (built; movement changed in M04.2)

**Scene:** `scenes/navigation_lab.tscn` (F6 in the editor). It instances `main.tscn` once, so the
camera, selection, ten units, Ground, dispatcher and presentation are the real ones. It adds the
obstacles, one `NavigationRegion3D` and one `NavigationProvider`. From M04.2, the lab's units follow the paths (see above).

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
- Units moved along these paths from M04.2 on (see above). Route lines are still straight.
- One clearance profile (infantry). Unit-specific passability is undecided.
- Visual review was done by the project owner for M04.1: navmesh, obstacle exclusion, isolated courtyard,
  wide passage and blocked narrow passage all looked correct.
