extends "res://world/perf/PerfRecord.gd"


func build_report() -> String:
	var o: PackedStringArray = PackedStringArray()
	o.append_array(_header_lines("RivalStreet performance log"))
	o.append("")
	o.append_array(_summary())
	if not _iso_lines.is_empty():
		o.append("")
		o.append_array(_iso_lines)
	o.append("")
	o.append("---- العيّنات (كل %.1f ثانية) ----" % TICK)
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
	for h in _hitches:
		o.append("%.2f, %.1f" % [h.x, h.y])
	o.append("")
	o.append("---- الأحداث ----")
	for e in _events:
		o.append("%.2f  %s" % [float(e[0]), str(e[1])])
	return "\n".join(o)


## Device / renderer / settings header shared by the live log and the full test report.
func _header_lines(title: String) -> PackedStringArray:
	var o: PackedStringArray = PackedStringArray()
	o.append("================ %s ================" % title)
	o.append("التاريخ: " + Time.get_datetime_string_from_system())
	o.append("Godot: " + str(Engine.get_version_info().get("string", "?")))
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
	if _samples.is_empty():
		o.append("لا توجد عيّنات (فعّل التسجيل والعب قليلاً)")
		return o
	var n: int = _samples.size()
	var fps: PackedFloat32Array = PackedFloat32Array()
	var sum_fps: float = 0.0
	var sum_gpu: float = 0.0
	var sum_cpu: float = 0.0
	var sum_draw: float = 0.0
	var sum_script: float = 0.0
	var sum_phys: float = 0.0
	var worst_ms: float = 0.0
	var peak_ram: float = 0.0
	var peak_vram: float = 0.0
	var avg_ms: float = 0.0
	for s in _samples:
		fps.append(float(s["fps"]))
		sum_fps += float(s["fps"])
		sum_gpu += float(s["gpu_ms"])
		sum_cpu += float(s["cpu_ms"])
		sum_draw += float(s["draws"])
		sum_script += float(s["script_ms"])
		sum_phys += float(s["phys_ms"])
		avg_ms += float(s["avg_ms"])
		worst_ms = maxf(worst_ms, float(s["max_ms"]))
		peak_ram = maxf(peak_ram, float(s["ram_mb"]))
		peak_vram = maxf(peak_vram, float(s["vram_mb"]))
	fps.sort()
	avg_ms /= float(n)
	var gpu: float = sum_gpu / float(n)
	var verdict: String = FG.bottleneck(avg_ms, gpu, sum_cpu / float(n), sum_script / float(n), sum_phys / float(n))
	if verdict == "GPU":
		verdict = "GPU-bound (كرت الشاشة هو الاختناق)"
	elif verdict.begins_with("CPU"):
		verdict += " (المعالج هو الاختناق)"
	elif gpu <= 0.05:
		verdict = "غير معروف (زمن GPU غير متاح على هذا الجهاز)"
	o.append("المدة المسجّلة: %.0f ثانية (%d عيّنة)" % [recorded_seconds(), n])
	o.append("FPS: متوسط %.1f | أدنى %.1f | أسوأ 5%% %.1f | أعلى %.1f" % [sum_fps / float(n), fps[0], fps[mini(n - 1, int(float(n) * 0.05))], fps[n - 1]])
	o.append("زمن الإطار: متوسط %.1f ms | أسوأ إطار %.1f ms" % [avg_ms, worst_ms])
	o.append("GPU %.1f ms | رسم-CPU %.1f ms | سكربتات %.1f ms | فيزياء %.1f ms" % [gpu, sum_cpu / float(n), sum_script / float(n), sum_phys / float(n)])
	o.append("Draw calls (متوسط): %d" % int(sum_draw / float(n)))
	o.append("ذروة الذاكرة: RAM %.0f MB | VRAM %.0f MB" % [peak_ram, peak_vram])
	o.append("عدد التقطيعات: %d" % _hitches.size())
	o.append("التشخيص: " + verdict)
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
	if _samples.is_empty():
		_say("ما فيه شيء مسجّل بعد")
		return
	DisplayServer.clipboard_set(build_report())
	_say("تم نسخ اللوق للحافظة (%d عيّنة)" % _samples.size())


## زر "تحميل اللوق".
func download_log() -> void:
	if _samples.is_empty() and _iso_lines.is_empty():
		_say("ما فيه شيء مسجّل بعد: فعّل التسجيل والعب قليلاً")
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
