extends "res://vehicles/damage/core/CarDamageParts.gd"
## CarDamage: الصدمة: التشوه، فتح وطيران القطع بقوة الضربة، تحرك العجلات.


func _ensure_soft() -> void:
	if _soft == null and bool(CARS[car_id].SOFT_BODY) and model != null and is_instance_valid(model):
		_soft = CarSoftBody.new()
		_soft.name = "CarSoftBody"
		add_child(_soft)
		_soft.setup(model)


func _soft_crash(world_pos: Vector3, push_dir: Vector3, dv: float) -> void:
	_ensure_soft()
	var glass: Node = chassis.get_meta("car_glass") if chassis.has_meta("car_glass") else null
	if glass != null and is_instance_valid(glass) and glass.has_method("_prepare"):
		glass.call("_prepare")   # the panes must exist before the body bends, so they bend with it
	var inv := model.global_transform.affine_inverse()
	var push_m: Vector3 = (inv.basis * push_dir).normalized()
	_soft.on_piece = _throw_piece.bind(-push_dir)
	var sev: float = _soft.crash(inv * world_pos, push_m, dv, _probe_obstacle(world_pos, push_dir))
	if sev <= 0.0:
		return
	var side := absf(push_m.x) > absf(push_m.z)
	_pulse_t = 0.0
	_pulse_amp = 0.022 * minf(sev, 1.0)
	_pulse_side = side
	_move_wheels(inv * world_pos, push_m, sev)
	_loose.crash(model, world_pos, -push_dir, chassis, dv, CARS[car_id].TRIM)
	_on_crush(world_pos, push_dir, 0.42 * sev, "side" if side else "front", 1.1, 1.4)   # the collision shapes follow
	# real pieces of the panels fly out, and sparks light up the contact
	var zone := "side" if side else ("front" if push_m.z < 0.0 else "rear")
	var scene := get_tree().current_scene
	CarShards.burst(scene, car_id, zone, world_pos, -push_dir, chassis.linear_velocity, dv, _paint_material(), chassis)
	CollisionSparks.burst(scene, world_pos, -push_dir, clampf(sev, 0.4, 1.0))
	var scr: Node = car.get_node_or_null("ScrapeFx")
	if scr != null:
		scr.call("impact", world_pos, sev)


## What did we hit? Short rays across the contact: only the middle ones hit = a pole / tree; most of them = a wall or a car. Its colour is what
## stays on our paint.
func _probe_obstacle(world_pos: Vector3, push_dir: Vector3) -> Dictionary:
	var out := {"pole": false, "radius": 0.0, "half_w": 0.6, "color": Color(0.55, 0.53, 0.5)}
	var flat := Vector3(push_dir.x, 0.0, push_dir.z)
	if flat.length() < 0.01 or not chassis.is_inside_tree():
		return out
	flat = flat.normalized()
	var lat := flat.cross(Vector3.UP).normalized()
	var space := chassis.get_world_3d().direct_space_state
	var hits := 0
	var other: Object = null
	for off in [-0.6, -0.3, 0.0, 0.3, 0.6]:
		var a: Vector3 = world_pos + lat * float(off) + flat * 0.45
		var q := PhysicsRayQueryParameters3D.create(a, a - flat * 1.15, chassis.collision_mask, [chassis.get_rid()])
		var r := space.intersect_ray(q)
		if not r.is_empty():
			hits += 1
			other = r["collider"]
	if hits >= 1 and hits <= 2:
		out["pole"] = true
		out["radius"] = 0.12 + 0.09 * hits
	elif hits >= 3:
		out["half_w"] = 0.3 * hits
	if other != null and other.has_meta("car_damage"):
		var dm = other.get_meta("car_damage")
		if is_instance_valid(dm):
			var m: Material = dm.call("_paint_material")
			if m is BaseMaterial3D:
				out["color"] = (m as BaseMaterial3D).albedo_color
	return out


## a cell the soft body tore out of the skin
func _throw_piece(tris: PackedVector3Array, normals: PackedVector3Array, uvs: PackedVector2Array, material: Material, away: Vector3) -> void:
	if chassis == null:
		return
	var rnd := Vector3(randf_range(-1.6, 1.6), randf_range(0.8, 3.0), randf_range(-1.6, 1.6))
	CarShards.piece(get_tree().current_scene, tris, normals, uvs, material, chassis.linear_velocity * 0.6 + away.normalized() * randf_range(1.0, 3.0) + rnd, chassis)


## The wheels go where the frame took them. A heavy hit on an axle pushes that wheel back and breaks the drive.
func _move_wheels(hit_m: Vector3, push_m: Vector3, sev: float) -> void:
	var scale_m: float = model.global_transform.basis.get_scale().x
	var to_car := car.global_transform.affine_inverse() * model.global_transform
	for i in 4:
		var w := car.get_node_or_null("WheelSteer%d" % i) as Node3D
		if w == null:
			continue
		var at_model: Vector3 = model.global_transform.affine_inverse() * w.global_position
		var bent: Vector3 = to_car.basis * _soft.sample(at_model)
		bent.y = 0.0
		var shift: Vector3 = bent * 0.5
		var front := i < 2
		var frontal := absf(push_m.z) >= absf(push_m.x)
		var dist: float = (hit_m - at_model).length() * scale_m
		var near := dist < 2.0
		if frontal and near and sev > 0.25 and front == (push_m.z < 0.0):
			shift.z += (-1.0 if front else 1.0) * 0.36 * (sev - 0.25)   # the wheel is driven back into its arch
		# the suspension arm bends by how hard and how close: camber, toe, wobble, drag and pull follow wheel_dmg
		var closeness := clampf(1.0 - (dist - 0.35) / 1.25, 0.0, 1.0)
		var was: float = wheel_dmg[i]
		wheel_dmg[i] = minf(1.0, was + maxf(sev - 0.28, 0.0) * closeness * 1.25)
		if closeness > 0.0 and car != null:
			if (sev >= 0.95 and dist < 0.85) or (was >= 0.8 and sev >= 0.6 and dist < 0.85):
				if car.has_method("wheel_detach"):
					car.call("wheel_detach", i)   # torn off: it rolls away, that corner drops onto the road
			else:
				if sev >= 0.4 and dist < 1.2 and car.has_method("tyre_break"):
					car.call("tyre_break", i, (sev - 0.25) * 1.6 * maxf(closeness, 0.5))   # the rubber splits, then crumbles
				if sev >= 0.62 and dist < 0.9 and car.has_method("tyre_shot"):
					car.call("tyre_shot", i, true)    # the tyre bursts
		var total: Vector3 = wheel_shift[i] + shift
		wheel_shift[i] = Vector3(clampf(total.x, -0.3, 0.3), 0.0, clampf(total.z, -0.45, 0.45))
	if sev >= 0.82 and push_m.z < -0.6:
		wrecked = true           # about 75 km/h head on


## true when the frame between a door's hinge and its latch changed length / went out of line: the door jumps out of its place
func _door_frame_strain(p: Dictionary) -> float:
	if _soft == null:
		return 0.0
	var b: AABB = p["mbox"]
	var x := b.get_center().x
	var y := b.position.y + b.size.y * 0.3
	var hinge: Vector3 = _soft.sample(Vector3(x, y, b.end.z))
	var latch: Vector3 = _soft.sample(Vector3(x, y, b.position.z))
	var mid: Vector3 = _soft.sample(Vector3(x, y, b.get_center().z))
	var scale_m: float = model.global_transform.basis.get_scale().x
	return ((latch - hinge).length() + (mid - (latch + hinge) * 0.5).length()) * scale_m


func _ensure_deformer() -> void:
	if _deformer == null and model != null and is_instance_valid(model):
		_deformer = CarDeform.new()
		_deformer.name = "CarDeform"
		add_child(_deformer)
		_deformer.setup(model)
		_deformer.stiffness_scale = float(CARS[car_id].CRUSH_STIFFNESS)
		_deformer.on_crush = _on_crush
		_deformer.warm = true


func _deform(world_pos: Vector3, push_dir: Vector3, energy_j: float, width_m: float) -> void:
	if model == null or not is_instance_valid(model):
		return
	_ensure_deformer()
	if chassis != null:
		_deformer.mass_kg = maxf(chassis.mass, 1.0)
	_deformer.crush(world_pos, push_dir, energy_j, width_m)


## All contacts of one crash -> one crush of the mesh. The speed change of the car is rebuilt from the loads (the same for the device that drives and the
## devices that replay the crash: total load = (dv - CRASH_FREE_DV) * CRASH_GAIN), the energy the body absorbed is 0.4 m dv^2, the contact patch is as wide
## as the contacts are spread.
func _crush_from_forces(poss: PackedVector3Array, forces: PackedFloat32Array, push_dir: Vector3) -> void:
	if chassis == null or poss.is_empty() or poss.size() != forces.size() or push_dir.length_squared() < 0.0001:
		return
	var tf := 0.0
	for f in forces:
		tf += f
	if tf <= 0.0:
		return
	var dv: float = tf / CRASH_GAIN + CRASH_FREE_DV
	var energy: float = ABSORB_SHARE * maxf(chassis.mass, 1.0) * dv * dv
	var centre := Vector3.ZERO
	for i in poss.size():
		centre += poss[i] * (forces[i] / tf)
	var spread := 0.0
	for i in poss.size():
		for j in range(i + 1, poss.size()):
			spread = maxf(spread, poss[i].distance_to(poss[j]))
	_stage_parts(centre, push_dir, dv)   # doors / panels open or tear off AT ONCE, by the force of the hit
	if bool(CARS[car_id].SOFT_BODY):
		_soft_crash(centre, push_dir, dv)
		_stage_frame_doors()
	else:
		_deform(centre, push_dir, energy, clampf(spread + 0.5, 0.9, 2.0))
	if _bay != null:
		_bay.crash(centre, push_dir, dv, _soft)
	if chassis.is_inside_tree() and String(CARS[car_id].DEBRIS_GLB) == "":   # cars without their own debris glb keep the generic debris (the M4 throws real pieces: CarShards)
		CrashDebris.burst(chassis.get_tree().current_scene as Node3D, centre, push_dir, dv * 1.6)


## Each part has open_dv (latch gives way) and off_dv (torn off) in its car data. The force at the part = speed lost x how close the hit was
## x how it came (a side hit loads a door fully, a head-on hit about half).
func _stage_parts(world_pos: Vector3, push_dir: Vector3, dv: float) -> void:
	_show_inner()
	var lateral: float = absf((chassis.global_transform.basis.inverse() * push_dir).normalized().x)
	for p in _parts:
		if p["gone"]:
			continue
		var cfg: Dictionary = p["cfg"]
		if p.has("segs"):
			_stage_segments(p, world_pos, push_dir, dv)
			continue
		if not cfg.has("off_dv") and not cfg.has("open_dv"):
			continue
		var node: Node3D = p["node"]
		var box: AABB = p["box"]
		var lp: Vector3 = node.global_transform.affine_inverse() * world_pos
		var near_pt: Vector3 = node.global_transform * lp.clamp(box.position, box.end)
		var k: float = 1.0 - smoothstep(STAGE_NEAR, STAGE_FAR, near_pt.distance_to(world_pos))
		var door: bool = String(p["name"]).contains("Door")
		if door:
			k = maxf(k * lerpf(0.55, 1.0, lateral), DOOR_FRAME_SHARE)
		var v: float = dv * k
		if v >= float(cfg.get("off_dv", INF)):
			_detach(p, push_dir.normalized(), v * 40.0)
		elif v >= float(cfg.get("open_dv", INF)):
			var anchors: Array = p["anch"]
			if door:
				if not p.get("sprung", false):
					p["sprung"] = true
					p["ang"] = 0.12
					p["vel"] = clampf(v * 0.2, 1.5, 4.0)
			elif String(p["kind"]) == "hood" and not anchors[0]["dead"]:
				_break_anchor(p, 0, Vector3.UP, 120.0)   # the latch: the hood / boot lid pops up


func _stage_frame_doors() -> void:
	for p in _parts:
		if p["gone"] or not String(p["name"]).contains("Door"):
			continue
		var strain := _door_frame_strain(p)
		if strain >= DOOR_STRAIN_OFF:
			_detach(p, chassis.linear_velocity, 500.0)
		elif strain >= DOOR_STRAIN_OPEN and not p.get("sprung", false):
			p["sprung"] = true
			p["ang"] = 0.1
			p["vel"] = clampf(strain * 16.0, 1.2, 3.5)


## Once something is damaged, the back side of every opaque panel is painted matte black, so a gap or a torn-off part never shows a
## see-through car. Only from the first crash on (one extra draw per panel), taken away again by repair().
func _show_inner() -> void:
	if not _inner_meshes.is_empty() or model == null:
		return
	if _inner == null:
		_inner = StandardMaterial3D.new()
		_inner.resource_name = INNER_NAME
		_inner.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_inner.albedo_color = Color(0.006, 0.006, 0.007)
		_inner.cull_mode = BaseMaterial3D.CULL_FRONT   # draws ONLY the back faces
	var roots: Array[Node] = []
	for nm in ["Body", "bumpers", "skirt", "Driver_Door", "Passenger_Door", "spoiler"]:
		var n: Node = model.find_child(nm, true, false)
		if n != null:
			roots.append(n)
	for p in _parts:
		roots.append(p["node"])
	for n in model.find_children("Part_*", "Node3D", true, false):
		roots.append(n)
	for r in roots:
		var list: Array = r.find_children("*", "MeshInstance3D", true, false)
		if r is MeshInstance3D:
			list.append(r)
		for m in list:
			var mi := m as MeshInstance3D
			if mi == null or mi.mesh == null or mi in _inner_meshes or not _opaque(mi):
				continue
			if mi.material_overlay == null:
				mi.material_overlay = _inner
			elif mi.material_overlay.next_pass == null or mi.material_overlay.next_pass == _inner:
				mi.material_overlay.next_pass = _inner   # snow is already on it
			else:
				continue
			_inner_meshes.append(mi)


func _hide_inner() -> void:
	for m in _inner_meshes:
		if not is_instance_valid(m):
			continue
		var mi := m as MeshInstance3D
		if mi.material_overlay == _inner:
			mi.material_overlay = null
		elif mi.material_overlay != null and mi.material_overlay.next_pass == _inner:
			mi.material_overlay.next_pass = null
	_inner_meshes.clear()


## Pushes the dent to the places that read it (the chassis: bounce, physics material).
func _crumple_sync() -> void:
	if chassis == null:
		return
	var worst: float = maxf(maxf(dent[0], dent[1]), maxf(dent[2], dent[3]))
	var k: float = 1.0 - DENT_ABSORB * worst
	chassis.set_meta("crumple_e", k)   # CrashPhysics: the restitution of a car-to-car hit
	var pm := chassis.physics_material_override
	if pm != null:
		pm.bounce = DENT_BOUNCE * k


## A hit with a kinematic car (traffic / police) solved by CrashPhysics.rb_vs_body: the engine ignores that pair, so there is no engine contact
## for the code above to read. Same load / HP rules, fed with the exact speed change of this car (dv, m/s) at the real contact point.
func solver_crash(world_pos: Vector3, dir: Vector3, dv: float) -> void:
	if chassis == null or chassis.freeze or dv < CRASH_MIN_DV or dv <= CRASH_FREE_DV:
		return
	var total := (dv - CRASH_FREE_DV) * CRASH_GAIN
	sway_crash(dir * dv)
	_originated = true
	_lose_hp(dv * HP_PER_MS, false)
	_hit_world(world_pos, dir, total)
	_crumple_add(world_pos, total, dir)
	_crush_from_forces(PackedVector3Array([world_pos]), PackedFloat32Array([total]), dir)
	var lan = _lan()
	if lan != null and lan.has_method("send_car_crash"):
		lan.call("send_car_crash", car, dv * HP_PER_MS, PackedVector3Array([world_pos]), dir, PackedFloat32Array([total]))
