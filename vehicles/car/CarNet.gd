extends "res://vehicles/car/CarLookSync.gd"


## True while THIS device controls the car (boarding, seated, leaving, or the camera swing after leaving).
## Packets from other devices must never touch a car in this state (FIX section 1: they pinned the driven car to an old pose).
func _local_control() -> bool:
	return state != S.IDLE or _busy or _drive or _running or _cin != 0


## Somebody ELSE really sits in / boards / leaves this car (a parked copy that only glides to its final pose is not "driven").
func is_driven_remotely() -> bool:
	return _remote and _rem_state != int(S.IDLE)


## CarSystem calls this right after it put the car next to the player: every leftover of an older remote / crash state is dropped.
func mark_placed() -> void:
	_own_ms = Time.get_ticks_msec()
	_remote = false
	_rem_idle = false
	_rem_spd = 0.0
	_rem_state = 0
	_rem_buf.clear()
	_net_quiet()
	if _flooded or _flood_done or _flood_wet_t > 0.0:   # a car that was "drowned" (e.g. while waiting in the stash below the sea level) is a new car again
		_flooded = false
		_flood_done = false
		_flood_t = 0.0
		_flood_wet_t = 0.0
		_flood_rest_t = 0.0
		_in_water = false
		chassis.linear_velocity = Vector3.ZERO
		chassis.angular_velocity = Vector3.ZERO
		chassis.freeze = true
	if _blast_fly or _righting or _wrecked_t > 0.0:
		_blast_fly = false
		_righting = false
		_wrecked_t = 0.0
		chassis.linear_velocity = Vector3.ZERO
		chassis.angular_velocity = Vector3.ZERO
		chassis.freeze = true


func net_pack(force: bool = false) -> Array:
	if chassis == null or (_remote and not _local_control()):
		return []
	var active := state != S.IDLE
	if not active and _net_final <= 0 and not (force and _authority and visible):
		return []
	if not active and _net_final > 0:
		_net_final -= 1
	var vis := Transform3D.IDENTITY
	var clip := ""
	var t := 0.0
	var p := _player()
	if active and p != null and p._anim_player != null:
		vis = p.visual_root.global_transform
		clip = "enter_car" if (state == S.ENTERING or state == S.SEATED) else "exit_car"
		if state == S.SEATED:
			var an := p._anim_player.get_animation("enter_car")
			t = maxf(an.length - 0.02, 0.0) if an != null else 0.0
		else:
			t = p._anim_player.current_animation_position
	var spd := chassis.linear_velocity.dot(chassis.global_transform.basis.z) if _drive else 0.0
	if _look_cur.is_empty():
		apply_local_look()
	var gl: Array = _look_cur.get("glass", [false, 0.0, Color(0, 0, 0, 1)])
	return [str(get_path()), global_transform, _steer, spd, _door_f, _lights_on, _brake_on, int(state), vis, clip, t,
		_eng_started, _gas_v, _ws, _spin, _slide, _horn != null and _horn.playing, _net_crash_n, _net_crash_s, _last_ik,
		String(_look_cur.get("plate", "")), bool(gl[0]), float(gl[1]), gl[2], _look_sig,
		NetInterp.clock(), chassis.linear_velocity if _drive else Vector3.ZERO] + (_turret.call("net_state") if _turret != null else [])


## ← LanNet: someone called / put this car somewhere (reliable event): it appears for me at once, parked, even if nobody sat in it yet.
func net_place(_sender: int, xf: Transform3D) -> void:
	if chassis == null or _local_control() or _blast_fly:
		return
	_authority = false
	_rem_state = 0
	_remote = false
	_rem_idle = false
	_rem_buf.clear()
	_rem_tgt = xf
	visible = true
	global_transform = xf
	chassis.global_transform = xf
	chassis.linear_velocity = Vector3.ZERO
	chassis.angular_velocity = Vector3.ZERO
	_net_quiet()


func net_apply(sender: int, d: Array, av: CharacterPlayer) -> void:
	# لاعبين ضغطوا "اركب" بنفس اللحظة: الأقل رقماً (الهوست = 1) يبقى سائق، والثاني ينزل
	if d.size() >= 11 and (state != S.IDLE or _busy) and int(d[7]) != int(S.IDLE) and sender < multiplayer.get_unique_id():
		force_release()
	if d.size() < 11 or _local_control() or chassis == null or _blast_fly:
		return
	if not (d[1] is Transform3D) or not (d[1] as Transform3D).origin.is_finite() or (d[1] as Transform3D).basis.determinant() < 0.01:
		return
	var st := int(d[7])
	# I placed / parked this car a moment ago: an older "parked" heartbeat of the previous owner (still in flight) must not pull it back
	if st == int(S.IDLE) and _authority and Time.get_ticks_msec() - _own_ms < 2500:
		return
	var first := not _remote and not visible
	_remote = true
	_rem_state = st
	_authority = false   # somebody else controls it now: I must never re-broadcast an old pose of it
	visible = true
	_rem_age = 0.0
	_rem_tgt = d[1]
	var ts: float = float(d[25]) if d.size() >= 27 else -1.0
	var rv: Vector3 = d[26] if (d.size() >= 27 and d[26] is Vector3) else Vector3.ZERO
	if first:
		_rem_buf.clear()   # first sight of this car on this device: start from its real place (no slide from the stash)
	_rem_buf.push(ts if ts >= 0.0 else NetInterp.clock(), _rem_tgt, rv)
	_steer = float(d[2])
	_rem_spd = float(d[3])
	set_door(float(d[4]))
	_lights_on = bool(d[5])
	_refresh_head_lights()
	_brake_on = bool(d[6])
	_update_lamps()
	_rem_av = av
	if d.size() >= 25:   # شكل سيارة اللاعب اللي يقودها: توقيع فقط، والتفاصيل تنطلب مرة وحدة (انظر _net_look)
		_net_look(sender, int(d[24]))
	if d.size() >= 20:
		var eo := bool(d[11])
		if _eng != null:
			if eo and not _eng_started:
				_eng.start()
			elif not eo and _eng_started:
				_eng.stop()
		_eng_started = eo
		_gas_v = float(d[12])
		_ws = float(d[13])
		_spin = float(d[14])
		_slide = float(d[15])
		_rem_horn = bool(d[16])
		if _rem_crash_n >= 0 and int(d[17]) != _rem_crash_n and _crash != null:
			_crash.gain = _net_gain()
			_crash.play_hit(float(d[18]))
			_crash_sparks(float(d[18]))
		_rem_crash_n = int(d[17])
		_rem_ik = d[19]
	if _turret != null and d.size() >= 30 and not has_gunner():
		_turret.call("net_set", float(d[27]), float(d[28]), int(d[29]))
	_rem_pack = _rem_tgt
	_net_puppet(av, String(d[9]), float(d[10]), d[8], _rem_ik)
	if st == int(S.IDLE):
		_net_quiet()
		if not _rem_idle:
			_rem_idle = true
			_rem_idle_t = NetInterp.clock()
		_ever_driven = true
	else:
		_rem_idle = false


func _net_puppet(av: CharacterPlayer, clip: String, t: float, vis: Transform3D, ik: Array = []) -> void:
	if av == null or not is_instance_valid(av) or av._anim_player == null or av._anim_tree == null or av._target_skeleton == null:
		return
	if clip == "":
		if av.has_meta("car_clip"):
			av.remove_meta("car_clip")
			av._anim_player.stop()
			av._anim_tree.active = true
			av.visual_root.position = av.get_meta("car_vpos", Vector3.ZERO)
			# section 6: the body was glued to the car's drawn pose (pitch / roll of the car). Stand him upright again, keeping only his heading
			var vb: Basis = av.visual_root.global_basis
			av.visual_root.global_rotation = Vector3(0.0, atan2(vb.z.x, vb.z.z), 0.0)
			if _rmod != null and is_instance_valid(_rmod):
				_rmod.clear_targets()
				_rmod.take_snapshot()
				_rmod.blend_out = 1.0
		return
	if not _ensure_clip(av, CLIP_ENTER if clip == "enter_car" else CLIP_EXIT, clip):
		return
	if String(av.get_meta("car_clip", "")) != clip:
		if not av.has_meta("car_clip"):
			av.set_meta("car_vpos", av.visual_root.position)
		av.set_meta("car_clip", clip)
		av._anim_tree.active = false
		av._anim_player.play(clip)
		av._anim_player.pause()
	if ik.size() >= 5:   # same hand / foot placement as on the driver's device (handle, steering wheel, car floor)
		if _rmod == null or not is_instance_valid(_rmod) or _rmod.get_parent() != av._target_skeleton:
			_rmod = av._target_skeleton.get_node_or_null("CarPose") as CarPoseModifier
			if _rmod == null:
				_rmod = CarPoseModifier.new()
				_rmod.name = "CarPose"
				av._target_skeleton.add_child(_rmod)
		_apply_ik_mod(_rmod, {"L": float(ik[0]), "R": float(ik[1])}, float(ik[2]), float(ik[3]), float(ik[4]))
	av._anim_player.seek(t, true)
	if av.has_meta("tp"):
		av.global_position = av.get_meta("tp")
	av.visual_root.global_transform = vis
	_rem_vis = vis                   # (_net_tick keeps the body glued to the car: it moves it with the car's drawn pose)
	_rem_tp = av.global_position


func _net_tick(delta: float) -> void:
	if not _remote or chassis == null:
		return
	if _local_control():
		# safety net: this device controls the car, so a leftover "remote copy" flag must go (before: it kept dragging the driven car back to an old pose
		# and stopped it from sending, while the previous owner kept re-sending -> a car that could not move and could not be called)
		_remote = false
		_rem_idle = false
		_rem_spd = 0.0
		_rem_state = 0
		_rem_buf.clear()
		_net_puppet(_rem_av, "", 0.0, Transform3D.IDENTITY)
		_net_quiet()
		return
	_rem_age += delta
	if _rem_age > 1.5:   # the driver's packets stopped (he left the game): the car is free again
		_remote = false
		_rem_idle = false
		_rem_spd = 0.0
		_rem_state = 0
		_net_puppet(_rem_av, "", 0.0, Transform3D.IDENTITY)
		if _eng != null and _eng_started:
			_eng.stop()
		_eng_started = false
		_net_quiet()
		return
	var g := _net_gain()   # other players' cars are heard by distance (about 80 m)
	if _eng != null:
		_eng.gain = g
		if _exh != null:
			_exh.gain = g if bool(_prof["engine_sound"]) else 0.0
	if _tyre != null:
		_tyre.gain = g
		_tyre.update(delta, _fx.mark_level if _fx != null else 0.0, absf(_rem_spd))
	if _crash != null:
		_crash.gain = g
	if _horn != null:
		_horn.volume_db = 6.0 + linear_to_db(maxf(g, 0.0001))
	_update_horn(_rem_horn)
	var prev_pos := global_position
	if _rem_buf.has_data():
		global_transform = _rem_buf.sample()   # between two real packets, 0.1 s in the past: smooth, no rubber-band
	chassis.global_transform = global_transform
	chassis.set_meta("net_vel", (global_position - prev_pos) / maxf(delta, 0.0001))   # RivalStreet S6: a remote car is frozen, so traffic reads its real speed from here
	if _fx != null and _wheel_pts.size() >= 4:   # tyre smoke and skid marks, seen by everybody (after the car was placed: they start under the drawn tyres)
		var cps: Array = []
		var nrm: Array = []
		var skid: Array = []
		var oks: Array = []
		var drift := maxf(_spin, _slide)
		for i in 4:
			cps.append(tyre_ground_point(i, to_global(Vector3(_wheel_pts[i].x, 0.0, _wheel_pts[i].z)), Vector3.UP))
			nrm.append(Vector3.UP)
			skid.append(drift)
			oks.append(true)
		_fx.update(delta, cps, nrm, skid, oks, drift, global_transform.basis)
	if _rem_av != null and is_instance_valid(_rem_av) and _rem_av.has_meta("car_clip"):
		# the driver's body was measured at the packet's car pose: it moves with the DRAWN car (same 0.1 s delay), so he never floats ahead of it
		var dx: Transform3D = global_transform * _rem_pack.affine_inverse()
		_rem_av.visual_root.global_transform = dx * _rem_vis
		_rem_av.global_position = dx * _rem_tp
	if _rem_idle and (global_position.distance_to(_rem_tgt.origin) < 0.03 or NetInterp.clock() - _rem_idle_t > 0.7):
		_rem_idle = false   # arrived at the final pose: parked exactly where the driver left it, the car is free again
		_net_quiet()
		_remote = false
		global_transform = _rem_tgt
		chassis.global_transform = _rem_tgt
		_rem_spd = 0.0


func _net_gain() -> float:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return 1.0
	var k := clampf(1.0 - cam.global_position.distance_to(global_position) / 80.0, 0.0, 1.0)
	return k * k


## the remote driver stopped (or left the game): every sound / effect of this copy goes quiet
func _net_quiet() -> void:
	if chassis != null and chassis.has_meta("net_vel"):
		chassis.remove_meta("net_vel")
	_gas_v = 0.0
	_ws = 0.0
	_spin = 0.0
	_slide = 0.0
	_rem_horn = false
	if _horn != null:
		_horn.stop()
	if _tyre != null:
		_tyre.silence()
	if _fx != null:
		_fx.stop()
