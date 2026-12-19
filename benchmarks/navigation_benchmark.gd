extends "res://tests/test_base.gd"
## Navigation benchmark (M04.5): the real lab, dispatcher, planner, units and routes with 10 to 200
## order recipients. Opt-in: nothing in the game or in the quick tests loads this file.
##
##   <godot console exe> --headless --path . --script res://benchmarks/navigation_benchmark.gd -- correctness
##   <godot console exe> --headless --path . --script res://benchmarks/navigation_benchmark.gd -- timing
##   <godot console exe> --path . --script res://benchmarks/navigation_benchmark.gd -- overlay
##   <godot console exe> --path . --script res://benchmarks/navigation_benchmark.gd -- frames
##   <godot console exe> --path . --script res://benchmarks/navigation_benchmark.gd -- looks counts=50
##   <godot console exe> --path . --script res://benchmarks/navigation_benchmark.gd -- looks counts=200
##
## Options after the section: counts=10,50 (default 10,50,100,200) and out=<folder> for the raw CSV
## (default user://navigation_benchmark, outside the project). Run timed sections alone: anything
## else running at the same time changes them. `correctness` has no timings, so it may run in
## parallel with other processes. Exit code 1 means a failed check, never a slow result.
##
## Times are milliseconds. p50 and p95 are nearest-rank percentiles of the listed samples.
## What the numbers mean and the last results: docs/NAVIGATION_BENCHMARK.md.

const Stress = preload("res://tests/navigation_stress.gd")
const LAB_PATH: String = "res://scenes/navigation_lab.tscn"
const SYNC_FRAMES: int = 300
const WARM_RUNS: int = 5
const RUNS: int = 30
const WARM_FRAMES: int = 120
const FRAMES: int = 600
## Simulated seconds per timed step: one frame at 60 Hz.
const FRAME_STEP: float = 1.0 / 60.0
const WINDOW: Vector2i = Vector2i(1920, 1080)
## Ten destinations for everyone (shared routes). Divergent routes use each unit's own ten slots.
const LONG_ROUTE: Array[Vector3] = [
	Vector3(22, 0, 0), Vector3(4, 0, 0), Vector3(18, 0, -3), Vector3(6, 0, 3), Vector3(20, 0, 2),
	Vector3(0, 0, -20), Vector3(22, 0, -10), Vector3(4, 0, 10), Vector3(24, 0, 5), Vector3(-6, 0, -10),
]
## Frames of one look: warm-up, then samples in each of its two halves. Above MANY units a frame with
## routes takes 20 ms or more, so fewer are taken to keep a run near a minute.
const LOOK_FRAMES: Vector2i = Vector2i(120, 300)
const LOOK_FRAMES_MANY: Vector2i = Vector2i(60, 120)
const MANY: int = 100
const LOOKS: Array[StringName] = [&"no overlay", &"passive", &"emphasized", &"changing"]

var _lab: NavigationLab
var _stress: Stress
var _overlay: RouteOverlay
var _section: String = ""
var _counts: Array[int] = [10, 50, 100, 200]
var _out: String = "user://navigation_benchmark"
var _rows: PackedStringArray = []


func _run() -> void:
	for argument: String in OS.get_cmdline_user_args():
		if argument.begins_with("counts="):
			_counts.clear()
			for number: String in argument.trim_prefix("counts=").split(","):
				_counts.append(number.to_int())
		elif argument.begins_with("out="):
			_out = argument.trim_prefix("out=")
		else:
			_section = argument
	if _section not in ["correctness", "timing", "overlay", "frames", "looks"]:
		_check(false, "give a section after --: correctness, timing, overlay, frames or looks")
		return
	for count: int in _counts:
		if count < 1 or count > 200:
			_check(false, "counts must be 1 to 200")
			return
	if _section in ["frames", "looks"] and DisplayServer.get_name() == "headless":
		_check(false, "frames and looks need a window: run them without --headless")
		return

	if DisplayServer.get_name() != "headless":
		# Real key presses and focus changes must not reach the measured scene.
		root.unfocusable = true
		root.size = WINDOW
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		Engine.max_fps = 0
	await _open_lab()
	_print_environment()
	match _section:
		"correctness":
			_run_correctness()
		"timing":
			_time_startup()
			for count: int in _counts:
				_time_orders(count)
				_time_movement(count)
		"overlay":
			for count: int in _counts:
				_time_overlay(count, true)
				_time_overlay(count, false)
		"frames":
			await _measure_frames()
		"looks":
			RenderingServer.viewport_set_measure_render_time(root.get_viewport_rid(), true)
			_time_head()
			for count: int in _counts:
				for shared: bool in [true, false]:
					await _measure_looks(count, shared, false)
					await _measure_looks(count, shared, true)
	_save()


# --- Correctness: every case at every count, with the checks of tests/navigation_stress.gd ---

func _run_correctness() -> void:
	_head("case,units,orders,accepted,adjusted,rejected,queries,searches,candidate_lists,completed,"
		+ "cancelled,idle_final,wrong_ends,stalled,max_step_error_m,min_clearance_m,too_close,detour_ratio,steps,step_cap,problems")
	for count: int in _counts:
		for name: StringName in Stress.CASES:
			var t: Stress.Trial = _stress.run_case(name, count)
			_check(t.problems.is_empty(), "%s, %d units: %s" % [name, count, t.problems.slice(0, 5)])
			_row([name, count, t.orders, t.accepted, t.adjusted, t.rejected, t.queries, t.searches, t.builds,
				t.completed, t.cancelled, t.idle_final, t.wrong_endpoints, t.stalled, "%.4f" % t.max_error,
				"%.3f" % t.min_clearance if is_finite(t.min_clearance) else "N/A", t.violations,
				"%.2f" % t.detour_ratio if t.detour_ratio > 0.0 else "N/A", t.steps, t.step_cap, t.problems.size()])


# --- Timing: synchronous code sections, no frame in between ---

func _time_startup() -> void:
	_time_head()
	var footprints: Array[NavigationFootprint] = NavigationLabLayout.get_footprints()
	var times: PackedFloat64Array = []
	for run: int in WARM_RUNS + RUNS:
		var from: int = Time.get_ticks_usec()
		var mesh: NavigationMesh = NavigationBuilder.bake(_lab.ground, _lab.region, footprints)
		_keep(times, from, run >= WARM_RUNS)
		_check(mesh != null, "the bake works")
	_time_row(0, "startup", "bake", times)


## Orders: from the click's submit() to the last queue updated, marker included. Nothing is selected.
func _time_orders(count: int) -> void:
	var west: PackedVector3Array = Stress.slots(&"west", count)
	var north: PackedVector3Array = Stress.slots(&"north", count)
	_time_clicks(count, "B open", Stress.slots(&"open", count), [Stress.OPEN_TARGET])
	_time_clicks(count, "C wall", west, [Stress.BEHIND_WALL])
	_time_clicks(count, "D shed", west, [Stress.SHED_CLICK])
	_time_clicks(count, "D courtyard", west, [Stress.COURTYARD_CLICK])
	_time_clicks(count, "D outside", west, [Stress.OUTSIDE_CLICK])
	_time_clicks(count, "E route (1 + 4 Shift)", west, Stress.ROUTE, true)
	var burst: Array[Vector3] = []
	for click: int in 10:
		burst.append(Stress.EAST_SIDE if click % 2 == 0 else Stress.WEST_SIDE)
	_time_clicks(count, "F burst (10 + X)", west, burst, false, true)
	_time_clicks(count, "G wide gate", north, [Stress.WIDE_GATE_TARGET])
	_time_clicks(count, "G narrow gate", north, [Stress.NARROW_GATE_TARGET])
	_time_parts(count, west)


func _time_clicks(
	count: int, scenario: String, starts: PackedVector3Array, clicks: Array[Vector3],
	append: bool = false, stop_after: bool = false
) -> void:
	_check(_stress.spawn(starts, false) == "", "%s: %d units are spawned" % [scenario, count])
	var whole: PackedFloat64Array = []
	var single: PackedFloat64Array = []
	var accepted: int = 0
	var queries: int = 0
	for run: int in WARM_RUNS + RUNS:
		_stress.reset(starts)
		# A new point each run (1 mm apart), or the planner's list for the last click would be reused.
		var commands: Array[MoveCommand] = []
		for index: int in clicks.size():
			commands.append(MoveCommand.new(clicks[index] + Vector3(0.001 * run, 0, 0),
				Stress.APPEND if append and index > 0 else Stress.REPLACE))
		var stop := StopCommand.new()
		var parts: PackedFloat64Array = []
		var queries_before: int = _lab.planner.get_query_count()
		var taken: int = 0
		var started: int = Time.get_ticks_usec()
		for command: MoveCommand in commands:
			var from: int = Time.get_ticks_usec()
			taken += _lab.commands.submit(command, _stress.units)
			parts.append((Time.get_ticks_usec() - from) / 1000.0)
		if stop_after:
			_lab.commands.submit(stop, _stress.units)
		_keep(whole, started, run >= WARM_RUNS)
		if run >= WARM_RUNS:
			single.append_array(parts)
			queries = _lab.planner.get_query_count() - queries_before
			accepted = taken
	var failed: int = count * clicks.size() - accepted
	_check(failed == (count if scenario == "D outside" else 0), "%s: %d refused" % [scenario, failed])
	_time_row(count, scenario, "orders", whole, queries, accepted, failed)
	if clicks.size() > 1:
		_time_row(count, scenario, "one click of it", single, int(queries / float(clicks.size())), count, 0)


## Where the time of "C wall" and "D courtyard" goes: the planner alone, and inside it the readiness
## check and the raw server query. Each sample covers the whole group.
func _time_parts(count: int, starts: PackedVector3Array) -> void:
	var map: RID = _lab.provider.get_map()
	for target: Vector3 in [Stress.BEHIND_WALL, Stress.COURTYARD_CLICK]:
		var scenario: String = "C wall" if target == Stress.BEHIND_WALL else "D courtyard"
		var plan: PackedFloat64Array = []
		var ready: PackedFloat64Array = []
		var raw: PackedFloat64Array = []
		var queries: int = 0
		for run: int in WARM_RUNS + RUNS:
			var before: int = _lab.planner.get_query_count()
			var from: int = Time.get_ticks_usec()
			for start: Vector3 in starts:
				_lab.planner.plan(start, target)
			_keep(plan, from, run >= WARM_RUNS)
			queries = _lab.planner.get_query_count() - before
			from = Time.get_ticks_usec()
			for start: Vector3 in starts:
				_lab.provider.is_ready()
			_keep(ready, from, run >= WARM_RUNS)
			from = Time.get_ticks_usec()
			for start: Vector3 in starts:
				NavigationServer3D.map_get_path(map, start, target, true, 1)
			_keep(raw, from, run >= WARM_RUNS)
		_time_row(count, scenario, "part: planner only", plan, queries, count, 0)
		_time_row(count, scenario, "part: readiness checks", ready)
		_time_row(count, scenario, "part: 1 raw query per unit", raw, count)
	var projection: PackedFloat64Array = []
	for run: int in WARM_RUNS + RUNS:
		var from: int = Time.get_ticks_usec()
		WalkableProjection.build_candidates(_lab.region.navigation_mesh, Transform3D.IDENTITY,
			Vector2(Stress.COURTYARD_CLICK.x, Stress.COURTYARD_CLICK.z))
		_keep(projection, from, run >= WARM_RUNS)
	_time_row(count, "D courtyard", "part: candidate list, once per click", projection)


## Walking: one sample is one 60 Hz step of the whole group at x1.
func _time_movement(count: int) -> void:
	_check(_stress.spawn_field(&"open", count, false) == "", "%d units are spawned" % count)
	_stress.move(Stress.OPEN_TARGET)
	var queries: int = _lab.planner.get_query_count()
	var straight: PackedFloat64Array = []
	for step: int in WARM_FRAMES + FRAMES:
		var from: int = Time.get_ticks_usec()
		_stress.advance_all(FRAME_STEP)
		_keep(straight, from, step >= WARM_FRAMES)
	_check(_stress.idle_count() == 0, "everyone walks during the whole sample")
	_time_row(count, "B open", "walking, 1 step", straight, _lab.planner.get_query_count() - queries, count, 0)

	# A whole five-destination walk. Steps are sorted afterwards: with everyone walking and nothing
	# passed, with a corner or an arrival somewhere, and the tail in which some units are idle.
	_check(_stress.spawn_field(&"west", count, false) == "", "%d units are spawned" % count)
	for index: int in Stress.ROUTE.size():
		_stress.move(Stress.ROUTE[index], Stress.REPLACE if index == 0 else Stress.APPEND)
	queries = _lab.planner.get_query_count()
	var plain: PackedFloat64Array = []
	var events: PackedFloat64Array = []
	var tail: PackedFloat64Array = []
	var ahead: int = _points_ahead()
	for step: int in 12000: # 200 s of walking: far more than the route needs
		var idle: int = _stress.idle_count()
		if idle == count:
			break
		var from: int = Time.get_ticks_usec()
		_stress.advance_all(FRAME_STEP)
		var spent: float = (Time.get_ticks_usec() - from) / 1000.0
		var now: int = _points_ahead()
		if now != ahead:
			events.append(spent)
		elif idle > 0:
			tail.append(spent)
		else:
			plain.append(spent)
		ahead = now
	_check(_stress.idle_count() == count, "the whole group finishes the route")
	queries = _lab.planner.get_query_count() - queries
	_check(queries == 0, "walking asks for no path")
	_time_row(count, "E route", "walking, plain step", plain, queries, count, 0)
	_time_row(count, "E route", "walking, step with a corner or arrival", events, queries, count, 0)
	if not tail.is_empty():
		_time_row(count, "E route", "walking, tail (some idle)", tail, queries, count, 0)


func _points_ahead() -> int:
	var total: int = 0
	for queue: OrderQueue in _stress.queues:
		for route: PackedVector3Array in queue.get_remaining_routes():
			total += route.size()
	return total


# --- Route overlay: its own CPU work, called directly ---

func _time_overlay(count: int, shared: bool) -> void:
	var scenario: String = "10 destinations, %s" % ("shared" if shared else "divergent")
	if _rows.is_empty():
		_time_head()
	_prepare_routes(count, shared)
	var queries: int = _lab.planner.get_query_count()
	var rebuild: PackedFloat64Array = []
	var layouts: int = _overlay.get_layout_count()
	for run: int in WARM_RUNS + RUNS:
		_select_all() # asks for a new layout; the layout itself happens in _process()
		var from: int = Time.get_ticks_usec()
		_overlay._process(0.0)
		_keep(rebuild, from, run >= WARM_RUNS)
	_check(_overlay.get_layout_count() - layouts == WARM_RUNS + RUNS, "one layout per sample")
	var steady: PackedFloat64Array = []
	for frame: int in WARM_FRAMES + FRAMES:
		var from: int = Time.get_ticks_usec()
		_overlay._process(0.0)
		_keep(steady, from, frame >= WARM_FRAMES)
	_key_event(KEY_SHIFT, true)
	var changing: PackedFloat64Array = []
	for frame: int in WARM_FRAMES + FRAMES: # too short a delta to reach the end of the change
		var from: int = Time.get_ticks_usec()
		_overlay._process(_overlay.transition_duration / (WARM_FRAMES + FRAMES + 1))
		_keep(changing, from, frame >= WARM_FRAMES)
	_check(_overlay.get_emphasis() > 0.9 and _overlay.get_emphasis() < 1.0, "changing during the whole sample")
	_key_event(KEY_SHIFT, false)
	_overlay._process(10.0)
	_check(_overlay.get_layout_count() - layouts == WARM_RUNS + RUNS, "steady frames and Shift lay nothing out")
	queries = _lab.planner.get_query_count() - queries
	_check(queries == 0, "the overlay asks for no path")
	var pieces: String = " (%d pieces, %d marks)" % [_overlay.get_leg_count(), _overlay.get_waypoints().size()]
	_time_row(count, scenario, "rebuild" + pieces, rebuild, queries, count, 0)
	_time_row(count, scenario, "steady frame", steady, queries, count, 0)
	_time_row(count, scenario, "steady frame, look changing", changing, queries, count, 0)


## `count` selected units with ten accepted orders each, standing on their starts.
func _prepare_routes(count: int, shared: bool) -> void:
	_selection.clear_selection()
	_check(_stress.spawn_field(&"west", count, false) == "", "%d units are spawned" % count)
	_give_routes(shared)
	_select_all()


func _give_routes(shared: bool) -> void:
	if shared:
		for index: int in LONG_ROUTE.size():
			_stress.move(LONG_ROUTE[index], Stress.REPLACE if index == 0 else Stress.APPEND)
	else:
		var west: PackedVector3Array = Stress.slots(&"west", 231)
		var north: PackedVector3Array = Stress.slots(&"north", 200)
		for unit: int in _stress.units.size():
			for index: int in LONG_ROUTE.size():
				var pool: PackedVector3Array = west if index % 2 == 0 else north
				var target: Vector3 = pool[(unit * 7 + index * 53 + 1) % pool.size()]
				_lab.commands.submit(MoveCommand.new(target,
					Stress.REPLACE if index == 0 else Stress.APPEND), [_stress.units[unit]])
	for queue: OrderQueue in _stress.queues:
		if queue.get_order_count() != LONG_ROUTE.size():
			_check(false, "every unit has ten orders")
	_stress.clear_markers()


func _select_all() -> void:
	var found: Array[Selectable] = []
	for unit: Node3D in _stress.units:
		found.append(unit.get_node("Selectable") as Selectable)
	_selection.clear_selection()
	_selection.replace_selection(found)


# --- Frames: real windowed frames, no vsync, no frame cap ---

func _measure_frames() -> void:
	RenderingServer.viewport_set_measure_render_time(root.get_viewport_rid(), true)
	_time_head()
	await _sample_frames(0, "no units", "whole frame")
	for count: int in _counts:
		# The engine moves these units, in Mover._process(), with the real frame time.
		_check(_stress.spawn_field(&"west", count, false) == "", "%d units are spawned" % count)
		await _sample_frames(count, "A idle", "whole frame")
		_check(_stress.spawn_field(&"open", count, false) == "", "%d units are spawned" % count)
		_stress.move(Stress.OPEN_TARGET)
		await _sample_frames(count, "B open, walking", "whole frame")
		_check(_stress.idle_count() == 0, "everyone walks during the whole sample")
		await _measure_click_frames(count)
	await _right_click_once()


## The frame in which a selected group gets its order behind the wall, routes included.
func _measure_click_frames(count: int) -> void:
	var starts: PackedVector3Array = Stress.slots(&"west", count)
	_check(_stress.spawn(starts, false) == "", "%d units are spawned" % count)
	_select_all()
	var times: PackedFloat64Array = []
	for run: int in WARM_RUNS + RUNS:
		_stress.reset(starts)
		for frame: int in 3:
			await process_frame
		var from: int = Time.get_ticks_usec()
		_stress.move(Stress.BEHIND_WALL)
		await process_frame
		_keep(times, from, run >= WARM_RUNS)
	_time_row(count, "C wall, selected", "the frame with the click", times, count, count, 0)
	_selection.clear_selection()


## The same world with each look. Every look gets two halves, in opposite order, so a slow drift of
## the machine cannot favour one of them. Walking: units are stepped by hand, 1/60 s a frame, so
## frame N shows the same world for every look. Frozen: units have orders but stand still, so
## nothing is laid out again and only the drawing is left.
func _measure_looks(count: int, shared: bool, walking: bool) -> void:
	var starts: PackedVector3Array = Stress.slots(&"west", count)
	_prepare_routes(count, shared)
	var samples: Dictionary[StringName, Array] = {}
	for look: StringName in LOOKS:
		samples[look] = [PackedFloat64Array(), PackedFloat64Array(), PackedFloat64Array(), 0]
	var order: Array[StringName] = LOOKS.duplicate()
	for half: int in 2:
		for look: StringName in order:
			_stress.reset(starts)
			_give_routes(shared)
			await _sample_look(look, samples[look], walking)
		order.reverse()
	var scenario: String = "10 destinations, %s, %s" % [
		"shared" if shared else "divergent", "walking" if walking else "frozen"]
	for look: StringName in LOOKS:
		var taken: Array = samples[look]
		_time_row(count, scenario, "%s: whole frame" % look, taken[0], 0, count, 0)
		_time_row(count, scenario, "%s: GPU" % look, taken[1])
		_time_row(count, scenario, "%s: render CPU" % look, taken[2])
		print("    %s: %d layouts in the sampled frames" % [look, taken[3]])
	_selection.clear_selection()


func _sample_look(look: StringName, into: Array, walking: bool) -> void:
	var parent: Node = _overlay.get_parent()
	if look == &"no overlay":
		parent.remove_child(_overlay)
	var viewport: RID = root.get_viewport_rid()
	var queries: int = _lab.planner.get_query_count()
	var layouts: int = 0
	var shift: bool = look in [&"emphasized", &"changing"]
	_hold_shift(shift)
	var last: int = 0
	var frames: Vector2i = LOOK_FRAMES if _stress.units.size() <= MANY else LOOK_FRAMES_MANY
	for frame: int in frames.x + frames.y:
		if look == &"changing" and _overlay.get_emphasis() == float(shift):
			shift = not shift
			_hold_shift(shift)
		if walking:
			_stress.advance_all(FRAME_STEP)
		for queue: OrderQueue in _stress.queues:
			queue.mover.set_process(false) # a new order turns it on again
		await process_frame
		var now: int = Time.get_ticks_usec()
		if frame == frames.x:
			layouts = _overlay.get_layout_count()
		if frame >= frames.x:
			into[0].append((now - last) / 1000.0)
			into[1].append(RenderingServer.viewport_get_measured_render_time_gpu(viewport))
			into[2].append(RenderingServer.viewport_get_measured_render_time_cpu(viewport)
				+ RenderingServer.get_frame_setup_time_cpu())
		last = now
	into[3] += _overlay.get_layout_count() - layouts
	_check(_stress.idle_count() == 0, "everyone walks during the whole sample")
	_check(_lab.planner.get_query_count() == queries, "%s: no path is asked for" % look)
	if look == &"emphasized":
		_check(_overlay.get_emphasis() == 1.0, "the look stayed emphasized")
		_make_out() # a picture of what was measured
		root.get_texture().get_image().save_png("%s/looks_%d_units.png" % [_out, _stress.units.size()])
	if look == &"no overlay":
		parent.add_child(_overlay)
	_hold_shift(false)
	_overlay._process(10.0)


## Shift for the overlay only. Its input is off otherwise, so the real mouse cannot change the look.
func _hold_shift(held: bool) -> void:
	if not _overlay.is_inside_tree():
		return
	_overlay.set_process_input(true)
	_key_event(KEY_SHIFT, held)
	_overlay.set_process_input(false)


func _sample_frames(count: int, scenario: String, mode: String) -> void:
	if count == 0:
		_stress.clear()
	var viewport: RID = root.get_viewport_rid()
	var queries: int = _lab.planner.get_query_count()
	var whole: PackedFloat64Array = []
	var gpu: PackedFloat64Array = []
	var last: int = 0
	for frame: int in WARM_FRAMES + FRAMES:
		await process_frame
		var now: int = Time.get_ticks_usec()
		if frame >= WARM_FRAMES:
			whole.append((now - last) / 1000.0)
			gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(viewport))
		last = now
	queries = _lab.planner.get_query_count() - queries
	_check(queries == 0, "%s: frames ask for no path" % scenario)
	_time_row(count, scenario, mode, whole, queries, count, 0)
	_time_row(count, scenario, "GPU", gpu)


## Smoke test: 50 units, a real box drag and a real right click, in the window.
func _right_click_once() -> void:
	_check(_stress.spawn_field(&"west", 50, false) == "", "50 units are spawned")
	await _frame()
	var rect := Rect2(_screen(_stress.units[0].global_position + Vector3.UP), Vector2.ZERO)
	for unit: Node3D in _stress.units:
		rect = rect.expand(_screen(unit.global_position + Vector3.UP))
	_drag(rect.grow(4.0).position, rect.grow(4.0).end)
	await _frame()
	_check(_selection.get_selection_count() == 50, "the box selects 50")
	var from: int = Time.get_ticks_usec()
	_right_click(_screen(Stress.EAST_SIDE))
	var input_time: float = (Time.get_ticks_usec() - from) / 1000.0
	await process_frame
	var frame_time: float = (Time.get_ticks_usec() - from) / 1000.0
	_check(_stress.idle_count() == 0, "one right click moves all 50")
	_time_row(50, "right click through the input", "input handling", PackedFloat64Array([input_time]), 50, 50, 0)
	_time_row(50, "right click through the input", "the frame with the click", PackedFloat64Array([frame_time]), 50, 50, 0)


# --- Plumbing ---

func _open_lab() -> void:
	_lab = (load(LAB_PATH) as PackedScene).instantiate() as NavigationLab
	# The blue navigation mesh is a debugging view; drawing it would be part of every GPU time.
	_lab.show_navigation_debug = false
	_rig = _lab.get_node("Main/CameraRig") as CameraRig
	_rig.zoom_start_distance = _rig.zoom_max_distance
	_rig.edge_pan_enabled = false
	var from: int = Time.get_ticks_usec()
	root.add_child(_lab)
	var loaded: int = Time.get_ticks_usec()
	_main = _lab.main
	_selection = _main.get_node("Selection") as Selection
	_overlay = _main.get_node("RouteOverlay") as RouteOverlay
	_check(await _lab.provider.wait_until_ready(SYNC_FRAMES), "the lab is ready: %s" % _lab.provider.get_problem())
	print("Lab opened once: %.1f ms to enter the tree (bake included), %.1f ms more until the map was usable" % [
		(loaded - from) / 1000.0, (Time.get_ticks_usec() - loaded) / 1000.0])
	await _frame()
	_stress = Stress.new(_lab)
	_stress.clear()


func _print_environment() -> void:
	var headless: bool = DisplayServer.get_name() == "headless"
	var mesh: NavigationMesh = _lab.region.navigation_mesh
	print("Godot %s, %s build, %s" % [Engine.get_version_info()["string"],
		"debug" if OS.is_debug_build() else "release",
		"editor executable" if OS.has_feature("editor") else "export template"])
	print("%s %s, %s" % [OS.get_name(), OS.get_version(), OS.get_processor_name()])
	print("Renderer: %s" % ("none (headless)" if headless else "%s, %s, %s" % [
		RenderingServer.get_video_adapter_name(), RenderingServer.get_current_rendering_method(),
		RenderingServer.get_current_rendering_driver_name()]))
	print("Window %s, logical %s, vsync %s, frame cap %d" % ["none" if headless else str(root.size),
		VIEWPORT_SIZE, "N/A" if headless else str(DisplayServer.window_get_vsync_mode()), Engine.max_fps])
	print("Map: %d polygons, %d vertices, agent radius %.2f m, cell %.2f m; seed %d; move speed x%d" % [
		mesh.get_polygon_count(), mesh.get_vertices().size(), mesh.agent_radius, mesh.cell_size, Stress.SEED,
		int((load("res://resources/debug_settings.tres") as DebugSettings).get_move_speed_multiplier())])
	print("Camera %s" % root.get_camera_3d().global_transform)


func _keep(into: PackedFloat64Array, from: int, wanted: bool) -> void:
	var spent: float = (Time.get_ticks_usec() - from) / 1000.0
	if wanted:
		into.append(spent)


func _time_head() -> void:
	_head("units,scenario,mode,samples,p50_ms,p95_ms,max_ms,queries,accepted,failed")


func _time_row(
	count: int, scenario: String, mode: String, times: PackedFloat64Array,
	queries: int = -1, accepted: int = -1, failed: int = -1
) -> void:
	if times.is_empty():
		_check(false, "%s, %s: no samples" % [scenario, mode])
		return
	var sorted: PackedFloat64Array = times.duplicate()
	sorted.sort()
	var enough: bool = sorted.size() >= RUNS # fewer samples give no honest percentile
	_row([count, scenario, mode, sorted.size(),
		"%.3f" % sorted[ceili(sorted.size() * 0.5) - 1] if enough else "N/A",
		"%.3f" % sorted[ceili(sorted.size() * 0.95) - 1] if enough else "N/A", "%.3f" % sorted[-1],
		queries if queries >= 0 else "N/A", accepted if accepted >= 0 else "N/A", failed if failed >= 0 else "N/A"])


func _head(columns: String) -> void:
	var names: PackedStringArray = columns.split(",")
	_rows.append(columns)
	print("| %s |" % " | ".join(names))
	print("|%s" % "---|".repeat(names.size()))


func _row(values: Array) -> void:
	var cells: PackedStringArray = []
	for value: Variant in values:
		cells.append(str(value))
	print("| %s |" % " | ".join(cells))
	for index: int in cells.size():
		cells[index] = '"%s"' % cells[index] if cells[index].contains(",") else cells[index]
	_rows.append(",".join(cells))


func _make_out() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_out))


func _save() -> void:
	_make_out()
	var mode: String = "headless" if DisplayServer.get_name() == "headless" else "window"
	var path: String = "%s/%s_%s_%s.csv" % [_out, _section, mode, "-".join(PackedStringArray(Array(_counts).map(str)))]
	var file := FileAccess.open(path, FileAccess.WRITE)
	_check(file != null, "the raw results can be saved to %s" % path)
	if file != null:
		for row: String in _rows:
			file.store_line(row)
		print("Raw results: %s" % ProjectSettings.globalize_path(path))
