extends RefCounted
class_name RagdollController
## Builds a PhysicalBoneSimulator3D on the Mixamo skeleton at runtime and switches it on at death.
## Bones go limp, keep the player's momentum and fall at once.
## Every bone collides with the world AND with the bones it is not attached to (arm vs torso, hand vs leg, leg vs leg ...),
## so limbs can no longer pass through each other. Neighbouring bones are excluded in NO_COLLISION: their capsules
## overlap at the joint by design and would fight the joint.

const PARTS: Array = [
	# bone, child bone (for length), radius, mass, joint(0=cone,1=hinge), hinge axis (skeleton rest space), limits
	["Hips", "Spine", 0.12, 9.0, 0],
	["Spine1", "Spine2", 0.12, 8.0, 0],
	["Spine2", "Neck", 0.13, 8.0, 0],
	["Head", "HeadTop_End", 0.09, 4.0, 0],
	["LeftArm", "LeftForeArm", 0.05, 2.0, 0],
	["LeftForeArm", "LeftHand", 0.04, 1.5, 1],
	["LeftHand", "LeftHandMiddle1", 0.04, 0.6, 0],
	["RightArm", "RightForeArm", 0.05, 2.0, 0],
	["RightForeArm", "RightHand", 0.04, 1.5, 1],
	["RightHand", "RightHandMiddle1", 0.04, 0.6, 0],
	["LeftUpLeg", "LeftLeg", 0.085, 6.0, 0],
	["LeftLeg", "LeftFoot", 0.065, 3.5, 1],
	["LeftFoot", "LeftToeBase", 0.05, 1.0, 0],
	["RightUpLeg", "RightLeg", 0.085, 6.0, 0],
	["RightLeg", "RightFoot", 0.065, 3.5, 1],
	["RightFoot", "RightToeBase", 0.05, 1.0, 0],
]

## Bone pairs that never collide with each other (joint neighbours, including bones skipped between two physical bones).
## Bodies were too light (any touch moved them): every bone is this much heavier.
const MASS_SCALE: float = 4.0

## Cone joints: [swing, twist] in degrees per bone, measured from the pose at the moment of the fall.
## swing = how far the bone may leave the direction it had relative to its parent; twist = how far it may roll about its OWN axis.
## Both are hard limits (Jolt swing-twist constraint), so a limb can never spin round and round the way the old 6DOF joint allowed.
## Knees / elbows are not here: they are real hinges (see HINGE_RANGE).
## Godot / Jolt takes the cone span as a FULL angle: the measured range was about twice the number given, so spans are halved here
## and the table above stays in the angle the bone may really move away from its start (each way).
const SPAN_SCALE: float = 0.5

static func joint_limits(n: String) -> Array:
	var l: Array
	if n == "Head": l = [55.0, 40.0]
	elif n == "Spine1": l = [35.0, 25.0]
	elif n.begins_with("Spine") or n == "Hips": l = [30.0, 20.0]
	elif n.ends_with("Foot"): l = [45.0, 15.0]
	elif n.ends_with("Hand"): l = [60.0, 25.0]
	elif n.ends_with("UpLeg"): l = [80.0, 25.0]
	else: l = [100.0, 45.0]   # shoulders
	return [minf(float(l[0]) * LOOSE, 150.0), minf(float(l[1]) * LOOSE, 90.0)]

## Hinge flexion range in degrees (0 = straight, positive = the normal way the joint bends: the shin folds back, the forearm folds forward).
## A little negative play is allowed so a straight limb does not lock against the stop on the first frame.
const HINGE_RANGE: Dictionary = {"Leg": [-3.0, 100.0], "ForeArm": [-3.0, 125.0]}

## looseness multiplier (1.0 = the ranges above)
const LOOSE: float = 1.0

## capsule radius multiplier (thicker bodies = limbs stop earlier against the torso and each other)
const LIMB_THICKEN: float = 1.15

## ---- soft limits (RagdollSoftness) ----
## With soft_enabled the Jolt limits are only a WIDE backstop (the soft spring / damper does the real slowing down inside them).
const HARD_BACKSTOP_SCALE: float = 1.35   # cone spans x this
const HINGE_BACKSTOP_PAD: float = 10.0    # degrees added to both ends of the knee / elbow range
var soft_enabled: bool = true
var soft: RagdollSoftness

## ---- muscle tone (active ragdoll) ----
## Set by set_muscles() for the NEXT start() only; 0 = limp (the old behaviour, used by citizens and every caller that sets nothing).
var _tone: float = 0.0
var _tone_rest: float = 0.0
var _tone_fade: float = 0.0

## ---- body protection (RagdollBrace) ----
## Set for the NEXT start() only; 0 = no protective movement (death, citizens, every caller that sets nothing).
var _brace_gain: float = 0.0
var brace: RagdollBrace
var roll: RagdollRoll   # tumbling control (player bodies only)


func set_brace(strength: float) -> void:
	_brace_gain = clampf(strength, 0.0, 1.0)


## Living knock-down: the muscles resist at first, a little is left while lying. Death: they give way almost at once.
const KNOCK_TONE: float = 0.22
const KNOCK_TONE_REST: float = 0.04
const KNOCK_TONE_FADE: float = 0.6
const DEATH_TONE: float = 0.2
const DEATH_TONE_FADE: float = 0.35


func set_knock_muscles() -> void:
	set_muscles(KNOCK_TONE, KNOCK_TONE_REST, KNOCK_TONE_FADE)


func set_death_muscles() -> void:
	set_muscles(DEATH_TONE, 0.0, DEATH_TONE_FADE)


## The body holds the shape it had when it fell with strength `tone` (0..1) and relaxes to `rest` over `fade` seconds.
func set_muscles(tone: float, rest: float, fade: float) -> void:
	_tone = clampf(tone, 0.0, 1.0)
	_tone_rest = clampf(rest, 0.0, 1.0)
	_tone_fade = maxf(fade, 0.0)

const NO_COLLISION: Array = [
	["Hips", "Spine1"], ["Hips", "LeftUpLeg"], ["Hips", "RightUpLeg"], ["LeftUpLeg", "RightUpLeg"],
	["Spine1", "Spine2"], ["Spine2", "Head"], ["Spine2", "LeftArm"], ["Spine2", "RightArm"],
	["LeftArm", "LeftForeArm"], ["LeftForeArm", "LeftHand"],
	["RightArm", "RightForeArm"], ["RightForeArm", "RightHand"],
	["LeftUpLeg", "LeftLeg"], ["LeftLeg", "LeftFoot"],
	["RightUpLeg", "RightLeg"], ["RightLeg", "RightFoot"],
]

## ---- safety guard (a dead body must never go crazy / leave the map) ----
## Every physics frame while the ragdoll runs: no bone may move or spin faster than these limits (a depenetration blast from a
## wall / floor overlap used to throw the body across the map), and if the body still gets too far from where it fell or drops
## under the map it is put back at the last safe pose (taken every ~0.25 s while it was moving calmly) and calmed down.
const MAX_LIN_SPEED: float = 22.0
const MAX_ANG_SPEED: float = 20.0
const MAX_DRIFT: float = 30.0
const MAX_STRETCH: float = 2.6   # m: a bone further than this from the hips = the joints exploded (the body "goes crazy" and flies away)
const MAX_IMPULSE_SPEED: float = 12.0   # m/s: the most speed one hit impulse may give the chest
const MAX_DROP: float = 14.0
var _origin: Vector3 = Vector3.ZERO
var _safe: Array = []
var _guard_on: bool = false
var _recover_n: int = 0

## Citizen ragdolls are built AHEAD (while the body is alive and near, one body per WARM_GAP_MS for the whole city) and kept out of the tree
## (idle_detached), so a car hit / a shot only has to attach and start them. Before, the first hit built ~33 nodes + 16 joints in one frame
## (log 2026-12-10: 300-500 ms hitches at NpcDamage._knock / NpcDeath).
const WARM_GAP_MS: int = 350
static var _last_warm_ms: int = -100000

static func take_warm_slot() -> bool:
	var now: int = Time.get_ticks_msec()
	if now - _last_warm_ms < WARM_GAP_MS:
		return false
	_last_warm_ms = now
	return true

var simulator: PhysicalBoneSimulator3D
## Idle bodies keep NO physics bones in the world: the whole simulator sits outside the tree until the ragdoll starts (start() attaches it).
## Measured (log 2026-12-09): 240 PhysicalBone3D, 112 of them kinematic-moving by the skeleton every frame = 112 Jolt body updates per physics step
## (and 16 joints / bodies per cop pooled under the map). Same mechanism as the vehicle mode, which is already used on every car / heli entry.
var idle_detached: bool = false
var skeleton: Skeleton3D
var bones: Array[PhysicalBone3D] = []
var active: bool = false
var _prefix: String = "mixamorig_"
## Citizens (22-bone rig) have no HeadTop_End / finger bones: with this on, a part whose child bone is missing gets a short default length
## instead of being skipped (so the head and hands are simulated too). Off for the player (unchanged behaviour).
var allow_missing_child: bool = false
## Citizens: stiffer, human limits so the body falls and lies sprawled instead of folding into a ball (spine 20 deg, knees/elbows can only
## bend a little as a cone, more damping). Off for the player (unchanged).
var npc_mode: bool = false
## >= 0 makes the random start spin repeatable (tests); -1 = random
var rng_seed: int = -1
const FALLBACK_LEN: Dictionary = {"Head": 0.2, "LeftHand": 0.09, "RightHand": 0.09}
var _muted: Array = []
var by_short: Dictionary = {}   # short bone name ("Hips", "LeftArm" ...) -> PhysicalBone3D


func build(sk: Skeleton3D, world_mask: int = 1, ragdoll_layer: int = 1 << 7) -> void:
	skeleton = sk
	sk.set_meta("ragdoll", self)   # the SWAT rig (SwatRetarget) reads the simulated bones through this
	for pr in ["mixamorig_", "mixamorig:", "mixamorig", ""]:
		if sk.find_bone(pr + "Hips") >= 0:
			_prefix = pr
			break
	var by_name: Dictionary = {}
	simulator = PhysicalBoneSimulator3D.new()
	simulator.name = "RagdollSimulator"
	sk.add_child(simulator)
	for part in PARTS:
		var id := sk.find_bone(_prefix + String(part[0]))
		var child_id := sk.find_bone(_prefix + String(part[1]))
		if id < 0 or (child_id < 0 and not (allow_missing_child and FALLBACK_LEN.has(String(part[0])))):
			continue
		var pb := PhysicalBone3D.new()
		pb.name = "PB_" + String(part[0])
		simulator.add_child(pb)
		pb.bone_name = sk.get_bone_name(id)
		pb.joint_type = PhysicalBone3D.JOINT_TYPE_HINGE if int(part[4]) == 1 else PhysicalBone3D.JOINT_TYPE_CONE
		pb.mass = float(part[3]) * MASS_SCALE
		pb.collision_layer = ragdoll_layer
		pb.collision_mask = world_mask | ragdoll_layer # world + the other bones (self collision)
		if npc_mode:
			# corpse layer (bit 8): the bones of ONE body keep colliding with each other (limbs never pass through the body);
			# NpcActor adds collision exceptions against the bones of every other corpse.
			pb.collision_layer = ragdoll_layer << 1
			pb.collision_mask = world_mask | (ragdoll_layer << 1)
		pb.friction = 0.6
		pb.bounce = 0.0
		pb.linear_damp_mode = PhysicalBone3D.DAMP_MODE_REPLACE
		pb.angular_damp_mode = PhysicalBone3D.DAMP_MODE_REPLACE
		pb.linear_damp = 0.1
		pb.angular_damp = 0.3 if npc_mode else 0.35   # low damping: limbs keep swinging and settle by themselves, no stiff statue

		var dir: Vector3
		if child_id >= 0:
			dir = sk.get_bone_rest(child_id).origin # child position in this bone's frame
		else:
			var o: Vector3 = sk.get_bone_rest(id).origin
			dir = (o.normalized() if o.length() > 0.001 else Vector3.UP) * float(FALLBACK_LEN[String(part[0])])
		var length := maxf(dir.length(), 0.06)
		var dn := dir / length
		var up := Vector3.FORWARD if absf(dn.y) > 0.9 else Vector3.UP
		var zaxis := -dn
		var xaxis := up.cross(zaxis).normalized()
		var yaxis := zaxis.cross(xaxis).normalized()
		var body := Transform3D(Basis(xaxis, yaxis, zaxis), dn * (length * 0.5))
		pb.body_offset = body
		# cone joint: the twist axis of a Godot cone-twist joint is the joint's X axis, so X is put along the bone (the body's z)
		var joint := Transform3D(Basis(Vector3(0, 0, 1), Vector3(1, 0, 0), Vector3(0, 1, 0)), body.affine_inverse().origin)
		if int(part[4]) == 1:
			# hinge axis = character's side axis (knees) or vertical (elbows), expressed in the body frame; the hinge turns about the joint's Z
			var bone_basis := sk.get_bone_global_rest(id).basis.orthonormalized()
			var ax_local := (bone_basis.inverse() * _hinge_axis_rest(id, child_id)).normalized()
			var ax_body := body.basis.inverse() * ax_local
			var hx := ax_body.cross(Vector3.UP if absf(ax_body.y) < 0.9 else Vector3.RIGHT).normalized()
			var hy := ax_body.cross(hx).normalized()
			joint = Transform3D(Basis(hx, hy, ax_body), body.affine_inverse().origin)
		pb.joint_offset = joint

		var shape := CollisionShape3D.new()
		var cap := CapsuleShape3D.new()
		cap.radius = float(part[2]) * (1.0 if npc_mode else LIMB_THICKEN)
		cap.height = maxf(length + cap.radius, cap.radius * 2.0 + 0.01)
		shape.shape = cap
		shape.transform = Transform3D(Basis(Vector3(1, 0, 0), Vector3(0, 0, 1), Vector3(0, -1, 0)), Vector3.ZERO)
		pb.add_child(shape)
		bones.append(pb)
		by_name[String(part[0])] = pb
		by_short[String(part[0])] = pb
		_configure_joint(pb, part)
	_exclude_neighbours(by_name)
	set_collision_off(true)   # idle bones are not solid at all: they blocked cars / helicopters while boarding and gave sudden stops
	if idle_detached:
		_detach_idle()


func _exclude_neighbours(by_name: Dictionary) -> void:
	for pair in NO_COLLISION:
		var a := by_name.get(String(pair[0])) as PhysicalBone3D
		var b := by_name.get(String(pair[1])) as PhysicalBone3D
		if a == null or b == null:
			continue
		a.add_collision_exception_with(b)
		b.add_collision_exception_with(a)


func _configure_joint(pb: PhysicalBone3D, part: Array) -> void:
	if int(part[4]) == 1:
		_set_hinge(pb, part)
	else:
		var lim: Array = joint_limits(String(part[0]))
		var hs: float = HARD_BACKSTOP_SCALE if soft_enabled else 1.0
		_set_cone(pb, float(lim[0]) * SPAN_SCALE * hs, float(lim[1]) * SPAN_SCALE * hs)


var collision_off := false
var _saved_cols: Array = []


## Seated in a vehicle: the (idle) bones are solid bodies inside the cabin and block / drag the vehicle. off = true switches them out of the physics.
func set_collision_off(off: bool, force: bool = false) -> void:
	if not off and not active and not force:
		return   # idle bones never collide (they are only solid while the ragdoll really simulates): a vehicle exit must not switch them back on
	if off == collision_off:
		return
	collision_off = off
	if off:
		_saved_cols.clear()
		for pb in bones:
			_saved_cols.append([pb.collision_layer, pb.collision_mask])
			pb.collision_layer = 0
			pb.collision_mask = 0
		_set_bone_shapes(true)   # in a vehicle the bones are gone from the physics completely (layers AND shapes)
	else:
		for i in mini(bones.size(), _saved_cols.size()):
			bones[i].collision_layer = int(_saved_cols[i][0])
			bones[i].collision_mask = int(_saved_cols[i][1])
		_set_bone_shapes(false)


func _set_bone_shapes(off: bool) -> void:
	for pb in bones:
		if not is_instance_valid(pb):
			continue
		for ch in pb.get_children():
			if ch is CollisionShape3D:
				(ch as CollisionShape3D).set_deferred("disabled", off)


## In a vehicle the ragdoll does not exist at all: the whole simulator (all PhysicalBone3D bodies) is taken OUT of the scene tree, so there
## is nothing left in the physics server. Back in the tree on exit / death (start() also does it).
func _detach_idle() -> void:
	if active or simulator == null or skeleton == null or not is_instance_valid(skeleton) or not is_instance_valid(simulator):
		return
	if simulator.get_parent() == skeleton:
		skeleton.remove_child(simulator)


func set_vehicle_mode(on: bool) -> void:
	if simulator == null or skeleton == null or not is_instance_valid(skeleton):
		return
	if not on and idle_detached and not active:
		return   # leaving a vehicle: the idle bones stay out of the world, only start() (death / knock-down) brings them back
	if on:
		set_collision_off(true)
		if simulator.get_parent() == skeleton:
			skeleton.remove_child(simulator)
	else:
		_attach()
		set_collision_off(false)


## A simulator that is out of the tree (vehicle mode) would never be freed with the skeleton: free it here.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and simulator != null and is_instance_valid(simulator) and not simulator.is_inside_tree() and simulator.get_parent() == null:
		simulator.free()


func _attach() -> void:
	if simulator != null and simulator.get_parent() == null and skeleton != null and is_instance_valid(skeleton):
		skeleton.add_child(simulator)


func start(velocity: Vector3, impulse: Vector3 = Vector3.ZERO) -> void:
	_attach()
	set_collision_off(false, true)   # a body that dies in a vehicle must collide with the world again
	if simulator == null or active:
		return
	active = true
	_muted.clear()
	for c in skeleton.get_children():
		if c is SkeletonModifier3D and c != simulator and c.active:
			_muted.append(c)
			c.active = false
	for c in skeleton.get_parent().get_children():
		for sk2 in c.find_children("*", "Skeleton3D", true, false):
			for m in sk2.get_children():
				if m is SkeletonModifier3D and not (m is SwatRetarget) and m.active:
					_muted.append(m); m.active = false
	# rebuild every joint right before the simulation starts, so each joint is created from the pose the body has NOW
	for pb in bones:
		var jt: int = pb.joint_type
		var jo: Transform3D = pb.joint_offset
		pb.joint_type = PhysicalBone3D.JOINT_TYPE_NONE
		pb.joint_type = jt
		pb.joint_offset = jo
		_configure_joint(pb, _part_of(pb))
	simulator.active = true   # stop() يطفيه: بدون هذا السطر الموتة الثانية تتجمد (العظام تطيح والمجسم واقف)
	simulator.physical_bones_start_simulation()
	for pb in bones:
		pb.linear_velocity = velocity.limit_length(MAX_LIN_SPEED)
	if npc_mode and velocity.length() > 0.8:
		# falls the way it was moving: the feet are held back (a stumble), the upper body keeps going, so it topples forward on its face
		for pb in bones:
			var low: bool = pb.name.ends_with("Leg") or pb.name.ends_with("Foot") or pb.name.ends_with("Hips")
			pb.linear_velocity = velocity * (0.35 if low else 1.15)
		var fwd: Vector3 = Vector3(velocity.x, 0.0, velocity.z).normalized()
		for nm in ["PB_Spine2", "PB_Head"]:
			var ub := simulator.get_node_or_null(nm) as PhysicalBone3D
			if ub != null:
				ub.apply_central_impulse(fwd * ub.mass * 1.6 + Vector3.DOWN * ub.mass * 0.5)
	# a little random spin on every bone breaks the frozen animation pose: the limbs flop loose from the first frame
	var rng := RandomNumberGenerator.new()
	if rng_seed >= 0: rng.seed = rng_seed
	else: rng.randomize()
	for pb in bones:
		pb.angular_velocity = Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0)) * 1.0
	var chest := simulator.get_node_or_null("PB_Spine2") as PhysicalBone3D
	if chest != null and impulse != Vector3.ZERO and impulse.is_finite():
		chest.apply_central_impulse(impulse.limit_length(chest.mass * MAX_IMPULSE_SPEED))   # a huge bullet / blast impulse used to blow the joints apart
	_origin = hips_position()
	_take_safe_snapshot()
	_guard_start()
	if soft_enabled:
		if soft == null:
			soft = RagdollSoftness.new()
			soft.setup(self)
		soft.begin(_tone)
		if _tone > _tone_rest:
			soft.fade_to(_tone_rest, _tone_fade)
	_tone = 0.0
	_tone_rest = 0.0
	if _brace_gain > 0.0:
		if brace == null:
			brace = RagdollBrace.new()
		brace.begin(self, _brace_gain)
	_brace_gain = 0.0
	if not npc_mode:
		if roll == null:
			roll = RagdollRoll.new()
		roll.begin(self)
	ActionGuard.verify(skeleton, "ragdoll", 0.6, _fell_ok, _fell_fix)


## Explosion: linear push + random spin on shoulders and legs (see RagdollSoftness.apply_blast).
func blast(origin: Vector3, power: float, radius: float = 8.0) -> void:
	if soft != null:
		soft.apply_blast(origin, power, radius)


func _fell_ok() -> bool:
	if not active:
		return true
	var hips := by_short.get("Hips") as PhysicalBone3D
	if simulator == null or not simulator.is_inside_tree() or not simulator.active or not simulator.is_simulating_physics():
		return false
	return hips == null or hips.global_position.distance_to(_origin) > 0.03 or hips.linear_velocity.length() > 0.05


func _fell_fix() -> void:
	_attach()
	set_collision_off(false, true)
	simulator.active = true
	if not simulator.is_simulating_physics():
		simulator.physical_bones_start_simulation()
	var hips := by_short.get("Hips") as PhysicalBone3D
	if hips != null and hips.is_inside_tree():
		hips.apply_central_impulse(Vector3.DOWN * hips.mass * 1.5)   # دفعة خفيفة تصحي الجسم


func _guard_start() -> void:
	if _guard_on:
		return
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return
	tree.physics_frame.connect(_guard)
	_guard_on = true


func _guard_stop() -> void:
	if not _guard_on:
		return
	_guard_on = false
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and tree.physics_frame.is_connected(_guard):
		tree.physics_frame.disconnect(_guard)


func _take_safe_snapshot() -> void:
	_safe.clear()
	for pb in bones:
		_safe.append(pb.global_transform if is_instance_valid(pb) else Transform3D.IDENTITY)


func _guard() -> void:
	if not active or skeleton == null or not is_instance_valid(skeleton) or not skeleton.is_inside_tree():
		_guard_stop()
		return
	var hips := by_short.get("Hips") as PhysicalBone3D
	if hips == null or not is_instance_valid(hips) or not hips.is_inside_tree():
		return
	var hp: Vector3 = hips.global_position
	if not hp.is_finite() or hp.distance_to(_origin) > MAX_DRIFT or hp.y < _origin.y - MAX_DROP:
		_recover()
		return
	var calm: bool = true
	for pb in bones:
		if not is_instance_valid(pb):
			continue
		if not pb.global_position.is_finite() or pb.global_position.distance_to(hp) > MAX_STRETCH:
			_recover()
			return
		var lv: Vector3 = pb.linear_velocity
		var av: Vector3 = pb.angular_velocity
		if not lv.is_finite() or not av.is_finite():
			_recover()
			return
		if lv.length() > MAX_LIN_SPEED:
			pb.linear_velocity = lv.limit_length(MAX_LIN_SPEED)
			calm = false
		if av.length() > MAX_ANG_SPEED:
			pb.angular_velocity = av.limit_length(MAX_ANG_SPEED)
			calm = false
	if calm and Engine.get_physics_frames() % 15 == 0:
		_take_safe_snapshot()


## Put every bone back at the last safe pose and stop it moving (the body then settles again by itself).
func _recover() -> void:
	_recover_n += 1
	for pb in bones:   # after a blow-up the body is heavily damped: it drops and settles instead of exploding again
		if is_instance_valid(pb):
			pb.linear_damp = 2.5
			pb.angular_damp = 4.0
	for i in mini(bones.size(), _safe.size()):
		var pb: PhysicalBone3D = bones[i]
		if not is_instance_valid(pb):
			continue
		var rid: RID = pb.get_rid()
		PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_TRANSFORM, _safe[i])
		PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3.ZERO)
		PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)


func stop() -> void:
	if simulator == null or not active:
		return
	active = false
	set_collision_off(true)
	_guard_stop()
	if soft != null:
		soft.end()
	if brace != null:
		brace.end()
	if roll != null:
		roll.end()
	simulator.physical_bones_stop_simulation()
	simulator.active = false
	for pb in bones:
		pb.linear_velocity = Vector3.ZERO
		pb.angular_velocity = Vector3.ZERO
	skeleton.reset_bone_poses()   # nothing of the ragdoll pose stays pinned on the bones: the animation (or GetUpBlend) takes over
	for m in _muted:
		if is_instance_valid(m): m.active = true
	_muted.clear()
	if idle_detached:
		call_deferred("_detach_idle")


## True when the body has stopped tumbling (no bone moving or spinning noticeably). The get-up waits for this, otherwise it
## picks its clip (back / belly) and lines itself up with a pose that is still changing.
func settled() -> bool:
	for pb in bones:
		if not is_instance_valid(pb) or pb.linear_velocity.length() > 0.5 or pb.angular_velocity.length() > 1.2:
			return false
	return true


func hips_position() -> Vector3:
	var hips := simulator.get_node_or_null("PB_Hips") as PhysicalBone3D if simulator != null else null
	if hips != null and hips.is_inside_tree():
		return hips.global_position
	if skeleton != null and is_instance_valid(skeleton) and skeleton.is_inside_tree():
		return skeleton.global_position
	return Vector3.ZERO   # the ragdoll left the tree (respawn): never read a transform of a node outside the tree (it returned the world origin and the camera jumped there)


## Where a simulated bone really is, in SKELETON space (the bone's joint, not the middle of its capsule), straight from the
## physics body. Null when the ragdoll is off or that bone has no physical body (Spine, Neck, shoulders, fingers, toes).
## SwatRetarget uses this while the ragdoll runs: the SWAT body is a second skeleton that copies the invisible Y Bot one,
## and reading the Y Bot skeleton pose is not reliable while the physics drives it (the SWAT stayed standing).
func bone_transform(short_name: String) -> Variant:
	if not active or skeleton == null or not is_instance_valid(skeleton):
		return null
	var pb := by_short.get(short_name) as PhysicalBone3D
	if pb == null or not is_instance_valid(pb) or not pb.is_inside_tree():
		return null
	return skeleton.global_transform.affine_inverse() * pb.global_transform * pb.body_offset.affine_inverse()


## Cone-twist joint (PhysicalBone3D takes cone / hinge angles in DEGREES, unlike its 6DOF joint): position locked, the bone may swing +-swing from its start direction and roll +-twist about its own axis.
func _set_cone(pb: PhysicalBone3D, swing_deg: float, twist_deg: float) -> void:
	pb.set("joint_constraints/swing_span", swing_deg)
	pb.set("joint_constraints/twist_span", twist_deg)


## Rest-pose axis (skeleton space) a hinge bends about: perpendicular to the limb and to the way the character faces, so it is right
## for a straight leg and for an arm held out or down at an angle (the Y Bot rests in an A-pose, a fixed "up" axis was wrong for the elbows).
func _hinge_axis_rest(id: int, child_id: int) -> Vector3:
	var d: Vector3 = (skeleton.get_bone_global_rest(child_id).origin - skeleton.get_bone_global_rest(id).origin).normalized()
	var ax := d.cross(_rest_forward())
	return ax.normalized() if ax.length() > 0.1 else Vector3.RIGHT


## Jolt turns a hinge the opposite way round from "rotation about the axis" (measured: with +1 every knee folded forwards).
const HINGE_SIGN: float = -1.0


## Hinge with a flexion range. Jolt measures the hinge angle from the pose at the moment the joint is built, and that pose is not
## straight (a runner has bent knees), so the range is shifted by the flexion the limb has RIGHT NOW. Which way is "flexion" comes from the
## skeleton itself: the knee folds the shin backwards (against the way the toes point), the elbow folds the forearm forwards.
func _set_hinge(pb: PhysicalBone3D, part: Array) -> void:
	var nm := String(part[0])
	var rng: Array = HINGE_RANGE["Leg" if nm.ends_with("Leg") else "ForeArm"]
	var pad: float = HINGE_BACKSTOP_PAD if soft_enabled else 0.0
	var lo := float(rng[0]) - pad; var hi := float(rng[1]) + pad
	var sk := skeleton
	var id := sk.find_bone(_prefix + nm)
	var child := sk.find_bone(_prefix + String(part[1]))
	var par := sk.get_bone_parent(id)
	var s := 1.0
	var flex0 := 0.0
	if id >= 0 and child >= 0 and par >= 0:
		var axis_rest := _hinge_axis_rest(id, child)
		var fwd := _rest_forward()
		var shin_rest: Vector3 = (sk.get_bone_global_rest(child).origin - sk.get_bone_global_rest(id).origin).normalized()
		var flex_dir: Vector3 = -fwd if nm.ends_with("Leg") else fwd
		s = 1.0 if axis_rest.cross(shin_rest).dot(flex_dir) >= 0.0 else -1.0
		var pr: Basis = sk.get_bone_global_pose(par).basis.orthonormalized() * sk.get_bone_global_rest(par).basis.orthonormalized().inverse()
		var axis_cur: Vector3 = (pr * axis_rest).normalized()
		var thigh: Vector3 = sk.get_bone_global_pose(id).origin - sk.get_bone_global_pose(par).origin
		var shin: Vector3 = sk.get_bone_global_pose(child).origin - sk.get_bone_global_pose(id).origin
		# flexion measured the same way at rest and now; their difference is how far the limb is already bent from "straight"
		var rest_thigh: Vector3 = sk.get_bone_global_rest(id).origin - sk.get_bone_global_rest(par).origin
		var f_now: float = s * thigh.normalized().signed_angle_to(shin.normalized(), axis_cur)
		var f_rest: float = s * rest_thigh.normalized().signed_angle_to(shin_rest, axis_rest)
		flex0 = rad_to_deg(f_now - f_rest)
	s *= HINGE_SIGN
	# Jolt needs the range to contain the start pose (angle 0): a limb already bent past the normal range keeps what it has
	lo = minf(lo, flex0); hi = maxf(hi, flex0)
	var a := deg_to_rad(s * (lo - flex0))
	var b := deg_to_rad(s * (hi - flex0))
	pb.set("joint_constraints/angular_limit_enabled", true)
	pb.set("joint_constraints/angular_limit_lower", rad_to_deg(minf(a, b)))
	pb.set("joint_constraints/angular_limit_upper", rad_to_deg(maxf(a, b)))


## The way the character faces, in skeleton rest space (horizontal, from the heel to the toes).
func _rest_forward() -> Vector3:
	var f := skeleton.find_bone(_prefix + "LeftFoot")
	var t := skeleton.find_bone(_prefix + "LeftToeBase")
	if f >= 0 and t >= 0:
		var d: Vector3 = skeleton.get_bone_global_rest(t).origin - skeleton.get_bone_global_rest(f).origin
		d.y = 0.0
		if d.length() > 0.01:
			return d.normalized()
	return Vector3.BACK


func _part_of(pb: PhysicalBone3D) -> Array:
	for part in PARTS:
		if "PB_" + String(part[0]) == String(pb.name):
			return part
	return PARTS[0]
