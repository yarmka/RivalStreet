extends "res://vehicles/car/CarGunner.gd"


func _my_peer() -> int:
	return multiplayer.get_unique_id() if multiplayer != null and multiplayer.has_multiplayer_peer() else 1


## the passenger seat this player could take right now (-1 = none): he stands at its door, the car is parked / slow and healthy
func _pass_free(p: CharacterPlayer) -> int:
	if seats == null or pass_local >= 0 or _pass_busy or _pass_run or _pcin != 0 or gunner_local or state != S.IDLE or _busy or _running or _cin != 0:
		return -1
	if not visible or _burnt or _blast_fly or _wrecked_t > 0.0 or p.car_busy or p.is_dead():
		return -1
	if (absf(_rem_spd) if _remote else _speed()) > SeatsScript.BOARD_MAX_SPEED:
		return -1
	var l := to_local(p.global_position)
	if absf(l.y) > 2.0:
		return -1
	var i: int = seats.nearest_free_passenger(l, handle_pos)
	return i


## door handle of seat i, car-local (the driver's handle mirrored to the seat's side and moved back for the rear row)
func _pass_hp(i: int) -> Vector3:
	return Vector3(absf(handle_pos.x) * float(seats.sides[i]), handle_pos.y, handle_pos.z + seats.dzs[i] * SIZE_MULT)


func _mirror_name(nm: String) -> String:
	return nm.replace("Left", "\u0001").replace("Right", "Left").replace("\u0001", "Right")


## Builds key + "_m": the clip `key` mirrored left <-> right (the character's own sagittal plane), once per player. Everything the driver code reads
## from the clip (hand / hips / foot positions) then simply works for the other side.
func _ensure_clip_m(p: CharacterPlayer, path: String, key: String) -> bool:
	var km := key + "_m"
	var ap: AnimationPlayer = p._anim_player
	if ap == null or p._target_skeleton == null:
		return false
	var lib := ap.get_animation_library(&"")
	if lib == null:
		return false
	if lib.has_animation(km):
		return true
	if not _ensure_clip(p, path, key):
		return false
	var sk: Skeleton3D = p._target_skeleton
	var il := sk.find_bone("mixamorig_LeftUpLeg")
	var ir := sk.find_bone("mixamorig_RightUpLeg")
	for pre in ["mixamorig:", "mixamorig", ""]:
		if il >= 0 and ir >= 0:
			break
		il = sk.find_bone(pre + "LeftUpLeg")
		ir = sk.find_bone(pre + "RightUpLeg")
	if il < 0 or ir < 0:
		push_warning("Car: mirrored clip failed (no leg bones)")
		return false
	var gl := sk.get_bone_global_rest(il).origin
	var gr := sk.get_bone_global_rest(ir).origin
	if gl.distance_to(gr) < 0.0001:
		return false
	var n := (gr - gl).normalized()                 # normal of the character's symmetry plane (skeleton space)
	var c := n.dot((gl + gr) * 0.5)                 # where the plane sits along n
	var worst := 0.0
	for b in sk.get_bone_count():
		var nm := sk.get_bone_name(b)
		if nm.find("Left") >= 0:
			var mb := sk.find_bone(_mirror_name(nm))
			if mb >= 0:
				var a := sk.get_bone_global_rest(b).origin
				var ra := a - 2.0 * n * (n.dot(a) - c)
				worst = maxf(worst, ra.distance_to(sk.get_bone_global_rest(mb).origin))
	if worst > 0.2 * gl.distance_to(gr):
		push_warning("Car: the skeleton rest pose is not left/right symmetric (%.4f), the mirrored passenger clip may look wrong" % worst)
	var clip: Animation = lib.get_animation(key).duplicate(true)
	for i in clip.get_track_count():
		var tp := String(clip.track_get_path(i))
		var colon := tp.rfind(":")
		if colon < 0:
			continue
		var bone := tp.substr(colon + 1)
		var mbn := _mirror_name(bone)
		if sk.find_bone(mbn) < 0:
			continue
		clip.track_set_path(i, NodePath(tp.substr(0, colon + 1) + mbn))
		var tt := clip.track_get_type(i)
		for k in clip.track_get_key_count(i):
			var v: Variant = clip.track_get_key_value(i, k)
			if tt == Animation.TYPE_POSITION_3D:
				var pv: Vector3 = v
				v = pv - 2.0 * n * (n.dot(pv) - c)
			elif tt == Animation.TYPE_ROTATION_3D:
				var q: Quaternion = v
				var vv := Vector3(q.x, q.y, q.z)
				var nv := 2.0 * n * n.dot(vv) - vv   # a rotation seen in a mirror: axis reflected, sense reversed
				v = Quaternion(nv.x, nv.y, nv.z, q.w)
			clip.track_set_key_value(i, k, v)
	clip.loop_mode = Animation.LOOP_NONE
	lib.add_animation(km, clip)
	return true


func _pass_clip_ready(p: CharacterPlayer, path: String, key: String, s: int) -> bool:
	var ok: bool = _ensure_clip(p, path, key) if s > 0 else _ensure_clip_m(p, path, key)
	return ok and _attach_modifier(p)


func _pass_enter(p: CharacterPlayer, i: int) -> void:
	if p.is_dead() or p.is_down():
		return
	var s: int = seats.sides[i]
	if not _pass_clip_ready(p, CLIP_ENTER, "enter_car", s):
		return
	if not seats.claim(i, _my_peer()):
		return
	_pass_busy = true
	_set_prompt(false)
	# no black fade and no cinematic camera: the player's own camera follows him to the door (same as the driver's door)
	pass_local = i
	_pass_side = s
	_pass_dz = seats.dzs[i] * SIZE_MULT
	_pass_clip = "enter_car" if s > 0 else "enter_car_m"
	_pass_door = _pass_use_door(i)
	_clip = _pass_clip
	_pass_reset = true
	_ground_lift = 0.0
	_last_corr = Vector3.ZERO
	p.car_begin()
	_pilot_phys(p, true)
	_ui(true, false)
	var t := _tc()
	if t != null:
		t.car_passenger = true
		t.refresh_car_buttons()
	_vpos0 = p.visual_root.position
	_base_y = p.global_position.y
	var ap: AnimationPlayer = p._anim_player
	ap.speed_scale = 1.0
	ap.play(_pass_clip)
	ap.pause()
	_seek(p, 0.0)
	_foot_rel = _lowest_foot(p).y - p.visual_root.global_position.y
	# 1) stand at the seat's door facing the car, 2) the near hand (L on the driver's side, R on the other) on the handle at GRAB_TIME
	var hp := _pass_hp(i)
	p.global_position = to_global(Vector3(hp.x + 1.1 * float(s), 0.0, hp.z))
	p.global_position.y = _base_y
	var face := -global_transform.basis.x * float(s)
	face.y = 0.0
	p.visual_root.global_rotate(Vector3.UP, _heading(p).signed_angle_to(face.normalized(), Vector3.UP))
	_seek(p, GRAB_TIME)
	var hand := _mod.bone_world(p._target_skeleton, "LeftHand" if s > 0 else "RightHand")
	var d := to_global(hp) - hand
	d.y = 0.0
	p.global_position += d
	# 3) where the hips end up at the end vs the seat: the difference is blended in after the grab
	var clip_len := ap.get_animation(_pass_clip).length
	_seek(p, clip_len - 0.02)
	_c_end = to_global(seats.hips_local(i, seat_hips)) - _hips(p)
	_seek(p, 0.0)
	_vis0 = p.visual_root.global_transform
	_pass_phase = 1
	_pass_run = true
	_guard_pass(p)
	var t0 := 0.0 if _pass_door else ENTER_SKIP_T   # no door: the clip starts after the hand has let go of the handle, he just walks in
	_cam_ignore_car(p, true)
	ap.play(_pass_clip)
	if t0 > 0.0:
		ap.seek(t0, true)
	_pass_busy = false


## نفس حارس السائق لكن للراكب.
func _guard_pass(p: CharacterPlayer) -> void:
	var ap: AnimationPlayer = p._anim_player
	var clip := _pass_clip
	var seen := [0.0]
	var busy := func() -> bool: return _pass_run and (_pass_phase == 1 or _pass_phase == 3) and is_instance_valid(p)
	var progress := func() -> float:
		if ap.current_animation != clip:
			return -1.0
		seen[0] = ap.current_animation_position
		return seen[0]
	var fix := func(n: int) -> void:
		if n >= 3:
			_pass_force_out()
			return
		ap.active = true
		ap.speed_scale = 1.0
		ap.play(clip)
		ap.seek(float(seen[0]) if n == 1 else ap.get_animation(clip).length - 0.02, true)
	ActionGuard.watch(self, "car_pass", busy, progress, 1.5, fix)


## Leaving: plays the exit clip. forced = immediate (dead / car burnt / map change / seat lost), no animation.
func pass_leave(forced: bool = false) -> void:
	if pass_local < 0:
		return
	if forced:
		_pass_force_out()
	elif _pass_phase == 2 and not _pass_busy:
		_pass_exit_begin()


func _pass_exit_begin() -> void:
	var p := _player()
	var i := pass_local
	if p == null or i < 0:
		return
	var s: int = seats.sides[i]
	if not _pass_clip_ready(p, CLIP_EXIT, "exit_car", s):
		_pass_force_out()
		return
	_pass_busy = true
	_pass_phase = 3
	_pass_side = s
	_pass_dz = seats.dzs[i] * SIZE_MULT
	_pass_clip = "exit_car" if s > 0 else "exit_car_m"
	_clip = _pass_clip
	_pass_door = _pass_use_door(i)
	var gy := _ground_at(p, to_global(seats.exit_local(i, handle_pos)), global_position.y + 2.0)
	_base_y = gy if not is_nan(gy) else global_position.y
	_ground_lift = 0.0
	_last_corr = Vector3.ZERO
	var ap: AnimationPlayer = p._anim_player
	ap.speed_scale = 1.0
	ap.play(_pass_clip)
	ap.pause()
	_seek(p, 0.0)
	var fwd := global_transform.basis.z
	fwd.y = 0.0
	p.visual_root.global_rotate(Vector3.UP, _heading(p).signed_angle_to(fwd.normalized(), Vector3.UP))
	_seek(p, 0.0)
	var seat_w := to_global(seats.hips_local(i, seat_hips))
	var dd := seat_w - _hips(p)
	p.visual_root.global_position += Vector3(dd.x, 0.0, dd.z)
	_seek(p, 0.0)
	_c0y = seat_w.y - _hips(p).y
	_vis0 = p.visual_root.global_transform
	_sample_exit_grabs(p, _pass_hp(i), s, _pass_dz)
	_seek(p, ap.get_animation(_pass_clip).length - 0.02)
	_foot_rel = _lowest_foot(p).y - p.visual_root.global_position.y
	_seek(p, 0.0)
	_exit_t0 = 0.0
	_exit_t1 = 1e9
	if not _pass_door:   # no door: skip the part where the hand opens it and the part where it pulls it shut
		_exit_t0 = _xo_t + 0.65
		_exit_t1 = maxf(maxf(_xc_t - 0.5, _exit_t0 + 0.8), 2.9)
	_cam_ignore_car(p, true)
	_pcin_start(3, 0.8, _cam_state(p))   # short glide from the passenger camera to the player's own camera (no side view, no fade)
	_pass_run = true
	_guard_pass(p)
	ap.play(_pass_clip)
	if _exit_t0 > 0.0:
		ap.seek(_exit_t0, true)
	_pass_busy = false


func _pass_force_out() -> void:
	var _pfp := _player()
	if _pfp != null:
		_cam_ignore_car(_pfp, false)
	var i := pass_local
	pass_local = -1
	_pass_phase = 0
	_pass_run = false
	_pass_busy = false
	seats.release(i, _my_peer())
	var lan_p := get_tree().get_first_node_in_group("lan_net")
	if lan_p != null:
		lan_p.call("send_passenger", self, i, false)
	var t := _tc()
	if t != null:
		t.car_passenger = false
		t.release_all()
		_ui(false, false)
		t.refresh_car_buttons()
	if _mod != null and is_instance_valid(_mod):
		_mod.clear_targets()
	if _pass_door and _sdoor_f(i) > 0.0:
		_set_pdoor(0.0, i)
	if _fade != null:
		_fade.color.a = 0.0
		_fade.visible = false
	var p := _player()
	if p == null:
		_pcin = 0
		return
	p._anim_player.speed_scale = 1.0
	p.visual_root.visible = true
	_pilot_phys(p, false)
	var f := global_transform.basis.z
	var side: int = seats.sides[i]
	var out: Vector3 = to_global(seats.exit_local(i, handle_pos))
	var yaw := atan2(f.x, f.z) + (-PI * 0.5 * float(side))   # looks away from the car
	p.car_end(out, yaw)
	_pass_cin_end(p, true)


func _pass_next_cam() -> void:
	_cam_idx = (_cam_idx + 1) % CAM_PRESETS.size()
	_pass_reset = true
	var p := _player()
	if p != null:
		p.call("_show_camera_mode_name", String(CAM_PRESETS[_cam_idx]["name"]))


## Finds the door node of every passenger seat (front passenger + the rear doors) and remembers its closed pose and hinge (front edge, like the driver's door).
## The MATV glb has Rear_Door_L / Rear_Door_R nodes; the Audi's rear doors are cut out of its meshes by CarDamage.prepare (they ran before this).
func _setup_seat_doors() -> void:
	_sdoors.clear()
	for i in range(1, seats.count()):
		if not seats.is_passenger_seat(i):
			continue
		var s: int = seats.sides[i]
		var node: Node3D = null
		if seats.dzs[i] == 0.0:
			if s < 0:
				node = _model.find_child("Passenger_Door", true, false) as Node3D
				if node == null:
					node = _model.find_child("DoorRF", true, false) as Node3D
		else:
			node = _model.find_child("Rear_Door_L" if s > 0 else "Rear_Door_R", true, false) as Node3D
		if node == null:
			continue
		var box := _aabb_of(node)
		var hx: float = lerpf(box.position.x, box.end.x, 0.6) if s > 0 else lerpf(box.end.x, box.position.x, 0.6)
		_sdoors[i] = {"n": node, "rest": node.transform, "par": _rel(node.get_parent() as Node3D), "hinge": Vector3(hx, 0.0, box.end.z), "f": 0.0, "was": 0.0, "part": String(node.name)}


func _sdoor_f(i: int) -> float:
	return float((_sdoors[i] as Dictionary)["f"]) if _sdoors.has(i) else 0.0


## the swing of seat i's door (f 0..1): about its front-edge hinge, outwards (the sign follows the side of the seat, like _door_rot_s)
func _sdoor_rot(f: float, i: int) -> Transform3D:
	if not _sdoors.has(i):
		return Transform3D.IDENTITY
	var hg: Vector3 = (_sdoors[i] as Dictionary)["hinge"]
	var s: int = seats.sides[i]
	return Transform3D(Basis.IDENTITY, hg) * Transform3D(Basis(Vector3.UP, deg_to_rad(-DOOR_OPEN_DEG) * f * float(s)), Vector3.ZERO) * Transform3D(Basis.IDENTITY, -hg)


func _sdoor_gone(i: int) -> bool:
	return _dmg != null and is_instance_valid(_dmg) and _dmg.is_part_gone(String((_sdoors[i] as Dictionary)["part"]))


## moves the door of seat i (on every device that sees it) and plays its sounds
func _set_pdoor(f: float, i: int) -> void:
	if not _sdoors.has(i):
		return
	var d: Dictionary = _sdoors[i]
	var ff: float = clampf(f, 0.0, 1.0)
	d["f"] = ff
	var nd: Variant = d["n"]
	if is_instance_valid(nd) and not _sdoor_gone(i):
		var par: Transform3D = d["par"]
		(nd as Node3D).transform = par.affine_inverse() * _sdoor_rot(ff, i) * par * (d["rest"] as Transform3D)
		var hw := to_global(_sdoor_rot(ff, i) * _pass_hp(i))
		var was: float = float(d["was"])
		if ff > 0.04 and was <= 0.04:
			GameSfx.play_at(self, "car_door_open", hw, _door_db(), 1.0, maxf(_door_db(), 0.0))
		elif ff < 0.04 and was >= 0.04:
			GameSfx.play_at(self, "car_door_close", hw, _door_db(), 1.0, maxf(_door_db(), 0.0))
	d["was"] = ff


## the door is used when the seat has one and it is not broken off
func _pass_use_door(i: int) -> bool:
	if not _sdoors.has(i):
		return false
	if not is_instance_valid((_sdoors[i] as Dictionary)["n"]):
		return false
	return not _sdoor_gone(i)


## hands on the thighs (arm IK, loose fingers) or on the door handle (hw), feet on the car floor. Used for the local passenger and for the copies on other devices.
func _pass_ik_mod(mod: CarPoseModifier, i: int, lap: float, leg: float, corr_y: float, hw: Dictionary) -> void:
	var hl: Vector3 = seats.hips_local(i, seat_hips)
	var hwo := to_global(_sdoor_rot(_sdoor_f(i), i) * _pass_hp(i))
	var off := Vector3(0.0, -corr_y + (p_foot_y - ANIM_ANKLE_Y), 0.0)
	for s in ["L", "R"]:
		var sg := 1.0 if s == "L" else -1.0   # the character looks along the car's +Z: his left hand is on the car's +X side
		var h := float(hw.get(s, 0.0))
		mod.arm_w[s] = maxf(h, lap)
		mod.arm_curl[s] = 1.0 if h > lap else 0.35
		mod.arm_target[s] = hwo if h > lap else to_global(hl + Vector3(0.10 * sg, 0.05, 0.26) * SIZE_MULT)
		mod.leg_w[s] = leg
		mod.leg_offset[s] = off


func _pass_apply_ik(lap: float, leg: float, corr_y: float, hw: Dictionary = {}) -> void:
	if _mod == null or not is_instance_valid(_mod) or pass_local < 0:
		return
	_pass_ikv = [lap, leg, corr_y, float(hw.get("L", 0.0)), float(hw.get("R", 0.0))]
	_pass_ik_mod(_mod, pass_local, lap, leg, corr_y, hw)


func _pass_pack() -> Array:
	var p := _player()
	var t := 0.0
	if p != null and _pass_run and p._anim_player != null:
		t = p._anim_player.current_animation_position
	var vl := _pseat_local
	if p != null and _pass_phase != 2:
		vl = global_transform.affine_inverse() * p.visual_root.global_transform
	return [_pass_phase, t, vl, _pass_ikv[0], _pass_ikv[1], _pass_ikv[2], _pass_ikv[3], _pass_ikv[4], _sdoor_f(pass_local)]


func _pass_seq_tick(p: CharacterPlayer) -> void:
	var ap: AnimationPlayer = p._anim_player
	var dt := get_process_delta_time()
	var entering := _pass_phase == 1
	if (entering or _pass_phase == 3) and _pcin == 0:
		_cam_face_door(p, dt, float(_pass_side))
	var t := ap.current_animation_position if ap.is_playing() else ap.get_animation(_pass_clip).length
	var corr := Vector3.ZERO
	var lap := 0.0
	var leg := 0.0
	if entering:
		corr = Vector3(_c_end.x, 0.0, _c_end.z) * _ss(ENTER_SKIP_T, 3.4, t) + Vector3(0.0, _c_end.y, 0.0) * _ss(2.3, 3.3, t)
		lap = _ss(4.3, 4.9, t)
		leg = _ss(2.3, 3.0, t)
	else:
		corr = Vector3(0.0, _c0y * (1.0 - _ss(1.4, 2.8, t)), 0.0)
		lap = 1.0 - _ss(0.3, 0.9, t)
		leg = 1.0 - _ss(2.2, 3.2, t)
	var hw := {"L": 0.0, "R": 0.0}
	if _pass_door:   # the door follows the clip, the near hand holds the handle while it swings (same timing as the driver's door)
		var open_w: float
		var close_w: float
		if entering:
			open_w = _ss(GRAB_TIME, ENTER_SKIP_T, t)
			close_w = _ss(3.6, 4.5, t)
			hw["R"] = _ss(0.55, 0.85, t) * (1.0 - _ss(ENTER_SKIP_T - 0.05, ENTER_SKIP_T + 0.15, t))
		else:
			open_w = _ss(_xo_t - 0.05, _xo_t + 0.6, t)
			close_w = _ss(_xc_t, _xc_t + 0.9, t)
			hw[_xo_hand] = maxf(float(hw[_xo_hand]), _ss(_xo_t - 0.35, _xo_t - 0.05, t) * (1.0 - _ss(_xo_t + 0.6, _xo_t + 0.9, t)))
			hw[_xc_hand] = maxf(float(hw[_xc_hand]), _ss(_xc_t - 0.35, _xc_t - 0.05, t) * (1.0 - _ss(_xc_t + 0.9, _xc_t + 1.2, t)))
		_set_pdoor(clampf(open_w - close_w, 0.0, 1.0), pass_local)
	_ground_step(p, (not entering) and leg < 0.05, dt)
	corr.y += _ground_lift
	_pass_apply_ik(lap, leg, corr.y, hw)
	var h := _hips(p)
	p.global_position = Vector3(h.x, _base_y, h.z)
	p.visual_root.global_transform = Transform3D(_vis0.basis, _vis0.origin + corr)
	_last_corr = corr
	var done := not ap.is_playing()
	if not entering and t >= _exit_t1 and ap.is_playing():
		ap.pause()
		done = true
	if not done:
		return
	_pass_run = false
	ap.speed_scale = 1.0
	if entering:
		_pass_phase = 2
		_pcin_start(4, 0.8, _cam_state(p))   # the player camera glides into the passenger camera
		_c_hold = corr
		_pseat_local = global_transform.affine_inverse() * Transform3D(_vis0.basis, _vis0.origin + corr)
		_pass_send = 0.0
	else:
		_pass_finish_exit(p)


func _pass_finish_exit(p: CharacterPlayer) -> void:
	var i := pass_local
	var f := _heading(p)
	var h := _hips(p)
	_mod.take_snapshot()
	_mod.clear_targets()
	_mod.blend_out = 1.0
	_ground_lift = 0.0
	if _pass_door:
		_set_pdoor(0.0, i)
	var lan_o := get_tree().get_first_node_in_group("lan_net")
	if lan_o != null:
		lan_o.call("send_passenger", self, i, false)
	seats.release(i, _my_peer())
	pass_local = -1
	_pass_phase = 0
	var t := _tc()
	if t != null:
		t.car_passenger = false
		t.release_all()
		_ui(false, false)
		t.refresh_car_buttons()
	var lp := to_local(Vector3(h.x, _base_y, h.z))
	if absf(lp.x) < 1.3 * SIZE_MULT and absf(lp.z) < 2.6 * SIZE_MULT:   # the hull is solid: step out to the seat's side
		lp.x = 1.35 * SIZE_MULT * float(_pass_side)
	var out := to_global(Vector3(lp.x, 0.0, lp.z))
	out.y = _base_y
	_pilot_phys(p, false)
	var vis_before := p.visual_root.global_position
	p.car_end(out, atan2(f.x, f.z))
	var vis_off := vis_before - p.visual_root.global_position
	vis_off.y = 0.0
	if vis_off.length() > 0.02 and vis_off.length() < 1.5:
		var vis_local := p.visual_root.position
		p.visual_root.global_position += vis_off
		var vtw := p.visual_root.create_tween()
		vtw.tween_property(p.visual_root, "position", vis_local, 0.3).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	_cam_ignore_car(p, false)
	if _pcin == 0:
		_pass_cin_end(p, true)


func _pass_tick(delta: float) -> void:
	if pass_local < 0:
		return
	var p := _player()
	if p == null or p.is_dead() or _burnt or _blast_fly or _wrecked_t > 0.0 or not visible:
		pass_leave(true)
		return
	_pass_send -= delta
	if _pass_send <= 0.0 and _pass_phase != 0:
		_pass_send = 0.2 if _pass_phase == 2 else 0.05
		var lan_s := get_tree().get_first_node_in_group("lan_net")
		if lan_s != null:
			lan_s.call("send_passenger", self, pass_local, true, _pass_pack())
	if _pass_phase == 1 or _pass_phase == 3:
		if _pass_run:
			_pass_seq_tick(p)
		return
	if _pass_phase != 2:
		return
	# seated: hands on the thighs, feet on the floor, no torso lean / knee bend from the walking layer
	_pass_apply_ik(1.0, 1.0, _c_hold.y)
	p._lean_forward = 0.0
	p._lean_forward_vel = 0.0
	p._lean_roll = 0.0
	p._squat = 0.0
	p._squat_vel = 0.0
	if p._head_look != null:
		p._head_look.lean_forward = 0.0
		p._head_look.lean_roll = 0.0
		p._head_look.squat = 0.0
	p.global_position = to_global(seats.hips_local(pass_local, seat_hips))   # the camera and the body ride with the car
	p.visual_root.global_transform = global_transform * _body_delta() * _pseat_local         # AFTER the player node was moved (VisualRoot is its child)
	var f := global_transform.basis.z
	var hd := atan2(-f.x, -f.z)
	var cp: Dictionary = CAM_PRESETS[_cam_idx]
	var cfp := bool(cp["fp"])
	var anchor_l: Vector3 = _cam_anchor(cp)
	if cfp:   # first person: from the passenger's own seat (mirrored / moved back like the seat)
		anchor_l = Vector3(absf(anchor_l.x) * float(seats.sides[pass_local]), anchor_l.y, anchor_l.z + seats.dzs[pass_local] * SIZE_MULT)
	if not _pass_reset:
		p._camera_yaw = wrapf(p._camera_yaw + angle_difference(_tg_prev_hd, hd), -PI, PI)   # free look: the camera turns WITH the car but keeps the angle you gave it
	_tg_prev_hd = hd
	var spd := absf(_rem_spd) if _remote else _speed()
	if _pcin == 0:   # (while the boarding camera owns the view the passenger camera waits)
		p.drive_camera_rig({"anchor": global_transform * anchor_l, "heading": hd, "vel_yaw": hd, "speed": spd, "slide": 0.0,
			"arm": float(cp["arm"]), "pitch": float(cp["pitch"]), "fov": float(cp["fov"]), "fp": cfp, "exclude": collision_rid,
			"reset": _pass_reset, "keep_look": true, "basis": global_transform.basis if (cfp and _turret == null) else null}, delta)
		_pass_reset = false
	var t := _tc()
	if t != null:
		t.set_car_speed(int(spd * 3.6 * SPEED_SHOW))
		if _dmg != null and is_instance_valid(_dmg):
			t.set_car_health(_dmg.hp, _dmg.max_hp)


# ── passenger camera (same cinematic as the driver's, on the seat's side) ──

func _pass_side_pose() -> Dictionary:
	var fs := float(_pass_side)
	var d := -global_transform.basis.x * 0.85 * fs - global_transform.basis.z * 0.5
	d.y = 0.0
	d = d.normalized()
	return {"anchor": global_transform * (Vector3(0.25 * fs, 1.0, -0.1) * SIZE_MULT + Vector3(0.0, p_cam_dh, _pass_dz)), "yaw": atan2(-d.x, -d.z), "pitch": -0.13, "arm": 6.2, "fov": 60.0, "fp": false}


func _pass_seat_cam() -> Dictionary:
	var cp: Dictionary = CAM_PRESETS[_cam_idx]
	var f := global_transform.basis.z
	var al: Vector3 = _cam_anchor(cp)
	if bool(cp["fp"]) and pass_local >= 0:
		al = Vector3(absf(al.x) * float(seats.sides[pass_local]), al.y, al.z + _pass_dz)
	return {"anchor": global_transform * al, "yaw": atan2(-f.x, -f.z), "pitch": float(cp["pitch"]), "arm": float(cp["arm"]), "fov": float(cp["fov"]), "fp": bool(cp["fp"])}


func _pcin_start(mode: int, dur: float, from: Dictionary) -> void:
	_pcin = mode
	_pcin_t = 0.0
	_pcin_dur = maxf(dur, 0.5)
	_pcin_from = from
	_pcin_last = from


func _pass_cin_end(p: CharacterPlayer, release: bool) -> void:
	_pcin = 0
	if _pcin_lock and p != null and is_instance_valid(p):
		p.set_lock(&"pass_cin", false)
	_pcin_lock = false
	if release and p != null and is_instance_valid(p) and p._dc_active:
		p._drive_cam_stamp = -1000
		p._drive_cam_release()
		if _cam_ign:   # the release put the close camera back: while he is still leaving the car it stays pulled back
			p._first_person = false
			p._target_spring_length = maxf(p._cam_distance, BOARD_CAM_ARM)
			p.spring_arm.spring_length = p._target_spring_length
			for rid in [chassis.get_rid(), collision_rid]:
				if (rid as RID).is_valid():
					p.spring_arm.add_excluded_object(rid)


func _pass_cinema(p: CharacterPlayer, delta: float) -> void:
	if p.is_dead():
		_pass_cin_end(p, true)
		return
	_pcin_t += delta
	var u := clampf(_pcin_t / _pcin_dur, 0.0, 1.0)
	var pose: Dictionary
	match _pcin:
		1:   # boarding: swing out to the side view, stay with the character, then settle into the passenger camera
			var side := _pass_side_pose()
			var sd := side.duplicate()
			sd["yaw"] = float(side["yaw"]) + 0.12 * u * float(_pass_side)
			if u < 0.35:
				pose = _mix(_pcin_from, side, smoothstep(0.0, 1.0, u / 0.35))
			elif u < 0.62:
				pose = sd
			else:
				pose = _mix(sd, _pass_seat_cam(), smoothstep(0.0, 1.0, (u - 0.62) / 0.38))
			if u >= 1.0 and _pass_phase == 2:
				_pass_cin_end(p, false)
				_pass_reset = true
				return
		4:   # seated: the player camera glides into the passenger camera
			pose = _mix(_pcin_from, _pass_seat_cam(), smoothstep(0.0, 1.0, u))
			if u >= 1.0 and _pass_phase == 2:
				_cam_ignore_car(p, false)
				_pass_cin_end(p, false)
				_pass_reset = true
				return
		2:   # leaving: from the seat camera out to the side view
			var side2 := _pass_side_pose()
			side2["yaw"] = float(side2["yaw"]) + 0.12 * u * float(_pass_side)
			pose = _mix(_pcin_from, side2, smoothstep(0.0, 1.0, minf(u / 0.30, 1.0)))
		_:   # 3: back behind the player
			pose = _mix(_pcin_from, _door_view_pose(p, float(_pass_side)), smoothstep(0.0, 1.0, u))
	_pcin_last = pose
	p.drive_camera_rig({"anchor": pose["anchor"], "heading": pose["yaw"], "vel_yaw": pose["yaw"], "speed": 0.0, "slide": 0.0, "arm": pose["arm"],
		"pitch": pose["pitch"], "fov": pose["fov"], "fp": pose["fp"], "exclude": collision_rid, "reset": true}, delta)
	if _pcin == 3:
		p.spring_arm.position.x = lerpf(0.0, p._cam_shoulder, u)
		if u >= 1.0:
			_pass_cin_end(p, true)
