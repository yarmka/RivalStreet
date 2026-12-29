extends "res://world/perf/PerfApi.gd"
## التسجيل الصامت: زر واحد يبدأ/يوقف، وزر "حفظ" يكتب كل شيء في ملف.
## - ما فيه أي قياس رندر (لا GPU ولا CPU-render): فقط زمن كل إطار من ساعة النظام + عيّنة خفيفة كل ثانية في الذاكرة.
## - أثناء التسجيل: الحفظ الحي لسجل الأخطاء والـcensus ساكتين (GameMonitor يسأل PerfLogger.recording_active).
## - الإطارات اللي اللعبة فيها موقوفة أو الإعدادات مفتوحة ما تنحسب.
## - الملف يتكتب مرة وحدة، لما تضغط "حفظ" (بعدها التسجيل يوقف).


func _ready() -> void:
	add_to_group("perf_logger")
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = -101


func _notification(what: int) -> void:
	if what == NOTIFICATION_OS_MEMORY_WARNING and _recording and _device != null:
		_device.memory_warning(_now())


## يضيف حدث مكتوب للّوق (يتجاهل إذا التسجيل مطفي).
static func mark(tree: SceneTree, text: String) -> void:
	var n: Node = tree.get_first_node_in_group("perf_logger")
	if n != null:
		n.call("add_event", text)


func add_event(text: String) -> void:
	if not _recording:
		return
	_events.append([_now(), text])
	if _events.size() > MAX_EVENTS:
		_events.pop_front()


func is_recording() -> bool:
	return _recording


func has_recording() -> bool:
	return not _samples.is_empty() or not _frames.is_empty()


func sample_count() -> int:
	return _samples.size()


## كم ثانية مسجّلة فعلاً (بدون وقت الإيقاف / الإعدادات).
func recorded_seconds() -> float:
	var total: float = 0.0
	for f in _frames:
		total += f
	return total / 1000.0


var _last_us: int = 0
var _skip_next: bool = false
var _last_avg_ms: float = 33.3


func _now() -> float:
	return float(Time.get_ticks_msec() - _t0_ms) / 1000.0


## زر "ابدأ / أوقف التسجيل".
func toggle_recording() -> void:
	if _recording:
		stop_recording()
	else:
		start_recording()


func start_recording() -> void:
	if _recording or is_testing():
		return
	_samples.clear()
	_frames = PackedFloat32Array()
	_hitches.clear()
	_ring.clear()
	_causes.clear()
	_dumps.clear()
	_last_dump = -999.0
	_pipe_last = _pipelines()
	_res_time.clear()
	_res_last = ""
	_pos_last = Vector3.INF
	_auto_path = false
	_scan = Scan.new()
	_scan.start(get_tree())
	_device = Device.new()
	_cost_us = 0
	_auto_t = 0.0
	_graph_layer = CanvasLayer.new()
	_graph_layer.layer = 90
	_graph = Graph.new()
	_graph_layer.add_child(_graph)
	add_child(_graph_layer)
	GameMonitor.fr_us = {}
	ResourceTrace.last_frame = {}
	_events.clear()
	_scopes = PackedStringArray()
	_blocked_s = 0.0
	_was_blocked = false
	_skip_next = false
	_last_us = Time.get_ticks_usec()
	_last_avg_ms = 33.3
	_scope_t = 0.0
	_t0_ms = Time.get_ticks_msec()
	_rec_start_s = float(_t0_ms) / 1000.0
	_rec_wall_start = Time.get_datetime_string_from_system()
	_reset_acc()
	ResourceTrace.set_enabled(true)
	ResourceTrace.reset()   # the trace of this recording only
	GameMonitor.scope_report(16.7)   # empties the timers so the first snapshot only has this recording
	_events.append([0.0, "بدأ التسجيل"])
	_recording = true
	recording_active = true
	_say("التسجيل شغّال. العب عادي، ولما تخلص افتح الإعدادات واضغط حفظ")


func stop_recording() -> void:
	if not _recording:
		return
	_end_path()
	if _scan != null:
		_scan.stop()
	if _graph_layer != null:
		_graph_layer.queue_free()
		_graph_layer = null
		_graph = null
	_take_scope_snapshot("آخر التسجيل")
	_events.append([_now(), "توقف التسجيل"])
	_recording = false
	recording_active = false
	_say("التسجيل متوقف (%d ثانية). اضغط حفظ" % int(recorded_seconds()))


func _ui_blocking() -> bool:
	if get_tree().paused:
		return true
	var st: Node = get_tree().get_first_node_in_group("settings_screen")
	return st != null and st.has_method("is_open") and bool(st.call("is_open"))


## مسار آلي ثابت: كاميرا تدور نفس الدائرة (نصف قطر 150م حول مركز الخريطة) لمدة 60 ثانية.
func start_path() -> void:
	if _recording or is_testing():
		return
	_old_cam = get_viewport().get_camera_3d()
	if _old_cam == null:
		return
	start_recording()
	_auto_path = true
	_path_t = 0.0
	_path_cam = Camera3D.new()
	_path_cam.far = _old_cam.far
	_path_cam.fov = 75.0
	add_child(_path_cam)
	_move_path(0.0)
	_path_cam.make_current()
	add_event("بدأ المسار الآلي")


func _move_path(delta: float) -> void:
	_path_t += delta
	var a: float = TAU * _path_t / PATH_S
	var pos := Vector3(cos(a) * 150.0, 35.0, sin(a) * 150.0)
	_path_cam.look_at_from_position(pos, pos + Vector3(-sin(a), -0.25, cos(a)), Vector3.UP)


func _end_path() -> void:
	if _path_cam == null:
		return
	if is_instance_valid(_old_cam):
		_old_cam.make_current()
	_path_cam.queue_free()
	_path_cam = null


func _process(delta: float) -> void:
	if not _recording:
		return
	# real wall-clock time between frames: Godot's `delta` is smoothed / capped, so a 4 s freeze shows up as ~90 ms in it
	var now_us: int = Time.get_ticks_usec()
	var real_ms: float = float(now_us - _last_us) / 1000.0
	_last_us = now_us
	var blocked: bool = _ui_blocking()
	if blocked != _was_blocked:
		_was_blocked = blocked
		_events.append([_now(), "الإعدادات/الإيقاف مفتوح (لا يُحسب)" if blocked else "رجع اللعب"])
		_reset_acc()
		_skip_next = true
	var pipe: int = _pipelines()
	var new_pipes: int = maxi(pipe - _pipe_last, 0)
	_pipe_last = pipe
	var timers: Dictionary = GameMonitor.fr_us
	GameMonitor.fr_us = {}
	if blocked:
		_ring.clear()
		_blocked_s += delta
		return
	if _skip_next:   # the first frame after the settings closed contains the whole time they were open
		_skip_next = false
		return
	if _now() < SKIP_S:   # تسخين: ما ينحسب
		_reset_acc()
		return
	var ms: float = real_ms
	var res: String = "scale %.2f / max_fps %d" % [get_viewport().scaling_3d_scale, Engine.max_fps]
	if res != _res_last:
		if _res_last != "":
			add_event("تغيّرت الدقة/الحد: " + res)
		_res_last = res
	_res_time[res] = float(_res_time.get(res, 0.0)) + ms / 1000.0
	if _path_cam != null:
		_move_path(ms / 1000.0)
	var cost_t0: int = Time.get_ticks_usec()
	_graph.push(ms)
	var t: float = _now()
	_ring.append([t, ms, timers])
	_scan.frame(ms, timers)
	_device.frame(ms, get_tree())
	while not _ring.is_empty() and t - float(_ring[0][0]) > RING_S:
		_ring.pop_front()
	if _frames.size() < MAX_FRAMES:
		_frames.append(ms)
	_acc_list.append(ms)
	var lf: Dictionary = ResourceTrace.last_frame
	if not lf.is_empty():
		_acc_phase += Vector3(float(lf["proc"]), float(lf["phys"]), float(lf["rest"]))
	_acc_time += ms / 1000.0
	_acc_frames += 1
	_acc_sum += ms
	_acc_max = maxf(_acc_max, ms)
	_acc_min = minf(_acc_min, ms)
	if ms > HITCH_MS and _hitches.size() < MAX_HITCHES:
		_hitches.append(Vector2(t, ms))
		var cause: Dictionary = ResourceTrace.last_frame.duplicate()
		cause["pipes"] = new_pipes
		_causes.append(cause)
		if ms >= BIG_HITCH_MS and _dumps.size() < MAX_DUMPS and t - _last_dump >= RING_S:
			_last_dump = t
			_dumps.append(_ring_text(t, ms))
	if _acc_time >= TICK:
		_take_sample()
		_scope_t += TICK
		if _scope_t >= SCOPE_EVERY:
			_scope_t = 0.0
			_take_scope_snapshot("")
	_cost_us += Time.get_ticks_usec() - cost_t0
	_auto_t += ms / 1000.0
	if _auto_t >= AUTOSAVE_S:
		_auto_t = 0.0
		_autosave()
	if _path_cam != null and _path_t >= PATH_S:
		stop_recording()


## يلخّص مؤقتات آخر 3 ثواني: مجموع كل دالة وأسوأ إطار لها وحصتها في إطار التقطيعة.
func _ring_text(t: float, ms: float) -> String:
	var sum: Dictionary = {}
	var worst: Dictionary = {}
	for f in _ring:
		var d: Dictionary = f[2]
		for k in d:
			sum[k] = int(sum.get(k, 0)) + int(d[k])
			worst[k] = maxi(int(worst.get(k, 0)), int(d[k]))
	var keys: Array = sum.keys()
	keys.sort_custom(func(a: Variant, b: Variant) -> bool: return int(worst[a]) > int(worst[b]))
	var now: Dictionary = _ring[-1][2]
	var out: String = "[t=%.2f] تقطيعة %.0f ms (%d إطار قبلها)" % [t, ms, _ring.size() - 1]
	for k in keys.slice(0, 8):
		out += "\n   %s: بإطار التقطيعة %.1f ms | أسوأ إطار %.1f ms | مجموع %.1f ms" % [k, float(now.get(k, 0)) / 1000.0, float(worst[k]) / 1000.0, float(sum[k]) / 1000.0]
	if keys.is_empty():
		out += "\n   لا توجد مؤقتات دوال في هذه الفترة"
	return out


func _pipelines() -> int:
	var n: float = 0.0
	for m in [Performance.PIPELINE_COMPILATIONS_CANVAS, Performance.PIPELINE_COMPILATIONS_MESH, Performance.PIPELINE_COMPILATIONS_SURFACE,
			Performance.PIPELINE_COMPILATIONS_DRAW, Performance.PIPELINE_COMPILATIONS_SPECIALIZATION]:
		n += Performance.get_monitor(m)
	return int(n)


## عنق الزجاجة للعيّنة: "سلس" إذا المتوسط ضمن 60 FPS، وإلا أكبر مرحلة.
func _bottleneck(avg_ms: float) -> String:
	if avg_ms <= 17.5:
		return "سلس"
	if _acc_phase == Vector3.ZERO:
		return "غير معروف"
	if _acc_phase.y >= _acc_phase.x and _acc_phase.y >= _acc_phase.z:
		return "فيزياء"
	return "سكربت" if _acc_phase.x >= _acc_phase.z else "رندر/GPU"


## حفظ دوري احتياطي (لو انهارت اللعبة). الإطار اللي بعده ما ينحسب لأنه يتضمن زمن الكتابة.
func _autosave() -> void:
	_autosaving = true
	var text: String = str(call("build_report"))
	_autosaving = false
	var f := FileAccess.open(AUTOSAVE_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(text)
	add_event("حفظ تلقائي: " + ProjectSettings.globalize_path(AUTOSAVE_PATH))
	_skip_next = true


func _reset_acc() -> void:
	_acc_phase = Vector3.ZERO
	_acc_time = 0.0
	_acc_frames = 0
	_acc_sum = 0.0
	_acc_max = 0.0
	_acc_min = 1.0e9
	_acc_list = PackedFloat32Array()


func _mon(m: Performance.Monitor) -> float:
	return float(Performance.get_monitor(m))


func _take_scope_snapshot(tag: String) -> void:
	var txt: String = GameMonitor.scope_report(maxf(_last_avg_ms, 0.001))
	if txt == "":
		return
	_scopes.append("[t=%.0f s%s]\n%s" % [_now(), (" " + tag) if tag != "" else "", txt])


func _take_sample() -> void:
	var avg_ms: float = _acc_sum / float(maxi(_acc_frames, 1))
	_last_avg_ms = avg_ms
	var sorted: PackedFloat32Array = _acc_list.duplicate()
	sorted.sort()
	var p99: float = sorted[mini(sorted.size() - 1, int(float(sorted.size()) * 0.99))] if sorted.size() > 0 else 0.0
	var cam: Camera3D = get_viewport().get_camera_3d()
	var cp: Vector3 = cam.global_position if cam != null else Vector3.ZERO
	var now_s: float = _now()
	var speed: float = 0.0
	if _pos_last != Vector3.INF:
		speed = cp.distance_to(_pos_last) / maxf(now_s - _t_last, 0.001)
	_pos_last = cp
	_t_last = now_s
	var s: Dictionary = {
		"t": _now(),
		"fps": float(_acc_frames) / maxf(_acc_time, 0.001),
		"avg_ms": avg_ms,
		"max_ms": _acc_max,
		"min_ms": _acc_min,
		"p99_ms": p99,
		"script_ms": _mon(Performance.TIME_PROCESS) * 1000.0,
		"phys_ms": _mon(Performance.TIME_PHYSICS_PROCESS) * 1000.0,
		"draws": int(_mon(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
		"objects": int(_mon(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)),
		"tris_k": _mon(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME) / 1000.0,
		"nodes": int(_mon(Performance.OBJECT_NODE_COUNT)),
		"orphans": int(_mon(Performance.OBJECT_ORPHAN_NODE_COUNT)),
		"objs": int(_mon(Performance.OBJECT_COUNT)),
		"ram_mb": _mon(Performance.MEMORY_STATIC) / 1048576.0,
		"vram_mb": _mon(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0,
		"tex_mb": _mon(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0,
		"buf_mb": _mon(Performance.RENDER_BUFFER_MEM_USED) / 1048576.0,
		"p3d_active": int(_mon(Performance.PHYSICS_3D_ACTIVE_OBJECTS)),
		"p3d_pairs": int(_mon(Performance.PHYSICS_3D_COLLISION_PAIRS)),
		"p3d_islands": int(_mon(Performance.PHYSICS_3D_ISLAND_COUNT)),
		"traffic": get_tree().get_nodes_in_group("traffic_cars").size(),
		"police": get_tree().get_nodes_in_group("police_cars").size(),
		"bottleneck": _bottleneck(avg_ms),
		"scenario": "مسار آلي" if _path_cam != null else Ctx.scenario(get_tree(), cp),
		"weather": Ctx.weather(get_tree()),
		"hour": Ctx.hour(get_tree()),
		"speed": speed,
		"npc": get_tree().get_nodes_in_group("npc").size(),
		"cam_x": cp.x, "cam_y": cp.y, "cam_z": cp.z,
		"scale3d": get_viewport().scaling_3d_scale,
	}
	if _samples.size() < MAX_SAMPLES:
		_samples.append(s)
	_reset_acc()


func _col(v: Variant) -> String:
	if v is float:
		return "%.2f" % float(v)
	return str(v)
