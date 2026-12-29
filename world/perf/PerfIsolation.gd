extends "res://world/perf/PerfTests.gd"


# ---- discovery: build the list of tests from what is really in the running scene

func _expandable(n: Node) -> bool:
	if n is VisualInstance3D or n is CollisionObject3D:
		return false
	var c: int = n.get_child_count()
	return c >= 2 and c <= 40


func _build_tests() -> Array:
	var tests: Array = []   # [group, name, Callable -> Dictionary]
	var main: Node = get_parent()
	for c in main.get_children():
		if _is_protected(c):
			continue
		var nd: Node = c
		tests.append(["ميزات اللعبة", "[%s]" % _ar(nd), func() -> Dictionary: return _vanish(nd)])
		if String(nd.name) == "Map":
			for mc in nd.get_children():
				var m1: Node = mc
				tests.append(["أجزاء الخريطة", "الخريطة/%s" % _ar(m1), func() -> Dictionary: return _vanish(m1)])
				if _expandable(m1):
					for sc in m1.get_children():
						var m2: Node = sc
						tests.append(["أجزاء الخريطة", "الخريطة/%s/%s" % [_ar(m1), _ar(m2)], func() -> Dictionary: return _vanish(m2)])
	var G: String = "حسب النوع (في كل المشهد)"
	tests.append([G, "كل MultiMesh (عشب/أشجار/عناصر مكررة)", func() -> Dictionary: return _t_hide(["MultiMeshInstance3D"])])
	var FV: String = "الغابة حسب النوع"
	tests.append([FV, "الغابة: الأشجار فقط تختفي", func() -> Dictionary: return _t_hide_veg("tree")])
	tests.append([FV, "الغابة: أعشاب الـ tufts فقط تختفي", func() -> Dictionary: return _t_hide_veg("tufts_")])
	tests.append([FV, "الغابة: نباتات البيئة (شجيرات/سراخس/أعشاب) فقط تختفي", func() -> Dictionary: return _t_hide_veg("env_")])
	tests.append([FV, "الغابة: الصخور فقط تختفي", func() -> Dictionary: return _t_hide_veg("rock_")])
	tests.append([G, "كل الأضواء الموضعية (Omni/Spot)", func() -> Dictionary: return _t_hide(["OmniLight3D", "SpotLight3D"])])
	tests.append([G, "ظلال كل الأضواء", func() -> Dictionary: return _t_props(["Light3D"], {"shadow_enabled": false})])
	tests.append([G, "كل الأجسام لا تُظلّل (cast_shadow=off)", _t_no_cast_shadow])
	tests.append([G, "كل الجسيمات (GPU/CPU Particles)", func() -> Dictionary: return _t_props(["GPUParticles3D", "CPUParticles3D"], {"emitting": false, "visible": false})])
	tests.append([G, "كل Decal", func() -> Dictionary: return _t_hide(["Decal"])])
	tests.append([G, "كل Label3D / Sprite3D", func() -> Dictionary: return _t_hide(["Label3D", "Sprite3D", "AnimatedSprite3D"])])
	tests.append([G, "كل الخامات الشفافة (Alpha Blend)", func() -> Dictionary: return _t_by_material_kind(2)])
	tests.append([G, "كل الخامات المقصوصة (Alpha Scissor/Hash/discard)", func() -> Dictionary: return _t_by_material_kind(1)])
	tests.append([G, "كل الخامات تتبسّط (رمادي بدون إضاءة)", _t_simple_materials])
	tests.append([G, "كل الشخصيات (Skeleton3D: لاعب + NPC)", func() -> Dictionary: return _t_hide(["Skeleton3D"])])
	tests.append([G, "كل الأنيميشن متوقف (Player/Tree)", func() -> Dictionary: return _t_props(["AnimationPlayer", "AnimationTree"], {"active": false})])
	tests.append([G, "كل الأصوات مؤقتة", func() -> Dictionary: return _t_props(["AudioStreamPlayer", "AudioStreamPlayer2D", "AudioStreamPlayer3D"], {"stream_paused": true})])
	tests.append([G, "كل RayCast / ShapeCast", func() -> Dictionary: return _t_props(["RayCast3D", "ShapeCast3D"], {"enabled": false})])
	tests.append([G, "كل مجسمات التصادم (تختفي كلها)", _t_all_collision])
	tests.append([G, "كل الأجسام الديناميكية RigidBody مجمّدة", func() -> Dictionary: return _t_props(["RigidBody3D"], {"freeze": true})])
	tests.append([G, "الفيزياء كلها متوقفة (PhysicsServer)", _t_physics_off])
	tests.append([G, "الفيزياء 30 هرتز", func() -> Dictionary: return _t_physics_hz(30)])
	tests.append([G, "كل الواجهة (CanvasLayer)", _t_canvas_layers])
	tests.append([G, "كل SubViewport متوقف", func() -> Dictionary: return _t_props(["SubViewport"], {"render_target_update_mode": SubViewport.UPDATE_DISABLED})])
	var UI: String = "عناصر الواجهة (كل طبقة لوحدها)"
	for lyr in get_tree().root.find_children("*", "CanvasLayer", true, false):
		var cl: CanvasLayer = lyr as CanvasLayer
		if cl == null or _is_protected(cl) or not cl.visible:
			continue
		var scr: Variant = cl.get_script()
		var sname: String = (scr as Script).resource_path.get_file() if scr != null else cl.get_class()
		var lname: String = "%s [%s] layer=%d | أبناء=%d" % [String(cl.name), sname, cl.layer, cl.find_children("*", "CanvasItem", true, false).size()]
		tests.append([UI, lname, func() -> Dictionary: return _t_one_layer(cl)])
	var R: String = "الرسوميات والرندر"
	tests.append([R, "ظل الشمس مطفي", func() -> Dictionary: return _t_props(["DirectionalLight3D"], {"shadow_enabled": false})])
	tests.append([R, "ظل الشمس: مسافة 40م", func() -> Dictionary: return _t_props(["DirectionalLight3D"], {"directional_shadow_max_distance": 40.0})])
	tests.append([R, "ظل الشمس: كاسكيد واحد (Orthogonal)", func() -> Dictionary: return _t_props(["DirectionalLight3D"], {"directional_shadow_mode": DirectionalLight3D.SHADOW_ORTHOGONAL})])
	tests.append([R, "أطلس الظل 1024", func() -> Dictionary: return _t_shadow_atlas(1024)])
	tests.append([R, "أطلس الظل 512", func() -> Dictionary: return _t_shadow_atlas(512)])
	tests.append([R, "ظلال قاسية (بدون تنعيم)", _t_hard_shadows])
	tests.append([R, "السماء: خلفية لون ثابت", func() -> Dictionary: return _t_env({"background_mode": Environment.BG_COLOR})])
	tests.append([R, "السماء كلها (خلفية + إضاءة/انعكاس ثابت)", func() -> Dictionary: return _t_env({"background_mode": Environment.BG_COLOR, "ambient_light_source": Environment.AMBIENT_SOURCE_COLOR, "reflected_light_source": Environment.REFLECTION_SOURCE_DISABLED})])
	tests.append([R, "الضباب مطفي", func() -> Dictionary: return _t_env({"fog_enabled": false, "volumetric_fog_enabled": false})])
	tests.append([R, "Glow مطفي", func() -> Dictionary: return _t_env({"glow_enabled": false})])
	tests.append([R, "تعديل الألوان (Adjustments) مطفي", func() -> Dictionary: return _t_env({"adjustment_enabled": false})])
	tests.append([R, "Tonemap خطي", func() -> Dictionary: return _t_env({"tonemap_mode": Environment.TONE_MAPPER_LINEAR})])
	tests.append([R, "SSAO/SSIL/SSR/SDFGI مطفية", func() -> Dictionary: return _t_env({"ssao_enabled": false, "ssil_enabled": false, "ssr_enabled": false, "sdfgi_enabled": false})])
	tests.append([R, "بدون MSAA", func() -> Dictionary: return _t_vp({"msaa_3d": Viewport.MSAA_DISABLED})])
	tests.append([R, "بدون FXAA/TAA", func() -> Dictionary: return _t_vp({"screen_space_aa": Viewport.SCREEN_SPACE_AA_DISABLED, "use_taa": false})])
	tests.append([R, "بدون Debanding", func() -> Dictionary: return _t_vp({"use_debanding": false})])
	tests.append([R, "بدون Anisotropic", func() -> Dictionary: return _t_vp({"anisotropic_filtering_level": Viewport.ANISOTROPY_DISABLED})])
	tests.append([R, "خامات أقل دقة (mipmap bias +2)", func() -> Dictionary: return _t_vp({"texture_mipmap_bias": 2.0})])
	tests.append([R, "بدون Occlusion Culling", func() -> Dictionary: return _t_vp({"use_occlusion_culling": false})])
	tests.append([R, "LOD أقوى (mesh_lod_threshold 4)", func() -> Dictionary: return _t_vp({"mesh_lod_threshold": 4.0})])
	tests.append([R, "LOD أقوى جداً (mesh_lod_threshold 12)", func() -> Dictionary: return _t_vp({"mesh_lod_threshold": 12.0})])
	tests.append([R, "دقة 0.85", func() -> Dictionary: return _t_vp({"scaling_3d_scale": 0.85})])
	tests.append([R, "دقة 0.75", func() -> Dictionary: return _t_vp({"scaling_3d_scale": 0.75})])
	tests.append([R, "دقة 0.6", func() -> Dictionary: return _t_vp({"scaling_3d_scale": 0.6})])
	tests.append([R, "دقة 0.5", func() -> Dictionary: return _t_vp({"scaling_3d_scale": 0.5})])
	tests.append([R, "دقة 0.35", func() -> Dictionary: return _t_vp({"scaling_3d_scale": 0.35})])
	tests.append([R, "بدون أي رسم ثلاثي الأبعاد (الواجهة فقط = أرضية القياس)", func() -> Dictionary: return _t_vp({"disable_3d": true})])
	return tests


# ---- one measurement

var _iso_t0: int = 0
var _iso_work: PackedFloat32Array = PackedFloat32Array()
var _iso_on: bool = false


func _physics_process(_d: float) -> void:
	if _iso_on and _iso_t0 == 0:
		_iso_t0 = Time.get_ticks_usec()


func _on_iso_pre_draw() -> void:
	if _iso_t0 == 0:
		return
	_iso_work.append(float(Time.get_ticks_usec() - _iso_t0) / 1000.0)
	_iso_t0 = 0


func _t_one_layer(cl: CanvasLayer) -> Dictionary:
	if cl == null or not is_instance_valid(cl):
		return {"n": 0, "coll": 0}
	_put(cl, "visible", false)
	return {"n": 1, "coll": 0}


## الفريمات الحقيقية: زمن شغل الفريم قبل انتظار VSync (الـ FPS المعروض يتثبّت على 60/30/20 بسبب VSync الإجباري في أندرويد).
## زمن GPU/CPU-رسم يُقرأ كل 6 إطارات فقط (القراءة كل إطار تجبر الرندر على التزامن وتضخّم الأرقام).
func _measure(vp: RID, pin: bool) -> Dictionary:
	var elapsed: float = 0.0
	var frames: int = 0
	var sum_dt: float = 0.0
	var worst: float = 0.0
	var sum_gpu: float = 0.0
	var sum_cpu: float = 0.0
	var gcount: int = 0
	var sum_draw: float = 0.0
	var sum_tri: float = 0.0
	var sum_script: float = 0.0
	var sum_phys: float = 0.0
	_iso_work.clear()
	_iso_t0 = 0
	_iso_on = true
	RenderingServer.frame_pre_draw.connect(_on_iso_pre_draw)
	while elapsed < ISO_WARMUP + ISO_MEASURE:
		await get_tree().process_frame
		if _iso_t0 == 0:
			_iso_t0 = Time.get_ticks_usec()
		if pin:
			_pin_step()
		var dt: float = get_process_delta_time()
		elapsed += dt
		if elapsed <= ISO_WARMUP:
			_iso_work.clear()
			continue
		frames += 1
		sum_dt += dt
		worst = maxf(worst, dt * 1000.0)
		if frames % 6 == 1:
			sum_gpu += RenderingServer.viewport_get_measured_render_time_gpu(vp)
			sum_cpu += RenderingServer.viewport_get_measured_render_time_cpu(vp) + RenderingServer.get_frame_setup_time_cpu()
			gcount += 1
		sum_draw += _mon(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
		sum_tri += _mon(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)
		sum_script += _mon(Performance.TIME_PROCESS) * 1000.0
		sum_phys += _mon(Performance.TIME_PHYSICS_PROCESS) * 1000.0
	_iso_on = false
	RenderingServer.frame_pre_draw.disconnect(_on_iso_pre_draw)
	var n: float = float(maxi(frames, 1))
	var g: float = float(maxi(gcount, 1))
	var work: float = 0.0
	var wworst: float = 0.0
	if not _iso_work.is_empty():
		for w in _iso_work:
			work += w
		work /= float(_iso_work.size())
		var sw: PackedFloat32Array = _iso_work.duplicate()
		sw.sort()
		wworst = sw[mini(sw.size() - 1, int(float(sw.size()) * 0.99))]
	var gpu: float = sum_gpu / g
	var cpu: float = sum_cpu / g
	var real_ms: float = maxf(maxf(work, gpu), maxf(cpu, 0.1))
	return {
		"fps": n / maxf(sum_dt, 0.001), "fms": sum_dt / n * 1000.0, "worst": worst, "gpu": gpu, "cpu": cpu,
		"draw": sum_draw / n, "tri": sum_tri / n / 1000.0, "script": sum_script / n, "phys": sum_phys / n,
		"work": work, "wworst": wworst, "real_ms": real_ms, "real_fps": 1000.0 / real_ms,
	}


func _fmt_row(name: String, cnt: String, m: Dictionary, base: Dictionary) -> String:
	var s_ms: float = float(base["real_ms"]) - float(m["real_ms"])
	var s_gpu: float = float(base["gpu"]) - float(m["gpu"])
	var s_draw: float = float(base["draw"]) - float(m["draw"])
	var s_cpu: float = (float(base["script"]) + float(base["phys"])) - (float(m["script"]) + float(m["phys"]))
	return "%s | %s | %.0f | %.1f | %.1f | %.1f | %.1f | %.1f | %.1f | %.1f | %.1f | %d | %.0f | %+.1f | %+.1f | %+d | %+.1f" % [
		name, cnt, float(m["fps"]), float(m["real_fps"]), float(m["real_ms"]), float(m["work"]), float(m["gpu"]), float(m["cpu"]),
		float(m["script"]), float(m["phys"]), float(m["wworst"]), int(m["draw"]), float(m["tri"]), s_ms, s_gpu, int(s_draw), s_cpu]


## يبدأ الاختبار الشامل (حوالي 3-5 دقائق). النتيجة تُحفظ تلقائياً عند الانتهاء.
func run_isolation_test() -> void:
	if _iso_running:
		return
	_iso_running = true
	_iso_lines.clear()
	_cls_cache.clear()
	_u.clear()
	var vp: RID = get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp, true)
	var dyn_old: bool = bool(GS.get_value("dynamic_res"))
	GS.set_value("dynamic_res", false)   # الدقة الديناميكية تخرّب القياس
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
	for i in range(3, 0, -1):
		label.text = "الاختبار الشامل يبدأ بعد %d ... لا تحرّك الكاميرا (يستغرق عدة دقائق، لا تقفل اللعبة)" % i
		await get_tree().create_timer(1.0, true, false, true).timeout

	var tests: Array = _build_tests()
	var total: int = tests.size()
	var table: PackedStringArray = PackedStringArray()
	var feature_list: PackedStringArray = PackedStringArray()
	var results: Array[Dictionary] = []   # {name, group, ms, gpu, draw, cpu}
	var base: Dictionary = {}
	var base_list: Array[Dictionary] = []
	var since_ref: int = 9999
	var t_start: int = Time.get_ticks_msec()
	var done: int = 0
	var col_head: String = "الاختبار | عدد | FPS معروض (VSync) | FPS حقيقي | زمن حقيقي ms | شغل-CPU ms | GPU ms | رسم-CPU ms | سكربتات ms | فيزياء ms | أسوأ1% ms | Draw | مثلثات k | توفير الحقيقي ms | توفير GPU ms | توفير Draw | توفير سكربت+فيزياء ms"
	var last_group: String = ""
	var ti: int = 0
	while ti <= total:
		# المرجع: في البداية وكل REF_EVERY اختبار وفي النهاية
		var need_ref: bool = since_ref >= REF_EVERY or ti == total
		if need_ref:
			label.text = "المرجع (الوضع الحالي) ... %d/%d" % [done, total]
			base = await _measure(vp, false)
			base_list.append(base)
			table.append("")
			table.append("[مرجع] الوضع الحالي بدون أي تعديل (يُقاس كل %d اختبار)" % REF_EVERY)
			table.append(_fmt_row("المرجع", "-", base, base))
			since_ref = 0
			if ti == total:
				break
		var t: Array = tests[ti]
		if String(t[0]) != last_group:
			last_group = String(t[0])
			table.append("")
			table.append("######## %s ########" % last_group)
			table.append(col_head)
		var tname: String = String(t[1])
		var elapsed_s: float = float(Time.get_ticks_msec() - t_start) / 1000.0
		var eta: float = elapsed_s / float(maxi(done, 1)) * float(total - done) if done > 0 else float(total) * (ISO_WARMUP + ISO_MEASURE + 0.2)
		label.text = "اختبار %d/%d | باقي حوالي %d ثانية\n%s" % [ti + 1, total, int(eta), tname]
		_u.clear()
		var info: Dictionary = (t[2] as Callable).call()
		var cnt: int = int(info.get("n", 0))
		var pin: bool = int(info.get("coll", 0)) > 0
		if cnt == 0:
			_undo_all()
			table.append("%s | تم التخطي: ما فيه عناصر من هذا النوع في المشهد الحالي" % tname)
		else:
			if pin:
				_pin_begin()
			var m: Dictionary = await _measure(vp, pin)
			if pin:
				_pin_end()
			_undo_all()
			_force_uncapped()
			var cnt_txt: String = ("%d%s" % [cnt, " (+تصادم %d)" % int(info["coll"]) if int(info["coll"]) > 0 else ""]) if cnt > 0 else "-"
			table.append(_fmt_row(tname, cnt_txt, m, base))
			feature_list.append("%s | %s | %s" % [String(t[0]), tname, cnt_txt])
			results.append({
				"name": tname, "group": String(t[0]), "ms": float(base["real_ms"]) - float(m["real_ms"]), "gpu": float(base["gpu"]) - float(m["gpu"]),
				"draw": float(base["draw"]) - float(m["draw"]),
				"cpu": (float(base["script"]) + float(base["phys"])) - (float(m["script"]) + float(m["phys"]))})
		_force_uncapped()
		done += 1
		since_ref += 1
		ti += 1
		if done % 10 == 0:
			_write("user://perf_logs/rivalstreet_fulltest_partial.txt", "\n".join(table))

	# ---- summary
	var out: PackedStringArray = PackedStringArray()
	out.append("======== اختبار الأداء الشامل ========")
	out.append("كل ميزة تُطفأ بالكامل (رسم + معالجة + مجسمات التصادم) ثم يرجع كل شيء. التوفير = المرجع - الاختبار (موجب = كانت تكلّف).")
	out.append("السقف والـ vsync وDynamic Res أُطفئت أثناء الاختبار حتى يظهر الفرق الحقيقي. مدة القياس: %.1f ثانية لكل اختبار." % ISO_MEASURE)
	out.append("عدد الاختبارات: %d | المدة الكلية: %d ثانية" % [total, int(float(Time.get_ticks_msec() - t_start) / 1000.0)])
	var b0: Dictionary = base_list[0]
	out.append("VSync: طُلب إيقافه، لكن أندرويد/Vulkan قد يفرضه (لو ظهر تحذير swap_chain_resize في اللوق فهو مفروض): لذلك FPS المعروض يثبت على 30/60، والمعتمد هو FPS الحقيقي (زمن الشغل قبل انتظار VSync).")
	out.append("نسخة: debug=%s | محرر=%s  (القياس الدقيق يكون بنسخة Release)" % [str(OS.is_debug_build()), str(Engine.is_editor_hint())])
	out.append("المرجع الأول: FPS معروض %.0f | FPS حقيقي %.1f (زمن %.1f ms = شغل-CPU %.1f / GPU %.1f / رسم-CPU %.1f) | أسوأ1%% %.1f ms | سكربتات %.1f | فيزياء %.1f | Draw %d | مثلثات %.0fk" % [
		float(b0["fps"]), float(b0["real_fps"]), float(b0["real_ms"]), float(b0["work"]), float(b0["gpu"]), float(b0["cpu"]), float(b0["wworst"]),
		float(b0["script"]), float(b0["phys"]), int(b0["draw"]), float(b0["tri"])])
	var bl: Dictionary = base_list[base_list.size() - 1]
	var drift: float = (float(bl["real_ms"]) - float(b0["real_ms"])) / maxf(float(b0["real_ms"]), 0.001) * 100.0
	out.append("المرجع الأخير: FPS حقيقي %.1f | زمن %.1f ms | الانحراف %+.0f%% %s" % [float(bl["real_fps"]), float(bl["real_ms"]), drift,
		"(كبير: الجوال سخن أو تغيّر المشهد، اعتمد على التوفير النسبي لكل مرجع)" if absf(drift) > 15.0 else "(مستقر)"])
	var noise: Dictionary = {"ms": 0.0, "gpu": 0.0, "draw": 0.0, "cpu": 0.0}
	var lo: Dictionary = {"ms": 1e9, "gpu": 1e9, "draw": 1e9, "cpu": 1e9}
	var hi: Dictionary = {"ms": -1e9, "gpu": -1e9, "draw": -1e9, "cpu": -1e9}
	for bb in base_list:
		var vals: Dictionary = {"ms": float(bb["real_ms"]), "gpu": float(bb["gpu"]), "draw": float(bb["draw"]), "cpu": float(bb["script"]) + float(bb["phys"])}
		for k in vals:
			lo[k] = minf(float(lo[k]), float(vals[k]))
			hi[k] = maxf(float(hi[k]), float(vals[k]))
	for k in noise:
		noise[k] = float(hi[k]) - float(lo[k])
	out.append("ضجيج المراجع (فرق أعلى/أقل مرجع): زمن %.1f ms | GPU %.1f ms | سكربت+فيزياء %.1f ms | Draw %.0f. أي توفير أقل منها يُعلَّم ⚠ (غير موثوق)." % [float(noise["ms"]), float(noise["gpu"]), float(noise["cpu"]), float(noise["draw"])])
	var verdict: String = FG.bottleneck(float(b0["real_ms"]), float(b0["gpu"]), float(b0["cpu"]), float(b0["script"]), float(b0["phys"]))
	if verdict == "GPU":
		verdict = "GPU-bound (كرت الشاشة هو الاختناق)"
	elif verdict.begins_with("CPU") or verdict == "?" or verdict == "سكربتات" or verdict == "فيزياء" or verdict == "تجهيز الرسم":
		verdict = "CPU/غير محدد: " + verdict
	if float(b0["gpu"]) <= 0.05:
		verdict = "غير معروف (زمن GPU غير متاح على هذا الجهاز: اعتمد على الزمن الحقيقي وDraw)"
	out.append("التشخيص: " + verdict)
	var rank_defs: Array = [["توفير الزمن الحقيقي ms", "ms"], ["توفير GPU ms", "gpu"], ["توفير Draw calls", "draw"], ["توفير سكربت+فيزياء ms", "cpu"]]
	for rd in rank_defs:
		var key: String = String(rd[1])
		var sorted_res: Array[Dictionary] = results.duplicate()
		sorted_res.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a[key]) > float(b[key]))
		out.append("")
		out.append("---- أكبر 12 مصدر حسب %s ----" % String(rd[0]))
		for i in range(mini(12, sorted_res.size())):
			var r: Dictionary = sorted_res[i]
			if float(r[key]) <= 0.0:
				break
			out.append("%d) %s  [%s] : %+.1f%s" % [i + 1, String(r["name"]), String(r["group"]), float(r[key]), "  ⚠ ضمن الضجيج" if float(r[key]) < float(noise[key]) else ""])
	out.append("")
	out.append("---- الجدول الكامل ----")
	out.append_array(table)
	_iso_lines = out

	# ---- restore everything + auto save
	GS.set_value("dynamic_res", dyn_old)
	Engine.max_fps = fps_old
	if DisplayServer.window_get_vsync_mode() != vsync_old:   # same mode again = swap chain rebuilt for nothing
		DisplayServer.window_set_vsync_mode(vsync_old)
	GS.apply_graphics(get_tree())
	RenderingServer.viewport_set_measure_render_time(vp, false)
	label.text = "انتهى الاختبار. جاري الحفظ التلقائي ..."
	var save_msg: String = _auto_save()
	label.text = "انتهى الاختبار.\n" + save_msg
	_say("انتهى الاختبار الشامل. " + save_msg)
	await get_tree().create_timer(7.0, true, false, true).timeout
	overlay.queue_free()
	_protect.clear()
	_iso_running = false


# ---- automatic save of the test result (no dialogs)

func build_test_report() -> String:
	var o: PackedStringArray = _header_lines("RivalStreet full performance test")
	o.append("")
	o.append_array(_iso_lines)
	return "\n".join(o)


## Saves the finished test to Downloads/Documents when allowed, ALWAYS a copy inside the game's user folder, and the text to the clipboard.
func _auto_save() -> String:
	var text: String = build_test_report()
	var fname: String = "rivalstreet_fulltest_%s.txt" % Time.get_datetime_string_from_system().replace(":", "-").replace("T", "_")
	var saved: PackedStringArray = PackedStringArray()
	for dir_type in [OS.SYSTEM_DIR_DOWNLOADS, OS.SYSTEM_DIR_DOCUMENTS]:
		var d: String = OS.get_system_dir(dir_type)
		if d.is_empty():
			continue
		var p: String = d.path_join(fname)
		if _write(p, text) and FileAccess.file_exists(p):
			saved.append(p)
			break
	DirAccess.make_dir_recursive_absolute("user://perf_logs")
	var pu: String = "user://perf_logs/" + fname
	if _write(pu, text):
		saved.append(ProjectSettings.globalize_path(pu))
	DisplayServer.clipboard_set(text)
	if saved.is_empty():
		last_test_path = ""
		return "ما قدرت أحفظ الملف، لكن النتيجة منسوخة للحافظة (الصقها في أي تطبيق)."
	last_test_path = saved[0]
	return "تم الحفظ تلقائياً:\n" + "\n".join(saved) + "\n(ونسخة بالحافظة)"
