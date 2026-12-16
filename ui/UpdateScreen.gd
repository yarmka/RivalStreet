extends CanvasLayer
## واجهة التحديث: شاشة كاملة بالعرض. هذا الملف عرض فقط؛ المنطق في boot/UpdateManager.gd
## الأزرار ترسل signal action(name) بأحد الأسماء:
##   update / later / background / cancel / install / allow / retry
## info["changes"] = [{"type": "add"|"fix", "text": "..."}]  (الإضافات أخضر، الإصلاحات عنبري)

signal action(name: String)

const BG := Color(0.059, 0.067, 0.082)
const PANEL := Color(0.090, 0.102, 0.129)
const LINE := Color(0.149, 0.169, 0.212)
const TEXT := Color(0.933, 0.941, 0.957)
const MUTED := Color(0.561, 0.592, 0.659)
const LAV := Color(0.878, 0.871, 0.961)
const INK := Color(0.078, 0.082, 0.110)
const ADD := Color(0.298, 0.765, 0.541)
const FIX := Color(0.910, 0.663, 0.227)
const BAD := Color(0.898, 0.408, 0.420)


## أيقونات مرسومة بالكود (بدون صور ولا إيموجي)
class Icon extends Control:
	var kind := "plus"
	var color := Color.WHITE

	func _draw() -> void:
		var s := minf(size.x, size.y)
		var o := (size - Vector2(s, s)) * 0.5
		var u := s / 24.0
		var w := maxf(1.5, 2.0 * u)
		match kind:
			"plus":
				_frame(o, u, w)
				draw_line(o + Vector2(12, 7) * u, o + Vector2(12, 17) * u, color, w, true)
				draw_line(o + Vector2(7, 12) * u, o + Vector2(17, 12) * u, color, w, true)
			"fix":
				_frame(o, u, w)
				_tick(o, u, w)
			"ok":
				draw_arc(o + Vector2(12, 12) * u, 10.0 * u, 0.0, TAU, 48, color, w, true)
				_tick(o, u, w)
			"lock":
				draw_rect(Rect2(o + Vector2(4.5, 10.5) * u, Vector2(15, 10) * u), color, false, w)
				draw_arc(o + Vector2(12, 10.5) * u, 4.0 * u, PI, TAU, 16, color, w, true)
				draw_line(o + Vector2(12, 14.5) * u, o + Vector2(12, 17) * u, color, w, true)
			"warn":
				var pts := PackedVector2Array([o + Vector2(12, 3) * u, o + Vector2(21.5, 20) * u, o + Vector2(2.5, 20) * u, o + Vector2(12, 3) * u])
				draw_polyline(pts, color, w, true)
				draw_line(o + Vector2(12, 10) * u, o + Vector2(12, 15) * u, color, w, true)
				draw_circle(o + Vector2(12, 17.8) * u, 1.1 * u, color)

	func _frame(o: Vector2, u: float, w: float) -> void:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0, 0, 0, 0)
		sb.set_border_width_all(maxi(1, int(w)))
		sb.border_color = color
		sb.set_corner_radius_all(int(5.0 * u))
		sb.anti_aliasing = true
		draw_style_box(sb, Rect2(o + Vector2(2, 2) * u, Vector2(20, 20) * u))

	func _tick(o: Vector2, u: float, w: float) -> void:
		var pts := PackedVector2Array([o + Vector2(7.5, 12.5) * u, o + Vector2(10.6, 15.6) * u, o + Vector2(16.8, 8.8) * u])
		draw_polyline(pts, color, w, true)


var _k := 1.0
var _font: SystemFont
var _root: Control
var _tag: Label
var _title: Label
var _meta: VBoxContainer
var _msg: Label
var _buttons: VBoxContainer
var _content: Control
var _scrolls: Array = []
var _pct: Label
var _fill: Panel
var _bar: Control
var _detail: Label
var _shown := 0.0
var _target := 0.0
var _busy := false
var _t := 0.0


func _ready() -> void:
	layer = 310
	process_mode = Node.PROCESS_MODE_ALWAYS
	var vp := get_viewport().get_visible_rect().size
	_k = clampf(vp.y / 720.0, 0.5, 2.0)
	_font = SystemFont.new()
	_font.font_names = PackedStringArray(["Noto Sans Arabic UI", "Noto Sans Arabic", "Noto Naskh Arabic", "Roboto", "Arial"])
	_font.font_weight = 700

	_root = Control.new()
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.layout_direction = Control.LAYOUT_DIRECTION_RTL
	add_child(_root)

	var bg := ColorRect.new()
	bg.color = BG
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(bg)

	var row := HBoxContainer.new()
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.add_theme_constant_override("separation", 0)
	_root.add_child(row)

	# العمود الجانبي (يمين بسبب RTL)
	var side := PanelContainer.new()
	side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	side.size_flags_stretch_ratio = 34.0
	var ssb := _box(PANEL, 0, 36, 30)
	ssb.border_width_left = maxi(1, int(_k))
	ssb.border_color = LINE
	side.add_theme_stylebox_override("panel", ssb)
	row.add_child(side)

	var sv := VBoxContainer.new()
	sv.add_theme_constant_override("separation", int(14 * _k))
	side.add_child(sv)

	_tag = _label(14, MUTED)
	_tag.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	sv.add_child(_tag)
	_title = _label(34, TEXT)
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sv.add_child(_title)
	_meta = VBoxContainer.new()
	_meta.add_theme_constant_override("separation", 0)
	sv.add_child(_meta)
	_msg = _label(17, MUTED)
	_msg.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sv.add_child(_msg)
	var sp := Control.new()
	sp.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sv.add_child(sp)
	_buttons = VBoxContainer.new()
	_buttons.add_theme_constant_override("separation", int(10 * _k))
	sv.add_child(_buttons)

	_content = MarginContainer.new()
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.size_flags_stretch_ratio = 66.0
	row.add_child(_content)

	_root.modulate.a = 0.0
	create_tween().tween_property(_root, "modulate:a", 1.0, 0.2)


## المشروع مطفّي emulate_mouse_from_touch، فالأزرار تستلم اللمس من هنا (ويمنع وصول اللمس للشاشات اللي تحت).
func _input(event: InputEvent) -> void:
	if _root == null:
		return
	if event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		if not st.pressed:
			for c in _buttons.get_children():
				var b := c as Button
				if b != null and b.is_visible_in_tree() and not b.disabled and b.get_global_rect().has_point(st.position):
					b.pressed.emit()
					break
		get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag:
		var d := event as InputEventScreenDrag
		for sc in _scrolls:
			if is_instance_valid(sc) and sc.is_visible_in_tree() and sc.get_global_rect().has_point(d.position):
				sc.scroll_vertical -= int(d.relative.y)
		get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	if _bar == null or not is_instance_valid(_bar):
		return
	_t += delta
	if _busy:
		var pos := fmod(_t * 0.8, 1.3) - 0.3
		_fill.anchor_left = clampf(pos, 0.0, 1.0)
		_fill.anchor_right = clampf(pos + 0.3, 0.0, 1.0)
	else:
		_shown = lerpf(_shown, _target, 1.0 - exp(-delta * 10.0))
		_fill.anchor_left = 0.0
		_fill.anchor_right = clampf(_shown, 0.0, 1.0)
		if _pct != null and is_instance_valid(_pct):
			_pct.text = "%d%%" % int(round(_shown * 100.0))


# ───────────────────────────── الحالات ─────────────────────────────

func show_available(info: Dictionary, force: bool) -> void:
	var changes := _changes(info)
	var adds := changes.filter(func(c): return c["type"] == "add")
	var fixes := changes.filter(func(c): return c["type"] == "fix")
	var rows: Array = [["الإصدار", str(info.get("name", ""))]]
	var size_mb := float(info.get("size", 0)) / 1048576.0
	if size_mb > 0.0:
		rows.append(["الحجم", "%.0f ميجا" % size_mb])
	var saved_mb := float(info.get("resume_bytes", 0)) / 1048576.0
	if saved_mb >= 1.0:
		rows.append(["المحمّل سابقاً", "%.0f ميجا" % saved_mb])
	rows.append(["الإضافات", str(adds.size())])
	rows.append(["الإصلاحات", str(fixes.size())])
	var items: Array = [["إكمال التحديث" if saved_mb >= 1.0 else "تحديث", "update", true]]
	if not force:
		items.append(["لاحقاً", "later", false])
	_aside("تحديث جديد متوفر", rows, "هذا التحديث مطلوب لمتابعة اللعب" if force else "", items, "تحديث إجباري" if force else "تحديث", force)
	_reset_content()
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 0)
	_content.add_child(cols)
	cols.add_child(_column("add", "الإضافات", adds))
	cols.add_child(_column("fix", "الإصلاحات", fixes))


func show_downloading(can_background: bool) -> void:
	var items: Array = []
	if can_background:
		items.append(["متابعة في الخلفية", "background", true])
	items.append(["إلغاء", "cancel", false])
	_aside("جاري التحميل", [], "التحميل يكمل حتى لو صغّرت اللعبة، وتتابع التقدم من الإشعار", items, "تحديث", false)
	_reset_content()
	_busy = false
	_shown = 0.0
	_target = 0.0
	var box := _status_box()
	_pct = _label(56, TEXT)
	_pct.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_pct)
	_bar = Control.new()
	_bar.custom_minimum_size = Vector2(minf(520.0 * _k, get_viewport().get_visible_rect().size.x * 0.4), 10.0 * _k)
	_bar.clip_contents = true
	_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_bar)
	_bar.add_child(_flat_panel(LINE, 5))
	_fill = _flat_panel(LAV, 5)
	_fill.set_anchors_and_offsets_preset(Control.PRESET_LEFT_WIDE)
	_fill.anchor_right = 0.0
	_bar.add_child(_fill)
	_detail = _label(17, MUTED)
	_detail.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_detail)


func update_progress(frac: float, detail: String) -> void:
	_target = clampf(frac, 0.0, 1.0)
	if _detail != null and is_instance_valid(_detail):
		_detail.text = detail


func show_verifying() -> void:
	_aside("جاري التحقق من الملف", [], "لحظات...", [], "تحديث", false)
	_reset_content()
	var box := _status_box()
	_pct = null
	_bar = Control.new()
	_bar.custom_minimum_size = Vector2(minf(520.0 * _k, get_viewport().get_visible_rect().size.x * 0.4), 10.0 * _k)
	_bar.clip_contents = true
	_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_bar)
	_bar.add_child(_flat_panel(LINE, 5))
	_fill = _flat_panel(LAV, 5)
	_fill.set_anchors_and_offsets_preset(Control.PRESET_LEFT_WIDE)
	_bar.add_child(_fill)
	_busy = true


func show_ready(force: bool) -> void:
	var items: Array = [["تثبيت", "install", true]]
	if not force:
		items.append(["لاحقاً", "later", false])
	_aside("التحديث جاهز", [], "اضغط تثبيت ثم وافق على شاشة أندرويد", items, "تحديث إجباري" if force else "تحديث", force)
	_status("ok", ADD, "تم تحميل التحديث", "الملف تم التحقق منه وجاهز للتثبيت")


func show_permission(force: bool) -> void:
	var items: Array = [["فتح الإعدادات", "allow", true]]
	if not force:
		items.append(["لاحقاً", "later", false])
	_aside("مطلوب إذن التثبيت", [], "", items, "تحديث إجباري" if force else "تحديث", force)
	_status("lock", LAV, "إذن تثبيت التطبيقات", "اسمح لـ RivalStreet بتثبيت التطبيقات من الإعدادات، ثم ارجع للعبة")


func show_error(msg: String, force: bool) -> void:
	var items: Array = [["إعادة المحاولة", "retry", true]]
	if not force:
		items.append(["لاحقاً", "later", false])
	_aside("تعذر التحديث", [], "", items, "تحديث إجباري" if force else "تحديث", force)
	_status("warn", BAD, "حدث خطأ أثناء التحديث", msg)


# ───────────────────────────── بناء العناصر ─────────────────────────────

func _changes(info: Dictionary) -> Array:
	var out: Array = []
	var ch: Variant = info.get("changes", [])
	if ch is Array:
		for c in ch:
			if c is Dictionary and str(c.get("text", "")) != "":
				out.append({"type": "fix" if str(c.get("type", "add")) == "fix" else "add", "text": str(c["text"])})
	if out.is_empty():
		# نسخة قديمة من version.json: ملاحظات نص عادي، السطر اللي يبدأ بـ "-" إصلاح والباقي إضافة
		for line in str(info.get("notes", "")).split("\n", false):
			var s := line.strip_edges()
			if s == "":
				continue
			if s.begins_with("-"):
				out.append({"type": "fix", "text": s.substr(1).strip_edges()})
			else:
				out.append({"type": "add", "text": s.lstrip("+").strip_edges()})
	return out


func _aside(title: String, rows: Array, msg: String, items: Array, tag: String, force: bool) -> void:
	_tag.text = tag
	var tc := BAD if force else MUTED
	_tag.add_theme_color_override("font_color", tc)
	var tsb := _box(Color(0, 0, 0, 0), 4, 12, 4)
	tsb.set_border_width_all(maxi(1, int(_k)))
	tsb.border_color = tc if force else LINE
	_tag.add_theme_stylebox_override("normal", tsb)
	_title.text = title
	for c in _meta.get_children():
		_meta.remove_child(c)
		c.queue_free()
	for r in rows:
		var line := HBoxContainer.new()
		var name_l := _label(16, MUTED)
		name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_l.text = str(r[0])
		var val_l := _label(16, TEXT)
		val_l.text = str(r[1])
		line.add_child(name_l)
		line.add_child(val_l)
		var pad := MarginContainer.new()
		pad.add_theme_constant_override("margin_top", int(8 * _k))
		pad.add_theme_constant_override("margin_bottom", int(8 * _k))
		pad.add_child(line)
		_meta.add_child(pad)
		var sep := ColorRect.new()
		sep.color = LINE
		sep.custom_minimum_size = Vector2(0, maxf(1.0, _k))
		sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_meta.add_child(sep)
	_msg.text = msg
	_msg.visible = msg != ""
	for c in _buttons.get_children():
		_buttons.remove_child(c)
		c.queue_free()
	for it in items:
		_buttons.add_child(_make_button(str(it[0]), str(it[1]), bool(it[2])))


func _reset_content() -> void:
	for c in _content.get_children():
		_content.remove_child(c)
		c.queue_free()
	_scrolls.clear()
	_pct = null
	_bar = null
	_fill = null
	_detail = null
	_busy = false


func _status_box() -> VBoxContainer:
	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", int(18 * _k))
	_content.add_child(box)
	return box


func _status(kind: String, color: Color, head: String, sub: String) -> void:
	_reset_content()
	var box := _status_box()
	var ic := Icon.new()
	ic.kind = kind
	ic.color = color
	ic.custom_minimum_size = Vector2(88, 88) * _k
	ic.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(ic)
	var h := _label(32, TEXT)
	h.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	h.text = head
	box.add_child(h)
	var s := _label(18, MUTED)
	s.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	s.text = sub
	s.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	s.custom_minimum_size = Vector2(minf(560.0 * _k, get_viewport().get_visible_rect().size.x * 0.5), 0)
	box.add_child(s)


func _column(type: String, head: String, list: Array) -> Control:
	var accent := ADD if type == "add" else FIX
	var m := MarginContainer.new()
	m.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	m.size_flags_stretch_ratio = 1.0
	for s in ["margin_left", "margin_right"]:
		m.add_theme_constant_override(s, int(28 * _k))
	m.add_theme_constant_override("margin_top", int(30 * _k))
	m.add_theme_constant_override("margin_bottom", int(24 * _k))
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", int(12 * _k))
	m.add_child(v)

	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", int(10 * _k))
	v.add_child(h)
	h.add_child(_icon(type, accent, 26))
	var hl := _label(22, accent)
	hl.text = head
	hl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(hl)
	var cnt := _label(15, MUTED)
	cnt.text = str(list.size())
	h.add_child(cnt)
	var rule := ColorRect.new()
	rule.color = accent
	rule.custom_minimum_size = Vector2(0, maxf(2.0, 2.0 * _k))
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(rule)

	var sc := ScrollContainer.new()
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(sc)
	_scrolls.append(sc)
	var lv := VBoxContainer.new()
	lv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lv.add_theme_constant_override("separation", int(10 * _k))
	sc.add_child(lv)
	for c in list:
		lv.add_child(_item(type, accent, str(c["text"])))
	return m


func _item(type: String, accent: Color, text_value: String) -> Control:
	var p := PanelContainer.new()
	var sb: StyleBoxFlat
	if type == "add":
		sb = _box(Color(accent.r, accent.g, accent.b, 0.12), 6, 0, 0)
	else:
		sb = _box(Color(0, 0, 0, 0), 6, 0, 0)
		sb.set_border_width_all(maxi(1, int(_k)))
		sb.border_color = Color(accent.r, accent.g, accent.b, 0.45)
	p.add_theme_stylebox_override("panel", sb)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", int(12 * _k))
	p.add_child(hb)
	var bar := ColorRect.new()
	bar.color = accent
	bar.custom_minimum_size = Vector2(4.0 * _k, 0)
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_child(bar)
	var ic_wrap := MarginContainer.new()
	ic_wrap.add_theme_constant_override("margin_top", int(14 * _k))
	ic_wrap.add_child(_icon(type, accent, 22))
	hb.add_child(ic_wrap)
	var l := _label(18, TEXT)
	l.text = text_value
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var lm := MarginContainer.new()
	lm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lm.add_theme_constant_override("margin_top", int(12 * _k))
	lm.add_theme_constant_override("margin_bottom", int(12 * _k))
	lm.add_theme_constant_override("margin_left", int(10 * _k))
	lm.add_child(l)
	hb.add_child(lm)
	return p


func _icon(kind: String, color: Color, px: float) -> Icon:
	var ic := Icon.new()
	ic.kind = kind
	ic.color = color
	ic.custom_minimum_size = Vector2(px, px) * _k
	ic.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return ic


func _flat_panel(color: Color, radius: float) -> Panel:
	var p := Panel.new()
	p.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	p.add_theme_stylebox_override("panel", _box(color, radius, 0, 0))
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return p


func _make_button(text_value: String, act: String, primary: bool) -> Button:
	var b := Button.new()
	b.text = text_value
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 58.0 * _k)
	b.add_theme_font_override("font", _font)
	b.add_theme_font_size_override("font_size", maxi(10, int(22 * _k)))
	var fc := INK if primary else TEXT
	b.add_theme_color_override("font_color", fc)
	b.add_theme_color_override("font_hover_color", fc)
	b.add_theme_color_override("font_pressed_color", fc)
	var base := LAV if primary else Color(0, 0, 0, 0)
	for st in ["normal", "hover", "pressed"]:
		var c := base
		if st == "hover":
			c = base.lightened(0.15) if primary else Color(1, 1, 1, 0.05)
		elif st == "pressed":
			c = base.darkened(0.12) if primary else Color(1, 1, 1, 0.10)
		var sb := _box(c, 8, 16, 8)
		sb.set_border_width_all(maxi(1, int(_k)))
		sb.border_color = LAV if primary else LINE
		b.add_theme_stylebox_override(st, sb)
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	b.pressed.connect(func(): action.emit(act))
	return b


func _box(color: Color, radius: float, mh: float, mv: float) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = color
	s.set_corner_radius_all(int(radius * _k))
	s.content_margin_left = mh * _k
	s.content_margin_right = mh * _k
	s.content_margin_top = mv * _k
	s.content_margin_bottom = mv * _k
	s.anti_aliasing = true
	return s


func _label(px: int, color: Color) -> Label:
	var l := Label.new()
	l.add_theme_font_override("font", _font)
	l.add_theme_font_size_override("font_size", maxi(8, int(px * _k)))
	l.add_theme_color_override("font_color", color)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l
