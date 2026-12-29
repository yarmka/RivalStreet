extends RefCounted
## خبز تضاريس المدينة الجديدة (NewCity._build_terrain): الارتفاعات + مصفوفات الميش (vertex/normal/uv/index).
## أول مرة تنحسب حياً مثل قبل وتنحفظ، من التشغيل الثاني تنقرأ جاهزة بدون حلقات GDScript (30 ألف نقطة + 180 ألف index).
## القسم 5: ينحفظ ويتقرأ على الجهاز فقط: user://baked/city/terrain.res (بدون أدوات، بدون كمبيوتر، بدون ملفات داخل المشروع).
## لو التوقيع أو الأحجام ما تطابق = يرجع الحساب الحي وينحفظ الجديد (ما ينكسر شي). لتصفير الخبز: امسح بيانات التطبيق.

const MeshBank = preload("res://boot/MeshBank.gd")
const MeshBankData = preload("res://boot/MeshBankData.gd")
const BakeStatus = preload("res://boot/BakeStatus.gd")
const FILE := "city/terrain.res"
const VERSION := 1


## يرجع {"h","v","n","u","i"} أو {} لو ما فيه خبز صالح.
static func load_terrain(sig: String, n_pts: int, n_idx: int) -> Dictionary:
	BakeStatus.put("terrain", "run")
	for root in [MeshBank.DIR_USER]:
		var p: String = String(root) + FILE
		if not FileAccess.file_exists(p):
			continue
		var r: Resource = ResourceLoader.load(p, "", ResourceLoader.CACHE_MODE_IGNORE)
		if r == null or not (r.get("data") is Dictionary) or int(r.get("version")) != VERSION:
			continue
		var d: Dictionary = r.get("data")
		if String(d.get("sig", "")) != sig:
			push_warning("[CityBake] terrain: signature changed -> live compute (" + p + ")")
			continue
		var h: Variant = d.get("h")
		var v: Variant = d.get("v")
		var n: Variant = d.get("n")
		var u: Variant = d.get("u")
		var i: Variant = d.get("i")
		if not (h is PackedFloat32Array and v is PackedVector3Array and n is PackedVector3Array and u is PackedVector2Array and i is PackedInt32Array):
			continue
		if (h as PackedFloat32Array).size() != n_pts or (v as PackedVector3Array).size() != n_pts \
				or (n as PackedVector3Array).size() != n_pts or (u as PackedVector2Array).size() != n_pts \
				or (i as PackedInt32Array).size() != n_idx:
			continue
		push_warning("[CityBake] terrain: baked (%s)" % p)
		BakeStatus.put("terrain", "done", "من المحفوظ")
		return {"h": h, "v": v, "n": n, "u": u, "i": i}
	return {}


static func save_terrain(sig: String, arrays: Dictionary) -> void:
	var res := MeshBankData.new()
	res.version = VERSION
	var data: Dictionary = arrays.duplicate()
	data["sig"] = sig
	res.data = data
	for root in [MeshBank.DIR_USER]:
		var dir: String = (String(root) + FILE).get_base_dir()
		DirAccess.make_dir_recursive_absolute(dir)
		var tmp: String = dir + "/tmp_terrain.res"
		var err: int = ResourceSaver.save(res, tmp, ResourceSaver.FLAG_COMPRESS)
		if err == OK:
			var fin: String = String(root) + FILE
			if FileAccess.file_exists(fin):
				DirAccess.remove_absolute(fin)
			err = DirAccess.rename_absolute(tmp, fin)
		print("[CityBake] terrain saved ", String(root) + FILE, " err=", err)
		if err == OK:
			BakeStatus.put("terrain", "done", "انخبز وانحفظ")
			return
	BakeStatus.put("terrain", "fail", "ما انحفظ")
