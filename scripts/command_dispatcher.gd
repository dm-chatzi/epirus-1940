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

## Move destinations must be on this ground. Heights of all paths come from it too.
@export var ground: Ground
## The navigation planner. Leave it empty only in a scene without navigation (the F5 test
## scene): then every move is one straight segment. With a planner, a move is rejected
## whenever the planner cannot find a valid path, so nothing ever cuts through a wall.
@export var planner: MovePlanner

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
	return _order_moves(_place_on_ground(move), queues)


func _is_valid_destination(destination: Vector3) -> bool:
	return destination.is_finite() and ground != null and ground.contains_point(destination)


## The authoritative version of a valid move: the dispatcher's own object.
func _place_on_ground(move: MoveCommand) -> MoveCommand:
	return MoveCommand.new(
		ground.get_surface_point(move.get_destination()), move.get_queue_mode()
	)


## Plans every recipient's leg first, then applies the plans that succeeded. Returns the
## number of recipients that got the order.
func _order_moves(move: MoveCommand, queues: Array[OrderQueue]) -> int:
	var append: bool = move.get_queue_mode() == MoveCommand.QueueMode.APPEND
	var plans: Dictionary[OrderQueue, PackedVector3Array] = {}
	for queue: OrderQueue in queues:
		var start: Vector3 = queue.get_last_end_point() if append else queue.mover.entity.global_position
		var path: PackedVector3Array = _plan_leg(start, move.get_destination())
		if path.is_empty():
			continue
		plans[queue] = path
	if plans.is_empty():
		return 0

	var accepted: Array[OrderQueue] = []
	accepted.assign(plans.keys())
	for queue: OrderQueue in accepted:
		if append:
			queue.append_order(move, plans[queue])
		else:
			queue.replace_orders(move, plans[queue])
	if debug_logging:
		_log_accepted(move, accepted)
	command_accepted.emit(move, accepted.size())
	return accepted.size()


## The path of one leg, or empty if it is rejected. Without a planner: one straight segment
## on the ground, which is only correct in a scene with no obstacles.
func _plan_leg(start: Vector3, destination: Vector3) -> PackedVector3Array:
	if planner == null:
		var direct := PackedVector3Array()
		direct = MovePlanner.append_distinct(direct, ground.get_surface_point(start))
		return MovePlanner.append_distinct(direct, ground.get_surface_point(destination))
	var path: PackedVector3Array = planner.plan(start, destination)
	if path.is_empty() and debug_logging:
		_log("Rejected leg from %s to %s: %s" % [start, destination, planner.get_last_rejection()])
	return path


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
