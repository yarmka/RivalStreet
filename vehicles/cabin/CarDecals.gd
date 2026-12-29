class_name CarDecals
extends RefCounted
## ملصقات السيارة (Decal): تُسقَط على دهان الهيكل فقط (نفس خامة الهيكل = نفس التكستر) وليس على الزجاج/الجنوط/الأضواء/اللوحة.
## تُحفظ لكل سيارة في user://car_decals.cfg، وتبقى مسودة لحد ما تضغط "حفظ" عند الخروج (نفس نظام CarLook / GlassTint).
##
## الاستعمال:
##   CarDecals.apply(model, "bmw")     — يقرأ المسودة أو المحفوظ ويبني/يحدّث الـ Decal على موديل السيارة (آمن للتكرار كل إطار)
##   CarDecals.get_list("bmw")         — نسخة من قائمة الأوضاع (كل عنصر Dictionary بقيم StickerDB.default_placement)
##   CarDecals.set_list("bmw", list)   — يسجّل مسودة جديدة   |  commit() يحفظ  |  discard() يلغي
##
## طريقة العمل: كل الأبعاد بالمتر الحقيقي بفضاء السيارة (الأصل على الأرض بمنتصف قاعدة العجلات، الأمام +Z، جهة السائق/اليسار +X).
## نقطة "الجذر" CarDecals تُضاف تحت الموديل بتحويل معكوس لقياس الموديل (نفس فكرة CarLook.NEON_NODE)، فتصير القياسات حقيقية.
## الإسقاط على أجزاء الدهان فقط: نضيف لأجزاء الدهان طبقة رسم 20 (LAYER_BIT) والـ Decal يقصّ عليها (cull_mask).
## جهة السائق: الهيكل له Decal (طبقة 20)، وباب السائق (طبقة 21) له Decal توأم مربوط بعقدة الباب نفسها فيتحرك معه.
##
## ⚠ لو ظهر ملصق معكوس يمين/يسار أو مقلوب فوق/تحت على جهاز التشغيل، بدّل MIRROR_U أو MIRROR_V (سطر واحد، بدون أي تعديل ثاني).

const StickerDB = preload("res://ui/StickerDB.gd")

const SAVE_PATH := "user://car_decals.cfg"
const ROOT_NODE := "CarDecals"
const META_BODIES := "_decal_bodies"
## طبقة الرسم رقم 20 (البت 19): تُضاف لأجزاء الدهان فقط، والـ Decal يؤثر عليها فقط
const LAYER_BIT := 1 << 19
## طبقة رقم 21 (البت 20): لأجزاء باب السائق فقط (جزء الملصق اللي على الباب Decal ثاني مربوط بالباب نفسه)
const DOOR_BIT := 1 << 20
const TWIN_PREFIX := "DecDoor_"
const META_REST := "_rest_xf"   ## وضع الباب وهو مسكّر — يضعه Car.gd
## تصحيح اتجاه الصورة لو احتاج (انظر الملاحظة أعلاه)
const MIRROR_U := false
const MIRROR_V := false

## مسودة: car_id -> Array[Dictionary]
static var _draft: Dictionary = {}
static var _tex_cache: Dictionary = {}


# ───────────────────────────── القائمة / الحفظ ─────────────────────────────

static func _clean(list: Array) -> Array:
	var out: Array = []
	for e in list:
		if not (e is Dictionary):
			continue
		var s: Dictionary = StickerDB.sanitize(e)
		if s.is_empty():
			continue   # ملصق انحذف من القاعدة
		s["layer"] = out.size()
		out.append(s)
		if out.size() >= StickerDB.MAX_PER_CAR:
			break
	return out


static func get_saved_list(car_id: String) -> Array:
	var cf := ConfigFile.new()
	if cf.load(SAVE_PATH) != OK or not cf.has_section_key(car_id, "list"):
		return []
	var raw: Variant = cf.get_value(car_id, "list", [])
	return _clean(raw) if raw is Array else []


## القائمة الحالية (المسودة لو فيه تعديل غير محفوظ، وإلا المحفوظ) — نسخة مستقلة، عدّل عليها وأرجعها بـ set_list
static func get_list(car_id: String) -> Array:
	if _draft.has(car_id):
		return (_draft[car_id] as Array).duplicate(true)
	return get_saved_list(car_id)


static func set_list(car_id: String, list: Array) -> void:
	_draft[car_id] = _clean(list)


static func has_any(car_id: String) -> bool:
	return not get_list(car_id).is_empty()


static func _sig(list: Array) -> String:
	return var_to_str(list)


static func pending_ids() -> Array:
	var out: Array = []
	for id in _draft:
		if _sig(_draft[id] as Array) != _sig(get_saved_list(String(id))):
			out.append(String(id))
	return out


static func has_pending() -> bool:
	return not pending_ids().is_empty()


static func commit() -> void:
	var cf := ConfigFile.new()
	cf.load(SAVE_PATH)
	for id in _draft:
		cf.set_value(String(id), "list", _draft[id])
	cf.save(SAVE_PATH)
	_draft.clear()


static func discard() -> void:
	_draft.clear()


## عدد الـ Decal الفعلية اللي تستهلكها القائمة (المتناظر يستهلك اثنين، المخفي صفر)
static func slots_used(list: Array) -> int:
	return _expand(list).size()


## النسخة المتناظرة على الجهة المقابلة: نفس مكانها الطولي، الصورة معكوسة، الزاوية معكوسة
static func _expand(list: Array) -> Array:
	var out: Array = []
	for e in list:
		var p: Dictionary = e
		if not bool(p.get("visible", true)):
			continue
		out.append(p)
		if bool(p.get("mirror", false)):
			var sf := String(p["surface"])
			var msf := StickerDB.mirror_surface(sf)
			if msf == sf and absf(float(p["u"])) < 0.01:
				continue   # ملصق بمنتصف الكبوت/السقف: نسخته المتناظرة فوق نفسه، لا داعي
			var m: Dictionary = p.duplicate()
			m["surface"] = msf
			m["u"] = -float(p["u"])
			m["flip_x"] = not bool(p["flip_x"])
			m["rotation"] = -float(p["rotation"])
			m["mirror"] = false
			out.append(m)
	return out


# ───────────────────────────── التطبيق على الموديل ─────────────────────────────

## يبني/يحدّث الملصقات على موديل السيارة — بدون حد للعدد.
## الفكرة: حد الجوال 8 Decal لكل مجسم، فبدل Decal لكل ملصق ندمج كل ملصقات السطح الواحد (يسار/يمين/كبوت/سقف/شنطة)
## في صورة واحدة (SubViewport ثم نقرأها كـ ImageTexture) ونعرضها بـ Decal واحد للسطح → أقصى 5 Decal مهما كثرت الملصقات.
## over: لو مرّرت Array (ملصقات سيارة لاعب ثاني وصلت من الشبكة) تُطبَّق هي بدل المحفوظ عندي.
static func apply(model: Node, car_id: String, over: Variant = null) -> void:
	var m3 := model as Node3D
	if m3 == null:
		return
	var entries := _expand(get_list(car_id) if over == null else _clean(over as Array))
	var root := m3.get_node_or_null(ROOT_NODE) as Node3D
	if entries.is_empty():
		_free_twins(m3)
		if root != null:
			root.get_parent().remove_child(root)
			root.queue_free()
		return
	var bodies := _body_meshes(m3, car_id)
	if bodies.is_empty():
		push_warning("CarDecals: ما لقيت أجزاء دهان للسيارة " + car_id)
		return
	var bb := _body_bounds(m3, bodies)
	if bb.size.x < 0.01 or bb.size.y < 0.01 or bb.size.z < 0.01:
		return
	if root == null:
		root = Node3D.new()
		root.name = ROOT_NODE
		m3.add_child(root)
	root.transform = m3.transform.affine_inverse()   # فضاء السيارة بالمتر الحقيقي
	var groups: Dictionary = {}
	for e in entries:
		var sf := String((e as Dictionary)["surface"])
		if not groups.has(sf):
			groups[sf] = []
		(groups[sf] as Array).append(e)
	var keep: Array = []
	for sf in groups:
		keep.append("Dec_" + String(sf))
		var dname := "Dec_" + String(sf)
		var d := root.get_node_or_null(dname) as Decal
		if d == null:
			d = Decal.new()
			d.name = dname
			root.add_child(d)
		_update_surface(root, d, String(sf), groups[sf], bb, car_id)
		_sync_twin(m3, d, String(sf))
	if not groups.has("left"):
		_free_twins(m3)
	for c in root.get_children():
		if String(c.name).begins_with("VP_"):
			continue
		if not keep.has(String(c.name)):
			root.remove_child(c)
			c.queue_free()


## تحديث Decal سطح واحد: يدمج كل ملصقاته بصورة واحدة (يعاد الدمج فقط لو تغيّر شيء)
static func _update_surface(root: Node3D, d: Decal, sf: String, list: Array, bb: AABB, car_id: String = "") -> void:
	var maxd := 0.05
	var maxhalf := 0.05
	for e in list:
		var pe: Dictionary = e
		maxd = maxf(maxd, float(pe["depth"]))
		var z := StickerDB.final_size(pe)
		maxhalf = maxf(maxhalf, 0.5 * z.length())
	var ref: Dictionary = (list[0] as Dictionary).duplicate()
	ref["surface"] = sf
	ref["u"] = 0.0
	ref["v"] = 0.0
	ref["rotation"] = 0.0
	ref["depth"] = maxd
	var pl := _place(ref, bb, car_id)
	var xf: Transform3D = pl["xform"]
	var hu: float = pl["hu"]
	var hv: float = pl["hv"]
	var box_y: float = (pl["size"] as Vector3).y
	var wm: float = 2.0 * (hu + maxhalf)
	var hm: float = 2.0 * (hv + maxhalf)
	d.transform = xf
	d.size = Vector3(wm, box_y, hm)
	d.cull_mask = LAYER_BIT if sf == "left" else (LAYER_BIT | DOOR_BIT)   # جهة السائق: الباب له Decal توأم
	var side := sf == "left" or sf == "right"
	d.normal_fade = 0.25 if side else 0.45
	d.upper_fade = 0.1
	d.lower_fade = 0.1
	d.distance_fade_enabled = false
	d.albedo_mix = 1.0
	d.modulate = Color.WHITE
	var sig := var_to_str([list, bb, maxd])
	if String(d.get_meta("sig", "")) == sig:
		return
	d.set_meta("sig", sig)
	var gen := int(d.get_meta("gen", 0)) + 1
	d.set_meta("gen", gen)
	var pxm := minf(512.0, MAX_TEX / maxf(wm, hm))
	var vsize := Vector2i(maxi(ceili(wm * pxm), 4), maxi(ceili(hm * pxm), 4))
	var any_glow := false
	var vp := _make_vp(root, vsize, true)
	var vpe: SubViewport = null
	for e in list:
		var pe: Dictionary = e
		var tex := _texture_for(pe)
		if tex == null:
			continue
		var tsz := tex.get_size()
		if tsz.x < 1.0 or tsz.y < 1.0:
			continue
		var z := StickerDB.final_size(pe)
		var pos := Vector2(vsize.x * 0.5 + float(pe["u"]) * hu * pxm, vsize.y * 0.5 + float(pe["v"]) * hv * pxm)
		var rot := -deg_to_rad(float(pe["rotation"]))
		var scl := Vector2(z.x * pxm / tsz.x, z.y * pxm / tsz.y)
		var tint_col := Color.WHITE.lerp(pe["tint"] as Color, float(pe["tint_amount"]))
		vp.add_child(_sprite(tex, pos, rot, scl, Color(tint_col.r, tint_col.g, tint_col.b, float(pe["opacity"]))))
		var g := float(pe["glow"])
		if g > 0.001:
			if vpe == null:
				vpe = _make_vp(root, vsize, false)
				var bg := ColorRect.new()
				bg.color = Color.BLACK
				bg.size = Vector2(vsize)
				vpe.add_child(bg)
			var k := g / GLOW_MAX
			vpe.add_child(_sprite(tex, pos, rot, scl, Color(tint_col.r * k, tint_col.g * k, tint_col.b * k, float(pe["opacity"]))))
			any_glow = true
	_bake(vp, d, gen, false)
	if any_glow and vpe != null:
		_bake(vpe, d, gen, true)
	else:
		if vpe != null:
			vpe.queue_free()
		d.texture_emission = null
		d.emission_energy = 1.0
		_copy_tex(d)


## SECTION 7: ضبط مناطق الملصقات لسيارة بعينها (كسور من أبعاد الهيكل). الأودي RS6 ستيشن: الكبوت يبدأ بعد الزجاج الأمامي (z 1.0..2.3)،
## السقف الثابت z -2.0..0.3 (مركزه -0.85)، والشنطة ما لها سطح أفقي غير حافة الباب الخلفي/السبويلر (z -2.57..-2.2).
## from_end = بُعد مركز المنطقة عن مقدمة الهيكل | from_start = عن مؤخرته | dz = إزاحة المركز عن مركز الهيكل | hv = نصف مدى v (كلها كسر من طول الهيكل)
const Cars := preload("res://vehicles/cars/CarRegistry.gd")
const ZONE_TUNE := {
	"audi": Cars.AUDI.DECAL_ZONES,
	"m5": Cars.M5.DECAL_ZONES,
	"challenger": Cars.CHALLENGER.DECAL_ZONES,
}
## SECTION 9: الـ Challenger كبوته قطعة كربون (Carbon_upper، خامة "Carbon" مشتركة مع السبويلر والسبليتر) مو دهان Carosserie، فكانت الملصقات ما تنحط ولا تظهر عليه.
## هنا نضيف مجسمات بأسمائها (بداية الاسم) لأجزاء الإسقاط لكل سيارة، بدون لمس بقية الكربون (السبويلر / Carbon_lower).
const EXTRA_BODY_MESHES := {
	"challenger": Cars.CHALLENGER.EXTRA_BODY_MESHES,
}
const MAX_TEX := 1536.0
const GLOW_MAX := 4.0


static func _make_vp(root: Node3D, size: Vector2i, transparent: bool) -> SubViewport:
	var vp := SubViewport.new()
	vp.name = "VP_%d" % Time.get_ticks_usec()
	vp.size = size
	vp.transparent_bg = transparent
	vp.disable_3d = true
	vp.gui_disable_input = true
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	root.add_child(vp)
	return vp


static func _sprite(tex: Texture2D, pos: Vector2, rot: float, scl: Vector2, col: Color) -> Sprite2D:
	var sp := Sprite2D.new()
	sp.texture = tex
	sp.position = pos
	sp.rotation = rot
	sp.scale = scl
	sp.modulate = col
	sp.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	return sp


## ينتظر رسم الـ SubViewport (إطارين للأمان) ثم يحوّله لصورة ثابتة على الـ Decal ويحذف الـ SubViewport
static func _bake(vp: SubViewport, d: Decal, gen: int, emissive: bool) -> void:
	var st := [0, Callable()]
	st[1] = func() -> void:
		st[0] += 1
		if st[0] < 2:
			RenderingServer.frame_post_draw.connect(st[1], CONNECT_ONE_SHOT)
			return
		if is_instance_valid(vp):
			var bkey := "baked_e" if emissive else "baked"
			if is_instance_valid(d) and gen > int(d.get_meta(bkey, 0)):   # نقبل أحدث نتيجة جاهزة حتى أثناء السحب المستمر
				d.set_meta(bkey, gen)
				var img := vp.get_texture().get_image()
				if img != null and not img.is_empty():
					if img.is_compressed():
						img.decompress()
					img.convert(Image.FORMAT_RGBA8)
					img.generate_mipmaps()   # بدون mipmaps الـ Decal يتحبّب ويرتعش (aliasing) لما تتحرك الكاميرا/السيارة
					var t := SafeTex.from_image(img)
					if emissive:
						d.texture_emission = t
						d.emission_energy = GLOW_MAX
					else:
						d.texture_albedo = t
					_copy_tex(d)
			vp.queue_free()
	RenderingServer.frame_post_draw.connect(st[1], CONNECT_ONE_SHOT)


## يشيل كل الملصقات من الموديل (بدون مسح الحفظ)
static func clear(model: Node) -> void:
	if model == null:
		return
	_free_twins(model as Node3D)
	var root := model.get_node_or_null(ROOT_NODE)
	if root != null:
		root.get_parent().remove_child(root)
		root.queue_free()


## باب السائق (نفس العقدة اللي يحركها Car.gd)
static func _door_of(model: Node3D) -> Node3D:
	return model.find_child("Driver_Door*", true, false) as Node3D


## Decal التوأم: يطابق Decal جهة السائق لكن ابن عقدة الباب وقصّه على أجزاء الباب فقط، فيتحرك الملصق مع الباب لما ينفتح
static func _sync_twin(model: Node3D, d: Decal, sf: String) -> void:
	if sf != "left":
		return
	var door := _door_of(model)
	if door == null:
		return
	var tw := door.get_node_or_null(TWIN_PREFIX + sf) as Decal
	if tw == null:
		tw = Decal.new()
		tw.name = TWIN_PREFIX + sf
		door.add_child(tw)
	var door_xf: Transform3D = model.transform * _rel(door, model)   # الباب (وهو مسكّر) -> فضاء السيارة
	tw.transform = door_xf.affine_inverse() * d.transform
	tw.size = d.size
	tw.cull_mask = DOOR_BIT
	tw.normal_fade = d.normal_fade
	tw.upper_fade = d.upper_fade
	tw.lower_fade = d.lower_fade
	tw.distance_fade_enabled = false
	tw.albedo_mix = d.albedo_mix
	tw.modulate = d.modulate
	d.set_meta("twin", tw)
	_copy_tex(d)


static func _copy_tex(d: Decal) -> void:
	if not d.has_meta("twin"):
		return
	var tw: Variant = d.get_meta("twin", null)
	if tw == null or not is_instance_valid(tw):
		return
	(tw as Decal).texture_albedo = d.texture_albedo
	(tw as Decal).texture_emission = d.texture_emission
	(tw as Decal).emission_energy = d.emission_energy


static func _free_twins(model: Node3D) -> void:
	if model == null:
		return
	var door := _door_of(model)
	if door == null:
		return
	for c in door.get_children():
		if String(c.name).begins_with(TWIN_PREFIX):
			door.remove_child(c)
			c.queue_free()


static func _in_dashboard(n: Node) -> bool:
	var p := n
	while p != null:
		if String(p.name).begins_with("Dashboard"):
			return true
		p = p.get_parent()
	return false


## أجزاء دهان الهيكل (بحسب أسماء الخامات في CarLook.MATS) + نضيف لها طبقة الرسم مرة واحدة
static func _body_meshes(model: Node3D, car_id: String) -> Array:
	if model.has_meta(META_BODIES):
		var cached: Array = model.get_meta(META_BODIES)
		var ok := not cached.is_empty()
		for n in cached:
			if not is_instance_valid(n):
				ok = false
				break
		if ok:
			return cached
	var names: Array = (CarLook.MATS.get(car_id, {}) as Dictionary).get("body", [])
	var out: Array = []
	for n in model.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null or _in_dashboard(mi):
			continue
		var extra := false
		for en in EXTRA_BODY_MESHES.get(car_id, []):
			if String(mi.name).begins_with(String(en)):
				extra = true
		if extra:
			out.append(mi)
			continue
		for s in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(s)
			if src != null and names.has(String(src.resource_name)):
				out.append(mi)
				break
	var door := _door_of(model)
	for mi in out:
		var m := mi as MeshInstance3D
		if door != null and (m == door or door.is_ancestor_of(m)):
			m.layers |= DOOR_BIT   # أجزاء الباب لها طبقتها (تستقبل Decal الباب التوأم)
		else:
			m.layers |= LAYER_BIT
	model.set_meta(META_BODIES, out)
	return out


## تحويل عقدة نسبة للموديل (بدون الحاجة لوجودها في الشجرة)
static func _rel(n: Node3D, root: Node3D) -> Transform3D:
	var t := Transform3D.IDENTITY
	var p: Node = n
	while p != null and p != root:
		if p is Node3D:
			var lt: Transform3D = (p as Node3D).transform
			if p.has_meta(META_REST):
				lt = p.get_meta(META_REST) as Transform3D   # الباب: وضعه وهو مسكّر
			t = lt * t
		p = p.get_parent()
	return t


## حدود الهيكل بفضاء السيارة (متر): يعتمد على الأجزاء الحالية، فيتبع تغيير الارتفاع
static func _body_bounds(model: Node3D, bodies: Array) -> AABB:
	var res := AABB()
	var first := true
	for n in bodies:
		var mi := n as MeshInstance3D
		var a: AABB = (model.transform * _rel(mi, model)) * mi.get_aabb()
		res = a if first else res.merge(a)
		first = false
	return res


## الصورة للـ Decal: الأصلية، أو نسخة مقلوبة/مصبوغة (صورة بيضاء بنفس الشفافية ثم تُضرب بلون الملصق) — تُخزَّن مرة واحدة
static func _texture_for(p: Dictionary) -> Texture2D:
	var id := String(p["id"])
	var tinted := float(p["tint_amount"]) > 0.001
	var fx: bool = bool(p["flip_x"]) != MIRROR_U
	var fy: bool = bool(p["flip_y"]) != MIRROR_V
	var key := "%s|%d%d%d" % [id, int(fx), int(fy), int(tinted)]
	if _tex_cache.has(key):
		return _tex_cache[key]
	var base := StickerDB.texture(id)
	if base == null:
		return null
	if not fx and not fy and not tinted:
		_tex_cache[key] = base
		return base
	var img := base.get_image()
	if img == null or img.is_empty():
		return base
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBA8)
	if tinted:
		var d := img.get_data()
		var n := d.size()
		var i := 0
		while i < n:
			d[i] = 255
			d[i + 1] = 255
			d[i + 2] = 255
			i += 4
		img = Image.create_from_data(img.get_width(), img.get_height(), false, Image.FORMAT_RGBA8, d)
	if fx:
		img.flip_x()
	if fy:
		img.flip_y()
	img.generate_mipmaps()
	var tex := SafeTex.from_image(img)
	if _tex_cache.size() > 64:
		_tex_cache.clear()
	_tex_cache[key] = tex
	return tex


## مكان الملصق: يرجّع {"xform": Transform3D, "size": Vector3} بفضاء السيارة.
## محاور الـ Decal: X = اتجاه عرض الصورة (u)، Z = اتجاه ارتفاعها (v، لتحت)، Y = عمود السطح الخارج (الإسقاط عكسه).
## الجوانب: صندوق ضيّق عند أقصى حافة الهيكل (عمقه = depth) فلا يمرّ للجهة الثانية. الكبوت/السقف/الشنطة: عمود رأسي كامل.
static func _place(p: Dictionary, bb: AABB, car_id: String = "") -> Dictionary:
	var sf := String(p["surface"])
	var sz := StickerDB.final_size(p)
	var c := bb.get_center()
	var len_z := bb.size.z
	var wid := bb.size.x
	var hgt := bb.size.y
	var depth := float(p["depth"])
	var n := Vector3.UP
	var r := Vector3.LEFT
	var dn := Vector3(0.0, 0.0, -1.0)
	var center := c
	var hu := wid * 0.3
	var hv := len_z * 0.15
	var box_y := hgt + 0.4
	var shift := Vector3.ZERO
	var tz: Dictionary = (ZONE_TUNE.get(car_id, {}) as Dictionary).get(sf, {})
	match sf:
		"left":
			n = Vector3.RIGHT
			r = Vector3(0.0, 0.0, -1.0)
			dn = Vector3.DOWN
			center = Vector3(bb.end.x, bb.position.y + hgt * 0.40, c.z)
			hu = len_z * 0.42
			hv = hgt * 0.26
			box_y = depth + 0.05
			shift = -n * ((depth - 0.05) * 0.5)
		"right":
			n = Vector3.LEFT
			r = Vector3(0.0, 0.0, 1.0)
			dn = Vector3.DOWN
			center = Vector3(bb.position.x, bb.position.y + hgt * 0.40, c.z)
			hu = len_z * 0.42
			hv = hgt * 0.26
			box_y = depth + 0.05
			shift = -n * ((depth - 0.05) * 0.5)
		"hood":
			center = Vector3(c.x, c.y, bb.end.z - len_z * 0.24)
			hu = wid * 0.36
			hv = len_z * float(tz.get("hv", 0.17))
			if tz.has("from_end"):
				center.z = bb.end.z - len_z * float(tz["from_end"])
		"trunk":
			center = Vector3(c.x, c.y, bb.position.z + len_z * 0.14)
			hu = wid * 0.36
			hv = len_z * float(tz.get("hv", 0.09))
			if tz.has("from_start"):
				center.z = bb.position.z + len_z * float(tz["from_start"])
		_:   # roof
			center = Vector3(c.x, c.y, c.z - len_z * 0.02)
			hu = wid * 0.30
			hv = len_z * float(tz.get("hv", 0.15))
			if tz.has("dz"):
				center.z = c.z + len_z * float(tz["dz"])
	var pos := center + r * (float(p["u"]) * hu) + dn * (float(p["v"]) * hv) + shift
	var basis := Basis(r, n, dn) * Basis(Vector3.UP, deg_to_rad(float(p["rotation"])))
	return {"xform": Transform3D(basis, pos), "size": Vector3(sz.x, box_y, sz.y), "hu": hu, "hv": hv}


# ───────────────────────────── مساعدات مربع التحكم على السيارة ─────────────────────────────

static func _tri_mesh(mi: MeshInstance3D) -> TriangleMesh:
	if mi.has_meta("_dc_tm"):
		return mi.get_meta("_dc_tm") as TriangleMesh
	var tm: TriangleMesh = mi.mesh.generate_triangle_mesh() if mi.mesh != null else null
	mi.set_meta("_dc_tm", tm)
	return tm


## أقرب تقاطع شعاع (بفضاء السيارة) مع أجزاء الدهان: {"pos": Vector3, "normal": Vector3} أو {}
static func ray_body(model: Node3D, car_id: String, from: Vector3, dir: Vector3) -> Dictionary:
	var best: Dictionary = {}
	var best_d := INF
	for n in _body_meshes(model, car_id):
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var tm := _tri_mesh(mi)
		if tm == null:
			continue
		var xf: Transform3D = model.transform * _rel(mi, model)
		var inv := xf.affine_inverse()
		var r: Dictionary = tm.intersect_ray(inv * from, (inv.basis * dir).normalized())
		if r.is_empty():
			continue
		var wp: Vector3 = xf * (r["position"] as Vector3)
		var d := from.distance_to(wp)
		if d < best_d:
			best_d = d
			best = {"pos": wp, "normal": (xf.basis * (r["normal"] as Vector3)).normalized()}
	return best


## إطار سطح الملصق بفضاء السيارة: origin (مركز السطح)، r (اتجاه u)، n (عمود السطح للخارج)، dn (اتجاه v)، hu/hv (نصف المدى بالمتر لـ u/v=1)
static func frame_of(model: Node3D, car_id: String, p: Dictionary) -> Dictionary:
	var bodies := _body_meshes(model, car_id)
	if bodies.is_empty():
		return {}
	var bb := _body_bounds(model, bodies)
	if bb.size.x < 0.01 or bb.size.y < 0.01 or bb.size.z < 0.01:
		return {}
	var ref: Dictionary = p.duplicate()
	ref["u"] = 0.0
	ref["v"] = 0.0
	ref["rotation"] = 0.0
	var pl := _place(ref, bb, car_id)
	var xf: Transform3D = pl["xform"]
	return {"origin": xf.origin, "r": xf.basis.x, "n": xf.basis.y, "dn": xf.basis.z, "hu": float(pl["hu"]), "hv": float(pl["hv"])}


## نقطة على سطح الهيكل الحقيقي تحت/قبالة (a على r، b على dn) من مركز السطح (بالمتر). لو ما فيه هيكل ترجع نقطة المستوى.
static func surface_point(model: Node3D, car_id: String, fr: Dictionary, a: float, b: float) -> Vector3:
	var n: Vector3 = fr["n"]
	var base: Vector3 = (fr["origin"] as Vector3) + (fr["r"] as Vector3) * a + (fr["dn"] as Vector3) * b
	var hit := ray_body(model, car_id, base + n * 2.0, -n)
	if hit.is_empty():
		return base
	return (hit["pos"] as Vector3) + (hit["normal"] as Vector3) * 0.004
