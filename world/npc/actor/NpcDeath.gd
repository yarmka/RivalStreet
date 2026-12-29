extends "res://world/npc/actor/NpcDamage.gd"


func _die(dir: Vector3) -> void:
	if _dead:
		return
	_cancel_getup()
	_dead = true
	hp = 0.0
	DeathFlash.at(self, global_position)   # light white flash where a citizen dies
	if not puppet:
		NpcReward.pay(self, credit_peer, _head_kill)   # one kill = one reward (_dead guards the second call)
	credit_peer = 0
	if _car_launch and not puppet:
		NpcWorld.report_danger(global_position, 22.0, false)   # run over: the people around see it and run from that spot
	GameSfx.voice(self, "npc_death_f" if female else "npc_death_m")   # cuts a scream that is still playing
	if _steps != null:
		_steps.queue_free()
		_steps = null
	remove_from_group("npc")
	add_to_group("npc_corpse")
	_corpse_t = _rng.randf_range(CORPSE_MIN, CORPSE_MAX)
	if _hitbox != null:
		_hitbox.call("set_alive", false)
	if _react_mod != null and is_instance_valid(_react_mod):
		_react_mod.queue_free()
	_player.active = false                   # the pose freezes, the ragdoll takes over
	visible = true
	# a shot citizen keeps the momentum he had and falls forward on his face (never stops dead first)
	var vel: Vector3 = global_basis.z * maxf(speed, _recent_speed)
	if vel.length() < 2.2:
		var fw := Vector3(global_basis.z.x, 0.0, global_basis.z.z).normalized()
		vel = fw * 2.2
	if _car_launch:
		vel = Vector3.ZERO
	_knocked = false
	var thrown: Vector3 = _blast_vel
	var impulse: Vector3 = (dir.normalized() * BULLET_PUSH if dir.length_squared() > 0.01 else Vector3.ZERO) + _blast_push
	if _ragdoll == null:
		_ragdoll = RagdollController.new()
		_ragdoll.allow_missing_child = true
		_ragdoll.npc_mode = true
		_ragdoll.build(_skel, 1, 1 << 7)   # npc_mode: corpses do not collide with each other
	_pool_after_death()
	speed = 0.0
	died.emit(self)
	_start_ragdoll(vel, impulse, thrown)
	ActionGuard.verify(self, "npc_death", 0.8,
		func() -> bool: return _ragdoll == null or _ragdoll.active,
		func() -> void: _ragdoll.start(vel, impulse))


## Blood spray at the hit point (small one-shot burst, frees itself).
func _spawn_blood(pos: Vector3, dir: Vector3, amount: int) -> void:
	var root: Node = get_tree().current_scene
	if root == null:
		return
	var p := CPUParticles3D.new()
	p.one_shot = true
	p.emitting = false
	p.amount = amount
	p.lifetime = 0.6
	p.explosiveness = 1.0
	p.direction = dir.normalized() if dir.length_squared() > 0.01 else Vector3.UP
	p.spread = 35.0
	p.initial_velocity_min = 1.5
	p.initial_velocity_max = 4.0
	p.gravity = Vector3(0, -9.8, 0)
	var m := SphereMesh.new()
	m.radius = 0.025
	m.height = 0.05
	m.radial_segments = 6
	m.rings = 3
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.55, 0.02, 0.02)
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.material = mat
	p.mesh = m
	root.add_child(p)
	p.global_position = pos
	p.emitting = true
	get_tree().create_timer(1.2).timeout.connect(p.queue_free)


## A growing pool under the body a moment after it drops.
func _pool_after_death() -> void:
	await get_tree().create_timer(1.2).timeout
	if not is_inside_tree() or _ragdoll == null:
		return
	var at: Vector3 = _ragdoll.hips_position()
	BloodStains.add(get_tree().current_scene, Vector3(at.x, NpcPathData.ground_at(at.x, at.z) + 0.02, at.z), Vector3.UP, 2.0, CORPSE_MAX + 20.0, false)


## Random clothes: the "top" and "bottom" surfaces of the model get a famous colour (the texture of these surfaces is neutral grey).
func _apply_outfit() -> void:
	var mi: MeshInstance3D = null
	for n in _model.find_children("*", "MeshInstance3D", true, false):
		mi = n as MeshInstance3D
		break
	if mi == null or mi.mesh == null:
		return
	var count: int = mi.mesh.get_surface_count()
	var ti: int = _rng.randi() % TOP_COLORS.size()
	var bi: int = _rng.randi() % BOTTOM_COLORS.size()
	if TOP_COLORS[ti].is_equal_approx(BOTTOM_COLORS[bi]):
		bi = (bi + 1) % BOTTOM_COLORS.size()
	for sidx in count:
		var base := mi.mesh.surface_get_material(sidx) as BaseMaterial3D
		if base == null:
			continue
		var kind: String = String(base.resource_name)
		if kind != "top" and kind != "bottom" and count == 4:
			kind = ["skin", "hair", "top", "bottom"][sidx]   # fallback: surfaces are written in this order
		if kind != "top" and kind != "bottom":
			continue
		var ci: int = ti if kind == "top" else bi
		var key: String = "%d_%s_%d" % [npc_id, kind, ci]
		if not _outfit_cache.has(key):
			var m := base.duplicate() as BaseMaterial3D
			m.albedo_color = TOP_COLORS[ci] if kind == "top" else BOTTOM_COLORS[ci]
			_outfit_cache[key] = m
		mi.set_surface_override_material(sidx, _outfit_cache[key])


## Footsteps with the player's sounds, only for citizens close to the camera (a FootstepController costs a few audio players).
func _update_steps(delta: float) -> void:
	_steps_t -= delta
	if _steps_t > 0.0:
		return
	_steps_t = 0.5
	var cam: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	var near: bool = cam != null and not _dead and _lod != Lod.FAR and cam.global_position.distance_to(global_position) < STEP_HEAR_DIST
	if near and _ragdoll == null and _skel != null and not _knocked and not _dead and RagdollController.take_warm_slot():
		_ragdoll = RagdollController.new()   # built ahead of the first hit (one citizen per 350 ms city-wide), kept out of the tree
		_ragdoll.allow_missing_child = true
		_ragdoll.npc_mode = true
		_ragdoll.idle_detached = true
		_ragdoll.build(_skel, 1, 1 << 7)
	if near and _steps == null and _skel != null:
		var fc := FootstepController.new()
		fc.name = "Footsteps"
		add_child(fc)
		fc.setup(self, _skel)
		_steps = fc
	elif not near and _steps != null:
		_steps.queue_free()
		_steps = null


func _start_ragdoll(vel: Vector3, impulse: Vector3, thrown: Vector3 = Vector3.ZERO) -> void:
	await get_tree().physics_frame            # the physical bones must be in the tree first
	if is_instance_valid(self) and _ragdoll != null:
		_separate_from_other_corpses()
		_ragdoll.start(vel, impulse)
		if thrown != Vector3.ZERO:
			for pb in _ragdoll.bones:
				pb.linear_velocity += thrown


## A corpse collides with the world and with its OWN bones only (never with another corpse).
func _separate_from_other_corpses() -> void:
	for other in get_tree().get_nodes_in_group("npc_corpse"):
		var o := other as NpcActor
		if o == null or o == self or o._ragdoll == null:
			continue
		for a in _ragdoll.bones:
			for b in o._ragdoll.bones:
				if is_instance_valid(a) and is_instance_valid(b):
					a.add_collision_exception_with(b)
					b.add_collision_exception_with(a)


func _tick_corpse(delta: float) -> void:
	if _vanishing:
		return
	_corpse_t -= delta
	if _corpse_t > 0.0:
		return
	_vanishing = true
	var cam: Camera3D = get_viewport().get_camera_3d()
	var at: Vector3 = _ragdoll.hips_position() if _ragdoll != null else global_position
	if cam != null and cam.global_position.distance_to(at) < 90.0 and cam.is_position_in_frustum(at):
		# somebody is looking: fade it out instead of popping away
		var tw: Tween = create_tween().set_parallel(true)
		for n in _model.find_children("*", "MeshInstance3D", true, false):
			tw.tween_property(n, "transparency", 1.0, FADE_TIME)
		tw.chain().tween_callback(queue_free)
	else:
		queue_free()
