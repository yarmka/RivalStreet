extends "res://ui/main_menu/MenuGame.gd"


# ───────────────────────────── LAN: إنشاء روم والانضمام ─────────────────────────────

func _field(ph: String, secret := false) -> LineEdit:
	var e := LineEdit.new()
	e.placeholder_text = ph
	e.secret = secret
	e.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	e.add_theme_font_override("font", _font)
	e.add_theme_font_size_override("font_size", int(26 * _k))
	e.add_theme_stylebox_override("normal", _style(Color(1, 1, 1, 0.09), 22))
	e.add_theme_stylebox_override("focus", _style(Color(1, 1, 1, 0.16), 22))
	return e


func _close_overlay() -> void:
	if is_instance_valid(_overlay):
		UiFx.fade_out_free(_overlay)
	_overlay = null


func _make_overlay(title: String, h: float) -> Control:
	_close_overlay()
	_overlay = Control.new()
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.add_child(_overlay)
	var dim := ColorRect.new()
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.color = Color(0, 0, 0, 0.7)
	_overlay.add_child(dim)
	var box := Panel.new()
	box.add_theme_stylebox_override("panel", _style(Color(0.09, 0.10, 0.14, 1.0), 36))
	_place(box, 480, (REF_H - h) * 0.5, 640, h, _overlay)
	_place(_label(title, 34, TEXT), 480, (REF_H - h) * 0.5 + 14, 640, 64, _overlay)
	UiFx.overlay_in.call_deferred(_overlay)
	return _overlay


func _open_create_room() -> void:
	var o := _make_overlay("إنشاء روم", 520)
	var y := (REF_H - 520) * 0.5
	var name_e := _field("اسم الروم")
	name_e.text = "روم " + PP.player_name
	_place(name_e, 520, y + 94, 560, 64, o)
	var priv := CheckButton.new()
	priv.text = "روم خاص (كلمة مرور)"
	priv.focus_mode = Control.FOCUS_NONE
	priv.layout_direction = Control.LAYOUT_DIRECTION_LTR
	priv.add_theme_font_override("font", _font)
	priv.add_theme_font_size_override("font_size", int(24 * _k))
	_place(priv, 520, y + 178, 560, 56, o)
	var pw := _field("كلمة المرور", true)
	pw.visible = false
	_place(pw, 520, y + 250, 560, 64, o)
	priv.toggled.connect(func(on: bool): pw.visible = on)
	var ok := Button.new()
	ok.text = "إنشاء"
	ok.focus_mode = Control.FOCUS_NONE
	ok.add_theme_font_override("font", _font)
	ok.add_theme_font_size_override("font_size", int(28 * _k))
	for st in ["font_color", "font_hover_color", "font_pressed_color"]:
		ok.add_theme_color_override(st, INK)
	ok.add_theme_stylebox_override("normal", _style(LAVENDER, 34))
	ok.add_theme_stylebox_override("hover", _style(LAVENDER.lightened(0.06), 34))
	ok.add_theme_stylebox_override("pressed", _style(LAVENDER.darkened(0.14), 34))
	ok.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	_place(ok, 740, y + 400, 340, 78, o)
	var cancel := _flat_button("إلغاء", 26)
	_place(cancel, 520, y + 400, 200, 78, o)
	cancel.pressed.connect(_close_overlay)
	ok.pressed.connect(func():
		var rn := name_e.text.strip_edges()
		if rn == "":
			_show_message("اكتب اسم الروم")
			return
		if priv.button_pressed and pw.text == "":
			_show_message("اكتب كلمة المرور أو الغِ خيار الخاص")
			return
		var pass_txt := pw.text if priv.button_pressed else ""
		if not _lan.host_room(rn, pass_txt, _selected_map, _player_limit, PP.player_name):
			_show_message("تعذر إنشاء الروم (المنفذ مشغول؟)")
			return
		_close_overlay()
		_start_selected_map())


func _try_join(r: Dictionary) -> void:
	if not bool(r.get("locked", false)):
		_begin_join(str(r.get("ip", "")), "", int(r.get("port", LanNet.GAME_PORT)))
		return
	var o := _make_overlay("روم خاص", 340)
	var y := (REF_H - 340) * 0.5
	var pw := _field("كلمة المرور", true)
	_place(pw, 520, y + 94, 560, 64, o)
	var ok := _flat_button("دخول", 28)
	_place(ok, 740, y + 200, 340, 78, o)
	var cancel := _flat_button("إلغاء", 26)
	_place(cancel, 520, y + 200, 200, 78, o)
	cancel.pressed.connect(_close_overlay)
	ok.pressed.connect(func():
		_close_overlay()
		_begin_join(str(r.get("ip", "")), pw.text, int(r.get("port", LanNet.GAME_PORT))))


const LAST_IP_PATH := "user://last_ip.txt"


func _load_last_ip() -> String:
	if FileAccess.file_exists(LAST_IP_PATH):
		return FileAccess.get_file_as_string(LAST_IP_PATH).strip_edges()
	return ""


func _save_last_ip(txt: String) -> void:
	var f := FileAccess.open(LAST_IP_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(txt)


## Join a room by typing the host's address ("192.168.1.5" or "192.168.1.5:24570"): for networks / hotspots that block the automatic room discovery.
func _open_ip_join() -> void:
	var o := _make_overlay("دخول بعنوان IP", 420)
	var y := (REF_H - 420) * 0.5
	var ip_e := _field("عنوان المضيف  مثال: 192.168.1.5")
	ip_e.text = _load_last_ip()
	_place(ip_e, 520, y + 94, 560, 64, o)
	var pw := _field("كلمة المرور (إن وجدت)", true)
	_place(pw, 520, y + 178, 560, 64, o)
	var ok := _flat_button("دخول", 28)
	_place(ok, 740, y + 300, 340, 78, o)
	var cancel := _flat_button("إلغاء", 26)
	_place(cancel, 520, y + 300, 200, 78, o)
	cancel.pressed.connect(_close_overlay)
	ok.pressed.connect(func():
		var txt := ip_e.text.strip_edges()
		var port: int = LanNet.GAME_PORT
		var host := txt
		if txt.count(":") == 1:   # "ip:port"
			var parts := txt.split(":")
			host = parts[0].strip_edges()
			port = int(parts[1])
		if not host.is_valid_ip_address() or port < 1024 or port > 65535:
			_show_message("اكتب عنوان IP صحيح (مثال 192.168.1.5)")
			return
		_save_last_ip(txt)
		_close_overlay()
		_begin_join(host, pw.text, port))


func _begin_join(ip: String, pw: String, port: int = 24565) -> void:
	_loading.open("جاري الاتصال بالروم", 0.0)
	_loading.set_progress(0.12)
	_lan.join_room(ip, pw, PP.player_name, port)
	await get_tree().create_timer(8.0, true).timeout
	if _loading.active and not _loading_map and not _started:
		_lan.leave()
		_fail_loading("انتهت مهلة الاتصال بالروم")


func _on_lan_joined(map_path: String) -> void:
	if not _map_allowed(map_path):
		_lan.leave()
		_fail_loading("هذا الروم على ماب اختبار خاص بالأدمن")
		return
	if map_path.begins_with("res://") and ResourceLoader.exists(map_path):
		_selected_map = map_path
	_start_selected_map(0.25)


## حركة دخول القائمة الرئيسية: المابات من اليسار، الوسط يطلع بتكبير، الشريط من اليمين.
func _play_intro() -> void:
	if not is_instance_valid(_page_main):
		return
	var i := 0
	for c in _page_main.get_children():
		if not (c is Control):
			continue
		var ctl := c as Control
		var d := minf(i * 0.045, 0.5)
		if ctl.anchor_right - ctl.anchor_left > 0.9:
			continue
		if ctl.anchor_left < 0.5:
			UiFx.slide_in(ctl, Vector2(-70, 0) * _k, d)
		else:
			UiFx.pop_in(ctl, 0.12 + d)
		i += 1
	if is_instance_valid(_nav):
		UiFx.slide_in(_nav, Vector2(120, 0) * _k, 0.1, 0.5)
