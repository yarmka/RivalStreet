extends "res://vehicles/damage/core/CarDamageShapes.gd"
## CarDamage: ميلان البدي (شكلي فقط).


func _sway_xf() -> Transform3D:
	if not _sw_on:
		return Transform3D.IDENTITY
	var piv := Vector3(_mbox0.get_center().x, _mbox0.position.y + 0.3 * _mbox0.size.y, _mbox0.get_center().z)
	var sp := _sw_p
	var sr := _sw_r
	var sy := _sw_y
	var lim: Array = CARS[car_id].SWAY_CLAMP
	if not lim.is_empty():   # a low car: a big visual sway pushed it into the road
		sp = clampf(sp, -lim[0], lim[0])
		sr = clampf(sr, -lim[1], lim[1])
		sy = clampf(sy, lim[2], lim[3])
	var b := Basis(Vector3.RIGHT, sp) * Basis(Vector3.BACK, sr)
	# the heave is in METRES but this transform lives in the MODEL's own units: the Supra model is scaled ~112x, so 0.012 "m" threw its body 1.3 m (bug: the body flew
	# up / down on every landing and crash). Convert metres to model units.
	var ms := maxf(_xf0.basis.get_scale().y, 0.0001)
	return Transform3D(b, piv - b * piv + Vector3(0.0, sy / ms, 0.0))


## A push of the body spring (section 5: a crash / a jump landing hits the shock absorbers): rad/s of pitch (+ nose down) and roll.
func sway_kick(pitch_v: float, roll_v: float, heave_v: float = 0.0) -> void:
	_sw_pv = clampf(_sw_pv + pitch_v, -3.0, 3.0)
	_sw_rv = clampf(_sw_rv + roll_v, -3.0, 3.0)
	_sw_yv = clampf(_sw_yv + heave_v, -2.5, 2.5)
	_sw_on = true


## A crash's speed change `dv_world` (m/s, flat) as a kick of the body spring: a hit from the front dives the nose, one from the side rolls the body.
func sway_crash(dv_world: Vector3) -> void:
	if chassis == null:
		return
	var l: Vector3 = chassis.global_transform.basis.inverse() * dv_world
	sway_kick(-l.z * SWAY_CRASH_K, l.x * SWAY_CRASH_K, -minf(absf(l.z) + absf(l.x), 14.0) * 0.025)


func _sample_sway(delta: float) -> void:
	if chassis == null or delta <= 0.0:
		return
	var v := chassis.linear_velocity
	if chassis.freeze:
		_sw_af = lerpf(_sw_af, 0.0, 0.3)
		_sw_al = lerpf(_sw_al, 0.0, 0.3)
	else:
		var a_loc: Vector3 = chassis.global_transform.basis.inverse() * ((v - _sw_v0) / delta)
		var k := 1.0 - exp(-delta * 12.0)
		_sw_af = lerpf(_sw_af, clampf(a_loc.z, -SWAY_ACC_CLAMP, SWAY_ACC_CLAMP), k)
		_sw_al = lerpf(_sw_al, clampf(a_loc.x, -SWAY_ACC_CLAMP, SWAY_ACC_CLAMP), k)
	_sw_v0 = v
	if chassis.freeze or car == null:
		return
	var gr: int = int(car.get("_grounded")) if car.get("_grounded") != null else 4
	if gr <= 0:
		_sw_air += delta
		_sw_vy_min = minf(_sw_vy_min, v.y)
	else:
		if _sw_air > 0.25 and _sw_vy_min < -3.0:   # landing after a jump: the shock absorbers take the fall and push back
			sway_kick(0.0, 0.0, _sw_vy_min * SWAY_LAND_K)
		_sw_air = 0.0
		_sw_vy_min = 0.0


func _tick_sway(delta: float) -> void:
	if model == null or not is_instance_valid(model):
		return
	var dt := minf(delta, 0.05)
	var pt := clampf(-_sw_af * SWAY_PITCH_PER_ACC, -SWAY_PITCH_MAX, SWAY_PITCH_MAX)
	var rt := clampf(_sw_al * SWAY_ROLL_PER_ACC, -SWAY_ROLL_MAX, SWAY_ROLL_MAX)
	if not _sw_on and absf(pt) < 0.002 and absf(rt) < 0.002:
		return
	var w2 := SWAY_FREQ * SWAY_FREQ
	var c2 := 2.0 * SWAY_DAMP * SWAY_FREQ
	_sw_pv += (w2 * (pt - _sw_p) - c2 * _sw_pv) * dt
	_sw_p += _sw_pv * dt
	_sw_rv += (w2 * (rt - _sw_r) - c2 * _sw_rv) * dt
	_sw_r += _sw_rv * dt
	_sw_yv += (w2 * (0.0 - _sw_y) - c2 * _sw_yv) * dt
	_sw_y = clampf(_sw_y + _sw_yv * dt, -SWAY_HEAVE_MAX, SWAY_HEAVE_MAX)
	var calm := absf(_sw_p) < 0.0008 and absf(_sw_r) < 0.0008 and absf(_sw_pv) < 0.01 and absf(_sw_rv) < 0.01 and absf(_sw_y) < 0.0005 and absf(_sw_yv) < 0.01 and absf(pt) < 0.002 and absf(rt) < 0.002
	if calm:
		_sw_p = 0.0
		_sw_r = 0.0
		_sw_pv = 0.0
		_sw_rv = 0.0
		_sw_y = 0.0
		_sw_yv = 0.0
		if _sw_on:
			_sw_on = false
			_apply_crumple_visual()   # settle exactly at rest
		return
	_sw_on = true
	_apply_crumple_visual()
