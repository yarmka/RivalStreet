extends "res://player/movement/HandIKModifier.gd"
## Body realism while sliding: the whole body follows the ground slope and on a slope one hand brushes the ground.
## Drives itself from the player's animation state, so local and remote players look the same with no extra network data.

const MAX_TILT: float = 0.7          # rad (about 40 degrees)
const HAND_SLOPE: float = 0.14       # sin of the slope from which the hand goes down
const BLEND_RATE: float = 6.0
# torso twist on a hit: the upper body turns further than the hips toward the hit side (that shoulder stays behind), then settles
const TWIST_PER_RATE: float = 0.12   # rad of twist per rad/s of body spin
const TWIST_MAX: float = 0.6         # rad
const TWIST_STIFF: float = 120.0
const TWIST_DAMP: float = 12.0       # lower = more follow-through
# loose limb after a hit: the hit arm / leg is thrown back, swings freely and the muscles take it back
const LIMP_KICK: float = 11.0        # rad/s at full strength
const LIMP_TIME: float = 0.8         # s until it is under control again
const LIMP_MAX: float = 1.3          # rad
const SPINE: Array[String] = ["Spine", "Spine1", "Spine2"]

var player: CharacterBody3D
var _tilt_n := Vector3.UP
var _tilt_w: float = 0.0
var _ground_w: float = 0.0
var _side: int = 1
var _was_sliding: bool = false
var _hips: int = -2
var _prev_us: int = 0
var _twist: float = 0.0
var _twist_v: float = 0.0
var _last_yaw: float = 0.0
var _pitch: float = 0.0       # physics on top of the clip: the torso reacts to braking, speeding up and bumps
var _pitch_v: float = 0.0
var _prev_vel := Vector3.ZERO
var _prev_pos := Vector3.ZERO
var _written_bones: Dictionary = {}   # bone -> rotation written last pass
var _limp: float = 0.0
var _limp_a: float = 0.0
var _limp_v: float = 0.0
var _limp_side: int = 1
var _limp_leg: bool = false
var _hit_seen: int = 0


func apply_now() -> void:
	var sk: Skeleton3D = get_skeleton()
	if sk == null or player == null or influence <= 0.0 or not player.is_inside_tree():
		return
	var sliding: bool = StringName(player.get("_last_state")) == &"running_slide" and player.get("_knocked") != true \
		and player.get("_dead") != true and player.get("puppet_dead") != true and int(player.get("puppet_fall_state") or 0) == 0
	if not sliding and _tilt_w <= 0.0 and _ground_w <= 0.0:
		_was_sliding = false
		_prev_us = 0
		return
	if _hips == -2:
		_hips = -1
		for prefix in PREFIXES:
			if sk.find_bone(prefix + "Hips") >= 0:
				_hips = sk.find_bone(prefix + "Hips")
				break
	if not _resolved:
		_resolve(sk)
	if _hips < 0 or _ids.size() != BONES.size():
		return
	for id: int in _written_bones:   # second pass in the same frame: do not apply it twice
		if sk.get_bone_pose_rotation(id).is_equal_approx(_written_bones[id]):
			return
	_written_bones.clear()
	var now: int = Time.get_ticks_usec()
	var dt: float = minf(float(now - _prev_us) / 1000000.0, 0.1) if _prev_us != 0 else 0.016
	_prev_us = now
	var visual := player.get("visual_root") as Node3D
	var yaw: float = visual.global_rotation.y if visual != null else 0.0
	if sliding and not _was_sliding:
		_side = randi() % 2
		_last_yaw = yaw
		_twist = 0.0
		_twist_v = 0.0
		_pitch = 0.0
		_pitch_v = -2.0   # entry: thrown back a little
		_prev_pos = player.global_position
		_prev_vel = player.velocity
	var rate: float = clampf(angle_difference(_last_yaw, yaw) / maxf(dt, 0.001), -12.0, 12.0)
	_last_yaw = yaw
	var want: float = clampf(rate * TWIST_PER_RATE, -TWIST_MAX, TWIST_MAX) if sliding else 0.0
	var step: float = minf(dt, 0.033)
	_twist_v += ((want - _twist) * TWIST_STIFF - _twist_v * TWIST_DAMP) * step
	_twist = clampf(_twist + _twist_v * step, -TWIST_MAX, TWIST_MAX)
	_was_sliding = sliding

	var xf: Transform3D = sk.global_transform
	var hips_pos: Vector3 = xf * sk.get_bone_global_pose(_hips).origin
	var ground: Dictionary = _ground(hips_pos) if sliding else {}
	var normal: Vector3 = ground.get("normal", Vector3.UP)
	_tilt_n = _tilt_n.slerp(normal, 1.0 - exp(-BLEND_RATE * dt)).normalized()
	_tilt_w = move_toward(_tilt_w, 1.0 if sliding else 0.0, BLEND_RATE * dt)
	var angle: float = minf(Vector3.UP.angle_to(_tilt_n), MAX_TILT) * _tilt_w
	var axis: Vector3 = Vector3.UP.cross(_tilt_n)
	var sk_basis: Basis = sk.global_basis.orthonormalized()
	var sk_inv: Basis = sk_basis.inverse()
	if angle > 0.001 and axis.length() > 0.001:
		var turn: Basis = sk_inv * Basis(axis.normalized(), angle) * sk_basis
		var parent: int = sk.get_bone_parent(_hips)
		var parent_basis: Basis = sk.get_bone_global_pose(parent).basis.orthonormalized() if parent >= 0 else Basis.IDENTITY
		var bone_basis: Basis = sk.get_bone_global_pose(_hips).basis.orthonormalized()
		var before: Quaternion = sk.get_bone_pose_rotation(_hips)
		sk.set_bone_pose_rotation(_hips, (parent_basis.inverse() * turn * bone_basis).get_rotation_quaternion())
		_remember(sk, _hips, before)

	if absf(_twist) > 0.005:
		for bone in SPINE:
			_twist_bone(sk, bone, _twist / 3.0, sk_basis, sk_inv, _tilt_n)
		_twist_bone(sk, "Neck", -_twist * 0.5, sk_basis, sk_inv, _tilt_n)   # the head lags and keeps looking ahead

	var right: Vector3 = (xf * sk.get_bone_global_pose(_ids[3]).origin) - (xf * sk.get_bone_global_pose(_ids[0]).origin)
	right.y = 0.0
	right = right.normalized()
	var vel: Vector3 = player.get_real_velocity()
	if player.get("is_puppet") == true:
		vel = _prev_vel.lerp((player.global_position - _prev_pos) / maxf(dt, 0.001), 0.2)
	_prev_pos = player.global_position
	var forward_accel: float = clampf((Vector2(vel.x, vel.z).length() - Vector2(_prev_vel.x, _prev_vel.z).length()) / maxf(dt, 0.001), -15.0, 15.0)
	var bump: float = clampf(vel.y - _prev_vel.y, -3.0, 3.0)
	_prev_vel = vel
	if sliding:
		_pitch_v += ((-forward_accel * 0.025 - _pitch) * 90.0 - _pitch_v * 9.0) * step - bump * 0.4
		_pitch = clampf(_pitch + _pitch_v * step, -0.45, 0.45)
		if absf(_pitch) > 0.005:
			for bone in SPINE:   # positive pitch = forward = negative turn about the body's right
				_twist_bone(sk, bone, -_pitch / 3.0, sk_basis, sk_inv, right)

	# hit: the local player gets the exact side / part; a remote body reads it from the sudden spin (arm)
	if player.get("is_puppet") == true:
		if sliding and absf(rate) > 2.5 and _limp <= 0.0:
			_start_limp(1 if rate < 0.0 else 0, false, absf(rate) / 6.0)
	elif player.has_meta("slide_hit"):
		var hit: Array = player.get_meta("slide_hit")
		if int(hit[0]) != _hit_seen:
			_hit_seen = int(hit[0])
			if sliding and Time.get_ticks_msec() - _hit_seen < 300:
				_start_limp(1 if float(hit[1]) > 0.0 else 0, int(hit[2]) == 0, float(hit[3]) / 5.0)

	# one hand on the ground, beside and a little behind the hips
	var steep: bool = Vector2(normal.x, normal.z).length() > HAND_SLOPE
	var spot: Vector3 = hips_pos + right * (0.42 if _side == 1 else -0.42) - Vector3.UP.cross(right) * 0.15
	var touch: Dictionary = _ground(spot) if sliding and steep else {}
	var shoulder: Vector3 = xf * sk.get_bone_global_pose(_ids[_side * 3]).origin
	var reachable: bool = not touch.is_empty() and shoulder.distance_to(touch["position"]) <= arm_length * 1.15
	_ground_w = move_toward(_ground_w, 1.0 if reachable else 0.0, BLEND_RATE * dt)
	if reachable:
		target[_side] = (touch["position"] as Vector3) + (touch["normal"] as Vector3) * 0.05
	weight = [0.0, 0.0]
	weight[_side] = _ground_w
	_apply_limp(sk, right, step, sliding, sk_basis, sk_inv)
	if _limp > 0.0 and not _limp_leg and _limp_side == _side:
		weight = [0.0, 0.0]   # the hurt arm does not reach for the ground
	char_right = right
	super.apply_now()


func _start_limp(side: int, leg: bool, strength: float) -> void:
	_limp_side = side
	_limp_leg = leg
	_limp = 1.0
	_limp_v = LIMP_KICK * clampf(strength, 0.25, 1.0)


func _apply_limp(sk: Skeleton3D, right: Vector3, step: float, sliding: bool, sk_basis: Basis, sk_inv: Basis) -> void:
	if not sliding:
		_limp = 0.0
		_limp_a = 0.0
		_limp_v = 0.0
		return
	if _limp <= 0.0:
		return
	_limp = maxf(0.0, _limp - step / LIMP_TIME)
	var stiff: float = lerpf(140.0, 25.0, _limp)   # loose first, the muscles come back
	_limp_v += (-_limp_a * stiff - _limp_v * 6.0) * step
	_limp_a = clampf(_limp_a + _limp_v * step, -LIMP_MAX, LIMP_MAX)
	var side_name: String = "Right" if _limp_side == 1 else "Left"
	var names: Array = [side_name + ("UpLeg" if _limp_leg else "Arm"), side_name + ("Leg" if _limp_leg else "ForeArm"), side_name + ("Foot" if _limp_leg else "Hand")]
	var ids: Array[int] = []
	for short: String in names:
		for prefix in PREFIXES:
			if sk.find_bone(prefix + short) >= 0:
				ids.append(sk.find_bone(prefix + short))
				break
	if ids.size() != 3:
		return
	var back: Vector3 = -Vector3.UP.cross(right)
	var fade: float = smoothstep(0.0, 0.25, _limp)   # no snap at the end
	for i in 2:   # upper bone, then the lower one trails behind it
		var along: Vector3 = (sk.global_transform * sk.get_bone_global_pose(ids[i + 1]).origin) - (sk.global_transform * sk.get_bone_global_pose(ids[i]).origin)
		var axis: Vector3 = along.cross(back)
		if axis.length() < 0.001 or sk.get_bone_parent(ids[i]) < 0:
			continue
		var before: Quaternion = sk.get_bone_pose_rotation(ids[i])
		_rotate_world(sk, ids[i], Quaternion(axis.normalized(), _limp_a * fade * (1.0 if i == 0 else 0.5)), sk_basis, sk_inv)
		_remember(sk, ids[i], before)


func _twist_bone(sk: Skeleton3D, short: String, angle: float, sk_basis: Basis, sk_inv: Basis, axis: Vector3) -> void:
	for prefix in PREFIXES:
		var id: int = sk.find_bone(prefix + short)
		if id < 0 or sk.get_bone_parent(id) < 0:
			continue
		var before: Quaternion = sk.get_bone_pose_rotation(id)
		_rotate_world(sk, id, Quaternion(axis, angle), sk_basis, sk_inv)
		_remember(sk, id, before)
		return


## Only a write that really changed the bone counts: a tiny one looks like the untouched pose and would block every later pass.
func _remember(sk: Skeleton3D, id: int, before: Quaternion) -> void:
	var now: Quaternion = sk.get_bone_pose_rotation(id)
	if not now.is_equal_approx(before):
		_written_bones[id] = now


func _ground(from: Vector3) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from + Vector3.UP * 0.3, from + Vector3.DOWN * 1.2, player.collision_mask, [player.get_rid()])
	return player.get_world_3d().direct_space_state.intersect_ray(q)
