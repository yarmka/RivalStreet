extends "res://ui/main_menu/MenuCore.gd"


func _build() -> void:
	_last_size = get_viewport().get_visible_rect().size
	_k = clampf(_last_size.y / REF_H, 0.4, 2.0)
	var keep_alpha := 1.0
	if _root != null:
		keep_alpha = _root.modulate.a
		_profile_screen = null
		_root.free()
	_cards.clear()
	_root = Control.new()
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.modulate.a = keep_alpha
	add_child(_root)
	# background: street photo (cover) -> red/blue police lights on top -> blur over BOTH, so the lights are blurred too
	var shade := ColorRect.new()
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.color = BG
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(shade)
	var baked: Texture2D = _menu_blur_texture()
	if baked != null:
		# ONE textured quad (already blurred, darkened by the modulate): no screen copy, no per-pixel blur loop
		var bphoto := TextureRect.new()
		bphoto.texture = baked
		bphoto.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		bphoto.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		bphoto.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		bphoto.modulate = Color(0.72, 0.72, 0.72, 1.0)
		bphoto.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		bphoto.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_root.add_child(bphoto)
	else:
		var photo := TextureRect.new()
		photo.texture = _menu_bg_texture()
		photo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		photo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		photo.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		photo.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		photo.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_root.add_child(photo)
	var lights := PoliceLights.new()
	lights.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(lights)
	if baked == null:
		var blur := ColorRect.new()
		blur.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		blur.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var bm := ShaderMaterial.new()
		bm.shader = ResourceTrace.load_res("res://ui/icons/menu_blur.gdshader") as Shader
		blur.material = bm
		_root.add_child(blur)

	_page_main = _new_page()
	_target = _page_main
	_build_map_list()
	_build_center()
	_page_mp = _new_page()
	_page_mp.visible = false
	_target = _page_mp
	_build_mp_page()
	_target = _root
	_page_name = "main"
	_build_nav()
	_toast = _label("", 17, ACCENT)
	_place(_toast, 780, 640, 640, 40)
	_toast.modulate.a = 0.0
	UiFx.attach_buttons.call_deferred(_root)
	if not _intro_done:
		_intro_done = true
		_play_intro.call_deferred()
	_prebuild_profile.call_deferred() # صفحة البروفايل تُبنى مسبقاً حتى لا يحصل لاق عند فتحها (بعد ما تهدأ الشاشة الرئيسية)


func _new_page() -> Control:
	var c := Control.new()
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(c)
	return c


func _build_map_list() -> void:
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	scroll.mouse_filter = Control.MOUSE_FILTER_IGNORE   # التمرير يتولاه _input (والبطاقات تبقى تستلم الضغط)
	_map_scroll = scroll
	_map_touch = -1
	_map_vel = 0.0
	_place(scroll, 40, 0, 762, 720)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", int(6 * _k))
	scroll.add_child(list)
	var pad_top := Control.new()
	pad_top.custom_minimum_size.y = 70 * _k
	pad_top.mouse_filter = Control.MOUSE_FILTER_PASS
	list.add_child(pad_top)
	for item in _map_items:
		var path: String = str(item.path)
		var card := MapCard.new()
		card.custom_minimum_size = Vector2(762, 372) * _k
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.setup(str(item.name), _font, _k, _previews.get(path), path == _selected_map)
		card.tapped.connect(_select_map.bind(path))
		list.add_child(card)
		_cards[path] = card
	var refresh := Timer.new()
	refresh.wait_time = 0.5
	refresh.autostart = true
	refresh.timeout.connect(_refresh_map_cards)
	scroll.add_child(refresh)
	_refresh_map_cards.call_deferred()
	var pad_bottom := Control.new()
	pad_bottom.custom_minimum_size.y = 120 * _k
	pad_bottom.mouse_filter = Control.MOUSE_FILTER_PASS
	list.add_child(pad_bottom)


func _build_center() -> void:
	# (اللوقو انشال من الواجهة الرئيسية)
	_greet = _label("مرحباً، " + PP.player_name, 30, TEXT)
	_place(_greet, 872, 216, 520, 56)
	# صف حد اللاعبين
	var row := Panel.new()
	var rs := _style(Color(0.07, 0.08, 0.11, 0.78), 42)
	rs.set_border_width_all(maxi(1, int(1.5 * _k)))
	rs.border_color = Color(1, 1, 1, 0.12)
	row.add_theme_stylebox_override("panel", rs)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_place(row, 872, 286, 520, 100)
	_place(_label("حد\nاللاعبين", 18, MUTED), 888, 298, 100, 76)
	var chip := Panel.new()
	chip.add_theme_stylebox_override("panel", _style(Color(1, 1, 1, 0.09), 28))
	chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_place(chip, 1298, 306, 80, 60)
	var value := _label(str(_player_limit), 34, TEXT)
	_place(value, 1298, 306, 80, 60)
	var slider := LimitSlider.new()
	slider.value = _player_limit
	_place(slider, 1004, 296, 280, 80)
	slider.value_changed.connect(func(v: int):
		_player_limit = v
		value.text = str(v))
	# زر لعب
	var play := Button.new()
	play.focus_mode = Control.FOCUS_NONE
	var pc := Color(0.88, 0.87, 0.96)
	play.add_theme_stylebox_override("normal", _style(pc, 52))
	play.add_theme_stylebox_override("hover", _style(pc.lightened(0.06), 52))
	play.add_theme_stylebox_override("pressed", _style(pc.darkened(0.14), 52))
	play.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	_place(play, 872, 404, 520, 104)
	var hb := HBoxContainer.new()
	hb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hb.alignment = BoxContainer.ALIGNMENT_CENTER
	hb.add_theme_constant_override("separation", int(16 * _k))
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	play.add_child(hb)
	hb.add_child(_label("لعب", 36, Color(0.10, 0.10, 0.14)))
	var pi := Icons.make("play", Vector2(40, 40) * _k, Color(0.10, 0.10, 0.14))
	pi.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_child(pi)
	play.pressed.connect(_start_selected_map)
	# زر إنشاء روم تحت زر لعب
	var cr := _flat_button("إنشاء روم", 28)
	cr.add_theme_stylebox_override("normal", _style(Color(1, 1, 1, 0.10), 40))
	cr.add_theme_stylebox_override("hover", _style(Color(1, 1, 1, 0.18), 40))
	cr.add_theme_stylebox_override("pressed", _style(Color(1, 1, 1, 0.26), 40))
	_place(cr, 872, 524, 520, 80)
	cr.pressed.connect(_open_create_room)


func _on_profile_changed() -> void:
	if is_instance_valid(_greet):
		_greet.text = "مرحباً، " + PP.player_name


func _build_nav() -> void:
	_nav = Panel.new()
	_nav.add_theme_stylebox_override("panel", _style(NAV_BG, 58))
	_place(_nav, 1462, 3, 116, 714)
	_nav_icons.clear()
	_nav_all = [_nav]
	_nav_disc = Panel.new()
	_nav_disc.add_theme_stylebox_override("panel", _style(NAV_DARK, 44))
	_nav_disc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_place(_nav_disc, 1476, 173.0 - 44.0, 88, 88)
	_nav_all.append(_nav_disc)
	for it in NAV_ITEMS:
		var kind: String = it[0]
		var cy: float = it[1]
		var icon := Icons.make(kind, Vector2(46, 46) * _k, Color.WHITE)
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		icon.modulate = NAV_ICON
		_place(icon, 1520 - 23, cy - 23, 46, 46)
		_nav_icons[kind] = icon
		_nav_all.append(icon)
		var b := Button.new()
		b.flat = true
		b.focus_mode = Control.FOCUS_NONE
		var empty := StyleBoxEmpty.new()
		for st in ["normal", "hover", "pressed", "focus"]:
			b.add_theme_stylebox_override(st, empty)
		_place(b, 1470, cy - 62, 100, 124)
		b.pressed.connect(_on_nav.bind(kind))
		_nav_all.append(b)
	_disc_cy = 173.0
	_nav_select(_page_name, false)


func _on_nav(kind: String) -> void:
	for it in NAV_ITEMS:
		if it[0] == kind:
			if it[2] == "":
				_open_settings()
			else:
				_goto(it[2])
			return


func _set_disc(cy: float) -> void:
	if is_instance_valid(_nav_disc):
		_nav_disc.anchor_top = (cy - 44.0) / REF_H
		_nav_disc.anchor_bottom = (cy + 44.0) / REF_H
		_nav_disc.offset_top = 0
		_nav_disc.offset_bottom = 0


func _nav_select(page: String, animate: bool) -> void:
	var target := _disc_cy
	for it in NAV_ITEMS:
		if it[2] == page:
			target = it[1]
	for it in NAV_ITEMS:
		var ic: Control = _nav_icons.get(it[0])
		if ic == null:
			continue
		var col: Color = Color.WHITE if it[2] == page else NAV_ICON
		if animate:
			create_tween().tween_property(ic, "modulate", col, 0.25)
		else:
			ic.modulate = col
	if animate and absf(target - _disc_cy) > 0.5:
		var tw := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		tw.tween_method(_set_disc, _disc_cy, target, 0.32)
	else:
		_set_disc(target)
	_disc_cy = target


# ───────────────────────────── التنقل بين الصفحات ─────────────────────────────

func _page_node(page: String) -> Control:
	match page:
		"main":
			return _page_main
		"mp":
			return _page_mp
		"profile":
			return _profile_screen if is_instance_valid(_profile_screen) else null
	return null


func _goto(page: String, animate: bool = true) -> void:
	if page == _page_name:
		return
	if page == "profile" and not is_instance_valid(_profile_screen):
		_create_profile()
	var prev := _page_name
	var out_node := _page_node(prev)
	var in_node := _page_node(page)
	if prev == "profile" and is_instance_valid(_profile_screen):
		_profile_screen.commit_now()
	_page_name = page
	_nav_select(page, animate)
	_sync_profile_active(page != "profile")
	if in_node == null:
		return
	if page == "profile":
		_profile_screen.refresh_from_profile()
	if _page_tw != null and _page_tw.is_valid():
		_page_tw.kill()
	for p in PAGE_ORDER:
		var n := _page_node(p)
		if n != null and n != in_node and n != out_node:
			n.visible = false
	in_node.visible = true
	if not animate:
		in_node.modulate.a = 1.0
		in_node.position.x = 0.0
		if out_node != null and out_node != in_node:
			out_node.visible = false
		return
	var dir := 1.0 if PAGE_ORDER.find(page) > PAGE_ORDER.find(prev) else -1.0
	var dx := 80.0 * _k
	in_node.modulate.a = 0.0
	in_node.position.x = dx * dir
	_page_tw = create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_page_tw.tween_property(in_node, "modulate:a", 1.0, 0.3)
	_page_tw.tween_property(in_node, "position:x", 0.0, 0.36)
	if out_node != null and out_node != in_node:
		out_node.modulate.a = 1.0
		_page_tw.tween_property(out_node, "modulate:a", 0.0, 0.2)
		_page_tw.tween_property(out_node, "position:x", -dx * dir, 0.28)
		_page_tw.chain().tween_callback(func():
			if is_instance_valid(out_node) and _page_node(_page_name) != out_node:
				out_node.visible = false)


## The garage / profile stage runs ONLY while the profile page is the page on screen (and the settings are not covering it).
## Leaving the page switches it off after the slide-out animation; the menu being asleep (in game) keeps it off anyway.
func _sync_profile_active(delay_off: bool = false) -> void:
	if not is_instance_valid(_profile_screen):
		return
	var want: bool = _page_name == "profile" and not _settings_covering
	if want or not delay_off:
		_profile_screen.set_active(want)
		return
	await get_tree().create_timer(0.4, true).timeout
	if is_instance_valid(_profile_screen):
		_profile_screen.set_active(_page_name == "profile" and not _settings_covering)


## The garage is built in the background of the main menu, but NOT in the first frames (intro animation, music, the page itself):
## its glb is read by a loader thread first, then the (now cheap) build happens once the menu has settled.
func _prebuild_profile() -> void:
	var path := "res://garage/garage_workshop.glb"
	if not ResourceLoader.has_cached(path):
		ResourceLoader.load_threaded_request(path)
	await get_tree().create_timer(2.5).timeout
	var tries := 0
	while is_inside_tree() and tries < 300 and ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		tries += 1
		await get_tree().process_frame
	if ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_LOADED:
		ResourceLoader.load_threaded_get(path)   # releases the loader's own reference, so the garage can be unloaded later
	if is_inside_tree() and not _started:
		_create_profile()
		# PERF: one hidden draw of the garage while the player is still on the main page (shader compile + render-target alloc happen now, not on first tap)
		await get_tree().create_timer(1.2, true).timeout
		if is_inside_tree() and not _started and _page_name != "profile" and is_instance_valid(_profile_screen):
			_profile_screen.warm_render()


func _create_profile() -> void:
	if _root == null or is_instance_valid(_profile_screen):
		return
	var ps: Control = ProfileScreenScript.new()
	ps.setup(_font, PP.player_name, PP.color_index)
	ps.set_right_inset(146.0 / REF_W * _last_size.x)
	ps.visible = false
	ps.applied.connect(func(_n: String, _c: int): _show_message("تم حفظ الملف الشخصي"))
	ps.closed.connect(func(): _goto("main"))
	# داخل الكراج: شريط التنقل يختفي بالكامل، ويرجع (بحركة) لما تضغط رجوع
	ps.garage_changed.connect(func(in_garage: bool) -> void:
		if not is_instance_valid(_nav):
			return
		for n in _nav_all:
			if is_instance_valid(n):
				n.visible = not in_garage
				if not in_garage:
					UiFx.slide_in(n, Vector2(120, 0) * _k, 0.05, 0.4))
	_root.add_child(ps)
	if is_instance_valid(_nav):
		_root.move_child(ps, _nav.get_index())
	_profile_screen = ps
	ps.set_active(false)   # _goto switches it on the moment the page is shown
