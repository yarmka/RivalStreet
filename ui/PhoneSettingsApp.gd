extends RefCounted
## The phone's own Settings app (Android-style): grouped cards, colored icon chips, switches, sliders, sub pages.
## Opened by PhoneApps.build("settings"). Independent from the game settings (ui/SettingsScreen.gd) — there is a row that opens those too.

const UI = preload("res://ui/UIKit.gd")
const Icons = preload("res://ui/Icons.gd")
const PS = preload("res://ui/PhoneSettings.gd")

const PAGES := {
	"main": "الإعدادات", "display": "الشاشة والخلفية", "home": "الشاشة الرئيسية",
	"sound": "الصوت واللمس", "about": "حول الهاتف",
}

static var _phone: Node
static var _root: Control
static var _body: Control
static var _title: Label
static var _page := "main"


static func build(phone: Node, root: Control) -> void:
	_phone = phone
	_root = root
	_page = "main"
	var back := Button.new()
	back.focus_mode = Control.FOCUS_NONE
	for st in ["normal", "hover", "pressed", "focus", "disabled"]:
		back.add_theme_stylebox_override(st, StyleBoxEmpty.new())
	back.offset_left = _d(10); back.offset_right = _d(58); back.offset_top = _d(30); back.offset_bottom = _d(78)
	back.pressed.connect(_on_back)
	root.add_child(back)
	var arrow := TextureRect.new()
	arrow.texture = Icons.texture("back")
	arrow.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	arrow.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	arrow.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	arrow.offset_left = _d(12); arrow.offset_right = -_d(12); arrow.offset_top = _d(12); arrow.offset_bottom = -_d(12)
	back.add_child(arrow)
	_title = UI.label(PAGES["main"], _d(22), Color.WHITE, true)
	_title.anchor_right = 1.0
	_title.offset_left = _d(66); _title.offset_right = -_d(16); _title.offset_top = _d(38); _title.offset_bottom = _d(74)
	root.add_child(_title)
	_body = Control.new()
	_body.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_body.offset_top = _d(92)
	root.add_child(_body)
	_show("main")


static func _d(x: float) -> float:
	return float(_phone.call("d", x))


static func _on_back() -> void:
	if _page == "main":
		_phone.call("close_app")
	else:
		_show("main")


static func _show(page: String) -> void:
	_page = page
	_title.text = PAGES.get(page, "الإعدادات")
	for c in _body.get_children():
		c.queue_free()
	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.offset_left = _d(14); scroll.offset_right = -_d(14); scroll.offset_bottom = -_d(8)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_body.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", int(_d(10)))
	scroll.add_child(box)
	match page:
		"main": _page_main(box)
		"display": _page_display(box)
		"home": _page_home(box)
		"sound": _page_sound(box)
		"about": _page_about(box)
	box.add_child(UI.spacer(_d(24)))
	box.modulate.a = 0.0
	box.create_tween().tween_property(box, "modulate:a", 1.0, 0.16)


# ------------------------------------------------------------------ pages
static func _page_main(box: VBoxContainer) -> void:
	# profile-style header card
	var hc := _card(box)
	var hr := HBoxContainer.new()
	hr.add_theme_constant_override("separation", int(_d(12)))
	hc.add_child(hr)
	hr.add_child(_chip("phone", PS.accent(), 54))
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	hr.add_child(col)
	col.add_child(UI.label("RivalStreet Phone", int(_d(20)), Color.WHITE, true))
	col.add_child(UI.label("إعدادات الهاتف مستقلة عن إعدادات اللعبة", int(_d(12)), UI.MUTED))
	var g := _card(box)
	_nav(g, "image", Color(0.93, 0.35, 0.50), "الشاشة والخلفية", "تغيير الخلفية، السطوع، التعتيم", "display")
	_nav(g, "home", Color(0.30, 0.65, 0.95), "الشاشة الرئيسية", "الساعة، التاريخ، أسماء التطبيقات", "home")
	_nav(g, "volume", Color(0.30, 0.78, 0.50), "الصوت واللمس", "أصوات اللمس والاهتزاز", "sound")
	var g2 := _card(box)
	_action(g2, "gamepad", Color(0.60, 0.45, 0.95), "إعدادات اللعبة", "الرسوميات، الصوت، التحكم", func() -> void:
		var s := _phone.get_tree().get_first_node_in_group("settings_screen")
		if s != null and s.has_method("open"):
			_phone.call("close")
			s.call("open"))
	_nav(g2, "gear", Color(0.58, 0.64, 0.74), "حول الهاتف", "الإصدار وإعادة الضبط", "about")


static func _page_display(box: VBoxContainer) -> void:
	var c := _card(box)
	_action(c, "image", Color(0.93, 0.35, 0.50), "تغيير الخلفية", "اختر صورة من معرض جهازك", _pick_wallpaper)
	_action(c, "back", Color(0.58, 0.64, 0.74), "الخلفية الافتراضية", "استرجاع خلفية RivalStreet الأصلية", func() -> void:
		PS.reset_wallpaper()
		_phone.call("_toast", "تمت استعادة الخلفية الافتراضية"))
	var s := _card(box)
	_slider(s, "tune", Color(0.40, 0.45, 0.90), "تعتيم الخلفية", "wall_dim", 0.0, 0.7)
	_slider(s, "sun", Color(0.98, 0.70, 0.22), "سطوع الشاشة", "brightness", 0.4, 1.0)
	var a := _card(box)
	a.add_child(UI.label("لون التمييز", int(_d(14)), UI.MUTED))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(_d(10)))
	a.add_child(row)
	for i in range(PS.ACCENTS.size()):
		var b := Button.new()
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = Vector2(_d(36), _d(36))
		var sel: bool = int(PS.get_value("accent")) == i
		var sb := UI.box(PS.ACCENTS[i], int(_d(18)), Color.WHITE if sel else Color(1, 1, 1, 0.15), 3 if sel else 1, 0, 0)
		for st in ["normal", "hover", "pressed", "focus"]:
			b.add_theme_stylebox_override(st, sb)
		b.pressed.connect(func() -> void:
			PS.set_value("accent", i)
			_show("display"))
		row.add_child(b)


static func _page_home(box: VBoxContainer) -> void:
	var c := _card(box)
	_toggle(c, "clock", Color(0.30, 0.65, 0.95), "ساعة 24 ساعة", "clock_24h")
	_toggle(c, "calendar", Color(0.93, 0.50, 0.30), "إظهار التاريخ", "show_date")
	_toggle(c, "tune", Color(0.60, 0.45, 0.95), "أسماء التطبيقات", "show_app_names")


static func _page_sound(box: VBoxContainer) -> void:
	var c := _card(box)
	_toggle(c, "touch", Color(0.30, 0.78, 0.50), "أصوات اللمس", "touch_sound")
	_toggle(c, "bolt", Color(0.98, 0.70, 0.22), "الاهتزاز", "haptics")


static func _page_about(box: VBoxContainer) -> void:
	var c := _card(box)
	_info(c, "الاسم", "RivalStreet Phone")
	_info(c, "الإصدار", "1.0")
	_info(c, "المحرك", "Godot " + Engine.get_version_info().get("string", "4.7"))
	var r := _card(box)
	_action(r, "close", UI.DANGER, "إعادة ضبط إعدادات الهاتف", "يرجع كل شيء للوضع الافتراضي", func() -> void:
		PS.reset_all()
		_phone.call("_toast", "تمت إعادة الضبط")
		_show("main"))


# ------------------------------------------------------------------ wallpaper from the device gallery
static func _pick_wallpaper() -> void:
	var host: Node = _phone
	var dlg := FileDialog.new()
	dlg.use_native_dialog = true          # system picker (gallery on Android)
	dlg.access = FileDialog.ACCESS_FILESYSTEM
	dlg.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	dlg.filters = PackedStringArray(["*.png, *.jpg, *.jpeg, *.webp ; الصور"])
	dlg.title = "اختر صورة الخلفية"
	dlg.file_selected.connect(func(path: String) -> void:
		var ok := PS.import_wallpaper(path)
		_phone.call("_toast", "تم تطبيق الخلفية" if ok else "تعذر فتح هذه الصورة")
		dlg.queue_free())
	dlg.canceled.connect(dlg.queue_free)
	host.add_child(dlg)
	dlg.popup_centered_ratio(0.8)


# ------------------------------------------------------------------ widgets
static func _card(box: Control) -> VBoxContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", UI.box(UI.SURFACE_2, int(_d(20)), Color(1, 1, 1, 0.05), 1, int(_d(12)), int(_d(8))))
	box.add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", int(_d(4)))
	p.add_child(v)
	return v


static func _chip(icon: String, color: Color, size: float = 38) -> Control:
	var p := Panel.new()
	p.custom_minimum_size = Vector2(_d(size), _d(size))
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	p.add_theme_stylebox_override("panel", UI.box(color, int(_d(size * 0.32)), Color(0, 0, 0, 0), 0, 0, 0))
	var ic := Icons.make(icon, Vector2(_d(size * 0.58), _d(size * 0.58)), Color.WHITE)
	ic.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	ic.offset_left = -_d(size * 0.29); ic.offset_right = _d(size * 0.29); ic.offset_top = -_d(size * 0.29); ic.offset_bottom = _d(size * 0.29)
	ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(ic)
	return p


static func _row_base(parent: Control, icon: String, color: Color, title: String, sub: String) -> HBoxContainer:
	var r := HBoxContainer.new()
	r.add_theme_constant_override("separation", int(_d(12)))
	r.custom_minimum_size = Vector2(0, _d(52))
	parent.add_child(r)
	r.add_child(_chip(icon, color))
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.add_child(col)
	var t := UI.label(title, int(_d(16)), Color.WHITE, true)
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(t)
	if not sub.is_empty():
		var s := UI.label(sub, int(_d(12)), UI.MUTED)
		s.mouse_filter = Control.MOUSE_FILTER_IGNORE
		col.add_child(s)
	return r


static func _tap_overlay(row: Control, cb: Callable) -> void:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.flat = true
	b.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for st in ["normal", "hover", "focus", "disabled"]:
		b.add_theme_stylebox_override(st, StyleBoxEmpty.new())
	b.add_theme_stylebox_override("pressed", UI.box(Color(1, 1, 1, 0.07), int(_d(12)), Color(0, 0, 0, 0), 0, 0, 0))
	b.pressed.connect(func() -> void:
		_phone.call("feedback")
		cb.call())
	row.add_child(b)


static func _nav(parent: Control, icon: String, color: Color, title: String, sub: String, page: String) -> void:
	var r := _row_base(parent, icon, color, title, sub)
	var chev := Icons.make("back", Vector2(_d(18), _d(18)), UI.MUTED)
	chev.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	chev.scale = Vector2(-1, 1)
	chev.pivot_offset = Vector2(_d(9), _d(9))
	r.add_child(chev)
	_tap_overlay(r, func() -> void: _show(page))


static func _action(parent: Control, icon: String, color: Color, title: String, sub: String, cb: Callable) -> void:
	var r := _row_base(parent, icon, color, title, sub)
	_tap_overlay(r, cb)


static func _toggle(parent: Control, icon: String, color: Color, title: String, key: String) -> void:
	var r := _row_base(parent, icon, color, title, "")
	var on: bool = bool(PS.get_value(key))
	var track := Panel.new()
	track.custom_minimum_size = Vector2(_d(48), _d(28))
	track.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	r.add_child(track)
	var knob := Panel.new()
	knob.size = Vector2(_d(22), _d(22))
	knob.add_theme_stylebox_override("panel", UI.box(Color.WHITE, int(_d(11)), Color(0, 0, 0, 0), 0, 0, 0))
	track.add_child(knob)
	var paint := func(v: bool, animate: bool) -> void:
		track.add_theme_stylebox_override("panel", UI.box(PS.accent() if v else Color(0.32, 0.35, 0.42), int(_d(14)), Color(0, 0, 0, 0), 0, 0, 0))
		var x: float = _d(23) if v else _d(3)
		if animate:
			knob.create_tween().tween_property(knob, "position", Vector2(x, _d(3)), 0.14)
		else:
			knob.position = Vector2(x, _d(3))
	paint.call(on, false)
	_tap_overlay(r, func() -> void:
		on = not on
		paint.call(on, true)
		PS.set_value(key, on))


static func _slider(parent: Control, icon: String, color: Color, title: String, key: String, lo: float, hi: float) -> void:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", int(_d(2)))
	parent.add_child(v)
	_row_base(v, icon, color, title, "")
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = 0.01
	s.value = float(PS.get_value(key))
	s.custom_minimum_size = Vector2(0, _d(30))
	UI.slider_style(s, PS.accent())
	s.value_changed.connect(func(val: float) -> void: PS.set_value(key, val))
	v.add_child(s)


static func _info(parent: Control, k: String, val: String) -> void:
	var r := HBoxContainer.new()
	r.custom_minimum_size = Vector2(0, _d(38))
	parent.add_child(r)
	var a := UI.label(k, int(_d(15)), UI.MUTED)
	a.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r.add_child(a)
	r.add_child(UI.label(val, int(_d(15)), Color.WHITE, true))
