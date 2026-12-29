extends Node3D
## Breakable street lamps. Created by world/CityDressing.gd (_build_lamps), a child of CityDressing (same local space as the lamps).
##  * a car (group "cars" / "traffic_cars") that hits a lamp base at speed >= BREAK_SPEED uproots it:
##      - the MultiMesh instance (pole + head) and its ground light pool are hidden, the solid collision of that pole is switched off,
##      - the whole pole becomes a RigidBody3D (can be pushed / hit again), its lamp head is dark,
##      - bare wires + sparks appear at the uprooted spot (a short stump) AND at the foot end of the fallen pole,
##  * after 60..120 s (random) the pole is put back exactly as it was (it waits while a car / player stands within ~4.5 m).
## Local only (not synced online). Max MAX_BROKEN lamps broken at once (the oldest one is restored first).

const BREAK_SPEED: float = 12.0    # m/s (horizontal) needed to uproot a lamp (was 9: a pole is now harder to break)
const BREAK_DELAY: float = 0.14    # s: the pole RESISTS first (stays solid, the car is slowed), only then it snaps
const SLOW_MIN: float = 0.30       # the car keeps at least this share of its speed (hit at very high speed)
const SLOW_MAX: float = 0.55       # ... and at most this share (hit just above BREAK_SPEED): it loses 45..70 % of its speed
const LATERAL_MAX: float = 1.6    # m: how far the lamp may be from the car's travel line
const ALONG_MIN: float = -0.8      # m: lamp position along the travel direction (car centre -> lamp)
const ALONG_MAX: float = 3.8
const MAX_HIT_Y: float = 2.5       # the car is low: only hits at the foot of the pole count
const CELL: float = 12.0
const MAX_BROKEN: int = 10
const RESTORE_MIN: float = 60.0
const RESTORE_MAX: float = 120.0
const BLOCK_RADIUS: float = 4.5
const POLE_MASS: float = 90.0
const POLE_LEN: float = 7.6
const POLE_RADIUS: float = 0.2

var _lamps: Array = []        # dicts from CityDressing: t, idx, xf, foot, head0, head_n, head_pos, pool0, pool_n, pool_xf, shape, broken
var _grid: Dictionary = {}    # Vector2i cell -> lamp indices
var _mm_pole: Array = []
var _mm_head: Array = []
var _pole_mesh: Array = []
var _head_mesh: Array = []
var _pool_mmi: MultiMeshInstance3D
var fx: Node   # LampFx: baked ground light + beam + glare (set by CityDressing before setup)
var _heads: Array             # the SAME array as CityDressing._heads (spot lights follow it)
var _broken: Array = []
var _pending: Array = []       # poles that were hit and are resisting right now: {i, vel, left, body, k}
var _hist: Dictionary = {}    # car instance id -> [pos, vel]
var _cars_cache: Array = []   # cached members of groups cars + traffic_cars
var _cars_at: int = 0
var _wire_mats: Array = []
var _spark_mat: StandardMaterial3D
var _stump_mat: StandardMaterial3D
var _dead_mat: StandardMaterial3D
var _phys_mat: PhysicsMaterial
# PERF: pre-built stumps / wire bundles (46 nodes were created inside one physics frame per break = 316..497 ms hitch) and shared collision shapes
var _stump_pool: Array = []
var _bundle_pool: Array = []
var _shape_cache: Dictionary = {}


func setup(lamps: Array, mm_pole: Array, mm_head: Array, pole_mesh: Array, head_mesh: Array, pool_mmi: MultiMeshInstance3D, heads: Array) -> void:
	_lamps = lamps
	_mm_pole = mm_pole
	_mm_head = mm_head
	_pole_mesh = pole_mesh
	_head_mesh = head_mesh
	_pool_mmi = pool_mmi
	_heads = heads
	for i in _lamps.size():
		var f: Vector3 = _lamps[i]["foot"]
		var key := Vector2i(int(floor(f.x / CELL)), int(floor(f.z / CELL)))
		if not _grid.has(key):
			_grid[key] = []
		(_grid[key] as Array).append(i)
	for c in [Color(0.85, 0.08, 0.08), Color(0.06, 0.06, 0.06), Color(0.1, 0.3, 0.9), Color(0.9, 0.75, 0.1)]:
		var m := StandardMaterial3D.new()
		m.albedo_color = c
		m.roughness = 0.7
		_wire_mats.append(m)
	_spark_mat = StandardMaterial3D.new()
	_spark_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_spark_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_spark_mat.albedo_color = Color(1.0, 0.8, 0.3)
	_spark_mat.emission_enabled = true
	_spark_mat.emission = Color(1.0, 0.6, 0.15)
	_spark_mat.emission_energy_multiplier = 4.0
	_stump_mat = StandardMaterial3D.new()
	_stump_mat.albedo_color = Color(0.22, 0.23, 0.25)
	_stump_mat.metallic = 0.5
	_stump_mat.roughness = 0.6
	_dead_mat = StandardMaterial3D.new()   # the lamp head of a fallen pole is dark
	_dead_mat.albedo_color = Color(0.3, 0.3, 0.32)
	_dead_mat.roughness = 0.8
	_phys_mat = PhysicsMaterial.new()
	_phys_mat.friction = 0.8
	_phys_mat.bounce = 0.1
	_prewarm_pools()


## Traffic lights: same break / restore logic as the lamps.
func add_signals(items: Array) -> void:
	for it in items:
		var f: Vector3 = it["foot"]
		var key := Vector2i(int(floor(f.x / CELL)), int(floor(f.z / CELL)))
		if not _grid.has(key):
			_grid[key] = []
		(_grid[key] as Array).append(_lamps.size())
		_lamps.append(it)


# ---------------------------------------------------------------- detection
const HIT_CHECK_DIST: float = 110.0   # m from the camera: only cars this close can break a lamp post

func _car_pos(n: Node3D) -> Vector3:
	var ch = n.get("chassis")
	if ch is Node3D:
		return (ch as Node3D).global_position
	return n.global_position


func _physics_process(delta: float) -> void:
	if _lamps.is_empty() or delta <= 0.0:
		return
	_tick_pending(delta)
	var seen: Dictionary = {}
	# PERF: a lamp can only be hit near the player: cars further than HIT_CHECK_DIST from the camera are not tracked at all
	var cam: Camera3D = get_viewport().get_camera_3d()
	var cam_pos: Vector3 = cam.global_position if cam != null else Vector3.ZERO
	var lim2: float = HIT_CHECK_DIST * HIT_CHECK_DIST
	# PERF: the car list is rebuilt 4x/s instead of 45x/s (get_nodes_in_group copies a new Array each call); a car spawned in between is tracked <= 0.25 s late
	var now_ms: int = Time.get_ticks_msec()
	if now_ms >= _cars_at:
		_cars_at = now_ms + 250
		_cars_cache.clear()
		for grp in ["cars", "traffic_cars"]:
			_cars_cache.append_array(get_tree().get_nodes_in_group(grp))
	for grp in [0]:
		for c in _cars_cache:
			if not is_instance_valid(c):
				continue
			var n := c as Node3D
			if n == null or not n.is_inside_tree():
				continue
			var pos: Vector3 = _car_pos(n)
			if cam != null and pos.distance_squared_to(cam_pos) > lim2:
				continue
			var id: int = n.get_instance_id()
			seen[id] = true
			var prev: Array = _hist.get(id, [])
			var vel := Vector3.ZERO
			var best := Vector3.ZERO
			if not prev.is_empty():
				vel = (pos - (prev[0] as Vector3)) / delta
				# the contact frame already lost speed: use the faster of this frame / the previous one
				best = vel
			var past: Array = prev.slice(1, 6)
			for v in past:
				if (v as Vector3).length() > best.length() and (v as Vector3).length() <= 90.0:
					best = v
			var entry: Array = [pos, vel]
			entry.append_array(past.slice(0, 4))
			_hist[id] = entry
			best.y = 0.0
			var sp: float = best.length()
			if sp < BREAK_SPEED or sp > 90.0:   # > 90 m/s = a teleport (respawn), not a drive
				continue
			_check_hit(to_local(pos), best / sp, best, n)
	for id in _hist.keys():
		if not seen.has(id):
			_hist.erase(id)


func _check_hit(lp: Vector3, dir: Vector3, vel: Vector3, car: Node3D) -> void:
	var cx: int = int(floor(lp.x / CELL))
	var cz: int = int(floor(lp.z / CELL))
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			var key := Vector2i(cx + dx, cz + dz)
			if not _grid.has(key):
				continue
			for i in _grid[key]:
				var l: Dictionary = _lamps[i]
				if l["broken"] or l.get("pending", false):
					continue
				var f: Vector3 = l["foot"]
				if lp.y - f.y > MAX_HIT_Y:
					continue
				var to := Vector3(f.x - lp.x, 0.0, f.z - lp.z)
				var along: float = to.dot(dir)
				var lateral: float = absf(to.x * dir.z - to.z * dir.x)
				if lateral < LATERAL_MAX and along > ALONG_MIN and along < ALONG_MAX:
					_resist(i, vel, car)


## The pole does not snap at once: it stays solid for BREAK_DELAY seconds while the car is slowed down (the faster the hit, the less
## of its speed it keeps, but never more than SLOW_MAX), and only then it is uprooted and flies with the speed that is left.
func _body_of(n: Node3D) -> RigidBody3D:
	var ch = n.get("chassis")
	if ch is RigidBody3D:
		return ch as RigidBody3D
	if n is RigidBody3D:
		return n as RigidBody3D
	return null


func _resist(i: int, vel: Vector3, car: Node3D) -> void:
	var l: Dictionary = _lamps[i]
	l["pending"] = true
	var sp: float = Vector3(vel.x, 0.0, vel.z).length()
	var keep: float = clampf(SLOW_MAX - (sp - BREAK_SPEED) / 45.0, SLOW_MIN, SLOW_MAX)
	_pending.append({"i": i, "vel": vel, "left": BREAK_DELAY, "body": _body_of(car), "k": keep})


func _tick_pending(delta: float) -> void:
	var n: int = _pending.size() - 1
	while n >= 0:
		var e: Dictionary = _pending[n]
		var b = e["body"]
		var slow: float = 1.0
		if b != null and is_instance_valid(b) and not (b as RigidBody3D).freeze:
			# the share of speed that is lost this frame so that after BREAK_DELAY exactly `k` of the speed is left
			slow = pow(float(e["k"]), delta / BREAK_DELAY)
			var lv: Vector3 = (b as RigidBody3D).linear_velocity
			(b as RigidBody3D).linear_velocity = Vector3(lv.x * slow, lv.y, lv.z * slow)
		e["vel"] = (e["vel"] as Vector3) * Vector3(slow, 1.0, slow)
		e["left"] = float(e["left"]) - delta
		if float(e["left"]) <= 0.0:
			var l: Dictionary = _lamps[int(e["i"])]
			l["pending"] = false
			_pending.remove_at(n)
			_break(int(e["i"]), e["vel"])
		n -= 1


# ---------------------------------------------------------------- pools (built once at setup, reused for every break)
func _make_stump() -> Node3D:
	var stump := Node3D.new()
	stump.visible = false
	var cm := CylinderMesh.new()
	cm.top_radius = 0.13
	cm.bottom_radius = 0.2
	cm.height = 0.3
	var mi := MeshInstance3D.new()
	mi.mesh = cm
	mi.material_override = _stump_mat
	mi.position = Vector3(0, 0.15, 0)
	stump.add_child(mi)
	stump.set_meta("sparks", _add_wires(stump, Vector3(0, 0.28, 0), false))
	add_child(stump)
	return stump


func _make_bundle() -> Node3D:
	var holder := Node3D.new()
	holder.visible = false
	holder.set_meta("sparks", _add_wires(holder, Vector3.ZERO, true))
	add_child(holder)
	return holder


func _prewarm_pools() -> void:
	for _i in MAX_BROKEN:
		_stump_pool.append(_make_stump())
		_bundle_pool.append(_make_bundle())


func _take_stump() -> Node3D:
	var st: Node3D = _stump_pool.pop_back() if not _stump_pool.is_empty() else _make_stump()
	st.visible = true
	return st


func _take_bundle() -> Node3D:
	var b: Node3D = _bundle_pool.pop_back() if not _bundle_pool.is_empty() else _make_bundle()
	if b.get_parent() != null:
		b.get_parent().remove_child(b)
	b.visible = true
	return b


func _give_back(stump: Variant, bundle: Variant) -> void:
	if is_instance_valid(stump):
		(stump as Node3D).visible = false
		_stump_pool.append(stump)
	if is_instance_valid(bundle):
		var b := bundle as Node3D
		if b.get_parent() != null:
			b.get_parent().remove_child(b)
		b.visible = false
		add_child(b)
		_bundle_pool.append(b)


# ---------------------------------------------------------------- break
func _set_hidden(l: Dictionary, hidden: bool) -> void:
	if l.has("node"):
		(l["node"] as Node3D).visible = not hidden
		return
	if l.has("mm"):
		for pt in l["mm"]:
			var x: Transform3D = pt[2]
			(pt[0] as MultiMesh).set_instance_transform(pt[1], Transform3D(Basis.from_scale(Vector3.ONE * 0.0001), x.origin) if hidden else x)
		return
	var t: int = l["t"]
	var idx: int = l["idx"]
	var xf: Transform3D = l["xf"]
	var hide_xf := Transform3D(Basis.from_scale(Vector3.ONE * 0.0001), l["foot"])
	var use: Transform3D = hide_xf if hidden else xf
	(_mm_pole[t] as MultiMeshInstance3D).multimesh.set_instance_transform(idx, use)
	(_mm_head[t] as MultiMeshInstance3D).multimesh.set_instance_transform(idx, use)
	var hp: Array = l["head_pos"]
	for k in int(l["head_n"]):
		_heads[int(l["head0"]) + k] = Vector3(0, -10000, 0) if hidden else hp[k]
	if _pool_mmi != null:
		var px: Array = l["pool_xf"]
		for k in int(l["pool_n"]):
			var pt: Transform3D = px[k]
			var put: Transform3D = Transform3D(Basis.from_scale(Vector3.ONE * 0.0001), pt.origin) if hidden else pt
			_pool_mmi.multimesh.set_instance_transform(int(l["pool0"]) + k, put)
	if fx != null and is_instance_valid(fx):
		fx.call("set_lamp_hidden", int(l["head0"]), int(l["head_n"]), hidden)


func _break(i: int, vel: Vector3) -> void:
	var l: Dictionary = _lamps[i]
	if l["broken"]:
		return
	if _broken.size() >= MAX_BROKEN:
		_restore(0)
	l["broken"] = true
	_set_hidden(l, true)
	var shape := l["shape"] as CollisionShape3D
	if shape != null:
		shape.set_deferred("disabled", true)
	# stump at the uprooted spot: pooled metal base + bare wires + sparks
	var stump: Node3D = _take_stump()
	stump.position = l["foot"]
	var sparks: Array = (stump.get_meta("sparks") as Array).duplicate()
	# the fallen (physical) pole
	var rb := _spawn_pole(l, vel)
	var bundle: Node3D = _take_bundle()
	rb.add_child(bundle)
	sparks.append_array(bundle.get_meta("sparks"))
	for sp in sparks:
		(sp as CPUParticles3D).restart()
	_broken.append({"lamp": l, "pole": rb, "stump": stump, "bundle": bundle, "sparks": sparks,
		"left": randf_range(RESTORE_MIN, RESTORE_MAX), "age": 0.0, "spark_t": randf_range(0.2, 0.6)})


func _add_shape(rb: RigidBody3D, shape: Shape3D, pos: Vector3) -> void:
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.position = pos
	rb.add_child(cs)


func _spawn_pole(l: Dictionary, vel: Vector3) -> RigidBody3D:
	var sig: bool = l.has("vis")
	var t: int = l.get("t", 0)
	var xf: Transform3D = l.get("xf", Transform3D.IDENTITY)
	var rb := RigidBody3D.new()
	rb.mass = POLE_MASS
	rb.collision_layer = 1   # the world layer: the player, cars and bullets hit it
	rb.collision_mask = 1
	rb.physics_material_override = _phys_mat
	rb.linear_damp = 0.3
	rb.angular_damp = 2.0
	rb.continuous_cd = true
	rb.transform = Transform3D(xf.basis.orthonormalized(), (l["foot"] as Vector3) + Vector3(0, 0.05, 0))
	var sc: Vector3 = xf.basis.get_scale()
	if sig:
		var h: float = l["height"]
		var cyl := CylinderShape3D.new()
		cyl.radius = 0.16
		cyl.height = h
		_add_shape(rb, cyl, Vector3(0, h * 0.5, 0))
		for v in l["vis"]:
			var mi := MeshInstance3D.new()
			mi.mesh = v[0]
			mi.transform = v[1]
			mi.material_override = v[2]
			rb.add_child(mi)
		return _launch(rb, vel)
	# collision from the real meshes: trunk over the full height + the lamp head + the arm at the top (before only a 7.6 m cylinder: the
	# head had no collision, it sank into the ground and the pole kept turning)
	var sh: Array = _lamp_shapes(t, sc)
	_add_shape(rb, sh[0], sh[1])
	_add_shape(rb, sh[2], sh[3])
	if sh[4] != null:
		_add_shape(rb, sh[4], sh[5])
	var pm := MeshInstance3D.new()
	pm.mesh = _pole_mesh[t]
	pm.scale = sc
	rb.add_child(pm)
	var hm := MeshInstance3D.new()
	hm.mesh = _head_mesh[t]
	hm.scale = sc
	hm.material_override = _dead_mat
	rb.add_child(hm)
	return _launch(rb, vel)


## Collision shapes of a fallen lamp pole, built once per lamp type + scale and shared by every pole (Shape3D resources can be shared).
func _lamp_shapes(t: int, sc: Vector3) -> Array:
	var key: String = "%d_%.2f_%.2f_%.2f" % [t, sc.x, sc.y, sc.z]
	if _shape_cache.has(key):
		return _shape_cache[key]
	var pa: AABB = (_pole_mesh[t] as Mesh).get_aabb()
	var ha: AABB = (_head_mesh[t] as Mesh).get_aabb()
	var top: float = maxf(pa.end.y, ha.end.y) * sc.y
	var trunk := CylinderShape3D.new()
	trunk.radius = POLE_RADIUS
	trunk.height = maxf(top, 1.0)
	var hb := BoxShape3D.new()
	hb.size = Vector3(maxf(ha.size.x * sc.x, 0.2), maxf(ha.size.y * sc.y, 0.2), maxf(ha.size.z * sc.z, 0.2))
	var ab: BoxShape3D = null
	var ab_pos := Vector3.ZERO
	if maxf(pa.size.x * sc.x, pa.size.z * sc.z) > 0.8:   # a lamp arm sticks out sideways at the top
		ab = BoxShape3D.new()
		ab.size = Vector3(maxf(pa.size.x * sc.x, 0.2), 0.3, maxf(pa.size.z * sc.z, 0.2))
		ab_pos = Vector3((pa.position.x + pa.size.x * 0.5) * sc.x, pa.end.y * sc.y - 0.15, (pa.position.z + pa.size.z * 0.5) * sc.z)
	var res: Array = [trunk, Vector3(0, top * 0.5, 0), hb, (ha.position + ha.size * 0.5) * sc, ab, ab_pos]
	_shape_cache[key] = res
	return res


func _launch(rb: RigidBody3D, vel: Vector3) -> RigidBody3D:
	add_child(rb)
	var dir: Vector3 = Vector3(vel.x, 0.0, vel.z)
	var spd: float = minf(dir.length(), 20.0)
	dir = dir.normalized() if dir.length() > 0.01 else Vector3.FORWARD
	rb.apply_central_impulse(dir * POLE_MASS * spd * 0.35 + Vector3.UP * POLE_MASS * 1.5)
	rb.apply_torque_impulse(Vector3.UP.cross(dir) * POLE_MASS * spd * 1.2)   # falls the way the car was going
	return rb


# ---------------------------------------------------------------- wires + sparks
func _wire_seg(parent: Node3D, len: float, k: int) -> void:
	var cm := CylinderMesh.new()
	cm.top_radius = 0.012
	cm.bottom_radius = 0.012
	cm.height = len
	cm.radial_segments = 4
	cm.rings = 1
	var mi := MeshInstance3D.new()
	mi.mesh = cm
	mi.material_override = _wire_mats[k % _wire_mats.size()]
	mi.position = Vector3(0, len * 0.5, 0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)


func _make_sparks() -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.amount = 16
	p.lifetime = 0.45
	p.one_shot = true
	p.emitting = false
	p.explosiveness = 0.9
	p.local_coords = false
	p.direction = Vector3.UP
	p.spread = 100.0
	p.initial_velocity_min = 1.5
	p.initial_velocity_max = 4.5
	p.gravity = Vector3(0, -9.8, 0)
	var m := SphereMesh.new()
	m.radius = 0.02
	m.height = 0.04
	m.radial_segments = 4
	m.rings = 2
	m.material = _spark_mat
	p.mesh = m
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return p


## 4 bent wires (2 segments each) from `at`; the first 2 end in a spark emitter. flip = the wires point DOWN-out of the pole's foot end.
func _add_wires(parent: Node3D, at: Vector3, flip: bool) -> Array:
	var sparks: Array = []
	var base := Node3D.new()
	base.position = at
	if flip:
		base.rotation.x = PI
	parent.add_child(base)
	for i in 4:
		var pivot := Node3D.new()
		pivot.rotation = Vector3(0, randf() * TAU, randf_range(0.25, 0.75))
		base.add_child(pivot)
		var l1: float = randf_range(0.3, 0.5)
		_wire_seg(pivot, l1, i)
		var pivot2 := Node3D.new()
		pivot2.position = Vector3(0, l1, 0)
		pivot2.rotation = Vector3(0, 0, randf_range(0.6, 1.3))
		pivot.add_child(pivot2)
		var l2: float = randf_range(0.2, 0.4)
		_wire_seg(pivot2, l2, i)
		if i < 2:
			var sp := _make_sparks()
			sp.position = Vector3(0, l2, 0)
			pivot2.add_child(sp)
			sparks.append(sp)
	return sparks


# ---------------------------------------------------------------- sparking + restore
func _blocked(l: Dictionary) -> bool:
	var f: Vector3 = l["foot"]
	for grp in ["cars", "traffic_cars", "player"]:
		for c in get_tree().get_nodes_in_group(grp):
			var n := c as Node3D
			if n == null or not n.is_inside_tree():
				continue
			var p: Vector3 = to_local(_car_pos(n))
			if Vector2(p.x - f.x, p.z - f.z).length() < BLOCK_RADIUS:
				return true
	return false


func _restore(bi: int) -> void:
	var e: Dictionary = _broken[bi]
	var l: Dictionary = e["lamp"]
	_give_back(e["stump"], e["bundle"])   # must happen BEFORE the pole is freed (the bundle is its child)
	if is_instance_valid(e["pole"]):
		(e["pole"] as Node).queue_free()
	_set_hidden(l, false)
	var shape := l["shape"] as CollisionShape3D
	if shape != null:
		shape.set_deferred("disabled", false)
	l["broken"] = false
	_broken.remove_at(bi)


func _process(delta: float) -> void:
	if _broken.is_empty():
		return
	var i: int = _broken.size() - 1
	while i >= 0:
		var e: Dictionary = _broken[i]
		e["age"] = float(e["age"]) + delta
		e["left"] = float(e["left"]) - delta
		e["spark_t"] = float(e["spark_t"]) - delta
		if float(e["spark_t"]) <= 0.0:
			var arr: Array = e["sparks"]
			if not arr.is_empty():
				var sp = arr[randi() % arr.size()]
				if is_instance_valid(sp):
					(sp as CPUParticles3D).restart()
			e["spark_t"] = randf_range(0.25, 1.1) * (1.0 + float(e["age"]) / 35.0)   # sparks get rarer with time
		if float(e["left"]) <= 0.0:
			if _blocked(e["lamp"]):
				e["left"] = 3.0
			else:
				_restore(i)
		i -= 1
