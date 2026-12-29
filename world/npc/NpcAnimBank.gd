extends RefCounted
class_name NpcAnimBank
## Section 2: the clips of the citizens.
## The citizens have their own 22-bone A-pose skeleton (identity bone rotations), the Mixamo clips are made for the T-pose Y Bot skeleton,
## so each clip is converted ONCE per citizen into an ordinary Animation made of rotation/position tracks of that citizen's bones
## (no per-frame retargeting while the game runs; the AnimationPlayer just plays it).
## The conversion is the same maths as player/SwatRetarget.gd:
##   Q = Gy_pose * Gy_rest^-1       (world delta of the Y Bot bone)
##   G_npc_pose = Q * Rt            (Rt = bone direction correction * npc rest rotation, roll removed)
##   local = G_parent^-1 * G
## Hips: (pose - rest) of Y Bot / ratio (Y Bot hips height / citizen hips height); the horizontal drift of the hips is removed (in place).
## Clips: walk = npc_walk.fbx (everyone), jog = npc_jog.fbx (women), run = the player's slow_run.fbx (men), idle = the player's idle.fbx.
## Section 4: "surrender" = hands up (pose of the reference image: upper arms out and a little up, forearms almost vertical, hands open),
## built in code from the citizen's own skeleton (there is no surrender clip in the project): the body is frame 0 of the converted idle,
## the arm / forearm / hand rotations are set from direction vectors, and the forearms tremble slightly (0.8 s loop).
## The real ground speed of the stance foot of every converted clip is measured (forward kinematics) so NpcActor can set
## speed_scale = speed / measured and the feet do not slide.

const SOURCE_SKELETON_SCENE := "res://assets/character/Y Bot.fbx"
const CLIP_FILES: Dictionary = {
	"walk": "res://assets/animations/npc_walk.fbx",
	"jog": "res://assets/animations/npc_jog.fbx",
	"run": "res://assets/animations/slow_run.fbx",
	"idle": "res://assets/animations/idle.fbx",
	"getup_up": "res://assets/animations/Getting_Up.fbx",     # lying on the back
	"getup_down": "res://assets/animations/Getting_Up_1.fbx",  # lying on the belly
}
const BAKE_FPS: float = 30.0
const STANCE_FRACTION: float = 0.15
const PREFIXES: Array[String] = ["mixamorig_", "mixamorig:", "mixamorig1_", ""]

## Parent of each of the 22 citizen bones (the order of NpcCatalog.BONES).
const PARENT_NAME: Dictionary = {
	"Hips": "", "Spine": "Hips", "Spine1": "Spine", "Spine2": "Spine1", "Neck": "Spine2", "Head": "Neck",
	"LeftShoulder": "Spine2", "LeftArm": "LeftShoulder", "LeftForeArm": "LeftArm", "LeftHand": "LeftForeArm",
	"RightShoulder": "Spine2", "RightArm": "RightShoulder", "RightForeArm": "RightArm", "RightHand": "RightForeArm",
	"LeftUpLeg": "Hips", "LeftLeg": "LeftUpLeg", "LeftFoot": "LeftLeg", "LeftToeBase": "LeftFoot",
	"RightUpLeg": "Hips", "RightLeg": "RightUpLeg", "RightFoot": "RightLeg", "RightToeBase": "RightFoot",
}

## clip name -> Animation (source tracks, Y Bot skeleton), loaded once.
static var _src_clips: Dictionary = {}
## Y Bot rest data: bone name -> {"q": global rest rotation, "p": global rest origin, "lp": local rest position, "lq": local rest rotation}
static var _src_rest: Dictionary = {}
static var _src_ready: bool = false
static var _src_failed: bool = false
## citizen id -> {"lib": AnimationLibrary, "speeds": {clip: measured stance foot speed (m/s)}}
static var _cache: Dictionary = {}


## AnimationLibrary of citizen `id`, built on first use. `skel` is the citizen's Skeleton3D, `skel_path` its path from the AnimationPlayer's root_node.
## Returns {} when the sources could not be loaded.
static func bake(id: int, skel: Skeleton3D, skel_path: NodePath) -> Dictionary:
	if _cache.has(id):
		return _cache[id]
	if not _load_sources() or skel == null:
		return {}
	var plan: Dictionary = _plan(skel)
	if plan.is_empty():
		return {}
	var lib := AnimationLibrary.new()
	var speeds: Dictionary = {}
	var wanted: Array[String] = ["idle", "walk", "jog" if NpcCatalog.is_female(id) else "run"]
	for clip_name in wanted:
		var src: Animation = _src_clips.get(clip_name, null)
		if src == null:
			continue
		var res: Dictionary = _convert(src, plan, skel_path)
		var anim: Animation = res["anim"]
		anim.loop_mode = Animation.LOOP_LINEAR
		lib.add_animation(StringName(clip_name), anim)
		if clip_name != "idle":
			speeds[clip_name] = float(res["speed"])
	if lib.has_animation(&"idle"):
		for gname in [GetUpData.CLIP_UP, GetUpData.CLIP_DOWN]:
			var gsrc: Animation = _src_clips.get(String(gname), null)
			if gsrc == null:
				continue
			if not GetUpData.motion.has(String(gname)):
				GetUpData.record_motion(String(gname), gsrc)
			var graw: Animation = _convert(gsrc, plan, skel_path)["anim"]
			lib.add_animation(gname, GetUpData.finish_clip(graw, lib.get_animation(&"idle")))
		lib.add_animation(&"surrender", _make_surrender(lib.get_animation(&"idle"), skel, plan, skel_path))
	var out: Dictionary = {"lib": lib, "speeds": speeds}
	_cache[id] = out
	return out


# ---------------------------------------------------------------------------------------------------------- sources

static func _short_name(path: String) -> String:
	var bone: String = path.get_slice(":", path.get_slice_count(":") - 1)
	for p in PREFIXES:
		if p != "" and bone.begins_with(p):
			return bone.substr(p.length())
	return bone


static func _find_skeleton(node: Node) -> Skeleton3D:
	if node is Skeleton3D:
		return node as Skeleton3D
	for c in node.get_children():
		var f: Skeleton3D = _find_skeleton(c)
		if f != null:
			return f
	return null


static func _find_player(node: Node) -> AnimationPlayer:
	if node is AnimationPlayer:
		return node as AnimationPlayer
	for c in node.get_children():
		var f: AnimationPlayer = _find_player(c)
		if f != null:
			return f
	return null


static func _bone_index(skel: Skeleton3D, short_name: String) -> int:
	for p in PREFIXES:
		var i: int = skel.find_bone(p + short_name)
		if i >= 0:
			return i
	return -1


## Loads the source skeleton and every clip file now (idempotent). NpcManager calls it while the loading screen is up: the first citizen used to
## trigger it in the middle of play (one NpcManager._process call took 183 ms in the log).
## يخبز حركات كل المواطنين على شاشة التحميل (BakeManager) بدل ما تنخبز وقت ما يظهر كل مواطن أثناء اللعب.
## شخصية وحدة كل إطار (بدون تجميد)، والنتيجة تبقى في الذاكرة طول الجلسة (_cache). report(p: float) من 0 إلى 1.
static func bake_all(tree: SceneTree, report: Callable) -> bool:
	var ids: Array = NpcCatalog.ids()
	var ok: bool = true
	for n in ids.size():
		var id: int = int(ids[n])
		if not _cache.has(id):
			var ps := ResourceTrace.load_res(NpcCatalog.path_of(id)) as PackedScene
			if ps == null:
				ok = false
			else:
				var inst: Node = ps.instantiate()
				var sk: Skeleton3D = _find_skeleton(inst)
				if sk == null or bake(id, sk, inst.get_path_to(sk)).is_empty():
					ok = false
				inst.free()
			await tree.process_frame
		if report.is_valid():
			report.call(float(n + 1) / float(maxi(ids.size(), 1)))
	return ok


static func prewarm() -> void:
	_load_sources()


static func _load_sources() -> bool:
	if _src_ready:
		return true
	if _src_failed:
		return false
	_src_failed = true
	var ps := ResourceTrace.load_res(SOURCE_SKELETON_SCENE) as PackedScene
	if ps == null:
		push_error("NpcAnimBank: cannot load " + SOURCE_SKELETON_SCENE)
		return false
	var inst: Node = ps.instantiate()
	var ysk: Skeleton3D = _find_skeleton(inst)
	if ysk == null:
		inst.free()
		push_error("NpcAnimBank: no Skeleton3D in " + SOURCE_SKELETON_SCENE)
		return false
	for nm in NpcCatalog.BONES:
		var i: int = _bone_index(ysk, nm)
		if i < 0:
			inst.free()
			push_error("NpcAnimBank: Y Bot has no bone " + nm)
			return false
		var g: Transform3D = ysk.get_bone_global_rest(i)
		var l: Transform3D = ysk.get_bone_rest(i)
		_src_rest[nm] = {
			"q": g.basis.orthonormalized().get_rotation_quaternion(),
			"p": g.origin,
			"lp": l.origin,
			"lq": l.basis.orthonormalized().get_rotation_quaternion(),
		}
	inst.free()
	for clip_name in CLIP_FILES.keys():
		var scene := ResourceTrace.load_res(String(CLIP_FILES[clip_name])) as PackedScene
		if scene == null:
			push_warning("NpcAnimBank: clip file missing: " + String(CLIP_FILES[clip_name]))
			continue
		var root: Node = scene.instantiate()
		var ap: AnimationPlayer = _find_player(root)
		if ap != null:
			for an in ap.get_animation_list():
				if String(an).to_upper() == "RESET":
					continue
				_src_clips[clip_name] = ap.get_animation(an).duplicate(true)
				break
		root.free()
	_src_failed = false
	_src_ready = true
	return true


# ---------------------------------------------------------------------------------------------------------- per citizen

## Everything that depends on the citizen's own skeleton: bone indices, rest data and the direction corrections Rt.
static func _plan(skel: Skeleton3D) -> Dictionary:
	var names: Array = NpcCatalog.BONES
	var n: int = names.size()
	var par: Array[int] = []
	var ids: Array[int] = []
	for nm in names:
		var i: int = skel.find_bone(String(nm))
		if i < 0:
			i = _bone_index(skel, String(nm))
		if i < 0:
			push_warning("NpcAnimBank: citizen skeleton has no bone " + String(nm))
			return {}
		ids.append(i)
		var pn: String = String(PARENT_NAME[String(nm)])
		par.append(names.find(pn) if pn != "" else -1)
	var child: Array[int] = []
	child.resize(n)
	child.fill(-1)
	for i in n:
		var p: int = par[i]
		if p >= 0 and child[p] < 0:
			child[p] = i
	var rt: Array[Quaternion] = []
	var corr: Array[Quaternion] = []
	var delta: Array[Quaternion] = []
	var yrest: Array[Quaternion] = []
	for i in n:
		var yd: Dictionary = _src_rest[String(names[i])]
		var yq: Quaternion = yd["q"]
		var sq: Quaternion = skel.get_bone_global_rest(ids[i]).basis.orthonormalized().get_rotation_quaternion()
		var c: Quaternion = Quaternion.IDENTITY
		var dl: Quaternion = Quaternion.IDENTITY
		var r: Quaternion
		if child[i] >= 0:
			var ds: Vector3 = skel.get_bone_global_rest(ids[child[i]]).origin - skel.get_bone_global_rest(ids[i]).origin
			var dy: Vector3 = Vector3(_src_rest[String(names[child[i]])]["p"]) - Vector3(yd["p"])
			r = c * sq
			if ds.length() > 0.000001 and dy.length() > 0.000001:
				c = Quaternion(ds.normalized(), dy.normalized())
				r = c * sq
				var a_s: Vector3 = sq.inverse() * ds.normalized()
				var a_y: Vector3 = yq.inverse() * dy.normalized()
				var fixed: Quaternion = yq * Quaternion(a_s, a_y)
				dl = fixed * r.inverse()
				r = fixed
		else:
			if par[i] >= 0:
				c = corr[par[i]]
				dl = delta[par[i]]
			r = dl * (c * sq)
		corr.append(c)
		delta.append(dl)
		rt.append(r)
		yrest.append(yq)
	var y_hips: Vector3 = _src_rest["Hips"]["p"]
	var n_hips: Vector3 = skel.get_bone_global_rest(ids[0]).origin
	var rest_pos: Array[Vector3] = []
	for i in n:
		rest_pos.append(skel.get_bone_rest(ids[i]).origin)
	return {
		"names": names, "par": par, "rt": rt, "yrest": yrest, "rest_pos": rest_pos,
		"ratio": maxf(absf(y_hips.y) / maxf(absf(n_hips.y), 0.0001), 0.0001),
		"y_hips_rest": Vector3(_src_rest["Hips"]["lp"]),
	}


static func _convert(src: Animation, plan: Dictionary, skel_path: NodePath) -> Dictionary:
	var names: Array = plan["names"]
	var par: Array = plan["par"]
	var rt: Array = plan["rt"]
	var yrest: Array = plan["yrest"]
	var rest_pos: Array = plan["rest_pos"]
	var ratio: float = plan["ratio"]
	var y_hips_rest: Vector3 = plan["y_hips_rest"]
	var n: int = names.size()
	# source track index per citizen bone
	var rot_track: Array[int] = []
	rot_track.resize(n)
	rot_track.fill(-1)
	var hips_pos_track: int = -1
	for t in src.get_track_count():
		var tp: int = src.track_get_type(t)
		if tp != Animation.TYPE_ROTATION_3D and tp != Animation.TYPE_POSITION_3D:
			continue
		var sn: String = _short_name(String(src.track_get_path(t)))
		var bi: int = names.find(sn)
		if bi < 0:
			continue
		if tp == Animation.TYPE_ROTATION_3D:
			rot_track[bi] = t
		elif bi == 0:
			hips_pos_track = t
	var length: float = maxf(src.length, 0.1)
	var frames: int = maxi(int(round(length * BAKE_FPS)), 2)
	var dt: float = length / float(frames)
	# 1) sample every frame: local rotations of the citizen bones + hips offset
	var rots: Array = []      # frame -> Array[Quaternion]
	var hips_off: Array[Vector3] = []
	for f in frames:
		var tm: float = float(f) * dt
		var gy: Array[Quaternion] = []
		gy.resize(n)
		var gs: Array[Quaternion] = []
		gs.resize(n)
		var loc: Array[Quaternion] = []
		loc.resize(n)
		for i in n:
			var lq: Quaternion
			if rot_track[i] >= 0:
				lq = src.rotation_track_interpolate(rot_track[i], tm)
			else:
				lq = _src_rest[String(names[i])]["lq"]
			if par[i] >= 0:
				gy[i] = gy[par[i]] * lq
			else:
				gy[i] = lq
			var g: Quaternion = (gy[i] * Quaternion(yrest[i]).inverse()) * Quaternion(rt[i])
			gs[i] = g
			var l: Quaternion = g
			if par[i] >= 0:
				l = gs[par[i]].inverse() * g
			loc[i] = l.normalized()
		rots.append(loc)
		var hp: Vector3 = y_hips_rest
		if hips_pos_track >= 0:
			hp = src.position_track_interpolate(hips_pos_track, tm)
		hips_off.append(hp - y_hips_rest)
	# 2) in place: remove the horizontal hips drift (keep the sway around the mean)
	var mean := Vector3.ZERO
	for h in hips_off:
		mean += h
	mean /= float(hips_off.size())
	var drift: Vector3 = hips_off[hips_off.size() - 1] - hips_off[0]
	if Vector2(drift.x, drift.z).length() / ratio > 0.3:
		print_verbose("NpcAnimBank: this clip travels (%.2f m of hips drift), it is made in place." % (Vector2(drift.x, drift.z).length() / ratio))
	for k in hips_off.size():
		hips_off[k] = Vector3(hips_off[k].x - mean.x, hips_off[k].y, hips_off[k].z - mean.z) / ratio
	# 3) write the tracks (first key repeated at the end so the loop is seamless)
	var anim := Animation.new()
	anim.length = length
	var base: String = String(skel_path)
	for i in n:
		var tr: int = anim.add_track(Animation.TYPE_ROTATION_3D)
		anim.track_set_path(tr, NodePath(base + ":" + String(names[i])))
		for f in frames:
			anim.rotation_track_insert_key(tr, float(f) * dt, (rots[f] as Array)[i])
		anim.rotation_track_insert_key(tr, length, (rots[0] as Array)[i])
	var ptr: int = anim.add_track(Animation.TYPE_POSITION_3D)
	anim.track_set_path(ptr, NodePath(base + ":Hips"))
	for f in frames:
		anim.position_track_insert_key(ptr, float(f) * dt, Vector3(rest_pos[0]) + hips_off[f])
	anim.position_track_insert_key(ptr, length, Vector3(rest_pos[0]) + hips_off[0])
	var speed: float = _stance_foot_speed(rots, hips_off, rest_pos, names, par, rest_pos[0], dt)
	return {"anim": anim, "speed": speed}


## Average horizontal ground speed (m/s) of the stance foot (lowest 15% of its height range), left and right averaged.
## Forward kinematics of Hips -> UpLeg -> Leg -> Foot with the citizen's own bone lengths; the hips stay over the origin horizontally.
static func _stance_foot_speed(rots: Array, hips_off: Array[Vector3], rest_pos: Array, names: Array, par: Array, hips_rest: Vector3, dt: float) -> float:
	var total: float = 0.0
	var sides: int = 0
	for side in ["Left", "Right"]:
		var chain: Array[int] = [names.find("Hips"), names.find(side + "UpLeg"), names.find(side + "Leg"), names.find(side + "Foot")]
		var pos: Array[Vector3] = []
		for f in rots.size():
			var q: Quaternion = (rots[f] as Array)[chain[0]]
			var p: Vector3 = Vector3(0.0, hips_rest.y + hips_off[f].y, 0.0)
			for k in range(1, chain.size()):
				p += q * Vector3(rest_pos[chain[k]])
				q = q * Quaternion((rots[f] as Array)[chain[k]])
			pos.append(p)
		var lo: float = 1000000.0
		var hi: float = -1000000.0
		for p in pos:
			lo = minf(lo, p.y)
			hi = maxf(hi, p.y)
		var limit: float = lo + (hi - lo) * STANCE_FRACTION
		var sum: float = 0.0
		var cnt: int = 0
		for f in range(1, pos.size()):
			if pos[f].y <= limit and pos[f - 1].y <= limit:
				sum += Vector2(pos[f].x - pos[f - 1].x, pos[f].z - pos[f - 1].z).length() / dt
				cnt += 1
		if cnt > 0:
			total += sum / float(cnt)
			sides += 1
	if sides == 0:
		return 1.0
	return maxf(total / float(sides), 0.2)


## Section 4: the hands-up clip of one citizen (see the header). `idle` is that citizen's converted idle clip.
static func _make_surrender(idle: Animation, skel: Skeleton3D, plan: Dictionary, skel_path: NodePath) -> Animation:
	var names: Array = plan["names"]
	var par: Array = plan["par"]
	var rest_pos: Array = plan["rest_pos"]
	var n: int = names.size()
	var base: String = String(skel_path)
	var gr: Array[Quaternion] = []   # global rest rotation of every bone
	var go: Array[Vector3] = []      # global rest origin
	for i in n:
		var bi: int = skel.find_bone(String(names[i]))
		if bi < 0:
			bi = _bone_index(skel, String(names[i]))
		var g: Transform3D = skel.get_bone_global_rest(bi)
		gr.append(g.basis.orthonormalized().get_rotation_quaternion())
		go.append(g.origin)
	# frame 0 of the idle: local rotations + hips position
	var loc: Array[Quaternion] = []
	var hips: Vector3 = rest_pos[0]
	for i in n:
		var q: Quaternion = Quaternion.IDENTITY
		var want: String = base + ":" + String(names[i])
		for t in idle.get_track_count():
			var tp: int = idle.track_get_type(t)
			if String(idle.track_get_path(t)) != want:
				continue
			if tp == Animation.TYPE_ROTATION_3D:
				q = idle.rotation_track_interpolate(t, 0.0)
			elif tp == Animation.TYPE_POSITION_3D and i == 0:
				hips = idle.position_track_interpolate(t, 0.0)
		loc.append(q)
	# global pose of the body, then the arms from direction vectors
	var gp: Array[Quaternion] = []
	for i in n:
		var p: int = int(par[i])
		gp.append(gp[p] * loc[i] if p >= 0 else loc[i])
	for side in ["Left", "Right"]:
		var ia: int = names.find(side + "Arm")
		var ifo: int = names.find(side + "ForeArm")
		var ih: int = names.find(side + "Hand")
		var sx: float = 1.0 if go[ia].x - go[0].x >= 0.0 else -1.0   # +1: this arm is on the +x side
		var up_rest: Vector3 = (go[ifo] - go[ia]).normalized()
		var fo_rest: Vector3 = (go[ih] - go[ifo]).normalized()
		var up_to: Vector3 = Vector3(sx * 0.92, 0.30, 0.12).normalized()
		var fo_to: Vector3 = Vector3(sx * 0.12, 1.0, 0.14).normalized()
		gp[ia] = Quaternion(up_rest, up_to) * gr[ia]
		gp[ifo] = Quaternion(fo_rest, fo_to) * gr[ifo]
		gp[ih] = gp[ifo] * (gr[ifo].inverse() * gr[ih])
	var length: float = 0.8
	var shakes: Array[float] = [0.0, 1.0, 0.0, -1.0, 0.0]
	var anim := Animation.new()
	anim.length = length
	anim.loop_mode = Animation.LOOP_LINEAR
	for i in n:
		var tr: int = anim.add_track(Animation.TYPE_ROTATION_3D)
		anim.track_set_path(tr, NodePath(base + ":" + String(names[i])))
		var p: int = int(par[i])
		var is_fore: bool = String(names[i]).ends_with("ForeArm")
		for k in shakes.size():
			var g: Quaternion = gp[i]
			if is_fore:
				g = Quaternion(Vector3(0.0, 0.0, 1.0), 0.035 * shakes[k]) * g
			var l: Quaternion = (gp[p].inverse() * g) if p >= 0 else g
			anim.rotation_track_insert_key(tr, length * float(k) / float(shakes.size() - 1), l.normalized())
	var ptr: int = anim.add_track(Animation.TYPE_POSITION_3D)
	anim.track_set_path(ptr, NodePath(base + ":Hips"))
	anim.position_track_insert_key(ptr, 0.0, hips)
	anim.position_track_insert_key(ptr, length, hips)
	return anim
