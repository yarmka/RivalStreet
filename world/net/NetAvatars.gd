extends "res://world/net/NetMatch.gd"


# ───────────── مزامنة اللاعبين ─────────────

## يُستدعى عند تغيير البروفايل: لو الصورة تغيّرت نرسلها لكل اللاعبين في الروم.
func _on_profile_changed() -> void:
	var h: int = hash(PP.avatar_bytes)
	if in_room and multiplayer.multiplayer_peer != null and h != _sent_hash and PP.avatar_bytes.size() > 0:
		_sent_hash = h
		if PP.avatar_bytes.size() <= AVATAR_MAX_BYTES:
			if multiplayer.is_server():
				for pid in _authed:   # not to connections that did not authenticate yet
					_avatar.rpc_id(pid, PP.avatar_bytes)
			else:
				_avatar.rpc_id(1, PP.avatar_bytes)


@rpc("any_peer", "call_remote", "reliable", 9)
func _avatar(bytes: PackedByteArray) -> void:
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	if bytes.is_empty() or bytes.size() > AVATAR_MAX_BYTES:   # checked BEFORE the JPG decode
		return
	var now := Time.get_ticks_msec()
	if now - int(_avatar_last.get(id, -100000)) < AVATAR_MIN_GAP_MS:   # one picture decode per peer every 2 s at most
		return
	_avatar_last[id] = now
	var tex := PP.texture_from_bytes(bytes)
	if tex == null:
		return
	_pics[id] = tex
	_apply_pic(id)


func _menu() -> Node:
	var sc := get_tree().current_scene
	return sc.get_node_or_null("PauseMenu") if sc != null else null


func _apply_pic(id: int) -> void:
	var m := _menu()
	if m != null and _pics.has(id) and m.has_method("set_player_pic"):
		m.call("set_player_pic", id, _pics[id])


## يجبر هذا الجهاز على إعادة إرسال كل حالته (لاعب + سياراته + هليكوبتره) فوراً: يُستدعى عند دخول لاعب جديد.
func _kick_resync() -> void:
	_force_state = true
	_gear_resend = true
	_late_ticks = 24   # ~1.2 s of repeats: an unreliable packet that is lost is simply sent again


## Token bucket: true if `id` may do one more thing now (rate tokens/second, burst cap).
func _bucket_ok(store: Dictionary, id: int, rate: float, cap: float) -> bool:
	var now := Time.get_ticks_msec()
	var e: Array = store.get(id, [cap, now])
	var tokens: float = minf(cap, float(e[0]) + float(now - int(e[1])) * 0.001 * rate)
	if tokens < 1.0:
		store[id] = [tokens, now]
		return false
	store[id] = [tokens - 1.0, now]
	return true


## The same snapshot with its floats rounded: used ONLY to decide "did anything change" (tiny animation float noise no longer forces a packet).
func _q_snap(a: Array) -> Array:
	var o: Array = []
	for v in a:
		o.append(snappedf(float(v), 0.03) if v is float else v)
	return o


## Token bucket by KIND (build / world / chat / veins ...): true if `id` may do one more thing of that kind now.
func _rl_ok(kind: String, id: int, rate: float, cap: float) -> bool:
	if not _rl_stores.has(kind):
		_rl_stores[kind] = {}
	return _bucket_ok(_rl_stores[kind], id, rate, cap)


## The FULL state packet (name + skin + everything): sent every FULL_STATE_EVERY s, when something changed, when somebody joined.
@rpc("any_peer", "call_remote", "unreliable_ordered", 1)
func _state(pos: Vector3, yaw: float, pname: String, snap: Array, cidx: int, dead: bool, skin: String = "ybot", fall: int = 0, ts: float = -1.0, vel: Vector3 = Vector3.ZERO, grounded: bool = false, vdy: float = 0.0) -> void:
	_state_in(multiplayer.get_remote_sender_id(), pos, yaw, pname, snap, cidx, dead, skin, fall, ts, vel, grounded, vdy)


## The LIGHT state packet (every other tick): the same data as a ~45 byte blob (see _pack_state). Same channel as _state: they stay in order.
@rpc("any_peer", "call_remote", "unreliable_ordered", 1)
func _state_c(b: PackedByteArray) -> void:
	if b.size() < STATE_C_MIN or b.size() > STATE_C_MAX:
		return
	var sender := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(sender):
		return
	var u: Dictionary = _unpack_state(b, sender)
	if u.is_empty():
		return
	_state_in(sender, u["pos"], u["yaw"], "", u["snap"], u["cidx"], u["dead"], "", u["fall"], u["ts"], u["vel"], u["grounded"], u["vdy"])


const STATE_C_MIN := 44
const STATE_C_MAX := 110
const ANIM_TEACH_EVERY_MS := 2000   # an animation name is re-sent in full this often (and the first 3 times): a lost packet is learned again


static func _q16(v: float, scale: float) -> int:
	return clampi(int(roundf(v * scale)), -32767, 32767)


static func _qu16(v: float, scale: float) -> int:
	return clampi(int(roundf(v * scale)), 0, 65535)


## Binary layout (little endian): u32 time ms | 3 x f32 position | s16 yaw | 3 x s16 velocity (cm/s) | s16 vdy (mm) | u8 flags (dead, grounded, fall 2 bits, aim, equipped, reloading) |
## u8 colour | s16 gait | 2 x s16 strafe | 3 x u16 time scales | s16 pitch | u8 weapon index | u8 animation id (1 byte, taught earlier).
## Teaching form: the id byte is 255, followed by u8 id (255 = do not remember) | u8 name length | name. Sent the first 3 times a name is used and every 2 s.
func _pack_state(pos: Vector3, yaw: float, snap: Array, cidx: int, dead: bool, fall: int, ts: float, vel: Vector3, grounded: bool, vdy: float) -> PackedByteArray:
	var cur: String = String(snap[0]) if snap.size() > 0 else ""
	var aid := 255
	var teach := true
	var tx = _anim_tx.get(cur)
	var now := Time.get_ticks_msec()
	if tx == null and _anim_tx.size() < 250:
		tx = [_anim_tx.size(), 0, 0]
		_anim_tx[cur] = tx
	if tx != null:
		aid = int(tx[0])
		teach = int(tx[1]) < 3 or now - int(tx[2]) >= ANIM_TEACH_EVERY_MS
		if teach:
			tx[1] = int(tx[1]) + 1
			tx[2] = now
	var nb := PackedByteArray()
	if teach:
		nb = cur.to_utf8_buffer().slice(0, 60)
	var b := PackedByteArray()
	b.resize(STATE_C_MIN + (2 + nb.size() if teach else 0))
	b.encode_u32(0, int(ts * 1000.0) & 0xFFFFFFFF)
	b.encode_float(4, pos.x)
	b.encode_float(8, pos.y)
	b.encode_float(12, pos.z)
	b.encode_s16(16, _q16(wrapf(yaw, -PI, PI) / PI, 32767.0))
	b.encode_s16(18, _q16(vel.x, 100.0))
	b.encode_s16(20, _q16(vel.y, 100.0))
	b.encode_s16(22, _q16(vel.z, 100.0))
	b.encode_s16(24, _q16(clampf(vdy, -1.5, 1.5), 1000.0))
	var aim: bool = snap.size() > 7 and bool(snap[7])
	var eq: bool = snap.size() > 8 and bool(snap[8])
	var rl: bool = snap.size() > 9 and bool(snap[9])
	var flags: int = (1 if dead else 0) | (2 if grounded else 0) | ((clampi(fall, 0, 3)) << 2) | (16 if aim else 0) | (32 if eq else 0) | (64 if rl else 0)
	b.encode_u8(26, flags)
	b.encode_u8(27, clampi(cidx, 0, 255))
	b.encode_s16(28, _q16(float(snap[1]) if snap.size() > 1 else 0.0, 1000.0))
	var sv: Vector2 = snap[2] if snap.size() > 2 and snap[2] is Vector2 else Vector2.ZERO
	b.encode_s16(30, _q16(sv.x, 1000.0))
	b.encode_s16(32, _q16(sv.y, 1000.0))
	b.encode_u16(34, _qu16(float(snap[3]) if snap.size() > 3 else 1.0, 1000.0))
	b.encode_u16(36, _qu16(float(snap[4]) if snap.size() > 4 else 1.0, 1000.0))
	b.encode_u16(38, _qu16(float(snap[5]) if snap.size() > 5 else 1.0, 1000.0))
	b.encode_s16(40, _q16(float(snap[6]) if snap.size() > 6 else 0.0, 10000.0))
	var wi: int = WeaponDB.index_of(String(snap[10])) if snap.size() > 10 else -1
	b.encode_u8(42, wi if wi >= 0 and wi < 255 else 255)
	if teach:
		b.encode_u8(43, 255)
		b.encode_u8(STATE_C_MIN, aid)
		b.encode_u8(STATE_C_MIN + 1, nb.size())
		for i in nb.size():
			b.encode_u8(STATE_C_MIN + 2 + i, nb[i])
	else:
		b.encode_u8(43, aid)
	return b


## Back to the same values the full packet carries (the snapshot array has the layout of puppet_snapshot()). {} = broken packet.
func _unpack_state(b: PackedByteArray, sender: int = 0) -> Dictionary:
	var tag: int = b.decode_u8(43)
	var cur: String = ""
	if tag == 255:   # teaching form: id + name
		if b.size() < STATE_C_MIN + 2:
			return {}
		var aid: int = b.decode_u8(STATE_C_MIN)
		var nlen: int = b.decode_u8(STATE_C_MIN + 1)
		if b.size() != STATE_C_MIN + 2 + nlen:
			return {}
		cur = b.slice(STATE_C_MIN + 2, STATE_C_MIN + 2 + nlen).get_string_from_utf8()
		if aid != 255:
			var tbl: Dictionary = _anim_rx.get(sender, {})
			tbl[aid] = cur
			_anim_rx[sender] = tbl
	else:   # just the id
		if b.size() != STATE_C_MIN:
			return {}
		var known = _anim_rx.get(sender, {}).get(tag, null)
		if known != null:
			cur = String(known)
		elif _anim_last.has(sender):
			cur = String(_anim_last[sender])   # not taught yet (a lost packet): keep what he was doing
		else:
			return {}
	_anim_last[sender] = cur
	var flags: int = b.decode_u8(26)
	var wi: int = b.decode_u8(42)
	var wid: String = String(WeaponDB.LIST[wi]["id"]) if wi < WeaponDB.LIST.size() else "m4"
	var snap: Array = [cur, float(b.decode_s16(28)) / 1000.0, Vector2(float(b.decode_s16(30)) / 1000.0, float(b.decode_s16(32)) / 1000.0),
		float(b.decode_u16(34)) / 1000.0, float(b.decode_u16(36)) / 1000.0, float(b.decode_u16(38)) / 1000.0,
		float(b.decode_s16(40)) / 10000.0, (flags & 16) != 0, (flags & 32) != 0, (flags & 64) != 0, wid]
	return {
		"ts": float(b.decode_u32(0)) / 1000.0,
		"pos": Vector3(b.decode_float(4), b.decode_float(8), b.decode_float(12)),
		"yaw": float(b.decode_s16(16)) / 32767.0 * PI,
		"vel": Vector3(float(b.decode_s16(18)), float(b.decode_s16(20)), float(b.decode_s16(22))) / 100.0,
		"vdy": float(b.decode_s16(24)) / 1000.0,
		"dead": (flags & 1) != 0,
		"grounded": (flags & 2) != 0,
		"fall": (flags >> 2) & 3,
		"cidx": b.decode_u8(27),
		"snap": snap,
	}


func _state_in(id: int, pos: Vector3, yaw: float, pname: String, snap: Array, cidx: int, dead: bool, skin: String, fall: int, ts: float, vel: Vector3, grounded: bool, vdy: float) -> void:
	if multiplayer.is_server() and not _authed.has(id):
		return
	if not (pos.is_finite() and is_finite(yaw) and vel.is_finite() and is_finite(vdy)):
		return
	if absf(pos.x) > MAX_COORD or absf(pos.y) > MAX_COORD or absf(pos.z) > MAX_COORD or vel.length() > MAX_SPEED or snap.size() > 24:
		return   # section 1: impossible values (a broken or modified client) never reach the avatar
	pname = pname.substr(0, 20)
	skin = skin.substr(0, 48)
	if multiplayer.is_server():   # جولات الـFPS: الهوست يتابع موت كل لاعب
		if dead and not bool(_peer_dead.get(id, false)):
			_fps_mark_dead(id)
		_peer_dead[id] = dead
	_apply_avatar_state(id, pos, yaw, pname, snap, cidx, dead, skin, fall, ts, vel, grounded, vdy, false)


## نفس تطبيق حالة الأفاتار للاعبين وللروبوتات (is_bot: روبوتات الروم تجي من الهوست بدل ما ترسل نفسها).
func _apply_avatar_state(id: int, pos: Vector3, yaw: float, pname: String, snap: Array, cidx: int, dead: bool, skin: String, fall: int, ts: float, vel: Vector3, grounded: bool, vdy: float, is_bot: bool) -> void:
	var av: CharacterPlayer = _avatars.get(id)
	var have_av: bool = av != null and is_instance_valid(av)
	if not have_av and pname.is_empty():
		return   # section 2: a light packet (no name / skin) from somebody I do not know yet: wait for his next full one (<= 1.5 s)
	if have_av:
		if pname.is_empty():
			pname = String(av.get_meta("pname", "Player"))
		if skin.is_empty():
			skin = String(av.skin_id)
	if av == null or not is_instance_valid(av):
		av = _make_avatar(pname)
		_avatars[id] = av
		av.global_position = pos
		av.visual_root.global_rotation.y = yaw
		av.set_meta("cidx", -1)
		var m := _menu()
		if not is_bot and m != null and m.has_method("add_player"):
			m.call("add_player", id, pname, 0, "", false)
		if not is_bot:
			_apply_pic(id)
	av.set_meta("peer_id", id)
	av.set_meta("pname", pname)
	# القسم 5: لاعب بدون فريق والمباراة شغالة = مشاهد: مخفي وما أحد يصيبه
	var is_spec: bool = bool(fps.get("on", false)) and not (_teams.has(id) or _bot_teams.has(id))
	if is_spec != bool(av.get_meta("fps_hidden", false)) and av.has_method("set_fps_spectator"):
		av.set_meta("fps_hidden", is_spec)
		av.call("set_fps_spectator", is_spec)
	var tpos := _heli_pos_for(id, pos)
	av.set_meta("tp", tpos)
	av.set_meta("ty", yaw)
	var ni: NetInterp = av.get_meta("ni", null)
	if ni == null:
		ni = NetInterp.new()
		av.set_meta("ni", ni)
	if is_bot:
		ni.min_delay = 0.11   # 15 Hz stream
	else:
		ni.min_delay = maxf(NetInterp.MIN_DELAY, _state_interval() * 1.6)   # a slower stream (big room) needs a bigger buffer
	ni.push(ts if ts >= 0.0 else NetInterp.clock(), Transform3D(Basis(Vector3.UP, yaw), tpos), vel)
	if dead and not av.puppet_dead:
		av.puppet_die(Vector3.ZERO)
	elif not dead and av.puppet_dead:
		av.global_position = pos
		ni.reset_to(Transform3D(Basis(Vector3.UP, yaw), pos))
		av.remove_meta("anim_q")
		av.puppet_revive()
	av.puppet_refresh_hitbox()   # section 2: hit zones always match the real state (alive / not spectator)
	if not dead and fall != av.puppet_fall_state and Time.get_ticks_msec() - int(av.get_meta("fall_ms", 0)) > 1500:
		av.puppet_fall(fall, pos, Vector3.ZERO, Vector3.ZERO)   # recovery only (the reliable _fall event normally arrives first)
	if int(av.get_meta("cidx")) != cidx:
		av.set_meta("cidx", cidx)
		av.puppet_color = PP.COLORS[clampi(cidx, 0, PP.COLORS.size() - 1)]
		av._apply_profile_skin()
	if String(av.skin_id) != skin:
		av.puppet_set_skin(StringName(skin))
	# animation / ground state wait in a queue and are applied when the drawn body reaches their time (_apply_queued_anim)
	var q: Array = av.get_meta("anim_q", [])
	q.append([ts, snap, grounded, clampf(vdy, -1.5, 1.5), dead])
	while q.size() > NetInterp.CAP:
		q.pop_front()
	av.set_meta("anim_q", q)


func _apply_queued_anim(av: CharacterPlayer) -> void:
	var q: Array = av.get_meta("anim_q", [])
	if q.is_empty():
		return
	var ni: NetInterp = av.get_meta("ni", null)
	var rt: float = ni.render_time() if ni != null else INF
	while not q.is_empty() and float(q[0][0]) <= rt:
		var e: Array = q.pop_front()
		av.set_meta("grounded", e[2])
		av.set_meta("vdy", e[3])
		if not bool(e[4]) and not av.has_meta("car_clip"):   # (the car clip drives the body: the animation tree is off)
			av.puppet_apply(e[1])


## روبوتات الروم: الهوست يرسل لقطتها لكل اللاعبين ~15 مرة بالثانية، وكل واحد يعرضها كأفاتار عادي (الذكاء والإصابات عند الهوست فقط).
@rpc("authority", "call_remote", "unreliable_ordered", 7)
func _bot_state(d: Array, ts: float) -> void:
	if multiplayer.is_server():
		return
	for e in d:
		if not (e is Array) or (e as Array).size() < 9:
			continue
		var id: int = int(e[0])
		var epos: Vector3 = e[2]
		if id >= 0 or not epos.is_finite() or not is_finite(float(e[3])):
			continue
		_bot_teams[id] = String(e[1])
		_apply_avatar_state(id, epos, float(e[3]), String(e[7]), e[4], absi(id) % PP.COLORS.size(), bool(e[5]), String(e[6]), 0, ts, e[8], true, 0.0, true)


func _bot_net_tick(delta: float) -> void:
	if room_bots == null or not is_instance_valid(room_bots) or multiplayer.multiplayer_peer == null or not multiplayer.is_server():
		return
	_bot_send_t -= delta
	if _bot_send_t > 0.0:
		return
	_bot_send_t = maxf(_bot_send_t + 0.066, 0.0)
	var d: Array = room_bots.call("net_snapshot")
	var ts := NetInterp.clock()
	for pid in _authed:
		_bot_state.rpc_id(int(pid), d, ts)


## طلقة روبوت (الهوست يرسلها): وميض + مسار + صوت عند اللاعبين الباقين.
func send_bot_shot(bid: int, from: Vector3, to: Vector3) -> void:
	if not in_room or multiplayer.multiplayer_peer == null or not multiplayer.is_server():
		return
	for pid in _authed:
		_bot_shot.rpc_id(int(pid), bid, from, to)


@rpc("authority", "call_remote", "unreliable")
func _bot_shot(bid: int, from: Vector3, to: Vector3) -> void:
	if multiplayer.is_server() or from.distance_to(to) > 700.0:
		return
	_later(bid, _shot_fx.bind(bid, from, to))
