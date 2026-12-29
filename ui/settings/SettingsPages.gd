extends "res://ui/settings/SettingsGraphics.gd"


const WaveSlider = preload("res://ui/settings/WaveSlider.gd")
const TONE_LEN: float = 0.45

var _tone_key: String = ""        # settings key of the bus being tested ("" = no test tone playing)
var _tone_t0: int = 0
var _tone_bus_ok: bool = true


func _build_audio_page() -> Control:
	var pg := _make_page()
	var box: VBoxContainer = pg[1]
	_section(box, "مستويات الصوت")
	var c := _card(box)
	_row_wave_slider(c, "الصوت العام", "vol_master")
	_row_wave_slider(c, "الموسيقى", "vol_music", "ناقل الصوت: Music")
	_row_wave_slider(c, "المؤثرات", "vol_sfx", "ناقل الصوت: SFX")
	_row_wave_slider(c, "الأصوات والدردشة الصوتية", "vol_voice", "ناقل الصوت: Voice")
	_row_wave_slider(c, "أصوات الواجهة", "vol_ui", "ضغطات الأزرار — ناقل الصوت: UI")
	_row_toggle(c, "كتم كل الأصوات", "audio_mute")
	_section(box, "اختبار الصوت")
	var t := _card(box)
	var tm := MarginContainer.new()
	tm.mouse_filter = Control.MOUSE_FILTER_PASS
	tm.add_theme_constant_override("margin_top", 14)
	tm.add_theme_constant_override("margin_bottom", 14)
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 10)
	var names: Array[String] = ["الموسيقى", "المؤثرات", "الأصوات"]
	var buses: Array[String] = ["Music", "SFX", "Voice"]
	var keys: Array[String] = ["vol_music", "vol_sfx", "vol_voice"]
	var freqs: Array[float] = [330.0, 523.0, 784.0]
	for i in range(3):
		var b := UI.ref_button("تشغيل: " + names[i], "sec", 14, 42)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(_play_test.bind(buses[i], keys[i], freqs[i]))
		grid.add_child(b)
	tm.add_child(grid)
	t.add_child(tm)
	_note(box, "لتتأثر أصوات لعبتك بالمنزلقات: اجعل خاصية Bus في مشغلات الصوت Music أو SFX أو Voice.")
	box.add_child(UI.spacer(30))
	return pg[0]


## Reference .note: muted, 13px, margin 12px 4px.
func _note(parent: Control, text: String) -> void:
	var m := MarginContainer.new()
	m.mouse_filter = Control.MOUSE_FILTER_IGNORE
	m.add_theme_constant_override("margin_left", 4)
	m.add_theme_constant_override("margin_right", 4)
	m.add_theme_constant_override("margin_top", 12)
	m.add_theme_constant_override("margin_bottom", 12)
	var l := UI.rlabel(text, 13, UI.REF_MUTED, 500)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.custom_minimum_size = Vector2(100, 0)
	m.add_child(l)
	parent.add_child(m)


## Volume row: same as _row_slider but the slider is a WaveSlider (real HSlider inside, waves drawn on top).
func _row_wave_slider(parent: Control, text: String, key: String, hint: String = "") -> void:
	if parent.get_child_count() > 0:
		_divider(parent)
	var h := _row_frame(parent, text, hint)
	var val := UI.rlabel("", 14, UI.REF_VAL_TEXT, 700)
	val.custom_minimum_size = Vector2(44, 0)
	val.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_reg("vals", val)
	h.set_meta("wrapable", true)
	var val_box := PanelContainer.new()
	_reg("valboxes", val_box)
	val_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	val_box.custom_minimum_size = Vector2(64, 0)
	val_box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	val_box.add_theme_stylebox_override("panel", UI.box(UI.REF_CARD2, 10, Color(0, 0, 0, 0), 0, 10, 4))
	val_box.add_child(val)
	var ws: Control = WaveSlider.new(key, 0.0, 1.0, 0.01)
	ws.custom_minimum_size = Vector2(160, 54)
	ws.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ws.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	ws.set("hot_getter", Callable(self, "_wave_hot"))
	ws.set("muted_getter", func() -> bool: return bool(GS.get_value("audio_mute")))
	var s: HSlider = ws.get("slider")
	s.value = float(GS.get_value(key))
	val.text = _fmt("pct", s.value)
	s.value_changed.connect(func(v: float) -> void:
		GS.set_value(key, v)
		_changed(key)
		val.text = _fmt("pct", v))
	h.add_child(ws)
	h.add_child(val_box)
	_refreshers.append(func() -> void:
		s.set_value_no_signal(float(GS.get_value(key)))
		val.text = _fmt("pct", s.value))


## 0..1 loudness of the running test tone for the slider `key` (the master slider reacts to every test, like the reference).
## Computed from the tone's own envelope x the real volumes, so no analyzer bus is needed.
func _wave_hot(key: String) -> float:
	if _tone_key.is_empty():
		return 0.0
	var t: float = float(Time.get_ticks_msec() - _tone_t0) / 1000.0
	if t >= TONE_LEN:
		_tone_key = ""
		return 0.0
	if key != _tone_key and key != "vol_master":
		return 0.0
	if bool(GS.get_value("audio_mute")):
		return 0.0
	var gain: float = float(GS.get_value("vol_master"))
	if _tone_bus_ok:
		gain *= float(GS.get_value(_tone_key))
	var amp: float = 0.45 * sin(PI * t / TONE_LEN) * gain
	return minf(1.0, amp * 0.7071 * 3.2)


func _play_test(bus: String, key: String, freq: float) -> void:
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = 22050
	wav.stereo = false
	var n: int = int(22050.0 * TONE_LEN)
	var bytes := PackedByteArray()
	bytes.resize(n * 2)
	for i in range(n):
		var env: float = sin(PI * float(i) / float(n))
		var s: int = int(sin(TAU * freq * float(i) / 22050.0) * env * 0.45 * 32767.0)
		bytes.encode_s16(i * 2, s)
	wav.data = bytes
	var p := AudioStreamPlayer.new()
	p.stream = wav
	_tone_bus_ok = AudioServer.get_bus_index(bus) != -1
	p.bus = bus if _tone_bus_ok else "Master"
	p.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(p)
	p.finished.connect(p.queue_free)
	p.play()
	_tone_key = key
	_tone_t0 = Time.get_ticks_msec()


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


## Admin-only section (server state, not a personal setting): stop the NPCs for every player.
## The state lives in world/AdminState.gd; the server re-checks the permission, so hiding this section is only for looks.
func _build_admin_section(box: VBoxContainer) -> void:
	_admin_box = VBoxContainer.new()
	_admin_box.add_theme_constant_override("separation", 10)
	box.add_child(_admin_box)
	_section(_admin_box, "المسؤول")
	var card := _card(_admin_box)
	var h2 := _row_frame(card, "إيقاف وإخفاء جميع الـ NPC", "المشاة والسيارات الآلية تتوقف وتختفي من العالم عند جميع اللاعبين في الروم")
	_admin_npc_toggle = ToggleSwitch.new()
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
		if adm.has_signal("npcs_disabled_changed"):
			adm.connect("npcs_disabled_changed", func(_v: bool) -> void: _refresh_admin_section())
		if adm.has_signal("admin_changed"):
			adm.connect("admin_changed", func(_v: bool) -> void: _refresh_admin_section())


## Shows the section only to admins and makes the switch show the real (server) state.
func _refresh_admin_section() -> void:
	if _admin_box == null or _admin_npc_toggle == null:
		return
	var adm: Node = get_tree().get_first_node_in_group("admin_state")
	var allowed: bool = adm != null and adm.has_method("is_admin") and bool(adm.call("is_admin"))
	_admin_box.visible = allowed
	if allowed:
		_admin_npc_toggle.set_pressed_no_signal(bool(adm.get("npcs_disabled")))


## "التحديثات": فحص يدوي. الفحص التلقائي يصير مرة وحدة عند بداية اللعبة (boot/UpdateManager.gd).
func _build_update_section(box: VBoxContainer) -> void:
	_section(box, "التحديثات")
	var c := _card(box)
	var h := _row_frame(c, "البحث عن تحديث", "اللعبة تبحث عن تحديث تلقائياً عند الدخول فقط")
	var status := UI.rlabel("", 13, UI.REF_MUTED, 500)
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	(h.get_child(0) as VBoxContainer).add_child(status)
	var b := UI.ref_button("فحص التحديثات", "primary")
	b.custom_minimum_size = Vector2(150, 40)
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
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
				status.add_theme_color_override("font_color", UI.REF_MUTED if kind == "info" else (UI.REF_OK if kind == "ok" else UI.REF_DANGER)))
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
			status.add_theme_color_override("font_color", UI.REF_MUTED))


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
	_row_frame(a, "RivalStreet", "Godot 4.8 — الإعدادات تحفظ تلقائياً في user://game_settings.cfg")
	box.add_child(UI.spacer(30))
	return pg[0]


## تبويب "الأخطاء": كل أخطاء وتحذيرات اللعبة (boot/ErrorLog.gd). زر الحفظ يكتب الملف "logs rivalstreet.txt" في التنزيلات.
func _build_errors_page() -> Control:
	var pg := _make_page()
	var box: VBoxContainer = pg[1]
	_section(box, "سجل أخطاء اللعبة")
	var c := _card(box)
	var h := _row_frame(c, "", "الأخطاء والتحذيرات تتسجل تلقائياً من أول ما تفتح اللعبة")   # reference: bold counter + status line
	var col: VBoxContainer = h.get_child(0) as VBoxContainer
	var counts: Label = col.get_child(0) as Label
	var status: Label = col.get_child(1) as Label
	var b_save := UI.ref_button("حفظ السجل (logs rivalstreet)", "primary")
	b_save.custom_minimum_size = Vector2(0, 40)
	b_save.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var b_clear := UI.ref_button("مسح", "sec")
	b_clear.custom_minimum_size = Vector2(0, 40)
	b_clear.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(b_save)
	h.add_child(b_clear)
	h.set_meta("wrapable", true)
	_section(box, "الأخطاء والتحذيرات (آخر 100 نوع هنا، والملف المحفوظ فيه كل شيء)")
	var lc := _card(box)
	# reference .err: monospace 12 / line-height 1.7, #aab6ca, padding 12px 0, max-height 320 with its own scroll, left-to-right
	var mono := SystemFont.new()
	mono.font_names = PackedStringArray(["ui-monospace", "Consolas", "Menlo", "monospace"])
	var lm := MarginContainer.new()
	lm.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lm.add_theme_constant_override("margin_top", 12)
	lm.add_theme_constant_override("margin_bottom", 12)
	var list := Label.new()
	list.add_theme_font_override("font", mono)
	list.add_theme_font_size_override("font_size", 12)
	list.add_theme_constant_override("line_spacing", 8)
	list.add_theme_color_override("font_color", Color(0.666667, 0.713725, 0.792157, 1.0))
	list.layout_direction = Control.LAYOUT_DIRECTION_LTR
	list.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	list.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lm.add_child(list)
	lm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lc.add_child(lm)
	var sc := ScrollContainer.new()   # only used while the text is taller than 320 (a nested scroll would otherwise steal the page swipe)
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.custom_minimum_size = Vector2(0, 320)
	sc.visible = false
	lc.add_child(sc)
	var refresh := func() -> void:
		var d: Dictionary = ErrorLog.counts()
		counts.text = "الأخطاء: %d   |   التحذيرات: %d   |   أنواع مختلفة: %d" % [int(d["errors"]), int(d["warnings"]), int(d["unique"])]
		list.text = ErrorLog.recent_text(100)
		var need: float = list.get_minimum_size().y + 24.0
		if list.get_line_count() > 0 and list.size.x > 0.0:
			need = float(list.get_line_count()) * (12.0 + 8.0 + 4.0) + 24.0
		if need > 320.0 and lm.get_parent() != sc:
			lm.reparent(sc, false)
			sc.visible = true
		elif need <= 320.0 and lm.get_parent() == sc:
			lm.reparent(lc, false)
			sc.visible = false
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
