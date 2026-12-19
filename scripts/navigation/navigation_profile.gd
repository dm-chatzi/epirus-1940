class_name NavigationProfile
extends RefCounted
## The one clearance profile of the navigation prototype: the agent that paths must fit,
## measured from the unit, and the settings of the bake. Units: metres.
##
## Only the bake erodes by the agent radius. Obstacles keep their real footprints: never
## shrink or grow them as well, or the clearance is counted twice.

## Radius of the unit capsule: Body > CapsuleMesh.radius in scenes/unit.tscn (default 0.5).
## tests/test_navigation.gd fails if the mesh and this value disagree.
const CAPSULE_RADIUS: float = 0.5
## Height of the unit capsule (CapsuleMesh.height): the body spans y = 0 to 2 m.
const CAPSULE_HEIGHT: float = 2.0
## Room kept beyond the capsule, so that voxel rounding and contour simplification
## still leave at least CAPSULE_RADIUS of real clearance (measured in the lab tests).
const BAKE_MARGIN: float = 0.25
## Voxel size, horizontal and vertical. Smaller is more exact and slower to bake.
const CELL_SIZE: float = 0.25
const CELL_HEIGHT: float = 0.25
## Highest step a unit can climb. The map is flat, so this only matters for future terrain.
const MAX_CLIMB: float = 0.25


## The radius the navigation mesh is eroded by: the capsule plus the bake margin.
static func get_agent_radius() -> float:
	return CAPSULE_RADIUS + BAKE_MARGIN
