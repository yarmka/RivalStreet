extends "res://world/net/NetDrones.gd"


func _make_avatar(pname: String) -> CharacterPlayer:
	var n: CharacterPlayer = PLAYER_SCENE.instantiate()
	n.is_puppet = true
	get_tree().current_scene.add_child(n)
	return n


func _on_peer_left(id: int) -> void:
	var vc := get_node_or_null("VoiceChat")
	if vc != null:
		vc.call("peer_left", id)
	if multiplayer.is_server() and _names.has(id):
		var left := String(_names[id])
		if _teams.has(id):   # (kept for REJOIN_RESTORE_MS: see _hello)
			if _recent_left.size() > 32:
				_recent_left.clear()
			_recent_left[left] = [String(_teams[id]), Time.get_ticks_msec()]
		_names.erase(id)
		for pid in _authed:
			if pid != id:
				_announce.rpc_id(pid, id, left, false, _names.size())
		_show_announce(left, false, _names.size())
	_authed.erase(id)
	for k in _rl_stores:   # section 4: nothing of a peer who left stays in the per-peer tables
		(_rl_stores[k] as Dictionary).erase(id)
	_hit_rate.erase(id)
	_carhit_rate.erase(id)
	_cvh_rate.erase(id)
	_credit_ms.erase(id)
	_anim_rx.erase(id)
	_anim_last.erase(id)
	for cp in _car_claim.keys():
		if int(_car_claim[cp][0]) == id:
			_car_claim.erase(cp)
	_auth_nonce.erase(id)
	_avatar_last.erase(id)
	_world_resend.erase(id)
	_hit_bucket.erase(id)
	_shot_bucket.erase(id)
	_react_bucket.erase(id)
	_contact_bucket.erase(id)
	_my_hit_out.erase(id)
	_fps_alive.erase(id)
	_peer_dead.erase(id)
	_fps_intro_ok.erase(id)
	if multiplayer.is_server() and (_teams.has(id) or _rdy.has(id)):   # اللاعب الطالع يفضي مكانه بفريقه
		_teams.erase(id)
		_rdy.erase(id)
		_broadcast_teams()
	_pics.erase(id)
	_free_drone_puppet(id)
	var pm := _menu()
	if pm != null and pm.has_method("remove_player"):
		pm.call("remove_player", id)
	if _laser_dots.has(id):
		if is_instance_valid(_laser_dots[id][0]):
			_laser_dots[id][0].queue_free()
		_laser_dots.erase(id)
	_free_moto_puppet(id)
	if _heli_puppets.has(id):
		if is_instance_valid(_heli_puppets[id]):
			_heli_puppets[id].queue_free()
		_heli_puppets.erase(id)
	if _avatars.has(id):
		if is_instance_valid(_avatars[id]):
			_avatars[id].queue_free()
		_avatars.erase(id)


func _process(delta: float) -> void:
	_later_tick()
	_fps_cd_tick(delta)
	_fps_tick(delta)
	_bot_net_tick(delta)
	_clk_tick(delta)
	if not _laser_dots.is_empty():
		_hide_stale_lasers()
	# اكتشاف
	if _listener != null:
		while _listener.get_available_packet_count() > 0:
			var raw := _listener.get_packet()   # (the sender's address is valid only AFTER get_packet())
			var ip := _listener.get_packet_ip()
			var from_port := _listener.get_packet_port()
			if ip == "" or raw.size() > DISC_MAX_BYTES:
				continue
			var d = JSON.parse_string(raw.get_string_from_utf8())
			if not (d is Dictionary):
				continue
			var kind := str(d.get("g", ""))
			if kind == "ch15p":     # somebody pings my room: answer at once (he measures the round trip)
				if is_host and _disc_ok(ip + kind, 100):
					_listener.set_dest_address(ip, from_port)
					_listener.put_packet(JSON.stringify({"g": "ch15r", "n": d.get("n", 0)}).to_utf8_buffer())
			elif kind == "ch15r":
				_room_ping_reply(ip, int(d.get("n", 0)))
			elif kind == "ch15" and str(d.get("tok", "")) != _tok and _disc_ok(ip + kind, 300):
				if not _found.has(ip) and _found.size() >= MAX_FOUND_ROOMS:
					continue   # the list is full (a flood of fake rooms can not grow it)
				var clean := _clean_room(d)
				if clean.is_empty():
					continue
				var old: Dictionary = _found.get(ip, {})
				clean["seen"] = Time.get_ticks_msec() / 1000.0
				clean["ping"] = int(old.get("ping", 0))
				_found[ip] = clean
				if old.is_empty():
					rooms_changed.emit(rooms())
				_room_ping_send(ip)
		var now := Time.get_ticks_msec() / 1000.0
		var gone := false
		for ip in _found.keys():
			if now - float(_found[ip]["seen"]) > ROOM_TTL:
				_found.erase(ip)
				gone = true
		if gone:
			rooms_changed.emit(rooms())
	# بث الروم
	if is_host and _caster != null:
		_cast_t -= delta
		if _cast_t <= 0.0:
			_cast_t = 0.7
			var info := _room.duplicate()
			info["g"] = "ch15"
			info["tok"] = _tok
			info["players"] = multiplayer.get_peers().size() + 1
			var buf := JSON.stringify(info).to_utf8_buffer()
			for t in _targets:
				_caster.set_dest_address(t, DISC_PORT)
				_caster.put_packet(buf)
	if in_room:
		_send_ragdoll_pose(delta, get_tree().get_first_node_in_group("player"))
	# إرسال موقعي: يتكيّف مع الحركة (20 مرة/ث وأنت تتحرك، 4 مرات/ث وأنت واقف). كل حزمة عليها ختم وقت جهازي، والباقون يرسمونك متأخر 0.1 ث بين حزمتين (NetInterp).
	if in_room and multiplayer.multiplayer_peer != null and multiplayer.get_peers().size() > 0:
		_send_t -= delta
		if _send_t <= 0.0:
			var iv: float = _state_interval()
			_send_t = maxf(_send_t + iv, 0.0)   # keeps the remainder: a steady rate whatever the frame rate (20 Hz up to 4 players, less with more: the host relays every packet to everybody)
			_idle_t += iv
			_car_idle_t += iv
			var beat := _car_idle_t >= HEARTBEAT or _late_ticks > 0
			_send_cars(beat)   # a parked car I own is re-sent every second (and many times right after somebody joins)
			_send_heli(beat)   # the same for the helicopter
			_send_moto(beat)   # دراجتي
			_send_drone(beat)  # my FPV drone (the others see it fly)
			if _gear_resend:
				_gear_resend = false
			if _car_idle_t >= HEARTBEAT:
				_car_idle_t = 0.0
			if _late_ticks > 0:
				_late_ticks -= 1
			var p := get_tree().get_first_node_in_group("player") as Node3D
			if p is CharacterPlayer:
				var cp := p as CharacterPlayer
				var yaw := p.global_rotation.y
				var vr = p.get("visual_root")
				if vr is Node3D:
					yaw = (vr as Node3D).global_rotation.y
				var snap: Array = cp.puppet_snapshot()
				var dead: bool = cp.is_dead()
				var vel: Vector3 = cp.velocity
				var vdy: float = cp._roll_visual_dy + cp._step_dy   # how far my drawn body is below / above my physics body (roll, kerb climb): the others draw it the same
				var sig: Array = [p.global_position.snapped(Vector3.ONE * 0.02), snappedf(yaw, 0.02), _q_snap(snap), dead, String(PP.skin_id), _my_fall, vel.snapped(Vector3.ONE * 0.25)]
				if sig != _last_sig or _idle_t >= IDLE_INTERVAL or _force_state:
					_last_sig = sig
					_idle_t = 0.0
					var was_forced: bool = _force_state
					_force_state = false
					# section 2: the name and the skin travel only when they changed, when somebody joined, and every FULL_STATE_EVERY s (about 30% smaller packets)
					var meta := "%s|%s|%d" % [_my_name, String(PP.skin_id), PP.color_index]
					var now_ms: int = Time.get_ticks_msec()
					var full: bool = float(now_ms - _full_ms) >= FULL_STATE_EVERY * 1000.0 or meta != _sent_meta or _late_ticks > 0 or was_forced
					if full:
						_full_ms = now_ms
						_sent_meta = meta
					if full:   # name + skin + everything, as a normal packet (every 1.5 s, on change, when somebody joined)
						_state.rpc(p.global_position, yaw, _my_name, snap, PP.color_index, dead, String(PP.skin_id), _my_fall, NetInterp.clock(), vel, cp.is_on_floor(), vdy)
					else:      # the rest of the time: ONE small binary blob (about a third of the size)
						_state_c.rpc(_pack_state(p.global_position, yaw, snap, PP.color_index, dead, _my_fall, NetInterp.clock(), vel, cp.is_on_floor(), vdy))
	# مزامنة العالم: ضرر متأخر لمن دخل للتو + تصحيح الساعة
	if not _pending_dmg.is_empty():
		_flush_pending(delta)
	if not _pending_build.is_empty() or not _pending_veins.is_empty():
		_flush_pending_net(delta)
	if not _pending_cardmg.is_empty():
		_flush_pending_cardmg(delta)   # damaged cars for a player who just joined
	if is_host and in_room and multiplayer.multiplayer_peer != null and not multiplayer.get_peers().is_empty():
		_world_t -= delta
		if _world_t <= 0.0:
			_world_t = 10.0
			var dn := get_tree().get_first_node_in_group("day_night")
			if dn != null:
				_time_sync.rpc(float(dn.get("hours")))
			for wpid in _world_resend.keys():   # a newcomer: the first copy of the weather may have come before his map existed
				if multiplayer.get_peers().has(wpid):
					_world_set.rpc_id(wpid, _world_state())
				_world_resend[wpid] = int(_world_resend[wpid]) - 1
				if int(_world_resend[wpid]) <= 0 or not multiplayer.get_peers().has(wpid):
					_world_resend.erase(wpid)
	# رسم اللاعبين الآخرين: من تخزين زمني (NetInterp) = حركة ناعمة بدون قفز، + تصحيح الارتفاع عن الأرض (ما يغوص ولا يطفو)
	if not _heli_puppets.is_empty():
		_update_heli_puppets()
	for id in _avatars:
		var a: CharacterPlayer = _avatars[id]
		if not is_instance_valid(a):
			continue
		_check_stale(id, a)
		_apply_queued_anim(a)
		a.puppet_anim_tick(delta)
		if a.has_meta("car_clip"):
			continue   # his body is driven by the car clip (Car.gd _net_puppet)
		if a.puppet_dead or not a.has_meta("tp"):
			continue
		if a.has_meta("in_heli"):   # seated in a helicopter: follows it (the helicopter places the body itself)
			var w := 1.0 - exp(-delta * 16.0)
			var tp: Vector3 = a.get_meta("tp")
			if a.global_position.distance_squared_to(tp) > 36.0:
				a.global_position = tp
			else:
				a.global_position = a.global_position.lerp(tp, w)
			continue
		var ni: NetInterp = a.get_meta("ni", null)
		if ni == null or not ni.has_data():
			continue
		var xf: Transform3D = ni.sample()
		var pos: Vector3 = xf.origin
		if a.puppet_fall_state == FALL_NONE:
			if bool(a.get_meta("grounded", false)):
				pos = _stick_to_ground(a, pos, delta)
			else:
				a.set_meta("gy_s", NAN)   # in the air: forget the smoothed ground height
			a.visual_root.position.y = a.model_y_offset + float(a.get_meta("vdy", 0.0))
		a.global_position = pos
		a.visual_root.global_rotation = Vector3(0.0, atan2(xf.basis.z.x, xf.basis.z.z), 0.0)   # always upright: no leftover tilt from a car pose


	_status_tick(delta)


## How often my body state is sent: 20 Hz for a small room, slower for a bigger one (the host relays each packet to all the others, so its upload grows with the square of the player count).
func _state_interval() -> float:
	var n: int = maxi(_names.size(), multiplayer.get_peers().size() + 1)
	if n <= 4:
		return SEND_INTERVAL
	if n <= 6:
		return 1.0 / 15.0
	return 0.08


## A remote body that stopped sending: warn (HUD), then hide it (no ghost standing there until ENet drops the connection).
func _check_stale(id: int, a: CharacterPlayer) -> void:
	var ni: NetInterp = a.get_meta("ni", null)
	if ni == null or not ni.has_data():
		return
	var age: float = ni.age()
	var hidden_by_net: bool = a.has_meta("net_hidden")
	if age > LOST_HIDE_S and not hidden_by_net:
		a.set_meta("net_hidden", true)
		a.visible = false
	elif age < 1.0 and hidden_by_net:
		a.remove_meta("net_hidden")
		a.visible = true


func _status_tick(delta: float) -> void:
	if _status == null:
		return
	_status_t -= delta
	if _status_t > 0.0:
		return
	_status_t = 1.0
	if not in_room or multiplayer.multiplayer_peer == null or multiplayer.get_peers().is_empty():
		_status.call("hide_info")
		return
	var warns: Array = []
	for id in _avatars:
		var a = _avatars[id]
		if not is_instance_valid(a):
			continue
		var ni: NetInterp = a.get_meta("ni", null)
		if ni != null and ni.has_data() and ni.age() > LOST_WARN_S:
			warns.append(String(a.get_meta("pname", "Player")))
	_status.call("show_info", room_ping_ms(), warns)


## Discovery packets carry no signature (a LAN has no trusted party), so they are only limited and cleaned:
## a minimum gap per sender and kind, and every field of a room is re-built with a fixed type and length.
func _disc_ok(key: String, gap_ms: int) -> bool:
	var now := Time.get_ticks_msec()
	if now - int(_disc_last.get(key, -100000)) < gap_ms:
		return false
	if _disc_last.size() > 256:
		_disc_last.clear()
	_disc_last[key] = now
	return true


static func _disc_int(v, dflt: int) -> int:
	return int(v) if typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT else dflt


static func _disc_str(v, max_len: int) -> String:
	return (v as String).strip_edges().substr(0, max_len) if v is String else ""


func _clean_room(d: Dictionary) -> Dictionary:
	var map_path := _disc_str(d.get("map", ""), 120)
	if not map_path.begins_with("res://") or ".." in map_path:
		return {}
	var mx := clampi(_disc_int(d.get("max", 10), 10), 1, 32)
	var port := _disc_int(d.get("port", GAME_PORT), GAME_PORT)
	if port < 1024 or port > 65535:
		port = GAME_PORT
	return {
		"g": "ch15",
		"tok": _disc_str(d.get("tok", ""), 32),
		"name": _disc_str(d.get("name", ""), 40),
		"host": _disc_str(d.get("host", ""), 30),
		"map": map_path,
		"max": mx,
		"locked": d.get("locked", false) == true,
		"port": port,
		"v": _disc_int(d.get("v", 0), 0),
		"players": clampi(_disc_int(d.get("players", 0), 0), 0, mx),
	}


func _room_ping_send(ip: String) -> void:
	if _listener == null:
		return
	var now := Time.get_ticks_msec()
	var e: Array = _rp_sent.get(ip, [0, -100000])
	if now - int(e[1]) < 2000:
		return
	var nonce: int = randi() & 0x7fffffff
	_rp_sent[ip] = [nonce, now]
	_listener.set_dest_address(ip, DISC_PORT)
	_listener.put_packet(JSON.stringify({"g": "ch15p", "n": nonce}).to_utf8_buffer())


func _room_ping_reply(ip: String, nonce: int) -> void:
	var e = _rp_sent.get(ip, null)
	if e == null or int(e[0]) != nonce or not _found.has(ip):
		return
	var ms: int = clampi(Time.get_ticks_msec() - int(e[1]), 1, 999)
	var first: bool = int(_found[ip].get("ping", 0)) == 0
	_found[ip]["ping"] = ms
	if first:
		rooms_changed.emit(rooms())   # (the list is rebuilt once, when the first measurement arrives)


## الجسم الواقف على الأرض عند صاحبه لازم يكون على الأرض عندك أيضاً: شعاع للأسفل؛ لو الجسم داخل الأرض أو طافي فوقها بمسافة صغيرة نثبّته عليها (بنعومة).
func _stick_to_ground(a: CharacterPlayer, pos: Vector3, delta: float) -> Vector3:
	var world := get_viewport().world_3d if get_viewport() != null else null
	if world == null:
		return pos
	var q := PhysicsRayQueryParameters3D.create(pos + Vector3.UP * GROUND_RAY_UP, pos + Vector3.DOWN * GROUND_RAY_DOWN, 1)
	var lp := get_tree().get_first_node_in_group("player")
	if lp is CollisionObject3D:
		q.exclude = [(lp as CollisionObject3D).get_rid()]   # my own capsule is never "the floor" of somebody else
	var hit := world.direct_space_state.intersect_ray(q)
	if hit.is_empty():
		a.set_meta("gy_s", NAN)
		return pos
	var gy: float = (hit["position"] as Vector3).y
	if absf(pos.y - gy) > GROUND_MAX_FIX:
		a.set_meta("gy_s", NAN)
		return pos   # too far from the floor: really on stairs / a ledge we cannot see, leave the owner's height
	var cur: float = float(a.get_meta("gy_s", NAN))
	if is_nan(cur):
		cur = pos.y
	cur = move_toward(cur, gy, maxf(absf(gy - cur) * 18.0, 0.4) * delta)   # fast but not a pop
	a.set_meta("gy_s", cur)
	pos.y = cur
	return pos


func _clk_tick(delta: float) -> void:
	if is_host or not is_online() or multiplayer.get_peers().is_empty():
		return
	_clk_t -= delta
	if _clk_t <= 0.0:
		_clk_t = 3.0
		_clk_req.rpc_id(1, NetInterp.clock())


@rpc("any_peer", "call_remote", "unreliable")
func _clk_req(t0: float) -> void:
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and _authed.has(id):
		_clk_res.rpc_id(id, t0, Time.get_unix_time_from_system())


@rpc("authority", "call_remote", "unreliable")
func _clk_res(t0: float, host_unix: float) -> void:
	var rtt := NetInterp.clock() - t0
	if rtt < 0.0 or rtt > 2.0 or not is_finite(host_unix):
		return
	if rtt <= _clk_best * 1.5:
		SeaWaves.clock_offset = host_unix + rtt * 0.5 - Time.get_unix_time_from_system()
	_clk_best = minf(rtt, _clk_best * 1.05)
