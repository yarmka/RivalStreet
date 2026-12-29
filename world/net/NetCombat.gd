extends "res://world/net/NetVehicles.gd"


## كل طلقة تُرسل (من الفوهة إلى نقطة الاصطدام) لبقية اللاعبين: وميض + مسار الرصاصة + صوت حسب المسافة + صفير (whiz).
func send_shot(from: Vector3, to: Vector3) -> void:
	if not in_room or multiplayer.multiplayer_peer == null or multiplayer.get_peers().is_empty():
		return
	_shot.rpc(from, to, NetInterp.clock())


@rpc("any_peer", "unreliable")
func _shot(from: Vector3, to: Vector3, ts: float = -1.0) -> void:
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	if from.distance_to(to) > 700.0 or not (from.is_finite() and to.is_finite()):
		return
	if not _bucket_ok(_shot_bucket, id, 80.0, 50.0):
		return   # section 1: nobody can flood everybody with tracers / shot sounds
	if multiplayer.is_server():
		NpcWorld.report_danger(from, 80.0, false)   # RivalStreet S6: the host's citizens hear the other player's shot too
	_later(id, _shot_fx.bind(id, from, to), ts)


## Runs an effect of player `id` when his drawn body (shown in the past) reaches that moment.
## ts = the sender's clock when it happened (NetInterp.clock()): the effect waits exactly until his drawn body reaches that moment
## (a late packet runs at once, an early one waits at most 0.5 s). Without ts the fixed interpolation delay is used.
## One queue (see _later_tick) instead of a SceneTreeTimer for every shot / explosion.
func _later(id: int, f: Callable, ts: float = -1.0) -> void:
	var av = _avatars.get(id)
	var ni: NetInterp = av.get_meta("ni", null) if av != null and is_instance_valid(av) else null
	if ni == null or not ni.has_data():
		f.call()
		return
	var delay: float = ni.delay
	if is_finite(ts) and ts >= 0.0:
		delay = clampf(ts - ni.render_time(), 0.0, 0.5)
	if delay <= 0.005:
		f.call()
		return
	if _later_q.size() > 400:
		return   # (a flood: drop the effect, it is only show)
	_later_q.append([Time.get_ticks_msec() + int(delay * 1000.0), f])


func _later_tick() -> void:
	if _later_q.is_empty():
		return
	var now := Time.get_ticks_msec()
	var keep: Array = []
	for e in _later_q:
		if int(e[0]) > now:
			keep.append(e)
		elif (e[1] as Callable).is_valid():
			(e[1] as Callable).call()
	_later_q = keep


func _shot_fx(id: int, from: Vector3, to: Vector3) -> void:
	WeaponSfx.whiz(self, from, to)
	var root := get_tree().current_scene
	var cam := get_viewport().get_camera_3d()
	var cam_pos := cam.global_position if cam != null else from
	BulletFx.tracer(root, from, to, cam_pos)
	BulletFx.muzzle_smoke(root, from, (to - from).normalized())
	var av: CharacterPlayer = _avatars.get(id)
	if av != null and is_instance_valid(av) and av._puppet_weapons != null:
		av._puppet_weapons.call("puppet_fire")
	var wid: String = "m4"
	if av != null and is_instance_valid(av) and av._puppet_weapons != null:
		wid = String(av._puppet_weapons.get("_p_weapon"))   # the sniper rifle sounds like a sniper rifle
	WeaponSfx.play_remote_shot(self, from, wid) # صوت الطلقة حسب المسافة: خفيف + كتمة + صدى + تأخر


## RPG: the rocket is sent to the others (they see it fly), and later the blast position (they see / feel the explosion).
func send_rocket(from: Vector3, dir: Vector3) -> void:
	if not in_room or multiplayer.multiplayer_peer == null or multiplayer.get_peers().is_empty():
		return
	_rocket.rpc(from, dir, NetInterp.clock())


@rpc("any_peer", "call_remote", "reliable", 8)
func _rocket(from: Vector3, dir: Vector3, ts: float) -> void:
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	if dir.length() < 0.5 or not (from.is_finite() and dir.is_finite() and is_finite(ts)):
		return
	var av = _avatars.get(id)
	var ni: NetInterp = av.get_meta("ni", null) if av != null and is_instance_valid(av) else null
	var rt: float = ni.render_time() if ni != null else INF
	var ahead: float = ts - rt if is_finite(rt) else 0.0   # > 0: not drawn yet (wait), < 0: late packet (skip forward)
	if ahead > 0.01:
		get_tree().create_timer(minf(ahead, 0.5)).timeout.connect(_rocket_fx.bind(id, from, dir, 0.0))
	else:
		_rocket_fx(id, from, dir, minf(-ahead, 1.0))


func _rocket_fx(id: int, from: Vector3, dir: Vector3, skip: float) -> void:
	var root := get_tree().current_scene
	if root == null:
		return
	var rk = Rocket.new()
	rk.setup(from, dir.normalized(), RID(), false)
	rk.owner_peer = id
	root.add_child(rk)
	rk.advance(skip)
	ExplosionFx.launch(root, from, dir.normalized())
	var av: CharacterPlayer = _avatars.get(id)
	if av != null and is_instance_valid(av) and av._puppet_weapons != null:
		av._puppet_weapons.call("puppet_rpg_fire")


## Helicopter cannon: every round is sent to the others, who see the glowing bullet fly (show only: the shooter's device owns the damage).
func send_heli_gun(from: Vector3, dir: Vector3) -> void:
	if not in_room or multiplayer.multiplayer_peer == null or multiplayer.get_peers().is_empty():
		return
	_heli_gun.rpc(from, dir, NetInterp.clock())


@rpc("any_peer", "unreliable")
func _heli_gun(from: Vector3, dir: Vector3, ts: float = -1.0) -> void:
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	if dir.length() < 0.5:
		return
	_later(id, _heli_gun_fx.bind(id, from, dir), ts)


func _heli_gun_fx(id: int, from: Vector3, dir: Vector3) -> void:
	var root := get_tree().current_scene
	if root == null:
		return
	HeliBullet.spawn(root, from, dir.normalized(), [], false, id)
	HeliGun.flash(root, from, dir.normalized())
	for h in get_tree().get_nodes_in_group("heli_puppets"):   # that player's helicopter: keeps its minigun sound running
		if is_instance_valid(h) and int(h.get("_owner_peer")) == id:
			var g := h.get_node_or_null("HeliGun")
			if g != null:
				g.call("remote_round")
			break


func send_blast(pos: Vector3, normal: Vector3, car: bool = false) -> void:
	if not in_room or multiplayer.multiplayer_peer == null or multiplayer.get_peers().is_empty():
		return
	_blast.rpc(pos, normal, NetInterp.clock(), car)   # car = a car explosion: the others show it without the shock wave


@rpc("any_peer", "call_remote", "reliable", 8)
func _blast(pos: Vector3, normal: Vector3, ts: float = -1.0, car: bool = false) -> void:
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	_later(id, _blast_fx.bind(id, pos, normal, car), ts)


func _blast_fx(id: int, pos: Vector3, normal: Vector3, car: bool = false) -> void:
	for rk in get_tree().get_nodes_in_group("remote_rocket"):
		if is_instance_valid(rk) and int(rk.owner_peer) == id:
			rk.call("finish_remote")
			break
	_last_attacker = id
	_last_zone = "blast"
	_last_weapon = "rpg"
	_last_hit_ms = Time.get_ticks_msec()
	ExplosionFx.explode(get_tree().current_scene, pos, normal, false, id, not car)


## أثر الرصاصة (غبار/دم) يظهر عند كل اللاعبين. kind: 1 = عالم، 2 = دم.
func send_impact(pos: Vector3, normal: Vector3, kind: int) -> void:
	if not in_room or multiplayer.multiplayer_peer == null or multiplayer.get_peers().is_empty():
		return
	_impact.rpc(pos, normal, kind)


@rpc("any_peer", "unreliable")
func _impact(pos: Vector3, normal: Vector3, kind: int) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(sender):
		return
	if not (pos.is_finite() and normal.is_finite()) or not _rl_ok("impact", sender, 40.0, 60.0):
		return
	var root := get_tree().current_scene
	if kind == 2:
		BulletFx.blood(root, pos, normal)
	else:
		BulletFx.impact(root, pos, normal)


## الرامي يحسب الإصابة (المنطقة + الضرر) ويرسلها لجهاز المصاب فقط؛ المصاب يطبّقها على لاعبه المحلي.
func send_hit(peer_id: int, amount: float, zone: String, dir: Vector3, weapon: String = "") -> void:
	if not in_room or multiplayer.multiplayer_peer == null or peer_id == 0:
		push_warning("LanNet.send_hit dropped: in_room=%s peer=%d" % [in_room, peer_id])   # section 2 diagnostics
		return
	if peer_id < 0:   # روبوت روم: الهوست هو اللي يطبّق الضرر عليه
		if not multiplayer.is_server():
			_bot_hit.rpc_id(1, peer_id, amount, zone, dir)
		return
	_my_hit_out[peer_id] = Time.get_ticks_msec()
	_hit.rpc_id(peer_id, amount, zone, dir, weapon)


@rpc("any_peer", "call_remote", "reliable", 8)
func _bot_hit(bid: int, amount: float, zone: String, dir: Vector3) -> void:
	if not multiplayer.is_server() or room_bots == null or not is_instance_valid(room_bots):
		return
	var sender: int = multiplayer.get_remote_sender_id()
	if not _authed.has(sender) or not is_finite(amount) or amount <= 0.0 or not dir.is_finite():
		return
	if not _bucket_ok(_hit_bucket, sender, 60.0, 40.0):
		return
	amount = minf(amount, MAX_HIT_DAMAGE)
	var b = room_bots.call("bot_of", bid)
	if b == null or not bool(b.get("alive")):
		return
	if String(_teams.get(sender, "")) == String(b.get("team")):
		return   # نفس الفريق
	b.call("take_hit", amount, zone, dir.limit_length(3.0), _avatars.get(sender))


## VICTIM -> SHOOTER: "your hit was applied" (zone, and whether it killed me). Only accepted for a player I really shot in the last seconds.
@rpc("any_peer", "call_remote", "reliable", 8)
func _hit_ack(zone: String, killed: bool) -> void:
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	if Time.get_ticks_msec() - int(_my_hit_out.get(id, -100000)) > 3000:
		return
	if not _rl_ok("hitack", id, 40.0, 40.0):
		return
	var p := get_tree().get_first_node_in_group("player")
	var wc: Node = p.get_node_or_null("Weapons") if p != null else null
	if wc != null and wc.has_method("net_hit_confirm"):
		wc.call("net_hit_confirm", zone.left(12), killed)


@rpc("any_peer", "call_remote", "reliable", 8)
func _hit(amount: float, zone: String, dir: Vector3, weapon: String = "") -> void:
	if multiplayer.is_server() and not _authed.has(multiplayer.get_remote_sender_id()):
		return
	if not is_finite(amount) or amount <= 0.0 or not dir.is_finite():
		return
	amount = minf(amount, MAX_HIT_DAMAGE)
	var sender: int = multiplayer.get_remote_sender_id()
	var from_host_bot: bool = weapon == "bot" and sender == 1   # only the host may claim to be a bot
	weapon = weapon.left(16)
	if not from_host_bot:
		if not _bucket_ok(_hit_bucket, sender, 60.0, 40.0):
			return   # section 1: damage rate limit per attacker
		# section 2: the weapon decides the most damage of one hit and how often it can hit (a hit that claims "uzi" can not do 150)
		var wl: Array = WEAPON_NET_LIMITS.get(weapon, WEAPON_NET_OTHER)
		amount = minf(amount, float(wl[0]))
		if not _rl_ok("hitw:" + (weapon if WEAPON_NET_LIMITS.has(weapon) else "other"), sender, float(wl[1]), float(wl[2])):
			return
		var me_n := get_tree().get_first_node_in_group("player") as Node3D
		var att: Node3D = _avatars.get(sender)
		if me_n != null and att != null and is_instance_valid(att) and att.global_position.distance_to(me_n.global_position) > HIT_MAX_DIST:
			return   # section 1: nobody hits me from the other side of the map
		if bool(fps.get("on", false)):
			var mt: String = my_team()
			if mt != "" and String(_teams.get(sender, "")) == mt:
				return   # section 1: no friendly fire inside a team match
	_last_attacker = multiplayer.get_remote_sender_id()
	_last_zone = zone
	_last_weapon = weapon
	_last_hit_ms = Time.get_ticks_msec()
	var p := get_tree().get_first_node_in_group("player")
	if p != null and p.has_method("bullet_hit"):
		var was_dead: bool = p.has_method("is_dead") and bool(p.call("is_dead"))
		p.call("bullet_hit", amount, dir, zone)
		if not from_host_bot and not was_dead and sender > 0:
			# tell the shooter his bullet really counted (he shows the hit marker only now, not when he pulls the trigger)
			var dead_now: bool = p.has_method("is_dead") and bool(p.call("is_dead"))
			_hit_ack.rpc_id(sender, zone.left(12), dead_now)
