extends "res://vehicles/car/CarSetup.gd"


# ───────────── model fit (size + ground + wheelbase centre) ─────────────

## The glb's unit scale is unreliable (the old fixed scale made the car microscopic / invisible), so the size is measured:
## wheelbase from the 4 "Rim*" meshes -> scaled to the real 2.857 m, wheelbase centre on the origin, tyres on y = 0.
func _fit_model() -> void:
	_model.scale = Vector3.ONE
	_model.position = Vector3.ZERO
	var zs: Array[float] = []
	var xs: Array[float] = []
	for r in _model.find_children("Rim*", "MeshInstance3D", true, false):
		var c := _aabb_of(r as Node3D).get_center()
		zs.append(c.z)
		xs.append(c.x)
	var all := _aabb_of(_model)
	var s := 1.0
	var zc := all.get_center().z
	var xc := all.get_center().x
	if zs.size() >= 2 and (zs.max() - zs.min()) > 0.01:
		s = real_wheelbase / (zs.max() - zs.min())
		zc = (zs.max() + zs.min()) * 0.5
		xc = (xs.max() + xs.min()) * 0.5
	elif all.size.z > 0.01:
		s = real_length / all.size.z
	_model.scale = Vector3.ONE * s
	_model.position = Vector3(-xc * s, -all.position.y * s, -zc * s)
	print("Car: model scale = ", snappedf(s, 0.0001), "  size (m) = ", (all.size * s).snapped(Vector3.ONE * 0.01))
	# light: far parts are culled, tiny interior bits do not cast shadows
	for mi in _model.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		m.visibility_range_end = 120.0
		m.visibility_range_end_margin = 10.0
		m.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
		var sz := m.get_aabb().size * m.global_transform.basis.get_scale()
		if maxf(sz.x, maxf(sz.y, sz.z)) < 0.6:
			m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


# ───────────── wheel rig: every wheel spins, the front ones steer, all of them follow the suspension ─────────────

## The glb has the wheel parts as loose nodes (tire*, Rim*, brake disc*, Brake* = caliper). They are grouped per corner (nearest rim) under
## two pivots at the hub:  steer (turns with the steering, moves with the suspension)  ->  spin (turns with the road speed). The caliper
## only gets the steer pivot (it does not spin), the tyre / rim / disc get both.
func _build_wheels() -> void:
	var prefixes := ["tire", "Rim", "brake disc", "Brake"]
	var parts: Array[Node3D] = []
	for n in _model.find_children("*", "Node3D", true, false):
		var nm := String(n.name)
		var ok := false
		for pf in prefixes:
			if nm.begins_with(pf):
				ok = true
		if not ok:
			continue
		var par := n.get_parent()
		var par_is_part := false
		for pf in prefixes:
			if String(par.name).begins_with(pf):
				par_is_part = true
		if par_is_part:
			continue   # the mesh nodes inside a wheel part ("Rim_Material ...") are not parts of their own
		parts.append(n as Node3D)
	# corners from the 4 rims
	var corners: Array = [null, null, null, null]
	for n in parts:
		if String(n.name).begins_with("Rim"):
			var c := _aabb_of(n).get_center()
			var idx := (0 if c.z > 0.0 else 2) + (0 if c.x > 0.0 else 1)
			if corners[idx] == null:
				corners[idx] = c
	for i in 4:
		if corners[i] == null:
			push_warning("Car: wheel rim %d not found, the wheels will not animate" % i)
			return
	var rigs: Array = []
	for i in 4:
		var steer := Node3D.new()
		steer.name = "WheelSteer%d" % i
		steer.position = corners[i]
		add_child(steer)
		var spin := Node3D.new()
		spin.name = "WheelSpin%d" % i
		steer.add_child(spin)
		var cal := Node3D.new()   # caliper: steers, does not spin (gets the same straightening as the wheel, set every frame)
		cal.name = "WheelCal%d" % i
		steer.add_child(cal)
		rigs.append({"steer": steer, "spin": spin, "cal": cal, "front": i < 2, "rest_y": float((corners[i] as Vector3).y)})
	var radius := 0.0
	for n in parts:
		var bb := _aabb_of(n)
		var c := bb.get_center()
		var best := -1
		var bd := 1e9
		for i in 4:
			var d := Vector2(c.x - (corners[i] as Vector3).x, c.z - (corners[i] as Vector3).z).length()
			if d < bd:
				bd = d
				best = i
		if best < 0 or bd > 0.6 * SIZE_MULT or absf(c.y - (corners[best] as Vector3).y) > 0.45 * SIZE_MULT:
			continue
		var nm := String(n.name)
		var rig: Dictionary = rigs[best]
		if nm.begins_with("tire") or nm.begins_with("Rim"):   # BMW: separate tyre; Supra: tyre + rim are one mesh named Rim_*
			radius = maxf(radius, bb.size.y * 0.5)
		if nm.begins_with("Brake") and not nm.begins_with("Brake disc"):
			n.reparent(rig["cal"], true)     # caliper: steers and follows the suspension, does not spin
		else:
			n.reparent(rig["spin"], true)
	if _prof.has("hub_mats"):
		_adopt_hub_parts(rigs, corners, _prof["hub_mats"])
	_whl = rigs
	if radius > 0.1:
		_whl_r = float(_prof.get("spin_r", radius))   # spin_r: profile override (the armored truck tyre meshes have stray vertices that inflate the measured radius)
	print("Car: wheel rig ready, tyre radius = ", snappedf(_whl_r, 0.001), " m")


## Land Cruiser: Rim_* is only the tyre. The alloy rim, hub, studs and axle are separate Chrome / MetalBlack meshes sitting in the body, so the tyre rolled and steered while the rim stood still. Every such mesh close to a hub joins that wheel: rim, hub and studs roll + steer, the brake caliper (a little ahead of the hub) only steers (hub_mats in the profile).
func _adopt_hub_parts(rigs: Array, corners: Array, mats: Array) -> void:
	var n_spin := 0
	var n_cal := 0
	for n in _model.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var mat := mi.get_active_material(0)
		if mat == null or not mats.has(String(mat.resource_name)):
			continue
		var c := _aabb_of(mi).get_center()
		var best := -1
		var br := 1e9
		for i in 4:
			var cr: Vector3 = corners[i]
			if absf(c.x - cr.x) > 0.4 * SIZE_MULT or c.x * cr.x < 0.0:
				continue
			var r := Vector2(c.y - cr.y, c.z - cr.z).length()
			if r < br:
				br = r
				best = i
		if best < 0 or br > 0.3 * SIZE_MULT:
			continue
		var hub: Vector3 = corners[best]
		var rig: Dictionary = rigs[best]
		if c.z - hub.z > 0.1 * SIZE_MULT:
			mi.reparent(rig["cal"], true)
			n_cal += 1
		else:
			mi.reparent(rig["spin"], true)
			n_spin += 1
	print("Car: hub parts joined the wheels, rolling ", n_spin, ", caliper ", n_cal)


# ───────────── crash: the rubber splits and crumbles ─────────────
var _tyre_hurt: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _tyre_orig: Dictionary = {}    # MeshInstance3D -> its untouched mesh


## level 0..1: cracks open around one side of the tyre; above ~0.6 chunks of rubber tear out and fall on the road.
func tyre_break(i: int, level: float) -> void:
	if i < 0 or i > 3 or _whl[i] == null or _gone[i] or level <= _tyre_hurt[i] + 0.05:
		return
	_tyre_hurt[i] = minf(level, 1.0)
	var spin := (_whl[i] as Dictionary)["spin"] as Node3D
	var thrown := 0
	for node in spin.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var src: Mesh = _tyre_orig.get(mi, mi.mesh)
		var to_spin: Transform3D = spin.global_transform.affine_inverse() * mi.global_transform
		var box: AABB = to_spin * src.get_aabb()
		if maxf(box.size.y, box.size.z) < _whl_r * 1.5:
			continue   # hub cap / valve, not the rubber
		_tyre_orig[mi] = src
		var am := ArrayMesh.new()
		for s in src.get_surface_count():
			var arrays := src.surface_get_arrays(s)
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
			var idx := PackedInt32Array()
			if arrays[Mesh.ARRAY_INDEX] != null:
				idx = arrays[Mesh.ARRAY_INDEX]
			else:
				for v in verts.size():
					idx.append(v)
			var tris: Array = []
			for f in range(0, idx.size() - 2, 3):
				_split_tri(tris, verts[idx[f]], verts[idx[f + 1]], verts[idx[f + 2]], norms[idx[f]], norms[idx[f + 1]], norms[idx[f + 2]], 2)
			var out_v := PackedVector3Array()
			var out_n := PackedVector3Array()
			var torn: Dictionary = {}
			var rng := RandomNumberGenerator.new()
			var at := float(i) * 1.9 + 0.7
			for t in tris:
				var mid: Vector3 = to_spin * ((t[0] + t[1] + t[2]) / 3.0)
				var ang := atan2(mid.z, mid.y)
				var rad := Vector2(mid.y, mid.z).length() / maxf(_whl_r, 0.05)
				var near := clampf(1.0 - absf(wrapf(ang - at, -PI, PI)) / (0.7 + 1.6 * level), 0.0, 1.0)
				var cell := int(floorf((ang + rad * 0.8 + mid.x * 7.0) * 6.0)) * 31 + int(floorf(mid.x * 14.0 + ang * 2.0))
				rng.seed = cell + 977 * i + 100000
				var h := rng.randf()
				if rad > 0.72 and level > 0.55 and h < (level - 0.5) * 1.5 * near:
					if not torn.has(cell):
						torn[cell] = [PackedVector3Array(), PackedVector3Array()]
					for c in 3:
						(torn[cell] as Array)[0].append(mi.global_transform * (t[c] as Vector3))
						(torn[cell] as Array)[1].append((mi.global_transform.basis.orthonormalized() * (t[3 + c] as Vector3)).normalized())
					continue
				var cracked := rad > 0.6 and h < level * 1.4 * near
				var centre: Vector3 = (t[0] + t[1] + t[2]) / 3.0
				for c in 3:
					var v: Vector3 = t[c]
					if cracked:
						v = centre + (v - centre) * 0.72   # open split all around the flake
						v += (t[3 + c] as Vector3) * (h - 0.4 * level) * 0.012
					out_v.append(v)
					out_n.append(t[3 + c])
			if out_v.is_empty():
				out_v = PackedVector3Array([Vector3.ZERO, Vector3.ZERO, Vector3.ZERO])
				out_n = PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP])
			var a2: Array = []
			a2.resize(Mesh.ARRAY_MAX)
			a2[Mesh.ARRAY_VERTEX] = out_v
			a2[Mesh.ARRAY_NORMAL] = out_n
			am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a2)
			am.surface_set_material(am.get_surface_count() - 1, mi.get_active_material(s))
			var vel := chassis.linear_velocity if chassis != null else Vector3.ZERO
			for cell in torn:
				if thrown >= 7:
					break
				thrown += 1
				var away := Vector3(randf_range(-2.0, 2.0), randf_range(1.0, 3.5), randf_range(-2.0, 2.0))
				CarShards.piece(get_tree().current_scene, (torn[cell] as Array)[0], (torn[cell] as Array)[1], PackedVector2Array(),
					mi.get_active_material(s), vel * 0.6 + away, chassis)
		mi.mesh = am


static func _split_tri(out: Array, a: Vector3, b: Vector3, c: Vector3, na: Vector3, nb: Vector3, nc: Vector3, depth: int) -> void:
	if depth <= 0:
		out.append([a, b, c, na, nb, nc])
		return
	var ab := (a + b) * 0.5
	var bc := (b + c) * 0.5
	var ca := (c + a) * 0.5
	var nab := (na + nb).normalized()
	var nbc := (nb + nc).normalized()
	var nca := (nc + na).normalized()
	_split_tri(out, a, ab, ca, na, nab, nca, depth - 1)
	_split_tri(out, ab, b, bc, nab, nb, nbc, depth - 1)
	_split_tri(out, ca, bc, c, nca, nbc, nc, depth - 1)
	_split_tri(out, ab, bc, ca, nab, nbc, nca, depth - 1)


func _restore_tyre_rubber() -> void:
	for mi in _tyre_orig:
		if is_instance_valid(mi):
			(mi as MeshInstance3D).mesh = _tyre_orig[mi]
	_tyre_orig.clear()
	_tyre_hurt = [0.0, 0.0, 0.0, 0.0]


# ───────────── punctured tyres ─────────────

func _tyre_sag(i: int) -> float:   # the corner sits lower on a flat tyre / bare rim (smaller rolling radius, m)
	return 0.045 * _flat[i] + (0.07 if _shed[i] else 0.0) + (0.11 if _gone[i] else 0.0)


## Ride height lost at corner i because the body next to it was crushed (CarDamage.corner_sag): a crumpled front / side presses on the axle.
func _dmg_sag(i: int) -> float:
	return _dmg.corner_sag(i) if _dmg != null and is_instance_valid(_dmg) else 0.0


## Damper strength of corner i after crashes (1 = undamaged).
func _dmg_damp(i: int) -> float:
	return _dmg.corner_damper(i) if _dmg != null and is_instance_valid(_dmg) else 1.0


## Everything that makes the hub of corner i sit lower than the springs alone would hold it (m): flat / bare / torn-off tyre + crash damage.
func _corner_sag(i: int) -> float:
	return _tyre_sag(i) + _dmg_sag(i)


const GONE_DRAG := 320.0   # N per m/s: the bare hub of a torn-off wheel grinds on the road
const CAMBER_MAX := 0.12   # rad: a wheel bent to the limit leans this far in at the top (section 5)
const TOE_MAX := 0.07      # rad: ... and points in this much (toe-in)
const BENT_DRAG := 220.0   # N per m/s of extra drag on a wheel bent by a crash (cars section 3)


## Where a crash pushed wheel i (car metres).
func _wheel_shift(i: int) -> Vector3:
	return _dmg.wheel_shift[i] if _dmg != null and is_instance_valid(_dmg) else Vector3.ZERO


## A crash so hard that the car cannot drive any more.
func _is_crash_wrecked() -> bool:
	return _dmg != null and is_instance_valid(_dmg) and _dmg.wrecked


## 0..1: how badly a crash bent wheel i (CarDamage.wheel_dmg).
func _wheel_bent(i: int) -> float:
	return _dmg.wheel_damage(i) if _dmg != null and is_instance_valid(_dmg) else 0.0


## 0.35..1: engine / top speed factor of the crash damage (front dent, lost HP).
func _dmg_power() -> float:
	return _dmg.power_factor() if _dmg != null and is_instance_valid(_dmg) else 1.0


## Steering (rad, + = left) the car pulls by itself because of crash damage.
func _dmg_pull() -> float:
	return _dmg.pull_bias() if _dmg != null and is_instance_valid(_dmg) else 0.0


func _tyre_grip(i: int) -> float:
	return (1.0 - 0.35 * _flat[i]) * (0.7 if _shed[i] else 1.0) * (1.0 - 0.3 * _wheel_bent(i)) * (0.55 if _gone[i] else 1.0)


func _tyre_drag(i: int) -> float:
	return FLAT_DRAG * _flat[i] + (SHED_DRAG if _shed[i] else 0.0) + BENT_DRAG * _wheel_bent(i) + (GONE_DRAG if _gone[i] else 0.0)


func _tyre_shrink(i: int, rig: Dictionary) -> float:
	if _shed[i]:
		return 1.0 if bool(rig.get("bare", false)) else 0.82   # models with a separate tyre show the bare rim; the others just get smaller
	return 1.0 - 0.06 * _flat[i]


## A bullet hit wheel i (CarDamage.bullet_hit): the air escapes.
func tyre_shot(i: int, net: bool = false) -> void:
	if i < 0 or i > 3 or (_remote and not net) or _whl[i] == null or _flat_on[i]:
		return
	_flat_on[i] = true
	_flat_t[i] = 0.0
	GameSfx.play_at(self, "tyre_hiss", ((_whl[i] as Dictionary)["steer"] as Node3D).global_position)


## A very hard crash at wheel i (CarDamage._crumple_add) tears the whole wheel off: it flies away on its own, the corner sags, the hub drags and grips
## little, and the car pulls hard to that side (wheel_dmg is set to 1). No randomness: it leaves along the car's side, forward speed + a little lift.
func wheel_detach(i: int, from_pos: Vector3 = Vector3.ZERO) -> void:
	if i < 0 or i > 3 or _whl[i] == null or _gone[i] or chassis == null:
		return
	_gone[i] = true
	_flat[i] = maxf(_flat[i], 0.6)
	if _dmg != null and is_instance_valid(_dmg):
		_dmg.wheel_dmg[i] = 1.0
	var rig: Dictionary = _whl[i]
	var spin := rig["spin"] as Node3D
	var scene := get_tree().current_scene
	if scene != null:
		var xf := chassis.global_transform
		var side := xf.basis.x * (1.0 if i % 2 == 0 else -1.0)
		var body := RigidBody3D.new()
		body.mass = 22.0
		body.collision_layer = 0   # it only touches the world, never the cars or the people
		body.collision_mask = 1
		var sh := CollisionShape3D.new()
		var sp := SphereShape3D.new()
		sp.radius = maxf(_whl_r, 0.2)
		sh.shape = sp
		body.add_child(sh)
		var vis := spin.duplicate() as Node3D
		vis.basis = Basis.IDENTITY
		body.add_child(vis)
		scene.add_child(body)
		body.global_transform = Transform3D(xf.basis, spin.global_position)
		var vel := chassis.linear_velocity
		body.linear_velocity = vel * 0.9 + side * 3.5 + xf.basis.y * 2.5
		body.angular_velocity = side * (vel.length() / maxf(_whl_r, 0.2)) * 0.5
		get_tree().create_timer(12.0).timeout.connect(body.queue_free)
	GameSfx.play_at(self, "tyre_blowout", (rig["steer"] as Node3D).global_position)


## New wheels (the car was called again / repaired).
func _restore_wheels() -> void:
	_restore_tyre_rubber()
	for i in 4:
		if _gone[i]:
			_gone[i] = false
			if _whl[i] != null:
				((_whl[i] as Dictionary)["steer"] as Node3D).visible = true
		_bend_vis[i] = 0.0


func _shed_rubber(i: int) -> void:
	var list: Array[int] = []
	if SHED_ALL_TYRES:
		list.append_array([0, 1, 2, 3])
	else:
		list.append(i)
	for j in list:
		if _shed[j] or _whl[j] == null:
			continue
		_shed[j] = true
		_flat_on[j] = true
		_flat[j] = 1.0
		_rim_burst(j)
		var rig: Dictionary = _whl[j]
		for c in (rig["spin"] as Node3D).get_children():
			if String(c.name).begins_with("tire"):   # separate tyre mesh: gone, only the rim stays
				(c as Node3D).visible = false
				rig["bare"] = true
	GameSfx.play_at(self, "tyre_blowout", ((_whl[i] as Dictionary)["steer"] as Node3D).global_position)


## New tyres (the car was called again from the phone).
func _fix_tyres() -> void:
	_restore_wheels()
	for i in 4:
		_flat[i] = 0.0
		_flat_on[i] = false
		_flat_t[i] = 0.0
		if _shed[i] and _whl[i] != null:
			var rig: Dictionary = _whl[i]
			for c in (rig["spin"] as Node3D).get_children():
				if String(c.name).begins_with("tire"):
					(c as Node3D).visible = true
			rig["bare"] = false
		_shed[i] = false
		var rsp = _rim_sp[i]
		if rsp != null and is_instance_valid(rsp):
			(rsp as CPUParticles3D).emitting = false
		var rsn = _rim_snd[i]
		if rsn != null and is_instance_valid(rsn) and (rsn as AudioStreamPlayer3D).playing:
			(rsn as AudioStreamPlayer3D).stop()
		var sp = _scrub[i]
		if sp != null and is_instance_valid(sp) and (sp as AudioStreamPlayer3D).playing:
			(sp as AudioStreamPlayer3D).stop()


## Per frame: the air goes out, the scrub / squeal loop of each flat tyre follows the speed, the rubber is torn off after a while.
func _update_flat_fx(delta: float) -> void:
	var spd := _speed() if (_drive or _remote) else 0.0
	_update_rim_fx(delta)
	for i in 4:
		if not _flat_on[i] and _flat[i] <= 0.0:
			continue
		_flat[i] = move_toward(_flat[i], 1.0 if _flat_on[i] else 0.0, delta / FLAT_TIME)
		if _drive and not _shed[i] and spd > 3.0:
			_flat_t[i] += delta
			if _flat_t[i] >= SHED_AFTER:
				_shed_rubber(i)
		var sp = _scrub[i]
		if sp == null and _flat[i] > 0.3 and _whl[i] != null:
			var np := AudioStreamPlayer3D.new()
			np.stream = GameSfx.looped("tyre_scrub")
			np.bus = GameSfx.bus_name()
			np.unit_size = 6.0
			np.max_distance = 60.0
			np.volume_linear = 0.0
			((_whl[i] as Dictionary)["steer"] as Node3D).add_child(np)
			_scrub[i] = np
			sp = np
		if sp == null or not is_instance_valid(sp) or (sp as AudioStreamPlayer3D).stream == null:
			continue
		var p3 := sp as AudioStreamPlayer3D
		var want := clampf((spd - 1.5) / 10.0, 0.0, 1.0) * clampf(_flat[i] * 1.5, 0.0, 1.0) * (0.0 if _shed[i] else 0.8)   # a burst tyre has no rubber left: the metal scrape (_update_rim_fx) takes over
		p3.volume_linear = lerpf(p3.volume_linear, want, 1.0 - exp(-delta * 8.0))
		p3.pitch_scale = lerpf(0.9, 1.15, clampf(spd / 30.0, 0.0, 1.0))
		if want > 0.02 and not p3.playing:
			p3.play()
		elif want <= 0.02 and p3.volume_linear < 0.01 and p3.playing:
			p3.stop()


# ───────────── burst tyre: bare rim sparks + metal scrape ─────────────
## When the rubber is gone (_shed) the rim runs on the road: light sparks fly back from behind that wheel (more and faster the faster the car goes),
## with a metal scrape that follows the speed. The tyre itself leaves no mark / squeal / smoke (CarForces zeroes its skid).
const RIM_MIN_SPD := 2.5        # m/s: slower than this the rim only drags, no sparks
const RIM_FULL_SPD := 28.0      # m/s: sparks and scrape at full strength
var _rim_sp: Array = [null, null, null, null]    # CPUParticles3D sparks per bare rim
var _rim_snd: Array = [null, null, null, null]   # AudioStreamPlayer3D metal scrape loop per bare rim
static var _rim_wav: AudioStreamWAV


func _make_sparks(one_shot: bool) -> CPUParticles3D:
	var c := CPUParticles3D.new()
	c.one_shot = one_shot
	c.emitting = false
	c.amount = 28 if one_shot else 36
	c.lifetime = 0.5 if one_shot else 0.42
	c.lifetime_randomness = 0.4
	c.explosiveness = 1.0 if one_shot else 0.0
	c.local_coords = false
	c.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	c.emission_sphere_radius = 0.05
	c.direction = Vector3.UP
	c.spread = 180.0 if one_shot else 20.0
	c.initial_velocity_min = 1.5
	c.initial_velocity_max = 4.0
	c.gravity = Vector3(0.0, -9.8, 0.0)
	c.particle_flag_align_y = true   # the streak lies along its flight
	c.scale_amount_min = 0.6
	c.scale_amount_max = 1.2
	var ramp := Gradient.new()
	ramp.set_color(0, Color(1.0, 0.95, 0.75, 1.0))   # white-yellow hot
	ramp.add_point(0.35, Color(1.0, 0.6, 0.18, 0.95))
	ramp.set_color(ramp.get_point_count() - 1, Color(0.6, 0.12, 0.02, 0.0))   # cools to dark red and gone
	c.color_ramp = ramp
	var qm := QuadMesh.new()
	qm.size = Vector2(0.012, 0.075)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.vertex_color_use_as_albedo = true
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.billboard_keep_scale = true
	qm.material = m
	c.mesh = qm
	c.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return c


## where the rim touches the road (world): under the hub of the drawn wheel
func _rim_point(i: int) -> Vector3:
	var st := (_whl[i] as Dictionary)["steer"] as Node3D
	return st.global_position - global_transform.basis.y * (_whl_r * 0.8)


## the bang: a short burst of sparks the moment the rubber tears off
func _rim_burst(i: int) -> void:
	if _whl[i] == null or not is_inside_tree():
		return
	var c := _make_sparks(true)
	add_child(c)
	c.global_position = _rim_point(i)
	c.direction = global_transform.basis.y
	c.initial_velocity_max = 5.0
	c.restart()
	c.emitting = true
	get_tree().create_timer(1.2).timeout.connect(func() -> void:
		if is_instance_valid(c):
			c.queue_free())


## a seamless 1.2 s loop of grinding metal (made by code once, no sound file needed): a rough screech + gritty noise, pulsing like the rim bouncing on the road
static func _rim_scrape_stream() -> AudioStreamWAV:
	if _rim_wav != null:
		return _rim_wav
	var rate := 22050
	var n := int(rate * 1.2)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4711
	var noise := PackedFloat32Array()
	noise.resize(n)
	var lp1 := 0.0
	var lp2 := 0.0
	for i in n:   # band-limited noise: (low-pass 1) - (low-pass 2) = grit around 1-3 kHz
		var w := rng.randf_range(-1.0, 1.0)
		lp1 += (w - lp1) * 0.45
		lp2 += (w - lp2) * 0.08
		noise[i] = lp1 - lp2
	var xf := int(rate * 0.06)   # cross-fade the end into the start so the loop has no click
	for i in xf:
		var t := float(i) / float(xf)
		noise[n - xf + i] = noise[n - xf + i] * (1.0 - t) + noise[i] * t
	var data := PackedByteArray()
	data.resize(n * 2)
	for i in n:
		var t := float(i) / float(rate)
		var screech := sin(TAU * 612.0 * t + 2.0 * sin(TAU * 5.0 * t)) * 0.5 + sin(TAU * 1224.0 * t) * 0.25   # whole cycles in 1.2 s: seamless
		var pulse := 0.65 + 0.35 * sin(TAU * 15.0 * t)
		var v := (noise[i] * 1.6 + screech * 0.35) * pulse
		var q := clampi(int(v * 14000.0), -32768, 32767)
		data.encode_s16(i * 2, q)
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = rate
	wav.stereo = false
	wav.data = data
	wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
	wav.loop_begin = 0
	wav.loop_end = n
	_rim_wav = wav
	return wav


func _update_rim_fx(delta: float) -> void:
	var vel := Vector3.ZERO
	if _drive and chassis != null:
		vel = chassis.linear_velocity
	elif _remote:
		vel = global_transform.basis.z * _rem_spd
	vel.y = 0.0
	var s := vel.length()
	var k := clampf((s - RIM_MIN_SPD) / (RIM_FULL_SPD - RIM_MIN_SPD), 0.0, 1.0)
	for i in 4:
		var bare: bool = _shed[i] and not _gone[i] and _whl[i] != null
		var on: bool = bare and s > RIM_MIN_SPD and _grounded > 0
		var sp = _rim_sp[i]
		var sn = _rim_snd[i]
		if bare and sp == null:
			var c := _make_sparks(false)
			add_child(c)
			_rim_sp[i] = c
			sp = c
		if bare and sn == null:
			var a := AudioStreamPlayer3D.new()
			a.stream = _rim_scrape_stream()
			a.bus = GameSfx.bus_name()
			a.unit_size = 6.0
			a.max_distance = 70.0
			a.volume_linear = 0.0
			((_whl[i] as Dictionary)["steer"] as Node3D).add_child(a)
			_rim_snd[i] = a
			sn = a
		if sp != null and is_instance_valid(sp):
			var c3 := sp as CPUParticles3D
			if on:
				c3.global_position = _rim_point(i)
				c3.direction = (-vel.normalized() + Vector3.UP * (0.45 + 0.25 * k)).normalized()   # thrown back from behind the tyre, a little up
				c3.initial_velocity_min = lerpf(1.0, 3.0, k)
				c3.initial_velocity_max = lerpf(2.2, 7.0, k)
				if "amount_ratio" in c3:
					c3.set("amount_ratio", lerpf(0.25, 1.0, k))   # few sparks when slow, more when fast
			c3.emitting = on
		if sn != null and is_instance_valid(sn):
			var p3 := sn as AudioStreamPlayer3D
			var want := (0.25 + 0.6 * k) if on else 0.0
			p3.volume_linear = lerpf(p3.volume_linear, want, 1.0 - exp(-delta * 10.0))
			p3.pitch_scale = lerpf(0.8, 1.35, k)
			if want > 0.02 and not p3.playing:
				p3.play()
			elif want <= 0.02 and p3.volume_linear < 0.01 and p3.playing:
				p3.stop()


## The point on the ground right under the DRAWN wheel i (the hub of the model's own rim, not the physics ray): where its mark / smoke has to start.
## `cp` / `n` = the ground contact of that wheel (gives the ground height and slope).
func tyre_ground_point(i: int, cp: Vector3, n: Vector3) -> Vector3:
	var rig = _whl[i] if i >= 0 and i < _whl.size() else null
	if rig == null:
		return cp
	var st := (rig as Dictionary)["steer"] as Node3D
	if st == null or not is_instance_valid(st):
		return cp
	var g: Vector3 = to_global(Vector3(st.position.x, 0.0, st.position.z))
	var nn := n.normalized() if n.is_finite() and n.length_squared() > 0.5 else Vector3.UP
	if absf(nn.y) < 0.2:
		return cp
	return g - Vector3.UP * (nn.dot(g - cp) / nn.y)   # slide down (vertically) onto the ground plane through cp


func _update_wheels(delta: float) -> void:
	if _whl[0] == null or chassis == null:
		return
	var spd := 0.0
	if _drive:
		spd = chassis.linear_velocity.dot(chassis.global_transform.basis.z)
	elif _remote:
		spd = _rem_spd
	var kk := 1.0 - exp(-delta * 28.0)
	var ack := SteeringModel.ackermann(_steer, real_wheelbase, half_track)   # x = left wheel, y = right wheel: the inner wheel turns more
	var roll_k := WHEEL_R / maxf(_whl_r, 0.05)   # physics radius -> drawn radius: the drawn wheel turns as fast as the road passes under it
	for i in 4:
		var rig: Dictionary = _whl[i]
		_susp_vis[i] = lerpf(_susp_vis[i], _susp_dy[i], kk)
		var st: Node3D = rig["steer"]
		st.position.y = float(rig["rest_y"]) + clampf(_susp_vis[i], -0.30, 0.20) - 0.03 * _flat[i]
		if not rig.has("rest_xz"):
			rig["rest_xz"] = Vector2(st.position.x, st.position.z)
		var moved: Vector3 = _wheel_shift(i)
		st.position.x = (rig["rest_xz"] as Vector2).x + moved.x
		st.position.z = (rig["rest_xz"] as Vector2).y + moved.z
		var fix := front_yaw_fix if bool(rig["front"]) else 0.0
		var bend: float = 0.0 if _gone[i] else _wheel_bent(i)
		_bend_vis[i] = lerpf(_bend_vis[i], bend, kk * 0.5)
		var side := 1.0 if i % 2 == 0 else -1.0   # +X (left) wheels lean their top towards -X: the car's centre
		var toe := -side * TOE_MAX * _bend_vis[i]
		var wob: float = _bend_vis[i] * _bend_vis[i]   # a buckled rim wobbles once per turn
		st.rotation = Vector3(0.0, ((ack.x if i == 0 else ack.y) if bool(rig["front"]) else 0.0) + toe + cos(_whl_ang[i]) * 0.055 * wob, side * CAMBER_MAX * _bend_vis[i] + sin(_whl_ang[i]) * 0.085 * wob)
		st.visible = not _gone[i]
		(rig["cal"] as Node3D).rotation.y = fix
		if _drive:   # driven here: every wheel turns with its own physical spin (burnout / wheelspin / lock-up show on the wheel)
			_whl_ang[i] = fposmod(_whl_ang[i] + _whf_w[i] * roll_k * delta if i < 2 else _whl_ang[i] + _whl_w[i - 2] * roll_k * delta, TAU)
		else:
			_whl_ang[i] = fposmod(_whl_ang[i] + spd / _whl_r * delta, TAU)
		# straighten first (Ry), then roll around the wheel's own axle (Rx): the old code rolled around the wrong axis, so the front wheels wobbled and looked crooked
		(rig["spin"] as Node3D).basis = Basis(Vector3.RIGHT, _whl_ang[i]) * Basis(Vector3.UP, fix) * Basis.from_scale(Vector3.ONE * _tyre_shrink(i, rig))
