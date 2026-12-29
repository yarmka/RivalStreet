class_name CarMirrorScreens
extends Node
## شاشات المرايات (القسم 3 + 5): لكل مرآة سطح (QuadMesh بنفس مقاس الزجاج من CarMirrors) يعرض صورة كاميرا المرآة (CarMirrorCams)
## بشيدر زجاج (mirror_glass.gdshader). الشاشة ابن نود المرآة (Part_Mirror*) فتنكسر وتطيح معها، وتختفي لو المرآة طاحت.
## التفعيل (القسم 5): الكاميرات تشتغل فقط لما اللاعب (هذا الجهاز) سايق هذي السيارة؛ بقية الوقت الزجاج يعكس السماء بدون كاميرا (صفر تكلفة).
##
## الاستخدام (CarSetup): CarMirrorScreens.attach(self, CarMirrors.resolve(self, _model, car_id), CarMirrorCams.eye_for(_prof))

const LoadConfig = preload("res://boot/LoadConfig.gd")
const SHADER := preload("res://vehicles/cabin/mirror_glass.gdshader")
const POLL := 0.25         # ث: كل كم نفحص هل اللاعب سايق السيارة
const LIVE_DELAY := 0.12   # ث: ننتظر أول صورة من الكاميرا قبل ما نظهرها (ما نطلع شاشة سودا)
const LOOK_POLL := 0.1     # ث: كل كم نفحص هل اللاعب ينظر للمرآة
const LOOK_DOT := 0.05     # الزجاج لازم يواجه الكاميرا (لو ظهره لك ما يرسم)
const LOOK_DIST := 30.0    # م: أبعد من كذا ما يرسم
const GS = preload("res://ui/GameSettings.gd")
const ULTRA_PRESET := 4    # GameSettings.PRESET_NAMES: 0 very low .. 4 ultra. Live mirrors ONLY on ultra.
const SEATED := 2          # CarBase.S.SEATED
## PERF (CPU bottleneck while driving): every live mirror is a FULL extra render of the city (own culling + draw calls: 175 -> 543 draw calls in the
## chase view). The glass is therefore live ONLY when the camera sits inside the cabin (first person); in the chase view it shows the cheap sky look.
const INSIDE_DIST := 1.9   # m: camera this close to the driver's eye = first-person view

var car: Node3D
var cams: CarMirrorCams
var _mats: Array = []
var _on := false
var _t := 0.0
var _delay := 0.0
var _look_t := 0.0
var _items: Array = []   # {id, node: Node3D (الشاشة), w: عرض الزجاج}
var _mirrors: Array = []
var _eye := Vector3(0.4, 1.2, 0.0)   # driver's eye in car space
var _inside := false                 # camera is in the cabin (mirrors may render)


static func attach(p_car: Node3D, mirrors: Array, eye: Vector3) -> CarMirrorScreens:
	if p_car == null or mirrors.is_empty():
		return null
	var s := CarMirrorScreens.new()
	s.name = "MirrorScreens"
	p_car.add_child(s)
	s.setup(p_car, mirrors, eye)
	return s


func setup(p_car: Node3D, mirrors: Array, eye: Vector3) -> void:
	car = p_car
	_eye = eye
	_mirrors = mirrors
	# LOAD: الـ SubViewports (كاميرات المرايا) كانت تنبني لكل سيارة (4-5 ثواني للسيارة الوحدة) مع إن المرايا الحية بس على ULTRA وبس للسيارة اللي تُسوَّق.
	# الحين تنبني أول ما تنقاد السيارة على ULTRA (_ensure_cams).
	if not LoadConfig.fast():
		cams = CarMirrorCams.attach(car, mirrors, eye)
	for m in mirrors:
		_add_screen(m)


func _ensure_cams() -> void:
	if cams != null or _mirrors.is_empty() or not is_instance_valid(car):
		return
	if int(GS.get_value("preset")) != ULTRA_PRESET:
		return
	cams = CarMirrorCams.attach(car, _mirrors, _eye)
	for i in _items.size():
		var id := String(_items[i]["id"])
		if cams.textures.has(id):
			(_mats[i] as ShaderMaterial).set_shader_parameter("mirror_tex", cams.textures[id])


func _add_screen(m: Dictionary) -> void:
	var id := String(m["id"])
	var size: Vector2 = m["size"]
	var host := m["node"] as Node3D
	if host == null or not is_instance_valid(host):
		host = car
	var qm := QuadMesh.new()
	qm.size = size
	var shape := m.get("shape_mesh") as Mesh   # الشكل الحقيقي لزجاج المرآة (من CarMirrors)
	var mat := ShaderMaterial.new()
	mat.shader = SHADER
	mat.set_shader_parameter("aspect", size.x / maxf(size.y, 0.01))
	mat.set_shader_parameter("use_rect", 0.0 if shape != null else 1.0)
	if cams != null and cams.textures.has(id):
		mat.set_shader_parameter("mirror_tex", cams.textures[id])
	mat.set_shader_parameter("live", 0.0)
	var mi := MeshInstance3D.new()
	mi.name = "MirrorScreen_" + id
	mi.mesh = shape if shape != null else qm
	mi.set_surface_override_material(0, mat)   # override (مو material_override): CarDamage ينسخها مع القطعة لما تنكسر
	mi.layers = CarMirrorCams.SCREEN_LAYER_BIT   # طبقة 20: كاميرات المرايات ما تشوفها
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	host.add_child(mi)
	mi.global_transform = car.global_transform * (m["xform"] as Transform3D)
	_mats.append(mat)
	_items.append({"id": id, "node": mi, "w": size.x})


func _process(delta: float) -> void:
	if car == null or not is_instance_valid(car):
		return
	if _delay > 0.0:
		_delay -= delta
		if _delay <= 0.0 and _on and _inside:
			_set_live(1.0)
	if _on and cams != null:
		_look_t += delta
		if _look_t >= LOOK_POLL:
			_look_t = 0.0
			_update_looking()
	_t += delta
	if _t < POLL:
		return
	_t = 0.0
	var want: bool = int(car.get("state")) == SEATED and bool(car.get("_drive")) and not bool(car.get("_remote")) and car.is_visible_in_tree()
	if want and cams == null:
		_ensure_cams()   # أول مرة تنقاد على ULTRA: نبني كاميرات المرايا الحين
		if cams != null and _on:
			cams.set_active(true)
			_update_looking()
	if want == _on:
		return
	_on = want
	if cams != null:
		cams.set_active(want)
		if want:
			_update_looking()
	if want:
		_delay = LIVE_DELAY
	else:
		_delay = 0.0
		_set_live(0.0)


func _set_live(v: float) -> void:
	for mat in _mats:
		(mat as ShaderMaterial).set_shader_parameter("live", v)


## القسم 6 (أداء): المرآة ترسم فقط لو الشاشة ظاهرة في كاميرا اللعب الحالية، تواجهها، وقريبة. غير كذا كاميرتها واقفة تماماً.
func _update_looking() -> void:
	var vp := get_viewport()
	var cam := vp.get_camera_3d() if vp != null else null
	var inside := int(GS.get_value("preset")) == ULTRA_PRESET and cam != null and car != null and cam.global_position.distance_to(car.global_transform * _eye) < INSIDE_DIST
	if inside != _inside:
		_inside = inside
		if inside:
			_delay = LIVE_DELAY      # first mirror picture comes before the glass shows it
		else:
			_delay = 0.0
			_set_live(0.0)           # chase view: back to the free sky look
	for it in _items:
		var node := it["node"] as Node3D
		var look := false
		if _inside and cam != null and node != null and is_instance_valid(node) and node.is_visible_in_tree():
			var gt := node.global_transform
			var n := gt.basis.z.normalized()           # وجه الزجاج
			var half := gt.basis.x.normalized() * float(it["w"]) * 0.5
			var to_cam := cam.global_position - gt.origin
			if to_cam.length() < LOOK_DIST and n.dot(to_cam.normalized()) > LOOK_DOT:
				look = cam.is_position_in_frustum(gt.origin) or cam.is_position_in_frustum(gt.origin + half) or cam.is_position_in_frustum(gt.origin - half)
		cams.set_mirror_enabled(String(it["id"]), look)
