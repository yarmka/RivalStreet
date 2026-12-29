extends SkeletonModifier3D
## Smooths the hand-over between the AnimationTree and the aim clips: blends from the last shown animation pose to the new one.
## Must be the FIRST modifier of the skeleton.

var _last_r: Array[Quaternion] = []
var _last_p: Array[Vector3] = []
var _from_r: Array[Quaternion] = []
var _from_p: Array[Vector3] = []
var _t := 0.0
var _dur := 0.25


func start(dur := 0.25) -> void:
	if _last_r.is_empty():
		return
	_from_r = _last_r.duplicate()
	_from_p = _last_p.duplicate()
	_dur = dur
	_t = dur


func _process_modification() -> void:
	var sk := get_skeleton()
	if sk == null:
		return
	var n := sk.get_bone_count()
	if _last_r.size() != n:
		_last_r.resize(n)
		_last_p.resize(n)
		_t = 0.0
	var w := 0.0
	if _t > 0.0 and _from_r.size() == n:
		_t -= get_process_delta_time()
		w = smoothstep(0.0, 1.0, clampf(_t / _dur, 0.0, 1.0))
	for i in n:
		var r := sk.get_bone_pose_rotation(i)
		var p := sk.get_bone_pose_position(i)
		if w > 0.0:
			r = r.slerp(_from_r[i], w)
			p = p.lerp(_from_p[i], w)
			sk.set_bone_pose_rotation(i, r)
			sk.set_bone_pose_position(i, p)
		_last_r[i] = r
		_last_p[i] = p
