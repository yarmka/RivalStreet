extends SkeletonModifier3D
class_name WeaponArmIK
## يجعل يدَي Y Bot هما اللي تمسك السلاح: الموديل (بدون ذراعيه) يتموضع عند كتفي اللاعب،
## وكل ذراع تتبع يد الموديل الأصلية (IK بعظمتين) + دوران الكف + انحناء الأصابع. لا يحتاج أي أنميشن إضافي.

var gun_skel: Skeleton3D      # هيكل موديل السلاح (عظام الذراعين فيه مخفية/بدون ميش وتُستعمل كأهداف فقط)
var rig: Node3D               # جذر السلاح (top_level)
var aim_basis := Basis.IDENTITY
var pos_offset := Vector3.ZERO   # بالمتر، في فضاء التصويب
var rot_offset := Basis.IDENTITY
var scale_mul := 1.0
var weight := 0.0
var shoulder_mid := Vector3.ZERO  # منتصف كتفي اللاعب (عالمي)
## 0 = حمل بلا تصويب: مؤخرة/قبضة البندقية تُثبَّت على كف اليد اليمنى كما في أنميشن Rifle_Idle (اليد اليسرى تتبع المقدمة بالـ IK).
## 1 = تصويب: السلاح مثبّت على الكتف كما كان. يُضبط من WeaponController. (RPG يبقى على الكتف دائماً.)
var aim_blend := 1.0
var carry := Vector2.ZERO   # carry stance (deg): x = muzzle pitch, y = yaw across the body
var body_shoulder := 0.0    # deg the right shoulder is pushed back by the shot
var ads_kick := Basis.IDENTITY   # per-shot climb, kept while looking through the sights
var wall_raise := 0.0   # 0..1 muzzle swung up away from a wall (spring in WeaponController._wall_tick)
const WALL_RAISE_DEG := 65.0
const WALL_PULL := 0.06   # m the stock is drawn back into the shoulder at full raise
## true = اللاعب واقف: نلتقط مكان السلاح من كف أنميشن Rifle_Idle. false = يمشي/يجري: نجمّد المكان ونثبّته على عظمة الصدر (Spine2)،
## فلا يتأرجح السلاح واليدان مع يدي أنميشن المشي. يُضبط من WeaponController.
var hold_live := true
## true while the player limps with a weapon: the weapon and both hands stay rigid with the body (no sway from the injured_walk torso/shoulders).
var steady := false
var _steady_had := false
var _spine_frz := Transform3D.IDENTITY   # Spine2 pose (skeleton space) frozen when the limp started
var _mid_frz := Vector3.ZERO             # shoulder midpoint (skeleton space) frozen when the limp started
## Carried-weapon placement relative to the chest bone: one slot for standing (0) and one for crouched (1), so a pose captured while
## sneaking is never reused for running upright (and the other way round).
var _rest_slots: Array[Transform3D] = [Transform3D.IDENTITY, Transform3D.IDENTITY]
var _rest_have_slots: Array[bool] = [false, false]
## Crouch handling (see _process_modification): the standing shoulder height measured above the feet, and how far the anchor is pulled down now.
const CROUCH_SHOULDER_RATIO := 0.90   # a crouched player's shoulders are at most this share of the standing shoulder height (raise = weapon stays higher)
const CROUCH_SHOULDER_MAX_H := 1.20   # absolute limit (m above the feet): the crouched capsule is ~1.03 m tall, shoulders can never be higher than this
const STAND_ACCEPT := 0.85            # a sample only updates the standing height when it is at least this share of it (kneel / get-up / slide poses are ignored)
var _stand_h := 0.0
var _crouch_drop := 0.0
var _spine := -2
var _st_cur: Dictionary = {}              # تمديد الذراع الحالي (مُنعَّم) لكل ذراع
## مؤخرة البندقية (stock) تُثبَّت عند صدر/كتف اللاعب ويدور السلاح حولها؛ pos_offset = مكان المؤخرة بالنسبة لمنتصف الكتفين (فضاء التصويب).
## نقطة المؤخرة والفوهة بإحداثيات عظمة Main_j (وحدات الهيكل = سم). محسوبة من ميش M4 نفسه.
const BUTT_LOCAL := Vector3(0.316, -3.67, -34.315)
const MUZZLE_LOCAL := Vector3(0.344, 1.766, 51.8)   # barrel tip is z = 51.39 (measured on the mesh); flash starts 0.4 cm in front of it (was 52.97)
## حجم السلاح بالنسبة لـ Y Bot: طول ذراع Y Bot 0.55م، ومسافة اليد اليسرى عن المؤخرة 0.48م → 0.92 يجعل اليدين تصلان بدون مد الذراع فوق طاقتها.
const BASE_SCALE := 1.0
const SHOTGUN_READY_DOWN := 15.0   # deg muzzle down while carried (not aiming)
const SHOTGUN_READY_YAW := 20.0    # deg muzzle to the left while carried
const MeshBank = preload("res://boot/MeshBank.gd")
var main_bone := -1
## Weapons without a Main_j bone (Beretta): muzzle position in the rig's local space (m). INF = not used.
var muzzle_local := Vector3.INF
## Grip mode (RPG): the model has no arm bones, so the hands go to fixed poses given by RpgGrip.gd (all in the model's local space).
var grip_mode := false
var body: Node3D                 # the player: the weapon is never allowed to go inside his body
var rest_tilt_deg := 30.0        # carried (not aiming) RPG/sniper: muzzle tilts down by this much
var rest_pull := 0.12            # carried RPG/sniper: moved this many metres towards the body
var grip_scale := 1.0
var grip_anchor := Vector3.ZERO
var grip_muzzle := Vector3.ZERO
var grip_hands: Dictionary = {}
## وميض الفوهة: يُحدَّث هنا بعد حل الذراعين مباشرة ليبقى ملتصقاً بالفوهة بلا تأخير إطار.
var flash: Node3D
var flash_scale := 1.0
var flash_roll := 0.0

const PREFIXES: Array[String] = ["mixamorig_", "mixamorig:", "mixamorig", ""]
const FINGERS: Array[String] = ["Index", "Middle", "Ring", "Pinky"]
var _y := {}   # "R"/"L" -> ids عند Y Bot
var _g := {}   # "R"/"L" -> ids عند موديل السلاح
var _k := BASE_SCALE
var _ready_ids := false
var _k_locked := false

## ===== تمريرة SWAT =====
## ذراعا SWAT أقصر من ذراعي Y Bot (~26%) وصدره أسمك (واجهة الصدر ~0.20م أمام منتصف الكتفين)، فكانت المؤخرة واليدان داخل الجسم.
## الحل: نسخة ثانية من هذا المعدّل تعمل على هيكل SWAT نفسه (master = الأساسي):
##  - تحل ذراعيه هو (IK + دوران الكف + الأصابع).
##  - تمدّ الذراع عند الحاجة فقط (تزيح الكوع والرسغ على امتداد العظمة) حتى تصل اليد إلى مكان الإمساك، بحد أقصى STRETCH_MAX.
##  - تُبعد السلاح للأمام بمقدار CHEST_CLEARANCE (م) ليخرج من سُمك الصدر.
## الضبط: CHEST_CLEARANCE أكبر = السلاح أبعد عن الجسم. STRETCH_MAX أكبر = يسمح بمد أطول للذراع. ARM_BEND أقل = ذراع أكثر انحناءً.
const CHEST_CLEARANCE := 0.09
const STRETCH_MAX := 1.32   # مد الذراع (كان 1.7 ثم 1.35 ثم 1.12): أقل = أقل تشوهاً، أكثر = اليد اليسرى تصل للسلاح أثناء الحركة
const ARM_BEND := 0.9
const MAIN_STRETCH_MAX := 1.12
const SWAT_RIG_NODE := &"SwatOriginalRig"
const SLAVE_NAME := &"WeaponArmIKSwat"
var master: WeaponArmIK          # != null => هذه تمريرة SWAT
var arm_len := 0.0               # طول الذراع (كتف -> رسغ) بالمتر العالمي، يُقاس مرة
var _stretched: Array = []       # [[bone, rest_pos], ...] لإرجاعها عند نزول السلاح
var _slave: WeaponArmIK


func _find(sk: Skeleton3D, base: String, exact_prefixes: bool) -> int:
	if exact_prefixes:
		for p in PREFIXES:
			var i := sk.find_bone(p + base)
			if i >= 0:
				return i
		return -1
	for i in sk.get_bone_count():
		if sk.get_bone_name(i).begins_with(base + "_"):
			return i
	return -1


## Beretta naming: R_arm_025 / R_forearm_027 / R_wrist_028 / R_point1_033 (index) / R_middle1 / R_ring1 / R_pink1.
func _ids_beretta(sk: Skeleton3D, side: String) -> Dictionary:
	var s := side + "_"
	var d := {"arm": _find(sk, s + "arm", false), "fore": _find(sk, s + "forearm", false), "hand": _find(sk, s + "wrist", false)}
	var nm := {"Index": "point", "Middle": "middle", "Ring": "ring", "Pinky": "pink"}
	for f in FINGERS:
		d[f] = [_find(sk, s + nm[f] + "1", false), _find(sk, s + nm[f] + "2", false),
				_find(sk, s + nm[f] + "3", false), _find(sk, s + nm[f] + "4", false)]
	d["Thumb"] = [_find(sk, s + "thumb1", false), _find(sk, s + "thumb2", false), _find(sk, s + "thumb3", false), _find(sk, s + "thumb4", false)]
	return d


func _ids(sk: Skeleton3D, side: String, exact: bool) -> Dictionary:
	var s := "Right" if side == "R" else "Left"
	if not exact and _find(sk, s + "Arm", false) < 0 and _find(sk, side + "_arm", false) >= 0:
		return _ids_beretta(sk, side)
	var d := {"arm": _find(sk, s + "Arm", exact), "fore": _find(sk, s + "ForeArm", exact), "hand": _find(sk, s + "Hand", exact)}
	for f in FINGERS:
		d[f] = [_find(sk, s + "Hand" + f + "1", exact), _find(sk, s + "Hand" + f + "2", exact),
				_find(sk, s + "Hand" + f + "3", exact), _find(sk, s + "Hand" + f + "4", exact)]
	# thumb: not part of FINGERS (not needed to be valid) but it must follow the gun model's thumb, otherwise it floats in the air
	d["Thumb"] = [_find(sk, s + "HandThumb1", exact), _find(sk, s + "HandThumb2", exact), _find(sk, s + "HandThumb3", exact), _find(sk, s + "HandThumb4", exact)]
	return d


func _valid(d: Dictionary) -> bool:
	if d["arm"] < 0 or d["fore"] < 0 or d["hand"] < 0:
		return false
	for f in FINGERS:
		for k in 3: # عظمة طرف الإصبع (4) اختيارية: بعض الشخصيات (Ch18) بلا عظام نهاية
			if d[f][k] < 0:
				return false
	return true


## موضع عظمة في سلسلة الإصبع؛ إن كانت (4) غير موجودة يُستكمل الطرف بمدّ آخر مقطع بنفس الاتجاه والطول.
func _tip(sk: Skeleton3D, ids: Array, k: int) -> Vector3:
	if ids[k] >= 0:
		return _wp(sk, ids[k])
	var a: Vector3 = _wp(sk, ids[k - 1])
	return a + (a - _wp(sk, ids[k - 2]))


## معرّف السكن المركّب على هيكل تمريرة SWAT (من meta على عقدة الهيكل الأصلي).
func _slave_skin() -> StringName:
	var n: Node = _slave
	while n != null:
		if n.name == SWAT_RIG_NODE and n.has_meta("skin_id"):
			return n.get_meta("skin_id")
		n = n.get_parent()
	return &"swat"


func _wp(sk: Skeleton3D, id: int) -> Vector3:
	return sk.global_transform * sk.get_bone_global_pose(id).origin


func _wb(sk: Skeleton3D, id: int) -> Basis:
	return (sk.global_transform.basis * sk.get_bone_global_pose(id).basis).orthonormalized()


func _set_wb(sk: Skeleton3D, id: int, wb: Basis) -> void:
	var par := sk.get_bone_parent(id)
	var pb := sk.global_transform.basis
	if par >= 0:
		pb = pb * sk.get_bone_global_pose(par).basis
	sk.set_bone_pose_rotation(id, (pb.orthonormalized().inverse() * wb.orthonormalized()).get_rotation_quaternion())


## إطار الكف من مواقع الأصابع (مستقل عن اتجاه محاور العظام في كل ملف).
func _hand_frame(sk: Skeleton3D, d: Dictionary) -> Basis:
	var h := _wp(sk, d["hand"])
	var y := (_wp(sk, d["Middle"][0]) - h).normalized()
	var a := _wp(sk, d["Index"][0]) - _wp(sk, d["Pinky"][0])
	var x := (a - y * a.dot(y)).normalized()
	return Basis(x, y, x.cross(y))


func _rotate_to(sk: Skeleton3D, id: int, from_dir: Vector3, to_dir: Vector3) -> void:
	if from_dir.length() < 0.0001 or to_dir.length() < 0.0001:
		return
	var q := Quaternion(from_dir.normalized(), to_dir.normalized())
	_set_wb(sk, id, Basis(q) * _wb(sk, id))


## التمريرة الثانية تنسخ كل معاملات الأساسي كل إطار (ويتوقف عملها تلقائياً حين يصير وزن الأساسي صفراً).
func _sync_from_master() -> bool:
	if master == null or not is_instance_valid(master) or not master.is_inside_tree():
		return false
	# The weapon skeleton changed (M4 <-> Beretta): the bone ids found for the old one are garbage for the new one, so re-resolve them.
	# (Without this the SWAT arms kept the first weapon's ids and every later grip was wrong.)
	if gun_skel != master.gun_skel or main_bone != master.main_bone:
		_ready_ids = false
	gun_skel = master.gun_skel
	rig = master.rig
	main_bone = master.main_bone
	aim_basis = master.aim_basis
	rot_offset = master.rot_offset
	weight = master.weight
	flash = master.flash
	flash_roll = master.flash_roll
	flash_scale = master.flash_scale
	muzzle_local = master.muzzle_local   # (was missing: the Beretta muzzle point never reached the SWAT pass, which then moved the flash ~1.5 m away every frame)
	shoulder_mid = master.shoulder_mid
	grip_mode = master.grip_mode
	grip_scale = master.grip_scale
	grip_anchor = master.grip_anchor
	grip_muzzle = master.grip_muzzle
	grip_hands = master.grip_hands
	aim_blend = master.aim_blend
	body_recoil = master.body_recoil
	body_shoulder = master.body_shoulder
	steady = master.steady
	fit_key = master.fit_key   # the SWAT pass fits its own hands (its arms / hands differ from Y Bot)
	pos_offset = master.pos_offset
	scale_mul = master.scale_mul
	return true


## يبحث عن هيكل SWAT الأصلي (إن كان السكن الحالي swat) ويركّب عليه تمريرة ثانية. يُستدعى مؤجّلاً.
func _ensure_slave(sk: Skeleton3D) -> void:
	if _slave != null and is_instance_valid(_slave) and _slave.is_inside_tree():
		return
	_slave = null
	var holder: Node = sk.get_parent()
	if holder == null:
		return
	var rn: Node = holder.get_node_or_null(NodePath(String(SWAT_RIG_NODE)))
	if rn == null:
		return
	var ss: Skeleton3D = null
	for n in rn.find_children("*", "Skeleton3D", true, false):
		ss = n as Skeleton3D
		break
	if ss == null:
		return
	var ex: Node = ss.get_node_or_null(NodePath(String(SLAVE_NAME)))
	if ex != null:
		_slave = ex as WeaponArmIK
		if _slave != null:
			_slave.master = self
		return
	_make_slave.call_deferred(ss)


func _make_slave(ss: Skeleton3D) -> void:
	if ss == null or not is_instance_valid(ss) or not ss.is_inside_tree():
		return
	if ss.get_node_or_null(NodePath(String(SLAVE_NAME))) != null:
		return
	var m := WeaponArmIK.new()
	m.name = String(SLAVE_NAME)
	m.master = self
	ss.add_child(m) # بعد SwatRetarget في الترتيب: يكتب فوق نسخة الذراعين
	_slave = m


## حمل بلا تصويب: كف السلاح اليمنى (الأصلية في موديل M4) تنطبق على كف اليد اليمنى في أنميشن Rifle_Idle (مكاناً واتجاهاً)،
## ثم يُحفظ المكان بالنسبة لعظمة الصدر. أثناء المشي/الجري لا نلتقط من اليد (تتأرجح) بل نبقي السلاح ثابتاً على الصدر.
func _rest_transform(sk: Skeleton3D, inv: Transform3D, kk: float, clear: float) -> Transform3D:
	var yr: Dictionary = _y["R"]
	var gr: Dictionary = _g["R"]
	if _spine == -2:
		_spine = _find(sk, "Spine2", true)
	var sx := Transform3D(sk.global_transform.basis.orthonormalized(), sk.global_transform.origin)
	if _spine >= 0:
		var gp: Transform3D = sk.get_bone_global_pose(_spine)
		if steady:
			if not _steady_had:
				_spine_frz = gp
			gp = _spine_frz
		sx = Transform3D((sk.global_transform.basis * gp.basis).orthonormalized(), sk.global_transform * gp.origin)
	var slot := 1 if (body != null and is_instance_valid(body) and bool(body.get("_is_crouched"))) else 0
	if (hold_live and not steady) or not _rest_have_slots[slot]:
		var fy: Basis = _hand_frame(sk, yr)
		var fg_local: Basis
		var pg_local: Vector3
		if grip_mode:
			# RPG / sniper: the right-hand grip pose is already in model space, so the weapon rides on the animated right hand (same as the M4)
			fg_local = (grip_hands["R"]["frame"] as Basis).orthonormalized()
			pg_local = grip_hands["R"]["pos"] as Vector3
		else:
			fg_local = inv.basis.orthonormalized() * _hand_frame(gun_skel, gr)
			pg_local = inv * _wp(gun_skel, gr["hand"])
		var tilt := Basis(Vector3.RIGHT, deg_to_rad(rest_tilt_deg)) if grip_mode else Basis()
		var bb: Basis = ((fy * fg_local.inverse()).orthonormalized() * tilt).scaled(Vector3.ONE * kk)
		var cap := Transform3D(bb.orthonormalized(), _wp(sk, yr["hand"]) - bb * pg_local)
		var want: Transform3D = sx.affine_inverse() * cap
		if not _rest_have_slots[slot]:
			_rest_slots[slot] = want
			_rest_have_slots[slot] = true
		else:
			var w: float = 1.0 - exp(-10.0 * get_process_delta_time())
			var rl: Transform3D = _rest_slots[slot]
			_rest_slots[slot] = Transform3D(Basis(rl.basis.get_rotation_quaternion().slerp(want.basis.get_rotation_quaternion(), w)), rl.origin.lerp(want.origin, w))
	var t: Transform3D = sx * _rest_slots[slot]
	var out := Transform3D(t.basis.orthonormalized().scaled(Vector3.ONE * kk), t.origin)
	if grip_mode and rest_pull > 0.0:
		var dd: Vector3 = sx.origin - out.origin
		dd.y = 0.0
		if dd.length() > 0.01:
			out.origin += dd.normalized() * minf(rest_pull, dd.length())
	if clear > 0.0:
		var f: Vector3 = aim_basis * Vector3(0.0, 0.0, -1.0)
		f.y = 0.0
		if f.length() > 0.001:
			out.origin += f.normalized() * clear
	return out


## Safety net: samples along the barrel must stay outside a simple body volume (legs/hips wider, chest, head). Pushes the whole weapon out horizontally.
func _keep_out(local_anchor: Vector3) -> void:
	if rig == null:
		return
	var sk := get_skeleton()
	if sk != null and _ko_ids.is_empty():
		for nm in ["Hips", "Spine1", "Spine2", "Neck"]:
			_ko_ids.append(_find(sk, nm, true))
	if sk == null or _ko_ids.size() < 4 or int(_ko_ids[0]) < 0 or int(_ko_ids[2]) < 0 or int(_ko_ids[3]) < 0:
		_keep_out_cylinder(local_anchor)
		return
	# the keep-out volume follows the REAL torso (hips -> chest -> neck), not the body root: when the run / aim clip twists or leans
	# the torso, the stock and receiver can no longer sink into the shoulder / chest.
	var hips := _wp(sk, _ko_ids[0])
	var chest := _wp(sk, _ko_ids[2])
	var neck := _wp(sk, _ko_ids[3])
	var segs := [[hips, chest, 0.20], [chest, neck, 0.165]]
	var a: Vector3 = rig.global_transform * local_anchor
	var m: Vector3 = muzzle_xf().origin
	var push := Vector3.ZERO
	for f in [-0.22, -0.1, 0.0, 0.15, 0.3, 0.5, 0.7, 0.9]:
		var w: Vector3 = a.lerp(m, f)
		for sg in segs:
			var p0: Vector3 = sg[0]
			var ab: Vector3 = (sg[1] as Vector3) - p0
			var tt := clampf((w - p0).dot(ab) / maxf(ab.length_squared(), 0.0001), 0.0, 1.0)
			var cp: Vector3 = p0 + ab * tt
			var r := Vector3(w.x - cp.x, 0.0, w.z - cp.z)
			var d := r.length()
			var rad: float = sg[2]
			if d >= rad:
				continue
			var dir := r / d if d > 0.001 else Vector3(m.x - a.x, 0.0, m.z - a.z).normalized()
			var cand := dir * (rad - d)
			if cand.length() > push.length():
				push = cand
	# smooth the correction (no popping when the clip changes)
	_ko_push = _ko_push.lerp(push, 0.5)
	if _ko_push.length() > 0.001:
		var t := rig.global_transform
		t.origin += _ko_push
		rig.global_transform = t


func _keep_out_cylinder(local_anchor: Vector3) -> void:
	if body == null or rig == null:
		return
	var a: Vector3 = rig.global_transform * local_anchor
	var m: Vector3 = muzzle_xf().origin
	var c: Vector3 = body.global_position
	var push := Vector3.ZERO
	for f in [0.3, 0.5, 0.7, 0.85, 1.0]:
		var w: Vector3 = a.lerp(m, f)
		var h: float = w.y - c.y
		if h < -0.1 or h > 1.9:
			continue
		var rad: float = 0.24 if h < 1.05 else (0.18 if h < 1.6 else 0.12)
		var r := Vector3(w.x - c.x, 0.0, w.z - c.z)
		var d := r.length()
		if d >= rad:
			continue
		var dir := r / d if d > 0.001 else Vector3(m.x - a.x, 0.0, m.z - a.z).normalized()
		var cand := dir * (rad - d)
		if cand.length() > push.length():
			push = cand
	if push != Vector3.ZERO:
		var t := rig.global_transform
		t.origin += push
		rig.global_transform = t


func _unstretch(sk: Skeleton3D) -> void:
	if _stretched.is_empty() or sk == null:
		return
	for e in _stretched:
		sk.set_bone_pose_position(int(e[0]), e[1])
	_stretched.clear()
	_st_cur.clear()


## يمدّ الذراع (كوع + رسغ) على امتداد العظمة بقدر ما يحتاجه الوصول إلى الهدف، بوزن الإمساك.
func _stretch_arm(sk: Skeleton3D, y: Dictionary, target: Vector3, bend := ARM_BEND, mx := STRETCH_MAX) -> void:
	var fa: int = y["fore"]
	var ha: int = y["hand"]
	var rf: Vector3 = sk.get_bone_rest(fa).origin
	var rh: Vector3 = sk.get_bone_rest(ha).origin
	var sc: float = sk.global_transform.basis.get_scale().x
	var base: float = (rf.length() + rh.length()) * sc
	if base < 0.0001:
		return
	var need: float = (target - _wp(sk, y["arm"])).length()
	var st: float = clampf(need / (bend * base), 1.0, mx)
	st = lerpf(1.0, st, clampf(weight, 0.0, 1.0))
	var prev: float = float(_st_cur.get(fa, 1.0))
	st = lerpf(prev, st, 1.0 - exp(-16.0 * get_process_delta_time()))
	_st_cur[fa] = st
	var known := false
	for e in _stretched:
		if int(e[0]) == fa:
			known = true
	if not known:
		_stretched.append([fa, rf])
		_stretched.append([ha, rh])
	sk.set_bone_pose_position(fa, rf * st)
	sk.set_bone_pose_position(ha, rh * st)


## ===== مانع دخول السلاح في الجسم (كل الأسلحة) =====
## الجذع = قطع ناقص أفقي حول محور (الحوض -> الرقبة). أي نقطة من جسم السلاح (بعد منطقة المؤخرة) تدخل فيه تُدفع للأمام حتى تخرج.
## BODY_FRONT: سماكة الصدر للأمام (م). BODY_SIDE: نصف العرض. BODY_SKIP: طول المؤخرة المسموح لها تلمس الكتف. BODY_MAX_PUSH: أقصى دفع.
const BODY_BLOCK := true
const BODY_FRONT := 0.20
const BODY_SIDE := 0.26
const BODY_SKIP := 0.24
const BODY_MAX_PUSH := 0.14
var _hips := -2
var _neck := -2
var _push_cur := 0.0


func _body_block(sk: Skeleton3D, local_anchor: Vector3) -> void:
	if not BODY_BLOCK:
		return
	if _hips == -2:
		_hips = _find(sk, "Hips", true)
		_neck = _find(sk, "Neck", true)
	if _hips < 0 or _neck < 0:
		return
	var fwd: Vector3 = aim_basis * Vector3(0.0, 0.0, -1.0)
	fwd.y = 0.0
	if fwd.length() < 0.001:
		return
	fwd = fwd.normalized()
	var side: Vector3 = fwd.cross(Vector3.UP)
	var hp := _wp(sk, _hips)
	var np := _wp(sk, _neck)
	if np.y - hp.y < 0.05:
		return
	var butt: Vector3 = rig.global_transform * local_anchor
	var tip: Vector3 = muzzle_xf().origin
	var length: float = (tip - butt).length()
	var need := 0.0
	if length > BODY_SKIP + 0.02:
		var dir: Vector3 = (tip - butt) / length
		for i in 9:
			var p: Vector3 = butt + dir * lerpf(BODY_SKIP, length, float(i) / 8.0)
			if p.y > np.y or p.y < hp.y:
				continue
			var c: Vector3 = hp.lerp(np, inverse_lerp(hp.y, np.y, p.y))
			var rel: Vector3 = p - c
			var f: float = rel.dot(fwd)
			if f < 0.0:
				continue
			var sx: float = rel.dot(side) / BODY_SIDE
			if absf(sx) >= 1.0:
				continue
			need = maxf(need, BODY_FRONT * sqrt(1.0 - sx * sx) - f)
	need = clampf(need, 0.0, BODY_MAX_PUSH)
	_push_cur = lerpf(_push_cur, need, 1.0 - exp(-20.0 * get_process_delta_time()))
	if _push_cur > 0.0005:
		rig.global_position += fwd * _push_cur


func _process_modification() -> void:
	var sk := get_skeleton()
	if master != null and not _sync_from_master():
		_unstretch(sk)
		return
	if sk == null or (gun_skel == null and not grip_mode) or rig == null or weight <= 0.001:
		_steady_had = false
		_unstretch(sk)
		return
	if master == null:
		_ensure_slave(sk)
	if not _ready_ids:
		_ready_ids = true
		for s in ["R", "L"]:
			_y[s] = _ids(sk, s, true)
			_g[s] = _ids(gun_skel, s, false) if gun_skel != null else {}
		var g_ok: bool = grip_mode or (_valid(_g["R"]) and _valid(_g["L"]))
		if not (_valid(_y["R"]) and _valid(_y["L"]) and g_ok):
			push_warning("WeaponArmIK: عظام الذراعين/الأصابع ناقصة (Y Bot أو موديل السلاح)")
			_y.clear()
		else:
			var y0: Dictionary = _y["R"]
			arm_len = (_wp(sk, y0["fore"]) - _wp(sk, y0["arm"])).length() + (_wp(sk, y0["hand"]) - _wp(sk, y0["fore"])).length()
	if _y.is_empty():
		return
	var yr: Dictionary = _y["R"]
	var gr: Dictionary = _g["R"]
	var k_now := grip_scale if grip_mode else _k
	var inv := rig.global_transform.affine_inverse()
	# نقطة التثبيت: مؤخرة البندقية (تتبع عظمة Main فتتحرك مع أنميشن الارتداد/التلقيم). مقاسة بفضاء الجذر المحلي حتى لا يتأثر بحجم الجذر الحالي → لا رعشة.
	var local_anchor: Vector3
	if grip_mode:
		local_anchor = grip_anchor
	elif main_bone >= 0:
		local_anchor = inv * (gun_skel.global_transform * (gun_skel.get_bone_global_pose(main_bone) * BUTT_LOCAL))
	else:
		local_anchor = inv * ((_wp(gun_skel, gr["arm"]) + _wp(gun_skel, _g["L"]["arm"])) * 0.5)
	if master == null:
		# الأساسي فقط يضع جذر السلاح؛ تمريرة SWAT تحل ذراعيها نحو نفس المكان.
		var mid := (_wp(sk, yr["arm"]) + _wp(sk, _y["L"]["arm"])) * 0.5
		if steady:
			if not _steady_had:
				_mid_frz = sk.global_transform.affine_inverse() * mid
			mid = sk.global_transform * _mid_frz
		# Crouch: the weapon hangs on the shoulders. If the animated shoulders stay higher than a crouched body can have them
		# (standing pose leaking through), the anchor is pulled down by the difference, so the weapon goes down WITH the player.
		# Self-correcting: when the crouch animation already lowers the shoulders enough, the drop stays 0.
		if body != null and is_instance_valid(body):
			var crouched := bool(body.get("_is_crouched"))
			var h_now: float = mid.y - body.global_position.y
			var upright: bool = not crouched and not bool(body.get("_rolling")) and not bool(body.get("_knocked")) \
					and not bool(body.get("_dead")) and body is CharacterBody3D and (body as CharacterBody3D).is_on_floor()
			if upright:
				if _stand_h <= 0.0:
					if h_now > 0.8:
						_stand_h = h_now
				elif h_now > _stand_h * STAND_ACCEPT:
					_stand_h = lerpf(_stand_h, h_now, 0.05)
			var drop_goal := 0.0
			if crouched:
				if _stand_h > 0.0:
					drop_goal = h_now - _stand_h * CROUCH_SHOULDER_RATIO
				drop_goal = clampf(maxf(drop_goal, h_now - CROUCH_SHOULDER_MAX_H), 0.0, 0.6)
			_crouch_drop = lerpf(_crouch_drop, drop_goal, 1.0 - exp(-12.0 * get_process_delta_time()))
			mid.y -= _crouch_drop
		shoulder_mid = mid
		var clear := 0.0
		if _slave != null and is_instance_valid(_slave) and _slave.is_inside_tree():
			clear = CharacterSkin.ik_value(_slave_skin(), "chest_clear", CHEST_CLEARANCE) # صدر SWAT أسمك: أبعد مؤخرة السلاح عنه وقت التصويب
		var b := aim_basis * Basis(Vector3.UP, PI) * rot_offset
		b = b.scaled(Vector3.ONE * k_now * scale_mul)
		var t_aim := Transform3D(b, mid + aim_basis * (pos_offset + Vector3(0.0, 0.0, -clear)) - b * local_anchor)
		var blend: float = 1.0 if gun_skel == null else clampf(aim_blend, 0.0, 1.0)
		# Shotgun carried: a real "low ready" in front of the body. The hand-driven carry pose pointed the long barrel down across the legs
		# and, while running, back into the chest. The stock stays at the shoulder and the muzzle is a little down and to the left.
		if grip_mode and fit_key == "shotgun":
			var rest := 1.0 - clampf(aim_blend, 0.0, 1.0)
			var lr := Basis(Vector3.UP, deg_to_rad(SHOTGUN_READY_YAW) * rest) * Basis(aim_basis.x.normalized(), deg_to_rad(-SHOTGUN_READY_DOWN) * rest)
			var butt_w: Vector3 = t_aim * local_anchor
			t_aim = Transform3D(lr * t_aim.basis, butt_w + lr * (t_aim.origin - butt_w))
			blend = 1.0   # do not mix with the hand-driven pose
		if blend >= 0.999:
			rig.global_transform = t_aim
		else:
			var t_rest := _rest_transform(sk, inv, k_now * scale_mul, clear)
			var q: Quaternion = t_rest.basis.orthonormalized().get_rotation_quaternion().slerp(t_aim.basis.orthonormalized().get_rotation_quaternion(), blend)
			rig.global_transform = Transform3D(Basis(q).scaled(Vector3.ONE * k_now * scale_mul), t_rest.origin.lerp(t_aim.origin, blend))
		_keep_out(local_anchor)
		_body_block(sk, local_anchor)
	if master == null and ads_blend > 0.001 and ads_cam != null and is_instance_valid(ads_cam):
		# ADS: the gun is squared up to the view (no hip-fire roll / yaw), then its sight line (a point on the barrel, lifted by the sight height)
		# is brought onto the middle of the screen at ads_depth.
		var rt_now := rig.global_transform
		var want_b := (aim_basis * Basis(Vector3.UP, PI) * ads_kick).scaled(Vector3.ONE * k_now * scale_mul)
		var q_now := rt_now.basis.orthonormalized().get_rotation_quaternion()
		var q_ads := want_b.orthonormalized().get_rotation_quaternion()
		var q_mix := q_now.slerp(q_ads, ads_blend)
		var piv: Vector3 = rt_now * local_anchor
		var nb := Basis(q_mix).scaled(Vector3.ONE * k_now * scale_mul)
		rig.global_transform = Transform3D(nb, piv - nb * local_anchor)
		var sight := _ads_sight(local_anchor)
		_ads_anchor = local_anchor
		var cb := ads_cam.global_basis
		var want := ads_cam.global_position + (-cb.z) * ads_depth
		# the arm-reach limit later pulls the weapon back; the lateral / vertical part of that is learned and pre-compensated (integral control)
		rig.global_position += ((want - sight) + cb.x * _ads_resid.x + cb.y * _ads_resid.y) * ads_blend
	if master == null and (wall_raise > 0.001 or carry.length_squared() > 0.01):
		# the whole weapon swings up around the stock; the hands, head clearance and reach passes below follow it
		var wt := rig.global_transform
		var piv_w: Vector3 = wt * local_anchor
		var rq := Basis(Vector3.UP, deg_to_rad(carry.y) * (1.0 - minf(wall_raise, 1.0))) * Basis(aim_basis.x.normalized(), deg_to_rad(WALL_RAISE_DEG * wall_raise + carry.x))
		rig.global_transform = Transform3D(rq * wt.basis, piv_w + rq * (wt.origin - piv_w) + aim_basis.z * WALL_PULL * wall_raise)
	if master == null and weight > 0.3:
		# final low-pass on the weapon transform (~25 ms): removes the pops that come from clip changes / keep-out / reach corrections,
		# without touching the intended sway and recoil
		var dts := get_process_delta_time()
		var tnow := rig.global_transform
		if _sm_valid and (tnow.origin - _sm_t.origin).length() < 0.35 and dts > 0.0:
			var ks := 1.0 - exp(-36.0 * dts)
			var qn := tnow.basis.orthonormalized().get_rotation_quaternion()
			var qo := _sm_t.basis.orthonormalized().get_rotation_quaternion()
			var sc := tnow.basis.get_scale()
			tnow = Transform3D(Basis(qo.slerp(qn, ks)).scaled(sc), _sm_t.origin.lerp(tnow.origin, ks))
			rig.global_transform = tnow
		_sm_t = tnow
		_sm_valid = true
	elif master == null:
		_sm_valid = false
	if master == null:
		_apply_body_recoil(sk)
	if master == null:
		_steady_had = steady
		_clear_hands_with_weapon(sk)
	if grip_mode and master == null:
		_fit_grip(sk)
	if master == null:
		_clear_head_shoulders(sk)
		_fit_reach(sk)   # last word on placement: both palms must be able to touch their grip points (no gun floating in the air)
	for s in ["R", "L"]:
		if grip_mode:
			_solve_grip(sk, _y[s], grip_hands[s], _l_pos if (s == "L" and _l_pos.is_finite()) else Vector3.INF)
		else:
			_solve_arm(sk, _y[s], _g[s], s == "L")
	_fit_tick(sk)
	if ads_blend < 0.01:
		_ads_resid = Vector2.ZERO
	if master == null and ads_blend > 0.5 and ads_cam != null and is_instance_valid(ads_cam):
		var fs := _ads_sight(_ads_anchor)
		var rel := ads_cam.global_basis.inverse() * (fs - ads_cam.global_position)
		dbg_ads = Vector3(rel.x, rel.y, -rel.z)
		_ads_resid.x = clampf(_ads_resid.x - rel.x * 0.5, -0.2, 0.2)
		_ads_resid.y = clampf(_ads_resid.y - rel.y * 0.5, -0.2, 0.2)   # where the sight ended up in camera space (x right, y up, z depth): x,y should be ~0
	if master == null and flash != null and flash.visible:
		flash.global_transform = muzzle_xf(flash_roll, flash_scale)   # only the main pass places the flash (the SWAT pass runs later and must not overwrite it)


## الفوهة الفعلية (من ميش M4): الاتجاه = محور -Z المحلي، المكان = أمام كاتم الوميض بسنتيمترين. roll/scale للوميض فقط.
func muzzle_xf(roll := 0.0, sc := 1.0) -> Transform3D:
	if grip_mode and rig != null:
		var rb := rig.global_transform.basis.orthonormalized()
		var fb := Basis.looking_at(rb * Vector3(0.0, 0.0, 1.0), rb * Vector3.UP) * Basis(Vector3(0.0, 0.0, 1.0), roll) * Basis.from_scale(Vector3.ONE * sc)
		return Transform3D(fb, rig.global_transform * grip_muzzle)
	if muzzle_local.is_finite() and rig != null and main_bone < 0:
		var rb2 := rig.global_transform.basis.orthonormalized()
		var fb2 := Basis.looking_at(rb2 * Vector3(0.0, 0.0, 1.0), rb2 * Vector3.UP) * Basis(Vector3(0.0, 0.0, 1.0), roll) * Basis.from_scale(Vector3.ONE * sc)
		var ml: Vector3 = muzzle_local
		# the Beretta's slide (and the whole gun) recoils in its Fire animation: the flash / bullet start must travel with it, not stay in the air
		if muzzle_follow != null and is_instance_valid(muzzle_follow) and muzzle_follow.is_inside_tree() and rig.is_inside_tree():
			ml += rig.global_transform.affine_inverse() * muzzle_follow.global_position - muzzle_follow_rest
		return Transform3D(fb2, rig.global_transform * ml)
	if gun_skel == null or main_bone < 0:
		return Transform3D(aim_basis.scaled(Vector3.ONE * sc), shoulder_mid + aim_basis * (pos_offset + Vector3(0.0, 0.0, -0.8)))
	var bp := gun_skel.get_bone_global_pose(main_bone)
	var gt := gun_skel.global_transform
	var muzzle_w: Vector3 = gt * (bp * MUZZLE_LOCAL)
	var butt_w: Vector3 = gt * (bp * BUTT_LOCAL)
	# barrel axis = the bone's Z axis, with its sign chosen so it always points from the stock to the muzzle (never backwards)
	var fwd: Vector3 = (gt.basis * bp.basis * Vector3(0.0, 0.0, 1.0)).normalized()
	if fwd.dot(muzzle_w - butt_w) < 0.0:
		fwd = -fwd
	var up: Vector3 = (gt.basis * bp.basis * Vector3(0.0, 1.0, 0.0)).normalized()
	if absf(fwd.dot(up)) > 0.98:
		up = Vector3.UP
	var fb := Basis.looking_at(fwd, up) * Basis(Vector3(0.0, 0.0, 1.0), roll) * Basis.from_scale(Vector3.ONE * sc)
	return Transform3D(fb, muzzle_w)


## LEFT_GRIP_BACK: تُقرَّب اليد اليسرى من المؤخرة على غطاء السلاح (م)، فلا تحتاج مداً فوق طاقة الذراع وتبقى ماسكة أثناء الحركة.
const LEFT_GRIP_BACK := 0.05


## Where a palm has to be so that it really touches the weapon (non-grip weapons: the model's own wrist bones).
func _nongrip_target(g: Dictionary, left: bool) -> Vector3:
	var tgt: Vector3 = _wp(gun_skel, g["hand"])
	if left and main_bone >= 0:
		var bw: Vector3 = gun_skel.global_transform * (gun_skel.get_bone_global_pose(main_bone) * BUTT_LOCAL)
		var back: Vector3 = bw - muzzle_xf().origin
		if back.length() > 0.01:
			tgt += back.normalized() * LEFT_GRIP_BACK
	return tgt


func _solve_arm(sk: Skeleton3D, y: Dictionary, g: Dictionary, left := false) -> void:
	var side := "L" if left else "R"
	var off: Vector3 = rig.global_transform.basis * (fit_off[side] as Vector3)
	var curl: Array = fit_curl[side] if fit_curl.has(side) else []
	_solve_arm_to(sk, y, _nongrip_target(g, left) + off, _wp(gun_skel, g["fore"]) + off, _hand_frame(gun_skel, g), g, curl)


## Palm target of one side for the weapon in use (grip mode or model-bone mode).
func _grip_target(side: String) -> Vector3:
	if grip_mode:
		var p: Vector3 = grip_hands[side]["pos"]
		if side == "L" and _l_pos.is_finite():
			p = _l_pos
		return rig.global_transform * (p + (fit_off[side] as Vector3))   # same point the arm is solved to (_solve_grip)
	return _nongrip_target(_g[side], side == "L") + rig.global_transform.basis * (fit_off[side] as Vector3)   # same as _solve_arm


## ===== Tube vs head / neck / shoulders (RPG, sniper) =====
## The launcher axis (butt end -> muzzle) must stay at least grip_clear[bone] metres away from these bone centres (= bone radius + tube radius), otherwise the
## tube sinks into the head or the shoulder (worst while running, when the weapon is frozen on the chest). The whole weapon is pushed out (smoothed).
## Set per weapon in RpgGrip.apply / SniperGrip.apply. Tune the numbers there: bigger = further from the body.
var grip_back := Vector3.ZERO      # butt end of the tube (model space)
var grip_clear: Dictionary = {}    # bone name ("Head", "Neck", "LeftShoulder", "RightShoulder") -> minimum axis distance (m)
var _clear_push := Vector3.ZERO


func _render_skeleton(sk: Skeleton3D) -> Skeleton3D:
	if _slave != null and is_instance_valid(_slave) and _slave.is_inside_tree() and not _slave._y.is_empty():
		var ss := _slave.get_skeleton()
		if ss != null:
			return ss
	return sk


func _clear_head_shoulders(sk: Skeleton3D) -> void:
	if not grip_mode or grip_clear.is_empty() or rig == null:
		_clear_push = _clear_push.lerp(Vector3.ZERO, 0.5)
		return
	var rs: Skeleton3D = _render_skeleton(sk)
	var gt := rig.global_transform
	var a: Vector3 = gt * grip_back
	var b: Vector3 = gt * grip_muzzle
	var pts := {}
	for nm in grip_clear:
		var bi := _find(rs, String(nm), true)
		if bi >= 0:
			pts[nm] = _wp(rs, bi)
	var shift := Vector3.ZERO
	for it in 3:
		for nm in pts:
			var pt: Vector3 = pts[nm]
			var cp: Vector3 = Geometry3D.get_closest_point_to_segment(pt, a + shift, b + shift)
			var d: float = pt.distance_to(cp)
			var want: float = float(grip_clear[nm])
			if d < want:
				var dir: Vector3 = (cp - pt) / d if d > 0.001 else Vector3.UP
				shift += dir * (want - d)
	_clear_push = _clear_push.lerp(shift.limit_length(0.25), 1.0 - exp(-18.0 * get_process_delta_time()))
	if _clear_push.length() > 0.0005:
		rig.global_position += _clear_push


## NO AIR GRIPPING (all weapons, every pose, every skin): the arms have a maximum reach (SWAT arms are ~30% shorter than Y Bot's, the pistol / carry poses
## were tuned for the long arms). If a palm target is further from its shoulder than the arm can reach, the WHOLE weapon is moved towards that shoulder
## by exactly the missing distance, so the palm always lands on the weapon. The right hand (trigger / grip) has the last word.
const REACH_SLACK := 0.012
func _fit_reach(sk: Skeleton3D) -> void:
	if rig == null or _y.is_empty() or (gun_skel == null and not grip_mode):
		return
	var asl: WeaponArmIK = _slave if (_slave != null and is_instance_valid(_slave) and _slave.is_inside_tree() and not _slave._y.is_empty()) else null
	var ask: Skeleton3D = asl.get_skeleton() if asl != null else sk
	var ys: Dictionary = asl._y if asl != null else _y
	if ask == null or ys.is_empty():
		return
	# Both palms must reach their grip points at the same time. Moving the weapon for one hand used to push the other hand out of
	# reach (R, L, R in one pass), so under movement / recoil one hand let go. Now the weapon moves by the AVERAGE of the needed
	# corrections, repeated until both hands reach (or the pass count runs out).
	for _pass in 14:
		var fix_sum := Vector3.ZERO
		var n_bad := 0
		var worst := 0.0
		for side in ["R", "L"]:
			var yy: Dictionary = ys[side]
			var shoulder: Vector3 = _wp(ask, yy["arm"])
			var reach: float
			if asl != null:
				reach = (asl.arm_len if asl.arm_len > 0.01 else arm_len * 0.7) * (STRETCH_MAX - 0.04)
			else:
				reach = arm_len
			reach -= REACH_SLACK
			var tgt: Vector3 = _grip_target(side)
			var d: float = tgt.distance_to(shoulder)
			if d > reach and reach > 0.05:
				fix_sum += (shoulder - tgt) / d * (d - reach)
				n_bad += 1
				worst = maxf(worst, d - reach)
		if n_bad == 0 or worst < 0.002:
			break
		rig.global_position += fix_sum / float(n_bad) * (1.0 if _pass < 12 else 0.5)


## Grip mode: hand target / elbow hint / palm frame / finger curls come from the data table (RpgGrip.gd), not from model bones.
var muzzle_follow: Node3D = null            # node whose animated movement the muzzle point follows (Beretta slide)
var muzzle_follow_rest := Vector3.ZERO      # its position in rig space at rest
var grip_err := [0.0, 0.0]   # [R, L] metres between each palm and the point of the weapon it should hold
var _l_pos := Vector3.INF   # left-hand grip point actually used (slid back along the weapon when the arm cannot reach)


## No air gripping: if the right hand cannot reach its grip the whole weapon is moved to the hand, and the left hand slides back along the weapon until it is within reach (still on the gun).
func _fit_grip(sk: Skeleton3D) -> void:
	var gt := rig.global_transform
	var yr: Dictionary = _y["R"]
	var yl: Dictionary = _y["L"]
	var r := _wp(sk, yr["arm"])
	var reach_r := (_wp(sk, yr["fore"]) - r).length() + (_wp(sk, yr["hand"]) - _wp(sk, yr["fore"])).length() - 0.02
	# The palm really goes to pos + fit_off (see _solve_grip), so the reach test must use the same point. Before, fit_off was
	# left out: a baked offset of a few cm put the palm out of reach and the hand let go of the weapon.
	var off_r: Vector3 = fit_off["R"] as Vector3
	var off_l: Vector3 = fit_off["L"] as Vector3
	var tr: Vector3 = gt * ((grip_hands["R"]["pos"] as Vector3) + off_r)
	var ex := (tr - r).length() - reach_r
	if ex > 0.0:
		gt.origin += (r - tr).normalized() * ex
		rig.global_transform = gt
	var rl := _wp(sk, yl["arm"])
	var reach_l := (_wp(sk, yl["fore"]) - rl).length() + (_wp(sk, yl["hand"]) - _wp(sk, yl["fore"])).length() - 0.02
	var pl: Vector3 = grip_hands["L"]["pos"]
	# Exact slide distance (not 2 cm steps), then smoothed: at the limit of the arm the grip used to jump back and forth every frame (left hand shake).
	var z := pl.z
	if (gt * (Vector3(pl.x, pl.y, z) + off_l) - rl).length() > reach_l:
		var lo := 0.2
		var hi := pl.z
		for i in 10:
			var m := (lo + hi) * 0.5
			if (gt * (Vector3(pl.x, pl.y, m) + off_l) - rl).length() > reach_l:
				hi = m
			else:
				lo = m
		z = lo
	if _l_pos.is_finite() and absf(_l_pos.z - z) < 0.15:   # a bigger gap = weapon switch: no smoothing
		z = lerpf(_l_pos.z, z, 1.0 - exp(-10.0 * get_process_delta_time()))
	_l_pos = Vector3(pl.x, pl.y, z)


func _solve_grip(sk: Skeleton3D, y: Dictionary, h: Dictionary, pos_override := Vector3.INF) -> void:
	var gt := rig.global_transform
	var fb: Basis = gt.basis.orthonormalized() * (h["frame"] as Basis)
	var side := "R" if y == _y.get("R") else "L"
	var base_pos: Vector3 = h["pos"] as Vector3 if not pos_override.is_finite() else pos_override
	var curl: Array = fit_curl[side] if fit_curl.has(side) else h["curl"]
	_solve_arm_to(sk, y, gt * (base_pos + (fit_off[side] as Vector3)), gt * (h["pole"] as Vector3), fb, {}, curl)


## ===== Hand/elbow protection: the hands (and elbows) can never go inside the player's torso, whatever the weapon or animation =====
## Torso = ellipse around the hips->neck axis, facing taken from the shoulders (works with any model facing). Radii in metres.
## SWAT has a thicker chest, so its front radius is bigger. Increase HAND_* if a hand still sinks in; decrease if hands float off the body.
const HAND_PROTECT := true
const HAND_FRONT := 0.20
const HAND_FRONT_SWAT := 0.25
const HAND_BACK := 0.17
const HAND_SIDE := 0.27
const HAND_MARGIN := 0.03
const ELBOW_FRONT := 0.15
const ELBOW_BACK := 0.12
const ELBOW_SIDE := 0.19


func _push_out_of_torso(sk: Skeleton3D, p: Vector3, front: float, back: float, side: float, margin: float) -> Vector3:
	if not HAND_PROTECT or _y.is_empty():
		return p
	if _hips == -2:
		_hips = _find(sk, "Hips", true)
		_neck = _find(sk, "Neck", true)
	if _hips < 0 or _neck < 0:
		return p
	var hp := _wp(sk, _hips)
	var np := _wp(sk, _neck)
	if np.y - hp.y < 0.05 or p.y > np.y - 0.14 or p.y < hp.y - 0.05:
		return p   # above the shoulder line the arm root is allowed
	var right: Vector3 = _wp(sk, _y["R"]["arm"]) - _wp(sk, _y["L"]["arm"])
	right.y = 0.0
	if right.length() < 0.01:
		return p
	right = right.normalized()
	var fwd: Vector3 = Vector3.UP.cross(right).normalized()
	var c: Vector3 = hp.lerp(np, clampf(inverse_lerp(hp.y, np.y, p.y), 0.0, 1.0))
	var rel: Vector3 = p - c
	var f: float = rel.dot(fwd)
	var s_: float = rel.dot(right)
	var rf: float = (front if f >= 0.0 else back) + margin
	var rs: float = side + margin
	var n: float = sqrt((f / rf) * (f / rf) + (s_ / rs) * (s_ / rs))
	if n >= 1.0:
		return p
	if n < 0.001:
		f = rf
		s_ = 0.0
	else:
		f /= n
		s_ /= n
	return Vector3(c.x, p.y, c.z) + fwd * f + right * s_


var _hand_push := Vector3.ZERO


## Hands must stay ON the weapon, so when a gripping hand would sink into the torso the whole weapon is moved out (smoothed), not the hand.
func _clear_hands_with_weapon(sk: Skeleton3D) -> void:
	if rig == null or _y.is_empty():
		return
	var front: float = CharacterSkin.ik_value(_slave_skin(), "hand_front", HAND_FRONT_SWAT) if (_slave != null and is_instance_valid(_slave) and _slave.is_inside_tree()) else HAND_FRONT
	var best := Vector3.ZERO
	for s in ["R", "L"]:
		var tgt := Vector3.INF
		if grip_mode:
			if grip_hands.has(s):
				tgt = rig.global_transform * (grip_hands[s]["pos"] as Vector3)
		elif gun_skel != null and _g.has(s):
			tgt = _wp(gun_skel, _g[s]["hand"])
		if not tgt.is_finite():
			continue
		var d: Vector3 = _push_out_of_torso(sk, tgt, front, HAND_BACK, HAND_SIDE, HAND_MARGIN) - tgt
		if d.length() > best.length():
			best = d
	best = best.limit_length(0.2)
	_hand_push = _hand_push.lerp(best, 1.0 - exp(-18.0 * get_process_delta_time()))
	if _hand_push.length() > 0.0005:
		rig.global_position += _hand_push


func _solve_arm_to(sk: Skeleton3D, y: Dictionary, target: Vector3, pole: Vector3, fg: Basis, g: Dictionary, curl: Array) -> void:
	var side := "R" if y == _y.get("R") else "L"
	if fit_rot[side] != Quaternion.IDENTITY and rig != null:
		var rb := rig.global_transform.basis.orthonormalized()
		fg = rb * Basis(fit_rot[side] as Quaternion) * rb.inverse() * fg
	if master != null:
		_stretch_arm(sk, y, target)
	else:
		_stretch_arm(sk, y, target, 0.995, MAIN_STRETCH_MAX)   # only when out of reach: a slightly longer arm instead of letting go
	var ids: Array = [y["arm"], y["fore"], y["hand"]]
	var orig: Array = []
	for i in ids:
		orig.append(sk.get_bone_pose_rotation(i))
	var r := _wp(sk, y["arm"])
	var m := _wp(sk, y["fore"])
	var e := _wp(sk, y["hand"])
	var l1 := (m - r).length()
	var l2 := (e - m).length()
	var to_t := target - r
	var d := clampf(to_t.length(), absf(l1 - l2) + 0.01, l1 + l2 - 0.005)
	var u := to_t.normalized()
	var pd := (pole - r) - u * (pole - r).dot(u)
	if pd.length() < 0.001:
		pd = Vector3.DOWN
	pd = pd.normalized()
	var ca := clampf((l1 * l1 + d * d - l2 * l2) / (2.0 * l1 * d), -1.0, 1.0)
	var elbow := r + u * (l1 * ca) + pd * (l1 * sqrt(maxf(0.0, 1.0 - ca * ca)))
	_rotate_to(sk, y["arm"], m - r, elbow - r)
	m = _wp(sk, y["fore"])
	e = _wp(sk, y["hand"])
	_rotate_to(sk, y["fore"], e - m, (r + u * d) - m)
	# دوران الكف: نطابق إطار الكف مع إطار كف الموديل (بعد حل الذراع)
	var fy := _hand_frame(sk, y)
	var hand_b := _wb(sk, y["hand"])
	_set_wb(sk, y["hand"], fg * fy.inverse() * hand_b)
	if curl.is_empty():
		_curl_fingers(sk, y, g)
		_pose_thumb(sk, y, g)
	else:
		_curl_table(sk, y, curl)
		if not g.is_empty():
			_pose_thumb(sk, y, g)
		else:
			_thumb_to_fit(sk, y, side)
	grip_err[0 if y == _y.get("R") else 1] = (target - _wp(sk, y["hand"])).length()   # residual after the solve: how far the palm is from its grip point (diagnostics / test)
	for i in ids.size():
		sk.set_bone_pose_rotation(ids[i], (orig[i] as Quaternion).slerp(sk.get_bone_pose_rotation(ids[i]), weight))


## نفس زوايا انحناء أصابع الموديل تُطبَّق على أصابع Y Bot (حول محور عرض الكف).
func _curl_fingers(sk: Skeleton3D, y: Dictionary, g: Dictionary) -> void:
	var fy := _hand_frame(sk, y)
	var axis := fy.x
	var axis_g := _hand_frame(gun_skel, g).x
	for f in FINGERS:
		var gi: Array = g[f]
		var yi: Array = y[f]
		var prev_g := (_wp(gun_skel, gi[0]) - _wp(gun_skel, g["hand"])).normalized()
		for j in 3:
			var dg := (_tip(gun_skel, gi, j + 1) - _wp(gun_skel, gi[j])).normalized()
			var ang := prev_g.signed_angle_to(dg, axis_g)
			prev_g = dg
			# اتجاه المقطع السابق عند Y Bot بعد التحديث
			var pdir: Vector3 = (_wp(sk, yi[0]) - _wp(sk, y["hand"])).normalized() if j == 0 else (_wp(sk, yi[j]) - _wp(sk, yi[j - 1])).normalized()
			var cur := (_tip(sk, yi, j + 1) - _wp(sk, yi[j])).normalized()
			var delta := pdir.signed_angle_to(cur, axis)
			_set_wb(sk, yi[j], Basis(axis, ang - delta) * _wb(sk, yi[j]))


## Same as _curl_fingers, but the joint angles (radians, 4 fingers x 3 joints) come from a table.
func _curl_table(sk: Skeleton3D, y: Dictionary, curl: Array) -> void:
	var axis := _hand_frame(sk, y).x
	for fi in FINGERS.size():
		var yi: Array = y[FINGERS[fi]]
		for j in 3:
			var pdir: Vector3 = (_wp(sk, yi[0]) - _wp(sk, y["hand"])).normalized() if j == 0 else (_wp(sk, yi[j]) - _wp(sk, yi[j - 1])).normalized()
			var cur := (_tip(sk, yi, j + 1) - _wp(sk, yi[j])).normalized()
			var delta := pdir.signed_angle_to(cur, axis)
			_set_wb(sk, yi[j], Basis(axis, float(curl[fi][j]) - delta) * _wb(sk, yi[j]))


## Thumb: each segment of Y Bot's thumb takes the direction of the gun model's thumb segment (palms are already aligned),
## so the thumb wraps the grip exactly like the model's hand instead of staying in the animation's pose (it used to float / point out).
func _pose_thumb(sk: Skeleton3D, y: Dictionary, g: Dictionary) -> void:
	if gun_skel == null or not y.has("Thumb") or not g.has("Thumb"):
		return
	var yt: Array = y["Thumb"]
	var gt: Array = g["Thumb"]
	for j in 3:
		if int(yt[j]) < 0 or int(gt[j]) < 0:
			return
	for j in 3:
		var dg := (_tip(gun_skel, gt, j + 1) - _wp(gun_skel, gt[j])).normalized()
		var cur := (_tip(sk, yt, j + 1) - _wp(sk, yt[j])).normalized()
		_rotate_to(sk, yt[j], cur, dg)


## ===== Automatic grip fit (palm touches the weapon, every finger closes until its tip touches, the thumb rests on the weapon) =====
## The first time a weapon is aimed, the palms are moved onto the real mesh surface and the fingers are closed one by one until each fingertip
## touches the mesh. The result (offsets in weapon space + finger angles + thumb contact point) is cached per weapon, so the hands are exactly
## on the weapon for any weapon / model with no hand-tuned numbers. Takes ~40 frames, then costs nothing.
var dbg_palm := {}
var body_recoil := Vector3.ZERO     # x: gun pushed back (m), y: muzzle climb (deg), z: roll (deg) - the spring state of the current weapon
var ads_blend := 0.0                 # 0..1 first-person ADS
var ads_cam: Camera3D
var ads_sight_h := 0.06
var ads_depth := 0.34
var ads_frac := 0.42
var ads_back := 0.45
var _ads_resid := Vector2.ZERO
var dbg_ads := Vector3.ZERO
var _ko_ids: Array = []
var _ko_push := Vector3.ZERO
var _sm_t := Transform3D.IDENTITY
var _sm_valid := false
var _ads_anchor := Vector3.ZERO
var fit_key := ""                                   # weapon id (set by the weapon controller)
var fit_off := {"R": Vector3.ZERO, "L": Vector3.ZERO}   # weapon-space palm correction
var fit_rot := {"R": Quaternion.IDENTITY, "L": Quaternion.IDENTITY}   # weapon-space palm rotation correction
var fit_curl := {}                                  # side -> 4x3 finger angles (overrides the data table / model angles)
var fit_thumb := {"R": Vector3.INF, "L": Vector3.INF}   # weapon-space point the thumb tip rests on
static var _fit_cache := {}
var _fit_cur := ""
var _fit_phase := 0
var _fit_variant := 0      # 0 = keep the table's palm orientation, 1 = orient the palm to the surface; the better one wins per hand
var _fit_resA := {}
var _fit_iter := 0
var _fit_sub := 0
var _fit_pts := {}          # side -> PackedVector3Array (weapon space, near that hand)
var _fit_sign := {"R": 1.0, "L": 1.0}
var _fit_amt := {"R": [0.0, 0.0, 0.0, 0.0], "L": [0.0, 0.0, 0.0, 0.0]}
var _fit_fin_done := {"R": [false, false, false, false], "L": [false, false, false, false]}
var _fit_dp0 := {"R": 0.0, "L": 0.0}
## true: weapons without baked data (GripFitData.gd) are fitted live the first time they are aimed (hands visibly settle for ~1 s). false: only baked data is used.
const FIT_RUNTIME := false
## where each palm must be (weapon space, metres: x right, y up, z towards the muzzle). Read off the ruler views (tools/anim_test gv_* steps). Where missing, the old table position is kept.
const FIT_ANCHORS := {
	"akm": {"L": Vector3(0.0, -0.050, 0.46)},
	"uzi": {"R": Vector3(0.0, -0.125, 0.20), "L": Vector3(0.0, -0.045, 0.34)},
	"shotgun": {"R": Vector3(0.0, -0.105, 0.31)},
}
const FIT_GAP_PALM := 0.026
const FIT_GAP_TIP := 0.007
const FIT_PATTERN := [0.85, 1.15, 0.85]
const FIT_FINGERS: Array[String] = ["Index", "Middle", "Ring", "Pinky"]


func _fit_table(side: String) -> Array:
	var t: Array = []
	for f in 4:
		var a: float = float(_fit_amt[side][f]) * float(_fit_sign[side])
		t.append([FIT_PATTERN[0] * a, FIT_PATTERN[1] * a, FIT_PATTERN[2] * a])
	return t


func _fit_palm(sk: Skeleton3D, y: Dictionary) -> Vector3:
	var p := _wp(sk, y["hand"])
	for f in FIT_FINGERS:
		p += _wp(sk, y[f][0])
	return p / 5.0


func _fit_tip(sk: Skeleton3D, y: Dictionary, f: String) -> Vector3:
	return _tip(sk, y[f], 3)


func _fit_nearest(side: String, wp: Vector3, rt: Transform3D) -> Array:
	var best := 1e9
	var bp := wp
	var inv := rt.affine_inverse()
	var lp := inv * wp
	# compare in weapon space (cheap), convert the distance with the weapon scale
	var sc: float = rt.basis.get_scale().x
	for v in (_fit_pts[side] as PackedVector3Array):
		var d := lp.distance_squared_to(v)
		if d < best:
			best = d
			bp = v
	return [sqrt(best) * sc, rt * bp]


func _fit_collect(sk: Skeleton3D) -> bool:
	if rig == null or _y.is_empty():
		return false
	var rt := rig.global_transform
	var inv := rt.affine_inverse()
	var all := PackedVector3Array()
	for n in rig.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null or not mi.is_visible_in_tree() or mi.skin != null:
			continue
		var gt := inv * mi.global_transform
		var faces := mi.mesh.get_faces()
		var i := 0
		while i < faces.size():
			all.append(gt * faces[i])
			i += 4
	if all.size() < 50:
		return false
	for side in ["R", "L"]:
		var pc := inv * _fit_palm(sk, _y[side])
		var near := PackedVector3Array()
		var rad := 0.32 / maxf(rt.basis.get_scale().x, 0.01)
		for v in all:
			if v.distance_to(pc) < rad:
				near.append(v)
		if near.size() < 20:
			return false
		_fit_pts[side] = near
	return true


func _fit_reset_state() -> void:
	fit_off = {"R": Vector3.ZERO, "L": Vector3.ZERO}
	fit_rot = {"R": Quaternion.IDENTITY, "L": Quaternion.IDENTITY}
	fit_curl = {}
	fit_thumb = {"R": Vector3.INF, "L": Vector3.INF}
	_fit_phase = 0
	_fit_iter = 0
	_fit_sub = 0
	_fit_amt = {"R": [0.0, 0.0, 0.0, 0.0], "L": [0.0, 0.0, 0.0, 0.0]}
	_fit_fin_done = {"R": [false, false, false, false], "L": [false, false, false, false]}
	_fit_sign = {"R": 1.0, "L": 1.0}


## Called every frame after both arms were solved (main pass only).
func _fit_tick(sk: Skeleton3D) -> void:
	if fit_key == "" or _y.is_empty() or rig == null:
		return
	# the rendered skeleton is the one that must be fitted: when the SWAT pass is active, the main pass does not fit
	if master == null and _slave != null and is_instance_valid(_slave) and _slave.is_inside_tree() and not _slave._y.is_empty():
		return
	var ckey := fit_key + ("|s" if master != null else "|m")
	if ckey != _fit_cur:
		_fit_cur = ckey
		_fit_reset_state()
		if not _fit_cache.has(ckey) and GripFitData.has_fit(ckey) and OS.get_environment("GRIPFIT_REBAKE") == "":
			_fit_cache[ckey] = GripFitData.decode(GripFitData.get_fit(ckey))   # baked offline (no runtime fitting, no hand twitching)
		if _fit_cache.has(ckey):
			var c: Dictionary = _fit_cache[ckey]
			fit_rot = (c["rot"] as Dictionary).duplicate()
			fit_off = (c["off"] as Dictionary).duplicate()
			fit_rot = (c["rot"] as Dictionary).duplicate()
			fit_curl = (c["curl"] as Dictionary).duplicate(true)
			fit_thumb = (c["thumb"] as Dictionary).duplicate()
			_fit_phase = 0
		elif FIT_RUNTIME or MeshBank.editor_run() or OS.get_environment("GRIPFIT_REBAKE") != "":   # من المحرر: السلاح الناقص يتخبز تلقائياً
			_fit_phase = 1
			_fit_iter = -6   # let the weapon settle into the aim pose first
		else:
			_fit_phase = 0
	if _fit_phase == 0:
		if OS.is_debug_build() and _fit_pts.has("R") and Engine.get_process_frames() % 20 == 0:
			var rt0 := rig.global_transform
			dbg_palm = {}
			for sd in ["R", "L"]:
				var tl := []
				for fn in FIT_FINGERS:
					tl.append(snappedf(float(_fit_nearest(sd, _fit_tip(sk, _y[sd], fn), rt0)[0]), 0.001))
				var thb: Array = _y[sd]["Thumb"] if _y[sd].has("Thumb") else []
				if thb.size() == 4 and int(thb[2]) >= 0:
					tl.append(snappedf(float(_fit_nearest(sd, _tip(sk, thb, 3), rt0)[0]), 0.001))
				dbg_palm[sd] = {"palm": snappedf(float(_fit_nearest(sd, _fit_palm(sk, _y[sd]), rt0)[0]), 0.001), "tips": tl}
		return
	if aim_blend < 0.98 or weight < 0.95 or steady:
		return
	_fit_iter += 1
	if _fit_iter < 0:
		return
	if _fit_iter == 0:
		if not _fit_collect(sk):
			_fit_phase = 0   # skinned / empty model: leave the tuned grip as it is
			return
		_fit_apply_anchors(sk)
	var rt := rig.global_transform
	var rbi := rt.basis.inverse()
	match _fit_phase:
		1:   # palms onto the surface
			var worst := 0.0
			for side in ["R", "L"]:
				var r := _fit_nearest(side, _fit_palm(sk, _y[side]), rt)
				var err: float = float(r[0]) - FIT_GAP_PALM
				worst = maxf(worst, absf(err))
				var dirw: Vector3 = ((r[1] as Vector3) - _fit_palm(sk, _y[side])).normalized()
				var off: Vector3 = fit_off[side] + rbi * (dirw * err * 0.65)
				if off.length() * rt.basis.get_scale().x > 0.22:
					off = off.normalized() * 0.22 / rt.basis.get_scale().x
				fit_off[side] = off
			if worst < 0.004 or _fit_iter > 18:
				_fit_phase = 2
				_fit_sub = 0
		2:   # which curl sign closes the hand (left/right frames are mirrored): try +0.6 and -0.6, keep the one that brings the fingertip closest to the palm
			if _fit_sub == 0:
				for side in ["R", "L"]:
					_fit_sign[side] = 1.0
					_fit_amt[side] = [0.6, 0.6, 0.6, 0.6]
					fit_curl[side] = _fit_table(side)
			elif _fit_sub == 1:
				for side in ["R", "L"]:
					_fit_dp0[side] = _fit_tip(sk, _y[side], "Middle").distance_to(_fit_palm(sk, _y[side]))   # distance with +0.6
					_fit_sign[side] = -1.0
					fit_curl[side] = _fit_table(side)
			else:
				for side in ["R", "L"]:
					var dm := _fit_tip(sk, _y[side], "Middle").distance_to(_fit_palm(sk, _y[side]))   # distance with -0.6
					_fit_sign[side] = 1.0 if float(_fit_dp0[side]) <= dm else -1.0
					_fit_amt[side] = [0.0, 0.0, 0.0, 0.0]
					fit_curl[side] = _fit_table(side)
				_fit_phase = 5 if _fit_variant == 1 else 3
				_fit_iter = 0
			_fit_sub += 1
		5:   # palm orientation: the palm side of the hand turns to face the closest weapon surface (palm position follows)
			var worst5 := 0.0
			for side in ["R", "L"]:
				var pcw := _fit_palm(sk, _y[side])
				var rr := _fit_nearest(side, pcw, rt)
				var u: Vector3 = ((rr[1] as Vector3) - pcw).normalized()
				var npv: Vector3 = _hand_frame(sk, _y[side]).z * float(_fit_sign[side])
				var q := Quaternion(npv.normalized(), u)
				var ang := q.get_angle()
				worst5 = maxf(worst5, ang)
				var qs := Quaternion.IDENTITY.slerp(q, 0.5)
				var rbo := rt.basis.orthonormalized()
				var ql: Quaternion = (rbo.inverse() * Basis(qs) * rbo).get_rotation_quaternion()
				var tot: Quaternion = (ql * (fit_rot[side] as Quaternion)).normalized()
				if tot.get_angle() > 1.1:
					tot = Quaternion.IDENTITY.slerp(tot, 1.1 / tot.get_angle())
				fit_rot[side] = tot
				var err5: float = float(rr[0]) - FIT_GAP_PALM
				var off5: Vector3 = fit_off[side] + rt.basis.inverse() * (u * err5 * 0.5)
				if off5.length() * rt.basis.get_scale().x > 0.22:
					off5 = off5.normalized() * 0.22 / rt.basis.get_scale().x
				fit_off[side] = off5
			if worst5 < 0.06 or _fit_iter > 16:
				_fit_phase = 3
				_fit_iter = 0
				for side in ["R", "L"]:
					_fit_amt[side] = [0.2, 0.2, 0.2, 0.2]
					fit_curl[side] = _fit_table(side)
		3:   # close each finger until its tip touches
			var all_done := true
			for side in ["R", "L"]:
				for f in 4:
					if _fit_fin_done[side][f]:
						continue
					var tipw := _fit_tip(sk, _y[side], FIT_FINGERS[f])
					var r2 := _fit_nearest(side, tipw, rt)
					if float(r2[0]) <= FIT_GAP_TIP or float(_fit_amt[side][f]) >= 1.05:
						_fit_fin_done[side][f] = true
					else:
						_fit_amt[side][f] = float(_fit_amt[side][f]) + 0.07
						all_done = false
				fit_curl[side] = _fit_table(side)
			if all_done or _fit_iter > 30:
				_fit_phase = 4
		4:   # thumb: rests on the closest weapon surface point (if there is one within reach)
			for side in ["R", "L"]:
				var yt: Array = _y[side]["Thumb"] if _y[side].has("Thumb") else []
				if yt.size() == 4 and int(yt[2]) >= 0:
					var tp := _tip(sk, yt, 3)
					var r3 := _fit_nearest(side, tp, rt)
					fit_thumb[side] = rt.affine_inverse() * (r3[1] as Vector3) if float(r3[0]) < 0.10 else Vector3.INF
			var score := {}
			for side in ["R", "L"]:
				var sc := 0.0
				for f in FIT_FINGERS:
					sc += float(_fit_nearest(side, _fit_tip(sk, _y[side], f), rt)[0])
				var thb: Array = _y[side]["Thumb"] if _y[side].has("Thumb") else []
				if thb.size() == 4 and int(thb[2]) >= 0:
					sc += float(_fit_nearest(side, _tip(sk, thb, 3), rt)[0]) * 0.5
				score[side] = sc
			if _fit_variant == 0:
				_fit_resA = {"rot": fit_rot.duplicate(), "off": fit_off.duplicate(), "curl": fit_curl.duplicate(true), "thumb": fit_thumb.duplicate(), "score": score}
				_fit_variant = 1
				_fit_reset_state()
				_fit_phase = 1
				_fit_iter = 0
				return
			for side in ["R", "L"]:
				if float(_fit_resA["score"][side]) <= float(score[side]):
					fit_rot[side] = _fit_resA["rot"][side]
					fit_off[side] = _fit_resA["off"][side]
					fit_curl[side] = _fit_resA["curl"][side]
					fit_thumb[side] = _fit_resA["thumb"][side]
			_fit_cache[ckey] = {"rot": fit_rot.duplicate(), "off": fit_off.duplicate(), "curl": fit_curl.duplicate(true), "thumb": fit_thumb.duplicate()}
			_fit_phase = 0
			_fit_variant = 0
			if MeshBank.editor_run():
				GripFitData.save_fit(ckey, GripFitData.encode(_fit_cache[ckey]))   # خبز تلقائي
			if OS.is_debug_build():
				print("GRIPFITJSON ", ckey, " ", JSON.stringify(GripFitData.encode(_fit_cache[ckey])))
				print("GRIPFIT ", ckey, " rot=", fit_rot, " off=", fit_off, " amt=", _fit_amt, " sign=", _fit_sign)


## Thumb of grip-table weapons: bends toward the stored contact point (cyclic descent, small steps, bounded).
func _thumb_to_fit(sk: Skeleton3D, y: Dictionary, side: String) -> void:
	var tl: Vector3 = fit_thumb.get(side, Vector3.INF)
	if not tl.is_finite() or not y.has("Thumb") or rig == null:
		return
	var yt: Array = y["Thumb"]
	for j in 3:
		if int(yt[j]) < 0:
			return
	var target: Vector3 = rig.global_transform * tl
	for pass_i in 2:
		for j in [2, 1, 0]:
			var jp := _wp(sk, yt[j])
			var cur := _tip(sk, yt, 3) - jp
			var want := target - jp
			if cur.length() < 0.001 or want.length() < 0.001:
				continue
			var q := Quaternion(cur.normalized(), want.normalized())
			var ang := q.get_angle()
			if ang > 0.6:
				q = Quaternion(q.get_axis(), 0.6)
			_set_wb(sk, yt[j], Basis(Quaternion.IDENTITY.slerp(q, 0.7)) * _wb(sk, yt[j]))


## The point of the weapon that must sit on the camera's centre ray in ADS: on the bore axis, `ads_back` behind the muzzle (rear sight),
## lifted by the sight height. Works for every weapon model because it only uses the muzzle frame.
func _ads_sight(local_anchor: Vector3) -> Vector3:
	var mx := muzzle_xf()
	var back: Vector3 = mx.basis.z.normalized()
	if back.dot(ads_cam.global_basis.z) < 0.0:
		back = -back
	return mx.origin + back * ads_back + mx.basis.y.normalized() * ads_sight_h


## Moves each palm to its anchor (the right place on the weapon: pistol grip / fore-end) before the surface fit refines it.
func _fit_apply_anchors(sk: Skeleton3D) -> void:
	var base_id := fit_key
	if not FIT_ANCHORS.has(base_id):
		return
	var inv := rig.global_transform.affine_inverse()
	for side in FIT_ANCHORS[base_id]:
		var palm_l: Vector3 = inv * _fit_palm(sk, _y[side])
		fit_off[side] = (FIT_ANCHORS[base_id][side] as Vector3) - palm_l + (fit_off[side] as Vector3)


## Per-shot body recoil: the shot travels through the shoulder into the chest. Spine / chest lean back with the muzzle climb, roll with the gun's roll,
## the shoulder girdle is pushed back; strength follows the weapon's own recoil spring (so a shotgun hits much harder than an Uzi).
func _apply_body_recoil(sk: Skeleton3D) -> void:
	var br := body_recoil
	if (absf(br.x) + absf(br.y) + absf(br.z)) < 0.0005 or weight < 0.05:
		return
	var rightv: Vector3 = aim_basis.x.normalized()
	var fwdv: Vector3 = -aim_basis.z.normalized()
	var lean: float = deg_to_rad(br.y * 0.55 + br.x * 60.0) * weight   # pitch back: muzzle climb + recoil push
	var roll: float = deg_to_rad(br.z * 0.35) * weight
	var spine := ["Spine", "Spine1", "Spine2"]
	var wts := [0.22, 0.34, 0.44]
	for i in 3:
		var id := _find(sk, spine[i], true)
		if id < 0:
			continue
		var b := _wb(sk, id)
		b = Basis(rightv, lean * float(wts[i])) * Basis(fwdv, roll * float(wts[i])) * b
		_set_wb(sk, id, b)
	# shoulder girdle: right clavicle pushed back by the shot (the stock sits in the right shoulder)
	var cl := _find(sk, "RightShoulder", true)
	if cl >= 0:
		var a: float = deg_to_rad(body_shoulder) * weight
		_set_wb(sk, cl, Basis(fwdv, -a * 0.35) * Basis(Vector3.UP, -a) * _wb(sk, cl))   # back and slightly up
