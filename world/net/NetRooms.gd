extends "res://world/net/NetApi.gd"


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	MineState.listeners.append(_on_mine_state)   # mining: helmet + pickaxe of this player are shown to the others
	add_to_group("profile_listeners")
	add_to_group("lan_net")
	multiplayer.peer_disconnected.connect(_on_peer_left)
	multiplayer.peer_connected.connect(func(id: int):
		_tune_peer(id)
		PP.load_profile()
		if PP.avatar_bytes.size() > 0:
			_avatar.rpc_id(id, PP.avatar_bytes)
		_kick_resync())
	multiplayer.connected_to_server.connect(_on_connected)
	multiplayer.connection_failed.connect(func(): _fail("تعذر الاتصال بالروم"))
	multiplayer.server_disconnected.connect(_host_gone)
	_status = NetStatus.new()
	add_child(_status)
	var vc := VoiceChat.new()
	vc.name = "VoiceChat"   # same node path on every peer (needed for RPC)
	add_child(vc)
	start_listening()


func _exit_tree() -> void:
	MineState.listeners.erase(_on_mine_state)


## Section 7: the host left (or his connection died): everybody still in his room goes back to the main menu.
## leave() closes my side; join_failed makes MainMenu return to the menu (also while the map is still loading) and show the message.
func _host_gone() -> void:
	if is_host or (not in_room and multiplayer.multiplayer_peer == null):
		return   # (the host himself, or a second call after leave(): nothing to do)
	leave()
	_fail("خرج المضيف من الروم، رجعناك للقائمة الرئيسية")


## The host tells the guests that he closes the room (reliable, sent right before the connection is closed; the disconnect itself is the backup).
@rpc("authority", "reliable")
func _host_closed() -> void:
	_host_gone()


func start_listening() -> void:
	if _listener != null:
		return
	_listener = PacketPeerUDP.new()
	_listener.set_broadcast_enabled(true)
	if _listener.bind(DISC_PORT) != OK:
		_listener = null


func rooms() -> Array:
	var out: Array = []
	for ip in _found:
		var r: Dictionary = _found[ip].duplicate()
		r["ip"] = ip
		out.append(r)
	return out


# ───────────── إنشاء / دخول ─────────────

func host_room(room_name: String, password: String, map_path: String, max_players: int, player_name: String) -> bool:
	leave()
	var peer: ENetMultiplayerPeer = null
	var ports: Array[int] = [GAME_PORT]
	ports.append_array(FALLBACK_PORTS)
	for port in ports:
		var cand := ENetMultiplayerPeer.new()
		if cand.create_server(port, maxi(1, max_players - 1), 32) == OK:
			peer = cand
			_game_port = port
			break
		cand.close()
	if peer == null:
		return false
	if not _dtls_server(peer):
		peer.close()
		return false
	_compress(peer)
	multiplayer.multiplayer_peer = peer
	_my_name = player_name
	_names = {1: player_name}
	_teams.clear()
	_rdy.clear()
	_fps_reset()
	_dmg_acc.clear()
	_password = _pw_hash(password)
	_room = {"name": room_name, "host": player_name, "map": map_path, "max": max_players, "locked": password != "", "port": _game_port, "v": NET_PROTOCOL}
	in_room = true
	is_host = true
	_caster = PacketPeerUDP.new()
	_caster.set_broadcast_enabled(true)
	_targets = _broadcast_targets()
	_cast_t = 0.0
	return true


func join_room(ip: String, password: String, player_name: String, port: int = GAME_PORT) -> void:
	leave()
	var peer := ENetMultiplayerPeer.new()
	if peer.create_client(ip, port, 32) != OK:
		_fail("تعذر الاتصال بالروم")
		return
	if not _dtls_client(peer, ip):
		_fail("تعذر الاتصال بالروم")
		return
	_compress(peer)
	multiplayer.multiplayer_peer = peer
	_my_name = player_name
	_pending_pw = _pw_hash(password)


## مباراة ضد الروبوتات: ينشئ المدير (ينضم الروبوتات للجولات). يرجع false لو الماب بدون مربعات ظهور.
func start_bot_match(level: int, mine: int = 4, enemy: int = 4) -> bool:
	stop_bot_match()
	bot_match = FpsBotMatchScript.new()
	bot_match.name = "FpsBotMatch"
	add_child(bot_match)
	if not bool(bot_match.call("start", self, level, mine, enemy)):
		stop_bot_match()
		return false
	return true


func _start_room_bots() -> void:
	_stop_room_bots()
	if room_bot_fill < 2:
		return
	room_bots = FpsBotMatchScript.new()
	room_bots.name = "FpsRoomBots"
	add_child(room_bots)
	if not bool(room_bots.call("start_room", self, room_bot_level, room_bot_fill)):
		_stop_room_bots()


func _stop_room_bots() -> void:
	if room_bots != null and is_instance_valid(room_bots):
		room_bots.call("stop")
	room_bots = null


func _room_bot_alive(team: String) -> int:
	return int(room_bots.call("bot_alive_count", team)) if room_bots != null and is_instance_valid(room_bots) else 0


func _room_bot_total(team: String) -> int:
	return int(room_bots.call("bot_total", team)) if room_bots != null and is_instance_valid(room_bots) else 0


func stop_bot_match() -> void:
	if bot_match != null and is_instance_valid(bot_match):
		bot_match.call("stop")
	bot_match = null


func leave() -> void:
	SeaWaves.clock_offset = 0.0
	_clk_best = INF
	# section 7: the world of the host (and of a solo player) is saved with its cars BEFORE the cars go back to their waiting spot
	get_tree().call_group("build_save", "flush_world")
	if is_host and multiplayer.multiplayer_peer != null and not multiplayer.get_peers().is_empty():
		_host_closed.rpc()   # every guest goes back to the main menu
	get_tree().call_group("car_system", "stash_all")   # section 3: the cars of this room never follow the player to another world
	stop_bot_match()
	_stop_room_bots()
	var vc := get_node_or_null("VoiceChat")
	if vc != null:
		vc.call("reset")
	var lm := _menu()
	if lm != null and lm.has_method("remove_player"):
		for rid in _avatars:
			lm.call("remove_player", rid)
	_pics.clear()
	_rl_stores.clear()
	_world_resend.clear()
	if _status != null:
		_status.call("hide_info")
	_hit_bucket.clear()
	_shot_bucket.clear()
	_react_bucket.clear()
	_my_hit_out.clear()
	_sent_meta = ""
	_names.clear()
	_teams.clear()
	_rdy.clear()
	_fps_reset()
	_dmg_acc.clear()
	_pending_dmg.clear()
	for did in _drone_puppets.keys():
		_free_drone_puppet(int(did))
	_drone_sent = false
	_build_db.clear()
	_build_nodes.clear()
	_pending_build.clear()
	_gear_flags.clear()
	_vein_db.clear()
	_pending_veins.clear()
	for id in _avatars:
		if is_instance_valid(_avatars[id]):
			_avatars[id].queue_free()
	_avatars.clear()
	_authed.clear()
	if multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer.close()
		multiplayer.multiplayer_peer = null
	if _caster != null:
		_caster.close()
	_caster = null
	in_room = false
	is_host = false


func _fail(reason: String) -> void:
	if multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = null
	in_room = false
	join_failed.emit(reason)


## ضغط الحزم (FastLZ): الحزمة أصغر = اتصال أخف على الواي فاي/الهوتسبوت. لازم الطرفين يستعملونه (نفس الكود).
## Room password -> salted SHA-256 hex: the clear text never travels or stays in memory ("" = no password).
static func _pw_hash(pw: String) -> String:
	if pw == "":
		return ""
	return ("rivalstreet-room|" + pw).sha256_text()


## Optional DTLS (encrypts all room traffic). Off by default: turn NET_DTLS on in NetBase.gd and test on devices first.
func _dtls_server(peer: ENetMultiplayerPeer) -> bool:
	if not NET_DTLS or peer.host == null:
		return true
	var crypto := Crypto.new()
	var key := crypto.generate_rsa(2048)
	var cert := crypto.generate_self_signed_certificate(key, "CN=rivalstreet-room")
	return peer.host.dtls_server_setup(TLSOptions.server(key, cert)) == OK


func _dtls_client(peer: ENetMultiplayerPeer, ip: String) -> bool:
	if not NET_DTLS or peer.host == null:
		return true
	return peer.host.dtls_client_setup(ip, TLSOptions.client_unsafe()) == OK


func _compress(peer: ENetMultiplayerPeer) -> void:
	if peer.host != null:
		peer.host.compress(ENetConnection.COMPRESS_FASTLZ)


## البث على 255.255.255.255 وعلى عنوان البث الخاص بكل شبكة (x.y.z.255): بعض الراوترات والهوتسبوت تتجاهل الأول فيتأخر ظهور الروم.
func _broadcast_targets() -> PackedStringArray:
	var out := PackedStringArray(["255.255.255.255"])
	for a in IP.get_local_addresses():
		if a.count(".") != 3 or a.begins_with("127.") or a.begins_with("169.254."):
			continue
		var parts := a.split(".")
		var t := "%s.%s.%s.255" % [parts[0], parts[1], parts[2]]
		if not out.has(t):
			out.append(t)
	return out


func _on_connected() -> void:
	_tune_peer(1)
	_hello.rpc_id(1, _pending_pw, _my_name, NET_PROTOCOL)


## Shorter ENet timeouts (a player who lost his Wi-Fi is dropped in ~12 s instead of ~30 s) + a ping every 0.5 s (a fresher round-trip number).
func _tune_peer(id: int) -> void:
	var mp := multiplayer.multiplayer_peer as ENetMultiplayerPeer
	if mp == null:
		return
	var pp: ENetPacketPeer = mp.get_peer(id)
	if pp == null:
		return
	pp.set_timeout(32, PEER_TIMEOUT_MIN, PEER_TIMEOUT_MAX)
	pp.ping_interval(500)


## Real round trip (ms) to a peer (guest: the host, id 1). -1 = unknown.
func ping_ms(id: int = 1) -> int:
	var mp := multiplayer.multiplayer_peer as ENetMultiplayerPeer
	if mp == null:
		return -1
	var pp: ENetPacketPeer = mp.get_peer(id)
	if pp == null or pp.get_state() != ENetPacketPeer.STATE_CONNECTED:
		return -1
	return int(pp.get_statistic(ENetPacketPeer.PEER_ROUND_TRIP_TIME))


## The worst ping in the room (host) or my ping to the host (guest).
func room_ping_ms() -> int:
	if not is_host:
		return ping_ms(1)
	var worst := -1
	for pid in multiplayer.get_peers():
		worst = maxi(worst, ping_ms(int(pid)))
	return worst
