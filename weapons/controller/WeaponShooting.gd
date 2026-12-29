extends "res://weapons/controller/WeaponPuppet.gd"


func _scene_root() -> Node:
	return get_tree().current_scene


func _aim_screen() -> Vector2:
	var base := _hud.size * 0.5
	if not bool(player.get("_first_person")) and _dot.x >= 0.0 and _scope_e < 0.5:
		base = _dot
	return base + _shake + _sway_offset()


## شعاع من الكاميرا عبر نقطة التصويب (مع الرعشة): يرجع الاتجاه والإصابة والهدف.
func _aim_cast() -> Dictionary:
	var cam := player.get("camera") as Camera3D
	if cam == null:
		return {"o": Vector3.ZERO, "dir": Vector3.FORWARD, "hit": {}, "target": Vector3.ZERO}
	var sp := _aim_screen()
	var o := cam.project_ray_origin(sp)
	var d := cam.project_ray_normal(sp)
	var rng := SNIPER_RANGE if weapon_id == "sniper" else RANGE
	var q := PhysicsRayQueryParameters3D.create(o, o + d * rng)
	q.exclude = [player.get_rid()]
	q.collision_mask = 3 # الطبقة 1 = العالم، 2 = مناطق إصابة اللاعبين الآخرين
	var hit := player.get_world_3d().direct_space_state.intersect_ray(q)
	return {"o": o, "dir": d, "hit": hit, "target": hit["position"] if not hit.is_empty() else o + d * rng}


## Idle crosshair drift: small, grows with the time you hold the aim and while moving. Off while scoped (the scope reticle is fixed).
func _sway_offset() -> Vector2:
	if _hud == null or not _aiming or _scope_e > 0.3 or player == null:
		return Vector2.ZERO
	var fat := clampf(_aim_hold_t / 8.0, 0.0, 1.0)
	var mv := clampf(Vector2(player.velocity.x, player.velocity.z).length() / 5.0, 0.0, 1.0)
	var amp := (AIM_SWAY_PX + AIM_SWAY_TIRED_PX * fat + AIM_SWAY_MOVE_PX * mv) * _ui_scale()
	var t := _sway_t
	return Vector2(sin(t * 1.3) + 0.5 * sin(t * 2.9 + 1.0), cos(t * 1.1) + 0.5 * sin(t * 2.3 + 2.0)) * amp


## [base, bloom per shot, max bloom, moving penalty] in degrees. Empty = no extra spread (RPG, shotgun has its own cone).
func _spread_spec(id: String) -> Array:
	match id:
		"m4": return [0.15, 0.22, 2.2, 1.4]
		"akm": return [0.20, 0.35, 3.0, 1.8]
		"uzi": return [0.35, 0.28, 3.4, 1.6]
		"pistol": return [0.10, 0.50, 1.8, 1.0]
		"sniper": return [0.0, 0.0, 0.0, 2.5]
	return []


## Current spread cone half-angle (deg): base + bloom from continuous fire + movement; smaller when crouched.
func _spread_deg() -> float:
	var sp := _spread_spec(weapon_id)
	if sp.is_empty() or player == null:
		return 0.0
	var mv := clampf(Vector2(player.velocity.x, player.velocity.z).length() / 5.0, 0.0, 1.0)
	var d: float = float(sp[0]) + _bloom + float(sp[3]) * mv
	if bool(player.get("_is_crouched")):
		d *= 0.6
	if weapon_id == "sniper" and _scope_e > 0.9:
		d *= 0.25
	return d


func _spread_dir(d: Vector3, deg: float) -> Vector3:
	if deg <= 0.001:
		return d
	var up_ref := Vector3.UP if absf(d.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
	var cone := Basis.looking_at(d, up_ref)
	var ang := randf() * TAU
	var rad := sqrt(randf()) * deg_to_rad(deg)
	return (cone * Vector3(sin(rad) * cos(ang), sin(rad) * sin(ang), -cos(rad))).normalized()


## Ejects a casing from the ejection port (`back` metres behind the muzzle).
func _eject(back: float) -> void:
	var root := _scene_root()
	if root == null or _ik == null:
		return
	var mb := _ik.muzzle_xf().basis
	BulletFx.eject_shell(root, _muzzle() - mb * Vector3(0.0, 0.0, -1.0) * back + mb * Vector3(0.0, 0.012, 0.0), mb * Vector3(1.0, 0.0, 0.0), mb * Vector3(0.0, 1.0, 0.0))


## Damage falloff: full damage up to `start` metres, then fading linearly to `floor` of it at `end` metres.
func _falloff(wid: String, dist: float) -> float:
	var f: Array = []
	match wid:
		"m4": f = [40.0, 120.0, 0.6]
		"akm": f = [45.0, 130.0, 0.65]
		"uzi": f = [15.0, 60.0, 0.45]
		"pistol": f = [20.0, 70.0, 0.5]
		"shotgun": f = [10.0, 55.0, 0.3]
	if f.is_empty():
		return 1.0   # sniper / others: no falloff
	return lerpf(1.0, float(f[2]), clampf((dist - float(f[0])) / (float(f[1]) - float(f[0])), 0.0, 1.0))


func _auto_reload() -> bool:
	return bool(GS.get_value("auto_reload"))


## Hit-marker tick (only for me): higher and ringing for a headshot.
func _hit_sound(zone: String) -> void:
	WeaponSfx.play(self, "hit_head" if zone == "head" else "hit", -9.0, randf_range(0.97, 1.03))


func _muzzle() -> Vector3:
	return _ik.muzzle_xf().origin


func _sync_ammo() -> void:
	if _is_puppet:
		return
	var tc := get_tree().get_first_node_in_group("touch_controls")
	var mm = tc.get("_minimap") if tc != null else null
	if mm != null and mm.has_method("set_ammo"):
		var am: Array = WeaponDB.ammo(weapon_id)
		mm.call("set_ammo", int(am[0]), int(am[1]))


func _lan() -> Node:
	var sc := _scene_root()
	return sc.get_node_or_null("MainMenu/LanNet") if sc != null else null


## Something solid between my chest and the muzzle (the barrel is inside / behind a wall). Empty = the barrel is clear.
func _barrel_hit() -> Dictionary:
	if _ik == null or _ik.shoulder_mid == Vector3.ZERO:
		return {}
	var q := PhysicsRayQueryParameters3D.create(_ik.shoulder_mid, _muzzle())
	q.collision_mask = 1
	q.exclude = [player.get_rid()]
	return player.get_world_3d().direct_space_state.intersect_ray(q)


func _shoot() -> void:
	if _wall_x > WALL_FIRE_BLOCK:
		return
	if weapon_id == "rpg":
		_shoot_rpg()
		return
	var snp := weapon_id == "sniper"
	var pis := weapon_id == "pistol"
	var sg := weapon_id == "shotgun"
	var uz := weapon_id == "uzi"
	var ak := weapon_id == "akm"
	if (snp or sg) and (_rpg_lock or _snipe_cd > 0.0):
		return
	if sg and _reloading and int(WeaponDB.ammo("shotgun")[0]) > 0:
		_reload_id += 1   # shells already loaded stay loaded: firing cancels the rest of the reload
		_reloading = false
		state = S.IDLE
	if not can_fire or not equipped or not _aiming or (state != S.IDLE and state != S.FIRING) or _reloading:
		return
	var am: Array = WeaponDB.ammo(weapon_id)
	if int(am[0]) <= 0:
		_sfx("dry", -6.0)
		if _auto_reload():
			reload()
		return
	WeaponDB.set_ammo(weapon_id, int(am[0]) - 1, int(am[1]))   # FPS team map: the magazine drains too (reload needed), only the reserve is unlimited
	_sync_ammo()
	if snp:
		_cycle_kind = "bolt"
		_cycle_t = 0.0
		_rpg_lock = true
		_snipe_cd = SNIPER_COOLDOWN
		_fire_t = 0.0
		get_tree().create_timer(0.55).timeout.connect(func():
			if equipped and weapon_id == "sniper" and not _reloading:
				_sfx("bolt", -6.0)
				_eject(0.55))
	elif sg:
		_cycle_kind = "pump"
		_cycle_t = 0.0
		_rpg_lock = true
		_snipe_cd = SHOTGUN_COOLDOWN
		_fire_t = 0.0
		get_tree().create_timer(0.3).timeout.connect(func():   # the pump
			if equipped and weapon_id == "shotgun" and not _reloading:
				_sfx("bolt", -4.0)
				_eject(0.38))
	elif uz or ak:
		_fire_t = 0.0   # no fire animation (the model has none): the gun just shakes with the recoil
	else:
		play_fire()
	if int(am[0]) - 1 <= 0 and int(am[1]) > 0:
		# last bullet fired: reload by itself right away (before, it waited for the next trigger pull)
		get_tree().create_timer(0.12).timeout.connect(func():
			if equipped and not _reloading and not _is_puppet and _auto_reload():
				reload())
	if snp:
		WeaponSfx.play(self, "sniper_shot", -1.0, randf_range(0.98, 1.02))   # recorded (audio/sfx/weapons), see WeaponSfx.FALLBACK
	elif pis:
		WeaponSfx.play(self, "beretta_shot", -2.0, randf_range(0.97, 1.03))
	elif ak:
		WeaponSfx.play(self, "m4_shot", -1.5, randf_range(0.80, 0.88))
		WeaponSfx.play(self, "akm_layer", -7.0, randf_range(0.96, 1.04))   # no AKM recording in the project: the rifle shot, deeper and heavier (7.62)
	elif uz:
		WeaponSfx.play(self, "m4_shot", -5.0, randf_range(1.22, 1.34))
		WeaponSfx.play(self, "uzi_layer", -8.0, randf_range(0.95, 1.05))   # no Uzi recording in the project: the rifle shot, higher and lighter
	elif sg:
		if GameSfx.has("shotgun_shot"):
			WeaponSfx.play(self, "shotgun_shot", -1.0, randf_range(0.97, 1.03))
		else:
			WeaponSfx.play(self, "sniper_shot", -2.0, randf_range(1.1, 1.2))   # no shotgun recording in the project: a deep boom instead
	else:
		WeaponSfx.play(self, "m4_shot", -3.0, randf_range(0.96, 1.04))
	if not _is_puppet:
		NpcWorld.report_danger(player.global_position, 150.0 if (snp or sg) else 80.0)   # RivalStreet S5: citizens hear the shot
	player.set("weapon_kick", minf(float(player.get("weapon_kick")) + (1.0 if (snp or sg) else (0.35 if pis else 0.6)), 1.0))
	# رعشة خفيفة في كل الاتجاهات (تؤثر على النقطة وعلى الطلقة معاً)
	var s := _ui_scale()
	_shake_t = Vector2.from_angle(randf() * TAU) * randf_range(AIM_SHAKE_MIN, AIM_SHAKE_MAX) * s
	_gun_kick = 1.0
	_kick_recoil()
	if _since_shot > BURST_RESET:
		_burst_i = 0
	var rp: float = (SNIPER_RECOIL_PITCH if snp else (SHOTGUN_RECOIL_PITCH if sg else (UZI_RECOIL_PITCH if uz else (AKM_RECOIL_PITCH if ak else (PISTOL_RECOIL_PITCH if pis else RECOIL_PITCH)))))
	var pat_i := mini(_burst_i, RECOIL_PITCH_PAT.size() - 1)
	var rp_now: float = rp * float(RECOIL_PITCH_PAT[pat_i]) * randf_range(0.92, 1.08)   # fixed pattern, only a small jitter
	_recoil_pending += rp_now
	var yaw_ratio := 0.45
	match weapon_id:
		"akm": yaw_ratio = 0.6
		"uzi": yaw_ratio = 0.7
		"pistol": yaw_ratio = 0.3
		"sniper": yaw_ratio = 0.2
		"shotgun": yaw_ratio = 0.25
	_yaw_pending += rp_now * yaw_ratio * float(RECOIL_YAW_PAT[_burst_i % RECOIL_YAW_PAT.size()])
	_burst_i += 1
	_since_shot = 0.0
	player.set("_camera_shake_strength", maxf(float(player.get("_camera_shake_strength")), SNIPER_SCREEN_SHAKE if snp else (SHOTGUN_SCREEN_SHAKE if sg else (UZI_SCREEN_SHAKE if uz else (AKM_SCREEN_SHAKE if ak else (PISTOL_SCREEN_SHAKE if pis else SCREEN_SHAKE))))))
	var r := _aim_cast()
	var hit: Dictionary = r["hit"]
	var target: Vector3 = r["target"]
	var muzzle := _muzzle()
	var root := _scene_root()
	var cam := player.get("camera") as Camera3D
	_flash_dur = 0.075 if snp else (0.08 if sg else (0.045 if uz else (0.055 if ak else 0.05)))
	_flash_t = _flash_dur
	_flash_scale = randf_range(0.85, 1.2) * _flash_size()
	_flash_roll = 0.0 if (snp or ak) else randf() * TAU   # muzzle-brake jets keep their direction
	if _flash != null:
		_flash.call("fire", weapon_id, _flash_dur)
	BulletFx.muzzle_sparks(root, muzzle, _ik.muzzle_xf().basis * Vector3(0.0, 0.0, -1.0), weapon_id)
	BulletFx.muzzle_smoke(root, muzzle, _ik.muzzle_xf().basis * Vector3(0.0, 0.0, -1.0))
	if pis:
		var mb := _ik.muzzle_xf().basis
		BulletFx.eject_shell(root, muzzle - mb * Vector3(0.0, 0.0, -1.0) * PISTOL_EJECT_BACK + mb * Vector3(0.0, 0.012, 0.0), mb * Vector3(1.0, 0.0, 0.0), mb * Vector3(0.0, 1.0, 0.0))
	if not pis and not snp and not sg:
		_eject_i += 1
		if _eject_i % 2 == 0:   # automatic weapons throw every 2nd casing (fewer nodes, same look)
			_eject(0.17 if uz else 0.38)
	# barrel through a wall: the bullet starts at the chest, so it hits that wall instead of appearing behind it
	var from := muzzle
	var blk := _barrel_hit()
	if not blk.is_empty():
		from = _ik.shoulder_mid
		target = blk["position"]
	var lan_s := _lan()
	if lan_s != null and lan_s.has_method("send_shot"):
		lan_s.call("send_shot", muzzle, target)
	# a REAL bullet: it flies from the muzzle to the aimed point at BULLET_SPEED and the shot counts only when it touches something
	# (it can miss a target that moved / is covered). The other players see a tracer to the same point (send_shot above).
	var bdir: Vector3 = r["dir"]
	if from.distance_to(target) > 1.0 or not blk.is_empty():
		bdir = (target - from).normalized()
	var sdeg := _spread_deg()
	if sdeg > 0.0 and not sg:
		bdir = _spread_dir(bdir, sdeg)
	var spx := _spread_spec(weapon_id)
	if not spx.is_empty():
		_bloom = minf(_bloom + float(spx[1]), float(spx[2]))
	var rng: float = SNIPER_RANGE if snp else (SHOTGUN_RANGE if sg else RANGE)
	if sg:
		# one shell = several pellets, each a real bullet in a random direction inside a small cone
		var up_ref := Vector3.UP if absf(bdir.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
		var cone := Basis.looking_at(bdir, up_ref)
		for i in SHOTGUN_PELLETS:
			var ang := randf() * TAU
			var rad := sqrt(randf()) * deg_to_rad(SHOTGUN_SPREAD_DEG)
			var pd := (cone * Vector3(sin(rad) * cos(ang), sin(rad) * sin(ang), -cos(rad))).normalized()
			Bullet.spawn(root, from, pd, player.get_rid(), rng, BulletFx.BULLET_SPEED, _resolve_shot.bind(pd, false, root, lan_s, weapon_id), 0.6, 1, 0)
		return
	var tr_thin := 1.0
	var tr_every := 1
	if uz:
		tr_thin = 0.55
		tr_every = 2
	elif ak:
		tr_thin = 0.75
		tr_every = 2
	elif not pis and not snp:
		tr_thin = 0.8
		tr_every = 2
	Bullet.spawn(root, from, bdir, player.get_rid(), rng, BulletFx.BULLET_SPEED, _resolve_shot.bind(r["dir"], snp, root, lan_s, weapon_id), tr_thin, tr_every, (2 if snp else (1 if ak else 0)))


## The bullet arrived: damage / blood / impact (what used to happen at the moment of the shot).
func _dmg_mul(wid: String) -> float:
	return SNIPER_DMG_MUL if wid == "sniper" else (SHOTGUN_DMG_MUL if wid == "shotgun" else (UZI_DMG_MUL if wid == "uzi" else (AKM_DMG_MUL if wid == "akm" else 1.0)))


func _resolve_shot(hit: Dictionary, sdir: Vector3, snp: bool, root: Node, lan_s: Node, wid: String) -> void:   # called by Bullet when it touches something
	if not is_inside_tree() or root == null or not is_instance_valid(root):
		return
	if lan_s != null and not is_instance_valid(lan_s):
		lan_s = null
	var col = hit["collider"]
	if col == null or not is_instance_valid(col):
		return   # the target is gone (a citizen that despawned)
	var n: Vector3 = hit["normal"]
	if BulletFx.refine_hit(hit, sdir):   # a car: the bullet lands on the visible body (the real mesh), not on the simplified collision shape
		n = hit["normal"]
	var dmul: float = _dmg_mul(wid) * _falloff(wid, player.global_position.distance_to(hit["position"])) * float(hit.get("pen_scale", 1.0))
	if col != null and col.has_method("npc_hit"):
		# a citizen (world/npc/NpcHitBox.gd): local to this device, so no network message
		var nzone: String = col.zone_for_shape(int(hit["shape"]))
		var ndmg := float(ZONE_DAMAGE.get(nzone, 25.0)) * dmul
		col.npc_hit(nzone, ndmg, sdir, hit["position"])
		_hit_flash = 0.22
		_hit_sound(nzone)
		BulletFx.blood(root, hit["position"], sdir)
		return
	if col != null and col.has_method("zone_for_shape"):
		var zone: String = col.zone_for_shape(int(hit["shape"]))
		var dmg := float(ZONE_DAMAGE.get(zone, 25.0)) * dmul
		var bot = col.get("bot_owner")
		var confirm_now := true   # a remote player confirms the hit himself (net_hit_confirm): the marker waits for him
		var bot_killed := false
		if bot != null and is_instance_valid(bot):   # FPS bot (world/maps/FpsBot.gd): the hit is local, no network message
			var was_alive: bool = bool(bot.get("alive"))
			bot.call("take_hit", dmg, zone, sdir, self)
			bot_killed = was_alive and not bool(bot.get("alive"))   # kill confirm: stronger flash + deeper tick (same as a confirmed player kill)
		else:
			var lan := _lan()
			if lan != null and lan.has_method("send_hit"):
				lan.call("send_hit", int(col.peer_id()), dmg, zone, sdir, wid)
				confirm_now = false
		if confirm_now:
			_hit_flash = 0.5 if bot_killed else 0.22
			if bot_killed:
				WeaponSfx.play(self, "hit_head", -7.0, 0.85)
			else:
				_hit_sound(zone)
			if zone == "head":
				_skull_t = SKULL_TIME   # headshot on a player: broken skull at my crosshair
		if lan_s != null and lan_s.has_method("send_impact"):
			lan_s.call("send_impact", hit["position"], sdir, 2)
		BulletFx.blood(root, hit["position"], sdir)
		return
	if col != null and col.has_method("shoot_driver"):
		col.call("shoot_driver", hit["position"], sdir)   # traffic / police car: a bullet through the driver's seat kills him
	if col != null and col.has_method("bullet_hit_at"):
		col.bullet_hit_at(hit["position"], DAMAGE * dmul)   # helicopter: the hit zone decides (cockpit = the pilot dies)
	elif col != null and col.has_method("take_damage"):
		col.take_damage(DAMAGE * dmul)
		if lan_s != null and lan_s.has_method("send_world_damage"):
			lan_s.call("send_world_damage", col, DAMAGE * dmul)
	if col.has_meta("car_damage"):   # a car with breakable parts: the bullet loads the part it touched (vehicles/CarDamage.gd)
		var cdm = col.get_meta("car_damage")
		if cdm != null and is_instance_valid(cdm) and cdm.has_method("bullet_hit"):   # (a traffic car's TrafficCarBreak has no CarDamage methods)
			if cdm.has_method("net_origin"):
				cdm.call("net_origin")   # I decided this hit (before it is applied): I burn / explode the car, the others replay the hit
			cdm.call("bullet_hit", hit["position"], sdir, wid, snp)
			if lan_s != null and lan_s.has_method("send_car_bullet"):
				lan_s.call("send_car_bullet", cdm.get("car"), hit["position"], sdir, wid, snp)
	if col.has_meta("car_glass"):   # every car: only the window pane the bullet touched cracks / shatters (vehicles/CarGlass.gd)
		var cgl = col.get_meta("car_glass")
		if cgl != null and is_instance_valid(cgl):
			cgl.call("bullet_hit", hit["position"], sdir, wid, snp)
	if lan_s != null and lan_s.has_method("send_impact"):
		lan_s.call("send_impact", hit["position"], n, 1)
	BulletFx.impact(root, hit["position"], n, col, sdir, hit.get("mesh"))   # the collider decides the material (sparks / splinters / dust / mark) and the sound


## RPG: one rocket per press. Rocket flies from the muzzle towards the aimed point; the back-blast shoves the player back hard.
func _shoot_rpg() -> void:
	if _rpg_lock or not equipped or not _aiming or _reloading or (state != S.IDLE and state != S.FIRING):
		return
	if not _barrel_hit().is_empty():
		return   # the tube is inside a wall: a rocket would spawn behind it
	_rpg_lock = true
	var am: Array = WeaponDB.ammo("rpg")
	if int(am[0]) <= 0:
		_sfx("dry", -6.0)
		if _auto_reload():
			reload()
		return
	WeaponDB.set_ammo("rpg", int(am[0]) - 1, int(am[1]))
	_sync_ammo()
	play_fire()
	if _rpg_rocket_node != null:
		_rpg_rocket_node.visible = false
	var r := _aim_cast()
	var target: Vector3 = r["target"]
	var muzzle := _muzzle()
	var dir: Vector3 = (_ik.muzzle_xf().basis * Vector3(0.0, 0.0, -1.0)).normalized()
	if muzzle.distance_to(target) > 4.0:
		dir = (target - muzzle).normalized()
	var root := _scene_root()
	var rk = Rocket.new()
	rk.setup(muzzle, dir, player.get_rid(), true)
	root.add_child(rk)
	ExplosionFx.launch(root, muzzle, dir)
	var wanted_rpg: Node = get_tree().get_first_node_in_group("wanted_system")   # by group, NOT by class: a WantedSystem reference here makes a script cycle (police -> WeaponController -> this file)
	if wanted_rpg != null and wanted_rpg.has_method("report"):
		wanted_rpg.call("report", "fire_rpg")   # firing an RPG in the city: 3 stars at once
	var lan_s := _lan()
	if lan_s != null and lan_s.has_method("send_rocket"):
		lan_s.call("send_rocket", muzzle, dir)
	# very hard recoil: launcher kicks, aim jumps up, screen shakes, torso leans back and the whole player is shoved backwards
	_gun_kick = 1.0
	_kick_recoil()
	_recoil_pending += RPG_RECOIL_PITCH
	player.set("weapon_kick", RPG_BODY_KICK)
	player.set("_camera_shake_strength", maxf(float(player.get("_camera_shake_strength")), RPG_SCREEN_SHAKE))
	var back := Vector3(-dir.x, 0.0, -dir.z)
	if back.length() > 0.05 and player.has_method("add_blast_push"):
		player.call("add_blast_push", back.normalized() * RPG_BACK_PUSH)
	# next rocket loads by itself
	get_tree().create_timer(0.6).timeout.connect(func():
		if equipped and not _reloading and not _is_puppet and weapon_id == "rpg" and _auto_reload():
			reload())


## Remote player fired his RPG: kick + the rocket in his launcher disappears until he has reloaded.
func puppet_rpg_fire() -> void:
	if not _is_puppet or not equipped:
		return
	_fire_t = 0.0
	_gun_kick = 1.0
	_kick_recoil()
	if _rpg_rocket_node != null:
		_rpg_rocket_node.visible = false
		get_tree().create_timer(RPG_RELOAD_TIME).timeout.connect(func():
			if is_instance_valid(_rpg_rocket_node):
				_rpg_rocket_node.visible = true)


## My weapon sound: I hear it, and the players near me hear it from where I stand.
func _sfx(kind: String, vol: float = -6.0, pitch: float = 1.0) -> void:
	WeaponSfx.play(self, kind, vol, pitch)
	if not _is_puppet:
		WeaponSfx.net(self, kind, vol, pitch)


func _sfx_later(delay: float, kind: String) -> void:
	# the sound belongs to the reload that scheduled it: switching weapon / starting another reload bumps the ids and drops it
	var a := _reload_id
	var b := _rpg_reload_id
	get_tree().create_timer(maxf(delay, 0.01)).timeout.connect(func():
		if _reloading and equipped and a == _reload_id and b == _rpg_reload_id:
			_sfx(kind, -6.0))


## The player I shot says his body took the hit (LanNet._hit_ack): red crosshair (longer when it killed him) + the broken skull for a headshot.
func net_hit_confirm(zone: String, killed: bool) -> void:
	_hit_flash = 0.5 if killed else 0.22
	_hit_sound(zone)
	if zone == "head":
		_skull_t = SKULL_TIME
