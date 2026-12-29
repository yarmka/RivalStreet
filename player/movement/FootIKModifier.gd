extends SkeletonModifier3D
## Foot IK, the part that bends the legs. Runs after the animation and after HeadLook / StepUp, before PoseCache.
## player/movement/FootIK.gd measures the ground and sets the inputs below; this class only does the skeleton work:
##   1. for each foot: how much it is "planted" in the animation (a foot swinging in the air is never pulled to the ground)
##   2. the hips go down when a foot must reach lower ground
##   3. two-bone IK (thigh + shin) moves each ankle to the ground height, the knee keeps the bend direction the animation gave it
##   4. the foot tilts to the ground slope
## Everything is computed in world space and converted per bone (same method as HeadLookModifier), so the FBX bone axes do not matter.

const T = preload("res://player/movement/MovementTuning.gd")
const PREFIXES: Array[String] = ["mixamorig_", "mixamorig:", "mixamorig", ""]
const BONES: Array[String] = ["Hips", "LeftUpLeg", "LeftLeg", "LeftFoot", "RightUpLeg", "RightLeg", "RightFoot"]

# ---- inputs (set by FootIK.gd every frame)
var weight: float = 0.0                          # 0..1 master amount
var delta_y: Array[float] = [0.0, 0.0]           # ground height under each foot minus ground under the body (world m, + = higher)
var normal: Array[Vector3] = [Vector3.UP, Vector3.UP]
var char_forward: Vector3 = Vector3.FORWARD      # bend direction when a leg is perfectly straight
# ---- outputs (read by FootIK.gd)
var anim_ankle: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]   # world position of each ankle as the animation left it
var leg_length: float = 0.9                      # world metres, hip to ankle
var pelvis_offset: float = 0.0                   # current hips shift in world metres (<= 0)
var ready_ok: bool = false
var anim_toe: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]     # world position of each toe bone (= ankle when there is none)
var _toe_ids: Array[int] = []
var _lock_yaw: Array[float] = [0.0, 0.0]         # world yaw each planted foot keeps
var _yaw_locked: Array[bool] = [false, false]

var _ids: Array[int] = []
var _resolved: bool = false
var _written: Array[Quaternion] = [Quaternion.IDENTITY, Quaternion.IDENTITY]   # thigh rotation we wrote last, per leg
var _has_written: Array[bool] = [false, false]
var _h0: Array[float] = [-1.0, -1.0]             # rest height of each ankle above the skeleton origin (world m)
var _tilt: Array[Quaternion] = [Quaternion.IDENTITY, Quaternion.IDENTITY]
var _lock: Array[Vector2] = [Vector2.ZERO, Vector2.ZERO]   # world XZ where each planted foot is held
var _locked: Array[bool] = [false, false]


func reset_state() -> void:
	pelvis_offset = 0.0
	_tilt = [Quaternion.IDENTITY, Quaternion.IDENTITY]
	_locked = [false, false]
	_yaw_locked = [false, false]


func _process_modification_with_delta(delta: float) -> void:
	_once(delta)


func _process_modification() -> void:
	_once(get_process_delta_time())


## The skeleton may run its modifiers more than once per frame (one pass with delta 0, one with the real delta) and each pass starts
## from the animated pose, so nothing here is skipped by frame. A pass that starts from a pose we already corrected (the engine did
## not reset it) is detected in apply_now() and skipped, so the correction can never be applied twice.
func _once(delta: float) -> void:
	apply_now(delta)


func _resolve(sk: Skeleton3D) -> void:
	_resolved = true
	_ids.clear()
	for bone_name in BONES:
		var id: int = -1
		for prefix in PREFIXES:
			id = sk.find_bone(prefix + bone_name)
			if id >= 0:
				break
		if id < 0:
			_ids.clear()
			return
		_ids.append(id)
	_toe_ids.clear()
	for toe_name in ["LeftToeBase", "RightToeBase"]:
		var toe: int = -1
		for prefix in PREFIXES:
			toe = sk.find_bone(prefix + toe_name)
			if toe >= 0:
				break
		_toe_ids.append(toe)


func apply_now(delta: float) -> void:
	var sk: Skeleton3D = get_skeleton()
	if sk == null or influence <= 0.0:
		return
	if not _resolved:
		_resolve(sk)
	if _ids.size() != BONES.size():
		return
	ready_ok = true
	for s in 2:   # the pose still holds our own correction from the previous pass: do not correct it again
		if _has_written[s] and sk.get_bone_pose_rotation(_ids[1 + s * 3]).is_equal_approx(_written[s]):
			return
	var xf: Transform3D = sk.global_transform
	var sk_basis: Basis = sk.global_basis.orthonormalized()
	var sk_inv: Basis = sk_basis.inverse()
	var unit: float = maxf(sk.global_basis.get_scale().y, 0.000001)   # world metres per skeleton unit
	var floor_y: float = sk.global_position.y

	# what the animation did (measured BEFORE any correction)
	var foot_basis: Array[Basis] = []
	var leg_sum: float = 0.0
	for s in 2:
		var b: int = 1 + s * 3
		var hip: Vector3 = xf * sk.get_bone_global_pose(_ids[b]).origin
		var knee: Vector3 = xf * sk.get_bone_global_pose(_ids[b + 1]).origin
		var ankle: Vector3 = xf * sk.get_bone_global_pose(_ids[b + 2]).origin
		anim_ankle[s] = ankle
		anim_toe[s] = xf * sk.get_bone_global_pose(_toe_ids[s]).origin if _toe_ids.size() == 2 and _toe_ids[s] >= 0 else ankle
		leg_sum += hip.distance_to(knee) + knee.distance_to(ankle)
		foot_basis.append(sk.get_bone_global_pose(_ids[b + 2]).basis.orthonormalized())
		if _h0[s] < 0.0:
			_h0[s] = maxf((xf * sk.get_bone_global_rest(_ids[b + 2]).origin).y - floor_y, 0.0)
	leg_length = maxf(leg_sum * 0.5, 0.05)

	# amount of correction per foot (0 for a foot that swings in the air)
	var eff: Array[float] = [0.0, 0.0]
	var plant: Array[float] = [0.0, 0.0]
	var max_off: float = T.IK_MAX_OFFSET * leg_length
	for s in 2:
		var above: float = anim_ankle[s].y - floor_y - _h0[s]
		plant[s] = 1.0 - smoothstep(T.IK_PLANT_LO * leg_length, T.IK_PLANT_HI * leg_length, above)
		var up_or_down: float = clampf(delta_y[s], -max_off, max_off)
		# higher ground lifts a swinging foot too (it clears the tread instead of popping onto it when it lands)
		eff[s] = up_or_down * (1.0 if up_or_down > 0.0 else plant[s]) * weight

	# hips: down by the lowest reach (never up)
	var pelvis_target: float = 0.0
	if T.IK_PELVIS_ENABLED:
		pelvis_target = minf(0.0, minf(eff[0], eff[1]))
	pelvis_offset = lerpf(pelvis_offset, pelvis_target, 1.0 - exp(-T.IK_PELVIS_SMOOTH * delta))
	if absf(pelvis_offset) < 0.0003 and pelvis_target == 0.0:
		pelvis_offset = 0.0
	var any_work: bool = pelvis_offset != 0.0 or absf(eff[0]) > 0.0005 or absf(eff[1]) > 0.0005 \
			or _tilt[0] != Quaternion.IDENTITY or _tilt[1] != Quaternion.IDENTITY
	if weight <= 0.0 and not any_work:
		return
	if pelvis_offset != 0.0:
		var hips: int = _ids[0]
		var drop_skeleton: Vector3 = sk_inv * (Vector3.UP * pelvis_offset) / unit
		var hips_parent: int = sk.get_bone_parent(hips)
		if hips_parent >= 0:
			drop_skeleton = sk.get_bone_global_pose(hips_parent).basis.orthonormalized().inverse() * drop_skeleton
		sk.set_bone_pose_position(hips, sk.get_bone_pose_position(hips) + drop_skeleton)

	for s in 2:
		var b: int = 1 + s * 3
		var up_id: int = _ids[b]
		var knee_id: int = _ids[b + 1]
		var foot_id: int = _ids[b + 2]
		var hip: Vector3 = xf * sk.get_bone_global_pose(up_id).origin
		var knee: Vector3 = xf * sk.get_bone_global_pose(knee_id).origin
		var ankle: Vector3 = xf * sk.get_bone_global_pose(foot_id).origin
		var goal_xz := Vector2(ankle.x, ankle.z)
		if T.IK_LOCK_ENABLED:
			goal_xz = _lock_goal(s, Vector2(anim_ankle[s].x, anim_ankle[s].z), plant[s])
		var goal := Vector3(goal_xz.x, anim_ankle[s].y + eff[s], goal_xz.y)
		if goal.distance_to(ankle) > 0.0005:
			_solve_leg(sk, up_id, knee_id, foot_id, hip, knee, ankle, goal, sk_basis, sk_inv, xf)
			_written[s] = sk.get_bone_pose_rotation(up_id)
			_has_written[s] = true
		else:
			_has_written[s] = false
		# foot: keeps the animation's own orientation, plus a tilt to the ground slope
		var want: Quaternion = Quaternion.IDENTITY
		var tilt_goal := Quaternion.IDENTITY
		var n: Vector3 = normal[s].normalized()
		if plant[s] > 0.0 and weight > 0.0 and n.y > 0.01:
			var full := Quaternion(Vector3.UP, n)
			var angle: float = full.get_angle()
			var limit: float = deg_to_rad(T.IK_MAX_TILT_DEG)
			var share: float = minf(1.0, limit / maxf(angle, 0.0001)) * T.IK_FOOT_ALIGN * plant[s] * weight
			tilt_goal = Quaternion.IDENTITY.slerp(full, share)
		_tilt[s] = _tilt[s].slerp(tilt_goal, 1.0 - exp(-T.IK_TILT_SMOOTH * delta))
		if _tilt[s].get_angle() < 0.002:
			_tilt[s] = Quaternion.IDENTITY
		want = _tilt[s] * Quaternion(Vector3.UP, _yaw_hold(s, plant[s]))
		var parent_basis: Basis = sk.get_bone_global_pose(knee_id).basis.orthonormalized()
		var desired: Basis = sk_inv * Basis(want) * sk_basis * foot_basis[s]
		sk.set_bone_pose_rotation(foot_id, (parent_basis.inverse() * desired).get_rotation_quaternion())


## FOOT PLANTING: while a foot is planted in the animation it is held at one world spot, so it does not slide when the animated stride and the
## real speed disagree (turning, sudden stop, speed changes). Holding is limited to IK_LOCK_MAX_SLIP (x leg length): past that the spot is dragged
## along, so the leg never over-stretches and the remaining difference shows as a small, smooth slip instead of a pop.
func _lock_goal(s: int, anim_xz: Vector2, plant_amount: float) -> Vector2:
	if weight <= 0.001:
		_locked[s] = false
		return anim_xz
	if plant_amount >= T.IK_LOCK_ON:
		if not _locked[s]:
			_locked[s] = true
			_lock[s] = anim_xz
	elif plant_amount < T.IK_LOCK_OFF:
		_locked[s] = false
	if not _locked[s]:
		return anim_xz
	var off: Vector2 = _lock[s] - anim_xz
	var max_slip: float = T.IK_LOCK_MAX_SLIP * leg_length
	if off.length() > max_slip:
		_lock[s] = anim_xz + off.normalized() * max_slip
		off = _lock[s] - anim_xz
	var k: float = clampf(smoothstep(T.IK_LOCK_OFF, T.IK_LOCK_ON, plant_amount) * T.IK_LOCK_STRENGTH * weight, 0.0, 1.0)
	return anim_xz + off * k


## A planted foot keeps pointing the same way while the body turns over it (up to IK_LOCK_MAX_YAW_DEG). Returns the counter-turn.
func _yaw_hold(s: int, plant_amount: float) -> float:
	var f: Vector3 = anim_toe[s] - anim_ankle[s]
	if not T.IK_LOCK_ENABLED or weight <= 0.001 or plant_amount < T.IK_LOCK_OFF or Vector2(f.x, f.z).length() < 0.01:
		_yaw_locked[s] = false
		return 0.0
	var now_yaw: float = atan2(f.x, f.z)
	if not _yaw_locked[s]:
		if plant_amount >= T.IK_LOCK_ON:
			_yaw_locked[s] = true
			_lock_yaw[s] = now_yaw
		return 0.0
	var limit: float = deg_to_rad(T.IK_LOCK_MAX_YAW_DEG)
	var off: float = angle_difference(now_yaw, _lock_yaw[s])
	if absf(off) > limit:
		off = clampf(off, -limit, limit)
		_lock_yaw[s] = now_yaw + off
	return off * smoothstep(T.IK_LOCK_OFF, T.IK_LOCK_ON, plant_amount) * weight


## Two-bone IK in world space. Moves the ankle to `goal`; the knee bends towards the side it already bent to.
func _solve_leg(sk: Skeleton3D, up_id: int, knee_id: int, foot_id: int, hip: Vector3, knee: Vector3, ankle: Vector3, goal: Vector3, \
		sk_basis: Basis, sk_inv: Basis, xf: Transform3D) -> void:
	var upper: float = hip.distance_to(knee)
	var lower: float = knee.distance_to(ankle)
	if upper < 0.001 or lower < 0.001:
		return
	var to_goal: Vector3 = goal - hip
	var d: float = clampf(to_goal.length(), absf(upper - lower) + 0.01, (upper + lower) * 0.999)
	var u: Vector3 = to_goal.normalized()
	if to_goal.length() < 0.0001:
		return
	# bend direction: the way the knee sticks out of the hip-ankle line now
	var cur_axis: Vector3 = (ankle - hip).normalized()
	var pole: Vector3 = (knee - hip) - cur_axis * (knee - hip).dot(cur_axis)
	if pole.length() < 0.01 * (upper + lower):
		pole = char_forward
	pole = pole - u * pole.dot(u)
	if pole.length() < 0.0001:
		return
	pole = pole.normalized()
	var a: float = (upper * upper - lower * lower + d * d) / (2.0 * d)
	var h: float = sqrt(maxf(upper * upper - a * a, 0.0))
	var new_knee: Vector3 = hip + u * a + pole * h
	# thigh: swing the hip->knee direction onto the new one
	var q1 := Quaternion((knee - hip).normalized(), (new_knee - hip).normalized())
	_rotate_world(sk, up_id, q1, sk_basis, sk_inv)
	# shin: swing knee->ankle (read again: the thigh moved it) onto knee->goal
	var ankle1: Vector3 = xf * sk.get_bone_global_pose(foot_id).origin
	var knee1: Vector3 = xf * sk.get_bone_global_pose(knee_id).origin
	var to_ankle: Vector3 = (ankle1 - knee1)
	var want: Vector3 = (hip + u * d) - knee1
	if to_ankle.length() < 0.0001 or want.length() < 0.0001:
		return
	var q2 := Quaternion(to_ankle.normalized(), want.normalized())
	_rotate_world(sk, knee_id, q2, sk_basis, sk_inv)


func _rotate_world(sk: Skeleton3D, id: int, q: Quaternion, sk_basis: Basis, sk_inv: Basis) -> void:
	var parent: int = sk.get_bone_parent(id)
	if parent < 0:
		return
	var rot_skeleton: Basis = sk_inv * Basis(q) * sk_basis
	var bone_basis: Basis = sk.get_bone_global_pose(id).basis.orthonormalized()
	var parent_basis: Basis = sk.get_bone_global_pose(parent).basis.orthonormalized()
	var local_basis: Basis = parent_basis.inverse() * (rot_skeleton * bone_basis)
	sk.set_bone_pose_rotation(id, local_basis.get_rotation_quaternion())
