extends "res://vehicles/car/CarRecovery.gd"
## القيادة: خطوة الفيزياء للسيارة (مركونة / مقودة)، المدخلات، المحرك وناقل الحركة، التوجيه ثم القوى (CarForces). الأجزاء الأخرى في السلسلة:
##   CarForces (تعليق + إطارات + هواء)  ->  CarHits (تصادم)  ->  CarRecovery (انقلاب / غرق)  ->  CarDriving (هذا الملف).
## الفيزياء الصافية (نماذج الإطار / التعليق / التوجيه / ناقل الحركة / الهواء) في vehicles/physics/.


const CHALLENGER_SPIN_CAP := 2.5   # m/s: how much faster than the car the spinning wheels may count for the gearbox


func _physics_process(delta: float) -> void:
	if chassis == null:
		return
	# a body that is outside the physics world rejects every force (Jolt logs an error per wheel per tick)
	if not PhysicsServer3D.body_get_space(chassis.get_rid()).is_valid():
		return
	_t_pre = chassis.global_transform   # pose after the previous step = before this one (the draw interpolation in _process uses it)
	# the speed of the last two ticks: when this car hits a traffic car the solver kills its speed in that very step, the traffic car (TrafficCar._check_push)
	# reads the speed from BEFORE the hit here and gives the real momentum exchange back
	chassis.set_meta("v_prev", chassis.get_meta("v_cur", chassis.linear_velocity))
	chassis.set_meta("v_cur", chassis.linear_velocity)
	_kin_exceptions(delta)
	if not _blast_fly:
		_flood_probe_tick(delta)
		if _flooded:
			_flood_physics(delta)
			return
	if not _drive:
		_tick_undriven(delta)
		return
	_tick_driven(delta)


## Parked / thrown / remote car: no driver. Parked cars stay REAL physics bodies: a frozen car sleeps until something (a car, a rocket) touches it,
## then it is a normal body with springs + parking brake that can be pushed, and it freezes again when it lies still.
func _tick_undriven(delta: float) -> void:
	if _blast_fly:
		var g_b := _parked_forces(delta)   # the springs work while it flies / lands: it comes down on its wheels at ride height
		_blast_update(delta, g_b)   # thrown by a blast: the node follows the free body
		return
	if _wrecked_t > 0.0:
		_wrecked_t -= delta
		if _wrecked_t <= 0.0:
			_restore_upright()
	var can_phys: bool = state == S.IDLE and not _busy and not _remote and _cin == 0 and not _righting and _wrecked_t <= 0.0
	if not can_phys:
		if not chassis.freeze:
			chassis.linear_velocity = Vector3.ZERO
			chassis.angular_velocity = Vector3.ZERO
			chassis.freeze = true
		chassis.global_transform = global_transform
	elif chassis.freeze:
		if _wake_check():
			chassis.freeze = false
			_pk_still = 0.0
		else:
			chassis.global_transform = global_transform   # parked: the (frozen) body follows this node
	if not chassis.freeze:
		var g_p := _parked_forces(delta)
		ImpactModel.limit_body(chassis)
		global_transform = chassis.global_transform
		var calm_p := chassis.linear_velocity.length() < 0.06 and chassis.angular_velocity.length() < 0.08
		_pk_still = _pk_still + delta if (calm_p and g_p >= 3) else 0.0
		if _pk_still > 0.8:
			_pk_still = 0.0
			chassis.linear_velocity = Vector3.ZERO
			chassis.angular_velocity = Vector3.ZERO
			chassis.freeze = true
	_gas_v = 0.0
	_spin = 0.0
	_slide = 0.0
	_ws = 0.0
	_whl_w[0] = 0.0
	_whl_w[1] = 0.0
	_whf_w[0] = 0.0
	_whf_w[1] = 0.0
	if chassis.freeze:
		for i in 4:
			_susp_dy[i] = 0.0
	if _fx != null:
		_fx.stop()


## The driven car: pedals -> engine + gearbox -> steering -> hits -> forces on the body.
func _tick_driven(delta: float) -> void:
	# ---- pedals and engine start
	var gas_in := _held("c_gas") or _key(KEY_W, KEY_UP)
	if _stall_t > 0.0:   # the engine died in a front hit: the pedal does nothing until the stall is over, then the first press cranks it again
		_stall_t -= delta
		gas_in = false
	if gas_in and _eng != null and not _eng_started:
		_eng_started = true   # first press of the gas pedal: the engine cranks and starts
		_eng_run_t = 0.0
		_eng.start()
	# FIX section 1: if the engine SOUND set failed to load (a missing / unreadable audio file) EngineSfx never "runs", and the car could never move.
	# The engine logic then runs on a plain timer, the car stays drivable (only silent). The GEARBOX (physics/Gearbox.gd) never depended on the sound.
	var eng_silent_fail: bool = _eng != null and not _eng.audio_ok()
	if eng_silent_fail:
		if _eng_started:
			_eng_run_t += delta
		else:
			_eng_run_t = 0.0
	elif _eng != null and _eng.running:
		_eng_run_t += delta
	elif _eng != null:
		_eng_run_t = 0.0
	var eng_ready: bool = false
	if _eng == null:
		eng_ready = true
	elif eng_silent_fail:
		eng_ready = _eng_run_t >= ENGINE_WARMUP + 0.4
	else:
		eng_ready = _eng.running and _eng_run_t >= ENGINE_WARMUP
	var gas := 1.0 if (gas_in and eng_ready) else 0.0   # cranking, then idling for a moment, then it moves
	_gas_v = 1.0 if (gas_in and _eng != null and _eng.running) else 0.0   # the revs follow the pedal as soon as the engine runs
	_thr = move_toward(_thr, gas, delta * 4.5)   # the throttle opens in ~0.22 s (not a switch)
	var brk := 1.0 if (_held("c_brake") or _key(KEY_S, KEY_DOWN)) else 0.0
	var hand := _held("c_hand")
	_brake_on = brk > 0.5 or hand
	_update_lamps()
	var steer_in := (1.0 if (_held("c_left") or _key(KEY_A, KEY_LEFT)) else 0.0) - (1.0 if (_held("c_right") or _key(KEY_D, KEY_RIGHT)) else 0.0)
	var xf := chassis.global_transform
	var up := xf.basis.y
	var fwd := xf.basis.z
	if _righting:
		_update_righting(delta)
		return
	var _was_flipped := _flipped
	_flipped = up.y < FLIP_UP_Y
	if _flipped and not _was_flipped and _crash != null and chassis.linear_velocity.length() > 3.0:
		_crash.play_roll()   # tumbling-crash sound once, only when it flips while moving
	if _flipped and chassis.linear_velocity.length() < 2.5:
		_flip_t += delta
		if _flip_t >= FLIP_WAIT:
			_begin_righting()
			_update_righting(delta)
			return
	else:
		_flip_t = 0.0
	var vel := chassis.linear_velocity
	var spd := vel.dot(fwd)
	var aspd := absf(spd)
	# ---- hits (wall / car): sound, sparks, camera shake, loss of control
	_detect_hits(delta, xf, vel, aspd)
	var ctl := _ctl_s * clampf(_ctl_t / maxf(_ctl_total, 0.1), 0.0, 1.0)   # 0..1: how much of the control the last hit still takes away (fades out)
	_ctl_t = maxf(_ctl_t - delta, 0.0)
	# ---- steering: +angle = left (+X, the driver's side). Less lock at speed; the front wheels counter-steer by themselves when the tail slides
	var beta := atan2(vel.dot(fwd.cross(up).normalized()), maxf(aspd, 0.5))   # + = the car moves to its right of the nose
	var lim := SteeringModel.lock(aspd) * (1.0 - 0.55 * ctl)
	var steer_goal := clampf(steer_in * lim + SteeringModel.slide_assist(beta, spd) + _dmg_pull() * smoothstep(2.0, 12.0, aspd) + _ctl_lat * 0.30 * ctl, -0.9, 0.9)   # crash damage: a bent / dented front side pulls the car that way
	_steer = move_toward(_steer, steer_goal, delta * SteeringModel.rate(aspd, steer_in != 0.0) * (1.0 - 0.5 * ctl))
	# ---- engine through the gearbox
	var awd := _awd_on()
	var ws := maxf(_driven_ws(awd), 0.0)
	if eng_ready:
		var gbx_spd: float = maxf(aspd, ws)
		if car_id == "challenger":
			gbx_spd = minf(gbx_spd, aspd + CHALLENGER_SPIN_CAP)   # Challenger (RWD, 800 hp): wheelspin must not push the gearbox up and down (up on the spin, down when the grip returns = a cut of the drive at every shift, the car walks and stops)
		_gbx.update(delta, gbx_spd, _thr)
	elif not _eng_started:
		_gbx.reset()
	var gear_top_v := _gbx.top_speed()
	var dpf := _dmg_power() * (1.0 - 0.5 * ctl * _ctl_front)   # crash damage: weaker engine, lower top speed (+ a front hit makes the engine stumble for a moment)
	var dforce := 0.0
	var brake_n := 0.0
	if gas > 0.0:
		if spd < -1.0:
			brake_n = p_brake
		elif ws < gear_top_v * (1.16 if car_id == "challenger" else 1.04):
			dforce = Drivetrain.engine_force(ws, gear_top_v, p_tq, p_tq_norm, p_power, p_launch, p_max_speed, dpf, _thr, _gbx.shifting(), (_gbx.drive_factor(0.55, 0.22) if car_id == "challenger" else -1.0))
			if car_id == "challenger":   # soft end instead of a hard cut at the top of the gear (a spinning wheel flipped the drive on / off every frame)
				dforce *= clampf((gear_top_v * 1.16 - ws) / (gear_top_v * 0.12), 0.0, 1.0)
	elif brk > 0.0:
		if spd > 1.0:
			brake_n = p_brake
		elif eng_ready:
			dforce = -maxf(p_reverse, p_mass * 5.5) * clampf((MAX_REVERSE - aspd) / 3.0, 0.0, 1.0)   # full pull, fades only in the last 3 m/s
	if _is_crash_wrecked():
		dforce = 0.0
		brake_n = maxf(brake_n, p_brake * 0.6)   # seized: it drags to a stop and stays
	if awd:
		dforce *= AWD_TORQUE
	dforce *= maxf(WaterFx.speed_factor(self), 0.35)   # section 4: less engine power the deeper the car is in the water (it still crawls out)
	if brake_n > 0.0:   # brake fade: only hard / long braking heats the brakes up (a normal stop from 100 km/h adds ~7 %), they cool down with the air flow
		brake_n *= 1.0 - 0.35 * smoothstep(0.35, 1.0, _brake_heat)
		_brake_heat = minf(_brake_heat + brake_n * 3.2 * aspd * delta / (p_mass * 5200.0), 1.0)
	_brake_heat = maxf(_brake_heat - delta * (0.010 + 0.0025 * aspd) * _brake_heat, 0.0)
	# ---- suspension, tyres, air
	_apply_wheel_forces(delta, dforce, brake_n, gas, brk, hand, spd, gear_top_v, ws)
	ImpactModel.limit_body(chassis)


## A frozen parked car wakes up when a moving body (another car, a player) touches it. Frozen neighbours do not count.
func _wake_check() -> bool:
	if _pk_shape == null:
		var bb := _body_bounds()
		_pk_shape = BoxShape3D.new()
		_pk_shape.size = bb.size + Vector3.ONE * 0.24
		_pk_center = bb.get_center()
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = _pk_shape
	q.transform = chassis.global_transform * Transform3D(Basis.IDENTITY, _pk_center)
	q.exclude = _ex()
	q.collide_with_areas = false
	for r in get_world_3d().direct_space_state.intersect_shape(q, 8):
		var c: Object = r.get("collider")
		if c is RigidBody3D and not (c as RigidBody3D).freeze:
			return true
		if c is CharacterBody3D or c is VehicleBody3D:
			return true
	return false


func _ground_near() -> bool:
	var q := PhysicsRayQueryParameters3D.create(chassis.global_position, chassis.global_position + Vector3.DOWN * 1.6, 1)
	q.exclude = _ex()
	return not get_world_3d().direct_space_state.intersect_ray(q).is_empty()



func _start_driving() -> void:
	if chassis == null:
		return
	chassis.global_transform = global_transform
	chassis.linear_velocity = Vector3.ZERO
	chassis.angular_velocity = Vector3.ZERO
	_steer = 0.0
	_flipped = false
	_flip_t = 0.0
	_righting = false
	_whl_w[0] = 0.0
	_whl_w[1] = 0.0
	_thr = 0.0
	_cam_reset = true
	chassis.freeze = false
	_ever_driven = true
	_authority = true
	_remote = false   # I drive it now: never a remote copy
	_rem_state = 0
	_rem_buf.clear()
	_rem_idle = false
	_hv_prev = Vector3.ZERO
	_crash_cd = 0.8   # ignore the first moments (the car just woke up)
	_t_prev = global_transform
	_t_curr = global_transform
	_t_pre = global_transform
	_drive = true
	_eng_started = false   # the engine stays OFF until the player presses the gas
	_gbx.reset()
	_eng_run_t = 0.0
	_stall_t = 0.0
	_ui(true, true)   # walking controls hidden, driving buttons shown (same layout as the reference screenshot)


## the turret (and its aim button) works only for the local driver of a healthy, seated armored truck
func turret_ready() -> bool:
	if gunner_local:
		return not _burnt and not _blast_fly
	return _gunner_peer == 0 and _drive and not _remote and chassis != null and not _burnt and not _blast_fly and state == S.SEATED


func _stop_driving() -> void:
	if _turret != null:
		_turret.call("stow")
		_turret.call("set_view_hidden", false)
	if _horn != null:
		_horn.stop()
	if _eng != null:
		_eng.stop()
	if _tyre != null:
		_tyre.silence()
	if _fx != null:
		_fx.stop()
	_eng_started = false
	_gbx.reset()
	_gas_v = 0.0
	_brake_on = false
	_update_lamps()
	if not _drive or chassis == null:
		return
	_drive = false
	_flipped = false
	_flip_t = 0.0
	_righting = false
	_ui(true, false)
	if _blast_fly:
		return   # the driver died in the blast: the body keeps flying, _blast_update() freezes it when it rests
	global_transform = chassis.global_transform
	chassis.linear_velocity = Vector3.ZERO
	chassis.angular_velocity = Vector3.ZERO
	chassis.freeze = true


## A hit on the hood / front kills the engine (CarDamage calls this). The car coasts, the engine sound stops, and the gas cannot restart it for `secs`.
func stall_engine(secs: float) -> void:
	if not _drive or _remote or secs <= 0.0:
		return
	_stall_t = maxf(_stall_t, secs)
	if _eng != null and _eng_started:
		_eng.stop()
	_eng_started = false
	_eng_run_t = 0.0
	_thr = 0.0
	_gas_v = 0.0

