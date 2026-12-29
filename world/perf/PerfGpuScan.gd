extends "res://world/perf/PerfIsolation.gd"
## فحص الـGPU الشامل: يطفي كل شيء "حبة حبة" (كل شيدر، كل مجسم مكرر، كل ضوء، كل SubViewport، كل طبقة واجهة،
## كل إعداد رندر) ويقيس كم يوفّر من زمن الـGPU. النتيجة تنكتب داخل سجل اللعبة نفسه (علامة [GPU SCAN]) وتنحفظ كملف.
## القياس يستعمل نفس أدوات الاختبار الشامل (إطفاء مؤقت ثم رجوع كل شيء)، لكن الترتيب والتقرير كله على زمن GPU.

const GPU_WARMUP: float = 0.35
const GPU_MEASURE: float = 1.1
const GPU_REF_EVERY: int = 8
const GPU_MAX_SHADERS: int = 40
const GPU_MAX_MESHES: int = 30
const GPU_MAX_LIGHTS: int = 20
const GPU_MAX_VIEWPORTS: int = 20
const GPU_CHUNK: int = 5500
const GPU_COUNTDOWN: int = 10   # seconds between the button and the first measurement (time to close the menu and stand still)
# اختبارات الاختبار الشامل اللي ما لها علاقة بالـGPU (فيزياء/صوت/تصادم) نتخطاها لتوفير الوقت
const GPU_SKIP_WORDS: Array[String] = []   # nothing is skipped: every item is turned off one by one


func _gpu_measure(vp: RID, pin: bool) -> Dictionary:
	var elapsed: float = 0.0
	var frames: int = 0
	var gsum: float = 0.0
	var gmax: float = 0.0
	var csum: float = 0.0
	var gcount: int = 0
	var dsum: float = 0.0
	var tsum: float = 0.0
	var dtsum: float = 0.0
	while elapsed < GPU_WARMUP + GPU_MEASURE:
		await get_tree().process_frame
		if pin:
			_pin_step()
		var dt: float = get_process_delta_time()
		elapsed += dt
		if elapsed <= GPU_WARMUP:
			continue
		frames += 1
		dtsum += dt
		if frames % 3 == 1:   # قراءة زمن الـGPU كل إطار تجبر الرندر على التزامن وتضخّم الأرقام
			var g: float = RenderingServer.viewport_get_measured_render_time_gpu(vp)
			gsum += g
			gmax = maxf(gmax, g)
			csum += RenderingServer.viewport_get_measured_render_time_cpu(vp) + RenderingServer.get_frame_setup_time_cpu()
			gcount += 1
		dsum += _mon(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
		tsum += _mon(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)
	var n: float = float(maxi(frames, 1))
	var gc: float = float(maxi(gcount, 1))
	return {"ms": dtsum / n * 1000.0, "gpu": gsum / gc, "gmax": gmax, "cpu": csum / gc, "draw": dsum / n, "tri": tsum / n / 1000.0, "fps": n / maxf(dtsum, 0.001)}


# ---- tests that are specific to the GPU (discovered from the running scene)

func _gpu_shader_key(m: Material) -> String:
	if m is ShaderMaterial:
		var sh: Shader = (m as ShaderMaterial).shader
		if sh == null:
			return "ShaderMaterial (بدون شيدر)"
		return "شيدر: " + (sh.resource_path.get_file() if sh.resource_path != "" else "inline#%d" % sh.get_instance_id())
	var k: int = _mat_kind(m)
	return "StandardMaterial [%s]" % ["معتمة", "مقصوصة alpha", "شفافة blend"][clampi(k, 0, 2)]


func _gpu_nodes_visible(n: Node) -> bool:
	return n is Node3D and (n as Node3D).is_visible_in_tree()


func _t_nodes(list: Array) -> Dictionary:
	var cnt: int = 0
	for g in list:
		if is_instance_valid(g):
			_put(g, "visible", false)
			if g is VisualInstance3D:
				_put(g, "layers", 0)
			cnt += 1
	return {"n": cnt, "coll": 0}


func _t_viewport_off(sv: SubViewport) -> Dictionary:
	if sv == null or not is_instance_valid(sv):
		return {"n": 0, "coll": 0}
	_put(sv, "render_target_update_mode", SubViewport.UPDATE_DISABLED)
	return {"n": 1, "coll": 0}


func _gpu_extra_tests() -> Array:
	var tests: Array = []
	var S: String = "كل شيدر/نوع خامة لوحده"
	var by_shader: Dictionary = {}
	var by_mesh: Dictionary = {}
	for g in _all("GeometryInstance3D"):
		if not _gpu_nodes_visible(g):
			continue
		var gi: GeometryInstance3D = g as GeometryInstance3D
		for m in _mats_of(gi):
			var key: String = _gpu_shader_key(m)
			if not by_shader.has(key):
				by_shader[key] = []
			if not (by_shader[key] as Array).has(gi):
				(by_shader[key] as Array).append(gi)
		if gi is MeshInstance3D and (gi as MeshInstance3D).mesh != null:
			var ms: Mesh = (gi as MeshInstance3D).mesh
			var mk: String = ms.resource_path.get_file() if ms.resource_path != "" else "mesh#%d" % ms.get_instance_id()
			if not by_mesh.has(mk):
				by_mesh[mk] = []
			(by_mesh[mk] as Array).append(gi)
	var shader_keys: Array = by_shader.keys()
	shader_keys.sort_custom(func(a: Variant, b: Variant) -> bool: return (by_shader[a] as Array).size() > (by_shader[b] as Array).size())
	for i in range(mini(GPU_MAX_SHADERS, shader_keys.size())):
		var sk: String = String(shader_keys[i])
		var arr: Array = by_shader[sk]
		tests.append([S, "%s (%d مجسم)" % [sk, arr.size()], func() -> Dictionary: return _t_nodes(arr)])
	var M: String = "كل مجسم مكرر لوحده (حسب ملف المجسم)"
	var mesh_keys: Array = by_mesh.keys()
	mesh_keys.sort_custom(func(a: Variant, b: Variant) -> bool: return (by_mesh[a] as Array).size() > (by_mesh[b] as Array).size())
	for i in range(mini(GPU_MAX_MESHES, mesh_keys.size())):
		var mk2: String = String(mesh_keys[i])
		var arr2: Array = by_mesh[mk2]
		tests.append([M, "%s (x%d)" % [mk2, arr2.size()], func() -> Dictionary: return _t_nodes(arr2)])
	var L: String = "كل ضوء لوحده"
	var li: int = 0
	for l in _all("Light3D"):
		var lt: Light3D = l as Light3D
		if lt == null or not lt.is_visible_in_tree() or li >= GPU_MAX_LIGHTS:
			continue
		li += 1
		var lname: String = "%s [%s] ظل=%s" % [String(lt.name), lt.get_class(), "نعم" if lt.shadow_enabled else "لا"]
		tests.append([L, lname, func() -> Dictionary: return _t_nodes([lt])])
	var V: String = "كل SubViewport لوحده (كاميرات المرايا/المعاينات/الخريطة المصغرة)"
	var vi: int = 0
	for v in _all("SubViewport"):
		var sv: SubViewport = v as SubViewport
		if sv == null or sv.render_target_update_mode == SubViewport.UPDATE_DISABLED or vi >= GPU_MAX_VIEWPORTS:
			continue
		vi += 1
		var vname: String = "%s | %dx%d | تحديث=%d" % [String(sv.get_path()).right(60), sv.size.x, sv.size.y, int(sv.render_target_update_mode)]
		tests.append([V, vname, func() -> Dictionary: return _t_viewport_off(sv)])
	return tests


func _gpu_all_tests() -> Array:
	var tests: Array = []
	for t in _build_tests():
		var skip: bool = false
		for w in GPU_SKIP_WORDS:
			if String(t[1]).contains(w):
				skip = true
				break
		if not skip:
			tests.append(t)
	tests.append_array(_gpu_extra_tests())
	return tests


func _gpu_row(name: String, cnt: String, m: Dictionary, base: Dictionary) -> String:
	return "%s | %s | فريم %.1f ms (يوفّر %+.1f) | GPU %.1f ms (يوفّر %+.1f) | Draw %d (%+d) | مثلثات %.0fk (%+.0fk)" % [name, cnt, float(m["ms"]), float(base["ms"]) - float(m["ms"]), float(m["gpu"]), float(base["gpu"]) - float(m["gpu"]),
		int(m["draw"]), int(float(base["draw"]) - float(m["draw"])), float(m["tri"]), float(base["tri"]) - float(m["tri"])]


## يبدأ فحص الـGPU الشامل (حوالي 3-6 دقائق حسب المشهد). النتيجة تنكتب في السجل وتنحفظ كملف.
func run_gpu_scan() -> void:
	if _iso_running or _recording:
		return
	_iso_running = true
	_iso_lines.clear()
	_cls_cache.clear()
	_u.clear()
	var vp: RID = get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp, true)
	var dyn_old: bool = bool(GS.get_value("dynamic_res"))
	GS.set_value("dynamic_res", false)
	var fps_old: int = Engine.max_fps
	var vsync_old: DisplayServer.VSyncMode = DisplayServer.window_get_vsync_mode()
	_force_uncapped()
	var overlay: CanvasLayer = CanvasLayer.new()
	overlay.layer = 200
	var label: Label = Label.new()
	label.position = Vector2(30, 14)
	label.add_theme_font_size_override("font_size", 24)
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 8)
	overlay.add_child(label)
	get_tree().root.add_child(overlay)
	_protect.clear()
	_protect[overlay] = true
	for fgn in get_tree().get_nodes_in_group("frame_governor"):
		_protect[fgn] = true
	var settings_node: Node = get_parent().get_node_or_null("SettingsScreen")
	if settings_node != null:
		_protect[settings_node] = true
	for i in range(GPU_COUNTDOWN, 0, -1):
		label.text = "اختبار GPU يبدأ بعد %d ثانية ... قِف في المكان اللي تبغى تقيسه ولا تحرّك الكاميرا" % i
		await get_tree().create_timer(1.0, true, false, true).timeout

	var tests: Array = _gpu_all_tests()
	var total: int = tests.size()
	var t_start: int = Time.get_ticks_msec()
	var results: Array[Dictionary] = []
	var table: PackedStringArray = PackedStringArray()
	var refs: Array[Dictionary] = []
	var base: Dictionary = {}
	var since_ref: int = 9999
	var done: int = 0
	var ti: int = 0
	var last_group: String = ""
	var by_name: Dictionary = {}
	while ti <= total:
		if since_ref >= GPU_REF_EVERY or ti == total:
			label.text = "المرجع ... %d/%d" % [done, total]
			base = await _gpu_measure(vp, false)
			refs.append(base)
			table.append("")
			table.append("[مرجع] " + _gpu_row("الوضع الحالي بدون تعديل", "-", base, base))
			since_ref = 0
			if ti == total:
				break
		var t: Array = tests[ti]
		if String(t[0]) != last_group:
			last_group = String(t[0])
			table.append("")
			table.append("######## %s ########" % last_group)
		var tname: String = String(t[1])
		var eta: float = float(Time.get_ticks_msec() - t_start) / 1000.0 / float(maxi(done, 1)) * float(total - done) if done > 0 else float(total) * (GPU_WARMUP + GPU_MEASURE)
		label.text = "فحص GPU %d/%d | باقي حوالي %d ثانية\n%s" % [ti + 1, total, int(eta), tname]
		_u.clear()
		var info: Dictionary = (t[2] as Callable).call()
		var cnt: int = int(info.get("n", 0))
		var pin: bool = int(info.get("coll", 0)) > 0
		if cnt == 0:
			_undo_all()
			table.append("%s | تم التخطي: ما فيه عناصر من هذا النوع" % tname)
		else:
			if pin:
				_pin_begin()
			var m: Dictionary = await _gpu_measure(vp, pin)
			if pin:
				_pin_end()
			_undo_all()
			_force_uncapped()
			var cnt_txt: String = str(cnt)
			table.append(_gpu_row(tname, cnt_txt, m, base))
			var r: Dictionary = {"name": tname, "group": String(t[0]), "n": cnt_txt, "ms": float(base["ms"]) - float(m["ms"]), "gpu": float(base["gpu"]) - float(m["gpu"]), "abs": float(m["gpu"]),
				"draw": float(base["draw"]) - float(m["draw"]), "tri": float(base["tri"]) - float(m["tri"])}
			results.append(r)
			by_name[tname] = r
		_force_uncapped()
		done += 1
		since_ref += 1
		ti += 1

	# ---- التقرير
	var b0: Dictionary = refs[0]
	var lo: float = 1e9
	var hi: float = -1e9
	for rb in refs:
		lo = minf(lo, float(rb["gpu"]))
		hi = maxf(hi, float(rb["gpu"]))
	var noise: float = hi - lo
	var out: PackedStringArray = PackedStringArray()
	out.append("======== فحص الـGPU الشامل ========")
	out.append("كل عنصر يُطفأ لوحده ثم يرجع. التوفير = المرجع - بدونه (موجب = هذا العنصر ياخذ هالمقدار من الفريم أو الـGPU).")
	out.append("الجهاز: %s | %s | عدد الفحوصات: %d | المدة: %d ثانية" % [OS.get_model_name(), RenderingServer.get_video_adapter_name(), total, int(float(Time.get_ticks_msec() - t_start) / 1000.0)])
	out.append("المرجع: GPU %.1f ms (أسوأ إطار %.1f) | رسم-CPU %.1f ms | Draw %d | مثلثات %.0fk | FPS %.0f" % [float(b0["gpu"]), float(b0["gmax"]), float(b0["cpu"]), int(b0["draw"]), float(b0["tri"]), float(b0["fps"])])
	out.append("ضجيج القياس بين المراجع (GPU): %.1f ms (أي توفير أقل منه يُعلَّم ⚠ وغير موثوق)" % noise)
	# الأرضية: بدون 3D
	var floor_r: Dictionary = by_name.get("بدون أي رسم ثلاثي الأبعاد (الواجهة فقط = أرضية القياس)", {})
	if not floor_r.is_empty():
		out.append("الواجهة (UI) لوحدها بدون أي 3D: GPU %.1f ms  => العالم ثلاثي الأبعاد يأخذ %.1f ms، والواجهة تأخذ %.1f ms" % [float(floor_r["abs"]), float(floor_r["gpu"]), float(floor_r["abs"])])
	# تشخيص: هل الاختناق في عدد البكسلات (fill) أو في أشياء ثابتة؟
	var half_r: Dictionary = by_name.get("دقة 0.5", {})
	if not half_r.is_empty() and float(b0["gpu"]) > 0.05:
		var ratio: float = float(half_r["abs"]) / float(b0["gpu"])
		var diag: String = "عدد البكسلات (fragment/overdraw/شيدرات/شفافيات/بوست-بروسيسنق): نزول الدقة إلى النصف نزّل الـGPU إلى %.0f%% من الأصل" % (ratio * 100.0) if ratio < 0.65 else "مو عدد البكسلات: نزول الدقة للنصف ما غيّر إلا %.0f%%. الاختناق في أشياء ثابتة (ظلال، SubViewports، تمريرات ثابتة، vertex/مثلثات)" % ((1.0 - ratio) * 100.0)
		out.append("التشخيص: " + diag)
	if float(b0["gpu"]) <= 0.05:
		out.append("تنبيه: زمن GPU غير متاح على هذا الجهاز، النتائج غير مفيدة (اعتمد على اختبار الأداء الشامل).")
	# الترتيب: مرة على زمن الفريم الكامل ومرة على الـGPU
	for rk in [["ms", "زمن الفريم الكامل (كل شيء)"], ["gpu", "زمن الـGPU"]]:
		var key: String = String(rk[0])
		var ranked: Array[Dictionary] = results.duplicate()
		ranked.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a[key]) > float(b[key]))
		out.append("")
		out.append("---- كل عنصر وكم ياخذ من %s (مرتب، أول 40) ----" % String(rk[1]))
		var shown: int = 0
		for r2 in ranked:
			if float(r2[key]) <= 0.05:
				break
			shown += 1
			if shown > 40:
				break
			out.append("%d) %s  [%s] x%s : %.1f ms%s" % [shown, String(r2["name"]), String(r2["group"]), String(r2["n"]), float(r2[key]),
				"  ⚠ ضمن الضجيج" if float(r2[key]) < noise else ""])
		if shown == 0:
			out.append("ما فيه عنصر وفّر أكثر من 0.05 ms.")
	out.append("")
	out.append("---- الجدول الكامل ----")
	out.append_array(table)
	_iso_lines = out

	# ---- رجوع كل شيء + حفظ + كتابة في السجل
	GS.set_value("dynamic_res", dyn_old)
	Engine.max_fps = fps_old
	if DisplayServer.window_get_vsync_mode() != vsync_old:   # same mode again = swap chain rebuilt for nothing
		DisplayServer.window_set_vsync_mode(vsync_old)
	GS.apply_graphics(get_tree())
	RenderingServer.viewport_set_measure_render_time(vp, false)
	label.text = "انتهى الفحص. جاري الحفظ ..."
	var save_msg: String = _auto_save()
	_write_gpu_log(out)
	label.text = "انتهى فحص الـGPU وانكتب في السجل.\n" + save_msg
	_say("انتهى فحص الـGPU. " + save_msg)
	await get_tree().create_timer(7.0, true, false, true).timeout
	overlay.queue_free()
	_protect.clear()
	_iso_running = false


## يكتب التقرير داخل سجل اللعبة (ErrorLog يلتقط push_warning) على قطع، كل قطعة تبدأ بـ [GPU SCAN].
func _write_gpu_log(lines: PackedStringArray) -> void:
	var text: String = "\n".join(lines)
	var part: int = 1
	var pos: int = 0
	while pos < text.length():
		var end: int = mini(pos + GPU_CHUNK, text.length())
		if end < text.length():
			var nl: int = text.rfind("\n", end)
			if nl > pos:
				end = nl
		push_warning("[GPU SCAN %d] %s" % [part, text.substr(pos, end - pos)])
		pos = end + 1
		part += 1
