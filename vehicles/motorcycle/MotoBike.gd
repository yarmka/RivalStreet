class_name MotoBike
extends RigidBody3D
## جسم الدراجة الفيزيائي (Jolt): عجلتين بأشعة ومساعدات، محرك بقير 6، فرامل أمامية وخلفية منفصلة، دركسون.
## نقطة الأصل = الأرض بين العجلتين (نفس فضاء MotoRig)، المقدمة +Z، اليسار +X.
## اللفة من الميلان (bank): تميل بالتدريج والميلان هو اللي يلفها. الميلان المعروض أخف (MotoSystem).
## الدفع من الكفر الخلفي، والتماسك لكل عجلة حسب السطح اللي تحتها والطقس. الجسم يتوازن بالكود على ميل الأرض.
## المدخلات يكتبها MotoSystem: throttle / front_brake / rear_brake / steer / paddle.

const SurfaceLookupScript = preload("res://world/SurfaceLookup.gd")
const TreeFind = preload("res://world/TreeFind.gd")

const BIKE_MASS := 225.0       # الدراجة لحالها
const RIDER_MASS := 75.0       # وزن الراكب الافتراضي
const MASS := BIKE_MASS + RIDER_MASS   # الوزن المرجعي (المساعدات والمحرك مضبوطة عليه)
const G := 9.8
const BIKE_COM := Vector3(0.0, 0.40, 0.0)      # واطي: المحرك تحت
const RIDER_COM := Vector3(0.0, 0.95, -0.25)   # حوض وجذع الراكب وهو جالس
const CRASH_COM := Vector3(0.0, 0.66, 0.0)     # وهي طايحة: تنسدح على جنبها
const BALANCE_GAIN := 10.0     # قوة التوازن والعجلات على الأرض
const BALANCE_AIR := 3.0       # وهي بالهوا
const BALANCE_MAX := 6.0       # أقصى سرعة تعديل (راديان/ث)
const WHEELIE_POWER := 10.5    # قوة رفع القدام (راديان/ث²). أكبر = أسهل وأسرع
const WHEELIE_KICK := 0.7      # دفعة البداية (راديان/ث)
const WHEELIE_DAMP := 1.2
const WHEELIE_BRAKE := 12.0    # الفرامل الخلفية تنزل القدام
const RAY_UP := 0.35           # بداية الشعاع فوق محور العجلة
const STATIC_COMP := 0.07      # انضغاط المساعد وهي واقفة
const DAMP_RATIO := 0.6

const IDLE_RPM := 1300.0
const REDLINE_RPM := 9500.0
const GEAR_TOP := [0.0, 30.0, 43.0, 55.0, 66.0, 76.0, 86.0]   # م/ث عند الخط الأحمر لكل قير
const GEAR_ACC := [0.0, 22.0, 17.0, 13.5, 11.0, 9.5, 8.6]      # أقصى دفع لكل قير (م/ث²) قبل حد القوة والتماسك
const POWER_W := 223700.0      # 300 حصان على الكفر الخلفي
const SHIFT_TIME := 0.18
const FRONT_DECEL := 20.0
const REAR_DECEL := 7.0
const BRAKE_MAX := 24.0        # سقف الفرملتين معاً
const BRAKE_PITCH_MAX := 11.0  # الجزء اللي يغطّس المقدمة؛ الزايد يوقف من مركز الثقل (ما تنقلب)
const AIR_DRAG := 0.0006       # × مربع السرعة
const ROLL_DRAG := 0.2
const MAX_HEALTH := 400.0
const BLAST_KILL := 4.0        # م: صاروخ/مسيرة/انفجار بهذا القرب = تنفجر على طول
const BLAST_REACH := 10.0
const HIT_MARK := 3.0          # م/ث: أقل منها ما تترك أثر
const TYRE_MU := 1.25          # احتكاك الكفر على أسفلت ناشف
# ---- التفحيط والقفل
const LOCK_DECEL := 12.0       # تباطؤ الكفرات المقفلة (م/ث²)
const LOCK_MIN_SPEED := 4.0    # تحتها توقف عادي بدون زحف
const SKID_GROW := 3.5         # كل ما زاد الانزلاق زادت اللفة (أكبر = أصعب)
const SKID_STEER := 4.5        # قوة تعديل المقود
const SKID_DAMP := 2.0
const SKID_SEED := 0.4         # دفعة بداية الانزلاق (راديان/ث)
const SKID_FALL := 45.0        # درجة: انزلاق أكثر من كذا = تطيح
const BRAKE_CHIRP := 0.4       # ث: زحطة أول الفرامل العادية
const BURN_TIME := 1.1         # ث: تفحيط أول الدعسة
const HEAT_LOCK := 0.32        # سخونة الديسك بالثانية مع الفرامل القوية
const HEAT_BRAKE := 0.22       # ومع العادية
const MAX_LAT := 12.0          # أقصى تسارع جانبي في اللفة على السرعة البطيئة
const MAX_LAT_FAST := 24.0     # وعلى السرعة العالية (أكبر = تلف أقوى)
const BANK_RESPONSE := 8.0     # سرعة ميلان الدراجة مع الدركسون (أقل = أثقل)
# الأرض الرخوة (فوق SurfaceGrip اللي فيه المادة الصلبة والمطر والثلج)
const SOFT_GRIP := {"grass": 0.55, "gravel": 0.6, "sand": 0.45, "wet_sand": 0.5, "mud": 0.4, "water": 0.35}

# ---- مقاسات الدراجة (XDiavel افتراضياً، configure يغيّرها للهوندا)
var front_z := 0.807
var rear_z := -0.808
var front_r := 0.297
var rear_r := 0.324

# ---- المدخلات
var throttle := 0.0
var front_brake := 0.0
var rear_brake := 0.0
var steer := 0.0               # +1 يسار .. -1 يمين
var paddle := false            # دفع للخلف بالرجلين وهي واقفة

# ---- التفحيط (للمؤثرات والأونلاين)
var slip_f := 0.0              # 0..1
var slip_r := 0.0
var wheels_locked := false
var disc_heat := 0.0           # 0..1
var slid_out := 0.0            # غير صفر = زحفت للآخر وطاحت (MotoSystem يقرأها)
var _skid_rate := 0.0
var _chirp_t := 0.0
var _burn_t := 0.0
var _brake_prev := false
var _gas_prev := false

# ---- الحالة (للقراءة)
var gear := 1
var auto_gear := true
var rpm := IDLE_RPM
var steer_angle := 0.0         # راديان
var yaw_rate := 0.0
var bank := 0.0                # ميلان اللفة الفيزيائي (راديان)، موجب = يسار
var wheelspin := 0.0           # 0..1 الكفر الخلفي يلف أسرع من الأرض
var forward_speed := 0.0
var grounded := false
var front_offset := 0.0        # حركة العجلة عن وضع السكون (م) للعرض
var rear_offset := 0.0
var crash_impact := 0.0        # أقوى صدمة لم يقرأها MotoSystem بعد
var crash_velocity := Vector3.ZERO
var crash_other := Vector3.ZERO   # سرعة الجسم اللي صدمنا
var hits: Array = []           # صدمات للضرر: {impact, point, normal, velocity}
var crashed := false           # طايحة: بدون توازن ولا عجلات
var touching := false
var contact_y := 0.0
var health := MAX_HEALTH
var destroyed := false         # انفجرت وتفككت
var remote := false            # نسخة دراجة لاعب ثاني: ضررها عند صاحبها
var last_attacker := 0
var owner_peer := 0            # صاحب النسخة (أونلاين)
var _fall_side := 1.0
var _fall_t := 0.0
var power := 1.0               # يضعف مع الضرر
var engine_ok := true
var ignore: Array[RID] = []    # اللاعب وعظامه
var lift := false              # يكتبه MotoSystem: ضغطتين بنزين
var wheelie := 0.0             # زاوية رفع القدام (راديان) — عرض فقط، الجسم يبقى مستوي
var wheelie_vel := 0.0
var ground_roll := 0.0         # ميل الجسم عن الأرض (راديان)
var rider_mass := RIDER_MASS   # غيّره قبل set_rider لو تبي وزن مختلف
var has_rider := false

var _thr := 0.0                # البنزين والفرامل بعد التدريج
var _fb := 0.0
var _rb := 0.0
var _wx: Node = null
var _wx_t := 0.0
var _wet := 0.0
var _snow := 0.0
var _shift_t := 0.0
var _shift_hold := 0.0         # مهلة بين تبديلين تلقائيين
var _prev_vel := Vector3.ZERO
var _hit_cool := 0.0
var _body_shape: CollisionShape3D
var _rider_shape: CollisionShape3D
var _bar_shape: CollisionShape3D


func _init() -> void:
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	_apply_load()
	collision_layer = 1
	collision_mask = 1
	can_sleep = false
	continuous_cd = true
	contact_monitor = true
	max_contacts_reported = 6
	angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	angular_damp = 0.0
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	linear_damp = 0.0
	freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	freeze = true
	var mat := PhysicsMaterial.new()
	mat.friction = 0.15
	mat.bounce = 0.0
	physics_material_override = mat
	_body_shape = _add_box(Vector3(0.55, 0.6, 2.2), Vector3(0.0, 0.72, 0.0))   # مرفوع: الأرصفة الصغيرة تمر على العجلات
	_bar_shape = _add_box(Vector3(0.84, 0.1, 0.16), Vector3(0.0, 1.07, 0.2))     # المقود: تستند عليه وهي طايحة
	_bar_shape.disabled = true
	_rider_shape = CollisionShape3D.new()                                        # جذع الراكب وراسه
	var cap := CapsuleShape3D.new()
	cap.radius = 0.22
	cap.height = 0.85
	_rider_shape.shape = cap
	_rider_shape.position = Vector3(0.0, 1.35, -0.12)
	_rider_shape.disabled = true
	add_child(_rider_shape)


func _add_box(size: Vector3, at: Vector3) -> CollisionShape3D:
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	shape.position = at
	add_child(shape)
	return shape


func configure(honda: bool) -> void:
	if honda:   # هوندا شادو: مقاسة من المجسم
		front_z = 0.925
		rear_z = -0.673
		front_r = 0.326
		rear_r = 0.326


func set_rider(on: bool) -> void:
	has_rider = on
	if not on:
		_end_wheelie()
	_apply_load()
	_rider_shape.set_deferred("disabled", not on)


## الوزن ومركز الثقل = الدراجة + الراكب (لو موجود).
func _apply_load() -> void:
	var rm := rider_mass if has_rider else 0.0
	mass = BIKE_MASS + rm
	var com := (BIKE_COM * BIKE_MASS + RIDER_COM * rm) / mass
	center_of_mass = CRASH_COM if crashed else com
	# القصور الذاتي: بيتش، لفة، رول — يزيد مع وزن الراكب
	inertia = Vector3(92.0, 88.0, 35.0) + Vector3(18.0, 12.0, 10.0) * (rm / RIDER_MASS)


## نصيب العجلة الأمامية من الوزن حسب مكان مركز الثقل.
func _front_share(com_z: float) -> float:
	return (com_z - rear_z) / (front_z - rear_z)


## تطيح: يتغير شكل التصادم لكامل الدراجة وتصير جسم حر.
## side: ‎-1 تطيح يسار، +1 يمين، 0 عشوائي.
func topple(side := 0.0) -> void:
	if crashed:
		return
	crashed = true
	_end_wheelie()
	unpark_keep()
	set_rider(false)
	# قاعدته عند الأرض (كانت مرتفعة 14 سم فتغوص العجلات وتوقف على القاعدة)
	(_body_shape.shape as BoxShape3D).size = Vector3(0.5, 0.95, 2.15)
	_body_shape.position.y = 0.52
	_bar_shape.set_deferred("disabled", false)
	_apply_load()
	physics_material_override.friction = 0.55
	angular_damp = 0.4
	if side == 0.0:
		side = -1.0 if randf() < 0.5 else 1.0
	_fall_side = side
	_fall_t = 0.0
	angular_velocity += global_basis.z * side * 2.6 + global_basis.y * randf_range(-1.5, 1.5)


func recover() -> void:
	crashed = false
	(_body_shape.shape as BoxShape3D).size = Vector3(0.55, 0.6, 2.2)
	_body_shape.position.y = 0.72
	_bar_shape.set_deferred("disabled", true)
	_apply_load()
	physics_material_override.friction = 0.15
	angular_damp = 0.0


func unpark_keep() -> void:
	if freeze:
		freeze = false


## صدم إنسان: يضيّع جزء من سرعته، وبالسرعة العالية يطير الراكب.
func hit_person(at: Vector3) -> void:
	if freeze:
		return
	var v := linear_velocity
	_report(v.length() * 0.45, at, -v.normalized(), v, Vector3.ZERO)
	linear_velocity = v * 0.82


func _report(impact: float, point: Vector3, normal: Vector3, velocity: Vector3, other: Vector3) -> void:
	if impact > crash_impact:
		crash_impact = impact
		crash_velocity = velocity
		crash_other = other
	if impact >= HIT_MARK and _hit_cool <= 0.0:
		_hit_cool = 0.2
		hits.append({"impact": impact, "point": point, "normal": normal, "velocity": velocity})


## صاروخ / مسيرة / أي انفجار (يناديها ExplosionFx).
func blast_hit(blast: Vector3, shooter: int = 0) -> void:
	if destroyed or remote:
		return
	var from := global_position + Vector3.UP * 0.5
	var d := from.distance_to(blast)
	if d > BLAST_REACH:
		return
	last_attacker = shooter
	if d <= BLAST_KILL:
		health = 0.0
		return
	var k := 1.0 - (d - BLAST_KILL) / (BLAST_REACH - BLAST_KILL)
	health = maxf(0.0, health - lerpf(60.0, 300.0, k))
	if not has_rider:
		unpark_keep()
		topple()
		linear_velocity += (from - blast).normalized() * 5.0 * k + Vector3.UP * 2.0 * k


## الرصاص (نفس خطاف الهليكوبتر).
func bullet_hit_at(_pos: Vector3, amount: float) -> void:
	if destroyed:
		return
	if remote:   # رصاصتي على دراجة غيري: تنحسب عند صاحبها
		var lan := get_tree().get_first_node_in_group("lan_net")
		if lan != null:
			lan.call("send_moto_shot", owner_peer, amount)
		return
	health = maxf(0.0, health - amount)


## بعد التفكك: تختفي وما تصطدم بشي.
func wreck() -> void:
	destroyed = true
	hits.clear()
	park()
	collision_layer = 0
	collision_mask = 0
	visible = false


## وقّفها وثبّتها (على الستاند أو أثناء أنميشن الركوب).
func park() -> void:
	_clear_skid()
	slid_out = 0.0
	freeze = true
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	_clear()


func unpark() -> void:
	freeze = false
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	_clear()


## بدون راكب: ترتخي المدخلات وتوقف بالفرامل.
func release_controls() -> void:
	throttle = 0.0
	steer = 0.0
	paddle = false
	front_brake = 0.35
	rear_brake = 0.5


func _clear() -> void:
	throttle = 0.0
	front_brake = 0.0
	rear_brake = 0.0
	steer = 0.0
	paddle = false
	_end_wheelie()
	gear = 1
	rpm = IDLE_RPM
	steer_angle = 0.0
	yaw_rate = 0.0
	bank = 0.0
	wheelspin = 0.0
	_thr = 0.0
	_fb = 0.0
	_rb = 0.0
	forward_speed = 0.0
	front_offset = 0.0
	rear_offset = 0.0
	crash_impact = 0.0
	crash_other = Vector3.ZERO
	_shift_t = 0.0
	_prev_vel = Vector3.ZERO


func shift(dir: int) -> void:
	var g := clampi(gear + dir, 0, 6)
	if g == gear:
		return
	# ما ينزل قير لو بيتعدى المحرك الخط الأحمر بكثير
	if dir < 0 and g > 0 and forward_speed > float(GEAR_TOP[g]) * 1.05:
		return
	gear = g
	_shift_t = SHIFT_TIME
	_shift_hold = 0.6


# ------------------------------------------------------------------ المحرك والقير
func _gearbox(delta: float) -> float:
	_shift_t = maxf(0.0, _shift_t - delta)
	_shift_hold = maxf(0.0, _shift_hold - delta)
	var v := maxf(0.0, forward_speed)
	if auto_gear:
		if gear == 0:
			gear = 1
		if _shift_hold <= 0.0:
			if gear < 6 and throttle > 0.0 and v > float(GEAR_TOP[gear]) * 0.88:
				shift(1)
			elif gear > 1 and v < float(GEAR_TOP[gear - 1]) * (0.75 if throttle > 0.0 else 0.6):
				shift(-1)
	var want := IDLE_RPM
	if gear == 0:
		want = IDLE_RPM + throttle * 5500.0
	else:
		var wheel := IDLE_RPM + (REDLINE_RPM - IDLE_RPM) * v / float(GEAR_TOP[gear])
		# انزلاق الكلتش عند الانطلاق
		var launch := IDLE_RPM + throttle * 2800.0 if gear == 1 else IDLE_RPM
		want = maxf(wheel, launch) + wheelspin * 2500.0
	rpm = lerpf(rpm, minf(want, REDLINE_RPM + 300.0), minf(1.0, delta * 14.0))
	if not engine_ok:
		rpm = 0.0
	if not engine_ok or gear == 0 or _shift_t > 0.0 or _thr <= 0.0 or v >= float(GEAR_TOP[gear]):
		return 0.0
	var x := v / float(GEAR_TOP[gear])
	var torque := lerpf(0.75, 1.0, smoothstep(0.0, 0.5, x))
	if gear > 1 and x < 0.3:
		torque *= lerpf(0.4, 1.0, x / 0.3)   # قير عالي على سرعة بطيئة: يختنق
	# القوة المطلوبة من المحرك (نيوتن): عزم القير، وما تتعدى 300 حصان
	return minf(float(GEAR_ACC[gear]) * torque * MASS, POWER_W / maxf(v, 1.0)) * _thr * power


# ------------------------------------------------------------------ الترفيع
## المحرك يرفع، والوزن ينزّل. كل ما ارتفعت خف الوزن عليها، وبعد نقطة التوازن (~54°) تسحبها لورا.
func _wheelie(dt: float) -> void:
	var on_power := lift and has_rider and engine_ok and throttle > 0.0 and rear_brake <= 0.0 and gear > 0
	if wheelie <= 0.0:
		if not on_power or not grounded or gear > 3:
			_end_wheelie()
			return
		wheelie_vel = WHEELIE_KICK
	var d := center_of_mass.z - rear_z   # من العجلة الخلفية لمركز الثقل
	var h := center_of_mass.y
	var acc := -G / Vector2(d, h).length() * cos(wheelie + atan2(h, d)) - WHEELIE_DAMP * wheelie_vel
	if on_power:
		acc += WHEELIE_POWER * power * (1.0 if gear <= 2 else (0.95 if gear == 3 else 0.75))
	if rear_brake > 0.0:
		acc -= WHEELIE_BRAKE * rear_brake
	wheelie_vel += acc * dt
	wheelie += wheelie_vel * dt
	if wheelie <= 0.0:
		_end_wheelie()


func _end_wheelie() -> void:
	wheelie = 0.0
	wheelie_vel = 0.0


# ------------------------------------------------------------------ العجلات
func _wheel(state: PhysicsDirectBodyState3D, z: float, r: float, load_share: float, spring_share: float) -> Dictionary:
	var xf := state.transform
	var up := xf.basis.y
	var anchor_y := r + RAY_UP
	var from := xf * Vector3(0.0, anchor_y, z)
	var rest := anchor_y + STATIC_COMP
	var q := PhysicsRayQueryParameters3D.create(from, from - up * (rest + 0.02), collision_mask, _excluded())
	var hit := state.get_space_state().intersect_ray(q)
	if hit.is_empty():
		return {}
	var n: Vector3 = hit.normal
	if n.dot(Vector3.UP) < 0.5:
		return {}
	var point: Vector3 = hit.position
	var comp := clampf(rest - from.distance_to(point), 0.0, 0.24)
	# صلابة المساعد ثابتة: الراكب يغطّسه، وبدونه ترتفع شوي
	var k := MASS * G * spring_share / STATIC_COMP
	var c := 2.0 * DAMP_RATIO * sqrt(k * mass * load_share)
	var offset := point - xf.origin
	var v_at := state.get_velocity_at_local_position(offset)
	var force := maxf(0.0, k * comp - c * v_at.dot(n))
	state.apply_force(n * force, offset)
	var surf: String = SurfaceLookupScript.resolve(hit.get("collider") as Object, point)
	var grip_k := SurfaceGrip.factor(surf, _wet, _snow) * float(SOFT_GRIP.get(surf, 1.0))
	return {"n": n, "offset": offset, "comp": comp, "load": force, "k": grip_k, "soft": 1.0 - float(SOFT_GRIP.get(surf, 1.0))}


## المطر والثلج: يُقرأ مرة بالثانية.
func _weather(dt: float) -> void:
	_wx_t -= dt
	if _wx_t > 0.0:
		return
	_wx_t = 1.0
	if _wx == null or not is_instance_valid(_wx):
		_wx = TreeFind.find(get_tree(), "WeatherController")
	var ok := _wx != null and _wx.has_method("wetness")
	_wet = float(_wx.call("wetness")) if ok else 0.0
	_snow = float(_wx.call("snow_cover")) if ok and _wx.has_method("snow_cover") else 0.0


func _excluded() -> Array[RID]:
	var a: Array[RID] = [get_rid()]
	a.append_array(ignore)
	return a


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if freeze:
		return
	var dt := state.step
	_hit_cool -= dt
	_weather(dt)
	_thr = move_toward(_thr, throttle, dt * (4.0 if throttle > _thr else 10.0))
	_fb = move_toward(_fb, front_brake, dt * (12.0 if front_brake > _fb else 10.0))
	_rb = move_toward(_rb, rear_brake, dt * (8.0 if rear_brake > _rb else 10.0))
	_check_impacts(state)
	if crashed:
		grounded = false
		bank = 0.0
		wheelspin = 0.0
		_clear_skid()
		forward_speed = state.linear_velocity.dot(state.transform.basis.z)
		_prev_vel = state.linear_velocity
		# تنسدح فعلاً: ندفع اللفة لين تتعدى نقطة التوازن (ما تبقى واقفة)
		_fall_t += dt
		var cb := state.transform.basis.orthonormalized()
		if cb.y.y > 0.35 and _fall_t < 2.5:
			var w := state.angular_velocity.dot(cb.z)
			state.angular_velocity += cb.z * (move_toward(w, _fall_side * 2.2, 14.0 * dt) - w)
		return
	var xf := state.transform
	var b := xf.basis.orthonormalized()
	var share := _front_share(center_of_mass.z)
	var ref := _front_share(RIDER_COM.z * RIDER_MASS / MASS)
	var f := _wheel(state, front_z, front_r, share, ref)
	var r := _wheel(state, rear_z, rear_r, 1.0 - share, 1.0 - ref)
	grounded = not f.is_empty() or not r.is_empty()
	front_offset = 0.0 if f.is_empty() else float(f.comp) - STATIC_COMP
	rear_offset = 0.0 if r.is_empty() else float(r.comp) - STATIC_COMP

	var v := state.linear_velocity
	forward_speed = v.dot(b.z)
	var drive := _gearbox(dt)
	_wheelie(dt)

	# الدركسون: زاوية كبيرة وهي بطيئة وتصغر مع السرعة
	var lock := deg_to_rad(lerpf(40.0, 9.0, clampf(absf(forward_speed) / 35.0, 0.0, 1.0)))
	steer_angle = move_toward(steer_angle, steer * lock, dt * 3.0)

	var w_local := b.transposed() * state.angular_velocity
	var up := Vector3.UP
	if grounded:
		up = Vector3.ZERO
		if not f.is_empty():
			up += f.n as Vector3
		if not r.is_empty():
			up += r.n as Vector3
		up = up.normalized()
		var fwd := (b.z - up * b.z.dot(up)).normalized()
		var right := up.cross(fwd)   # +X المحلي (يسار الراكب)
		var vf := v.dot(fwd)
		var vs := v.dot(right)
		var vn := v.dot(up)

		# الدفع من الكفر الخلفي: حده وزن الكفر × تماسك سطحه، والزايد يروح تفحيط
		wheelspin = 0.0
		_skid_inputs(dt, v.dot(fwd))
		if not r.is_empty() and drive > 0.0 and _rb <= 0.0:
			var traction: float = TYRE_MU * float(r.k) * minf(float(r.load), mass * G)
			# وما يقلبها لورا (الترفيع له زره)
			var anti_flip := 0.9 * mass * G * (center_of_mass.z - rear_z) / center_of_mass.y
			wheelspin = clampf(drive / maxf(traction, 1.0) - 1.0, 0.0, 1.0)
			state.apply_force(fwd * minf(drive, minf(traction, anti_flip)) * (1.0 - (0.3 * slip_r if _burn_t > 0.0 else 0.0)), r.offset as Vector3)

		# الفرامل: كل عجلة في مكانها وعلى سطحها، فالأمامية تغطّس المقدمة
		var max_stop := mass * absf(vf) / dt * 0.5
		var sgn := signf(vf)
		var fd := 0.0
		if not f.is_empty() and wheelie <= 0.0 and not wheels_locked:
			fd = FRONT_DECEL * _fb * float(f.k)
			if fd > 0.0:
				_brake_force(state, -fwd * sgn, minf(fd, max_stop / mass), minf(fd, BRAKE_PITCH_MAX), f.offset as Vector3)
		if not r.is_empty() and _rb > 0.0 and not wheels_locked:
			var rd := minf(REAR_DECEL * _rb * float(r.k), maxf(0.0, BRAKE_MAX - fd))
			_brake_force(state, -fwd * sgn, minf(rd, max_stop / mass), minf(rd, maxf(0.0, BRAKE_PITCH_MAX - fd)), r.offset as Vector3)

		# مقاومة الهوا والدحرجة (أكثر على الأرض الرخوة) وفرملة المحرك
		var tyre: Dictionary = r if not r.is_empty() else f
		var surf_k: float = float(tyre.get("k", 1.0))
		var resist := ROLL_DRAG + AIR_DRAG * vf * vf + float(tyre.get("soft", 0.0)) * 3.0
		if throttle <= 0.0 and gear > 0 and absf(vf) > 1.0:
			resist += 0.5 + 1.4 * clampf(vf / float(GEAR_TOP[gear]), 0.0, 1.0)
		state.apply_central_force(-fwd * sgn * minf(resist * mass, max_stop))

		# كل ما زادت السرعة زاد التسارع الجانبي المسموح
		var lat_max := lerpf(MAX_LAT, MAX_LAT_FAST, smoothstep(12.0, 40.0, absf(vf)))

		# التماسك الجانبي حسب السطح، ويقل مع التفحيط أو قفل الكفر
		# لازم يكفي اللفة القوية، وإلا الجسم يلف والسرعة تنزلق على برّا
		var grip := maxf(TYRE_MU * G, lat_max) * surf_k * 1.1 * (1.0 - 0.3 * wheelspin * absf(steer))
		if r.is_empty():
			grip *= 0.3
		if wheels_locked:   # مقفلة: السرعة تكمل بنفس اتجاهها وتنقص، والجسم حر يلف
			var flat := Vector2(vf, vs).limit_length(maxf(0.0, Vector2(vf, vs).length() - LOCK_DECEL * surf_k * dt))
			vf = flat.x
			vs = flat.y
		else:
			vs = move_toward(vs, 0.0, grip * dt)

		if paddle:
			vf = move_toward(vf, -0.8, 3.0 * dt)
		var holding := throttle <= 0.0 and not paddle and absf(vf) < 0.25 and absf(vs) < 0.3
		if holding:   # الرجلين على الأرض: ما تدحدر
			vf = 0.0
			vs = 0.0
		state.linear_velocity = fwd * vf + right * vs + up * vn

		# الدركسون يحدد اللفة المطلوبة، والدراجة تميل لها بالتدريج وبعدين الميلان يلفها
		var geo := vf / (front_z - rear_z) * tan(steer_angle)
		geo *= 1.0 - 0.7 * clampf(wheelie / 0.2, 0.0, 1.0)   # العجلة الأمامية بالهوا: الدركسون ضعيف
		var limit := (lat_max * surf_k) / maxf(absf(vf), 1.0)
		geo = clampf(geo, -limit, limit)
		bank = lerpf(bank, atan(vf * geo / G), 1.0 - exp(-BANK_RESPONSE * dt))
		var target := lerpf(geo, G * tan(bank) / maxf(vf, 3.0), smoothstep(3.0, 9.0, vf))
		if wheels_locked:
			w_local.y = _skid(dt, vf, vs)
		else:
			w_local.y = move_toward(w_local.y, target, (14.0 if not f.is_empty() else 3.0) * dt)
	else:
		_clear_skid()
		w_local.y = move_toward(w_local.y, 0.0, 0.5 * dt)
	yaw_rate = w_local.y

	# التوازن بالكود: الرول يرجع على ميل الأرض فما تطيح لحالها (atan2: يشتغل حتى لو تعدّت 90°)
	var roll := atan2(b.x.dot(up), b.y.dot(up))
	ground_roll = roll
	w_local.z = clampf(-roll * (BALANCE_GAIN if grounded else BALANCE_AIR), -BALANCE_MAX, BALANCE_MAX)
	w_local.x = clampf(w_local.x, -2.5, 2.5)
	var pitch := asin(clampf(b.z.dot(up), -1.0, 1.0))
	if absf(pitch) > deg_to_rad(35.0):
		w_local.x = pitch * 3.0   # رجّعها قبل لا تنقلب
	state.angular_velocity = b * w_local
	_prev_vel = state.linear_velocity


## قوة الفرامل: جزء منها عند العجلة (يغطّس المقدمة) والباقي من مركز الثقل.
func _brake_force(state: PhysicsDirectBodyState3D, dir: Vector3, decel: float, at_wheel: float, offset: Vector3) -> void:
	var w := minf(decel, at_wheel)
	state.apply_force(dir * w * mass, offset)
	state.apply_central_force(dir * (decel - w) * mass)


## تفحيط أول الدعسة، زحطة أول الفرامل العادية، قفل العجلات بالفرامل القوية، وسخونة الديسك.
func _skid_inputs(dt: float, vf: float) -> void:
	var gas := throttle > 0.0 and engine_ok and has_rider
	if gas and not _gas_prev and absf(vf) < 10.0 and wheelie <= 0.0 and not lift:
		_burn_t = BURN_TIME
	_gas_prev = gas
	_burn_t = maxf(0.0, _burn_t - dt) if gas and not lift and rear_brake <= 0.0 else 0.0

	var braking := front_brake > 0.0 and has_rider and not paddle
	if braking and not _brake_prev and vf > 6.0:
		_chirp_t = BRAKE_CHIRP
	_brake_prev = braking
	_chirp_t = maxf(0.0, _chirp_t - dt) if braking else 0.0

	var was := wheels_locked
	wheels_locked = has_rider and rear_brake > 0.0 and front_brake <= 0.0 and vf > (1.0 if was else LOCK_MIN_SPEED) and wheelie <= 0.0
	if wheels_locked and not was:   # جهة الانزلاق: مع المقود أو الميلان
		var side := signf(steer) if absf(steer) > 0.1 else (signf(bank) if absf(bank) > 0.05 else (1.0 if randf() < 0.5 else -1.0))
		_skid_rate = side * SKID_SEED

	var burn := clampf(_burn_t / BURN_TIME * 1.6, 0.0, 1.0)
	var chirp := 0.55 if _chirp_t > 0.0 else 0.0
	slip_r = 1.0 if wheels_locked else maxf(burn, chirp)
	slip_f = 1.0 if wheels_locked else chirp * 0.6

	var hot := HEAT_LOCK * _rb if _rb > 0.0 and has_rider else HEAT_BRAKE * _fb
	disc_heat = minf(1.0, disc_heat + hot * clampf(absf(vf) / 15.0, 0.0, 1.0) * dt)


## الانزلاق = الزاوية بين مقدمة الدراجة واتجاه سيرها (موجب = المقدمة يسار). يكبر لحاله، والمقود بعكسه يعدله.
func _skid(dt: float, vf: float, vs: float) -> float:
	var drift := atan2(-vs, vf)
	_skid_rate += (SKID_GROW * drift + SKID_STEER * steer - SKID_DAMP * _skid_rate) * dt
	_skid_rate = clampf(_skid_rate, -2.5, 2.5)
	bank = lerpf(bank, clampf(drift * 1.4, -0.85, 0.85), 1.0 - exp(-BANK_RESPONSE * dt))
	if absf(drift) > deg_to_rad(SKID_FALL):
		slid_out = signf(drift)
	return _skid_rate


func _clear_skid() -> void:
	slip_f = 0.0
	slip_r = 0.0
	wheels_locked = false
	_burn_t = 0.0
	_chirp_t = 0.0


## الصدمة = سرعة التقارب على عمودي التلامس (تشمل سرعة اللي صدمنا).
func _check_impacts(state: PhysicsDirectBodyState3D) -> void:
	touching = state.get_contact_count() > 0
	for i in state.get_contact_count():
		var n := state.get_contact_local_normal(i)
		var point := state.get_contact_collider_position(i)
		var other := state.get_contact_collider_velocity_at_position(i)
		var person := false
		var node := state.get_contact_collider_object(i) as Node
		while node != null:
			if node is TrafficCar:
				other = (node as TrafficCar).forward() * (node as TrafficCar).speed
				break
			if node.is_in_group("npc"):
				person = true
				break
			node = node.get_parent()
		if n.y > 0.6:
			contact_y = point.y
		var hit := -(_prev_vel - other).dot(n)
		if n.y > 0.6:
			hit -= 4.0   # هبوط من ارتفاع / احتكاك بالأرض
		var loose := state.get_contact_collider_object(i) as RigidBody3D
		if loose != null and loose.mass < 60.0:
			hit *= loose.mass / 60.0   # غرض خفيف ما يطيّحك
		if person:
			continue     # الناس يتكفل فيهم VehicleImpact -> hit_person
		_report(hit, point, n, _prev_vel, other)
