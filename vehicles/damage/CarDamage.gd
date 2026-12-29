class_name CarDamage
extends "res://vehicles/damage/core/CarDamageNet.gd"
## Breakable visible car parts (bumper / rear step / hood / trunk / mirrors / doors / spoiler). One child node on the car. ALL four player cars (CFG).
## The Nissan parts are real nodes of the glb ("Part_*", made by the offline split of nissan_4x4.glb). The other cars use the nodes their glb already
## has (doors, Supra hood + trunk, spoilers) and CarDamage.prepare() cuts the rest out of their meshes at load time (BMW bumpers + hood,
## Challenger front / rear fascia + mirrors) so no new asset is needed. If a car has no part at all, this node removes itself.
## Hits: a bullet adds a SHOCK LOAD to the nearest anchor of the part it touched. The load fades (DECAY) so one bullet or a slow trickle
## does nothing, a burst adds up and breaks the anchor. A small share of every hit stays for good (fatigue). Crashes and blasts add load too.
## A part with 2 anchors (bumper, step) loses ONE side first: it hangs from the other side, and falls only when that one breaks too.
## The hood pops up on its hinge when the latch breaks and flies off when the hinge breaks. A mirror droops, then falls. The door has one anchor.
## Broken parts become cheap RigidBody3D debris (no collision with the car, the player or bullets).
## PASSENGER DOOR: the Nissan and Challenger glb have only a Driver_Door node (the passenger side is part of the body meshes). prepare() cuts a
## "Passenger_Door" out of them with the "mirror" carve: the body is symmetric and the driver side already has a hole where its door is, so
## every body triangle inside the MIRRORED door box that has NO twin on the driver side belongs to the door (the frame triangles have a twin and stay).
## The BMW (Passenger_Door) and the Supra (DoorRF) have the node in their glb already. The doors never swing (Car.gd only moves the driver's): they break off.
##
## التنظيم: بيانات كل سيارة في vehicles/cars/<id>/<id>_damage.gd، والمحرك المشترك في damage/core/ (سلسلة extends، آخرها هذا الملف).


static func attach(c: Node3D, m: Node3D, body: RigidBody3D, id: String) -> CarDamage:
	if not CFG.has(id) or c == null or m == null or body == null:
		return null
	var d := CarDamage.new()
	d.name = "CarDamage"
	d.car = c
	d.model = m
	d.chassis = body
	d.car_id = id
	d.max_hp = float(CARS[id].MAX_HP)
	d.hp = d.max_hp
	c.add_child(d)
	return d


func _ready() -> void:
	var cfg: Dictionary = CFG[car_id]
	var inv_model := model.global_transform.affine_inverse()
	for pname in cfg:
		var c: Dictionary = cfg[pname]
		var node := model.find_child(pattern_of(String(pname), c), true, false) as Node3D
		if node == null:
			continue
		var box := _local_box(node)
		if box.size.length() < 0.001:
			continue
		# the part's place in MODEL space (x sideways, y up, z forward) whatever way its own node is turned / scaled in the glb:
		# anchors, hit distances and the hanging pose all work in model space and are converted to the node's space here
		var to_model: Transform3D = inv_model * node.global_transform
		var mbox := _model_box(node, inv_model)
		if mbox.size.length() < 0.001:
			continue
		var from_model := to_model.affine_inverse()
		var anchors: Array = []
		for a in c["anchors"]:
			var n: Vector3 = a["n"]
			var lim := float(a["limit"]) * float(KIND_STRENGTH.get(String(c.get("kind", "")), STRENGTH))
			if not bool(CARS[car_id].BUMPERS_BREAK) and String(pname).contains("Bumper"):
				lim = INF   # unbreakable bumper: the load can never reach the limit
			anchors.append({"n": n, "pos": from_model * (mbox.position + mbox.size * n), "limit": lim, "load": 0.0, "wear": 0.0,
				"dead": false, "after": int(a.get("after", -1))})
		var to_car := car.global_transform.affine_inverse() * node.global_transform
		var cbox := AABB(to_car * box.get_endpoint(0), Vector3.ZERO)
		for ei in range(1, 8):
			cbox = cbox.expand(to_car * box.get_endpoint(ei))   # the part's place in car space (a hole there once the part is gone)
		_parts.append({"name": String(pname), "car_box": cbox, "node": node, "cfg": c, "kind": String(c["kind"]), "box": box, "mbox": mbox, "to_model": to_model,
			"rest": node.transform, "anch": anchors, "loose": 0.0, "t": randf() * 6.0, "gone": false, "posed": false, "ang": 0.0, "vel": 0.0})
		if c.has("seg"):
			_find_segments(_parts.back())
	if _parts.is_empty() and not cfg.is_empty():
		push_warning("CarDamage: the model has no breakable parts (car " + car_id + "): damage is off")
		queue_free()
		return
	const EngineBay := preload("res://vehicles/damage/CarEngineBay.gd")
	var bay_src: Node3D = EngineBay.take(model)   # the glb's "EngineBay" node stays out of the tree until the hood opens
	if bay_src != null:
		for p in _parts:
			if String(p["kind"]) == "hood" and String(p["name"]).ends_with("Hood"):
				_bay = EngineBay.new()
				_bay.name = "CarEngineBay"
				model.add_child(_bay)
				_bay.setup(model, chassis, car_id, p, bay_src)
				break
		if _bay == null:
			bay_src.free()   # no hood that can open: the parts are never shown
	# the BMW / Challenger glbs now carry the Supra's engine as a real node ("EngineCopy", baked into the model): no runtime copy any more
	chassis.set_meta("car_damage", self)


func _physics_process(delta: float) -> void:
	_keep_debris_above_ground()
	if chassis == null:
		return
	_sample_sway(delta)
	if not chassis.freeze:
		if bool(CARS[car_id].SOFT_BODY):
			_ensure_soft()
		elif _deformer == null:
			_ensure_deformer()
	var hv := Vector3(chassis.linear_velocity.x, 0.0, chassis.linear_velocity.z)
	var pv_flat := Vector3(_prev_v.x, 0.0, _prev_v.z)
	var lost := (pv_flat - hv).length()   # how much speed one step took away (a wall does, a bump or a kerb does not)
	_prev_v = chassis.linear_velocity
	if chassis.freeze or chassis.get_contact_count() <= 0 or lost < CRASH_MIN_DV:
		return
	var st: PhysicsDirectBodyState3D = PhysicsServer3D.body_get_direct_state(chassis.get_rid())
	if st == null:
		return
	var mass := maxf(chassis.mass, 1.0)
	var imps: Array[float] = []
	var poss: Array[Vector3] = []
	var tot := 0.0
	for i in st.get_contact_count():
		if st.get_contact_local_normal(i).y >= 0.35:
			continue   # road / slope under the car
		var dv := st.get_contact_impulse(i).length() / mass
		imps.append(dv)
		poss.append(st.get_contact_local_position(i))
		tot += dv
	if tot <= CRASH_FREE_DV:
		return
	var total := (tot - CRASH_FREE_DV) * CRASH_GAIN
	sway_crash(hv - pv_flat)   # the hit shakes the shock absorbers (section 5)
	_originated = true
	_lose_hp(lost * HP_PER_MS, false)   # by the speed lost in the hit
	var dir := chassis.linear_velocity.normalized()
	var n_ev := mini(imps.size(), 8)
	var ev_pos := PackedVector3Array()
	var ev_f := PackedFloat32Array()
	for i in imps.size():
		var f_i := total * imps[i] / tot
		_hit_world(poss[i], dir, f_i)
		_crumple_add(poss[i], f_i, hv - pv_flat)
		if i < n_ev:
			ev_pos.append(poss[i])
			ev_f.append(f_i)
	_crush_from_forces(ev_pos, ev_f, hv - pv_flat)   # the real crush of the body mesh (CarDeform.gd)
	var lan = _lan()
	if lan != null and lan.has_method("send_car_crash"):
		lan.call("send_car_crash", car, lost * HP_PER_MS, ev_pos, dir, ev_f)   # the other devices replay the same crash on their copy


# ───────────── pose (hanging parts) ─────────────

func _process(delta: float) -> void:
	_tick_fire(delta)
	_tick_crumple(delta)
	_tick_sway(delta)
	var spd := chassis.linear_velocity.length() if chassis != null else 0.0
	_tick_segments(delta, spd)
	_tick_wheel_shake(delta, spd)
	if chassis != null and delta > 0.0:
		var vn := chassis.linear_velocity
		_acc = _acc.lerp(((vn - _v_prev) / delta).limit_length(20.0), minf(1.0, delta * 8.0))
		_v_prev = vn
		if _smoke == null and dent[0] > 0.45 and String(CARS[car_id].DEBRIS_GLB) == "" and car != null and chassis.has_meta("body_box"):
			var bb: AABB = chassis.get_meta("body_box")
			_smoke = CrashDebris.engine_smoke(chassis, Vector3(bb.get_center().x, bb.get_center().y + bb.size.y * 0.1, bb.end.z - 0.5))
	var fade := exp(-DECAY * delta)
	for p in _parts:
		if p["gone"]:
			continue
		var stress := 0.0
		var dead := 0
		for a in p["anch"]:
			a["load"] = float(a["load"]) * fade
			if a["dead"]:
				dead += 1
			else:
				stress = maxf(stress, clampf((float(a["load"]) + float(a["wear"])) / float(a["limit"]), 0.0, 1.0))
		p["loose"] = move_toward(float(p["loose"]), 1.0 if dead > 0 else 0.0, delta * 2.5)
		if String(p["kind"]) == "door" and dead == 0 and String(p["name"]).contains("Door"):
			if stress >= SPRUNG_AT and not p.get("sprung", false):
				p["sprung"] = true   # the latch gave way: the door stays on its hinges and swings
				p["ang"] = 0.12
				p["vel"] = 1.2
			if p.get("sprung", false):
				_swing_door(p, delta)
				continue
		if dead == 0 and stress < 0.3 and not p["posed"]:
			continue
		if String(p["kind"]) == "hood" and not bool((p["cfg"] as Dictionary).get("flip", false)) and spd > HOOD_BREAK_SPEED and (p["anch"] as Array)[0]["dead"] and not (p["anch"] as Array)[1]["dead"]:
			var wind := -chassis.linear_velocity.normalized() if chassis != null else Vector3.BACK
			_break_anchor(p, 1, (wind + Vector3.UP * 0.7).normalized(), 500.0)   # the open hood is torn off by the wind
			continue
		_pose(p, delta, spd, stress)


## Put every part back (nothing calls this yet: for the garage / respawn).
## Anything to repair: health below full, a part broken off / hanging loose.
func is_damaged() -> bool:
	if hp < max_hp - 0.01 or exploded or burning:
		return true
	for d in dent:
		if d > 0.001:
			return true
	for p in _parts:
		if p["gone"] or float(p["loose"]) > 0.0:
			return true
		for sg in p.get("segs", []):
			if int(sg["state"]) > 0:
				return true
		for a in p["anch"]:
			if a["dead"]:
				return true
	return false


func repair() -> void:
	if car != null and car.has_method("fix_headlights"):
		car.call("fix_headlights")
	if not _replay:
		var lan = _lan()
		if lan != null and lan.has_method("send_car_repair"):
			lan.call("send_car_repair", car)
		_originated = false
		_got_remote = false
	hp = max_hp
	burning = false
	exploded = false
	_stop_fire()
	for i in 4:
		dent[i] = 0.0
		wheel_dmg[i] = 0.0
	eng_dmg = 0.0
	lost_kg = 0.0
	lost_moment = Vector3.ZERO
	gone_n = 0
	if is_instance_valid(_smoke):
		_smoke.queue_free()
	_smoke = null
	var scr: Node = car.get_node_or_null("ScrapeFx") if car != null else null
	if scr != null:
		scr.call("clear")
	if _deformer != null:
		_deformer.reset()   # the body mesh is smooth again
	_hide_inner()
	if _soft != null:
		_soft.reset()
	if _bay != null:
		_bay.repair()
	_loose.reset()
	CarShards.clear()
	for rb in _mine:   # the thrown doors / bumper pieces of THIS car go back on it
		if is_instance_valid(rb):
			_debris.erase(rb)
			(rb as Node).queue_free()
	_mine.clear()
	wrecked = false
	wheel_shift = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
	_pulse_t = PULSE_TIME
	_restore_shapes()   # ... and the collision shapes are as long as before
	if car != null and car.has_method("_restore_wheels"):
		car.call("_restore_wheels")
	_crumple_sync()
	_seg_pending.clear()
	for p in _parts:
		p["gone"] = false
		_reset_segments(p)
		if p.get("sprung", false):
			p["sprung"] = false
			if String(p["name"]) == "Driver_Door" and car.has_method("set_door"):
				car.call("set_door", 0.0)
			else:
				(p["node"] as Node3D).transform = p["rest"]
		p["loose"] = 0.0
		p["posed"] = false
		for a in p["anch"]:
			a["dead"] = false
			a["load"] = 0.0
			a["wear"] = 0.0
		var node: Node3D = p["node"]
		node.visible = true
		_show_extras(String(p["name"]), true)
		p["ang"] = 0.0
		p["vel"] = 0.0
		_set_shape(String(p["name"]), true)
		if p["kind"] != "door":
			node.transform = p["rest"]
	var gl: Node = car.get_node_or_null("CarGlass") if car != null else null
	if gl != null and gl.has_method("repair"):
		gl.call("repair")   # new windows
	var ex: Node = car.get_node_or_null("ExhaustFx") if car != null else null
	if ex != null and ex.has_method("show_tubes"):
		ex.call("show_tubes")
