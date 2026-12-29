extends RefCounted
## يقص قطع M5 الملتصقة (رفارف، جنابيات، سبليتر، دفيوزر، شبك) من ميشات المجسم إلى نودات Part_* مستقلة.
## لازم ينادى بعد CarDamage.prepare وقبل CarDamage.attach. ملف الـ glb نفسه ما يتغير.

# الإحداثيات بالمتر داخل المجسم: x+ يسار السيارة، z+ المقدمة
const UNIT := AABB(Vector3(-1, 0, 0), Vector3(2, 1, 1))   # يخلي صناديق القص بالأمتار مباشرة

# [القطعة، الأب ("" = المجسم)، الميشات، [[أدنى، أعلى], ...]]
const CUTS := [
	["Part_FenderFL", "", ["Paint"], [[Vector3(0.62, 0.38, 0.95), Vector3(1.2, 1.05, 2.1)]]],
	["Part_FenderFR", "", ["Paint"], [[Vector3(-1.2, 0.38, 0.95), Vector3(-0.62, 1.05, 2.1)]]],
	["Part_FenderRL", "", ["Paint"], [[Vector3(0.62, 0.38, -2.15), Vector3(1.2, 1.12, -1.15)]]],
	["Part_FenderRR", "", ["Paint"], [[Vector3(-1.2, 0.38, -2.15), Vector3(-0.62, 1.12, -1.15)]]],
	["Part_SkirtL", "", ["Paint", "Base"], [[Vector3(0.74, 0.0, -1.0), Vector3(1.2, 0.38, 1.15)]]],
	["Part_SkirtR", "", ["Paint", "Base"], [[Vector3(-1.2, 0.0, -1.0), Vector3(-0.74, 0.38, 1.15)]]],
	["Part_Splitter", "Part_BumperF", ["Carbon_BF", "Base_BF", "Coloured_BF"], [[Vector3(-1.2, 0.0, 1.8), Vector3(1.2, 0.27, 3.0)]]],
	["Part_GrilleF", "Part_BumperF", ["Coloured_BF", "SpecularTint"], [[Vector3(-0.5, 0.45, 2.2), Vector3(0.5, 0.78, 3.0)]]],
	["Part_Diffuser", "Part_BumperR", ["Carbon_BR"], [[Vector3(-1.2, 0.0, -3.0), Vector3(1.2, 0.46, -2.0)]]],
]


static func run(model: Node3D) -> void:
	if model == null or model.find_child("Part_FenderFL", true, false) != null:
		return
	var inv := model.global_transform.affine_inverse()
	for c in CUTS:
		var parent: Node = model
		if String(c[1]) != "":
			parent = model.find_child(String(c[1]), true, false)
		if parent == null:
			continue
		var part := Node3D.new()
		part.name = String(c[0])
		var took := false
		var sources: Array = []
		for src_name in c[2]:
			var mi := parent.find_child(String(src_name), true, false) as MeshInstance3D
			if mi == null:
				mi = model.find_child(String(src_name), true, false) as MeshInstance3D   # ميش مشترك برا الأب (SpecularTint)
			if mi != null and mi.mesh != null:
				sources.append(mi)
		parent.add_child(part)
		for mi in sources:
			for box in c[3]:
				if CarDamage._split_mesh(mi, part, inv, UNIT, {"by": "tri", "min": box[0], "max": box[1]}):
					took = true
		if not took:
			parent.remove_child(part)
			part.free()
			push_warning("M5Carve: nothing to cut for " + String(c[0]))
