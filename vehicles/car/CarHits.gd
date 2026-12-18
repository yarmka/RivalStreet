extends "res://vehicles/car/CarForces.gd"
## ضربات السيارة: كشف التصادم (جدار / سيارة) وردة فعله (صوت، شرر، اهتزاز الكاميرا، فقدان التحكم، امتصاص الجدار) + تجاوز سيارات المرور / الشرطة
## للمحرك (CrashPhysics يحل الزوج) + الاصطدام أونلاين بين لاعبين. الحسابات المشتركة في vehicles/physics/ImpactModel.gd و CrashPhysics.gd.

var _kin_ex: Dictionary = {}   # instance id -> kinematic car this chassis ignores in the ENGINE (CrashPhysics.rb_vs_body solves the pair)
var _kin_ex_t := 0.0


## One physics tick of hit detection. The strength of a hit = its CLOSING speed (m/s): CrashPhysics measures it exactly for a car-to-car hit;
## a wall hit is read from the speed change of the step (a sudden loss of speed in ONE step = a wall / car / object, the brakes cannot do that).
func _detect_hits(delta: float, xf: Transform3D, vel: Vector3, aspd: float) -> void:
	var fwd := xf.basis.z
	var hv := Vector3(vel.x, 0.0, vel.z)
	_crash_cd = maxf(_crash_cd - delta, 0.0)
	var side_touch: bool = _side_contact()
	_contact_t = 0.2 if side_touch else maxf(_contact_t - delta, 0.0)
	_online_hits(delta)
	var dvh := hv - _hv_prev
	var closing := 0.0
	var fdir := Vector3.ZERO   # the direction the obstacle pushed this car
	var from_car := false
	var hf: int = int(chassis.get_meta("hit_f", -100))
	if hf != _hit_f_seen and Engine.get_physics_frames() - hf <= 4:
		_hit_f_seen = hf
		closing = float(chassis.get_meta("hit_closing", 0.0))
		fdir = chassis.get_meta("hit_dir", Vector3.ZERO)
		from_car = closing >= 2.0
	if not from_car and _contact_t > 0.0 and dvh.length() > 3.0:
		closing = ImpactModel.closing_from_dv(dvh.length(), CrashPhysics.E_WALL)
		fdir = dvh.normalized()
	if _crash_cd <= 0.0 and closing >= 2.0 and _crash != null:
		var s_hit := clampf((closing - 2.0) / 12.0, 0.0, 1.0)
		_net_crash_s = s_hit
		_net_crash_n += 1
		_crash.play_hit(_net_crash_s)
		_crash_sparks(_net_crash_s)
		if not from_car and _drive and not _remote and not chassis.freeze:
			_wall_absorb(fdir, closing)   # a wall does not bounce a real car back: the body crumples and keeps the energy
		var lat := fdir.dot(xf.basis.x)
		var frontal := clampf(-fdir.dot(fwd), 0.0, 1.0)
		if from_car and _dmg != null and is_instance_valid(_dmg):
			_dmg.sway_crash(fdir * closing * 0.6)   # a car hit shakes the shock absorbers (walls do it in CarDamage)
		if _drive and not _remote and state == S.SEATED:
			var cp_hit := _player()
			if cp_hit != null:   # the camera takes the hit: stronger with the closing speed, a side hit shakes more, the kick goes the way it was pushed
				cp_hit.add_trauma((0.18 + 0.62 * s_hit) * (1.0 + 0.18 * absf(lat)), fdir)
			_ctl_s = s_hit   # ... and the wheel is torn out of the driver's hands for a moment (steer / power in the driving code)
			_ctl_lat = clampf(lat, -1.0, 1.0)
			_ctl_front = frontal
			_ctl_total = 0.35 + 0.8 * s_hit
			_ctl_t = _ctl_total
		_crash_cd = 0.35
	_hv_prev = hv
	if _crash != null:
		_crash.scrape(delta, side_touch, aspd)   # body sliding along a wall / kerb


## A kinematic body has infinite mass for the engine, so letting the engine solve a hit with it made every car hit feel like a wall. While this
## car is driven here, the engine ignores the pair (collision exception) and CrashPhysics.rb_vs_body does the real two-body exchange instead.
## Only cars that actually run that solver on this device are excepted (host traffic cars, police cars): a puppet stays a solid wall.
func _kin_exceptions(delta: float) -> void:
	var active: bool = _drive and not _remote and chassis != null and not chassis.freeze
	if not active:
		if not _kin_ex.is_empty():
			for id in _kin_ex.keys():
				var ob = _kin_ex[id]
				if is_instance_valid(ob):
					chassis.remove_collision_exception_with(ob)
			_kin_ex.clear()
		if chassis != null and chassis.has_meta("kin_solver"):
			chassis.set_meta("kin_solver", false)
		return
	chassis.set_meta("kin_solver", true)
	_kin_ex_t -= delta
	if _kin_ex_t > 0.0:
		return
	_kin_ex_t = 0.08
	var c: Vector3 = chassis.global_position
	var seen: Dictionary = {}
	for g in ["traffic_cars", "police_cars"]:
		for n in get_tree().get_nodes_in_group(g):
			var b := n as PhysicsBody3D
			if b == null or not is_instance_valid(b) or not b.has_method("crash_boxes"):
				continue
			# FIX: PoliceVehicle has no "puppet" property -> b.get("puppet") is null and bool(null) is an invalid call (it threw every 0.08 s = the lag + the police
			# car was never excepted from the engine solver, so it sat inside the player's car). Compare with true instead of casting.
			if b.get("puppet") == true or int(b.get("lod")) >= 2:   # (no TrafficCar type here: it made a cyclic script reference with CarBase)
				continue
			if b.global_position.distance_squared_to(c) > 2500.0:   # 50 m: more than the two cars can close in one tick
				continue
			var id: int = b.get_instance_id()
			seen[id] = true
			if not _kin_ex.has(id):
				chassis.add_collision_exception_with(b)
				_kin_ex[id] = b
	for id in _kin_ex.keys():
		if not seen.has(id):
			var ob = _kin_ex[id]
			if is_instance_valid(ob):
				chassis.remove_collision_exception_with(ob)
			_kin_ex.erase(id)


## Wall hit (engine contact): a real car is plastic, not rubber. Removes most of the rebound (more the harder the hit) and keeps a wall
## from throwing the car into cartwheels. fdir = the direction the wall pushed the car.
func _wall_absorb(fdir: Vector3, closing: float) -> void:
	var f := Vector3(fdir.x, 0.0, fdir.z)
	if f.length_squared() < 0.01:
		return
	f = f.normalized()
	var v: Vector3 = chassis.linear_velocity
	var rebound: float = v.dot(f)
	if rebound > 0.0:
		chassis.linear_velocity = v - f * (rebound * ImpactModel.rebound_cut(closing))
	var av: Vector3 = chassis.angular_velocity
	var rest := Vector3(av.x, 0.0, av.z)
	if rest.length() > 8.0:   # was 5.0: a hard wall hit can now tip / roll the car
		rest = rest.normalized() * 8.0
		chassis.angular_velocity = Vector3(rest.x, av.y, rest.z)


# ───────────── online hits between two players' cars (section 7) ─────────────
## Each device drives its own car; the other player's car is a frozen copy here that never reacts to a hit. A pair that touches is decided
## by ONE device (the car with the smaller node path): it exchanges the impulse for both cars, applies its own half and sends the other car's
## half (Δv, yaw rate, contact point, closing speed) over LanNet; the other device applies it to the real car (net_car_hit). The device that
## does not decide only takes back what the engine's solver did to its car and waits, so a hit is never applied twice.
func _online_hits(delta: float) -> void:
	_oh_cd = maxf(_oh_cd - delta, 0.0)
	if not _drive or _remote or chassis == null or chassis.freeze:
		_oh_prev.clear()
		return
	var now: Dictionary = {}
	for c in get_tree().get_nodes_in_group("cars"):
		if c == self or not bool(c.get("_remote")):
			continue
		var cb = c.get("chassis")
		if cb == null or not (cb as RigidBody3D).freeze or not (cb as Node3D).has_meta("net_vel") or global_position.distance_to((cb as Node3D).global_position) > 9.0:
			continue
		var id: int = c.get_instance_id()
		var fresh: bool = not _oh_prev.has(id)
		var resolver: bool = String(get_path()) < String((c as Node).get_path())
		var hit: Dictionary = CrashPhysics.rb_vs_rb(chassis, cb as RigidBody3D, fresh, resolver)
		if hit.is_empty():
			if _oh_prev.has(id):
				now[id] = true   # still touching, only separating
			continue
		now[id] = true
		if resolver and (fresh or _oh_cd <= 0.0):
			_oh_cd = 0.08
			var root := get_tree().current_scene
			var lan: Node = root.get_node_or_null("MainMenu/LanNet") if root != null else null
			if lan != null and lan.has_method("send_car_pair_hit"):
				lan.call("send_car_pair_hit", c, hit["dv_b"], float(hit["w_b"]), hit["p"], float(hit["closing"]))
	_oh_prev = now


## LanNet: another device decided a hit of this car with its car (see _online_hits): applied once, here, to the real body.
func net_car_hit(dv: Vector2, dw: float, p: Vector2, closing: float) -> void:
	if not _drive or _remote or chassis == null or chassis.freeze:
		return
	CrashPhysics.apply_remote_hit(chassis, dv, dw, p, closing)
