# Navigation (Milestone 04)

Durable decisions and measurements for the navigation work. Status of each stage: `docs/PROJECT_STATUS.md`.

## Using navigation on a real map

The lab is a test scene and stays one. A future map opts in to the same, tested chain:

1. **Nodes** in the map's scene, as in `scenes/navigation_lab.tscn`: one `NavigationRegion3D` (not rotated or
   scaled), a `NavigationProvider` with its `region`, and a `MovePlanner` with its `provider` and `ground`.
2. **Dispatcher.** Set `planner` and turn on `navigation_required` on the map's `CommandDispatcher`. Set the
   second one in the scene, not in code, so that it holds even when the wiring is wrong: the lab overrides it on
   `Main/CommandDispatcher` in `navigation_lab.tscn` and gives the planner in `_ready()`.
3. **Blockers.** Describe every static obstacle as a `NavigationFootprint` (XZ rectangle and height) in one list.
   Build the visible objects from that list, or check them against it as `tests/test_navigation.gd` does.
4. **Bake** once on load: `region.navigation_mesh = NavigationBuilder.bake(ground, region, footprints)`. Treat null
   as a failed load.
5. `NavigationProvider.wait_until_ready()` says when orders can be accepted. Until then moves are refused.

| Situation | What happens |
|---|---|
| A blocker is missing from the list | The bake treats it as open ground and units walk through it. Nothing can detect this, so the list must be the only source |
| No blockers at all | A valid mesh of the whole Ground; paths are straight |
| Mesh missing, region disabled or not synchronized | Every move is refused, orders are kept, Stop works. Reason: `MovePlanner.get_last_rejection()` |
| Mesh with more than one level | Every move is refused before any path query (M04.6A) |
| Unit more than 1 cm off the mesh | Its REPLACE is refused, and its APPEND too when idle. It is never moved onto the mesh (M04.6A) |
| `planner` missing, `navigation_required` on | Every move is refused with an error; Stop works (M04.5) |
| `planner` missing, `navigation_required` off | Straight lines. Only for a scene without blockers (F5) |

Sloped or multi-level terrain is refused (one flat level only), so the real terrain needs its own step first.

## M04.6A: hardening after the external review

Four findings, all reproduced first. Regression tests: `tests/test_navigation_hardening.gd`.

**A. Starts off the mesh.** The server's path starts at the mesh point nearest the unit, and the planner puts the unit's
real position there instead. With 0.25 m allowed between the two, the new first segment could cut a corner:
from (-43.08, -31.00) to (-41.62, -28.55) the planned clearance was 0.346 m. `ORIGIN_TOLERANCE` is now 0.01 m.
The mesh comes as close as 0.5107 m to a solid, so at least 0.5007 m is left for the 0.5 m capsule. A test
measures that room on the lab's mesh. Another clearance profile or bake needs the same check.

**B. Who owns a path.** GDScript passes packed arrays by reference. Rule: whoever stores a path copies it on the way in,
and public getters return copies. The owners are `LegResult`, `OrderQueue.PlannedOrder` and `Mover`. Copies are
made when an order is given, started or inspected, never per walking step.

**C. Required navigation.** `navigation_required` was set by the lab through the same reference that could be missing.
It is now a property in the scene file. A missing or wrong dispatcher reference, or a missing planner, gives refused
moves and an error.

**D. One level only.** The check now runs before the first path query, for every leg. Lifecycle: the mesh is scanned when
its vertices differ from the last ones scanned (another mesh, or the same one changed in place), which also drops the
cached candidates. Otherwise the remembered answer is used; the comparison itself is one engine call per leg. Assumptions:
one region per map, and a static mesh. Orders already accepted are not checked again if the mesh changes later.

## M04.5: stress and regression

Measurements, rerun commands and limits: `docs/NAVIGATION_BENCHMARK.md`. What changed for the rest of M04:
- **Fixed:** without its planner the lab walked units straight through walls (only an error at load). The
  dispatcher now has `navigation_required` (set in the lab's scene since M04.6A).
- **Corrected:** the smallest clearance is 0.511 m, not 0.53 m (200 different starts, against the 0.5 m capsule).
- **Known:** the server does not always take the shorter side of an obstacle: up to 1.29 times the shortest way.
  Units of one group may therefore split around a wall. The paths are valid; no route scoring is planned.

## M04.4: route lines on the planned paths (display only)

**What is drawn.** For each selected unit that is moving: its remaining route, from where it stands now,
through its next corner and the rest of its active order, then every accepted pending order's path.
Nothing else: no second pathfinder, no query, no straight chord.

**Marks.** One per ordered destination, at the point where that order really ends (the effective point
of a corrected click). A diamond for an intermediate destination, a ring with a centre for a unit's final
one. Automatic corners get no mark, so a bend is not a waypoint. Co-located symbols: the final ring wins over
the diamond; the active destination changes colour and size only. Marks within 5 cm of each other are one
mark (several units given one click end up about 1 cm apart, the server's snapping).

**Shared pieces.** Pieces that several units share, identical to 1 mm, are drawn once. Never merged by
destination alone: two units on opposite sides of a wall keep their own routes and share one ring.

**Data flow (owners unchanged).**
- `Mover.corner_passed`: one signal per step that passes corners and walks on. The arrival step emits
  `arrived` only. `Mover.get_remaining_path()` gives the unit's position and the corners still ahead.
- `OrderQueue.route_advanced` relays it. It is not `orders_changed` and not `order_completed`: a passed
  corner is no order event.
- `OrderQueue.get_remaining_routes()` returns copies of the remaining routes, one per order. The overlay
  reads it only when it lays out again, never per frame.

**Cost.** Changes of orders, the selection or a corner mark the overlay for a layout. A layout runs at most
once per frame, after all units have moved (overlay priority 100; the Mover runs at the default priority).
Frames without a layout update only the first piece of each moving unit. Shift, the passive toggle, the
selection preview and the camera cause no layout and no path query.

**Look.** The passive look is `passive_opacity` 0.6 in `scenes/route_overlay.tscn` (was 0.35). The same
geometry; only the shader values change. Passive routes are still faint over dark mud and snow (M03.2G is
not closed). The emphasized look is unchanged.

**Measured (headless, `tests/test_route_overlay.gd`, the table the test prints)**

| Checked state | Planned pieces | Drawn pieces | Planned marks | Drawn marks | Closest to a solid |
|---|---|---|---|---|---|
| Detour, start | 10 | 10 | 1 | 1 | 0.71 m |
| One bend passed (A still active) | 9 | 9 | 1 | 1 | 0.71 m |
| Large advance across several bends | 2 | 2 | 1 | 1 | 2.41 m |
| Replaced at a bend | 4 | 4 | 1 | 1 | 6.44 m |
| Chain: loop, repeated goal, corrected click | 17 | 17 | 5 | 5 | 0.75 m |
| One intent from both sides of the wall | 14 | 14 | 1 | 1 | 0.71 m |
| Group: inside reaches the click, outside stops at the face | 6 | 6 | 2 | 2 | 0.75 m |
| Box drag, unit freed during it | 10 / 5 | 10 / 5 | 1 | 1 | 8.57 m |
| Reselected after walking unselected | 5 | 5 | 1 | 1 | 6.58 m |

"Planned" comes from the accepted plans (`OrderQueue.get_planned_paths()`) and the unit positions; "drawn"
from the inputs the overlay hands to its MultiMeshes. They are compared piece by piece (XZ, 1 cm). The
closest distance is to any solid of the lab, against the 0.5 m capsule radius.

**Screenshots (RX 6800 XT, Forward+ D3D12, same camera, same frozen units).** Taken outside the repository
and not committed: before and after the passive opacity change. Checked:
the detour around the wall's far end, the 3-order chain with the corrected courtyard click, the shared
destination from both sides, and a far zoom over snow and dark ground. Emphasized routes read clearly; the
passive look still needs the owner's judgement.

**Limits (M04.4)**
- A piece starts its dashes at its own end: the dash rhythm restarts at each corner. Corners are plain
  bends without a join, so the outside of a sharp corner has a notch of half the line width (4 to 6 cm).
- Look values are read when the look changes (passive toggle, Shift transition) or at start. A value
  edited in the editor while the game runs takes effect at the next such change.
- Headless runs cannot read a MultiMesh back (the dummy renderer stores nothing), so the tests check the
  CPU-side inputs. The GPU result is checked only by the screenshots above.
- No formations: units ordered to one point still stack their own pieces; marks merge.

**Files**
- `scripts/mover.gd`: `corner_passed`, `get_remaining_path()`.
- `scripts/order_queue.gd`: `route_advanced`, `get_remaining_routes()`.
- `scripts/route_overlay.gd`: the layout, the first-piece update, the marks and their merge.
- `scenes/route_overlay.tscn`, `scenes/main.tscn`: `passive_opacity`; the `ground` reference.
- `tests/test_route_overlay.gd`: the M04.4 suite (277 checks).

## M04.3: nearest reachable destinations (lab and planner; F5 stays straight)

**Policy.** Per recipient, from its own origin, measured in XZ from the click:
- **EXACT**: the server's path from the origin ends at the click (within 0.01 m). A valid target behind a
  wall is reached exactly, by the way around the wall. The direct segment crossing a wall does not matter.
- **ADJUSTED**: the click is inside a solid, on the eroded margin of a wall or the map edge, or on an island
  the origin cannot reach. The unit goes to the nearest walkable point it can reach.
- **REJECTED**: nothing changes. Non-finite or outside the Ground (before any query); map not ready or
  unsupported (rotated region, several levels); origin not on the walkable mesh (no teleport); no reachable
  point at all. Refused for the unit's own orders: a unit keeps its route.
- No preference for a faster, dry or road route. No mud, weather or destructibility weights. Shift waypoints
  stay where the player put them.

**Why a click behind a wall differs from a click inside one.** Behind the wall the click is walkable, so the
server finds a complete path around it: EXACT. Inside a solid the click is not walkable; the nearest walkable
point may lie on the near side of the wall, which the server's path from the origin cannot reach without
going around. The planner therefore measures candidates on the walkable mesh, not on the visible wall, and
only accepts a candidate the unit can really reach.

**Method (one flat mesh, one level).**
1. Direct query `map_get_path(origin, click)`. Accepted as EXACT only if it really ends at the click.
2. Otherwise the candidates: the nearest point of every baked polygon to the click (exact: the point itself
   if inside the convex polygon, else its nearest edge point). Duplicates removed (0.1 mm grid). Sorted by
   distance, then ascending X, then Z.
3. Candidates are checked in that order, each with its own path query from the origin. A path is accepted
   only if it starts within `ORIGIN_TOLERANCE` of the origin and ends within 0.01 m of the candidate. A partial path is
   never accepted. The search stops after the first verified candidate, and any candidate within 5 mm of it
   is a tie: the smaller X wins, then the smaller Z.
4. The verified path goes to the queue as it is. There is no second query for execution.

The candidate list depends only on the click and the mesh, so a group sharing one click builds it once.
It is kept until the target, the mesh or the region transform changes. Nothing is computed per frame.

**Tolerances (XZ, metres).**
| Constant | Value | What it is |
|---|---|---|
| `ORIGIN_TOLERANCE` | 0.01 | origin to the server's first point (0.25 until M04.6A) |
| `EXACT_TOLERANCE` | 0.01 | numerical error: end of an exact path, and of a verified candidate |
| `TIE_TOLERANCE` | 0.005 | distances (or X values) this close are a tie |
| `REPEAT_TOLERANCE` | 0.01 | consecutive points closer than this count as one |
Rasterized clearance (the 0.75 m erosion, the 0.25 m bake grid) is far larger than these. It is checked only
in the tests, against the analytic offsets of the footprints, with one cell (0.25 m) of tolerance.

**Group marker and endpoints.** One group acceptance per command (`command_accepted`, unchanged). One marker
per move (`move_accepted(command, marker_point)`), at the effective point of the accepting unit nearest the
click; ties by X, then Z. Each unit keeps its own endpoint in its OrderQueue. No marker for a rejected move
or for Stop.

**Measured (headless, lab and analytic meshes; the test prints the table)**

| Case | Requested XZ | Origin | Effective XZ | Distance | Outcome | Path queries |
|---|---|---|---|---|---|---|
| Courtyard click, from outside | (-19, 15) | (0, -2) | (-14.25, 15) | 4.75 m | ADJUSTED | 4 |
| Courtyard click, from inside | (-19, 15) | (-25, 12) | (-19, 15) | 0.00 m | EXACT | 1 |
| Shed centre (tie: two faces at 3.75 m) | (24, -20) | (0, -2) | (24, -23.75) | 3.75 m | ADJUSTED | 3 |
| Shed, off centre | (21, -18.5) | (0, -2) | (19.25, -18.5) | 1.75 m | ADJUSTED | 2 |
| Thin wall, middle (tie: two faces at 1.75 m) | (12, 0) | (0, -2) | (10.25, 0) | 1.75 m | ADJUSTED | 3 |
| Map edge margin | (49.9, 0) | (0, -2) | (49.25, 0) | 0.65 m | ADJUSTED | 2 |
| Group of 3, one click, one marker | (-19.5, 15) | inside, two outside | 0 / 5.25 / 5.25 m | 0.00 m (marker) | EXACT + 2 ADJUSTED | 9 in total |
| Ring tie (four points at 1.00 m) | (5, 5) | (1, 5) | (4, 5) | 1.00 m | ADJUSTED | — (synthetic) |
| Two islands, origin on the gap's far side | (11, 5) | (15, 5) | (12.5, 5) | 1.50 m | ADJUSTED | — (synthetic) |

Synthetic meshes (no bake, exact answers): the islands A = [0,10]² and B = [12.5,20]×[0,10]; the ring of eight
squares around the hole [4,6]². They check corners, a point on the walkable boundary, a click inside the
other island, an origin on the edge (a one-point path), invalid starts, NaN, infinity, outside the ground,
the raw partial path (not accepted), one click with two islands, and repeatability.

**Limits (M04.3)**
- One flat level only. A multi-level mesh is refused (`WalkableProjection.is_flat()`), not guessed.
- A candidate that the server cannot verify within 0.01 m is skipped, so the answer can be the next verified
  candidate. No test gave a wrong answer (boundary points, corners, ties), so no probing inward was added. A
  skipped candidate that ties with the answer would not show in the result; that is the residual risk.
- The map is static: no rebake and no execution-time invalidation. A future rebake must clear the cache and
  invalidate queued plans (M04 scope excludes it).
- Route lines: resolved in M04.4 (they follow the planned paths).
- No unit-specific passability, no formations, no local avoidance, no squads.

**Files**
- `scripts/navigation/move_planner.gd`: `plan()` returns a `LegResult`; the constants above; the cache.
- `scripts/navigation/leg_result.gd`: outcome, origin, requested point, effective point, path, distance,
  reason and query count.
- `scripts/navigation/walkable_projection.gd`: the nearest point of a convex polygon; the sorted candidates.
- `scripts/command_dispatcher.gd`: plans every recipient, applies the accepted legs, emits `move_accepted`.
- `scripts/move_confirmation.gd`: one marker per move, at the marker point.
- `scripts/mover.gd`: `get_destination()`, so a test can check that the queue and the Mover agree.
- `tests/test_path_following.gd`: the M04.2 suite, with the M04.3 checks (analytic lab cases, group, the
  adjusted-then-stop flow, synthetic islands and ring).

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
- `tests/test_path_following.gd`: the M04.2 and M04.3 suite (246 checks, headless).

**Rules (measured or chosen)**
- Units: metres and seconds. Tolerances compare XZ only: origin 0.25 m (0.01 m since M04.6A), destination 0.25 m (one cell),
  consecutive points 0.01 m. The path's heights come from `Ground.get_surface_point`.
- M04.2 rules, kept in M04.3 except where marked: the server's path starts within 0.25 m (now 0.01 m) of the real origin;
  every coordinate is finite; partial paths and missing or unsynchronized maps are refused. Refused means nothing
  changes. **Changed in M04.3:** a blocked destination is no longer refused; it is adjusted to the nearest
  reachable point (see above), and the destination tolerance is now 0.01 m for EXACT.
- The first point of a plan is the real origin, not the server's nearby point, so a unit never jumps.
- **Superseded in M04.3:** a click 0.25 m off the walkable area used to be accepted at the walkable point the
  unit reached; now it is ADJUSTED to the nearest point, and a click on a wall face is adjusted too.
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
- Resolved in M04.3: blocked destinations go to the nearest physically reachable point for each origin.
- Route lines: resolved in M04.4 (they follow the planned paths, not straight chords).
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
  The threshold is the capsule radius (0.5 m), so the margin there is 3 cm (1.1 cm with 200 starts, M04.5). This is the closest a path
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
- Units moved along these paths from M04.2 on (see above). Route lines follow the paths from M04.4 on.
- One clearance profile (infantry). Unit-specific passability is undecided.
- Visual review was done by the project owner for M04.1: navmesh, obstacle exclusion, isolated courtyard,
  wide passage and blocked narrow passage all looked correct.
