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

## Current state (2026-12-19)
- scenes/main.tscn: test scene. Flat ground (PlaneMesh 100x100), sun, environment,
  one CameraRig instance, one Unit instance. Script: scripts/main.gd.
- scenes/camera_rig.tscn + scripts/camera_rig.gd: RTS camera. CameraRig (Node3D, on the
  ground at the look-at point) > Arm (pitch) > Camera3D (distance along the arm).
  Controls: wheel / PageUp / PageDown zoom; middle-drag, arrow keys (WASD too) and
  screen-edge mouse pan; Alt + mouse rotates (left/right) and tilts (up/down); Backspace
  resets tilt, double Backspace also resets rotation and zoom; Home flies back to the
  start position. Tilt gets steeper when zoomed out. Clamped to the 100x100 ground.
  All speeds and limits are @export vars at the top of the script.
- scenes/unit.tscn: Node3D root with scripts/unit.gd, a capsule mesh body at y = 1.
- scripts/unit.gd: class Unit, move_to(target) walks in a straight line at 3 m/s.
- scripts/main.gd: right-click -> ray from the active camera hits the y = 0 plane ->
  unit.move_to(point). Placeholder: no commands, selection or navigation yet.

## Decisions
- The camera rotates freely (any angle, no snapping to 90 degrees). Everything that
  depends on screen direction (pan, picking) must use the camera, never fixed world axes.

## Possible next steps
- Selection (left-click, box select) with several units.
