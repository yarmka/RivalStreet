extends "res://player/movement/HandIKModifier.gd"
## Section 8: draws a wall contact (hand on the surface, or shoulder leaning on it). Owner and puppets use the same code and the
## same numbers (EnvContact.gd). It blends by itself and drops the contact when nobody refreshes it, so nothing can get stuck.
## side 0 = left, 1 = right. mode 0 = none, 1 = hand, 2 = shoulder.

const T = preload("res://player/movement/MovementTuning.gd")

var _mode: Array[int] = [0, 0]
var _point: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _normal: Array[Vector3] = [Vector3.BACK, Vector3.BACK]
var _until_ms: int = 0
var _hand_w: Array[float] = [0.0, 0.0]
var _lean_w: Array[float] = [0.0, 0.0]
var _hand_p: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _hand_n: Array[Vector3] = [Vector3.BACK, Vector3.BACK]
var _last_us: int = 0


func set_contact(flags: int, pl: Vector3, nl: Vector3, pr: Vector3, nr: Vector3, ttl: float) -> void:
	_mode = [flags & 3, (flags >> 2) & 3]
	_point = [pl, pr]
	_normal = [nl, nr]
	_until_ms = Time.get_ticks_msec() + int(ttl * 1000.0)


func clear() -> void:
	_mode = [0, 0]
	_until_ms = 0
	_hand_w = [0.0, 0.0]
	_lean_w = [0.0, 0.0]
	_last_us = 0


func apply_now() -> void:
	var sk: Skeleton3D = get_skeleton()
	if sk == null or influence <= 0.0:
		return
	var alive: bool = Time.get_ticks_msec() < _until_ms
	if not alive and _hand_w[0] + _hand_w[1] + _lean_w[0] + _lean_w[1] <= 0.0:
		_last_us = 0
		return
	if not _resolved:
		_resolve(sk)
	if _ids.size() != BONES.size():
		return
	var now: int = Time.get_ticks_usec()
	var dt: float = minf(float(now - _last_us) / 1000000.0, 0.1) if _last_us != 0 else 0.016
	_last_us = now
	var xf: Transform3D = sk.global_transform
	var sk_basis: Basis = sk.global_basis.orthonormalized()
	var sk_inv: Basis = sk_basis.inverse()
	var across: Vector3 = (xf * sk.get_bone_global_pose(_ids[3]).origin) - (xf * sk.get_bone_global_pose(_ids[0]).origin)
	if across.length() > 0.001:
		char_right = across.normalized()

	# shoulder first: it moves the arms
	for s in 2:
		var lean: bool = alive and _mode[s] == 2
		_lean_w[s] = move_toward(_lean_w[s], 1.0 if lean else 0.0, dt * T.CONTACT_LEAN_RATE)
		if _lean_w[s] <= 0.0:
			continue
		var shoulder: Vector3 = xf * sk.get_bone_global_pose(_ids[s * 3]).origin
		var gap: float = (shoulder - _point[s]).dot(_normal[s]) - T.CONTACT_SHOULDER_PAD
		var into := Vector3(-_normal[s].x, 0.0, -_normal[s].z)
		if gap <= 0.0 or gap > 0.4 or into.length() < 0.01:
			continue
		var axis: Vector3 = Vector3.UP.cross(into.normalized()).normalized()
		var angle: float = minf(gap / 0.45, T.CONTACT_LEAN_MAX) * smoothstep(0.0, 1.0, _lean_w[s])
		for part: Array in [["Spine", 0.5], ["Spine1", 0.5], ["Neck", -0.8]]:
			var id: int = _bone(sk, part[0])
			if id >= 0:
				_rotate_world(sk, id, Quaternion(axis, angle * float(part[1])), sk_basis, sk_inv)

	for s in 2:
		var b: int = s * 3
		var shoulder: Vector3 = xf * sk.get_bone_global_pose(_ids[b]).origin
		var elbow: Vector3 = xf * sk.get_bone_global_pose(_ids[b + 1]).origin
		var wrist: Vector3 = xf * sk.get_bone_global_pose(_ids[b + 2]).origin
		var reach: float = shoulder.distance_to(elbow) + elbow.distance_to(wrist)
		var want: bool = alive and _mode[s] == 1 and (shoulder - _point[s]).dot(_normal[s]) <= reach * 1.1
		if want:
			var k: float = 1.0 if _hand_w[s] <= 0.0 else 1.0 - exp(-T.CONTACT_MOVE_RATE * dt)
			_hand_p[s] = _hand_p[s].lerp(_point[s], k)
			_hand_n[s] = _hand_n[s].slerp(_normal[s], k).normalized() if _hand_w[s] > 0.0 else _normal[s].normalized()
		_hand_w[s] = move_toward(_hand_w[s], 1.0 if want else 0.0, dt * T.CONTACT_BLEND_RATE)
		if _hand_w[s] <= 0.0:
			continue
		var w: float = smoothstep(0.0, 1.0, _hand_w[s])
		# the point of the wall straight across from the shoulder, every frame: the hand glides with the body, it never stays behind
		var from: Vector3 = shoulder + Vector3.DOWN * T.CONTACT_HAND_DROP
		var on_wall: Vector3 = from - _hand_n[s] * (from - _hand_p[s]).dot(_hand_n[s])
		var goal: Vector3 = wrist.lerp(on_wall + _hand_n[s] * T.CONTACT_HAND_PAD, w)
		if goal.distance_to(wrist) < 0.0005:
			continue
		_solve_arm(sk, _ids[b], _ids[b + 1], _ids[b + 2], shoulder, elbow, wrist, goal, sk_basis, sk_inv, xf, s)
		_flatten_hand(sk, _ids[b + 2], _hand_n[s], w, sk_basis, sk_inv, xf)


## Fingers up along the surface.
func _flatten_hand(sk: Skeleton3D, hand: int, normal: Vector3, w: float, sk_basis: Basis, sk_inv: Basis, xf: Transform3D) -> void:
	var kids: PackedInt32Array = sk.get_bone_children(hand)
	if kids.is_empty():
		return
	var finger: int = kids[0]
	for c in kids:
		if sk.get_bone_name(c).contains("Middle"):
			finger = c
	var cur: Vector3 = (xf * sk.get_bone_global_pose(finger).origin) - (xf * sk.get_bone_global_pose(hand).origin)
	var up: Vector3 = Vector3.UP - normal * normal.y
	if cur.length() < 0.001 or up.length() < 0.001 or cur.normalized().dot(up.normalized()) < -0.98:
		return
	var q: Quaternion = Quaternion.IDENTITY.slerp(Quaternion(cur.normalized(), up.normalized()), w * 0.85)
	_rotate_world(sk, hand, q, sk_basis, sk_inv)


func _bone(sk: Skeleton3D, short: String) -> int:
	for p in PREFIXES:
		var id: int = sk.find_bone(p + short)
		if id >= 0:
			return id
	return -1
