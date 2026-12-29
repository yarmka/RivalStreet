extends "res://world/net/NetRooms.gd"


# ───────────── Auth (الخادم يتحقق من كلمة المرور) ─────────────

## Guest side: the host sent a one-time nonce -> answer with _hello (the password itself never travels, only the proof).
@rpc("authority", "reliable")
func _challenge(nonce: String) -> void:
	if multiplayer.is_server() or nonce.length() > 64:
		return
	_hello.rpc_id(1, _pw_proof(_pending_pw, nonce), _my_name, NET_PROTOCOL)


@rpc("any_peer", "reliable")
func _hello(pw: String, pname: String, proto: int = 0) -> void:
	if not multiplayer.is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	if _authed.has(id):   # a repeated _hello must not re-send the whole world or re-announce him
		return
	if pw.length() > 128 or pname.length() > 64:
		_reject(id, "طلب دخول غير صالح")
		return
	if proto != NET_PROTOCOL:   # a different build of the game: its packets would not match ours
		_reject(id, "نسخة اللعبة عندك مختلفة عن نسخة المضيف، حدّث اللعبة وجرّب مرة ثانية")
		return
	if not _auth_nonce.has(id):   # no challenge was sent to this connection, or it was already answered
		return
	var nonce: String = _auth_nonce[id]
	_auth_nonce.erase(id)
	var ip := _peer_ip(id)
	if _pw_locked(ip):
		_reject(id, "محاولات خاطئة كثيرة، انتظر دقيقة وجرّب مرة ثانية")
		return
	if _password != "" and pw != _pw_proof(_password, nonce):
		_pw_fail(ip)
		_reject(id, "كلمة المرور غير صحيحة")
		return
	if _authed.size() + 2 > int(_room.get("max", 10)):   # (host + authenticated guests + this one)
		_reject(id, "الروم ممتلئ")
		return
	_pw_fails.erase(ip)
	_authed[id] = true
	var clean := pname.strip_edges().substr(0, 20)
	if clean.is_empty():
		clean = "Player"
	_names[id] = clean
	var back = _recent_left.get(clean)   # he lost his connection a moment ago (another app, screen off) and is back: his team is kept for him
	if back != null:
		_recent_left.erase(clean)
		var bt := String(back[0])
		if Time.get_ticks_msec() - int(back[1]) <= REJOIN_RESTORE_MS and _team_count(bt, id) < FpsTeams.TEAM_SIZE:
			_teams[id] = bt
			_rdy.erase(id)
			_broadcast_teams()
	_accepted.rpc_id(id, str(_room.get("map", "")))
	_send_my_avatar(id)   # my picture goes only to authenticated peers
	var nm := get_tree().get_first_node_in_group("npc_manager")
	if nm != null:
		nm.call("net_dirty")   # the newcomer gets the citizens at once
	_roster.rpc_id(id, _names)
	_team_state.rpc_id(id, _teams, _rdy)   # اللاعب الجديد يشوف مين في أي فريق ومين مستعد
	_fps_state.rpc_id(id, fps)             # والنتيجة الحالية
	_world_set.rpc_id(id, _world_state())
	_world_resend[id] = 3
	_kick_resync()
	if not _dmg_acc.is_empty():
		_sync_damage.rpc_id(id, _dmg_acc)
	if not _build_db.is_empty():
		call("_send_build_snapshot", id)   # every piece built so far (with its damage), in batches
	if has_method("send_cardmg_snapshot"):
		call("send_cardmg_snapshot", id)   # damaged cars (parts, tyres, windows, fire)
	var vsnap: Dictionary = _vein_snapshot_data()
	if not vsnap.is_empty():
		_vein_snapshot.rpc_id(id, vsnap)    # damaged / broken ore veins
	for pid in _authed:
		if pid != id:
			_announce.rpc_id(pid, id, clean, true, _names.size())
	_show_announce(clean, true, _names.size())


@rpc("authority", "reliable")
func _accepted(map_path: String) -> void:
	in_room = true
	_kick_resync()
	_send_my_avatar(1)
	joined.emit(map_path)


@rpc("authority", "reliable")
func _roster(names: Dictionary) -> void:
	_names = names


## الخادم يعلن دخول/خروج لاعب لكل الباقين (يظهر كبطاقة جميلة في الشات).
@rpc("authority", "reliable")
func _announce(id: int, pname: String, joined: bool, count: int) -> void:
	if joined:
		_kick_resync()   # a new player: everybody re-sends their state + parked cars, so he sees the whole world at once
		_names[id] = pname
	else:
		_names.erase(id)
	_show_announce(pname, joined, count)


func _show_announce(pname: String, joined: bool, count: int) -> void:
	var chat := get_tree().get_first_node_in_group("chat_system")
	if chat != null and chat.has_method("announce_player"):
		chat.call("announce_player", pname, joined, count)


# ───────────── فرق ماب الـFPS (الهوست هو المرجع) ─────────────

## اختيار فريق ("red" / "blue")، أو "" للخروج من الفريق (يرجع يختار). النتيجة تجي في الإشارة team_result.
func request_team(team: String) -> void:
	if not in_room or multiplayer.multiplayer_peer == null:
		team_result.emit(team, false)
		return
	if multiplayer.is_server():
		_team_set(1, team)
	else:
		_team_req.rpc_id(1, team)


## قائمتا الفريقين: {"red": [{"name", "me"}], "blue": [...]} (الجاهزة لـ TeamSelect.set_roster)
func team_rosters() -> Dictionary:
	var me: int = multiplayer.get_unique_id() if multiplayer.multiplayer_peer != null else 1
	var red: Array = []
	var blue: Array = []
	for pid in _teams:
		var e := {"name": String(_names.get(pid, "Player")), "me": int(pid) == me, "ready": bool(_rdy.get(pid, false))}
		if String(_teams[pid]) == FpsTeams.RED:
			red.append(e)
		elif String(_teams[pid]) == FpsTeams.BLUE:
			blue.append(e)
	return {"red": red, "blue": blue}


## فريقي الحالي ("red" / "blue" / "" لو ما اخترت).
func my_team() -> String:
	var me: int = multiplayer.get_unique_id() if multiplayer.multiplayer_peer != null else 1
	return String(_teams.get(me, ""))


func _team_count(team: String, except_id: int) -> int:
	var n: int = 0
	for pid in _teams:
		if int(pid) != except_id and String(_teams[pid]) == team:
			n += 1
	return n


@rpc("any_peer", "reliable")
func _team_req(team: String) -> void:
	if not multiplayer.is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	if not _authed.has(id):
		return
	_team_set(id, team)


## على الهوست فقط: يتحقق (الفريق صحيح وفيه مكان) ثم يطبّق ويبث القائمة للكل ويرد على صاحب الطلب.
func _team_set(id: int, team: String) -> void:
	var ok: bool = true
	if team != "" and team != FpsTeams.RED and team != FpsTeams.BLUE:
		ok = false
	elif team != "" and _team_count(team, id) >= FpsTeams.TEAM_SIZE:
		ok = false
	if ok:
		if team == "":
			_teams.erase(id)
		else:
			_teams[id] = team
		_rdy.erase(id)   # تغيير الفريق يلغي الاستعداد
		_broadcast_teams()
	if id == 1:
		team_result.emit(team, ok)
	else:
		_team_res.rpc_id(id, team, ok)


## الهوست: يبث الفرق + الاستعداد لكل المتصلين ويحدّث نفسه.
func _broadcast_teams() -> void:
	for pid in _authed:
		_team_state.rpc_id(pid, _teams, _rdy)
	teams_changed.emit()


@rpc("authority", "reliable")
func _team_state(snap: Dictionary, rdy: Dictionary = {}) -> void:
	_teams = snap
	_rdy = rdy
	teams_changed.emit()


## زر "مستعد" / "إلغاء الاستعداد" (لازم تكون اخترت فريق).
func fps_request_ready(on: bool) -> void:
	if not in_room or multiplayer.multiplayer_peer == null:
		return
	if multiplayer.is_server():
		_ready_set(1, on)
	else:
		_ready_req.rpc_id(1, on)


@rpc("any_peer", "reliable")
func _ready_req(on: bool) -> void:
	if not multiplayer.is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	if not _authed.has(id):
		return
	_ready_set(id, on)


func _ready_set(id: int, on: bool) -> void:
	if on and not _teams.has(id):
		return
	if on:
		_rdy[id] = true
	else:
		_rdy.erase(id)
	_broadcast_teams()


## true لو كل اللاعبين بالروم اخترو فريق وضغطوا مستعد.
func all_ready() -> bool:
	if _names.is_empty():
		return false
	for pid in _names:
		if not _teams.has(pid) or not bool(_rdy.get(pid, false)):
			return false
	return true


@rpc("authority", "reliable")
func _team_res(team: String, ok: bool) -> void:
	team_result.emit(team, ok)
