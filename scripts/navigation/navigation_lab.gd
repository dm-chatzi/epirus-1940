class_name NavigationLab
extends Node3D
## Navigation lab (scenes/navigation_lab.tscn, F6): the real battlefield (Main) with static
## obstacles, and one navigation region baked from the same footprints as the proxies.
##
## Units move along navigation paths here (M04.2): the lab connects the battlefield's
## CommandDispatcher to its planner. The normal battlefield (F5) keeps straight moves.
## The bake runs once per load of this scene.

## The real battlefield: camera, selection, ten units, Ground and commands. Not copied.
@export var main: Node3D
## The map boundaries and the surface height. The only source of the ground rectangle.
@export var ground: Ground
## The region that receives the bake. Its transform must stay the identity.
@export var region: NavigationRegion3D
## Answers "is the region in use yet" and gives paths. Used by the tests and the planner.
@export var provider: NavigationProvider
## The battlefield's dispatcher. The lab gives it the planner, so every move here is planned.
@export var commands: CommandDispatcher
## Plans each move's path on the region. Explicitly connected to `commands` in _ready().
@export var planner: MovePlanner
## Parent of the visible obstacle proxies, which are built here from the layout.
@export var obstacles: Node3D
## Draws the navigation mesh in the running game (SceneTree.debug_navigation_hint).
@export var show_navigation_debug: bool = true


func _ready() -> void:
	# That this map requires navigation is not set here: navigation_lab.tscn sets it on the
	# battlefield's dispatcher, so a missing or wrong reference below cannot turn it off.
	if commands == null or planner == null:
		push_error("Navigation lab needs 'commands' and 'planner'; every move will be refused.")
	else:
		commands.planner = planner
	var footprints: Array[NavigationFootprint] = NavigationLabLayout.get_footprints()
	_build_proxies(footprints)
	var mesh: NavigationMesh = NavigationBuilder.bake(ground, region, footprints)
	if mesh == null:
		push_error("Navigation lab: the bake produced no walkable area. Check the Ground and the layout.")
		return
	region.navigation_mesh = mesh
	if show_navigation_debug:
		get_tree().debug_navigation_hint = true


## One box per footprint: what you see is exactly what the bake was given.
func _build_proxies(footprints: Array[NavigationFootprint]) -> void:
	for index: int in footprints.size():
		var footprint: NavigationFootprint = footprints[index]
		var box := BoxMesh.new()
		box.size = Vector3(footprint.rect.size.x, footprint.height, footprint.rect.size.y)
		var material := StandardMaterial3D.new()
		material.albedo_color = footprint.color
		material.roughness = 0.9
		box.material = material
		var proxy := MeshInstance3D.new()
		proxy.name = "Obstacle_%02d" % (index + 1)
		proxy.mesh = box
		proxy.position = Vector3(
			footprint.rect.get_center().x, footprint.height / 2.0, footprint.rect.get_center().y
		)
		obstacles.add_child(proxy)
