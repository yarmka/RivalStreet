extends "res://vehicles/car/CarDriving.gd"


func has_gunner() -> bool:
	return gunner_local or _gunner_peer != 0


func _near_gunner_door(p: CharacterPlayer) -> bool:
	var l := to_local(p.global_position)
	return car_id in ARMORED_IDS and absf(l.y) < 2.0 and Vector2(l.x + handle_pos.x + 0.5, l.z - handle_pos.z).length() < 1.2


func _gunner_free(p: CharacterPlayer) -> bool:
	return state == S.IDLE and not _busy and not _running and _cin == 0 and visible and not has_gunner() and not _burnt and not _blast_fly and _wrecked_t <= 0.0 and not p.car_busy and not p.is_dead() and _near_gunner_door(p)


func _gunner_enter(p: CharacterPlayer) -> void:
	if p.is_dead() or p.is_down():
		return
	gunner_local = true
	_gunner_reset = true
	_set_prompt(false)
	p.car_begin()
	_pilot_phys(p, true)
	p.visual_root.visible = false
	var t := _tc()
	if t != null:
		t.car_gunner = true
		_ui(true, false)
		t.refresh_car_buttons()


func gunner_leave() -> void:
	if not gunner_local:
		return
	gunner_local = false
	if _turret != null:
		_turret.call("stow")
		_turret.call("set_view_hidden", false)
	var t := _tc()
	if t != null:
		t.car_gunner = false
		t.release_all()
		_ui(false, false)
		t.refresh_car_buttons()
	var lan := get_tree().get_first_node_in_group("lan_net")
	if lan != null:
		lan.call("send_gunner", self, false, 0.0, 0.0, 0)
	var p := _player()
	if p == null:
		return
	p.visual_root.visible = true
	_pilot_phys(p, false)
	var f := global_transform.basis.z
	p.car_end(to_global(Vector3(-(handle_pos.x + 1.0), 0.0, handle_pos.z)), atan2(f.x, f.z))
	_cin_end(p, true)


func net_gunner(sender: int, on: bool, y: float, pt: float, m: int, av: CharacterPlayer) -> void:
	if _turret == null or not is_finite(y) or not is_finite(pt):
		return
	if not on:
		if sender == _gunner_peer:
			_drop_remote_gunner()
		return
	if gunner_local:
		if sender > multiplayer.get_unique_id():
			return   # two players took the seat at once: the lower id keeps it
		gunner_leave()
	if _gunner_peer != 0 and _gunner_peer != sender:
		return
	_gunner_peer = sender
	_gunner_av = av
	_gunner_age = 0.0
	_turret.call("net_set", y, pt, m)


func _drop_remote_gunner() -> void:
	_gunner_peer = 0
	if _gunner_av != null and is_instance_valid(_gunner_av):
		_gunner_av.visual_root.visible = true
		if _gunner_av.has_meta("car_clip"):
			_gunner_av.remove_meta("car_clip")
	_gunner_av = null
	if _turret != null:
		_turret.call("net_set", 0.0, 0.0, 0)


func _gunner_tick(delta: float) -> void:
	if _gunner_peer != 0:
		_gunner_age += delta
		if _gunner_age > 1.5:
			_drop_remote_gunner()
		elif _gunner_av != null and is_instance_valid(_gunner_av):
			_gunner_av.set_meta("car_clip", "gunner")
			_gunner_av.visual_root.visible = false
			_gunner_av.global_position = to_global(Vector3(-seat_hips.x, 0.0, seat_hips.z))
	if state == S.SEATED and _drive:   # the driver loses the gun button while a gunner sits beside him
		var td := _tc()
		if td != null and td.car_aim_ok != (car_id in ARMORED_IDS and _gunner_peer == 0):
			td.car_aim_ok = car_id in ARMORED_IDS and _gunner_peer == 0
			td.release_all()
			td.refresh_car_buttons()
	if not gunner_local:
		return
	var p := _player()
	if p == null or p.is_dead() or _burnt or _blast_fly or _wrecked_t > 0.0 or not visible:
		gunner_leave()
		return
	p.visual_root.visible = false
	p.global_position = global_position
	_gun_camera(p, _gunner_reset, delta)
	_gunner_reset = false
	var t := _tc()
	if t != null:
		if _dmg != null and is_instance_valid(_dmg):
			t.set_car_health(_dmg.hp, _dmg.max_hp)
	_gunner_send -= delta
	var lan := get_tree().get_first_node_in_group("lan_net")
	if _gunner_send <= 0.0 and lan != null and _turret != null:
		_gunner_send = 0.05
		var st: Array = _turret.call("net_state")
		lan.call("send_gunner", self, true, st[0], st[1], st[2])


func _gun_camera(p: CharacterPlayer, reset: bool, delta: float) -> void:
	var f := global_transform.basis.z
	var hd := atan2(-f.x, -f.z)
	if not reset:
		p._camera_yaw = wrapf(p._camera_yaw + angle_difference(_tg_prev_hd, hd), -PI, PI)
	_tg_prev_hd = hd
	_turret.call("set_view_hidden", true)
	p.drive_camera_rig({"anchor": _turret.call("view_anchor", hd if reset else p._camera_yaw), "heading": hd, "vel_yaw": hd, "speed": 0.0, "slide": 0.0,
		"arm": 0.0, "pitch": 0.0, "fov": 82.0, "fp": true, "exclude": collision_rid, "reset": reset, "keep_look": true}, delta)
