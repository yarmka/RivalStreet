extends "res://vehicles/drone/DroneControl.gd"


func _ready() -> void:
	name = "FpvDrone"
	_tilt = Node3D.new()
	add_child(_tilt)
	var model: Node3D = null
	var ps: PackedScene = null
	if ResourceLoader.exists(MODEL):
		ps = ResourceTrace.load_res(MODEL) as PackedScene
	if ps != null:
		model = ps.instantiate() as Node3D
	if model == null:
		# placeholder if the model is not imported yet: a flat dark body
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.3, 0.08, 0.4)
		mi.mesh = bm
		model = mi
	model.scale = Vector3.ONE * MODEL_SCALE
	model.rotation_degrees.y = MODEL_YAW_DEG
	_tilt.add_child(model)
	cam = Camera3D.new()
	cam.name = "FpvCam"
	cam.fov = CAM_FOV
	cam.near = 0.08
	cam.far = 20000.0
	cam.position = CAM_OFFSET
	cam.rotation_degrees.x = CAM_UP_TILT_DEG
	_tilt.add_child(cam)
	cam.current = false   # the player's camera stays the current one until DroneView switches
	if PROP_VISUALS:
		_build_props()
	_build_audio()
	if player != null and is_instance_valid(player):
		_hover_pt = _hover_point(get_world_3d().direct_space_state)
		var to := _hover_pt - global_position
		to.y = 0.0
		if to.length() > 0.1:
			rotation.y = atan2(-to.x, -to.z)


func _physics_process(delta: float) -> void:
	if _dead:
		return
	if player == null or not is_instance_valid(player):
		queue_free()
		return
	_t += delta
	_tick += 1
	var space := get_world_3d().direct_space_state
	if _leveling and state != State.PILOT:
		_level_out(delta)
	_agl_t -= delta
	if _agl_t <= 0.0:
		_agl_t = 0.2
		var gq := PhysicsRayQueryParameters3D.create(global_position, global_position + Vector3.DOWN * 600.0, 1)
		gq.exclude = _exclude
		var gh := space.intersect_ray(gq)
		_agl = global_position.distance_to(gh["position"]) if not gh.is_empty() else global_position.y
	if state == State.PILOT:
		battery = maxf(0.0, battery - 100.0 / BATTERY_SECONDS * delta)
		_pilot_step(delta, space)
		return
	if _tick % 12 == 1:
		_hover_pt = _hover_point(space)
	if _tick % 3 == 0:   # 20 probes a second are enough (5 rays each): lighter on phones
		_avoid = _probe(space)

	var flat_to := Vector3(_hover_pt.x - global_position.x, 0.0, _hover_pt.z - global_position.z)
	var goal: Vector3
	var want: Vector3
	if state == State.FLY_IN:
		if flat_to.length() > LEVEL_DIST:
			if _avoid.y > 0.5:
				_cruise_y = maxf(_cruise_y, global_position.y + 1.0)   # something is ahead: the cruise height only goes up
			goal = Vector3(_hover_pt.x, _cruise_y, _hover_pt.z)
		else:
			goal = _hover_pt
		var to_goal := goal - global_position
		var spd := minf(CRUISE_SPEED, 3.0 + to_goal.length() * 1.2)
		want = to_goal.normalized() * spd + _avoid
		if flat_to.length() <= LEVEL_DIST and to_goal.length() < 1.2 and vel.length() < 3.0:
			state = State.HOVER
			arrived.emit()
		elif _t > MAX_FLIGHT_TIME:
			global_position = _hover_pt
			vel = Vector3.ZERO
			state = State.HOVER
			arrived.emit()
	else:
		var to_goal := _hover_pt - global_position
		want = to_goal * 2.5
		if want.length() > HOVER_FOLLOW_SPEED:
			want = want.normalized() * HOVER_FOLLOW_SPEED
		want += _avoid * 0.6

	vel = vel.move_toward(want, ACCEL * delta)
	# never through a wall: if the step would hit something, slide along it
	var step := vel * delta
	if step.length() > 0.0001:
		var q := _q_step   # PERF: reused query objects (one per call site), only from / to / exclude change
		q.from = global_position
		q.to = global_position + step + step.normalized() * 0.6
		q.exclude = _exclude
		var h := space.intersect_ray(q)
		if not h.is_empty():
			var n: Vector3 = h["normal"]
			vel = vel.slide(n) + n * 2.0
			step = vel * delta
	global_position += step
	if not _leveling:
		_orient(delta)


## Point above the player where the drone waits (or above a roof if something covers the player).
func _hover_point(space: PhysicsDirectSpaceState3D) -> Vector3:
	var base := player.global_position
	var head := base + Vector3.UP * 1.8
	var q := _q_hover
	q.from = head
	q.to = head + Vector3.UP * (HOVER_HEIGHT + 2.0)
	q.exclude = _exclude
	var h := space.intersect_ray(q)
	var y := base.y + HOVER_HEIGHT
	if not h.is_empty():
		y = (h["position"] as Vector3).y + 3.0
	return Vector3(base.x, y, base.z)


## Obstacle avoidance: returns an extra velocity (m/s) that pushes away from what is ahead / beside / above / below.
func _probe(space: PhysicsDirectSpaceState3D) -> Vector3:
	var o := global_position
	var speed := vel.length()
	var fwd := vel / speed if speed > 1.0 else -global_transform.basis.z
	var flat := Vector3(fwd.x, 0.0, fwd.z)
	flat = flat.normalized() if flat.length() > 0.01 else -global_transform.basis.z
	var L := clampf(5.0 + speed * 0.8, 6.0, 26.0)
	var left_dir := flat.rotated(Vector3.UP, deg_to_rad(35.0))
	var right_dir := flat.rotated(Vector3.UP, deg_to_rad(-35.0))
	var f_hit := _ray(space, o, fwd * L)
	var l_hit := _ray(space, o, left_dir * L)
	var r_hit := _ray(space, o, right_dir * L)
	var up_hit := _ray(space, o, Vector3.UP * minf(L, 14.0))
	var dn_hit := _ray(space, o, Vector3.DOWN * (MIN_GROUND_CLEARANCE + 3.0))
	var push := Vector3.ZERO
	if not f_hit.is_empty():
		var w := 1.0 - clampf((f_hit["position"] as Vector3).distance_to(o) / L, 0.0, 1.0)
		var n: Vector3 = f_hit["normal"]
		push += Vector3(n.x, 0.0, n.z) * w * 10.0
		if up_hit.is_empty():
			push += Vector3.UP * w * 16.0   # free above: climb over it
		else:
			# roof / wall above too: go around, to the side with more room
			var l_room := L if l_hit.is_empty() else (l_hit["position"] as Vector3).distance_to(o)
			var r_room := L if r_hit.is_empty() else (r_hit["position"] as Vector3).distance_to(o)
			var side := left_dir if l_room >= r_room else right_dir
			push += side * w * 16.0
	if not l_hit.is_empty():
		var wl := 1.0 - clampf((l_hit["position"] as Vector3).distance_to(o) / L, 0.0, 1.0)
		push -= left_dir * wl * 8.0
	if not r_hit.is_empty():
		var wr := 1.0 - clampf((r_hit["position"] as Vector3).distance_to(o) / L, 0.0, 1.0)
		push -= right_dir * wr * 8.0
	if not dn_hit.is_empty():
		var dd := (dn_hit["position"] as Vector3).distance_to(o)
		if dd < MIN_GROUND_CLEARANCE:
			push += Vector3.UP * (MIN_GROUND_CLEARANCE - dd) * 6.0
	if not up_hit.is_empty() and (up_hit["position"] as Vector3).distance_to(o) < 2.5:
		push += Vector3.DOWN * 4.0
	return push.limit_length(18.0)


var _q_step: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(Vector3.ZERO, Vector3.ZERO, 1)
var _q_hover: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(Vector3.ZERO, Vector3.ZERO, 1)
var _q_ray: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(Vector3.ZERO, Vector3.ZERO, 1)


func _ray(space: PhysicsDirectSpaceState3D, from: Vector3, d: Vector3) -> Dictionary:
	var q := _q_ray
	q.from = from
	q.to = from + d
	q.exclude = _exclude
	return space.intersect_ray(q)


## Heading follows the velocity, the body leans forward with speed and banks into turns (FPV look).
func _orient(delta: float) -> void:
	var flat_v := Vector2(vel.x, vel.z)
	var prev_yaw := rotation.y
	if flat_v.length() > 1.5:
		var yaw := atan2(-vel.x, -vel.z)
		rotation.y = lerp_angle(rotation.y, yaw, 1.0 - exp(-4.0 * delta))
	var yaw_rate := angle_difference(prev_yaw, rotation.y) / maxf(delta, 0.0001)
	var lean := clampf(flat_v.length() / CRUISE_SPEED, 0.0, 1.0) * 0.6
	var k := 1.0 - exp(-6.0 * delta)
	_tilt.rotation.x = lerpf(_tilt.rotation.x, -lean, k)
	_tilt.rotation.z = lerpf(_tilt.rotation.z, clampf(yaw_rate * 0.12, -0.5, 0.5), k)
	_tilt.position.y = sin(_t * 2.1) * 0.08 if state == State.HOVER else 0.0


func _fpv_cam_fx(delta: float) -> void:
	if cam == null or _lost or strike_active:
		if cam != null:
			cam.rotation.z = lerpf(cam.rotation.z, 0.0, 1.0 - exp(-8.0 * delta))
			cam.h_offset = 0.0
			cam.v_offset = 0.0
		return
	var sp := vel.length()
	var sf := smoothstep(4.0, MAX_SPEED, sp)
	var roll_goal := clampf(-_expo(ctl_yaw) * 0.10 - _expo(ctl_roll) * 0.06, -0.16, 0.16) * (0.4 + 0.6 * sf) * 0.35   # (the body itself banks now: only a little extra on top)
	_fx_roll = lerpf(_fx_roll, roll_goal, 1.0 - exp(-5.0 * delta))
	cam.rotation.z = _fx_roll
	var fp := sin(clampf(_flip_t / FLIP_TIME, 0.0, 1.0) * PI) if _flip_t >= 0.0 else 0.0
	cam.fov = lerpf(cam.fov, CAM_FOV + 10.0 * sf + 16.0 * fp, 1.0 - exp(-(4.0 + 8.0 * fp) * delta))
	if _fx_noise == null:
		_fx_noise = FastNoiseLite.new()
		_fx_noise.noise_type = FastNoiseLite.TYPE_PERLIN
		_fx_noise.seed = 21
	var amp := (0.0012 + 0.0030 * clampf(thrust_g / MAX_THRUST_G * 1.6, 0.0, 1.0) + 0.0045 * sf) * clampf(battery / 12.0 + 0.4, 0.4, 1.0)
	var t := Time.get_ticks_msec() * 0.001 * 38.0
	cam.h_offset = _fx_noise.get_noise_2d(t, 3.0) * amp
	cam.v_offset = _fx_noise.get_noise_2d(t, 91.0) * amp


## Stick -> rotation rate curve: soft near the centre, full at the end.
func _expo(v: float) -> float:
	return v * (1.0 - RATE_EXPO + RATE_EXPO * v * v)


## Section 5: LOOK-AND-FLY. Per physics tick: look angle + heading from the sticks / phone -> target velocity along the view direction -> the speed follows it
## -> move with a sphere sweep (never through a wall). Out of control (section 7): motors off, it tumbles and falls.
func _pilot_step(delta: float, space: PhysicsDirectSpaceState3D) -> void:
	if _lost:
		_lost_t += delta
		ctl_pitch = 0.0
		ctl_roll = 0.0
		ctl_yaw = 0.0
		ctl_throttle = 0.0
	var b := global_transform.basis
	var extra := Basis.IDENTITY   # body feel on top of the look direction (bank / lean / wobble / flip): the camera is part of the body
	var acc := Vector3.ZERO
	var spd := vel.length()
	if _lost:
		ang_vel = ang_vel.lerp(_lost_spin, 1.0 - exp(-ANG_RESPONSE * delta))
		var wl := ang_vel.length()
		if wl > 0.00001:
			b = b * Basis(ang_vel / wl, wl * delta)
		b = b.orthonormalized()
		thrust_g = lerpf(thrust_g, 0.0, 1.0 - exp(-THRUST_RESPONSE * delta))
		var up_l := b.y
		acc = up_l * (thrust_g * GRAVITY) + Vector3.DOWN * GRAVITY
		acc -= vel * (LIN_DRAG + QUAD_DRAG * spd)
		acc -= up_l * (vel.dot(up_l) * DISC_DRAG)
	elif strike_active:
		# --- attack run: nose turns to the designated point, the speed builds up, detonation on contact / at the fuse distance
		if _strike_collider != null and is_instance_valid(_strike_collider):
			strike_pos = _strike_collider.to_global(_strike_local)   # a moving target (person, car) is followed
		var to_t := strike_pos - global_position
		strike_dist = to_t.length()
		var dir := to_t / maxf(strike_dist, 0.001)
		strike_t += delta
		var kk := 1.0 - exp(-STRIKE_TURN * delta)
		_yaw = lerp_angle(_yaw, atan2(-dir.x, -dir.z), kk)
		_pitch_a = lerpf(_pitch_a, clampf(asin(clampf(dir.y, -1.0, 1.0)), -STRIKE_PITCH_MAX, STRIKE_PITCH_MAX), kk)
		b = Basis.from_euler(Vector3(_pitch_a, _yaw, 0.0))
		ang_vel = Vector3.ZERO
		var run_spd := minf(STRIKE_SPEED, 6.0 + strike_t * STRIKE_SPOOL)
		acc = ((dir * run_spd - vel) * STRIKE_ACCEL_K).limit_length(STRIKE_ACCEL_MAX)
		thrust_g = lerpf(thrust_g, MAX_THRUST_G, 1.0 - exp(-THRUST_RESPONSE * delta))
		_bank = 0.0
		_lean = 0.0
		_wob = Vector3.ZERO
		_wob_v = Vector3.ZERO
		strike_eta = strike_dist / maxf(vel.dot(dir), 8.0)
		if strike_dist < STRIKE_FUSE and not _strike_sent and not _dead:
			_strike_sent = true
			impact.emit(strike_pos, strike_normal, vel.length())
	else:
		# --- look: pitch up / down (gyro = the angle itself, stick = look speed); the left stick turns the heading
		_yaw -= _expo(ctl_yaw) * RATE_YAW * delta
		if look_rate_mode:
			_pitch_a = clampf(_pitch_a + _expo(ctl_pitch) * LOOK_RATE * delta, -LOOK_MAX, LOOK_MAX)
		else:
			_pitch_a = lerpf(_pitch_a, _expo(ctl_pitch) * LOOK_MAX, 1.0 - exp(-TILT_RESPONSE * delta))
		b = Basis.from_euler(Vector3(_pitch_a, _yaw, 0.0))   # + pitch = nose (and camera) up, no roll: the horizon stays level
		ang_vel = Vector3.ZERO
		# --- fly along the view direction; centred sticks = it brakes and hovers (gravity is cancelled by the motors)
		var f := _expo(ctl_throttle)
		var right_h := Vector3(b.x.x, 0.0, b.x.z)
		right_h = right_h.normalized() if right_h.length() > 0.01 else Vector3.RIGHT
		var v_t := -b.z * (f * (FLY_SPEED if f > 0.0 else BACK_SPEED)) + right_h * (_expo(ctl_roll) * STRAFE_SPEED)
		if battery <= 0.0:
			acc = Vector3.DOWN * GRAVITY - vel * (LIN_DRAG + QUAD_DRAG * spd)   # flat battery: the motors stop, it falls
			thrust_g = lerpf(thrust_g, 0.0, 1.0 - exp(-THRUST_RESPONSE * delta))
		else:
			acc = ((v_t - vel) * FLY_ACCEL_K).limit_length(FLY_ACCEL_MAX)
			var want_g := clampf(1.0 + v_t.length() / FLY_SPEED * 1.2, 1.0, MAX_THRUST_G)
			thrust_g = lerpf(thrust_g, want_g, 1.0 - exp(-THRUST_RESPONSE * delta))
		# --- body physics: it banks into strafes / turns, dips the nose when it accelerates, and the body springs and wobbles after pushes
		var vl := b.inverse() * vel
		var bank_goal := clampf(vl.x / STRAFE_SPEED * 0.55 + _expo(ctl_yaw) * 0.40, -BANK_MAX, BANK_MAX)
		var lean_goal := clampf(vl.z / FLY_SPEED, -1.0, 1.0) * LEAN_MAX
		var kb := 1.0 - exp(-6.0 * delta)
		_bank = lerpf(_bank, bank_goal, kb)
		_lean = lerpf(_lean, lean_goal, kb)
		var ak := b.inverse() * acc * delta
		_wob_v.z += -ak.x * 0.012
		_wob_v.x += ak.z * 0.010
		_wob_v += (-_wob * WOB_K - _wob_v * WOB_C) * delta
		_wob += _wob_v * delta
		_wob.x = clampf(_wob.x, -WOB_MAX, WOB_MAX)
		_wob.z = clampf(_wob.z, -WOB_MAX, WOB_MAX)
		_flip_cd = maxf(_flip_cd - delta, 0.0)
		var flip_b := Basis.IDENTITY
		if _flip_t >= 0.0:
			_flip_t += delta
			var fk := clampf(_flip_t / FLIP_TIME, 0.0, 1.0)
			flip_b = Basis(_flip_axis, TAU * fk * fk * (3.0 - 2.0 * fk))   # speeds up, then settles upright again
			if fk >= 1.0:
				_flip_t = -1.0
				_flip_cd = FLIP_COOLDOWN
		extra = Basis.from_euler(Vector3(_lean + _wob.x, 0.0, -_bank + _wob.z)) * flip_b
	vel += acc * delta
	vel = vel.limit_length(MAX_SPEED)
	_aim_probe(delta, space)
	_track_step(delta, space)
	_prop_w = lerpf(_prop_w, 90.0 + 230.0 * clampf(thrust_g / MAX_THRUST_G * 1.6, 0.0, 1.0) if battery > 0.0 and not _lost else 0.0, 1.0 - exp(-6.0 * delta))
	# --- move: sphere sweep, soft contact (slide + small bounce); section 6 turns a hard contact into the explosion
	var pos := global_position
	var step := vel * delta
	if step.length() > 0.0001:
		if _sphere == null:
			_sphere = SphereShape3D.new()
			_sphere.radius = BODY_RADIUS
		if _sq == null:
			_sq = PhysicsShapeQueryParameters3D.new()
			_sq.shape = _sphere
			_sq.collision_mask = HIT_MASK
		var q := _sq
		q.exclude = _exclude
		q.transform = Transform3D(Basis.IDENTITY, pos)
		q.motion = step
		var r := space.cast_motion(q)
		if r.size() >= 2 and r[0] < 1.0:
			var safe := maxf(r[0], 0.0)
			pos += step * safe
			q.transform = Transform3D(Basis.IDENTITY, pos + step * (r[1] - safe))
			q.motion = Vector3.ZERO
			var info := space.get_rest_info(q)
			var n: Vector3 = info["normal"] if not info.is_empty() else -step.normalized()
			var closing := -vel.dot(n)
			if closing > 0.0:
				vel += n * closing * (1.0 + BOUNCE)
				vel *= 0.94
				var nl := global_transform.basis.inverse() * n   # a bump knocks the body over to the side it was hit on
				_wob_v.z += clampf(nl.x * closing * 0.25, -3.0, 3.0)
				_wob_v.x += clampf(-nl.z * closing * 0.20, -3.0, 3.0)
				if (closing >= IMPACT_MIN_SPEED or _lost) and not _dead:
					impact.emit(info["point"] if not info.is_empty() else pos, n, closing)
			pos += n * 0.02
		else:
			pos += step
	global_transform = Transform3D((b * extra).orthonormalized(), pos)
	_tilt.rotation = Vector3.ZERO
	_tilt.position.y = 0.0
	_fpv_cam_fx(delta)
	if _lost and not _lost_sent and not _dead and (_lost_t > LOST_MAX_FALL or pos.y < -50.0):
		_lost_sent = true
		impact.emit(pos, Vector3.UP, 0.0)   # still falling after too long: explode where it is
