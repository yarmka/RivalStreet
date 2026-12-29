class_name RiderPose
extends RefCounted
## IK كامل للجسم على هيكل Y Bot (Mixamo). كل القيم بفضاء الهيكل (متر، المقدمة +Z، اليسار +X).
## يكتب دورانات العظام فقط، فتشتغل كل السكنات (SwatRetarget ينسخها).

var sk: Skeleton3D
var _id := {}
var _rest_q: Array[Quaternion] = []
var _rest_p: Array[Vector3] = []
var _par: PackedInt32Array = []
var _g_q: Array[Quaternion] = []
var _g_p: Array[Vector3] = []

const FINGERS := ["Index", "Middle", "Ring", "Pinky"]


func _init(skeleton: Skeleton3D) -> void:
	sk = skeleton
	for i in sk.get_bone_count():
		var n := sk.get_bone_name(i)
		_id[n.trim_prefix("mixamorig_").trim_prefix("mixamorig:")] = i
		var r := sk.get_bone_global_rest(i)
		_rest_q.append(r.basis.get_rotation_quaternion())
		_rest_p.append(r.origin)
		_par.append(sk.get_bone_parent(i))
	_g_q = _rest_q.duplicate()
	_g_p = _rest_p.duplicate()


func rest_pos(bone: String) -> Vector3:
	return _rest_p[_id[bone]]


func bone_pos(bone: String) -> Vector3:
	return _fk(_id[bone]).origin


func _fk(i: int) -> Transform3D:
	var chain: Array[int] = []
	var j := i
	while j >= 0:
		chain.push_front(j)
		j = _par[j]
	var x := Transform3D.IDENTITY
	for b in chain:
		x = x * sk.get_bone_pose(b)
	return x


## يضبط دوران العظمة = delta (في فضاء الهيكل) فوق وضعية الراحة.
func _set_delta(bone: String, delta: Quaternion) -> void:
	var i: int = _id[bone]
	var p := _par[i]
	var pq := _fk(p).basis.get_rotation_quaternion() if p >= 0 else Quaternion.IDENTITY
	sk.set_bone_pose_rotation(i, (pq.inverse() * (delta * _rest_q[i])).normalized())


func _delta_of(bone: String) -> Quaternion:
	var i: int = _id[bone]
	return _fk(i).basis.get_rotation_quaternion() * _rest_q[i].inverse()


static func _frame(dir: Vector3, hint: Vector3) -> Basis:
	var x := dir.normalized()
	var y := hint - x * hint.dot(x)
	if y.length_squared() < 1e-6:
		y = x.cross(Vector3.RIGHT)
	y = y.normalized()
	return Basis(x, y, x.cross(y))


static func _align(d0: Vector3, h0: Vector3, d: Vector3, h: Vector3) -> Quaternion:
	return (_frame(d, h) * _frame(d0, h0).transposed()).get_rotation_quaternion()


static func euler_q(deg: Vector3) -> Quaternion:
	# x = ميل للأمام، y = لف (موجب لليسار)، z = ميل جانبي (موجب لليمين)
	return Quaternion(Vector3.UP, deg_to_rad(deg.y)) * Quaternion(Vector3.RIGHT, deg_to_rad(deg.x)) * Quaternion(Vector3.BACK, deg_to_rad(deg.z))


func _two_bone(a: String, b: String, c: String, target: Vector3, pole: Vector3, pole0: Vector3) -> void:
	var ia: int = _id[a]
	var ib: int = _id[b]
	var ic: int = _id[c]
	var l1 := _rest_p[ia].distance_to(_rest_p[ib])
	var l2 := _rest_p[ib].distance_to(_rest_p[ic])
	var root := _fk(ia).origin
	var to := target - root
	var dist := clampf(to.length(), absf(l1 - l2) + 0.02, l1 + l2 - 0.002)
	var dir := to.normalized()
	var side := pole - dir * pole.dot(dir)
	side = side.normalized() if side.length_squared() > 1e-6 else pole0
	var cosa := clampf((l1 * l1 + dist * dist - l2 * l2) / (2.0 * l1 * dist), -1.0, 1.0)
	var mid := root + dir * (l1 * cosa) + side * (l1 * sqrt(1.0 - cosa * cosa))
	var endp := root + dir * dist
	_set_delta(a, _align(_rest_p[ib] - _rest_p[ia], pole0, mid - root, side))
	_set_delta(b, _align(_rest_p[ic] - _rest_p[ib], pole0, endp - mid, side))


## p: hips, pelvis, chest, head (درجات)، ولكل يد/رجل: الهدف والاتجاه.
func apply(p: Dictionary) -> void:
	sk.reset_bone_poses()
	var hips: int = _id["Hips"]
	sk.set_bone_pose_position(hips, p.hips)
	var pelvis := euler_q(p.pelvis)
	_set_delta("Hips", pelvis)
	var chest: Vector3 = p.chest
	var k := 0
	for b in ["Spine", "Spine1", "Spine2"]:
		k += 1
		_set_delta(b, pelvis * euler_q(chest * (k / 3.0)))
	var torso := pelvis * euler_q(chest)
	var head: Vector3 = p.head
	_set_delta("Neck", torso.slerp(euler_q(head), 0.45))
	_set_delta("Head", euler_q(head))
	for s in ["Left", "Right"]:
		var l: bool = s == "Left"
		var k2 := "l" if l else "r"
		_leg(s, p[k2 + "f"], p[k2 + "fr"], p[k2 + "kp"])
		_arm(s, p[k2 + "h"], p[k2 + "hf"], p[k2 + "hp"], p[k2 + "ep"], p[k2 + "c"])


## ankle: موضع الكاحل. rot: (ميل القدم للأسفل، لف، 0). knee: اتجاه الركبة.
func _leg(s: String, ankle: Vector3, rot: Vector3, knee: Vector3) -> void:
	_two_bone(s + "UpLeg", s + "Leg", s + "Foot", ankle, knee, Vector3.BACK)
	_set_delta(s + "Foot", euler_q(rot))


## grip: مركز قبضة الكف. fingers/palm: اتجاه الأصابع ووجه الكف.
func _arm(s: String, grip: Vector3, fingers: Vector3, palm: Vector3, elbow: Vector3, curl: float) -> void:
	var sx := 1.0 if s == "Left" else -1.0
	var f := fingers.normalized()
	var pn := (palm - f * palm.dot(f)).normalized()
	var wrist := grip - f * 0.078 - pn * 0.032
	# الترقوة: ترتفع وتتقدم قليلاً مع مد الذراع
	var sh := s + "Shoulder"
	var base := _delta_of(sh)
	var from := (bone_pos(s + "Arm") - bone_pos(sh)).normalized()
	var want := (wrist - bone_pos(sh)).normalized()
	var reach := clampf((wrist.distance_to(bone_pos(s + "Arm")) - 0.35) / 0.25, 0.0, 1.0)
	_set_delta(sh, Quaternion.IDENTITY.slerp(Quaternion(from, want), 0.22 * reach) * base)
	_two_bone(s + "Arm", s + "ForeArm", s + "Hand", wrist, elbow, Vector3.FORWARD)
	var hand := _align(Vector3(sx, 0, 0), Vector3.DOWN, f, pn)
	# نصف التواء الكف على الساعد حتى لا ينعصر الرسغ
	var fore := _delta_of(s + "ForeArm")
	var axis := (bone_pos(s + "Hand") - bone_pos(s + "ForeArm")).normalized()
	var rel := hand * fore.inverse()
	var v := Vector3(rel.x, rel.y, rel.z)
	var twist := Quaternion(axis.x * v.dot(axis), axis.y * v.dot(axis), axis.z * v.dot(axis), rel.w)
	if twist.length_squared() > 1e-6:
		twist = twist.normalized()
		if twist.w < 0.0:
			twist = -twist
		_set_delta(s + "ForeArm", Quaternion.IDENTITY.slerp(twist, 0.55) * fore)
	_set_delta(s + "Hand", hand)
	_fingers(s, hand, sx, curl)


func _fingers(s: String, hand: Quaternion, sx: float, curl: float) -> void:
	var z := Vector3(0, 0, -sx)
	for fn in FINGERS:
		var acc := 0.0
		for j in 3:
			var bone: String = s + "Hand" + String(fn) + str(j + 1)
			if not _id.has(bone):
				continue
			acc += curl * [62.0, 78.0, 55.0][j]
			_set_delta(bone, hand * Quaternion(z, deg_to_rad(acc)))
	var t := Vector3(sx * 0.55, -0.2, -0.8).normalized()
	for j in 3:
		var bone: String = s + "HandThumb" + str(j + 1)
		if _id.has(bone):
			_set_delta(bone, hand * Quaternion(t, deg_to_rad(sx * curl * 22.0 * (j + 1))))
