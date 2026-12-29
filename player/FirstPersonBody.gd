extends RefCounted
## First-person body rig (CoD style): headless body, hands and torso visible, nothing ever clips the camera.
## The camera is kept a little in front of / above the animated neck: whatever the animation does (sneak-aim hunch,
## crouch, leaning), the shoulders and neck can never swallow the lens. Only the camera moves (smoothly), never the body.
## Set ENABLED = false to switch it off.

const ENABLED := true
const MIN_AHEAD := 0.17      # m: camera at least this far in front of the Head bone (horizontal, along the view)
const MIN_ABOVE := 0.03      # m: camera at least this far above the Head bone origin
const MAX_FWD := 0.35        # m: never push the camera further than this
const MAX_UP := 0.20
const SMOOTH := 10.0         # 1/s: cross-fade rate of the correction (no snapping when the pose changes)
const PREFIXES: Array[String] = ["mixamorig_", "mixamorig:", "mixamorig", ""]

var extra_fwd := 0.0
var extra_up := 0.0
var _head_id := -2
var _skel: Skeleton3D


## Call once per rendered frame while in first person. Returns Vector2(extra_forward, extra_up) to add to the camera rig.
func update(player: Node3D, cam: Camera3D, skel: Skeleton3D, delta: float) -> Vector2:
	if not ENABLED or cam == null or skel == null:
		extra_fwd = lerpf(extra_fwd, 0.0, 1.0 - exp(-SMOOTH * delta))
		extra_up = lerpf(extra_up, 0.0, 1.0 - exp(-SMOOTH * delta))
		return Vector2(extra_fwd, extra_up)
	if skel != _skel:
		_skel = skel
		_head_id = -1
		for p in PREFIXES:
			_head_id = skel.find_bone(p + "Head")
			if _head_id >= 0:
				break
	if _head_id < 0:
		return Vector2.ZERO
	var head: Vector3 = skel.global_transform * skel.get_bone_global_pose(_head_id).origin
	var fwd := -cam.global_basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 0.0001:
		fwd = -player.global_basis.z
		fwd.y = 0.0
	fwd = fwd.normalized()
	# camera position without the correction that is currently applied
	var c0 := cam.global_position - fwd * extra_fwd - Vector3.UP * extra_up
	var need_fwd := clampf(MIN_AHEAD - (c0 - head).dot(fwd), 0.0, MAX_FWD)
	var need_up := clampf(head.y + MIN_ABOVE - c0.y, 0.0, MAX_UP)
	var k := 1.0 - exp(-SMOOTH * delta)
	extra_fwd = lerpf(extra_fwd, need_fwd, k)
	extra_up = lerpf(extra_up, need_up, k)
	return Vector2(extra_fwd, extra_up)
