class_name OrderQueue
extends Node
## Component that holds the orders of one entity: the active one and those waiting.
##
## Add it as a direct child of the entity. It is the only owner of the orders;
## everything else reads copies of the list. The orders themselves are read-only
## MoveCommands shared with other recipients, while the progress (which one is active)
## is private to this queue.
##
## Only CommandDispatcher should give orders: the queue does not check destinations.
##
## Orders finish only when the Mover arrives, which happens at most once per frame.
## So a long run of zero-distance orders takes one frame each and never recurses.

## The active or pending orders changed, for any reason. The new state is already
## in place, so listeners may read it or submit new commands.
signal orders_changed
## An order was carried out to the end. Not emitted for cancelled or replaced orders.
signal order_completed(order: MoveCommand)

@export var mover: Mover

@export_group("Debug")
## Print order progress to the Output panel. Set it in unit.tscn for all units.
@export var debug_logging: bool = false

## The first order is the active one.
var _orders: Array[MoveCommand] = []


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


## Drops all orders and starts this one now.
func replace_orders(order: MoveCommand) -> void:
	_orders = [order]
	_start_active_order()
	orders_changed.emit()


## Adds an order at the end. It starts now if the queue is idle.
func append_order(order: MoveCommand) -> void:
	_orders.append(order)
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
	return null if is_idle() else _orders[0]


## The orders after the active one. The array is a copy; the orders are read-only.
func get_pending_orders() -> Array[MoveCommand]:
	return _orders.slice(1)


## Active and pending orders together.
func get_order_count() -> int:
	return _orders.size()


func _start_active_order() -> void:
	mover.move_to(_orders[0].get_destination())
	if debug_logging:
		_log("started movement to %s" % _orders[0].get_destination())


## Cancelling or replacing stops the old movement first, so an arrival always
## belongs to the active order.
func _on_mover_arrived() -> void:
	if is_idle():
		return
	var completed: MoveCommand = _orders.pop_front()
	if debug_logging:
		_log("completed waypoint, %d left" % _orders.size())
	if not is_idle():
		_start_active_order()
	elif debug_logging:
		_log("became idle")
	# Only now, with the next order running: a listener may change the orders again.
	order_completed.emit(completed)
	orders_changed.emit()


func _log(message: String) -> void:
	print("[OrderQueue] %s %s" % [mover.entity.name, message])
