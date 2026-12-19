class_name OrderQueue
extends Node
## Component that holds the orders of one entity: the active one and those waiting.
##
## Add it as a direct child of the entity. It is the only owner of the orders;
## everything else reads copies of the list. Each order is kept with its planned path:
## the MoveCommand is shared with other recipients and never changes, while the plan and
## the progress (which order is active) belong to this queue alone.
##
## Only CommandDispatcher should give orders: the queue checks nothing. It gives the
## active order's path to the Mover and starts the next one when the Mover arrives.
##
## Orders finish only when the Mover arrives at the end of an order's path, which happens
## at most once per frame. So a long run of zero-distance orders takes one frame each and
## never recurses.

## The active or pending orders changed, for any reason. The new state is already
## in place, so listeners may read it or submit new commands.
signal orders_changed
## An order was carried out to the end. Not emitted for cancelled or replaced orders.
signal order_completed(order: MoveCommand)
## The active order's remaining route got shorter because its unit passed a corner. No order
## was completed or changed: orders_changed and order_completed are not emitted. Routes (the
## overlay) listen to this to refresh what is still ahead.
signal route_advanced


## One accepted order and the path planned for it. Values are given at creation only. It owns its
## path: packed arrays are passed by reference, so the path is copied in and copied out.
class PlannedOrder extends RefCounted:
	var _command: MoveCommand
	var _path: PackedVector3Array

	func _init(command: MoveCommand, path: PackedVector3Array) -> void:
		_command = command
		_path = path.duplicate()

	func get_command() -> MoveCommand:
		return _command

	## The ground points: the start of this leg, the corners, then the end. Never empty.
	## A copy.
	func get_path() -> PackedVector3Array:
		return _path.duplicate()

	func get_end_point() -> Vector3:
		return _path[-1]


@export var mover: Mover

@export_group("Debug")
## Print order progress to the Output panel. Set it in unit.tscn for all units.
@export var debug_logging: bool = false

## The first entry is the active order. Each entry keeps its own plan.
var _orders: Array[PlannedOrder] = []


## The queue of an entity, or null if it cannot take orders.
static func find_for(entity: Node) -> OrderQueue:
	for child: Node in entity.get_children():
		var queue := child as OrderQueue
		if queue != null and queue.mover != null:
			return queue
	return null


func _ready() -> void:
	if mover == null:
		push_error("OrderQueue '%s' has no mover assigned; it cannot take orders." % get_path())
		return
	mover.arrived.connect(_on_mover_arrived)
	mover.corner_passed.connect(_on_mover_corner_passed)


## Drops all orders and starts this one now, along `path` (planned by the dispatcher).
func replace_orders(order: MoveCommand, path: PackedVector3Array) -> void:
	if path.is_empty():
		push_error("OrderQueue '%s' got an order without a path; it is unchanged." % get_path())
		return
	_orders.clear()
	_orders.append(PlannedOrder.new(order, path))
	_start_active_order()
	orders_changed.emit()


## Adds an order at the end, with its own path. It starts now if the queue is idle.
func append_order(order: MoveCommand, path: PackedVector3Array) -> void:
	if path.is_empty():
		push_error("OrderQueue '%s' got an order without a path; it is unchanged." % get_path())
		return
	_orders.append(PlannedOrder.new(order, path))
	if _orders.size() == 1:
		_start_active_order()
	elif debug_logging:
		_log("pending orders: %d" % (_orders.size() - 1))
	orders_changed.emit()


## Drops all orders and stops where it stands. Does nothing when idle.
func cancel_orders() -> void:
	if is_idle():
		return
	_orders.clear()
	mover.stop()
	if debug_logging:
		_log("cancelled all orders")
	orders_changed.emit()


func is_idle() -> bool:
	return _orders.is_empty()


## The order being carried out, or null when idle.
func get_active_order() -> MoveCommand:
	return null if is_idle() else _orders[0].get_command()


## The orders after the active one. The array is a copy; the orders are read-only.
func get_pending_orders() -> Array[MoveCommand]:
	var pending: Array[MoveCommand] = []
	for index: int in range(1, _orders.size()):
		pending.append(_orders[index].get_command())
	return pending


## Active and pending orders together.
func get_order_count() -> int:
	return _orders.size()


## The planned path of every order, active first. Copies; read-only.
func get_planned_paths() -> Array[PackedVector3Array]:
	var paths: Array[PackedVector3Array] = []
	for order: PlannedOrder in _orders:
		paths.append(order.get_path())
	return paths


## The route still to walk, one polyline per order, active first. The active one starts where
## the unit stands now (Mover.get_remaining_path()); each pending one is its planned path. Empty
## when idle. Copies; read-only. Built on demand, never per frame.
func get_remaining_routes() -> Array[PackedVector3Array]:
	var routes: Array[PackedVector3Array] = []
	if is_idle():
		return routes
	routes.append(mover.get_remaining_path())
	for index: int in range(1, _orders.size()):
		routes.append(_orders[index].get_path())
	return routes


## Where the last accepted order ends: where an APPEND has to start. Idle: where the
## entity stands now.
func get_last_end_point() -> Vector3:
	if is_idle():
		return mover.entity.global_position
	return _orders[-1].get_end_point()


func _start_active_order() -> void:
	var order: PlannedOrder = _orders[0]
	mover.follow(order.get_path())
	if debug_logging:
		_log("started %d points, ending at %s" % [order.get_path().size(), order.get_end_point()])


## The Mover stops before it sends this signal, so a stale path is never walked again.
## The next order starts before the listeners run, so they may change the orders.
func _on_mover_arrived() -> void:
	if is_idle():
		return
	var completed: PlannedOrder = _orders.pop_front()
	if debug_logging:
		_log("completed waypoint, %d left" % _orders.size())
	if not is_idle():
		_start_active_order()
	elif debug_logging:
		_log("became idle")
	# Only now, with the next order running: a listener may change the orders again.
	order_completed.emit(completed.get_command())
	orders_changed.emit()


## A corner is passed, not an order: only the route changed.
func _on_mover_corner_passed() -> void:
	route_advanced.emit()


func _log(message: String) -> void:
	print("[OrderQueue] %s %s" % [mover.entity.name, message])
