extends "res://world/net/NetTeams.gd"


func _fps_reset() -> void:
	_stop_room_bots()
	_fps_cine_stop()
	_fps_end_stop()
	_fps_paid = false
	fps = {"on": false, "red": 0, "blue": 0, "round": 0, "phase": "off", "winner": ""}
	_fps_alive.clear()
	_peer_dead.clear()
	_fps_gap = 0.0
	_fps_wait = 0.0
	_fps_prev_phase = ""
	fps_cd_sec = -1
	_fps_cd_left = FPS_READY_SECONDS
	_fps_intro_ok.clear()
	_fps_gate_open = true


## الهوست فقط: يبدأ المباراة (يُستدعى لما ينتهي مؤقت الاستعداد عنده).
func fps_start_match() -> void:
	if not in_room or multiplayer.multiplayer_peer == null or not multiplayer.is_server():
		return
	fps = {"on": true, "red": 0, "blue": 0, "round": 0, "phase": "waiting", "winner": ""}
	_fps_alive.clear()
	_fps_wait = FPS_START_DELAY
	_fps_intro_ok.clear()      # الروبوتات والجولة ينتظرون كل اللاعبين يخلصون السينمائية
	_fps_gate_open = false
	_fps_gate_t = FPS_INTRO_TIMEOUT
	_start_room_bots()
	_fps_broadcast()


## الهوست: يدير عدّاد الاستعداد ويبثه (الأجهزة الباقية ما تعدّ لوحدها، فكلها تشوف نفس الرقم وتدخل بنفس اللحظة).
func _fps_cd_tick(delta: float) -> void:
	if not in_room or multiplayer.multiplayer_peer == null or not multiplayer.is_server():
		return
	if bool(fps.get("on", false)):
		if fps_cd_sec != -1:
			_fps_cd_set(-1)
		return
	if all_ready():
		_fps_cd_left -= delta
		var sec: int = maxi(0, ceili(_fps_cd_left))
		if sec != fps_cd_sec:
			_fps_cd_set(sec)
		if _fps_cd_left <= 0.0:
			_fps_cd_left = FPS_READY_SECONDS
			_fps_cd_set(-1)
			fps_start_match()
	else:
		_fps_cd_left = FPS_READY_SECONDS   # أي أحد مو مستعد أو دخل لاعب جديد: يرجع من أول للكل
		if fps_cd_sec != -1:
			_fps_cd_set(-1)


func _fps_cd_set(sec: int) -> void:
	fps_cd_sec = sec
	for pid in _authed:
		_fps_cd.rpc_id(pid, sec)
	fps_cd_changed.emit()


@rpc("authority", "reliable")
func _fps_cd(sec: int) -> void:
	fps_cd_sec = sec
	fps_cd_changed.emit()


## كل لاعب يستدعيها لما يخلص سينمائية الدخول (أو بعد اختيار الفريق بين المباريات). مباراة الروبوت: تطلق الروبوتات.
func fps_intro_done() -> void:
	if bot_match != null and is_instance_valid(bot_match):
		bot_match.call("release")
		return
	if not in_room or multiplayer.multiplayer_peer == null:
		return
	if multiplayer.is_server():
		_fps_intro_ok[1] = true
	else:
		_fps_intro_done_req.rpc_id(1)


@rpc("any_peer", "reliable")
func _fps_intro_done_req() -> void:
	if not multiplayer.is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	if _authed.has(id):
		_fps_intro_ok[id] = true


func _fps_intro_all_done() -> bool:
	for pid in _teams:
		if int(pid) > 0 and not bool(_fps_intro_ok.get(int(pid), false)):
			return false
	return true


func _fps_broadcast() -> void:
	if room_bots != null and is_instance_valid(room_bots):
		room_bots.call("on_phase", String(fps.get("phase", "")))
	for pid in _authed:
		_fps_state.rpc_id(pid, fps)
	fps_changed.emit()
	_fps_phase_hook()


@rpc("authority", "reliable")
func _fps_state(d: Dictionary) -> void:
	fps = d
	fps_changed.emit()
	_fps_phase_hook()


## القسم 3: يتفاعل مع تغيّر مرحلة الجولة عند كل لاعب (الهوست يستدعيه محلياً أيضاً).
func _fps_phase_hook() -> void:
	var ph: String = String(fps.get("phase", ""))
	var old: String = _fps_prev_phase
	_fps_prev_phase = ph
	if ph == old:
		return
	var team: String = my_team()
	var playing_me: bool = team == FpsTeams.RED or team == FpsTeams.BLUE
	if old == "ended" and ph == "waiting":
		_fps_refresh_world()   # every new round starts clean: stains, bullet marks, bullets in the air
	if old == "over":
		_fps_end_stop()
	if ph == "over" and playing_me:
		_fps_end_start(String(fps.get("winner", "")), team)
	elif ph == "ended" and playing_me:
		_fps_cine_start(String(fps.get("winner", "")))
	elif old == "ended":
		_fps_cine_stop()
		if ph == "waiting" and playing_me:
			_fps_reset_me()


func _fps_cine_start(winner: String) -> void:
	_fps_cine_stop()
	var pl := get_tree().get_first_node_in_group("player")
	if pl != null and not (pl.has_method("is_dead") and bool(pl.call("is_dead"))):
		pl.call("set_lock", &"match", true)
		_fps_locked = true


func _fps_cine_stop() -> void:
	if _fps_cine != null and is_instance_valid(_fps_cine):
		_fps_cine.queue_free()
	_fps_cine = null
	if _fps_locked:
		_fps_locked = false
		var pl := get_tree().get_first_node_in_group("player")
		if pl != null:
			pl.call("set_lock", &"match", false)


## نهاية المباراة: شاشة النهاية + مكافأة الفريق الفائز (مرة وحدة لكل لاعب).
func _fps_end_start(winner: String, team: String) -> void:
	_fps_end_stop()
	var pl := get_tree().get_first_node_in_group("player")
	if pl != null and not _fps_locked and not (pl.has_method("is_dead") and bool(pl.call("is_dead"))):
		pl.call("set_lock", &"match", true)
		_fps_locked = true
	var prize: int = 0
	if winner != "" and team == winner and not _fps_paid:
		_fps_paid = true
		prize = FPS_PRIZE
		Wallet.add_prize(prize, "fps_win")


func _fps_end_stop() -> void:
	if _fps_end != null and is_instance_valid(_fps_end):
		_fps_end.queue_free()
	_fps_end = null
	if _fps_locked and _fps_cine == null:
		_fps_locked = false
		var pl := get_tree().get_first_node_in_group("player")
		if pl != null:
			pl.call("set_lock", &"match", false)


## الهوست: ينهي المباراة، يفضي الفرق، ويرجّع الكل لاختيار الفريق.
func _fps_finish_match() -> void:
	_stop_room_bots()
	_teams.clear()
	_rdy.clear()
	_fps_intro_ok.clear()
	_fps_gate_open = true
	_fps_cd_left = FPS_READY_SECONDS
	_fps_alive.clear()
	_peer_dead.clear()
	fps = {"on": false, "red": 0, "blue": 0, "round": 0, "phase": "off", "winner": ""}
	_broadcast_teams()
	_fps_broadcast()
	for pid in _authed:
		_fps_back.rpc_id(pid)
	_fps_back_local()


@rpc("authority", "reliable")
func _fps_back() -> void:
	_fps_back_local()


func _fps_back_local() -> void:
	_fps_paid = false
	for bid in _bot_teams.keys():   # أفاتارات روبوتات الروم عند اللاعبين الباقين
		var ba = _avatars.get(bid)
		if ba != null and is_instance_valid(ba):
			ba.queue_free()
		_avatars.erase(bid)
	_bot_teams.clear()
	fps_back_to_select.emit()


## New round of the FPS map: wipes what the last round left behind (blood stains, bullet marks, bullets still flying).
## Players, bots and their bodies are reset by their own revive paths (_fps_reset_me, FpsBotMatch._revive_all, puppet_revive).
func _fps_refresh_world() -> void:
	var BS = preload("res://world/BloodStains.gd")
	var BF = preload("res://weapons/BulletFx.gd")
	BS.clear_all(get_tree())
	BF.clear_marks()
	for n in get_tree().get_nodes_in_group("round_fx"):
		if is_instance_valid(n) and not n is MeshInstance3D:
			n.queue_free()


## بداية جولة جديدة: كل لاعب (حي أو ميت) يرجع حي في مربع فريقه.
func _fps_reset_me() -> void:
	var pl := get_tree().get_first_node_in_group("player")
	if pl == null:
		return
	if pl.has_method("is_dead") and bool(pl.call("is_dead")):
		pl.call("respawn")   # يرجع لمربع فريقه (Player._go_to_spawn_point) بصحة كاملة
	else:
		pl.call("go_to_team_spawn", my_team(), FpsTeams.my_slot)
		var h = pl.get("health")
		if h != null:
			h.call("revive")


func _fps_team_of(pid: int) -> String:
	return String(_teams.get(pid, ""))


func _fps_alive_count(team: String) -> int:
	var n: int = 0
	for pid in _fps_alive:
		if _fps_team_of(int(pid)) == team:
			n += 1
	return n + _room_bot_alive(team)


## القسم 2: هل الميت لازم يبقى مشاهد ولا يرجع يظهر؟ (مباراة شغالة والجولة جارية، أو المباراة انتهت)
func fps_hold_respawn() -> bool:
	return (in_room or bot_match != null) and bool(fps.get("on", false)) and String(fps.get("phase", "")) in ["playing", "ended", "over"]


## ids اللاعبين الأحياء للمشاهدة: زميلي أولاً ثم الباقين (كل مجموعة مرتبة بالـid). المشاهدون (بدون فريق) ما يدخلون.
func fps_spectate_list() -> Array:
	var mine: String = my_team()
	var mates: Array = []
	var others: Array = []
	for id in _avatars:
		var av = _avatars[id]
		if av == null or not is_instance_valid(av) or av.puppet_dead or not (_teams.has(id) or _bot_teams.has(id)):
			continue
		if mine != "" and String(_teams.get(id, _bot_teams.get(id, ""))) == mine:
			mates.append(int(id))
		else:
			others.append(int(id))
	var bm: Node = bot_match if bot_match != null else room_bots
	if bm != null and is_instance_valid(bm):   # روبوتات الجولة الأحياء (ids سالبة)
		for bid in bm.call("alive_ids"):
			if mine != "" and String(bm.call("team_of", bid)) == mine:
				mates.append(int(bid))
			else:
				others.append(int(bid))
	mates.sort()
	others.sort()
	return mates + others


func fps_avatar(id: int) -> Node:
	var bm: Node = bot_match if bot_match != null else room_bots
	if id < 0 and bm != null and is_instance_valid(bm):
		var fb = bm.call("bot_of", id)
		return fb.body if fb != null else null
	var av = _avatars.get(id)
	return av if av != null and is_instance_valid(av) else null


## يعلّم لاعب إنه مات في الجولة الحالية.
func _fps_mark_dead(id: int) -> void:
	if String(fps.get("phase", "")) == "playing":
		_fps_alive.erase(id)


func _fps_tick(delta: float) -> void:
	if bot_match != null:   # مباراة ضد الروبوتات: FpsBotMatch هو اللي يدير الجولات (الهوست الافتراضي بدون شبكة ما يتدخل)
		return
	if not bool(fps.get("on", false)) or multiplayer.multiplayer_peer == null or not multiplayer.is_server():
		return
	var pl := get_tree().get_first_node_in_group("player")   # الهوست نفسه
	var me_dead: bool = pl != null and pl.has_method("is_dead") and bool(pl.call("is_dead"))
	if me_dead and not bool(_peer_dead.get(1, false)):
		_fps_mark_dead(1)
	_peer_dead[1] = me_dead
	# لاعب طلع وسط المباراة وفريقه فضي كله: نلغي المباراة (بدون جائزة) ونرجع الكل لاختيار الفريق
	if int(fps.get("round", 0)) > 0 and String(fps.get("phase", "")) in ["waiting", "playing", "ended"]:
		if _team_count(FpsTeams.RED, -1) + _room_bot_total(FpsTeams.RED) == 0 or _team_count(FpsTeams.BLUE, -1) + _room_bot_total(FpsTeams.BLUE) == 0:
			_fps_finish_match()
			return
	match String(fps.get("phase", "")):
		"waiting":
			if not _fps_gate_open:   # أول جولة: كل اللاعبين لازم يخلصون السينمائية قبل ما تتحرك الروبوتات وتبدأ الجولة
				_fps_gate_t -= delta
				if _fps_gate_t > 0.0 and not _fps_intro_all_done():
					return
				_fps_gate_open = true
				_fps_wait = FPS_START_DELAY + FPS_GO_DELAY
			if _fps_wait > 0.0:
				_fps_wait -= delta
				return
			# الجولة تبدأ لما يكون في لاعب حي على الأقل من كل فريق (لاعب ميت ما يحسب)
			var r: int = 0
			var b: int = 0
			for pid in _teams:
				if bool(_peer_dead.get(int(pid), false)):
					continue
				if String(_teams[pid]) == FpsTeams.RED:
					r += 1
				elif String(_teams[pid]) == FpsTeams.BLUE:
					b += 1
			r += _room_bot_alive(FpsTeams.RED)
			b += _room_bot_alive(FpsTeams.BLUE)
			if r > 0 and b > 0:
				_fps_alive.clear()
				for pid in _teams:
					if not bool(_peer_dead.get(int(pid), false)):
						_fps_alive[int(pid)] = true
				fps["round"] = int(fps.get("round", 0)) + 1
				fps["phase"] = "playing"
				fps["winner"] = ""
				_fps_broadcast()
		"playing":
			var ar: int = _fps_alive_count(FpsTeams.RED)
			var ab: int = _fps_alive_count(FpsTeams.BLUE)
			if ar > 0 and ab > 0:
				return
			var winner: String = ""
			if ar == 0 and ab > 0:
				winner = FpsTeams.BLUE
			elif ab == 0 and ar > 0:
				winner = FpsTeams.RED
			if winner != "":
				fps[winner] = int(fps.get(winner, 0)) + 1
			fps["winner"] = winner
			fps["phase"] = "over" if winner != "" and int(fps[winner]) >= FPS_WIN_SCORE else "ended"
			_fps_gap = FPS_OVER_GAP if String(fps["phase"]) == "over" else FPS_ROUND_GAP
			_fps_broadcast()
			fps_round_ended.emit(winner)
		"over":
			_fps_gap -= delta
			if _fps_gap <= 0.0:
				_fps_finish_match()
		"ended":
			_fps_gap -= delta
			if _fps_gap <= 0.0:
				_fps_wait = FPS_START_DELAY
				fps["phase"] = "waiting"
				_fps_broadcast()
