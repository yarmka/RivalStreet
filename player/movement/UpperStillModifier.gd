extends SkeletonModifier3D
## Armed walk / run: the upper body keeps exactly the STANDING pose (remembered while standing), only the hips and legs animate.
## Must sit before WeaponArmIK so the gun and both hands are solved on the calm torso.

const BONES: Array[String] = ["Spine1", "Spine2", "Neck", "Head", "LeftShoulder", "RightShoulder", "LeftArm", "RightArm", "LeftForeArm", "RightForeArm", "LeftHand", "RightHand"]

## How much of the standing pose is forced on the moving upper body (0 = the walk/run clip untouched, 1 = rigid torso).
## Aiming stays rigid (the sight must not sway); carrying without aiming keeps most of the clip's own torso / arm motion.
const AIM_STILL := 1.0
const CARRY_STILL := 0.3

var player: CharacterBody3D
var armed := false   # set every frame by the weapon controller
var aiming := false
var _w := 0.0
var _ids: Array[int] = []
var _hips := -1
var _spine := -1
var _poses := {}   # slot (aim + 2 * crouch) -> [spine rotation in skeleton space, local rotations of BONES]


func _find(sk: Skeleton3D, n: String) -> int:
	for p in ["mixamorig_", "mixamorig:", "mixamorig", ""]:
		var i := sk.find_bone(p + n)
		if i >= 0:
			return i
	return -1


func _process_modification() -> void:
	var sk := get_skeleton()
	if sk == null or player == null:
		return
	if _spine < 0:
		_hips = _find(sk, "Hips")
		_spine = _find(sk, "Spine")
		for n in BONES:
			_ids.append(_find(sk, n))
	if _hips < 0 or _spine < 0:
		return
	var ok := armed and player.is_on_floor() and not bool(player.get("_rolling")) and not bool(player.get("limping"))
	var slot := (1 if aiming else 0) + (2 if bool(player.get("_is_crouched")) else 0)
	var speed := Vector2(player.velocity.x, player.velocity.z).length()
	var dt := get_process_delta_time()
	if ok and speed < 0.1 and _w < 0.01:
		# standing and fully settled: remember this pose (after 0.4 s, so a cross-fade is never captured)
		_still_t += dt
		if _still_t > 0.4 or not _poses.has(slot):
			var rots: Array[Quaternion] = []
			for i in _ids:
				rots.append(sk.get_bone_pose_rotation(i) if i >= 0 else Quaternion.IDENTITY)
			var hq := sk.get_bone_global_pose(_hips).basis.get_rotation_quaternion()
			_poses[slot] = [hq * sk.get_bone_pose_rotation(_spine), rots]
	else:
		_still_t = 0.0
	if slot != _slot:
		_slot = slot
		_still_t = 0.0
	# a stance never seen standing yet (e.g. aim pressed while running) borrows the same height's other stance
	var use := slot if _poses.has(slot) else (slot ^ 1)
	var strength := AIM_STILL if aiming else CARRY_STILL
	_w = move_toward(_w, strength if (ok and speed >= 0.1 and _poses.has(use)) else 0.0, dt * 8.0)
	if _w <= 0.001 or not _poses.has(use):
		return
	var pose: Array = _poses[use]
	var want_spine: Quaternion = sk.get_bone_global_pose(_hips).basis.get_rotation_quaternion().inverse() * (pose[0] as Quaternion)
	sk.set_bone_pose_rotation(_spine, sk.get_bone_pose_rotation(_spine).slerp(want_spine.normalized(), _w))
	var r: Array = pose[1]
	for k in _ids.size():
		if _ids[k] >= 0:
			sk.set_bone_pose_rotation(_ids[k], sk.get_bone_pose_rotation(_ids[k]).slerp(r[k], _w))


var _still_t := 0.0
var _slot := -1
