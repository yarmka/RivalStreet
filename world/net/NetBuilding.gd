extends "res://world/net/NetDamage.gd"


## تصحيح انحراف الساعة بين الأجهزة (الخادم يرسلها كل 10 ثوانٍ).
@rpc("authority", "unreliable")
func _time_sync(h: float) -> void:
	var dn := get_tree().get_first_node_in_group("day_night")
	if dn == null:
		return
	var diff := absf(wrapf(float(dn.get("hours")) - h, -12.0, 12.0))
	if diff > 0.02:
		dn.set("hours", fposmod(h, 24.0))


func _build_on() -> bool:
	return in_room and multiplayer.multiplayer_peer != null


func _build_has_peers() -> bool:
	return multiplayer.multiplayer_peer != null and not multiplayer.get_peers().is_empty()


func _build_rec(piece: Node3D) -> Dictionary:
	var b := piece.global_basis
	return {
		"c": String(piece.get_meta("cat", "")),
		"m": String(piece.get_meta("mat", "")),
		"p": piece.global_position,
		"r": atan2(-b.x.z, b.x.x),
		"h": float(piece.get("hp")),
		"$": int(piece.get_meta("price", 0)),
	}


## قطعة جديدة بُنيت عندي (BuildPlacer.confirm).
func send_build_place(piece: Node3D) -> void:
	if not _build_on() or piece == null or not is_instance_valid(piece):
		return
	_build_seq += 1
	var bid := "%d_%d" % [multiplayer.get_unique_id(), _build_seq]
	piece.set_meta("bid", bid)
	_build_nodes[bid] = piece
	var rec := _build_rec(piece)
	_build_db[bid] = rec
	if _build_has_peers():
		_b_place.rpc(bid, rec)


## صحة قطعة تغيّرت عندي (BuildPiece._hurt). hp <= 0 = انكسرت عند الجميع.
func send_build_hp(piece: Node3D) -> void:
	if not _build_on() or piece == null:
		return
	var bid := String(piece.get_meta("bid", ""))
	if bid.is_empty():
		return
	var hp := float(piece.get("hp"))
	if hp <= 0.0:
		_build_db.erase(bid)
		_build_nodes.erase(bid)
	elif _build_db.has(bid):
		_build_db[bid]["h"] = hp
	if _build_has_peers():
		_b_hp.rpc(bid, hp)


## هدمت قطعة (BuildManager.apply).
func send_build_remove(piece: Node3D) -> void:
	if not _build_on() or piece == null:
		return
	var bid := String(piece.get_meta("bid", ""))
	if bid.is_empty():
		return
	_build_db.erase(bid)
	_build_nodes.erase(bid)
	if _build_has_peers():
		_b_remove.rpc(bid)


## رقّيت قطعة لخامة أقوى (BuildManager.apply).
func send_build_mat(piece: Node3D) -> void:
	if not _build_on() or piece == null:
		return
	var bid := String(piece.get_meta("bid", ""))
	if bid.is_empty():
		return
	var mat := String(piece.get_meta("mat", ""))
	var price := int(piece.get_meta("price", 0))
	if _build_db.has(bid):
		_build_db[bid]["m"] = mat
		_build_db[bid]["h"] = float(piece.get("hp"))
		_build_db[bid]["$"] = price
	if _build_has_peers():
		_b_mat.rpc(bid, mat, price)


## Section 7 (host only): a piece that was loaded from the host's saved world gets its network id, so a guest who joins receives it
## (and the guests who are already inside get it at once).
func register_build_piece(piece: Node3D) -> void:
	if not is_host or not _build_on() or piece == null or not is_instance_valid(piece):
		return
	var old := String(piece.get_meta("bid", ""))
	if not old.is_empty() and _build_nodes.get(old) == piece:
		return   # already registered
	if _build_db.size() >= BUILD_MAX_PIECES:
		return
	_build_seq += 1
	var bid := "%d_%d" % [multiplayer.get_unique_id(), _build_seq]
	piece.set_meta("bid", bid)
	_build_nodes[bid] = piece
	var rec := _build_rec(piece)
	_build_db[bid] = rec
	if _build_has_peers():
		_b_place.rpc(bid, rec)


## Host: something in the world changed because of a guest: the save file of the host's world must know.
func _host_save_dirty() -> void:
	if is_host:
		get_tree().call_group("build_save", "mark_dirty")


func _build_sender_ok() -> bool:
	return not multiplayer.is_server() or _authed.has(multiplayer.get_remote_sender_id())


## The bid of a piece is "<owner peer>_<counter>": the owner is known on every device, and the relay keeps the sender id.
func _build_owner_of(bid: String) -> int:
	return int(bid.get_slice("_", 0))


func _build_count_of(owner: int) -> int:
	var n := 0
	for k in _build_db:
		if _build_owner_of(String(k)) == owner:
			n += 1
	return n


## Who may demolish a piece: its owner, the host (authority), or anybody when the owner already left the room.
func _build_may_edit(bid: String, sender: int) -> bool:
	if sender == 1:
		return true
	var owner := _build_owner_of(bid)
	return owner == sender or (owner != 1 and not _names.has(owner))


## A hit on a piece must come from a shooter who is not on the other side of the map.
func _build_near(bid: String, sender: int) -> bool:
	var av = _avatars.get(sender)
	var p = _build_db.get(bid, {}).get("p", null)
	if av == null or not is_instance_valid(av) or not (p is Vector3):
		return true   # (his body is not drawn yet here: nothing to compare with)
	return (av as Node3D).global_position.distance_to(p) <= HIT_MAX_DIST


## The most hp one message may take from a piece (one capped hit x the material's multiplier).
func _build_hit_cap(bid: String) -> float:
	var mul := 4.0
	var n: Node = _build_nodes.get(bid)
	if n != null and is_instance_valid(n) and n.has_method("net_set_hp"):
		mul = maxf(float(n.get("bullet_mul")), float(n.get("blast_mul")))
	return BUILD_HIT_CAP * maxf(mul, 1.0) * 1.05


@rpc("any_peer", "call_remote", "reliable", 9)
func _b_place(bid: String, rec: Dictionary) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if not _build_sender_ok() or not _rl_ok("bplace", sender, 10.0, 20.0):
		return
	if sender != 1:
		if _build_owner_of(bid) != sender:
			return   # a piece id must carry the builder's own peer number
		if _build_count_of(sender) >= BUILD_MAX_PER_PEER:
			return   # one guest can not fill the shared limit and block everybody else
	_build_receive(bid, rec)


## Host: the built world goes to a late joiner in batches (a 1500-piece message on the reliable channel stalled every other event behind it).
func _send_build_snapshot(id: int) -> void:
	var keys: Array = _build_db.keys()
	var i := 0
	while i < keys.size():
		if multiplayer.multiplayer_peer == null or not _authed.has(id):
			return
		var part := {}
		for k in keys.slice(i, i + BUILD_SNAP_BATCH):
			if _build_db.has(k):   # (a piece that was demolished meanwhile is skipped)
				part[k] = _build_db[k]
		if not part.is_empty():
			_b_snapshot.rpc_id(id, part)
		i += BUILD_SNAP_BATCH
		if i < keys.size():
			await get_tree().create_timer(BUILD_SNAP_GAP).timeout


## الخادم يرسل كل ما بُني قبل دخولك.
@rpc("authority", "call_remote", "reliable", 9)
func _b_snapshot(db: Dictionary) -> void:
	for bid in db:
		if db[bid] is Dictionary:
			_build_receive(String(bid), db[bid])


func _build_receive(bid: String, rec: Dictionary) -> void:
	if bid.is_empty() or bid.length() > 24 or _build_db.has(bid):
		return
	if _build_db.size() >= BUILD_MAX_PIECES:
		return
	var cat := String(rec.get("c", ""))
	var mat := String(rec.get("m", ""))
	var pos = rec.get("p", null)
	if not BuildPieces.is_valid(cat, mat) or not (pos is Vector3) or not (pos as Vector3).is_finite() or not is_finite(float(rec.get("r", 0.0))):
		return
	var pv: Vector3 = pos
	if absf(pv.x) > MAX_COORD or absf(pv.z) > MAX_COORD or absf(pv.y) > 1000.0:
		return   # a position outside the world is garbage / cheating
	var price := clampi(int(rec.get("$", 0)), 0, BuildPieces.price(cat, mat))   # the demolish refund comes from this number: never more than the real price
	_build_db[bid] = {"c": cat, "m": mat, "p": pos, "r": float(rec.get("r", 0.0)), "h": float(rec.get("h", 0.0)), "$": price}
	_pending_build[bid] = true
	_flush_pending_net(0.0)


func _build_spawn_now(bid: String) -> void:
	var rec: Dictionary = _build_db.get(bid, {})
	if rec.is_empty():
		return
	var sc := get_tree().current_scene
	var holder := sc.get_node_or_null("BuiltPieces") if sc != null else null
	if holder == null and sc != null:
		holder = Node3D.new()
		holder.name = "BuiltPieces"
		sc.add_child(holder)
	var piece := BuildPieces.spawn(String(rec["c"]), String(rec["m"]), rec["p"], float(rec["r"]), float(rec["h"]), int(rec["$"]), holder)
	if piece == null:
		_build_db.erase(bid)
		return
	piece.set_meta("bid", bid)
	_build_nodes[bid] = piece
	_host_save_dirty()


@rpc("any_peer", "call_remote", "reliable", 9)
func _b_hp(bid: String, hp: float) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if not _build_sender_ok() or not is_finite(hp) or not _rl_ok("bhp", sender, 60.0, 120.0):
		return
	if sender != 1:
		if not _build_db.has(bid) or not _build_near(bid, sender):
			return
		# a message can not take more hp than one real hit could: hp = 0 does NOT demolish a steel tower in one message
		hp = maxf(hp, float(_build_db[bid].get("h", 0.0)) - _build_hit_cap(bid))
	if _build_db.has(bid):
		if hp <= 0.0:
			_build_db.erase(bid)
		else:
			_build_db[bid]["h"] = minf(float(_build_db[bid]["h"]), hp)
	if hp <= 0.0:
		_pending_build.erase(bid)
	var n: Node = _build_nodes.get(bid)
	if n != null and is_instance_valid(n) and n.has_method("net_set_hp"):
		n.call("net_set_hp", hp)
	if hp <= 0.0:
		_build_nodes.erase(bid)
	_host_save_dirty()


@rpc("any_peer", "call_remote", "reliable", 9)
func _b_remove(bid: String) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if not _build_sender_ok() or not _rl_ok("bremove", sender, 15.0, 30.0):
		return
	if not _build_may_edit(bid, sender):
		if multiplayer.is_server() and _build_db.has(bid):
			_b_snapshot.rpc_id(sender, {bid: _build_db[bid]})   # his own demolish is undone: the piece comes back for him
		return
	_build_db.erase(bid)
	_pending_build.erase(bid)
	var n: Node = _build_nodes.get(bid)
	_build_nodes.erase(bid)
	if n != null and is_instance_valid(n):
		n.remove_from_group("built_piece")
		n.queue_free()
	_host_save_dirty()


@rpc("any_peer", "call_remote", "reliable", 9)
func _b_mat(bid: String, mat: String, price: int) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if not _build_sender_ok() or not _rl_ok("bmat", sender, 10.0, 20.0):
		return
	var rec: Dictionary = _build_db.get(bid, {})
	if rec.is_empty() or not BuildPieces.is_valid(String(rec["c"]), mat):
		return
	if sender != 1 and BuildPieces.next_material(String(rec["m"])) != mat:
		return   # only the next step of the upgrade chain (no downgrade that resets the health)
	price = BuildPieces.price(String(rec["c"]), mat)   # (the price in the message is not trusted: the refund is paid from it)
	rec["m"] = mat
	rec["$"] = price
	var n: Node = _build_nodes.get(bid)
	if n != null and is_instance_valid(n):
		BuildPieces.set_material(n, mat)
		n.set_meta("price", price)
		rec["h"] = float(n.get("hp"))
	_host_save_dirty()
