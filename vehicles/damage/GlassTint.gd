class_name GlassTint
extends RefCounted
## شفافية ولون زجاج الهيكل: يُحفظ لكل سيارة (user://car_glass.cfg) ويُطبَّق على خامة الزجاج داخل الموديل.
## الاستعمال: GlassTint.apply(model, GlassTint.get_transparency("bmw"), GlassTint.get_tint("bmw"))
## شفافية 0 = زجاج معتم تقريباً، 1 = شبه شفاف تماماً. الافتراضي 0.4 ≈ شفافية الزجاج الأصلي في الموديلات.

const SAVE_PATH := "user://car_glass.cfg"
const DEFAULT_TRANSPARENCY := 0.4
const DEFAULT_TINT := Color(0.05, 0.05, 0.06)
## أسماء خامات زجاج الشبابيك في الموديلات (BMW: Material_699 / Supra: Window / النيسان: Glass — للهيكل والباب)
const GLASS_MATS := ["Material_699", "Window", "Material.001", "Glass"]
const MIN_ALPHA := 0.04
const CACHE_MAX := 64
static var _cache: Dictionary = {}   # [source material, alpha, tint] -> one material shared by every pane / car with the same look


## مسودة التعديل (داخل الكراج فقط): ما تنحفظ على الملف إلا بعد تأكيد "حفظ" عند الخروج (commit)، أو تنمسح (discard)
static var _draft: Dictionary = {}   # car_id -> {"tr": float, "tint": Color}


static func get_transparency(car_id: String) -> float:
	if _draft.has(car_id):
		return float(_draft[car_id]["tr"])
	return get_saved_transparency(car_id)


static func get_tint(car_id: String) -> Color:
	if _draft.has(car_id):
		return _draft[car_id]["tint"] as Color
	return get_saved_tint(car_id)


static func get_saved_transparency(car_id: String) -> float:
	var cf := ConfigFile.new()
	if cf.load(SAVE_PATH) != OK:
		return DEFAULT_TRANSPARENCY
	return clampf(float(cf.get_value("transparency", car_id, DEFAULT_TRANSPARENCY)), 0.0, 1.0)


static func get_saved_tint(car_id: String) -> Color:
	var cf := ConfigFile.new()
	if cf.load(SAVE_PATH) != OK:
		return DEFAULT_TINT
	return cf.get_value("tint", car_id, DEFAULT_TINT) as Color


static func has_saved(car_id: String) -> bool:
	var cf := ConfigFile.new()
	return cf.load(SAVE_PATH) == OK and (cf.has_section_key("transparency", car_id) or cf.has_section_key("tint", car_id))


## هل الزجاج معدّل (محفوظ أو مسودة)؟ لو لا نترك خامة الموديل الأصلية كما هي
static func has_custom(car_id: String) -> bool:
	return _draft.has(car_id) or has_saved(car_id)


## يسجّل التعديل كمسودة فقط (ما يُحفظ على الملف)
static func save(car_id: String, transparency: float, tint: Color) -> void:
	_draft[car_id] = {"tr": clampf(transparency, 0.0, 1.0), "tint": tint}


static func pending_ids() -> Array:
	var out: Array = []
	for id in _draft:
		var cid := String(id)
		var d: Dictionary = _draft[id]
		if not has_saved(cid):
			if not (is_equal_approx(float(d["tr"]), DEFAULT_TRANSPARENCY) and (d["tint"] as Color).is_equal_approx(DEFAULT_TINT)):
				out.append(cid)
		elif not is_equal_approx(float(d["tr"]), get_saved_transparency(cid)) or not (d["tint"] as Color).is_equal_approx(get_saved_tint(cid)):
			out.append(cid)
	return out


static func has_pending() -> bool:
	return not pending_ids().is_empty()


## يحفظ كل المسودات على الملف (بعد ضغط "حفظ")
static func commit() -> void:
	var cf := ConfigFile.new()
	cf.load(SAVE_PATH)
	for id in _draft:
		cf.set_value("transparency", String(id), float(_draft[id]["tr"]))
		cf.set_value("tint", String(id), _draft[id]["tint"])
	cf.save(SAVE_PATH)
	_draft.clear()


## يلغي كل التعديلات غير المحفوظة
static func discard() -> void:
	_draft.clear()


static func alpha_of(transparency: float) -> float:
	return clampf(1.0 - transparency * (1.0 - MIN_ALPHA), MIN_ALPHA, 1.0)


## يطبّق الشفافية واللون على زجاج الموديل. الخامة تُنسخ لكل مجسم عشان ما تتغير باقي السيارات (الخامة الأصلية مشتركة).
## أولاً بأسماء خامات الزجاج المعروفة؛ لو ما لقينا أي واحدة نبحث بأسماء المجسمات (glass/window) كخطة بديلة.
static func apply(model: Node, transparency: float, tint: Color) -> void:
	if model == null:
		return
	if _apply_pass(model, transparency, tint, false, false) == 0:
		_apply_pass(model, transparency, tint, true, false)


## يرجّع زجاج الموديل لخامته الأصلية (يشيل التعديل)
static func clear(model: Node) -> void:
	if model == null:
		return
	if _apply_pass(model, 0.0, DEFAULT_TINT, false, true) == 0:
		_apply_pass(model, 0.0, DEFAULT_TINT, true, true)


static func _apply_pass(model: Node, transparency: float, tint: Color, by_node_name: bool, clearing: bool) -> int:
	var a := alpha_of(transparency)
	var count := 0
	for n in model.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null or _in_dashboard(mi):
			continue
		for s in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(s) as BaseMaterial3D
			if src == null:
				continue
			var ok := GLASS_MATS.has(String(src.resource_name))
			if by_node_name and not ok:
				ok = src.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED and _glassy_name(mi)
			if not ok:
				continue
			if clearing:
				mi.set_surface_override_material(s, null)
				count += 1
				continue
			var m := _shared(src, a, tint)
			mi.set_surface_override_material(s, m)
			count += 1
	return count


static func _shared(src: BaseMaterial3D, a: float, tint: Color) -> BaseMaterial3D:
	var key := [src, a, tint]
	var m: BaseMaterial3D = _cache.get(key)
	if m != null:
		return m
	if _cache.size() >= CACHE_MAX:
		_cache.clear()   # panes already using an old material keep it alive
	m = src.duplicate() as BaseMaterial3D
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = Color(tint.r, tint.g, tint.b, a)
	if a < 0.5:
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
	_cache[key] = m
	return m


static func _glassy_name(n: Node) -> bool:
	var nm := String(n.name).to_lower()
	var par := n.get_parent()
	if par != null:
		nm += " " + String(par.name).to_lower()
	if not (nm.contains("glass") or nm.contains("window")):
		return false
	for bad in ["head", "tail", "light", "lamp", "red", "amber"]:
		if nm.contains(bad):
			return false
	return true


static func _in_dashboard(n: Node) -> bool:
	var p := n
	while p != null:
		if String(p.name).begins_with("Dashboard"):
			return true
		p = p.get_parent()
	return false
