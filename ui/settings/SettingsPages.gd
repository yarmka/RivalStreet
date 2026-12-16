extends "res://ui/settings/SettingsGraphics.gd"


func _build_audio_page() -> Control:
	var pg := _make_page()
	var box: VBoxContainer = pg[1]
	_section(box, "مستويات الصوت")
	var c := _card(box)
	_row_slider(c, "الصوت العام", "vol_master", 0.0, 1.0, 0.01)
	_row_slider(c, "الموسيقى", "vol_music", 0.0, 1.0, 0.01, "pct", "ناقل الصوت: Music")
	_row_slider(c, "المؤثرات", "vol_sfx", 0.0, 1.0, 0.01, "pct", "ناقل الصوت: SFX")
	_row_slider(c, "الأصوات والدردشة الصوتية", "vol_voice", 0.0, 1.0, 0.01, "pct", "ناقل الصوت: Voice")
	_row_slider(c, "أصوات الواجهة", "vol_ui", 0.0, 1.0, 0.01, "pct", "ضغطات الأزرار — ناقل الصوت: UI")
	_row_toggle(c, "كتم كل الأصوات", "audio_mute")
	_section(box, "اختبار الصوت")
	var t := _card(box)
	var tr := HBoxContainer.new()
	tr.add_theme_constant_override("separation", 10)
	tr.custom_minimum_size = Vector2(0, 76)
	var names: Array[String] = ["الموسيقى", "المؤثرات", "الأصوات"]
	var buses: Array[String] = ["Music", "SFX", "Voice"]
	var freqs: Array[float] = [330.0, 523.0, 784.0]
	for i in range(3):
		var b := UI.button("تشغيل: " + names[i], UI.SURFACE_3, 20, 54)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		b.pressed.connect(_play_test.bind(buses[i], freqs[i]))
		tr.add_child(b)
	t.add_child(tr)
	box.add_child(UI.label("لتتأثر أصوات لعبتك بالمنزلقات: اجعل خاصية Bus في مشغلات الصوت Music أو SFX أو Voice.", 16, UI.MUTED))
	box.add_child(UI.spacer(30))
	return pg[0]


func _play_test(bus: String, freq: float) -> void:
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = 22050
	wav.stereo = false
	var n: int = int(22050.0 * 0.45)
	var bytes := PackedByteArray()
	bytes.resize(n * 2)
	for i in range(n):
		var env: float = sin(PI * float(i) / float(n))
		var s: int = int(sin(TAU * freq * float(i) / 22050.0) * env * 0.45 * 32767.0)
		bytes.encode_s16(i * 2, s)
	wav.data = bytes
	var p := AudioStreamPlayer.new()
	p.stream = wav
	p.bus = bus if AudioServer.get_bus_index(bus) != -1 else "Master"
	p.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(p)
	p.finished.connect(p.queue_free)
	p.play()


func _build_controls_page() -> Control:
	var pg := _make_page()
	var box: VBoxContainer = pg[1]
	_section(box, "الكاميرا")
	var c := _card(box)
	_row_slider(c, "حساسية النظر", "look_sens", 0.3, 2.5, 0.05, "x")
	_row_toggle(c, "عكس المحور الرأسي", "invert_y")
	_row_slider(c, "مجال الرؤية (FOV)", "fov_offset", -10.0, 20.0, 1.0, "deg")
	_row_slider(c, "بُعد الكاميرا", "cam_distance", 0.8, 1.6, 0.05, "x")
	_row_toggle(c, "اهتزاز الكاميرا عند الجري", "cam_bob")
	_row_toggle(c, "اهتزاز الكاميرا (هبوط، انفجار، إصابة، اصطدام)", "cam_shake")
	_row_slider(c, "شدة اهتزاز الكاميرا", "shake_intensity", 0.0, 1.5, 0.05, "x")
	_row_toggle(c, "خطوط السرعة أثناء القيادة", "speed_lines")
	_row_toggle(c, "تتبّع الكاميرا الناعم", "cam_follow")
	_section(box, "واجهة اللمس")
	var d := _card(box)
	_row_slider(d, "شفافية الأزرار", "hud_opacity", 0.3, 1.0, 0.05)
	_row_slider(d, "حجم الأزرار", "hud_scale", 0.7, 1.4, 0.05, "x")
	_row_toggle(d, "إعادة التعبئة التلقائية", "auto_reload", "عند فراغ المخزن (إيقافها: تضغط زر التلقيم بنفسك)")
	_row_toggle(d, "إظهار زر القفز المستقل", "jump_button", "القفز أيضاً بالضغط مرتين على زر الجري")
	_row_toggle(d, "إظهار الخريطة المصغّرة", "show_minimap")
	_row_toggle(d, "اهتزاز الجهاز عند اللمس", "haptics")
	_section(box, "المدرعة")
	var tg := _card(box)
	_row_toggle(tg, "التتبّع التلقائي للرشاش", "armor_autotrack", "إذا أُغلق: الرشاش يصوّب فقط على المكان اللي تشوفه الكاميرا")
	_row_toggle(tg, "كاميرا حرة للمدرعة", "armor_free_cam", "الكاميرا تمشي مع المدرعة وتظل على اتجاهك، تحركها بالسحب")
	box.add_child(UI.spacer(30))
	return pg[0]


## Admin-only section (server state, not a personal setting): turn the phone map off for every player.
## The state lives in world/AdminState.gd; the server re-checks the permission, so hiding this section is only for looks.
func _build_admin_section(box: VBoxContainer) -> void:
	_admin_box = VBoxContainer.new()
	_admin_box.add_theme_constant_override("separation", 10)
	box.add_child(_admin_box)
	_section(_admin_box, "المسؤول")
	var card := _card(_admin_box)
	var h := _row_frame(card, "تعطيل الخريطة لجميع اللاعبين", "تختفي الخريطة من الهاتف ولا تُفتح عند أي لاعب")
	_admin_map_toggle = CheckButton.new()
	_admin_map_toggle.focus_mode = Control.FOCUS_NONE
	_admin_map_toggle.custom_minimum_size = Vector2(90, 48)
	_admin_map_toggle.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_admin_map_toggle.toggled.connect(func(on: bool) -> void:
		var adm: Node = get_tree().get_first_node_in_group("admin_state")
		if adm != null and adm.has_method("set_map_disabled"):
			adm.call("set_map_disabled", on))
	h.add_child(_admin_map_toggle)
	var h2 := _row_frame(card, "إيقاف وإخفاء جميع الـ NPC", "المشاة والسيارات الآلية تتوقف وتختفي من العالم عند جميع اللاعبين في الروم")
	_admin_npc_toggle = CheckButton.new()
	_admin_npc_toggle.focus_mode = Control.FOCUS_NONE
	_admin_npc_toggle.custom_minimum_size = Vector2(90, 48)
	_admin_npc_toggle.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_admin_npc_toggle.toggled.connect(func(on: bool) -> void:
		var adm2: Node = get_tree().get_first_node_in_group("admin_state")
		if adm2 != null and adm2.has_method("set_npcs_disabled"):
			adm2.call("set_npcs_disabled", on))
	h2.add_child(_admin_npc_toggle)
	_row_toggle(card, "زر الإطفاء (قياس الأداء)", "admin_kill_button", "يظهر زر على الشاشة تطفي منه أي جزء بالكامل")
	_refreshers.append(_refresh_admin_section)
	_admin_box.visible = false
	# follow the server: a state change or a change of the admin flag updates the switch while the screen is open
	var adm: Node = get_tree().get_first_node_in_group("admin_state")
	if adm != null:
		if adm.has_signal("map_disabled_changed"):
			adm.connect("map_disabled_changed", func(_v: bool) -> void: _refresh_admin_section())
		if adm.has_signal("npcs_disabled_changed"):
			adm.connect("npcs_disabled_changed", func(_v: bool) -> void: _refresh_admin_section())
		if adm.has_signal("admin_changed"):
			adm.connect("admin_changed", func(_v: bool) -> void: _refresh_admin_section())


## Shows the section only to admins and makes the switch show the real (server) state.
func _refresh_admin_section() -> void:
	if _admin_box == null or _admin_map_toggle == null:
		return
	var adm: Node = get_tree().get_first_node_in_group("admin_state")
	var allowed: bool = adm != null and adm.has_method("is_admin") and bool(adm.call("is_admin"))
	_admin_box.visible = allowed
	if allowed:
		_admin_map_toggle.set_pressed_no_signal(bool(adm.get("map_disabled")))
		if _admin_npc_toggle != null:
			_admin_npc_toggle.set_pressed_no_signal(bool(adm.get("npcs_disabled")))


## "التحديثات": فحص يدوي. الفحص التلقائي يصير مرة وحدة عند بداية اللعبة (boot/UpdateManager.gd).
func _build_update_section(box: VBoxContainer) -> void:
	_section(box, "التحديثات")
	var c := _card(box)
	var h := _row_frame(c, "البحث عن تحديث", "اللعبة تبحث عن تحديث تلقائياً عند الدخول فقط")
	var status := UI.label("", 15, UI.MUTED)
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	(h.get_child(0) as VBoxContainer).add_child(status)
	var b := Button.new()
	b.text = "فحص التحديثات"
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(190, 48)
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	UI.style_button(b, UI.ACCENT, 14)
	h.add_child(b)
	var state: Dictionary = {"linked": false}
	var get_um := func() -> Node:
		var um: Node = get_tree().get_first_node_in_group("update_manager") if is_inside_tree() else null
		if um != null and not bool(state["linked"]):
			state["linked"] = true
			um.connect("status_changed", func(t: String, kind: String) -> void:
				if not is_instance_valid(status):
					return
				status.text = t
				status.add_theme_color_override("font_color", UI.MUTED if kind == "info" else (Color(0.55, 0.90, 0.65) if kind == "ok" else Color(1.0, 0.45, 0.45))))
		return um
	b.pressed.connect(func() -> void:
		var um: Node = get_um.call()
		if um == null:
			status.text = "نظام التحديثات غير متوفر"
			return
		if not bool(um.call("is_supported")):
			status.text = "التحديثات تشتغل على أندرويد فقط"
			return
		if bool(um.get("busy")):
			return
		um.call("check_manual"))
	_refreshers.append(func() -> void:
		var um: Node = get_um.call()
		if um != null and bool(um.call("is_supported")) and String(um.get("last_status")) == "":
			status.text = "رقم الإصدار الحالي: %d" % int(um.call("installed_code"))
			status.add_theme_color_override("font_color", UI.MUTED))


func _build_game_page() -> Control:
	var pg := _make_page()
	var box: VBoxContainer = pg[1]
	_section(box, "الدردشة والهاتف")
	var c := _card(box)
	_row_toggle(c, "تفعيل الدردشة", "chat_enabled")
	_row_slider(c, "شفافية رسائل الدردشة", "chat_opacity", 0.3, 1.0, 0.05)
	_row_toggle(c, "إشعارات الهاتف", "phone_notifications", "رسائل ومكالمات تصلك داخل اللعبة")
	_build_admin_section(box)
	_build_update_section(box)
	_section(box, "حول")
	var a := _card(box)
	var info := UI.label("RivalStreet\nGodot 4.7 — الإعدادات تحفظ تلقائياً في user://game_settings.cfg", 18, UI.MUTED)
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info.custom_minimum_size = Vector2(0, 80)
	a.add_child(info)
	box.add_child(UI.spacer(30))
	return pg[0]


## تبويب "الأخطاء": كل أخطاء وتحذيرات اللعبة (boot/ErrorLog.gd). زر الحفظ يكتب الملف "logs rivalstreet.txt" في التنزيلات.
func _build_errors_page() -> Control:
	var pg := _make_page()
	var box: VBoxContainer = pg[1]
	_section(box, "سجل أخطاء اللعبة")
	var c := _card(box)
	var counts := UI.label("", 20, UI.TEXT, true)
	counts.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	counts.custom_minimum_size = Vector2(0, 44)
	c.add_child(counts)
	var status := UI.label("الأخطاء والتحذيرات تتسجل تلقائياً من أول ما تفتح اللعبة", 15, UI.MUTED)
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	c.add_child(status)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	row.custom_minimum_size = Vector2(0, 66)
	var b_save := UI.button("حفظ السجل (logs rivalstreet)", UI.ACCENT, 20, 54)
	b_save.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b_save.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var b_clear := UI.button("مسح", UI.SURFACE_3, 20, 54)
	b_clear.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(b_save)
	row.add_child(b_clear)
	c.add_child(row)
	_section(box, "الأخطاء والتحذيرات (آخر 100 نوع هنا، والملف المحفوظ فيه كل شيء)")
	var lc := _card(box)
	var list := UI.label("", 14, UI.MUTED)
	list.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lc.add_child(list)
	var refresh := func() -> void:
		var d: Dictionary = ErrorLog.counts()
		counts.text = "الأخطاء: %d   |   التحذيرات: %d   |   أنواع مختلفة: %d" % [int(d["errors"]), int(d["warnings"]), int(d["unique"])]
		list.text = ErrorLog.recent_text(100)
	b_save.pressed.connect(func() -> void:
		status.text = ErrorLog.save_report()
		refresh.call())
	b_clear.pressed.connect(func() -> void:
		ErrorLog.clear()
		status.text = "تم مسح السجل"
		refresh.call())
	_refreshers.append(refresh)
	var tm := Timer.new()   # keeps the numbers live while the tab is open
	tm.wait_time = 1.0
	tm.autostart = true
	tm.process_mode = Node.PROCESS_MODE_ALWAYS
	tm.timeout.connect(func() -> void:
		if pg[0].is_visible_in_tree():
			refresh.call())
	pg[0].add_child(tm)
	box.add_child(UI.spacer(30))
	return pg[0]
