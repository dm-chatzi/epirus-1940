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

## Current state (2026-12-17)
- scenes/main.tscn: test scene. Flat ground (PlaneMesh 100x100), sun, environment,
  Camera3D at (0, 20, 20) tilted -33 degrees, one Unit instance. Script: scripts/main.gd.
- scenes/unit.tscn: Node3D root with scripts/unit.gd, a capsule mesh body at y = 1.
- scripts/unit.gd: class Unit, move_to(target) walks in a straight line at 3 m/s.
- scripts/main.gd: right-click -> ray hits the y = 0 plane -> unit.move_to(point).
  Placeholder: no commands, selection or navigation yet.

## Possible next steps
- RTS camera (WASD / edge pan, mouse-wheel zoom).
- Selection (left-click, box select) with several units.
