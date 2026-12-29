class_name ResourceTrace
extends Node
## Resource trace: finds WHERE every spike comes from and WHERE every node / resource goes. It answers the questions the other monitors cannot:
##   "who created these 800 nodes?"  "who loaded this file again?"  "what is growing and never freed?"  "what happened in THAT 2.7 s frame?"
## How (all in GDScript, debug builds give the full call stacks; release builds fall back to node classes / script names):
##   1) every node that enters / leaves the tree is counted per BIRTH SITE (the GDScript call stack of the add_child that created it:
##      "PoliceCop.gd:85 spawn <- PoliceDirector.gd:240 _new_cop"). A whole instantiated scene counts as ONE site (its children inherit it).
##      Per site: born / still alive / removed, and how the alive count moved over time (growth = a leak suspect).
##   2) every frame is compared with the one before (nodes, objects, resources, RAM, VRAM). A frame that is slow, or that created a burst of
##      nodes / objects / memory, is written as an EVENT with: the sites that created nodes in it, the resources loaded in it (and whether the
##      file was read from DISK or came from the cache), the functions that took 15+ ms (GameMonitor.t0/t1), the engine's script / physics
##      ms, and a guess of the cause. The worst ones are also written to the live log as "[TRACE]".
##   3) ResourceTrace.load_res(path) = load() that records: cached or read from disk, ms, objects and MB it added, who called it. A path read
##      from disk MORE THAN ONCE = a resource that is dropped and loaded again (a freeze + duplicate memory every time).
##      (tools/instrument_loads.py swaps every runtime load( for it; ResourceLoader.load_threaded_* is not covered.)
##   4) ResourceTrace.begin("label") / end(token) = exact deltas of one block of code (nodes, objects, resources, RAM, VRAM, ms).
##   5) orphans (nodes outside the tree that were never freed) are listed per birth site (Node.get_orphan_node_ids).
## report_text() is appended to the performance recording file ("---- تتبع الموارد ----"). Always on in debug builds; a release build turns it on
## with the recording. Cost: one signal call per node added; a call-stack read only for the first node of each added subtree.

const HITCH_MS := 120.0            # a frame at least this long is always an event
const BURST_NODES := 250           # ... or a frame that added this many nodes
const BURST_OBJS := 4000           # ... or this many objects (resources, nodes, everything)
const BURST_RAM_MB := 8.0          # ... or this much RAM
const SLOW_SCOPE_US := 15000       # a GameMonitor scope that took this long in one call is named in the event
const MAX_SITES := 400
const MAX_EVENTS := 150
const WARN_GAP_S := 2.0            # at most one [TRACE] line to the live log every 2 s
const SNAP_EVERY := 30.0           # alive-count snapshots (growth detection)
const SNAP_KEEP := 20
const LOAD_WARN_MS := 50.0
const SCOPE_WARN_MS := 100.0
const BORN_MAX := 90000            # registry size before stale entries are swept

static var enabled: bool = false
static var last_frame: Dictionary = {}       # phases + loads of the frame that just ended (PerfRecord reads it on a hitch)
static var _inst: ResourceTrace = null
static var _connected: bool = false

# ---- loads / scopes (static: usable from anywhere) ----
static var _loads: Dictionary = {}          # path -> {n, disk, ms, max, ram, obj, who}
static var _scopes: Dictionary = {}         # label -> {n, ms, max, nodes, objs, ram, vram}
static var _frame_loads: PackedStringArray = PackedStringArray()
static var _frame_scopes: PackedStringArray = PackedStringArray()
static var _frame_slow: PackedStringArray = PackedStringArray()
static var _frame_disk: int = 0
static var _last_warn_s: float = -999.0
static var pm_on: bool = false              # per-script timers (tools/instrument_scripts.py) count only while this is true = while recording
static var _ps: Dictionary = {}             # script function -> [us, calls, max us]
static var _ps_frame0: int = 0
static var _threaded: Dictionary = {}       # path -> {t0, wait_ms, n}
static var _phys_t0: int = 0
static var _phys_acc: int = 0               # us of physics steps since the last frame start
static var _proc_t0: int = 0
static var _draw_t0: int = 0
static var _draw_us: int = 0                # us the main thread spent inside the draw phase (submit + waiting for the render thread / GPU)
static var _phys_steps: int = 0
static var _phys_end: int = 0               # when the last _physics_process callback finished: the gap to the next callback / _process = the engine's physics STEP (Jolt)
static var _step_acc: int = 0
static var _cur_proc_us: int = 0            # us of the whole _process phase of the last frame (first node -> last node)

const RING := 300                           # the last 300 frames (about 5 s) are kept: what happened BEFORE a hitch
const SLOW_FRAME_MS := 50.0

# ---- node births ----
var _born: Dictionary = {}                  # instance id -> site index
var _site_key: PackedStringArray = PackedStringArray(["(other)"])
var _site_idx: Dictionary = {"(other)": 0}
var _s_born: PackedInt32Array = PackedInt32Array([0])
var _s_alive: PackedInt32Array = PackedInt32Array([0])
var _s_removed: PackedInt32Array = PackedInt32Array([0])
var _root: Node = null                      # the subtree root being added right now (its children inherit its site)
var _root_site: int = 0
var _fr_births: int = 0
var _fr_removed: int = 0
var _fr_sites: Dictionary = {}              # site -> nodes added in this frame

# ---- frame watch ----
var _p_valid: bool = false
var _p_nodes: int = 0
var _p_objs: int = 0
var _p_res: int = 0
var _p_ram: int = 0
var _p_vram: int = 0
var _events: Array = []
var _snaps: Array = []
var _snap_t: float = 0.0
var _t_start: float = 0.0
var _tail: Node = null
var _last_head_us: int = 0
var _r_ms: PackedFloat32Array = PackedFloat32Array()
var _r_proc: PackedFloat32Array = PackedFloat32Array()
var _r_phys: PackedFloat32Array = PackedFloat32Array()
var _r_births: PackedInt32Array = PackedInt32Array()
var _r_note: PackedStringArray = PackedStringArray()
var _r_i: int = 0
var _r_n: int = 0
var _agg_n: int = 0
var _agg_ms: float = 0.0
var _agg_proc: float = 0.0
var _agg_phys: float = 0.0
var _agg_step: float = 0.0
var _slow_n: PackedInt32Array = PackedInt32Array([0, 0, 0, 0])   # frames slower than SLOW_FRAME_MS by phase: script, physics, render/engine, total
var _slow_ms: PackedFloat32Array = PackedFloat32Array([0.0, 0.0, 0.0, 0.0])


class Tail extends Node:
	func _process(_d: float) -> void:
		ResourceTrace._cur_proc_us = Time.get_ticks_usec() - ResourceTrace._proc_t0
	func _physics_process(_d: float) -> void:
		var now: int = Time.get_ticks_usec()
		ResourceTrace._phys_acc += now - ResourceTrace._phys_t0
		ResourceTrace._phys_end = now


# ───────────── install / switch ─────────────

static func install(host: Node) -> void:
	if _inst != null and is_instance_valid(_inst):
		return
	_inst = ResourceTrace.new()
	_inst.name = "ResourceTrace"
	_inst.process_mode = Node.PROCESS_MODE_ALWAYS
	_inst.process_priority = -100000
	_inst.process_physics_priority = -100000   # (a separate property: without it the physics timer measured ~0)
	host.add_child(_inst)
	_inst._tail = Tail.new()   # runs LAST in every frame: first node -> last node = the real time of all _process / _physics_process
	_inst._tail.name = "ResourceTraceTail"
	_inst._tail.process_mode = Node.PROCESS_MODE_ALWAYS
	_inst._tail.process_priority = 100000
	_inst._tail.process_physics_priority = 100000
	RenderingServer.frame_pre_draw.connect(_inst._on_pre_draw)
	RenderingServer.frame_post_draw.connect(_inst._on_post_draw)
	host.add_child(_inst._tail)
	for i in RING:
		_inst._r_ms.append(0.0)
		_inst._r_proc.append(0.0)
		_inst._r_phys.append(0.0)
		_inst._r_births.append(0)
		_inst._r_note.append("")
	set_enabled(false)   # perf: off until a recording starts (PerfRecord turns it on); it walked every added node even in debug play


static func set_enabled(on: bool) -> void:
	enabled = on
	if _inst == null or not is_instance_valid(_inst) or not _inst.is_inside_tree():
		return
	var t: SceneTree = _inst.get_tree()
	if on and not _connected:
		t.node_added.connect(_inst._on_added)
		t.node_removed.connect(_inst._on_removed)
		_connected = true
		_inst._t_start = float(Time.get_ticks_msec()) / 1000.0
	elif not on and _connected:
		t.node_added.disconnect(_inst._on_added)
		t.node_removed.disconnect(_inst._on_removed)
		_connected = false


## A new measuring window (the recording starts): events, loads, scopes and born / removed counters restart; the alive counts stay true.
static func reset() -> void:
	_loads.clear()
	_scopes.clear()
	_ps.clear()
	_threaded.clear()
	_ps_frame0 = Engine.get_process_frames()
	if _inst == null or not is_instance_valid(_inst):
		return
	_inst._events.clear()
	_inst._snaps.clear()
	_inst._snap_t = 0.0
	_inst._t_start = float(Time.get_ticks_msec()) / 1000.0
	for i in _inst._s_born.size():
		_inst._s_born[i] = 0
		_inst._s_removed[i] = 0
	_inst._agg_n = 0
	_inst._agg_ms = 0.0
	_inst._agg_proc = 0.0
	_inst._agg_phys = 0.0
	_inst._agg_step = 0.0
	for i in 4:
		_inst._slow_n[i] = 0
		_inst._slow_ms[i] = 0.0
	_inst._take_snap()


# ───────────── loads ─────────────

## load() that records itself. Same result as load(path).
static func load_res(path: String, who: String = "") -> Resource:
	# حماية: ملف لسه يتحمّل بالخلفية (load_threaded_request) -> ناخذه من نفس الطلب بدل load() ثاني لنفس الملف
	# (تحميلين لنفس الملف في نفس الوقت = سبب معروف لكراش/تعليق في Godot 4، شوف godot#84012 و godot#111202)
	if OS.get_thread_caller_id() == OS.get_main_thread_id() and not ResourceLoader.has_cached(path):
		var st := ResourceLoader.load_threaded_get_status(path)
		if st == ResourceLoader.THREAD_LOAD_IN_PROGRESS or st == ResourceLoader.THREAD_LOAD_LOADED:
			var r0: Resource = ResourceLoader.load_threaded_get(path)
			if r0 != null:
				return r0
	if not enabled or OS.get_thread_caller_id() != OS.get_main_thread_id():
		return load(path)
	var cached: bool = ResourceLoader.has_cached(path)
	var ram0: int = OS.get_static_memory_usage()
	var obj0: int = int(Performance.get_monitor(Performance.OBJECT_COUNT))
	var t0: int = Time.get_ticks_usec()
	var r: Resource = load(path)
	var ms: float = float(Time.get_ticks_usec() - t0) / 1000.0
	var dram: float = float(OS.get_static_memory_usage() - ram0) / 1048576.0
	var dobj: int = int(Performance.get_monitor(Performance.OBJECT_COUNT)) - obj0
	if who == "":
		who = _caller()
	var e: Dictionary = _loads.get(path, {"n": 0, "disk": 0, "ms": 0.0, "max": 0.0, "ram": 0.0, "obj": 0, "who": who})
	e["n"] = int(e["n"]) + 1
	if not cached:
		e["disk"] = int(e["disk"]) + 1
		e["ms"] = float(e["ms"]) + ms
		e["ram"] = float(e["ram"]) + dram
		e["obj"] = int(e["obj"]) + dobj
		_frame_disk += 1
	if ms > float(e["max"]):
		e["max"] = ms
	_loads[path] = e
	if _frame_loads.size() < 8 and (not cached or ms >= 5.0):
		_frame_loads.append("%s%s %.0fms +%.1fMB (%s)" % [path.get_file(), "" if cached else " [قرص]", ms, dram, who])
	if not cached and (ms >= LOAD_WARN_MS or dram >= 8.0):
		_warn_live("LOAD %s: %.0f ms, +%.1f MB, +%d objects, from disk%s | by %s" % [path, ms, dram, dobj, " (AGAIN: read %d times)" % int(e["disk"]) if int(e["disk"]) > 1 else "", who])
	return r


## ResourceLoader.load_threaded_request / _get that record themselves (the time load_threaded_get BLOCKS the main thread is a freeze).
static func threaded_request(path: String, type_hint: String = "", use_sub_threads: bool = false, cache_mode: int = 1) -> int:
	if enabled:
		_threaded[path] = {"t0": Time.get_ticks_usec(), "wait": 0.0, "n": int(_threaded.get(path, {}).get("n", 0)) + 1, "cached": ResourceLoader.has_cached(path)}
	return ResourceLoader.load_threaded_request(path, type_hint, use_sub_threads, cache_mode as ResourceLoader.CacheMode)


static func threaded_get(path: String) -> Resource:
	if not enabled:
		return ResourceLoader.load_threaded_get(path)
	var t0: int = Time.get_ticks_usec()
	var ram0: int = OS.get_static_memory_usage()
	var r: Resource = ResourceLoader.load_threaded_get(path)
	var wait: float = float(Time.get_ticks_usec() - t0) / 1000.0
	var e: Dictionary = _threaded.get(path, {"t0": t0, "wait": 0.0, "n": 1, "cached": false})
	var total: float = float(Time.get_ticks_usec() - int(e["t0"])) / 1000.0
	e["wait"] = float(e["wait"]) + wait
	e["total"] = total
	e["ram"] = float(OS.get_static_memory_usage() - ram0) / 1048576.0
	_threaded[path] = e
	if wait >= 30.0:
		_frame_loads.append("%s threaded-get BLOCKED %.0fms" % [path.get_file(), wait])
		_warn_live("THREADED-GET %s blocked the main thread %.0f ms (whole load took %.0f ms since the request)" % [path, wait, total])
	return r


## Per-script timers (tools/instrument_scripts.py wraps _process / _physics_process with these two; they count only while recording).
static func pt1(key: StringName, t0: int) -> void:
	var d: int = Time.get_ticks_usec() - t0
	var e: Array = _ps.get(key, [])
	if e.is_empty():
		e = [0, 0, 0]
		_ps[key] = e
	e[0] = int(e[0]) + d
	e[1] = int(e[1]) + 1
	if d > int(e[2]):
		e[2] = d
	if d >= SLOW_SCOPE_US:
		note_slow(String(key), d)


## "File.gd:LINE func" of the first GDScript caller outside this file (debug builds only; "" in release).
static func _caller() -> String:
	if not OS.is_debug_build():
		return ""
	for f in get_stack():
		var src: String = String(f.get("source", ""))
		if src.ends_with("ResourceTrace.gd"):
			continue
		return "%s:%d %s" % [src.get_file(), int(f.get("line", 0)), String(f.get("function", ""))]
	return ""


# ───────────── scopes ─────────────

static func _meter() -> Array:
	return [Time.get_ticks_usec(), int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)), int(Performance.get_monitor(Performance.OBJECT_COUNT)),
			int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)), OS.get_static_memory_usage(), int(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED))]


## var tok := ResourceTrace.begin("police.spawn") ... ResourceTrace.end(tok, "police.spawn")
static func begin() -> Array:
	return _meter() if enabled else []


static func end(token: Array, label: String) -> void:
	if token.is_empty() or not enabled:
		return
	var now: Array = _meter()
	var ms: float = float(int(now[0]) - int(token[0])) / 1000.0
	var e: Dictionary = _scopes.get(label, {"n": 0, "ms": 0.0, "max": 0.0, "nodes": 0, "objs": 0, "ram": 0.0, "vram": 0.0})
	e["n"] = int(e["n"]) + 1
	e["ms"] = float(e["ms"]) + ms
	e["max"] = maxf(float(e["max"]), ms)
	e["nodes"] = maxi(int(e["nodes"]), int(now[1]) - int(token[1]))
	e["objs"] = maxi(int(e["objs"]), int(now[2]) - int(token[2]))
	e["ram"] = maxf(float(e["ram"]), float(int(now[4]) - int(token[4])) / 1048576.0)
	e["vram"] = maxf(float(e["vram"]), float(int(now[5]) - int(token[5])) / 1048576.0)
	_scopes[label] = e
	if _frame_scopes.size() < 8 and (ms >= 5.0 or int(now[1]) - int(token[1]) >= 50):
		_frame_scopes.append("%s %.0fms +%d nodes +%d obj +%.1fMB" % [label, ms, int(now[1]) - int(token[1]), int(now[2]) - int(token[2]), float(int(now[4]) - int(token[4])) / 1048576.0])
	if ms >= SCOPE_WARN_MS:
		_warn_live("SCOPE %s: %.0f ms, +%d nodes, +%d objects, +%.1f MB RAM, +%.1f MB VRAM" % [label, ms, int(now[1]) - int(token[1]), int(now[2]) - int(token[2]),
				float(int(now[4]) - int(token[4])) / 1048576.0, float(int(now[5]) - int(token[5])) / 1048576.0])


## GameMonitor.t1 calls this for any function that took SLOW_SCOPE_US or more in one call.
static func note_slow(scope_name: String, us: int) -> void:
	if enabled and _frame_slow.size() < 6:
		_frame_slow.append("%s %.0fms" % [scope_name, float(us) / 1000.0])


static func _warn_live(msg: String) -> void:
	var now: float = float(Time.get_ticks_msec()) / 1000.0
	if now - _last_warn_s < WARN_GAP_S:
		return
	_last_warn_s = now
	push_warning("[TRACE] " + msg)


# ───────────── node births ─────────────

func _on_added(n: Node) -> void:
	var site: int
	if _root != null and is_instance_valid(_root) and _root.is_ancestor_of(n):
		site = _root_site
	else:
		site = _site_for(n)
		_root = n
		_root_site = site
	_born[n.get_instance_id()] = site
	_s_born[site] += 1
	_s_alive[site] += 1
	_fr_births += 1
	_fr_sites[site] = int(_fr_sites.get(site, 0)) + 1


func _on_removed(n: Node) -> void:
	var id: int = n.get_instance_id()
	var s: int = int(_born.get(id, -1))
	if s < 0:
		return
	_s_alive[s] -= 1
	_s_removed[s] += 1
	_fr_removed += 1
	if n.is_queued_for_deletion():
		_born.erase(id)


func _site_for(n: Node) -> int:
	var key: String = ""
	if OS.is_debug_build():
		var parts: PackedStringArray = PackedStringArray()
		for f in get_stack():
			var src: String = String(f.get("source", ""))
			if src.ends_with("ResourceTrace.gd"):
				continue
			parts.append("%s:%d %s" % [src.get_file(), int(f.get("line", 0)), String(f.get("function", ""))])
			if parts.size() >= 3:
				break
		key = " <- ".join(parts)
	if key == "":
		var sc: Script = n.get_script() as Script
		key = "%s<%s>" % [n.get_class(), sc.resource_path.get_file() if sc != null else String(n.name).rstrip("0123456789@")]
	return _site_id(key)


func _site_id(key: String) -> int:
	if _site_idx.has(key):
		return int(_site_idx[key])
	if _site_key.size() >= MAX_SITES:
		return 0
	var i: int = _site_key.size()
	_site_key.append(key)
	_site_idx[key] = i
	_s_born.append(0)
	_s_alive.append(0)
	_s_removed.append(0)
	return i


# ───────────── the frame watch ─────────────

func _on_pre_draw() -> void:
	_draw_t0 = Time.get_ticks_usec()


func _on_post_draw() -> void:
	_draw_us = Time.get_ticks_usec() - _draw_t0


func _physics_process(_d: float) -> void:
	var now: int = Time.get_ticks_usec()
	if _phys_end > 0:
		_step_acc += now - _phys_end   # the previous step's simulation (Jolt) ran between the last callback and this one
		_phys_end = 0
	_phys_t0 = now
	_phys_steps += 1


func _process(_delta: float) -> void:
	var now_us: int = Time.get_ticks_usec()
	_proc_t0 = now_us
	if _phys_end > 0:
		_step_acc += now_us - _phys_end
		_phys_end = 0
	var step_us: int = _step_acc          # the engine's physics steps (Jolt simulation) of this frame
	_step_acc = 0
	var phys_us: int = _phys_acc          # the _physics_process callbacks of all nodes
	var steps: int = _phys_steps
	_phys_acc = 0
	_phys_steps = 0
	if not enabled:
		return
	pm_on = PerfLogger.recording_active
	var ms: float = float(now_us - _last_head_us) / 1000.0 if _last_head_us > 0 else 16.7   # the real time of the frame that just ended
	var proc_us: int = _cur_proc_us                                                              # ... of which _process of all nodes
	_last_head_us = now_us
	var nodes: int = int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	var objs: int = int(Performance.get_monitor(Performance.OBJECT_COUNT))
	var res: int = int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT))
	var ram: int = OS.get_static_memory_usage()
	var vram: int = int(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED))
	var proc_ms: float = float(proc_us) / 1000.0
	var step_ms: float = float(step_us) / 1000.0
	var phys_ms: float = float(phys_us) / 1000.0 + step_ms   # callbacks of all nodes + the engine step
	var draw_ms: float = float(_draw_us) / 1000.0
	var rest_ms: float = maxf(ms - proc_ms - phys_ms, 0.0)   # render + present / vsync + engine work + freeing nodes
	# the ring: the last RING frames (what happened BEFORE a hitch) + the totals by phase
	var note: String = ""
	if not _frame_slow.is_empty() or _frame_disk > 0:
		note = "; ".join(_frame_slow) + ("; " if not _frame_slow.is_empty() and not _frame_loads.is_empty() else "") + "; ".join(_frame_loads)
	_r_ms[_r_i] = ms
	_r_proc[_r_i] = proc_ms
	_r_phys[_r_i] = phys_ms
	_r_births[_r_i] = _fr_births
	_r_note[_r_i] = note
	last_frame = {"proc": proc_ms, "phys": phys_ms, "rest": rest_ms, "births": _fr_births, "loads": "; ".join(_frame_loads), "scopes": "; ".join(_frame_scopes), "slow": "; ".join(_frame_slow)}
	_r_i = (_r_i + 1) % RING
	_r_n = mini(_r_n + 1, RING)
	_agg_n += 1
	_agg_ms += ms
	_agg_proc += proc_ms
	_agg_phys += phys_ms
	_agg_step += step_ms
	if ms >= SLOW_FRAME_MS:
		var ph: int = 2
		if phys_ms >= proc_ms and phys_ms >= rest_ms:
			ph = 1
		elif proc_ms >= rest_ms:
			ph = 0
		_slow_n[ph] += 1
		_slow_ms[ph] += ms
		_slow_n[3] += 1
		_slow_ms[3] += ms
	if _p_valid:
		var d_ram: float = float(ram - _p_ram) / 1048576.0
		if ms >= HITCH_MS or _fr_births >= BURST_NODES or objs - _p_objs >= BURST_OBJS or d_ram >= BURST_RAM_MB:
			_record(ms, proc_ms, phys_ms, step_ms, rest_ms, draw_ms, steps, nodes - _p_nodes, objs - _p_objs, res - _p_res, d_ram, float(vram - _p_vram) / 1048576.0)
	_pc_step()
	_p_valid = true
	_p_nodes = nodes
	_p_objs = objs
	_p_res = res
	_p_ram = ram
	_p_vram = vram
	_fr_births = 0
	_fr_removed = 0
	_fr_sites.clear()
	_frame_loads.clear()
	_frame_scopes.clear()
	_frame_slow.clear()
	_frame_disk = 0
	_root = null
	var now: float = float(Time.get_ticks_msec()) / 1000.0
	if now - _snap_t >= SNAP_EVERY:
		_snap_t = now
		_take_snap()
		if _born.size() > BORN_MAX:
			_sweep()


## What the 3 s BEFORE this frame looked like (the cause often starts seconds earlier): slow frames, the worst one, the averages by phase,
## nodes born, the notes (slow functions / loads from disk) and the last 12 frame times.
func _pre_text() -> String:
	var n: int = mini(_r_n - 1, 180)
	if n < 5:
		return ""
	var slow33: int = 0
	var slow100: int = 0
	var worst: float = 0.0
	var born: int = 0
	var sp: float = 0.0
	var sph: float = 0.0
	var sms: float = 0.0
	var notes: PackedStringArray = PackedStringArray()
	var seq: PackedStringArray = PackedStringArray()
	for k in range(1, n + 1):   # k = 1 is the frame before the current one (the current one was just written at _r_i - 1)
		var i: int = (_r_i - 1 - k + RING * 2) % RING
		var m: float = _r_ms[i]
		sms += m
		sp += _r_proc[i]
		sph += _r_phys[i]
		born += _r_births[i]
		worst = maxf(worst, m)
		if m > 33.4:
			slow33 += 1
		if m > 100.0:
			slow100 += 1
		if _r_note[i] != "" and notes.size() < 4 and not notes.has(_r_note[i]):
			notes.append(_r_note[i])
		if k <= 12:
			seq.insert(0, "%.0f" % m)
	return "قبلها (%d إطار ≈ %.1f s): أبطأ من 33ms: %d، أبطأ من 100ms: %d، الأسوأ %.0f ms | متوسط الإطار %.1f ms (سكربتات %.1f + فيزياء %.1f + رندر/محرك %.1f) | عقد وُلدت %d | %s| آخر 12 إطار: %s" % [
			n, sms / 1000.0, slow33, slow100, worst, sms / float(n), sp / float(n), sph / float(n), maxf(sms - sp - sph, 0.0) / float(n), born,
			("ملاحظات: " + " || ".join(notes) + " ") if not notes.is_empty() else "", " ".join(seq)]


func _record(ms: float, proc_ms: float, phys_ms: float, step_ms: float, rest_ms: float, draw_ms: float, steps: int, d_nodes: int, d_objs: int, d_res: int, d_ram: float, d_vram: float) -> void:
	var rows: Array = []
	for s in _fr_sites:
		rows.append([int(_fr_sites[s]), int(s)])
	rows.sort_custom(func(a: Array, b: Array) -> bool: return int(a[0]) > int(b[0]))
	var top: PackedStringArray = PackedStringArray()
	for i in mini(rows.size(), 4):
		top.append("%d× %s" % [int(rows[i][0]), _site_key[int(rows[i][1])]])
	var cause: String
	if _fr_births >= 150:
		cause = "إنشاء عقد (spawn)"
	elif _frame_disk > 0:
		cause = "تحميل مورد من القرص"
	elif _fr_removed >= 150:
		cause = "حذف عقد كثيرة (free) — يذهب لـ«رندر/محرك»"
	elif not _frame_slow.is_empty():
		cause = "دالة بطيئة (مسماة)"
	elif step_ms > ms * 0.4:
		cause = "محرك الفيزياء Jolt (خطوة المحاكاة %.0f ms من %.0f) — انظر القسم [10]" % [step_ms, ms]
	elif phys_ms > ms * 0.5:
		cause = "سكربتات _physics_process (%.0f ms)" % phys_ms
	elif proc_ms > ms * 0.5:
		cause = "سكربتات _process (%.0f ms) — شغّل tools/instrument_scripts.py لمعرفة أيها" % proc_ms
	elif draw_ms > ms * 0.5:
		cause = "الرسم يحجب الخيط الرئيسي (%.0f ms داخل draw: انتظار الـGPU/السواقة — غالباً تجميع شيدر أو ضغط ذاكرة أو حرارة)" % draw_ms
	elif rest_ms > ms * 0.6:
		cause = "محرك/غير السكربتات والفيزياء (%.0f ms، الرسم منها %.0f)" % [rest_ms, draw_ms]
	elif d_objs >= BURST_OBJS or d_ram >= BURST_RAM_MB:
		cause = "موارد/ذاكرة (بدون عقد)"
	else:
		cause = "غير منسوب"
	var rcpu: float = 0.0
	var rgpu: float = 0.0
	if get_viewport() != null:
		var vp: RID = get_viewport().get_viewport_rid()
		rcpu = float(RenderingServer.viewport_get_measured_render_time_cpu(vp))
		rgpu = float(RenderingServer.viewport_get_measured_render_time_gpu(vp))
	var e: Dictionary = {"t": float(Time.get_ticks_msec()) / 1000.0, "ms": ms, "dn": d_nodes, "do": d_objs, "dres": d_res, "dram": d_ram, "dvram": d_vram,
			"births": _fr_births, "removed": _fr_removed, "top": "; ".join(top), "scopes": "; ".join(_frame_scopes), "loads": "; ".join(_frame_loads),
			"slow": "; ".join(_frame_slow), "script": proc_ms, "phys": phys_ms, "pstep": step_ms, "rest": rest_ms, "draw": draw_ms, "steps": steps, "rcpu": rcpu, "rgpu": rgpu, "cause": cause, "pre": _pre_text()}
	_events.append(e)
	if _events.size() > MAX_EVENTS:
		_events.pop_front()
	if ms >= 250.0 or _fr_births >= 400 or d_ram >= 15.0:
		_warn_live("FRAME %.0f ms [%s]: script=%.0f phys=%.0f render/engine=%.0f ms | +%d nodes (%d born, %d removed), +%d objects, +%d resources, %+.1f MB RAM | born by: %s | loads: %s | slow: %s | %s" % [
				ms, cause, proc_ms, phys_ms, rest_ms, d_nodes, _fr_births, _fr_removed, d_objs, d_res, d_ram, e["top"] if e["top"] != "" else "-",
				e["loads"] if e["loads"] != "" else "-", e["slow"] if e["slow"] != "" else "-", e["pre"]])


func _take_snap() -> void:
	if _pc_state == 0:
		_pc_start()
	_snaps.append({"t": float(Time.get_ticks_msec()) / 1000.0, "alive": _s_alive.duplicate()})
	if _snaps.size() > SNAP_KEEP:
		_snaps.pop_front()


## Drops registry entries of nodes that no longer exist (nodes freed with free() instead of queue_free()).
func _sweep() -> void:
	for id in _born.keys():
		if not is_instance_id_valid(int(id)):
			_born.erase(id)


# ───────────── the report ─────────────

static func report_text(rec_start_s: float = 0.0) -> String:
	if _inst == null or not is_instance_valid(_inst):
		return "ResourceTrace غير مفعّل"
	return _inst._report(rec_start_s)


func _report(rec_start_s: float) -> String:
	var o: PackedStringArray = PackedStringArray()
	o.append("الحالة الآن: عقد=%d | كائنات=%d | موارد=%d | يتيمة=%d | RAM=%.0fMB | VRAM=%.0fMB (تكستر %.0f + بفر %.0f)" % [
			int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)), int(Performance.get_monitor(Performance.OBJECT_COUNT)),
			int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)), int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)),
			float(OS.get_static_memory_usage()) / 1048576.0, float(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)) / 1048576.0,
			float(Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED)) / 1048576.0, float(Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED)) / 1048576.0])
	o.append("(نمط الأسماء: ملف:سطر دالة <- مستدعيها. «قرص» = المورد قُرئ من القرص ولم يكن في الكاش)")
	o.append("")
	o.append("[0] أين يذهب الإطار (متوسط وإطارات أبطأ من %d ms): سكربتات = _process كل العقد | فيزياء | رندر/محرك = الباقي (رسم، vsync، حذف عقد)" % int(SLOW_FRAME_MS))
	if _agg_n > 0:
		var an: float = float(_agg_n)
		o.append("   %d إطار | متوسط %.1f ms = سكربتات %.1f + فيزياء %.1f (منها محاكاة Jolt %.1f) + رندر/محرك %.1f" % [_agg_n, _agg_ms / an, _agg_proc / an, _agg_phys / an, _agg_step / an, maxf(_agg_ms - _agg_proc - _agg_phys, 0.0) / an])
		o.append("   الإطارات البطيئة: %d (مجموعها %.0f ms) | يغلب عليها: سكربتات %d (%.0f ms) | فيزياء %d (%.0f ms) | رندر/محرك %d (%.0f ms)" % [_slow_n[3], _slow_ms[3], _slow_n[0], _slow_ms[0], _slow_n[1], _slow_ms[1], _slow_n[2], _slow_ms[2]])
	else:
		o.append("   لا يوجد")
	o.append("")
	o.append("[1] أسوأ الأحداث (تقطيعة أو إنشاء كبير) — كل واحد مع سببه (%d حدث، يظهر أسوأ 25 بالزمن)" % _events.size())
	var ev: Array = _events.duplicate()
	ev.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["ms"]) > float(b["ms"]))
	ev = ev.slice(0, 25)
	ev.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["t"]) < float(b["t"]))
	if ev.is_empty():
		o.append("   لا يوجد")
	for e in ev:
		o.append("   t=%.1f s | %.0f ms | السبب: %s | عقد %+d (وُلد %d، أُزيل %d) | كائنات %+d | موارد %+d | RAM %+.1f MB | VRAM %+.1f MB | سكربتات=%.0f فيزياء=%.0f رندر/محرك=%.0f ms (الرسم منها %.0f، خطوات فيزياء %d، منها محاكاة المحرك Jolt %.0f ms)" % [
				float(e["t"]) - rec_start_s, float(e["ms"]), String(e["cause"]), int(e["dn"]), int(e["births"]), int(e["removed"]), int(e["do"]), int(e["dres"]),
				float(e["dram"]), float(e["dvram"]), float(e["script"]), float(e["phys"]), float(e["rest"]), float(e["draw"]), int(e["steps"]), float(e["pstep"])])
		if float(e["rcpu"]) > 0.0 or float(e["rgpu"]) > 0.0:
			o.append("      وقت الرسم المقاس: CPU=%.1f ms GPU=%.1f ms" % [float(e["rcpu"]), float(e["rgpu"])])
		if String(e["pre"]) != "":
			o.append("      " + String(e["pre"]))
		if String(e["top"]) != "":
			o.append("      وُلدت العقد من: " + String(e["top"]))
		if String(e["loads"]) != "":
			o.append("      تحميلات: " + String(e["loads"]))
		if String(e["scopes"]) != "":
			o.append("      نطاقات: " + String(e["scopes"]))
		if String(e["slow"]) != "":
			o.append("      دوال بطيئة: " + String(e["slow"]))
	o.append("")
	o.append("[2] من أنشأ العقد (حسب موقع الميلاد، الأكثر أولاً): وُلد / حيّ الآن / أُزيل")
	var rows: Array = []
	for i in _site_key.size():
		if _s_born[i] > 0 or _s_alive[i] > 0:
			rows.append([i, _s_born[i]])
	rows.sort_custom(func(a: Array, b: Array) -> bool: return int(a[1]) > int(b[1]))
	for i in mini(rows.size(), 25):
		var s: int = int(rows[i][0])
		o.append("   %s | وُلد %d | حيّ %d | أُزيل %d" % [_site_key[s], _s_born[s], _s_alive[s], _s_removed[s]])
	if rows.is_empty():
		o.append("   لا يوجد")
	o.append("")
	o.append("[3] مواقع عدد العقد الحيّة فيها يزيد باستمرار (احتمال تسريب: ما يُحذف)")
	var any_leak: bool = false
	if _snaps.size() >= 3:
		var first: PackedInt32Array = _snaps[0]["alive"]
		var last: PackedInt32Array = _snaps[_snaps.size() - 1]["alive"]
		var mins: float = (float(_snaps[_snaps.size() - 1]["t"]) - float(_snaps[0]["t"])) / 60.0
		var grow: Array = []
		for i in mini(first.size(), last.size()):
			if last[i] - first[i] >= 20:
				grow.append([i, last[i] - first[i]])
		grow.sort_custom(func(a: Array, b: Array) -> bool: return int(a[1]) > int(b[1]))
		for g in grow.slice(0, 10):
			any_leak = true
			o.append("   %s | حيّ %d → %d خلال %.1f دقيقة (+%d)" % [_site_key[int(g[0])], first[int(g[0])], last[int(g[0])], mins, int(g[1])])
	if not any_leak:
		o.append("   لا يوجد (أو المدة قصيرة: يلزم دقيقة على الأقل)")
	o.append("")
	o.append("[4] تحميل الموارد (load_res): المسار | مرات الاستدعاء | قراءات من القرص | ms مجموع | MB | من استدعاه")
	var lrows: Array = []
	for p in _loads:
		lrows.append([String(p), _loads[p]])
	lrows.sort_custom(func(a: Array, b: Array) -> bool: return float(a[1]["ms"]) > float(b[1]["ms"]))
	if lrows.is_empty():
		o.append("   لا يوجد (يتطلب tools/instrument_loads.py)")
	for r in lrows.slice(0, 25):
		var d: Dictionary = r[1]
		o.append("   %s | %d | %d%s | %.0f ms (أقصى %.0f) | %+.1f MB | %s" % [String(r[0]), int(d["n"]), int(d["disk"]), "  ⚠ أُعيد تحميله من القرص (يُحذف ثم يُقرأ ثانية)" if int(d["disk"]) > 1 else "",
				float(d["ms"]), float(d["max"]), float(d["ram"]), String(d["who"])])
	o.append("")
	o.append("[5] نطاقات مقاسة (begin/end): عدد | ms مجموع (أقصى) | أقصى عقد / كائنات / RAM / VRAM في مرة")
	if _scopes.is_empty():
		o.append("   لا يوجد")
	for k in _scopes:
		var d: Dictionary = _scopes[k]
		o.append("   %s | %d | %.0f ms (%.0f) | %d / %d / %.1f MB / %.1f MB" % [String(k), int(d["n"]), float(d["ms"]), float(d["max"]), int(d["nodes"]), int(d["objs"]), float(d["ram"]), float(d["vram"])])
	o.append("")
	o.append("[6] العقد اليتيمة (خارج الشجرة ولم تُحذف) حسب مكان ولادتها")
	o.append_array(_orphans_text())
	o.append("")
	o.append("[7] وقت كل سكربت الحقيقي (tools/instrument_scripts.py يلف _process و_physics_process): ms لكل إطار | استدعاء لكل إطار | متوسط µs | أقصى ms")
	var pframes: int = maxi(Engine.get_process_frames() - _ps_frame0, 1)
	var prow: Array = []
	var psum: float = 0.0
	for k in _ps:
		var v: Array = _ps[k]
		var per: float = float(int(v[0])) / 1000.0 / float(pframes)
		psum += per
		prow.append([per, String(k), float(int(v[1])) / float(pframes), float(int(v[0])) / float(maxi(int(v[1]), 1)), float(int(v[2])) / 1000.0])
	prow.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) > float(b[0]))
	if prow.is_empty():
		o.append("   لا يوجد — شغّل python3 tools/instrument_scripts.py <مجلد المشروع> قبل التسجيل (و--undo بعده)")
	else:
		o.append("   مجموع السكربتات المقاسة %.2f ms لكل إطار (مقابل _process الكلي %.2f + فيزياء %.2f)" % [psum, _agg_proc / float(maxi(_agg_n, 1)), _agg_phys / float(maxi(_agg_n, 1))])
	for r in prow.slice(0, 30):
		o.append("   %s | %.3f ms | %.1f | %.0f µs | %.2f ms" % [String(r[1]), float(r[0]), float(r[2]), float(r[3]), float(r[4])])
	o.append("")
	o.append("[8] تحميل threaded (ResourceLoader.load_threaded_*): المسار | انتظار الخيط الرئيسي ms | كامل ms من الطلب | RAM MB")
	if _threaded.is_empty():
		o.append("   لا يوجد (يتطلب tools/instrument_loads.py)")
	for k in _threaded:
		var td: Dictionary = _threaded[k]
		o.append("   %s | %.0f | %.0f | %+.1f" % [String(k), float(td.get("wait", 0.0)), float(td.get("total", 0.0)), float(td.get("ram", 0.0))])
	o.append("")
	o.append("[10] إحصاء الفيزياء (كل 30 ث، موزّع على إطارات): الأجسام والأشكال والأشعة، وأيها يتحرك فيُحدّث Jolt كل إطار")
	o.append_array(_pc_result if not _pc_result.is_empty() else PackedStringArray(["   لا يوجد بعد (ينتظر أول 30 ثانية)"]))
	o.append("")
	o.append("[9] دفتر الموارد في الشجرة الآن (ميشات / مواد / تكستر): ما بُني بالكود، المكرر، وأكبر الأصول")
	o.append_array(_ledger())
	return "\n".join(o)


func _orphans_text() -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	var total: int = int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	if total <= 0:
		out.append("   لا يوجد")
		return out
	if not ClassDB.class_has_method("Node", "get_orphan_node_ids"):
		out.append("   %d يتيمة (هذه النسخة من المحرك لا تعطي قائمتها)" % total)
		return out
	var tmp := Node.new()
	var ids: Array = tmp.call("get_orphan_node_ids")
	var tmp_id: int = tmp.get_instance_id()
	tmp.free()
	var count: Dictionary = {}
	var n: int = 0
	for id in ids:
		if int(id) == tmp_id:
			continue
		n += 1
		if n > 3000:
			break
		var key: String
		var s: int = int(_born.get(int(id), -1))
		if s >= 0:
			key = "وُلدت في الشجرة من: " + _site_key[s]
		else:
			var o2: Object = instance_from_id(int(id))
			if o2 == null:
				continue
			var sc: Script = o2.get_script() as Script
			key = "لم تدخل الشجرة أبداً: %s<%s>" % [o2.get_class(), sc.resource_path.get_file() if sc != null else "-"]
		count[key] = int(count.get(key, 0)) + 1
	var rows: Array = []
	for k in count:
		rows.append([String(k), int(count[k])])
	rows.sort_custom(func(a: Array, b: Array) -> bool: return int(a[1]) > int(b[1]))
	out.append("   المجموع %d" % total)
	for r in rows.slice(0, 12):
		out.append("   %d × %s" % [int(r[1]), String(r[0])])
	return out


# ───────────── the resource ledger ─────────────
# One walk of the tree (at save time, never during play): every Mesh / Material / Texture used by a visible node, counted once by instance, with its
# own (the nearest scripted ancestor). Finds: resources BUILT IN CODE (no file path) and how many of them are identical copies; the same FILE
# loaded as several different instances (a duplicate of its memory); the biggest textures and meshes.

func _owner_of(n: Node) -> String:
	var p: Node = n
	for i in 8:
		if p == null:
			break
		var sc: Script = p.get_script() as Script
		if sc != null and sc.resource_path != "":
			return sc.resource_path.get_file()
		p = p.get_parent()
	return n.get_class()


func _note_tex(tex: Texture2D, own: String, texs: Dictionary) -> void:
	if tex == null:
		return
	var id: int = tex.get_instance_id()
	if not texs.has(id):
		texs[id] = [tex.resource_path, tex.get_width(), tex.get_height(), own]


func _note_mat(mat: Material, own: String, mats: Dictionary, texs: Dictionary) -> void:
	if mat == null:
		return
	var id: int = mat.get_instance_id()
	if mats.has(id):
		return
	var sig: String = mat.get_class()
	if mat is BaseMaterial3D:
		var b: BaseMaterial3D = mat as BaseMaterial3D
		var tid: int = b.albedo_texture.get_instance_id() if b.albedo_texture != null else 0
		sig = "%s|%d|%.2f|%.2f|%d" % [b.albedo_color.to_html(), tid, b.roughness, b.metallic, int(b.transparency)]
		for slot in [BaseMaterial3D.TEXTURE_ALBEDO, BaseMaterial3D.TEXTURE_METALLIC, BaseMaterial3D.TEXTURE_ROUGHNESS, BaseMaterial3D.TEXTURE_EMISSION, BaseMaterial3D.TEXTURE_NORMAL]:
			_note_tex(b.get_texture(slot as BaseMaterial3D.TextureParam), own, texs)
	elif mat is ShaderMaterial:
		var sm: ShaderMaterial = mat as ShaderMaterial
		sig = "shader:" + (sm.shader.resource_path if sm.shader != null else "")
	mats[id] = [mat.resource_path, sig, own]


func _note_mesh(mesh: Mesh, own: String, meshes: Dictionary) -> void:
	var id: int = mesh.get_instance_id()
	if meshes.has(id):
		return
	var verts: int = 0
	if mesh is ArrayMesh:
		for i in mesh.get_surface_count():
			verts += (mesh as ArrayMesh).surface_get_array_len(i)
	var sz: Vector3 = mesh.get_aabb().size
	meshes[id] = [mesh.resource_path, verts, "%d|%d|%.1f,%.1f,%.1f" % [mesh.get_surface_count(), verts, sz.x, sz.y, sz.z], own]


func _ledger() -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	var meshes: Dictionary = {}
	var mats: Dictionary = {}
	var texs: Dictionary = {}
	var stack: Array = [get_tree().root]
	var visited: int = 0
	while not stack.is_empty() and visited < 60000:
		var n: Node = stack.pop_back()
		visited += 1
		for c in n.get_children():
			stack.append(c)
		var mesh: Mesh = null
		var mi: MeshInstance3D = n as MeshInstance3D
		if mi != null:
			mesh = mi.mesh
		elif n is MultiMeshInstance3D and (n as MultiMeshInstance3D).multimesh != null:
			mesh = (n as MultiMeshInstance3D).multimesh.mesh
		elif n is Sprite3D:
			_note_tex((n as Sprite3D).texture, _owner_of(n), texs)
		if mesh == null:
			continue
		var own: String = _owner_of(n)
		_note_mesh(mesh, own, meshes)
		if mi != null and mi.material_override != null:
			_note_mat(mi.material_override, own, mats, texs)
		for i in mesh.get_surface_count():
			var m: Material = mi.get_surface_override_material(i) if mi != null else null
			if m == null:
				m = mesh.surface_get_material(i)
			_note_mat(m, own, mats, texs)
	# totals + the code-built ones
	var by_owner: Dictionary = {}   # own -> [meshes, mesh sigs{}, mats, mat sigs{}]
	var built_m: int = 0
	var built_t: int = 0
	var all_msig: Dictionary = {}
	var all_tsig: Dictionary = {}
	for id in meshes:
		var v: Array = meshes[id]
		if String(v[0]) == "":
			built_m += 1
			all_msig[String(v[2])] = true
			var o1: Array = by_owner.get(String(v[3]), [0, {}, 0, {}])
			o1[0] = int(o1[0]) + 1
			o1[1][String(v[2])] = true
			by_owner[String(v[3])] = o1
	for id in mats:
		var v: Array = mats[id]
		if String(v[0]) == "":
			built_t += 1
			all_tsig[String(v[1])] = true
			var o2: Array = by_owner.get(String(v[2]), [0, {}, 0, {}])
			o2[2] = int(o2[2]) + 1
			o2[3][String(v[1])] = true
			by_owner[String(v[2])] = o2
	var tex_mb: float = 0.0
	var path_ids: Dictionary = {}   # texture path -> [instances, est bytes of one]
	var big_tex: Array = []
	for id in texs:
		var v: Array = texs[id]
		var bytes: float = float(int(v[1])) * float(int(v[2])) * 4.0 * 1.33
		tex_mb += bytes / 1048576.0
		if String(v[0]) != "":
			var pe: Array = path_ids.get(String(v[0]), [0, bytes])
			pe[0] = int(pe[0]) + 1
			path_ids[String(v[0])] = pe
		big_tex.append([bytes / 1048576.0, "%s %dx%d (%s)" % [String(v[0]) if String(v[0]) != "" else "(بُنيت بالكود)", int(v[1]), int(v[2]), String(v[3])]])
	out.append("   ميشات فريدة %d (بُنيت بالكود %d، منها نسخ طبق الأصل %d) | مواد فريدة %d (بُنيت بالكود %d، منها مكررة %d) | تكستر فريدة %d ≈ %.0f MB (تقدير RGBA+mips، المضغوط أقل)" % [
			meshes.size(), built_m, built_m - all_msig.size(), mats.size(), built_t, built_t - all_tsig.size(), texs.size(), tex_mb])
	var orows: Array = []
	for k in by_owner:
		var v: Array = by_owner[k]
		orows.append([int(v[0]) + int(v[2]), String(k), v])
	orows.sort_custom(func(a: Array, b: Array) -> bool: return int(a[0]) > int(b[0]))
	out.append("   ما بُني بالكود حسب صاحبه (ميشات فريدة/كلها | مواد فريدة/كلها) — الفرق = نسخ طبق الأصل تُبنى من جديد:")
	for r in orows.slice(0, 12):
		var v: Array = r[2]
		out.append("      %s | ميشات %d/%d | مواد %d/%d" % [String(r[1]), (v[1] as Dictionary).size(), int(v[0]), (v[3] as Dictionary).size(), int(v[2])])
	if orows.is_empty():
		out.append("      لا يوجد")
	var dup: Array = []
	for k in path_ids:
		var v: Array = path_ids[k]
		if int(v[0]) > 1:
			dup.append([float(v[1]) * float(int(v[0]) - 1) / 1048576.0, "%s × %d نسخة" % [String(k), int(v[0])]])
	dup.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) > float(b[0]))
	out.append("   ملف واحد محمّل كنسخ مختلفة (ذاكرة مكررة، مثل تكستر SWAT المعاد تحميله):")
	for d in dup.slice(0, 10):
		out.append("      %s | زائد ≈ %.1f MB" % [String(d[1]), float(d[0])])
	if dup.is_empty():
		out.append("      لا يوجد")
	big_tex.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) > float(b[0]))
	out.append("   أكبر 12 تكستر (تقدير):")
	for t in big_tex.slice(0, 12):
		out.append("      %.1f MB | %s" % [float(t[0]), String(t[1])])
	var big_mesh: Array = []
	for id in meshes:
		var v: Array = meshes[id]
		big_mesh.append([int(v[1]), "%s (%s)" % [String(v[0]) if String(v[0]) != "" else "(بُني بالكود)", String(v[3])]])
	big_mesh.sort_custom(func(a: Array, b: Array) -> bool: return int(a[0]) > int(b[0]))
	out.append("   أكبر 12 ميش (عدد رؤوس):")
	for m in big_mesh.slice(0, 12):
		out.append("      %d رأس | %s" % [int(m[0]), String(m[1])])
	return out


# ───────────── the physics census ─────────────
# The engine's physics step (Jolt) is not a script, so no script timer sees it. What makes it slow is WHAT exists and moves: many bodies / areas on
# animated skeletons (every move updates the broadphase), concave / heightmap shapes, bodies that never sleep. This walks the tree in slices of
# PC_STEP nodes per frame, notes every physics object, then looks again PC_WAIT seconds later: whatever moved is listed with its owner script.

const PC_STEP := 1500
const PC_WAIT := 0.5
var _pc_state: int = 0
var _pc_stack: Array = []
var _pc_ids: Array = []
var _pc_pos: Array = []
var _pc_key: Array = []
var _pc_own: Array = []
var _pc_cnt: Dictionary = {}
var _pc_rays: Dictionary = {}
var _pc_t2: float = 0.0
var _pc_shapes: int = 0
var _pc_concave: int = 0
var _pc_area_mon: int = 0
var _pc_shapecasts: int = 0
var _pc_result: PackedStringArray = PackedStringArray()


func _pc_start() -> void:
	_pc_state = 1
	_pc_stack = [get_tree().root]
	_pc_ids.clear()
	_pc_pos.clear()
	_pc_key.clear()
	_pc_own.clear()
	_pc_cnt.clear()
	_pc_rays.clear()
	_pc_shapes = 0
	_pc_concave = 0
	_pc_area_mon = 0
	_pc_shapecasts = 0


func _pc_step() -> void:
	if _pc_state == 1:
		var k: int = 0
		while k < PC_STEP and not _pc_stack.is_empty():
			k += 1
			var raw = _pc_stack.pop_back()
			if not is_instance_valid(raw):   # the walk spans several frames: a node queued for freeing meanwhile would raise "Trying to assign invalid previously freed instance"
				continue
			var n: Node = raw as Node
			for c in n.get_children():
				_pc_stack.append(c)
			if n is CollisionObject3D:
				var co: CollisionObject3D = n as CollisionObject3D
				var par: Node = co.get_parent()
				var on_bone: bool = par is BoneAttachment3D or par is Skeleton3D
				var key: String = co.get_class() + (" على عظم" if on_bone else "")
				_pc_cnt[key] = int(_pc_cnt.get(key, 0)) + 1
				if co is Area3D and (co as Area3D).monitoring:
					_pc_area_mon += 1
				if _pc_ids.size() < 3000 and not (co is StaticBody3D):
					_pc_ids.append(co.get_instance_id())
					_pc_pos.append(co.global_position)
					_pc_key.append(key)
					_pc_own.append(_owner_of(co))
			elif n is CollisionShape3D:
				var cs: CollisionShape3D = n as CollisionShape3D
				if not cs.disabled:
					_pc_shapes += 1
					if cs.shape is ConcavePolygonShape3D or cs.shape is HeightMapShape3D:
						_pc_concave += 1
			elif n is RayCast3D:
				if (n as RayCast3D).enabled:
					var ow: String = _owner_of(n)
					_pc_rays[ow] = int(_pc_rays.get(ow, 0)) + 1
			elif n is ShapeCast3D:
				if (n as ShapeCast3D).enabled:
					_pc_shapecasts += 1
		if _pc_stack.is_empty():
			_pc_state = 2
			_pc_t2 = float(Time.get_ticks_msec()) / 1000.0
	elif _pc_state == 2 and float(Time.get_ticks_msec()) / 1000.0 - _pc_t2 >= PC_WAIT:
		_pc_state = 0
		var moved: Dictionary = {}
		var tot: int = 0
		for i in _pc_ids.size():
			var o: Node3D = instance_from_id(int(_pc_ids[i])) as Node3D
			if o == null or not o.is_inside_tree():
				continue
			if o.global_position.distance_to(_pc_pos[i]) > 0.003:
				var mk: String = "%s | %s" % [_pc_key[i], _pc_own[i]]
				moved[mk] = int(moved.get(mk, 0)) + 1
				tot += 1
		var out: PackedStringArray = PackedStringArray()
		var crow: Array = []
		var all: int = 0
		for ck in _pc_cnt:
			crow.append([int(_pc_cnt[ck]), String(ck)])
			all += int(_pc_cnt[ck])
		crow.sort_custom(func(a: Array, b: Array) -> bool: return int(a[0]) > int(b[0]))
		var parts: PackedStringArray = PackedStringArray()
		for r in crow.slice(0, 10):
			parts.append("%s %d" % [String(r[1]), int(r[0])])
		var rays: int = 0
		for rk in _pc_rays:
			rays += int(_pc_rays[rk])
		out.append("   [t=%.0f s] أجسام فيزياء %d: %s" % [float(Time.get_ticks_msec()) / 1000.0 - _t_start, all, " | ".join(parts)])
		out.append("   أشكال تصادم فعالة %d (مجسّمة/ارتفاعات ثقيلة: %d) | مناطق Area تراقب %d | RayCast فعالة %d | ShapeCast فعالة %d" % [_pc_shapes, _pc_concave, _pc_area_mon, rays, _pc_shapecasts])
		var rrow: Array = []
		for rk in _pc_rays:
			rrow.append([int(_pc_rays[rk]), String(rk)])
		rrow.sort_custom(func(a: Array, b: Array) -> bool: return int(a[0]) > int(b[0]))
		var rp: PackedStringArray = PackedStringArray()
		for r in rrow.slice(0, 8):
			rp.append("%s %d" % [String(r[1]), int(r[0])])
		if not rp.is_empty():
			out.append("   RayCast حسب صاحبه: " + " | ".join(rp))
		out.append("   أجسام غير ثابتة تحرّكت خلال %.1f ث: %d من %d مفحوصة (كل واحد يُحدّث Jolt كل إطار)" % [PC_WAIT, tot, _pc_ids.size()])
		var mrow: Array = []
		for mk in moved:
			mrow.append([int(moved[mk]), String(mk)])
		mrow.sort_custom(func(a: Array, b: Array) -> bool: return int(a[0]) > int(b[0]))
		for r in mrow.slice(0, 12):
			out.append("      %d × %s" % [int(r[0]), String(r[1])])
		_pc_result = out
