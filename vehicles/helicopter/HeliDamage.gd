extends "res://vehicles/helicopter/HeliTail.gd"

const FireFx = preload("res://weapons/FireFx.gd")


# ───────────────────────────────────────────── damage, fire, explosion ─────────────────────────────────────────────

## Bullet hit at world position pos (WeaponController): a hit in the cockpit zone kills the pilot (head or body), any hit hurts the hull.
func heli_bullet(pos: Vector3, amount: float) -> void:
	if exploded or chassis == null:
		return
	if has_meta("police_owner"):   # the police helicopter: its own health (PoliceHeli)
		(get_meta("police_owner") as Node).call("take_damage", amount)
		return
	var lp := chassis.global_transform.affine_inverse() * pos
	var cabin := lp.z > -0.6 and lp.y > 0.3 and lp.y < 2.5 and absf(lp.x) < 1.6
	if net_puppet:   # the remote player's helicopter: the shot is reported to its owner, who owns the damage
		var lan := get_tree().get_first_node_in_group("lan_net")
		if lan != null and _owner_peer > 0:
			lan.call("send_heli_damage", _owner_peer, amount, cabin)
	else:
		heli_damage(amount, cabin)


## Authority only (the device that flies it): hull damage; cabin = the hit was in the cockpit. amount >= 5000 = a rocket: destroyed at once.
func heli_damage(amount: float, cabin: bool = false) -> void:
	if exploded or net_puppet or chassis == null:
		return
	if amount >= 5000.0:
		hull_hp = 0.0
		_explode()
		return
	hull_hp = maxf(hull_hp - amount, 0.0)
	if cabin and _pilot != null and is_instance_valid(_pilot) and not _pilot.is_dead():
		_pilot.call("take_damage", 9999.0, -chassis.global_transform.basis.z)   # shot in the cockpit: the pilot dies (headshot or not)
	if hull_hp <= 0.0:
		if _fuse < 0.0:
			_fuse = FUSE_TIME
		if not _burning:
			_start_burn()
	elif hull_hp < HULL_HP * BURN_FRAC and not _burning:
		_start_burn()


## Explosion wave (ExplosionFx._vehicles): one rocket close to the helicopter destroys it completely.
func blast_hit(blast: Vector3, _shooter: int = 0) -> void:
	if exploded or chassis == null:
		return
	if chassis.global_position.distance_to(blast) > HELI_BLAST_RADIUS:
		return
	if has_meta("police_owner"):
		(get_meta("police_owner") as Node).call("take_damage", 5000.0)   # a rocket: a big part of its health (PoliceHeli)
		return
	if net_puppet:
		var lan := get_tree().get_first_node_in_group("lan_net")
		if lan != null and _owner_peer > 0:
			lan.call("send_heli_damage", _owner_peer, 9999.0, true)
		_explode()
	else:
		hull_hp = 0.0
		_explode()


func _start_burn() -> void:
	if _burning:
		return
	_burning = true
	var mdl := get_node_or_null("Model") as Node3D
	if mdl == null:
		return
	_rustify()   # the black / rusty burnt look appears ONLY now (hull below the burn limit), never on a healthy helicopter
	_make_fx(mdl, Vector3(0.0, 2.3, 0.2), Vector3.UP, true, 400.0)
	var fire := Gradient.new()
	fire.set_color(0, Color(1.0, 0.85, 0.4, 0.95))
	fire.add_point(0.4, Color(1.0, 0.4, 0.06, 0.8))
	fire.set_color(fire.get_point_count() - 1, Color(0.3, 0.05, 0.02, 0.0))
	_emitter(mdl, Vector3(0.0, 2.15, 0.4), {"amount": 16, "life": 0.7, "one_shot": false, "expl": 0.0, "dir": Vector3.UP, "spread": 20.0, "vmin": 1.0, "vmax": 2.6, "grav": Vector3(0, 1.5, 0), "size": 0.7, "s0": 0.5, "s1": 1.3, "ramp": fire, "add": true})


## The helicopter blows up: strong fire, it disappears, thick black smoke stays. The pilot inside dies.
func _explode() -> void:
	if exploded or chassis == null:
		return
	exploded = true
	_snd_kill()
	remove_from_group("helicopters")
	var root := get_tree().current_scene
	var pos := chassis.global_position + Vector3.UP * 1.0
	if _pilot != null and is_instance_valid(_pilot):
		if not _pilot.is_dead():
			_pilot.call("take_damage", 999.0, Vector3.UP * 0.05)   # dies WITHOUT being flung: the camera must not fly away with the body
		if _pilot.is_dead() and _pilot.has_method("hold_death_camera"):
			_pilot.call("hold_death_camera", pos, 9.0)             # death camera stays fixed on the wreck
		if not _pilot.is_dead():
			_exit(_pilot, false)   # (a pilot in god mode survives and is thrown out)
	if _puppet_seat != null and is_instance_valid(_puppet_seat):
		unseat_puppet(_puppet_seat)
	_puppet_seat = null
	set_piloted(false)
	engine_on = false
	rotor_power = 0.0
	if not _burning:
		_start_burn()   # burnt black look + fire / smoke on the wreck
	if not wrecked:
		_fail_rotor(chassis.global_transform)   # the blades fly off
	if net_puppet:
		chassis.freeze = true   # the remote copy just stays where it was
	else:
		# the body does NOT disappear: it is thrown a little way and lands as a wreck
		chassis.freeze = false
		chassis.can_sleep = true
		var hd := Vector2(randf_range(-1.0, 1.0), randf_range(-1.0, 1.0)).normalized()
		chassis.linear_velocity = chassis.linear_velocity * 0.5 + Vector3(hd.x * 3.5, 5.0, hd.y * 3.5)
		chassis.angular_velocity = Vector3(randf_range(-2.0, 2.0), randf_range(-1.5, 1.5), randf_range(-2.0, 2.0))
		get_tree().create_timer(12.0).timeout.connect(func() -> void:
			if is_instance_valid(chassis):
				chassis.freeze = true)
	get_tree().create_timer(90.0).timeout.connect(func() -> void:
		if is_instance_valid(self):
			for n in find_children("*", "CPUParticles3D", true, false):
				(n as CPUParticles3D).emitting = false)
	ExplosionFx.explode(root, pos, Vector3.UP, not net_puppet, 0)   # sound, shockwave, damage to people / cars around
	_boom_fx(root, pos)


func _emitter(parent: Node, pos: Vector3, o: Dictionary) -> CPUParticles3D:
	var q := CPUParticles3D.new()
	q.amount = int(o.get("amount", 20))
	q.lifetime = float(o.get("life", 1.0))
	q.one_shot = bool(o.get("one_shot", true))
	q.explosiveness = float(o.get("expl", 0.9))
	q.randomness = 0.5
	q.local_coords = false
	q.emitting = false
	var rad := float(o.get("radius", 0.0))
	if rad > 0.0:
		q.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
		q.emission_sphere_radius = rad
	q.direction = o.get("dir", Vector3.UP)
	q.spread = float(o.get("spread", 180.0))
	q.initial_velocity_min = float(o.get("vmin", 1.0))
	q.initial_velocity_max = float(o.get("vmax", 3.0))
	q.gravity = o.get("grav", Vector3(0, -9.8, 0))
	q.damping_min = float(o.get("damp", 0.0))
	q.damping_max = float(o.get("damp", 0.0)) * 1.5
	q.angle_min = -180.0
	q.angle_max = 180.0
	var sc := Curve.new()
	sc.add_point(Vector2(0.0, float(o.get("s0", 1.0))))
	sc.add_point(Vector2(1.0, float(o.get("s1", 1.0))))
	q.scale_amount_curve = sc
	if o.has("ramp"):
		q.color_ramp = o["ramp"]
	var qm := QuadMesh.new()
	if bool(o.get("streak", false)):
		qm.size = Vector2(0.05, 0.4)
		q.particle_flag_align_y = true
	else:
		var sz := float(o.get("size", 1.0))
		qm.size = Vector2(sz, sz)
	if bool(o.get("streak", false)):
		qm.material = _fx_material(true)
	elif bool(o.get("add", false)):
		qm.material = FireFx.flame_material(true)
	else:
		qm.material = FireFx.smoke_material(0.8)
	q.mesh = qm
	q.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(q)
	if parent == get_tree().current_scene:
		q.global_position = pos
	else:
		q.position = pos
	q.emitting = bool(o.get("start", true))
	return q


func _boom_fx(root: Node, pos: Vector3) -> void:
	if root == null:
		return
	var fire := Gradient.new()
	fire.set_color(0, Color(1.0, 0.96, 0.72, 1.0))
	fire.add_point(0.25, Color(1.0, 0.6, 0.12, 0.95))
	fire.add_point(0.6, Color(0.6, 0.14, 0.03, 0.6))
	fire.set_color(fire.get_point_count() - 1, Color(0.1, 0.05, 0.04, 0.0))
	var flash := Gradient.new()
	flash.set_color(0, Color(1.0, 1.0, 0.9, 1.0))
	flash.set_color(1, Color(1.0, 0.5, 0.1, 0.0))
	var spark := Gradient.new()
	spark.set_color(0, Color(1.0, 0.9, 0.5, 1.0))
	spark.set_color(1, Color(1.0, 0.25, 0.02, 0.0))
	var black := Gradient.new()
	black.set_color(0, Color(0.02, 0.02, 0.02, 0.9))
	black.add_point(0.5, Color(0.06, 0.06, 0.06, 0.6))
	black.set_color(black.get_point_count() - 1, Color(0.14, 0.14, 0.14, 0.0))
	_emitter(root, pos, {"amount": 46, "life": 1.4, "radius": 1.2, "vmin": 3.0, "vmax": 12.0, "grav": Vector3(0, 2.5, 0), "damp": 1.5, "size": 3.2, "s0": 0.4, "s1": 2.0, "ramp": fire, "add": true})          # fireball
	_emitter(root, pos, {"amount": 6, "life": 0.45, "vmin": 0.0, "vmax": 1.0, "grav": Vector3.ZERO, "size": 9.0, "s0": 0.3, "s1": 1.4, "ramp": flash, "add": true})                                   # core flash
	_emitter(root, pos, {"amount": 80, "life": 1.7, "expl": 1.0, "vmin": 8.0, "vmax": 24.0, "streak": true, "ramp": spark, "add": true})                                                            # burning fragments
	_emitter(root, pos, {"amount": 30, "life": 3.5, "radius": 1.0, "vmin": 2.0, "vmax": 9.0, "grav": Vector3(0, 1.5, 0), "damp": 0.8, "size": 3.0, "s0": 0.6, "s1": 3.5, "ramp": black})              # black burst
	var pillar := _emitter(root, pos, {"amount": 34, "life": 1.3, "one_shot": false, "expl": 0.0, "dir": Vector3.UP, "spread": 25.0, "vmin": 3.0, "vmax": 7.0, "grav": Vector3(0, 3, 0), "size": 2.0, "s0": 0.6, "s1": 1.8, "ramp": fire, "add": true})
	var column := _emitter(root, pos, {"amount": 100, "life": 7.5, "one_shot": false, "expl": 0.0, "dir": Vector3.UP, "spread": 14.0, "vmin": 4.0, "vmax": 8.0, "grav": Vector3(0, 1.5, 0), "damp": 0.2, "size": 2.2, "s0": 0.5, "s1": 4.2, "ramp": black, "start": false})   # thick black smoke, after the fire
	var l := OmniLight3D.new()
	l.light_color = Color(1.0, 0.6, 0.25)
	l.light_energy = 12.0 * FireFx.light_mul()
	l.omni_range = 35.0
	root.add_child(l)
	l.global_position = pos + Vector3.UP
	var tw := l.create_tween()
	tw.tween_property(l, "light_energy", 0.0, 0.9)
	tw.tween_callback(l.queue_free)
	var tree := get_tree()
	tree.create_timer(0.5).timeout.connect(func() -> void:
		if is_instance_valid(column):
			column.emitting = true)
	tree.create_timer(3.5).timeout.connect(func() -> void:
		if is_instance_valid(pillar):
			pillar.emitting = false)
	tree.create_timer(45.0).timeout.connect(func() -> void:
		if is_instance_valid(column):
			column.emitting = false)
	tree.create_timer(60.0).timeout.connect(func() -> void:
		if is_instance_valid(column):
			column.queue_free()
		if is_instance_valid(pillar):
			pillar.queue_free())


# ───────────────────────────────────────────── black + rusty + burn marks (same texture, only darkened + overlay) ─────────────────────────────────────────────

static func _rust_for(src: StandardMaterial3D) -> StandardMaterial3D:
	if _rust_mat != null and _rust_src == src:
		return _rust_mat
	var m := src.duplicate() as StandardMaterial3D
	m.albedo_color = Color(0.14, 0.14, 0.15, 1.0)   # the SAME texture, darkened to black
	m.roughness = 0.72
	m.metallic = 0.2
	var sz := 256
	var n1 := FastNoiseLite.new()
	n1.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n1.frequency = 0.018
	n1.fractal_octaves = 4
	n1.seed = 7
	var n2 := FastNoiseLite.new()
	n2.frequency = 0.06
	n2.seed = 11
	var n3 := FastNoiseLite.new()
	n3.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n3.frequency = 0.009
	n3.fractal_octaves = 3
	n3.seed = 23
	var col := Image.create(sz, sz, false, Image.FORMAT_RGBA8)
	var msk := Image.create(sz, sz, false, Image.FORMAT_RGBA8)
	for y in sz:
		for x in sz:
			var r := smoothstep(0.56, 0.8, n1.get_noise_2d(x, y) * 0.5 + 0.5) * 0.6          # rust patches (few: "slightly")
			var so := smoothstep(0.62, 0.8, n3.get_noise_2d(x, y) * 0.5 + 0.5) * 0.9         # burn / soot marks
			var v := n2.get_noise_2d(x, y) * 0.5 + 0.5
			var c := Color(0.36, 0.15, 0.05).lerp(Color(0.55, 0.28, 0.1), v) if r >= so else Color(0.015, 0.015, 0.015)
			col.set_pixel(x, y, c)
			var mv := maxf(r, so)
			msk.set_pixel(x, y, Color(mv, mv, mv, 1.0))
	m.detail_enabled = true
	m.detail_blend_mode = BaseMaterial3D.BLEND_MODE_MIX
	m.detail_uv_layer = BaseMaterial3D.DETAIL_UV_1
	m.detail_albedo = SafeTex.from_image(col)
	m.detail_mask = SafeTex.from_image(msk)
	_rust_src = src
	_rust_mat = m
	return m


func _rustify() -> void:
	var mdl := get_node_or_null("Model")
	if mdl == null:
		return
	for n in mdl.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		for i in mi.mesh.get_surface_count():
			var m := mi.get_active_material(i) as StandardMaterial3D
			if m != null and m.albedo_texture != null and m.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED:
				mi.set_surface_override_material(i, _rust_for(m))   # the glass stays as it is


# ───────────────────────────────────────────── remote pilot visible in the cockpit (LanNet calls these for the puppet copy) ─────────────────────────────────────────────

func seat_puppet(av: CharacterPlayer) -> void:
	if exploded or chassis == null or av == null or not is_instance_valid(av):
		return
	if _puppet_seat == av:
		return
	if not _ensure_enter_clip(av) or av._anim_player == null or av._target_skeleton == null:
		av.visual_root.visible = false
		return
	if av._ragdoll != null:
		av._ragdoll.set_vehicle_mode(true)
	if av._anim_tree != null:
		av._anim_tree.active = false
	var ap: AnimationPlayer = av._anim_player
	var sk: Skeleton3D = av._target_skeleton
	sk.reset_bone_poses()
	ap.play(CLIP_KEY)
	ap.pause()
	ap.seek(ap.get_animation(CLIP_KEY).length - 0.02, true)
	av.visual_root.global_transform = Transform3D.IDENTITY   # measure the hips with the body at the origin (helicopter space = identity)
	sk.force_update_all_bone_transforms()
	var hips := _hips_world(av)
	_puppet_seat_xf = Transform3D(Basis.IDENTITY, SEAT_HIPS - hips)
	_puppet_scale = av.visual_root.scale
	_puppet_seat = av


func unseat_puppet(av: CharacterPlayer) -> void:
	if av == null or not is_instance_valid(av):
		return
	if _puppet_seat == av:
		_puppet_seat = null
	if av._ragdoll != null:
		av._ragdoll.set_vehicle_mode(false)
	if av._anim_player != null:
		av._anim_player.stop()
	if av._anim_tree != null:
		av._anim_tree.active = true
	av.visual_root.visible = true
