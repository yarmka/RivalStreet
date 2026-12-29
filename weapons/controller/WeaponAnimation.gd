extends "res://weapons/controller/WeaponModels.gd"


# ───────────── مزامنة المشي/الجري والسنيك مع سرعة اللاعب ─────────────

func _snapshot() -> Dictionary:
	return {"sr": AnimationCatalog.sync_ready, "sl": AnimationCatalog.sync_length, "cl": AnimationCatalog.cycle_lengths.duplicate(),
			"pm": AnimationCatalog.phase_markers.duplicate(), "ns": AnimationCatalog.natural_speeds.duplicate(), "ra": AnimationCatalog._ref_axis}


func _restore(s: Dictionary) -> void:
	AnimationCatalog.sync_ready = s["sr"]
	AnimationCatalog.sync_length = s["sl"]
	AnimationCatalog.cycle_lengths = s["cl"].duplicate()
	AnimationCatalog.phase_markers = s["pm"].duplicate()
	AnimationCatalog.natural_speeds = s["ns"].duplicate()
	AnimationCatalog._ref_axis = s["ra"]


## يقيس سرعة القدم الحقيقية لكل مقطع بندقية، ويزامن دورة المشي/الجري مثل مقاطع اللعبة الأصلية.
func _prepare_loco() -> void:
	var skel := player.get("_target_skeleton") as Skeleton3D
	if skel == null or not _rifle.has("Walk_With_Rifle") or not _rifle.has("Rifle_Run"):
		return
	_norm_state = _snapshot()
	var tl := AnimationLibrary.new()
	for k in ["walk", "slow_run", "fast_run"]:
		var d := (_rifle["Walk_With_Rifle" if k == "walk" else "Rifle_Run"] as Animation).duplicate(true) as Animation
		d.loop_mode = Animation.LOOP_LINEAR
		tl.add_animation(k, d)
	var sw := _foot_speed(_rifle["Walk_With_Rifle"], skel)
	var sr := _foot_speed(_rifle["Rifle_Run"], skel)
	if sw > 0.0:
		AnimationCatalog.natural_speeds["walk"] = sw
	if sr > 0.0:
		AnimationCatalog.natural_speeds["slow_run"] = sr
		AnimationCatalog.natural_speeds["fast_run"] = sr
	if _rifle.has("Rifle_Crouch_Walk"):
		var sc := _foot_speed(_rifle["Rifle_Crouch_Walk"], skel)
		if sc > 0.0:
			AnimationCatalog.natural_speeds["sneak_walk"] = sc
	AnimationCatalog._synchronise_locomotion(tl)
	for k in ["walk", "slow_run", "fast_run"]:
		_rifle["@" + k] = tl.get_animation(k)
	_rifle_state = _snapshot()
	_restore(_norm_state)
	print("WeaponController: rifle foot speeds walk=%.2f run=%.2f" % [sw, sr])


func _apply_loco(on: bool) -> void:
	var st: Dictionary = _rifle_state if on else _norm_state
	if st.is_empty():
		return
	_restore(st)
	var w := float(player.call("_natural_speed", "walk", float(player.get("walk_speed"))))
	var r := float(player.call("_natural_speed", "slow_run", float(player.get("run_speed"))))
	var f := float(player.call("_natural_speed", "fast_run", float(player.get("sprint_speed"))))
	player.call("_compute_gait_time_scales", w, r, f)
	player.set("_crouch_ref_speed", float(player.call("_natural_speed", "sneak_walk", float(player.get("crouch_speed")))))


func _local_xf(anim: Animation, tr: Dictionary, skel: Skeleton3D, id: int, t: float) -> Transform3D:
	var rest := skel.get_bone_rest(id)
	var q := rest.basis.get_rotation_quaternion()
	var p := rest.origin
	var e = tr.get(skel.get_bone_name(id))
	if e != null:
		if e[0] >= 0:
			q = anim.rotation_track_interpolate(e[0], t)
		if e[1] >= 0:
			p = anim.position_track_interpolate(e[1], t)
	return Transform3D(Basis(q), p)


## متوسط سرعة القدم أثناء ارتكازها على الأرض (م/ث) — بالتحريك الأمامي (FK) لسلسلة الحوض → القدم.
func _foot_speed(anim: Animation, skel: Skeleton3D) -> float:
	var tr := {}
	for i in anim.get_track_count():
		var ty := anim.track_get_type(i)
		if ty != Animation.TYPE_ROTATION_3D and ty != Animation.TYPE_POSITION_3D:
			continue
		var path := String(anim.track_get_path(i))
		var bn := path.get_slice(":", path.get_slice_count(":") - 1)
		if not tr.has(bn):
			tr[bn] = [-1, -1]
		tr[bn][0 if ty == Animation.TYPE_ROTATION_3D else 1] = i
	var total := 0.0
	var cnt := 0
	var n := 48
	var dt := anim.length / float(n)
	for side in ["Left", "Right"]:
		var ids: Array[int] = []
		for b in ["Hips", side + "UpLeg", side + "Leg", side + "Foot"]:
			var id := -1
			for pf in WeaponArmIK.PREFIXES:
				id = skel.find_bone(pf + b)
				if id >= 0:
					break
			if id < 0:
				return 0.0
			ids.append(id)
		var pts: Array[Vector3] = []
		var ymin := INF
		var ymax := -INF
		for k in n + 1:
			var m := Transform3D.IDENTITY
			for id in ids:
				m = m * _local_xf(anim, tr, skel, id, dt * float(k))
			pts.append(m.origin)
			ymin = minf(ymin, m.origin.y)
			ymax = maxf(ymax, m.origin.y)
		var thr := ymin + 0.15 * (ymax - ymin)
		for k in n:
			if pts[k].y <= thr and pts[k + 1].y <= thr:
				total += Vector2(pts[k + 1].x - pts[k].x, pts[k + 1].z - pts[k].z).length() / maxf(dt, 0.001)
				cnt += 1
	if cnt == 0:
		return 0.0
	return total / float(cnt) * skel.global_transform.basis.get_scale().y


## يقصّ مقطع القفز بمدة طيران ثابتة، مركزها أعلى نقطة للحوض.
func _window(a: Animation, span: float) -> Animation:
	var apex := a.length * 0.5
	for i in a.get_track_count():
		if a.track_get_type(i) == Animation.TYPE_POSITION_3D and String(a.track_get_path(i)).to_lower().ends_with("hips"):
			var best := -INF
			for k in a.track_get_key_count(i):
				var v: Vector3 = a.track_get_key_value(i, k)
				if v.y > best:
					best = v.y
					apex = a.track_get_key_time(i, k)
			break
	span = minf(span, a.length)
	var start := clampf(apex - span * 0.5, 0.0, maxf(0.0, a.length - span))
	var w: Animation = AnimationCatalog._resample_cycle(a, start, span, span)
	w.loop_mode = Animation.LOOP_NONE
	return w


func _swap_idle(file: String) -> void:
	var ap := player.get("_anim_player") as AnimationPlayer
	if ap == null or not _rifle.has(file):
		return
	var lib := ap.get_animation_library(&"")
	if lib != null and lib.has_animation("idle"):
		if _ov != null and _rifle_on:
			_ov.fade_from_current(0.32)   # normal <-> aiming pose: blend from the pose on screen instead of cutting
		_copy_anim(_rifle[file], lib.get_animation("idle"))
		_copy_queue = _copy_queue.filter(func(e): return e[1] != lib.get_animation("idle"))   # a queued older copy of idle must not overwrite it
		_idle_file = file


## توقف بعد الجري + إطلاق النار + وضعية التصويب (فقط والسلاح مجهّز واللاعب على الأرض).
func _update_overlay(delta: float, show: bool) -> void:
	if _ov == null:
		return
	var sp := Vector2(player.velocity.x, player.velocity.z).length()
	var inp := bool(player.get("_has_move_input"))
	_fire_t += delta
	var ok := show and _rifle_on and (_is_puppet or player.is_on_floor())
	if _rifle_on:
		var want := "Rifle_Aiming_Idle" if _aiming else "Rifle_Idle"
		if want != _idle_file:
			_swap_idle(want)
	else:
		_idle_file = "Rifle_Idle"
	var crouch := bool(player.get("_is_crouched"))
	var crouch_changed := crouch != _prev_crouch
	_prev_crouch = crouch
	# kneel down / stand up: the whole body plays the transition clip, only while standing still
	if crouch_changed:
		var file := "Rifle_Stand_To_Kneel" if crouch else "Rifle_Kneel_To_Stand"
		if ok and not inp and sp < 0.4 and not _aiming and _rifle.has(file):
			_ov_kind = "kneel"
			_ov.upper_body_only = false
			_ov.set_clip(_rifle[file])
			_ov.t = 0.0
		elif _ov_kind == "kneel":
			_ov_kind = ""
			_ov.weight = 0.0
	if ok:
		if _prev_input and not inp and sp >= STOP_MIN_SPEED and not _aiming and _rifle.has("Rifle_Run_To_Stop"):   # the clip was removed: _rifle never has it, so no stop animation plays
			_ov_kind = "stop"
			_ov.upper_body_only = false
			_ov.set_clip(_rifle["Rifle_Run_To_Stop"])
			_ov.t = 0.0
		elif _ov_kind == "" and _aiming and _fire_t < 0.35 and sp < FIRE_ANIM_MAX_SPEED and _rifle.has("Firing_Rifle"):
			_ov_kind = "fire"
			_ov.upper_body_only = true # الإطلاق للجزء العلوي فقط: لا يحرّك الرجلين
			_ov.set_clip(_rifle["Firing_Rifle"])
			_ov.t = 0.0
	_prev_input = inp
	if _ov_kind == "":
		return
	var target := 0.0
	var done := false
	var clip_len := maxf(_ov.anim.length, 0.01)
	if _ov_kind == "kneel":
		_ov.t += delta * KNEEL_ANIM_SPEED
		# starting to walk / aim cancels it at once (fast fade), so the legs follow the real movement
		var keep := ok and not inp and not _aiming and _ov.t < clip_len - 0.2
		target = 1.0 if keep else 0.0
		done = _ov.t >= clip_len or (not keep and _ov.weight <= 0.01)
	elif _ov_kind == "stop":
		_ov.t += delta
		target = 1.0 if (ok and not inp and _ov.t < clip_len - 0.25) else 0.0
		done = _ov.t >= clip_len or (target == 0.0 and _ov.weight <= 0.01 and _ov.t > 0.2)
	else:
		_ov.t = fmod(_ov.t + delta, clip_len)
		target = FIRE_ANIM_WEIGHT * (1.0 - 0.5 * clampf((sp - 0.8) / 4.0, 0.0, 1.0)) if (ok and _fire_t < 0.35 and sp < FIRE_ANIM_MAX_SPEED) else 0.0
		done = target == 0.0 and _ov.weight <= 0.01
	_ov.weight = move_toward(_ov.weight, target, delta * (8.0 if target > _ov.weight else 5.0))
	if done:
		_ov_kind = ""
		_ov.weight = 0.0


func _copy_anim(src: Animation, dst: Animation) -> void:
	var loop := dst.loop_mode
	dst.clear()
	for i in src.get_track_count():
		src.copy_track(i, dst)
	dst.length = src.length
	dst.loop_mode = loop
