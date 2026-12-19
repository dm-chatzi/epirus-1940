# Epirus 1940

Private 3D real-time strategy game set in the Greco-Italian War, winter 1940-41,
in the mountains of Epirus (Kalpaki area). For the developer and friends; not sold.

## Working together
- The developer (Dimitris) knows how to code but is new to Godot and Blender.
  Explain a Godot concept briefly the first time it comes up.
- He prefers Greek in conversation. Code, comments and commit messages in English.
- Small steps, one feature at a time. Before each task: what we build and what "done" looks like.
  After each change: how to test it and what he should see.
- Claude writes most of the code. Dimitris runs, tests, and makes the creative decisions.
- Push back on scope creep: new ideas go to an "after v0.1" list.

## Tech
- Godot 4.8 stable, standard build (not .NET), GDScript with static typing, Forward+ renderer.
- Git with Git LFS (images, models, audio). Remote: private GitHub repo, branch `main`.
- Windows PC: Ryzen 5 5600X, Radeon RX 6800 XT.

## Architecture rules
- Data-driven: units, weapons, squads, buildings and factions are Resource files, not code.
- Units are built from components (Health, Mover, Weapon, Morale, Vision), not deep inheritance.
- Simulation separate from presentation: game logic emits signals; visuals and sound react.
- Every order goes through command objects; the player and the AI issue the same commands.
- Units are not physics bodies; our own code moves them along navigation paths.
- All balance numbers live in one place.
- Write it simply first; generalise only when something is needed a second time.
- Keep multiplayer possible later (don't rule it out).

## Checking for script errors
Run after every change, before asking Dimitris to test (the console build prints errors to the terminal):

    "C:\Users\lalap\Downloads\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe" --headless --path . --quit-after 120

It loads the main scene and runs 120 frames, so parse errors and errors in `_ready`/`_process` show up.
The exit code is 0 even on errors: read the output. Clean output is just the version line.
It cannot test visuals or feel; those still need a manual run.

After adding a new `class_name` outside the editor, run the same exe once with `--headless --path . --import`,
otherwise the class is not found.

Automated tests, run all nine (they can run at the same time;
synthetic mouse/keyboard input on the real main scene, plus bare-node tests):

    <same exe> --headless --path . --script res://tests/test_selection.gd
    <same exe> --headless --path . --script res://tests/test_commands.gd
    <same exe> --headless --path . --script res://tests/test_developer_tools.gd
    <same exe> --headless --path . --script res://tests/test_environment.gd
    <same exe> --headless --path . --script res://tests/test_navigation.gd
    <same exe> --headless --path . --script res://tests/test_path_following.gd
    <same exe> --headless --path . --script res://tests/test_route_overlay.gd
    <same exe> --headless --path . --script res://tests/test_navigation_stress.gd
    <same exe> --headless --path . --script res://tests/test_navigation_hardening.gd

Shared helpers are in tests/test_base.gd, tests/navigation_geometry.gd and tests/navigation_stress.gd.
Timings are separate and opt-in: benchmarks/navigation_benchmark.gd (commands in docs/NAVIGATION_BENCHMARK.md).
Run its timed sections alone, never next to other Godot processes.

They set their own 1280x720 logical viewport, so the window size does not matter. Exit code 1 means a failed
check or an unexpected engine error/warning. Expected and announced: one warning about a missing Camera3D
(selection tests), one error about an unknown command (command tests) and one about a missing planner
(navigation stress tests). The hardening tests announce errors about a lab wired wrongly on purpose. test_path_following prints an
EXAMPLE and a NOTE line (a real detour, its frame count), and test_route_overlay prints a table of the checked
states: informational, not failures.

## Current state (2026-12-19)
- scenes/main.tscn: test scene. Flat ground (PlaneMesh 100x100, scripts/ground.gd),
  one Lighting (see "Lighting" below), one CameraRig, one Selection, 10 units under Units, plus
  CommandDispatcher, MoveConfirmation, RouteOverlay and DeveloperTools. Script: scripts/main.gd.
- scenes/camera_rig.tscn + scripts/camera_rig.gd: RTS camera. CameraRig (Node3D, on the
  ground at the look-at point) > Arm (pitch) > Camera3D (distance along the arm).
  Controls: wheel / PageUp / PageDown zoom; middle-drag, arrow keys (WASD too) and
  screen-edge mouse pan; Alt + mouse rotates (left/right) and tilts (up/down); Backspace
  resets tilt, double Backspace also resets rotation and zoom; Home flies back to the
  start position. Tilt gets steeper when zoomed out. Clamped to its `ground`.
  All speeds and limits are @export vars at the top of the script.
- scripts/ground.gd: Ground, the only source of the map boundaries and the surface height, derived
  from its mesh (flat and level, not tilted). The camera uses clamp_point(), CommandDispatcher uses
  contains_point() and get_surface_point(). Real terrain will replace it, together with the flat y = 0 ray in main.gd.
- scenes/unit.tscn: Node3D root with scripts/unit.gd, a capsule mesh body at y = 1,
  components Selectable, OrderQueue and Mover, and a SelectionRing. scripts/unit.gd has no logic.
- The Ground node shows the winter ground through `Material Override` (see "Winter ground" below).
- scripts/main.gd: turns player input into commands for the selected units. The click becomes a
  point with a ray from the active camera to the flat y = 0 plane.

## Command system
- Flow: main.gd (or later the AI) -> CommandDispatcher.submit(command, entities) -> per recipient:
  MovePlanner plans the leg (navigation scenes only) -> that entity's OrderQueue keeps the order with its
  path -> its Mover walks the path. Everything up to the visuals works without input, camera or Selection.
  A recipient whose leg is rejected is skipped and keeps its orders; a Stop needs no plan.
- The dispatcher's `planner` decides the mode. Empty (F5, bare tests): one straight segment, always. Set
  (the navigation lab): each leg is resolved from its own origin, exact or to the nearest point that recipient
  can reach (M04.3). There is no straight-line fallback. A map with blockers also sets `navigation_required`
  in its scene file (the lab: an override on Main/CommandDispatcher in navigation_lab.tscn), never in code:
  then a missing planner refuses moves with an error instead of walking straight.
- scripts/command.gd, move_command.gd, stop_command.gd: read-only plain data, shared by all recipients.
  MoveCommand has get_destination() and get_queue_mode() (REPLACE or APPEND).
- Command immutability: values go in through the constructor and come out through methods; a Command
  has no public variables (a test checks this). GDScript has no private fields, so writing an
  underscored field or calling _init() again still works: never do it from outside the class.
- Move destinations: the dispatcher rejects non-finite points first, then points outside the map. Then
  it makes its own MoveCommand with the height of the ground (the sender's height is ignored). Queues,
  command_accepted, markers and routes all use that object, never the sender's. Do not correct heights
  anywhere else, and do not give orders to OrderQueue or Mover directly: they check nothing.
- scripts/command_dispatcher.gd: the one entry point. Checks first, so a rejected command changes
  nothing. Returns the number of recipients; emits command_accepted once per command. For a move it
  then emits move_accepted(command, marker_point) once: the marker's point is the endpoint of the accepting
  unit nearest the click (MovePlanner.pick_nearest_effective). Each unit keeps its own endpoint.
- scripts/order_queue.gd: component, owns the active and pending orders of one entity (later: one
  squad), each with its planned path. Must be a direct child of the entity; find it with
  OrderQueue.find_for(entity). replace_orders(order, path) and append_order(order, path) take a path
  from the dispatcher only. orders_changed = any change; order_completed = arrived at the end of an
  order, never for cancelled or replaced orders. route_advanced = the active order's unit passed a corner
  (no order event). get_remaining_routes() = copies of what is still to walk, for the overlay only.
- scripts/mover.gd: component, walks one path (follow()) in _process(). Owns only the progress; the
  queue is its only user. Arrival comes only from advance(), at most one per step, after the path's
  last point. Corners inside one order are passed in the same step; a step that passes corners emits
  corner_passed once. get_remaining_path() = the unit's position, then the corners ahead. move_to() is
  one straight segment, for tests only.
- scripts/navigation/move_planner.gd: MovePlanner, scene-local component that resolves a leg on the
  navigation region (see "Navigation lab"). Returns a LegResult (scripts/navigation/leg_result.gd):
  EXACT, ADJUSTED (nearest reachable point) or REJECTED, with the verified path. Geometry of the candidate
  points: scripts/navigation/walkable_projection.gd. Tolerances and units are documented in the planner.
- Controls: right click replaces orders, Shift + right click appends a waypoint, X (InputMap action
  command_stop, physical key, so it works on a Greek layout) stops and drops all orders.
- Visuals only read gameplay state: scripts/move_confirmation.gd spawns one scenes/move_marker.tscn per
  accepted move; scenes/route_overlay.tscn draws the routes of the selected, moving units
  (MultiMesh quads and shaders). Tune them in those two scenes.
- Routes (M04.4) are the remaining planned paths of the selected, moving units: from the unit's own
  position through its next corner and the rest of its order, then every pending order's path. One mark
  per ordered destination (the effective point), a diamond for intermediate and a ring for final; automatic
  corners get no mark. The overlay never queries navigation; it lays out again only on order, selection or
  corner changes (at most once a frame), and otherwise moves only each unit's first piece.
- Routes have two looks with the same geometry: passive (subtle, default) and emphasized (while Shift
  is held). scripts/route_overlay.gd blends them with one number, the emphasis, through shader
  parameters only. Turn off `show_passive_routes` to show routes only with Shift. It processes only
  while a selected unit is moving or the look is changing. Details and limits: docs/NAVIGATION.md.
- Debug output: `debug_logging` on CommandDispatcher (prints every leg: requested, origin, effective, distance,
  outcome, queries), and on OrderQueue in unit.tscn (all units). Off by default.
- A new kind of command: a Command subclass, plus its case in CommandDispatcher.submit().

- Path arrays (PackedVector3Array) are passed by reference in GDScript. LegResult, OrderQueue and Mover copy a path
  when they store it, and public getters return copies. Keep that rule in new code that stores or returns a path.

## Navigation lab (M04.3: blocked clicks go to the nearest reachable point; M04.4: routes follow the paths; F5 stays straight)
- scenes/navigation_lab.tscn (F6): instances main.tscn once, adds static obstacles, one NavigationRegion3D,
  a NavigationProvider and a MovePlanner. The lab gives the battlefield's CommandDispatcher the planner in
  _ready(). The obstacles are data in scripts/navigation/navigation_lab_layout.gd; the bake is built from
  them and the Ground once per load (no bake file).
- Planning (M04.3), per recipient, from its own origin (its position, or the end of its last accepted order for
  a queued Shift): EXACT if the server's path reaches the click (behind a wall: around it). Otherwise ADJUSTED
  to the nearest walkable point that recipient reaches, measured in XZ from the click. Rejected: NaN or
  infinity, outside the ground (both before any query), no map, a rotated region, a mesh with several levels, an origin more than 1 cm off the mesh,
  or no reachable point. A rejection changes nothing. Ties go to the smaller X, then Z. Details and the
  measured cases: docs/NAVIGATION.md. Constants and reasons: scripts/navigation/move_planner.gd.
- Clearance: scripts/navigation/navigation_profile.gd (capsule 0.5 m, agent radius 0.75 m). Bake with
  carve = false: the holes are eroded like the map edge. Details and measurements: docs/NAVIGATION.md.
- Test suites: tests/test_navigation.gd (real NavigationServer3D queries, bounded waits, a fixture table
  printed at the end), tests/test_path_following.gd (planning, movement, rejections, lab input) and
  tests/test_route_overlay.gd (what the overlay hands to the GPU, against the accepted plans, walked by
  hand on a fixed clock; prints a table) and tests/test_navigation_stress.gd (M04.5: groups of 10 and 50,
  x1 against x5, spawn and teardown) and tests/test_navigation_hardening.gd (M04.6A: starts off the mesh,
  path ownership, wiring, several levels). Geometry helper: tests/navigation_geometry.gd.

## Winter ground (visual only)
- materials/environment/winter_ground.tres on Ground's `Material Override`. Clear that property to get the
  plain test ground back. Gameplay (ground.gd, boundaries, height) does not know about the material.
- shaders/environment/winter_ground.gdshader: one opaque shader. Masks (noise, road) > layers (grass, meadow,
  soil, gravel, mud, stacked by height) > weather (moisture, puddles, snow). Defaults live in the shader; the
  material holds the textures, the three weather values and anything changed in the Inspector.
- Everything is in world metres. Texture scales are "metres per repeat". The closest camera sees about 1 cm
  per pixel, so 1K textures are enough.
- Each layer has 2 packed textures: albedo + height, and normal xy (OpenGL) + roughness + occlusion. They are
  BC7 with mipmaps: new ones need the same .import settings (VRAM compressed, high quality, mipmaps on,
  fix_alpha_border off), and are sampled with sample_layer(), which hides the repeats.
- tools/bake_ground_textures.gd makes the textures, the noise and the road field. Sources and licenses:
  docs/ASSET_SOURCES.md. Road: edit resources/environment/rural_road_curve.tres, run the tool with `road`,
  then --import. Width, ruts, mud and snow of the road are shader parameters and need no baking.
- Derivative-based relief (slope_of) must only get smooth heights; fine noise there turns into blocky pixels.
- Weather later: a weather system owns its values and sends them with set_shader_parameter(): snow_coverage,
  ground_wetness, mud_amount (each 0 to 1, independent). Never read gameplay state back from the shader.
- Real terrain later: the shader already uses world position and follows the surface normal. Steep slopes
  would need projection from the side, and the clearing around the map centre a painted mask.
- Measured on the RX 6800 XT, 1920x1080: 0.12 to 0.24 ms more GPU time than the plain ground.
- Headless runs do not compile shaders for the GPU: after a shader change, look at the game.
- Known, deferred (M03.2G): the passive route lines (dark green) are still faint over dark mud and snow.
  M04.4 raised their opacity to 0.6 (scenes/route_overlay.tscn, was 0.35); a clear passive look needs a
  colour or outline decision. Puddles look like grey strips from above (puddle_color).

## Lighting (visual only)
- Status: visually approved by the project owner (M03.2B). Further visual work is deferred: see the
  "after v0.1" list in docs/PROJECT_STATUS.md.
- The Lighting node of main.tscn is the whole look: one scene with a WorldEnvironment and a DirectionalLight3D.
  Active: scenes/lighting/winter_overcast.tscn. Previous look (before M03.2B): scenes/lighting/test_sun.tscn.
- To go back completely: delete the Lighting node, drag test_sun.tscn onto Main, name it Lighting, save. One test
  ("the overcast lighting is active") then fails on purpose. Never have both: only one WorldEnvironment counts.
- Each look has its own environment in resources/environment/ (winter_overcast_environment.tres,
  test_sun_environment.tres), sky included. They share nothing.
- Controls. In winter_overcast_environment.tres: Sky > Sky Material > Shader Parameters > `fill_light` (soft light
  and reflections), Tonemap > Exposure, Fog > Depth Begin / Depth End (or Enabled, to turn off only the fog).
  In winter_overcast.tscn > DirectionalLight3D: Energy, Shadow > Blur (softness), Specular, rotation.
- Ambient Light > Energy does nothing here: Godot ignores it when all ambient light comes from the sky.
- shaders/environment/overcast_sky.gdshader: static (no TIME), so the sky's light is computed once. Below the
  horizon the camera sees mist, but lighting and reflections get a darker ground colour.
- The sun is weak and has low Specular on purpose: its glow is already in the sky, and more makes white spots on puddles.
- Tried and rejected, with the same view and light: volumetric fog (pale map centre at 60 m, +0.06 ms), SSAO
  (hardly visible, +0.2 to 0.4 ms), Angular Distance (noise on the units, +0.2 to 0.5 ms), Filmic and AgX (greyer snow).
- Measured on the RX 6800 XT, 1920x1080: 0.34 to 0.55 ms GPU for the whole view, 0.16 ms less than the previous look.
- Weather later: change these same values from one owner; do not add a second environment or sun.

## Developer tools (debug builds only)
- F3 (InputMap action debug_cycle_move_speed) cycles unit movement speed x1 > x2 > x3 > x5 > x1. No
  selection needed. F8 is not used because it is "Stop Running Project" in the editor. In the editor F3 is
  only "Find Next" in the script editor. Avoid F4: Alt rotates the camera, and Alt + F4 closes the window.
- scripts/debug_settings.gd: DebugSettings, a Resource. It owns the list of multipliers and the one current
  value. resources/debug_settings.tres is one object shared by everyone that refers to it. The value is
  not exported, so it is never saved; every run starts at x1.
- Mover.get_effective_speed() = move_speed * multiplier, read on every step. move_speed never changes, and
  Engine.time_scale is not used: only units get faster. Without `debug_settings`, a Mover runs at x1.
- New unit scenes: assign resources/debug_settings.tres to `debug_settings` of their Mover (instances of
  unit.tscn already have it). Nothing else is needed, also for units spawned later.
- scenes/developer_tools.tscn: DeveloperTools (shortcut; resets to x1 when it leaves the tree) >
  CanvasLayer > Indicator (scripts/developer_indicator.gd: show_text(), show_briefly(); colours, margins
  and times are exported). New developer tools can use the same indicator.
- Release builds: DebugSettings refuses changes (OS.is_debug_build()) and DeveloperTools removes itself.
  Tested only by simulating that flag; not yet on a real release export (no export templates installed).

## Selection system
- scenes/selection.tscn: Selection (root, state) > Controller (input) and CanvasLayer/SelectionBox (visual).
- scripts/selection.gd: Selection, the only owner of what is selected. Read it with
  get_selected_entities() (a copy) / is_selected() / get_selection_count(), or listen to
  selection_changed(entities), emitted once per effective change. Local player state:
  simulation and AI must not depend on it.
- scripts/selection_controller.gd: turns input into selection changes; owns gesture and cancel rules.
- scripts/selection_picker.gd: stateless screen-space queries (click, box). No physics.
- scripts/selection_preview.gd: live preview during a box drag. Shows what release would select,
  through Selectable.preview_changed. Presentation only: never changes Selection or emits its
  signals. Runs per frame only while dragging, and uses the same box query as the final selection.
- scripts/selectable.gd: component; links to its entity, its position is the anchor, has click bounds.
- scripts/selection_box.gd, scripts/selection_ring.gd + shaders/selection_ring.gdshader: visuals only.
  The ring has one state: NORMAL (hidden), PREVIEW (light green) or SELECTED. A preview overrides
  the confirmed look until the drag ends. Colours, opacity and thickness are exported on the ring.
- Controls: left click selects, drag selects a box, Shift + click toggles, Shift + drag adds,
  Escape cancels a drag or else clears. Shift is read at mouse release;
  the preview follows Shift live.
- Right-click ownership: an active selection gesture (pending click or box) and a camera drag (Alt or
  middle button) consume right clicks, so main.gd never sees them. New mouse gestures should do the same.
  A selection gesture also consumes the stop key.
- To make an entity selectable: add a Selectable child at its visual centre, set `entity`, and
  connect `selected_changed` to set_selected() and `preview_changed` to set_preview() of a
  SelectionRing (see scenes/unit.tscn).
- Debug output: `debug_logging` on Selection/Controller.
- Limitations: no terrain/building occlusion; units ordered to one point end up on top of each
  other (no formations); the drag box is fixed to the screen, not the ground, if the camera pans.

## Decisions
- The camera rotates freely (any angle, no snapping to 90 degrees). Everything that
  depends on screen direction (pan, picking) must use the camera, never fixed world axes.
- Click picking is done in screen space, not with Area3D, because units are not physics bodies.
- The player will mostly command squads, not single soldiers: clicking any soldier of a squad will
  select the whole squad. Until squads exist, each capsule stands for one selectable entity. The
  selection and preview code must not look inside an entity; it only knows its Selectable.

## Next milestone
- Milestone 04, Navigation & Pathfinding: M04.1 (navigation lab), M04.2 (path following in the lab),
  M04.3 (nearest reachable destinations), M04.4 (route lines on the planned paths) and M04.5 (stress and
  regression) are done. M04.4 is approved by the owner after its visual review; M04.5 has a manual check open.
  M04.6A (hardening after an external review) is done: docs/NAVIGATION.md.
  Measured hot spot, not fixed: RouteOverlay rebuilds every route when one selected unit passes a corner
  (50 units: 5 ms, 200 units: 19 ms or more). Recommended before M05 (formations).
  Also open: a real-terrain compatibility check (Terrain3D with Godot 4.8), see docs/PROJECT_STATUS.md. Decisions and measurements: docs/NAVIGATION.md. Deferred visual work
  (vegetation, mountains, weather, puddles, route readability): docs/PROJECT_STATUS.md, "after v0.1" list.
