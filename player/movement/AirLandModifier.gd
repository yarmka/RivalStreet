extends "res://player/movement/HandIKModifier.gd"
## Procedural fall pose and feet-first landing. Visual only: never moves the body and never blocks input.
## Drives itself from the body's own motion, so local and remote players look the same with no extra network data.

const LAND_MIN_DROP: float = 3.0     # m: below this the normal small knee dip is enough
const AIR_MIN_DROP: float = 0.7      # m: the legs start getting ready after this drop
const LEG_BONES: Array[String] = ["LeftUpLeg", "LeftLeg", "LeftFoot", "RightUpLeg", "RightLeg", "RightFoot"]
const DOWN_TIME: float = 0.14
const HOLD_TIME: float = 0.42
const UP_TIME: float = 1.0

var player: CharacterBody3D
var _air_w: float = 0.0
var _airborne: bool = false
var _peak_y: float = 0.0
var _prev_pos := Vector3.ZERO
var _prev_frame: int = -1
var _vy: float = 0.0
var _land_t: float = -1.0
var _land_power: float = 0.0
var _hand_ok: bool = false


func apply_now() -> void:
	var sk: Skeleton3D = get_skeleton()
	if sk == null or player == null or influence <= 0.0 or not player.is_inside_tree():
		return
	var frame: int = Engine.get_process_frames()
	var pos: Vector3 = player.global_position
	if _prev_frame < 0 or frame - _prev_frame > 3 or pos.distance_to(_prev_pos) > 8.0:   # first frame, back from a ragdoll, or a teleport
		_prev_frame = frame
		_prev_pos = pos
		_clear()
		return
	var dt: float = clampf(player.get_process_delta_time(), 0.001, 0.1) if frame != _prev_frame else 0.001
	_prev_frame = frame
	_vy = lerpf(_vy, (pos.y - _prev_pos.y) / dt, 1.0 - exp(-25.0 * dt))
	var flat_speed: float = Vector2(pos.x - _prev_pos.x, pos.z - _prev_pos.z).length() / dt
	_prev_pos = pos
	if _blocked():
		_clear()
		return
	var hips: int = _bone(sk, "Hips")
	var legs: Array[int] = []
	for n in LEG_BONES:
		legs.append(_bone(sk, n))
	if hips < 0 or legs.has(-1):
		return
	var visual := player.get("visual_root") as Node3D
	var fwd: Vector3 = visual.global_basis.z if visual != null else player.global_basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var right: Vector3 = fwd.cross(Vector3.UP).normalized()

	var gap: float = _gap(sk, hips, legs)
	var puppet: bool = player.get("is_puppet") == true
	var grounded: bool = (absf(_vy) < 0.6 and gap < 0.25) if puppet else player.is_on_floor()
	if not grounded:
		if not _airborne:
			_airborne = true
			_peak_y = pos.y
		_peak_y = maxf(_peak_y, pos.y)
	elif _airborne:
		_airborne = false
		var drop: float = _peak_y - pos.y
		if drop >= LAND_MIN_DROP:
			_land_t = 0.0
			_land_power = clampf(0.75 + (drop - LAND_MIN_DROP) * 0.25, 0.75, 1.0)
			_hand_ok = flat_speed < 2.0

	var falling: bool = _airborne and _vy < -1.0 and _peak_y - pos.y >= AIR_MIN_DROP
	_air_w = move_toward(_air_w, 1.0 if falling else 0.0, dt * (5.0 if falling else 9.0))
	if _air_w <= 0.0 and _land_t < 0.0:
		return
	if not _resolved:
		_resolve(sk)
	var sk_basis: Basis = sk.global_basis.orthonormalized()
	var sk_inv: Basis = sk_basis.inverse()

	if _air_w > 0.001:
		var w: float = smoothstep(0.0, 1.0, _air_w)
		var reach: float = 1.0 - smoothstep(0.1, 1.0, gap)   # 1 = the ground is close: legs reach down for it
		var sway: float = sin(float(Time.get_ticks_msec()) * 0.006) * 0.08
		for s in 2:
			var lead: float = 1.0 if s == 0 else 0.6
			var thigh: float = lerpf(1.15 * lead, 0.3, reach) * w
			var knee: float = lerpf(1.75 * lead, 0.45, reach) * w
			_turn(sk, legs[s * 3], right, thigh + sway * (1.0 if s == 0 else -1.0) * w, sk_basis, sk_inv)
			_turn(sk, legs[s * 3 + 1], right, -knee, sk_basis, sk_inv)
			if _ids.size() == BONES.size():
				var out: float = (1.0 if s == 1 else -1.0) * lerpf(1.1, 0.55, reach) * w
				_turn(sk, _ids[s * 3], fwd, -out, sk_basis, sk_inv)   # arms out for balance
				_turn(sk, _ids[s * 3], right, 0.45 * w, sk_basis, sk_inv)
		_turn(sk, _bone(sk, "Spine"), right, -0.2 * w, sk_basis, sk_inv)

	if _land_t >= 0.0:
		_land_t += dt * (1.8 if flat_speed > 2.0 else 1.0)   # moving off: get up faster, never hold the player back
		if _land_t >= UP_TIME:
			_land_t = -1.0
			return
		var k: float = smoothstep(0.0, DOWN_TIME, _land_t) * (1.0 - smoothstep(HOLD_TIME, UP_TIME, _land_t))
		k *= _land_power
		_land_pose(sk, hips, legs, k, fwd, right, sk_basis, sk_inv)


func _land_pose(sk: Skeleton3D, hips: int, legs: Array[int], k: float, fwd: Vector3, right: Vector3, sk_basis: Basis, sk_inv: Basis) -> void:
	if k <= 0.001:
		return
	var xf: Transform3D = sk.global_transform
	var ankle: Array[Vector3] = []
	var foot_basis: Array[Basis] = []
	for s in 2:
		ankle.append(xf * sk.get_bone_global_pose(legs[s * 3 + 2]).origin)
		foot_basis.append(sk.get_bone_global_pose(legs[s * 3 + 2]).basis.orthonormalized())
	var hips_h: float = (xf * sk.get_bone_global_pose(hips).origin).y - minf(ankle[0].y, ankle[1].y)
	var parent: int = sk.get_bone_parent(hips)
	var parent_basis: Basis = sk.get_bone_global_pose(parent).basis if parent >= 0 else Basis.IDENTITY
	var drop: Vector3 = Vector3.DOWN * hips_h * (0.64 if _hand_ok else 0.4) * k - fwd * 0.08 * k
	sk.set_bone_pose_position(hips, sk.get_bone_pose_position(hips) + parent_basis.inverse() * (sk.global_basis.inverse() * drop))
	for s in 2:
		var up: int = legs[s * 3]
		var low: int = legs[s * 3 + 1]
		var foot: int = legs[s * 3 + 2]
		_turn(sk, up, right, 0.5 * k, sk_basis, sk_inv)      # pre-bend: the knee goes forward
		_turn(sk, low, right, -1.0 * k, sk_basis, sk_inv)
		_turn(sk, up, fwd, (-0.22 if s == 0 else 0.22) * k, sk_basis, sk_inv)   # knees apart, so they do not knock together
		var h: Vector3 = xf * sk.get_bone_global_pose(up).origin
		var knee: Vector3 = xf * sk.get_bone_global_pose(low).origin
		var a: Vector3 = xf * sk.get_bone_global_pose(foot).origin
		_solve_arm(sk, up, low, foot, h, knee, a, ankle[s], sk_basis, sk_inv, xf, s)   # same two-bone solver
		var p: int = sk.get_bone_parent(foot)
		sk.set_bone_pose_rotation(foot, (sk.get_bone_global_pose(p).basis.orthonormalized().inverse() * foot_basis[s]).get_rotation_quaternion())
	for bone_name in ["Spine", "Spine1"]:
		_turn(sk, _bone(sk, bone_name), right, -(0.72 if _hand_ok else 0.28) * k, sk_basis, sk_inv)
		if _hand_ok:   # lean toward the hand that catches the ground
			_turn(sk, _bone(sk, bone_name), fwd, -0.3 * k, sk_basis, sk_inv)
	_turn(sk, _bone(sk, "Neck"), right, (0.9 if _hand_ok else 0.3) * k, sk_basis, sk_inv)   # keeps looking ahead

	# left hand catches the ground in front (only when not running off the landing)
	if not _hand_ok or _ids.size() != BONES.size():
		return
	var from: Vector3 = player.global_position + fwd * 0.42 - right * 0.22 + Vector3.UP * 0.8
	var hit: Dictionary = _ray(from, from + Vector3.DOWN * 1.8)
	if hit.is_empty():
		return
	var shoulder: Vector3 = xf * sk.get_bone_global_pose(_ids[0]).origin
	var elbow: Vector3 = xf * sk.get_bone_global_pose(_ids[1]).origin
	var wrist: Vector3 = xf * sk.get_bone_global_pose(_ids[2]).origin
	var goal: Vector3 = wrist.lerp((hit["position"] as Vector3) + Vector3.UP * 0.07, clampf(k * 1.15, 0.0, 1.0))
	char_right = right
	_solve_arm(sk, _ids[0], _ids[1], _ids[2], shoulder, elbow, wrist, goal, sk_basis, sk_inv, xf, 0)


func _turn(sk: Skeleton3D, id: int, axis: Vector3, angle: float, sk_basis: Basis, sk_inv: Basis) -> void:
	if id >= 0 and absf(angle) > 0.001:
		_rotate_world(sk, id, Quaternion(axis, angle), sk_basis, sk_inv)


func _bone(sk: Skeleton3D, short: String) -> int:
	for prefix in PREFIXES:
		var id: int = sk.find_bone(prefix + short)
		if id >= 0:
			return id
	return -1


## Height of the lowest ankle above the ground under the hips.
func _gap(sk: Skeleton3D, hips: int, legs: Array[int]) -> float:
	var xf: Transform3D = sk.global_transform
	var h: Vector3 = xf * sk.get_bone_global_pose(hips).origin
	var hit: Dictionary = _ray(h, h + Vector3.DOWN * 30.0)
	if hit.is_empty():
		return 30.0
	var low: float = minf((xf * sk.get_bone_global_pose(legs[2]).origin).y, (xf * sk.get_bone_global_pose(legs[5]).origin).y)
	return maxf(0.0, low - (hit["position"] as Vector3).y - 0.1)


func _ray(from: Vector3, to: Vector3) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, to, player.collision_mask, [player.get_rid()])
	return player.get_world_3d().direct_space_state.intersect_ray(q)


func _blocked() -> bool:
	for n in ["_knocked", "_dead", "puppet_dead", "swimming", "car_busy", "_rolling"]:
		if player.get(n) == true:
			return true
	if int(player.get("puppet_fall_state") if player.get("puppet_fall_state") != null else 0) != 0:
		return true
	return String(player.get("_last_state")).begins_with("climb")


func _clear() -> void:
	_air_w = 0.0
	_airborne = false
	_land_t = -1.0
	_vy = 0.0
