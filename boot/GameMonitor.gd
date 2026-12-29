class_name GameMonitor
extends Node
## Health monitor. Every second it samples the game and turns trouble into WARNINGS in the ErrorLog (so they are saved with everything else,
## in order, with the time and the game state): hitches, low FPS, memory growth, node / orphan-node growth. When the game lags (and every
## REPORT_EVERY s) it also starts PerfCensus: a full count of everything in the game with the real engine timings and the cost split, written
## as "[PERF REPORT]". Any system can time itself with GameMonitor.t0() / t1("name", t). It also makes the live save to
## Downloads ("logs rivalstreet live.txt") every 20 s, only when something new was logged. Boot installs it once (GameMonitor.install(root)).

const SAMPLE := 1.0
const LIVE_EVERY := 60.0
const HITCH_S := 0.35              # one frame longer than this = a hitch
const LOW_FPS := 20
const LOW_FPS_SECS := 5            # this many seconds in a row under LOW_FPS = warning
const RAM_GROWTH_MB := 250         # growth within one minute
const NODE_STEP := 1500            # a warning for every +1500 nodes above the settled baseline (taken after the scene finished loading)
const NODE_SETTLE := 15            # the baseline is taken once the node count moved < 30 for this many seconds in a row
const ORPHAN_WARN := 150
const COOLDOWN := 10.0             # the same kind of warning at most once per 10 s
const REPORT_EVERY := 180.0        # a census report even when nothing is wrong (a baseline to compare with)
const REPORT_MIN_GAP := 25.0       # never two reports closer than this
const REPORT_LOW_EVERY := 30.0     # while the FPS stays low: a new report every 30 s
const SCOPE_MAX := 60              # most named timers kept
## The census walks every node (10-14k) with render-thread syncs: the live log showed it making frames of 500 ms, which pushed the FPS under 20,
## which started the next census (a loop), every 30 s. So the automatic reports are OFF in normal play; they run only when the dev setting
## "perf_log" is on (or request_report(why, true, true) is called by hand).
const AUTO_CENSUS := false

static var _inst: GameMonitor = null

var _t: float = 0.0
var _live_t: float = 0.0
var _worst: float = 0.0
var _low_secs: int = 0
var _ram_ref_mb: int = -1
var _ram_ref_t: float = 0.0
var _tex_checked: bool = false
var _node_base: int = -1
var _node_last: int = 0
var _node_stable: int = 0
var _node_scene: String = ""
var _node_snap: Dictionary = {}
var _node_warned: int = 0
var _orphan_warned: int = 0
var _last_warn: Dictionary = {}
var _census: PerfCensus = PerfCensus.new()
var _report_t: float = 0.0          # seconds since the last report
var _low_report_t: float = 0.0

# ---- FPS swing detector: the FPS jumps 20 -> 60 for a moment and falls back. Every half second one snapshot is kept; when the speed changes
# by 2x or more, the snapshot before and after are written to the log side by side (what changed: resolution scale, draw calls, objects,
# script / physics ms, physics steps per second, where the camera looks).
const SWING_WIN := 0.5
const SWING_MAX := 60
var _sw_t: float = 0.0
var _sw_frames: int = 0
var _sw_max: float = 0.0
var _sw_phys0: int = 0
var _sw_hist: Array[Dictionary] = []
var _sw_n: int = 0

# ---- scope timers: real microseconds per named function (GameMonitor.t0() before, GameMonitor.t1("Name", t) after) ----
static var _sc_us: Dictionary = {}
static var fr_us: Dictionary = {}   # timers of the current frame only (filled while recording)
static var _sc_n: Dictionary = {}
static var _sc_max: Dictionary = {}
static var _sc_frame0: int = 0
const SPIKE_US := 25000
static var _spike_last: int = -2000


static func t0() -> int:
	return Time.get_ticks_usec()


static func t1(scope_name: String, started: int) -> void:
	var d: int = Time.get_ticks_usec() - started
	if d >= SPIKE_US and Time.get_ticks_msec() - _spike_last >= 2000:   # names the script behind a sudden stutter
		_spike_last = Time.get_ticks_msec()
		push_warning("[SPIKE] %s: %d ms" % [scope_name, int(d / 1000.0)])
	if d >= ResourceTrace.SLOW_SCOPE_US:
		ResourceTrace.note_slow(scope_name, d)
	if PerfLogger.recording_active:
		fr_us[scope_name] = int(fr_us.get(scope_name, 0)) + d
	if not _sc_us.has(scope_name):
		if _sc_us.size() >= SCOPE_MAX:
			return
		_sc_us[scope_name] = 0
		_sc_n[scope_name] = 0
		_sc_max[scope_name] = 0
	_sc_us[scope_name] = int(_sc_us[scope_name]) + d
	_sc_n[scope_name] = int(_sc_n[scope_name]) + 1
	if d > int(_sc_max[scope_name]):
		_sc_max[scope_name] = d


## Text of the timers since the last call (then they restart). Sorted by the time they took per frame.
static func scope_report(frame_ms: float) -> String:
	var frames: int = maxi(Engine.get_process_frames() - _sc_frame0, 1)
	var rows: Array = []
	for k in _sc_us:
		rows.append([float(_sc_us[k]) / 1000.0 / float(frames), k])
	rows.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) > float(b[0]))
	var out: Array = []
	for r in rows:
		var k: String = r[1]
		var n: int = int(_sc_n[k])
		out.append("   %s: %.3f ms لكل إطار (%d%% من الإطار) | %.1f استدعاء لكل إطار | متوسط الاستدعاء %.3f ms | أسوأ استدعاء %.2f ms" % [
			k, float(r[0]), int(float(r[0]) / maxf(frame_ms, 0.001) * 100.0), float(n) / float(frames),
			float(_sc_us[k]) / 1000.0 / float(maxi(n, 1)), float(_sc_max[k]) / 1000.0])
	_sc_us.clear()
	_sc_n.clear()
	_sc_max.clear()
	_sc_frame0 = Engine.get_process_frames()
	return "\n".join(out)


func _auto_allowed() -> bool:
	if PerfLogger.recording_active:
		return false   # recording: no census, no render-time measuring
	if AUTO_CENSUS:
		return true
	return bool(preload("res://ui/GameSettings.gd").get_value("perf_log"))


func request_report(why: String, force: bool = false, manual: bool = false) -> void:
	if not manual and not _auto_allowed():
		return
	if _census.running or (not force and _report_t < REPORT_MIN_GAP):
		return
	_report_t = 0.0
	RenderingServer.viewport_set_measure_render_time(get_tree().root.get_viewport_rid(), true)
	_census.start(get_tree(), why)


static func install(host: Node) -> void:
	if _inst != null and is_instance_valid(_inst):
		return
	_inst = GameMonitor.new()
	_inst.name = "GameMonitor"
	_inst.process_mode = Node.PROCESS_MODE_ALWAYS
	host.add_child(_inst)
	ResourceTrace.install(host)   # who created the nodes / loaded the files behind every hitch (boot/ResourceTrace.gd)


func _state() -> String:
	var tree := get_tree()
	var scene: String = tree.current_scene.name if tree != null and tree.current_scene != null else "?"
	return "scene=%s fps=%d ram=%dMB vram=%dMB nodes=%d orphans=%d traffic=%d police=%d" % [
		scene, int(Engine.get_frames_per_second()), int(OS.get_static_memory_usage() / 1048576),
		int(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0),
		int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)), int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)),
		tree.get_nodes_in_group("traffic_cars").size(), tree.get_nodes_in_group("police_cars").size()]


## One-time check (once, 25 s after start): the terrain textures must be GPU-compressed (ASTC / ETC2) WITH mipmaps on a phone. The full test of a Release
## export showed RGB8 + no mipmaps (the same textures were ASTC + mipmaps in the editor deploy): 4x the memory bandwidth and no minification filtering.
func _texture_check() -> void:
	var bad: PackedStringArray = []
	for p in ["res://assets/terrain/forest_floor_color.jpg", "res://assets/terrain/rock_color.jpg", "res://assets/terrain/path_color.jpg", "res://assets/terrain/beach_color.jpg"]:
		if not ResourceLoader.exists(p):
			continue
		var t: Texture2D = ResourceTrace.load_res(p) as Texture2D
		var img: Image = t.get_image() if t != null else null
		if img != null and (not img.is_compressed() or not img.has_mipmaps()):
			bad.append("%s (%s%s)" % [p.get_file(), "uncompressed" if not img.is_compressed() else "compressed", "" if img.has_mipmaps() else ", NO mipmaps"])
	if not bad.is_empty():
		_warn("TEXTURES", "not GPU-compressed / no mipmaps: %s | re-import in the editor (VRAM Compressed + Mipmaps) and export again" % ", ".join(bad))


## class:parent-name -> count (one walk of the tree; only when perf_log is on). The parent name has its digits / @ stripped so spawned
## "Bullet12" / "@Node3D@77" groups collapse into one line.
func _node_types() -> Dictionary:
	var out: Dictionary = {}
	var stack: Array = [get_tree().root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
			var pn: String = String(n.name).replace("@", "")
			var k: String = "%s<%s" % [c.get_class(), pn.rstrip("0123456789")]
			out[k] = int(out.get(k, 0)) + 1
	return out


var _types_first: Dictionary = {}   # first LOW FPS census: later ones show what GREW since


## One tree walk per low-FPS episode (cooldown-limited): the biggest node types, or what grew since the first census.
func _log_node_types() -> void:
	var now_t: Dictionary = _node_types()
	var rows: Array = []
	var growth: bool = not _types_first.is_empty()
	for k in now_t:
		var v: int = int(now_t[k]) - (int(_types_first.get(k, 0)) if growth else 0)
		if v >= (20 if growth else 50):
			rows.append([v, k])
	if not growth:
		_types_first = now_t
	rows.sort_custom(func(a, b): return a[0] > b[0])
	var parts: PackedStringArray = []
	for i in mini(rows.size(), 14):
		parts.append("%s %s%d" % [rows[i][1], "+" if growth else "", rows[i][0]])
	_warn("NODE TYPES", "%s: %s" % ["growth since the first low-FPS census" if growth else "biggest types", ", ".join(parts)])


func _node_diff() -> String:
	if _node_snap.is_empty() or not _auto_allowed():
		return " | turn perf_log on for the node-type breakdown"
	var now_t: Dictionary = _node_types()
	var rows: Array = []
	for k in now_t:
		var d: int = int(now_t[k]) - int(_node_snap.get(k, 0))
		if d >= 20:
			rows.append([d, k])
	rows.sort_custom(func(a, b): return a[0] > b[0])
	var parts: PackedStringArray = []
	for i in mini(rows.size(), 10):
		parts.append("%s +%d" % [rows[i][1], rows[i][0]])
	return " | by type: " + (", ".join(parts) if not parts.is_empty() else "no single type grew by 20+")


func _warn(kind: String, msg: String) -> void:
	var now: float = float(Time.get_ticks_msec()) / 1000.0
	if now - float(_last_warn.get(kind, -999.0)) < COOLDOWN:
		return
	_last_warn[kind] = now
	push_warning("[PERF] %s: %s | %s" % [kind, msg, _state()])


func _swing_snap() -> Dictionary:
	var d: Dictionary = {
		"fps": float(_sw_frames) / maxf(_sw_t, 0.001), "worst_ms": _sw_max * 1000.0,
		"scale": get_tree().root.scaling_3d_scale,
		"draws": int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
		"prims_k": float(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)) / 1000.0,
		"objs": int(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)),
		"script_ms": float(Performance.get_monitor(Performance.TIME_PROCESS)) * 1000.0,
		"phys_ms": float(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)) * 1000.0,
		"steps_s": float(Engine.get_physics_frames() - _sw_phys0) / maxf(_sw_t, 0.001),
		"nodes": int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)), "cam": "-"}
	var cam: Camera3D = get_viewport().get_camera_3d()
	if cam != null:
		var p: Vector3 = cam.global_position
		var f: Vector3 = -cam.global_transform.basis.z
		d["cam"] = "pos(%.0f,%.0f,%.0f) look(%.2f,%.2f,%.2f)" % [p.x, p.y, p.z, f.x, f.y, f.z]
	return d


func _swing_fmt(d: Dictionary) -> String:
	return "fps=%.0f worst=%.0fms scale=%.2f draws=%d prims=%.0fk objs=%d script=%.1fms phys=%.1fms physSteps/s=%.0f nodes=%d cam=%s" % [float(d["fps"]),
		float(d["worst_ms"]), float(d["scale"]), int(d["draws"]), float(d["prims_k"]), int(d["objs"]), float(d["script_ms"]), float(d["phys_ms"]),
		float(d["steps_s"]), int(d["nodes"]), String(d["cam"])]


func _swing_tick() -> void:
	var cur: Dictionary = _swing_snap()
	_sw_t = 0.0
	_sw_frames = 0
	_sw_max = 0.0
	_sw_phys0 = Engine.get_physics_frames()
	if _sw_hist.size() >= 4 and _sw_n < SWING_MAX:
		var prev_avg: float = 0.0
		for i in range(_sw_hist.size() - 4, _sw_hist.size()):
			prev_avg += float(_sw_hist[i]["fps"]) / 4.0
		var f: float = float(cur["fps"])
		var up: bool = f >= prev_avg * 2.0 and f >= 35.0
		var down: bool = prev_avg >= 35.0 and f <= prev_avg * 0.5
		if up or down:
			_sw_n += 1
			var last: Dictionary = _sw_hist[_sw_hist.size() - 1]
			push_warning("[FPS SWING %d] %s %.0f -> %.0f fps | قبل: %s | بعد: %s" % [_sw_n, "قفزة لفوق" if up else "هبوط", prev_avg, f, _swing_fmt(last), _swing_fmt(cur)])
	_sw_hist.append(cur)
	if _sw_hist.size() > 8:
		_sw_hist.pop_front()


func _ready() -> void:
	_sc_frame0 = Engine.get_process_frames()


func _process(delta: float) -> void:
	_worst = maxf(_worst, delta)
	_sw_t += delta
	_sw_frames += 1
	_sw_max = maxf(_sw_max, delta)
	if _sw_t >= SWING_WIN:
		_swing_tick()
	_t += delta
	_live_t += delta
	_report_t += delta
	if _census.running:
		var rep: String = _census.step(get_tree())
		if rep != "":
			push_warning(rep)
	elif _report_t >= REPORT_EVERY:
		request_report("دوري (كل %d ثانية، للمقارنة)" % int(REPORT_EVERY))
	if _live_t >= LIVE_EVERY:
		_live_t = 0.0
		if not PerfLogger.recording_active:   # the file write would be a hitch inside the recording
			ErrorLog.save_live()
	if _t < SAMPLE:
		return
	_t = 0.0
	var now: float = float(Time.get_ticks_msec()) / 1000.0
	if not _tex_checked and now > 25.0 and _auto_allowed():   # get_image() reads textures back = a hitch
		_tex_checked = true
		_texture_check()
	if _worst > HITCH_S:
		_warn("HITCH", "a frame took %d ms" % int(_worst * 1000.0))
		if _worst > 0.8:
			request_report("HITCH %d ms" % int(_worst * 1000.0))
	_worst = 0.0
	if int(Engine.get_frames_per_second()) < LOW_FPS:
		_low_secs += 1
		_low_report_t += SAMPLE
		if _low_secs == LOW_FPS_SECS:
			_warn("LOW FPS", "under %d fps for %d s" % [LOW_FPS, LOW_FPS_SECS])
			if _auto_allowed():   # walks the whole tree (11k nodes) = a visible freeze: perf_log only
				_log_node_types()   # the node-type breakdown goes into the log file itself (it used to need perf_log, and NODE GROWTH never fired while the count kept moving)
			_low_report_t = 0.0
			request_report("LOW FPS (fps=%d)" % int(Engine.get_frames_per_second()), true)
		elif _low_secs > LOW_FPS_SECS and _low_report_t >= REPORT_LOW_EVERY:
			_low_report_t = 0.0
			request_report("LOW FPS مستمر (fps=%d)" % int(Engine.get_frames_per_second()))
	else:
		_low_secs = 0
		_low_report_t = 0.0
	var ram_mb: int = int(OS.get_static_memory_usage() / 1048576)
	if _ram_ref_mb < 0 or now - _ram_ref_t >= 60.0:
		if _ram_ref_mb >= 0 and ram_mb - _ram_ref_mb >= RAM_GROWTH_MB:
			_warn("MEMORY GROWTH", "+%d MB in %d s (a leak, or a big load)" % [ram_mb - _ram_ref_mb, int(now - _ram_ref_t)])
		_ram_ref_mb = ram_mb
		_ram_ref_t = now
	var nodes: int = int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	var scn: String = str(get_tree().current_scene.name) if get_tree().current_scene != null else ""
	if scn != _node_scene:   # new scene (menu -> map): the first count includes the whole map load, so measure again
		_node_scene = scn
		_node_base = -1
		_node_stable = 0
		_node_warned = 0
		_node_snap = {}
	if _node_base < 0:
		_node_stable = _node_stable + 1 if absi(nodes - _node_last) < 30 else 0
		_node_last = nodes
		if _node_stable >= NODE_SETTLE:
			_node_base = nodes
			if _auto_allowed():
				_node_snap = _node_types()
	elif nodes - _node_base >= NODE_STEP * (_node_warned + 1):
		_node_warned += 1
		_warn("NODE GROWTH", "%d nodes (+%d since the scene settled)%s" % [nodes, nodes - _node_base, _node_diff()])
	var orphans: int = int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	if orphans >= ORPHAN_WARN and orphans >= _orphan_warned + 100:
		_orphan_warned = orphans
		_warn("ORPHAN NODES", "%d nodes exist outside the scene tree (never added / never freed)" % orphans)
