extends "res://player/movement/FootIKModifier.gd"
## Section 6: corrective steps while stumbling + knee buckle on a leg hit. Visual only (legs and hips), runs on the owner AND on
## puppets from the same synced reaction (BodyReaction.trigger), and reads only the body's own motion and animation.
## Feet stay planted in the world; when the body moves too far from a foot, that foot takes one quick step under / ahead of it.
## Numbers: MovementTuning.gd, section 11.

var _t: float = 0.0
var _dur: float = 0.0            # 0 = no stumble running
var _sev: float = 0.0
var _push: Vector3 = Vector3.ZERO
var _buckle_t: float = 99.0
var _buckle_s: float = 0.0
var _new: bool = false
var _plant: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _from: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _to: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _step_t: Array[float] = [-1.0, -1.0]   # -1 = planted
var _origin: Vector3 = Vector3.ZERO
var _start_y: float = 0.0
var _vel: Vector3 = Vector3.ZERO
var _last_us: int = 0
var _mark: Quaternion = Quaternion.IDENTITY
var _marked: bool = false
var steps_taken: int = 0         # for tests
var _floor_from: Array[float] = [0.0, 0.0]   # ground height under each planted foot (stairs / slopes)
var _floor_to: Array[float] = [0.0, 0.0]
var _floor: Array[float] = [0.0, 0.0]
var _step_secs: float = 0.17


func start(dir: Vector3, severity: float) -> void:
	var flat := Vector3(dir.x, 0.0, dir.z)
	if flat.length() < 0.001:
		return
	if _dur <= 0.0:
		_new = true
		_t = 0.0
		steps_taken = 0
	_push = flat.normalized()
	_sev = clampf(severity, 0.0, 1.0)
	_dur = _t + T.STEP_TIME_MIN + T.STEP_TIME_EXTRA * _sev


func buckle(strength: float) -> void:
	_buckle_t = 0.0
	_buckle_s = clampf(strength, 0.0, 1.0)


func clear() -> void:
	_dur = 0.0
	_buckle_t = 99.0
	_step_t = [-1.0, -1.0]
	_last_us = 0
	_marked = false


func is_running() -> bool:
	return _dur > 0.0 or _buckle_t < T.BUCKLE_TIME


func apply_now(_delta: float) -> void:
	var sk: Skeleton3D = get_skeleton()
	if sk == null or influence <= 0.0 or not is_running():
		_last_us = 0
		return
	if not _resolved:
		_resolve(sk)
	if _ids.size() != BONES.size():
		return
	if _marked and sk.get_bone_pose_rotation(_ids[1]).is_equal_approx(_mark):
		return   # this pose already holds our correction
	var now: int = Time.get_ticks_usec()
	var dt: float = float(now - _last_us) / 1000000.0 if _last_us != 0 else 0.0
	if dt > 0.25:   # muted by the ragdoll or hidden: drop everything
		clear()
		return
	_last_us = now
	step(sk, dt)


## One update of the legs (separate from apply_now so a test can feed a fixed dt).
func step(sk: Skeleton3D, dt: float) -> void:
	var xf: Transform3D = sk.global_transform
	var sk_basis: Basis = sk.global_basis.orthonormalized()
	var sk_inv: Basis = sk_basis.inverse()
	var unit: float = maxf(sk.global_basis.get_scale().y, 0.000001)
	var floor_y: float = sk.global_position.y

	var anim: Array[Vector3] = []
	var foot_basis: Array[Basis] = []
	var leg: float = 0.0
	for s in 2:
		var b: int = 1 + s * 3
		var hip: Vector3 = xf * sk.get_bone_global_pose(_ids[b]).origin
		var knee: Vector3 = xf * sk.get_bone_global_pose(_ids[b + 1]).origin
		var ankle: Vector3 = xf * sk.get_bone_global_pose(_ids[b + 2]).origin
		anim.append(ankle)
		foot_basis.append(sk.get_bone_global_pose(_ids[b + 2]).basis.orthonormalized())
		leg += 0.5 * (hip.distance_to(knee) + knee.distance_to(ankle))
		if _h0[s] < 0.0:
			_h0[s] = maxf((xf * sk.get_bone_global_rest(_ids[b + 2]).origin).y - floor_y, 0.0)

	if _new:
		_new = false
		_origin = sk.global_position
		_start_y = floor_y
		_vel = Vector3.ZERO
		_step_t = [-1.0, -1.0]
		for s in 2:
			_plant[s] = anim[s]
			_floor[s] = floor_y
		# first corrective step at once: the foot on the side the body is pushed to
		var lead: int = 0 if (anim[0] - anim[1]).dot(_push) >= 0.0 else 1
		_begin_step(lead, anim[lead] + _push * T.STEP_FIRST * leg * _sev)
	if dt > 0.0:
		_vel = _vel.lerp((sk.global_position - _origin) / dt, 1.0 - exp(-12.0 * dt))
		_origin = sk.global_position
		_t += dt
		_buckle_t += dt
	if _dur > 0.0 and (_t >= _dur or absf(floor_y - _start_y) > T.STEP_MAX_DY):
		_dur = 0.0

	var w: float = 0.0
	if _dur > 0.0:
		w = minf(1.0, minf(_t / 0.05 + 0.4, (_dur - _t) / T.STEP_BLEND_OUT))

	var goals: Array[Vector3] = [anim[0], anim[1]]
	# the character's right side and the middle of the hips: each foot stays on its own side (no crossing)
	var hip_l: Vector3 = xf * sk.get_bone_global_pose(_ids[1]).origin
	var hip_r: Vector3 = xf * sk.get_bone_global_pose(_ids[4]).origin
	var right := Vector3(hip_r.x - hip_l.x, 0.0, hip_r.z - hip_l.z)
	right = right.normalized() if right.length() > 0.001 else Vector3.RIGHT
	var mid: Vector3 = (hip_l + hip_r) * 0.5
	if w > 0.0:
		var flat_vel := Vector3(_vel.x, 0.0, _vel.z)
		var err: Array[float] = [0.0, 0.0]
		for s in 2:
			if _plant[s].distance_to(anim[s]) > 1.5 * leg:   # teleport
				_plant[s] = anim[s]
				_step_t[s] = -1.0
				_floor[s] = floor_y
			err[s] = Vector2(anim[s].x - _plant[s].x, anim[s].z - _plant[s].z).length()
		var worst: int = 0 if err[0] >= err[1] else 1
		if _step_t[0] < 0.0 and _step_t[1] < 0.0 and err[worst] > T.STEP_TRIGGER * leg and _dur - _t > T.STEP_BLEND_OUT:
			_begin_step(worst, anim[worst] + flat_vel * T.STEP_LEAD)
		for s in 2:
			var lift: float = 0.0
			if _step_t[s] >= 0.0:
				_step_t[s] += dt
				var k: float = clampf(_step_t[s] / _step_secs, 0.0, 1.0)
				_plant[s] = _from[s].lerp(_to[s], smoothstep(0.0, 1.0, k))
				lift = sin(k * PI) * T.STEP_HEIGHT * leg
				_floor[s] = lerpf(_floor_from[s], _floor_to[s], smoothstep(0.0, 1.0, k))
				if k >= 1.0:
					_step_t[s] = -1.0
			var g := Vector3(_plant[s].x, _floor[s] + _h0[s] + lift, _plant[s].z)
			# never further than the leg can follow (running)
			var reach := Vector2(g.x - mid.x, g.z - mid.z)
			if reach.length() > T.STEP_MAX_REACH * leg:
				reach = reach.limit_length(T.STEP_MAX_REACH * leg)
				g.x = mid.x + reach.x
				g.z = mid.z + reach.y
			var side: float = -1.0 if s == 0 else 1.0
			var lat: float = (g - mid).dot(right) * side
			var min_lat: float = T.STEP_MIN_GAP * 0.5 * leg
			if lat < min_lat:
				g += right * side * (min_lat - lat)
			goals[s] = anim[s].lerp(g, w)

	# hips drop: bent knees while stumbling, a quick dip when a leg is hit
	var drop: float = T.STEP_CROUCH * _sev * w
	if _buckle_t < T.BUCKLE_TIME:
		drop += T.BUCKLE_DEPTH * _buckle_s * sin(PI * _buckle_t / T.BUCKLE_TIME)
	if drop > 0.0005:
		var hips: int = _ids[0]
		var v: Vector3 = sk_inv * (Vector3.DOWN * drop * leg) / unit
		var parent: int = sk.get_bone_parent(hips)
		if parent >= 0:
			v = sk.get_bone_global_pose(parent).basis.orthonormalized().inverse() * v
		sk.set_bone_pose_position(hips, sk.get_bone_pose_position(hips) + v)

	for s in 2:
		var b: int = 1 + s * 3
		var hip: Vector3 = xf * sk.get_bone_global_pose(_ids[b]).origin
		var knee: Vector3 = xf * sk.get_bone_global_pose(_ids[b + 1]).origin
		var ankle: Vector3 = xf * sk.get_bone_global_pose(_ids[b + 2]).origin
		if goals[s].distance_to(ankle) <= 0.0005:
			continue
		_solve_leg(sk, _ids[b], _ids[b + 1], _ids[b + 2], hip, knee, ankle, goals[s], sk_basis, sk_inv, xf)
		var pb: Basis = sk.get_bone_global_pose(_ids[b + 1]).basis.orthonormalized()
		sk.set_bone_pose_rotation(_ids[b + 2], (pb.inverse() * foot_basis[s]).get_rotation_quaternion())
	if w > 0.0:
		_flail_arms(sk, right, w, sk_basis, sk_inv, xf)
	_mark = sk.get_bone_pose_rotation(_ids[1])
	_marked = true


## Arms go out to the side and swing against each other to catch the balance.
func _flail_arms(sk: Skeleton3D, right: Vector3, w: float, sk_basis: Basis, sk_inv: Basis, xf: Transform3D) -> void:
	var fwd: Vector3 = Vector3.UP.cross(right)
	var k: float = w * T.STEP_ARM_BLEND * lerpf(0.5, 1.0, _sev)
	for s in 2:
		var side: float = -1.0 if s == 0 else 1.0
		var arm: int = _find_bone(sk, "LeftArm" if s == 0 else "RightArm")
		var fore: int = _find_bone(sk, "LeftForeArm" if s == 0 else "RightForeArm")
		if arm < 0 or fore < 0:
			continue
		var shoulder: Vector3 = xf * sk.get_bone_global_pose(arm).origin
		var cur: Vector3 = ((xf * sk.get_bone_global_pose(fore).origin) - shoulder).normalized()
		var swing: float = sin(_t * T.STEP_ARM_RATE + (0.0 if s == 0 else PI))
		var want: Vector3 = (right * side + Vector3.UP * (-0.25 + 0.3 * swing) + fwd * (0.2 + 0.5 * swing)).normalized()
		if cur.length() < 0.5 or cur.dot(want) < -0.99:
			continue
		var q: Quaternion = Quaternion.IDENTITY.slerp(Quaternion(cur, want), k)
		var rot: Basis = sk_inv * Basis(q) * sk_basis
		var bone: Basis = sk.get_bone_global_pose(arm).basis.orthonormalized()
		var parent: Basis = sk.get_bone_global_pose(sk.get_bone_parent(arm)).basis.orthonormalized()
		sk.set_bone_pose_rotation(arm, (parent.inverse() * (rot * bone)).get_rotation_quaternion())


func _find_bone(sk: Skeleton3D, short: String) -> int:
	for p in PREFIXES:
		var id: int = sk.find_bone(p + short)
		if id >= 0:
			return id
	return -1


## Ground height under a step target; `fallback` when nothing is there (ledge) or it is too far up / down.
func _ground_at(p: Vector3, fallback: float) -> float:
	var n: Node = get_parent()
	while n != null and not (n is CollisionObject3D):
		n = n.get_parent()
	if n == null:
		return fallback
	var body := n as CollisionObject3D
	var from := Vector3(p.x, fallback + T.STEP_RAY_UP, p.z)
	var query := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * (T.STEP_RAY_UP * 2.0), body.collision_mask, [body.get_rid()])
	var hit: Dictionary = body.get_world_3d().direct_space_state.intersect_ray(query)
	return (hit["position"] as Vector3).y if not hit.is_empty() else fallback


func _begin_step(s: int, target: Vector3) -> void:
	_from[s] = _plant[s]
	_to[s] = target
	_floor_from[s] = _floor[s]
	_floor_to[s] = _ground_at(target, (get_skeleton() as Skeleton3D).global_position.y)
	# faster body = quicker steps
	_step_secs = lerpf(T.STEP_SECS, T.STEP_SECS_FAST, clampf(Vector2(_vel.x, _vel.z).length() / T.STEP_FAST_SPEED, 0.0, 1.0))
	_step_t[s] = 0.0
	steps_taken += 1
