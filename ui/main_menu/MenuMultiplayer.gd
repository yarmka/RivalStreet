extends "res://ui/main_menu/MenuPages.gd"


# ───────────────────────────── صفحة الملتي بلاير ─────────────────────────────

func _build_mp_page() -> void:
	_place(_label("الملتي بلاير", 44, TEXT, HORIZONTAL_ALIGNMENT_RIGHT), 760, 30, 660, 70)
	_place(_label("اختر روماً وانضم إلى اللاعبين", 20, MUTED, HORIZONTAL_ALIGNMENT_RIGHT), 760, 98, 660, 34)
	var create := Button.new()
	create.text = "إنشاء روم"
	create.focus_mode = Control.FOCUS_NONE
	create.add_theme_font_override("font", _font)
	create.add_theme_font_size_override("font_size", int(24 * _k))
	create.add_theme_color_override("font_color", INK)
	create.add_theme_color_override("font_hover_color", INK)
	create.add_theme_color_override("font_pressed_color", INK)
	create.add_theme_stylebox_override("normal", _style(LAVENDER, 34))
	create.add_theme_stylebox_override("hover", _style(LAVENDER.lightened(0.06), 34))
	create.add_theme_stylebox_override("pressed", _style(LAVENDER.darkened(0.14), 34))
	create.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	_place(create, 56, 38, 230, 68)
	create.pressed.connect(_open_create_room)
	var refresh := _flat_button("تحديث", 22)
	refresh.add_theme_stylebox_override("normal", _style(Color(1, 1, 1, 0.09), 34))
	refresh.add_theme_stylebox_override("hover", _style(Color(1, 1, 1, 0.16), 34))
	refresh.add_theme_stylebox_override("pressed", _style(Color(1, 1, 1, 0.22), 34))
	_place(refresh, 300, 38, 170, 68)
	refresh.pressed.connect(func():
		set_rooms(_lan.rooms())
		_show_message("تم تحديث القائمة"))
	var by_ip := _flat_button("دخول بـ IP", 22)
	by_ip.add_theme_stylebox_override("normal", _style(Color(1, 1, 1, 0.09), 34))
	by_ip.add_theme_stylebox_override("hover", _style(Color(1, 1, 1, 0.16), 34))
	by_ip.add_theme_stylebox_override("pressed", _style(Color(1, 1, 1, 0.22), 34))
	_place(by_ip, 484, 38, 200, 68)
	by_ip.pressed.connect(func(): call("_open_ip_join"))
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_place(scroll, 56, 186, 1364, 520)
	_rooms_box = VBoxContainer.new()
	_rooms_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rooms_box.add_theme_constant_override("separation", int(14 * _k))
	scroll.add_child(_rooms_box)
	set_rooms(_lan.rooms())


## واجهة ربط الرومات الحقيقية لاحقاً. كل روم: name, host, map, players, max, ping, locked.
func set_rooms(rooms: Array) -> void:
	_rooms = rooms
	if not is_instance_valid(_rooms_box):
		return
	for c in _rooms_box.get_children():
		c.queue_free()
	if rooms.is_empty():
		_rooms_box.add_child(_label("لا توجد رومات على الشبكة حالياً", 26, MUTED))
		return
	for r in rooms:
		if str(r.get("map", "")).ends_with("Test_Lab.tscn") and not PP.is_dev():
			continue   # admin test map
		_rooms_box.add_child(_room_card(r))
	UiFx.attach_buttons(_rooms_box)
	UiFx.stagger(_rooms_box, 0.07)


func _room_card(r: Dictionary) -> Control:
	var players: int = int(r.get("players", 0))
	var cap: int = int(r.get("max", 10))
	var full := players >= cap
	var wrong_ver: bool = int(r.get("v", 0)) != LanNet.NET_PROTOCOL   # the host runs another build of the game
	var card := PanelContainer.new()
	var sb := _style(Color(0.07, 0.08, 0.11, 0.84), 30)
	sb.set_border_width_all(maxi(1, int(1.5 * _k)))
	sb.border_color = Color(1, 1, 1, 0.10)
	sb.content_margin_left = 26 * _k
	sb.content_margin_right = 30 * _k
	sb.content_margin_top = 14 * _k
	sb.content_margin_bottom = 14 * _k
	card.add_theme_stylebox_override("panel", sb)
	card.custom_minimum_size.y = 104 * _k
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", int(30 * _k))
	h.alignment = BoxContainer.ALIGNMENT_CENTER
	card.add_child(h)
	var join := Button.new()
	join.text = "نسخة مختلفة" if wrong_ver else ("ممتلئ" if full else "انضمام")
	join.disabled = full or wrong_ver
	join.focus_mode = Control.FOCUS_NONE
	join.custom_minimum_size = Vector2(190, 64) * _k
	join.add_theme_font_override("font", _font)
	join.add_theme_font_size_override("font_size", int(24 * _k))
	var jc: Color = Color(1, 1, 1, 0.10) if (full or wrong_ver) else LAVENDER
	var jt: Color = MUTED if (full or wrong_ver) else INK
	for st in ["font_color", "font_hover_color", "font_pressed_color", "font_disabled_color"]:
		join.add_theme_color_override(st, jt)
	join.add_theme_stylebox_override("normal", _style(jc, 32))
	join.add_theme_stylebox_override("hover", _style(jc.lightened(0.06), 32))
	join.add_theme_stylebox_override("pressed", _style(jc.darkened(0.14), 32))
	join.add_theme_stylebox_override("disabled", _style(jc, 32))
	join.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	join.pressed.connect(func(): _try_join(r))
	h.add_child(join)
	var pbox := HBoxContainer.new()
	pbox.add_theme_constant_override("separation", int(8 * _k))
	pbox.alignment = BoxContainer.ALIGNMENT_CENTER
	var pic := Icons.make("person", Vector2(30, 30) * _k, MUTED)
	pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pbox.add_child(pic)
	pbox.add_child(_label("%d/%d" % [players, cap], 28, Color(1.0, 0.55, 0.5) if full else TEXT))
	h.add_child(pbox)
	var bars := SignalBars.new()
	bars.ping = int(r.get("ping", 0))
	bars.custom_minimum_size = Vector2(44, 38) * _k
	h.add_child(bars)
	if int(r.get("ping", 0)) > 0:
		h.add_child(_label("%d ms" % int(r.get("ping", 0)), 18, MUTED))
	h.add_child(_label(str(r.get("map", "")), 22, MUTED))
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(spacer)
	if bool(r.get("locked", false)):
		var tag := PanelContainer.new()
		tag.add_theme_stylebox_override("panel", _style(Color(1.0, 0.84, 0.35, 0.16), 16))
		tag.add_child(_label("خاص", 18, Color(1.0, 0.84, 0.35)))
		h.add_child(tag)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", int(4 * _k))
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_child(_label(str(r.get("name", "")), 32, TEXT, HORIZONTAL_ALIGNMENT_RIGHT))
	col.add_child(_label("المضيف: " + str(r.get("host", "")), 18, MUTED, HORIZONTAL_ALIGNMENT_RIGHT))
	h.add_child(col)
	return card
