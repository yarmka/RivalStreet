extends RefCounted
## Deep trace (diagnostic build only): every wrapped function call >= LIMIT_US is written at once, with its call chain.
## Slow frames also get a diagnosis. File: Downloads (or Documents, or user://) / rivalstreet_deep_<time>.txt

const LIMIT_US := 4000
const SLOW_FRAME_US := 40000

static var _f: FileAccess = null
static var _on := false
static var _stack: Array = []      # [name, start_us, children_us]
static var _calls: Dictionary = {} # name -> [self_us, count] in this frame
static var _prev := ""             # what ran in the frame before
static var _frame_t0 := 0
static var _nodes := 0
static var _pipes := 0
static var _flush_t := 0


static func enter(name: String) -> bool:
	if OS.get_thread_caller_id() != OS.get_main_thread_id():
		return false
	if not _on:
		_start()
	_stack.append([name, Time.get_ticks_usec(), 0])
	return true


static func leave(ok: bool) -> void:
	if not ok or _stack.is_empty():
		return
	var e: Array = _stack.pop_back()
	var total: int = Time.get_ticks_usec() - int(e[1])
	var own: int = total - int(e[2])
	if not _stack.is_empty():
		_stack[-1][2] += total
	var c: Array = _calls.get(e[0], [0, 0])
	_calls[e[0]] = [int(c[0]) + own, int(c[1]) + 1]
	if total >= LIMIT_US:
		var chain := PackedStringArray()
		for s in _stack:
			chain.append(s[0])
		_write("SLOW f=%d %s total=%.1fms self=%.1fms | from: %s" % [Engine.get_process_frames(), e[0], total / 1000.0, own / 1000.0, " > ".join(chain) if not chain.is_empty() else "(engine)"])


static func _start() -> void:
	_on = true
	var file := "rivalstreet_deep_%s.txt" % Time.get_datetime_string_from_system().replace(":", "-")
	for dir in [OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS), OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS), "user://"]:
		if String(dir) != "":
			_f = FileAccess.open(String(dir).path_join(file), FileAccess.WRITE)
		if _f != null:
			print("[DeepTrace] writing to ", _f.get_path_absolute())
			break
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null:
		tree.process_frame.connect(_frame)


static func _write(line: String) -> void:
	if _f != null:
		_f.store_line("%.2f %s" % [Time.get_ticks_msec() / 1000.0, line])


static func _pipeline_count() -> int:
	var n := 0.0
	for m in [Performance.PIPELINE_COMPILATIONS_CANVAS, Performance.PIPELINE_COMPILATIONS_MESH, Performance.PIPELINE_COMPILATIONS_SURFACE,
			Performance.PIPELINE_COMPILATIONS_DRAW, Performance.PIPELINE_COMPILATIONS_SPECIALIZATION]:
		n += Performance.get_monitor(m)
	return int(n)


static func _frame() -> void:
	var now := Time.get_ticks_usec()
	var nodes := int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	var pipes := _pipeline_count()
	var rows: Array = []
	var script_us := 0
	for k in _calls:
		rows.append([int(_calls[k][0]), k, int(_calls[k][1])])
		script_us += int(_calls[k][0])
	rows.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	var top := PackedStringArray()
	for r in rows.slice(0, 8):
		top.append("%s %.1fms x%d" % [r[1], r[0] / 1000.0, r[2]])
	var summary := " ; ".join(top)
	var dur := now - _frame_t0
	if _frame_t0 > 0 and dur >= SLOW_FRAME_US:
		var why := "scripts"
		if pipes > _pipes:
			why = "shader/pipeline compile (+%d)" % (pipes - _pipes)
		elif script_us < dur / 2:
			why = "mostly OUTSIDE wrapped scripts (render, physics engine, loading, system)"
		_write("FRAME f=%d %.0fms scripts=%.0fms nodes%+d cause: %s\n    now: %s\n    before: %s" % [Engine.get_process_frames() - 1, dur / 1000.0, script_us / 1000.0, nodes - _nodes, why, summary, _prev])
	_prev = summary
	_calls.clear()
	_frame_t0 = now
	_nodes = nodes
	_pipes = pipes
	if _f != null and now - _flush_t > 1000000:
		_flush_t = now
		_f.flush()
