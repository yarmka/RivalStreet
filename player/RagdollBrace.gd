extends RefCounted
class_name RagdollBrace
## Body protection on top of the ragdoll (section 3). Predicts where the head / chest will hit and moves the limbs with muscle
## torques (same equal-and-opposite impulses as RagdollSoftness, the joint limits still apply):
##   REACH  : the arms go out toward the coming surface.
##   GUARD  : the arms cover the head when there is no time left to reach.
##   From behind the arms stay out of it: the chin tucks on a floor hit, nothing against a wall (swinging the arms or the
##   head there drove the back of the head harder into the surface than a limp body).
##   FEET   : airborne and still upright: the feet are placed under the centre of mass, knees bent.
## HumanMotorController decides how strong this is (0 = none: dead, passive or unconscious body).

const T = preload("res://player/movement/MovementTuning.gd")

enum Mode { NONE, REACH, GUARD }

const SIDES: Array = [["Left", 1.0], ["Right", -1.0]]
const CHILDREN: Dictionary = {
	"LeftArm": ["LeftForeArm", "LeftHand"], "RightArm": ["RightForeArm", "RightHand"],
	"LeftForeArm": ["LeftHand"], "RightForeArm": ["RightHand"],
	"LeftUpLeg": ["LeftLeg", "LeftFoot"], "RightUpLeg": ["RightLeg", "RightFoot"],
	"LeftLeg": ["LeftFoot"], "RightLeg": ["RightFoot"],
}

## admin test map only: lets the tester compare with / without protection
static var test_off: bool = false

var mode: int = Mode.NONE
var feet: bool = false
var gain: float = 0.0
var time_to_hit: float = -1.0
var rays_cast: int = 0

var _c: RagdollController
var _behind: bool = false
var _on: bool = false
var _tick: int = 0
var _age: float = 0.0
var _hold: float = 0.0          # keeps the pose a little after the prediction stops seeing the surface (it has just hit)
var _after_hit: float = 0.0
var _moved: bool = false
var _point := Vector3.ZERO
var _normal := Vector3.UP


func begin(ctrl: RagdollController, strength: float) -> void:
	end()
	_c = ctrl
	gain = clampf(strength, 0.0, 1.0)
	if gain <= 0.0 or not T.BRACE_ENABLED or test_off:
		return
	_tick = 0
	_age = 0.0
	_hold = 0.0
	_after_hit = 0.0
	_behind = false
	_moved = false
	mode = Mode.NONE
	feet = false
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null:
		tree.physics_frame.connect(_step)
		_on = true


func end() -> void:
	if _c != null and _c.soft != null:
		_c.soft.yielded.clear()
	mode = Mode.NONE
	feet = false
	if not _on:
		return
	_on = false
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and tree.physics_frame.is_connected(_step):
		tree.physics_frame.disconnect(_step)


func _bone(n: String) -> PhysicalBone3D:
	var pb := _c.by_short.get(n) as PhysicalBone3D
	return pb if pb != null and is_instance_valid(pb) and pb.is_inside_tree() else null


func _step() -> void:
	if _c == null or not _c.active:
		end()
		return
	var head := _bone("Head")
	var chest := _bone("Spine2")
	var hips := _bone("Hips")
	if head == null or chest == null or hips == null:
		return
	var dt: float = 1.0 / float(Engine.physics_ticks_per_second)
	_age += dt
	_hold = maxf(_hold - dt, 0.0)
	if time_to_hit >= 0.0:
		time_to_hit = maxf(time_to_hit - dt, 0.0)
	if _tick % T.BRACE_PREDICT_TICKS == 0:
		_predict(head, chest, hips)
	_tick += 1
	if _hold <= 0.0:
		mode = Mode.NONE
		feet = false
	# once the chest has arrived and stopped, the muscles let go (no statue on the ground)
	_moved = _moved or chest.linear_velocity.length() > 1.6
	if (_moved or _age > 2.0) and chest.linear_velocity.length() < 0.8:
		_after_hit += dt
		if _after_hit > T.BRACE_RELEASE_SECS:
			end()
			return
	else:
		_after_hit = 0.0
	var k: float = gain * clampf(_age / 0.1, 0.0, 1.0)
	if _c.soft != null:
		_c.soft.yielded.clear()
	if mode != Mode.NONE:
		_arms(head, chest, k, dt)
	if feet:
		_legs(hips, k, dt)


## Ballistic look-ahead from the head and the chest: two short ray segments each.
func _predict(head: PhysicalBone3D, chest: PhysicalBone3D, hips: PhysicalBone3D) -> void:
	var space := head.get_world_3d().direct_space_state
	var g := Vector3.DOWN * 9.8
	var best := 99.0
	var best_hit: Dictionary = {}
	var skip: Array[RID] = []
	for pb in _c.bones:
		skip.append(pb.get_rid())
	for pb in [head, chest]:
		var v: Vector3 = (pb as PhysicalBone3D).linear_velocity
		if v.length() < T.BRACE_MIN_SPEED:
			continue
		var from: Vector3 = (pb as PhysicalBone3D).global_position
		var t0 := 0.0
		for s in 2:
			var t1: float = T.BRACE_LOOK_SECS * float(s + 1) / 2.0
			var p: Vector3 = (pb as PhysicalBone3D).global_position + v * t1 + g * (0.5 * t1 * t1)
			var q := PhysicsRayQueryParameters3D.create(from, p, 1, skip)
			rays_cast += 1
			var h: Dictionary = space.intersect_ray(q)
			if not h.is_empty():
				var seg: float = from.distance_to(p)
				var t: float = lerpf(t0, t1, from.distance_to(h["position"]) / maxf(seg, 0.001))
				if t < best:
					best = t
					best_hit = h
				break
			from = p
			t0 = t1
	feet = false
	var up: Vector3 = (chest.global_position - hips.global_position).normalized()
	if hips.linear_velocity.y < -T.BRACE_FEET_FALL_SPEED and up.y > T.BRACE_FEET_UPRIGHT:
		var q := PhysicsRayQueryParameters3D.create(hips.global_position, hips.global_position + Vector3.DOWN * 4.0, 1, skip)
		rays_cast += 1
		var h: Dictionary = space.intersect_ray(q)
		if not h.is_empty() and hips.global_position.y - (h["position"] as Vector3).y > 1.15:
			feet = true
			_hold = 0.35
	if best_hit.is_empty():
		return
	time_to_hit = best
	_point = best_hit["position"]
	_normal = best_hit["normal"]
	_hold = 0.45
	var front: Vector3 = _chest_forward(chest)
	var to_surface: Vector3 = -_normal   # the body is travelling into this surface
	var behind: bool = front.dot(to_surface) < -0.25
	# a wall that is close: no time to swing straight arms up, the forearms cover the head
	_behind = behind
	var wall_close: bool = absf(_normal.y) < 0.5 and best < T.BRACE_WALL_GUARD_SECS
	mode = Mode.GUARD if behind or wall_close or (best < T.BRACE_GUARD_SECS and mode != Mode.REACH) else Mode.REACH


func _chest_forward(chest: PhysicalBone3D) -> Vector3:
	var sk := _c.skeleton
	var id := sk.find_bone(_c._prefix + "Spine2")
	var rest: Basis = sk.get_bone_global_rest(id).basis.orthonormalized()
	var bone: Basis = chest.global_basis * chest.body_offset.basis.inverse()
	return (bone.orthonormalized() * (rest.inverse() * _c._rest_forward())).normalized()


func _arms(head: PhysicalBone3D, chest: PhysicalBone3D, k: float, dt: float) -> void:
	var fwd: Vector3 = _chest_forward(chest)
	var up: Vector3 = (head.global_position - chest.global_position).normalized()
	var left: Vector3 = up.cross(fwd).normalized()
	if _behind:
		if absf(_normal.y) >= 0.5:   # floor behind him: chin toward the chest
			_aim(head, chest, (up + fwd * 0.45).normalized(), k * 0.7, dt)
		return
	for side in SIDES:
		var upper := _bone(String(side[0]) + "Arm")
		var fore := _bone(String(side[0]) + "ForeArm")
		if upper == null or fore == null:
			continue
		var out: Vector3 = left * float(side[1])
		var du: Vector3
		var df: Vector3
		if mode == Mode.REACH:
			# hands toward the predicted contact, a shoulder width apart, elbows a little bent so they can give way
			var target: Vector3 = _point + out * 0.28
			var shoulder: Vector3 = upper.global_position + upper.global_basis.z * 0.14
			var d: Vector3 = (target - shoulder).normalized()
			du = (d + out * 0.25).normalized()
			df = (d - out * 0.1 + up * 0.15).normalized()
		else:
			# elbows forward, forearms folded up beside the head
			du = (fwd * 0.9 + out * 0.35 + up * 0.25).normalized()
			var fore_at: Vector3 = fore.global_position + fore.global_basis.z * 0.13
			df = (head.global_position + out * 0.1 - fore_at).normalized()
		_aim(upper, chest, du, k, dt)
		_aim(fore, upper, df, k, dt)
	# chin toward the chest so the head is not the first thing to arrive
	if mode == Mode.GUARD:
		_aim(head, chest, (up + fwd * 0.45).normalized(), k * 0.7, dt)


func _legs(hips: PhysicalBone3D, k: float, dt: float) -> void:
	var com := Vector3.ZERO
	var vel := Vector3.ZERO
	var m := 0.0
	for pb in _c.bones:
		com += pb.global_position * pb.mass
		vel += pb.linear_velocity * pb.mass
		m += pb.mass
	com /= m
	vel /= m
	var lead := Vector3(vel.x, 0.0, vel.z) * T.BRACE_FEET_LEAD
	var chest := _bone("Spine2")
	var fwd: Vector3 = _chest_forward(chest)
	fwd = Vector3(fwd.x, 0.0, fwd.z).normalized()
	for side in SIDES:
		var thigh := _bone(String(side[0]) + "UpLeg")
		var shin := _bone(String(side[0]) + "Leg")
		if thigh == null or shin == null:
			continue
		var hip: Vector3 = thigh.global_position + thigh.global_basis.z * 0.2
		var foot := Vector3(com.x + lead.x, hip.y - 0.82, com.z + lead.z)
		var d: Vector3 = (foot - hip).normalized()
		_aim(thigh, hips, (d + fwd * 0.28).normalized(), k, dt)
		_aim(shin, thigh, (d - fwd * 0.22).normalized(), k, dt)


## Muscle torque that turns `pb` (its -Z = toward the child bone) to `want`, pushing against its parent.
func _aim(pb: PhysicalBone3D, parent: PhysicalBone3D, want: Vector3, k: float, dt: float) -> void:
	if k <= 0.0 or not want.is_finite() or want.length() < 0.5:
		return
	var cur: Vector3 = -pb.global_basis.z.normalized()
	var axis: Vector3 = cur.cross(want)
	var s: float = axis.length()
	var err: Vector3 = axis / s * atan2(s, cur.dot(want)) if s > 0.0001 else Vector3.ZERO
	var w: Vector3 = pb.angular_velocity - parent.angular_velocity
	w -= cur * w.dot(cur)   # never drive the roll about the bone: its inertia is tiny and the joint would start to spin
	var a: Vector3 = (err * T.BRACE_STIFFNESS - w * T.BRACE_DAMPING).limit_length(T.BRACE_MAX_ALPHA) * k
	# inertia of the whole limb that hangs on this joint (parallel axis), not only of the first capsule, or it hardly moves
	var short := String(pb.name).trim_prefix("PB_")
	var i1: float = _limb_inertia(pb, short)
	var i2: float = RagdollSoftness._inertia_of(parent) + parent.mass * parent.body_offset.origin.length_squared()
	if _c.soft != null:
		_c.soft.yielded[short] = k
	var imp: Vector3 = a * (i1 * i2 / (i1 + i2) * dt)
	PhysicsServer3D.body_apply_torque_impulse(pb.get_rid(), imp)
	PhysicsServer3D.body_apply_torque_impulse(parent.get_rid(), -imp)


func _limb_inertia(pb: PhysicalBone3D, short: String) -> float:
	var joint: Vector3 = pb.global_transform * pb.body_offset.affine_inverse().origin
	var sum: float = RagdollSoftness._inertia_of(pb) + pb.mass * pb.global_position.distance_squared_to(joint)
	for n in CHILDREN.get(short, []):
		var c := _bone(n)
		if c != null:
			sum += c.mass * c.global_position.distance_squared_to(joint)
	return sum
