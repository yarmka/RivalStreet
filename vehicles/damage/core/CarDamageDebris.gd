extends "res://vehicles/damage/core/CarDamageHelpers.gd"
## CarDamage: القطعة اللي تنفك وتصير جسم طاير، وتنظيف الحطام.


# ───────────── detach: the part becomes a RigidBody3D ─────────────

func _detach(p: Dictionary, dir: Vector3, force: float) -> void:
	if not bool(p["gone"]):
		var pm: float = float(p["cfg"]["mass"])
		lost_kg += pm
		lost_moment += (p["car_box"] as AABB).get_center() * pm
		gone_n += 1
	p["gone"] = true
	_set_shape(String(p["name"]), false)
	_on_part_gone(String(p["name"]))
	_show_inner()
	_throw(p["node"], float(p["cfg"]["mass"]), String(p["kind"]), dir, force)
	_lose_nested(p["node"])


## trim parts mounted on a panel (grille / splitter on a bumper) leave with it
func _lose_nested(root: Node) -> void:
	for q in _parts:
		if not q["gone"] and q["node"] != root and root.is_ancestor_of(q["node"]):
			q["gone"] = true
			_set_shape(String(q["name"]), false)


## `root` leaves the car as a free rigid body (copies of its meshes) and is hidden on the car.
func _throw(root: Node3D, mass: float, kind: String, dir: Vector3, force: float) -> void:
	var scene := get_tree().current_scene
	var meshes: Array = []
	var rel := root.global_transform.affine_inverse()
	var list: Array = root.find_children("*", "MeshInstance3D", true, false)
	if root is MeshInstance3D:
		list.append(root)
	for n in list:
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null or not mi.is_visible_in_tree():
			continue
		meshes.append({"mi": mi, "xf": rel * mi.global_transform})
	if meshes.is_empty() or scene == null:
		root.visible = false
		return
	var box := _local_box(root)
	var gt := root.global_transform
	var sc := gt.basis.get_scale().x
	var c := box.get_center()
	var rb := RigidBody3D.new()
	rb.mass = mass
	rb.collision_layer = 0   # nobody collides with it: bullets, the player and cars ignore it
	rb.collision_mask = 1    # it only falls on the world
	if _mat == null:
		_mat = PhysicsMaterial.new()
		_mat.bounce = 0.02   # was 0.25: a metal panel does not bounce like a ball
		_mat.friction = 0.35   # was 0.9: a door / hood leaned against a wall or crates and stayed standing in the air; now it slides down and lies flat
	rb.physics_material_override = _mat
	scene.add_child(rb)
	rb.global_transform = Transform3D(gt.basis.orthonormalized(), gt * c)
	for e in meshes:
		var src: MeshInstance3D = e["mi"]
		var xf: Transform3D = e["xf"]
		var m := MeshInstance3D.new()
		m.mesh = src.mesh
		m.material_overlay = src.material_overlay
		for s in src.mesh.get_surface_count():
			var ov := src.get_surface_override_material(s)
			if ov != null:
				m.set_surface_override_material(s, ov)
		m.transform = Transform3D(xf.basis * sc, (xf.origin - c) * sc)
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		rb.add_child(m)
	# the shape of the part: ONE box per mesh (its box, scale baked). Building a convex hull of a dense hood / door mesh at the moment it breaks
	# froze the game for a moment (the lag when parts broke); a box costs nothing and is stable for a plate lying on the road.
	var made := 0
	for e in meshes:
		var src2: MeshInstance3D = e["mi"]
		var xf2: Transform3D = e["xf"]
		var ab2 := src2.get_aabb()
		if ab2.size.length() < 0.001:
			continue
		var tb := Transform3D(xf2.basis * sc, (xf2.origin - c) * sc)
		var bx := BoxShape3D.new()
		bx.size = (ab2.size * tb.basis.get_scale().abs()).max(Vector3.ONE * 0.04)
		var cs2 := CollisionShape3D.new()
		cs2.shape = bx
		cs2.transform = Transform3D(tb.basis.orthonormalized(), tb * ab2.get_center())
		rb.add_child(cs2)
		made += 1
	if made == 0:
		var cs := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = (box.size * sc).max(Vector3.ONE * 0.12)
		cs.shape = bs
		rb.add_child(cs)
	rb.continuous_cd = true   # a fast spinning thin part no longer tunnels through the road
	rb.set_meta("half_h", maxf(minf(box.size.x, minf(box.size.y, box.size.z)) * sc * 0.5, 0.04))
	# the 8 corners of the part's box in the body's own space + its thinnest axis: _settle_state() uses them to see if the part REALLY lies on the ground
	var corners := PackedVector3Array()
	var cmin := Vector3(INF, INF, INF)
	var cmax := Vector3(-INF, -INF, -INF)
	for e in meshes:
		var s3: MeshInstance3D = e["mi"]
		var xf3: Transform3D = e["xf"]
		var tb3 := Transform3D(xf3.basis * sc, (xf3.origin - c) * sc)
		var ab3 := s3.get_aabb()
		for ci in 8:
			var cp := tb3 * ab3.get_endpoint(ci)
			corners.append(cp)
			cmin = cmin.min(cp)
			cmax = cmax.max(cp)
	rb.set_meta("corners", corners)
	var dims := cmax - cmin
	var thin := Vector3.ZERO
	var ds := [dims.x, dims.y, dims.z]
	var smallest := minf(dims.x, minf(dims.y, dims.z))
	var biggest := maxf(dims.x, maxf(dims.y, dims.z))
	if smallest < biggest * 0.3:   # a plate (door, hood, trunk lid): it must not stay standing on its edge
		var ti := ds.find(smallest)
		thin = Vector3(1, 0, 0) if ti == 0 else (Vector3(0, 1, 0) if ti == 1 else Vector3(0, 0, 1))
	rb.set_meta("thin", thin)
	# the part starts INSIDE the body box, so it may not touch the car at first; it is thrown OUT of the car (away from its centre)
	# and only when it is clear of the body it collides with the car like everything else (before: it fell through the car for good)
	rb.add_collision_exception_with(chassis)
	rb.set_meta("exc", true)
	rb.set_meta("born", Time.get_ticks_msec())
	var kick := clampf(force * 0.006, 1.0, 6.0)   # was 1.5..12 m/s: parts shot like cannonballs
	var d := dir.normalized() if dir.length() > 0.01 else Vector3.UP
	var off: Vector3 = car.to_local(gt * c) - _body_box().get_center()
	off.y = maxf(off.y, 0.0) * 0.5 + 0.15
	var outd: Vector3 = (car.global_transform.basis * off).normalized()
	var thrown := outd * (2.5 + kick * 0.5) + d * kick * 0.4 + Vector3.UP * (1.0 + kick * 0.15) + Vector3(randf_range(-0.5, 0.5), 0.0, randf_range(-0.5, 0.5))
	var calm_k := 0.7 if kind == "hood" else 1.0   # a hood / trunk lid just drops off near the car, it is not thrown far
	rb.linear_velocity = chassis.linear_velocity + thrown * calm_k
	# it tumbles around the axis across its way out (like a thrown plank), not randomly around all three axes
	var spin_axis := outd.cross(Vector3.UP)
	if spin_axis.length() < 0.1:
		spin_axis = Vector3.RIGHT
	rb.angular_velocity = (spin_axis.normalized() * randf_range(-2.5, 2.5) * (0.5 + kick * 0.15) + Vector3(randf_range(-0.6, 0.6), randf_range(-0.6, 0.6), randf_range(-0.6, 0.6))) * calm_k
	rb.linear_damp = 0.5     # air drag
	rb.angular_damp = 3.0    # the spin dies down fast, it lies still instead of rolling on
	root.visible = false
	_debris.append(rb)
	_mine.append(rb)
	while _debris.size() > MAX_DEBRIS:
		var old = _debris.pop_front()
		if is_instance_valid(old):
			(old as Node).queue_free()
	get_tree().create_timer(DEBRIS_LIFE).timeout.connect(func() -> void:
		if not is_instance_valid(rb):
			return
		var tw := rb.create_tween().set_parallel(true)   # shrinks away instead of vanishing in one frame
		for ch in rb.get_children():
			if ch is MeshInstance3D:
				tw.tween_property(ch, "scale", Vector3.ONE * 0.01, 0.8)
		tw.chain().tween_callback(rb.queue_free))


## Safety net: if a broken part ended up UNDER the road (it was pushed in by the crash or tunnelled), lift it back onto the surface.
func _keep_debris_above_ground() -> void:
	if _mine.is_empty() or not is_inside_tree():
		return
	var space := get_viewport().world_3d.direct_space_state
	var i := _mine.size() - 1
	while i >= 0:
		var rb = _mine[i]
		if not is_instance_valid(rb):
			_mine.remove_at(i)
		else:
			var body := rb as RigidBody3D
			if not body.freeze:
				_stabilise_debris(body, space)
		i -= 1


## Keeps one broken part calm: caps its speed, fixes it only if it is REALLY under the road, and freezes it once it lies still
## (before: every physics step it was teleported up by a ray that could hit a roof / bridge / car above it, so parts bobbed, flew and fell again).
func _stabilise_debris(body: RigidBody3D, space: PhysicsDirectSpaceState3D) -> void:
	var dt := get_physics_process_delta_time()
	var age := float(Time.get_ticks_msec() - int(body.get_meta("born", 0))) / 1000.0
	if body.linear_velocity.length() > DEBRIS_MAX_SPEED:
		body.linear_velocity = body.linear_velocity.normalized() * DEBRIS_MAX_SPEED
	if body.angular_velocity.length() > DEBRIS_MAX_SPIN:
		body.angular_velocity = body.angular_velocity.normalized() * DEBRIS_MAX_SPIN
	var c := body.global_position
	var half := float(body.get_meta("half_h", 0.1))
	var skip: Array[RID] = [body.get_rid()]
	if chassis != null:
		skip.append(chassis.get_rid())
	# 1) only if the part's centre is below a STATIC surface that is just above it: lift it onto that surface
	var q := PhysicsRayQueryParameters3D.create(c + Vector3.UP * 0.5, c - Vector3.UP * 0.05, 1, skip)
	var hit := space.intersect_ray(q)
	if not hit.is_empty():
		var col = hit.get("collider")
		if not (col is RigidBody3D or col is CharacterBody3D) and (hit["normal"] as Vector3).y > 0.6:
			var gy: float = (hit["position"] as Vector3).y
			if gy - c.y > 0.02:
				body.global_position.y = gy + half
				if body.linear_velocity.y < 0.0:
					body.linear_velocity.y = 0.0
	# 2) lying still: look (every 0.3 s) if it REALLY lies on the ground. A part that hangs in the air (leans on a wall / crates / a pole, or sleeps on
	# something that drove away) or stands on its edge is pushed again; after a few tries it fades away. Only a part flat on STATIC ground is frozen.
	if body.linear_velocity.length() < 0.4 and body.angular_velocity.length() < 0.9:
		body.set_meta("calm", float(body.get_meta("calm", 0.0)) + dt)
	else:
		body.set_meta("calm", 0.0)
	var calm := float(body.get_meta("calm", 0.0))
	if (age > 1.0 and calm > 0.3) or (age > 9.0 and body.linear_velocity.length() < 1.5):
		var chk := float(body.get_meta("chk", 0.0)) - dt
		if chk > 0.0:
			body.set_meta("chk", chk)
			return
		body.set_meta("chk", 0.3)
		var st := _settle_state(body, space, skip)
		if st == 1 or st == 2:
			_unstick(body, st)
		elif st == 0 and (calm > 0.7 or age > 9.0):
			body.linear_velocity = Vector3.ZERO
			body.angular_velocity = Vector3.ZERO
			body.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
			body.freeze = true


## 0 = lies flat on static ground, 3 = lies on something that can move (a car roof: never frozen), 1 = hangs in the air, 2 = stands on its edge.
func _settle_state(body: RigidBody3D, space: PhysicsDirectSpaceState3D, skip: Array[RID]) -> int:
	var corners: PackedVector3Array = body.get_meta("corners", PackedVector3Array())
	if corners.is_empty():
		return 0
	var gt := body.global_transform
	var low := Vector3.ZERO
	var low_y := INF
	for v in corners:
		var w := gt * v
		if w.y < low_y:
			low_y = w.y
			low = w
	var q := PhysicsRayQueryParameters3D.create(Vector3(low.x, low.y + 0.4, low.z), Vector3(low.x, low.y - 3.0, low.z), 1, skip)
	var hit := space.intersect_ray(q)
	if hit.is_empty() or low_y - float((hit["position"] as Vector3).y) > 0.3:
		return 1   # nothing under its lowest point: it is held up by a wall / pole / crate edge
	var thin: Vector3 = body.get_meta("thin", Vector3.ZERO)
	if thin != Vector3.ZERO and absf((gt.basis * thin).normalized().y) < 0.6:
		return 2
	var col = hit.get("collider")
	if col is RigidBody3D or col is CharacterBody3D:
		return 3
	return 0


func _unstick(body: RigidBody3D, st: int) -> void:
	var n := int(body.get_meta("unstick", 0)) + 1
	body.set_meta("unstick", n)
	if n > 5:
		_fade_debris(body)   # it does not settle: it shrinks away instead of floating
		return
	body.sleeping = false
	body.set_meta("calm", 0.0)
	var side := Vector3(randf_range(-1.0, 1.0), 0.0, randf_range(-1.0, 1.0)).normalized()
	body.apply_central_impulse((side * 0.7 + Vector3.UP * 0.15) * body.mass)
	if st == 2:   # tip a plate that stands on its edge over onto its flat side
		var thin: Vector3 = body.get_meta("thin", Vector3.UP)
		var nrm := (body.global_transform.basis * thin).normalized()
		var ax := nrm.cross(Vector3.UP if nrm.y >= 0.0 else Vector3.DOWN)
		if ax.length() < 0.05:
			ax = Vector3.RIGHT
		body.apply_torque_impulse(ax.normalized() * body.mass * 0.5)
	else:
		body.apply_torque_impulse(Vector3(randf_range(-1.0, 1.0), 0.0, randf_range(-1.0, 1.0)) * body.mass * 0.15)


func _fade_debris(body: RigidBody3D) -> void:
	if bool(body.get_meta("fading", false)):
		return
	body.set_meta("fading", true)
	var tw := body.create_tween().set_parallel(true)
	for ch in body.get_children():
		if ch is MeshInstance3D:
			tw.tween_property(ch, "scale", Vector3.ONE * 0.01, 0.6)
	tw.chain().tween_callback(body.queue_free)
