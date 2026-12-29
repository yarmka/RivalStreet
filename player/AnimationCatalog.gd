extends RefCounted
class_name AnimationCatalog
## Builds one AnimationLibrary from the Mixamo FBX clips in res://assets/animations.
## The character and every clip share the Mixamo skeleton, so no retargeting is needed.
## Each clip is normalised: track paths are pointed at the character's own Skeleton3D,
## loop mode is set per clip, and accidental root motion on the hips is removed.

const FOLDER := "res://assets/animations/"
const MovementSystem = preload("res://player/MovementSystem.gd")
const MeshBank = preload("res://boot/MeshBank.gd")

# name -> loop?
const CLIPS: Dictionary = {
	"idle": true, "walk": true, "walk_back": true, "sneak_walk": true,
	"slow_run": true, "fast_run": true,
	"strafe_left": true, "strafe_right": true,
	"crouch_idle": true, "fall_loop": true,
	"jump": false, "run_jump": false, "land": false,
	"turn_left": false, "run_turn_right": false, "turn_180": false,
	"roll": false,
	# swimming (assets/animations/swim*.fbx, climb_out.fbx), see player/SwimController.gd
	"swim": true, "swim_idle": true, "swim_hold": false, "climb_out": false,
}

const ROOT_DRIFT_LIMIT: float = 0.05

## Clips whose hips travel is removed from the animation (the capsule moves instead, see MovementSystem cover) but recorded here.
const MOTION_CLIPS: Array[String] = ["cover_enter"]
## name -> {"times": PackedFloat32Array (s), "dist": PackedFloat32Array (m travelled forward since the clip start), "length": float}
static var motion: Dictionary = {}

## In-place turn clips (IdleTurn.gd, IdleTurnData.gd). The hips yaw is stripped out of Left_Turn / Right_Turn here and recorded:
## turn_yaw[clip] = {"times", "yaw" (rad, relative to the first key), "dir" (+1 / -1: which way the clip turns)}.
## turn_variants[side] = [{"clip", "end" (s), "angle" (rad)}, ...] sorted from the shortest variant to the whole clip.
static var turn_yaw: Dictionary = {}
static var turn_variants: Dictionary = {}


static func motion_length(clip_name: String) -> float:
	return float((motion.get(clip_name, {}) as Dictionary).get("length", 0.0))


static func motion_total(clip_name: String) -> float:
	var m: Dictionary = motion.get(clip_name, {})
	if m.is_empty():
		return 0.0
	var d: PackedFloat32Array = m["dist"]
	return d[d.size() - 1] if d.size() > 0 else 0.0


## 0..1: how much of the clip's forward travel is done `t` seconds into the clip.
static func motion_progress(clip_name: String, t: float) -> float:
	var m: Dictionary = motion.get(clip_name, {})
	if m.is_empty():
		return 0.0
	var total: float = motion_total(clip_name)
	if total < 0.01:
		return clampf(t / maxf(float(m["length"]), 0.01), 0.0, 1.0)
	return clampf(_lerp_table(m["times"], m["dist"], t) / total, 0.0, 1.0)


static func _lerp_table(times: PackedFloat32Array, vals: PackedFloat32Array, t: float) -> float:
	var count: int = times.size()
	if count < 2:
		return 0.0
	if t <= times[0]:
		return vals[0]
	if t >= times[count - 1]:
		return vals[count - 1]
	var lo: int = 0
	var hi: int = count - 1
	while hi - lo > 1:
		var mid: int = (lo + hi) >> 1
		if times[mid] <= t:
			lo = mid
		else:
			hi = mid
	var span: float = maxf(times[hi] - times[lo], 0.00001)
	return lerpf(vals[lo], vals[hi], (t - times[lo]) / span)


static func _record_motion(clip_name: String, animation: Animation, track: int) -> void:
	var count: int = animation.track_get_key_count(track)
	if count < 2:
		return
	var first: Vector3 = animation.track_get_key_value(track, 0)
	var last: Vector3 = animation.track_get_key_value(track, count - 1)
	var unit: float = 0.01 if first.y > 10.0 else 1.0 # FBX clips may be in centimetres
	var sign_z: float = 1.0 if last.z >= first.z else -1.0
	var times := PackedFloat32Array()
	var dist := PackedFloat32Array()
	var best: float = 0.0
	for k in range(count):
		var value: Vector3 = animation.track_get_key_value(track, k)
		best = maxf(best, (value.z - first.z) * unit * sign_z)
		times.append(animation.track_get_key_time(track, k))
		dist.append(best)
	motion[clip_name] = {"times": times, "dist": dist, "length": animation.length}


## The clip was cut to [start, end] of the original: re-time the recorded travel so t = 0 is the start of the cut.
static func _retime_motion(clip_name: String, start: float, end: float) -> void:
	var m: Dictionary = motion.get(clip_name, {})
	if m.is_empty() or end - start < 0.1:
		return
	var times: PackedFloat32Array = m["times"]
	var dist: PackedFloat32Array = m["dist"]
	var length: float = end - start
	var samples: int = maxi(2, int(round(length * SYNC_FPS)))
	var base: float = _lerp_table(times, dist, start)
	var new_times := PackedFloat32Array()
	var new_dist := PackedFloat32Array()
	for i in range(samples + 1):
		var t: float = length * float(i) / float(samples)
		new_times.append(t)
		new_dist.append(maxf(0.0, _lerp_table(times, dist, start + t) - base))
	motion[clip_name] = {"times": new_times, "dist": new_dist, "length": length}

## All Mixamo clips here are "in place" (hips travel is ~0), so the hips cannot tell us how fast the feet
## really move. These are the real ground speeds (m/s) of the stance foot, measured offline from the FBX
## data (forward kinematics of Hips -> Foot, average horizontal foot speed while the foot is within the
## lowest 15% of its height range, left/right averaged). They are used when the hips travel is not usable.
## Estimated accuracy is about +/- 10%. Re-measure if a clip is replaced.
const MEASURED_FOOT_SPEEDS: Dictionary = {
	"walk": 1.62,
	"slow_run": 2.52,
	"fast_run": 4.90,
	"sneak_walk": 1.93,
	"strafe_left": 1.73,
	"strafe_right": 1.58,
	"walk_back": 0.99,
}
## Clips cut to the part that matches the physics, in seconds of the ORIGINAL clip (measured offline from the foot heights):
##  - jump: the full clip is 2.17 s (idle, crouch, push-off at ~0.62 s, flight, touchdown at ~1.33 s, recovery). The game
##    already supplies the crouch/air time, so only push-off -> touchdown is kept (flight 0.71 s ~ a 0.6 s physical jump).
##  - land: the full clip starts 1.5 m in the air; the feet touch at ~0.27 s. Kept from just before contact to the recovery.
##  - roll (Mixamo "Falling To Roll", 2.13 s, 30 fps, hips travel 3.75 m): the clip starts 2.3 m in the air. The feet touch the
##    ground at ~0.47 s (measured by forward kinematics of Hips -> Foot -> Toe), the roll runs to ~1.4 s and the character is
##    back on its feet (feet planted, hips ~0.85 m) from ~1.75 s. Kept from just before touchdown (0.44 s) to 2.0 s = 1.56 s.
## roll: the kept part now starts ROLL_LEAD_IN seconds BEFORE the feet touch (0.47 s), so Player.gd can start the clip
## while the body is still falling (it predicts the touchdown) and the tuck + touchdown + roll line up with the real landing.
const ROLL_CONTACT_RAW: float = 0.47
const ROLL_LEAD_IN: float = 0.22
const TRIMMED_CLIPS: Dictionary = {
	"jump": Vector2(0.62, 1.36),
	"land": Vector2(0.24, 0.92),
	"roll": Vector2(ROLL_CONTACT_RAW - ROLL_LEAD_IN, 2.0),
	# swim_hold (5.0 s): 0-2.9 s the hips travel 0.6 m towards the ledge while swimming; 2.9 s on, the hands reach the edge and
	# settle into the hang (hips constant from ~4.0 s). The kept part ends in the hang pose, which the clip then holds.
	"swim_hold": Vector2(2.9, 5.0),
}
## Hips travel below this (m/s) means the clip is in place and MEASURED_FOOT_SPEEDS is used instead.
const IN_PLACE_SPEED_LIMIT: float = 0.2

## Clips whose foot cycles are phase-aligned and given one common cycle length (see _synchronise_locomotion).
## Order matters: the first one defines the sign of the leg-swing axis used for the phase marker.
const SYNC_CLIPS: Array[String] = ["walk", "slow_run", "fast_run"]
const SYNC_REFERENCE_CLIP: String = "slow_run"
const SYNC_FPS: float = 60.0
const PHASE_BONE: String = "LeftUpLeg"
const PHASE_SAMPLES: int = 96

## clip name -> real ground speed (m/s) measured from the hips travel before root motion is removed.
static var natural_speeds: Dictionary = {}

## True once walk / slow_run / fast_run were resampled onto one shared, phase-aligned cycle.
static var sync_ready: bool = false
## Length (seconds) of the shared cycle every synced clip now has.
static var sync_length: float = 0.0
## clip name -> length (seconds) of ONE step cycle in the ORIGINAL clip timing (stride = natural speed * this).
static var cycle_lengths: Dictionary = {}
## clip name -> time (seconds, original timing) of the left-thigh swing peak used as the phase marker.
static var phase_markers: Dictionary = {}
static var _ref_axis: Vector3 = Vector3.ZERO

## ROLL root motion. The hips travel of the "roll" clip is removed from the animation (the body is moved by the
## physics instead), but it is recorded here so Player.gd can move the capsule exactly as far as the clip rolls.
## roll_motion_times: seconds from the start of the TRIMMED roll clip; roll_motion_dist: metres travelled forward by then.
static var roll_motion_times: PackedFloat32Array = PackedFloat32Array()
static var roll_motion_dist: PackedFloat32Array = PackedFloat32Array()
static var roll_length: float = 0.0
## Seconds from the start of the trimmed roll clip to the moment the feet touch the ground.
static var roll_contact_time: float = 0.0
## Hips height above its touchdown height (clip units) before the touchdown, re-timed to the trimmed clip.
static var roll_drop_times: PackedFloat32Array = PackedFloat32Array()
static var roll_drop_vals: PackedFloat32Array = PackedFloat32Array()
static var _roll_raw_y: PackedFloat32Array = PackedFloat32Array()
static var _roll_raw_times: PackedFloat32Array = PackedFloat32Array()
static var _roll_raw_dist: PackedFloat32Array = PackedFloat32Array()

## CLIMB-OUT root motion (clip "climb_out"). Like the roll, the hips travel is removed from the animation and recorded here, so
## SwimController can move the capsule exactly as far as the clip climbs. Values are in RAW clip units (the FBX is in
## centimetres): multiply by the skeleton's world scale (Skeleton3D.global_basis.get_scale().y) to get metres.
## climb_up = hips height gained since the first key, climb_fwd = hips travel along the character's forward (+Z of the clip).
static var climb_times: PackedFloat32Array = PackedFloat32Array()
static var climb_up: PackedFloat32Array = PackedFloat32Array()
static var climb_fwd: PackedFloat32Array = PackedFloat32Array()
static var climb_length: float = 0.0


static func has_climb() -> bool:
	return climb_length > 0.1 and climb_times.size() >= 2


## (up, forward) in raw clip units, `t` seconds into the climb_out clip (linear interpolation, clamped).
static func climb_offset_at(t: float) -> Vector2:
	var count: int = climb_times.size()
	if count < 2:
		return Vector2.ZERO
	if t <= climb_times[0]:
		return Vector2(climb_up[0], climb_fwd[0])
	if t >= climb_times[count - 1]:
		return Vector2(climb_up[count - 1], climb_fwd[count - 1])
	var lo: int = 0
	var hi: int = count - 1
	while hi - lo > 1:
		var mid: int = (lo + hi) >> 1
		if climb_times[mid] <= t:
			lo = mid
		else:
			hi = mid
	var span: float = maxf(climb_times[hi] - climb_times[lo], 0.00001)
	var k: float = (t - climb_times[lo]) / span
	return Vector2(lerpf(climb_up[lo], climb_up[hi], k), lerpf(climb_fwd[lo], climb_fwd[hi], k))


static func _reset_climb_motion() -> void:
	climb_times = PackedFloat32Array()
	climb_up = PackedFloat32Array()
	climb_fwd = PackedFloat32Array()
	climb_length = 0.0


static func _record_climb_motion(animation: Animation, track: int) -> void:
	var count: int = animation.track_get_key_count(track)
	if count < 2:
		return
	var first: Vector3 = animation.track_get_key_value(track, 0)
	_reset_climb_motion()
	for k in range(count):
		var value: Vector3 = animation.track_get_key_value(track, k)
		climb_times.append(animation.track_get_key_time(track, k))
		climb_up.append(value.y - first.y)
		climb_fwd.append(value.z - first.z)
	climb_length = animation.length


## The climb clip lifts and moves the hips; the physics body does that instead (see _record_climb_motion). Height and forward
## travel are pinned to the first key; the sideways sway (x) is kept, it is part of the pull-up.
static func _flatten_climb_root(animation: Animation, track: int) -> void:
	var count: int = animation.track_get_key_count(track)
	if count < 2:
		return
	var first: Vector3 = animation.track_get_key_value(track, 0)
	for k in range(count):
		var value: Vector3 = animation.track_get_key_value(track, k)
		animation.track_set_key_value(track, k, Vector3(value.x, first.y, first.z))


## True when the roll clip was loaded and its root motion was recorded.
static func has_roll() -> bool:
	return roll_length > 0.1 and roll_motion_times.size() >= 2


## Metres the character has rolled forward `t` seconds after the roll started (linear interpolation, clamped).
## How far (clip units; multiply by the skeleton's world scale for metres) the clip's hips are above their touchdown
## height `t` seconds into the trimmed roll. 0 from the touchdown on. Player.gd lowers the visible body by this much while
## the capsule is still falling, so the baked-in drop of the clip is not applied twice.
static func roll_hips_drop_at(t: float) -> float:
	var count: int = roll_drop_times.size()
	if count < 2 or t >= roll_drop_times[count - 1]:
		return 0.0
	if t <= roll_drop_times[0]:
		return roll_drop_vals[0]
	var lo: int = 0
	var hi: int = count - 1
	while hi - lo > 1:
		var mid: int = (lo + hi) >> 1
		if roll_drop_times[mid] <= t:
			lo = mid
		else:
			hi = mid
	var span: float = maxf(roll_drop_times[hi] - roll_drop_times[lo], 0.00001)
	return lerpf(roll_drop_vals[lo], roll_drop_vals[hi], (t - roll_drop_times[lo]) / span)


static func roll_distance_at(t: float) -> float:
	var count: int = roll_motion_times.size()
	if count < 2:
		return 0.0
	if t <= roll_motion_times[0]:
		return roll_motion_dist[0]
	if t >= roll_motion_times[count - 1]:
		return roll_motion_dist[count - 1]
	# keys are evenly spaced, but a binary search keeps this correct for any spacing
	var lo: int = 0
	var hi: int = count - 1
	while hi - lo > 1:
		var mid: int = (lo + hi) >> 1
		if roll_motion_times[mid] <= t:
			lo = mid
		else:
			hi = mid
	var span: float = maxf(roll_motion_times[hi] - roll_motion_times[lo], 0.00001)
	return lerpf(roll_motion_dist[lo], roll_motion_dist[hi], (t - roll_motion_times[lo]) / span)


## Clips that WeaponController rewrites in place (rifle <-> normal): every body needs its own copy of these. All others are shared.
const PER_BODY_CLIPS: Array[StringName] = [&"idle", &"walk", &"slow_run", &"fast_run", &"crouch_idle", &"sneak_walk", &"jump", &"run_jump"]
static var _lib_cache: Dictionary = {}   # skeleton path -> pristine AnimationLibrary (built once per game)


# ───────────── المكتبة المخبوزة (Baked): تُبنى مرة وحدة وتنحفظ في بيانات التطبيق ─────────────
## أول تشغيل: نحمّل كل ملفات FBX ونعالجها ثم نحفظ النتيجة + كل القيم المحسوبة في ملف واحد.
## بعدها: نقرأ الملف الواحد مباشرة، وPrefetch ما يحمّل ملفات FBX أبداً (كانت أبطأ شي في شاشة التحميل).
const BAKE_DIR := "user://anim_bake/"
const BAKE_DIR_RES := "res://assets/anim_bake/"   # من المحرر يُكتب هنا كمان (يُشحن مع اللعبة)
const BAKE_FORMAT := 1   # ارفعه لو غيّرت طريقة معالجة الكليبات في هذا الملف


static func _bake_stamp() -> String:
	var all_clips: Dictionary = CLIPS.duplicate()
	all_clips.merge(MovementSystem.CLIPS)
	all_clips.merge(IdleTurnData.CLIPS)
	var ver := str(ProjectSettings.get_setting("application/config/version", "0"))
	return ("%s|%d|%s|%s|%s" % [ver, BAKE_FORMAT, str(all_clips), str(IdleTurnData.MIRRORS), str(IdleTurnData.FILES)]).md5_text()


static func _bake_path(key: String) -> String:
	return BAKE_DIR + "%s_%s.res" % [_bake_stamp(), key.md5_text()]


static func _bake_path_res(key: String) -> String:
	return BAKE_DIR_RES + "%s_%s.res" % [_bake_stamp(), key.md5_text()]


## يوجد ملف مخبوز صالح لهذه النسخة؟ (Prefetch يسأل قبل ما يقرر يحمّل ملفات FBX)
static func has_bake() -> bool:
	var st := _bake_stamp()
	for d in [BAKE_DIR_RES, BAKE_DIR]:
		var dir := DirAccess.open(String(d))
		if dir == null:
			continue
		for f in dir.get_files():
			if f.begins_with(st + "_") and (f.ends_with(".res") or f.ends_with(".res.remap")):
				return true
	return false


static func _state() -> Dictionary:
	return {
		"motion": motion, "turn_yaw": turn_yaw, "turn_variants": turn_variants, "natural_speeds": natural_speeds,
		"sync_ready": sync_ready, "sync_length": sync_length, "cycle_lengths": cycle_lengths, "phase_markers": phase_markers,
		"ref_axis": _ref_axis,
		"roll_motion_times": roll_motion_times, "roll_motion_dist": roll_motion_dist, "roll_length": roll_length,
		"roll_contact_time": roll_contact_time, "roll_drop_times": roll_drop_times, "roll_drop_vals": roll_drop_vals,
		"roll_raw_y": _roll_raw_y, "roll_raw_times": _roll_raw_times, "roll_raw_dist": _roll_raw_dist,
		"climb_times": climb_times, "climb_up": climb_up, "climb_fwd": climb_fwd, "climb_length": climb_length,
	}


static func _restore(d: Dictionary) -> void:
	motion = d["motion"]
	turn_yaw = d["turn_yaw"]
	turn_variants = d["turn_variants"]
	natural_speeds = d["natural_speeds"]
	sync_ready = d["sync_ready"]
	sync_length = d["sync_length"]
	cycle_lengths = d["cycle_lengths"]
	phase_markers = d["phase_markers"]
	_ref_axis = d["ref_axis"]
	roll_motion_times = d["roll_motion_times"]
	roll_motion_dist = d["roll_motion_dist"]
	roll_length = d["roll_length"]
	roll_contact_time = d["roll_contact_time"]
	roll_drop_times = d["roll_drop_times"]
	roll_drop_vals = d["roll_drop_vals"]
	_roll_raw_y = d["roll_raw_y"]
	_roll_raw_times = d["roll_raw_times"]
	_roll_raw_dist = d["roll_raw_dist"]
	climb_times = d["climb_times"]
	climb_up = d["climb_up"]
	climb_fwd = d["climb_fwd"]
	climb_length = d["climb_length"]


static func _load_baked(key: String) -> AnimationLibrary:
	var path := _bake_path_res(key)
	if not ResourceLoader.exists(path):
		path = _bake_path(key)
		if not FileAccess.file_exists(path):
			return null
	var lib := ResourceLoader.load(path, "AnimationLibrary", ResourceLoader.CACHE_MODE_IGNORE) as AnimationLibrary
	if lib == null or not lib.has_meta("catalog_state") or lib.get_animation_list().is_empty():
		DirAccess.remove_absolute(path)   # ملف تالف: نبنيه من جديد
		return null
	var d = lib.get_meta("catalog_state")
	if not (d is Dictionary) or not (d as Dictionary).has("climb_length"):
		DirAccess.remove_absolute(path)
		return null
	_restore(d)
	lib.remove_meta("catalog_state")
	print("AnimationCatalog: loaded baked library (%d clips) from %s" % [lib.get_animation_list().size(), path])
	return lib


static func _save_baked(key: String, lib: AnimationLibrary) -> void:
	if lib == null or lib.get_animation_list().is_empty():
		return
	DirAccess.make_dir_recursive_absolute(BAKE_DIR)
	var dir := DirAccess.open(BAKE_DIR)
	if dir != null:   # ملفات النسخ القديمة
		var st := _bake_stamp()
		for f in dir.get_files():
			if not f.begins_with(st + "_"):
				dir.remove(f)
	lib.set_meta("catalog_state", _state().duplicate(true))
	var err := ResourceSaver.save(lib, _bake_path(key), ResourceSaver.FLAG_COMPRESS)
	lib.remove_meta("catalog_state")
	if err != OK:
		push_warning("AnimationCatalog: could not save baked library (%d)" % err)
	if MeshBank.editor_run():   # خبز تلقائي من المحرر داخل المشروع
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(BAKE_DIR_RES))
		var rd := DirAccess.open(BAKE_DIR_RES)
		if rd != null:
			for f in rd.get_files():
				if not f.begins_with(_bake_stamp() + "_") and f.ends_with(".res"):
					rd.remove(f)
		lib.set_meta("catalog_state", _state().duplicate(true))
		ResourceSaver.save(lib, _bake_path_res(key), ResourceSaver.FLAG_COMPRESS)
		lib.remove_meta("catalog_state")


## The library is BUILT once; each body gets a light copy that shares the animation data (building it per body = hundreds of MB
## and a long freeze for every new police cop, which made Android kill the game).
static func build_library(skeleton_path_from_anim_root: NodePath) -> AnimationLibrary:
	var key := String(skeleton_path_from_anim_root)
	if not _lib_cache.has(key):
		var lib := _load_baked(key)   # التشغيلات التالية: ملف واحد جاهز بدل ~70 ملف FBX + معالجتها
		if lib == null:
			lib = _build_library_now(skeleton_path_from_anim_root)
			_save_baked(key, lib)
		_lib_cache[key] = lib
	var source: AnimationLibrary = _lib_cache[key]
	var copy := AnimationLibrary.new()
	for n in source.get_animation_list():
		var a: Animation = source.get_animation(n)
		copy.add_animation(n, a.duplicate(true) as Animation if PER_BODY_CLIPS.has(n) else a)
	return copy


static func _build_library_now(skeleton_path_from_anim_root: NodePath) -> AnimationLibrary:
	var library := AnimationLibrary.new()
	_reset_roll_motion()
	_reset_climb_motion()
	motion.clear()
	var all_clips: Dictionary = CLIPS.duplicate()
	all_clips.merge(MovementSystem.CLIPS)
	all_clips.merge(IdleTurnData.CLIPS)
	turn_yaw.clear()
	turn_variants.clear()
	for clip_name: String in all_clips.keys():
		var mirror_of: String = String(IdleTurnData.MIRRORS.get(clip_name, ""))   # a mirror image of another clip: its file is the source's file
		var file_stem: String = String(IdleTurnData.FILES.get(mirror_of if mirror_of != "" else clip_name, clip_name))   # the turn clips keep their Mixamo file names
		var animation: Animation = _load_clip(FOLDER + file_stem + ".fbx", skeleton_path_from_anim_root, clip_name, mirror_of != "")
		if animation == null:
			push_warning("AnimationCatalog: could not load clip '%s'." % clip_name)
			continue
		animation.loop_mode = Animation.LOOP_LINEAR if all_clips[clip_name] else Animation.LOOP_NONE
		library.add_animation(StringName(clip_name), animation)
	_apply_measured_foot_speeds()
	_trim_clips(library)
	_add_idle_turn_variants(library)
	_synchronise_locomotion(library)
	_add_getup_clips(library, skeleton_path_from_anim_root)
	print("AnimationCatalog: %d/%d clips loaded." % [library.get_animation_list().size(), all_clips.size()])
	return library


## Get-up clips (face up / face down), cut where the body stands and blended into the idle pose (see GetUpData).
static func _add_getup_clips(library: AnimationLibrary, skeleton_path: NodePath) -> void:
	var idle: Animation = library.get_animation(&"idle") if library.has_animation(&"idle") else null
	for pair in [[GetUpData.CLIP_UP, GetUpData.FILE_UP], [GetUpData.CLIP_DOWN, GetUpData.FILE_DOWN]]:
		var raw: Animation = _load_clip(String(pair[1]), skeleton_path, String(pair[0]))
		if raw == null:
			push_warning("AnimationCatalog: could not load get-up clip " + String(pair[1]))
			continue
		library.add_animation(pair[0], GetUpData.finish_clip(raw, idle, GetUpData.START_UP if pair[0] == GetUpData.CLIP_UP else GetUpData.START_DOWN))


static func _load_clip(path: String, skeleton_path: NodePath, clip_name: String, mirror: bool = false) -> Animation:
	var scene := ResourceTrace.load_res(path) as PackedScene
	if scene == null:
		return null
	var root: Node = scene.instantiate()
	var player: AnimationPlayer = _find_player(root)
	var result: Animation = null
	if player != null:
		for clip_value in player.get_animation_list():
			if String(clip_value).to_upper() == "RESET":
				continue
			result = player.get_animation(clip_value).duplicate(true) as Animation
			break
	if result != null and mirror:
		if not _mirror_animation(result, _find_skeleton(root)):   # BEFORE _normalise: the hips yaw is read from the mirrored clip
			result = null
	root.free()
	if result != null:
		_normalise(result, skeleton_path, clip_name)
	return result


static func _find_skeleton(node: Node) -> Skeleton3D:
	if node is Skeleton3D:
		return node as Skeleton3D
	for child in node.get_children():
		var found: Skeleton3D = _find_skeleton(child)
		if found != null:
			return found
	return null


static func _mirror_bone_name(nm: String) -> String:
	return nm.replace("Left", "\u0001").replace("Right", "Left").replace("\u0001", "Right")


## Turns a clip into its left <-> right mirror image (the character's own symmetry plane, taken from the rest pose of the two upper legs):
## every Left* track goes to the Right* bone and back, positions are reflected, rotations are reflected (axis mirrored, sense reversed).
## In place. Returns false when the skeleton cannot be used.
static func _mirror_animation(clip: Animation, sk: Skeleton3D) -> bool:
	if sk == null:
		push_warning("AnimationCatalog: mirrored clip failed (no skeleton in the clip file).")
		return false
	var il: int = -1
	var ir: int = -1
	for pre: String in ["mixamorig_", "mixamorig:", "mixamorig", ""]:
		il = sk.find_bone(pre + "LeftUpLeg")
		ir = sk.find_bone(pre + "RightUpLeg")
		if il >= 0 and ir >= 0:
			break
	if il < 0 or ir < 0:
		push_warning("AnimationCatalog: mirrored clip failed (no upper-leg bones).")
		return false
	var gl: Vector3 = sk.get_bone_global_rest(il).origin
	var gr: Vector3 = sk.get_bone_global_rest(ir).origin
	if gl.distance_to(gr) < 0.0001:
		return false
	var n: Vector3 = (gr - gl).normalized()   # normal of the symmetry plane (skeleton space)
	var c: float = n.dot((gl + gr) * 0.5)
	for i in clip.get_track_count():
		var type: int = clip.track_get_type(i)
		if type != Animation.TYPE_POSITION_3D and type != Animation.TYPE_ROTATION_3D and type != Animation.TYPE_SCALE_3D:
			continue
		var tp: String = String(clip.track_get_path(i))
		var colon: int = tp.rfind(":")
		if colon < 0:
			continue
		var bone: String = tp.substr(colon + 1)
		var mbn: String = _mirror_bone_name(bone)
		if mbn != bone and sk.find_bone(mbn) >= 0:
			clip.track_set_path(i, NodePath(tp.substr(0, colon + 1) + mbn))
		for k in clip.track_get_key_count(i):
			var v: Variant = clip.track_get_key_value(i, k)
			if type == Animation.TYPE_POSITION_3D:
				var pv: Vector3 = v
				clip.track_set_key_value(i, k, pv - 2.0 * n * (n.dot(pv) - c))
			elif type == Animation.TYPE_ROTATION_3D:
				var q: Quaternion = v
				var vv := Vector3(q.x, q.y, q.z)
				var nv: Vector3 = 2.0 * n * n.dot(vv) - vv
				clip.track_set_key_value(i, k, Quaternion(nv.x, nv.y, nv.z, q.w))
	return true


static func _find_player(node: Node) -> AnimationPlayer:
	if node is AnimationPlayer:
		return node as AnimationPlayer
	for child in node.get_children():
		var found: AnimationPlayer = _find_player(child)
		if found != null:
			return found
	return null


static func _normalise(animation: Animation, skeleton_path: NodePath, clip_name: String) -> void:
	for i in range(animation.get_track_count()):
		var type: int = animation.track_get_type(i)
		if type != Animation.TYPE_POSITION_3D and type != Animation.TYPE_ROTATION_3D and type != Animation.TYPE_SCALE_3D:
			continue
		var old_path: String = String(animation.track_get_path(i))
		var bone: String = old_path.get_slice(":", old_path.get_slice_count(":") - 1)
		animation.track_set_path(i, NodePath(String(skeleton_path) + ":" + bone))
		if IdleTurnData.CLIPS.has(clip_name) and bone.to_lower().ends_with("hips"):
			if type == Animation.TYPE_ROTATION_3D:
				_strip_turn_yaw(animation, i, clip_name)
			elif type == Animation.TYPE_POSITION_3D:
				_remove_linear_drift(animation, i)   # keeps the pelvis sway of the turn, removes only the net drift
			continue
		if type == Animation.TYPE_POSITION_3D and bone.to_lower().ends_with("hips"):
			_record_natural_speed(animation, i, clip_name)
			if clip_name == "roll":
				_record_roll_motion(animation, i)
			if clip_name.begins_with("getup"):
				GetUpData.record_motion(clip_name, animation)
			if clip_name == "climb_out":
				_record_climb_motion(animation, i)
				_flatten_climb_root(animation, i)
				continue
			if MOTION_CLIPS.has(clip_name):
				_record_motion(clip_name, animation, i)
			_remove_horizontal_root_motion(animation, i)


static func _remove_horizontal_root_motion(animation: Animation, track: int) -> void:
	var count: int = animation.track_get_key_count(track)
	if count < 2:
		return
	var first: Vector3 = animation.track_get_key_value(track, 0)
	var last: Vector3 = animation.track_get_key_value(track, count - 1)
	if Vector2(last.x - first.x, last.z - first.z).length() < ROOT_DRIFT_LIMIT:
		return # already in place
	for k in range(count):
		var value: Vector3 = animation.track_get_key_value(track, k)
		animation.track_set_key_value(track, k, Vector3(first.x, value.y, first.z))


static func _trim_clips(library: AnimationLibrary) -> void:
	for clip_name: String in TRIMMED_CLIPS.keys():
		if not library.has_animation(StringName(clip_name)):
			continue
		var range_s: Vector2 = TRIMMED_CLIPS[clip_name]
		var source: Animation = library.get_animation(StringName(clip_name))
		if range_s.y > source.length or range_s.y - range_s.x < 0.1:
			push_warning("AnimationCatalog: trim range of '%s' is outside the clip, left untouched." % clip_name)
			continue
		# _resample_cycle(source, start, span, new_length) with span == new_length is a plain cut.
		var trimmed: Animation = _resample_cycle(source, range_s.x, range_s.y - range_s.x, range_s.y - range_s.x)
		trimmed.loop_mode = Animation.LOOP_NONE
		library.remove_animation(StringName(clip_name))
		library.add_animation(StringName(clip_name), trimmed)
		if clip_name == "roll":
			_finalise_roll_motion(range_s.x, range_s.y)
		if motion.has(clip_name):
			_retime_motion(clip_name, range_s.x, range_s.y)
	if library.has_animation(&"roll") and roll_length <= 0.0:
		# the trim range was rejected above: use the whole clip
		_finalise_roll_motion(0.0, library.get_animation(&"roll").length)


static func _reset_roll_motion() -> void:
	roll_motion_times = PackedFloat32Array()
	roll_motion_dist = PackedFloat32Array()
	roll_length = 0.0
	roll_contact_time = 0.0
	roll_drop_times = PackedFloat32Array()
	roll_drop_vals = PackedFloat32Array()
	_roll_raw_y = PackedFloat32Array()
	_roll_raw_times = PackedFloat32Array()
	_roll_raw_dist = PackedFloat32Array()


## Remember how far the hips travel forward over time (before _remove_horizontal_root_motion flattens the track).
static func _record_roll_motion(animation: Animation, track: int) -> void:
	var count: int = animation.track_get_key_count(track)
	if count < 2:
		return
	var first: Vector3 = animation.track_get_key_value(track, 0)
	var last: Vector3 = animation.track_get_key_value(track, count - 1)
	var unit: float = 0.01 if first.y > 10.0 else 1.0 # FBX clips may be in centimetres
	var sign_z: float = 1.0 if last.z >= first.z else -1.0
	_roll_raw_times = PackedFloat32Array()
	_roll_raw_dist = PackedFloat32Array()
	_roll_raw_y = PackedFloat32Array()
	for k in range(count):
		var value: Vector3 = animation.track_get_key_value(track, k)
		_roll_raw_times.append(animation.track_get_key_time(track, k))
		_roll_raw_dist.append((value.z - first.z) * unit * sign_z)
		_roll_raw_y.append(value.y) # raw clip units: Player.gd multiplies by the skeleton's world scale


static func _raw_roll_distance_at(t: float) -> float:
	var count: int = _roll_raw_times.size()
	if count < 2:
		return 0.0
	if t <= _roll_raw_times[0]:
		return _roll_raw_dist[0]
	if t >= _roll_raw_times[count - 1]:
		return _roll_raw_dist[count - 1]
	var lo: int = 0
	var hi: int = count - 1
	while hi - lo > 1:
		var mid: int = (lo + hi) >> 1
		if _roll_raw_times[mid] <= t:
			lo = mid
		else:
			hi = mid
	var span: float = maxf(_roll_raw_times[hi] - _roll_raw_times[lo], 0.00001)
	return lerpf(_roll_raw_dist[lo], _roll_raw_dist[hi], (t - _roll_raw_times[lo]) / span)


static func _raw_roll_y_at(t: float) -> float:
	var count: int = _roll_raw_times.size()
	if count < 2 or _roll_raw_y.size() != count:
		return 0.0
	if t <= _roll_raw_times[0]:
		return _roll_raw_y[0]
	if t >= _roll_raw_times[count - 1]:
		return _roll_raw_y[count - 1]
	var lo: int = 0
	var hi: int = count - 1
	while hi - lo > 1:
		var mid: int = (lo + hi) >> 1
		if _roll_raw_times[mid] <= t:
			lo = mid
		else:
			hi = mid
	var span: float = maxf(_roll_raw_times[hi] - _roll_raw_times[lo], 0.00001)
	return lerpf(_roll_raw_y[lo], _roll_raw_y[hi], (t - _roll_raw_times[lo]) / span)


## Re-time the recorded travel to the trimmed clip: t = 0 is the start of the trimmed roll (ROLL_LEAD_IN before touchdown).
## The ground travel is measured from the TOUCHDOWN (0 before it): before touchdown the physics moves the body.
static func _finalise_roll_motion(start: float, end: float) -> void:
	if _roll_raw_times.size() < 2 or end - start < 0.1:
		return
	var length: float = end - start
	var samples: int = maxi(2, int(round(length * SYNC_FPS)))
	var contact_raw: float = clampf(ROLL_CONTACT_RAW, start, end - 0.05)
	var base: float = _raw_roll_distance_at(contact_raw)
	var base_y: float = _raw_roll_y_at(contact_raw)
	roll_contact_time = contact_raw - start
	roll_motion_times = PackedFloat32Array()
	roll_motion_dist = PackedFloat32Array()
	roll_drop_times = PackedFloat32Array()
	roll_drop_vals = PackedFloat32Array()
	for i in range(samples + 1):
		var t: float = length * float(i) / float(samples)
		roll_motion_times.append(t)
		roll_motion_dist.append(maxf(0.0, _raw_roll_distance_at(start + t) - base))
		if t <= roll_contact_time + 0.0001:
			roll_drop_times.append(t)
			roll_drop_vals.append(maxf(0.0, _raw_roll_y_at(start + t) - base_y))
	roll_length = length
	print("AnimationCatalog: roll clip %.2f s, travels %.2f m." % [roll_length, roll_motion_dist[samples]])


static func _apply_measured_foot_speeds() -> void:
	for clip_name: String in MEASURED_FOOT_SPEEDS.keys():
		if float(natural_speeds.get(clip_name, 0.0)) < IN_PLACE_SPEED_LIMIT:
			natural_speeds[clip_name] = float(MEASURED_FOOT_SPEEDS[clip_name])
	for clip_name: String in MovementSystem.FOOT_SPEEDS.keys():   # the extra clips of player/MovementSystem.gd
		if float(natural_speeds.get(clip_name, 0.0)) < IN_PLACE_SPEED_LIMIT:
			natural_speeds[clip_name] = float(MovementSystem.FOOT_SPEEDS[clip_name])


static func _record_natural_speed(animation: Animation, track: int, clip_name: String) -> void:
	var count: int = animation.track_get_key_count(track)
	if count < 2 or animation.length <= 0.01:
		return
	var first: Vector3 = animation.track_get_key_value(track, 0)
	var last: Vector3 = animation.track_get_key_value(track, count - 1)
	var unit: float = 0.01 if first.y > 10.0 else 1.0 # FBX clips may be in centimetres
	var distance: float = Vector2(last.x - first.x, last.z - first.z).length() * unit
	natural_speeds[clip_name] = distance / animation.length


# ---------------------------------------------------------------------------------------------
# Foot-cycle synchronisation
# walk / slow_run / fast_run come from different Mixamo takes: different lengths, and each starts on
# a different foot. Blended as they are, the legs drift in and out of phase (feet skate, steps stutter).
# Here every clip is (1) cut to exactly one step cycle, (2) rotated so the left-thigh swing peak sits at
# t = 0, and (3) resampled onto one shared length. After that a single playback speed keeps all three in
# phase at any blend position.
# ---------------------------------------------------------------------------------------------

static func _synchronise_locomotion(library: AnimationLibrary) -> void:
	sync_ready = false
	sync_length = 0.0
	cycle_lengths.clear()
	phase_markers.clear()
	_ref_axis = Vector3.ZERO

	var analysis: Dictionary = {}
	for clip_name: String in SYNC_CLIPS:
		if not library.has_animation(StringName(clip_name)):
			push_warning("AnimationCatalog: clip '%s' missing, locomotion cycles stay unsynchronised." % clip_name)
			return
		var animation: Animation = library.get_animation(StringName(clip_name))
		var track: int = _find_rotation_track(animation, PHASE_BONE)
		if track < 0:
			push_warning("AnimationCatalog: no '%s' rotation track in '%s', locomotion cycles stay unsynchronised." % [PHASE_BONE, clip_name])
			return
		var result: Dictionary = _analyse_cycle(animation, track)
		if result.is_empty():
			push_warning("AnimationCatalog: could not find a step cycle in '%s', locomotion cycles stay unsynchronised." % clip_name)
			return
		analysis[clip_name] = result

	sync_length = float(analysis[SYNC_REFERENCE_CLIP]["cycle_length"])
	for clip_name: String in SYNC_CLIPS:
		var info: Dictionary = analysis[clip_name]
		var source: Animation = library.get_animation(StringName(clip_name))
		var synced: Animation = _resample_cycle(source, float(info["marker"]), float(info["cycle_length"]), sync_length)
		synced.loop_mode = Animation.LOOP_LINEAR
		library.remove_animation(StringName(clip_name))
		library.add_animation(StringName(clip_name), synced)
		cycle_lengths[clip_name] = float(info["cycle_length"])
		phase_markers[clip_name] = float(info["marker"])
	sync_ready = true
	print("AnimationCatalog: locomotion cycles synchronised (shared cycle %.3f s)." % sync_length)


static func _find_rotation_track(animation: Animation, bone_suffix: String) -> int:
	for i in range(animation.get_track_count()):
		if animation.track_get_type(i) != Animation.TYPE_ROTATION_3D:
			continue
		if animation.track_get_key_count(i) == 0:
			continue
		if String(animation.track_get_path(i)).ends_with(bone_suffix):
			return i
	return -1


static func _quat_to_rotvec(q: Quaternion) -> Vector3:
	# Shortest-arc rotation vector (axis * angle).
	if q.w < 0.0:
		q = Quaternion(-q.x, -q.y, -q.z, -q.w)
	var s: float = sqrt(maxf(0.0, 1.0 - q.w * q.w))
	if s < 0.00001:
		return Vector3.ZERO
	return Vector3(q.x, q.y, q.z) / s * (2.0 * acos(clampf(q.w, -1.0, 1.0)))


## Returns {} on failure, else {"marker": seconds, "cycle_length": seconds, "cycles": int}.
static func _analyse_cycle(animation: Animation, track: int) -> Dictionary:
	var length: float = animation.length
	if length <= 0.1:
		return {}
	var pivot: Quaternion = animation.rotation_track_interpolate(track, 0.0)
	var pivot_inverse: Quaternion = pivot.inverse()
	var vectors: Array[Vector3] = []
	var mean := Vector3.ZERO
	for i in range(PHASE_SAMPLES):
		var q: Quaternion = animation.rotation_track_interpolate(track, length * float(i) / float(PHASE_SAMPLES))
		var v: Vector3 = _quat_to_rotvec(q * pivot_inverse)
		vectors.append(v)
		mean += v
	mean /= float(PHASE_SAMPLES)

	# Dominant swing axis = principal axis of the leg's rotation vectors (power iteration on the covariance).
	var cx := Vector3.ZERO
	var cy := Vector3.ZERO
	var cz := Vector3.ZERO
	for v: Vector3 in vectors:
		var d: Vector3 = v - mean
		cx += d * d.x
		cy += d * d.y
		cz += d * d.z
	var covariance := Basis(cx, cy, cz)
	var axis := Vector3(1.0, 0.7, 0.3).normalized()
	for _i in range(24):
		var next: Vector3 = covariance * axis
		if next.length() < 0.000001:
			return {}
		axis = next.normalized()
	if _ref_axis == Vector3.ZERO:
		_ref_axis = axis
	elif axis.dot(_ref_axis) < 0.0:
		axis = -axis

	var signal_values: Array[float] = []
	var amplitude: float = 0.0
	var peak_index: int = 0
	var peak_value: float = -INF
	for i in range(PHASE_SAMPLES):
		var value: float = (vectors[i] - mean).dot(axis)
		signal_values.append(value)
		amplitude = maxf(amplitude, absf(value))
		if value > peak_value:
			peak_value = value
			peak_index = i
	if amplitude < 0.05:
		return {} # the leg barely swings: not a locomotion cycle

	# Number of step cycles in the clip = rising crossings of the swing signal (with hysteresis).
	var high: float = amplitude * 0.25
	var armed: bool = signal_values[PHASE_SAMPLES - 1] < -high
	var cycles: int = 0
	for i in range(PHASE_SAMPLES):
		if signal_values[i] < -high:
			armed = true
		elif signal_values[i] > high and armed:
			cycles += 1
			armed = false
	cycles = maxi(cycles, 1)

	return {
		"marker": length * float(peak_index) / float(PHASE_SAMPLES),
		"cycle_length": length / float(cycles),
		"cycles": cycles,
	}


## Turn clips: reads the yaw of the hips (swing-twist about the up axis, the swing of these clips stays below 8 deg), stores it, and removes it from
## the hips so the clip turns on the spot without turning the body: the player's root is turned by code along the stored curve instead.
static func _strip_turn_yaw(animation: Animation, track: int, clip_name: String) -> void:
	var count: int = animation.track_get_key_count(track)
	if count < 2:
		return
	var times := PackedFloat32Array()
	var yaw := PackedFloat32Array()
	var prev: float = 0.0
	for k in count:
		var q: Quaternion = animation.track_get_key_value(track, k)
		if q.w < 0.0:
			q = Quaternion(-q.x, -q.y, -q.z, -q.w)
		var a: float = 2.0 * atan2(q.y, q.w)
		if k > 0:
			a = prev + angle_difference(prev, a)   # unwrap: the clip turns by more than a half circle in total only in the sum
		prev = a
		times.append(animation.track_get_key_time(track, k))
		yaw.append(a)
	var yaw0: float = yaw[0]
	for k in count:
		var q: Quaternion = animation.track_get_key_value(track, k)
		var rel: float = yaw[k] - yaw0
		animation.track_set_key_value(track, k, Quaternion(Vector3.UP, -rel) * q)
		yaw[k] = rel
	var dir: float = 1.0 if yaw[count - 1] >= 0.0 else -1.0
	turn_yaw[clip_name] = {"times": times, "yaw": yaw, "dir": dir}


static func _remove_linear_drift(animation: Animation, track: int) -> void:
	var count: int = animation.track_get_key_count(track)
	if count < 2:
		return
	var first: Vector3 = animation.track_get_key_value(track, 0)
	var last: Vector3 = animation.track_get_key_value(track, count - 1)
	var t0: float = animation.track_get_key_time(track, 0)
	var span: float = maxf(animation.track_get_key_time(track, count - 1) - t0, 0.001)
	for k in count:
		var v: Vector3 = animation.track_get_key_value(track, k)
		var u: float = (animation.track_get_key_time(track, k) - t0) / span
		animation.track_set_key_value(track, k, Vector3(v.x - (last.x - first.x) * u, v.y, v.z - (last.z - first.z) * u))


## How far (rad, always >= 0 in the clip's own turning direction) the turn clip of `side` ("left" / "right") has turned `t` seconds into the clip.
static func turn_progress(side: String, t: float) -> float:
	var tab: Dictionary = turn_yaw.get(IdleTurnData.base_clip(side), {})
	if tab.is_empty():
		return 0.0
	return maxf(_lerp_table(tab["times"], tab["yaw"], t) * float(tab["dir"]), 0.0)


## Cuts the short variants (see IdleTurnData) out of each whole turn clip and records where each one ends and how far it turns.
static func _add_idle_turn_variants(library: AnimationLibrary) -> void:
	for side: String in IdleTurnData.SIDES:
		var base: String = IdleTurnData.base_clip(side)
		if not library.has_animation(StringName(base)) or not turn_yaw.has(base):
			continue
		var source: Animation = library.get_animation(StringName(base))
		var total: float = turn_progress(side, source.length)
		if total < deg_to_rad(20.0):
			push_warning("AnimationCatalog: turn clip '%s' barely turns (%.1f deg), no variants made." % [base, rad_to_deg(total)])
			continue
		var list: Array = []
		for i in IdleTurnData.FRACTIONS.size():
			var t_end: float = clampf(_time_of_turn(side, total * IdleTurnData.FRACTIONS[i], source.length) + IdleTurnData.TAIL, 0.25, source.length - 0.1)
			var cut: Animation = _resample_cycle(source, 0.0, t_end, t_end)
			cut.loop_mode = Animation.LOOP_NONE
			var clip: String = IdleTurnData.variant_clip(side, i + 1)
			library.add_animation(StringName(clip), cut)
			list.append({"clip": clip, "end": t_end, "angle": turn_progress(side, t_end)})
		list.append({"clip": base, "end": source.length, "angle": total})
		turn_variants[side] = list


static func _time_of_turn(side: String, angle: float, length: float) -> float:
	var steps: int = 200
	var prev_t: float = 0.0
	var prev_a: float = 0.0
	for k in range(1, steps + 1):
		var t: float = length * float(k) / float(steps)
		var a: float = turn_progress(side, t)
		if a >= angle:
			return lerpf(prev_t, t, (angle - prev_a) / maxf(a - prev_a, 0.00001))
		prev_t = t
		prev_a = a
	return length


static func _resample_cycle(source: Animation, marker: float, cycle_length: float, new_length: float) -> Animation:
	var result: Animation = source.duplicate(true) as Animation
	var source_length: float = maxf(source.length, 0.001)
	var frames: int = maxi(2, int(round(new_length * SYNC_FPS)))
	for track in range(source.get_track_count()):
		var type: int = source.track_get_type(track)
		if type != Animation.TYPE_POSITION_3D and type != Animation.TYPE_ROTATION_3D and type != Animation.TYPE_SCALE_3D:
			continue
		if source.track_get_key_count(track) == 0:
			continue
		var values: Array = []
		for k in range(frames + 1):
			var u: float = float(k) / float(frames)
			var t: float = fposmod(marker + u * cycle_length, source_length)
			match type:
				Animation.TYPE_POSITION_3D:
					values.append(source.position_track_interpolate(track, t))
				Animation.TYPE_ROTATION_3D:
					values.append(source.rotation_track_interpolate(track, t))
				_:
					values.append(source.scale_track_interpolate(track, t))
		for key in range(result.track_get_key_count(track) - 1, -1, -1):
			result.track_remove_key(track, key)
		for k in range(frames + 1):
			var time: float = new_length * float(k) / float(frames)
			match type:
				Animation.TYPE_POSITION_3D:
					result.position_track_insert_key(track, time, values[k])
				Animation.TYPE_ROTATION_3D:
					result.rotation_track_insert_key(track, time, values[k])
				_:
					result.scale_track_insert_key(track, time, values[k])
	result.length = new_length
	return result
