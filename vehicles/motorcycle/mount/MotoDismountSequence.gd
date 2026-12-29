class_name MotoDismountSequence
extends MotoMountSequence
## النزول من الدراجة: فرملة، نيوترال، القدمين، طفي المحرك، الستاند، ميلان، رفع الرجل، ثم يمشي.
## نفس قاعدة الركوب: دالة في الزمن فقط. كل الأهداف بفضاء الدراجة (وهي واقفة عند الصفر) وتتحوّل لفضاء الراكب.

const END := 13.5
const DIS_RATE := 3.0         # سرعة أنميشن النزول
const DIS_SWING_RATE := 2.4   # رفع الرجل أهدى شوي عشان ما يبان مستعجل
const SWING0 := 6.7          # بداية رفع الرجل اليمنى
const SWING1 := 8.4
const TURN0 := 10.1          # يلف ويبتعد
const AWAY := 10.8           # بداية المشي
const ENGINE_OFF := 3.45

const DIS_PHASES := [[0.0, "الفرملة"], [0.75, "نيوترال"], [1.3, "إنزال القدمين"], [3.1, "طفي المحرك"], [3.7, "إنزال الستاند"],
	[4.7, "ميلان على الستاند"], [5.9, "نظرة للخلف"], [6.7, "رفع الرجل"], [8.4, "الوقوف"], [10.1, "يلف ويمشي"]]


static func dis_rate_at(t: float) -> float:
	return lerpf(DIS_RATE, DIS_SWING_RATE, smoothstep(6.0, 6.7, t))


func _build_keys() -> void:
	var v := func(x: float, y: float, z: float) -> Vector3: return Vector3(x, y, z)
	_k("travel", [-0.5, -4.6, 0.0, -3.2, 0.5, -1.9, 1.0, -0.95, 1.5, -0.33, 1.9, -0.08, 2.35, 0.0])
	_k("lean", [0, 0.0, 3.8, 0.0, 4.25, -1.0, 4.65, -0.8, 5.05, 2.0, 5.5, 7.7, 5.75, 6.7, 6.05, 7.0])
	_k("stand", [0, 0.0, 4.2, 0.0, 4.4, 0.75, 4.6, 1.0])
	_k("load", [0, 1.0, 6.5, 1.0, 7.3, 0.4, 8.4, 0.1, 8.9, 0.0])
	_k("hips", [0, v.call(0, 0.84, -0.27), 1.2, v.call(0.02, 0.845, -0.26), 1.9, v.call(0.07, 0.835, -0.25), 2.5, v.call(0.05, 0.835, -0.26),
		3.0, v.call(0.0, 0.838, -0.265), 3.7, v.call(-0.04, 0.84, -0.265), 4.3, v.call(-0.07, 0.85, -0.26), 4.9, v.call(-0.02, 0.845, -0.26),
		5.5, v.call(0.07, 0.83, -0.265), 6.0, v.call(0.06, 0.83, -0.265), 6.45, v.call(0.08, 0.91, -0.23), 6.85, v.call(0.11, 0.955, -0.21),
		7.27, v.call(0.23, 0.99, -0.21), 7.68, v.call(0.35, 0.95, -0.21), 8.19, v.call(0.48, 0.94, -0.18), 8.76, v.call(0.49, 0.905, -0.23),
		9.45, v.call(0.56, 0.945, -0.27), 10.0, v.call(0.565, 0.945, -0.27)])
	_k("pelvis", [0, v.call(-6, 0, 0), 5.9, v.call(-5, 0, 0), 6.45, v.call(10, 0, 0), 6.85, v.call(21, -3, -4), 7.27, v.call(30, 4, -9),
		7.68, v.call(34, 10, -12), 8.19, v.call(29, 6, -7), 8.76, v.call(18, -5, 0), 9.45, v.call(2, -2, 0), 10.0, v.call(0, 0, 0)])
	_k("chest", [0, v.call(17, 0, 0), 1.4, v.call(15, 0, 0), 2.5, v.call(13, 0, 0), 3.0, v.call(8, 0, 0), 3.45, v.call(14, -4, 0), 3.9, v.call(19, -8, 3), 4.3, v.call(19, -8, 3),
		4.9, v.call(17, -4, 2), 5.25, v.call(23, -9, 0), 5.6, v.call(22, -9, 0), 6.1, v.call(10, -14, 0), 6.45, v.call(19, -6, 0), 6.85, v.call(19, 0, 0), 7.68, v.call(17, -4, -4),
		8.19, v.call(20, 0, -3), 8.76, v.call(15, -5, 0), 9.45, v.call(3, 0, 0), 9.8, v.call(5, -8, 0), 10.3, v.call(2, 6, 0), 11.0, v.call(3, 0, 0)])
	_k("head", [0, v.call(0, 0, 0), 0.8, v.call(3, 0, 0), 1.6, v.call(16, 14, 0), 2.2, v.call(4, 0, 0), 2.7, v.call(10, -20, 0), 3.0, v.call(6, 0, 0),
		3.35, v.call(34, -28, 0), 3.65, v.call(12, 0, 0), 4.05, v.call(36, 34, 0), 4.6, v.call(36, 36, 0), 5.3, v.call(18, 16, 0), 5.8, v.call(4, -10, 0),
		6.2, v.call(8, -72, 0), 6.55, v.call(20, -30, 0), 6.9, v.call(30, -20, 0), 7.68, v.call(28, -24, 0), 8.4, v.call(30, -10, 0), 9.0, v.call(14, -10, 0),
		9.5, v.call(20, -40, 0), 9.95, v.call(20, -42, 0), 10.4, v.call(2, 18, 0), 11.2, v.call(0, 0, 0)])
	# ---- اليدين
	_k("lh", [0, "grip_l", 8.95, "grip_l", 9.15, "grip_l+", 9.55, v.call(0.72, 0.94, -0.02), 9.95, v.call(0.83, 0.80, -0.22)])
	_k("lhf", [0, "gf_l", 9.0, "gf_l", 9.5, v.call(-0.3, -0.5, 0.8), 9.95, v.call(0.05, -1, 0.1)])
	_k("lhp", [0, "gp_l", 9.0, "gp_l", 9.5, v.call(-0.4, -0.9, 0), 9.95, v.call(-1, 0, 0)])
	_k("lc", [0, 0.95, 9.0, 0.95, 9.4, 0.12, 9.95, 0.18])
	_k("lep", [0, v.call(0.8, -0.7, -0.2), 8.95, v.call(0.9, -0.4, -0.5), 9.95, v.call(0.3, 0, -1)])
	_k("rh", [0, "grip_r", 5.95, "grip_r", 6.2, "grip_r+", 6.55, "tank", 8.25, "tank", 8.75, v.call(0.24, 1.06, -0.04), 9.4, v.call(0.29, 0.80, -0.22)])
	_k("rhf", [0, "gf_r", 6.0, "gf_r", 6.55, v.call(-0.75, -0.15, 0.65), 8.3, v.call(-0.75, -0.15, 0.65), 9.4, v.call(-0.05, -1, 0.1)])
	_k("rhp", [0, "gp_r", 6.0, "gp_r", 6.55, v.call(0, -1, 0), 8.3, v.call(0, -1, 0), 9.4, v.call(1, 0, 0)])
	_k("rc", [0, 0.95, 5.95, 0.95, 6.3, 0.18, 9.4, 0.18])
	_k("rep", [0, v.call(-0.8, -0.7, -0.2), 6.0, v.call(-0.8, -0.7, -0.2), 6.55, v.call(-0.6, 0.1, -0.8), 9.4, v.call(-0.3, 0, -1)])
	# ---- القدم اليسرى: دعاسة، نيوترال، أرض، ستاند، أرض
	_k("lf", [0, "peg_l", 0.55, "peg_l", 0.75, "shift_down", 0.98, "shift_up", 1.15, "shift_up", 1.45, v.call(0.45, 0.30, 0.10), 1.85, v.call(0.46, 0.105, 0.04),
		3.65, v.call(0.46, 0.105, 0.04), 3.95, v.call(0.36, 0.18, -0.10), 4.2, v.call(0.34, 0.125, 0.04), 4.45, v.call(0.40, 0.17, 0.09),
		4.85, v.call(0.46, 0.105, 0.04), 5.55, v.call(0.46, 0.105, 0.04), 5.75, v.call(0.49, 0.17, -0.08), 5.98, v.call(0.50, 0.105, -0.20),
		9.15, v.call(0.50, 0.105, -0.20), 9.35, v.call(0.59, 0.17, -0.24), 9.6, v.call(0.66, 0.105, -0.27), 10.15, v.call(0.66, 0.105, -0.27),
		10.35, v.call(0.74, 0.18, -0.33), 10.6, v.call(0.76, 0.105, -0.37)])
	_k("lfr", [0, v.call(-8, 6, 0), 0.75, v.call(8, 2, 0), 0.98, v.call(-12, 2, 0), 1.85, v.call(0, 14, 0), 3.65, v.call(0, 14, 0), 3.95, v.call(14, 2, 0),
		4.2, v.call(16, -14, 0), 4.45, v.call(-10, -6, 0), 4.85, v.call(0, 14, 0), 5.98, v.call(0, 8, 0), 9.6, v.call(0, -4, 0), 10.15, v.call(0, -4, 0), 10.6, v.call(0, 92, 0)])
	_k("lkp", [0, v.call(0.45, 0.5, 0.8), 1.85, v.call(0.35, 0.3, 1), 5.9, v.call(0.35, 0.3, 1), 6.7, v.call(0.05, 0, 1), 10.15, v.call(0.1, 0, 1), 10.6, v.call(1, 0, -0.07)])
	# ---- القدم اليمنى: دعاسة، أرض، رفع فوق الدراجة، أرض
	_k("rf", [0, "peg_r", 2.35, "peg_r", 2.65, v.call(-0.45, 0.30, 0.08), 3.0, v.call(-0.47, 0.105, 0.03), 6.1, v.call(-0.47, 0.105, 0.03),
		6.35, v.call(-0.50, 0.17, -0.07), 6.6, v.call(-0.46, 0.105, -0.17), SWING0, v.call(-0.46, 0.105, -0.17), SWING1, v.call(0.34, 0.105, -0.32),
		8.8, v.call(0.34, 0.105, -0.32), 9.0, v.call(0.41, 0.17, -0.30), 9.2, v.call(0.47, 0.105, -0.27), 10.55, v.call(0.47, 0.105, -0.27),
		10.75, v.call(0.58, 0.20, -0.21), 11.0, v.call(0.68, 0.105, -0.17)])
	_k("rfr", [0, v.call(-8, -6, 0), 2.35, v.call(-8, -6, 0), 3.0, v.call(0, -14, 0), 6.6, v.call(0, -14, 0), 7.0, v.call(14, -20, 0), 7.4, v.call(30, -28, 0),
		7.75, v.call(42, -22, 0), 8.1, v.call(34, -8, 0), 8.45, v.call(0, -2, 0), 9.2, v.call(0, 4, 0), 10.55, v.call(0, 4, 0), 11.0, v.call(0, 86, 0)])
	_k("rkp", [0, v.call(-0.45, 0.5, 0.8), 3.0, v.call(-0.35, 0.3, 1), 6.6, v.call(-0.4, 0.2, 1), 8.45, v.call(-0.1, 0, 1), 10.55, v.call(-0.05, 0, 1), 11.0, v.call(1, 0, 0.07)])


func _simulate() -> void:
	var n := int(END * SIM_HZ) + 2
	_sag.resize(n)
	_sway.resize(n)
	var dt := 1.0 / SIM_HZ
	var x := float(_sample("load", 0.0)) * 0.032
	var vx := 0.0
	var a := 0.0
	var va := 0.0
	var prev_speed := (float(_sample("travel", 0.05)) - float(_sample("travel", 0.0))) / 0.05
	for i in n:
		var t := i * dt
		var target := float(_sample("load", t)) * 0.032
		var speed := (float(_sample("travel", t + 0.05)) - float(_sample("travel", t))) / 0.05
		var acc := (speed - prev_speed) / dt
		prev_speed = speed
		# المساعدات: تتبع الوزن، وتغوص مع الفرملة
		target += clampf(-acc * 0.004, 0.0, 0.014)
		vx += ((target - x) * 267.0 - vx * 14.0) * dt
		if absf(t - 0.98) < dt * 0.6: vx += 0.04      # طقة النيوترال
		if absf(t - 5.52) < dt * 0.6: vx += 0.09      # استقرارها على الستاند
		x += vx * dt
		_sag[i] = x
		va += ((-acc * 1.7 - a) * 60.0 - va * 9.0) * dt
		a += va * dt
		_sway[i] = a


func length() -> float:
	return END


func timeline(t: float) -> float:
	return t


func press_throttle(_t: float) -> bool:
	return false


## المشي مبتعدًا (w = زمن المشي). يستعمله أيضًا _walk_pose لحساب طور الخطوة.
func _walk_root(w: float) -> Transform3D:
	var s := 1.6 * w * w / 1.4 if w < 0.7 else 1.6 * (w - 0.35)
	return Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(0.68 + s, 0.0, -0.27))


func apply(t: float) -> void:
	t = clampf(t, 0.0, END)
	var travel := float(_sample("travel", t))
	var engine := 1.0 if t < ENGINE_OFF else 0.0
	var shake := 1.0 - smoothstep(ENGINE_OFF, ENGINE_OFF + 0.25, t)
	rig.position = Vector3(0, 0, travel)
	rig.set_state(_sample("lean", t), _sample("stand", t), _table(_sag, t), MotoRig.KICK_REST, travel, 0.0,
		engine, 0.0, shake, t, engine)
	if rig._neutral:
		rig._neutral.visible = t >= 0.98 and engine > 0.0

	var walk_w := smoothstep(AWAY, AWAY + WALK_BLEND, t)
	var yaw := PI * 0.5 * smoothstep(TURN0, AWAY + 0.15, t)
	var center := Vector3(0.565, 0.0, -0.27).lerp(Vector3(0.68, 0.0, -0.27), smoothstep(TURN0, AWAY, t))
	var root := Transform3D(Basis(Vector3.UP, yaw), center)
	if t > AWAY:
		root = _walk_root(t - AWAY)
		root.basis = Basis(Vector3.UP, yaw)
	if skin_fix:
		skin_fix.weight = 1.0 - walk_w
	var from: Array = []
	if walk_w > 0.0:
		from = _walk_pose(t - AWAY)
	rider.transform = Transform3D(root.basis, root.origin + Vector3(0, 0, travel))
	if walk_w >= 1.0:
		return        # وضعية walk.fbx وحدها (مضبوطة داخل _walk_pose)
	_dismount_pose(t, travel, root, yaw)
	if walk_w > 0.0:
		var sk := pose.sk
		for b in sk.get_bone_count():
			sk.set_bone_pose_rotation(b, sk.get_bone_pose_rotation(b).slerp(from[0][b], walk_w))
		var hips := sk.find_bone("mixamorig_Hips")
		sk.set_bone_pose_position(hips, sk.get_bone_pose_position(hips).lerp(from[1], walk_w))


func _dismount_pose(t: float, travel: float, root: Transform3D, yaw: float) -> void:
	var p := {}
	for ch in ["hips", "pelvis", "chest", "head", "lh", "lhf", "lhp", "lc", "lep", "rh", "rhf", "rhp", "rc", "rep",
			"lf", "lfr", "lkp", "rf", "rfr", "rkp"]:
		p[ch] = _sample(ch, t)
	var sway := _table(_sway, t)
	var breath := sin(t * 1.9)
	p.chest += Vector3(breath * 0.9 + sway, 0, 0)
	p.head += Vector3(sin(t * 1.3) * 0.8 - sway * 0.6, sin(t * 0.83) * 1.2, 0)
	p.hips += Vector3(0, -_table(_sag, t) * 0.8 * (1.0 - smoothstep(6.5, 7.4, t)), 0)
	if rig.ducati:
		var off := Vector3(0.0, 0.0, -0.10) * (1.0 - smoothstep(6.3, 8.9, t))
		p.hips += off
		p.lf += off * 0.5
		p.rf += off * 0.5
	if t > SWING0 and t < SWING1:
		_swing_off(t, p)
	# القدم اللي لمست الأرض قبل ما توقف الدراجة تبقى مكانها بالعالم
	p.lf.z -= travel * smoothstep(1.55, 1.85, t)
	_ground_feet(p, 0.0)
	# التحويل لفضاء الراكب
	var inv := root.affine_inverse()
	var rot := inv.basis
	for ch in ["hips", "lf", "rf", "lh", "rh"]:
		p[ch] = inv * (p[ch] as Vector3)
	for ch in ["lkp", "rkp", "lep", "rep", "lhf", "lhp", "rhf", "rhp"]:
		p[ch] = rot * (p[ch] as Vector3)
	p.lfr.y -= rad_to_deg(yaw)
	p.rfr.y -= rad_to_deg(yaw)
	# بعد ترك الدراجة: اليدين والمرفقين تتبع الجسم وهو يلف
	var free := smoothstep(9.95, 10.25, t)
	if free > 0.0:
		for side in [["l", 1.0], ["r", -1.0]]:
			var k: String = side[0]
			var sx: float = side[1]
			p[k + "h"] = (p[k + "h"] as Vector3).lerp(Vector3(sx * 0.27, 0.80, 0.04), free)
			p[k + "hf"] = (p[k + "hf"] as Vector3).lerp(Vector3(sx * 0.05, -1, 0.1), free)
			p[k + "hp"] = (p[k + "hp"] as Vector3).lerp(Vector3(-sx, 0, 0), free)
			p[k + "ep"] = (p[k + "ep"] as Vector3).lerp(Vector3(sx * 0.3, 0, -1), free)
	pose.apply(p)


## رفع الرجل: نفس زوايا الركوب بالعكس (قدام ← فوق الذيل ← ورا)، لأنها مجرّبة بدون دخول في الدراجة.
func _swing_off(t: float, p: Dictionary) -> void:
	var l1 := pose.rest_pos("RightUpLeg").distance_to(pose.rest_pos("RightLeg"))
	var l2 := pose.rest_pos("RightLeg").distance_to(pose.rest_pos("RightFoot"))
	var keys: Array = [_leg_end(SWING0, l1, l2), LEG[2], LEG[1], LEG[0], _leg_end(SWING1, l1, l2)]
	var knots := [0.0, 0.24, 0.48, 0.72, 1.0]
	var u := (t - SWING0) / (SWING1 - SWING0)
	u = lerpf(u, smoothstep(0.0, 1.0, u), 0.6)
	var i := 0
	while i < 3 and u > knots[i + 1]:
		i += 1
	var h: float = knots[i + 1] - knots[i]
	var w: float = (u - knots[i]) / h
	var i0 := maxi(i - 1, 0)
	var i3 := mini(i + 2, 4)
	var dirs: Array = []
	for j in 2:
		var v := Vector3.ZERO
		for a in 3:
			v[a] = _hermite(keys[i0][j][a], keys[i][j][a], keys[i + 1][j][a], keys[i3][j][a],
				knots[i] - knots[i0], h, knots[i3] - knots[i + 1], w)
		dirs.append(v.normalized())
	var hip := _hip_joint(p.hips, p.pelvis)
	var thigh: Vector3 = dirs[0]
	var ankle: Vector3 = hip + thigh * l1 + (dirs[1] as Vector3) * l2
	ankle.y = maxf(ankle.y, 0.105)
	p.rf = ankle
	var line := (ankle - hip).normalized()
	p.rkp = thigh - line * thigh.dot(line)
