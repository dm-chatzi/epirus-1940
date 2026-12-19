# Navigation benchmark (M04.5)

Measured on 2026-12-19. One sample machine, one run per table; a second run of the code-section tables
gave medians within 7 % (half of them within 1 %), for medians of 0.1 ms or more.

After M04.6A the correctness section gave the same results, and the medians of orders, walking and route rebuilds for 50
and 200 units were within 8 % of M04.5 measured right before it (headless). Steps in which some units are
idle varied more (0.034 to 0.041 ms). The tables below are still those of M04.5.

## Verdict

- **Correctness: passed** for 10, 50, 100 and 200 units in all cases below.
- **Orders and walking: fast enough.** 50 units: one click 1.3 ms, a click into the closed courtyard 3.8 ms,
  one step of walking 0.09 ms. Cost grows in proportion to the number of units.
- **Routes of large selected groups: too slow at 200 units.** 50 walking units with ten destinations raise
  the frame from 0.6 to 5.2 ms; 200 units raise it to 20 ms or more, past the 16.67 ms of a 60 Hz frame.
- **Not measured:** a release build, other machines, sloped terrain, and how it feels to play.

## Rerun

`<exe>` is the console executable from `CLAUDE.md`. Run timed sections one at a time, with other Godot windows closed.

    <exe> --headless --path . --script res://tests/test_navigation_stress.gd                          quick, about 4 s
    <exe> --headless --path . --script res://benchmarks/navigation_benchmark.gd -- correctness        about 5 s
    <exe> --headless --path . --script res://benchmarks/navigation_benchmark.gd -- timing             about 15 s
    <exe> --path . --script res://benchmarks/navigation_benchmark.gd -- overlay                       window, about 10 s
    <exe> --path . --script res://benchmarks/navigation_benchmark.gd -- frames                        window, about 7 s
    <exe> --path . --script res://benchmarks/navigation_benchmark.gd -- looks counts=50               window, about 35 s
    <exe> --path . --script res://benchmarks/navigation_benchmark.gd -- looks counts=200              window, about 70 s

Raw CSV and one screenshot per `looks` run go to `user://navigation_benchmark`, or to `out=<folder>`. Do not commit them.

## Conditions

| | |
|---|---|
| Engine | Godot 4.8-stable (official, 6b1d9928d), editor executable, **debug** build |
| Machine | Windows 10.0.26300, Ryzen 5 5600X, Radeon RX 6800 XT |
| Headless sections | `correctness`, `timing`: no renderer, so no GPU data |
| Window sections | `overlay`, `frames`, `looks`: Forward+ on D3D12, 1920x1080 (logical 1280x720), vsync off, no frame cap |
| Map | The lab: 95 polygons, 86 vertices, agent radius 0.75 m, cells 0.25 m. Blue debug mesh hidden |
| Units | `unit.tscn`, 3 m/s (x1), the lab's ten default units removed. Seed 1940, 2 m grid, at least 1.5 m apart |
| Camera | (0, 56.38, 20.52), 70 degrees down, 60 m from the map centre |
| Background | The owner's Godot editor and a running lab window were open (GPU about 19 % busy, CPU under 5 % of one core) |

p50 and p95 are nearest-rank percentiles. Code sections: 5 warm-up runs, 30 samples. Frames and steps: 120 warm-up,
600 samples, all with every unit walking. `looks` with 200 units was shortened to 60 + 240.

## Correctness

Same cases at every count, fixed steps of 1/30 s. After every step each unit is compared with a prediction made
from its planned path alone, so a stall, a jump or a shortcut shows. Every planned segment is measured against
every solid. The checker was tried with four deliberate faults (wrong speed, a nudge, another unit's path, a
straight line through the wall) and reported each one.

| Case, 200 units | Orders | Accepted | Adjusted | Rejected | Path queries | Completed | Cancelled |
|---|---|---|---|---|---|---|---|
| A idle | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| B open ground | 200 | 200 | 0 | 0 | 200 | 200 | 0 |
| C behind the wall | 200 | 200 | 0 | 0 | 200 | 200 | 0 |
| D inside the shed | 200 | 200 | 200 | 0 | 600 | 200 | 0 |
| D inside the courtyard | 200 | 200 | 200 | 0 | 800 | 200 | 0 |
| D courtyard, split group (20 stand inside) | 200 | 200 | 180 | 0 | 740 | 200 | 0 |
| D outside the Ground (replace and append) | 400 | 0 | 0 | 400 | 0 | 0 | 0 |
| E five destinations, a third stopped, a third replaced | 1067 | 1067 | 0 | 0 | 1067 | 631 | 436 |
| F ten replacements, then X | 2000 | 2000 | 0 | 0 | 2000 | 0 | 2000 |
| G wide gate | 200 | 200 | 0 | 0 | 200 | 200 | 0 |
| G narrow gate (way round) | 200 | 200 | 0 | 0 | 200 | 200 | 0 |

All counts: 0 wrong end points, 0 units still walking at the step cap, 0 paths closer to a solid than the capsule
radius. Largest error against the prediction 0.6 mm. Smallest clearance 0.511 m (limit 0.5 m).

Also checked in the quick suite: x1 and x5 give the same paths and end points, and F3 leaves the camera, the Shift
transition and the engine's time scale alone; a real box drag and right click with 50 units; six openings
and closings of the lab with spawning and removal (node, orphan and object counts did not grow: no symptom of a
leak, not a proof). The release gate of F3 is covered by `tests/test_developer_tools.gd`.

**Found and fixed.** With its planner missing, the lab walked units straight through walls. Reproducer:
`_test_navigation_required` in the quick suite failed, then passed with `CommandDispatcher.navigation_required`.

**Found, kept.** The server does not promise the shortest way. Longest path against the shortest way round:
wall 1.14, wide gate 1.29, narrow gate 1.16. Some units of a group may take the other side of an obstacle.

## Orders (headless, ms per click for the whole group)

| Units | Scenario | Samples | p50 | p95 | Max | Queries | Accepted | Failed |
|---|---|---|---|---|---|---|---|---|
| 10 | B open | 30 | 0.282 | 0.290 | 0.290 | 10 | 10 | 0 |
| 10 | C wall | 30 | 0.281 | 0.318 | 0.320 | 10 | 10 | 0 |
| 10 | D courtyard | 30 | 1.138 | 1.227 | 1.260 | 40 | 10 | 0 |
| 50 | B open | 30 | 1.309 | 1.377 | 1.383 | 50 | 50 | 0 |
| 50 | C wall | 30 | 1.260 | 1.561 | 1.581 | 50 | 50 | 0 |
| 50 | D shed | 30 | 2.925 | 3.130 | 3.207 | 150 | 50 | 0 |
| 50 | D courtyard | 30 | 3.793 | 4.373 | 4.519 | 200 | 50 | 0 |
| 50 | D outside | 30 | 0.002 | 0.003 | 0.003 | 0 | 0 | 50 (intended) |
| 50 | E, all five clicks | 30 | 6.411 | 7.383 | 7.532 | 250 | 250 | 0 |
| 50 | F, ten clicks and X | 30 | 11.392 | 12.423 | 12.555 | 500 | 500 | 0 |
| 50 | G wide gate | 30 | 1.275 | 1.421 | 1.654 | 50 | 50 | 0 |
| 50 | G narrow gate | 30 | 1.409 | 1.450 | 1.473 | 50 | 50 | 0 |
| 100 | B open | 30 | 2.591 | 2.828 | 2.902 | 100 | 100 | 0 |
| 100 | C wall | 30 | 2.454 | 2.559 | 2.863 | 100 | 100 | 0 |
| 100 | D courtyard | 30 | 7.104 | 7.564 | 7.960 | 400 | 100 | 0 |
| 200 | B open | 30 | 5.146 | 5.531 | 5.722 | 200 | 200 | 0 |
| 200 | C wall | 30 | 4.862 | 5.183 | 5.664 | 200 | 200 | 0 |
| 200 | D shed | 30 | 10.190 | 10.970 | 11.162 | 600 | 200 | 0 |
| 200 | D courtyard | 30 | 13.865 | 17.182 | 17.796 | 800 | 200 | 0 |
| 200 | F, ten clicks and X | 30 | 44.676 | 48.133 | 49.038 | 2000 | 2000 | 0 |

- The slowest single click was the courtyard with 200 units, 17.8 ms: each unit needs four path queries there.
- Parts of C with 50 units: planner 0.92 ms, of which the raw server queries 0.27 ms and the readiness checks 0.06 ms.
- The candidate list of a blocked click costs 0.43 ms, once per click and not per unit.
- Load, once per scene: bake 23.5 ms (p95 24.2), then 28 to 90 ms until the map was usable (single observations).

## Walking (headless, ms per 1/60 s step for the whole group, no path queries)

| Units | Straight: p50 / p95 / max | Step with a corner or arrival: p50 / p95 / max (samples) |
|---|---|---|
| 10 | 0.019 / 0.020 / 0.033 | 0.019 / 0.023 / 0.061 (358) |
| 50 | 0.092 / 0.096 / 0.143 | 0.089 / 0.095 / 0.169 (1323) |
| 100 | 0.188 / 0.236 / 0.284 | 0.180 / 0.192 / 0.304 (1860) |
| 200 | 0.382 / 0.396 / 0.627 | 0.362 / 0.391 / 0.685 (2322) |

## Real frames (window, ms)

| Units | Idle: frame p50 / p95 | Walking, not selected: frame p50 / p95 | Walking: GPU p50 | Frame with a click behind the wall, selected: p50 / p95 / max |
|---|---|---|---|---|
| 0 | 0.488 / 0.777 | N/A (no units) | N/A | N/A |
| 10 | 0.499 / 0.781 | 0.504 / 0.787 | 0.356 | 0.985 / 1.190 / 1.247 |
| 50 | 0.544 / 0.828 | 0.561 / 0.852 | 0.411 | 2.783 / 3.192 / 3.273 |
| 100 | 0.583 / 0.876 | 0.631 / 0.864 | 0.453 | 5.098 / 5.454 / 5.680 |
| 200 | 0.652 / 0.947 | 0.887 / 1.107 | 0.520 | 9.600 / 10.299 / 10.338 |

One real right click through the input with 50 units: 1.8 ms of input handling, 3.5 ms for the frame (one sample).

## Routes of selected units (window, ms, ten destinations each)

The overlay's own CPU work, called directly:

| Units | Routes | Pieces | One rebuild: p50 / p95 / max | Frame without a rebuild: p50 / p95 |
|---|---|---|---|---|
| 10 | shared | 125 | 1.032 / 1.643 / 1.661 | 0.014 / 0.014 |
| 10 | divergent | 1060 | 1.981 / 2.080 / 2.124 | 0.014 / 0.014 |
| 50 | shared | 310 | 4.654 / 4.774 / 4.795 | 0.065 / 0.083 |
| 50 | divergent | 5023 | 9.443 / 9.597 / 9.770 | 0.065 / 0.067 |
| 100 | shared | 527 | 9.353 / 10.592 / 10.695 | 0.129 / 0.155 |
| 100 | divergent | 8736 | 17.892 / 21.061 / 23.149 | 0.128 / 0.130 |
| 200 | shared | 963 | 18.590 / 20.047 / 20.168 | 0.262 / 0.284 |
| 200 | divergent | 14275 | 33.700 / 39.349 / 41.574 | 0.263 / 0.276 |

Whole frames, walking 1/60 s per frame, same world for every look:

| Units | Routes | No overlay: p50 / p95 | Passive: p50 / p95 / max | Emphasized: p50 / p95 / max | Changing: p50 / p95 / max | Frames with a rebuild |
|---|---|---|---|---|---|---|
| 50 | shared | 0.558 / 0.835 | 5.244 / 5.844 / 7.446 | 5.172 / 5.695 / 6.921 | 5.159 / 5.701 / 9.059 | 380 of 600 |
| 50 | divergent | 0.566 / 0.847 | 3.344 / 10.937 / 13.185 | 3.410 / 10.823 / 13.475 | 3.447 / 11.092 / 14.106 | 244 of 600 |
| 200 | shared | 0.975 / 1.150 | 20.289 / 21.238 / 24.400 | 20.179 / 21.761 / 28.591 | 20.184 / 21.312 / 23.581 | 190 of 240 |
| 200 | divergent | 0.976 / 1.173 | 35.126 / 38.482 / 43.207 | 35.179 / 39.851 / 59.025 | 34.815 / 37.876 / 43.753 | 186 of 240 |

Drawing alone is cheap. With the units frozen (no rebuild), passive routes add 0.02 ms of GPU time for 50 divergent
units (0.402 to 0.422) and 0.06 ms for 200 (0.516 to 0.574). Shift and the change of look cost nothing extra.
GPU times while walking with routes (about 1.8 to 2.5 ms) are not comparable with these: the GPU waits for the
CPU in those frames and probably lowers its clock, which was not measured.

## Hot spot and remedy

`RouteOverlay._lay_out()` rebuilds every route of the selection whenever one selected unit passes a corner. In a large
group that is most frames. One remedy, not built (it needs its own scope): on `route_advanced`, update only that
unit's pieces, and keep the full rebuild for changes of orders or selection.

## Recommendation

Correctness supports starting M05 (formation destinations). Do the overlay remedy first: formations give every unit
its own end point, which is the expensive divergent case. Nothing in orders or walking needs work for 50 units.

## Deferred, no code

- Limited destruction: may connect or cut areas, so it needs a rebake and the invalidation of accepted routes.
- Movement profiles for vehicles: undecided. Today there is one infantry clearance.
- Terrain penalties (mud, snow): a player decision. They may slow a unit down, never change its route by themselves.
- Real terrain: the planner supports one flat level only.
