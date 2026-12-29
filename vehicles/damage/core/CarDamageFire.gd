extends "res://vehicles/damage/core/CarDamageDebris.gd"
## CarDamage: الصحة والحريق والانفجار.


# ───────────── health / fire / explosion ─────────────

## amount of HP lost. from_blast: the damage came from an explosion that is already being shown (an RPG, or this car's own blast), so no new explosion is made.
func _lose_hp(amount: float, from_blast: bool) -> void:
	if exploded or amount <= 0.0:
		return
	hp -= amount
	var hold := false
	if hp <= 0.0 and not from_blast and not _may_explode():
		hp = 1.0   # the device that decided the hit explodes the car: the blast comes over the network (send_blast)
		hold = true
	if hp <= 0.0 and not hold:
		hp = 0.0
		if from_blast:
			exploded = true
			_stop_fire()
			_wreck()
			_start_fire(true)
		else:
			_explode()
	elif hp <= BURN_HP * (max_hp / CAR_HP) and not burning:   # (the fire threshold and its drain scale with the car's max HP)
		burning = true
		_start_fire(false)


func _tick_fire(delta: float) -> void:
	if _fire == null:
		return
	_fire_t += delta
	if _fire_light != null and is_instance_valid(_fire_light):
		_fire_light.light_energy = (6.0 if exploded else 3.0) * (0.78 + 0.14 * sin(_fire_t * 7.5) + 0.12 * sin(_fire_t * 23.0) * sin(_fire_t * 11.0 + 1.0)) * FireFx.light_mul()
	if burning and not exploded and _may_explode():
		_lose_hp(BURN_DRAIN * (max_hp / CAR_HP) * delta, false)


## the car blows up (this device decided it): the same explosion as an RPG, shown to the other players too
func _explode() -> void:
	if exploded or car == null or not car.is_inside_tree():
		return
	exploded = true
	_stop_fire()
	_wreck()   # charred before the blast, so the flying parts are charred too
	var pos: Vector3 = car.global_position + car.global_transform.basis.y * 0.7
	var root := get_tree().current_scene
	ExplosionFxS.explode(root, pos, Vector3.UP, true, multiplayer.get_unique_id() if multiplayer.multiplayer_peer != null else 1, false)   # a car blast: no shock wave
	var lan = root.get_node_or_null("MainMenu/LanNet") if root != null else null
	if lan != null and lan.has_method("send_blast"):
		lan.call("send_blast", pos, Vector3.UP, true)
	_start_fire(true)


func _wreck() -> void:
	if car != null and car.has_method("set_burnt"):
		car.call("set_burnt")


func _stop_fire() -> void:
	if _fire != null and is_instance_valid(_fire):
		_fire.queue_free()
	_fire = null
	_fire_light = null
	_fire_parts.clear()


## a loop of particles on the car (flames + smoke + flickering light). big = the wreck, small = a car that only starts to burn.
func _start_fire(big: bool) -> void:
	push_warning("BREADCRUMB car: fire start")
	if car == null or not car.is_inside_tree():
		return
	_stop_fire()
	_fire = Node3D.new()
	_fire.name = "CarFire"
	car.add_child(_fire)
	var bb := _body_box()
	_fire.position = Vector3(bb.get_center().x, bb.position.y + bb.size.y * 0.85, bb.get_center().z + bb.size.z * 0.22)
	var flame := ExplosionFxS._ramp([[0.0, Color(1.0, 0.97, 0.78, 0.95)], [0.22, Color(1.0, 0.68, 0.18, 0.9)], [0.55, Color(0.92, 0.28, 0.05, 0.6)], [1.0, Color(0.22, 0.04, 0.01, 0.0)]])
	var smoke := ExplosionFxS._ramp([[0.0, Color(0.12, 0.11, 0.10, 0.7)], [0.5, Color(0.22, 0.21, 0.21, 0.5)], [1.0, Color(0.4, 0.4, 0.4, 0.0)]])
	var f := _loop(Vector2(0.9 if big else 0.45, 0.4), flame, 26 if big else 10, 0.8, 0.8, 2.4, 0.6, true, 1.1 if big else 0.6)
	var sm := _loop(Vector2(0.8, 3.0), smoke, 22 if big else 12, 4.0, 1.5, 3.5, 1.0, false, 1.6 if big else 0.8)
	sm.position.y = 1.3 if big else 0.6   # smoke starts above the flames, not over them
	_fire_parts = [f, sm]
	var embers: CPUParticles3D = ExplosionFxS.make_embers(_fire, 0.9 if big else 0.5) if int(preload("res://ui/GameSettings.gd").get_value("sky_fx")) >= 1 else null
	_fire_light = OmniLight3D.new()
	_fire_light.light_color = Color(1.0, 0.55, 0.2)
	_fire_light.omni_range = 9.0 if big else 5.0
	_fire_light.position = Vector3(0, 0.5, 0)
	_fire.add_child(_fire_light)
	_fire_t = 0.0
	if big:
		var fire := _fire
		# Timers live INSIDE the fire node: when the car / fire is freed they go with it and never call a lambda whose captures are gone
		var t_big := Timer.new()
		t_big.one_shot = true
		t_big.wait_time = FIRE_BIG_S
		t_big.autostart = true
		fire.add_child(t_big)
		t_big.timeout.connect(func() -> void:
			if fire == _fire and exploded:
				(f as CPUParticles3D).emitting = false
				if is_instance_valid(embers):
					embers.emitting = false
				if _fire_light != null and is_instance_valid(_fire_light):
					_fire_light.queue_free()
					_fire_light = null)
		var t_smoke := Timer.new()
		t_smoke.one_shot = true
		t_smoke.wait_time = FIRE_SMOKE_S
		t_smoke.autostart = true
		fire.add_child(t_smoke)
		t_smoke.timeout.connect(func() -> void:
			if fire == _fire:
				_stop_fire())


func _loop(sc: Vector2, ramp: Gradient, count: int, life: float, vmin: float, vmax: float, spread_k: float, add: bool, radius: float) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.amount = count
	p.lifetime = life
	p.local_coords = false
	p.direction = Vector3.UP
	p.spread = 25.0 * spread_k
	p.initial_velocity_min = vmin * 0.5
	p.initial_velocity_max = vmax * 0.6
	p.gravity = Vector3(0.0 if add else 0.7, 1.0 if not add else 2.0, 0.0 if add else 0.25)   # the smoke leans with the wind
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = radius
	p.randomness = 0.7
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, sc.x))
	curve.add_point(Vector2(1.0, sc.y))
	p.scale_amount_curve = curve
	p.angle_min = -14.0 if add else -180.0   # flames stay upright (a tongue), smoke tumbles
	p.angle_max = 14.0 if add else 180.0
	p.color_ramp = ramp
	var quad := QuadMesh.new()
	quad.size = Vector2(1.8, 2.7) if add else Vector2.ONE * 2.2
	quad.material = FireFx.flame_material(false) if add else FireFx.smoke_material(1.0)
	p.mesh = quad
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_fire.add_child(p)
	p.emitting = true
	return p
