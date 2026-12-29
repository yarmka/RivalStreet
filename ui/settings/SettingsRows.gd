extends "res://ui/settings/SettingsLayout.gd"

const ToggleSwitch = preload("res://ui/settings/ToggleSwitch.gd")
const WrapRow = preload("res://ui/settings/WrapRow.gd")


func _section(parent: Control, text: String) -> void:
	# reference h2: accent2, 14 bold, followed by a line that fades out
	var m := MarginContainer.new()
	m.mouse_filter = Control.MOUSE_FILTER_IGNORE
	m.add_theme_constant_override("margin_left", 4)
	m.add_theme_constant_override("margin_right", 4)
	m.add_theme_constant_override("margin_top", 4 if parent.get_child_count() == 0 else 22)
	m.add_theme_constant_override("margin_bottom", 10)
	m.set_meta("first", parent.get_child_count() == 0)
	_reg("h2m", m)
	var h := HBoxContainer.new()
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_theme_constant_override("separation", 10)
	var l := UI.rlabel(text, 14, UI.REF_ACCENT2, 700)
	_reg("h2", l)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	h.add_child(l)
	var g := Gradient.new()
	g.set_color(0, UI.REF_LINE)
	g.set_color(1, Color(1, 1, 1, 0.0))
	var gt := GradientTexture2D.new()
	gt.gradient = g
	gt.width = 128
	gt.height = 1
	gt.fill_from = Vector2(0, 0)
	gt.fill_to = Vector2(1, 0)
	var line := TextureRect.new()
	line.texture = gt
	line.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	line.stretch_mode = TextureRect.STRETCH_SCALE
	line.custom_minimum_size = Vector2(0, 1)
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(line)
	m.add_child(h)
	parent.add_child(m)


func _card(parent: Control) -> VBoxContainer:
	var pc := PanelContainer.new()
	pc.mouse_filter = Control.MOUSE_FILTER_PASS
	pc.add_theme_stylebox_override("panel", UI.box(UI.REF_CARD, 20, UI.REF_LINE, 1, 18, 4))
	parent.add_child(pc)
	_reg("cards", pc)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 0)
	pc.add_child(v)
	return v


## One row: 14px padding top and bottom, min height 64 (the MarginContainer is what the card sees, the returned HBox is where callers add controls).
func _row_frame(parent: Control, text: String, hint: String = "") -> Container:
	var m := MarginContainer.new()
	m.mouse_filter = Control.MOUSE_FILTER_PASS
	m.add_theme_constant_override("margin_top", 14)
	m.add_theme_constant_override("margin_bottom", 14)
	var h := WrapRow.new()   # one line while it fits, controls drop under the label on narrow rows (reference .row{flex-wrap:wrap})
	h.custom_minimum_size = Vector2(0, 36)
	h.gap = 16.0
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	col.custom_minimum_size = Vector2(120, 0)
	col.add_theme_constant_override("separation", 2)
	var tl: Label = _wrap_label(UI.rlabel(text, 16, UI.REF_TEXT, 600))
	col.add_child(tl)
	_reg("titles", tl)
	if not hint.is_empty():
		var hl: Label = _wrap_label(UI.rlabel(hint, 13, UI.REF_MUTED, 500))
		col.add_child(hl)
		_reg("hints", hl)
	h.add_child(col)
	m.add_child(h)
	parent.add_child(m)
	_reg("rowm", m)
	_reg("rowh", h)
	return h


## A label without autowrap is as wide as its whole text: one long hint made the page wider than the screen and pushed the preview out of view.
func _wrap_label(l: Label) -> Label:
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.custom_minimum_size = Vector2(100, 0)
	return l


func _divider(parent: Control) -> void:
	var d := ColorRect.new()
	d.color = UI.REF_LINE
	d.custom_minimum_size = Vector2(0, 1)
	d.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(d)


func _fmt(kind: String, v: float) -> String:
	match kind:
		"pct":
			return "%d%%" % int(round(v * 100.0))
		"m":
			return "%d م" % int(round(v))
		"deg":
			return "%+d°" % int(round(v))
		"x":
			return "%.2f×" % v
		_:
			return "%.2f" % v


## Shows the value really applied when CrashGuard is holding a setting below what the slider says.
func _capped_note(kind: String, key: String, v: float) -> String:
	if key != "view_distance":
		return ""
	var real: float = float(GS.eff(key))
	return "" if real >= v else " (%s)" % _fmt(kind, real)


func _row_slider(parent: Control, text: String, key: String, lo: float, hi: float, step: float, kind: String = "pct", hint: String = "") -> void:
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
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.custom_minimum_size = Vector2(200, 44)
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	s.focus_mode = Control.FOCUS_NONE
	UI.ref_slider_style(s)
	s.value = float(GS.get_value(key))
	val.text = _fmt(kind, s.value)
	s.value_changed.connect(func(v: float) -> void:
		GS.set_value(key, v)
		_changed(key)
		val.text = _fmt(kind, v) + _capped_note(kind, key, v))
	h.add_child(s)
	h.add_child(val_box)
	_refreshers.append(func() -> void:
		s.set_value_no_signal(float(GS.get_value(key)))
		val.text = _fmt(kind, s.value))


func _row_toggle(parent: Control, text: String, key: String, hint: String = "") -> void:
	if parent.get_child_count() > 0:
		_divider(parent)
	var h := _row_frame(parent, text, hint)
	var c := ToggleSwitch.new()
	c.button_pressed = bool(GS.get_value(key))
	c.toggled.connect(func(on: bool) -> void:
		GS.set_value(key, on)
		_changed(key))
	h.add_child(c)
	_refreshers.append(func() -> void: c.set_pressed_no_signal(bool(GS.get_value(key))))


## Performance recording: one start/stop button and one save button. The recorder is silent (no render measuring), it only keeps
## frame times in memory; the file is written when "حفظ" is pressed (PerfRecord.gd / PerfReport.gd).
func _row_perf_record(parent: Control) -> void:
	_divider(parent)
	var h := _row_frame(parent, "تسجيل الأداء", "ابدأ التسجيل، اقفل الإعدادات والعب عادي بدون أي اختبار. لما تخلص افتح الإعدادات واضغط حفظ: يوقف ويكتب كل سجلات الأداء في ملف واحد")
	var status := UI.rlabel("", 13, UI.REF_MUTED)
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status.add_theme_font_override("font", UI.font_w(500))
	status.add_theme_font_size_override("font_size", 13)
	(h.get_child(0) as VBoxContainer).add_child(status)
	var state: Dictionary = {"linked": false}
	var b_rec := UI.ref_button("ابدأ التسجيل", "primary")
	var b_save := UI.ref_button("حفظ", "sec")
	var get_logger := func() -> Node:
		var lg: Node = get_tree().get_first_node_in_group("perf_logger") if is_inside_tree() else null
		if lg != null and not bool(state["linked"]):
			state["linked"] = true
			lg.connect("status_changed", func(m: String) -> void:
				if is_instance_valid(status):
					status.text = m)
		return lg
	var refresh := func() -> void:
		var lg: Node = get_logger.call()
		if lg == null:
			status.text = "PerfLogger غير موجود في main.tscn"
			return
		var rec: bool = bool(lg.call("is_recording"))
		b_rec.text = "أوقف التسجيل" if rec else "ابدأ التسجيل"
		UI.ref_button_style(b_rec, "red" if rec else "primary")
		b_save.disabled = not (rec or bool(lg.call("has_recording")))
		b_save.modulate.a = 0.4 if b_save.disabled else 1.0
		if String(lg.get("last_status")) != "":
			status.text = String(lg.get("last_status"))
		else:
			status.text = "جاهز. ابدأ التسجيل ثم العب"
	b_rec.custom_minimum_size = Vector2(150, 40)
	b_rec.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	b_rec.pressed.connect(func() -> void:
		var lg: Node = get_logger.call()
		if lg == null:
			return
		if bool(lg.call("is_testing")):
			status.text = "اختبار GPU شغّال، انتظر ينتهي"
			return
		var was_rec: bool = bool(lg.call("is_recording"))
		lg.call("toggle_recording")
		refresh.call()
		if not was_rec and bool(lg.call("is_recording")):
			close())   # التسجيل يبدأ والإعدادات تتقفل عشان تلعب
	h.add_child(b_rec)
	var b_path: Button = Button.new()
	b_path.text = "مسار آلي"
	UI.ref_button_style(b_path, "primary")
	b_path.custom_minimum_size = Vector2(110, 40)
	b_path.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	b_path.pressed.connect(func() -> void:
		var lg: Node = get_logger.call()
		if lg != null and not bool(lg.call("is_recording")):
			lg.call("start_path")
			if bool(lg.call("is_recording")):
				close())
	h.add_child(b_path)
	b_save.custom_minimum_size = Vector2(90, 40)
	b_save.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	b_save.pressed.connect(func() -> void:
		var lg: Node = get_logger.call()
		if lg != null:
			lg.call("download_log")
		refresh.call())
	h.add_child(b_save)
	_refreshers.append(refresh)


## GPU test: the only test. Closes the settings, counts down, turns every item off one by one and measures its GPU cost
## (see PerfLogger.run_gpu_scan). It never starts by itself: only this button starts it.
func _row_gpu_scan(parent: Control) -> void:
	_divider(parent)
	var h := _row_frame(parent, "اختبار GPU (3-6 دقائق)", "يطفي كل شيدر ومجسم وضوء وإعداد رندر حبة حبة ويقيس كلفته على كرت الشاشة، ثم يحفظ النتيجة في ملف. بعد الضغط عندك 10 ثواني تقف فيها في مكان اللاق")
	var b := UI.ref_button("ابدأ اختبار GPU", "sec")
	b.custom_minimum_size = Vector2(170, 40)
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	b.pressed.connect(func() -> void:
		var lg: Node = get_tree().get_first_node_in_group("perf_logger")
		if lg == null or bool(lg.call("is_testing")) or bool(lg.call("is_recording")):
			return
		close()
		lg.call("run_gpu_scan"))
	h.add_child(b)


## Row of mutually exclusive buttons. `values` are what is stored (int); `labels` what is shown.
func _row_segment(parent: Control, text: String, key: String, labels: Array, values: Array, hint: String = "") -> void:
	if parent.get_child_count() > 0:
		_divider(parent)
	var h := _row_frame(parent, text, hint)
	h.set_meta("wrapable", true)
	var seg := HFlowContainer.new()   # wraps to a second line on a narrow screen instead of widening the page
	seg.add_theme_constant_override("h_separation", 6)
	seg.add_theme_constant_override("v_separation", 6)
	seg.alignment = FlowContainer.ALIGNMENT_END
	seg.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	seg.size_flags_stretch_ratio = 2.0
	seg.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var buttons: Array[Button] = []
	for i in range(labels.size()):
		var b := UI.ref_button(String(labels[i]), "seg", 14, 40)
		b.add_theme_font_override("font", UI.font_w(600))
		b.custom_minimum_size = Vector2(52, 40)
		_reg("segs", b)
		var value: Variant = values[i]
		b.pressed.connect(func() -> void:
			GS.set_value(key, value)
			_changed(key)
			_restyle_segment(buttons, values, key))
		seg.add_child(b)
		buttons.append(b)
	h.add_child(seg)
	_restyle_segment(buttons, values, key)
	_refreshers.append(func() -> void: _restyle_segment(buttons, values, key))


func _restyle_segment(buttons: Array[Button], values: Array, key: String) -> void:
	var cur: Variant = GS.get_value(key)
	for i in range(buttons.size()):
		UI.ref_button_style(buttons[i], "seg_on" if values[i] == cur else "seg")
