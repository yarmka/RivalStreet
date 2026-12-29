class_name RiderSkinFix
extends SkeletonModifier3D
## يشتغل بعد SwatRetarget: أطوال أطراف السكن تختلف عن Y Bot، فنعيد IK بعظمتين حتى تقع
## كفوف وأقدام السكن على نفس أماكن Y Bot (المقبض، الدعاسة، الأرض).

var source: Skeleton3D
var weight := 1.0
var error := 0.0   # أكبر خطأ متبقٍّ بالمتر (للفحص)

const LIMBS := [["LeftArm", "LeftForeArm", "LeftHand"], ["RightArm", "RightForeArm", "RightHand"],
	["LeftUpLeg", "LeftLeg", "LeftFoot"], ["RightUpLeg", "RightLeg", "RightFoot"]]


func _process_modification() -> void:
	var sk := get_skeleton()
	if sk == null or source == null or weight <= 0.001:
		return
	error = 0.0
	for limb in LIMBS:
		var ids: Array[int] = []
		for n in limb:
			ids.append(CharacterSkin._find_bone(sk, n))
		var src := CharacterSkin._find_bone(source, limb[2])
		if src < 0 or ids.has(-1):
			continue
		var inv := sk.global_transform.affine_inverse()
		var want: Vector3 = inv * (source.global_transform * source.get_bone_global_pose(src).origin)
		var a := sk.get_bone_global_pose(ids[0])
		var m := sk.get_bone_global_pose(ids[1])
		var e := sk.get_bone_global_pose(ids[2])
		var end_basis := e.basis
		var target := e.origin.lerp(want, weight)
		var l1 := a.origin.distance_to(m.origin)
		var l2 := m.origin.distance_to(e.origin)
		var to := target - a.origin
		var d := clampf(to.length(), absf(l1 - l2) + 0.01, l1 + l2 - 0.001)
		var u := to.normalized()
		var pole := (m.origin - a.origin) - u * (m.origin - a.origin).dot(u)
		pole = pole.normalized()
		var ca := clampf((l1 * l1 + d * d - l2 * l2) / (2.0 * l1 * d), -1.0, 1.0)
		var mid := a.origin + u * (l1 * ca) + pole * (l1 * sqrt(maxf(0.0, 1.0 - ca * ca)))
		_turn(sk, ids[0], m.origin - a.origin, mid - a.origin)
		var m2 := sk.get_bone_global_pose(ids[1]).origin
		var e2 := sk.get_bone_global_pose(ids[2]).origin
		_turn(sk, ids[1], e2 - m2, a.origin + u * d - m2)
		var end := sk.get_bone_global_pose(ids[2])
		end.basis = end_basis
		sk.set_bone_global_pose(ids[2], end)
		error = maxf(error, sk.get_bone_global_pose(ids[2]).origin.distance_to(want))


func _turn(sk: Skeleton3D, bone: int, from: Vector3, to: Vector3) -> void:
	var g := sk.get_bone_global_pose(bone)
	g.basis = Basis(Quaternion(from.normalized(), to.normalized())) * g.basis
	sk.set_bone_global_pose(bone, g)
