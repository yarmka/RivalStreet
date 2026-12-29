extends "res://vehicles/damage/core/CarDamageFire.gd"
## CarDamage: أشكال التصادم والعقد تتبع الطعجة.


func _on_crush(world_pos: Vector3, world_dir: Vector3, depth: float, _mode: String, zone_len: float, width: float) -> void:
	if chassis == null or not is_instance_valid(chassis) or depth < 0.02:
		return
	var dl: Vector3 = (chassis.global_transform.basis.inverse() * world_dir).normalized()
	call_deferred("_shrink_shapes", chassis.to_local(world_pos), dl, depth, zone_len, width)


func _shrink_shapes(pl: Vector3, dl: Vector3, depth: float, lz: float, width: float) -> void:
	if chassis == null or not is_instance_valid(chassis) or lz <= 0.01:
		return
	var th: Vector3 = Vector3.UP.cross(dl)
	if th.length_squared() < 0.04:
		th = Vector3.RIGHT
	th = th.normalized()
	var tv: Vector3 = dl.cross(th).normalized()
	var ah: float = maxf(width * 0.5, 0.15)
	var av: float = 0.5
	var q_out: float = 1.0 + 0.55
	var hulls: Array = []
	for c in chassis.get_children():
		var cs := c as CollisionShape3D
		if cs == null:
			continue
		var hull := cs.shape as ConvexPolygonShape3D
		if hull != null:
			hulls.append(hull)
	if hulls.is_empty():
		return
	# the front-most point under the footprint (all hulls together)
	var s0 := 1.0e20
	for hull in hulls:
		for pt in (hull as ConvexPolygonShape3D).points:
			var rel: Vector3 = pt - pl
			var x: float = rel.dot(th) / ah
			var y: float = rel.dot(tv) / av
			if x * x + y * y < 1.69:
				s0 = minf(s0, pt.dot(dl))
	if s0 > 1.0e19:
		return
	for hull in hulls:
		var h := hull as ConvexPolygonShape3D
		var known := false
		for e in _shapes_orig:
			if e["hull"] == h:
				known = true
		if not known:
			_shapes_orig.append({"hull": h, "pts": h.points})
		var pts: PackedVector3Array = h.points
		var changed := false
		for i in pts.size():
			var pt2: Vector3 = pts[i]
			var rel2: Vector3 = pt2 - pl
			var t: float = (pt2.dot(dl) - s0) / lz
			if t >= 1.0:
				continue
			var qx: float = rel2.dot(th) / ah
			var qy: float = rel2.dot(tv) / av
			var q: float = sqrt(qx * qx + qy * qy)
			if q >= q_out:
				continue
			var w: float = 1.0 - smoothstep(1.0, q_out, q)
			var tc: float = maxf(t, 0.0)
			var g: float = 1.0 - (0.6 * tc + 0.4 * smoothstep(0.0, 1.0, tc))
			pts[i] = pt2 + dl * (depth * w * g)
			changed = true
		if changed:
			h.points = pts


func _restore_shapes() -> void:
	for e in _shapes_orig:
		var h: ConvexPolygonShape3D = e["hull"]
		if is_instance_valid(h):
			h.points = e["pts"]
	_shapes_orig.clear()


func _tick_crumple(delta: float) -> void:
	var moving := false
	if _pulse_t < PULSE_TIME:
		_pulse_t += delta
		moving = true
	for i in 4:
		if absf(_vis[i] - dent[i]) > 0.0005:
			_vis[i] = move_toward(_vis[i], dent[i], delta * 1.2)
			moving = true
	if moving:
		_apply_crumple_visual()


## The body drawn shorter at a dented end (the other end stays) and narrower at a dented side. Works in model space
## (x sideways, +X = driver's side, y up, z forward) on top of the transform the model had when the car was built.
func _apply_crumple_visual() -> void:
	if model == null or not is_instance_valid(model):
		return
	_vis_init()
	var b: AABB = _mbox0
	var t := Transform3D.IDENTITY
	t = _pin_scale(Vector3(0.0, b.position.y, b.position.z), Vector3(1.0, 1.0 - 0.04 * _vis[0], 1.0 - DENT_LEN * _vis[0])) * t
	t = _pin_scale(Vector3(0.0, b.position.y, b.end.z), Vector3(1.0, 1.0 - 0.04 * _vis[1], 1.0 - DENT_LEN * _vis[1])) * t
	t = _pin_scale(Vector3(b.position.x, 0.0, 0.0), Vector3(1.0 - DENT_SIDE * _vis[2], 1.0, 1.0)) * t
	t = _pin_scale(Vector3(b.end.x, 0.0, 0.0), Vector3(1.0 - DENT_SIDE * _vis[3], 1.0, 1.0)) * t
	if _pulse_t < PULSE_TIME:   # squeezed, stretched a little past, still
		var k := 1.0 - _pulse_amp * exp(-_pulse_t * 9.0) * cos(_pulse_t * 24.0) * (1.0 - _pulse_t / PULSE_TIME)
		t = _pin_scale(b.get_center(), Vector3(k, 1.0, 1.0) if _pulse_side else Vector3(1.0, 1.0, k)) * t
	model.transform = _xf0 * _sway_xf() * t
	_move_body_nodes()


func attach_to_body(n: Node3D) -> void:
	if n == null or not is_instance_valid(n):
		return
	_vis_init()
	_body_nodes.append({"n": n, "rest": n.transform})


## The sway of the body as a transform in the car's space (identity when the body is at rest).
func body_delta() -> Transform3D:
	if not _vis_ready or not _sw_on:
		return Transform3D.IDENTITY
	return _xf0 * _sway_xf() * _xf0.affine_inverse()


func _move_body_nodes() -> void:
	if _body_nodes.is_empty():
		return
	var dl: Transform3D = _xf0 * _sway_xf() * _xf0.affine_inverse()
	for e in _body_nodes:
		var bn: Node3D = e["n"]
		if is_instance_valid(bn):
			bn.transform = dl * (e["rest"] as Transform3D)


func _vis_init() -> void:
	if _vis_ready:
		return
	_xf0 = model.transform
	_mbox0 = _model_box(model, model.global_transform.affine_inverse())
	_vis_ready = true
