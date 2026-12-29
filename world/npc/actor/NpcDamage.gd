extends "res://world/npc/actor/NpcFlee.gd"


# ---------------------------------------------------------------- bullets, death (section 5)

## A bullet hit zone `zone` (head / chest / abdomen / arm / leg) with `dmg` damage (NpcHitBox.npc_hit).
func apply_hit(zone: String, dmg: float, dir: Vector3, pos: Vector3) -> void:
	if _dead or dmg <= 0.0:
		return
	var lan: Node = _lan()
	if puppet:
		# not our citizen: the host decides (one damage calculation for everybody)
		if lan != null:
			lan.call("client_npc_hit", net_id, zone, dmg, dir, pos)
		return
	_apply_hit_local(zone, dmg, dir, pos)
	if lan != null and bool(lan.call("is_host_online")):
		lan.call("host_npc_hurt", self, zone, dir, pos, _dead, _blast_push, _blast_vel)


func _lan() -> Node:
	return get_tree().get_first_node_in_group("lan_net") if is_inside_tree() else null


func _apply_hit_local(zone: String, dmg: float, dir: Vector3, pos: Vector3) -> void:
	hp -= dmg
	_spawn_blood(pos, dir, 8 if hp > 0.0 else 16)
	NpcWounds.add(_skel, zone, pos, dir)   # a blood patch stays on the body (follows the animation and the ragdoll)
	if hp <= 0.0:
		_head_kill = zone == "head"
		_die(dir)
		return
	_scream(0.9)
	_bleed_t = BLEED_TIME
	var side: float = 1.0 if (pos - global_position).dot(global_basis.x) >= 0.0 else -1.0   # +X of the model = its left
	_ensure_react()
	_react_mod.call("trigger", zone, side)
	_hit_stun = maxf(_hit_stun, float(HIT_STUN.get(zone, 0.2)))
	if zone == "leg":
		_limp_t = LIMP_TIME
	if _react != React.FLEE:
		# wounded: runs away from the shooter (a cornered one surrenders, see _flee_pick_dir)
		_pause_t = 0.0
		_face = Vector2.ZERO
		_end_wait = 0.0
		_hurry_t = 0.0
		_stroll_t = 0.0
		_overtake_t = 0.0
		_block_t = 0.0
		_start_flee()


# ---------------------------------------------------------------- hit by a car (section 2)

## HOST / offline only (VehicleImpact -> here, or LanNet._npc_carhit for a guest driver). Speed + mass -> damage; dead or knocked down.
func car_hit(vel: Vector3, mass: float, car_pos: Vector3) -> void:
	if _dead or _knocked or puppet:
		return
	var now := Time.get_ticks_msec()
	if now - _car_cd_ms < 1500:                  # the same contact is never counted twice
		return
	_car_cd_ms = now
	var flat := Vector3(vel.x, 0.0, vel.z)
	var sev: float = VehicleImpact.severity(flat.length(), mass)
	var away := Vector3(global_position.x - car_pos.x, 0.0, global_position.z - car_pos.z)
	var fwd: Vector3 = flat.normalized() if flat.length() > 0.1 else global_basis.z
	var dir: Vector3 = (fwd * 0.8 + (away.normalized() if away.length() > 0.05 else fwd) * 0.2).normalized()
	var launch: Vector3 = flat * lerpf(0.45, 0.9, sev) + Vector3.UP * (1.5 + 4.5 * sev)   # a harder hit throws it faster and higher
	var push: Vector3 = dir * (40.0 + 260.0 * sev)
	_knock_src = Vector2(car_pos.x, car_pos.z)
	hp -= VehicleImpact.damage(sev)
	_spawn_blood(global_position + Vector3.UP * 0.9, dir, 16 if hp <= 0.0 else 10)
	_blast_vel = launch
	_blast_push = push
	_car_launch = true
	if hp <= 0.0:
		_die(dir)
	else:
		_knock(dir, launch, push)
	_blast_vel = Vector3.ZERO
	_blast_push = Vector3.ZERO
	_car_launch = false
	var lan: Node = _lan()
	if lan != null and bool(lan.call("is_host_online")):
		lan.call("host_npc_car", self, 1 if _dead else 0, global_position, rotation.y, dir, push, launch)


## Limp body (ragdoll) but alive: the walking AI and the animation stop completely until it stands again.
func _knock(dir: Vector3, launch: Vector3, push: Vector3) -> void:
	if _knocked or _dead:
		return
	_knocked = true
	_knock_t = _rng.randf_range(KNOCK_MIN, KNOCK_MAX) if _rng != null else 4.5
	_scream(1.0)
	if _steps != null:
		_steps.queue_free()
		_steps = null
	if _hitbox != null:
		_hitbox.call("set_alive", false)
	if _react_mod != null and is_instance_valid(_react_mod):
		_react_mod.queue_free()
		_react_mod = null
	_player.active = false
	visible = true
	speed = 0.0
	_hop_active = false
	if _ragdoll == null:
		_ragdoll = RagdollController.new()
		_ragdoll.allow_missing_child = true
		_ragdoll.npc_mode = true
		_ragdoll.build(_skel, 1, 1 << 7)
	_start_ragdoll(Vector3.ZERO, push, launch)
	ActionGuard.verify(self, "npc_knock", 0.8,
		func() -> bool: return not _knocked or _dead or _getup_t >= 0.0 or _ragdoll.active,
		func() -> void: _ragdoll.start(Vector3.ZERO, push))


func _tick_knock(delta: float) -> void:
	if _getup_t >= 0.0:
		_getup_t += delta
		var m: Vector2 = GetUpData.motion_at(_getup_clip, minf(_getup_t, _getup_len))
		var d: Vector2 = m - _getup_prev
		_getup_prev = m
		if d != Vector2.ZERO and _skel != null:
			var w: Vector3 = _skel.global_basis * Vector3(d.x, 0.0, d.y)   # hips travel of the clip, replayed on the body
			global_position += Vector3(w.x, 0.0, w.z)
		if _getup_t >= _getup_len + (0.6 if puppet else 0.0):   # a guest also finishes alone if the host's "stands" event was lost
			_end_knock()
		return
	if _ragdoll != null and _ragdoll.active:     # the body node follows the ragdoll, so the get-up starts where it lies
		var hp: Vector3 = _ragdoll.hips_position()
		global_position = Vector3(hp.x, global_position.y, hp.z)
	if puppet:
		return                       # the host decides when it stands up (net_up / net_car)
	_knock_t -= delta
	if _knock_t <= 0.0:
		_begin_getup(-1, Vector3.ZERO, 0.0)


## The ragdoll is over: the matching Getting_Up clip (back / belly) plays from where the body lies. HOST / offline decides the side and
## tells the guests (kind 3 = face up, 4 = face down, at + yaw = where the body was laid); a guest plays what the host says.
## face: -1 = detect from the ragdoll, 0 = belly, 1 = back.
func _begin_getup(face: int, at: Vector3, yaw: float) -> void:
	if _dead or _getup_t >= 0.0 or not _knocked:
		return
	if _ragdoll == null or not _ragdoll.active or _skel == null or not _player.has_animation(GetUpData.CLIP_UP):
		_end_knock()
		return
	var up: bool = GetUpData.face_up(_skel, _ragdoll) if face < 0 else face == 1
	var clip: StringName = GetUpData.clip_for(up)
	var anim: Animation = _player.get_animation(clip)
	if _getup_blend == null:
		_getup_blend = GetUpBlend.new()
		_getup_blend.name = "GetUpBlend"
		_getup_blend.active = false
		_skel.add_child(_getup_blend)
	_getup_blend.capture(_skel, _ragdoll)
	var hips_y: float = _ragdoll.hips_position().y
	if face < 0:
		var shift: Vector3 = GetUpData.align(_skel, self, _ragdoll, anim)
		global_position += Vector3(shift.x, 0.0, shift.z)
	else:
		global_position = Vector3(at.x, global_position.y, at.z)   # the host's place and direction
		rotation.y = yaw
	global_position.y = NpcPathData.ground_at(global_position.x, global_position.z)
	_ni_reset_here()
	_ragdoll.stop()
	_getup_blend.arm(_skel, GetUpData.MIX_TIME, anim, 1.0)
	_getup_clip = clip
	_getup_len = anim.length
	_getup_prev = Vector2.ZERO
	_getup_t = 0.0
	ActionGuard.watch(self, "npc_getup",
		func() -> bool: return _knocked and not _dead and _getup_t >= 0.0,
		func() -> float: return _getup_t, 2.0,
		func(_n: int) -> void: _end_knock())
	_player.active = true
	_player.speed_scale = 1.0
	_current_clip = clip
	_player.play(clip, 0.0)
	_player.advance(0.0)                       # first frame applied at once
	var lan: Node = _lan()
	if face < 0 and lan != null and bool(lan.call("is_host_online")):
		lan.call("host_npc_car", self, 3 if up else 4, global_position, rotation.y, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)


func _cancel_getup() -> void:
	_getup_t = -1.0
	if _getup_blend != null:
		_getup_blend.disarm()


## The body stands again (the get-up clip finished, or it could not be played).
func _end_knock() -> void:
	if not _knocked:
		return
	_knocked = false
	var was_getup: bool = _getup_t >= 0.0
	_cancel_getup()
	var at: Vector3 = global_position
	if _ragdoll != null and _ragdoll.active:
		at = _ragdoll.hips_position()
		_ragdoll.stop()
	if not was_getup:
		global_position = Vector3(at.x, NpcPathData.ground_at(at.x, at.z), at.z)
	_player.active = true
	_current_clip = &""
	speed = 0.0
	if _hitbox != null:
		_hitbox.call("set_alive", true)
	if puppet:
		return
	_hit_stun = 0.4
	_start_flee(_knock_src, false)
	_return_to_route()                     # walks back to its line (no snapping to the impact point)
	var lan: Node = _lan()
	if lan != null and bool(lan.call("is_host_online")):
		lan.call("host_npc_car", self, 2, global_position, rotation.y, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)


## GUEST: the host says what happened to this citizen (kind 0 = knocked down, 1 = killed, 2 = stands up again).
func net_car(kind: int, at: Vector3, yaw: float, dir: Vector3, push: Vector3, launch: Vector3) -> void:
	if kind == 3 or kind == 4:                   # host: it gets up now (3 = lying on the back, 4 = on the belly), here is the place
		if _knocked and _getup_t < 0.0:
			_begin_getup(1 if kind == 3 else 0, at, yaw)
		return
	if kind == 2:
		if _knocked:
			if _getup_t < 0.0:
				global_position = Vector3(at.x, NpcPathData.ground_at(at.x, at.z), at.z)
				rotation.y = yaw
				_ni_reset_here()
			_end_knock()
		return
	if _dead or _knocked:
		return
	if _net_has:
		global_position = Vector3(at.x, NpcPathData.ground_at(at.x, at.z), at.z)
		rotation.y = yaw
	_spawn_blood(at + Vector3.UP * 0.9, dir, 16 if kind == 1 else 10)
	_car_launch = true
	if kind == 1:
		_blast_vel = launch
		_blast_push = push
		_die(dir)
		_blast_vel = Vector3.ZERO
		_blast_push = Vector3.ZERO
	else:
		_knock(dir, launch, push)
	_car_launch = false


## Explosion (ExplosionFx._citizens): damage + push.
func blast_hit(amount: float, dir: Vector3, push: float) -> void:
	if puppet:
		return
	_blast_push = dir * push * 8.0
	_blast_vel = dir * push * 1.3
	apply_hit("chest", amount, dir, global_position + Vector3.UP * 1.2)
	_blast_push = Vector3.ZERO
	_blast_vel = Vector3.ZERO
