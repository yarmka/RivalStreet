extends "res://world/perf/PerfRecord.gd"


func build_report() -> String:
	var o: PackedStringArray = PackedStringArray()
	o.append_array(_header_lines("RivalStreet performance recording"))
	o.append("")
	if recorded_seconds() < 60.0:
		o.append("⚠ التسجيل أقل من 60 ثانية، النتائج مو موثوقة")
	o.append("أول %.0f ثواني مستبعدة" % SKIP_S)
	var per_frame: float = float(_cost_us) / 1000.0 / float(maxi(_frames.size(), 1))
	o.append("تكلفة الأداة: %.3f ms بالإطار (تقريبية، بدون ResourceTrace والمؤقتات) + مسح المشهد %.0f ms كل مرة مجموعها" % [per_frame, _scan.scan_cost_ms if _scan != null else 0.0])
	o.append("")
	if _device != null:
		o.append_array(_device.diagnosis(_samples, _causes, _hitch_kind, _scan.sys_us, _frames.size()))
		o.append("")
	o.append_array(_summary())
	o.append("")
	o.append_array(_quality_lines())
	o.append("")
	o.append("---- وقت كل مستوى دقة (scale3d / حد FPS) ----")
	for k in _res_time:
		o.append("%s: %.1f ثانية" % [k, float(_res_time[k])])
	o.append("")
	for part in [Ctx.windows(_samples), Ctx.heatmap(_samples), Ctx.correlations(_samples),
			PackedStringArray() if _autosaving else Ctx.compare(_rec_wall_start, _auto_path, _frames, _samples, _hitches.size())]:
		o.append_array(part)
		o.append("")
	if _scan != null:
		o.append_array(_scan.report(_samples))
		o.append("")
	if _device != null:
		o.append_array(_device.report(_samples, _scan.sys_us, _frames.size()))
		o.append("")
	o.append("---- العيّنات (كل %.0f ثانية) ----" % TICK)
	o.append(",".join(COLUMNS))
	for s in _samples:
		var row: PackedStringArray = PackedStringArray()
		for c in COLUMNS:
			row.append(_col(s[c]))
		o.append(",".join(row))
	o.append("")
	o.append("---- التقطيعات (إطار > %d ms): الوقت ثانية, الزمن ms ----" % int(HITCH_MS))
	if _hitches.is_empty():
		o.append("لا يوجد")
	for i in _hitches.size():
		o.append(_hitch_text(i))
	o.append("")
	o.append("---- أنواع التقطيعات ----")
	var kinds: Dictionary = {}
	for c in _causes:
		var kind: String = _hitch_kind(c)
		kinds[kind] = int(kinds.get(kind, 0)) + 1
	for k in kinds:
		o.append("%s: %d" % [k, int(kinds[k])])
	o.append(_periodic_text())
	o.append("")
	o.append("---- مؤقتات آخر %.0f ثواني قبل التقطيعات الكبيرة (>= %.0f ms) ----" % [RING_S, BIG_HITCH_MS])
	if _dumps.is_empty():
		o.append("لا يوجد")
	for d in _dumps:
		o.append(d)
	o.append("")
	o.append("---- الأحداث ----")
	for e in _events:
		o.append("%.2f  %s" % [float(e[0]), str(e[1])])
	o.append("")
	o.append("---- تحذيرات الأداء من سجل اللعبة أثناء التسجيل ([PERF] / [FPS SWING] ...) ----")
	var warns: PackedStringArray = ErrorLog.perf_entries(_rec_start_s)
	if warns.is_empty():
		o.append("لا يوجد")
	for w in warns:
		o.append(w)
	o.append("")
	o.append("---- مؤقتات الدوال (GameMonitor.t0/t1): كم ياخذ كل نظام من الإطار ----")
	if _scopes.is_empty():
		o.append("لا يوجد")
	for sc in _scopes:
		o.append(sc)
	o.append("")
	o.append("---- تتبع الموارد (ResourceTrace): من أنشأ ماذا، من حمّل ماذا، وماذا يتسرّب ----")
	o.append(ResourceTrace.report_text(_rec_start_s))
	o.append("")
	o.append("---- أزمنة الإطارات مضغوطة (%d إطار): base64 ثم zstd، كل إطار uint16 بوحدة 0.1ms ----" % _frames.size())
	var raw := PackedByteArray()
	raw.resize(_frames.size() * 2)
	for i in _frames.size():
		raw.encode_u16(i * 2, mini(int(_frames[i] * 10.0), 65535))
	o.append("الحجم قبل الضغط: %d بايت" % raw.size())
	if not raw.is_empty():
		o.append(Marshalls.raw_to_base64(raw.compress(FileAccess.COMPRESSION_ZSTD)))
	return "\n".join(o)


func _hitch_kind(c: Dictionary) -> String:
	if int(c.get("pipes", 0)) > 0:
		return "تجميع shaders"
	if not c.has("proc"):
		return "غير معروف"
	var p: float = float(c["proc"])
	var f: float = float(c["phys"])
	var r: float = float(c["rest"])
	if f >= p and f >= r:
		return "فيزياء"
	if p >= r:
		return "سكربت"
	return "رندر/محرك"


## سطر التقطيعة: الوقت والزمن والتصنيف والتحميل/الإنشاء والأحداث خلال ±1 ثانية.
func _hitch_text(i: int) -> String:
	var h: Vector2 = _hitches[i]
	var c: Dictionary = _causes[i]
	var line: String = "%.2f, %.1f | %s" % [h.x, h.y, _hitch_kind(c)]
	if int(c.get("pipes", 0)) > 0:
		line += " | pipelines جديدة %d" % int(c["pipes"])
	if c.has("proc"):
		line += " (سكربت %.0f / فيزياء %.0f / رندر %.0f)" % [float(c["proc"]), float(c["phys"]), float(c["rest"])]
		if int(c["births"]) > 0:
			line += " | عقد جديدة %d" % int(c["births"])
		for pair in [["loads", "load"], ["scopes", "إنشاء"], ["slow", "دوال بطيئة"]]:
			if str(c[pair[0]]) != "":
				line += " | %s: %s" % [pair[1], c[pair[0]]]
	var near: PackedStringArray = PackedStringArray()
	for e in _events:
		if absf(float(e[0]) - h.x) <= 1.0 and near.size() < 5:
			near.append("%s (%+.1fs)" % [e[1], float(e[0]) - h.x])
	if not near.is_empty():
		line += " | أحداث: " + "، ".join(near)
	return line


## يبحث عن فترة ثابتة P: كم تقطيعة بعدها تقطيعة ثانية بعد P ثانية (±0.15)، مقارنة بالصدفة.
func _periodic_text() -> String:
	var n: int = mini(_hitches.size(), 400)
	if n < 5:
		return "التقطيع الدوري: العيّنة قليلة"
	var times: PackedFloat32Array = PackedFloat32Array()
	for i in n:
		times.append(_hitches[i].x)
	var span: float = maxf(times[n - 1] - times[0], 1.0)
	var best_p: float = 0.0
	var best_score: float = 0.0
	var best_hits: int = 0
	for step in range(5, 601):   # 0.5 s .. 60 s
		var p: float = float(step) * 0.1
		if p > span / 3.0:
			break
		var hits: int = 0
		var possible: int = 0
		for t in times:
			if t + p > times[n - 1] + 0.15:
				break
			possible += 1
			var j: int = times.bsearch(t + p - 0.15)
			if j < n and times[j] <= t + p + 0.15:
				hits += 1
		if hits < 4:
			continue
		var chance: float = minf(float(n) / span * 0.3, 1.0)
		var rate: float = float(hits) / float(possible)
		var score: float = rate - chance
		if rate >= 0.5 and rate >= chance * 2.0 and score > best_score + 0.02:
			best_score = score
			best_p = p
			best_hits = hits
	if best_p == 0.0:
		return "التقطيع الدوري: ما فيه نمط واضح"
	return "التقطيع الدوري: كل %.1f ثانية تقريباً (%d تكرار) — راجع Timer أو مهمة دورية" % [best_p, best_hits]


## توزيع أزمنة الإطارات، نسبة jank، الوقت تحت 60/30، والتذبذب بين الإطارات.
func _quality_lines() -> PackedStringArray:
	var o: PackedStringArray = PackedStringArray(["---- جودة الإطارات ----"])
	var n: int = _frames.size()
	if n < 2:
		o.append("العيّنة قليلة")
		return o
	var sorted: PackedFloat32Array = _frames.duplicate()
	sorted.sort()
	var median: float = sorted[n >> 1]
	var edges: Array[float] = [8.4, 16.9, 22.0, 33.8, 50.0, 100.0, 250.0]
	var bins: PackedInt32Array = PackedInt32Array()
	bins.resize(edges.size() + 1)
	var total: float = 0.0
	var under60: float = 0.0
	var under30: float = 0.0
	var jank: int = 0
	var deltas: PackedFloat32Array = PackedFloat32Array()
	var dsum: float = 0.0
	var dbig: int = 0
	for i in n:
		var ms: float = _frames[i]
		var b: int = 0
		while b < edges.size() and ms > edges[b]:
			b += 1
		bins[b] += 1
		total += ms
		if ms > 16.9:
			under60 += ms
		if ms > 33.8:
			under30 += ms
		if ms > maxf(median * 2.0, 25.0):
			jank += 1
		if i > 0:
			var d: float = absf(ms - _frames[i - 1])
			deltas.append(d)
			dsum += d
			if d > 8.0:
				dbig += 1
	var low: float = 0.0
	for b in bins.size():
		var label: String = "> %.0f" % low if b == edges.size() else "%.0f-%.0f" % [low, edges[b]]
		o.append("%s ms: %d (%.1f%%)" % [label, bins[b], 100.0 * float(bins[b]) / float(n)])
		if b < edges.size():
			low = edges[b]
	o.append("Jank (أطول من ضعف الوسيط و25ms): %d = %.2f%%" % [jank, 100.0 * float(jank) / float(n)])
	o.append("من وقت اللعب: تحت 60 FPS = %.1f%% | تحت 30 FPS = %.1f%%" % [100.0 * under60 / total, 100.0 * under30 / total])
	deltas.sort()
	o.append("التذبذب عن الإطار السابق: متوسط %.1f ms | p95 = %.1f ms | قفزات أكبر من 8ms = %.1f%%" % [
		dsum / float(deltas.size()), deltas[int(float(deltas.size() - 1) * 0.95)], 100.0 * float(dbig) / float(deltas.size())])
	return o


## Device / renderer / settings header shared by the live log and the full test report.
func _header_lines(title: String) -> PackedStringArray:
	var o: PackedStringArray = PackedStringArray()
	o.append("================ %s ================" % title)
	o.append("التاريخ: " + Time.get_datetime_string_from_system())
	o.append("Godot: " + str(Engine.get_version_info().get("string", "?")))
	o.append("نسخة البناء: %s%s | الرام الكلية: %.0f MB" % [str(ProjectSettings.get_setting("application/config/version", "?")),
		" (debug)" if OS.is_debug_build() else "", float(OS.get_memory_info().get("physical", 0)) / 1048576.0])
	o.append("واجهة الرسم: %s | الدرايفر: %s" % [RenderingServer.get_video_adapter_api_version(), " ".join(OS.get_video_adapter_driver_info())])
	o.append("النظام: %s %s | الجهاز: %s" % [OS.get_name(), OS.get_version(), OS.get_model_name()])
	o.append("المعالج: %s (%d أنوية)" % [OS.get_processor_name(), OS.get_processor_count()])
	o.append("كرت الشاشة: %s | %s" % [RenderingServer.get_video_adapter_name(), RenderingServer.get_video_adapter_vendor()])
	o.append("الرندر: %s" % str(ProjectSettings.get_setting("rendering/renderer/rendering_method", "?")))
	o.append("الشاشة: %s | معدل التحديث: %.0f Hz | حد FPS الحالي: %d" % [str(DisplayServer.window_get_size()), DisplayServer.screen_get_refresh_rate(), Engine.max_fps])
	var scn: Node = get_tree().current_scene
	o.append("المشهد: " + (str(scn.scene_file_path) if scn != null else "?"))
	o.append("وضع التشغيل: داخل المحرر=%s | نسخة Debug=%s" % [str(OS.has_feature("editor")), str(OS.is_debug_build())])
	o.append_array(_texture_audit())
	var pl: Node3D = get_tree().get_first_node_in_group("player") as Node3D
	if pl != null:
		o.append("اللاعب: " + str(pl.global_position))
	o.append("")
	o.append("---- الإعدادات ----")
	GS.ensure_loaded()
	var keys: Array = GS.DEFAULTS.keys()
	keys.sort()
	for k in keys:
		o.append("%s = %s" % [str(k), str(GS.get_value(str(k)))])
	return o


func _summary() -> PackedStringArray:
	var o: PackedStringArray = PackedStringArray()
	o.append("---- الملخص ----")
	var n: int = _frames.size()
	if n == 0:
		o.append("لا توجد إطارات مسجّلة (اضغط ابدأ التسجيل والعب قليلاً)")
		return o
	o.append("بدأ التسجيل: %s | المدة المحسوبة: %.0f ثانية (%d إطار) | وقت الإيقاف/الإعدادات المستبعد: %.0f ثانية" % [_rec_wall_start, recorded_seconds(), n, _blocked_s])
	var sorted: PackedFloat32Array = _frames.duplicate()
	sorted.sort()
	var sum: float = 0.0
	var under_17: int = 0
	var under_34: int = 0
	var h100: int = 0
	var h250: int = 0
	for f in _frames:
		sum += f
		if f <= 16.8:
			under_17 += 1
		if f <= 33.4:
			under_34 += 1
		if f > 100.0:
			h100 += 1
		if f > 250.0:
			h250 += 1
	var avg: float = sum / float(n)
	var p99: float = sorted[mini(n - 1, int(float(n) * 0.99))]
	var p999: float = sorted[mini(n - 1, int(float(n) * 0.999))]
	o.append("FPS: متوسط %.1f | أسوأ 1%% %.1f | أسوأ 0.1%% %.1f" % [1000.0 / maxf(avg, 0.001), 1000.0 / maxf(p99, 0.001), 1000.0 / maxf(p999, 0.001)])
	o.append("زمن الإطار: متوسط %.1f ms | وسيط %.1f ms | أسوأ إطار %.1f ms" % [avg, sorted[n / 2], sorted[n - 1]])
	o.append("إطارات أسرع من 16.7 ms (60 FPS): %.0f%% | أسرع من 33 ms (30 FPS): %.0f%%" % [float(under_17) * 100.0 / float(n), float(under_34) * 100.0 / float(n)])
	o.append("التقطيعات: أكثر من %d ms = %d | أكثر من 100 ms = %d | أكثر من 250 ms = %d" % [int(HITCH_MS), _hitches.size(), h100, h250])
	if not _samples.is_empty():
		var sum_script: float = 0.0
		var sum_phys: float = 0.0
		var sum_draw: float = 0.0
		var peak_ram: float = 0.0
		var peak_vram: float = 0.0
		var peak_nodes: int = 0
		for s in _samples:
			sum_script += float(s["script_ms"])
			sum_phys += float(s["phys_ms"])
			sum_draw += float(s["draws"])
			peak_ram = maxf(peak_ram, float(s["ram_mb"]))
			peak_vram = maxf(peak_vram, float(s["vram_mb"]))
			peak_nodes = maxi(peak_nodes, int(s["nodes"]))
		var m: float = float(_samples.size())
		o.append("سكربتات %.1f ms | فيزياء %.1f ms | Draw calls (متوسط) %d" % [sum_script / m, sum_phys / m, int(sum_draw / m)])
		o.append("ذروة: RAM %.0f MB | VRAM %.0f MB | عقد %d" % [peak_ram, peak_vram, peak_nodes])
	o.append("ملاحظة: التسجيل ما يقيس زمن الـGPU (القياس نفسه يثقّل اللعبة). لزمن الـGPU استعمل اختبار GPU.")
	return o


# ------------------------------------------------------------------ saving to the device

func _say(msg: String) -> void:
	last_status = msg
	status_changed.emit(msg)


func _file_name() -> String:
	return "rivalstreet_perf_%s.txt" % Time.get_datetime_string_from_system().replace(":", "-").replace("T", "_")


func _write(path: String, text: String) -> bool:
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(text)
	f.close()
	return true


## ينسخ النص للحافظة (تلصقه في أي تطبيق أو ترسله لي مباشرة).
func copy_to_clipboard() -> void:
	if not has_recording():
		_say("ما فيه شيء مسجّل بعد")
		return
	DisplayServer.clipboard_set(build_report())
	_say("تم نسخ اللوق للحافظة (%d عيّنة)" % _samples.size())


## زر "تحميل اللوق".
func download_log() -> void:
	if _recording:
		stop_recording()   # الحفظ يوقف التسجيل أولاً حتى ما يدخل وقت الحفظ في القياس
	if not has_recording():
		_say("ما فيه شيء مسجّل بعد: اضغط ابدأ التسجيل والعب قليلاً")
		return
	var text: String = build_report()
	var fname: String = _file_name()
	if OS.get_name() == "Android":
		OS.request_permissions()   # للأندرويد القديم (9 وأقل)؛ في الجديد يتجاهلها
	# 1) مجلد التنزيلات / المستندات مباشرة
	for dir_type in [OS.SYSTEM_DIR_DOWNLOADS, OS.SYSTEM_DIR_DOCUMENTS]:
		var d: String = OS.get_system_dir(dir_type)
		if d.is_empty():
			continue
		var p: String = d.path_join(fname)
		if _write(p, text) and FileAccess.file_exists(p):
			_say("تم الحفظ: " + p)
			return
	# 2) نافذة "حفظ باسم" الخاصة بالنظام (على الأندرويد الجديد تحفظ في أي مكان تختاره)
	if DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		_pending_name = fname
		_pending_text = text
		var start_dir: String = OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS)
		DisplayServer.file_dialog_show("حفظ لوق الأداء", start_dir, fname, false, DisplayServer.FILE_DIALOG_MODE_SAVE_FILE,
			PackedStringArray(["*.txt ; Text"]), Callable(self, "_on_save_dialog"))
		_say("اختر مكان الحفظ من النافذة...")
		return
	_fallback_save(text, fname)


func _on_save_dialog(status: bool, paths: PackedStringArray, _filter: int) -> void:
	if status and paths.size() > 0:
		if _write(paths[0], _pending_text):
			_say("تم الحفظ: " + paths[0])
			_pending_text = ""
			return
	var t: String = _pending_text
	_pending_text = ""
	_fallback_save(t, _pending_name)


## آخر حل: نسخة داخل اللعبة + نسخ للحافظة، وتخبرك بالمسار.
func _fallback_save(text: String, fname: String) -> void:
	DisplayServer.clipboard_set(text)
	var dir_path: String = "user://perf_logs"
	DirAccess.make_dir_recursive_absolute(dir_path)
	var p: String = dir_path.path_join(fname)
	if _write(p, text):
		_say("ما قدرت أحفظ في التنزيلات. نسخت اللوق للحافظة (الصقه في أي تطبيق)، ونسخة داخل اللعبة: " + ProjectSettings.globalize_path(p))
	else:
		_say("ما قدرت أحفظ الملف. اللوق انسخ للحافظة، الصقه في أي تطبيق.")
