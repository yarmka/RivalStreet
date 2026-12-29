extends "res://vehicles/helicopter/HeliBoarding.gd"


# ───────────────────────────────────────────── break effects: smoke + electric sparks ─────────────────────────────────────────────

func _fx_texture() -> GradientTexture2D:
	if _fx_tex == null:
		var g := Gradient.new()
		g.set_color(0, Color(1, 1, 1, 1))
		g.set_color(1, Color(1, 1, 1, 0))
		_fx_tex = GradientTexture2D.new()
		_fx_tex.gradient = g
		_fx_tex.fill = GradientTexture2D.FILL_RADIAL
		_fx_tex.fill_from = Vector2(0.5, 0.5)
		_fx_tex.fill_to = Vector2(0.5, 0.0)
		_fx_tex.width = 32
		_fx_tex.height = 32
	return _fx_tex


func _fx_material(additive: bool) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if additive:
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.vertex_color_use_as_albedo = true
	m.albedo_texture = _fx_texture()
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.billboard_keep_scale = true
	m.disable_receive_shadows = true
	return m


## Continuous smoke (black or grey) + bursts of electric sparks (blue-white streaks with a faint flash) at `pos` inside `parent`.
## life = seconds before the sparks stop (the smoke thins out a bit later).
func _make_fx(parent: Node3D, pos: Vector3, dir: Vector3, black: bool, life: float) -> void:
	var smoke := CPUParticles3D.new()
	smoke.amount = 26
	smoke.lifetime = 2.4
	smoke.local_coords = false
	smoke.direction = dir
	smoke.spread = 22.0
	smoke.initial_velocity_min = 0.6
	smoke.initial_velocity_max = 1.6
	smoke.gravity = Vector3(0.0, 0.8, 0.0)
	smoke.damping_min = 0.3
	smoke.damping_max = 0.8
	smoke.angle_min = -180.0
	smoke.angle_max = 180.0
	var sc := Curve.new()
	sc.add_point(Vector2(0.0, 0.3))
	sc.add_point(Vector2(1.0, 1.5))
	smoke.scale_amount_curve = sc
	var ramp := Gradient.new()
	var c0 := Color(0.03, 0.03, 0.03, 0.8) if black else Color(0.32, 0.32, 0.33, 0.55)
	var c1 := Color(0.08, 0.08, 0.08, 0.0) if black else Color(0.2, 0.2, 0.21, 0.0)
	ramp.set_color(0, c0)
	ramp.set_color(1, c1)
	smoke.color_ramp = ramp
	var q := QuadMesh.new()
	q.size = Vector2(0.55, 0.55)
	q.material = preload("res://weapons/FireFx.gd").smoke_material(0.0)
	smoke.mesh = q
	smoke.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(smoke)
	smoke.position = pos
	var sp := CPUParticles3D.new()
	sp.one_shot = true
	sp.emitting = false
	sp.amount = 14
	sp.lifetime = 0.38
	sp.explosiveness = 1.0
	sp.randomness = 0.6
	sp.local_coords = false
	sp.direction = dir
	sp.spread = 75.0
	sp.initial_velocity_min = 1.5
	sp.initial_velocity_max = 5.0
	sp.gravity = Vector3(0.0, -9.8, 0.0)
	sp.damping_min = 0.5
	sp.damping_max = 2.0
	sp.particle_flag_align_y = true
	var r2 := Gradient.new()
	r2.set_color(0, Color(0.9, 0.97, 1.0, 1.0))
	r2.add_point(0.4, Color(0.4, 0.7, 1.0, 0.85))
	r2.set_color(r2.get_point_count() - 1, Color(0.1, 0.25, 0.9, 0.0))
	sp.color_ramp = r2
	var q2 := QuadMesh.new()
	q2.size = Vector2(0.01, 0.1)
	q2.material = _fx_material(true)
	sp.mesh = q2
	sp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(sp)
	sp.position = pos
	var l := OmniLight3D.new()
	l.light_color = Color(0.6, 0.8, 1.0)
	l.light_energy = 0.0
	l.omni_range = 2.5
	l.shadow_enabled = false
	sp.add_child(l)
	_fx.append({"sp": sp, "smoke": smoke, "light": l, "next": 0.0, "age": 0.0, "life": life})


func _fx_tick(delta: float) -> void:
	if _fx.is_empty() and _wires.is_empty():
		return
	_fx_t += delta
	for k in range(_fx.size() - 1, -1, -1):
		var f: Dictionary = _fx[k]
		var sp: CPUParticles3D = f["sp"]
		var smoke: CPUParticles3D = f["smoke"]
		if not is_instance_valid(sp) or not is_instance_valid(smoke):
			_fx.remove_at(k)
			continue
		f["age"] = float(f["age"]) + delta
		var age := float(f["age"])
		if age > float(f["life"]) * 1.3:
			smoke.emitting = false
		if age > float(f["life"]) * 1.3 + 3.0:
			smoke.queue_free()
			sp.queue_free()
			_fx.remove_at(k)
			continue
		if age > float(f["life"]):
			continue
		f["next"] = float(f["next"]) - delta
		if float(f["next"]) <= 0.0:
			f["next"] = randf_range(0.1, 0.65)
			sp.restart()
			sp.emitting = true
			var l: OmniLight3D = f["light"]
			l.light_energy = 1.0
			l.create_tween().tween_property(l, "light_energy", 0.0, 0.18)
	for w in _wires:    # hanging wires sway
		var pv: Node3D = w[0]
		if is_instance_valid(pv):
			var ph: float = w[1]
			pv.rotation = Vector3(sin(_fx_t * 2.6 + ph) * 0.09, 0.0, cos(_fx_t * 2.1 + ph * 1.7) * 0.09)
