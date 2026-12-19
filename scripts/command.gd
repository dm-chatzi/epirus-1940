@abstract
class_name Command
extends RefCounted
## What someone (the player, later the AI) wants some entities to do.
##
## Commands are plain data and know nothing about who sent them or how. They are
## read-only: values are given to the constructor and read through methods, so one
## object can safely be shared by all its recipients and by listeners. Progress is
## kept in each recipient's OrderQueue. Send commands with CommandDispatcher.submit().
##
## New subclasses must follow the same pattern: no public variables. With only a
## method to read a value, assigning to it fails with an error when that line runs.
## GDScript has no private fields, so never touch an underscored one from outside.
