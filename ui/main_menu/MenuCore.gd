extends "res://ui/main_menu/MenuApi.gd"


func _ready() -> void:
	layer = 220
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_to_group("main_menu")
	add_to_group("profile_listeners")
	_font = SystemFont.new()
	_font.font_names = PackedStringArray(["Noto Sans Arabic UI", "Noto Sans Arabic", "Noto Naskh Arabic", "Roboto", "Arial"])
	_font.font_weight = 700
	PP.load_profile()
	_map_items = _discover_maps()
	_lan = LanNet.new()
	_lan.name = "LanNet"
	add_child(_lan)
	_lan.rooms_changed.connect(func(r): set_rooms(r))
	_lan.joined.connect(_on_lan_joined)
	_lan.fps_back_to_select.connect(_on_fps_back_to_select)
	_loading = LoadingScreenScript.new()
	add_child(_loading)
	_lan.join_failed.connect(func(m):
		_loading.close_now()
		if _started:   # الهوست طلع / انقطع الاتصال وسط اللعب (أي ماب): نرجع للقائمة
			return_to_menu()
		elif _loading_map:
			_room_lost = true   # الماب لسا يتحمّل: نرجع للقائمة أول ما يخلص
		_show_message(m))
	_music = get_tree().root.get_node_or_null("MenuMusic")   # بدأها Boot مع شاشة التحميل الأولى
	if _music == null:
		_music = preload("res://ui/main_menu/MenuMusic.gd").new()
		_music.name = "MenuMusic"
		add_child(_music)
	_music.fade_in()
	_build()
	# القائمة فقط هي اللي تشتغل: اللعبة متوقفة وعالمها ثلاثي الأبعاد لا يُرسم حتى تضغط لعب
	get_tree().paused = true
	get_viewport().disable_3d = true
	RenderingServer.set_default_clear_color(BG)
	var found := get_tree().get_nodes_in_group("touch_controls")
	if not found.is_empty():
		_touch_controls = found[0]
		_touch_controls.visible = false
	var settings := get_tree().get_first_node_in_group("settings_screen")
	if settings and settings.has_signal("closed"):
		settings.closed.connect(_on_settings_closed)
	_fade_in()
	_render_previews()
	# جاء من شاشة الدخول (Boot) بعد كتابة الاسم: افتح البروفايل مباشرة
	if Engine.has_meta("boot_open_profile"):
		Engine.remove_meta("boot_open_profile")
		_boot_profile_pending = true
		_open_profile_first.call_deferred()


func _open_profile_first() -> void:
	_goto("profile", false)
	_boot_profile_pending = false


## يستدعيها Boot ليعرف أن القائمة (وصفحة البروفايل إذا طُلبت) جاهزة قبل إخفاء شاشة التحميل.
func boot_ready() -> bool:
	return not _boot_profile_pending and is_instance_valid(_root)


func _process(_delta: float) -> void:
	var s := get_viewport().get_visible_rect().size
	if s != _last_size and _root != null and not _started:
		_build()
	# انزلاق القائمة بعد ما ترفع إصبعك
	if _map_touch == -1 and absf(_map_vel) > 0.5 and _map_scroll != null and is_instance_valid(_map_scroll):
		_map_scroll.scroll_vertical += int(round(_map_vel))
		_map_vel *= 0.92
	elif _map_touch == -1:
		_map_vel = 0.0


## تمرير قائمة المابات: يدوي (سحب باللمس + عجلة الماوس) لأن ScrollContainer ما كان يستلم السحب من البطاقات.
func _input(event: InputEvent) -> void:
	if _map_scroll == null or not is_instance_valid(_map_scroll) or _started or _loading_map:
		return
	if _page_name != "main" or _page_main == null or not _page_main.visible:
		return
	var rect: Rect2 = _map_scroll.get_global_rect()
	if event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		if st.pressed:
			if rect.has_point(st.position):
				_map_touch = st.index
				_map_vel = 0.0
		elif st.index == _map_touch:
			_map_touch = -1
	elif event is InputEventScreenDrag:
		var sd := event as InputEventScreenDrag
		if sd.index == _map_touch:
			_map_scroll.scroll_vertical -= int(round(sd.relative.y))
			_map_vel = -sd.relative.y
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and rect.has_point(mb.position):
			if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				_map_scroll.scroll_vertical += int(round(120.0 * _k))
			elif mb.button_index == MOUSE_BUTTON_WHEEL_UP:
				_map_scroll.scroll_vertical -= int(round(120.0 * _k))


# ───────────────────────────── البناء ─────────────────────────────

func _place(c: Control, x: float, y: float, w: float, h: float, parent: Control = null) -> void:
	(parent if parent != null else (_target if _target != null else _root)).add_child(c)
	c.anchor_left = x / REF_W
	c.anchor_right = (x + w) / REF_W
	c.anchor_top = y / REF_H
	c.anchor_bottom = (y + h) / REF_H
	c.offset_left = 0
	c.offset_right = 0
	c.offset_top = 0
	c.offset_bottom = 0


func _style(color: Color, radius: float) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = color
	s.set_corner_radius_all(int(radius * _k))
	s.anti_aliasing = true
	return s


func _label(text_value: String, px: float, color: Color, align := HORIZONTAL_ALIGNMENT_CENTER) -> Label:
	var l := Label.new()
	l.text = text_value
	l.add_theme_font_override("font", _font)
	l.add_theme_font_size_override("font_size", maxi(8, int(px * _k)))
	l.add_theme_color_override("font_color", color)
	l.horizontal_alignment = align
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


func _flat_button(label: String, px: float) -> Button:
	var b := Button.new()
	b.text = label
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_override("font", _font)
	b.add_theme_font_size_override("font_size", maxi(8, int(px * _k)))
	b.add_theme_color_override("font_color", TEXT)
	b.add_theme_color_override("font_hover_color", Color.WHITE)
	b.add_theme_stylebox_override("normal", _style(BTN, 4))
	b.add_theme_stylebox_override("hover", _style(BTN_HOVER, 4))
	b.add_theme_stylebox_override("pressed", _style(BTN_HOVER.lightened(0.1), 4))
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	return b

func _menu_bg_texture() -> Texture2D:
	if _bg_tex != null:
		return _bg_tex
	const P := "res://ui/icons/menu_bg.jpg"
	if ResourceLoader.exists(P):
		_bg_tex = ResourceTrace.load_res(P) as Texture2D
	if _bg_tex == null:
		var img := Image.load_from_file(P)   # not imported yet: read the file directly
		if img != null and not img.is_empty():
			img.generate_mipmaps()
			_bg_tex = SafeTex.from_image(img)
	return _bg_tex


## BAKED BLUR. The menu used to put a full-screen shader over the photo: it copied the whole screen and took 9 blurred samples for every pixel,
## EVERY frame, although the photo under it never changes. The photo is now shrunk once (each halving is a 2x2 average = a real blur) and shown
## as ONE plain textured quad (the darkening is a modulate on that quad). The big photo is released afterwards (less VRAM + memory).
## Returns null when the photo cannot be read on this device (e.g. a compressed texture that cannot be unpacked): the caller then keeps the old
## shader path, so nothing can break.
func _menu_blur_texture() -> Texture2D:
	if _blur_tex != null:
		return _blur_tex
	if _blur_failed:
		return null
	_blur_failed = true   # cleared again only when the bake succeeds (any early return below = fall back to the shader)
	var src: Texture2D = _menu_bg_texture()
	if src == null:
		return null
	var img: Image = src.get_image()
	if img == null or img.is_empty():
		return null
	if img.is_compressed() and img.decompress() != OK:
		return null
	img.clear_mipmaps()
	img.convert(Image.FORMAT_RGB8)
	var w: int = img.get_width()
	var h: int = img.get_height()
	if w < 8 or h < 8:
		return null
	while w > 384:
		w = maxi(w / 2, 1)
		h = maxi(h / 2, 1)
		img.resize(w, h, Image.INTERPOLATE_BILINEAR)   # exact half = 2x2 average
	var tw: int = 192
	var th: int = maxi(int(round(float(h) * float(tw) / float(w))), 1)
	img.resize(tw, th, Image.INTERPOLATE_BILINEAR)
	img.resize(tw * 2, th * 2, Image.INTERPOLATE_CUBIC)   # smooth gradients when the GPU stretches it to the screen
	_blur_tex = SafeTex.from_image(img)
	_blur_failed = false
	_bg_tex = null   # the full-size photo is not needed any more
	return _blur_tex

