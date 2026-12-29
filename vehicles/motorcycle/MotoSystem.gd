extends Node
## ربط الدراجة باللعبة: طلبها، المشي لنقطة الركوب، الركوب والنزول (قابل للقطع بأي شيء)، القيادة (MotoBike) والطيحة.
## أثناء الركوب يختفي جسم اللاعب ويشتغل مكانه "راكب بديل" (نفس طريقة MotoMountPreview).
## الأزرار هي أزرار السيارة نفسها (TouchControls). كيبورد: B طلب، F ركوب/نزول، أسهم (فوق بنزين، تحت فرامل أمامية)، مسافة فرامل خلفية،
## E/Q قير، N طلب الهوندا، V الكاميرا (منها الشخص الأول)، M أوتوماتيك/يدوي، H بوري، L الأضواء (تلقائي/واطي/عالي/مطفي)، Z/X إشارة يسار/يمين.

enum S { NONE, WALK, MOUNT, RIDE, DISMOUNT, LIFT }

const CRASH_SPEED := 7.0       # سرعة الصدمة (على العمودي) اللي تطيّح
const HIT_SPEED := 2.5         # أي جسم أسرع من كذا يقطع الأنميشن
const MAX_SLOPE_DEG := 25.0
const FEET_DOWN_SPEED := 2.2   # م/ث: تحتها تنزل الرجول
const TIP_ANGLE := 50.0        # درجة: الجسم مال أكثر من كذا وهو لامس الأرض = طيحة
const LEAN_SCALE := 0.5         # الميلان المعروض من ميلان الفيزياء (أقل = انحناء أخف)
const LEAN_MAX := 24.0
const LOWSIDE_LEAN := 21.0     # فرامل أمامية وأنت مايل أكثر من كذا...
const LOWSIDE_SPEED := 14.0    # ...وأسرع من 50 كم/س...
const LOWSIDE_TIME := 0.35     # ...لهذي المدة = الكفر الأمامي يزلق وتطيح
const LIFT_CROUCH := 0.7       # ثواني: ينزل ويمسكها
const LIFT_UP := 1.6           # يرفعها
const LIFT_END := 0.6          # يفكها ويعتدل
const DOUBLE_TAP := 0.35       # ثانية بين ضغطتين البنزين للترفيع
const FLIP_ANGLE := 70.0       # درجة: أكثر من كذا تنقلب لورا
const ENTER_SPEED := 1.45      # المشي للدراجة (مشي سريع طبيعي)
const MotoTyreFx = preload("res://vehicles/motorcycle/MotoTyreFx.gd")
const KICK_AT := [12.58, 13.70]   # زمن تسلسل الركوب لبداية كل دعسة (مسار "kick")
var _kick_prev := 0.0
const ExplosionFxScript = preload("res://weapons/ExplosionFx.gd")
const ENTER_T := MotoMountSequence.WALK_END + MotoMountSequence.WALK_BLEND   # نبدأ التسلسل بعد مقطع المشي الثابت
const ENTER_BLEND := 0.6       # مزج وقفة المشي مع أول وضعية (بزمن التسلسل)
const MOUNT_SPOT := Vector3(0.565, 0.0, -0.27)
const CAM_FP := 3              # رقم كاميرا الشخص الأول (0..2 خلفية)
const SEAT_T := 18.2           # وضعية الجلوس في تسلسل الركوب (قبل ما تتحرك)

var state := S.NONE
var bike: MotoBike
var damage: MotoDamage
var frame: Node3D              # يميل مع الأرض؛ الدراجة والراكب أبناؤه
var rig: MotoRig
var rider: Node3D
var skel: Skeleton3D
var seq: MotoMountSequence
var p: CharacterPlayer
var _cam_new := true           # أول إطار للكاميرا بعد بدء الركوب
var _cam_blend := 0.0          # انتقال ناعم من كاميرا اللاعب لكاميرا الدراجة
var _cam_start := Vector3.ZERO
var _walk_anim: Animation
var _t := 0.0
var speed := 0.0
var lean := 0.0
var travelled := 0.0
var fallen := false
var _path: Array[Vector3] = []
var _path_i := 0
var _path_len := 0.0
var _walked := 0.0
var _health := 0.0
var _pose_down: Dictionary = {}
var _pose_up: Dictionary = {}
var _feet := 1.0               # 1 = الرجول على الأرض، 0 = على الدعاسات
var _tuck := 0.0
var _brake_new := false        # ضغطة فرامل بدأت وهي واقفة (للرجوع بالرجلين)
var _brake_was := false
var _paddle_t := 0.0
var _freed: Array = []         # استثناءات تصادم تنشال بعد ما يبتعد اللاعب
var _from: Array = []
var _slip := 0.0
var _gas_was := false
var _tap_t := 9.0              # من آخر ضغطة بنزين
var _lift_armed := false
var _lifting := false          # ماشي لها عشان يرفعها
var _end_dir := Vector3.ZERO   # اتجاه وقفته عند نهاية المشي
var _lift_from := Transform3D.IDENTITY
var _lift_to := Transform3D.IDENTITY
var _layer: CanvasLayer
var _tc_node: TouchControls
var _horn: AudioStreamPlayer
var lights: MotoLights
var _prompt_on := false
var _cam_far := 0
var _eye := Vector3.ZERO       # عين الراكب بفضاء الدراجة
var _eye_set := false
var _serial := 0               # رقم الدراجة: يتغير مع كل دراجة جديدة (أونلاين)
var _hit_sig: Array = []
var _near_at: Dictionary = {}  # أماكن الأجسام حول الدراجة الواقفة (لحساب سرعتها)
var _side := 1.0               # جهة الركوب: 1 يسار، -1 يمين
var _walk_at := 0.0            # زمن أنميشن المشي الحالي (للأونلاين)
var _net_sig: Array = []
var _fp_cam: Camera3D          # كاميرا العين: تُضبط كل إطار بدون استيفاء فما تتأخر عن الراكب وقت السرعة


func _ready() -> void:
	add_to_group("moto_system")
	process_physics_priority = 10
	_build_ui()


# ------------------------------------------------------------------ الواجهة (أزرار السيارة نفسها)
func _build_ui() -> void:
	_layer = CanvasLayer.new()
	_layer.layer = 5
	add_child(_layer)
	_horn = AudioStreamPlayer.new()
	var hs := load("res://audio/car/horn.wav") as AudioStreamWAV
	if hs != null:
		hs = hs.duplicate() as AudioStreamWAV
		hs.loop_mode = AudioStreamWAV.LOOP_FORWARD
		hs.loop_end = int(hs.get_length() * float(hs.mix_rate))
		_horn.stream = hs
	add_child(_horn)
	_fp_cam = Camera3D.new()
	_fp_cam.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_fp_cam.near = 0.06
	add_child(_fp_cam)


func _tc() -> TouchControls:
	if _tc_node == null or not is_instance_valid(_tc_node):
		_tc_node = get_tree().get_first_node_in_group("touch_controls") as TouchControls
		if _tc_node != null and not _tc_node.button_pressed.is_connected(_on_hud_button):
			_tc_node.button_pressed.connect(_on_hud_button)
	return _tc_node


func _hud(on: bool) -> void:
	var t := _tc()
	if t == null:
		return
	t.bike_mode = on
	t.car_aim_ok = false
	t.set_car_mode(on, on)


func _on_hud_button(id: String) -> void:
	match id:
		"c_enter":
			if state == S.NONE and _near():
				use()
		"c_getout":
			if state != S.NONE:
				use()
		"c_gas":
			if state == S.MOUNT:
				seq.press_throttle(_t)
		"c_gup":
			if state == S.RIDE:
				bike.auto_gear = false
				bike.shift(1)
		"c_gdown":
			if state == S.RIDE:
				bike.auto_gear = false
				bike.shift(-1)
		"c_gmode":
			if state == S.RIDE:
				_toggle_auto()
		"c_lights":
			if state != S.NONE:
				lights.cycle_mode()
		"c_sig_l":
			if state == S.RIDE:
				lights.toggle_turn(-1)
		"c_sig_r":
			if state == S.RIDE:
				lights.toggle_turn(1)
		"video":
			if state != S.NONE:
				_cam_far = (_cam_far + 1) % 4


func _unhandled_key_input(e: InputEvent) -> void:
	if not (e is InputEventKey) or not e.pressed or e.echo:
		return
	match (e as InputEventKey).physical_keycode:
		KEY_B:
			if state == S.NONE:
				call_bike()
		KEY_N:
			if state == S.NONE:
				call_bike(true)
		KEY_V:
			_on_hud_button("video")
		KEY_F:
			if state != S.NONE or _near():
				use()
		KEY_E:
			_on_hud_button("c_gup")
		KEY_Q:
			_on_hud_button("c_gdown")
		KEY_M:
			_on_hud_button("c_gmode")
		KEY_L:
			_on_hud_button("c_lights")
		KEY_Z:
			_on_hud_button("c_sig_l")
		KEY_X:
			_on_hud_button("c_sig_r")


func _toggle_auto() -> void:
	bike.auto_gear = not bike.auto_gear
	var t := _tc()
	if t != null:
		t.set_bike_auto(bike.auto_gear)


func _held(id: String, key: Key) -> bool:
	var t := _tc()
	return (t != null and t.car_is_held(id)) or Input.is_physical_key_pressed(key)


func _near() -> bool:
	return bike != null and not bike.destroyed and p != null and not p.car_busy and not p.is_dead() and not p.is_down() and p.global_position.distance_to(bike.global_position) < 4.0


func _update_ui() -> void:
	var near := state == S.NONE and _near()
	var t := _tc()
	if t != null and (near or _prompt_on):
		t.set_car_prompt(near)   # زر "اركب" الدائري
		_prompt_on = near
	if t != null and state == S.RIDE:
		t.set_car_speed(int(absf(speed) * 3.6))
	var horn := state == S.RIDE and _held("c_horn", KEY_H)
	if _horn.stream != null and horn != _horn.playing:
		if horn:
			_horn.play()
		else:
			_horn.stop()


# ------------------------------------------------------------------ فيزياء الأرض
func _exclude() -> Array[RID]:
	var a: Array[RID] = []
	if bike != null:
		a.append(bike.get_rid())
	if p != null:
		a.append(p.get_rid())
		for n in p.find_children("*", "CollisionObject3D", true, false):
			a.append((n as CollisionObject3D).get_rid())
	return a


func _ray(from: Vector3, to: Vector3) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, to, 1, _exclude())
	return get_tree().root.world_3d.direct_space_state.intersect_ray(q)


func _ground(at: Vector3) -> Dictionary:
	return _ray(at + Vector3.UP * 1.0, at + Vector3.DOWN * 2.5)


## فرق ارتفاع الأرض الحقيقية عن مستوى الدراجة عند نقطة (بفضاء frame) — يضبط القدمين على المطبات.
func _foot_ground(local: Vector3) -> float:
	var base := frame.global_transform * Vector3(local.x, 0.0, local.z)
	var hit := _ground(base)
	if hit.is_empty():
		return 0.0
	return clampf((frame.global_transform.affine_inverse() * (hit.position as Vector3)).y, -0.25, 0.25)


## وقفة الدراجة على الأرض تحتها (ميل المنحدر من نقطتي العجلتين).
func _place(at: Vector3, fwd: Vector3) -> void:
	var f := _ground(at + fwd * bike.front_z)
	var r := _ground(at + fwd * bike.rear_z)
	var up := Vector3.UP
	if not f.is_empty() and not r.is_empty():
		up = ((f.normal as Vector3) + (r.normal as Vector3)).normalized()
		fwd = ((f.position as Vector3) - (r.position as Vector3)).normalized()
	if up.angle_to(Vector3.UP) > deg_to_rad(MAX_SLOPE_DEG):
		up = Vector3.UP
	var z := (fwd - up * fwd.dot(up)).normalized()
	bike.global_transform = Transform3D(Basis(up.cross(z), up, z), at)
	bike.reset_physics_interpolation()


## توقّفها على الأرض بالضبط (بدون راكب يرتفع المساعد كم سانتي).
func _settle() -> void:
	bike.park()
	var at := bike.global_position
	var hit := _ground(at)
	if bike.crashed or hit.is_empty():
		return
	at.y = (hit.position as Vector3).y
	_place(at, _flat(bike.global_basis.z).normalized())


# ------------------------------------------------------------------ طلب الدراجة
func remove_bike() -> void:
	if state != S.NONE:
		_release(rider.global_position, p.visual_root.global_rotation.y)
	if bike != null:
		bike.queue_free()
		bike = null
	_freed.clear()


## طلب الدراجة من تطبيق السيارات في الجوال.
func request_bike(callback: Callable, honda := false) -> void:
	var msg := ""
	if p == null or p.is_dead() or p.is_down():
		msg = "غير متاح الآن"
	elif state != S.NONE or p.car_busy:
		msg = "أنت داخل مركبة"
	else:
		var before := bike
		call_bike(honda)
		if bike == null or bike == before:
			msg = "ما فيه مكان فاضي قدامك"
	callback.call({"ok": msg == "", "msg": msg})


func request_honda(callback: Callable) -> void:
	request_bike(callback, true)


func call_bike(honda := false) -> void:
	if p == null or state != S.NONE:
		return
	var fwd: Vector3 = p.visual_root.global_basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var spot := p.global_position + fwd * 3.0
	var hit := _ground(spot)
	if hit.is_empty() or not _ray(p.global_position + Vector3.UP * 0.8, spot + Vector3.UP * 0.8).is_empty():
		return
	remove_bike()
	_build_bike(honda, false)
	# يسار الدراجة (+X) باتجاه اللاعب
	_place(hit.position, (-fwd).cross(Vector3.UP))
	speed = 0.0
	lean = MotoRig.STAND_LEAN
	fallen = false
	_dash("power_off")


## يبني الدراجة ومعها الأضواء والصوت. remote = نسخة دراجة لاعب ثاني (بدون ضرر وصدم).
func _build_bike(honda: bool, remote: bool) -> void:
	bike = MotoBike.new()
	bike.configure(honda)
	bike.remote = remote
	if not remote:
		bike.add_to_group("motorcycles")   # الانفجارات تلقاها
	frame = Node3D.new()
	bike.add_child(frame)
	rig = MotoRig.new()
	rig.ducati = not honda
	frame.add_child(rig)
	get_tree().current_scene.add_child(bike)
	for n in p.find_children("*", "PhysicalBone3D", true, false):
		(n as PhysicalBone3D).add_collision_exception_with(bike)
		bike.add_collision_exception_with(n)
		bike.ignore.append((n as PhysicalBone3D).get_rid())
	bike.ignore.append(p.get_rid())
	damage = MotoDamage.new()
	bike.add_child(damage)
	damage.setup(bike, rig, p)
	if not remote:
		_serial = (_serial + 1) % 30000
		_hit_sig = []
		_near_at.clear()
	lights = MotoLights.new()
	bike.add_child(lights)
	lights.setup(rig, damage)
	var tyres := MotoTyreFx.new()
	bike.add_child(tyres)
	tyres.setup(bike, rig, remote)
	var snd := MotoSound.new()
	bike.add_child(snd)
	snd.setup(bike, rig)
	if not remote:
		VehicleImpact.attach(bike)   # صدم الناس


func _dash(method: String) -> void:
	var d: Node = rig.model.get_node_or_null("Dashboard")
	if d != null:
		d.call(method)


# ------------------------------------------------------------------ الركوب
func use() -> void:
	match state:
		S.NONE:
			_start_walk()
		S.WALK, S.MOUNT, S.LIFT:
			_cancel()
		S.RIDE:
			_start_dismount()


func _start_walk() -> void:
	if bike == null or bike.destroyed or p.car_busy:
		return
	if fallen:   # يمشي لها ويرفعها
		if bike.linear_velocity.length() <= 0.5:
			_start_lift_walk()
		return
	_lifting = false
	_settle()
	var pts := _mount_path()
	if pts.is_empty():
		return   # ما فيه مساحة
	_end_dir = frame.global_basis.z
	_begin_walk(pts)


## أقصر طريق من مكانك لجنب الكرسي مباشرة؛ يلف حول الدراجة بس لو هي بينك وبينه.
func _mount_path() -> Array[Vector3]:
	var xf := frame.global_transform
	var from := xf.affine_inverse() * p.global_position
	var lr := Vector3(0.75, 0.0, -1.45)
	var lf := Vector3(0.75, 0.0, 1.45)
	var rr := Vector3(-0.75, 0.0, -1.45)
	var rf := Vector3(-0.75, 0.0, 1.45)
	var best: Array[Vector3] = []
	var best_len := INF
	for side: float in [1.0, -1.0]:
		var spot := Vector3(MOUNT_SPOT.x * side, 0.0, MOUNT_SPOT.z)
		for via: Array in [[], [lr], [lf], [rr, lr], [rf, lf]]:
			var local: Array = [from] + via + [spot]
			var pts: Array[Vector3] = [p.global_position]
			var length := 0.0
			var ok := true
			for i in local.size() - 1:
				if _crosses_bike(local[i], local[i + 1]):
					ok = false
					break
				var next: Vector3 = xf * (local[i + 1] as Vector3)
				if not _ray(pts[i] + Vector3.UP * 0.8, next + Vector3.UP * 0.8).is_empty():
					ok = false
					break
				length += _flat(next - pts[i]).length()
				pts.append(next)
			if ok and length < best_len:
				best = pts
				best_len = length
				_side = side
	return best


func _crosses_bike(a: Vector3, b: Vector3) -> bool:
	const HALF := Vector2(0.42, 1.15)
	if absf(a.x) < HALF.x and absf(a.z) < HALF.y:
		return false   # ملاصق لها أصلاً
	for i in range(1, 20):
		var q := a.lerp(b, i / 20.0)
		if absf(q.x) < HALF.x and absf(q.z) < HALF.y:
			return true
	return false


## يمشي (مع فحص المساحة) ثم تبدأ حركة الركوب أو الرفع.
func _begin_walk(pts: Array[Vector3]) -> void:
	_path = pts
	_path_i = 1
	_walked = 0.0
	_path_len = 0.0
	for i in _path.size() - 1:
		_path_len += _flat(_path[i + 1] - _path[i]).length()
	_spawn_rider()
	seq = MotoMountSequence.new(rig, rider, skel, _walk_anim)
	seq.ground = _foot_ground
	(seq as MotoMountSequence).mirrored = _side < 0.0 and not _lifting
	_attach_skin_fix()
	rider.top_level = true
	rider.global_transform = Transform3D(p.visual_root.global_basis.orthonormalized(), p.global_position)
	_health = p.health.health
	var layer := p.collision_layer
	p.car_begin()
	p.set_meta("on_bike", true)
	p.collision_layer = layer   # يبقى ينصاب وهو راكب (الرصاص يقطع الأنميشن)
	_freed.erase(p)
	bike.add_collision_exception_with(p)
	p.add_collision_exception_with(bike)
	if p._ragdoll != null:
		p._ragdoll.set_vehicle_mode(true)
	p.visual_root.visible = false
	_hud(true)
	_cam_new = true
	_cam_blend = 0.0
	_cam_start = p.camera_pivot.global_position
	state = S.WALK


# ------------------------------------------------------------------ رفع الدراجة
## يوقف من جهة الكرسي، ينزل، يمسك المقبض والذيل، ويرفعها على محور الكفرات.
func _start_lift_walk() -> void:
	bike.park()
	var at := bike.global_position
	var hit := _ground(at)
	if not hit.is_empty():
		at.y = (hit.position as Vector3).y
	var z := _flat(bike.global_basis.z).normalized()
	if z.length() < 0.5:
		z = _flat(p.visual_root.global_basis.z).normalized()
	var side := _flat(bike.global_basis.y)   # الجهة اللي يأشر لها الكرسي
	side -= z * side.dot(z)
	if side.length() < 0.2:
		side = _flat(p.global_position - at)
		side -= z * side.dot(z)
	side = side.normalized()
	var stand := at + side * 1.05 - z * 0.1
	var rel := _flat(p.global_position - at)
	var pts: Array[Vector3] = [p.global_position]
	if rel.dot(side) < 0.3:   # جهة الكفرات: يلف من الطرف الأقرب
		var end := z * (1.7 if rel.dot(z) >= 0.0 else -1.7)
		if absf(rel.dot(z)) < 1.5:
			pts.append(at + end - side * 0.6)
		pts.append(at + end + side * 1.1)
	pts.append(stand)
	for i in pts.size() - 1:
		if not _ray(pts[i] + Vector3.UP * 0.8, pts[i + 1] + Vector3.UP * 0.8).is_empty():
			return   # ما فيه مساحة
	_lifting = true
	_end_dir = -side
	_lift_from = bike.global_transform
	_lift_to = Transform3D(Basis(Vector3.UP.cross(z).normalized(), Vector3.UP, z), at)
	_begin_walk(pts)


func _tick_lift(delta: float) -> void:
	_t += delta
	var total := LIFT_CROUCH + LIFT_UP + LIFT_END
	var k := smoothstep(LIFT_CROUCH, LIFT_CROUCH + LIFT_UP, _t)
	var q := _lift_from.basis.get_rotation_quaternion().slerp(_lift_to.basis.get_rotation_quaternion(), k)
	bike.global_transform = Transform3D(Basis(q), _lift_from.origin.lerp(_lift_to.origin, k))
	lean = MotoRig.STAND_LEAN * k
	rig.set_state(lean, smoothstep(0.75, 1.0, k), 0.0, MotoRig.KICK_REST, travelled)
	_pose_lift(k, total)
	if _t >= total:
		_finish_lift()


func _pose_lift(k: float, total: float) -> void:
	var down := smoothstep(0.0, LIFT_CROUCH, _t)
	var reach := down * (1.0 - smoothstep(total - LIFT_END, total, _t))   # اليدين على الدراجة
	var bend := down * (1.0 - k)                                          # مقدار القرفصة
	var carry := reach * k                                                # ميلة بسيطة وهو ماسكها واقفة
	var pose := {
		"hips": Vector3(0.0, lerpf(0.96, 0.52, bend) - 0.06 * carry, -0.22 * bend - 0.05 * carry),
		"pelvis": Vector3(32.0 * bend + 8.0 * carry, 0.0, 0.0),
		"chest": Vector3(28.0 * bend + 14.0 * carry, 0.0, 0.0),
		"head": Vector3(20.0 * reach, 0.0, 0.0),
	}
	# مقبض وذيل: الأيسر (في فضاء الراكب +X) لليد اليسار
	var grip := rig.GRIP_L
	if (bike.global_transform * rig.GRIP_R).y > (bike.global_transform * rig.GRIP_L).y:
		grip = rig.GRIP_R
	var to_rider := rider.global_transform.affine_inverse()
	var a: Vector3 = to_rider * rig.lean_node.to_global(grip)
	var b: Vector3 = to_rider * rig.lean_node.to_global(Vector3(0.0, 0.8, -0.45))
	var targets := {"l": a, "r": b} if a.x >= b.x else {"l": b, "r": a}
	for s in ["l", "r"]:
		var sx := 1.0 if s == "l" else -1.0
		pose[s + "h"] = Vector3(0.27 * sx, 0.8, 0.02).lerp(targets[s], reach)
		pose[s + "hf"] = Vector3(0.0, -1.0, 0.1).lerp(Vector3(0.0, -0.4, 0.9), reach)
		pose[s + "hp"] = Vector3(-sx, 0.0, 0.0).lerp(Vector3(0.0, -1.0, -0.3), reach)
		pose[s + "c"] = lerpf(0.18, 0.95, reach)
		pose[s + "ep"] = Vector3(0.8 * sx, -0.3, -0.6)
		pose[s + "f"] = Vector3(0.2 * sx, 0.105, 0.08 if s == "l" else -0.12)
		pose[s + "fr"] = Vector3(0.0, 8.0 * sx, 0.0)
		pose[s + "kp"] = Vector3(0.35 * sx, 0.0, 1.0)
	seq.pose.apply(pose)
	var w := smoothstep(0.0, 0.35, _t)
	if w < 1.0:
		_blend_pose(_from, _sample_current(), w)


func _finish_lift() -> void:
	var at := _lift_to.origin
	var fz := _lift_to.basis.z
	bike.recover()
	bike.park()
	_place(at, fz)
	fallen = false
	_lifting = false
	lean = MotoRig.STAND_LEAN
	var z := rider.global_basis.z
	_release(rider.global_position, atan2(z.x, z.z))


func _spawn_rider() -> void:
	rider = Node3D.new()
	frame.add_child(rider)
	var model: Node3D = (load("res://assets/character/Y Bot.fbx") as PackedScene).instantiate()
	rider.add_child(model)
	for ap in model.find_children("*", "AnimationPlayer", true, false):
		ap.free()
	skel = model.find_children("*", "Skeleton3D", true, false)[0]
	CharacterSkin.apply(skel, p.skin_id)
	if _walk_anim == null:
		var scene: Node = (load("res://assets/animations/walk.fbx") as PackedScene).instantiate()
		var ap2: AnimationPlayer = scene.find_children("*", "AnimationPlayer", true, false)[0]
		_walk_anim = ap2.get_animation(ap2.get_animation_list()[0])
		scene.free()


func _attach_skin_fix() -> void:
	var all := rider.find_children("*", "SkeletonModifier3D", true, false)
	for c in all:
		if c is RiderSkinFix:
			seq.skin_fix = c
			return
	for c in all:
		if c is SwatRetarget:
			var fix := RiderSkinFix.new()
			fix.source = skel
			c.get_parent().add_child(fix)
			fix.weight = 0.0
			seq.skin_fix = fix


func _flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0.0, v.z)


func _tick_walk(delta: float) -> void:
	var step := MotoMountSequence.WALK_SPEED * ENTER_SPEED * delta
	var pos := rider.global_position
	var to := _flat(_path[_path_i] - pos)
	var dir := to.normalized()
	if to.length() <= step:
		step = to.length()
		_path_i += 1
	pos += dir * step
	_walked += step
	var hit := _ground(pos)
	if not hit.is_empty():
		pos.y = (hit.position as Vector3).y
	var done := _path_i >= _path.size()
	var yaw := atan2(dir.x, dir.z)
	if done or _path_len - _walked < 0.6:   # يعتدل على اتجاه بداية التسلسل
		var w := 1.0 if done else 1.0 - (_path_len - _walked) / 0.6
		yaw = lerp_angle(yaw, atan2(_end_dir.x, _end_dir.z), w)
	var cur := rider.global_basis.get_euler().y
	rider.global_transform = Transform3D(Basis(Vector3.UP, lerp_angle(cur, yaw, minf(1.0, delta * 14.0))), pos)
	# وضعية المشي: الطور محسوب بحيث ينتهي عند أول إطار في التسلسل
	_walk_at = fposmod((_walked - _path_len) / MotoMountSequence.WALK_SPEED, _walk_anim.length)
	_walk_pose_at(_walk_at)
	if done:
		_t = 0.0
		if _lifting:
			_from = _sample_current()
			state = S.LIFT
		else:
			_start_mount()


func _walk_pose_at(at: float) -> void:
	skel.reset_bone_poses()
	for tr in seq._walk_tracks:
		if tr[2] == Animation.TYPE_ROTATION_3D:
			skel.set_bone_pose_rotation(tr[1], _walk_anim.rotation_track_interpolate(tr[0], at))
		elif skel.get_bone_name(tr[1]).ends_with("Hips"):
			var h: Vector3 = _walk_anim.position_track_interpolate(tr[0], at)
			skel.set_bone_pose_position(tr[1], Vector3(h.x, h.y + 0.045, 0.0))


func _start_mount() -> void:
	# وقفة المشي الحالية بفضاء الدراجة، نمزج منها لأول وضعية بدون قفزة
	_from = _sample_current()
	var rel := frame.global_transform.affine_inverse() * rider.global_transform
	var hips := skel.find_bone("mixamorig_Hips")
	_from[0][hips] = rel.basis.get_rotation_quaternion() * (_from[0][hips] as Quaternion)
	_from[1] = rel * (_from[1] as Vector3)
	rider.top_level = false
	_t = ENTER_T
	_kick_prev = 0.0
	state = S.MOUNT


func _tick_mount(delta: float) -> void:
	_t += delta * MotoMountSequence.rate_at(seq.timeline(_t))
	_apply_mount()
	var tl := seq.timeline(_t)
	if seq.rig._neutral != null and seq.rig._neutral.visible:
		if not _dash_on():
			_dash("power_on")
	if tl >= SEAT_T or float(seq._sample("travel", tl)) > 0.001:
		_pose_down = _sample_pose(SEAT_T)
		_pose_up = _sample_pose(MotoMountSequence.DURATION)
		if not _dash_on():
			_dash("power_on")
		_start_ride()


func _apply_mount() -> void:
	seq.apply(_t)
	_kick_sounds()
	var w := smoothstep(ENTER_T, ENTER_T + ENTER_BLEND, _t)
	if w < 1.0:
		_blend_pose(_from, _sample_current(), w)
	if seq.timeline(_t) < MotoMountSequence.WALK_END:
		rider.position.y += _foot_ground(rider.position)


## صوت كل دعسة لحظة ما تنزل رجله على الكيك (هوندا بس).
func _kick_sounds() -> void:
	if rig.ducati:
		return
	var tl := seq.timeline(_t)
	for i in KICK_AT.size():
		if _kick_prev < KICK_AT[i] and tl >= KICK_AT[i] and tl - KICK_AT[i] < 0.5:
			for c in bike.get_children():
				if c is MotoSound:
					(c as MotoSound).kick(i)
	_kick_prev = tl


func _dash_on() -> bool:
	var d: Node = rig.model.get_node_or_null("Dashboard")
	return d != null and bool(d.get("is_on"))


## أهداف IK لوضعية الجلوس عند لحظة t من تسلسل الركوب (بدون ميلان وبدون مسافة السير).
func _sample_pose(t: float) -> Dictionary:
	var out := {}
	for ch in ["hips", "pelvis", "chest", "head", "lh", "lhf", "lhp", "lc", "lep", "rh", "rhf", "rhp", "rc", "rep",
			"lf", "lfr", "lkp", "rf", "rfr", "rkp"]:
		out[ch] = seq._sample(ch, t)
	if rig.ducati:
		var off := seq._duc_offset(t)
		out.hips += off
		if t < 19.0:
			out.lf += off * 0.5
			out.rf += off * 0.5
	return out


func _start_ride() -> void:
	rig.position = Vector3.ZERO
	rider.transform = Transform3D.IDENTITY
	bike.unpark()
	bike.set_rider(true)
	speed = 0.0
	lean = 0.0
	_feet = 1.0
	_tuck = 0.0
	_brake_was = false
	_brake_new = false
	_slip = 0.0
	_gas_was = false
	_tap_t = 9.0
	_lift_armed = false
	bike.lift = false
	_tilt_frame(0.0)
	_paddle_t = 0.0
	var t := _tc()
	if t != null:
		t.set_bike_auto(bike.auto_gear)
	state = S.RIDE


func _blend_pose(a: Array, b: Array, w: float) -> void:
	for i in skel.get_bone_count():
		skel.set_bone_pose_rotation(i, (a[0][i] as Quaternion).slerp(b[0][i], w))
	skel.set_bone_pose_position(skel.find_bone("mixamorig_Hips"), (a[1] as Vector3).lerp(b[1], w))


# ------------------------------------------------------------------ القيادة
func _tick_ride(delta: float) -> void:
	var gas := _held("c_gas", KEY_UP)
	var front := _held("c_brake", KEY_DOWN)
	var rear := _held("c_hand", KEY_SPACE)
	var steer := float(_held("c_left", KEY_LEFT)) - float(_held("c_right", KEY_RIGHT))
	# فرامل أمامية وهي واقفة أصلاً (ضغطة جديدة) مع الاستمرار = رجوع بالرجلين
	if front and not _brake_was:
		_brake_new = absf(bike.forward_speed) < 0.3
	_brake_was = front
	_paddle_t = _paddle_t + delta if front and _brake_new and not gas else 0.0
	var paddling := _paddle_t > 0.5
	bike.paddle = paddling
	# ضغطتين بنزين = ترفيع. وهي مرفوعة أي ضغطة ترفعها (عشان توازنها بالبنزين)
	_tap_t += delta
	if gas and not _gas_was:
		_lift_armed = _tap_t <= DOUBLE_TAP
		_tap_t = 0.0
	if not gas:
		_lift_armed = false
	_gas_was = gas
	bike.lift = gas and (_lift_armed or bike.wheelie > 0.05)
	bike.throttle = 1.0 if gas else 0.0
	bike.front_brake = 1.0 if front and not paddling else 0.0
	bike.rear_brake = 1.0 if rear else 0.0
	bike.steer = steer
	speed = bike.forward_speed

	if bike.crash_impact >= CRASH_SPEED:
		_crash(bike.crash_velocity, bike.crash_impact)
		return
	bike.crash_impact = 0.0

	var v := absf(speed)
	travelled += speed * delta
	# الميلان من فيزياء اللفة (مخفف). وهي واقفة تميل شوي على الرجل اليسار
	var want := clampf(rad_to_deg(bike.bank) * LEAN_SCALE, -LEAN_MAX, LEAN_MAX)
	want = lerpf(want, 2.5, _feet)
	lean = lerpf(lean, want, minf(1.0, delta * 7.0))
	if bike.wheelie > deg_to_rad(FLIP_ANGLE):
		_flip_back()
		return
	if _lean_fall(front and not paddling and bike.wheelie <= 0.0, delta):
		return
	_tilt_frame(bike.wheelie)

	var down := v < FEET_DOWN_SPEED and (not gas or v < 0.8)
	_feet = move_toward(_feet, 1.0 if down or paddling else 0.0, delta * 2.6)
	_tuck = move_toward(_tuck, clampf((v - 14.0) / 20.0, 0.0, 1.0) if gas else 0.0, delta * 1.2)

	rig.set_state(lean, 0.0, 0.032, MotoRig.KICK_REST, travelled, 0.0, 1.0, v * 3.6 / MotoRig.SPEEDO_KMH, 0.3, travelled, 0.0)
	rig.ride_visual(bike.front_offset, bike.rear_offset, bike.steer_angle)
	_pose_rider(gas, front, paddling)


## وضعية الراكب كل إطار: الكفوف على المقبض مع الدركسون، الرجول بين الأرض والدعاسة، الجسم مع السرعة والفرملة.
func _pose_rider(gas: bool, braking: bool, paddling: bool) -> void:
	var w := 1.0 - smoothstep(0.0, 1.0, _feet)
	var pose := {}
	for ch in _pose_down:
		pose[ch] = lerp(_pose_down[ch], _pose_up[ch], w)
	# رفع القدم في قوس بين الأرض والدعاسة
	var arc := sin(w * PI)
	pose.lf += Vector3(0.05, 0.07, 0.0) * arc
	pose.rf += Vector3(-0.05, 0.07, 0.0) * arc
	for ch in ["lf", "rf"]:
		var foot: Vector3 = pose[ch]
		if paddling:   # خطوات للخلف بالتناوب
			var phase := travelled * 7.0 + (0.0 if ch == "lf" else PI)
			foot += Vector3(0.0, maxf(0.0, sin(phase)) * 0.06, cos(phase) * 0.12)
		if _feet > 0.5:
			foot.y += _foot_ground(foot) * smoothstep(0.5, 1.0, _feet)
		pose[ch] = foot
	# اليدين تتبع الدركسون والمساعدات
	var turn := rig.steer_transform(bike.steer_angle)
	var sag := Vector3(0.0, -rig.sag, 0.0)
	pose.lh = turn * rig.GRIP_L + sag
	pose.rh = turn * rig.GRIP_R + sag
	pose.lhf = turn.basis * (pose.lhf as Vector3)
	pose.lhp = turn.basis * (pose.lhp as Vector3)
	pose.rhf = turn.basis * (pose.rhf as Vector3)
	pose.rhp = turn.basis * (pose.rhp as Vector3)
	if gas:   # لف مقبض البنزين
		var q := Quaternion(Vector3(-0.83, -0.17, -0.5).normalized(), deg_to_rad(-28.0))
		pose.rhf = q * (pose.rhf as Vector3)
		pose.rhp = q * (pose.rhp as Vector3)
	var brace := 1.0 if braking and absf(speed) > 3.0 else 0.0
	pose.chest += Vector3(12.0 * _tuck - 6.0 * brace + 18.0 * bike.wheelie, rad_to_deg(bike.steer_angle) * 0.2, 0.0)
	# الراس يبقى قريب من الأفق وقت الميلان ويطالع جهة اللفة
	pose.head += Vector3(9.0 * _tuck, rad_to_deg(bike.steer_angle) * 0.6 + clampf(bike.yaw_rate * 18.0, -18.0, 18.0), lean * 0.55)
	seq.pose.apply(pose)
	rider.transform = Transform3D(Basis(Vector3.BACK, deg_to_rad(-lean)), Vector3.ZERO)


# ------------------------------------------------------------------ النزول والقطع والطيحة
## يميل الدراجة والراكب حول نقطة تلامس الكفر الخلفي.
func _tilt_frame(angle: float) -> void:
	var rot := Basis(Vector3.RIGHT, -angle)
	var pivot := Vector3(0.0, 0.0, bike.rear_z)
	frame.transform = Transform3D(rot, pivot - rot * pivot)


## ارتفعت زيادة: تنقلب لورا والراكب يطيح.
func _flip_back() -> void:
	var v := bike.linear_velocity
	_fall_over()
	bike.global_position.y += 0.25
	bike.angular_velocity -= bike.global_basis.x * 2.5
	_knock(_tumble(v) + Vector3.UP * 0.8, 14.0 + v.length(), true)
	fallen = true
	speed = 0.0
	_dash("power_off")


## ينقل ميلان العرض للجسم الفيزيائي (بدون قفزة) ويطيحها على نفس الجهة.
func _fall_over() -> void:
	bike.global_transform = bike.global_transform * frame.transform   # لو كانت مرفّعة
	frame.transform = Transform3D.IDENTITY
	var ang := rig.lean_node.rotation.z
	bike.global_transform = bike.global_transform * Transform3D(Basis(Vector3.BACK, ang), Vector3.ZERO)
	rig.lean_node.rotation.z = 0.0
	lean = 0.0
	bike.topple(signf(ang) if absf(ang) > 0.05 else 0.0)


## الميلان الزايد: جسم مال فوق الحد، أو فرامل أمامية قوية وسط لفة سريعة.
func _lean_fall(front: bool, delta: float) -> bool:
	var tipped := absf(bike.ground_roll) > deg_to_rad(TIP_ANGLE) and (bike.grounded or bike.touching)
	var risky := front and bike.grounded and absf(speed) > LOWSIDE_SPEED and absf(lean) > LOWSIDE_LEAN
	_slip = _slip + delta if risky else 0.0
	var slid := bike.slid_out != 0.0   # زحفت بالفرامل القوية وما تعدلت
	if not tipped and not slid and _slip < LOWSIDE_TIME:
		return false
	bike.slid_out = 0.0
	_slip = 0.0
	var v := bike.linear_velocity
	_fall_over()
	_knock(_tumble(v) + Vector3.UP * 0.3, 12.0 + maxf(v.length(), absf(speed)) * 1.1, true)
	fallen = true
	speed = 0.0
	_dash("power_off")
	return true


func _start_dismount() -> void:
	if absf(speed) >= 0.5:
		return
	var side := frame.global_transform * Vector3(1.1, 0.8, -0.27)
	if not _ray(frame.global_transform * Vector3(0.2, 0.8, -0.27), side).is_empty():
		return
	bike.park()
	bike.set_rider(false)
	rig.ride_visual(0.0, 0.0, 0.0)
	_from = _sample_current()
	seq = MotoDismountSequence.new(rig, rider, skel, _walk_anim)
	seq.ground = _foot_ground
	_attach_skin_fix()
	speed = 0.0
	_t = 2.35   # من بعد الفرملة: الدراجة واقفة
	state = S.DISMOUNT


func _sample_current() -> Array:
	var rots: Array = []
	for b in skel.get_bone_count():
		rots.append(skel.get_bone_pose_rotation(b))
	return [rots, skel.get_bone_pose_position(skel.find_bone("mixamorig_Hips"))]


func _tick_dismount(delta: float) -> void:
	_t += delta * MotoDismountSequence.dis_rate_at(_t)
	_apply_dismount()
	if _t >= MotoDismountSequence.ENGINE_OFF and _dash_on():
		_dash("power_off")
	if _t >= MotoDismountSequence.AWAY:
		lean = MotoRig.STAND_LEAN
		var z := rider.global_basis.z
		_release(rider.global_position, atan2(z.x, z.z))


func _apply_dismount() -> void:
	seq.apply(_t)
	var w := smoothstep(2.35, 2.75, _t)
	if w < 1.0:
		_blend_pose(_from, _sample_current(), w)


func _cancel() -> void:
	var z := rider.global_basis.z
	_release(rider.global_position, atan2(z.x, z.z))
	rig.position = Vector3.ZERO
	lean = 0.0 if fallen else MotoRig.STAND_LEAN
	rig.ride_visual(0.0, 0.0, 0.0)
	rig.set_state(lean, 0.0 if fallen else 1.0, 0.0, MotoRig.KICK_REST, travelled)
	_dash("power_off")


## يرجع التحكم للاعب عند pos.
func _release(pos: Vector3, yaw: float) -> void:
	var hit := _ground(pos)
	if not hit.is_empty():
		pos.y = (hit.position as Vector3).y
	if p._ragdoll != null:
		p._ragdoll.set_vehicle_mode(false)
	if not _freed.has(p):
		_freed.append(p)   # ينشال لما يبتعد: عشان جسمه ما يقذف الدراجة
	bike.set_rider(false)
	if state == S.LIFT and fallen:   # انقطع وهو يرفعها: ترجع تطيح
		bike.unpark()
	if not bike.freeze:
		bike.release_controls()
	rig.ride_visual(0.0, 0.0, 0.0)
	frame.transform = Transform3D.IDENTITY
	bike.lift = false
	_end_fp_cam()
	p.remove_meta("on_bike")
	p.visual_root.visible = true
	p.car_end(pos, yaw)
	_hud(false)
	rider.queue_free()
	rider = null
	if _horn.playing:
		_horn.stop()
	state = S.NONE


## اللاعب ينقذف راقدول من نفس وضعيته الحالية وفي نفس مكانه.
func _knock(launch: Vector3, amount: float, soft := false) -> void:
	var pose := {}
	for b in skel.get_bone_count():
		pose[skel.get_bone_name(b)] = skel.get_bone_pose(b)
	var z := rider.global_basis.z
	_release(rider.global_position, atan2(z.x, z.z))
	if p._anim_tree != null:
		p._anim_tree.active = false
	if p._ragdoll != null and p._ragdoll.skeleton != null:
		var sk: Skeleton3D = p._ragdoll.skeleton
		for b in sk.get_bone_count():
			var bone := sk.get_bone_name(b)
			if pose.has(bone):
				var x: Transform3D = pose[bone]
				sk.set_bone_pose_rotation(b, x.basis.get_rotation_quaternion())
				if bone.ends_with("Hips"):
					sk.set_bone_pose_position(b, x.origin)
	var sev := clampf(amount / 100.0, 0.0, 1.0)
	var dir := _flat(launch).normalized()
	var push := Vector3.ZERO if soft else dir * (40.0 + 220.0 * sev) + Vector3.UP * 20.0
	p.moto_throw(amount, launch, push)
	if p._anim_tree != null and not p.is_down() and not p.is_dead():
		p._anim_tree.active = true


## طيحة طبيعية: جزء صغير من سرعته، بدون قذف.
func _tumble(v: Vector3) -> Vector3:
	return (_flat(v) * 0.3).limit_length(4.5)


## خلص دمها: تنفجر وتتفكك.
func _destroy_bike() -> void:
	var at := bike.global_position + Vector3.UP * 0.6
	var vel := bike.linear_velocity
	if state == S.RIDE and not p.is_dead():
		_fall_over()
		_knock(_tumble(vel) + Vector3.UP, 30.0, true)
	elif state != S.NONE:
		_cancel()
	_dash("power_off")
	_wreck(vel)
	fallen = false
	speed = 0.0
	ExplosionFxScript.explode(get_tree().current_scene, at, Vector3.UP, true, bike.last_attacker, false)


func _wreck(vel: Vector3) -> void:
	MotoDamage.shatter(rig, get_tree().current_scene, vel, p)
	for c in bike.get_children():
		if c is MotoSound:
			c.queue_free()
	bike.wreck()
	lights.process_mode = Node.PROCESS_MODE_DISABLED


## صدمة قوية: الراكب يكمل بقصوره الذاتي ويطير، والدراجة تطيح. الضرر: 7 م/ث خفيف .. 23 م/ث فأعلى قاتل.
func _crash(vel: Vector3, impact: float) -> void:
	var other := bike.crash_other
	var launch := _tumble(vel + other * 0.5) + Vector3.UP * 0.6
	_fall_over()
	_knock(launch, 20.0 + maxf(0.0, impact - CRASH_SPEED) * 6.0, true)
	fallen = true
	speed = 0.0
	bike.crash_impact = 0.0
	_dash("power_off")


## أي شيء يقطع: جسم متحرك يلمس الراكب، أو أي ضرر (رصاص، انفجار).
func _interrupted() -> bool:
	if p.health.health < _health - 0.5:
		var launch := -rider.global_basis.z * 3.0 + Vector3.UP
		if state == S.RIDE:   # انصاب وهو ماشي: يطير بسرعته والدراجة تكمل وتطيح
			launch = _tumble(bike.linear_velocity) + Vector3.UP * 0.3
			_fall_over()
			fallen = true
			_dash("power_off")
		_knock(launch, 1.0, true)
		return true
	_health = p.health.health
	var q := PhysicsShapeQueryParameters3D.new()
	var s := SphereShape3D.new()
	s.radius = 0.6
	q.shape = s
	q.transform = Transform3D(Basis.IDENTITY, rider.global_position + Vector3.UP * 0.9)
	q.exclude = _exclude()
	q.collision_mask = 0xFFFFFFFF
	for h in get_tree().root.world_3d.direct_space_state.intersect_shape(q, 8):
		var o: Object = h.collider
		var v: Variant = o.get("linear_velocity") if o is RigidBody3D else o.get("velocity")
		if state == S.RIDE and o is Node and (o as Node).is_in_group("npc"):
			continue   # الناس وأنت راكب: VehicleImpact
		if v is Vector3 and (v as Vector3).length() > HIT_SPEED and (state != S.RIDE or ((v as Vector3) - bike.linear_velocity).length() > 6.0):
			var vv: Vector3 = v
			var down := state != S.WALK   # وهو لسا يمشي لها: الدراجة ما تطيح
			if down and not bike.crashed:
				_fall_over()
			_knock(vv * 0.7 + Vector3.UP * 3.0, clampf(vv.length() * 4.0, 10.0, 120.0))
			speed = 0.0
			_dash("power_off")
			fallen = fallen or down
			return true
	return false


# ------------------------------------------------------------------ صدمات من غيرك
## الواقفة مجمّدة فما تحس بالتلامس: أي جسم مسرع يدخل فيها يطيّحها ويضرها.
func _watch_parked(delta: float) -> void:
	var box := BoxShape3D.new()
	box.size = Vector3(1.0, 1.0, 2.5)
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = box
	q.transform = bike.global_transform * Transform3D(Basis.IDENTITY, Vector3.UP * 0.7)
	q.exclude = _exclude()
	q.collision_mask = 0xFFFFFFFF
	var seen := {}
	for h in get_tree().root.world_3d.direct_space_state.intersect_shape(q, 8):
		var o := h.collider as Node3D
		if o == null or not _is_vehicle(o):
			continue
		var id := o.get_instance_id()
		var at := o.global_position
		seen[id] = at
		if not _near_at.has(id):
			continue
		var v: Vector3 = (at - (_near_at[id] as Vector3)) / delta
		var spd := v.length()
		if spd < 2.5 or spd > 60.0:
			continue
		fallen = true
		bike.unpark()
		bike.topple()
		bike.linear_velocity = v * 0.6
		bike._report(spd, bike.global_position + Vector3.UP * 0.6, v.normalized(), v, v)
		_near_at.clear()
		return
	_near_at = seen


func _is_vehicle(node: Node) -> bool:
	var n := node
	while n != null:
		if n is MotoBike or n.is_in_group("cars") or n.is_in_group("traffic_cars") or n.is_in_group("police_cars"):
			return true
		n = n.get_parent()
	return false


## سيارة صدمتني وأنا على الدراجة. true = تكفّلت فيها الدراجة.
func rammed(amount: float, impulse: Vector3, car_speed: float) -> bool:
	if state == S.NONE or bike == null or rider == null:
		return false
	if state == S.WALK:   # لسا يمشي لها: يلغي وتكمل صدمة المشاة العادية
		_cancel()
		return false
	if car_speed < HIT_SPEED:
		return true
	var dir := _flat(impulse).normalized()
	_fall_over()
	bike.linear_velocity += dir * car_speed * 0.5
	bike._report(car_speed, bike.global_position + Vector3.UP * 0.6 - dir * 0.3, dir, bike.linear_velocity, dir * car_speed)
	fallen = true
	_dash("power_off")
	_knock(dir * minf(car_speed * 0.6, 8.0) + Vector3.UP, amount)
	return true


## رصاصة من لاعب ثاني على دراجتي.
func net_shot(amount: float, from: int) -> void:
	if bike == null or bike.destroyed:
		return
	bike.last_attacker = from
	bike.health = maxf(0.0, bike.health - clampf(amount, 0.0, MotoBike.MAX_HEALTH))


## [رقم الدراجة, الدم, سجل الصدمات] لما يتغير شي، ومع النبضة للي يدخل متأخر.
func net_hits(force: bool) -> Array:
	if bike == null or damage == null or (damage.hit_log.is_empty() and bike.health >= MotoBike.MAX_HEALTH):
		return []
	var sig: Array = [_serial, bike.health, damage._seq]
	if sig == _hit_sig and not force:
		return []
	_hit_sig = sig
	return [_serial, bike.health, damage.hit_log]


# ------------------------------------------------------------------ الأونلاين
## حالة دراجتي للباقين (تقرأها MotoPuppet). فاضية = ما فيه شي جديد يُرسل.
func net_pack(force: bool) -> Array:
	if bike == null or not is_instance_valid(bike) or not bike.is_inside_tree():
		return []
	var on := state != S.NONE and rider != null
	var honda := not rig.ducati
	var xf := bike.global_transform
	if state == S.NONE and bike.freeze:   # واقفة: ترسل لما تتغير، ومع النبضة (للي يدخل متأخر)
		var sig: Array = [honda, xf.origin.snapped(Vector3.ONE * 0.05), fallen, bike.destroyed, _serial]
		if sig == _net_sig and not force:
			return []
		_net_sig = sig
	else:
		_net_sig = []
	var flags := int(_dash_on())
	flags |= 2 * int(lights.braking)
	flags |= 4 * int(bike.throttle > 0.0)
	flags |= 8 * int(bike.front_brake > 0.0)
	flags |= 16 * int(bike.paddle)
	flags |= 32 * int(fallen)
	flags |= 64 * int(_horn.playing)
	flags |= 128 * int(bike.engine_ok)
	flags |= 256 * int(on and seq is MotoMountSequence and (seq as MotoMountSequence).mirrored)
	flags |= 512 * int(bike.destroyed)
	flags |= _serial << 16
	var go: float = seq.go_at if on and seq is MotoMountSequence else -1.0
	return [NetInterp.clock(), int(state), honda, xf.origin, xf.basis.get_rotation_quaternion(), bike.wheelie, lean,
		bike.steer_angle, bike.front_offset, bike.rear_offset, travelled, _t, go, flags,
		rider.global_position if on else Vector3.ZERO, rider.global_rotation.y if on else 0.0, _walk_at,
		_feet, _tuck, bike.yaw_rate, speed, bike.rpm, bike.gear, int(lights.mode), int(lights.turn), bike.linear_velocity,
		Vector3(bike.slip_f, bike.slip_r, bike.disc_heat), bike.wheels_locked]


# ------------------------------------------------------------------ الحلقة
func _physics_process(delta: float) -> void:
	if bike != null and lights != null and is_instance_valid(lights):
		lights.braking = state == S.RIDE and (bike.front_brake > 0.0 or bike.rear_brake > 0.0)
	if p == null or not is_instance_valid(p):
		p = get_tree().get_first_node_in_group("player") as CharacterPlayer
		if p == null:
			return
	_update_ui()
	if bike == null or bike.destroyed:
		return
	if bike.health <= 0.0:
		_destroy_bike()
		return
	if state == S.NONE and bike.freeze and not bike.crashed:
		_watch_parked(delta)
	if state == S.NONE and bike.crashed:
		fallen = true   # طاحت من انفجار وهي واقفة
	if not _freed.is_empty() and state == S.NONE and not p.is_down() and p.global_position.distance_to(bike.global_position) > 1.6:
		bike.remove_collision_exception_with(p)
		p.remove_collision_exception_with(bike)
		_freed.clear()
	if state == S.NONE:
		if not bike.freeze:   # تركها وهي ماشية: تكمل وتوقف
			travelled += bike.forward_speed * delta
			# الطايحة ما تتثبت إلا وهي منسدحة (أكثر من 65°)، عشان ما تتجمد وهي تطيح
			var down_flat := bike.crashed and bike.touching and bike.global_basis.y.y < 0.42
			if (down_flat or (not bike.crashed and bike.grounded)) and bike.linear_velocity.length() < 0.25 and bike.angular_velocity.length() < 0.4:
				_settle()
		lean = lerpf(lean, 0.0 if bike.crashed else MotoRig.STAND_LEAN, minf(1.0, delta * 4.0))
		rig.set_state(lean, 0.0 if fallen else 1.0, 0.0, MotoRig.KICK_REST, travelled)
		return
	if p.is_dead():
		_cancel()
		return
	if _interrupted():
		return
	match state:
		S.WALK:
			_tick_walk(delta)
		S.MOUNT:
			_tick_mount(delta)
		S.RIDE:
			_tick_ride(delta)
		S.DISMOUNT:
			_tick_dismount(delta)
		S.LIFT:
			_tick_lift(delta)
	if state != S.NONE:
		p.global_position = rider.global_position
		_sync_gauges()
		_sync_eye(delta)


## الشخص الأول: نخفي راس الراكب (فلا يدخل بالشاشة) ونتابع مكان عينه بفضاء الدراجة.
func _sync_eye(delta: float) -> void:
	var head := skel.find_bone("mixamorig_Head")
	if head < 0:
		return
	var fp := state == S.RIDE and _cam_far == CAM_FP
	skel.set_bone_pose_scale(head, Vector3.ONE * (0.001 if fp else 1.0))
	if not fp:
		_eye_set = false
		return
	var at := skel.global_transform * skel.get_bone_global_pose(head).origin
	var local := bike.global_transform.affine_inverse() * at + Vector3(0.0, 0.1, 0.13)
	_eye = _eye.lerp(local, minf(1.0, delta * 14.0)) if _eye_set else local
	_eye_set = true


## نفس كاميرا السيارة: تتبع، تلفها بإصبعك وترجع ورا بعد ~1.8 ث، ما تدخل بالجدران، وتتوسع مع السرعة.
func _process(delta: float) -> void:
	if state == S.NONE or bike == null or p == null or not is_instance_valid(rider):
		return
	var xf := bike.get_global_transform_interpolated()
	var fwd := _flat(xf.basis.z)
	if fwd.length() < 0.2:
		fwd = _flat(p.visual_root.global_basis.z)
	var heading := atan2(-fwd.x, -fwd.z)
	if state == S.RIDE and _cam_far == CAM_FP and _eye_set:
		# الكاميرا مثبتة على عين الراكب: ترفيع وميلان (65% عشان ما تدوّخ)
		var basis := xf.basis * frame.transform.basis * Basis(Vector3.BACK, deg_to_rad(-lean * 0.65))
		p.drive_camera_rig({
			"anchor": xf * _eye, "basis": basis, "heading": heading, "vel_yaw": heading, "speed": absf(speed), "slide": 0.0,
			"arm": 0.0, "pitch": -0.31, "fov": 74.0, "fp": true, "preset": CAM_FP, "exclude": bike.get_rid(), "reset": _cam_new,
			"rumble": smoothstep(26.0, 52.0, absf(speed)), "lines": smoothstep(30.0, 54.0, absf(speed)),
			"look_back": false}, delta)
		# دوران اللاعب بإصبعه يجي من كاميرا اللاعب، والمكان من عين الراكب المستوفاة
		var look := Basis.from_euler(Vector3(p._pitch, wrapf(p._camera_yaw - heading, -PI, PI), 0.0))
		_fp_cam.global_transform = Transform3D(basis.orthonormalized() * Basis(Vector3.UP, PI) * look, xf * _eye)
		_fp_cam.fov = p.camera.fov
		_fp_cam.cull_mask = p.camera.cull_mask
		_fp_cam.far = p.camera.far
		_fp_cam.attributes = p.camera.attributes
		if not _fp_cam.current:
			_fp_cam.make_current()
		_cam_new = false
		return
	var v := bike.linear_velocity
	var riding := state == S.RIDE
	var spd := absf(speed) if riding else 0.0
	var vel_yaw := atan2(-v.x, -v.z) if riding and speed > 2.0 else heading
	var focus := xf.origin
	if not riding:
		focus = focus.lerp(rider.global_position, 0.5)
	focus += Vector3.UP * 1.25
	_cam_blend = move_toward(_cam_blend, 1.0, delta * 1.4)
	var arm := 3.6 + float(_cam_far % CAM_FP) * 1.5
	if _cam_new:   # يبدأ من زاوية وبعد كاميرا اللاعب ثم ينزلق خلف الدراجة
		heading = p._camera_yaw
		vel_yaw = heading
		arm = p.spring_arm.spring_length
	var steer := bike.steer if riding else 0.0
	_end_fp_cam()
	p.drive_camera_rig({
		"anchor": _cam_start.lerp(focus, smoothstep(0.0, 1.0, _cam_blend)),
		"heading": heading, "vel_yaw": vel_yaw, "speed": spd, "slide": 0.0,
		"arm": arm, "pitch": -0.17, "fov": 68.0, "fp": false, "preset": mini(_cam_far, CAM_FP - 1),
		"exclude": bike.get_rid(), "reset": false,
		"roll": deg_to_rad(lean) * 0.18 if riding else 0.0,
		"lead": steer * 0.22 * smoothstep(3.0, 20.0, spd),
		"rumble": smoothstep(26.0, 52.0, spd),
		"lines": smoothstep(30.0, 54.0, spd),
		"look_back": _held("c_back", KEY_C)}, delta)
	_cam_new = false


func _end_fp_cam() -> void:
	if _fp_cam.current and p != null and is_instance_valid(p):
		p.camera.make_current()


## العدادات: السرعة، الدوران، القير، الستاند، وأعطال المحرك.
func _sync_gauges() -> void:
	var d: Node = rig.model.get_node_or_null("Dashboard")
	if d == null:
		return
	var kmh := 0.0
	var rpm := 0.0
	var gear := 0
	if state == S.RIDE:
		kmh = absf(bike.forward_speed) * 3.6
		rpm = bike.rpm
		gear = bike.gear
	elif state == S.MOUNT:   # التفويل أثناء التشغيل يطلع على العداد
		rpm = maxf(MotoBike.IDLE_RPM, float(seq._sample("needle", seq.timeline(_t))) * MotoBike.REDLINE_RPM)
	elif state == S.DISMOUNT:
		rpm = MotoBike.IDLE_RPM
	d.call("set_readings", kmh, rpm, gear)
	d.set("side_stand", state != S.RIDE)
	d.set("engine_running", bike.engine_ok)
	d.set("engine_fault", bike.health < 160.0)
	d.set("traction_active", bike.wheelie > 0.05)
	var t := _tc()
	if t != null and state == S.RIDE:
		t.set_bike_gear(gear)
