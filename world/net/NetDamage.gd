extends "res://world/net/NetEvents.gd"


# ───────────── تغييرات العالم (كل شيء يصل للكل) ─────────────

## ضرر على عنصر في العالم (بلوك / صندوق): نفس الضرر يُطبَّق عند كل اللاعبين فيختفي العنصر عند الجميع.
func send_world_damage(node: Node, amount: float) -> void:
	if not in_room or multiplayer.multiplayer_peer == null or node == null:
		return
	if node.is_in_group("built_piece"):
		return   # built pieces have their own sync (send_build_hp): node paths differ between devices
	var sc := get_tree().current_scene
	if sc == null or not sc.is_ancestor_of(node):
		return
	var path := String(sc.get_path_to(node))
	_dmg_acc[path] = float(_dmg_acc.get(path, 0.0)) + amount
	if not multiplayer.get_peers().is_empty():
		_wdmg.rpc(path, amount)


@rpc("any_peer", "call_remote", "reliable", 9)
func _wdmg(path: String, amount: float) -> void:
	if multiplayer.is_server() and not _authed.has(multiplayer.get_remote_sender_id()):
		return
	var sender := multiplayer.get_remote_sender_id()
	if not is_finite(amount) or amount <= 0.0 or amount > 200.0 or not _rl_ok("wdmg", sender, 60.0, 80.0):
		return
	if sender != 1 and not _dmg_points_ok(sender, amount):
		return
	_dmg_acc[path] = float(_dmg_acc.get(path, 0.0)) + amount
	_apply_damage(path, amount)


## Damage-points budget per peer (a modified client cannot wipe the world with 200-point hits at 60/s).
const DMG_POINTS_PER_SEC := 500.0
const DMG_POINTS_BURST := 1500.0


func _dmg_points_ok(id: int, amount: float) -> bool:
	if not _rl_stores.has("wdmg_pts"):
		_rl_stores["wdmg_pts"] = {}
	var store: Dictionary = _rl_stores["wdmg_pts"]
	var now := Time.get_ticks_msec()
	var e: Array = store.get(id, [DMG_POINTS_BURST, now])
	var pts: float = minf(DMG_POINTS_BURST, float(e[0]) + float(now - int(e[1])) * 0.001 * DMG_POINTS_PER_SEC)
	if pts < amount:
		store[id] = [pts, now]
		return false
	store[id] = [pts - amount, now]
	return true


func _apply_damage(path: String, amount: float) -> bool:
	var sc := get_tree().current_scene
	var n := sc.get_node_or_null(NodePath(path)) if sc != null else null
	if n != null and n.has_method("take_damage"):
		n.call("take_damage", amount)
		return true
	return false


## لاعب دخل متأخراً: يستلم كل ما تهدّم قبل دخوله ويطبّقه أول ما يجهز الماب.
@rpc("authority", "call_remote", "reliable", 9)
func _sync_damage(acc: Dictionary) -> void:
	_pending_dmg = acc.duplicate()
	_pending_age = 0.0
	_dmg_acc = acc.duplicate()


func _flush_pending(delta: float) -> void:
	_pending_age += delta
	for path in _pending_dmg.keys():
		if _apply_damage(String(path), float(_pending_dmg[path])):
			_pending_dmg.erase(path)
	if _pending_age > 30.0:
		_pending_dmg.clear()


## يستدعيه DayNightCycle / WeatherController بعد أي تغيير (وقت، طقس، رياح ...).
func world_changed() -> void:
	if _applying or not in_room or multiplayer.multiplayer_peer == null or multiplayer.get_peers().is_empty():
		return
	_world_set.rpc(_world_state())


func _world_state() -> Dictionary:
	var d: Dictionary = {}
	var dn := get_tree().get_first_node_in_group("day_night")
	if dn != null:
		d["h"] = float(dn.get("hours"))
		d["run"] = bool(dn.get("running"))
		d["spd"] = float(dn.call("speed_multiplier"))
		d["moon"] = float(dn.get("moon_age"))
	var wc := get_tree().get_first_node_in_group("weather_controller")
	if wc != null:
		d["cond"] = String(wc.get("condition"))
		d["int"] = float(wc.get("intensity"))
		d["wind"] = float(wc.get("_wind_override"))
	return d


@rpc("any_peer", "reliable")
func _world_set(d: Dictionary) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and not _authed.has(sender):
		return
	var from_admin_guest := false
	if sender != 1:
		# section 2: time / weather are changed only by the host or an admin. A guest device can not know who is an admin,
		# so guests accept this only from the host; the host checks the admin list and then re-sends the result to everybody.
		if not multiplayer.is_server():
			return
		var adm := get_tree().get_first_node_in_group("admin_state")
		if adm == null or not bool(adm.call("is_admin", sender)):
			return
		if not _rl_ok("world", sender, 4.0, 8.0):
			return   # a guest cannot flip the time / weather for everybody dozens of times a second
		from_admin_guest = true
	_applying = true
	var dn := get_tree().get_first_node_in_group("day_night")
	if dn != null and d.has("h"):
		dn.call("set_speed", float(d["spd"]))
		dn.call("set_running", bool(d["run"]))
		if absf(float(dn.get("moon_age")) - float(d["moon"])) > 0.01:
			dn.call("set_moon_age", float(d["moon"]))
		dn.call("set_time", float(d["h"]))
	var wc := get_tree().get_first_node_in_group("weather_controller")
	if wc != null and d.has("cond"):
		if String(wc.get("condition")) != String(d["cond"]):
			wc.call("set_condition", String(d["cond"]))
		wc.call("set_intensity", float(d["int"]))
		wc.call("set_wind", float(d["wind"]))
	_applying = false
	if from_admin_guest and not multiplayer.get_peers().is_empty():
		_world_set.rpc(_world_state())   # the host's copy goes to everybody (the guests ignore the admin's own message)
