extends "res://vehicles/car/CarSteeringWheel.gd"
const TreeFind = preload("res://world/TreeFind.gd")
## القوى على هيكل السيارة: تعليق + إطارات + هواء (يُستدعى من CarDriving كل خطوة فيزياء).
## كل الحسابات الفعلية في vehicles/physics/ (TyreModel / SuspensionModel / SteeringModel / Drivetrain / AeroModel / WheelProbe) وهنا فقط الربط بينها:
##   1. لكل عجلة: شعاع (WheelProbe) -> ضغط النابض x ونقطة التلامس والسطح.
##   2. لكل عجلة: حمل النابض + المخمد + مصد الصدمات + ثبات الميلان (SuspensionModel) -> الحمل العمودي.
##   3. الإطار: حد الاحتكاك من الحمل (حساسية الحمل) + قوة جانبية من زاوية الانزلاق المفلترة + قوة طولية من دوران العجلة نفسها (الأربع عجلات)
##      + قطع الاحتكاك البيضاوي (TyreModel.combine) = wheelspin / lock / understeer / oversteer ينتجون من الفيزياء لا من مؤثرات.
##   4. هواء: مقاومة + قوة ضغط للأسفل موزعة على المحورين (AeroModel).
## الوزن ينتقل بين العجلات لوحده: القوى الطولية والجانبية تؤثر على ارتفاع مركز الدوران (ROLL_CENTER_*) فيميل الهيكل ويغطس ويقعد على النوابض.

const WaterFx = preload("res://world/WaterEffects.gd")   # section 4: slowdown in the water
const WHEEL_RAY_OFFS := [0.0, 0.7, -0.7]   # ray offsets along the car, in tyre radii (an envelope of the wheel instead of one thin ray)
const RAY_MASK := 1 | (1 << 7) | (1 << 8)  # world + fallen bodies (the tyre rides over them)
const ROLL_CENTER_F := 0.66                # DEFAULT (a car can set "roll_f"): tyre forces act at this share of the centre-of-mass height (front axle): 1.0 = no pitch / roll, lower = more
const ROLL_CENTER_R := 0.74                # DEFAULT ("roll_r"): ... rear axle (a higher rear roll centre moves more of the weight through the links: stable tail)
const DAMP_GROUND := 0.7                   # chassis angular damping with the wheels on the ground (the tyres give the rest of the yaw damping)
const DAMP_AIR := 1.1                      # ... in the air (no spinning for ever)

# per-tick buffers, reused (no allocation every physics step: matters with several cars)
var _f_cps: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
var _f_xs: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _f_oks: Array[bool] = [false, false, false, false]
var _f_nrm: Array[Vector3] = [Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP]
var _f_surfs: Array[String] = ["", "", "", ""]
var _f_softs: Array[bool] = [false, false, false, false]
var _f_skid: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _f_slip: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _f_mcp: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
var _fx_drift := 0.0
var _fx_pf := -100   # physics frame of the last tick that measured the tyres


## Tyre smoke + skid marks. They used to start inside _physics_process from the car node's pose, which is the pose DRAWN one frame ago (the node is interpolated in _process):
## at speed the marks began about a metre behind the tyres. Now they start in _process, right after the car and its wheels were placed for THIS frame, so they begin exactly under the tyres.
func _feed_tyre_fx(delta: float) -> void:
	if _fx == null or not _drive or chassis == null or Engine.get_physics_frames() - _fx_pf > 3:
		return
	for i in 4:
		_f_mcp[i] = tyre_ground_point(i, _f_cps[i], _f_nrm[i]) if _f_oks[i] else _f_cps[i]
	_fx.update(delta, _f_mcp, _f_nrm, _f_skid, _f_oks, _fx_drift, chassis.global_transform.basis, _f_surfs, _f_slip)


## Rain / snow on the road: the WeatherController is looked up once a second (a car without one drives on dry ground).
func _weather_tick(delta: float) -> void:
	_wx_t -= delta
	if _wx_t > 0.0:
		return
	_wx_t = 1.0
	if _wx_node == null or not is_instance_valid(_wx_node):
		_wx_node = TreeFind.find(get_tree(), "WeatherController")
	if _wx_node != null and _wx_node.has_method("wetness"):
		_wx_wet = float(_wx_node.call("wetness"))
		_wx_snow = float(_wx_node.call("snow_cover")) if _wx_node.has_method("snow_cover") else 0.0
	else:
		_wx_wet = 0.0
		_wx_snow = 0.0


## Parts that tore off in crashes take their mass with them: the body gets lighter and the centre of mass moves AWAY from the lost part
## (a car without its hood is a little tail-heavy). Done once per change, not every tick.
func _dmg_body_sync() -> void:
	var lost: float = _dmg.lost_kg if _dmg != null and is_instance_valid(_dmg) else 0.0
	if absf(lost - _lost_kg) < 0.01:
		return
	_lost_kg = lost
	var shift := Vector3.ZERO
	if lost > 0.0:
		shift = -_dmg.lost_moment / maxf(p_mass, 1.0)
		shift.y = 0.0
		shift = shift.limit_length(0.35)
	chassis.mass = maxf(p_mass - lost, p_mass * 0.8)
	chassis.center_of_mass = Vector3(0.0, p_com_y, 0.0) + shift


## spin speed (rad/s) of wheel i: 0 FL, 1 FR (front, free or driven) / 2 RL, 3 RR
func _wspin(i: int) -> float:
	return _whf_w[i] if i < 2 else _whl_w[i - 2]


func _wspin_set(i: int, w: float) -> void:
	if i < 2:
		_whf_w[i] = w
	else:
		_whl_w[i - 2] = w


## The ground under wheel i: fills _f_oks / _f_cps / _f_xs / _f_nrm / _f_surfs / _f_softs and the drawn hub offset _susp_dy. Returns how many wheels touch.
## `filtered` = the tyre's own radial give (low-pass on the compression: a sharp edge is not a spike); the parked car uses the raw value.
func _probe_wheels(xf: Transform3D, delta: float, filtered: bool) -> int:
	var up := xf.basis.y
	var fwd := xf.basis.z
	var space := get_world_3d().direct_space_state
	var mount_y: float = _wheel_pts[0].y
	var ray_ex := _ex()
	var grounded := 0
	for i in 4:
		_f_oks[i] = false
		_f_skid[i] = 0.0
		_f_slip[i] = 0.0
		_f_softs[i] = false
		_f_surfs[i] = ""
		_f_nrm[i] = Vector3.UP
		_f_xs[i] = 0.0
		var pr: Dictionary = WheelProbe.probe(space, xf * (_wheel_pts[i] + _wheel_shift(i)), up, fwd, WHEEL_R, p_spring_len, WHEEL_RAY_OFFS, RAY_MASK, ray_ex)
		if pr.is_empty():
			_susp_dy[i] = (mount_y - p_spring_len) - WHEEL_R   # in the air the wheel hangs fully extended
			_xs_f[i] = 0.0
			_slip_a[i] = 0.0                                    # a tyre in the air carries no slip
			_wspin_set(i, move_toward(_wspin(i), 0.0, delta * 4.0))
			continue
		var hit: Dictionary = pr["hit"]
		_f_oks[i] = true
		grounded += 1
		var cp: Vector3 = hit["position"]
		var gcol := hit.get("collider") as Object
		_forest_grip[i] = FOREST_GRIP if (gcol != null and gcol.has_meta("surface_fn")) else 1.0   # only the Mountain Forest ground carries "surface_fn"
		var surf: String = SurfaceLookupScript.resolve(gcol, cp)
		_f_surfs[i] = surf
		_f_softs[i] = surf == "sand" or surf == "wet_sand" or surf == "water" or surf == "grass" or surf == "gravel" or surf == "mud"   # forest ground (grass / gravel track / mud) too: no skid marks, no squeal
		_f_cps[i] = cp
		_f_nrm[i] = (hit["normal"] as Vector3).normalized()
		var spring_len: float = float(pr["spring_len"])
		var x_raw: float = p_spring_len - spring_len - _corner_sag(i)   # a flat tyre / a crushed corner: the hub sits lower (a longer reach to the ground)
		if filtered:
			_xs_f[i] = x_raw if _xs_f[i] == 0.0 else lerpf(_xs_f[i], x_raw, 1.0 - exp(-TYRE_COMPLIANCE * delta))
			_f_xs[i] = _xs_f[i]
		else:
			_f_xs[i] = x_raw
		_susp_dy[i] = (mount_y - spring_len) - WHEEL_R       # where the hub really is (the wheel model follows it)
	return grounded


## Speed (m/s) of the driven wheels at the tread, weighted by their share of the drive: what the gearbox and the engine sound follow
## (a wheel that spins in a burnout makes the engine scream, a FWD car reads its front wheels).
func _driven_ws(awd: bool) -> float:
	var shares := Drivetrain.wheel_shares(p_drive, awd, p_awd_front)
	var sum := 0.0
	var wsum := 0.0
	for i in 4:
		if shares[i] > 0.0 and not _gone[i]:
			sum += _wspin(i) * shares[i]
			wsum += shares[i]
	return sum / wsum * WHEEL_R if wsum > 0.0 else 0.0


## Vertical load of corner i (spring + damper + bump stop + anti-roll bar). Needs _probe_wheels first.
func _corner_load(i: int, vs: float) -> float:
	var front := i < 2
	var other := i + 1 if i % 2 == 0 else i - 1
	var k := p_k
	var dk: float = _dmg_damp(i)   # a crushed corner damps less
	var f: float = SuspensionModel.wheel_load(_f_xs[i], vs, SPRING_K * k, DAMP_BUMP * k * dk, DAMP_REBOUND * k * dk, p_spring_len)
	f += SuspensionModel.arb_load((ARB_FRONT if front else ARB_REAR) * k * p_arb, _f_xs[i], _f_xs[other] if _f_oks[other] else 0.0)
	return maxf(f, 0.0)


## Thrown / parked car: only the 4 springs and a parking brake act (no engine, no steering). Returns how many wheels touch the ground.
func _parked_forces(delta: float) -> int:
	_coast_t = maxf(_coast_t - delta, 0.0)
	_dmg_body_sync()
	var brake_k := lerpf(1.0, 0.3, clampf(_coast_t, 0.0, 1.0))   # driverless car that was moving: it rolls on, the brake grabs only at the end
	var xf := chassis.global_transform
	var up := xf.basis.y
	var vel := chassis.linear_velocity
	var corner_mass := p_mass * 0.25
	var com := chassis.to_global(chassis.center_of_mass)
	var grounded := _probe_wheels(xf, delta, false)
	for i in 4:
		if not _f_oks[i]:
			continue
		var cp := _f_cps[i]
		var r := cp - chassis.global_position
		var vp := vel + chassis.angular_velocity.cross(r)
		var vs := vp.dot(up)
		var load_n := _corner_load(i, vs)
		chassis.apply_force(up * load_n, r)
		# parking brake: the tyre does not roll or slide (a car that is pushed hard enough still moves)
		var vh := vp - up * vs
		var f := -vh * corner_mass * 6.0 * brake_k
		var mu := 1.1 * load_n * brake_k
		if mu > 0.0 and f.length() > mu:
			f = f.normalized() * mu
		var at := cp + up * (up.dot(com - cp)) * (p_roll_f if i < 2 else p_roll_r)
		chassis.apply_force(f, at - chassis.global_position)
	chassis.angular_damp = DAMP_GROUND if grounded >= 3 else DAMP_AIR
	return grounded


## The driven car: springs, tyres and air for one physics tick.
## dforce = engine drive force at the tread (N, + forward), brake_n = brake rating (N per wheel, already faded), gas / brk = pedals,
## hand = handbrake, spd = forward speed, gear_top_v = top speed of the engaged gear, ws_drive = speed of the driven wheels.
func _apply_wheel_forces(delta: float, dforce: float, brake_n: float, gas: float, brk: float, hand: bool, spd: float, gear_top_v: float, ws_drive: float) -> void:
	var xf := chassis.global_transform
	var up := xf.basis.y
	var fwd := xf.basis.z
	var vel := chassis.linear_velocity
	var aspd := absf(spd)
	var com := chassis.to_global(chassis.center_of_mass)
	var corner_mass := p_mass * 0.25
	var ref_load := corner_mass * 9.8
	var kk := TyreModel.LONG_STIFF * corner_mass
	var awd := _awd_on()
	var shares := Drivetrain.wheel_shares(p_drive, awd, p_awd_front)
	var steer_ang := SteeringModel.ackermann(_steer, real_wheelbase, half_track)
	_weather_tick(delta)
	_dmg_body_sync()
	var no_pedal: bool = dforce == 0.0 and gas == 0.0 and brk == 0.0 and not hand
	var grounded := _probe_wheels(xf, delta, true)
	_hand_on = hand
	var spin_max := 0.0
	var slide_sum := 0.0
	var slide_n := 0
	for i in 4:
		if not _f_oks[i]:
			continue
		var front := i < 2
		var cp := _f_cps[i]
		var r := cp - chassis.global_position
		var vp := vel + chassis.angular_velocity.cross(r)
		var load_n := _corner_load(i, vp.dot(up))
		chassis.apply_force(up * load_n, r)
		# --- wheel frame: the front wheels are turned by the Ackermann angles (a torn-off wheel does not steer)
		var wang: float = 0.0
		if front and not _gone[i]:
			wang = steer_ang.x if i == 0 else steer_ang.y
		var wf := (Basis(up, wang) * fwd) if wang != 0.0 else fwd
		var wr := wf.cross(up).normalized()   # the wheel's right
		var vf := vp.dot(wf)
		var vl := vp.dot(wr)
		# --- how much force the tyre can give: friction x load, with the load sensitivity (weight transfer costs grip)
		var locked: bool = hand and not front
		var soft_k: float = p_soft_grip if (_f_softs[i] and _forest_grip[i] == 1.0) else 1.0   # sand / grass / gravel / mud: sports tyres lose much more grip than off-road ones
		var limit: float = (p_grip_f if front else p_grip_r) * (AWD_GRIP if awd else 1.0) * _tyre_grip(i) * _forest_grip[i] * soft_k * SurfaceGrip.factor(_f_surfs[i], _wx_wet, _wx_snow) * TyreModel.load_factor(load_n, ref_load) * load_n
		if locked:
			limit *= 0.55
		# --- sideways force from the filtered slip angle (relaxation)
		_slip_a[i] = TyreModel.relax(_slip_a[i], TyreModel.slip_angle(vl, vf), vf, delta)
		var fy := TyreModel.lateral(vl, vf, _slip_a[i], limit, corner_mass, SLIP_B_FRONT if front else SLIP_B_REAR)
		# --- the wheel itself: drive torque (with the differential), brake, rolling on the road
		var share: float = 0.0 if _gone[i] else shares[i]
		if share > 0.0:
			var other := i + 1 if i % 2 == 0 else i - 1
			share *= Drivetrain.lsd_factor(_wspin(i), _wspin(other), p_lsd)
		var bn_w: float = Drivetrain.brake_at_wheel(brake_n, front, p_brake_bias) if brake_n > 0.0 else 0.0
		if p_abs and bn_w > 0.0:
			bn_w = minf(bn_w, limit * Drivetrain.ABS_SHARE)   # ABS: never brake harder than the tyre can hold
		var inertia: float = _gbx.wheel_inertia() if share > 0.0 else TyreModel.WHEEL_I_FREE
		var st: Vector3 = TyreModel.wheel_step(_wspin(i), vf, dforce * share * WHEEL_R, bn_w, inertia, WHEEL_R, kk, delta, locked)
		var w_new: float = st.x
		var fl: float = st.y
		# --- friction ellipse: when the demand is above the grip the tyre slides, and a wheel that lost its hold is free to spin up (wheelspin)
		var f2 := TyreModel.combine(fl, fy, limit)
		if not locked and absf(f2.x) < absf(fl) - 0.001:
			if absf(fl) > limit * TyreModel.ELLIPSE_X * 1.05:
				w_new = TyreModel.saturated_spin(st.z, f2.x, inertia, WHEEL_R, delta)   # the wheel has lost the road: it follows the torque balance (wheelspin / lock-up)
			else:   # only the combined slip cut the force: the wheel stays coupled to the road with the reduced stiffness (implicit: stable)
				w_new = TyreModel.wheel_step(_wspin(i), vf, dforce * share * WHEEL_R, bn_w, inertia, WHEEL_R, kk * clampf(f2.x / fl, 0.05, 1.0), delta, false).x
		_wspin_set(i, w_new)
		# --- resistances (not limited by the tyre): rolling, flat / bent / torn-off tyres, engine braking with the pedals released
		var roll := p_crr * (p_soft_roll if _f_softs[i] else 1.0) * corner_mass * 9.8 * clampf(vf / 1.5, -1.0, 1.0)   # rolling resistance = crr x weight (soft ground: much more)
		var fx := f2.x - roll - vf * _tyre_drag(i)   # (a flat tyre / bare rim drags: the car pulls to that side)
		if no_pedal:
			fx -= signf(vf) * minf(Drivetrain.coast_drag(ws_drive, gear_top_v, share > 0.0), absf(vf) * corner_mass / delta)
		var rc := p_roll_f if front else p_roll_r
		var at := cp + up * (up.dot(com - cp)) * rc
		chassis.apply_force(wf * fx + wr * f2.y, at - chassis.global_position)
		# --- feedback for the tyre marks, smoke and engine sound
		var slip_long: float = absf(w_new * WHEEL_R - vf)
		_f_skid[i] = clampf(maxf((slip_long - 2.5) / 7.0, (absf(vl) - 2.0) / 5.0), 0.0, 1.0) * clampf(load_n / 3000.0, 0.0, 1.0)
		if share > 0.0 and gas > 0.0:
			spin_max = maxf(spin_max, slip_long / 7.0)
		elif locked and aspd > 3.0:
			spin_max = maxf(spin_max, 0.8)
		slide_sum += absf(vl)
		slide_n += 1
	# --- air: drag against the velocity, downforce shared between the axles (a rear-biased balance keeps the tail planted)
	var drag_k: float = p_drag * (_dmg.drag_mul() if _dmg != null and is_instance_valid(_dmg) else 1.0)   # crushed body / missing parts: more drag
	chassis.apply_central_force(AeroModel.drag(vel, drag_k))
	var water_k: float = WaterFx.drag_k(self)   # section 4: the water holds the car back, more the deeper it is
	if water_k > 0.0:
		chassis.apply_central_force(-vel * chassis.mass * water_k)
	var df := AeroModel.downforce(vel.length_squared(), p_downforce)
	var lever := (com - chassis.global_position)
	var half := real_wheelbase * 0.5
	chassis.apply_force(-up * df * p_aero_front, lever + fwd * half)
	chassis.apply_force(-up * df * (1.0 - p_aero_front), lever - fwd * half)
	chassis.angular_damp = DAMP_GROUND if grounded >= 3 else DAMP_AIR
	# --- state for the sound and the effects
	_ws = maxf(_driven_ws(awd), 0.0)
	for i in 4:
		if _flat[i] > 0.3 or _shed[i]:
			_f_skid[i] = 0.0   # a burst / flat tyre does NOT drift: no black mark, no squeal, no smoke from it (the bare rim makes sparks + a metal scrape instead, CarWheels._update_rim_fx)
		_f_slip[i] = _f_skid[i]   # real slip before the soft-ground zeroing below: soft ground uses it for dust / clods
	var soft_n := 0
	for i in 4:
		if _f_softs[i]:
			_f_skid[i] = 0.0
			soft_n += 1
	_soft = float(soft_n) / 4.0
	# section 8: on snow the car only SLIDES. No black marks, no squeal, no smoke (the tyres do not burn rubber on snow); the grip loss itself is in SurfaceGrip.
	var snow_fx: float = smoothstep(0.08, 0.30, _wx_snow)
	if snow_fx > 0.0:
		for i in 4:
			_f_skid[i] *= 1.0 - snow_fx
			_f_slip[i] *= 1.0 - snow_fx
	var hard_k := (1.0 - clampf(_soft * 2.0, 0.0, 1.0)) * (1.0 - snow_fx)   # 2+ tyres on sand = no tyre effects at all; snow: none either
	_spin = clampf(spin_max, 0.0, 1.0) * hard_k
	_slide = clampf((slide_sum / maxf(float(slide_n), 1.0)) / 5.0, 0.0, 1.0) * hard_k
	_grounded = grounded
	if _fx != null:
		_fx_drift = maxf(_spin, _slide) * hard_k   # the tyre effects themselves are fed from _process (_feed_tyre_fx), at the DRAWN car pose
		_fx_pf = Engine.get_physics_frames()
