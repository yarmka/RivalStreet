extends RefCounted
## Aiming-stance locomotion for the player (rifle up while aiming).
## Clips: Idle_Crouching_Aiming / Walk_With_Rifle / Rifle_Run / Walk_Crouching_Forward_Right (+ its mirror for the left side).
## They are registered in the player's AnimationLibrary under UNIQUE names ("aim_idle", "aim_walk", ...), so no old clip
## ("idle", "walk", "slow_run", "Rifle_Idle", ...) is replaced or touched. Only while aiming; when aiming stops, or the
## player is in the air / dead / knocked, or moves backwards, the AnimationTree takes over again (the old behaviour).
## Same method as PoliceCop._aim_clip. Set ENABLED = false to switch the whole thing off.

const ENABLED := true
const KEY := "aim_"
const FOLDER := "res://assets/animations/%s.fbx"
## name -> file, optional mirror, ref = ground speed (m/s) the clip looks right at (playback speed follows the real speed)
const CLIPS := {
	# Standing aim idle (the old one, Idle_Crouching_Aiming, is a HUNCHED pose: standing + stopping made the body drop and the gun sink into it).
	"idle": {"file": "Rifle_Aiming_Idle", "ref": 0.0},
	# Crouched (sneak) aiming: its own set, so the pose matches the lowered capsule / camera / weapon anchor.
	"cidle": {"file": "Idle_Crouching_Aiming", "ref": 0.0},
	"cwalk": {"file": "Rifle_Crouch_Walk", "ref": 1.0},
	"cright": {"file": "crouch_walk_right", "ref": 1.0},
	"cleft": {"file": "crouch_strafe_left", "ref": 1.0},
	"cback": {"file": "crouch_walk_back", "ref": 1.0},
	"walk": {"file": "Walk_With_Rifle", "ref": 1.6},
	"run": {"file": "Aim_Rifle_Run", "ref": 2.6, "fixed": true},
	# Upright armed side-steps / backwards (Mixamo "walking with a weapon"): replace the crouched clip that made sideways aiming look crippled.
	# ref = the aim speed cap of that direction (PlayerPhysics.AIM_SIDE_SPEED / AIM_BACK_SPEED), so playback stays ~1.0x (no fast legs).
	"crouch_right": {"file": "walk_right", "ref": 1.7},
	"crouch_left": {"file": "walk_right", "ref": 1.7, "mirror": true},
	"back": {"file": "walking_backwards", "ref": 1.1},
}
## Moving aim clips: the spine / neck / head motion of the clip is damped, so the legs walk and the upper body (and the gun on it) stays calm.
## UPPER_KEEP = how much of the clip's own upper-body motion stays (0 = rigid torso, 1 = untouched clip).
const CALM_CLIPS: Array[String] = ["walk", "run", "back", "crouch_right", "crouch_left", "cwalk", "cright", "cleft", "cback"]
const UPPER_BONES: Array[String] = ["Spine", "Spine1", "Spine2", "Neck", "Head"]
const UPPER_KEEP := 0.0   # aiming: the torso never bends
## The hips twist / roll with every step and carry the whole torso with them (the spine counter-rotates it in the original clip), so they are damped too.
const HIPS_KEEP := 0.1
const IDLE_SPEED := 0.3        # m/s: below this = aiming idle
const RUN_SPEED := 2.2         # m/s: above this (moving forward) = run clip. Was 3.0 but the aimed run speed is only ~2.9, so the run clip never played (walk clip at run speed = foot sliding)
const FWD_MIN := 0.6           # forward share of the speed (m/s) to count as "forward"
const SIDE_MIN := 0.5          # sideways m/s to count as a strafe
const BLEND := 0.3             # longer cross-fade: no sudden drop when stopping / starting / crouching
const HOLD := 0.15             # s a clip stays before it may change (no flicker on the thresholds)
const SCALE_MIN := 0.4
const SCALE_MAX := 2.0

static var _cache: Dictionary = {}   # skeleton path + clip -> Animation (shared by all players with the same rig)

var _on := false
var _cur := ""
var _hold := 0.0
var _owner: Node
var _fade: SkeletonModifier3D
static var _speeds: Dictionary = {}   # clip cache key -> real ground speed of the feet (m/s)


## Call every frame from the weapon controller. want = armed and aiming.
static func tick(player: Node, want: bool, delta: float) -> void:
	if not ENABLED or player == null:
		return
	var st = player.get_meta(&"_aim_stance") if player.has_meta(&"_aim_stance") else null
	if st == null:
		if not want:
			return
		st = (load("res://player/AimStance.gd") as GDScript).new()
		player.set_meta(&"_aim_stance", st)
	st._step(player, want, delta)


func _step(player: Node, want: bool, delta: float) -> void:
	_hold = maxf(0.0, _hold - delta)
	_owner = player
	var body := player as CharacterBody3D
	var ap := player.get("_anim_player") as AnimationPlayer
	var tree := player.get("_anim_tree") as AnimationTree
	if body == null or ap == null or tree == null or not want or not body.is_on_floor() \
			or bool(player.get("_dead")) or bool(player.get("_knocked")):
		_stop(ap, tree)
		return
	var vel := Vector3(body.velocity.x, 0.0, body.velocity.z)
	var speed := vel.length()
	var cb: Basis = player.call("_character_basis") if player.has_method("_character_basis") else body.global_transform.basis
	var local := cb.inverse() * vel   # relative to where the VISIBLE character faces (the body node itself does not rotate)
	var k := ""
	var crouched: bool = bool(player.get("_is_crouched"))
	if crouched:
		if speed < IDLE_SPEED:
			k = "cidle"
		elif -local.z > FWD_MIN:
			k = "cwalk"
		elif local.z > maxf(FWD_MIN, speed * 0.5):
			k = "cback"
		elif local.x > SIDE_MIN:
			k = "cright"
		elif local.x < -SIDE_MIN:
			k = "cleft"
		else:
			_stop(ap, tree)
			return
	elif speed < IDLE_SPEED:
		k = "idle"
	elif -local.z > FWD_MIN:
		k = "run" if speed > (RUN_SPEED - 0.25 if _cur == "run" else RUN_SPEED + 0.15) else "walk"
	elif local.z > maxf(FWD_MIN, speed * 0.5):
		k = "back"   # backwards / back-diagonal: its own armed upright clip (the AnimationTree fallback sank the body)
	elif local.x > SIDE_MIN:
		k = "crouch_right"
	elif local.x < -SIDE_MIN:
		k = "crouch_left"
	else:
		_stop(ap, tree)
		return
	if _on and _hold > 0.0 and k != _cur:
		k = _cur
	if not _ensure(ap, k):
		_stop(ap, tree)
		return
	if not _on:
		_start_fade()
		tree.active = false
		_on = true
		_cur = ""
	if _cur != k:
		# keep the step phase between two moving clips, so the legs never restart mid-stride
		var phase := -1.0
		if _cur != "" and not _cur.ends_with("idle") and not k.ends_with("idle") and ap.current_animation != "":
			phase = fposmod(ap.current_animation_position / maxf(ap.current_animation_length, 0.01), 1.0)
		_cur = k
		_hold = HOLD
		ap.play(KEY + k, BLEND)
		if phase >= 0.0:
			ap.seek(phase * ap.get_animation(KEY + k).length)
	var ref := float((CLIPS[k] as Dictionary).get("ref", 0.0))
	if ref > 0.0:
		var real := _ground_speed(player, ap.get_animation(KEY + k), k)
		if real > 0.3 and not (CLIPS[k] as Dictionary).has("fixed"):
			ref = real
		ap.speed_scale = lerpf(ap.speed_scale, clampf(speed / ref, SCALE_MIN, SCALE_MAX), 1.0 - exp(-12.0 * delta))
	else:
		ap.speed_scale = 1.0


func _stop(ap: AnimationPlayer, tree: AnimationTree) -> void:
	if not _on:
		return
	_on = false
	_cur = ""
	_start_fade()
	# the tree restarts in its default (standing) state: forget the last state so the player travels again (crouch stays crouched)
	if _owner != null and is_instance_valid(_owner):
		_owner.set("_last_state", &"")
		_owner.set("_state_hold", 0.0)
	if ap != null and is_instance_valid(ap):
		ap.stop()
		ap.speed_scale = 1.0
	if tree != null and is_instance_valid(tree):
		tree.active = true


func _start_fade() -> void:
	if _owner == null or not is_instance_valid(_owner):
		return
	var sk := _owner.get("_target_skeleton") as Skeleton3D
	if sk == null:
		return
	if _fade == null or not is_instance_valid(_fade):
		_fade = (load("res://player/movement/StanceFadeModifier.gd") as GDScript).new()
		sk.add_child(_fade)
		sk.move_child(_fade, 0)
	_fade.call("start", 0.25)


## Real speed of a clip: how fast the planted (lower) foot travels backwards under the hips. Measured once per clip.
static func _ground_speed(player: Node, clip: Animation, k: String) -> float:
	var sk := player.get("_target_skeleton") as Skeleton3D
	if sk == null or clip == null:
		return 0.0
	var key := str(clip.get_instance_id()) + "|" + str(sk.global_basis.get_scale().x)
	if _speeds.has(key):
		return _speeds[key]
	var rot := {}
	var pos := {}
	for i in clip.get_track_count():
		var tp := String(clip.track_get_path(i))
		var id := sk.find_bone(tp.substr(tp.rfind(":") + 1))
		if id >= 0 and clip.track_get_type(i) == Animation.TYPE_ROTATION_3D:
			rot[id] = i
		elif id >= 0 and clip.track_get_type(i) == Animation.TYPE_POSITION_3D:
			pos[id] = i
	var feet: Array[int] = []
	var hips := -1
	for i in sk.get_bone_count():
		var n := sk.get_bone_name(i)
		if n.ends_with("LeftFoot") or n.ends_with("RightFoot"):
			feet.append(i)
		elif n.ends_with("Hips"):
			hips = i
	if feet.size() != 2 or hips < 0:
		return 0.0
	var at := func(bone: int, t: float) -> Vector3:
		var x := Transform3D.IDENTITY
		var b := bone
		while b >= 0:
			var rest := sk.get_bone_rest(b)
			var q: Quaternion = clip.rotation_track_interpolate(rot[b], t) if rot.has(b) else rest.basis.get_rotation_quaternion()
			var o: Vector3 = clip.position_track_interpolate(pos[b], t) if pos.has(b) else rest.origin
			x = Transform3D(Basis(q), o) * x
			b = sk.get_bone_parent(b)
		return sk.global_basis * x.origin
	var dist := 0.0
	var time := 0.0
	var dt := clip.length / 60.0
	for s in 60:
		var t := s * dt
		var a0: Vector3 = at.call(feet[0], t)
		var b0: Vector3 = at.call(feet[1], t)
		var f := feet[0] if a0.y < b0.y else feet[1]
		var d: Vector3 = (at.call(f, t + dt) - at.call(hips, t + dt)) - (at.call(f, t) - at.call(hips, t))
		d.y = 0.0
		dist += d.length()
		time += dt
	_speeds[key] = dist / maxf(time, 0.001)
	print("AimStance speed ", k, " = ", snappedf(_speeds[key], 0.01))
	return _speeds[key]


## Loads one clip (lazily, the first time it is needed) and adds it to the player's library as "aim_<k>".
static func _ensure(ap: AnimationPlayer, k: String) -> bool:
	var lib := ap.get_animation_library(&"")
	if lib == null:
		return false
	var key := KEY + k
	if lib.has_animation(key):
		return true
	if not lib.has_animation("idle") or lib.get_animation("idle").get_track_count() == 0:
		return false
	var sp := NodePath(String(lib.get_animation("idle").track_get_path(0)).get_slice(":", 0))
	var ck := String(sp) + "|" + key
	if not _cache.has(ck):
		var def: Dictionary = CLIPS[k]
		var clip := AnimationCatalog._load_clip(FOLDER % String(def["file"]), sp, key, bool(def.get("mirror", false)))
		if clip == null:
			push_warning("AimStance: clip missing / not imported: " + String(def["file"]))
			return false
		clip.loop_mode = Animation.LOOP_LINEAR
		if CALM_CLIPS.has(k):
			var rk := "cidle" if k.begins_with("c") and k != "crouch_right" and k != "crouch_left" else "idle"   # crouched clips calm towards the crouched aim idle
			if _ensure(ap, rk):
				_calm_upper_body(clip, lib.get_animation(KEY + rk))
		_cache[ck] = clip
	lib.add_animation(key, _cache[ck])
	return true


## Pulls every spine / neck / head / hips rotation key towards the pose of the STANDING aim idle (not the clip's own average: a walk / run clip
## leans forward on average, which is the bend that stayed). The sway of the walk disappears, a little (UPPER_KEEP / HIPS_KEEP) stays.
static func _calm_upper_body(clip: Animation, ref: Animation) -> void:
	for i in clip.get_track_count():
		if clip.track_get_type(i) != Animation.TYPE_ROTATION_3D:
			continue
		var tp := String(clip.track_get_path(i))
		var bone := tp.substr(tp.rfind(":") + 1)
		for pre in ["mixamorig_", "mixamorig:", "mixamorig"]:
			if bone.begins_with(pre):
				bone = bone.substr(pre.length())
				break
		var keep := UPPER_KEEP
		if bone == "Hips":
			keep = HIPS_KEEP
		elif not UPPER_BONES.has(bone):
			continue
		var n := clip.track_get_key_count(i)
		if n < 1:
			continue
		var avg: Variant = _mean_rot(ref, tp)
		if avg == null:
			avg = _mean_rot(clip, tp)
		if avg == null:
			continue
		var aq: Quaternion = avg
		for k in n:
			var q2: Quaternion = clip.track_get_key_value(i, k)
			if q2.dot(aq) < 0.0:
				q2 = Quaternion(-q2.x, -q2.y, -q2.z, -q2.w)
			clip.track_set_key_value(i, k, aq.slerp(q2, keep).normalized())


## Average rotation of one bone track (by path) of a clip; null when the clip has no such track.
static func _mean_rot(anim: Animation, path: String) -> Variant:
	if anim == null:
		return null
	var i := anim.find_track(NodePath(path), Animation.TYPE_ROTATION_3D)
	if i < 0 or anim.track_get_key_count(i) < 1:
		return null
	var first: Quaternion = anim.track_get_key_value(i, 0)
	var sum := Vector4.ZERO
	for k in anim.track_get_key_count(i):
		var q: Quaternion = anim.track_get_key_value(i, k)
		if q.dot(first) < 0.0:
			q = Quaternion(-q.x, -q.y, -q.z, -q.w)
		sum += Vector4(q.x, q.y, q.z, q.w)
	if sum.length() < 0.0001:
		return null
	sum = sum.normalized()
	return Quaternion(sum.x, sum.y, sum.z, sum.w)
