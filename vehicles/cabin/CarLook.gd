class_name CarLook
extends RefCounted
const GSL = preload("res://ui/GameSettings.gd")
## تعديلات شكل السيارة من الكراج (غير الزجاج واللوحة): لون الهيكل + اللمعة، لون الجنوط، لون الكاليبر،
## لون/تشغيل الأضواء الأمامية، النيون تحت السيارة، ارتفاع السيارة.
## نفس نظام GlassTint: تبقى مسودة لحد ما تضغط "حفظ" عند الخروج (commit) أو تنمسح (discard)، وتنحفظ في user://car_look.cfg.
## الاستعمال: CarLook.apply(model, "bmw")  — يقرأ المسودة أو المحفوظ ويطبّقه على موديل السيارة.

const SAVE_PATH := "user://car_look.cfg"
const NEON_NODE := "CarNeon"

## أسماء خامات كل سيارة داخل ملف glb (BMW: Material_xxx / Supra: أسماء واضحة)
const Cars := preload("res://vehicles/cars/CarRegistry.gd")
const MATS := {
	"bmw": Cars.BMW.LOOK_MATS,
	"supra": Cars.SUPRA.LOOK_MATS,
	"challenger": Cars.CHALLENGER.LOOK_MATS,
	"audi": Cars.AUDI.LOOK_MATS,
	"m5": Cars.M5.LOOK_MATS,
	"landcruiser": Cars.LANDCRUISER.LOOK_MATS,
	"nissan": Cars.NISSAN.LOOK_MATS,
	"matv": Cars.MATV.LOOK_MATS,
}
## الألوان الأصلية التقريبية (تظهر في دائرة اللون قبل ما تغيّر شي)
const DEFAULT_COLORS := {
	"bmw": Cars.BMW.DEFAULT_COLORS,
	"supra": Cars.SUPRA.DEFAULT_COLORS,
	"challenger": Cars.CHALLENGER.DEFAULT_COLORS,
	"audi": Cars.AUDI.DEFAULT_COLORS,
	"m5": Cars.M5.DEFAULT_COLORS,
	"landcruiser": Cars.LANDCRUISER.DEFAULT_COLORS,
	"matv": Cars.MATV.DEFAULT_COLORS,
	"nissan": Cars.NISSAN.DEFAULT_COLORS,
}
## gloss: 0 مطفي / 1 لامع — height: 0 منخفضة / 1 عادية / 2 مرتفعة
const DEFAULTS := {"gloss": 1, "height": 1, "lights_on": true, "neon_on": false}
## إزاحة هيكل السيارة عن العجلات (متر) لكل مستوى ارتفاع
const HEIGHT_DY: Array[float] = [-0.05, 0.0, 0.06]
const WHEEL_PREFIX: Array[String] = ["tire", "Rim", "brake", "Brake", "Wheel", "Caliper"]

## مسودة التعديل: car_id -> {key: value}
static var _draft: Dictionary = {}


# ───────────────────────────── القراءة / الكتابة ─────────────────────────────

static func _saved(car_id: String) -> Dictionary:
	var out: Dictionary = {}
	var cf := ConfigFile.new()
	if cf.load(SAVE_PATH) != OK or not cf.has_section(car_id):
		return out
	for k in cf.get_section_keys(car_id):
		out[String(k)] = cf.get_value(car_id, k)
	return out


## القيم الحالية (المسودة لو فيه تعديل غير محفوظ، وإلا المحفوظ)
static func get_dict(car_id: String) -> Dictionary:
	if _draft.has(car_id):
		return _draft[car_id]
	return _saved(car_id)


static func get_value(car_id: String, key: String) -> Variant:
	var d := get_dict(car_id)
	if d.has(key):
		return d[key]
	return DEFAULTS.get(key)


static func get_color(car_id: String, key: String) -> Color:
	var d := get_dict(car_id)
	if d.has(key):
		return d[key] as Color
	var per: Dictionary = DEFAULT_COLORS.get(car_id, DEFAULT_COLORS["bmw"])
	return per.get(key, Color.WHITE) as Color


static func set_value(car_id: String, key: String, v: Variant) -> void:
	if not _draft.has(car_id):
		_draft[car_id] = _saved(car_id)
	_draft[car_id][key] = v


static func _same(a: Dictionary, b: Dictionary) -> bool:
	if a.size() != b.size():
		return false
	for k in a:
		if not b.has(k) or b[k] != a[k]:
			return false
	return true


static func pending_ids() -> Array:
	var out: Array = []
	for id in _draft:
		if not _same(_draft[id], _saved(String(id))):
			out.append(String(id))
	return out


static func has_pending() -> bool:
	return not pending_ids().is_empty()


static func commit() -> void:
	var cf := ConfigFile.new()
	cf.load(SAVE_PATH)
	for id in _draft:
		var d: Dictionary = _draft[id]
		for k in d:
			cf.set_value(String(id), String(k), d[k])
	cf.save(SAVE_PATH)
	_draft.clear()


static func discard() -> void:
	_draft.clear()


# ───────────────────────────── التطبيق على الموديل ─────────────────────────────

## يطبّق كل التعديلات (المسودة أو المحفوظ) على موديل السيارة. آمن للاستدعاء أكثر من مرة.
## over: لو مرّرت Dictionary (مثلاً شكل سيارة لاعب ثاني وصل من الشبكة) يُطبَّق هو بدل المحفوظ عندي.
static func apply(model: Node, car_id: String, over: Variant = null) -> void:
	if model == null:
		return
	var d: Dictionary = get_dict(car_id) if over == null else (over as Dictionary)
	_apply_materials(model, car_id, d)
	_apply_height(model, int(d.get("height", 1)))
	_apply_neon(model, car_id, d)


static func _role_of(mat_name: String, sets: Dictionary) -> String:
	for role in sets:
		if (sets[role] as Array).has(mat_name):
			return String(role)
	return ""


static func _apply_materials(model: Node, car_id: String, d: Dictionary) -> void:
	var sets: Dictionary = MATS.get(car_id, {})
	if sets.is_empty():
		return
	for n in model.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null or _in_dashboard(mi) or _under_neon(mi):
			continue
		for s in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(s) as BaseMaterial3D
			if src == null:
				continue
			var role := _role_of(String(src.resource_name), sets)
			if role == "":
				continue
			mi.set_surface_override_material(s, null)   # نرجّع الأصلي أولاً (لو ما فيه تعديل يبقى الأصلي)
			var m: BaseMaterial3D = null
			match role:
				"body":
					var fx: int = int(GSL.get_value("sky_fx"))
					if d.has("body") or d.has("gloss") or fx >= 1:
						m = src.duplicate() as BaseMaterial3D
						if d.has("body"):
							var bc: Color = d["body"]
							m.albedo_color = Color(bc.r, bc.g, bc.b, 1.0)
						if int(d.get("gloss", 1)) == 0:   # مطفي
							m.roughness = 0.75
							m.metallic = minf(m.metallic, 0.15)
							m.clearcoat_enabled = false
						elif fx >= 1:   # glossy paint: a real clear coat on top (sharp reflections of the sky / baked skyline, deep colour under it)
							m.clearcoat_enabled = true
							m.clearcoat = 1.0
							m.clearcoat_roughness = 0.04 if fx >= 2 else 0.10
							m.roughness = minf(m.roughness, 0.30)
				"rim":
					if d.has("rim"):
						m = src.duplicate() as BaseMaterial3D
						m.albedo_color = d["rim"] as Color
				"caliper":
					if d.has("caliper"):
						m = src.duplicate() as BaseMaterial3D
						m.albedo_color = d["caliper"] as Color
				"light":
					if d.has("light") or d.has("lights_on"):
						m = src.duplicate() as BaseMaterial3D
						if bool(d.get("lights_on", true)):
							if d.has("light"):
								var lc: Color = d["light"]
								m.albedo_color = lc
								m.emission_enabled = true
								m.emission = lc
								m.emission_energy_multiplier = 2.0
						else:
							m.emission_enabled = false
							m.albedo_color = Color(0.22, 0.22, 0.24)
			if m != null:
				mi.set_surface_override_material(s, m)


static func _in_dashboard(n: Node) -> bool:
	var p := n
	while p != null:
		if String(p.name).begins_with("Dashboard"):
			return true
		p = p.get_parent()
	return false


static func _under_neon(n: Node) -> bool:
	var p := n
	while p != null:
		if String(p.name) == NEON_NODE:
			return true
		p = p.get_parent()
	return false


# ───────────────────────────── الارتفاع ─────────────────────────────
## ننزّل/نرفع أجزاء الهيكل فقط (كل ما هو مو عجلة/إطار/ديسك/كاليبر) والعجلات تبقى على الأرض.

static func _is_wheel_part(n: Node, root: Node) -> bool:
	var p := n
	while p != null and p != root:
		var nm := String(p.name)
		for pre in WHEEL_PREFIX:
			if nm.begins_with(pre):
				return true
		p = p.get_parent()
	return false


static func _has_body_mesh_ancestor(n: Node, root: Node) -> bool:
	var p := n.get_parent()
	while p != null and p != root:
		if p is MeshInstance3D and not _is_wheel_part(p, root):
			return true
		p = p.get_parent()
	return false


static func _apply_height(model: Node, level: int) -> void:
	var dy: float = HEIGHT_DY[clampi(level, 0, HEIGHT_DY.size() - 1)]
	var up := Vector3.UP
	var mp := model.get_parent() as Node3D
	if mp != null and mp.is_inside_tree():
		up = mp.global_transform.basis.y.normalized()   # اتجاه "فوق" بالنسبة للسيارة (يصير صح حتى لو السيارة مائلة)
	for n in model.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if _under_neon(mi) or _is_wheel_part(mi, model) or _has_body_mesh_ancestor(mi, model):
			continue
		if dy == 0.0 and not mi.has_meta("_look_base_pos"):
			continue
		if not mi.has_meta("_look_base_pos"):
			mi.set_meta("_look_base_pos", mi.position)
		var base: Vector3 = mi.get_meta("_look_base_pos")
		var off := up * dy
		var par := mi.get_parent() as Node3D
		if par != null and par.is_inside_tree():
			off = par.global_transform.basis.inverse() * off
		mi.position = base + off


# ───────────────────────────── النيون ─────────────────────────────
## وهج ملوّن على الأرض تحت السيارة + إضاءة. يُنشأ كابن للموديل بقياس معكوس عشان القياسات تكون بالمتر الحقيقي.

static func _apply_neon(model: Node, car_id: String, d: Dictionary) -> void:
	var old := model.get_node_or_null(NEON_NODE)
	if old != null:
		old.get_parent().remove_child(old)
		old.queue_free()
	if not bool(d.get("neon_on", false)):
		return
	var m3 := model as Node3D
	if m3 == null or not m3.is_inside_tree():
		return
	var col: Color = get_color(car_id, "neon")
	if d.has("neon") and d["neon"] is Color:
		col = d["neon"] as Color
	var prof: Dictionary = CarVehicle.PROFILES.get(car_id, CarVehicle.PROFILES["bmw"])
	var width: float = float(prof["half_track"]) * 2.0 + 0.9
	var length: float = float(prof["length"]) * 0.98 + 0.2
	var origin: Vector3 = m3.global_position
	var par := m3.get_parent() as Node3D
	if par != null:
		origin = par.global_position   # أصل السيارة على الأرض
	var root := Node3D.new()
	root.name = NEON_NODE
	m3.add_child(root)
	root.scale = Vector3(1.0 / m3.scale.x, 1.0 / m3.scale.y, 1.0 / m3.scale.z)
	root.position = m3.to_local(origin)
	# الوهج
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.55, 1.0])
	grad.colors = PackedColorArray([Color(col.r, col.g, col.b, 0.95), Color(col.r, col.g, col.b, 0.55), Color(col.r, col.g, col.b, 0.0)])
	var tex := GradientTexture2D.new()
	tex.gradient = grad
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	tex.width = 128
	tex.height = 128
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_texture = tex
	var quad := QuadMesh.new()
	quad.size = Vector2(width, length)
	var glow := MeshInstance3D.new()
	glow.mesh = quad
	glow.material_override = mat
	glow.rotation_degrees.x = -90.0
	glow.position = Vector3(0.0, 0.04, 0.0)
	glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(glow)
	# الإضاءة
	var l := OmniLight3D.new()
	l.light_color = col
	l.light_energy = 1.8
	l.omni_range = 3.2
	l.shadow_enabled = false
	l.position = Vector3(0.0, 0.3, 0.0)
	root.add_child(l)


# ───────────────────────────── الشبكة ─────────────────────────────
## يرجع نسخة نظيفة من تعديلات لاعب ثاني (وصلت من الشبكة): مفاتيح معروفة فقط وبأنواع/حدود صحيحة.
static func sanitize(raw: Variant) -> Dictionary:
	var out: Dictionary = {}
	if not (raw is Dictionary):
		return out
	var r: Dictionary = raw
	for k in ["body", "rim", "caliper", "light", "neon"]:
		if r.has(k) and r[k] is Color:
			out[k] = r[k]
	if r.has("gloss"):
		out["gloss"] = clampi(int(r["gloss"]), 0, 1)
	if r.has("height"):
		out["height"] = clampi(int(r["height"]), 0, HEIGHT_DY.size() - 1)
	if r.has("lights_on"):
		out["lights_on"] = bool(r["lights_on"])
	if r.has("neon_on"):
		out["neon_on"] = bool(r["neon_on"])
	return out
