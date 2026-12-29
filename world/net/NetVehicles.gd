extends "res://world/net/NetAvatars.gd"


const MotoPuppet = preload("res://vehicles/motorcycle/MotoPuppet.gd")

var _moto_puppets: Dictionary = {}   # peer id -> MotoPuppet
var _moto_sent := false


## الدراجة: صاحبها يرسل وضعها وحالة راكبها؛ الباقون يرون نسخة منها (MotoPuppet).
func _send_moto(force: bool) -> void:
	var ms := get_tree().get_first_node_in_group("moto_system")
	if ms != null and ms.get("bike") != null:
		var d: Array = ms.call("net_pack", force)
		if not d.is_empty():
			_moto_sent = true
			_moto_state.rpc(d)
		var hits: Array = ms.call("net_hits", force)
		if not hits.is_empty():
			_moto_hits.rpc(hits[0], hits[1], hits[2])
	elif _moto_sent:
		_moto_sent = false
		_moto_gone.rpc()


@rpc("any_peer", "call_remote", "unreliable_ordered", 10)
func _moto_state(d: Array) -> void:
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	var av: CharacterPlayer = _avatars.get(id)
	if av == null or not is_instance_valid(av) or not MotoPuppet.valid(d) or get_tree().current_scene == null:
		return
	var m: Node = _moto_puppets.get(id)
	if m != null and is_instance_valid(m) and (m.is_queued_for_deletion() or m.call("is_honda") != d[2]):
		_free_moto_puppet(id)
		m = null
	if m == null or not is_instance_valid(m):
		m = MotoPuppet.new()
		get_tree().current_scene.add_child(m)
		_moto_puppets[id] = m
		m.set("owner_peer", id)
	m.call("net_apply", d, av)


## صدمات ودم دراجة لاعب ثاني.
@rpc("any_peer", "call_remote", "reliable", 9)
func _moto_hits(serial: int, health: float, entries: Array) -> void:
	var id := multiplayer.get_remote_sender_id()
	if (multiplayer.is_server() and not _authed.has(id)) or entries.size() > 8:
		return
	var m: Variant = _moto_puppets.get(id)
	if m != null and is_instance_valid(m):
		m.call("apply_hits", serial, health, entries)


## رصاصتي أصابت دراجة لاعب ثاني: ترسل لصاحبها.
func send_moto_shot(to_peer: int, amount: float) -> void:
	if not in_room or multiplayer.multiplayer_peer == null or to_peer <= 0:
		return
	_moto_shot.rpc_id(to_peer, amount)


@rpc("any_peer", "call_remote", "reliable", 9)
func _moto_shot(amount: float) -> void:
	var id := multiplayer.get_remote_sender_id()
	if (multiplayer.is_server() and not _authed.has(id)) or not is_finite(amount) or amount <= 0.0:
		return
	if not _bucket_ok(_shot_bucket, id, 80.0, 50.0):
		return
	var ms := get_tree().get_first_node_in_group("moto_system")
	if ms != null:
		ms.call("net_shot", amount, id)


@rpc("any_peer", "call_remote", "reliable", 9)
func _moto_gone() -> void:
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	_free_moto_puppet(id)


func _free_moto_puppet(id: int) -> void:
	var m: Variant = _moto_puppets.get(id)
	_moto_puppets.erase(id)
	if m != null and is_instance_valid(m):
		(m as Node).queue_free()


## السيارات: صاحب السيارة (من يركبها) يرسل وضعها وعجلاتها وبابها وأنوارها وحركة جسمه؛ الباقون يرونها ويرون اللاعب يركب وينزل.
@rpc("any_peer", "call_remote", "unreliable_ordered", 2)
func _cars_state(list: Array) -> void:
	if false or list.size() > CAR_BATCH:
		return
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	for d in list:
		if not (d is Array) or (d as Array).size() < 11:
			continue
		var car := get_node_or_null(NodePath(String(d[0])))
		if car == null:
			get_tree().call_group("car_system", "net_want", String(d[0]))
		if car != null and car.has_method("net_apply") and _car_claim_ok(str(car.get_path()), id, int(d[7]) == CAR_STATE_IDLE, car, false):
			car.call("net_apply", id, d, _avatars.get(id))


## Section 2: who may move a car. Checked on EVERY device (the server relays the packets to the guests before its own handler runs).
##  - a car somebody else is driving right now (his packets are fresh): nobody else may move it
##  - a car somebody else parked (he is still in the room): only DRIVING it (not a "parked" packet that moves it) and only from next to it
##  - a car nobody holds, or whose holder left / stopped sending: free (so a late joiner still sees every car)
func _car_claim_ok(path: String, id: int, idle: bool, car: Node, place: bool) -> bool:
	var now := Time.get_ticks_msec()
	var c = _car_claim.get(path)
	if c != null and int(c[0]) != id:
		if _names.has(int(c[0])):
			if not bool(c[2]) and now - int(c[1]) < CAR_CLAIM_STALE_MS:
				return false   # he is driving it
			if idle and not place:
				return false   # a car that somebody parked is not moved by a "parked" packet of another player
		if not idle and not place:
			var av = _avatars.get(id)
			if av != null and is_instance_valid(av) and car is Node3D and (av as Node3D).global_position.distance_to((car as Node3D).global_position) > CAR_TAKEOVER_RANGE:
				return false   # starts driving a car from far away
	_car_claim[path] = [id, now, idle or place]
	return true


## شكل السيارة (تعديلات الكراج: ألوان، ارتفاع، نيون، ملصقات...): الحزمة السريعة _car_state ترسل توقيع الشكل فقط،
## ومن ما عنده هذا التوقيع يطلب التفاصيل من مرسل الحزمة (مرة وحدة، موثوق) فتظهر السيارة عنده بنفس شكلها.
func request_car_look(peer: int, path: String, sig: int) -> void:
	if not in_room or peer <= 0 or peer == multiplayer.get_unique_id():
		return
	_car_look_req.rpc_id(peer, path, sig)


@rpc("any_peer", "call_remote", "reliable", 9)
func _car_look_req(path: String, sig: int) -> void:
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	var car := get_node_or_null(NodePath(path))
	if car == null or not car.has_method("net_look_for"):
		return
	var data: Dictionary = car.call("net_look_for", sig)
	if data.is_empty():
		return
	_car_look_set.rpc_id(id, path, sig, data)


@rpc("any_peer", "call_remote", "reliable", 9)
func _car_look_set(path: String, sig: int, data: Dictionary) -> void:
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	var car := get_node_or_null(NodePath(path))
	if car != null and car.has_method("net_look_set"):
		car.call("net_look_set", sig, data)


## سيارة انطلبت (من الجوال) أو انوضعت: كل اللاعبين يشوفونها فوراً حتى لو ما ركبها أحد.
func send_car_place(car: Node3D) -> void:
	if not _ready_to_send() or car == null or not car.is_inside_tree():
		return
	_car_place.rpc(str(car.get_path()), car.global_transform)
	_late_ticks = maxi(_late_ticks, 8)   # + a few repeats through the normal car packets


@rpc("any_peer", "call_remote", "reliable", 9)
func _car_place(path: String, xf: Transform3D) -> void:
	if false:
		return
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	if not (xf.origin.is_finite() and xf.basis.determinant() > 0.01):
		return
	var car := get_node_or_null(NodePath(path))
	if car == null:
		get_tree().call_group("car_system", "net_want", path)   # the next heartbeat places it
	if car != null and car.has_method("net_place") and _car_claim_ok(str(car.get_path()), id, true, car, true):
		car.call("net_place", id, xf)


## the gunner of an armored truck (not the driver): his device sends the gun's pose
func send_gunner(car: Node3D, on: bool, y: float, p: float, m: int) -> void:
	if not _ready_to_send() or car == null or not car.is_inside_tree():
		return
	if on:
		_gunner_state.rpc(str(car.get_path()), y, p, m)
	else:
		_gunner_off.rpc(str(car.get_path()))


@rpc("any_peer", "call_remote", "unreliable_ordered")
func _gunner_state(path: String, y: float, p: float, m: int) -> void:
	_gunner_apply(path, true, y, p, m)


@rpc("any_peer", "call_remote", "reliable", 9)
func _gunner_off(path: String) -> void:
	_gunner_apply(path, false, 0.0, 0.0, 0)


func _gunner_apply(path: String, on: bool, y: float, p: float, m: int) -> void:
	if false:
		return
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	var car := get_node_or_null(NodePath(path))
	if car != null and car.has_method("net_gunner"):
		car.call("net_gunner", id, on, y, p, m, _avatars.get(id))


## a passenger (any seat but the driver's): his device sends the seat he sits in (heartbeat) / that he left
func send_passenger(car: Node3D, seat: int, on: bool, extra: Array = []) -> void:
	if not _ready_to_send() or car == null or not car.is_inside_tree():
		return
	if on:
		_pass_state.rpc(str(car.get_path()), seat, extra)
	else:
		_pass_off.rpc(str(car.get_path()))


@rpc("any_peer", "call_remote", "unreliable_ordered")
func _pass_state(path: String, seat: int, extra: Array = []) -> void:
	_pass_apply(path, seat, true, extra)


@rpc("any_peer", "call_remote", "reliable", 9)
func _pass_off(path: String) -> void:
	_pass_apply(path, -1, false)


func _pass_apply(path: String, seat: int, on: bool, extra: Array = []) -> void:
	if false:
		return
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	var car := get_node_or_null(NodePath(path))
	if car != null and car.has_method("net_passenger"):
		car.call("net_passenger", id, seat, on, _avatars.get(id), extra)


func _send_cars(force: bool) -> void:
	if false:
		return
	var list: Array = []
	# the car list is rebuilt once a second (and on every heartbeat), not 20 times a second
	var now := Time.get_ticks_msec()
	if force or now - _cars_cache_ms > 1000:
		_cars_cache_ms = now
		_cars_cache = []
		for c in get_tree().get_nodes_in_group("cars"):
			if c.has_method("net_pack"):
				_cars_cache.append(c)
	for c in _cars_cache:
		if not is_instance_valid(c):
			continue
		var d: Array = c.call("net_pack", force)
		if not d.is_empty():
			list.append(d)
			if list.size() == CAR_BATCH:
				_cars_state.rpc(list)
				list = []
	if not list.is_empty():
		_cars_state.rpc(list)


## الهليكوبتر: جهاز من يقودها يرسل وضعها وسرعة الدوار؛ الباقون يرون نسخة منها ويرون اللاعب داخلها (جسمه يختفي ويتبع الطائرة).
@rpc("any_peer", "call_remote", "unreliable_ordered", 5)
func _heli_state(d: Array) -> void:
	if false:
		return
	var id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(id):
		return
	if d.size() < 5:
		return
	var h: HelicopterVehicle = _heli_puppets.get(id)
	if h == null or not is_instance_valid(h):
		h = _make_heli_puppet(id)
		if h == null:
			return
	h.net_apply(d)


func _send_heli(force: bool) -> void:
	for h in get_tree().get_nodes_in_group("helicopters"):
		if h.has_method("net_pack"):
			var d: Array = h.call("net_pack", force)
			if not d.is_empty():
				_heli_state.rpc(d)


func _make_heli_puppet(id: int) -> HelicopterVehicle:
	var ps := ResourceTrace.load_res("res://vehicles/helicopter/Helicopter.tscn") as PackedScene
	if ps == null or get_tree().current_scene == null:
		return null
	var h := ps.instantiate() as HelicopterVehicle
	if h == null:
		return null
	h.net_puppet = true
	h.name = "NetHeli_%d" % id
	get_tree().current_scene.add_child(h)
	_heli_puppets[id] = h
	return h


## While a remote player sits in his helicopter his own body is hidden and follows the helicopter (so his name tag flies with it).
func _heli_pos_for(id: int, pos: Vector3) -> Vector3:
	var h: HelicopterVehicle = _heli_puppets.get(id)
	if h != null and is_instance_valid(h) and h.net_piloted and h.net_age < 3.0:
		return h.global_position + Vector3.UP * 1.5
	return pos


func _update_heli_puppets() -> void:
	for id in _heli_puppets.keys():
		var h: HelicopterVehicle = _heli_puppets[id]
		if not is_instance_valid(h):
			_heli_puppets.erase(id)
			continue
		var av: CharacterPlayer = _avatars.get(id)
		if av == null or not is_instance_valid(av):
			continue
		if h.net_piloted and h.net_age < 3.0 and not h.exploded:
			av.set_meta("in_heli", true)
			av.set_meta("tp", h.global_position + Vector3.UP * 1.5)
			h.seat_puppet(av)   # he sits visibly in the cockpit (the helicopter places his body every frame)
		elif av.has_meta("in_heli"):
			av.remove_meta("in_heli")
			h.unseat_puppet(av)
