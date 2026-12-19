class_name CommandDispatcher
extends Node
## The one entry point for gameplay commands, for the player and later the AI.
##
## Checks a command before touching any queue, so a rejected command leaves existing
## orders alone. Knows nothing about input, selection or visuals.
##
## A move is planned per recipient before anything is accepted: each recipient's leg starts
## where that recipient stands (REPLACE) or where its last order ends (APPEND). Recipients
## whose leg cannot be planned keep their orders, and the rest get theirs.
##
## Units never get the sender's MoveCommand but a new one made here, with the checked
## destination placed on the ground. All recipients and listeners share that one, so
## orders, routes and markers agree, and nothing the sender keeps can affect them.

## A command passed all checks and was given to at least one recipient.
## Emitted once per command, however many recipients it has. A move is the command the
## units really got, so its destination is on the ground.
signal command_accepted(command: Command, recipient_count: int)

## A move was accepted by at least one recipient. Emitted once per move, right after
## command_accepted, with the point its confirmation marker belongs at: the effective point of the
## accepting recipient nearest the click (MovePlanner.pick_nearest_effective). Never emitted for a
## rejected move or for Stop. Each recipient's own endpoint is in its OrderQueue.
signal move_accepted(command: MoveCommand, marker_point: Vector3)

## Move destinations must be on this ground. Heights of all paths come from it too.
@export var ground: Ground
## The navigation planner. Leave it empty only in a scene without navigation (the F5 test
## scene): then every move is one straight segment. With a planner, each recipient's leg is
## resolved from its own origin (MovePlanner): exact, or to the nearest point it can reach.
## Nothing ever cuts through a wall, and a leg that cannot be resolved is rejected.
@export var planner: MovePlanner
## Turn this on for a map with blockers: without a planner, moves are then refused with an error
## instead of walked in straight lines. Leave it off only where nothing can be in the way.
@export var navigation_required: bool = false

@export_group("Debug")
## Print commands to the Output panel.
@export var debug_logging: bool = false


func _ready() -> void:
	if ground == null:
		push_error("CommandDispatcher has no 'ground' assigned; move commands will be rejected.")


## Gives a command to every entity that can take orders; others are skipped.
## Returns how many took it: 0 means it was rejected and nothing changed.
## The height of a move destination is ignored: the ground decides it.
func submit(command: Command, recipients: Array[Node3D]) -> int:
	var move := command as MoveCommand
	if move == null and not command is StopCommand:
		push_error("CommandDispatcher got a null or unknown command.")
		return 0
	if move != null and not _is_valid_destination(move.get_destination()):
		if debug_logging:
			_log("Rejected destination outside map: %s" % move.get_destination())
		return 0

	var queues: Array[OrderQueue] = _find_queues(recipients)
	if queues.is_empty():
		return 0

	# Stop needs no path, so it works even when navigation is unavailable.
	if move == null:
		if debug_logging:
			_log_accepted(null, queues)
		for queue: OrderQueue in queues:
			queue.cancel_orders()
		command_accepted.emit(command, queues.size())
		return queues.size()
	if navigation_required and planner == null:
		push_error("CommandDispatcher: this map requires navigation but has no planner; move refused.")
		return 0
	return _order_moves(_place_on_ground(move), queues)


func _is_valid_destination(destination: Vector3) -> bool:
	return destination.is_finite() and ground != null and ground.contains_point(destination)


## The authoritative version of a valid move: the dispatcher's own object.
func _place_on_ground(move: MoveCommand) -> MoveCommand:
	return MoveCommand.new(
		ground.get_surface_point(move.get_destination()), move.get_queue_mode()
	)


## Plans every recipient's leg first, then applies the legs that were accepted. Each recipient
## resolves the click from its own origin, so one click can end in several places. Returns the
## number of recipients that got the order.
func _order_moves(move: MoveCommand, queues: Array[OrderQueue]) -> int:
	var append: bool = move.get_queue_mode() == MoveCommand.QueueMode.APPEND
	var legs: Dictionary[OrderQueue, LegResult] = {}
	for queue: OrderQueue in queues:
		var start: Vector3 = queue.get_last_end_point() if append else queue.mover.entity.global_position
		var leg: LegResult = _plan_leg(start, move.get_destination())
		if leg.is_accepted():
			legs[queue] = leg
	if legs.is_empty():
		return 0

	var accepted: Array[OrderQueue] = []
	accepted.assign(legs.keys())
	var accepted_legs: Array[LegResult] = []
	for queue: OrderQueue in accepted:
		var leg: LegResult = legs[queue]
		accepted_legs.append(leg)
		if append:
			queue.append_order(move, leg.get_path())
		else:
			queue.replace_orders(move, leg.get_path())
	if debug_logging:
		_log_accepted(move, accepted)
	command_accepted.emit(move, accepted.size())
	var marker_leg: LegResult = MovePlanner.pick_nearest_effective(accepted_legs)
	move_accepted.emit(move, marker_leg.get_effective_point())
	return accepted.size()


## The leg for one recipient. Without a planner: one straight segment on the ground, which is
## only correct in a scene with no obstacles.
func _plan_leg(start: Vector3, destination: Vector3) -> LegResult:
	var leg: LegResult
	if planner == null:
		var direct := PackedVector3Array()
		direct = MovePlanner.append_distinct(direct, ground.get_surface_point(start))
		direct = MovePlanner.append_distinct(direct, ground.get_surface_point(destination))
		leg = LegResult.exact(start, destination, direct, 0)
	else:
		leg = planner.plan(start, destination)
	if debug_logging:
		_log(leg.describe())
	return leg


## Each queue once, even if an entity is listed twice. The loop variable is a
## Variant because a typed one cannot hold an entity that was already freed.
func _find_queues(recipients: Array[Node3D]) -> Array[OrderQueue]:
	var found: Dictionary[OrderQueue, bool] = {}
	for recipient: Variant in recipients:
		if not is_instance_valid(recipient) or (recipient as Node3D).is_queued_for_deletion():
			continue
		var queue: OrderQueue = OrderQueue.find_for(recipient as Node3D)
		if queue != null:
			found[queue] = true
	return found.keys()


func _log_accepted(move: MoveCommand, queues: Array[OrderQueue]) -> void:
	var action: String = "Stop"
	if move != null:
		action = "Move / %s" % MoveCommand.QueueMode.find_key(move.get_queue_mode()).capitalize()
	var names: PackedStringArray = []
	for queue: OrderQueue in queues:
		names.append(queue.mover.entity.name)
	_log("%s / %d recipients [%s]" % [action, queues.size(), ", ".join(names)])


func _log(message: String) -> void:
	print("[Command] ", message)
