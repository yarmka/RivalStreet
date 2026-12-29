extends RefCounted
## "خبز" نتائج القص الثقيلة (قص أجزاء السيارات CarDamage._split_mesh + تلوين/تبسيط جسم الشرطي PoliceOutfit + وجوه/هياكل السيارات).
## المشكلة: هذي تقرأ surface_get_arrays وتحسب من جديد كل تشغيل = ثواني طويلة على شاشة التحميل.
## الحل (بدون أي أداة وبدون كمبيوتر): أول مرة تنحسب حياً وتنحفظ في user://baked/<مجموعة>/bank_<اسم>.res على نفس الجهاز.
## من التشغيل الثاني تنقرأ جاهزة. لو المفتاح ما تطابق (تغيّر الموديل أو القواعد) ترجع تحسب حياً وتحفظ الجديد = ما ينكسر شي.
## الحفظ يصير مرة وحدة في آخر WarmUp (MeshBank.flush). أول تشغيل بطيء، الثاني سريع.
## ما عاد فيه ملفات مخبوزة داخل المشروع (res://) ولا متغيرات بيئة. لتصفير الخبز: امسح بيانات التطبيق (أو مجلد user://baked).

const MeshBankData = preload("res://boot/MeshBankData.gd")
const BakeStatus = preload("res://boot/BakeStatus.gd")
## كل الخبز في مجلد واحد user://baked/ ، وكل نوع في مجلده: baked/cars  baked/police  baked/city  baked/forest  baked/misc
## (المجموعة = أول كلمة من اسم البنك: car_fit -> cars ، police_col -> police).
const DIR_USER := "user://baked/"
const OLD_USER_DIRS := ["user://baked_meshes"]   # مسار قديم: ينحذف من الجهاز مرة وحدة (الخبز الجديد ما يقرأ منه)
const GROUPS := {"car": "cars", "police": "police"}
const VERSION := 1

static var _banks: Dictionary = {}   # اسم البنك -> {مفتاح: قيمة}
static var _dirty: Dictionary = {}   # اسم البنك -> true (تغيّر وينكتب في flush)
static var _hits: int = 0
static var _misses: int = 0
static var _purged: bool = false


## تشغيل من محرر Godot (كمبيوتر أو جوال). الخبز ما يتغير فيه؛ بقية السكربتات تستعمله لسلوك المحرر فقط.
static func editor_run() -> bool:
	return Engine.is_editor_hint() or (OS.has_feature("editor") and not OS.has_feature("template"))


static func _name(bank: String) -> String:
	return "bank_" + bank + ".res"


## مجلد البنك: baked/<مجموعة>/  (cars / police / misc)
static func _dir(root: String, bank: String) -> String:
	return root + String(GROUPS.get(bank.get_slice("_", 0), "misc")) + "/"


## يمسح مجلدات الخبز القديمة من الجهاز (مرة وحدة بالجلسة). آمن لو ما هي موجودة.
static func purge_legacy() -> void:
	if _purged:
		return
	_purged = true
	for d in OLD_USER_DIRS:
		_rm_tree(String(d))


static func _rm_tree(dir: String) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	var da := DirAccess.open(dir)
	if da != null:
		for f in da.get_files():
			DirAccess.remove_absolute(dir + "/" + f)
		for sub in da.get_directories():
			_rm_tree(dir + "/" + sub)
	DirAccess.remove_absolute(dir)


static func _read(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var r: Resource = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	if r != null and r.get("data") is Dictionary and int(r.get("version")) == VERSION:
		return r.get("data")
	return {}   # ملف تالف أو نسخة قديمة: نعتبره فاضي ويتبنى من جديد


static func _bank(bank: String) -> Dictionary:
	if _banks.has(bank):
		return _banks[bank]
	var d: Dictionary = _read(_dir(DIR_USER, bank) + _name(bank)).duplicate()
	_banks[bank] = d
	return d


## القيمة المخبوزة، أو null (ما فيه: تنحسب حياً وتنحفظ بـ put).
static func fetch(bank: String, key: String) -> Variant:
	var d: Dictionary = _bank(bank)
	if d.has(key):
		_hits += 1
		return d[key]
	_misses += 1
	return null


## يحفظ نتيجة محسوبة حياً (في الذاكرة الحين، وعلى القرص في flush).
static func put(bank: String, key: String, value: Variant) -> void:
	(_bank(bank) as Dictionary)[key] = value
	_dirty[bank] = true


## يكتب كل البنوك اللي تغيّرت. يُستدعى في آخر WarmUp (آمن لو انستدعى أكثر من مرة).
static func flush() -> void:
	if _hits + _misses > 0:
		push_warning("[BANK] hits=%d misses=%d (miss = حُسب حياً)" % [_hits, _misses])
	purge_legacy()
	var failed: int = 0
	var saved: int = 0
	for bank in _dirty.keys():
		var res := MeshBankData.new()
		res.version = VERSION
		res.data = _bank(String(bank))
		var dir: String = _dir(DIR_USER, String(bank))
		_mkdir(dir)
		var tmp: String = dir + "tmp_" + _name(String(bank))
		var err: int = ResourceSaver.save(res, tmp, ResourceSaver.FLAG_COMPRESS)
		if err == OK:
			# نكتب بملف مؤقت ثم نبدّل: لو انقفلت اللعبة وسط الحفظ ما يتلف البنك القديم
			var fin: String = dir + _name(String(bank))
			if FileAccess.file_exists(fin):
				DirAccess.remove_absolute(fin)
			err = DirAccess.rename_absolute(tmp, fin)
		print("[BANK] saved ", dir + _name(String(bank)), " keys=", (res.data as Dictionary).size(), " err=", err)
		if err == OK:
			saved += 1
		else:
			failed += 1
	_dirty.clear()
	if failed > 0:
		BakeStatus.put("meshes", "fail", "ما انحفظ %d" % failed)
	else:
		BakeStatus.put("meshes", "done", "انحفظ %d" % saved if saved > 0 else "من المحفوظ")


static func _mkdir(dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(dir)


## وجوه الميش (مثلثات بفضاء الميش) بدون قراءة الـ GPU على التشغيلات التالية. div>0: عيّنة بخطوة size/div (نفس طريقة الكود القديم).
static func faces(mesh: Mesh, div: int = 0) -> PackedVector3Array:
	var am := mesh as ArrayMesh
	var key := ""
	if am != null:
		key = hash_of("faces|" + mesh_sig(am) + "|" + str(div))
		var hit: Variant = fetch("car_faces", key)
		if hit != null:
			return (hit as Dictionary).get("f", PackedVector3Array())
	var f: PackedVector3Array = mesh.get_faces()
	if div > 0:
		var st := maxi(1, f.size() / div)
		var o := PackedVector3Array()
		for i in range(0, f.size(), st):
			o.append(f[i])
		f = o
	if key != "":
		put("car_faces", key, {"f": f})
	return f


## الهيكل المحدب للميش (create_convex_shape) مخبوز.
static func hull_points(mesh: Mesh) -> PackedVector3Array:
	var am := mesh as ArrayMesh
	var key := ""
	if am != null:
		key = hash_of("hull|" + mesh_sig(am))
		var hit: Variant = fetch("car_hull", key)
		if hit != null:
			return (hit as Dictionary).get("p", PackedVector3Array())
	var h := mesh.create_convex_shape(true, true) as ConvexPolygonShape3D
	var pts: PackedVector3Array = h.points if h != null else PackedVector3Array()
	if key != "":
		put("car_hull", key, {"p": pts})
	return pts


# ───────────── مفاتيح (بدون أي قراءة من الـ GPU) ─────────────

## توقيع الميش من أرقام مخزّنة في ArrayMesh نفسه (لا surface_get_arrays).
static func mesh_sig(m: ArrayMesh) -> String:
	var s := PackedStringArray()
	for i in m.get_surface_count():
		s.append("%d:%d:%d" % [m.surface_get_array_len(i), m.surface_get_array_index_len(i), m.surface_get_format(i)])
	s.append(aabb_str(m.get_aabb()))
	return "|".join(s)


## تقريب 1 سم: يمنع اختلاف المفتاح بسبب ضجيج الفاصلة العائمة (مكان السيارة في العالم) أو -0.
static func _q(v: float) -> int:
	return roundi(v * 100.0)


static func vec_str(v: Vector3) -> String:
	return "%d,%d,%d" % [_q(v.x), _q(v.y), _q(v.z)]


static func aabb_str(b: AABB) -> String:
	return vec_str(b.position) + ";" + vec_str(b.size)


static func xf_str(t: Transform3D) -> String:
	return vec_str(t.basis.x) + ";" + vec_str(t.basis.y) + ";" + vec_str(t.basis.z) + ";" + vec_str(t.origin)


static func hash_of(s: String) -> String:
	return s.md5_text()


## قاعدة القص كنص ثابت (مفاتيح مرتبة، الأرقام مقرّبة).
static func rule_str(r: Dictionary) -> String:
	var ks: Array = r.keys()
	ks.sort()
	var out := PackedStringArray()
	for k in ks:
		var v: Variant = r[k]
		var t: String
		if v is Vector3:
			t = vec_str(v)
		elif v is AABB:
			t = aabb_str(v)
		elif v is float:
			t = str(_q(v))
		else:
			t = str(v)
		out.append("%s=%s" % [str(k), t])
	return ",".join(out)
