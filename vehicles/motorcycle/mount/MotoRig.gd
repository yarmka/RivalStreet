class_name MotoRig
extends Node3D
## هوندا شادو: ميلان على الستاند، مقود، عجلات، مساعدات، دواسة تشغيل (كيك) مضافة بالكود، ودخان.
## فضاء الدراجة: الأرض y=0، المقدمة +Z، يسار الراكب +X. الحالة كلها تُضبط من MotoMountSequence.apply().

const HONDA := "res://vehicles/motorcycle/honda_shadow_parts.glb"
const DUCATI := "res://vehicles/motorcycle/DucatiBike.tscn"
const WHEEL_R := 0.326
const STAND_LEAN := 7.0      # درجة ميلان الدراجة وهي واقفة على الستاند
const STAND_DOWN := 17.0     # درجة فتح الستاند حتى يلمس طرفه الأرض
const KICK_PIVOT := Vector3(-0.215, 0.335, -0.11)
const KICK_ARM := 0.19
const KICK_REST := -10.0     # زاوية ذراع الكيك من العمود (سالب = للأمام)
const KICK_END := 108.0      # نهاية الدعسة (للخلف والأسفل)
const KICK_PEDAL_X := -0.355
const SPEEDO_KMH := 185.0      # سرعة آخر العداد (نص دورة، مطابقة للأرقام المطبوعة)
const GAUGE_NORMAL := Vector3(0.0, 0.625, -0.7806)   # وجه عداد الهوندا مائل للراكب: الإبرة تلف حوله

# نقاط التلامس (فضاء الدراجة وهي معتدلة بدون انضغاط)
var GRIP_L := Vector3(0.368, 1.064, 0.292)
var GRIP_R := Vector3(-0.368, 1.064, 0.292)
var PEG_L := Vector3(0.295, 0.31, 0.235)
var PEG_R := Vector3(-0.30, 0.285, 0.165)
var SHIFTER := Vector3(0.30, 0.315, 0.31)
var TANK := Vector3(0.02, 0.975, 0.17)
const SEAT := Vector3(0.0, 0.765, -0.24)

var lean_node: Node3D
var model: Node3D
var _sprung: Array[Node3D] = []
var _sprung_y: Array[float] = []
var _wheels: Array[Node3D] = []
var front_spin := 0.0   # زيادة دوران الكفر (تفحيط / قفل)، يكتبها MotoTyreFx
var rear_spin := 0.0
var _wheel_y: Array[float] = []
var _stand: Node3D
var _steer: Node3D
var _needle: Node3D
var _neutral: Node3D
var _kick: Node3D
var _fold: Node3D
var _puffs: CPUParticles3D

var ducati := false      # يُضبط قبل add_child
var _duc_stand: Node3D
var STEER_POINT := Vector3(0.005, 0.927, 0.426)   # المثلث العلوي (الهوندا تغيّره)
var STEER_AXIS := Vector3(0.0, 0.854, -0.520)     # ميل الشوكة
# المساعدات الحقيقية: الرفرف والكليبر ينزلون ويطلعون مع الكفر، فما يدخل فيهم
const TRAVEL_MIN := -0.04
const FRONT_TRAVEL := 0.07
const REAR_TRAVEL := 0.03    # خلوص الكفر الخلفي تحت المؤخرة في المجسمين
var _slider_f: Node3D       # غير المحمول الأمامي (ينزلق على محور الشوكة)
var _slider_r: Node3D       # غير المحمول الخلفي (الدوكاتي)
var _squash: Node3D         # أنابيب شوكة الهوندا: تقصر من تحت
var _fork: Node3D
var fork_bend := 0.0        # راديان: الشوكة منعوجة من صدمة أمامية
var _dashboard: Node3D

var sag := 0.0
var kick_angle := KICK_REST


func _ready() -> void:
	if ducati:
		_ready_ducati()
		return
	lean_node = Node3D.new()
	add_child(lean_node)
	model = (load(HONDA) as PackedScene).instantiate()
	lean_node.add_child(model)
	for n in ["Body", "Steering", "RearLights"]:
		var node := model.find_child(n, true, false) as Node3D
		_sprung.append(node)
		_sprung_y.append(node.position.y)
	_steer = _sprung[1]
	for n in ["FrontWheel", "RearWheel"]:
		var w := model.find_child(n, true, false) as Node3D
		_wheels.append(w)
		_wheel_y.append(w.position.y)
	_stand = model.find_child("Stand", true, false) as Node3D
	# الدركسون كله يلف على محور الشوكة، والرفرف مع الكفر
	STEER_POINT = _steer.position
	var axle := _wheels[0].position
	STEER_AXIS = Vector3(0.0, -axle.y, -axle.z).normalized()
	_fork = _steer
	_slider_f = _group(_fork, ["FrontWheel", "front_fender"])
	_squash = _group(_fork, ["fork_L", "fork_R", "fork_center"])
	var dash: Node3D = preload("res://vehicles/motorcycle/HondaDash.gd").new()
	dash.name = "Dashboard"
	model.add_child(dash)
	_needle = model.find_child("gauge_needle", true, false) as Node3D
	_neutral = model.find_child("gauge_lamp_neutral", true, false) as Node3D
	_build_kick()
	_build_smoke()
	set_state(STAND_LEAN, 1.0, 0.0, KICK_REST, 0.0)


## مقاسات XDiavel S مقاسة من المجسم.
func _ready_ducati() -> void:
	GRIP_L = Vector3(0.358, 1.072, 0.195)
	GRIP_R = Vector3(-0.357, 1.074, 0.195)
	PEG_L = Vector3(0.285, 0.33, 0.19)
	PEG_R = Vector3(-0.285, 0.33, 0.19)
	SHIFTER = Vector3(0.24, 0.33, 0.27)
	TANK = Vector3(0.02, 0.99, 0.06)
	lean_node = Node3D.new()
	add_child(lean_node)
	model = (load(DUCATI) as PackedScene).instantiate()
	lean_node.add_child(model)
	for n in model.find_children("fx_*", "Node3D", true, false):
		n.visible = false
	var body := model.find_child("Ducati_XDiavel", true, false) as Node3D
	_sprung = [body]
	_sprung_y = [body.position.y]
	for n in ["FrontWheel", "RearWheel"]:
		var w := model.find_child(n, true, false) as Node3D
		_wheels.append(w)
		_wheel_y.append(w.position.y)
	_steer = body
	# مجموعة الدركسون: تدور حول محور الشوكة
	_fork = Node3D.new()
	_fork.position = STEER_POINT
	body.add_child(_fork)
	for n in ["FrontSuspension", "Handlebar", "Headlight", "FrontWheel"]:
		var part := model.find_child(n, true, false) as Node3D
		if part:
			part.reparent(_fork)
	_slider_f = _group(_fork, ["FrontWheel", "front_fender", "front_fender_hose_bridge", "front_brake_caliper_L",
		"front_brake_caliper_R", "fork_foot_L", "fork_foot_R", "fork_inner_chrome_L", "fork_inner_chrome_R",
		"brake_hose_fitting_L", "brake_hose_fitting_R"])
	_slider_r = _group(body, ["RearWheel", "RearEnd", "swingarm"])
	_dashboard = model.get_node_or_null("Dashboard") as Node3D
	# الستاند مطوي في المجسم: نعلّقه على محور ونفتحه بالكود
	var pivot := Vector3(0.179, 0.335, -0.098)
	_duc_stand = Node3D.new()
	_duc_stand.position = pivot
	body.add_child(_duc_stand)
	for n in ["side_stand", "side_stand_bracket"]:
		var part := model.find_child(n, true, false) as Node3D
		if part:
			part.reparent(_duc_stand)
	_build_smoke()
	_puffs.position = Vector3(-0.2, 0.36, -0.75)
	set_state(STAND_LEAN, 1.0, 0.0, KICK_REST, 0.0)


func _group(parent: Node3D, names: Array) -> Node3D:
	var g := Node3D.new()
	parent.add_child(g)
	for n in names:
		var part := model.find_child(n, true, false) as Node3D
		if part != null:
			part.reparent(g)
	return g


## front / rear: انضغاط كل عجلة بالنسبة للجسم (م، موجب = تطلع).
func _suspend(front: float, rear: float) -> void:
	front = clampf(front, TRAVEL_MIN, FRONT_TRAVEL)
	rear = clampf(rear, TRAVEL_MIN, REAR_TRAVEL)
	var axis := STEER_AXIS.normalized()
	var slide := front / axis.y
	_slider_f.position = axis * slide
	if _squash != null:   # الأنبوب يقصر من أسفل ورأسه ثابت في المثلث العلوي
		var top := axis * ((1.0 - STEER_POINT.y) / axis.y)
		var rot := Basis(Quaternion(Vector3.UP, axis))
		var b := rot * Basis.from_scale(Vector3(1.0, 1.0 - slide / ((1.0 - WHEEL_R) / axis.y), 1.0)) * rot.transposed()
		_squash.transform = Transform3D(b, top - b * top)
	if _slider_r != null:
		_slider_r.position.y = rear
	else:   # الهوندا: الكفر الخلفي ليس تحت الجسم المحمول
		_wheels[1].position.y = _wheel_y[1] - sag + rear


func _mat(c: Color, metal: float, rough: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.metallic = metal
	m.roughness = rough
	return m


func _cyl(parent: Node3D, a: Vector3, b: Vector3, r: float, m: Material) -> void:
	var mi := MeshInstance3D.new()
	var c := CylinderMesh.new()
	c.top_radius = r
	c.bottom_radius = r
	c.height = a.distance_to(b)
	c.radial_segments = 10
	c.rings = 0
	c.material = m
	mi.mesh = c
	mi.position = (a + b) * 0.5
	mi.quaternion = Quaternion(Vector3.UP, (b - a).normalized())
	parent.add_child(mi)


func _build_kick() -> void:
	var chrome := _mat(Color(0.75, 0.76, 0.78), 0.9, 0.22)
	var rubber := _mat(Color(0.04, 0.04, 0.04), 0.0, 0.9)
	_kick = Node3D.new()
	_kick.position = KICK_PIVOT
	lean_node.add_child(_kick)
	var tip := Vector3(KICK_PEDAL_X + 0.075 - KICK_PIVOT.x, KICK_ARM, 0)
	_cyl(_kick, Vector3(0.06, 0, 0), Vector3(tip.x, 0, 0), 0.022, chrome)
	_cyl(_kick, Vector3(tip.x, 0, 0), tip, 0.013, chrome)
	_fold = Node3D.new()
	_fold.position = tip
	_kick.add_child(_fold)
	_cyl(_fold, Vector3.ZERO, Vector3(-0.11, 0, 0), 0.017, rubber)


func _build_smoke() -> void:
	_puffs = CPUParticles3D.new()
	_puffs.position = Vector3(-0.22, 0.27, -0.95)
	_puffs.amount = 18
	_puffs.lifetime = 0.9
	_puffs.emitting = false
	_puffs.local_coords = false
	_puffs.direction = Vector3(-0.15, 0.1, -1)
	_puffs.spread = 14.0
	_puffs.initial_velocity_min = 0.5
	_puffs.initial_velocity_max = 1.0
	_puffs.gravity = Vector3(0, 0.35, 0)
	_puffs.scale_amount_min = 0.6
	_puffs.scale_amount_max = 1.4
	var curve := Curve.new()
	curve.add_point(Vector2(0, 0.35))
	curve.add_point(Vector2(1, 2.0))
	_puffs.scale_amount_curve = curve
	var ramp := Gradient.new()
	ramp.set_color(0, Color(0.55, 0.55, 0.58, 0.22))
	ramp.set_color(1, Color(0.6, 0.6, 0.62, 0.0))
	_puffs.color_ramp = ramp
	var sm := QuadMesh.new()
	sm.size = Vector2(0.16, 0.16)
	sm.material = preload("res://weapons/FireFx.gd").smoke_material(0.0)
	_puffs.angle_min = -180.0
	_puffs.angle_max = 180.0
	_puffs.mesh = sm
	lean_node.add_child(_puffs)


## lean_deg: موجب = مائلة لليسار. stand: 1 مفتوح .. 0 مطوي.
func set_state(lean_deg: float, stand: float, sag_m: float, kick_deg: float, travelled: float,
		fold: float = 0.0, engine: float = 0.0, needle: float = 0.0, shake: float = 0.0, t: float = 0.0, smoke: float = 0.0) -> void:
	sag = sag_m
	kick_angle = kick_deg
	lean_node.rotation_degrees.z = -lean_deg
	var vib := (sin(t * 191.0) * 0.0016 + sin(t * 127.0) * 0.0011) * shake
	lean_node.position = Vector3(vib * 0.6, 0, 0)
	for i in _sprung.size():
		_sprung[i].position.y = _sprung_y[i] - sag + vib
	for i in _wheels.size():
		_wheels[i].rotation.x = travelled / WHEEL_R + (front_spin if i == 0 else rear_spin)
	_suspend(sag - vib, sag - vib)
	if ducati:
		var folded := Vector3(0.0, -0.21, -0.97).normalized()
		var down := Vector3(0.36, -0.90, -0.25).normalized()
		var q := Quaternion.IDENTITY.slerp(Quaternion(folded, down), stand)
		_duc_stand.basis = Basis(q).scaled(Vector3.ONE * lerpf(1.0, 1.12, stand))
	else:
		_stand.rotation = Vector3(deg_to_rad((1.0 - stand) * 82.0), 0, deg_to_rad(STAND_DOWN) * stand)
		_stand.position.y = 0.292 - sag
		_kick.position.y = KICK_PIVOT.y - sag
		_kick.rotation_degrees.x = -kick_deg
		_fold.scale.x = lerpf(0.25, 1.0, fold)
	if _needle:
		_needle.basis = Basis(GAUGE_NORMAL, -clampf(needle, 0.0, 1.0) * PI)
	if _neutral:
		_neutral.visible = engine > 0.0
	_puffs.emitting = smoke > 0.0


## تحويل الدركسون في فضاء الدراجة (للكفوف).
func steer_transform(angle: float) -> Transform3D:
	var q := Basis(STEER_AXIS.normalized(), angle)
	return Transform3D(q, STEER_POINT - q * STEER_POINT)


## بعد set_state أثناء القيادة: لف المقود وحركة العجلتين مع المساعدات.
func ride_visual(front_off: float, rear_off: float, angle: float) -> void:
	if _fork == null:
		return
	_fork.basis = Basis(Vector3.RIGHT, fork_bend) * Basis(STEER_AXIS.normalized(), angle)
	if _dashboard != null:
		_dashboard.transform = steer_transform(angle)
	_suspend(sag + front_off, sag + rear_off)


## نقطة تلامس بالفضاء المحلي لـ MotoRig (تتبع الميلان والمساعدات).
func point(p: Vector3, sprung := true) -> Vector3:
	var q := p
	if sprung:
		q.y -= sag
	return lean_node.transform * q


func kick_point(angle := INF) -> Vector3:
	var a := deg_to_rad(kick_angle if angle == INF else angle)
	return point(Vector3(KICK_PEDAL_X, KICK_PIVOT.y + cos(a) * KICK_ARM + 0.018, KICK_PIVOT.z - sin(a) * KICK_ARM))
