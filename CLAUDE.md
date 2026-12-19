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

Tests for selection and move orders (state, plus synthetic mouse/keyboard input on the real main scene):

    <same exe> --headless --path . --script res://tests/test_selection.gd

They set their own 1280x720 logical viewport, so the window size does not matter. Exit code 1 means a failed
check or an unexpected engine error/warning. One warning about a missing Camera3D is expected and announced.

## Current state (2026-12-19)
- scenes/main.tscn: test scene. Flat ground (PlaneMesh 100x100), sun, environment,
  (scripts/ground.gd), one CameraRig, one Selection, 10 units under Units. Script: scripts/main.gd.
- scenes/camera_rig.tscn + scripts/camera_rig.gd: RTS camera. CameraRig (Node3D, on the
  ground at the look-at point) > Arm (pitch) > Camera3D (distance along the arm).
  Controls: wheel / PageUp / PageDown zoom; middle-drag, arrow keys (WASD too) and
  screen-edge mouse pan; Alt + mouse rotates (left/right) and tilts (up/down); Backspace
  resets tilt, double Backspace also resets rotation and zoom; Home flies back to the
  start position. Tilt gets steeper when zoomed out. Clamped to its `ground`.
  All speeds and limits are @export vars at the top of the script.
- scripts/ground.gd: Ground, the only source of the map boundaries, derived from its mesh.
  The camera uses clamp_point(), move orders use contains_point(). Real terrain will
  replace it, together with the flat y = 0 ray in main.gd.
- scenes/unit.tscn: Node3D root with scripts/unit.gd, a capsule mesh body at y = 1,
  a Selectable component and a SelectionRing.
- scripts/unit.gd: class Unit, move_to(target) walks in a straight line at 3 m/s.
- scripts/main.gd: right-click -> ray from the active camera hits the y = 0 plane ->
  _issue_move_order() calls move_to() on the selected units. Destinations outside the Ground
  are ignored (not clamped), and existing orders continue. Temporary: this function is
  the single place to replace with MoveCommand. No commands or navigation yet.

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
- To make an entity selectable: add a Selectable child at its visual centre, set `entity`, and
  connect `selected_changed` to set_selected() and `preview_changed` to set_preview() of a
  SelectionRing (see scenes/unit.tscn).
- Debug output: `debug_logging` on Selection/Controller (selection) and on Main (move orders).
- Limitations: no terrain/building occlusion; units ordered to one point end up on top of each
  other (no formations); the drag box is fixed to the screen, not the ground, if the camera pans.

## Decisions
- The camera rotates freely (any angle, no snapping to 90 degrees). Everything that
  depends on screen direction (pan, picking) must use the camera, never fixed world axes.
- Click picking is done in screen space, not with Area3D, because units are not physics bodies.
- The player will mostly command squads, not single soldiers: clicking any soldier of a squad will
  select the whole squad. Until squads exist, each capsule stands for one selectable entity. The
  selection and preview code must not look inside an entity; it only knows its Selectable.

## Possible next steps
- Command objects (MoveCommand), replacing _issue_move_order() in main.gd.
