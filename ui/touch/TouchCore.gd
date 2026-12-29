extends "res://ui/touch/TouchApi.gd"

## FOLD_IDS without the hammer on the FPS team map (hidden, not just disabled).
func _fold_ids() -> Array:
	if false:
		return FOLD_IDS.filter(func(x): return x != "build")
	return FOLD_IDS


## The ids of the on-foot HUD buttons; the phone button is dropped on the FPS team map.
func _foot_ids() -> Array:
	if false or false:
		return ["exit", "more", "crouch", "run"]
	return ["exit", "more", "crouch", "run", "phone"]


func _ready() -> void:
	add_to_group("touch_controls")
	layer = 10
	var touch_platform := DisplayServer.is_touchscreen_available() or OS.has_feature("mobile") or OS.has_feature("web_android") or OS.has_feature("web_ios")
	visible = touch_platform or force_visible
	_canvas = Control.new()
	_canvas.name = "TouchCanvas"
	_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_canvas)
	_canvas.draw.connect(_draw_ui)
	for id in BUTTONS:
		_press_scale[id] = 1.0
	for id in CAR_BUTTONS:
		_press_scale[id] = 1.0
	for id in HELI_BUTTONS:
		_press_scale[id] = 1.0
	_minimap = get_node_or_null("Minimap")
	if _minimap != null:
		_minimap.set_weapon(WeaponDB.current_id())
	_wheel = WeaponWheel.new()
	_wheel.name = "WeaponWheel"
	add_child(_wheel)
	_wheel.weapon_selected.connect(_on_weapon_selected)
	_wheel.closed.connect(_on_wheel_closed)
	var build_menu := BuildMenu.new()
	build_menu.name = "BuildMenu"
	add_child(build_menu)
	for id in ["exit", "more", "chat", "mic", "like", "video", "crouch", "run", "phone", "respawn"]:
		var path := "res://ui/icons/%s.png" % id
		if ResourceLoader.exists(path):
			_icons[id] = ResourceTrace.load_res(path)
	for id in CAR_ICON_FILES:
		var cpath := "res://ui/icons/car/%s.png" % CAR_ICON_FILES[id]
		if ResourceLoader.exists(cpath):
			_car_icons[id] = ResourceTrace.load_res(cpath)
	get_viewport().size_changed.connect(_layout)
	_layout()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_band_touch = -1
		release_all()   # التطبيق راح للخلفية / سحبة إشعارات: رفع الإصبع ما يوصل، نفك كل شي


func _exit_tree() -> void:
	if get_viewport().size_changed.is_connected(_layout):
		get_viewport().size_changed.disconnect(_layout)


func _bind_player() -> void:
	var players := get_tree().get_nodes_in_group("player")
	if players.is_empty():
		return
	_player = players[0]
	var health = _player.get("health")
	if health == null:
		_player = null
		return
	health.health_changed.connect(_on_health_changed)
	health.damaged.connect(func(_a, _d):
		_flash = 1.0
		if _minimap != null: _minimap.flash_damage())
	health.died.connect(func(_d):
		_dead = true
		if _wheel != null:
			_wheel.close())
	health.revived.connect(func(): _dead = false)
	_hp = health.health
	_hp_max = health.max_health
	_hp_trail = _hp
	_dead = health.is_dead
	if _minimap != null:
		_minimap.set_health(_hp / maxf(_hp_max, 0.001))


func _on_health_changed(current: float, maximum: float) -> void:
	_hp = current
	_hp_max = maximum
	_hp_trail = maxf(_hp_trail, current) if current < _hp_trail else current
	if _minimap != null:
		_minimap.set_health(current / maxf(maximum, 0.001))
	_canvas.queue_redraw()


func _process(delta: float) -> void:
	if _player == null or not is_instance_valid(_player):
		_player = null
		_bind_player()
	# The HUD is redrawn only when something on it is really changing (a pressed button easing, the health trail,
	# the menu sliding). A still HUD costs nothing instead of rebuilding every draw command 120 times a second.
	var dirty: bool = false
	for id in _press_scale:
		var want: float = 1.07 if _btn_touch.has(id) else 1.0
		var cur: float = float(_press_scale[id])
		if cur != want:
			cur = lerpf(cur, want, 1.0 - exp(-18.0 * delta))
			if absf(cur - want) < 0.0005:
				cur = want # settled
			_press_scale[id] = cur
			dirty = true
	var trail: float = move_toward(_hp_trail, _hp, _hp_max * 0.35 * delta)
	if trail != _hp_trail:
		_hp_trail = trail
		dirty = true
	var menu_t: float = move_toward(_menu_t, 1.0 if _menu_open else 0.0, delta * 4.0)
	if menu_t != _menu_t:
		_menu_t = menu_t
		dirty = true
	var cs_t: float = move_toward(_cs_t, 1.0 if car_settings_open else 0.0, delta * 5.0)
	if cs_t != _cs_t:
		_cs_t = cs_t
		dirty = true
	if car_mode and _cs_t > 0.01:   # the car health ring: smooth drain + the red pulse need a redraw every frame while it is visible and moving
		var shown: float = move_toward(_car_hp_shown, car_hp, maxf(car_hp_max * 0.5, 1.0) * delta)
		if shown != _car_hp_shown:
			_car_hp_shown = shown
			dirty = true
		if car_hp <= CAR_HP_PULSE * (car_hp_max / 600.0) and car_hp > 0.0:
			_hp_pulse_t += delta
			dirty = true
	var now := Time.get_ticks_msec() / 1000.0
	var sprint_now: bool = _run_down and (now - _run_press_at) >= run_start_delay
	if sprint_now != sprint_held:
		sprint_held = sprint_now
		dirty = true
	_mine_down = false
	_flash = maxf(0.0, _flash - delta * 2.2)
	var spec_now: bool = get_tree().get_node_count_in_group("spectator_view") > 0
	_hud_fade = move_toward(_hud_fade, 0.0 if (_dead or spec_now) else 1.0, delta * (5.0 if (_dead or spec_now) else 3.0))
	_canvas.modulate.a = ui_alpha * _hud_fade
	if _minimap != null:
		# مشاهد الـFPS (ui/SpectatorView.gd): الأزرار تختفي ويبقى مربع الأسلحة
		_minimap.modulate.a = ui_alpha * (1.0 if spec_now else _hud_fade)
	if drone_mode and (drone_aim_hit or drone_strike_active or drone_track):
		dirty = true   # the strike button pulses while there is a target under the crosshair
	if dirty:
		_canvas.queue_redraw()


func _layout() -> void:
	if _canvas == null:
		return
	_view = get_viewport().get_visible_rect().size
	var screen_size := DisplayServer.screen_get_size()
	var l := 0.0
	var t := 0.0
	var r := _view.x
	var b := _view.y
	if safe_area_enabled and screen_size.x > 0 and screen_size.y > 0:
		var sa := DisplayServer.get_display_safe_area()
		if sa.size.x > 0 and sa.size.y > 0:
			l = clampf(float(sa.position.x) / float(screen_size.x) * _view.x, 0.0, _view.x)
			t = clampf(float(sa.position.y) / float(screen_size.y) * _view.y, 0.0, _view.y)
			r = clampf(float(sa.end.x) / float(screen_size.x) * _view.x, l, _view.x)
			b = clampf(float(sa.end.y) / float(screen_size.y) * _view.y, t, _view.y)
	_safe = Rect2(l, t, r - l, b - t)
	_s = clampf(minf(_safe.size.x / REF.x, _safe.size.y / REF.y), 0.4, 1.4) * ui_scale
	for id in BUTTONS:
		var d: Array = BUTTONS[id]
		_pos[id] = _ref_to_screen(d[0], String(d[2]))
		_rad[id] = float(d[1]) * _s
	for id in CAR_BUTTONS:
		var cd: Array = CAR_BUTTONS[id]
		_pos[id] = _ref_to_screen(cd[0], String(cd[2]))
		_rad[id] = float(cd[1]) * _s
	for id in HELI_BUTTONS:
		var hd: Array = HELI_BUTTONS[id]
		_pos[id] = _ref_to_screen(hd[0], String(hd[2]))
		_rad[id] = float(hd[1]) * _s
	if car_mode:
		var top: Dictionary = HELI_TOP if heli_getout else CAR_TOP
		for id in top:
			_pos[id] = _ref_to_screen(top[id], "c")
		_pos["more"] = _ref_to_screen(CAR_MORE_POS, "c")   # the top row folds out from this button (to its left)
	if _minimap != null:
		_minimap.scale = Vector2(_s, _s)
		_minimap.position = Vector2(_safe.end.x - 355.0 * _s, _safe.position.y)
	_joy_radius = 106.0 * _s
	_thumb_radius = 63.0 * _s
	_joy_home = _ref_to_screen(Vector2(217, 521), "l")
	_rs_home = _ref_to_screen(Vector2(1383, 521), "r")
	if _rs_touch == -1:
		_rs_center = _rs_home
	if _joy_touch == -1:
		_joy_center = _joy_home
	_canvas.queue_redraw()


func _ref_to_screen(p: Vector2, anchor: String) -> Vector2:
	match anchor:
		"r":
			return Vector2(_safe.end.x - (REF.x - p.x) * _s, _safe.end.y - (REF.y - p.y) * _s)
		"c":
			return Vector2(_safe.position.x + _safe.size.x * 0.5 + (p.x - 800.0) * _s, _safe.position.y + p.y * _s)
		"tl":
			return Vector2(_safe.position.x + p.x * _s, _safe.position.y + p.y * _s)
		_:
			return Vector2(_safe.position.x + p.x * _s, _safe.end.y - (REF.y - p.y) * _s)


func _active_ids() -> Array:
	if drone_mode:
		return ["exit", "d_back", "d_strike", "d_vision", "d_flip"] + (["d_calib"] if drone_gyro else [])
	if car_mode and heli_getout:
		return HELI_IDS.duplicate()
	if car_mode and car_passenger and not car_drive_ui and not car_gunner:
		# SECTION 3: a passenger sees ONLY the pause button, the camera switch and the door (get in / out) button.
		# No driving, lights, horn, repair, 4WD, phone or fold-out menu (the camera button stands on its own, where "more" is).
		return ["exit", "video", "c_getout"]
	if car_mode:
		var cids := ["exit", "more", "c_settings", "phone"]
		if _menu_t > 0.6:
			cids.append_array(CAR_FOLD_IDS)
		if car_drive_ui:
			for k in CAR_BUTTONS.keys():
				if (k != "c_aim" or car_aim_ok) and (bike_mode or not BIKE_IDS.has(k)):
					cids.append(k)
		elif car_gunner:
			cids.append_array(["c_aim", "c_getout"])
		if bike_mode:
			cids.erase("c_settings")
		return cids
	var ids := _foot_ids()
	if car_prompt:
		ids.append("c_enter")
	if drone_ready:
		ids.append("d_eye")
	if _menu_t > 0.6:
		ids.append_array(_fold_ids())
	if show_jump_button and not false:
		ids.append("jump")
	return ids


## Screen position / scale / alpha of a button, including the fold-out animation of the top row.
func _button_state(id: String) -> Dictionary:
	var pos: Vector2 = _pos[id]
	var rad: float = float(_rad[id])
	var alpha := 1.0
	if FOLD_IDS.has(id) and not heli_getout and not (car_mode and car_passenger and id == "video"):
		var idx := FOLD_IDS.find(id)
		var t := clampf(_menu_t * 1.9 - float(idx) * 0.18, 0.0, 1.0)
		t = 1.0 - pow(1.0 - t, 3.0)
		var origin: Vector2 = _pos["more"]
		pos = origin.lerp(pos, t)
		rad *= lerpf(0.55, 1.0, t)
		alpha = t
	if id == "run" and false:
		rad *= MINE_BTN_SCALE   # the pickaxe button is bigger than the run button
	return {"pos": pos, "rad": rad, "alpha": alpha}
