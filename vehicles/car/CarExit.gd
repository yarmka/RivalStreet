extends "res://vehicles/car/CarCamera.gd"

const WaterQExit = preload("res://world/WaterQuery.gd")


func _hold_seated(p: CharacterPlayer) -> void:
	# animation finished: the last pose stays, the hands stay on the wheel, the body stays in the seat
	_apply_ik(p, _c_hold, {}, 1.0, 1.0)
	# seated: no torso lean / knee bend from the walking layer (it was pushing the driver forward when the car accelerated)
	p._lean_forward = 0.0
	p._lean_forward_vel = 0.0
	p._lean_roll = 0.0
	p._squat = 0.0
	p._squat_vel = 0.0
	if p._head_look != null:
		p._head_look.lean_forward = 0.0
		p._head_look.lean_roll = 0.0
		p._head_look.squat = 0.0
	p.global_position = global_position                               # the camera follows the car
	p.visual_root.global_transform = global_transform * _body_delta() * _seat_local   # the body rides with the car (and leans with its springs). AFTER the player node was moved (VisualRoot is its child): before, it was set first and then dragged by the move = a 0.4 m pop sideways when he sat down, and the driver sat one frame of car travel ahead of the seat at speed
	if _cin == 0:   # (while the cinematic camera owns the view, see _cinema, the driving camera waits)
		var f := global_transform.basis.z
		var cp: Dictionary = CAM_PRESETS[_cam_idx]
		var vel := chassis.linear_velocity
		var vy := atan2(-vel.x, -vel.z) if vel.length() > 3.0 and vel.dot(f) > 0.0 else atan2(-f.x, -f.z)
		var hd := atan2(-f.x, -f.z)
		var keep := car_id in ARMORED_IDS   # armored truck: the camera is free (it follows the car, stays where you look)
		if keep and not _cam_reset:
			p._camera_yaw = wrapf(p._camera_yaw + angle_difference(_tg_prev_hd, hd), -PI, PI)   # the camera turns WITH the car but keeps the angle you gave it
		_tg_prev_hd = hd
		var cspd := _speed()
		var cfp := bool(cp["fp"])
		var yaw_rate := chassis.angular_velocity.y   # + = turning left (same sign as the camera yaw / the steering)
		var anchor: Vector3 = global_transform * _cam_anchor(cp)
		if _turret != null:
			_turret.call("set_view_hidden", cfp)
			if cfp:   # armored truck: the "inside" view is the gun view
				anchor = _turret.call("view_anchor", p._camera_yaw)
		p.drive_camera_rig({
			"anchor": anchor,
			"heading": atan2(-f.x, -f.z), "vel_yaw": vy, "speed": cspd, "slide": _slide,
			"arm": float(cp["arm"]), "pitch": float(cp["pitch"]), "fov": float(cp["fov"]), "fp": cfp,
			"exclude": collision_rid, "reset": _cam_reset, "keep_look": keep, "basis": global_transform.basis if (cfp and _turret == null) else null,
			# camera work: bank into the turn / slide, swing into the turn before the car does, vibrate and streak at speed, look back
			"roll": clampf(yaw_rate * 0.022 + _slide * _steer * 0.05, -0.075, 0.075) * clampf(cspd / 14.0, 0.0, 1.0) * (0.45 if cfp else 1.0),
			"lead": _steer * 0.24 * smoothstep(3.0, 20.0, cspd) * (0.0 if cfp else 1.0),
			"rumble": smoothstep(24.0, 50.0, cspd),
			"lines": smoothstep(30.0, 52.0, cspd),
			"preset": _cam_idx,
			"look_back": _held("c_back") or Input.is_key_pressed(KEY_B)}, get_process_delta_time())
		_cam_reset = false
	var t := _tc()
	if t != null:
		t.set_car_speed(int(_speed() * 3.6 * SPEED_SHOW))
		if _dmg != null and is_instance_valid(_dmg):
			t.set_car_health(_dmg.hp, _dmg.max_hp)   # the health ring in the car settings
	_update_horn(_held("c_horn"))


func _finish_exit(p: CharacterPlayer) -> void:
	var f := _heading(p)
	var h := _hips(p)
	_mod.take_snapshot()
	_mod.clear_targets()
	_mod.blend_out = 1.0
	if _door_f > 0.0 and _door_f <= DOOR_LATCH_F:   # the hand pushed it (almost) shut: it latches. Otherwise it STAYS as it is (open).
		set_door(0.0)
		_door_sfx(0.0)
	_ground_lift = 0.0
	_gate_phase = 0
	_ui(false, false)
	_eng_started = false
	state = S.IDLE
	_busy = false
	_net_final = 4
	_own_ms = Time.get_ticks_msec()   # parked by me: stale heartbeats of an older owner are ignored for a moment
	var lp := to_local(Vector3(h.x, _base_y, h.z))
	if absf(lp.x) < 1.3 * SIZE_MULT and absf(lp.z) < 2.6 * SIZE_MULT:   # the hull is solid: step out to the driver's side
		lp.x = 1.35 * SIZE_MULT
	var out := to_global(Vector3(lp.x, 0.0, lp.z))
	out.y = _base_y
	_pilot_phys(p, false)
	var vis_before := p.visual_root.global_position
	p.car_end(out, atan2(f.x, f.z))
	# car_end puts the player on `out` (pushed clear of the hull) and resets the model offset: the drawn body would jump by that difference in one frame.
	# Keep the body where it was drawn and let it slide to its place (0.3 s).
	var vis_off := vis_before - p.visual_root.global_position
	vis_off.y = 0.0
	if vis_off.length() > 0.02 and vis_off.length() < 1.5:
		var vis_local := p.visual_root.position
		p.visual_root.global_position += vis_off
		var vtw := p.visual_root.create_tween()
		vtw.tween_property(p.visual_root, "position", vis_local, 0.3).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	_cam_ignore_car(p, false)
	if _cin == 0:   # the glide to the player camera (started with the exit) is already over: just make sure the player camera is in charge
		_cin_end(p, true)


func _abort(p: CharacterPlayer) -> void:
	_cam_ignore_car(p, false)
	_cin_end(p, true)
	_set_prompt(false)
	_stop_driving()
	_ui(false, false)
	_running = false
	_busy = false
	if p != null and p._anim_player != null:
		p._anim_player.speed_scale = 1.0
	_ground_lift = 0.0
	_gate_phase = 0   # (interrupted: the door stays exactly where it is, it does not shut by itself)
	if _mod != null:
		_mod.clear_targets()
	var side := to_global(Vector3(handle_pos.x + 1.0, 0.0, handle_pos.z))
	state = S.IDLE
	_net_final = 4
	_pilot_phys(p, false)
	p.car_end(side, p.visual_root.global_rotation.y)
	_fade.color.a = 0.0
	_fade.visible = false


## Map change: whoever is in / entering / leaving this car is put out at once (no animation) so the car and the player
## never travel to the next map together. Called by CarSystem.stash_all() before the world is swapped.
func force_release() -> void:
	gunner_leave()
	pass_leave(true)
	if state == S.IDLE and not _busy and not _running:
		return
	var p := _player()
	if p != null and is_instance_valid(p):
		_abort(p)
	else:
		_stop_driving()
		_running = false
		_busy = false
		state = S.IDLE
		_net_final = 4


# ───────────── bail out: falling out of a MOVING car ─────────────
# Timed frame by frame (20 fps) from the reference clip:
#   0.00-0.10  the door starts to swing, the hands leave the wheel, the HUD switches to walking buttons
#   0.10-0.35  the body swivels on the seat towards the door, legs first (door about half open at 0.2, fully open at ~0.45)
#   0.35-0.55  the body slides over the sill, shoulders and head lean out
#   0.55       limp: the ragdoll takes over with the car's speed, both arms thrown out to the sides
#   0.55-1.2   the body trails behind the car, legs in the air, then tumbles / rolls on the road (impacts hurt, blood)
const BAIL_TOTAL_T := 0.55          # s: from the button to the moment he goes limp
const BAIL_DOOR_T := 0.45           # s: the door swings fully open
const BAIL_SWIVEL_DEG := 78.0       # the body turns on the seat to face the door
const BAIL_ROLL_DEG := 24.0         # head and shoulders lean out of the door
const BAIL_SLIDE_M := 0.55          # m: the body slides over the sill (before SIZE_MULT)
const BAIL_COAST_S := 5.0           # s: the empty car keeps rolling (see CarDriving._parked_forces)
const BAIL_KEEP_CAR_S := 1.6        # s: the falling body does not touch the car (it would be dragged / flicked by the moving hull)


func _bail_out(p: CharacterPlayer, calm: bool = false) -> void:
	if _bailing or state != S.SEATED or p == null or not is_instance_valid(p) or not _attach_modifier(p):
		return
	_bailing = true
	var side := 1.0 if handle_pos.x >= 0.0 else -1.0
	var no_door := _door_gone()
	var door0 := _door_f
	var v0 := chassis.linear_velocity
	var w0 := chassis.angular_velocity
	# the car is driverless from the first frame, but it KEEPS its speed (_stop_driving() freezes it and zeroes the speed)
	_stop_driving()
	chassis.freeze = false
	chassis.linear_velocity = v0
	chassis.angular_velocity = w0
	_pk_still = 0.0
	_coast_t = BAIL_COAST_S
	state = S.IDLE
	_net_final = 4
	_own_ms = Time.get_ticks_msec()
	var t := 0.0
	while t < BAIL_TOTAL_T:
		await get_tree().process_frame
		if not is_instance_valid(p) or p.is_dead():
			_bail_cleanup(p)
			return
		t = minf(t + get_process_delta_time(), BAIL_TOTAL_T)
		_hold_seated(p)   # camera, HUD and the seat pose exactly as while driving; the pose below is added on top
		if not no_door:
			var k := clampf(t / BAIL_DOOR_T, 0.0, 1.0)
			set_door(lerpf(door0, 1.0, 1.0 - pow(1.0 - k, 3.0)))   # fast start, soft end
			_door_sfx(_door_f)
			_door_was = _door_f
		_apply_ik(p, _c_hold, {}, 1.0 - smoothstep(0.0, 0.2, t), 1.0 - smoothstep(0.25, 0.5, t))   # hands leave the wheel, then the feet leave the pedals
		var base := global_transform * _seat_local
		var pivot := to_global(seat_hips)
		var fwd := global_transform.basis.z.normalized()
		var up := global_transform.basis.y.normalized()
		var yaw := deg_to_rad(BAIL_SWIVEL_DEG) * side * smoothstep(0.08, 0.5, t)
		var roll := deg_to_rad(BAIL_ROLL_DEG) * smoothstep(0.3, 0.55, t)
		var rot := Basis(fwd, -side * roll) * Basis(up, yaw)
		var slide := global_transform.basis.x.normalized() * side * BAIL_SLIDE_M * SIZE_MULT * smoothstep(0.2, 0.55, t)
		var sink := up * (-0.06 * smoothstep(0.35, 0.55, t))
		p.visual_root.global_transform = Transform3D(rot * base.basis, pivot + rot * (base.origin - pivot) + slide + sink)
	await _bail_launch(p, side, v0, calm)


## He goes limp: control comes back (without standing up), the ragdoll starts from the leaned pose with the car's speed.
func _bail_launch(p: CharacterPlayer, side: float, v: Vector3, calm: bool = false) -> void:
	var out := global_transform.basis.x * side
	out.y = 0.0
	out = out.normalized() if out.length() > 0.01 else Vector3.RIGHT
	var hips := _hips(p)
	_mod.clear_targets()
	_mod.blend_out = 0.0
	_ground_lift = 0.0
	_gate_phase = 0
	_ui(false, false)
	_eng_started = false
	var arm_before: float = p.spring_arm.spring_length   # the driving camera's distance: kept, so the hand-over eases instead of snapping closer / back
	_pilot_phys(p, false)   # (enables the capsule again, _begin_knock below switches it off)
	p.car_eject(hips)
	_cin_end(p, true)       # the driving camera hands over to the player camera
	var launch := v * 0.75 + out * 3.6 + Vector3.UP * 1.0
	if calm:   # in the water: he just goes limp and drifts, no flying / tumbling
		launch = out * 0.4   # (the ragdoll limits it to its MAX_LIN_SPEED)
	p._fall_knock = not calm    # ground hits hurt and he stays down while he still tumbles (not in the water)
	p._bail_soft = true     # ...but a plain slide only scratches him (see PlayerHealth._tick_fall_impacts)
	if calm:
		p._begin_knock(launch, Vector3.ZERO, 2.0)
	else:
		p._begin_knock(launch, out * 70.0 + Vector3.UP * 20.0, clampf(2.5 + v.length() * 0.06, 3.0, 5.5))
	p.spring_arm.spring_length = arm_before   # (the release below the camera code set it to the walking distance at once)
	var rg: RagdollController = p._ragdoll
	if calm and rg != null and not rg.bones.is_empty():
		# water: heavy drag + weak gravity on every bone, so the limp body drifts and sinks slowly instead of flailing
		var wb: Array = rg.bones.duplicate()
		for b in wb:
			var pb := b as PhysicalBone3D
			if pb != null:
				pb.linear_damp = 4.0
				pb.angular_damp = 5.0
				pb.gravity_scale = 0.2
		get_tree().create_timer(3.0).timeout.connect(_bail_water_restore.bind(wb))
	if not calm and rg != null and rg.simulator != null:
		# both arms thrown out to the sides (frames 0.6 - 0.8 of the reference), then they flail by themselves
		for nm in ["PB_LeftArm", "PB_RightArm"]:
			var ab := rg.simulator.get_node_or_null(nm) as PhysicalBone3D
			if ab == null:
				continue
			var d := ab.global_position - rg.hips_position()
			d.y = 0.0
			d = d.normalized() if d.length() > 0.01 else out
			ab.apply_central_impulse(d * ab.mass * 2.4 + Vector3.UP * ab.mass * 0.6)
		# the falling body ignores the car's hull for a moment
		var bones: Array = rg.bones.duplicate()
		for b in bones:
			if is_instance_valid(b):
				chassis.add_collision_exception_with(b)
				(b as PhysicsBody3D).add_collision_exception_with(chassis)
		get_tree().create_timer(BAIL_KEEP_CAR_S).timeout.connect(_bail_free_bones.bind(bones))
	_bailing = false
	await get_tree().physics_frame
	await get_tree().physics_frame
	if is_instance_valid(p):
		p.car_eject_settle()   # the model root stands upright again (the get-up clip lines up on an upright root)


func _bail_water_restore(bones: Array) -> void:
	for b in bones:
		var pb := b as PhysicalBone3D
		if pb != null and is_instance_valid(pb):
			pb.linear_damp = 0.1
			pb.angular_damp = 0.35
			pb.gravity_scale = 1.0


func _bail_free_bones(bones: Array) -> void:
	for b in bones:
		if is_instance_valid(b) and chassis != null and is_instance_valid(chassis):
			chassis.remove_collision_exception_with(b)
			(b as PhysicsBody3D).remove_collision_exception_with(chassis)


## He died during the 0.55 s: the normal death code owns the body, the car only gives its seat back.
func _bail_cleanup(p: CharacterPlayer) -> void:
	_bailing = false
	if p != null and is_instance_valid(p):
		_pilot_phys(p, false)
		_cin_end(p, true)
	_ui(false, false)


## Leaving a car that is in the water (or sinking): he goes limp (ragdoll) right beside the car, but with NO launch: no car speed, no spin, no
## thrown arms, no fall damage. He drops into the water where he is instead of flying / tumbling.
func _water_exit(p: CharacterPlayer) -> void:
	if _bailing or state != S.SEATED or p == null or not is_instance_valid(p):
		return
	_bailing = true
	var side := 1.0 if handle_pos.x >= 0.0 else -1.0
	var out := global_transform.basis.x * side
	out.y = 0.0
	out = out.normalized() if out.length() > 0.01 else Vector3.RIGHT
	var v0 := chassis.linear_velocity
	var w0 := chassis.angular_velocity
	_stop_driving()
	chassis.freeze = false
	chassis.linear_velocity = v0
	chassis.angular_velocity = w0
	state = S.IDLE
	_net_final = 4
	_own_ms = Time.get_ticks_msec()
	if _mod != null:
		_mod.clear_targets()
		_mod.blend_out = 0.0
	_ground_lift = 0.0
	_gate_phase = 0
	_ui(false, false)
	_eng_started = false
	_pilot_phys(p, false)
	p.visual_root.global_position += out * 0.9   # out of the hull before the body goes limp (nothing to push it out violently)
	var arm_before: float = p.spring_arm.spring_length
	p.car_eject(_hips(p))
	_cin_end(p, true)
	p._fall_knock = false
	p._bail_soft = true
	p._begin_knock(Vector3.ZERO, Vector3.ZERO, 3.0)
	p.spring_arm.spring_length = arm_before
	var rg: RagdollController = p._ragdoll
	if rg != null and rg.simulator != null:
		var bones: Array = rg.bones.duplicate()
		for b in bones:
			if is_instance_valid(b):
				chassis.add_collision_exception_with(b)
				(b as PhysicsBody3D).add_collision_exception_with(chassis)
		get_tree().create_timer(BAIL_KEEP_CAR_S).timeout.connect(_bail_free_bones.bind(bones))
	_bailing = false
	await get_tree().physics_frame
	await get_tree().physics_frame
	if is_instance_valid(p):
		p.car_eject_settle()
