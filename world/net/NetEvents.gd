extends "res://world/net/NetCombat.gd"


# ───────────── موت / إحياء ─────────────

## يستدعيه Player.gd عند موتك: الكل يشوف جسمك يطيح (ragdoll) ولا يمكن إصابته.
var _pending_cardmg: Dictionary = {}
var _pending_cardmg_age := 0.0

func local_died(dir: Vector3) -> void:
	_my_fall = FALL_NONE
	if in_room and multiplayer.multiplayer_peer != null and not multiplayer.get_peers().is_empty():
		_died.rpc(dir)
		# money for the last player who hurt me (within 30 s; a headshot pays more)
		if _last_attacker > 0 and Time.get_ticks_msec() - _last_hit_ms < 30000 and multiplayer.get_peers().has(_last_attacker) and _last_weapon != "bot":
			_kill_credit.rpc_id(_last_attacker, _last_zone == "head")
		# kill notice in everybody's chat: killer, weapon icon, headshot icon, victim
		var kid: int = _last_attacker if (_last_attacker > 0 and Time.get_ticks_msec() - _last_hit_ms < 30000 and _last_weapon != "bot") else 0
		var kw: String = _last_weapon if kid > 0 else ""
		var kh: bool = kid > 0 and _last_zone == "head"
		_kill_feed.rpc(kid, kw, kh)
		_show_kill(multiplayer.get_unique_id(), kid, kw, kh)
		_last_attacker = 0


@rpc("any_peer", "call_remote", "reliable", 8)
func _kill_feed(killer_id: int, weapon: String, head: bool) -> void:
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	_show_kill(id, killer_id, weapon.left(16), head)


func _name_of(id: int) -> String:
	if id == multiplayer.get_unique_id():
		return _my_name
	var who := String(_names.get(id, ""))
	if who.is_empty() and _avatars.has(id) and is_instance_valid(_avatars[id]):
		who = String(_avatars[id].get_meta("pname", ""))
	return who if not who.is_empty() else "؟"


func _show_kill(victim_id: int, killer_id: int, weapon: String, head: bool) -> void:
	var chat := get_tree().get_first_node_in_group("chat_system")
	if chat == null or not chat.has_method("kill_feed"):
		return
	var me := multiplayer.get_unique_id()
	chat.call("kill_feed", _name_of(killer_id) if killer_id > 0 else "", _name_of(victim_id), weapon, head, killer_id == me, victim_id == me)


@rpc("any_peer", "call_remote", "reliable", 8)
func _kill_credit(headshot: bool) -> void:
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	var now := Time.get_ticks_msec()
	if now - int(_my_hit_out.get(id, -100000)) > 31000:
		return   # section 1: a reward is paid only for a player I really hit in the last 30 s (nobody can mint money by RPC)
	if now - int(_credit_ms.get(id, -10000)) < 3000:
		return
	_credit_ms[id] = now
	Wallet.add(Wallet.HEADSHOT_REWARD if headshot else Wallet.KILL_REWARD, "headshot" if headshot else "kill")


func local_revived(pos: Vector3) -> void:
	_my_fall = FALL_NONE
	if in_room and multiplayer.multiplayer_peer != null and not multiplayer.get_peers().is_empty():
		_revived.rpc(pos)


@rpc("any_peer", "call_remote", "reliable", 8)
func _died(dir: Vector3) -> void:
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	var av: CharacterPlayer = _avatars.get(id)
	if av != null and is_instance_valid(av):
		av.puppet_die(dir.limit_length(3.0))


@rpc("any_peer", "call_remote", "reliable", 8)
func _revived(pos: Vector3) -> void:
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	var av: CharacterPlayer = _avatars.get(id)
	if av != null and is_instance_valid(av):
		av.set_meta("tp", pos)
		av.global_position = pos
		var ni: NetInterp = av.get_meta("ni", null)
		if ni != null:
			ni.reset_to(Transform3D(Basis(Vector3.UP, float(av.get_meta("ty", 0.0))), pos))
		av.puppet_revive()


func next_event_id() -> int:
	_ev_counter += 1
	return _ev_counter


## true the first time this (sender, id) pair is seen, false for a duplicate.
func _ev_fresh(peer: int, ev: int) -> bool:
	var now := Time.get_ticks_msec()
	if _ev_seen.size() > 256:
		for k in _ev_seen.keys():
			if now - int(_ev_seen[k]) > 10000:
				_ev_seen.erase(k)
	var key := "%d:%d" % [peer, ev]
	if _ev_seen.has(key):
		return false
	_ev_seen[key] = now
	return true


func _ready_to_send() -> bool:
	return in_room and multiplayer.multiplayer_peer != null and not multiplayer.get_peers().is_empty()


## LOCAL player: my body reacted to a hit / a stumble (Player -> movement/BodyReaction.gd). The other players play the same spring
## reaction on my body (cosmetic only: damage, falls and death have their own events).
func send_reaction(zone: String, dir: Vector3, strength: float) -> void:
	if not _ready_to_send() or not REACT_ZONES.has(zone) or not dir.is_finite():
		return
	_react.rpc(next_event_id(), zone, dir.limit_length(1.5), clampf(strength, 0.0, 1.5))


@rpc("any_peer", "call_remote", "reliable", 8)
func _react(ev: int, zone: String, dir: Vector3, strength: float) -> void:
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	if not REACT_ZONES.has(zone) or not dir.is_finite() or not is_finite(strength) or dir.length() < 0.001:
		return
	if not _ev_fresh(id, ev) or not _bucket_ok(_react_bucket, id, 20.0, 12.0):
		return
	var av: CharacterPlayer = _avatars.get(id)
	if av == null or not is_instance_valid(av):
		return
	_later(id, av.puppet_react.bind(zone, dir.limit_length(1.5), clampf(strength, 0.0, 1.5)))   # when his drawn body reaches that moment


## LOCAL player: my hand / shoulder on a wall (player/movement/EnvContact.gd). Sent on change and repeated while it lasts.
func send_contact(flags: int, pl: Vector3, nl: Vector3, pr: Vector3, nr: Vector3) -> void:
	if not _ready_to_send():
		return
	_contact.rpc(next_event_id(), flags, pl, nl, pr, nr)


@rpc("any_peer", "call_remote", "reliable", 8)
func _contact(ev: int, flags: int, pl: Vector3, nl: Vector3, pr: Vector3, nr: Vector3) -> void:
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	if flags < 0 or flags > 15 or not (pl.is_finite() and nl.is_finite() and pr.is_finite() and nr.is_finite()):
		return
	if not _ev_fresh(id, ev) or not _bucket_ok(_contact_bucket, id, 20.0, 12.0):
		return
	var av: CharacterPlayer = _avatars.get(id)
	if av == null or not is_instance_valid(av):
		return
	_later(id, av.puppet_contact.bind(flags, pl, nl.limit_length(1.0), pr, nr.limit_length(1.0)))


## LOCAL player: my fall state changed (ragdoll / get-up face up / face down / standing). Everybody sees the same state.
func send_fall(state: int, vel: Vector3 = Vector3.ZERO, impulse: Vector3 = Vector3.ZERO, yaw: float = 0.0, dur: float = 0.0) -> void:
	if state == _my_fall and state != FALL_RAGDOLL:
		return
	_my_fall = state
	if not _ready_to_send():
		return
	var p := get_tree().get_first_node_in_group("player") as Node3D
	if p != null:
		_fall.rpc(next_event_id(), state, p.global_position, vel.limit_length(40.0), impulse.limit_length(200.0), yaw, dur)


@rpc("any_peer", "call_remote", "reliable", 8)
func _fall(ev: int, state: int, pos: Vector3, vel: Vector3, impulse: Vector3, yaw: float = 0.0, dur: float = 0.0) -> void:
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	if not _ev_fresh(id, ev) or state < FALL_NONE or state > FALL_GETUP_DOWN:
		return
	if not (is_finite(pos.x) and is_finite(pos.y) and is_finite(pos.z) and is_finite(yaw) and is_finite(dur)):
		return
	var av: CharacterPlayer = _avatars.get(id)
	if av != null and is_instance_valid(av):
		av.set_meta("tp", pos)
		if state == FALL_NONE and av.puppet_fall_state != FALL_NONE and not av.puppet_dead:
			av.global_position = pos
			av.visual_root.global_rotation.y = yaw
			av.set_meta("ty", yaw)
			var ni0: NetInterp = av.get_meta("ni", null)
			if ni0 != null:
				ni0.reset_to(Transform3D(Basis(Vector3.UP, yaw), pos))
			av.reset_physics_interpolation()
		av.puppet_fall(state, pos, vel.limit_length(40.0), impulse.limit_length(200.0), yaw, clampf(dur, 0.0, 12.0))
		if (state == FALL_GETUP_UP or state == FALL_GETUP_DOWN) and dur > 0.5:
			var ni: NetInterp = av.get_meta("ni", null)
			if ni != null:
				ni.reset_to(Transform3D(Basis(Vector3.UP, yaw), pos))   # the get-up put the body here: start the interpolation from this spot


## LOCAL player, while my ragdoll runs (fall / roll / get-up / death): send its pose so everybody draws the SAME body.
## ~20 Hz while it moves, 4 Hz once it rests (that is also how a late joiner gets the current pose). RagdollPoseSync.gd.
var _rag_send_t: float = 0.0
var _rag_prev := Vector3.ZERO


func _send_ragdoll_pose(delta: float, p: Node) -> void:
	var rag: RagdollController = p.get("_ragdoll") if p != null else null
	if rag == null or not rag.active or not _ready_to_send():
		_rag_send_t = 0.0
		return
	_rag_send_t -= delta
	if _rag_send_t > 0.0:
		return
	var h: Vector3 = rag.hips_position()
	_rag_send_t = 0.25 if h.distance_to(_rag_prev) < 0.01 else 0.05
	_rag_prev = h
	var data := RagdollPoseSync.pack(rag)
	if not data.is_empty():
		_rag_pose.rpc(data)


@rpc("any_peer", "call_remote", "unreliable_ordered", 2)
func _rag_pose(data: PackedByteArray) -> void:
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	var av: CharacterPlayer = _avatars.get(id)
	if av != null and is_instance_valid(av) and data.size() < 600:
		av.puppet_ragdoll_pose(data)


## ATTACKER (the car's authority) -> VICTIM player: "my car hit you". The victim applies damage + ragdoll once and tells everybody via send_fall().
func send_vehicle_hit(peer_id: int, amount: float, impulse: Vector3, speed: float) -> void:
	if not in_room or multiplayer.multiplayer_peer == null or peer_id <= 0:
		return
	_car_hit.rpc_id(peer_id, next_event_id(), amount, impulse.limit_length(400.0), speed)


@rpc("any_peer", "call_remote", "reliable", 8)
func _car_hit(ev: int, amount: float, impulse: Vector3, speed: float) -> void:
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	if not _ev_fresh(id, ev) or not is_finite(amount) or amount <= 0.0 or not is_finite(speed):
		return
	amount = minf(amount, MAX_CAR_HIT_DAMAGE)
	var now := Time.get_ticks_msec()
	if now - int(_cvh_rate.get(id, -10000)) < 400:   # the same car cannot hit twice within 0.4 s
		return
	_cvh_rate[id] = now
	_last_attacker = id
	_last_zone = "body"
	_last_weapon = "car"
	_last_hit_ms = now
	var p := get_tree().get_first_node_in_group("player")
	if p == null:
		return
	if p.has_method("vehicle_hit"):
		p.call("vehicle_hit", amount, impulse, speed)       # section 3 (full ragdoll + control lock)
	elif p.has_method("bullet_hit"):
		p.call("bullet_hit", amount, impulse.normalized(), "chest")


## ANY device -> everybody: a blood mark (on the ground or on a car). Cosmetic, so unreliable; repeats are dropped by id.
func send_blood(pos: Vector3, normal: Vector3, size: float, car_path: String = "") -> void:
	if not _ready_to_send():
		return
	_blood.rpc(next_event_id(), pos, normal, clampf(size, 0.05, 1.5), car_path)


@rpc("any_peer", "call_remote", "unreliable")
func _blood(ev: int, pos: Vector3, normal: Vector3, size: float, car_path: String) -> void:
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	if not _ev_fresh(id, ev) or not is_finite(size):
		return
	var parent: Node = get_tree().current_scene
	if car_path != "":
		# pos / normal are in the car body's own space: the stain lands on the same spot of the car on every device and follows it
		var car: Node3D = null
		if car_path.begins_with("T:"):
			for t in get_tree().get_nodes_in_group("traffic_cars"):
				if int(t.get("net_id")) == int(car_path.substr(2)):
					car = t
					break
		else:
			car = get_node_or_null(NodePath(car_path)) as Node3D
		if car == null:
			return
		parent = car
		normal = car.global_transform.basis * normal
		pos = car.global_transform * pos
	if parent != null:
		BloodStainsScript.add(parent, pos, normal, size, 60.0 if car_path != "" else 90.0, false, car_path != "")


# ───────────── الشات ─────────────

func send_chat(text: String) -> void:
	if in_room and multiplayer.multiplayer_peer != null and not multiplayer.get_peers().is_empty():
		_chat.rpc(text)


@rpc("any_peer", "call_remote", "reliable", 9)
func _chat(text: String) -> void:
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	if not _rl_ok("chat", id, 3.0, 6.0):
		return   # chat flood
	var chat := get_tree().get_first_node_in_group("chat_system")
	if chat == null:
		return
	var who := String(_names.get(id, ""))
	if who.is_empty() and _avatars.has(id) and is_instance_valid(_avatars[id]):
		who = String(_avatars[id].get_meta("pname", ""))
	if who.is_empty():
		who = "Player"
	text = text.substr(0, 200)
	if text.begins_with("/me ") and chat.has_method("receive_action"):
		chat.call("receive_action", who, text.substr(4), id)
	else:
		chat.call("receive_message", who, text, id)


# ───────────── رسائل الهاتف الخاصة (تطبيق الرسائل) ─────────────
## Private message to ONE player: client -> server (_dm_up) -> only the target (_dm_down). Nobody else receives it.
## The phone (PhoneSystem, group "phone_messages") stores it and shows the notification banner.

## The players who are online with me (not me): [{"id": peer id, "name": name}].
func phone_players() -> Array:
	var out: Array = []
	if not in_room or multiplayer.multiplayer_peer == null:
		return out
	var me: int = multiplayer.get_unique_id()
	for id in _names:
		if int(id) == me:
			continue
		out.append({"id": int(id), "name": String(_names[id])})
	return out


## My name exactly as the other players see it (the server may have cleaned it).
func phone_my_name() -> String:
	if in_room and multiplayer.multiplayer_peer != null:
		var mine: String = String(_names.get(multiplayer.get_unique_id(), ""))
		if not mine.is_empty():
			return mine
	return _my_name


func send_dm(to_id: int, text: String) -> bool:
	text = text.strip_edges().substr(0, 200)
	if text.is_empty() or not in_room or multiplayer.multiplayer_peer == null:
		return false
	if to_id == multiplayer.get_unique_id() or not _names.has(to_id):
		return false
	if multiplayer.is_server():
		_dm_route(1, to_id, text)
	else:
		_dm_up.rpc_id(1, to_id, text)
	return true


@rpc("any_peer", "call_remote", "reliable", 9)
func _dm_up(to_id: int, text: String) -> void:
	var from: int = multiplayer.get_remote_sender_id()
	if not multiplayer.is_server() or not _authed.has(from):
		return
	if not _rl_ok("chat", from, 3.0, 6.0):
		return   # message flood
	_dm_route(from, to_id, text.strip_edges().substr(0, 200))


## Server only: forwards a private message to its target (or shows it here when the target is the host).
func _dm_route(from: int, to_id: int, text: String) -> void:
	if text.is_empty() or not _names.has(to_id) or to_id == from:
		return
	var from_name: String = String(_names.get(from, "Player"))
	if to_id == 1:
		_dm_show(from, from_name, text)
	else:
		_dm_down.rpc_id(to_id, from, from_name, text)


@rpc("authority", "call_remote", "reliable", 9)
func _dm_down(from: int, from_name: String, text: String) -> void:
	_dm_show(from, from_name, text.substr(0, 200))


func _dm_show(from: int, from_name: String, text: String) -> void:
	get_tree().call_group("phone_messages", "receive_dm", from, from_name, text)


# ───────────── تلف السيارات (رصاص / تصادم / تصليح) ─────────────
## The device that DECIDES a hit (the shooter, or the driver for a crash) applies it locally and sends the event; every other device
## replays it on its own copy of the car (CarDamage.net_*), so parts, tyres, windows, HP and fire look the same for everybody.
## Only events travel (not physics). A blast already reaches everybody through send_blast.

func _car_ref(car: Node) -> String:
	if car == null or not car.is_inside_tree():
		return ""
	if car.is_in_group("traffic_cars"):
		return "T:%d" % int(car.get("net_id"))
	return String(car.get_path())


func _car_dmg_of(ref: String) -> Node:
	var car: Node = _car_of(ref)
	return car.get_node_or_null("CarDamage") if car != null else null


func _car_of(ref: String) -> Node:
	var car: Node = null
	if ref.begins_with("T:"):
		for t in get_tree().get_nodes_in_group("traffic_cars"):
			if int(t.get("net_id")) == int(ref.substr(2)):
				car = t
				break
	elif ref != "":
		car = get_node_or_null(NodePath(ref))
	return car


func send_car_bullet(car: Node, pos: Vector3, dir: Vector3, wid: String, sniper: bool) -> void:
	var ref := _car_ref(car)
	if not _ready_to_send() or ref == "" or not pos.is_finite() or not dir.is_finite():
		return
	_car_bullet.rpc(next_event_id(), ref, pos, dir.limit_length(1.5), wid.left(24), sniper)


@rpc("any_peer", "call_remote", "reliable", 9)
func _car_bullet(ev: int, ref: String, pos: Vector3, dir: Vector3, wid: String, sniper: bool) -> void:
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	if not _ev_fresh(id, ev) or not pos.is_finite() or not dir.is_finite() or not _bucket_ok(_shot_bucket, id, 80.0, 50.0):
		return
	var dm := _car_dmg_of(ref)
	if dm != null and dm.has_method("net_bullet"):
		dm.call("net_bullet", pos, dir, wid.left(24), sniper)


func send_car_crash(car: Node, hp_loss: float, poss: PackedVector3Array, dir: Vector3, forces: PackedFloat32Array) -> void:
	var ref := _car_ref(car)
	if not _ready_to_send() or ref == "" or poss.size() != forces.size() or poss.size() > 8:
		return
	_car_crash.rpc(next_event_id(), ref, hp_loss, poss, dir, forces)


@rpc("any_peer", "call_remote", "reliable", 9)
func _car_crash(ev: int, ref: String, hp_loss: float, poss: PackedVector3Array, dir: Vector3, forces: PackedFloat32Array) -> void:
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	if not _ev_fresh(id, ev) or not is_finite(hp_loss) or not dir.is_finite() or poss.size() != forces.size() or poss.size() > 8:
		return
	var dm := _car_dmg_of(ref)
	if dm != null and dm.has_method("net_crash"):
		dm.call("net_crash", clampf(hp_loss, 0.0, 150.0), poss, dir, forces)


## ONLINE car-to-car hit decided on this device (CarDriving._online_hits): the speed change / yaw rate change / contact point of the OTHER
## player's car. Every device receives it, only the one that drives that car applies it (CarDriving.net_car_hit).
func send_car_pair_hit(car: Node, dv: Vector2, dw: float, p: Vector2, closing: float) -> void:
	var ref := _car_ref(car)
	if not _ready_to_send() or ref == "" or not dv.is_finite() or not p.is_finite() or not is_finite(dw) or not is_finite(closing):
		return
	_car_pair_hit.rpc(next_event_id(), ref, dv, dw, p, closing)


@rpc("any_peer", "call_remote", "reliable", 9)
func _car_pair_hit(ev: int, ref: String, dv: Vector2, dw: float, p: Vector2, closing: float) -> void:
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	if not _ev_fresh(id, ev) or not dv.is_finite() or not p.is_finite() or not is_finite(dw) or not is_finite(closing) or not _bucket_ok(_shot_bucket, id, 80.0, 50.0):
		return
	var car := _car_of(ref)
	if car != null and car.has_method("net_car_hit"):
		car.call("net_car_hit", dv.limit_length(40.0), clampf(dw, -12.0, 12.0), p, clampf(closing, 0.0, 60.0))


func send_car_repair(car: Node) -> void:
	var ref := _car_ref(car)
	if not _ready_to_send() or ref == "":
		return
	_car_repair.rpc(next_event_id(), ref)


@rpc("any_peer", "call_remote", "reliable", 9)
func _car_repair(ev: int, ref: String) -> void:
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	if not _ev_fresh(id, ev):
		return
	var dm := _car_dmg_of(ref)
	if dm != null and dm.has_method("net_repair"):
		dm.call("net_repair")


## helicopter gun round on a car: the shooter's device runs Car.blast_hit (thrown / flipped / driver dies); the others run the same on their copy
func send_car_blast(car: Node, pos: Vector3, shooter: int) -> void:
	var ref := _car_ref(car)
	if not _ready_to_send() or ref == "" or not pos.is_finite():
		return
	_car_blast.rpc(next_event_id(), ref, pos, shooter)


@rpc("any_peer", "call_remote", "reliable", 9)
func _car_blast(ev: int, ref: String, pos: Vector3, shooter: int) -> void:
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	if not _ev_fresh(id, ev) or not pos.is_finite() or not _bucket_ok(_shot_bucket, id, 80.0, 50.0):
		return
	var car := _car_of(ref)
	if car != null and car.has_method("blast_hit"):
		var dm := car.get_node_or_null("CarDamage")
		if dm != null and dm.has_method("net_origin_remote"):
			dm.call("net_origin_remote")
		car.call("blast_hit", pos, id)


# ───────────── تلف السيارات لمن يدخل متأخر ─────────────

## Host -> newcomer: every damaged car (HP, parts gone, flat tyres, broken windows). Applied as soon as the cars exist on his device.
func _cardmg_snapshot_data() -> Dictionary:
	var out: Dictionary = {}
	for car in get_tree().get_nodes_in_group("cars"):
		var dm := (car as Node).get_node_or_null("CarDamage")
		if dm == null or not dm.has_method("net_snapshot"):
			continue
		var snap: Array = dm.call("net_snapshot")
		if not snap.is_empty():
			out[String(car.get_path())] = snap
	return out


func send_cardmg_snapshot(id: int) -> void:
	var d := _cardmg_snapshot_data()
	if not d.is_empty():
		_cardmg_snapshot.rpc_id(id, d)


@rpc("authority", "call_remote", "reliable", 9)
func _cardmg_snapshot(d: Dictionary) -> void:
	_pending_cardmg = d.duplicate()
	_pending_cardmg_age = 0.0
	_flush_pending_cardmg(0.0)


func _flush_pending_cardmg(delta: float) -> void:
	if _pending_cardmg.is_empty():
		return
	_pending_cardmg_age += delta
	for ref in _pending_cardmg.keys():
		var dm := _car_dmg_of(String(ref))
		if dm != null and dm.has_method("net_apply_snapshot"):
			dm.call("net_apply_snapshot", _pending_cardmg[ref])
			_pending_cardmg.erase(ref)
	if _pending_cardmg_age > 30.0:
		_pending_cardmg.clear()
