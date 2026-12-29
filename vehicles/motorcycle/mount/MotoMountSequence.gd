class_name MotoMountSequence
extends RefCounted
## تسلسل ركوب الدراجة وتشغيلها والانطلاق. دالة في الزمن فقط: apply(t) تعطي نفس النتيجة على كل جهاز
## (مهم للأونلاين: يكفي إرسال لحظة البداية). النوابض (المساعدات والجذع) محسوبة مسبقاً بخطوة ثابتة.

const DURATION := 21.5
const WALK_END := 2.7        # نهاية المشي
const WALK_BLEND := 0.55
const WALK_SPEED := 1.75   # سرعة قدم الارتكاز في walk.fbx (مقاسة)
const SIM_HZ := 120.0
const RATE := 2.1          # سرعة أنميشن الركوب
const LAUNCH_RATE := 1.6   # الكلتش والانطلاق
const BLEND := 0.35        # مزج الوضعية عند القفز بين المقاطع (بزمن التسلسل)
const SEATED_FROM := 6.95  # من هنا يقبل البنزين
## رفع الرجل اليمنى بزوايا المفاصل: [اتجاه الفخذ، اتجاه الساق] ترجع ورا، تعدي فوق الذيل، ثم تنزل قدام.
const SWING_T0 := 4.55
const SWING_T1 := 6.2
const LEG_U := [0.0, 0.28, 0.52, 0.76, 1.0]
static var LEG := [
	[Vector3(0.23, -0.38, -0.89), Vector3(-0.12, 0.24, -0.96)],
	[Vector3(-0.50, 0.09, -0.86), Vector3(-0.18, 0.63, -0.76)],
	[Vector3(-1.00, -0.06, -0.04), Vector3(-0.14, -0.41, -0.90)]]


## محطات للعرض والمزامنة
const PHASES := [[0.0, "التقدم للدراجة"], [2.7, "الوقوف جنبها"], [3.5, "مسك المقود"], [4.5, "رفع الرجل فوقها"],
	[6.4, "الجلوس"], [7.3, "تعديلها ورفع الستاند"], [9.4, "جلسة قصيرة"], [11.0, "تجهيز الكيك"], [12.2, "الدعسة الأولى"],
	[13.3, "الدعسة الثانية واشتغال المحرك"], [14.3, "الرجوع للكرسي"], [15.4, "تفويل"], [16.8, "الكلتش والقير"], [18.3, "الانطلاق"]]

var rig: MotoRig
var rider: Node3D
var pose: RiderPose
var walk: Animation
var skin_fix: RiderSkinFix          # اختياري: فقط مع السكنات ذات الهيكل الأصلي
var _keys := {}                  # channel -> [times, values]
var _sag := PackedFloat32Array()
var _sway := PackedFloat32Array()
var _walk_tracks: Array = []     # [track, bone, type]
var mirrored := false            # ركوب من جهة اليمين (يرفع الرجل اليسار)
var _flip := false
var go_at := -1.0                # لحظة ضغط البنزين (للأونلاين: ترسل مع لحظة البداية)
var ground: Callable             # اختياري: ارتفاع الأرض تحت نقطة (للأرض غير المستوية)


func _init(moto: MotoRig, rider_root: Node3D, skeleton: Skeleton3D, walk_anim: Animation) -> void:
	rig = moto
	rider = rider_root
	pose = RiderPose.new(skeleton)
	walk = walk_anim
	for i in walk.get_track_count():
		var path := walk.track_get_path(i)
		if path.get_subname_count() == 0:
			continue
		var bone := skeleton.find_bone(path.get_subname(0))
		var type := walk.track_get_type(i)
		if bone >= 0 and (type == Animation.TYPE_ROTATION_3D or type == Animation.TYPE_POSITION_3D):
			_walk_tracks.append([i, bone, type])
	_build_keys()
	_simulate()


static func rate_at(tl: float) -> float:
	return lerpf(RATE, LAUNCH_RATE, smoothstep(16.5, 17.2, tl))


static func _mx(v: Vector3) -> Vector3:
	return Vector3(-v.x, v.y, v.z)


## نقطة على الدراجة. وقت العكس نحسب النقطة المقابلة (مع ميلان الستاند) ثم تنعكس مع الوضعية كلها.
func _pt(at: Vector3, sprung := true) -> Vector3:
	return _mx(rig.point(_mx(at), sprung)) if _flip else rig.point(at, sprung)


## يعكس الوضعية يمين/يسار.
static func _mirror(p: Dictionary) -> Dictionary:
	var out := {}
	for ch: String in p:
		var src := ch
		if ch.length() <= 3 and (ch.begins_with("l") or ch.begins_with("r")):
			src = ("r" if ch.begins_with("l") else "l") + ch.substr(1)
		var v: Variant = p[src]
		if v is Vector3:
			if ch in ["pelvis", "chest", "head", "lfr", "rfr"]:
				v = Vector3(v.x, -v.y, -v.z)
			else:
				v = _mx(v)
		out[ch] = v
	return out


# ---------------------------------------------------------------- المسارات
func _k(ch: String, data: Array) -> void:
	var times := PackedFloat32Array()
	var vals: Array = []
	for i in range(0, data.size(), 2):
		times.append(data[i])
		vals.append(data[i + 1])
	_keys[ch] = [times, vals]


func _build_keys() -> void:
	var v := func(x: float, y: float, z: float) -> Vector3: return Vector3(x, y, z)
	# ---- الأرقام العامة
	_k("lean", [0, 7.0, 7.2, 7.0, 7.9, 3.0, 8.4, -0.8, 8.8, 0.0, 18.3, 0.0, 19.2, 1.2, 20.3, -0.8, 21.5, 0.0])
	_k("stand", [0, 1.0, 8.55, 1.0, 8.75, 0.75, 9.0, 0.0])
	_k("fold", [0, 0.0, 11.2, 0.0, 11.5, 1.0, 14.6, 1.0, 14.95, 0.0])
	_k("kick", [0, -10.0, 12.45, -10.0, 12.58, 8.0, 12.82, 108.0, 12.95, 108.0, 13.2, -10.0, 13.6, -10.0, 13.7, 10.0, 13.9, 108.0, 14.05, 108.0, 14.4, -10.0])
	_k("engine", [0, 0.0, 13.86, 0.0, 13.9, 1.0])
	_k("shake", [0, 0.0, 12.65, 0.0, 12.75, 0.8, 13.1, 0.0, 13.8, 0.0, 13.95, 2.4, 14.5, 1.0, 15.6, 1.0, 15.85, 2.0, 16.1, 1.1, 16.35, 2.2, 16.7, 1.0, 18.3, 1.0, 19.0, 1.7, 21.5, 1.6])
	_k("smoke", [0, 0.0, 12.7, 0.0, 12.75, 1.0, 13.0, 0.0, 13.9, 0.0, 13.95, 1.0])
	_k("needle", [0, 0.0, 13.85, 0.0, 14.05, 0.55, 14.6, 0.2, 15.6, 0.2, 15.85, 0.72, 16.1, 0.25, 16.35, 0.82, 16.75, 0.22, 17.9, 0.25, 18.9, 0.55, 19.7, 0.75, 19.85, 0.4, 21.5, 0.7])
	_k("travel", [0, 0.0, 18.2, 0.0, 18.7, 0.18, 19.3, 0.95, 20.0, 2.5, 20.7, 4.6, 21.5, 7.6])
	# وزن الراكب على المساعدات (0..1)
	_k("load", [0, 0.0, 4.2, 0.0, 4.8, 0.12, 6.2, 0.35, 6.95, 1.0, 11.5, 1.0, 12.0, 0.45, 12.4, 0.3, 12.8, 0.9, 13.3, 0.4, 13.55, 0.25, 13.9, 0.95, 14.6, 0.7, 15.0, 1.0])
	# ---- الحوض والجذع والرأس
	_k("hips", [2.7, v.call(0.56, 0.945, -0.27), 3.5, v.call(0.54, 0.93, -0.25), 4.2, v.call(0.47, 0.90, -0.23), 4.75, v.call(0.48, 0.94, -0.18),
		5.25, v.call(0.34, 0.95, -0.21), 5.65, v.call(0.22, 0.99, -0.21), 6.05, v.call(0.08, 0.95, -0.21), 6.45, v.call(0.02, 0.925, -0.23),
		6.95, v.call(0.0, 0.825, -0.27), 7.25, v.call(0.01, 0.842, -0.265), 8.0, v.call(-0.04, 0.85, -0.26), 8.7, v.call(-0.06, 0.85, -0.26),
		9.4, v.call(0.0, 0.84, -0.265), 10.2, v.call(0.0, 0.834, -0.285), 11.0, v.call(0.0, 0.84, -0.265),
		11.6, v.call(0.06, 0.90, -0.22), 12.15, v.call(0.10, 0.93, -0.17), 12.45, v.call(0.10, 0.955, -0.16), 12.82, v.call(0.02, 0.915, -0.18),
		13.25, v.call(0.09, 0.925, -0.17), 13.55, v.call(0.11, 0.965, -0.155), 13.9, v.call(0.0, 0.895, -0.19), 14.25, v.call(0.02, 0.93, -0.19),
		14.9, v.call(0.0, 0.83, -0.265), 15.3, v.call(0.0, 0.84, -0.265), 17.0, v.call(0.01, 0.84, -0.265), 18.3, v.call(0.0, 0.84, -0.265),
		19.2, v.call(0.0, 0.835, -0.28), 21.5, v.call(0.0, 0.838, -0.27)])
	_k("pelvis", [2.7, v.call(0, 0, 0), 3.5, v.call(7, -8, 0), 4.2, v.call(20, -6, 0), 4.75, v.call(29, 6, -7), 5.25, v.call(34, 10, -12),
		5.65, v.call(30, 4, -9), 6.05, v.call(20, -3, -4), 6.45, v.call(10, 0, 0), 6.95, v.call(-6, 0, 0), 11.0, v.call(-6, 0, 0),
		12.15, v.call(10, -8, 3), 12.45, v.call(12, -10, 4), 12.82, v.call(4, -6, -5), 13.25, v.call(10, -8, 2), 13.55, v.call(16, -10, 5),
		13.9, v.call(5, -6, -7), 14.3, v.call(6, -3, 0), 14.9, v.call(-6, 0, 0), 18.3, v.call(-5, 0, 0), 19.3, v.call(-3, 0, 0)])
	_k("chest", [2.7, v.call(2, 0, 0), 3.5, v.call(10, -14, 0), 4.2, v.call(17, -6, 0), 4.75, v.call(20, 0, -3), 5.25, v.call(16, -4, -5),
		5.65, v.call(16, -3, -3), 6.05, v.call(18, 0, 0), 6.45, v.call(17, 0, 0), 6.95, v.call(20, 0, 0), 7.3, v.call(22, 0, 0),
		8.0, v.call(18, 0, 3), 8.7, v.call(16, 4, 4), 9.4, v.call(12, 0, 0), 10.0, v.call(1, 6, 0), 10.6, v.call(1, -6, 0), 11.2, v.call(12, 0, 0),
		12.15, v.call(17, -4, 0), 12.45, v.call(13, -6, 0), 12.82, v.call(27, -4, 0), 13.25, v.call(16, -5, 0), 13.55, v.call(10, -7, 0),
		13.9, v.call(32, -3, -2), 14.4, v.call(20, 0, 0), 14.9, v.call(18, 0, 0), 15.3, v.call(15, 0, 0), 16.3, v.call(17, -2, 0),
		17.0, v.call(18, 0, 0), 17.6, v.call(17, 16, 0), 17.95, v.call(17, 14, 0), 18.3, v.call(20, 0, 0), 19.3, v.call(22, 0, 0), 21.5, v.call(19, 0, 0)])
	_k("head", [2.7, v.call(12, -28, 0), 3.5, v.call(28, -40, 0), 4.2, v.call(24, -20, 0), 4.75, v.call(22, 22, 0), 5.3, v.call(30, -20, 0),
		6.05, v.call(18, -8, 0), 6.95, v.call(6, 0, 0), 7.6, v.call(22, 0, 0), 8.5, v.call(34, 38, 0), 9.0, v.call(20, 14, 0),
		9.5, v.call(2, 0, 0), 10.0, v.call(0, 38, 0), 10.65, v.call(-2, -34, 0), 11.15, v.call(8, -6, 0), 11.45, v.call(42, -30, 0),
		12.15, v.call(36, -24, 0), 12.45, v.call(8, -4, 0), 12.82, v.call(26, -8, 0), 13.25, v.call(34, -22, 0), 13.55, v.call(2, 0, 0),
		13.9, v.call(24, -6, 0), 14.3, v.call(10, -10, 0), 15.0, v.call(6, 0, 0), 15.5, v.call(20, -14, 0), 16.2, v.call(4, 0, 0),
		17.0, v.call(24, 20, 0), 17.55, v.call(5, 74, 0), 17.95, v.call(4, 68, 0), 18.35, v.call(0, 0, 0), 21.5, v.call(2, 0, 0)])
	# ---- اليد اليسرى
	var hang_l: Vector3 = v.call(0.83, 0.80, -0.22)
	var hang_r: Vector3 = v.call(0.29, 0.80, -0.22)
	_k("lh", [2.7, hang_l, 3.1, v.call(0.72, 0.94, 0.0), 3.55, "grip_l+", 3.85, "grip_l", 11.5, "grip_l", 21.5, "grip_l"])
	_k("lhf", [2.7, v.call(0.05, -1, 0.1), 3.1, v.call(-0.3, -0.5, 0.8), 3.7, "gf_l", 11.4, "gf_l"])
	_k("lhp", [2.7, v.call(-1, 0, 0), 3.1, v.call(-0.4, -0.9, 0), 3.7, "gp_l", 11.4, "gp_l"])
	_k("lc", [2.7, 0.18, 3.55, 0.1, 3.95, 0.95, 16.9, 0.95, 17.15, 0.55, 17.9, 0.58, 18.7, 0.95])
	_k("lep", [2.7, v.call(0.3, 0, -1), 3.8, v.call(0.9, -0.4, -0.5), 6.9, v.call(0.8, -0.7, -0.2), 21.5, v.call(0.8, -0.7, -0.2)])
	# ---- اليد اليمنى
	_k("rh", [2.7, hang_r, 3.4, v.call(0.24, 1.04, -0.02), 3.95, "tank", 4.5, "tank", 5.5, "tank", 6.1, v.call(-0.20, 1.13, 0.20), 6.5, "grip_r",
		11.5, "grip_r", 21.5, "grip_r"])
	_k("rhf", [2.7, v.call(-0.05, -1, 0.1), 3.95, v.call(-0.75, -0.15, 0.65), 5.5, v.call(-0.75, -0.15, 0.65), 6.5, "gf_r", 11.4, "gf_r"])
	_k("rhp", [2.7, v.call(1, 0, 0), 3.95, v.call(0, -1, 0), 5.5, v.call(0, -1, 0), 6.5, "gp_r", 11.4, "gp_r"])
	_k("rc", [2.7, 0.18, 3.9, 0.12, 5.5, 0.18, 6.15, 0.2, 6.55, 0.95])
	_k("rep", [2.7, v.call(-0.3, 0, -1), 3.95, v.call(-0.6, 0.1, -0.8), 6.5, v.call(-0.8, -0.7, -0.2), 21.5, v.call(-0.8, -0.7, -0.2)])
	_k("throttle", [0, 0.0, 15.55, 0.0, 15.82, 34.0, 16.05, 2.0, 16.3, 42.0, 16.68, 0.0, 18.05, 3.0, 18.9, 22.0, 19.7, 30.0, 19.85, 6.0, 20.2, 28.0, 21.5, 24.0])
	# ---- القدم اليسرى (الأرض، الستاند، القير، الدعاسة)
	var g_l: Vector3 = v.call(0.50, 0.105, -0.20)
	_k("lf", [2.7, v.call(0.66, 0.105, -0.27), 2.95, v.call(0.63, 0.17, -0.245), 3.2, v.call(0.60, 0.105, -0.22), 3.36, v.call(0.55, 0.17, -0.21), 3.52, g_l, 4.0, g_l, 6.5, g_l,
		6.75, v.call(0.50, 0.17, -0.08), 7.0, v.call(0.46, 0.105, 0.04), 8.2, v.call(0.46, 0.105, 0.04), 8.45, v.call(0.40, 0.19, 0.08),
		8.62, v.call(0.34, 0.12, 0.06), 8.95, v.call(0.34, 0.17, -0.15), 9.3, v.call(0.45, 0.105, 0.05), 11.5, v.call(0.45, 0.105, 0.05), 11.72, v.call(0.43, 0.16, 0.0), 11.95, v.call(0.38, 0.105, -0.06), 14.5, v.call(0.38, 0.105, -0.06), 14.72, v.call(0.43, 0.16, 0.0), 14.95, v.call(0.45, 0.105, 0.05), 16.9, v.call(0.45, 0.105, 0.05),
		17.15, v.call(0.42, 0.45, 0.14), 17.35, "shift_up", 17.52, "shift_down", 17.65, "shift_down", 17.85, v.call(0.43, 0.30, 0.05),
		18.05, v.call(0.45, 0.105, 0.03), 18.65, v.call(0.45, 0.105, 0.03), 19.15, v.call(0.42, 0.40, 0.08), 19.55, "peg_l", 21.5, "peg_l"])
	_k("lfr", [2.7, v.call(0, -6, 0), 3.5, v.call(0, 4, 0), 4.0, v.call(0, 8, 0), 6.5, v.call(0, 8, 0), 7.0, v.call(0, 14, 0), 8.2, v.call(0, 14, 0),
		8.45, v.call(-12, -14, 0), 8.95, v.call(20, 4, 0), 9.3, v.call(0, 14, 0), 17.0, v.call(0, 14, 0), 17.35, v.call(-10, 0, 0),
		17.52, v.call(14, 0, 0), 17.85, v.call(0, 8, 0), 18.05, v.call(0, 14, 0), 18.65, v.call(0, 14, 0), 19.55, v.call(-14, 6, 0)])
	_k("lkp", [2.7, v.call(0.1, 0, 1), 4.5, v.call(0.05, 0, 1), 6.95, v.call(0.35, 0.3, 1), 16.9, v.call(0.35, 0.3, 1), 17.3, v.call(0.6, 0.4, 0.8), 19.5, v.call(0.45, 0.5, 0.8)])
	# ---- القدم اليمنى: قوس فوق المؤخرة، ثم الأرض، الكيك، الدعاسة
	var g_r: Vector3 = v.call(-0.46, 0.105, -0.17)
	_k("rf", [2.7, v.call(0.47, 0.105, -0.27), 2.95, v.call(0.47, 0.105, -0.27), 3.15, v.call(0.41, 0.18, -0.30), 3.4, v.call(0.34, 0.105, -0.32), SWING_T0, v.call(0.34, 0.105, -0.32), SWING_T1, g_r, 6.8, g_r, 7.05, v.call(-0.49, 0.17, -0.07), 7.35, v.call(-0.47, 0.105, 0.03), 11.15, v.call(-0.47, 0.105, 0.03), 11.4, v.call(-0.48, 0.38, -0.18), 11.75, v.call(-0.45, 0.66, -0.12), 12.05, "kick", 14.02, "kick",
		14.3, v.call(-0.50, 0.42, -0.18), 14.6, v.call(-0.47, 0.105, 0.02), 18.35, v.call(-0.47, 0.105, 0.02), 18.75, v.call(-0.44, 0.40, 0.02), 19.1, "peg_r", 21.5, "peg_r"])
	_k("rfr", [2.7, v.call(0, 4, 0), 4.45, v.call(0, -2, 0), 4.85, v.call(34, -8, 0), 5.25, v.call(42, -22, 0), 5.65, v.call(30, -28, 0),
		6.05, v.call(14, -20, 0), 6.45, v.call(0, -14, 0), 11.15, v.call(0, -14, 0), 11.75, v.call(-8, -8, 0),
		12.45, v.call(-12, -8, 0), 12.82, v.call(16, -8, 0), 13.25, v.call(-10, -8, 0), 13.55, v.call(-16, -8, 0), 13.9, v.call(18, -8, 0),
		14.6, v.call(0, -14, 0), 18.35, v.call(0, -14, 0), 19.1, v.call(-14, -6, 0)])
	_k("rkp", [2.7, v.call(-0.05, 0, 1), 4.45, v.call(-0.1, 0, 1), 4.85, v.call(-0.8, -0.2, 0.55), 5.25, v.call(-1.03, 0.41, 0.05),
		5.65, v.call(-1.01, 0.37, 0.37), 6.05, v.call(-0.8, 0.23, 0.79), 6.45, v.call(-0.5, 0.2, 1), 6.95, v.call(-0.35, 0.3, 1), 11.75, v.call(-0.45, 0.1, 1), 14.6, v.call(-0.35, 0.3, 1), 19.1, v.call(-0.45, 0.5, 0.8)])


# ---------------------------------------------------------------- القراءة
## قيمة المسار عند t بمنحنى مكعبي أحادي (بلا تجاوز: القدم المثبتة تبقى مثبتة).
func _sample(ch: String, t: float) -> Variant:
	var times: PackedFloat32Array = _keys[ch][0]
	var vals: Array = _keys[ch][1]
	var n := times.size()
	if t <= times[0]:
		return _res(ch, vals[0])
	if t >= times[n - 1]:
		return _res(ch, vals[n - 1])
	var i := 0
	while times[i + 1] < t:
		i += 1
	var h: float = times[i + 1] - times[i]
	var u: float = (t - times[i]) / h
	var p1: Variant = _res(ch, vals[i])
	var p2: Variant = _res(ch, vals[i + 1])
	var p0: Variant = _res(ch, vals[maxi(i - 1, 0)])
	var p3: Variant = _res(ch, vals[mini(i + 2, n - 1)])
	var h0: float = times[i] - times[maxi(i - 1, 0)]
	var h2: float = times[mini(i + 2, n - 1)] - times[i + 1]
	if p1 is Vector3:
		var out := Vector3.ZERO
		for a in 3:
			out[a] = _hermite(p0[a], p1[a], p2[a], p3[a], h0, h, h2, u)
		return out
	return _hermite(p0, p1, p2, p3, h0, h, h2, u)


## إزاحة الدوكاتي: الكرسي والمقود أرجع بـ 10 سم من الهوندا.
func _duc_offset(t: float) -> Vector3:
	return Vector3(0.0, 0.0, -0.10) * smoothstep(3.6, 6.2, t)


static func _slope(d0: float, d1: float) -> float:
	return 0.0 if d0 * d1 <= 0.0 else 2.0 * d0 * d1 / (d0 + d1)


static func _hermite(p0: float, p1: float, p2: float, p3: float, h0: float, h: float, h2: float, u: float) -> float:
	var d := (p2 - p1) / h
	var m1 := _slope((p1 - p0) / h0 if h0 > 0.0 else 0.0, d) * h
	var m2 := _slope(d, (p3 - p2) / h2 if h2 > 0.0 else 0.0) * h
	var u2 := u * u
	var u3 := u2 * u
	return (2 * u3 - 3 * u2 + 1) * p1 + (u3 - 2 * u2 + u) * m1 + (-2 * u3 + 3 * u2) * p2 + (u3 - u2) * m2


## نقاط الربط بالدراجة (تتحرك معها: ميلان، مساعدات، كيك).
func _res(ch: String, val: Variant) -> Variant:
	if not val is String:
		return val
	match val:
		"grip_l": return _pt(rig.GRIP_L)
		"grip_r": return _pt(rig.GRIP_R)
		"grip_l+": return _pt(rig.GRIP_L + Vector3(0.01, 0.08, -0.03))
		"grip_r+": return _pt(rig.GRIP_R + Vector3(-0.01, 0.08, -0.03))
		"tank": return _pt(rig.TANK)
		"thigh_l": return _pt(Vector3(0.17, 0.875, -0.01), false)
		"thigh_r": return _pt(Vector3(-0.17, 0.875, -0.01), false)
		"gf_l": return Vector3(0.45, -0.42, 0.79)
		"gf_r": return Vector3(-0.45, -0.42, 0.79)
		"gp_l": return Vector3(-0.1, -0.88, -0.46)
		"gp_r": return Vector3(0.1, -0.88, -0.46)
		"peg_l": return _pt(rig.PEG_L) + Vector3(0.0, 0.095, -0.115)
		"peg_r": return _pt(rig.PEG_R) + Vector3(0.0, 0.095, -0.115)
		"shift_up": return _pt(rig.SHIFTER) + Vector3(0.02, 0.13, -0.13)
		"shift_down": return _pt(rig.SHIFTER) + Vector3(0.02, 0.065, -0.13)
		"kick": return rig.kick_point() + Vector3(-0.015, 0.095, -0.085)
	push_error("anchor? " + str(val) + " in " + ch)
	return Vector3.ZERO


# ---------------------------------------------------------------- الفيزياء
func _simulate() -> void:
	var n := int(DURATION * SIM_HZ) + 2
	_sag.resize(n)
	_sway.resize(n)
	var x := 0.0
	var vx := 0.0
	var a := 0.0
	var va := 0.0
	var dt := 1.0 / SIM_HZ
	var prev_speed := 0.0
	for i in n:
		var t := i * dt
		# المساعدات: نابض مخمّد (تردد 2.6 هرتز) يتبع وزن الراكب
		var target := float(_sample("load", t)) * 0.032
		vx += ((target - x) * 267.0 - vx * 14.0) * dt
		if absf(t - 12.82) < dt * 0.6: vx += 0.10     # ضغطة الكيك
		if absf(t - 13.90) < dt * 0.6: vx += 0.16
		if absf(t - 17.52) < dt * 0.6: vx += 0.05     # طقة القير
		x += vx * dt
		_sag[i] = x
		# الجذع: يتأخر عن تسارع الدراجة ثم يرجع (درجات)
		var speed := (float(_sample("travel", t + 0.05)) - float(_sample("travel", t))) / 0.05
		var acc := (speed - prev_speed) / dt
		prev_speed = speed
		va += ((-acc * 1.7 - a) * 90.0 - va * 11.0) * dt
		if absf(t - 13.92) < dt * 0.6: va += 22.0
		if absf(t - 17.52) < dt * 0.6: va += 14.0
		a += va * dt
		_sway[i] = a


func _table(tab: PackedFloat32Array, t: float) -> float:
	var f := clampf(t * SIM_HZ, 0.0, tab.size() - 1.001)
	var i := int(f)
	return lerpf(tab[i], tab[i + 1], f - i)


# ---------------------------------------------------------------- التطبيق
# ---------------------------------------------------------------- المقاطع
## كل مقطع: [زمن البداية, زمن التسلسل, سرعة (0 = ثبات)]. الدوكاتي تشغيلها بالزر بلا كيك.
func _segments() -> Array:
	var segs: Array = [[0.0, 0.0, 1.0]]
	if rig.ducati:
		var g := go_at if go_at >= 0.0 else 11.3
		segs.append([g, 15.2, 0.0])
		segs.append([g + 1.2, 16.9 if go_at >= 0.0 else 15.2, 1.0])
	elif go_at >= 0.0:
		segs.append([go_at, 11.0, 1.0])
		segs.append([go_at + 3.9, 16.9, 1.0])
	return segs


func length() -> float:
	var s: Array = _segments().back()
	return s[0] + DURATION - s[1]


func timeline(t: float) -> float:
	var segs := _segments()
	var i := segs.size() - 1
	while i > 0 and t < segs[i][0]:
		i -= 1
	return segs[i][1] + (t - segs[i][0]) * segs[i][2]


## البنزين وهو جالس: يلغي التلفّت ويشغّل وينطلق (بعد ما يخلص رفع الستاند).
func press_throttle(t: float) -> bool:
	var limit := 11.3 if rig.ducati else 11.0
	if go_at >= 0.0 or t < SEATED_FROM or t >= limit:
		return false
	go_at = maxf(t, 9.0)
	return true


func apply(t: float) -> void:
	var segs := _segments()
	var i := segs.size() - 1
	while i > 0 and t < segs[i][0]:
		i -= 1
	var engine := -1.0
	if rig.ducati:
		engine = 1.0 if t >= (go_at if go_at >= 0.0 else 11.3) + 0.6 else 0.0
	var sk := pose.sk
	var w := 1.0 if i == 0 else smoothstep(0.0, BLEND, t - segs[i][0])
	var from: Array = []
	var from_hips := Vector3.ZERO
	var hips := sk.find_bone("mixamorig_Hips")
	if w < 1.0:
		var p: Array = segs[i - 1]
		_apply_at(p[1] + (segs[i][0] - p[0]) * p[2], engine)
		for b in sk.get_bone_count():
			from.append(sk.get_bone_pose_rotation(b))
		from_hips = sk.get_bone_pose_position(hips)
	_apply_at(timeline(t), engine)
	if w < 1.0:
		for b in sk.get_bone_count():
			sk.set_bone_pose_rotation(b, (from[b] as Quaternion).slerp(sk.get_bone_pose_rotation(b), w))
		sk.set_bone_pose_position(hips, from_hips.lerp(sk.get_bone_pose_position(hips), w))


func _apply_at(t: float, engine: float) -> void:
	t = clampf(t, 0.0, DURATION)
	var travel := float(_sample("travel", t))
	var throttle := float(_sample("throttle", t))
	rig.position = Vector3(0, 0, travel)
	rig.set_state(_sample("lean", t), _sample("stand", t), _table(_sag, t), _sample("kick", t), travel, _sample("fold", t),
		engine if engine >= 0.0 else _sample("engine", t), 0.0, _sample("shake", t), t, _sample("smoke", t))
	if rig._neutral and t >= 17.52:
		rig._neutral.visible = false     # عشّق الأول: تنطفي لمبة النيوترال
	if skin_fix:
		skin_fix.weight = smoothstep(WALK_END, WALK_END + WALK_BLEND, t)
	var walking := t < WALK_END + WALK_BLEND
	var from: Array = []
	if walking:
		from = _walk_pose(minf(t, WALK_END + WALK_BLEND))
		if t <= WALK_END - 0.001:
			rider.transform = _walk_root(t)
			return
	_procedural(maxf(t, WALK_END), throttle)
	rider.transform = Transform3D(Basis.IDENTITY, Vector3(0, 0, travel))
	if walking:
		var w := smoothstep(0.0, 1.0, (t - WALK_END) / WALK_BLEND)
		var sk := pose.sk
		for b in sk.get_bone_count():
			sk.set_bone_pose_rotation(b, (from[0][b] as Quaternion).slerp(sk.get_bone_pose_rotation(b), w))
		var hips := sk.find_bone("mixamorig_Hips")
		var end_root := _walk_root(WALK_END)
		var wp: Vector3 = end_root * (from[1] as Vector3)
		sk.set_bone_pose_position(hips, wp.lerp(sk.get_bone_pose_position(hips), w))


## مسار المشي: من خلف الدراجة على يسارها، ويعتدل باتجاه مقدمتها عند الوصول.
func _walk_root(t: float) -> Transform3D:
	var end := Vector3(0.565, 0.0, -0.27)
	var ctrl := end + Vector3(0.0, 0.0, -1.1)
	var start := end + Vector3(1.05, 0.0, -2.35)
	var u := clampf(t / WALK_END, 0.0, 1.0)
	u = u + (u * u - u * u * u) * 0.9 if u < 1.0 else 1.0     # تباطؤ عند الوصول
	var p := start.lerp(ctrl, u).lerp(ctrl.lerp(end, u), u)
	var d := (ctrl - start).lerp(end - ctrl, u)
	return Transform3D(Basis(Vector3.UP, atan2(d.x, d.z)), p)


## وضعية المشي من ملف walk.fbx، وسرعة الخطوة مربوطة بالمسافة المقطوعة حتى لا تنزلق القدم.
func _walk_pose(t: float) -> Array:
	var sk := pose.sk
	sk.reset_bone_poses()
	var dist := 0.0
	var prev := _walk_root(0.0).origin
	var steps := int(minf(t, WALK_END) * 30.0)
	for i in range(1, steps + 2):
		var p := _walk_root(minf(float(i) / 30.0, minf(t, WALK_END))).origin
		dist += p.distance_to(prev)
		prev = p
	var at := fposmod(dist / WALK_SPEED * 1.0, walk.length)
	var rots: Array = []
	var hips_pos := Vector3.ZERO
	for tr in _walk_tracks:
		if tr[2] == Animation.TYPE_ROTATION_3D:
			sk.set_bone_pose_rotation(tr[1], walk.rotation_track_interpolate(tr[0], at))
		elif sk.get_bone_name(tr[1]).ends_with("Hips"):
			var p: Vector3 = walk.position_track_interpolate(tr[0], at)
			hips_pos = Vector3(p.x, p.y + 0.045, 0.0)   # رفع بسيط حتى لا تغوص المقدمة بالأرض
			sk.set_bone_pose_position(tr[1], hips_pos)
	for b in sk.get_bone_count():
		rots.append(sk.get_bone_pose_rotation(b))
	return [rots, hips_pos]


func _procedural(t: float, throttle: float) -> void:
	var p := _build_pose(t, throttle)
	# من اليمين: نفس الحركة معكوسة، وترجع للعادية وهو يقعد
	var w := 1.0 - smoothstep(6.3, 6.95, t) if mirrored else 0.0
	if w > 0.0:
		_flip = true
		var m := _mirror(_build_pose(t, throttle))
		_flip = false
		for ch in p:
			p[ch] = lerp(p[ch], m[ch], w)
	_ground_feet(p, float(_sample("travel", t)))
	pose.apply(p)


func _build_pose(t: float, throttle: float) -> Dictionary:
	var p := {}
	for ch in ["hips", "pelvis", "chest", "head", "lh", "lhf", "lhp", "lc", "lep", "rh", "rhf", "rhp", "rc", "rep",
			"lf", "lfr", "lkp", "rf", "rfr", "rkp"]:
		p[ch] = _sample(ch, t)
	# تنفس وحركة بسيطة حتى لا يتجمّد الجسم
	var breath := sin(t * 1.9)
	p.chest += Vector3(breath * 0.9 + _table(_sway, t), 0, 0)
	p.head += Vector3(sin(t * 1.3) * 0.8 - _table(_sway, t) * 0.5, sin(t * 0.83) * 1.6, 0)
	p.hips += Vector3(0, -_table(_sag, t) * 0.8, 0)
	# مع التسارع ينزل راسه وصدره شوي
	var tuck := smoothstep(18.4, 19.3, t)
	p.head.x += 15.0 * tuck
	p.chest.x += 7.0 * tuck
	if rig.ducati:
		var off := _duc_offset(t)
		p.hips += off
		for ch in ["lf", "rf"]:
			if t < 19.0:
				p[ch] += off * 0.5
	if t > SWING_T0 and t < SWING_T1:
		_swing_leg(t, p)
	# القدم اللي على الأرض تبقى مكانها وقت ما تبدأ الدراجة تمشي، وبعدها ترتفع معها
	var travel := float(_sample("travel", t))
	p.lf.z -= travel * (1.0 - smoothstep(18.62, 19.0, t))
	p.rf.z -= travel * (1.0 - smoothstep(18.35, 18.75, t))
	# لف مقبض البنزين: المعصم يدور حول محور المقبض
	if absf(throttle) > 0.01:
		var q := Quaternion(Vector3(-0.83, -0.17, -0.5).normalized(), deg_to_rad(throttle) * -1.0)
		p.rhf = q * p.rhf
		p.rhp = q * p.rhp
	return p


## القدم القريبة من الأرض تنزل أو ترتفع مع الأرض الحقيقية.
func _ground_feet(p: Dictionary, travel: float) -> void:
	if not ground.is_valid():
		return
	for ch in ["lf", "rf"]:
		var foot: Vector3 = p[ch]
		if foot.y < 0.2:
			foot.y += float(ground.call(foot + Vector3(0, 0, travel)))
			p[ch] = foot


func _hip_joint(hips: Vector3, pelvis: Vector3) -> Vector3:
	return hips + RiderPose.euler_q(pelvis) * (pose.rest_pos("RightUpLeg") - pose.rest_pos("Hips"))


## [اتجاه الفخذ، اتجاه الساق] عند طرف الرفعة، محسوبة من نفس أهداف ما قبلها وبعدها حتى ما تصير قفزة.
func _leg_end(t: float, l1: float, l2: float) -> Array:
	var hips: Vector3 = _sample("hips", t) + Vector3(0, -_table(_sag, t) * 0.8, 0)
	var ankle: Vector3 = _sample("rf", t)
	if rig.ducati:
		hips += _duc_offset(t)
		ankle += _duc_offset(t) * 0.5
	var root := _hip_joint(hips, _sample("pelvis", t))
	var to := ankle - root
	var d := clampf(to.length(), absf(l1 - l2) + 0.02, l1 + l2 - 0.002)
	var u := to.normalized()
	var knee: Vector3 = _sample("rkp", t)
	var side := (knee - u * knee.dot(u)).normalized()
	var ca := clampf((l1 * l1 + d * d - l2 * l2) / (2.0 * l1 * d), -1.0, 1.0)
	var thigh := u * ca + side * sqrt(1.0 - ca * ca)
	return [thigh, (u * d - thigh * l1).normalized()]


func _swing_leg(t: float, p: Dictionary) -> void:
	var l1 := pose.rest_pos("RightUpLeg").distance_to(pose.rest_pos("RightLeg"))
	var l2 := pose.rest_pos("RightLeg").distance_to(pose.rest_pos("RightFoot"))
	var keys: Array = [_leg_end(SWING_T0, l1, l2)] + LEG + [_leg_end(SWING_T1, l1, l2)]
	var u := (t - SWING_T0) / (SWING_T1 - SWING_T0)
	u = lerpf(u, smoothstep(0.0, 1.0, u), 0.6)
	var i := 0
	while i < keys.size() - 2 and u > LEG_U[i + 1]:
		i += 1
	var h: float = LEG_U[i + 1] - LEG_U[i]
	var w: float = (u - LEG_U[i]) / h
	var dirs: Array = []
	for j in 2:
		var v := Vector3.ZERO
		for a in 3:
			var i0 := maxi(i - 1, 0)
			var i3 := mini(i + 2, keys.size() - 1)
			v[a] = _hermite(keys[i0][j][a], keys[i][j][a], keys[i + 1][j][a], keys[i3][j][a],
				LEG_U[i] - LEG_U[i0], h, LEG_U[i3] - LEG_U[i + 1], w)
		dirs.append(v.normalized())
	var thigh: Vector3 = dirs[0]
	var ankle: Vector3 = _hip_joint(p.hips, p.pelvis) + thigh * l1 + (dirs[1] as Vector3) * l2
	ankle.y = maxf(ankle.y, 0.105)
	p.rf = ankle
	# ثني الركبة: نفس اتجاه الفخذ بالنسبة لخط الحوض-الكاحل
	p.rkp = thigh - (ankle - _hip_joint(p.hips, p.pelvis)).normalized() * thigh.dot((ankle - _hip_joint(p.hips, p.pelvis)).normalized())

