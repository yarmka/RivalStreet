extends "res://weapons/controller/WeaponReload.gd"


# ───────────────────────────── الأزرار ─────────────────────────────

func _tc() -> Node:
	return get_tree().get_first_node_in_group("touch_controls")


func _ui_scale() -> float:
	var tc := _tc()
	if tc != null:
		return float(tc.get("_s"))
	return _hud.size.y / 720.0


func _alpha() -> float:
	var tc := _tc()
	return float(tc.get("ui_alpha")) * float(tc.get("_hud_fade")) if tc != null else 1.0


func _bpos(d: Array) -> Vector2:
	var tc := _tc()
	if tc != null:
		return tc.call("_ref_to_screen", d[0], String(d[2]))
	var s := _ui_scale()
	return Vector2(_hud.size.x - (1600.0 - d[0].x) * s, d[0].y * s)


func _hit(pos: Vector2) -> String:
	var s := _ui_scale()
	if _scope_e > 0.5 and weapon_id == "sniper":
		if pos.distance_to(Vector2(NV_BTN[0]) * s) <= float(NV_BTN[1]) * s * 1.1:
			return "nv"
		if absf(pos.x - ZOOM_BAR_X * s) <= 48.0 * s and pos.y >= (ZOOM_BAR_Y0 - 30.0) * s and pos.y <= (ZOOM_BAR_Y1 + 30.0) * s:
			return "zoom"
	var pairs: Array = [["act", BTN_ACT_R], ["act", BTN_ACT_L], ["aim", BTN_AIM]] if can_fire else [["aim", BTN_AIM]]
	for pair in pairs:
		var b: Array = pair[1]
		if pos.distance_to(_bpos(b)) <= float(b[1]) * s * 1.08:
			return pair[0]
	return ""


## يستدعيه TouchControls: اللمسة على أزرار السلاح/النقطة لا تحرّك الكاميرا ولا العصا.
func owns_touch(pos: Vector2) -> bool:
	return _hud_on and _hit(pos) != ""


func _update_hud(delta: float, active: bool, fp_mode: bool) -> void:
	var tc := _tc()
	var blocked: bool = tc != null and bool(tc.get("input_blocked"))
	var was := _hud_on
	_hud_on = active and not blocked and not get_tree().paused
	if _hud.size.x > 1.0:
		_dot = _hud.size * 0.5   # the crosshair is always in the middle of the screen
	if not _hud_on:
		_fire_held = false
		_rpg_lock = false
		_touches.clear()
		_aiming = false
	elif weapon_id == "pistol":
		_fire_cd = maxf(0.0, _fire_cd - delta)
		if _fire_held and _aiming:
			if not _pistol_latch:
				_pistol_latch = true
				if _fire_cd <= 0.0:
					_fire_cd = PISTOL_INTERVAL
					_shoot()
		else:
			_pistol_latch = _fire_held   # holding fire while not aiming must not shoot the moment you aim
	elif _fire_held and _aiming:
		_fire_cd -= delta
		if _fire_cd <= 0.0:
			_fire_cd = SNIPER_COOLDOWN if weapon_id == "sniper" else (SHOTGUN_COOLDOWN if weapon_id == "shotgun" else (UZI_INTERVAL if weapon_id == "uzi" else (AKM_INTERVAL if weapon_id == "akm" else FIRE_INTERVAL)))
			_shoot()
	if _hud_on or was:
		_hud.queue_redraw()


func _input(event: InputEvent) -> void:
	if not _hud_on:
		return
	if event is InputEventScreenTouch:
		_pointer(event.index, event.position, event.pressed)
	elif event is InputEventScreenDrag:
		_pointer_move(event.index, event.position, event.relative)
	elif not DisplayServer.is_touchscreen_available():
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			_pointer(-2, event.position, event.pressed)
		elif event is InputEventMouseMotion and _touches.has(-2):
			_pointer_move(-2, event.position, event.relative)


func _pointer(idx: int, pos: Vector2, down: bool) -> void:
	if down:
		for bp in get_tree().get_nodes_in_group("build_panel"):
			if bp.has_method("owns_touch") and bp.owns_touch(pos):
				return   # the build panel is on top of the weapon buttons
		var id := _hit(pos)
		if id == "":
			return
		get_viewport().set_input_as_handled()
		match id:
			"act":
				if _aiming:
					_touches[idx] = "fire"
					_fire_cd = 0.0
				else:
					_touches[idx] = "reload"
					reload()
			"aim":
				_touches[idx] = "aim"
				_aim_press_ms = Time.get_ticks_msec()
				_aim_was = _aiming
				_aim_long_done = false
				if equipped and state != S.HOLSTERING and state != S.HIDDEN:
					_aiming = not _aiming
			"dot":
				_touches[idx] = "dot"
				_dot_off = _dot - pos
			"zoom":
				_touches[idx] = "zoom"
				_set_zoom_y(pos.y)
			"nv":
				_touches[idx] = "nv"
				_nv = not _nv
		_fire_held = _touches.values().has("fire")
	elif _touches.has(idx):
		_touches.erase(idx)
		_fire_held = _touches.values().has("fire")
		if not _fire_held:
			_rpg_lock = false
		get_viewport().set_input_as_handled()
## Zoom dial sound: short dry "tik tak tak" ticks, one per 1x step (alternating pitch so it reads tik / tak).
func _click(_dir: float = 1.0) -> void:
	if _click_pl == null:
		var rate := 22050
		var n := int(0.035 * rate)
		var buf := PackedByteArray()
		buf.resize(n * 2)
		for i in n:
			var t := float(i) / rate
			var v := (randf() * 2.0 - 1.0) * 0.5 * exp(-t * 700.0) + sin(TAU * 2600.0 * t) * 0.5 * exp(-t * 260.0) + sin(TAU * 900.0 * t) * 0.25 * exp(-t * 200.0)
			buf.encode_s16(i * 2, int(clampf(v, -1.0, 1.0) * 24000.0))
		_click_wav = AudioStreamWAV.new()
		_click_wav.format = AudioStreamWAV.FORMAT_16_BITS
		_click_wav.mix_rate = rate
		_click_wav.data = buf
		_click_pl = AudioStreamPlayer.new()
		_click_pl.stream = _click_wav
		_click_pl.volume_db = -4.0
		add_child(_click_pl)
	_tick_flip = not _tick_flip
	if not _is_puppet:
		WeaponSfx.net(self, "zoom", -6.0, 1.0 if _tick_flip else 0.78)
	_click_pl.pitch_scale = 1.0 if _tick_flip else 0.78
	_click_pl.play()


func _set_zoom_y(y: float) -> void:
	var s := _ui_scale()
	var f := clampf((ZOOM_BAR_Y1 * s - y) / ((ZOOM_BAR_Y1 - ZOOM_BAR_Y0) * s), 0.0, 1.0)
	var nz := ZOOM_MIN * pow(ZOOM_MAX / ZOOM_MIN, f)   # exponential: fine control at low zoom
	if roundi(nz) != roundi(_zoom):
		_click(nz - _zoom)   # lens zoom whir
	_zoom = nz


func _pointer_move(idx: int, pos: Vector2, rel: Vector2 = Vector2.ZERO) -> void:
	var kind = _touches.get(idx)
	if kind == "zoom":
		_set_zoom_y(pos.y)
		get_viewport().set_input_as_handled()
	elif kind == "dot":
		_dot = (pos + _dot_off).clamp(Vector2.ZERO, _hud.size)
		get_viewport().set_input_as_handled()
	elif kind == "fire":
		# الإصبع الضاغط على زر الإطلاق يحرّك الايم (الكاميرا) وهو ماسك الزر
		var tc := _tc()
		if tc != null:
			tc.set("look_delta", Vector2(tc.get("look_delta")) + rel)
		get_viewport().set_input_as_handled()
