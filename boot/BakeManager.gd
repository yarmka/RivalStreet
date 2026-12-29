extends RefCounted
## المدير الموحّد للخبز: يشغّل على شاشة التحميل كل خبز كان يتأجل لوقت اللعب (سطوح الشوارع + مسارات المرور والمشاة + البرك + الثلج + حركات الشخصيات)،
## يحفظه في user://baked/ (الطقس: weather/، السطوح: surface/) ويعيده فقط إذا تغيّر تخطيط الأرض أو رقم النسخة.

const BakeStatus = preload("res://boot/BakeStatus.gd")
const CityDressingRef = preload("res://world/CityDressing.gd")
const PuddleMap = preload("res://world/PuddleMap.gd")
const SnowMask = preload("res://world/SnowMask.gd")
const SurfaceBake = preload("res://world/city2/SurfaceBake.gd")
const PathBake = preload("res://world/city2/PathBake.gd")
const DIR := "user://baked/weather/"
const PROBES := 16   # شبكة 16×16 عينة من الأرض: تكشف تغيّر التخطيط


static func run(host: Node, report: Callable) -> void:
	if host == null or not host.is_inside_tree():
		return
	var tree: SceneTree = host.get_tree()
	CloudBake.ensure()   # تكستر الغيوم (من الملف المحفوظ، أو ينخبز مرة وحدة)
	await _merge(tree, report)
	if report.is_valid():
		report.call(0.0, "خبز الشوارع والأرصفة")
	var surface_progress := func(p: float) -> void:
		if report.is_valid():
			report.call(p * 0.35, "خبز الشوارع والأرصفة")
	await SurfaceBake.run(tree, surface_progress)
	if report.is_valid():
		report.call(0.35, "خبز مسارات المرور والمشاة")
	var path_progress := func(p: float) -> void:
		if report.is_valid():
			report.call(0.35 + p * 0.1, "خبز مسارات المرور والمشاة")
	await PathBake.run(tree, path_progress)
	if report.is_valid():
		report.call(0.45, "خبز الطقس: البرك")
	await _weather(tree, "puddles", PuddleMap)
	if report.is_valid():
		report.call(0.6, "خبز الطقس: الثلج")
	await _weather(tree, "snow", SnowMask)
	await _npc(tree, report)
	if BakeStatus.state("meshes") == "wait":
		BakeStatus.put("meshes", "done", "جاهز")
	if report.is_valid():
		report.call(1.0, "اكتمل الخبز")
	# كل شيء انخبز بدون فشل: نثبّت البصمة، فالتشغيل الجاي يدخل بدون إعادة خبز (لين يتغيّر شي)
	var all_ok := true
	for it in BakeStatus.ITEMS:
		if BakeStatus.state(String(it[0])) == "fail":
			all_ok = false
	if all_ok:
		BakeCache.mark_done()


## دمج مجسمات المدينة: يكمل بعد dressing_ready، فننتظره هنا على شاشة التحميل (ينخبز وينحفظ قبل ما اللاعب يدخل).
## سقف 15 دقيقة عشان ما تعلق الشاشة للأبد لو صار خطأ داخل الدمج.
const MERGE_WAIT_MAX_S := 900.0


static func _merge(tree: SceneTree, report: Callable) -> void:
	var d: Node = CityDressingRef.current
	if d == null or not is_instance_valid(d):
		return
	var t0: int = Time.get_ticks_msec()
	while is_instance_valid(d) and not bool(d.get("merge_finished")):
		if float(Time.get_ticks_msec() - t0) / 1000.0 > MERGE_WAIT_MAX_S:
			BakeStatus.put("merge", "fail", "انتهت مهلة الانتظار")
			push_warning("[BAKE] merge wait timeout")
			return
		if report.is_valid():
			report.call(0.0, "دمج مجسمات المدينة %d%%" % int(float(d.get("merge_progress")) * 100.0))
		await tree.process_frame


## حركات المواطنين (30 إطار/ثانية) تنخبز هنا على شاشة التحميل، وتبقى في الذاكرة طول الجلسة.
static func _npc(tree: SceneTree, report: Callable) -> void:
	if BakeStatus.state("npc") == "skip":
		return
	var adm: Node = tree.get_first_node_in_group("admin_state")
	if adm != null and bool(adm.get("npcs_disabled")):
		BakeStatus.put("npc", "skip", "المواطنين مقفلين")
		return
	BakeStatus.put("npc", "run")
	var prog := func(p: float) -> void:
		if report.is_valid():
			report.call(0.7 + p * 0.3, "خبز حركات الشخصيات")
	var ok: bool = await NpcAnimBank.bake_all(tree, prog)
	if ok:
		BakeStatus.put("npc", "done", "في الذاكرة")
	else:
		BakeStatus.put("npc", "fail", "شخصية ما انخبزت")


static func _weather(tree: SceneTree, id: String, map: GDScript) -> void:
	if false or not TestSwitches.is_on("puddles"):
		BakeStatus.put(id, "skip", "مطفي")
		return
	var src: Dictionary = PuddleMap.pick_source(tree)
	if src.is_empty():
		BakeStatus.put(id, "skip", "الماب ما يدعمه")
		return
	BakeStatus.put(id, "run")
	while map.baking:
		await tree.process_frame
	if map.failed or (map.ready and map.is_stale(tree)):
		map.reset()
	var sig: String = _signature(id, src)
	var file: String = DIR + id + "_" + String(src["kind"]) + ".bin"
	if map.ready:
		BakeStatus.put(id, "done", "جاهز في الذاكرة")
		return
	if _load(file, sig, map):
		BakeStatus.put(id, "done", "من المحفوظ")
		return
	await map.bake(tree)
	if not map.ready:
		BakeStatus.put(id, "fail", "ما انبنت الخريطة")
	elif _save(file, sig, map):
		BakeStatus.put(id, "done", "انخبز وانحفظ")
	else:
		BakeStatus.put(id, "fail", "انخبز لكن ما انحفظ")


static func _signature(id: String, src: Dictionary) -> String:
	var parts := PackedStringArray([str(BakeStatus.VERSION), str(ProjectSettings.get_setting("application/config/version", "")), id])
	for k in ["kind", "x0", "z0", "x1", "z1"]:
		parts.append(str(src[k]))
	if id == "snow":
		parts.append(str(SnowMask.zones))
	for j in PROBES:
		var z: float = lerpf(src["z0"], src["z1"], (float(j) + 0.5) / PROBES)
		for i in PROBES:
			var x: float = lerpf(src["x0"], src["x1"], (float(i) + 0.5) / PROBES)
			var y: float = PuddleMap._ground(src, x, z)
			parts.append(str(roundi(y * 10.0)))
			if id == "snow":
				parts.append("1" if SnowMask._allowed(src, x, z, y) else "0")
	return "|".join(parts).md5_text()


static func _save(file: String, sig: String, map: GDScript) -> bool:
	DirAccess.make_dir_recursive_absolute(DIR)
	var f := FileAccess.open(file + ".tmp", FileAccess.WRITE)
	if f == null:
		return false
	var img: Image = map.img
	f.store_var({"sig": sig, "w": img.get_width(), "h": img.get_height(), "data": img.get_data(),
			"rx0": map.rx0, "rz0": map.rz0, "cell": map.cell, "kind": map._kind})
	f.close()
	return DirAccess.rename_absolute(file + ".tmp", file) == OK


static func _load(file: String, sig: String, map: GDScript) -> bool:
	if not FileAccess.file_exists(file):
		return false
	var f := FileAccess.open(file, FileAccess.READ)
	if f == null:
		return false
	var v: Variant = f.get_var()
	if not (v is Dictionary) or String(v.get("sig", "")) != sig:
		return false
	var w: int = v["w"]
	var h: int = v["h"]
	var data: PackedByteArray = v["data"]
	if data.size() != w * h * 4:
		return false
	var img: Image = Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, data)
	var tex: ImageTexture = SafeTex.from_image(img)
	if tex == null:
		return false
	map.img = img
	map.tex = tex
	map.rx0 = v["rx0"]
	map.rz0 = v["rz0"]
	map.cell = v["cell"]
	map.gw = w
	map.gh = h
	map._kind = v["kind"]
	map.ready = true
	return true
