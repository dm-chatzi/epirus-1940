class_name DebugSettings
extends Resource
## Development-only values that gameplay components may read.
##
## resources/debug_settings.tres is one object shared by everything that refers to it:
## Godot loads a resource file once. So there is a single multiplier, units spawned later
## use it too, and nobody has to search for units. The values are not exported, so they
## are never saved: every run starts at normal speed.
##
## In release builds the values cannot change.

## The first one is normal speed.
const MOVE_SPEED_MULTIPLIERS: Array[float] = [1.0, 2.0, 3.0, 5.0]

## The only release-build check; everything else asks is_available().
var _available: bool = OS.is_debug_build()
var _move_speed_index: int = 0


func is_available() -> bool:
	return _available


func get_move_speed_multiplier() -> float:
	return MOVE_SPEED_MULTIPLIERS[_move_speed_index]


## Goes to the next multiplier, and from the last one back to the first.
func cycle_move_speed() -> void:
	if _available:
		_move_speed_index = (_move_speed_index + 1) % MOVE_SPEED_MULTIPLIERS.size()


func is_normal_move_speed() -> bool:
	return _move_speed_index == 0


func reset() -> void:
	_move_speed_index = 0
