extends RefCounted
class_name RagdollRoll
## Tumbling control on top of the ragdoll (section 4): flat ground, slopes and stairs. No raycasts.
##   SPIN   : a bone that spins faster than a body can is eased back (softly, the hard guard stays at 20 rad/s).
##   BOUNCE : the body as a whole is not thrown back up after it has fallen.
##   SETTLE : once it moves slowly the damping rises so it comes to rest; if it starts rolling again the damping drops back.

const T = preload("res://player/movement/MovementTuning.gd")

var _c: RagdollController
var _on: bool = false
var _slow: float = 0.0
var _fell: bool = false
var _damped: bool = false
var _base: Array = []   # [linear_damp, angular_damp] of every bone at the start


func begin(ctrl: RagdollController) -> void:
	end()
	_c = ctrl
	if not T.ROLL_CONTROL_ENABLED:
		return
	_slow = 0.0
	_fell = false
	_damped = false
	_base.clear()
	for pb in _c.bones:
		_base.append([pb.linear_damp, pb.angular_damp])
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null:
		tree.physics_frame.connect(_step)
		_on = true


func end() -> void:
	if _damped:
		_set_damping(false)
	if not _on:
		return
	_on = false
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and tree.physics_frame.is_connected(_step):
		tree.physics_frame.disconnect(_step)


func _set_damping(high: bool) -> void:
	_damped = high
	for i in mini(_c.bones.size(), _base.size()):
		var pb: PhysicalBone3D = _c.bones[i]
		if not is_instance_valid(pb):
			continue
		# maxf: a recovery of the guard may have set a stronger damping, never weaken it
		pb.linear_damp = maxf(pb.linear_damp, T.ROLL_REST_LIN_DAMP) if high else float(_base[i][0])
		pb.angular_damp = maxf(pb.angular_damp, T.ROLL_REST_ANG_DAMP) if high else float(_base[i][1])


func _step() -> void:
	if _c == null or not _c.active:
		end()
		return
	var mass := 0.0
	var vel := Vector3.ZERO
	for pb in _c.bones:
		if not is_instance_valid(pb) or not pb.is_inside_tree():
			return
		mass += pb.mass
		vel += pb.linear_velocity * pb.mass
	if mass <= 0.0:
		return
	vel /= mass
	var dt: float = 1.0 / float(Engine.physics_ticks_per_second)
	_fell = _fell or vel.y < -T.ROLL_FALL_SPEED
	var lift: float = vel.y - T.ROLL_BOUNCE_MAX if _fell else 0.0
	for pb in _c.bones:
		if lift > 0.0:
			pb.linear_velocity -= Vector3(0.0, lift, 0.0)
		var w: float = pb.angular_velocity.length()
		if w > T.ROLL_SPIN_SOFT:
			pb.angular_velocity *= lerpf(w, T.ROLL_SPIN_SOFT, T.ROLL_SPIN_PULL) / w
	var speed: float = vel.length()
	_slow = _slow + dt if speed < T.ROLL_REST_SPEED else 0.0
	if not _damped and _slow > T.ROLL_REST_DELAY:
		_set_damping(true)
	elif _damped and speed > T.ROLL_REST_SPEED * 1.8:
		_set_damping(false)
