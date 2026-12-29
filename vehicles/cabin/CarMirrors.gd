class_name CarMirrors
extends RefCounted
## مرايات السيارة (القسم 1: البيانات فقط): يحدد لكل سيارة مكان ومقاس سطح زجاج كل مرآة جانبية، بنفس مقاس المرآة الموجودة.
## القسم 2 يضع كاميرا خلف كل مرآة، القسم 3 يعرض الصورة على السطح، القسم 4 يضيف تأثير الزجاج. هذا الملف لا يرسم شيئاً ولا يغير أي سيارة.
##
## كيف يعمل:
##  - السيارات اللي فيها نودات مرايا (Nissan / Land Cruiser، و Challenger / Audi بعد CarDamage.prepare اللي يقص Part_Mirror*):
##    المقاس والمكان يُقاسان من المرآة نفسها وقت التشغيل (نفس المقاس 100%).
##  - السيارات اللي ما فيها نودات (BMW / Supra / M-ATV): قيم تقديرية في FALLBACK (بالمتر، قبل SIZE_MULT). عدّلها بعد ما تشوفها بالـ debug_show.
##
## الاستخدام (بعد CarDamage.prepare مباشرة، مرة واحدة لكل سيارة):
##   var mirrors := CarMirrors.resolve(self, _model, car_id)   # Array من Dictionary
##   CarMirrors.debug_show(self, mirrors)                       # مربعات خضراء شفافة للتأكد من المكان (احذفها بعد التأكد)
## كل عنصر: {"id": "L"/"R", "side": +1 (يسار +X) / -1, "center": Vector3, "size": Vector2, "normal": Vector3, "xform": Transform3D, "source": "node"/"fallback", "node": Node3D أو null}
## كل الإحداثيات بفضاء السيارة (car-local): الأمام +Z، اليسار +X. سطح الزجاج يواجه الخلف (-Z).

const MirBank = preload("res://boot/MeshBank.gd")   # baked mesh reads

const SIZE_MULT := preload("res://vehicles/cars/CarUnits.gd").SIZE_MULT

## أسماء نودات المرايا لكل سيارة
const NODES := {
	"nissan": ["Part_MirrorL", "Part_MirrorR"],
	"landcruiser": ["Part_MirrorPX", "Part_MirrorNX"],
	"challenger": ["Part_MirrorPX", "Part_MirrorNX"],
	"audi": ["Part_MirrorPX", "Part_MirrorNX"],
	"m5": ["Part_MirrorL", "Part_MirrorR"],
}

## تقدير لسيارات بدون نودات مرايا: x = بعد المرآة عن المنتصف، y = ارتفاع المركز، z = مكانها للأمام، w / h = مقاس الزجاج (متر، قبل SIZE_MULT)
const FALLBACK := {
	"bmw": {"x": 1.03, "y": 1.10, "z": 0.42, "w": 0.17, "h": 0.11},
	"supra": {"x": 1.00, "y": 0.98, "z": 0.33, "w": 0.16, "h": 0.10},
	"matv": {"x": 1.18, "y": 1.85, "z": 0.75, "w": 0.24, "h": 0.34},
}

const INSET := 0.90          # الشاشة أصغر من هيكل المرآة بهذه النسبة (يبقى إطار حولها)
const MAX_ASPECT := 1.8      # أقصى نسبة عرض/ارتفاع للزجاج (يمنع أخذ ذراع المرآة كأنه زجاج)
const TOE_DEG := 6.0         # زاوية ميلان الزجاج للداخل نحو السائق
const FACE_GAP := 0.003      # م: الشاشة تبعد هذا عن الوجه الخلفي للمرآة حتى ما يصير z-fighting


static func resolve(car: Node3D, model: Node3D, car_id: String) -> Array:
	var out: Array = []
	# BMW / Supra / M-ATV: وجه المرآة جزء مستقل داخل الـ glb (MirrorFace_L / R) = نفس شكل ومقاس المرآة الأصلية بالضبط
	for side in [1, -1]:
		var face := _from_faces(car, model, side)
		if not face.is_empty():
			out.append(face)
	if not out.is_empty():
		return out
	var names: Array = NODES.get(car_id, [])
	for nm in names:
		var n := model.find_child(String(nm), true, false) as Node3D
		if n == null:
			continue
		var box := _box_in(car, n)
		if box.size.length() < 0.001:
			continue
		var d := _from_box(box, n)
		_refine(car, n, box, d)
		out.append(d)
	if out.is_empty() and FALLBACK.has(car_id):
		var f: Dictionary = FALLBACK[car_id]
		for side in [1, -1]:
			var c := Vector3(float(f["x"]) * side, float(f["y"]), float(f["z"])) * SIZE_MULT
			out.append(_make(side, c, Vector2(float(f["w"]), float(f["h"])) * SIZE_MULT, "fallback", null))
	if out.is_empty():
		push_warning("CarMirrors: no mirror found for car " + car_id)
	return out


## يقرأ أوجه المرآة من المجسم: MirrorFace_L (الرئيسية) و MirrorFace_L2 (الصغيرة في M-ATV). الشاشة تاخذ نفس المثلثات، كل وجه يعرض الصورة كاملة.
static func _from_faces(car: Node3D, model: Node3D, side: int) -> Dictionary:
	var tag := "L" if side > 0 else "R"
	var faces: Array = []   # مثلثات كل وجه بفضاء السيارة
	var host: Node3D = null
	for suffix in ["", "2"]:
		var mi := model.find_child("MirrorFace_" + tag + suffix, true, false) as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var xf := Transform3D.IDENTITY
		var c: Node = mi
		while c != null and c != car:
			if c is Node3D:
				xf = (c as Node3D).transform * xf
			c = c.get_parent()
		var pts := PackedVector3Array()
		for p in MirBank.faces(mi.mesh):
			pts.append(xf * p)
		if pts.size() >= 3:
			faces.append(pts)
			if host == null:
				host = mi.get_parent() as Node3D
	if faces.is_empty():
		return {}
	# اتجاه وحجم الوجه الرئيسي
	var main: PackedVector3Array = faces[0]
	var nsum := Vector3.ZERO
	for t in range(0, main.size() - 2, 3):
		var nr := (main[t + 1] - main[t]).cross(main[t + 2] - main[t])
		nsum += nr if nr.z < 0.0 else -nr
	var normal := nsum.normalized()
	var basis := Basis.looking_at(-normal, Vector3.UP)
	var box := AABB(main[0], Vector3.ZERO)
	for p in main:
		box = box.expand(p)
	var center := box.get_center()
	var inv := Transform3D(basis, center).affine_inverse()
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var nrms := PackedVector3Array()
	var size := Vector2.ZERO
	for pts: PackedVector3Array in faces:
		var mn := Vector2(INF, INF)
		var mx := Vector2(-INF, -INF)
		for p in pts:
			var lp := inv * p
			mn = mn.min(Vector2(lp.x, lp.y))
			mx = mx.max(Vector2(lp.x, lp.y))
		var sz := (mx - mn).max(Vector2(0.001, 0.001))
		if size == Vector2.ZERO:
			size = sz
		for t in range(0, pts.size() - 2, 3):
			var q := [inv * pts[t], inv * pts[t + 1], inv * pts[t + 2]]
			if (q[1].x - q[0].x) * (q[2].y - q[0].y) - (q[1].y - q[0].y) * (q[2].x - q[0].x) > 0.0:   # Godot: الوجه الأمامي = عقارب الساعة
				var tmp: Vector3 = q[1]
				q[1] = q[2]
				q[2] = tmp
			for v: Vector3 in q:
				verts.append(v + Vector3(0.0, 0.0, FACE_GAP))
				uvs.append(Vector2((v.x - mn.x) / sz.x, 1.0 - (v.y - mn.y) / sz.y))
				nrms.append(Vector3.BACK)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = nrms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return {
		"id": tag, "side": side, "center": center, "size": size, "normal": normal,
		"xform": Transform3D(basis, center), "source": "model", "node": host, "shape_mesh": am,
		"look": Vector3(side * 0.12, -0.05, -1.0).normalized(),   # الكاميرا تنظر للخلف (مثل مرآة مضبوطة للسائق)
	}


static func _from_box(box: AABB, n: Node3D) -> Dictionary:
	var side := 1 if box.get_center().x >= 0.0 else -1
	var h := box.size.y * INSET
	var w := minf(box.size.x * INSET, h * MAX_ASPECT)
	var outer := box.end.x if side > 0 else box.position.x   # الحافة الخارجية تبقى ثابتة، والعرض يُقص من جهة الذراع
	var cx := outer - side * (w * 0.5 + box.size.x * (1.0 - INSET) * 0.5)
	var c := Vector3(cx, box.get_center().y, box.position.z - FACE_GAP)
	return _make(side, c, Vector2(w, h), "node", n)


static func _make(side: int, center: Vector3, size: Vector2, source: String, n: Node3D) -> Dictionary:
	var toe := deg_to_rad(TOE_DEG)
	var normal := Vector3(-side * sin(toe), 0.0, -cos(toe)).normalized()
	return {
		"id": "L" if side > 0 else "R", "side": side, "center": center, "size": size, "normal": normal,
		"xform": Transform3D(Basis.looking_at(-normal, Vector3.UP), center),   # +Z المحلي = الوجه (QuadMesh يواجه +Z)
		"source": source, "node": n,
	}


const SHAPE_BACK_MIN := 0.55   # |normal.z| الأدنى للمثلثات اللي تعتبر وجه الزجاج الخلفي
const SHAPE_DEPTH := 0.45      # نسبة عمق المرآة (من الخلف) اللي نأخذ منها وجه الزجاج


## الشكل الحقيقي للزجاج: مثلثات الوجه الخلفي للمرآة نفسها تُسقط على مستوى واحد (نفس المقاس والشكل بالضبط، بدون تربيع).
## لو فشل (مثلثات قليلة) يبقى المستطيل القديم.
static func _refine(car: Node3D, n: Node3D, box: AABB, d: Dictionary) -> void:
	var zlim := box.position.z + maxf(0.012, box.size.z * SHAPE_DEPTH)
	var tris: Array = []   # كل عنصر: [a, b, c] بفضاء السيارة
	var list: Array = n.find_children("*", "MeshInstance3D", true, false)
	if n is MeshInstance3D:
		list.append(n)
	for mi in list:
		var m := mi as MeshInstance3D
		if m.mesh == null:
			continue
		var xf := Transform3D.IDENTITY
		var c: Node = m
		while c != null and c != car:
			if c is Node3D:
				xf = (c as Node3D).transform * xf
			c = c.get_parent()
		var vs: PackedVector3Array = MirBank.faces(m.mesh)   # baked; triangles in order (same triangles as the indexed read)
		for t in range(0, vs.size() - 2, 3):
			var a: Vector3 = xf * vs[t]
			var b: Vector3 = xf * vs[t + 1]
			var cc: Vector3 = xf * vs[t + 2]
			if maxf(a.z, maxf(b.z, cc.z)) > zlim:
				continue
			var nr := (b - a).cross(cc - a)
			if nr.length() < 0.000001:
				continue
			if absf(nr.normalized().z) < SHAPE_BACK_MIN:
				continue
			tris.append([a, b, cc])
	if tris.size() < 2:
		return
	var side: int = int(d["side"])
	# متوسط الاتجاه (مرجح بالمساحة) = اتجاه سطح الزجاج الحقيقي
	var nsum := Vector3.ZERO
	for t in tris:
		var nr: Vector3 = (t[1] - t[0]).cross(t[2] - t[0])
		nsum += nr if nr.z < 0.0 else -nr
	var normal := nsum.normalized()
	if normal.dot(d["normal"]) < 0.85:
		normal = d["normal"]
	var basis := Basis.looking_at(-normal, Vector3.UP)
	# حد عرض الزجاج: يقص ذراع المرآة لو دخل في الصورة
	var ymin := INF
	var ymax := -INF
	var xo := -INF if side > 0 else INF
	for t in tris:
		for p in t:
			ymin = minf(ymin, p.y)
			ymax = maxf(ymax, p.y)
			xo = maxf(xo, p.x) if side > 0 else minf(xo, p.x)
	var wmax := (ymax - ymin) * MAX_ASPECT
	var keep: Array = []
	for t in tris:
		var cx: float = (t[0].x + t[1].x + t[2].x) / 3.0
		if (side > 0 and cx >= xo - wmax) or (side < 0 and cx <= xo + wmax):
			keep.append(t)
	if keep.size() < 2:
		return
	var o := Vector3.ZERO
	var k := 0
	for t in keep:
		for p in t:
			o += p
			k += 1
	o /= float(k)
	var back := -INF
	for t in keep:
		for p in t:
			back = maxf(back, (p - o).dot(normal))
	o += normal * (back + FACE_GAP)   # المستوى خلف كل نقاط الوجه
	var inv := Transform3D(basis, o).affine_inverse()
	var mn := Vector2(INF, INF)
	var mx := Vector2(-INF, -INF)
	for t in keep:
		for p in t:
			var lp: Vector3 = inv * p
			mn = Vector2(minf(mn.x, lp.x), minf(mn.y, lp.y))
			mx = Vector2(maxf(mx.x, lp.x), maxf(mx.y, lp.y))
	var sz := mx - mn
	if sz.x < 0.02 or sz.y < 0.02:
		return
	var mid := (mn + mx) * 0.5
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var nrms := PackedVector3Array()
	for t in keep:
		var q: Array = []
		for p in t:
			var lp: Vector3 = inv * p
			q.append(Vector2(lp.x, lp.y))
		var cz: float = (q[1] - q[0]).x * (q[2] - q[0]).y - (q[1] - q[0]).y * (q[2] - q[0]).x
		if absf(cz) < 0.0000001:
			continue
		if cz > 0.0:   # Godot: الوجه الأمامي = عقارب الساعة
			var tmp = q[1]
			q[1] = q[2]
			q[2] = tmp
		for v in q:
			verts.append(Vector3(v.x - mid.x, v.y - mid.y, 0.0))
			uvs.append(Vector2((v.x - mn.x) / sz.x, 1.0 - (v.y - mn.y) / sz.y))
			nrms.append(Vector3.BACK)
	if verts.size() < 3:
		return
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = nrms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var center := Transform3D(basis, o) * Vector3(mid.x, mid.y, 0.0)
	d["size"] = sz
	d["center"] = center
	d["xform"] = Transform3D(basis, center)
	d["shape_mesh"] = am


## صندوق مجموع مشات النود في فضاء السيارة
static func _box_in(car: Node3D, root: Node3D) -> AABB:
	var out := AABB()
	var first := true
	var list: Array = root.find_children("*", "MeshInstance3D", true, false)
	if root is MeshInstance3D:
		list.append(root)
	for mi in list:
		var m := mi as MeshInstance3D
		var xf := Transform3D.IDENTITY
		var c: Node = m
		while c != null and c != car:
			if c is Node3D:
				xf = (c as Node3D).transform * xf
			c = c.get_parent()
		var a := m.get_aabb()
		for i in 8:
			var p: Vector3 = xf * a.get_endpoint(i)
			if first:
				out = AABB(p, Vector3.ZERO)
				first = false
			else:
				out = out.expand(p)
	return out


## للتأكد فقط: مربعات مكان الشاشات (خضراء شفافة، أو صورة الكاميرا مقلوبة أفقياً مثل المرآة إذا مرّرت tex = cams.textures). احذف العقدة "MirrorDebug" بعد التأكد.
static func debug_show(car: Node3D, list: Array, tex: Dictionary = {}) -> Node3D:
	var root := Node3D.new()
	root.name = "MirrorDebug"
	for m in list:
		var q := MeshInstance3D.new()
		var qm := QuadMesh.new()
		qm.size = m["size"]
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.0, 1.0, 0.4, 0.55)
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		if tex.has(m["id"]):
			mat.albedo_color = Color.WHITE
			mat.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
			mat.albedo_texture = tex[m["id"]]
			mat.uv1_scale = Vector3(-1.0, 1.0, 1.0)   # قلب أفقي (شكل المرآة)
			mat.uv1_offset = Vector3(1.0, 0.0, 0.0)
		q.layers = 1 << 19   # طبقة 20: مخفية عن كاميرات المرايات
		q.mesh = qm
		q.material_override = mat
		q.transform = m["xform"]
		root.add_child(q)
	car.add_child(root)
	return root
