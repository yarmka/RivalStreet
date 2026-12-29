extends RefCounted
class_name GetUpData
## Get-up (Getting_Up) support shared by the player, remote players and citizens.
##  - the two Mixamo clips are used as they are (the FBX files are never touched): Getting_Up.fbx = lying on the BACK (face up),
##    Getting_Up_1.fbx = lying on the BELLY (face down)  (measured: the hips' front axis points up / down in frame 0);
##  - finish_clip(): cuts each clip where the body is standing (CUT) and blends the last stretch into the idle pose, so the fighting
##    "hands up" guard at the end of the Mixamo clip never shows and the move ends in a calm, balanced stance;
##  - the hips travel of the clip (about 0.5 m while the body rises) is removed from the animation and replayed on the body by the
##    caller (motion_at), exactly like the roll;
##  - face_up(): which side the ragdoll lies on; align(): turns/moves the body so frame 0 of the clip lies exactly where the ragdoll lies.

const CLIP_UP := &"getup_up"
const CLIP_DOWN := &"getup_down"
const FILE_UP := "res://assets/animations/Getting_Up.fbx"
const FILE_DOWN := "res://assets/animations/Getting_Up_1.fbx"
const CUT: float = 6.05          # seconds of the original clip: standing, before the combat guard is raised
const BLEND_FROM: float = 4.95   # from here to CUT every bone blends to the idle pose
const FPS: float = 30.0
# أول الكليب جسم راقد بدون حركة (مقاس من الـ FBX): نقصه عشان يبدأ يقوم على طول
const START_UP: float = 1.9
const START_DOWN: float = 0.85
const ROOT_MOTION: bool = false
const MIX_TIME: float = 0.9      # ragdoll pose -> clip pose blend (GetUpBlend)

## clip name -> {"t": PackedFloat32Array, "v": PackedVector2Array}  hips travel (m) relative to frame 0, in skeleton space
static var motion: Dictionary = {}


static func clip_for(face_up_side: bool) -> StringName:
	return CLIP_UP if face_up_side else CLIP_DOWN


## Remember the horizontal hips travel of the RAW clip (call it before the root motion is removed).
static func record_motion(clip_name: String, raw: Animation) -> void:
	for t in raw.get_track_count():
		if raw.track_get_type(t) != Animation.TYPE_POSITION_3D or not String(raw.track_get_path(t)).to_lower().ends_with("hips"):
			continue
		var n: int = raw.track_get_key_count(t)
		if n < 2:
			return
		var first: Vector3 = raw.track_get_key_value(t, 0)
		var unit: float = 0.01 if first.y > 10.0 else 1.0
		var ts := PackedFloat32Array()
		var vs := PackedVector2Array()
		for k in n:
			var tm: float = raw.track_get_key_time(t, k)
			if tm > CUT + 0.05:
				break
			var p: Vector3 = raw.track_get_key_value(t, k)
			ts.append(tm)
			vs.append(Vector2(p.x - first.x, p.z - first.z) * unit)
		motion[clip_name] = {"t": ts, "v": vs}
		return


## Hips travel (skeleton space, metres, x/z) of the clip at time t.
static func motion_at(clip_name: StringName, t: float) -> Vector2:
	if not ROOT_MOTION:
		return Vector2.ZERO   # the body no longer slides while it rises (the sudden jump); the clip plays in place
	var m: Dictionary = motion.get(String(clip_name), {})
	if m.is_empty():
		return Vector2.ZERO
	var ts: PackedFloat32Array = m["t"]
	var vs: PackedVector2Array = m["v"]
	if t <= ts[0]:
		return vs[0]
	for i in range(1, ts.size()):
		if t <= ts[i]:
			var k: float = (t - ts[i - 1]) / maxf(ts[i] - ts[i - 1], 0.0001)
			return vs[i - 1].lerp(vs[i], k)
	return vs[vs.size() - 1]


## `raw` (already in the target skeleton's bone names, root motion removed) cut at CUT and blended into `idle` frame 0.
static func finish_clip(raw: Animation, idle: Animation, start: float = 0.0) -> Animation:
	var out := Animation.new()
	out.length = CUT - start
	out.loop_mode = Animation.LOOP_NONE
	var frames: int = int(ceil((CUT - start) * FPS))
	for t in raw.get_track_count():
		var type: int = raw.track_get_type(t)
		if type != Animation.TYPE_ROTATION_3D and type != Animation.TYPE_POSITION_3D:
			continue
		var path: NodePath = raw.track_get_path(t)
		var it: int = idle.find_track(path, type) if idle != null else -1
		var nt: int = out.add_track(type)
		out.track_set_path(nt, path)
		for f in range(frames + 1):
			var tm: float = minf(start + float(f) / FPS, CUT)
			var at: float = tm - start
			var w: float = smoothstep(0.0, 1.0, clampf((tm - BLEND_FROM) / (CUT - BLEND_FROM), 0.0, 1.0))
			if type == Animation.TYPE_ROTATION_3D:
				var q: Quaternion = raw.rotation_track_interpolate(t, tm)
				if it >= 0 and w > 0.0:
					q = q.slerp(idle.rotation_track_interpolate(it, 0.0), w)
				out.rotation_track_insert_key(nt, at, q)
			else:
				var p: Vector3 = raw.position_track_interpolate(t, tm)
				if it >= 0 and w > 0.0:
					p = p.lerp(idle.position_track_interpolate(it, 0.0), w)
				out.position_track_insert_key(nt, at, p)
	return out


# ───────────────────────────── pose / orientation ─────────────────────────────

static func _bone(sk: Skeleton3D, short: String) -> int:
	for pr in ["mixamorig_", "mixamorig:", "mixamorig", ""]:
		var i: int = sk.find_bone(pr + short)
		if i >= 0:
			return i
	return -1


## Which side the ragdoll lies on: true = on its back (face up). Uses the front axis of hips and chest.
static func face_up(sk: Skeleton3D, rag: RagdollController) -> bool:
	# Chest triangle: (left arm - right arm) x (head - hips) points out of the chest (works for any rig, needs no bone axes).
	var la: Variant = rag.bone_transform("LeftArm")
	var ra: Variant = rag.bone_transform("RightArm")
	var hd: Variant = rag.bone_transform("Head")
	var hp: Variant = rag.bone_transform("Hips")
	if la != null and ra != null and hd != null and hp != null:
		var gb: Basis = sk.global_basis
		var n: Vector3 = (gb * ((la as Transform3D).origin - (ra as Transform3D).origin)).cross(gb * ((hd as Transform3D).origin - (hp as Transform3D).origin))
		return n.y >= 0.0
	return true


## Forward kinematics of one bone of `anim` at time t, in skeleton space.
static func _global_at(sk: Skeleton3D, anim: Animation, bone: int, t: float, cache: Dictionary) -> Transform3D:
	var par: int = sk.get_bone_parent(bone)
	var name_: String = sk.get_bone_name(bone)
	var q: Quaternion = sk.get_bone_rest(bone).basis.get_rotation_quaternion()
	var p: Vector3 = sk.get_bone_rest(bone).origin
	for key in ["r", "p"]:
		var type: int = Animation.TYPE_ROTATION_3D if key == "r" else Animation.TYPE_POSITION_3D
		for tr in anim.get_track_count():
			if anim.track_get_type(tr) != type:
				continue
			var pth: String = String(anim.track_get_path(tr))
			if pth.get_slice(":", pth.get_slice_count(":") - 1) == name_:
				if key == "r":
					q = anim.rotation_track_interpolate(tr, t)
				else:
					p = anim.position_track_interpolate(tr, t)
				break
	var l := Transform3D(Basis(q), p)
	return l if par < 0 else _global_at(sk, anim, par, t, cache) * l


## Turns `yaw_node` (the node that owns the model's yaw) so that the clip's lying direction (hips -> head) matches the ragdoll's,
## and returns the world translation (x/z, y = 0) the ROOT must move so frame 0 of the clip has its hips on the ragdoll's hips.
static func align(sk: Skeleton3D, yaw_node: Node3D, rag: RagdollController, clip: Animation) -> Vector3:
	var h: int = _bone(sk, "Hips")
	var hd: int = _bone(sk, "Head")
	if h < 0 or hd < 0:
		return Vector3.ZERO
	var th: Variant = rag.bone_transform("Hips")
	var thd: Variant = rag.bone_transform("Head")
	var sg: Transform3D = sk.global_transform
	var rag_hips_world: Vector3 = sg * (th as Transform3D).origin if th != null else Vector3.ZERO   # world, BEFORE the body is turned
	var cache := {}
	var c_h: Vector3 = _global_at(sk, clip, h, 0.0, cache).origin
	var c_hd: Vector3 = _global_at(sk, clip, hd, 0.0, cache).origin
	if th != null and thd != null:
		var dir_c: Vector3 = sg.basis * (c_hd - c_h)
		var dir_r: Vector3 = sg.basis * ((thd as Transform3D).origin - (th as Transform3D).origin)   # (still the old transform)
		dir_c.y = 0.0
		dir_r.y = 0.0
		if dir_c.length() > 0.05 and dir_r.length() > 0.05:
			yaw_node.rotate_y(dir_c.signed_angle_to(dir_r, Vector3.UP))
	sg = sk.global_transform
	var hips_clip_world: Vector3 = sg * c_h
	var hips_rag_world: Vector3 = rag_hips_world if th != null else hips_clip_world
	return Vector3(hips_rag_world.x - hips_clip_world.x, 0.0, hips_rag_world.z - hips_clip_world.z)
