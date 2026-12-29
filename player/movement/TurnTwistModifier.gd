extends SkeletonModifier3D
## Yaw layer of TurnDynamics.gd: pelvis -> spine chain -> shoulders, applied after the animation (before FootIK / PoseCache).
## Same method as HeadLookModifier: world-space rotation about UP converted per bone, so FBX bone axes do not matter.
## The pelvis twist is cancelled on both thighs, so the legs keep their animated orientation (the feet are not swung round).

const PREFIXES: Array[String] = ["mixamorig_", "mixamorig:", "mixamorig", ""]
const SPINE_WEIGHTS: Array[float] = [0.2, 0.3, 0.5]   # Spine, Spine1, Spine2 (sum 1): share of the chest lead each adds

var _pelvis: float = 0.0
var _spine: float = 0.0
var _shoulder: float = 0.0
var _head: float = 0.0
var _neck_ids: Array[int] = []
var _w: float = 0.0
var _resolved: bool = false
var _hips: int = -1
var _spine_ids: Array[int] = []
var _shoulder_ids: Array[int] = []
var _leg_ids: Array[int] = []
var _last_frame: int = -1


## Set by TurnDynamics every frame (radians, + = turn left / counter-clockwise seen from above, like Basis(UP, a)).
func set_angles(pelvis: float, spine: float, shoulder: float, head: float, weight: float) -> void:
	_pelvis = pelvis
	_spine = spine
	_shoulder = shoulder
	_head = head
	_w = weight


func _process_modification_with_delta(_delta: float) -> void:
	_apply()


func _process_modification() -> void:
	_apply()


func _find(sk: Skeleton3D, bone_name: String) -> int:
	for prefix in PREFIXES:
		var id: int = sk.find_bone(prefix + bone_name)
		if id >= 0:
			return id
	return -1


func _resolve(sk: Skeleton3D) -> void:
	_resolved = true
	_hips = _find(sk, "Hips")
	_spine_ids.clear()
	for n in ["Spine", "Spine1", "Spine2"]:
		_spine_ids.append(_find(sk, n))
	_shoulder_ids.clear()
	for n in ["LeftShoulder", "RightShoulder"]:
		var id: int = _find(sk, n)
		if id >= 0:
			_shoulder_ids.append(id)
	_neck_ids.clear()
	for n in ["Neck", "Head"]:
		var id: int = _find(sk, n)
		if id >= 0:
			_neck_ids.append(id)
	_leg_ids.clear()
	for n in ["LeftUpLeg", "RightUpLeg"]:
		var id: int = _find(sk, n)
		if id >= 0:
			_leg_ids.append(id)


func _apply() -> void:
	var sk: Skeleton3D = get_skeleton()
	if sk == null or influence <= 0.0 or _w <= 0.0:
		return
	var frame: int = Engine.get_process_frames()
	if frame == _last_frame:
		return
	_last_frame = frame
	if not _resolved:
		_resolve(sk)
	var k: float = _w * influence
	var sk_basis: Basis = sk.global_basis.orthonormalized()
	var sk_inv: Basis = sk_basis.inverse()
	var p: float = _pelvis * k
	if _hips >= 0 and absf(p) > 0.00005:
		_rot(sk, _hips, p, sk_basis, sk_inv)
		for id in _leg_ids:
			_rot(sk, id, -p, sk_basis, sk_inv)   # cancel on the thighs: legs keep the animation
	for i in _spine_ids.size():
		if _spine_ids[i] >= 0:
			_rot(sk, _spine_ids[i], _spine * SPINE_WEIGHTS[i] * k, sk_basis, sk_inv)
	for id in _shoulder_ids:
		_rot(sk, id, _shoulder * k, sk_basis, sk_inv)
	for id in _neck_ids:
		_rot(sk, id, _head * k / float(_neck_ids.size()), sk_basis, sk_inv)


func _rot(sk: Skeleton3D, id: int, yaw: float, sk_basis: Basis, sk_inv: Basis) -> void:
	if absf(yaw) < 0.00005:
		return
	var parent: int = sk.get_bone_parent(id)
	var bone_basis: Basis = sk.get_bone_global_pose(id).basis.orthonormalized()
	var parent_basis: Basis = sk.get_bone_global_pose(parent).basis.orthonormalized() if parent >= 0 else Basis.IDENTITY
	var rot_skeleton: Basis = sk_inv * Basis(Vector3.UP, yaw) * sk_basis
	var local_basis: Basis = parent_basis.inverse() * (rot_skeleton * bone_basis)
	sk.set_bone_pose_rotation(id, local_basis.get_rotation_quaternion())
