class_name GarageCarDisplay
extends Node3D
## معرض السيارات — سيارة واحدة ثابتة على أرضية الكراج (بدون منصة وبدون دوران).
## الكاميرا هي اللي تدور حولها تلقائياً (زاوية الدوران تُقرأ من orbit_angle() في GarageStage).
## التبديل بين السيارات بالأزرار فقط (next/prev). السحب يحرّك زاوية الكاميرا حول السيارة: drag(dx) / begin_drag() / end_drag().
## للعرض فقط: لا فيزياء ولا مجسمات تصادم. كل السيارات تُحمَّل في الخلفية وتُنشأ مرة واحدة (واحدة كل إطار) ثم
## يكون التبديل مجرد إظهار/إخفاء بحركة، فلا يصير تقطيع عند التبديل.

## تتغيّر السيارة المعروضة (للواجهة: اسم السيارة)
signal car_changed(car_id: String, label: String)

const CAR_ORDER: Array[String] = ["bmw", "supra", "challenger", "nissan", "audi", "m5", "landcruiser", "matv"]
const LABELS := {"bmw": "Luxury Coupe", "supra": "Sport Coupe GT", "challenger": "Muscle Car", "nissan": "4x4 Pickup", "audi": "Sport Wagon", "m5": "Super Sedan", "landcruiser": "Desert SUV", "matv": "Armored Truck"}
## السيارة واقفة مباشرة على أرضية الكراج (لا توجد منصة)
const TOP_Y := 0.02
const DRAG_RAD_PER_PX := 0.009
const SMOOTH := 14.0          # نعومة الدوران (أكبر = أسرع استجابة)
const RESUME_DELAY_MS := 1800 # بعد ما تترك السحب، الدوران التلقائي يرجع بعد هذي المدة

## سرعة دوران الكاميرا التلقائي حول السيارة (راديان/ثانية): دورة كاملة كل ~22 ثانية
@export var spin_speed := TAU / 22.0
@export var swap_time := 0.55
@export var slide_distance := 7.0

var index := 0
## يُفعَّل فقط أثناء مشهد السيارات
var active := false:
	set(v):
		active = v
		if v:
			_request_all()
			if _shown == "":
				show_car(index, 0)
		_update_processing()

var _cars: Dictionary = {}       # id -> holder (Node3D) بعد الإنشاء
var _requested: Array[String] = []
var _shown := ""
var _want := ""
var _want_dir := 0
var _angle := 0.0
var _target := 0.0
var _holding := false
var _vel := 0.0
var _drag_v := 0.0
var _resume_at := 0
## وضع التحريك اليدوي فقط (تبويب الملصقات): لا دوران تلقائي، الكاميرا تتحرك بسحبك فقط
var manual_only := false
## كاميرا حرة بالكامل (وضع تعديل السيارة): بدون دوران تلقائي وبدون زخم؛ تقف بالضبط على الزاوية اللي تتركها عندها
var free_look := false


func _ready() -> void:
	set_process(false)


func current_id() -> String:
	return CAR_ORDER[index]


func current_label() -> String:
	return String(LABELS.get(CAR_ORDER[index], CAR_ORDER[index]))


## زاوية الكاميرا حول السيارة (راديان). السيارة نفسها ما تتحرك أبداً.
func orbit_angle() -> float:
	return -_angle


func next() -> void:
	show_car(index + 1, 1)


func prev() -> void:
	show_car(index - 1, -1)


# ── سحب المستخدم: يحرّك السيارة فقط (يوقف الدوران التلقائي أو يدوّرها للجهة الثانية) ──

func begin_drag() -> void:
	_holding = true
	_vel = 0.0
	_drag_v = 0.0


func drag(dx: float) -> void:
	if not _holding:
		begin_drag()
	_target += dx * DRAG_RAD_PER_PX
	_drag_v = lerpf(_drag_v, dx * DRAG_RAD_PER_PX * 60.0, 0.4)


func end_drag() -> void:
	if not _holding:
		return
	_holding = false
	if free_look:
		_vel = 0.0
		return
	_vel = clampf(_drag_v, -5.0, 5.0)
	_resume_at = Time.get_ticks_msec() + RESUME_DELAY_MS


## dir: +1 السيارة الجديدة تدخل من اليمين، -1 من اليسار، 0 بدون انزلاق (أول ظهور)
func show_car(i: int, dir := 0) -> void:
	index = wrapi(i, 0, CAR_ORDER.size())
	var id: String = CAR_ORDER[index]
	car_changed.emit(id, current_label())
	_want = id
	_want_dir = dir
	_request_all()
	_apply_want()
	_update_processing()


func _request_all() -> void:
	# السيارة المطلوبة أولاً ثم الباقي
	var order: Array[String] = [CAR_ORDER[index]]
	for id in CAR_ORDER:
		if id != CAR_ORDER[index]:
			order.append(id)
	for id in order:
		if _cars.has(id) or _requested.has(id):
			continue
		_requested.append(id)
		ResourceTrace.threaded_request(String(CarVehicle.PROFILES[id]["model"]))


func _process(delta: float) -> void:
	# إنشاء سيارة واحدة فقط في كل إطار (يمنع التقطيع)
	for id in _requested:
		var path := String(CarVehicle.PROFILES[id]["model"])
		var st := ResourceLoader.load_threaded_get_status(path)
		if st == ResourceLoader.THREAD_LOAD_LOADED:
			var ps := ResourceTrace.threaded_get(path) as PackedScene
			_requested.erase(id)
			if ps != null:
				_spawn_hidden(ps, id)
				_apply_want()
			break
		elif st == ResourceLoader.THREAD_LOAD_FAILED or st == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			push_error("GarageCarDisplay: ما قدرت أحمّل: " + path)
			_requested.erase(id)
			break
	if active:
		if free_look:
			_vel = 0.0
		elif not _holding:
			if absf(_vel) > 0.02:
				_target += _vel * delta
				_vel *= exp(-3.2 * delta)
			else:
				_vel = 0.0
				if not manual_only and Time.get_ticks_msec() >= _resume_at:
					_target += spin_speed * delta
		_angle = lerpf(_angle, _target, 1.0 - exp(-SMOOTH * delta))
	_update_processing()


func _update_processing() -> void:
	set_process(active or not _requested.is_empty())


func _spawn_hidden(ps: PackedScene, id: String) -> void:
	var prof: Dictionary = CarVehicle.PROFILES[id]
	var holder := Node3D.new()
	holder.name = "Car_" + id
	holder.visible = false
	holder.position = Vector3(slide_distance, TOP_Y, 0.0)
	add_child(holder)
	var model := ps.instantiate() as Node3D
	holder.add_child(model)
	_strip_collisions(model)
	_fit_model(model, float(prof["wheelbase"]), float(prof["length"]))
	PlateText.apply(model, PlateText.get_text(id))   # النص المحفوظ على اللوحات
	if GlassTint.has_custom(id):
		GlassTint.apply(model, GlassTint.get_transparency(id), GlassTint.get_tint(id))   # زجاج الهيكل المحفوظ
	CarLook.apply(model, id)   # لون الهيكل/الجنوط/الكاليبر/الأضواء/النيون/الارتفاع المحفوظ
	CarDecals.apply(model, id)   # الملصقات المحفوظة (بعد الارتفاع لأنها تتبع مكان الهيكل)
	_cars[id] = holder


## يغيّر نص اللوحة على السيارة (يُستدعى من شاشة التعديل)
func set_plate_text(id: String, text: String) -> void:
	if _cars.has(id):
		PlateText.apply(_cars[id], text)


## يرجّع شكل السيارة (اللوحة + الزجاج) للمحفوظ بعد "تجاهل التعديلات"
func reset_look(id: String) -> void:
	if not _cars.has(id):
		return
	PlateText.apply(_cars[id], PlateText.get_saved_text(id))
	if GlassTint.has_saved(id):
		GlassTint.apply(_cars[id], GlassTint.get_saved_transparency(id), GlassTint.get_saved_tint(id))
	else:
		GlassTint.clear(_cars[id])
	CarLook.apply(_model_of(id), id)
	CarDecals.apply(_model_of(id), id)


## موديل السيارة نفسه (ابن الـ holder)
func _model_of(id: String) -> Node:
	var h: Node = _cars.get(id)
	if h == null or h.get_child_count() == 0:
		return null
	return h.get_child(0)


## يطبّق تعديلات الشكل (لون/جنوط/كاليبر/أضواء/نيون/ارتفاع) على السيارة (يُستدعى من شاشة التعديل)
func set_look(id: String) -> void:
	CarLook.apply(_model_of(id), id)
	CarDecals.apply(_model_of(id), id)   # الارتفاع يغيّر مكان الهيكل فنعيد ضبط الملصقات


## يطبّق الملصقات (إضافة/حذف/نقل/حجم/زاوية/شفافية/لون...) على السيارة (يُستدعى من شاشة التعديل عبر signal decals_changed)
## موديل السيارة المعروضة (للمحرر/مربع التحكم)
func model_for(id: String) -> Node3D:
	return _model_of(id) as Node3D


func set_decals(id: String) -> void:
	CarDecals.apply(_model_of(id), id)


## يغيّر شفافية/لون زجاج الهيكل على السيارة (يُستدعى من شاشة التعديل)
func set_glass(id: String, transparency: float, tint: Color) -> void:
	if _cars.has(id):
		GlassTint.apply(_cars[id], transparency, tint)


## يعرض السيارة المطلوبة (لو جاهزة) ويخرج السيارة السابقة بحركة انزلاق
func _apply_want() -> void:
	if _want == "" or not _cars.has(_want) or _want == _shown:
		return
	var id := _want
	var dir := _want_dir
	_want = ""
	var holder: Node3D = _cars[id]
	var tw := create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	var old: Node3D = _cars.get(_shown) as Node3D
	holder.rotation.y = 0.0   # السيارة ثابتة
	holder.visible = true
	if dir == 0 or old == null:
		holder.position = Vector3(0.0, TOP_Y, 0.0)
		holder.scale = Vector3.ONE * 0.88
		tw.tween_property(holder, "scale", Vector3.ONE, swap_time).set_trans(Tween.TRANS_BACK)
	else:
		holder.scale = Vector3.ONE
		holder.position = Vector3(slide_distance * dir, TOP_Y, 0.0)
		tw.tween_property(holder, "position:x", 0.0, swap_time)
	if old != null:
		if dir == 0:
			old.visible = false
		else:
			tw.tween_property(old, "position:x", -slide_distance * dir, swap_time)
			tw.chain().tween_callback(func() -> void:
				if old != _cars.get(_shown):
					old.visible = false)
	_shown = id
	_refresh_decals_later(id)


## يعيد بناء الملصقات بعد ما تظهر السيارة فعلياً (الـ Decal اللي ينبني والسيارة مخفية قد ما ينربط بمجسمها)
func _refresh_decals_later(id: String) -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	if not _cars.has(id) or not is_instance_valid(_cars[id]):
		return
	var m := _model_of(id)
	if m == null:
		return
	CarDecals.clear(m)
	CarDecals.apply(m, id)


## للعرض فقط: يحذف أي أجسام/أشكال تصادم قد تأتي مع الـ glb
func _strip_collisions(root: Node) -> void:
	for n in root.find_children("*", "CollisionObject3D", true, false):
		n.queue_free()
	for n in root.find_children("*", "CollisionShape3D", true, false):
		n.queue_free()


## نفس ضبط القياس في Car.gd: المقياس من قاعدة العجلات (Rim*)، مركز القاعدة على نقطة الأصل، والإطارات على y=0.
## الأمام = +Z كما في Car.gd، فتواجه السيارة الكاميرا عند زاوية 0.
func _fit_model(model: Node3D, wheelbase: float, length: float) -> void:
	model.scale = Vector3.ONE
	model.position = Vector3.ZERO
	var zs: Array[float] = []
	var xs: Array[float] = []
	for r in model.find_children("Rim*", "MeshInstance3D", true, false):
		var c := _aabb_of(model, r as MeshInstance3D).get_center()
		zs.append(c.z)
		xs.append(c.x)
	var all := _aabb_of(model, null)
	var s := 1.0
	var zc := all.get_center().z
	var xc := all.get_center().x
	if zs.size() >= 2 and (zs.max() - zs.min()) > 0.01:
		s = wheelbase / (zs.max() - zs.min())
		zc = (zs.max() + zs.min()) * 0.5
		xc = (xs.max() + xs.min()) * 0.5
	elif all.size.z > 0.01:
		s = length / all.size.z
	model.scale = Vector3.ONE * s
	model.position = Vector3(-xc * s, -all.position.y * s, -zc * s)
	# أجزاء صغيرة لا تحتاج ظلاً
	for mi in model.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		var sz := m.get_aabb().size * m.global_transform.basis.get_scale()
		if maxf(sz.x, maxf(sz.y, sz.z)) < 0.6:
			m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


## حدود مجسم (أو جزء منه لو only != null) بإحداثيات المجسم المحلية
func _aabb_of(root: Node3D, only: MeshInstance3D) -> AABB:
	var inv := root.global_transform.affine_inverse()
	var result := AABB()
	var first := true
	var meshes: Array = [only] if only != null else root.find_children("*", "MeshInstance3D", true, false)
	for n in meshes:
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var a: AABB = inv * mi.global_transform * mi.get_aabb()
		result = a if first else result.merge(a)
		first = false
	return result
