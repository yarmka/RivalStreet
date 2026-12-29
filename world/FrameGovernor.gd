extends Node
## FrameGovernor - يراقب الأداء الحقيقي على الجهاز ويقول لك أين الاختناق.
##  1. يسجّل زمن كل إطار (آخر 240 إطار) ويحسب المتوسط وأسوأ 1% (هذا الرقم هو اللي تحس به كتقطيع).
##  2. يقيس زمن الـ GPU وزمن تجهيز الرسم على الـ CPU ويقرر: GPU-bound ولا CPU-bound.
##     (القياس يشتغل فقط لما تفعّل "إظهار FPS" من الإعدادات، لأن القياس نفسه له كلفة بسيطة.)
##  3. يعدّ التقطيعات (إطار أطول من ضعف المتوسط) حتى تعرف هل المشكلة ثابتة ولا لحظية.
##  4. إذا اللعبة صارت بالخلفية / فقدت التركيز يخفّض الـ FPS مؤقتاً (يبرّد الجوال، والحرارة هي سبب رئيسي لنزول 120 إلى 30)،
##     ويرجّعه لقيمة الإعدادات أول ما ترجع.
## النص الجاهز تقرأه SettingsScreen عبر stats_text().

const GS = preload("res://ui/GameSettings.gd")

const HISTORY: int = 240
const BACKGROUND_FPS: int = 20

var _ft: PackedFloat32Array = PackedFloat32Array()
var _idx: int = 0
var _count: int = 0
var _hitches: int = 0
var _poll: float = 0.0
var _text: String = ""
var _measuring: bool = false
var _sum: float = 0.0   # running sum of the stored frame times (no loop per frame)
# ---- real-speed meter: the shown FPS is snapped by VSync (60/30/20/15), so the REAL cost of a frame is measured before the VSync wait:
# work_ms = time from the first physics/process call of the frame until the renderer starts drawing (frame_pre_draw).
var _work_t0: int = 0                # usec of the first call this frame (0 = not started)
var _work_sum: float = 0.0           # ms, accumulated over the poll window
var _work_n: int = 0
var _work_worst: float = 0.0
var _data: Dictionary = {}   # numbers for FpsPanel and the dynamic resolution
# ---- real script / physics averages. Performance.TIME_PROCESS / TIME_PHYSICS_PROCESS are the WORST frame of the last second
# (and TIME_PROCESS also contains the wait for the renderer), so they are shown only as "peak".
var _proc_t0: int = 0
var _proc_us: int = 0
var _phys_t0: int = 0
var _phys_us: int = 0
var _frames_n: int = 0


## Runs after every other _process, so (process_frame -> here) is the time of the scripts' _process alone.
class _LastProbe extends Node:
	var done: Callable

	func _process(_d: float) -> void:
		done.call()


func _on_process_frame() -> void:
	_close_physics_step()
	_proc_t0 = Time.get_ticks_usec()


func _on_physics_frame() -> void:
	_close_physics_step()
	_phys_t0 = Time.get_ticks_usec()


## One physics step = scripts + engine physics: from its start to the start of the next step / of the process phase.
func _close_physics_step() -> void:
	if _phys_t0 != 0:
		_phys_us += Time.get_ticks_usec() - _phys_t0
		_phys_t0 = 0


func _on_last_process() -> void:
	if _proc_t0 != 0:
		_proc_us += Time.get_ticks_usec() - _proc_t0
		_proc_t0 = 0
		_frames_n += 1


var _paused: bool = false   # true only while the app is really in the background (APPLICATION_PAUSED)


func _ready() -> void:
	add_to_group("frame_governor")
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = -100
	_ft.resize(HISTORY)
	RenderingServer.frame_pre_draw.connect(_on_pre_draw)
	get_tree().process_frame.connect(_on_process_frame)
	get_tree().physics_frame.connect(_on_physics_frame)
	var last := _LastProbe.new()
	last.done = _on_last_process
	last.process_mode = Node.PROCESS_MODE_ALWAYS
	last.process_priority = 1000000
	add_child(last)


func _physics_process(_delta: float) -> void:
	if _work_t0 == 0:
		_work_t0 = Time.get_ticks_usec()


func _on_pre_draw() -> void:
	if _work_t0 == 0:
		return
	var w: float = float(Time.get_ticks_usec() - _work_t0) / 1000.0
	_work_t0 = 0
	_work_sum += w
	_work_n += 1
	_work_worst = maxf(_work_worst, w)


func _process(delta: float) -> void:
	if _work_t0 == 0:
		_work_t0 = Time.get_ticks_usec()
	var ms: float = delta * 1000.0
	if _count >= 30 and ms > 25.0 and ms > _average() * 2.0:
		_hitches += 1
	if _count >= HISTORY:
		_sum -= _ft[_idx]
	_ft[_idx] = ms
	_sum += ms
	_idx = (_idx + 1) % HISTORY
	_count = mini(_count + 1, HISTORY)
	_poll -= delta
	if _poll <= 0.0:
		_poll = 0.5
		_refresh()


## Physics death-spiral guard (log 2026-12-09: physics_hz=120, 59 ms frames -> 4 physics steps in EVERY frame, each step runs all traffic /
## police / player scripts + Jolt, so physics alone cost 27 ms and made the next frame even longer). When the frame is slow the physics
## rate drops (120 -> 60 -> 30) and max steps per frame is 2; it climbs back only after a long stable stretch. The player's setting stays untouched.
var _pg_slow: int = 0
var _pg_fast: int = 0
var _pg_cap: int = 0   # 0 = no cap (the player's physics_hz is used)


func _physics_guard(_avg_ms: float) -> void:
	# the rate is the player's setting (and AiRate follows it); only the step cap stays, so a slow frame never runs more than 2 steps
	Engine.max_physics_steps_per_frame = 2
	# smart script load (AiRate.load_factor): over budget -> all AI gates slow down a little more, 1.5 s of room -> they speed up again
	var target: float = 1000.0 / float(maxi(Engine.max_fps if Engine.max_fps > 0 else 60, 30))
	if _avg_ms > target * 1.30:
		AiRate.load_factor = minf(AiRate.load_factor + 0.15, AiRate.MAX_LOAD)
	elif _avg_ms < target * 1.08:
		AiRate.load_factor = maxf(AiRate.load_factor - 0.05, 1.0)


func _average() -> float:
	if _count <= 0:
		return 16.6
	return _sum / float(_count)


## سطر أو ثلاثة أسطر جاهزة للعرض (فارغ إذا "إظهار FPS" مطفي).
func stats_text() -> String:
	return _text


## Real numbers (see FpsPanel). Empty while nothing is being measured.
func stats_data() -> Dictionary:
	return _data


func reset_hitches() -> void:
	_hitches = 0


func _refresh() -> void:
	# Safety net: a stray FOCUS_OUT (notification shade, keyboard, system gesture) used to leave the 20 FPS background cap on forever
	# because FOCUS_IN does not always arrive on Android. While the app is not paused the cap is always the player's setting.
	if not _paused and Engine.max_fps != int(GS.get_value("fps_limit")):
		Engine.max_fps = int(GS.get_value("fps_limit"))
	var show: bool = bool(GS.get_value("show_fps"))
	# GPU/CPU render-time measuring has a small cost: only on while the FPS panel is shown
	# (PerfLogger / the isolation test turn it on themselves for their own runs)
	var need: bool = (show or bool(GS.get_value("dynamic_res"))) and not bool(GS.get_value("clean_fps"))   # the dynamic resolution also needs the real numbers
	_set_measuring(need)
	if not need or _count < 5:
		_text = ""
		_data = {}
		_work_sum = 0.0
		_work_n = 0
		_work_worst = 0.0
		_proc_us = 0
		_phys_us = 0
		_frames_n = 0
		return
	var avg: float = _average()
	_physics_guard(avg)
	var sorted: PackedFloat32Array = _ft.slice(0, _count)
	sorted.sort()
	var worst: float = sorted[mini(_count - 1, int(float(_count) * 0.99))] # slowest 1% of frames
	var vp: RID = get_viewport().get_viewport_rid()
	var gpu: float = RenderingServer.viewport_get_measured_render_time_gpu(vp)   # read only here (2x/s): reading it every frame forces a render-thread sync
	var cpu_r: float = RenderingServer.viewport_get_measured_render_time_cpu(vp) + RenderingServer.get_frame_setup_time_cpu()
	var work: float = _work_sum / float(maxi(_work_n, 1))   # real main-thread work per frame (no VSync wait inside)
	var work_worst: float = _work_worst
	_work_sum = 0.0
	_work_n = 0
	_work_worst = 0.0
	var scripts: float = float(_proc_us) / 1000.0 / float(maxi(_frames_n, 1))   # average per frame
	var physics: float = float(_phys_us) / 1000.0 / float(maxi(_frames_n, 1))   # average per frame (all steps)
	var scripts_peak: float = Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
	var physics_peak: float = Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
	_proc_us = 0
	_phys_us = 0
	_frames_n = 0
	var draws: int = int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	var tris: int = int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))
	var mem_mb: float = Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0
	# real speed = the slowest of the three parallel parts (main thread, render thread, GPU); not snapped by VSync
	var real_ms: float = maxf(maxf(work, gpu), maxf(cpu_r, 0.1))
	var who: String = "GPU"
	if work >= gpu and work >= cpu_r:
		who = "CPU: سكربتات+فيزياء" if (scripts + physics) >= work * 0.5 else "CPU: أخرى"
	elif cpu_r > gpu:
		who = "تجهيز الرسم"
	# ---- top 3 consumers (live, no flicker): CPU parts are measured; the GPU time is split between shadows / 3D / UI by what each pass
	# really submitted this frame (viewport render info per pass: draw calls + triangles/2000). The split is an ESTIMATE: the full test gives exact numbers.
	var cand: Array = [["سكربتات", scripts], ["فيزياء", physics], ["تجهيز الرسم CPU", cpu_r]]
	cand.append(["GPU (كامل)", gpu])
	# UI: only a real number (draw calls). There is no per-UI GPU timer, the old "UI ms" was a guess.
	var ui_draws: int = 0
	if show:   # only the FPS panel shows it; reading it syncs with the render thread (2x/s)
		ui_draws = RenderingServer.viewport_get_render_info(vp, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_CANVAS, RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME)
	cand.sort_custom(func(a: Array, b: Array) -> bool: return float(a[1]) > float(b[1]))
	var top3: PackedStringArray = PackedStringArray()
	for i in mini(3, cand.size()):
		top3.append("%d) %s %.1f" % [i + 1, String(cand[i][0]), float(cand[i][1])])
	var snapped: String = ""
	if absf(avg - real_ms) > 4.0 and avg > real_ms:
		snapped = "  ⟵ الفرق = انتظار VSync"
	_data = {"fps_show": 1000.0 / maxf(avg, 0.001), "fps_real": 1000.0 / maxf(real_ms, 0.001), "ms_real": real_ms, "work": work, "gpu": gpu, "cpu_r": cpu_r,
		"scripts": scripts, "physics": physics, "draws": draws, "tris": int(tris / 1000), "mem": mem_mb, "worst": worst, "hitches": _hitches, "who": who, "snapped": snapped != "", "top3": top3, "ui_draws": ui_draws, "scripts_peak": scripts_peak, "physics_peak": physics_peak}
	_text = "عرض %d FPS (%.1f ms)  |  حقيقي %d FPS (%.1f ms)%s\nالاختناق: %s   CPU %.1f (أسوأ %.0f)  GPU %.1f  رسم-CPU %.1f\nسكربت %.1f  فيزياء %.1f  Draw %d  مثلثات %dk  ذاكرة %d MB  أسوأ1%% %.0f ms  تقطيعات %d\nأثقل 3: %s" % [
		int(round(1000.0 / maxf(avg, 0.001))), avg, int(round(1000.0 / maxf(real_ms, 0.001))), real_ms, snapped,
		who, work, work_worst, gpu, cpu_r, scripts, physics, draws, int(tris / 1000), int(mem_mb), worst, _hitches, "   ".join(top3)]


## Where is the time going? (shared by the FPS panel and PerfLogger)
## The GPU limits the frame when it takes most of it; otherwise the biggest CPU part (scripts / physics / render prep) is named.
static func bottleneck(frame_ms: float, gpu: float, cpu_render: float, scripts: float, physics: float) -> String:
	if gpu > 0.05 and gpu >= frame_ms * 0.75:
		return "GPU"
	var best: String = "سكربتات"
	var best_v: float = scripts
	if physics > best_v:
		best = "فيزياء"
		best_v = physics
	if cpu_render > best_v:
		best = "تجهيز الرسم"
		best_v = cpu_render
	if best_v < frame_ms * 0.25:
		return "?"
	return "CPU: " + best


func _set_measuring(on: bool) -> void:
	if on == _measuring:
		return
	_measuring = on
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), on)


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_FOCUS_OUT:
			if OS.get_name() != "Android":   # on Android focus-out also fires for overlays while the game is still on screen
				Engine.max_fps = BACKGROUND_FPS
		NOTIFICATION_APPLICATION_PAUSED:
			_paused = true
			Engine.max_fps = BACKGROUND_FPS
			# Android destroys the window surface while the app is paused: drawing then fails with "A swap chain was not created for the screen"
			# (seen in the crash log right before the session ended). No surface = no drawing.
			RenderingServer.render_loop_enabled = false
		NOTIFICATION_APPLICATION_FOCUS_IN, NOTIFICATION_APPLICATION_RESUMED:
			_paused = false
			RenderingServer.render_loop_enabled = true
			Engine.max_fps = int(GS.get_value("fps_limit"))
			_count = 0 # the first frames after returning are not representative
			_idx = 0
			_sum = 0.0
