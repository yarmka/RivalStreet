extends RefCounted
## قشط دهان M5 إلى الأبيض. خامة overlay لكل ميش مدهون، وتنتقل مع القطعة إذا طارت.

const SHADER := preload("res://vehicles/cars/m5/damage/m5_scrape.gdshader")
const MAX_HITS := 16
const MIN_FORCE := 90.0

var _mats := {}              # MeshInstance3D -> ShaderMaterial
var _hits: Array[Vector4] = []


func setup(model: Node3D) -> void:
	var inv := model.global_transform.affine_inverse()
	for n in model.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null or not String(mi.name).begins_with("Paint"):
			continue
		var m := ShaderMaterial.new()
		m.shader = SHADER
		m.set_shader_parameter("mesh_to_model", Projection(inv * mi.global_transform))
		_mats[mi] = m


## point = مكان الصدمة بإحداثيات المجسم
func add_hit(point: Vector3, force: float) -> void:
	if force < MIN_FORCE:
		return
	var radius := clampf(0.10 + force * 0.0007, 0.14, 0.60)
	var merged := false
	for i in _hits.size():
		var h := _hits[i]
		if point.distance_to(Vector3(h.x, h.y, h.z)) < h.w * 0.5:
			_hits[i] = Vector4(h.x, h.y, h.z, minf(maxf(h.w, radius) + 0.04, 0.70))
			merged = true
			break
	if not merged:
		if _hits.size() >= MAX_HITS:
			_hits.pop_front()
		_hits.append(Vector4(point.x, point.y, point.z, radius))
	_push()


func _push() -> void:
	var data: Array[Vector4] = _hits.duplicate()
	data.resize(MAX_HITS)
	for mi in _mats:
		if not is_instance_valid(mi):
			continue
		var m: ShaderMaterial = _mats[mi]
		m.set_shader_parameter("hits", data)
		if not _hits.is_empty() and mi.material_overlay != m:
			if mi.material_overlay != null:
				m.next_pass = mi.material_overlay   # نحافظ على خدوش الاحتكاك (ScrapeFx) إن وجدت
			mi.material_overlay = m


## القطعة اللي طارت تاخذ نفس خدوشها
func copy_to(src: MeshInstance3D, dst: MeshInstance3D) -> void:
	if not _hits.is_empty() and _mats.has(src):
		dst.material_overlay = _mats[src]


func clear() -> void:
	_hits.clear()
	for mi in _mats:
		if is_instance_valid(mi) and mi.material_overlay == _mats[mi]:
			mi.material_overlay = null
		(_mats[mi] as ShaderMaterial).next_pass = null
	_push()
