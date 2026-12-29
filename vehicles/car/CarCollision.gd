extends "res://vehicles/car/CarWheels.gd"


## Lowest allowed height of any collision point at car-space z (flat belly in the middle, rising towards both ends; beyond the body
## bounds, where the bumpers are, it keeps rising).
func _belly_floor(z: float) -> float:
	var r := maxf(maxf(z - (_ch_zhi - CHAMFER_LEN), (_ch_zlo + CHAMFER_LEN) - z), 0.0)
	return _ch_y + minf(r * CHAMFER_SLOPE, CHAMFER_MAX_RISE)


## Box-like lower body whose underside is lifted at the front and / or rear end.
func _add_belly(body: Node, x0: float, x1: float, y0: float, y1: float, z0: float, z1: float, rear: bool, front: bool) -> void:
	var ln := minf(CHAMFER_LEN, (z1 - z0) * 0.3)
	var rise := minf(ln * CHAMFER_SLOPE, (y1 - y0) * 0.6)
	var c := minf(0.30, (x1 - x0) * 0.14)   # corner chamfer in plan view: a corner hit slides off instead of snagging on a sharp edge
	var plan: Array[Vector2] = [
		Vector2(x0 + c, z0), Vector2(x1 - c, z0), Vector2(x1, z0 + c), Vector2(x1, z1 - c),
		Vector2(x1 - c, z1), Vector2(x0 + c, z1), Vector2(x0, z1 - c), Vector2(x0, z0 + c)]
	var pts := PackedVector3Array()
	for q in plan:
		pts.append(Vector3(q.x, y1, q.y))
		var yb := y0
		if rear and q.y < z0 + ln:
			yb = y0 + rise * (1.0 - (q.y - z0) / ln)
		elif front and q.y > z1 - ln:
			yb = y0 + rise * (1.0 - (z1 - q.y) / ln)
		pts.append(Vector3(q.x, yb, q.y))
	for x in [x0, x1]:   # the belly's lift starts here (the chamfered corners alone would cut it off)
		if rear:
			pts.append(Vector3(x, y0, z0 + ln))
		if front:
			pts.append(Vector3(x, y0, z1 - ln))
	var hull := ConvexPolygonShape3D.new()
	hull.points = pts
	var cs := CollisionShape3D.new()
	cs.shape = hull
	body.add_child(cs)


## Fitted body shapes (see _build_collision). SLICES convex hulls, each made of at most ~36 points: cheap for the physics engine, and no
## per-frame cost. Switch FIT_SHAPES off to get the old box + wedge back.
const FIT_SHAPES := true
const FIT_SLICES := 8
const FIT_ZCELLS := 16        # 2 cells per slice; a slice also takes the first cell of the next one, so the pieces overlap and leave no gap
const FIT_YBINS := 6
const FitBank = preload("res://boot/MeshBank.gd")   # the cut result is "baked" (read ready on every run after the first): see _add_fit_shapes
const FIT_MAX_SAMPLES := 4500  # vertices looked at (the rest is skipped evenly): the car is built in a few ms, no hitch when it spawns


## A mesh that belongs to the car body (not a wheel, not a loose part: those have their own shapes).
func _is_body_mesh(mi: Node) -> bool:
	var n: Node = mi
	while n != null and n != self:
		var nm := String(n.name)
		if nm.begins_with("tire") or nm.begins_with("Rim") or nm.begins_with("brake") or nm.begins_with("Brake") or nm.begins_with("Wheel") or (nm.begins_with("Part_") and not CarDamage.stays_in_body(car_id, nm)) or CarDamage.skips_body(car_id, nm):
			return false
		n = n.get_parent()
	return true


## Cuts the body mesh into FIT_SLICES convex hulls (extreme left / right points per height band and length cell) and adds them to the chassis.
## Returns false (nothing added) when the model gives too few vertices: the caller then builds the old box + wedge.
func _add_fit_shapes(body: Node, lo: Vector3, hi: Vector3, y_low: float, hood_zc: float, hood_top: float) -> bool:
	var length := hi.z - lo.z
	var height := hi.y - y_low
	if length < 1.0 or height < 0.3:
		return false
	var meshes: Array = []
	var total := 0
	for node in _model.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null or not _is_body_mesh(mi):
			continue
		meshes.append(mi)
		for sf in mi.mesh.get_surface_count():
			total += mi.mesh.surface_get_array_len(sf)
	if total < 200:
		return false
	# BAKED: same meshes + same transforms + same bounds = same slices. surface_get_arrays below forces a GPU sync for EVERY mesh (on the phone
	# 280+ of them = 40 s of loading screen), so the finished slices are read from MeshBank and the arrays are not touched at all.
	var bkey := ""
	var sigs := PackedStringArray()
	for mi0 in meshes:
		var am := (mi0 as MeshInstance3D).mesh as ArrayMesh
		if am == null:
			sigs.clear()
			break
		sigs.append(FitBank.mesh_sig(am) + "@" + FitBank.xf_str(_rel(mi0 as Node3D)))
	if not sigs.is_empty():
		bkey = FitBank.hash_of("fit1|" + "|".join(sigs) + "|" + FitBank.vec_str(lo) + "|" + FitBank.vec_str(hi) + "|" + _fk(y_low) + "|" + _fk(hood_zc) + "|" + _fk(hood_top) \
			+ "|%d,%d,%d,%d|%s,%s,%s" % [FIT_SLICES, FIT_ZCELLS, FIT_YBINS, FIT_MAX_SAMPLES, _fk(CHAMFER_LEN), _fk(CHAMFER_SLOPE), _fk(CHAMFER_MAX_RISE)])
		var hit: Variant = FitBank.fetch("car_fit", bkey)
		if hit != null:
			var hd: Dictionary = hit
			if not bool(hd.get("ok", false)):
				return false
			return _fit_make_shapes(body, hd["slices"])
	var stride := maxi(1, total / FIT_MAX_SAMPLES)
	var cells := FIT_ZCELLS * FIT_YBINS
	var mnx := PackedFloat32Array()
	var mxx := PackedFloat32Array()
	var mnp := PackedVector3Array()
	var mxp := PackedVector3Array()
	mnx.resize(cells)
	mxx.resize(cells)
	mnp.resize(cells)
	mxp.resize(cells)
	mnx.fill(INF)
	mxx.fill(-INF)
	var used := 0
	for mi in meshes:
		var xf := _rel(mi as Node3D)
		var m: Mesh = (mi as MeshInstance3D).mesh
		for sf in m.get_surface_count():
			var arr: Array = m.surface_get_arrays(sf)
			if arr.size() <= Mesh.ARRAY_VERTEX or not (arr[Mesh.ARRAY_VERTEX] is PackedVector3Array):
				continue
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var i := 0
			while i < verts.size():
				var pv: Vector3 = xf * verts[i]
				i += stride
				if pv.y > hi.y + 0.05 or pv.z < lo.z - 0.05 or pv.z > hi.z + 0.05:
					continue
				pv.y = maxf(pv.y, maxf(y_low, _belly_floor(pv.z)))   # nothing hangs below the belly line (it rises at the nose / tail)
				if pv.z > hood_zc:
					pv.y = minf(pv.y, hood_top)   # under the hood's own shape
				var zi := clampi(int((pv.z - lo.z) / length * float(FIT_ZCELLS)), 0, FIT_ZCELLS - 1)
				var yi := clampi(int((pv.y - y_low) / height * float(FIT_YBINS)), 0, FIT_YBINS - 1)
				var k := zi * FIT_YBINS + yi
				if pv.x < mnx[k]:
					mnx[k] = pv.x
					mnp[k] = pv
				if pv.x > mxx[k]:
					mxx[k] = pv.x
					mxp[k] = pv
				used += 1
	if used < 150:
		if bkey != "":
			FitBank.put("car_fit", bkey, {"ok": false})
		return false
	var per := FIT_ZCELLS / FIT_SLICES
	var slices: Array = []
	for sl in FIT_SLICES:
		var c0 := sl * per
		var c1 := mini(c0 + per, FIT_ZCELLS - 1)   # + the first cell of the next slice
		var pts := PackedVector3Array()
		for zi in range(c0, c1 + 1):
			for yi in FIT_YBINS:
				var k := zi * FIT_YBINS + yi
				if mnx[k] != INF:
					pts.append(mnp[k])
					if mxp[k] != mnp[k]:
						pts.append(mxp[k])
		if pts.size() < 6:
			# nothing (or almost nothing) of the mesh in this stretch: the old footprint box for it, so the car never has a hole
			var z0 := lo.z + length * float(c0) / float(FIT_ZCELLS)
			var z1 := lo.z + length * float(c1 + 1) / float(FIT_ZCELLS)
			var top := minf(lerpf(y_low, hi.y, 0.62), hood_top) if z0 >= hood_zc else lerpf(y_low, hi.y, 0.62)
			var yb := maxf(y_low, _belly_floor((z0 + z1) * 0.5))
			for x in [lo.x, hi.x]:
				for z in [z0, z1]:
					pts.append(Vector3(x, yb, z))
					pts.append(Vector3(x, maxf(top, yb + 0.1), z))
		# a flat piece (e.g. all points clamped under the hood) is no valid hull: give it some thickness
		var bmin := Vector3(INF, INF, INF)
		var bmax := Vector3(-INF, -INF, -INF)
		for pp in pts:
			bmin = bmin.min(pp)
			bmax = bmax.max(pp)
		if bmax.y - bmin.y < 0.1:
			var y2 := bmin.y - 0.12 if bmin.y - 0.12 >= y_low else bmax.y + 0.12
			for x in [bmin.x, bmax.x]:
				for z in [bmin.z, bmax.z]:
					pts.append(Vector3(x, y2, z))
		slices.append(pts)
	if bkey != "":
		FitBank.put("car_fit", bkey, {"ok": true, "slices": slices})
	return _fit_make_shapes(body, slices)


## One convex hull per slice (the points come from the live cut or from the baked bank).
func _fit_make_shapes(body: Node, slices: Array) -> bool:
	var made := 0
	for sl in slices.size():
		var shp := ConvexPolygonShape3D.new()
		shp.points = slices[sl] as PackedVector3Array
		var cs := CollisionShape3D.new()
		cs.name = "BodyFit%d" % sl
		cs.shape = shp
		body.add_child(cs)
		made += 1
	return made > 0


## Number -> bank key text (INF = "no hood": roundi of INF is garbage).
static func _fk(v: float) -> String:
	return "i" if is_inf(v) else str(FitBank._q(v))



func _build_collision() -> void:
	var body := RigidBody3D.new()
	body.name = "CarChassis"
	body.top_level = true   # moves on its own; this node copies its pose while driving (see _physics_process)
	body.mass = p_mass
	body.collision_layer = 1   # the world layer: the player, bullets and rockets hit it
	body.collision_mask = 1 | 16   # 16 = the invisible car-only walls at the mine mouths (world/maps/MineBuilder.gd)
	body.can_sleep = false
	# section 2: low friction + a little bounce on the body shapes. With the default (1.0) the car stuck to a wall / car it scraped and
	# stopped dead; now a glancing hit slides along the wall (the tyres are rays, so driving grip is not affected by this)
	var pm := PhysicsMaterial.new()
	pm.friction = 0.25
	pm.bounce = 0.12
	body.physics_material_override = pm
	body.continuous_cd = true
	body.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	body.center_of_mass = Vector3(0.0, p_com_y, 0.0)   # low: hard to flip
	body.linear_damp = 0.0
	body.angular_damp = 1.2
	body.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	body.freeze = true
	body.contact_monitor = true      # only to know "the body touches something" (the scrape sound); the wheels are rays
	body.max_contacts_reported = 4
	add_child(body)
	chassis = body
	collision_rid = body.get_rid()
	# simple, cheap shapes that stay well above the wheels' lowest point: lower body (boxes) + cabin (convex wedge)
	var bb := _body_bounds()
	body.set_meta("body_box", bb)   # CarDamage: broken parts leave the car outwards, then collide with it
	var lo := bb.position
	var hi := bb.end
	var y_low := maxf(lo.y, p_belly_y)   # the underside stays above the wheels' lowest point (default 0.30; a low car like the Supra sets its own "belly_y")
	var belt := lerpf(y_low, hi.y, 0.62)
	_ch_zlo = lo.z
	_ch_zhi = hi.z
	_ch_y = y_low
	# lower body: EXACT footprint of the model (width x length). With a breakable hood the front part only reaches the hood's underside
	# (the hood has its own shape on top), so a broken hood leaves no invisible box over the engine
	var hood_pat := CarDamage.hood_pattern(car_id)   # the hood has its own shape (Nissan / BMW: Part_Hood, Supra: Hood)
	var hood: Node3D = _model.find_child(hood_pat, true, false) as Node3D if hood_pat != "" else null
	var hb := _aabb_of(hood) if hood != null else AABB()
	var hood_zc := INF       # where the hood starts (car z); the body shapes stay under the hood's underside from here on
	var hood_top := INF
	if hood != null and hb.size.length() > 0.1 and hb.position.z > lo.z + 1.0 and hb.position.y > y_low + 0.2:
		hood_zc = hb.position.z
		hood_top = minf(hb.position.y, belt)
	# the body = a few convex pieces cut from the REAL mesh (slices along the car): the shape follows the roof line, the tapering sides and
	# the rounded ends, so a bullet / the player / another car touches the car where it really is. Old box + wedge only as a fallback.
	if not (FIT_SHAPES and _add_fit_shapes(body, lo, hi, y_low, hood_zc, hood_top)):
		if hood_zc != INF:
			_add_belly(body, lo.x, hi.x, y_low, belt, lo.z, hood_zc, true, false)
			_add_belly(body, lo.x, hi.x, y_low, hood_top, hood_zc, hi.z, false, true)
		else:
			_add_belly(body, lo.x, hi.x, y_low, belt, lo.z, hi.z, true, true)
		# cabin: convex wedge up to the real roof height
		var cab := CollisionShape3D.new()
		var hull := ConvexPolygonShape3D.new()
		var hw := (hi.x - lo.x) * 0.5
		var cx := (lo.x + hi.x) * 0.5
		var zl := hi.z - lo.z
		var zf := lo.z + zl * 0.72   # windscreen base
		var zr := lo.z + zl * 0.18   # rear window base
		var zf2 := lo.z + zl * 0.55
		var zr2 := lo.z + zl * 0.30
		var w1 := hw * 0.88
		hull.points = PackedVector3Array([
			Vector3(cx - hw, belt, zf), Vector3(cx + hw, belt, zf), Vector3(cx - hw, belt, zr), Vector3(cx + hw, belt, zr),
			Vector3(cx - w1, hi.y, zf2), Vector3(cx + w1, hi.y, zf2), Vector3(cx - w1, hi.y, zr2), Vector3(cx + w1, hi.y, zr2)])
		cab.shape = hull
		body.add_child(cab)
	_add_part_shapes(body, y_low)
	# wheel mounts (car space): hub height when the springs carry the car = WHEEL_R, so the tyres touch y = 0
	var hz := real_wheelbase * 0.5
	var my := WHEEL_R + p_spring_len - SuspensionModel.rest_compression(p_mass * 0.25, SPRING_K * p_k)   # = tyre radius + free length - static compression
	for i in 4:
		_wheel_pts.append(Vector3(half_track if i % 2 == 0 else -half_track, my, hz if i < 2 else -hz))


## Own collision shape for each breakable part (convex hull of the part's real meshes): the bumper / step / hood no longer share the
## big body box. CarDamage switches a part's shape off when it breaks, so a bullet or the player then passes where the part was.
func _add_part_shapes(body: RigidBody3D, floor_y: float = 0.30) -> void:
	var made := {}
	for pn in CarDamage.shape_keys(car_id):
		var pnode := _model.find_child(CarDamage.pattern_of(pn, CarDamage.CFG[car_id][pn]), true, false) as Node3D
		if pnode == null:
			continue
		var list: Array = pnode.find_children("*", "MeshInstance3D", true, false)
		if pnode is MeshInstance3D:
			list.append(pnode)
		var pts := PackedVector3Array()
		for n in list:
			var mi := n as MeshInstance3D
			if mi == null or mi.mesh == null:
				continue
			var hull_pts: PackedVector3Array = FitBank.hull_points(mi.mesh)   # baked
			if hull_pts.is_empty():
				continue
			var xf := _rel(mi)
			for v in hull_pts:
				var pv: Vector3 = xf * v
				pv.y = maxf(pv.y, maxf(floor_y, _belly_floor(pv.z)))   # nothing of a part's shape hangs below the belly line (which rises at the nose / tail): it would hit the ground / bumps where there is no model
				pts.append(pv)
		if pts.size() < 4:
			continue
		var y_lo := INF
		var y_hi := -INF
		for pv in pts:
			y_lo = minf(y_lo, pv.y)
			y_hi = maxf(y_hi, pv.y)
		if y_hi - y_lo < 0.05:
			continue   # the whole part sits under the belly line: no collision shape for it at all
		var shp := ConvexPolygonShape3D.new()
		shp.points = pts
		var cs := CollisionShape3D.new()
		cs.name = "Shape_" + String(pn)
		cs.shape = shp
		body.add_child(cs)
		made[String(pn)] = cs
	body.set_meta("part_shapes", made)


## Real body bounds in car space: every mesh of the model except the wheels (tyre / rim / disc / caliper) = the exact car outline.
func _body_bounds() -> AABB:
	var out := AABB()
	var first := true
	for mi in _model.find_children("*", "MeshInstance3D", true, false):
		var skip := false
		var n: Node = mi
		while n != null and n != self:
			var nm := String(n.name)
			if nm.begins_with("tire") or nm.begins_with("Rim") or nm.begins_with("brake") or nm.begins_with("Brake") or nm.begins_with("Wheel") or (nm.begins_with("Part_") and not CarDamage.stays_in_body(car_id, nm)) or CarDamage.skips_body(car_id, nm):   # Part_* (bumper / step / hood / mirrors) get their own shapes
				skip = true
				break
			n = n.get_parent()
		if skip:
			continue
		var bx := _aabb_of(mi as Node3D)
		if bx.size == Vector3.ZERO:
			continue
		out = bx if first else out.merge(bx)
		first = false
	if first or out.size.x < 1.0 or out.size.z < 2.0:   # model not found: the old fixed size
		return AABB(Vector3(-0.9, 0.3, -2.25) * SIZE_MULT, Vector3(1.8, 1.08, 4.5) * SIZE_MULT)
	return out


func _add_box(body: Node, size: Vector3, pos: Vector3) -> void:
	var cs := CollisionShape3D.new()
	var bx := BoxShape3D.new()
	bx.size = size
	cs.shape = bx
	cs.position = pos
	body.add_child(cs)


## on-screen check for the first seconds: size / scale / position of the car (set show_debug = false to remove)
func _debug_overlay(s: float) -> void:
	var all := _aabb_of(_model)
	var l := Label.new()
	l.text = "CAR  scale=%.4f  size=%.2f x %.2f x %.2f m  pos=%s  hull=%s" % [s, all.size.x, all.size.y, all.size.z, str(global_position.snapped(Vector3.ONE * 0.1)), str(collision_rid.is_valid())]
	l.add_theme_font_size_override("font_size", 20)
	l.add_theme_color_override("font_color", Color.YELLOW)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 6)
	l.position = Vector2(120, 8)
	_layer.add_child(l)
	get_tree().create_timer(12.0).timeout.connect(l.queue_free)
