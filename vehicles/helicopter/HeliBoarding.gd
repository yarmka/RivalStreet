extends "res://vehicles/helicopter/HeliBlades.gd"


# ───────────────────────────────────────────── boarding (get in / get out) ─────────────────────────────────────────────

func _player() -> CharacterPlayer:
	var p := get_tree().get_first_node_in_group("player") as CharacterPlayer
	return p if p != null and not p.is_puppet else null


func _tc() -> TouchControls:
	if _tc_node == null or not is_instance_valid(_tc_node):
		_tc_node = get_tree().get_first_node_in_group("touch_controls") as TouchControls
		if _tc_node != null and not _tc_node.button_pressed.is_connected(_on_hud_button):
			_tc_node.button_pressed.connect(_on_hud_button)
	return _tc_node


func _can_board(p: CharacterPlayer) -> bool:
	if _pilot != null or wrecked or not visible or chassis == null or p == null or p.is_dead() or p.is_down() or p.car_busy:
		return false
	if rotor_power > 0.08 or chassis.linear_velocity.length() > 2.0:
		return false
	var d := p.global_position - chassis.global_position
	return absf(d.y) < 3.0 and Vector2(d.x, d.z).length() < ENTER_DIST


func _can_leave() -> bool:
	return height_above_ground() < EXIT_MAX_AGL and speed_kmh() < EXIT_MAX_KMH


func _set_prompt(on: bool) -> void:
	var t := _tc()
	if on:
		if t != null:
			t.set_car_prompt(true, true)     # kept every frame (the cars share this button); true = it draws the helicopter icon
		_prompt_on = true
	elif _prompt_on:
		_prompt_on = false
		if t != null:
			t.set_car_prompt(false)


func _on_hud_button(id: String) -> void:
	var p := _player()
	if p == null:
		return
	match id:
		"c_enter":
			if _can_board(p):
				_enter(p)
		"h_exit":
			if _pilot != null and _can_leave():
				_exit(p, false)
		"h_lights":
			if _pilot != null:
				_light.visible = not _light.visible
		"video":
			if _pilot != null:
				_cam_idx = (_cam_idx + 1) % CAM_PRESETS.size()
				_cam_reset = false
				p.call("_show_camera_mode_name", String(CAM_PRESETS[_cam_idx]["name"]))


func _boarding(delta: float) -> void:
	if chassis == null or (exploded and _pilot == null):
		return
	var p := _player()
	if p == null:
		return
	var t := _tc()
	var f := Input.is_physical_key_pressed(KEY_F)
	var f_edge := f and not _f_prev
	_f_prev = f
	if _pilot == null:
		var can := _can_board(p)
		_set_prompt(can)
		if can and f_edge:
			_enter(p)
		return
	# ── seated ──
	if p.is_dead():
		_exit(p, true)
		return
	if f_edge and _can_leave():
		_exit(p, false)
		return
	var xf := global_transform
	var nose := Vector3(xf.basis.z.x, 0.0, xf.basis.z.z)
	nose = nose.normalized() if nose.length() > 0.01 else Vector3.FORWARD
	var cp: Dictionary = CAM_PRESETS[_cam_idx]
	# smooth height: the camera's anchor follows the helicopter's altitude with a short delay (climbs / drops glide instead of jerking)
	if _cam_reset or not _cam_ay_ok:
		_cam_ay = xf.origin.y
		_cam_ay_ok = true
	else:
		_cam_ay = clampf(lerpf(_cam_ay, xf.origin.y, 1.0 - exp(-5.0 * delta)), xf.origin.y - 2.5, xf.origin.y + 2.5)
	var cam_speed := chassis.linear_velocity.length()
	# cockpit view: the camera is nailed to the cabin (body-local point, so it moves / pitches / rolls with the helicopter and never leaves it);
	# the outside views keep the smoothed world-space anchor.
	var anchor_pos: Vector3 = Vector3(xf.origin.x, _cam_ay, xf.origin.z) + Vector3.UP * float(cp["up"]) + nose * float(cp["z"])
	if bool(cp["fp"]):
		anchor_pos = xf.origin + xf.basis.orthonormalized() * Vector3(0.0, float(cp["up"]), float(cp["z"]))
	p.drive_camera_rig({
		"anchor": anchor_pos,
		"heading": atan2(-nose.x, -nose.z), "vel_yaw": atan2(-nose.x, -nose.z), "speed": cam_speed, "slide": 0.0,
		"arm": float(cp["arm"]), "pitch": float(cp["pitch"]), "fov": float(cp["fov"]), "fp": bool(cp["fp"]),
		# camera work: the picture banks with the body, the rotor vibrates it (more with a damaged blade), streaks at speed
		"roll": clampf(-xf.basis.x.y * 0.55, -0.22, 0.22) * (0.6 if bool(cp["fp"]) else 1.0),
		"rumble": clampf(rotor_power, 0.0, 1.0) * 0.32 + clampf(1.0 - _lift_factor(), 0.0, 1.0) * 0.5,
		"lines": smoothstep(26.0, 52.0, cam_speed),
		"preset": _cam_idx,
		"exclude": chassis.get_rid(), "reset": _cam_reset, "free": _opt("cam_free"), "shoulder": float(cp.get("shoulder", 0.0))}, delta)   # free: looks anywhere, never snaps back
	_cam_reset = false
	if t != null:
		t.set_heli_stats(int(height_above_ground()) if height_above_ground() < 900.0 else int(altitude()), int(speed_kmh()))


## The touch stick + buttons become the controls (keys still work: W/A/S/D, Q/E, Space, C).
func _pilot_controls() -> void:
	if _pilot == null:
		return
	var t := _tc()
	if t == null:
		return
	var mv: Vector2 = t.move_vector
	set_controls(-mv.y, mv.x, 0.0, t.heli_held("h_up"), t.heli_held("h_down"))
	if _gun != null:
		_gun.firing = t.heli_held("h_fire") or Input.is_physical_key_pressed(KEY_X)


func _ensure_enter_clip(p: CharacterPlayer) -> bool:
	var ap: AnimationPlayer = p._anim_player
	if ap == null or p._target_skeleton == null:
		return false
	var lib := ap.get_animation_library(&"")
	if lib == null:
		return false
	if lib.has_animation(CLIP_KEY):
		return true
	var src := ResourceTrace.load_res(CLIP_ENTER) as Animation
	if src == null:
		push_warning("Helicopter: animation not found: " + CLIP_ENTER)
		return false
	var clip: Animation = src.duplicate(true)
	var sk_path := String(ap.get_parent().get_path_to(p._target_skeleton))
	for i in clip.get_track_count():
		var old := String(clip.track_get_path(i))
		clip.track_set_path(i, NodePath(sk_path + ":" + old.get_slice(":", old.get_slice_count(":") - 1)))
	clip.loop_mode = Animation.LOOP_NONE
	lib.add_animation(CLIP_KEY, clip)
	return true


func _hips_world(p: CharacterPlayer) -> Vector3:
	var sk: Skeleton3D = p._target_skeleton
	var bi := sk.find_bone("mixamorig_Hips")
	if bi < 0:
		bi = sk.find_bone("Hips")
	if bi < 0:
		return p.visual_root.global_position + Vector3.UP * 1.0
	return sk.global_transform * sk.get_bone_global_pose(bi).origin


func _enter(p: CharacterPlayer) -> void:
	if _enter_t >= 0.0 or p == null or p.is_dead() or p.is_down() or p.car_busy or piloted or wrecked or chassis == null or chassis.global_position.y < -100.0 or not chassis.global_position.is_finite():
		return   # glitch guard: already busy / piloted / wrecked / stashed far away: never carry the player there
	_set_prompt(false)
	p.car_begin()                              # frozen, no collision, weapon away (same as the cars)
	var t0 := _tc()
	if t0 != null:
		t0.set_car_mode(true, false)           # the walking controls vanish as soon as the boarding starts
		t0.set_heli_getout(true)
	if not _ensure_enter_clip(p):
		_finish_enter(p)                       # no clip: sit in at once
		return
	var ap: AnimationPlayer = p._anim_player
	var sk: Skeleton3D = p._target_skeleton
	var nose := Vector3(global_transform.basis.z.x, 0.0, global_transform.basis.z.z)
	nose = nose.normalized() if nose.length() > 0.01 else Vector3.FORWARD
	p.visual_root.global_rotation.y = atan2(nose.x, nose.z)   # sits facing the nose
	sk.reset_bone_poses()                      # the clip only moves 14 bones: the others must start from the rest pose, not from the last walking pose
	ap.play(CLIP_KEY)
	ap.pause()
	_enter_len = ap.get_animation(CLIP_KEY).length
	ap.seek(_enter_len - 0.02, true)           # where the hips end up at the end of the clip ...
	sk.force_update_all_bone_transforms()
	var hips_end := _hips_world(p)
	var seat_w := chassis.global_transform * SEAT_HIPS
	var end_world: Vector3 = p.visual_root.global_position + (seat_w - hips_end)   # ... must be the seat
	_enter_end_local = chassis.global_transform.affine_inverse() * end_world
	_enter_from = p.visual_root.global_position
	ap.seek(0.0, true)
	sk.force_update_all_bone_transforms()
	ap.play(CLIP_KEY)
	_enter_p = p
	_seat_scale = p.visual_root.scale
	_enter_t = 0.0
	var finish := func(_n: int) -> void:
		_enter_t = -1.0
		_enter_p = null
		_finish_enter(p)
	ActionGuard.watch(self, "heli_enter",
		func() -> bool: return _enter_t >= 0.0 and is_instance_valid(p),
		func() -> float: return _enter_t, 1.5, finish)


## Per rendered frame while the boarding clip plays: the body slides from where it stands into the seat (first sideways, then up).
func _enter_tick(delta: float) -> void:
	if _enter_t < 0.0:
		return
	var p := _enter_p
	if p == null or not is_instance_valid(p) or p.is_dead() or wrecked:
		_enter_t = -1.0
		if p != null and is_instance_valid(p) and p.car_busy:
			var t := _tc()
			if t != null:
				t.set_heli_getout(false)
				t.set_car_mode(false, false)
			p.car_end(p.global_position, p.visual_root.global_rotation.y)
			p.visual_root.visible = true
		_enter_p = null
		return
	_enter_t += delta
	var k := clampf(_enter_t / _enter_len, 0.0, 1.0)
	var end_w: Vector3 = chassis.global_transform * _enter_end_local
	var h := smoothstep(0.0, 0.7, k)
	var v := smoothstep(0.25, 1.0, k)
	var pos := Vector3(lerpf(_enter_from.x, end_w.x, h), lerpf(_enter_from.y, end_w.y, v), lerpf(_enter_from.z, end_w.z, h))
	p.visual_root.global_position = pos
	if _enter_t >= _enter_len:
		_enter_t = -1.0
		_enter_p = null
		_finish_enter(p)


func _finish_enter(p: CharacterPlayer) -> void:
	_seat_ok = false
	if p._anim_player != null and _enter_len > 0.0 and p._anim_player.has_animation(CLIP_KEY):
		p._anim_player.play(CLIP_KEY)           # the clip's last frame = sitting: kept, so the body stays seated and visible
		p._anim_player.seek(_enter_len - 0.02, true)
		p._anim_player.pause()
		p._target_skeleton.force_update_all_bone_transforms()
		_seat_xf = Transform3D(Basis.IDENTITY, _enter_end_local)
		_seat_ok = true
	else:
		if p._anim_player != null:
			p._anim_player.stop()
		p.visual_root.visible = false
	_pilot = p
	_pilot_rids.clear()
	_pilot_bodies.clear()
	for n in p.find_children("*", "CollisionObject3D", true, false):
		_pilot_rids.append((n as CollisionObject3D).get_rid())
		if n is PhysicsBody3D:
			_pilot_bodies.append(n as PhysicsBody3D)
			chassis.add_collision_exception_with(n)
			(n as PhysicsBody3D).add_collision_exception_with(chassis)
	chassis.add_collision_exception_with(p)
	if p._ragdoll != null:
		p._ragdoll.set_vehicle_mode(true)       # the idle ragdoll bones sit inside the cabin and blocked the helicopter
	p.collision_shape.set_deferred("disabled", true)   # the real body has no collision at all while flying
	set_piloted(true)
	_cam_reset = true
	_cam_ay_ok = false
	_cam_idx = 0


func _exit(p: CharacterPlayer, dead: bool) -> void:
	_seat_ok = false
	var t := _tc()
	if t != null:
		t.set_heli_getout(false)
		t.set_car_mode(false, false)
	_light.visible = false
	set_piloted(false)                         # the engine stops, the rotor spins down
	_pilot = null
	if chassis != null:
		chassis.remove_collision_exception_with(p)
		for b in _pilot_bodies:
			if is_instance_valid(b):
				chassis.remove_collision_exception_with(b)
				b.remove_collision_exception_with(chassis)
	_pilot_rids.clear()
	_pilot_bodies.clear()
	if p._ragdoll != null:
		p._ragdoll.set_vehicle_mode(false)
	if not dead:
		p.collision_shape.disabled = false
	if dead:
		p.car_end(chassis.global_position + Vector3.UP * 0.2, 0.0)
		p.visual_root.visible = true
		return
	var spot := _exit_spot()
	var yaw := atan2(spot.x - chassis.global_position.x, spot.z - chassis.global_position.z)
	p.car_end(spot, yaw)
	p.visual_root.visible = true


## Ground beside the helicopter (left, right, behind), clear of the body and the rotor.
func _exit_spot() -> Vector3:
	var space := get_world_3d().direct_space_state
	var bas := chassis.global_transform.basis.orthonormalized()
	var base := chassis.global_position
	for off in [Vector3(-3.4, 0, 0.5), Vector3(3.4, 0, 0.5), Vector3(0, 0, -6.5), Vector3(-4.6, 0, 3.0), Vector3(4.6, 0, 3.0)]:
		var w: Vector3 = base + bas * off
		var q := PhysicsRayQueryParameters3D.create(w + Vector3.UP * 3.0, w + Vector3.DOWN * 4.0, 1)
		q.exclude = [chassis.get_rid()]
		var h := space.intersect_ray(q)
		if h.is_empty():
			continue
		var gp: Vector3 = h["position"]
		if absf(gp.y - base.y) > 1.8 or float((h["normal"] as Vector3).y) < 0.7:
			continue
		# nothing solid at head height there
		var bq := PhysicsRayQueryParameters3D.create(base + Vector3.UP * 1.2, gp + Vector3.UP * 1.2, 1)
		bq.exclude = [chassis.get_rid()]
		if space.intersect_ray(bq).is_empty():
			return gp
	return base + bas * Vector3(-3.4, 0.0, 0.5)
