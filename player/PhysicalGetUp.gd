extends RefCounted
class_name PhysicalGetUp
## Section 5: get-up done by the ragdoll itself. The get-up clip is only the TARGET pose; every physical bone is pulled toward it
## with a limited acceleration, so the solver still wins against walls, boxes and hits. If the body cannot follow (blocked, hit,
## the ground is gone) it goes limp again and tries later.

const T = preload("res://player/movement/MovementTuning.gd")

enum Result { RUNNING, DONE, FAILED }

var active: bool = false
var time: float = 0.0          # position in the clip
var hips_error: float = 0.0    # m, body vs target

var _c: RagdollController
var _anim: Animation
var _xf := Transform3D.IDENTITY     # world transform the clip is played in
var _strength: float = 1.0
var _age: float = 0.0
var _bad: float = 0.0
var _rot_track: Dictionary = {}     # bone id -> track
var _pos_track: Dictionary = {}
var _ids: Array[int] = []           # skeleton bone of every physical bone
var _from: Array[Transform3D] = []  # lying pose at the start
var _prev: Array[Vector3] = []      # target positions of the last tick
var _wall_hand: PhysicalBone3D = null   # section 8: the hand that pushes off a wall
var _wall_at := Vector3.ZERO
var _wall_t: float = 0.0


func begin(ctrl: RagdollController, anim: Animation, xf: Transform3D, strength: float) -> void:
	_c = ctrl
	_anim = anim
	_xf = xf
	_strength = clampf(strength, 0.3, 1.0)
	time = 0.0
	_age = 0.0
	_bad = 0.0
	hips_error = 0.0
	_wall_hand = null
	_wall_t = 0.0
	_rot_track.clear()
	_pos_track.clear()
	_ids.clear()
	_from.clear()
	_prev.clear()
	var sk: Skeleton3D = _c.skeleton
	for i in anim.get_track_count():
		var type: int = anim.track_get_type(i)
		if type != Animation.TYPE_ROTATION_3D and type != Animation.TYPE_POSITION_3D:
			continue
		var path := String(anim.track_get_path(i))
		var id: int = sk.find_bone(path.get_slice(":", path.get_slice_count(":") - 1))
		if id < 0:
			continue
		if type == Animation.TYPE_ROTATION_3D:
			_rot_track[id] = i
		else:
			_pos_track[id] = i
	for pb in _c.bones:
		_ids.append(sk.find_bone(_c._prefix + String(pb.name).trim_prefix("PB_")))
		_from.append(pb.global_transform)
		_prev.append(pb.global_position)
	# the passive layers would fight the muscles
	if _c.soft != null:
		_c.soft.end()
	if _c.brace != null:
		_c.brace.end()
	if _c.roll != null:
		_c.roll.end()
	active = true


## Muscles off: the body is an ordinary ragdoll again.
func release() -> void:
	if not active:
		return
	active = false
	if _c != null and _c.active:
		if _c.soft != null:
			_c.soft.begin(0.0)
		if _c.roll != null:
			_c.roll.begin(_c)


func _global(id: int, t: float, cache: Dictionary) -> Transform3D:
	if cache.has(id):
		return cache[id]
	var sk: Skeleton3D = _c.skeleton
	var rest: Transform3D = sk.get_bone_rest(id)
	var q: Quaternion = rest.basis.get_rotation_quaternion()
	var p: Vector3 = rest.origin
	if _rot_track.has(id):
		q = _anim.rotation_track_interpolate(_rot_track[id], t)
	if _pos_track.has(id):
		p = _anim.position_track_interpolate(_pos_track[id], t)
	var out := Transform3D(Basis(q), p)
	var par: int = sk.get_bone_parent(id)
	if par >= 0:
		out = _global(par, t, cache) * out
	cache[id] = out
	return out


func step(delta: float, rate: float) -> int:
	if not active or _c == null or not _c.active:
		return Result.FAILED
	_age += delta
	var blend: float = smoothstep(0.0, 1.0, _age / T.GETUP_PHYS_BLEND)
	# a body that lags behind makes the movement wait for it
	time = minf(time + delta * rate * clampf(1.0 - hips_error / T.GETUP_PHYS_FAIL, 0.15, 1.0), _anim.length)
	var cache := {}
	var accel: float = T.GETUP_PHYS_ACCEL * _strength * delta
	var alpha: float = T.GETUP_PHYS_ALPHA * _strength * delta
	var sum := 0.0
	for i in _c.bones.size():
		var pb: PhysicalBone3D = _c.bones[i]
		if _ids[i] < 0 or not is_instance_valid(pb) or not pb.is_inside_tree():
			release()
			return Result.FAILED
		var goal: Transform3D = _xf * _global(_ids[i], time, cache) * pb.body_offset
		var rot: Quaternion = _from[i].basis.get_rotation_quaternion().slerp(goal.basis.get_rotation_quaternion(), blend)
		var pos: Vector3 = _from[i].origin.lerp(goal.origin, blend)
		var follow: Vector3 = ((pos - _prev[i]) / delta).limit_length(4.0)
		_prev[i] = pos
		var err: Vector3 = pos - pb.global_position
		sum += err.length()
		if pb.name == &"PB_Hips":
			hips_error = err.length()
		var v: Vector3 = pb.linear_velocity
		v += (err * T.GETUP_PHYS_KP + follow - v).limit_length(accel)
		v.y += 9.8 * delta * _strength   # the legs and arms carry the weight
		pb.linear_velocity = v
		var qe: Quaternion = (rot * pb.global_basis.get_rotation_quaternion().inverse()).normalized()
		if qe.w < 0.0:
			qe = -qe
		var turn := Vector3.ZERO
		if absf(qe.w) < 0.99999:
			turn = qe.get_axis() * qe.get_angle()
		pb.angular_velocity += (turn * T.GETUP_PHYS_KP - pb.angular_velocity).limit_length(alpha)
	_wall_support(delta, accel)
	var mean: float = sum / maxf(float(_c.bones.size()), 1.0)
	var lost: bool = _age > T.GETUP_PHYS_BLEND * 0.5 and (hips_error > T.GETUP_PHYS_FAIL or mean > T.GETUP_PHYS_FAIL or not _grounded())
	_bad = _bad + delta if lost else 0.0
	if _bad > T.GETUP_PHYS_FAIL_SECS or _age > _anim.length / maxf(rate, 0.1) * 3.0:
		release()
		return Result.FAILED
	if time >= _anim.length and hips_error < 0.2:
		return Result.DONE
	return Result.RUNNING


## Section 8: while rising next to a wall or pillar, one hand goes onto it. The others see it through the pose stream.
func _wall_support(delta: float, accel: float) -> void:
	var k: float = time / maxf(_anim.length, 0.01)
	if not T.GETUP_WALL_SUPPORT or k < 0.3 or k > 0.85:
		_wall_hand = null
		return
	_wall_t -= delta
	if _wall_t <= 0.0:
		_wall_t = 0.15
		_find_wall()
	if _wall_hand == null or not is_instance_valid(_wall_hand):
		return
	var err: Vector3 = _wall_at - _wall_hand.global_position
	if err.length() > T.GETUP_WALL_REACH:
		_wall_hand = null
		return
	_wall_hand.linear_velocity += (err * T.GETUP_PHYS_KP - _wall_hand.linear_velocity).limit_length(accel * 1.5)


func _find_wall() -> void:
	var left := _c.by_short.get("LeftArm") as PhysicalBone3D
	var right := _c.by_short.get("RightArm") as PhysicalBone3D
	if left == null or right == null:
		return
	var across: Vector3 = right.global_position - left.global_position
	across.y = 0.0
	if across.length() < 0.05:
		return
	across = across.normalized()
	var skip: Array[RID] = []
	for pb in _c.bones:
		skip.append(pb.get_rid())
	var best: float = T.GETUP_WALL_REACH * 0.95
	var hand: PhysicalBone3D = null
	var at := Vector3.ZERO
	for s in 2:
		var sh: PhysicalBone3D = left if s == 0 else right
		var from: Vector3 = sh.global_position
		for dir: Vector3 in [across * (-1.0 if s == 0 else 1.0), Vector3.UP.cross(across)]:
			var q := PhysicsRayQueryParameters3D.create(from, from + dir * T.GETUP_WALL_REACH, 1, skip)
			var hit: Dictionary = sh.get_world_3d().direct_space_state.intersect_ray(q)
			if hit.is_empty() or not hit["collider"] is StaticBody3D or absf((hit["normal"] as Vector3).y) > 0.35:
				continue
			var d: float = from.distance_to(hit["position"])
			var pb := _c.by_short.get("LeftHand" if s == 0 else "RightHand") as PhysicalBone3D
			if d < best and pb != null:
				best = d
				hand = pb
				at = (hit["position"] as Vector3) + (hit["normal"] as Vector3) * 0.06
	_wall_hand = hand
	_wall_at = at


## Something to stand on under the hips.
func _grounded() -> bool:
	var hips := _c.by_short.get("Hips") as PhysicalBone3D
	var skip: Array[RID] = []
	for pb in _c.bones:
		skip.append(pb.get_rid())
	var q := PhysicsRayQueryParameters3D.create(hips.global_position, hips.global_position + Vector3.DOWN * 1.5, 1, skip)
	return not hips.get_world_3d().direct_space_state.intersect_ray(q).is_empty()


## Where the target hips are at the current clip time.
func target_hips() -> Vector3:
	var i: int = _c.bones.find(_c.by_short.get("Hips"))
	return (_xf * _global(_ids[i], time, {}) * (_c.bones[i] as PhysicalBone3D).body_offset).origin
