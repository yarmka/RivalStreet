extends "res://vehicles/damage/core/CarDamageWear.gd"
## CarDamage: القطع: المفاصل، التدلي، الأبواب، تكسر الصدامات.


func _load_part(p: Dictionary, lp: Vector3, force: float, dir: Vector3) -> void:
	if p.has("segs") and force > SEG_BULLET_MAX:
		return   # a crash load: the pieces break by themselves (_stage_segments)
	var anchors: Array = p["anch"]
	var b: AABB = p["mbox"]
	var mp: Vector3 = (p["to_model"] as Transform3D) * lp
	var un := Vector3.ZERO
	for k in 3:
		un[k] = (mp[k] - b.position[k]) / maxf(b.size[k], 0.001)
	var ws: Array[float] = []
	var tot := 0.0
	for i in anchors.size():
		var a: Dictionary = anchors[i]
		var w := 0.0
		var after := int(a["after"])
		if not a["dead"] and (after < 0 or bool((anchors[after] as Dictionary)["dead"])):
			w = 1.0 / pow(0.04 + un.distance_squared_to(a["n"]), 2.0)
		ws.append(w)
		tot += w
	if tot <= 0.0:
		return
	for i in anchors.size():
		if ws[i] <= 0.0 or p["gone"]:
			continue
		var a: Dictionary = anchors[i]
		var dmg := force * ws[i] / tot
		a["load"] += dmg
		a["wear"] += dmg * WEAR_SHARE
		if float(a["load"]) + float(a["wear"]) >= float(a["limit"]):
			_break_anchor(p, i, dir, force)


func _break_anchor(p: Dictionary, ai: int, dir: Vector3, force: float) -> void:
	var a: Dictionary = (p["anch"] as Array)[ai]
	a["dead"] = true
	var alive := 0
	for x in p["anch"]:
		if not x["dead"]:
			alive += 1
	var node: Node3D = p["node"]
	var wp: Vector3 = node.global_transform * (a["pos"] as Vector3)
	CollisionSparks.burst(get_tree().current_scene, wp, Vector3.UP, 1.0)
	if alive == 0:
		_detach(p, dir, force)
	elif String(p["kind"]) == "bar":
		_set_shape(String(p["name"]), false)   # a part that hangs by one side is no longer solid


func _find_segments(p: Dictionary) -> void:
	var list: Array = []
	for ch in (p["node"] as Node3D).get_children():
		var n := ch as Node3D
		if n == null or not String(n.name).begins_with("Seg_"):
			continue
		var box := _local_box(n)
		if box.size.length() < 0.001:
			continue
		list.append({"name": String(n.name), "node": n, "box": box, "rest": n.transform, "state": 0, "t": randf() * 6.0})
	if not list.is_empty():
		p["segs"] = list


func _stage_segments(p: Dictionary, world_pos: Vector3, push_dir: Vector3, dv: float) -> void:
	var th: Array = (p["cfg"] as Dictionary)["seg"]
	var node: Node3D = p["node"]
	var box: AABB = p["box"]
	var lp: Vector3 = node.global_transform.affine_inverse() * world_pos
	var on_part: bool = (node.global_transform * lp.clamp(box.position, box.end)).distance_to(world_pos) < SEG_FAR
	for s in p["segs"]:
		if int(s["state"]) >= 2:
			continue
		var sn: Node3D = s["node"]
		var sb: AABB = s["box"]
		var sl: Vector3 = sn.global_transform.affine_inverse() * world_pos
		var k: float = 1.0 - smoothstep(SEG_NEAR, SEG_FAR, (sn.global_transform * sl.clamp(sb.position, sb.end)).distance_to(world_pos))
		if on_part:
			k = maxf(k, SEG_FRAME_SHARE)
		var v: float = dv * k
		if v >= float(th[1]) or (int(s["state"]) == 1 and v >= float(th[0])):
			s["state"] = 2
			_seg_pending.append({"part": p, "seg": s, "dir": push_dir.normalized(), "force": v * 40.0, "wait": 2})
		elif v >= float(th[0]) and int(s["state"]) == 0:
			s["state"] = 1
			CollisionSparks.burst(get_tree().current_scene, world_pos, Vector3.UP, 0.6)


## A cracked piece is a loose plate on a hinge (the break line): gravity and the road's bumps swing it, it sags more the longer you drive,
## and when its end reaches the road it drags and throws sparks.
func _pose_segment(p: Dictionary, s: Dictionary, spd: float, delta: float) -> void:
	var node: Node3D = s["node"]
	var b: AABB = s["box"]
	var c := b.get_center()
	var nm := String(s["name"])
	var piv := Vector3(c.x, b.end.y, c.z)
	var tip := Vector3(c.x, b.position.y, c.z)   # the lowest far corner
	var axis := Vector3.RIGHT
	var turn := 1.0
	var base := SEG_DROOP
	var reach := b.size.x
	if nm == "Seg_L":      # hangs on its inner end, the outer corner drops
		piv.x = b.position.x
		tip.x = b.end.x
		axis = Vector3.BACK
		turn = -1.0
	elif nm == "Seg_R":
		piv.x = b.end.x
		tip.x = b.position.x
		axis = Vector3.BACK
	elif nm == "Seg_C":
		var front := String(p["name"]).ends_with("F")
		piv.z = b.position.z if front else b.end.z
		tip.z = b.end.z if front else b.position.z
		turn = 1.0 if front else -1.0
		reach = b.size.z
	else:                   # a skirt: hangs on the middle, the far end drops
		var fwd := nm == "Seg_F"
		piv.z = b.position.z if fwd else b.end.z
		tip.z = b.end.z if fwd else b.position.z
		turn = 1.0 if fwd else -1.0
		base = SEG_DROOP_SKIRT
		reach = b.size.z
	var moved := piv
	var tip_off := Vector3.ZERO
	var to_model: Transform3D = model.global_transform.affine_inverse() * (p["node"] as Node3D).global_transform
	if _soft != null:   # the frame moved with the crash: the hinge goes with it
		moved += to_model.basis.inverse() * _soft.sample(to_model * piv)
		tip_off = _soft.sample(to_model * tip)
	var ground: float = (model.global_transform.affine_inverse() * car.global_position).y
	var low: float = (to_model * tip).y + tip_off.y - ground
	var most := asin(clampf(low / maxf(reach, 0.1), 0.02, 0.55))
	# pendulum
	s["sag"] = minf(1.0, float(s.get("sag", 0.0)) + delta * spd * 0.006)
	var target := lerpf(minf(base, most), most, float(s["sag"]))
	var dt := minf(delta, 0.033)
	var ang := float(s.get("ang", 0.0))
	var vel := float(s.get("vel", 2.2))
	var bumps := -_acc.y * 0.28 + sin(float(s["t"]) * 1.7) * clampf(spd * 0.09, 0.0, 2.2)
	vel += ((target - ang) * 55.0 - vel * 4.0 + bumps) * dt
	ang += vel * dt
	var dragging := false
	if ang >= most:
		ang = most
		vel = -absf(vel) * 0.45
		dragging = true
	elif ang < 0.0:
		ang = 0.0
		vel = absf(vel) * 0.3
	s["ang"] = ang
	s["vel"] = vel
	var rot := Basis(axis, ang * turn)
	node.transform = Transform3D(rot, moved - rot * moved)
	if dragging and spd > 4.0 and Time.get_ticks_msec() - int(s.get("spark_ms", 0)) > 90:
		s["spark_ms"] = Time.get_ticks_msec()
		var at: Vector3 = node.global_transform * (tip + to_model.basis.inverse() * tip_off)
		CollisionSparks.burst(get_tree().current_scene, at, Vector3.UP, clampf(spd / 25.0, 0.25, 0.8))


func _tick_wheel_shake(delta: float, spd: float) -> void:
	var worst := maxf(maxf(wheel_dmg[0], wheel_dmg[1]), maxf(wheel_dmg[2], wheel_dmg[3]))
	if worst < 0.3 or spd < 6.0:
		return
	_shake_t += delta * minf(spd * 2.4, 48.0)
	var k := (worst - 0.3) * clampf((spd - 6.0) / 14.0, 0.0, 1.0)
	sway_kick(0.0, sin(_shake_t * 0.5) * 0.028 * k, sin(_shake_t) * 0.05 * k)


func _tick_segments(delta: float, spd: float) -> void:
	var i := _seg_pending.size() - 1
	while i >= 0:
		var e: Dictionary = _seg_pending[i]
		e["wait"] = int(e["wait"]) - 1
		if int(e["wait"]) <= 0 and (_soft == null or not _soft.busy()):
			_seg_pending.remove_at(i)
			_drop_segment(e["part"], e["seg"], e["dir"], float(e["force"]))
		i -= 1
	for p in _parts:
		if p["gone"] or not p.has("segs"):
			continue
		for s in p["segs"]:
			if int(s["state"]) != 1:
				continue
			if spd > SEG_FALL_SPEED:
				s["state"] = 2
				_drop_segment(p, s, (-chassis.linear_velocity).normalized(), 250.0)
				continue
			s["t"] = float(s["t"]) + delta * (6.0 + spd)
			_pose_segment(p, s, spd, delta)


func _drop_segment(p: Dictionary, s: Dictionary, dir: Vector3, force: float) -> void:
	var node: Node3D = s["node"]
	if p["gone"] or not node.visible:
		return
	var mass := float(p["cfg"]["mass"]) / float((p["segs"] as Array).size())
	lost_kg += mass
	lost_moment += (p["car_box"] as AABB).get_center() * mass
	_show_inner()
	_throw(node, mass, "bar", dir, force)
	_lose_nested(node)
	CollisionSparks.burst(get_tree().current_scene, node.global_transform * (s["box"] as AABB).get_center(), Vector3.UP, 0.8)
	_after_segment_lost(p, s)


func _after_segment_lost(p: Dictionary, s: Dictionary) -> void:
	var left := 0
	for x in p["segs"]:
		if int(x["state"]) < 2:
			left += 1
	if left == 0:
		p["gone"] = true
		gone_n += 1
		_on_part_gone(String(p["name"]))
	if left == 0 or String(s["name"]) == "Seg_C":
		_set_shape(String(p["name"]), false)


func _reset_segments(p: Dictionary) -> void:
	for s in p.get("segs", []):
		s["state"] = 0
		s["ang"] = 0.0
		s["vel"] = 2.2
		s["sag"] = 0.0
		var n: Node3D = s["node"]
		n.visible = true
		n.transform = s["rest"]


## A door with a broken latch: it is thrown open / shut by the car's braking, speed-up and cornering, slams and bounces.
func _swing_door(p: Dictionary, delta: float) -> void:
	if chassis == null or car == null or delta <= 0.0:
		return
	var v := chassis.linear_velocity
	if bool(car.get("_busy")) or bool(car.get("_pass_busy")):
		return   # getting in / out: the boarding animation owns the door
	var moving := v.length() >= 1.5
	if not moving and absf(float(p["vel"])) < 0.05:
		return   # standing and at rest
	var mbox: AABB = p["mbox"]
	var s := 1.0 if mbox.get_center().x > 0.0 else -1.0
	var acc: Vector3 = chassis.global_basis.inverse() * _acc
	var f := clampf(float(p["ang"]), 0.0, 1.0)
	var vel := float(p["vel"])
	# braking (deceleration along +z) throws it shut / open about its front hinge, a turn pushes it out, the air pushes it shut
	var torque := clampf(-acc.z * 0.22, -4.0, 4.0) + clampf(-acc.x * s * 0.3, -3.0, 3.0) - 0.004 * v.length_squared() * f + randf_range(-0.6, 0.6)
	if not moving:
		torque = 0.0
	vel = (vel + torque * delta) * exp(-(0.8 if moving else 2.2) * delta)
	f += vel * delta
	if f <= 0.0:
		f = 0.0
		vel = absf(vel) * 0.45   # slams and bounces back
	elif f >= 1.0:
		f = 1.0
		vel = -absf(vel) * 0.3
	p["ang"] = f
	p["vel"] = vel
	if String(p["name"]) == "Driver_Door" and car.has_method("set_door"):
		car.call("set_door", f)
		return
	var node: Node3D = p["node"]
	var rest: Transform3D = p["rest"]
	var par: Transform3D = (p["to_model"] as Transform3D) * rest.affine_inverse()   # parent space -> model space
	var hinge := Vector3(lerpf(mbox.position.x, mbox.end.x, 0.5), 0.0, mbox.end.z)
	var rot := Transform3D(Basis.IDENTITY, hinge) * Transform3D(Basis(Vector3.UP, deg_to_rad(-62.0) * f * s), Vector3.ZERO) * Transform3D(Basis.IDENTITY, -hinge)
	node.transform = par.affine_inverse() * rot * par * rest


func _pose(p: Dictionary, delta: float, spd: float, stress: float) -> void:
	var node: Node3D = p["node"]
	var kind: String = p["kind"]
	if kind == "door":
		return   # Car.gd owns the door transform
	p["t"] = float(p["t"]) + delta * (3.0 + spd * 0.5)
	var wob := sin(float(p["t"]) * 2.3) * clampf(spd * 0.012, 0.0, 0.4)
	var loose := float(p["loose"])
	var rest: Transform3D = p["rest"]
	var tm: Transform3D = p["to_model"]
	var bn: Basis = tm.basis.orthonormalized()
	var anchors: Array = p["anch"]
	var h := Vector3.ZERO
	var br := Basis.IDENTITY
	if kind == "bar":
		var s := 0.0
		if anchors[0]["dead"] and not anchors[1]["dead"]:
			s = 1.0          # the +X end is loose: it hangs from the -X end
			h = anchors[1]["pos"]
		elif anchors[1]["dead"] and not anchors[0]["dead"]:
			s = -1.0
			h = anchors[0]["pos"]
		if s == 0.0:
			return
		# a bar hanging from ONE end can only sag until its free end touches the road, so the sag is capped by the hinge height
		# (before: it swung down to 38 deg and ended up under the ground or floating without a reason)
		var mbox: AABB = p["mbox"]
		var hinge_y: float = (tm * h).y
		var reach := maxf(mbox.size.x, 0.1)
		var max_ang := asin(clampf((hinge_y - GROUND_CLEAR) / reach, 0.05, 1.0))
		var tgt := max_ang * (0.55 + 0.45 * loose)
		var dt := minf(delta, 0.033)
		var vel := float(p["vel"])
		var ang := float(p["ang"])
		if not bool(p["posed"]):
			vel += 3.0   # the other end has just snapped: it whips down
		vel += ((tgt - ang) * 40.0 - vel * 6.0) * dt   # a small spring + damper: it swings once when the other side snaps, then rests
		ang += vel * dt
		if ang > max_ang:
			ang = max_ang   # it hits the road and bounces
			vel = -absf(vel) * 0.35
		elif ang < 0.0:
			ang = 0.0
			vel = absf(vel) * 0.3
		p["scrape"] = ang >= max_ang * 0.97
		p["vel"] = vel
		p["ang"] = ang
		var swing := wob * 0.10 * (1.0 - ang / maxf(max_ang, 0.01) * 0.6)
		var roll := -s * clampf(ang + swing, 0.0, max_ang)
		var yaw := -s * float(p["cfg"]["dir_z"]) * (0.03 + 0.09 * loose) + wob * 0.03
		br = Basis(Vector3(0, 0, 1), roll) * Basis(Vector3(0, 1, 0), yaw)
	elif kind == "hood":
		h = anchors[1]["pos"]
		var ang := stress * 0.05 * sin(float(p["t"]) * 9.0)
		if anchors[0]["dead"]:
			# a hood with a broken latch is a hinged plate: the wind lifts it, gravity closes it, it bounces off its two stops
			var hdt := minf(delta, 0.033)
			var ha := float(p.get("hang", 0.0))
			var hv := float(p.get("hvel", 0.0))
			if not bool(p.get("hopen", false)):
				p["hopen"] = true
				hv = 1.5 + spd * 0.15   # the crash itself throws it up
			hv += (spd * spd * 0.03 * (0.4 + 0.6 * loose) - 2.5 * cos(ha) - hv * 1.2) * hdt
			ha += hv * hdt
			if ha > HOOD_MAX_OPEN:
				ha = HOOD_MAX_OPEN
				hv = -absf(hv) * 0.3
			elif ha < 0.04:
				ha = 0.04
				hv = absf(hv) * 0.25 if absf(hv) > 0.2 else 0.0
			p["hang"] = ha
			p["hvel"] = hv
			ang = ha
		br = Basis(Vector3(1, 0, 0), ang if bool(p["cfg"].get("flip", false)) else -ang)   # a trunk lid is hinged at the front: it lifts the other way
	else:   # single: droops about its base with the stress
		h = anchors[0]["pos"]
		br = Basis(Vector3(0, 0, 1), float(p["cfg"]["sign"]) * lerpf(0.0, 0.8, stress * stress) + wob * 0.05)
	p["posed"] = true
	var brl: Basis = bn.inverse() * br * bn   # the turn was worked out in model axes: the same turn in the node's own axes
	node.transform = rest * Transform3D(Basis.IDENTITY, h) * Transform3D(brl, Vector3.ZERO) * Transform3D(Basis.IDENTITY, -h)
	if kind == "bar" and bool(p.get("scrape", false)) and spd > 5.0 and Time.get_ticks_msec() - int(p.get("spark_ms", 0)) > 120:
		p["spark_ms"] = Time.get_ticks_msec()   # a hanging bumper dragging on the road throws sparks
		var free_a: Dictionary = anchors[0] if anchors[0]["dead"] else anchors[1]
		CollisionSparks.burst(get_tree().current_scene, node.global_transform * (free_a["pos"] as Vector3), Vector3.UP, 0.5)
