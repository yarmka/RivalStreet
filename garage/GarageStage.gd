class_name GarageStage
extends Node3D
## المرحلة 1: مشهد الكراج (تحميل + قياس تلقائي + إضاءة + كاميرا بمشاهد).
## يشتغل لوحده (F6) أو يُضاف داخل SubViewport في شاشة البروفايل.
## المراحل القادمة تستخدم: get_anchor("character") / get_anchor("cars") و show_view(...)

signal view_changed(view_name: String)

@export_file("*.glb") var garage_path := "res://garage/garage_workshop.glb"
## الكراج الجديد (ورشة حقيقية بالمتر): ما يُقاس تلقائياً، يُكبَّر مرة واحدة بـ layout_scale، وأرضيته عند y=0 ومركزه الداخلي عند x=z=0 (كما في الـ glb).
## للرجوع للكراج القديم: garage_path = garage_small.glb و fixed_layout = false.
@export var fixed_layout := true
@export var layout_scale := 1.35
## الداخل الصافي للورشة بوحدات الـ glb (نصف العرض x، نصف العمق z، ارتفاع السقف عند الحواف) — من مجسم الجدران
const WORKSHOP_HALF := Vector2(7.9, 5.9)
const WORKSHOP_HEIGHT := 4.2
## مكان السيارة ومكان اللاعب على أرضية الورشة (بوحدات الـ glb قبل layout_scale، x/z).
## السيارة وسط الأرضية الفاضية (بعيدة عن حائط المكتب والرول-أب)، واللاعب في ركن الجدار الخلفي بجانب الباب الخلفي.
@export var car_spot_raw := Vector2(-1.3, -0.4)
@export var char_spot_raw := Vector2(-3.0, -3.9)
## الطول الأكبر للكراج بالأمتار بعد الضبط التلقائي (الشخصية ~1.8م، فهذا يحدد الإحساس بالمساحة)
@export var target_size := 39.0  # كان 26 (×1.5)
## تكبير إضافي للكراج: 1.9 = كبّرناه 0.9x فوق الحجم السابق (غيّر الرقم لو تبي أكبر/أصغر)
@export var enlarge := 1.9
@export var auto_scale := true
@export var manual_scale := 1.0
## ارتفاع سطح الأرضية الفعلي فوق أخفض نقطة في مجسم الكراج (بوحدات المجسم الأصلية قبل التكبير).
## الأرضية الحقيقية أعلى من أسفل المجسم بـ ~0.30، فكانت السيارة واللاعب (على y=0) يغرقون فيها.
## نرفع الكراج كله بحيث يصير سطح الأرضية عند y=0 بالضبط.
@export var floor_raw_offset := 0.30
## موقع زاوية الشخصية ومنطقة السيارات كنسبة من نصف أبعاد الكراج (x, z) من -1 إلى 1
@export var character_corner := Vector2(-0.55, -0.55)
@export var cars_spot := Vector2(0.20, 0.10)
## كاميرا السيارات: تدور لوحدها حول السيارة (السيارة ثابتة)
@export var orbit_radius := 6.6
@export var orbit_height := 1.55
@export var orbit_height_swing := 0.75   # تطلع وتنزل تدريجياً عشان تشوف السقف والجوانب
@export var orbit_target_y := 0.70
@export var build_environment := true
@export var build_lights := true
@export var sway := true
## يضع شخصية اللاعب (Idle) في زاوية الكراج
@export var spawn_character := true
## مفاتيح 1/2 للتبديل بين المشاهد في نسخة التطوير (تُطفأ داخل شاشة البروفايل)
@export var debug_keys := true
## معرض السيارات (المنصة الدوارة) في منطقة السيارات
@export var spawn_cars := true

var garage: Node3D
## حدود الكراج بعد الضبط: الأرضية عند y=0 والمركز عند x=z=0
var bounds := AABB()
var camera: Camera3D
var character: GarageCharacter
var car_display: GarageCarDisplay
var views: Dictionary = {}
var current_view := ""

var _anchors: Dictionary = {}
var _cam_pos := Vector3.ZERO
var _cam_target := Vector3.ZERO
var _cam_tween: Tween
var _t := 0.0
var _wob := 0.0   # زمن تمايل الكاميرا (ارتفاع/بعد) — يتجمّد بالوضع اليدوي


func _ready() -> void:
	_load_garage()
	if fixed_layout:
		orbit_radius = 5.4   # the workshop interior is ~21 x 16 m: the full orbit must stay inside its walls
		orbit_height = 1.5
		orbit_height_swing = 0.55
	if build_environment:
		_build_environment()
	_build_anchors()
	_place_cars_clear()
	_hide_pillars()
	if spawn_cars:
		_build_cars()
	if build_lights:
		_build_lights()
	_build_camera()
	_define_views()
	if spawn_character:
		_spawn_character()
	show_view("character", 0.0)


func _process(delta: float) -> void:
	if camera == null:
		return
	_t += delta
	if not free_cam and (car_display == null or not car_display.manual_only):
		_wob += delta
	# مشهد السيارات: الكاميرا تدور حول السيارة (إلا أثناء الانتقال، الـ Tween هو اللي يحرّكها)
	if current_view == "cars" and views.has("cars"):
		_update_user_view(delta)
		var moving := _cam_tween != null and _cam_tween.is_valid() and _cam_tween.is_running()
		if not moving:
			_cam_pos = _view_pos(views["cars"])
	var off := Vector3.ZERO
	if sway and current_view != "cars":
		off = Vector3(sin(_t * 0.35) * 0.04, sin(_t * 0.55) * 0.015, cos(_t * 0.3) * 0.02)
	camera.position = _cam_pos + off
	camera.look_at(_cam_target, Vector3.UP)


func _unhandled_input(event: InputEvent) -> void:
	# اختبار سريع بدون واجهة (في نسخة التطوير فقط)
	if not debug_keys or not OS.is_debug_build():
		return
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_1: show_view("character")
			KEY_2: show_view("cars")


# ───────────────────────────── واجهة للمراحل القادمة ─────────────────────────────

func get_anchor(anchor_name: String) -> Marker3D:
	return _anchors.get(anchor_name) as Marker3D


func show_view(view_name: String, duration := 1.2) -> void:
	if not views.has(view_name) or camera == null:
		return
	var v: Dictionary = views[view_name]
	if _cam_tween != null and _cam_tween.is_valid():
		_cam_tween.kill()
	var p0 := _cam_pos
	var t0 := _cam_target
	var f0 := camera.fov
	var t1: Vector3 = v["target"]
	var f1: float = v["fov"]
	current_view = view_name
	if car_display != null:
		car_display.active = (view_name == "cars") # يشتغل ويحمّل السيارة فقط وأنت في مشهد السيارات
	if duration <= 0.0:
		_set_cam(_view_pos(v), t1, f1)
		view_changed.emit(view_name)
		return
	_cam_tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	_cam_tween.tween_method(
		func(k: float) -> void: _set_cam(p0.lerp(_view_pos(v), k), t0.lerp(t1, k), lerpf(f0, f1, k)),
		0.0, 1.0, duration)
	_cam_tween.finished.connect(func() -> void: view_changed.emit(view_name))


## موضع الكاميرا للمشهد: ثابت، أو مدار حول السيارة (يتبع زاوية الدوران الحالية فيكون الانتقال سلس)
func _view_pos(v: Dictionary) -> Vector3:
	var p := _view_pos_raw(v)
	if fixed_layout and bool(v.get("orbit", false)):   # the free camera must never leave the workshop (walls / roof would block the car)
		p.x = clampf(p.x, bounds.position.x + 0.7, bounds.end.x - 0.7)
		p.z = clampf(p.z, bounds.position.z + 0.7, bounds.end.z - 0.7)
		p.y = clampf(p.y, 0.12, WORKSHOP_HEIGHT * layout_scale - 0.5)
	return p


func _view_pos_raw(v: Dictionary) -> Vector3:
	if not bool(v.get("orbit", false)):
		return v["pos"]
	var ca: Vector3 = (_anchors["cars"] as Marker3D).position
	var a := car_display.orbit_angle() if car_display != null else 0.0
	if free_cam:   # كاميرا حرة: دوران كروي كامل حول السيارة (يمين/يسار + فوق/تحت + قرب/بعد)
		var tg: Vector3 = ca + Vector3(0.0, orbit_target_y, 0.0)
		var rr: float = orbit_radius * _zoom
		var fp: Vector3 = tg + Vector3(sin(a) * cos(_pitch), sin(_pitch), cos(a) * cos(_pitch)) * rr
		fp.y = maxf(fp.y, 0.12)   # ما تنزل تحت الأرضية
		return fp
	var r := (orbit_radius + sin(_wob * 0.23) * 0.4) * _zoom
	var h := orbit_height + sin(_wob * 0.37) * orbit_height_swing * clampf(_zoom, 0.0, 1.0) + _hgt
	if free_cam:
		h = maxf(h, 0.12)   # ما تنزل تحت الأرضية
	return ca + Vector3(sin(a) * r, h, cos(a) * r)


# ── the user's own view of the car: pinch = zoom, vertical drag = camera height. After a few idle seconds both ease back to the
#    automatic orbit (not in the stickers tab, where the car display is manual_only and your view stays as you set it). ──
const ZOOM_MIN := 0.45
const ZOOM_MAX := 1.5
const HGT_MIN := -0.9
const HGT_MAX := 2.2
## كاميرا حرة (وضع تعديل السيارة/الملصقات): بدون حدود تقريباً وبدون رجوع تلقائي
const FREE_ZOOM_MIN := 0.15
const FREE_ZOOM_MAX := 3.0
const FREE_HGT_MIN := -1.3
const FREE_HGT_MAX := 9.0
var free_cam := false
const PITCH_LIMIT := 1.45   # ~83° فوق/تحت (قبل الاتجاه العمودي الذي يقلب الكاميرا)
var _pitch := 0.3
var _pitch_t := 0.3
var _was_free := false
const VIEW_IDLE_MS := 3500
var _zoom := 1.0
var _zoom_t := 1.0
var _hgt := 0.0
var _hgt_t := 0.0
var _view_touch_ms := -100000


## ratio < 1 = closer (fingers moving apart), > 1 = farther.
func zoom_by(ratio: float) -> void:
	_zoom_t = clampf(_zoom_t * ratio, FREE_ZOOM_MIN if free_cam else ZOOM_MIN, FREE_ZOOM_MAX if free_cam else ZOOM_MAX)
	_view_touch_ms = Time.get_ticks_msec()


## metres up (+) / down (-).
func nudge_height(dh: float) -> void:
	if free_cam:   # السحب العمودي = زاوية رأسية حرة (نفس سرعة الدوران الأفقي)
		_pitch_t = clampf(_pitch_t + dh * 1.5, -PITCH_LIMIT, PITCH_LIMIT)
		_view_touch_ms = Time.get_ticks_msec()
		return
	_hgt_t = clampf(_hgt_t + dh * (2.2 if free_cam else 1.0), FREE_HGT_MIN if free_cam else HGT_MIN, FREE_HGT_MAX if free_cam else HGT_MAX)
	_view_touch_ms = Time.get_ticks_msec()


func _update_user_view(delta: float) -> void:
	if free_cam and not _was_free:   # أول دخول للكاميرا الحرة: نبدأ من وضع الكاميرا الحالي بدون قفزة
		var d: Vector3 = _cam_pos - _cam_target
		_pitch = clampf(atan2(d.y, Vector2(d.x, d.z).length()), -PITCH_LIMIT, PITCH_LIMIT)
		_pitch_t = _pitch
		_zoom = clampf(d.length() / orbit_radius, FREE_ZOOM_MIN, FREE_ZOOM_MAX)
		_zoom_t = _zoom
	_was_free = free_cam
	if car_display != null:
		car_display.free_look = free_cam
	var manual: bool = free_cam or (car_display != null and car_display.manual_only)
	if not manual and Time.get_ticks_msec() - _view_touch_ms > VIEW_IDLE_MS:
		var back := 1.0 - exp(-1.1 * delta)   # a slow, soft return to the automatic orbit
		_zoom_t = lerpf(_zoom_t, 1.0, back)
		_hgt_t = lerpf(_hgt_t, 0.0, back)
	var k := 1.0 - exp(-9.0 * delta)
	_zoom = lerpf(_zoom, _zoom_t, k)
	_hgt = lerpf(_hgt, _hgt_t, k)
	_pitch = lerpf(_pitch, _pitch_t, k)


# ───────────────────────────── البناء ─────────────────────────────

func _load_garage() -> void:
	var ps := ResourceTrace.load_res(garage_path) as PackedScene
	if ps == null:
		push_error("GarageStage: ما قدرت أحمّل الكراج: " + garage_path)
		bounds = AABB(Vector3(-13, 0, -13), Vector3(26, 6, 26))
		return
	garage = ps.instantiate() as Node3D
	add_child(garage)
	if fixed_layout:
		var fs := layout_scale
		garage.scale = Vector3.ONE * fs
		garage.position = Vector3.ZERO   # the glb's floor is y = 0 and its interior is centred on the origin
		bounds = AABB(Vector3(-WORKSHOP_HALF.x, 0.0, -WORKSHOP_HALF.y) * fs, Vector3(WORKSHOP_HALF.x * 2.0, WORKSHOP_HEIGHT + 1.8, WORKSHOP_HALF.y * 2.0) * fs)
		print("GarageStage: workshop scale=%.3f  interior=%s" % [fs, bounds.size])
		return
	var raw := _collect_aabb(garage)
	var s := manual_scale
	if auto_scale:
		s = target_size * enlarge / maxf(0.001, maxf(raw.size.x, raw.size.z))
	garage.scale = Vector3.ONE * s
	var c := raw.get_center()
	garage.position = Vector3(-c.x * s, -(raw.position.y + floor_raw_offset) * s, -c.z * s)
	bounds = AABB(Vector3(-raw.size.x * s * 0.5, 0.0, -raw.size.z * s * 0.5), Vector3(raw.size.x, raw.size.y - floor_raw_offset, raw.size.z) * s)
	print("GarageStage: scale=%.4f  size=%s" % [s, bounds.size])


## يلقى مكان فاضي في الكراج للسيارة (بدون بلوكات/صناديق/أعمدة) على الجهة اليسرى، ويحرّك المرساة "cars" له.
## الكاميرا تتبع المرساة. يفحص مساحة دائرية كاملة حول السيارة عشان الكاميرا تدور بدون ما تخترق شي.
func _place_cars_clear() -> void:
	if fixed_layout or garage == null or not _anchors.has("cars"):
		return
	var inv := global_transform.affine_inverse()
	var boxes: Array[AABB] = []
	for n in garage.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null or not mi.visible:
			continue
		var a: AABB = inv * mi.global_transform * mi.get_aabb()
		if a.end.y < 0.45 or a.position.y > 3.4:
			continue # أرضية أو سقف
		boxes.append(a)
	var ch: Vector3 = (_anchors["character"] as Marker3D).position
	var half_x := 7.6 # مساحة فاضية حول السيارة تكفي مدار الكاميرا الكامل
	var back_z := 7.6
	var front_z := 7.6
	var best := (_anchors["cars"] as Marker3D).position
	var best_score := INF
	var x0 := bounds.position.x + half_x + 0.5
	var x1 := bounds.end.x - half_x - 0.5
	var z0 := bounds.position.z + back_z + 0.5
	var z1 := bounds.end.z - front_z - 0.5
	var x := x0
	while x <= x1:
		var z := z0
		while z <= z1:
			if Vector2(x - ch.x, z - ch.z).length() >= 10.0:
				var keep := AABB(Vector3(x - half_x, 0.3, z - back_z), Vector3(half_x * 2.0, 2.8, back_z + front_z))
				var overlap := 0.0
				for b in boxes:
					if b.intersects(keep):
						var i := b.intersection(keep)
						overlap += i.size.x * i.size.y * i.size.z
				# الأفضلية لأقل تداخل، وبعدها الجهة اليسرى (x أقل) وقرب منتصف عمق الكراج
				var score := overlap * 10.0 + (x - x0) * 0.05 + absf(z) * 0.02
				if score < best_score:
					best_score = score
					best = Vector3(x, 0.0, z)
			z += 1.5
		x += 1.5
	(_anchors["cars"] as Marker3D).position = best
	print("GarageStage: cars spot = ", best, "  overlap score = ", best_score)


## يخفي الأعمدة (مجسمات طويلة ونحيفة) القريبة من منطقة السيارات حتى لا تعيق الرؤية
func _hide_pillars() -> void:
	if fixed_layout or garage == null or not _anchors.has("cars"):
		return
	var ca: Vector3 = (_anchors["cars"] as Marker3D).position
	var hidden := 0
	for n in garage.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		var a: AABB = mi.global_transform * mi.get_aabb()
		var foot := maxf(a.size.x, a.size.z)
		if a.size.y >= 2.0 and foot <= 3.0 * enlarge and a.size.y >= foot * 1.6:
			var c := a.get_center()
			if Vector2(c.x - ca.x, c.z - ca.z).length() <= 20.0:
				mi.visible = false
				hidden += 1
	print("GarageStage: pillars hidden = ", hidden)


func _collect_aabb(root: Node3D) -> AABB:
	var inv := root.global_transform.affine_inverse()
	var result := AABB()
	var first := true
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		var a: AABB = inv * mi.global_transform * mi.get_aabb()
		result = a if first else result.merge(a)
		first = false
	return result


func _spot(frac: Vector2) -> Vector3:
	return Vector3(frac.x * bounds.size.x * 0.5, 0.0, frac.y * bounds.size.z * 0.5)


func _build_anchors() -> void:
	var ch_pos := _spot(character_corner)
	var car_pos := _spot(cars_spot)
	if fixed_layout:
		ch_pos = Vector3(char_spot_raw.x, 0.0, char_spot_raw.y) * layout_scale
		car_pos = Vector3(car_spot_raw.x, 0.0, car_spot_raw.y) * layout_scale
	for pair in [["character", ch_pos], ["cars", car_pos]]:
		var m := Marker3D.new()
		m.name = String(pair[0]).capitalize() + "Anchor"
		m.position = pair[1]
		add_child(m)
		_anchors[pair[0]] = m


func _build_environment() -> void:
	var env := Environment.new()
	if fixed_layout:   # an enclosed workshop: neutral bright ambient (the lamps below do the modelling), a little glow on its emissive lamps, almost no fog
		env.background_mode = Environment.BG_COLOR
		env.background_color = Color(0.02, 0.02, 0.025)
		env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		env.ambient_light_color = Color(0.80, 0.82, 0.86)
		env.ambient_light_energy = 0.75
		env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
		env.tonemap_white = 6.0
		env.glow_enabled = false   # glow is a full-screen pass: too heavy for the phone in the garage (the lamp strips stay emissive)
		env.fog_enabled = false
		var we0 := WorldEnvironment.new()
		we0.environment = env
		add_child(we0)
		return
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.03, 0.03, 0.04)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.52, 0.48)
	env.ambient_light_energy = 0.55
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.fog_enabled = true
	env.fog_light_color = Color(0.10, 0.09, 0.08)
	env.fog_density = 0.006
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)


## the workshop's own ceiling lamps (the glb only has emissive strips, no real lights): cold-white spots over the car, one over the player, soft fill
func _build_workshop_lights() -> void:
	var s := layout_scale
	var ca: Vector3 = (_anchors["cars"] as Marker3D).position
	var ch: Vector3 = (_anchors["character"] as Marker3D).position
	var top := 3.8 * s   # just under the lamps that hang from the roof
	for off in [Vector2(2.4, 1.6), Vector2(-2.4, 1.6), Vector2(2.4, -1.6), Vector2(-2.4, -1.6)]:
		var sp := SpotLight3D.new()
		sp.position = Vector3(ca.x + off.x * s * 0.8, top, ca.z + off.y * s * 0.8)
		sp.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
		sp.spot_angle = 58.0
		sp.spot_range = top + 1.5
		sp.spot_attenuation = 0.8
		sp.light_energy = 3.2
		sp.light_color = Color(1.0, 0.97, 0.92)
		sp.light_specular = 0.9   # long soft highlights along the paint
		add_child(sp)
	var key := SpotLight3D.new()   # the only shadow caster (the car's shadow on the floor); the others stay cheap for phones
	key.position = Vector3(ca.x, top, ca.z)
	key.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	key.spot_angle = 40.0
	key.spot_range = top + 1.5
	key.light_energy = 2.2
	key.light_color = Color(1.0, 0.97, 0.92)
	key.shadow_enabled = true
	add_child(key)
	var cs := SpotLight3D.new()
	cs.position = Vector3(ch.x, top, ch.z)
	cs.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	cs.spot_angle = 50.0
	cs.spot_range = top + 1.5
	cs.light_energy = 3.0
	cs.light_color = Color(1.0, 0.95, 0.88)
	cs.light_specular = 0.3
	add_child(cs)
	var fill := OmniLight3D.new()
	fill.position = Vector3(ca.x, 2.2 * s, ca.z)
	fill.light_energy = 0.7
	fill.omni_range = 14.0 * s
	fill.light_color = Color(0.85, 0.9, 1.0)
	fill.light_specular = 0.0
	add_child(fill)


func _build_lights() -> void:
	if fixed_layout:
		_build_workshop_lights()
		return
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, 30, 0)
	sun.light_energy = 0.5
	sun.light_color = Color(1.0, 0.92, 0.80)
	sun.light_specular = 0.2
	add_child(sun)
	# بقع إضاءة دافئة فوق زاوية الشخصية ومنطقة السيارات (عدد قليل لخفة الجوال)
	var h := clampf(bounds.size.y * 0.8, 3.0, 5.0)
	for key in ["character", "cars"]:
		var a: Marker3D = _anchors[key]
		var o := OmniLight3D.new()
		o.position = a.position + Vector3(0, h, 0)
		o.light_energy = 1.6
		o.omni_range = 12.0
		o.light_color = Color(1.0, 0.88, 0.70) if key == "character" else Color(0.85, 0.92, 1.0)
		o.light_specular = 0.3
		add_child(o)
	# إضاءة تعبئة حول السيارة من الجهتين عشان كل الزوايا تبان مضيئة وهي تدور
	for sgn in [1.0, -1.0]:
		var cf := OmniLight3D.new()
		cf.position = (_anchors["cars"] as Marker3D).position + Vector3(6.0 * sgn, 3.6, 6.0 * sgn)
		cf.light_energy = 0.9
		cf.omni_range = 15.0
		cf.light_color = Color(0.92, 0.95, 1.0)
		cf.light_specular = 0.2
		add_child(cf)
	var fill := OmniLight3D.new()
	fill.position = _anchors["character"].position + Vector3(2.5, 1.6, 3.0)
	fill.light_energy = 0.7
	fill.omni_range = 8.0
	fill.light_color = Color(0.75, 0.85, 1.0)
	fill.light_specular = 0.0
	add_child(fill)


func _build_camera() -> void:
	camera = Camera3D.new()
	camera.fov = 42.0
	camera.near = 0.05
	camera.far = 400.0
	# the camera moves in _process (orbit / view changes), not in physics: interpolation must be off or the engine warns on every move
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(camera)
	camera.current = true


## Profile camera on the character: distance from the player (m), camera height, and the height it looks at. Smaller distance = closer.
const CHAR_CAM_DIST := 3.0
const CHAR_CAM_HEIGHT := 1.38
const CHAR_CAM_TARGET_Y := 0.98


func _define_views() -> void:
	var ch: Vector3 = _anchors["character"].position
	var ca: Vector3 = _anchors["cars"].position
	if fixed_layout:   # the camera stands between the player and the car, so he faces it and the workshop wall / back door is behind him
		var toward := Vector3(ca.x - ch.x, 0.0, ca.z - ch.z).normalized()
		views["character"] = {
			"pos": ch + toward * CHAR_CAM_DIST + Vector3(0, CHAR_CAM_HEIGHT, 0),
			"target": ch + Vector3(0, CHAR_CAM_TARGET_Y, 0),
			"fov": 42.0,
		}
		views["cars"] = {
			"orbit": true,
			"pos": ca + Vector3(0, orbit_height, orbit_radius),
			"target": ca + Vector3(0, orbit_target_y, 0),
			"fov": 40.0,
		}
		return
	# الكاميرا تطل من الزاوية نحو مركز الكراج حتى تظهر الشخصية وخلفها المساحة
	var look_dir := (-ch).normalized()
	look_dir.y = 0.0
	look_dir = look_dir.normalized() if look_dir.length() > 0.01 else Vector3(0, 0, 1)
	views["character"] = {
		"pos": ch - look_dir * CHAR_CAM_DIST + Vector3(0, CHAR_CAM_HEIGHT, 0),   # closer to the player (was 4.2 m / 1.55 m)
		"target": ch + Vector3(0, CHAR_CAM_TARGET_Y, 0),
		"fov": 42.0,
	}
	views["cars"] = {
		"orbit": true,   # الكاميرا تدور حول السيارة تلقائياً (انظر _view_pos)
		"pos": ca + Vector3(0, orbit_height, orbit_radius),
		"target": ca + Vector3(0, orbit_target_y, 0),
		"fov": 40.0,
	}


func _build_cars() -> void:
	car_display = GarageCarDisplay.new()
	car_display.name = "CarDisplay"
	(_anchors["cars"] as Marker3D).add_child(car_display)


func _spawn_character() -> void:
	character = GarageCharacter.new()
	character.name = "Character"
	var a: Marker3D = _anchors["character"]
	a.add_child(character)
	# تواجه موضع كاميرا مشهد الشخصية
	character.face_point(to_global(views["character"]["pos"]))


func _set_cam(p: Vector3, t: Vector3, f: float) -> void:
	_cam_pos = p
	_cam_target = t
	camera.fov = f
