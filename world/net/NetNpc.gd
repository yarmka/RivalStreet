extends "res://world/net/NetSfx.gd"


func is_online() -> bool:
	return in_room and multiplayer.multiplayer_peer != null and multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED


func is_host_online() -> bool:
	return is_online() and is_host


func has_peers() -> bool:
	return is_online() and not _authed.is_empty()


## Remote players a car may hit (not dead, not already down, not inside a car). [peer id, position]
func car_victims() -> Array:
	var out: Array = []
	for id in _avatars:
		var a = _avatars[id]
		if is_instance_valid(a) and not a.puppet_dead and a.puppet_fall_state == FALL_NONE and not a.has_meta("car_clip"):
			out.append([int(id), (a as Node3D).global_position])
	return out


## World positions of the other players (host-side: where citizens / traffic must not appear, whose surroundings stay alive).
func remote_positions() -> Array:
	var out: Array = []
	for id in _avatars:
		var a = _avatars[id]
		if is_instance_valid(a):
			out.append((a as Node3D).global_position)
	return out


func _to_authed(c: Callable) -> void:
	for pid in _authed:
		c.call(pid)


func _npc_mgr() -> Node:
	return get_tree().get_first_node_in_group("npc_manager")


func host_send_npc_roster(list: Array) -> void:
	for pid in _authed:
		_npc_roster.rpc_id(pid, list)


## Host send rate for the batches (citizens / traffic): 20 Hz up to 2 guests, 15 Hz up to 5, else 10 Hz.
func net_interval() -> float:
	var n := _authed.size()
	return 0.05 if n <= 2 else (1.0 / 15.0 if n <= 5 else 0.1)


func host_send_npc_snap(ts: float, d: PackedFloat32Array) -> void:
	for pid in _authed:
		_npc_snap.rpc_id(pid, ts, d)


func host_send_traffic(ts: float, d: PackedFloat32Array) -> void:
	for pid in _authed:
		_traffic_snap.rpc_id(pid, ts, d)


@rpc("authority", "call_remote", "reliable", 9)
func _npc_roster(list: Array) -> void:
	var m := _npc_mgr()
	if m != null:
		m.call("net_roster", list)


@rpc("authority", "call_remote", "unreliable_ordered", 3)
func _npc_snap(ts: float, d: PackedFloat32Array) -> void:
	var m := _npc_mgr()
	if m != null:
		m.call("net_snaps", ts, d)


@rpc("authority", "call_remote", "unreliable_ordered", 4)
func _traffic_snap(ts: float, d: PackedFloat32Array) -> void:
	var t := get_tree().get_first_node_in_group("traffic_manager")
	if t != null:
		t.call("net_snaps", ts, d)


## GUEST -> host: "my bullet hit this citizen". The host checks it and applies it ONCE.
func client_npc_hit(net_id: int, zone: String, dmg: float, dir: Vector3, pos: Vector3) -> void:
	if not is_online() or is_host or net_id <= 0:
		return
	_npc_hit.rpc_id(1, net_id, zone, dmg, dir, pos)


@rpc("any_peer", "call_remote", "reliable", 9)
func _npc_hit(net_id: int, zone: String, dmg: float, dir: Vector3, pos: Vector3) -> void:
	if not multiplayer.is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	if not _authed.has(id):
		return
	var now := Time.get_ticks_msec()
	var r: Array = _hit_rate.get(id, [now, 0])
	if now - int(r[0]) > 1000:
		r = [now, 0]
	r[1] = int(r[1]) + 1
	_hit_rate[id] = r
	if int(r[1]) > NPC_HIT_RATE or dmg <= 0.0 or dmg > NPC_HIT_MAX_DMG or not is_finite(dmg):
		return
	if dmg > NPC_HEAVY_DMG and not _rl_ok("npcheavy", id, 3.0, 12.0):
		return   # section 2: heavy hits (explosion / car / sniper) are limited separately: a modified client can not wipe the citizens with 40 x 1000 per second
	var m := _npc_mgr()
	if m == null:
		return
	var a = m.call("find_net", net_id)
	if a == null or a.is_dead():
		return
	var av = _avatars.get(id)
	if av != null and is_instance_valid(av) and (av as Node3D).global_position.distance_to(a.global_position) > NPC_HIT_RANGE:
		return
	a.set("credit_peer", id)                              # the shooter gets the kill reward
	a.apply_hit(zone, dmg, dir.limit_length(1.0), pos)   # -> host_npc_hurt() tells everybody


## HOST -> guests: the citizen was hurt / died (exact place and push, so the fall looks the same everywhere).
func host_npc_hurt(a: Node, zone: String, dir: Vector3, pos: Vector3, died: bool, push: Vector3, vel: Vector3) -> void:
	if not has_peers():
		return
	for pid in _authed:
		_npc_hurt.rpc_id(pid, int(a.get("net_id")), zone, dir, pos, died, (a as Node3D).global_position, (a as Node3D).rotation.y, push, vel)


@rpc("authority", "call_remote", "reliable", 9)
func _npc_hurt(net_id: int, zone: String, dir: Vector3, pos: Vector3, died: bool, at: Vector3, yaw: float, push: Vector3, vel: Vector3) -> void:
	var m := _npc_mgr()
	if m != null:
		m.call("net_hurt", net_id, zone, dir, pos, died, at, yaw, push, vel)


## HOST / offline: a citizen (or the NPC driver of a traffic car) was killed by `peer`: that player gets NPC_KILL_REWARD.
func pay_npc_kill(peer: int, head: bool = false) -> void:
	if peer <= 0:
		return
	if not is_online() or peer == multiplayer.get_unique_id():
		Wallet.add(Wallet.NPC_HEADSHOT_REWARD if head else Wallet.NPC_KILL_REWARD, "npc")
	elif _authed.has(peer):
		_npc_reward.rpc_id(peer, head)


@rpc("authority", "call_remote", "reliable", 9)
func _npc_reward(head: bool = false) -> void:
	Wallet.add(Wallet.NPC_HEADSHOT_REWARD if head else Wallet.NPC_KILL_REWARD, "npc")


## GUEST driver -> host: "my car hit this citizen". The host checks it and applies it ONCE (citizens belong to the host).
func client_npc_car(net_id: int, vel: Vector3, mass: float, car_pos: Vector3) -> void:
	if not is_online() or is_host or net_id <= 0:
		return
	_npc_carhit.rpc_id(1, net_id, vel, mass, car_pos)


@rpc("any_peer", "call_remote", "reliable", 9)
func _npc_carhit(net_id: int, vel: Vector3, mass: float, car_pos: Vector3) -> void:
	if not multiplayer.is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	if not _authed.has(id):
		return
	if not (is_finite(mass) and is_finite(vel.x) and is_finite(vel.y) and is_finite(vel.z) and is_finite(car_pos.x) and is_finite(car_pos.z)):
		return
	if vel.length() > 70.0 or mass < 400.0 or mass > 6000.0:
		return
	var now := Time.get_ticks_msec()
	if now - int(_carhit_rate.get(id, -10000)) < 150:
		return
	_carhit_rate[id] = now
	var m := _npc_mgr()
	if m == null:
		return
	var a = m.call("find_net", net_id)
	if a == null or a.is_dead() or a.is_down():
		return
	var av = _avatars.get(id)
	if av == null or not is_instance_valid(av) or (av as Node3D).global_position.distance_to(car_pos) > CAR_HIT_RANGE:
		return       # the sender must really be near the car and the citizen near the car
	if a.global_position.distance_to(car_pos) > CAR_HIT_RANGE:
		return
	a.set("credit_peer", id)
	a.car_hit(vel, mass, car_pos)        # -> host_npc_car() tells everybody


## HOST -> guests: knocked down (0) / killed (1) / stands up (2). Same place, same push: the same fall everywhere.
func host_npc_car(a: Node, kind: int, at: Vector3, yaw: float, dir: Vector3, push: Vector3, launch: Vector3) -> void:
	if not has_peers():
		return
	for pid in _authed:
		_npc_car.rpc_id(pid, int(a.get("net_id")), kind, at, yaw, dir, push, launch)


@rpc("authority", "call_remote", "reliable", 9)
func _npc_car(net_id: int, kind: int, at: Vector3, yaw: float, dir: Vector3, push: Vector3, launch: Vector3) -> void:
	var m := _npc_mgr()
	if m != null:
		m.call("net_car", net_id, kind, at, yaw, dir, push, launch)


## A shot / blast hit the puppet copy of peer's helicopter: only the owner applies the damage (hull, pilot, explosion).
func send_heli_damage(peer: int, amount: float, cabin: bool) -> void:
	if not in_room or multiplayer.multiplayer_peer == null or not (peer in multiplayer.get_peers()):
		return
	_heli_dmg.rpc_id(peer, amount, cabin)


@rpc("any_peer", "call_remote", "reliable", 8)
func _heli_dmg(amount: float, cabin: bool) -> void:
	if multiplayer.is_server() and not _authed.has(multiplayer.get_remote_sender_id()):
		return
	if amount <= 0.0 or amount > 10000.0:
		return
	for h in get_tree().get_nodes_in_group("helicopters"):
		if h is HelicopterVehicle:
			(h as HelicopterVehicle).heli_damage(amount, cabin)
