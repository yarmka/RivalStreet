extends RefCounted
class_name RagdollSoftness
## Soft ragdoll layer on top of RagdollController (PhysicalBone3D + Jolt).
##
##  1) SOFT LIMITS    : each joint slows down smoothly (a progressive spring + damper) before it reaches its limit, like muscle / tendon stretch.
##                      The Jolt joint limits stay only as a WIDE backstop (RagdollController.HARD_BACKSTOP_SCALE), they are rarely touched.
##  2) NEUTRAL POSTURE: a light, constant pull toward a relaxed pose (knees / elbows slightly bent, shoulders forward, head a little down).
##  3) BLAST / IMPACT : apply_blast() adds a rotational impulse (with randomness) on the shoulders and legs, on top of the linear push.
##  4) ACTIVE RAGDOLL : `strength` 1 -> bones are pulled to the pose of `target_skeleton` (animation / procedural locomotion),
##                      0 -> pure physics. stumble() / recover() fade between the two, so the body goes limp gradually.
##
## All angles are measured from the REST pose of the skeleton, in the frame of the physical parent bone.
## Torques are applied as equal and opposite impulses on child and parent (angular momentum is kept), scaled with a reduced inertia
## so the gains below are in "rad/s^2 per rad" and do not depend on the mass of the limb.
##
## Usage (RagdollController already does this when soft_enabled = true):
##   soft = RagdollSoftness.new(); soft.setup(ragdoll); soft.begin(0.0)   # when the ragdoll starts
##   ragdoll.blast(origin, power, radius)                                   # explosion
##   soft.target_skeleton = hidden_animated_skeleton; soft.begin(1.0)       # active ragdoll, then soft.stumble(0.4) to fall

## ---------------- tuning ----------------
## fraction of the joint range where the soft zone starts (0.7 = the last 30 % of the range slows the joint down)
const SOFT_START: float = 0.7
const LIMIT_STIFFNESS: float = 220.0    ## rad/s^2 per rad of penetration into the soft zone (grows with the square of the penetration)
const LIMIT_DAMPING: float = 22.0       ## 1/s, only against movement toward the limit, grows toward the limit
const NEUTRAL_STIFFNESS: float = 7.0    ## light pull (about 2.6 rad/s natural frequency): the limbs drift, they are not snapped
const NEUTRAL_DAMPING: float = 2.5
const ANIM_STIFFNESS: float = 500.0     ## pose tracking (active ragdoll)
const ANIM_DAMPING: float = 34.0
const JOINT_FAST: float = 7.0           ## rad/s of a bone against its parent: faster than this the joint brakes (no whipping limbs / head)
const JOINT_BRAKE: float = 14.0         ## 1/s, on the part of the speed above JOINT_FAST only (normal flopping is untouched)
const MAX_ALPHA: float = 450.0          ## rad/s^2: safety cap per joint
const RAMP_TIME: float = 0.2            ## s: all soft forces fade in, so nothing snaps on the first frame

## root (hips) tracking for the active ragdoll
const ROOT_STIFFNESS: float = 90.0
const ROOT_DAMPING: float = 12.0
const ROOT_ANG_STIFFNESS: float = 120.0
const ROOT_ANG_DAMPING: float = 14.0
const BODY_SUPPORT: float = 0.6         ## fraction of the body weight held up at the hips while strength = 1
const STUMBLE_DISTANCE: float = 0.45    ## m: hips this far from the animated hips = lost balance
const HIT_FALL_SPEED: float = 3.0       ## m/s of speed one impact gives a bone: above this the body starts to stumble

## blast
const BLAST_ROT_GAIN: float = 0.9       ## rad/s of spin per m/s of push
const BLAST_RANDOM: float = 0.45        ## 0 = all limbs spin about the same axis, 1 = fully random axis
const MAX_BLAST_DV: float = 10.0        ## m/s
const MAX_BLAST_DW: float = 14.0        ## rad/s (the ragdoll guard caps at 20)
## how much of the spin each bone gets (shoulders and legs most)
const BLAST_ROT_WEIGHT: Dictionary = {
	"LeftArm": 1.0, "RightArm": 1.0, "LeftUpLeg": 1.0, "RightUpLeg": 1.0,
	"LeftForeArm": 0.6, "RightForeArm": 0.6, "LeftLeg": 0.6, "RightLeg": 0.6,
	"LeftHand": 0.3, "RightHand": 0.3, "LeftFoot": 0.3, "RightFoot": 0.3,
	"Head": 0.4, "Spine2": 0.25, "Spine1": 0.15, "Hips": 0.1,
}

## physical parent of every simulated bone
const PARENT: Dictionary = {
	"Spine1": "Hips", "Spine2": "Spine1", "Head": "Spine2",
	"LeftArm": "Spine2", "LeftForeArm": "LeftArm", "LeftHand": "LeftForeArm",
	"RightArm": "Spine2", "RightForeArm": "RightArm", "RightHand": "RightForeArm",
	"LeftUpLeg": "Hips", "LeftLeg": "LeftUpLeg", "LeftFoot": "LeftLeg",
	"RightUpLeg": "Hips", "RightLeg": "RightUpLeg", "RightFoot": "RightLeg",
}

## Relaxed (micro-gravity like) posture. bone -> [[direction the bone turns TOWARD, degrees], ...] measured from the rest pose.
## Directions are in character space: FWD BACK UP DOWN IN (toward the body's midline) OUT. They are turned into rotations automatically,
## so no per-rig axis signs are needed (the same table works for the left and right side).
const NEUTRAL: Dictionary = {
	"Spine1": [["FWD", 5.0]], "Spine2": [["FWD", 6.0]], "Head": [["FWD", 10.0]],
	"LeftArm": [["FWD", 18.0], ["IN", 6.0]], "RightArm": [["FWD", 18.0], ["IN", 6.0]],   # shoulders relaxed forward
	"LeftForeArm": [["FWD", 28.0]], "RightForeArm": [["FWD", 28.0]],                      # elbows slightly bent
	"LeftHand": [["FWD", 8.0]], "RightHand": [["FWD", 8.0]],
	"LeftUpLeg": [["FWD", 14.0], ["OUT", 4.0]], "RightUpLeg": [["FWD", 14.0], ["OUT", 4.0]],
	"LeftLeg": [["BACK", 22.0]], "RightLeg": [["BACK", 22.0]],                            # knees slightly bent
	"LeftFoot": [["DOWN", 18.0]], "RightFoot": [["DOWN", 18.0]],
}

## ---------------- public state ----------------
var enabled: bool = true
var limit_gain: float = 1.0
var neutral_gain: float = 1.0
## 0 = pure physics (limp), 1 = bones follow target_skeleton (or the pose they had when the ragdoll started)
var strength: float = 0.0
## Hidden skeleton (same rig) driven by AnimationTree / procedural locomotion. Optional.
var target_skeleton: Skeleton3D = null
## stumble automatically when the hips are pushed away from the animated hips
var auto_stumble: bool = true
## joint name -> 0..1: how much of the pose pull this joint gives up because RagdollBrace is moving it
var yielded: Dictionary = {}

## ---------------- internals ----------------
class _Joint extends RefCounted:
	var name: String
	var pname: String
	var pb: PhysicalBone3D
	var parent: PhysicalBone3D
	var id: int = -1
	var pid: int = -1
	var l_rest: Quaternion = Quaternion.IDENTITY     # rotation of the bone relative to its parent at rest
	var axis_p: Vector3 = Vector3.UP                 # bone axis (to its child) in the parent's frame, at rest
	var neutral: Quaternion = Quaternion.IDENTITY    # relaxed pose as a deviation from rest (parent's frame)
	var start_dev: Quaternion = Quaternion.IDENTITY  # deviation the moment the ragdoll started
	var hinge: bool = false
	var hinge_axis_p: Vector3 = Vector3.RIGHT
	var lo: float = 0.0
	var hi: float = 0.0
	var swing: float = 1.0
	var twist: float = 0.5
	var inertia: float = 0.01
	var i_red: float = 0.01
	var t_id: int = -1
	var t_pid: int = -1

var _ctrl: RagdollController
var _sk: Skeleton3D
var _joints: Array[_Joint] = []
var _root: PhysicalBone3D
var _on: bool = false
var _need_capture: bool = false
var _age: float = 0.0
var _fade_target: float = 0.0
var _fade_rate: float = 0.0
var _rng := RandomNumberGenerator.new()


## Build the joint table. Call once after RagdollController.build() (skeleton rest data only, nothing has to be in the tree).
func setup(ctrl: RagdollController) -> void:
	_ctrl = ctrl
	_sk = ctrl.skeleton
	_joints.clear()
	_root = ctrl.by_short.get("Hips") as PhysicalBone3D
	if _sk == null:
		return
	var fwd: Vector3 = ctrl._rest_forward()
	var hips_id := _sk.find_bone(ctrl._prefix + "Hips")
	var hips_o: Vector3 = _sk.get_bone_global_rest(hips_id).origin if hips_id >= 0 else Vector3.ZERO
	for short in PARENT.keys():
		var pb := ctrl.by_short.get(short) as PhysicalBone3D
		if pb == null:
			continue
		var pshort := String(PARENT[short])
		while pshort != "" and not ctrl.by_short.has(pshort):
			pshort = String(PARENT.get(pshort, ""))
		if pshort == "":
			continue
		var j := _Joint.new()
		j.name = short
		j.pname = pshort
		j.pb = pb
		j.parent = ctrl.by_short[pshort] as PhysicalBone3D
		j.id = _sk.find_bone(ctrl._prefix + short)
		j.pid = _sk.find_bone(ctrl._prefix + pshort)
		if j.id < 0 or j.pid < 0:
			continue
		var rc: Basis = _sk.get_bone_global_rest(j.id).basis.orthonormalized()
		var rp: Basis = _sk.get_bone_global_rest(j.pid).basis.orthonormalized()
		var qrp := Quaternion(rp)
		j.l_rest = Quaternion(rp.inverse() * rc).normalized()
		# direction of the bone (toward its child) in skeleton rest space: the body frame of the physical bone has z = -direction
		var d_rest: Vector3 = (rc * -pb.body_offset.basis.z).normalized()
		j.axis_p = (rp.inverse() * d_rest).normalized()
		# character-space directions
		var rel: Vector3 = _sk.get_bone_global_rest(j.id).origin - hips_o
		var lat: Vector3 = rel - fwd * rel.dot(fwd)
		lat.y = 0.0
		var out_dir: Vector3 = lat.normalized() if lat.length() > 0.01 else Vector3.ZERO
		var dirs: Dictionary = {"FWD": fwd, "BACK": -fwd, "UP": Vector3.UP, "DOWN": Vector3.DOWN, "OUT": out_dir, "IN": -out_dir}
		# relaxed pose as a rotation in rest space, then re-expressed in the parent's frame
		var q := Quaternion.IDENTITY
		var cur: Vector3 = d_rest
		for e in NEUTRAL.get(short, []):
			var tw: Vector3 = dirs.get(String(e[0]), Vector3.ZERO)
			var ax: Vector3 = cur.cross(tw)
			if ax.length() < 0.05:
				continue
			var step := Quaternion(ax.normalized(), deg_to_rad(float(e[1])))
			q = step * q
			cur = step * cur
		j.neutral = qrp.inverse() * q * qrp
		var part: Array = ctrl._part_of(pb)
		if int(part[4]) == 1:
			j.hinge = true
			var kind := "Leg" if short.ends_with("Leg") else "ForeArm"
			var flex: Vector3 = dirs["BACK"] if kind == "Leg" else dirs["FWD"]
			j.hinge_axis_p = (rp.inverse() * d_rest.cross(flex).normalized()).normalized()
			var rng: Array = RagdollController.HINGE_RANGE[kind]
			j.lo = deg_to_rad(float(rng[0]))
			j.hi = deg_to_rad(float(rng[1]))
		else:
			var lim: Array = RagdollController.joint_limits(short)
			j.swing = deg_to_rad(float(lim[0]))
			j.twist = deg_to_rad(float(lim[1]))
		j.inertia = _inertia_of(pb)
		_joints.append(j)
	for j in _joints:
		var ip: float = _inertia_of(j.parent)
		j.i_red = j.inertia * ip / (j.inertia + ip)


## Start (the ragdoll has just started). start_strength 0 = limp, 1 = hold the pose of target_skeleton (active ragdoll).
func begin(start_strength: float = 0.0) -> void:
	if _ctrl == null or not enabled:
		return
	strength = clampf(start_strength, 0.0, 1.0)
	_fade_rate = 0.0
	_age = 0.0
	_need_capture = true
	yielded.clear()
	if _ctrl.rng_seed >= 0:
		_rng.seed = _ctrl.rng_seed + 7919
	else:
		_rng.randomize()
	_resolve_target_ids()
	if _on:
		return
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null:
		tree.physics_frame.connect(_step)
		_on = true


func end() -> void:
	if not _on:
		return
	_on = false
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and tree.physics_frame.is_connected(_step):
		tree.physics_frame.disconnect(_step)


func set_target_skeleton(sk: Skeleton3D) -> void:
	target_skeleton = sk
	_resolve_target_ids()


## Fade the strength (seconds). Fast and to 0 = stumble / fall, slow and to 1 = get back on the feet (needs a target pose).
func fade_to(value: float, seconds: float) -> void:
	_fade_target = clampf(value, 0.0, 1.0)
	_fade_rate = absf(_fade_target - strength) / maxf(seconds, 0.01)


func stumble(seconds: float = 0.4) -> void:
	fade_to(0.0, seconds)


func recover(seconds: float = 0.8) -> void:
	fade_to(1.0, seconds)


## Explosion / big impact. Linear push + a spin on shoulders and legs with a bit of randomness (limbs never move in unison).
## power = push speed (m/s) at the centre, radius = distance where it reaches zero.
func apply_blast(origin: Vector3, power: float, radius: float = 8.0) -> void:
	if _ctrl == null or not _ctrl.active:
		return
	var max_dv := 0.0
	for pb in _ctrl.bones:
		if not is_instance_valid(pb) or not pb.is_inside_tree():
			continue
		var short := String(pb.name).trim_prefix("PB_")
		var d: Vector3 = pb.global_position - origin
		var dist := d.length()
		var fall := pow(clampf(1.0 - dist / maxf(radius, 0.1), 0.0, 1.0), 1.5)
		if fall <= 0.0:
			continue
		var dir: Vector3 = (d / dist) if dist > 0.01 else Vector3.UP
		dir = (dir + Vector3.UP * 0.3).normalized()
		var dv := minf(power * fall * _rng.randf_range(0.85, 1.15), MAX_BLAST_DV)
		max_dv = maxf(max_dv, dv)
		var rid: RID = pb.get_rid()
		PhysicsServer3D.body_apply_central_impulse(rid, dir * dv * pb.mass)
		var w: float = float(BLAST_ROT_WEIGHT.get(short, 0.0))
		if w > 0.0:
			var base: Vector3 = dir.cross(Vector3.UP)
			if base.length() < 0.1:
				base = Vector3.RIGHT
			var rnd := Vector3(_rng.randf_range(-1, 1), _rng.randf_range(-1, 1), _rng.randf_range(-1, 1))
			if rnd.length() < 0.1:
				rnd = Vector3.FORWARD
			var axis: Vector3 = (base.normalized() * (1.0 - BLAST_RANDOM) + rnd.normalized() * BLAST_RANDOM).normalized()
			# the left and the right limb turn opposite ways most of the time (a flail), with an occasional exception
			var side: float = -1.0 if short.begins_with("Right") else 1.0
			if _rng.randf() < 0.15:
				side = -side
			var dw := minf(dv * BLAST_ROT_GAIN * w * _rng.randf_range(0.6, 1.4), MAX_BLAST_DW)
			PhysicsServer3D.body_apply_torque_impulse(rid, axis * side * dw * _inertia_of(pb))
	if auto_stumble and max_dv > HIT_FALL_SPEED and strength > 0.0:
		stumble(0.25)


## One impact on one bone (bullet, melee, car). impulse = world-space linear impulse; the torque comes from the lever arm to the bone centre.
func apply_hit(short: String, impulse: Vector3, world_point: Vector3) -> void:
	var pb := _ctrl.by_short.get(short) as PhysicalBone3D if _ctrl != null else null
	if pb == null or not pb.is_inside_tree() or not impulse.is_finite():
		return
	var imp := impulse.limit_length(pb.mass * MAX_BLAST_DV)
	var rid: RID = pb.get_rid()
	PhysicsServer3D.body_apply_central_impulse(rid, imp)
	var lever: Vector3 = world_point - pb.global_position
	var spin: Vector3 = lever.cross(imp) * _rng.randf_range(0.7, 1.3)
	PhysicsServer3D.body_apply_torque_impulse(rid, spin.limit_length(_inertia_of(pb) * MAX_BLAST_DW))
	if auto_stumble and imp.length() / maxf(pb.mass, 0.1) > HIT_FALL_SPEED and strength > 0.0:
		stumble(0.25)


## ---------------- per physics frame ----------------
func _step() -> void:
	if _ctrl == null or not enabled or not is_instance_valid(_sk) or not _sk.is_inside_tree():
		end()
		return
	if not _ctrl.active:
		return
	var dt: float = 1.0 / float(Engine.physics_ticks_per_second)
	var sb: Basis = _sk.global_transform.basis.orthonormalized()
	var bb: Dictionary = _basis_map(sb)
	if _need_capture:
		_need_capture = false
		for j in _joints:
			j.start_dev = _dev(j, bb)
		return
	_age += dt
	var ramp := clampf(_age / RAMP_TIME, 0.0, 1.0)
	if _fade_rate > 0.0:
		strength = move_toward(strength, _fade_target, _fade_rate * dt)
		if is_equal_approx(strength, _fade_target):
			_fade_rate = 0.0
	for j in _joints:
		if not is_instance_valid(j.pb) or not is_instance_valid(j.parent) or not bb.has(j.name) or not bb.has(j.pname):
			continue
		var rot: Basis = sb * (bb[j.pname] as Basis)   # parent frame -> world
		var dev: Quaternion = _dev(j, bb)
		var w_local: Vector3 = rot.inverse() * (j.pb.angular_velocity - j.parent.angular_velocity)
		var a: Vector3 = _limit_alpha(j, dev, w_local) * limit_gain + _pose_alpha(j, dev, w_local) * (1.0 - float(yielded.get(j.name, 0.0)))
		var spin := w_local.length()
		if spin > JOINT_FAST:
			a -= w_local * (JOINT_BRAKE * (1.0 - JOINT_FAST / spin))
		a = (a * ramp).limit_length(MAX_ALPHA)
		if not a.is_finite():
			continue
		var imp: Vector3 = (rot * a) * (j.i_red * dt)
		PhysicsServer3D.body_apply_torque_impulse(j.pb.get_rid(), imp)
		PhysicsServer3D.body_apply_torque_impulse(j.parent.get_rid(), -imp)
	_drive_root(dt * ramp)


## Skeleton-space orientation of every simulated bone, straight from the physics bodies.
func _basis_map(sb: Basis) -> Dictionary:
	var m: Dictionary = {}
	var inv := sb.inverse()
	for short in _ctrl.by_short.keys():
		var pb := _ctrl.by_short[short] as PhysicalBone3D
		if pb != null and is_instance_valid(pb) and pb.is_inside_tree():
			m[short] = (inv * pb.global_transform.basis * pb.body_offset.basis.inverse()).orthonormalized()
	return m


## Deviation of the joint from the rest pose, in the frame of the parent bone.
func _dev(j: _Joint, bb: Dictionary) -> Quaternion:
	if not bb.has(j.name) or not bb.has(j.pname):
		return j.start_dev
	var l: Basis = (bb[j.pname] as Basis).inverse() * (bb[j.name] as Basis)
	return (Quaternion(l.orthonormalized()) * j.l_rest.inverse()).normalized()


func _limit_alpha(j: _Joint, dev: Quaternion, w: Vector3) -> Vector3:
	var a := Vector3.ZERO
	var keep := 1.0 - SOFT_START
	if j.hinge:
		var th := _signed_twist(dev, j.hinge_axis_p)
		a += _soft_wall(j.hinge_axis_p, th, j.lo, j.hi, (j.hi - j.lo) * keep, w)
	else:
		var tq := _twist_of(dev, j.axis_p)
		var sv := _rotvec(dev * tq.inverse())
		var ang := sv.length()
		if ang > 1e-5:
			a += _soft_wall(sv / ang, ang, -1e9, j.swing, j.swing * keep, w)
		a += _soft_wall(j.axis_p, _signed_twist(dev, j.axis_p), -j.twist, j.twist, j.twist * keep, w)
	return a


## Progressive wall: nothing until the soft zone, then spring (grows with the square of the penetration) + damping against movement toward the limit.
func _soft_wall(axis: Vector3, x: float, lo: float, hi: float, zone: float, w: Vector3) -> Vector3:
	var out := Vector3.ZERO
	var z := maxf(zone, 0.02)
	var v := w.dot(axis)
	var p := x - (hi - z)
	if p > 0.0:
		out -= axis * (LIMIT_STIFFNESS * p * (1.0 + p / z))
		if v > 0.0:
			out -= axis * (LIMIT_DAMPING * minf(p / z, 1.5) * v)
	p = (lo + z) - x
	if p > 0.0:
		out += axis * (LIMIT_STIFFNESS * p * (1.0 + p / z))
		if v < 0.0:
			out -= axis * (LIMIT_DAMPING * minf(p / z, 1.5) * v)
	return out


## Blend of the relaxed pose (strength 0) and the target pose (strength 1).
func _pose_alpha(j: _Joint, dev: Quaternion, w: Vector3) -> Vector3:
	var s := clampf(strength, 0.0, 1.0)
	var out := Vector3.ZERO
	if neutral_gain > 0.0 and s < 1.0:
		out += (_rotvec(j.neutral * dev.inverse()) * NEUTRAL_STIFFNESS - w * NEUTRAL_DAMPING) * (neutral_gain * (1.0 - s))
	if s > 0.0:
		out += (_rotvec(_target_dev(j) * dev.inverse()) * ANIM_STIFFNESS - w * ANIM_DAMPING) * s
	return out


func _target_dev(j: _Joint) -> Quaternion:
	if target_skeleton == null or not is_instance_valid(target_skeleton) or j.t_id < 0 or j.t_pid < 0:
		return j.start_dev
	var sp: Basis = target_skeleton.get_bone_global_pose(j.t_pid).basis.orthonormalized()
	var sc: Basis = target_skeleton.get_bone_global_pose(j.t_id).basis.orthonormalized()
	return (Quaternion((sp.inverse() * sc).orthonormalized()) * j.l_rest.inverse()).normalized()


func _resolve_target_ids() -> void:
	for j in _joints:
		if target_skeleton != null and is_instance_valid(target_skeleton):
			j.t_id = target_skeleton.find_bone(_ctrl._prefix + j.name)
			j.t_pid = target_skeleton.find_bone(_ctrl._prefix + j.pname)
		else:
			j.t_id = -1
			j.t_pid = -1


## Active ragdoll root: the hips follow the animated hips (position + orientation) with the same strength.
func _drive_root(dt: float) -> void:
	if strength <= 0.01 or target_skeleton == null or not is_instance_valid(target_skeleton) or _root == null or not is_instance_valid(_root) or not _root.is_inside_tree():
		return
	var tid := target_skeleton.find_bone(_ctrl._prefix + "Hips")
	if tid < 0:
		return
	var tt: Transform3D = target_skeleton.global_transform * target_skeleton.get_bone_global_pose(tid) * _root.body_offset
	var err: Vector3 = tt.origin - _root.global_position
	if auto_stumble and strength > 0.5 and err.length() > STUMBLE_DISTANCE:
		stumble(0.45)
	var rid: RID = _root.get_rid()
	var acc: Vector3 = err * ROOT_STIFFNESS - _root.linear_velocity * ROOT_DAMPING
	acc += Vector3.UP * (9.8 * BODY_SUPPORT)
	PhysicsServer3D.body_apply_central_impulse(rid, (acc * _total_mass() * strength).limit_length(_total_mass() * 40.0) * dt)
	var qe := Quaternion(tt.basis.orthonormalized()) * Quaternion(_root.global_transform.basis.orthonormalized()).inverse()
	var alpha: Vector3 = _rotvec(qe) * ROOT_ANG_STIFFNESS - _root.angular_velocity * ROOT_ANG_DAMPING
	PhysicsServer3D.body_apply_torque_impulse(rid, alpha.limit_length(MAX_ALPHA) * (_inertia_of(_root) * 3.0 * strength * dt))


func _total_mass() -> float:
	var m := 0.0
	for pb in _ctrl.bones:
		if is_instance_valid(pb):
			m += pb.mass
	return m


## ---------------- math helpers ----------------
## Rotation vector (axis * angle, shortest way) of a quaternion.
static func _rotvec(q: Quaternion) -> Vector3:
	q = q.normalized()
	if q.w < 0.0:
		q = Quaternion(-q.x, -q.y, -q.z, -q.w)
	var v := Vector3(q.x, q.y, q.z)
	var l := v.length()
	if l < 1e-6:
		return Vector3.ZERO
	return v / l * (2.0 * atan2(l, q.w))


## Twist part of q about `axis` (q = swing * twist).
static func _twist_of(q: Quaternion, axis: Vector3) -> Quaternion:
	var p := axis * Vector3(q.x, q.y, q.z).dot(axis)
	var t := Quaternion(p.x, p.y, p.z, q.w)
	if t.length_squared() < 1e-10:
		return Quaternion.IDENTITY
	return t.normalized()


## Signed twist angle (rad, -PI..PI) of q about `axis`.
static func _signed_twist(q: Quaternion, axis: Vector3) -> float:
	var s := Vector3(q.x, q.y, q.z).dot(axis)
	return wrapf(2.0 * atan2(s, q.w), -PI, PI)


static func _inertia_of(pb: PhysicalBone3D) -> float:
	var r := 0.08
	var h := 0.3
	for ch in pb.get_children():
		if ch is CollisionShape3D and (ch as CollisionShape3D).shape is CapsuleShape3D:
			var cap := (ch as CollisionShape3D).shape as CapsuleShape3D
			r = cap.radius
			h = cap.height
			break
	return maxf(pb.mass * (h * h / 12.0 + r * r * 0.25), 0.002)
