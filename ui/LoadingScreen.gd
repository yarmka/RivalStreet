extends CanvasLayer
## شاشة تحميل حقيقية بشكل ألعاب: صور مدن تتناوب بتلاشي وتقريب بطيء + شريطان سينمائيان
## + نصيحة في الأسفل يسار + حالة التحميل والنسبة والدائرة الدوّارة في الأسفل يمين.
## التقدم حقيقي: من يستدعيها يمرر تقدم التحميل الفعلي (ResourceLoader).
##
## الاستخدام:
##   open("نص الحالة", بداية)          -> يظهر الشاشة
##   set_progress(0..1, "نص الحالة")   -> التقدم لا يرجع للخلف أبداً
##   await finish()                    -> يكمل إلى 100% ثم يخفي الشاشة بتلاشي
##   await wait_full()                 -> يكمل إلى 100% ويبقى ظاهراً (بدون إخفاء)
##   var n: String = await ask_name("")-> خانة كتابة الاسم فوق نفس الخلفية، ترجع الاسم المكتوب
##   close_now()                       -> إخفاء فوري
##
## لتغيير الصور: ضع صورك في res://ui/loading/ وعدّل قائمة BGS. لتغيير النصائح: عدّل TIPS.

const PP = preload("res://ui/PlayerProfile.gd")

const BG_PATHS: Array[String] = [
	"res://ui/loading/bg1.webp",
	"res://ui/loading/bg2.webp",
	"res://ui/loading/bg3.webp",
	"res://ui/loading/bg4.webp",
	"res://ui/loading/bg5.webp",
]
# بدون الأصول تبقى القائمة فاضية (خلفية سادة) بدل ما يفشل تحميل السكربت كله
static var BGS: Array = _load_bgs()


static func _load_bgs() -> Array:
	var out: Array = []
	for p in BG_PATHS:
		if ResourceLoader.exists(p):
			out.append(load(p))
	return out

const TIPS: Array[String] = [
	"اضغط على زر البوس لعرض اللاعبين وكتمهم.",
	"غيّر لون مجسمك وصورتك من صفحة الملف الشخصي.",
	"أنشئ روماً خاصاً بكلمة مرور لتلعب مع أصدقائك فقط.",
	"الأجهزة على نفس الشبكة تظهر لك الرومات تلقائياً.",
	"استخدم الدحرجة لتخفيف أضرار السقوط من الأماكن العالية.",
	"بدّل أسلحتك بسرعة من عجلة الأسلحة.",
	"الطقس والوقت يتغيران أثناء اللعب، انتبه لرؤيتك في الليل.",
	"لا تثق بأحد في الروم.. حتى أقرب أصدقائك!",
]

const BAR_FRAC := 0.085       # ارتفاع الشريطين الأسودين (نسبة من الشاشة)
const HOLD := 4.2             # مدة بقاء كل صورة
const FADE := 1.1             # مدة التلاشي بين الصور
const ZOOM := 0.09            # مقدار التقريب البطيء
const TIP_EVERY := 3.6        # كل كم ثانية تتغير النصيحة
const NAME_Y := 0.38          # موضع بطاقة الاسم (نسبة من ارتفاع الشاشة) — فوق الكيبورد

const TEXT := Color(0.96, 0.97, 0.98)
const MUTED := Color(0.72, 0.74, 0.80)
const LAVENDER := Color(0.88, 0.87, 0.96)
const INK := Color(0.10, 0.10, 0.14)
const DANGER := Color(1.0, 0.45, 0.45)

signal name_entered(value: String)

var active := false
var _k := 1.0
var _font: SystemFont
var _root: Control
var _bg_holder: Control
var _layers: Array[TextureRect] = []
var _ages: Array[float] = [0.0, 0.0]
var _pivots: Array[Vector2] = [Vector2(0.5, 0.5), Vector2(0.5, 0.5)]
var _front := 0
var _img_i := 0
var _img_t := 0.0
var _bg_tw: Tween
var _dim: ColorRect
var _ui: Control
var _fill: ColorRect
var _pct: Label
var _status: Label
var _tip: Label
var _target := 0.0
var _shown := 0.0
var _t := 0.0
var _tip_t := 0.0
var _tip_i := 0
var _fade: Tween
var _name_card: Control
var _name_panel: PanelContainer
var _name_edit: LineEdit
var _name_msg: Label
var _name_open := false
var _kb_shift := 0.0


func _ready() -> void:
	layer = 300
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_to_group("loading_screen")   # CrashGuard: frames are slow while a loading screen is up, that is not a "heavy phone"
	_k = clampf(get_viewport().get_visible_rect().size.y / 720.0, 0.5, 2.0)
	_font = SystemFont.new()
	_font.font_names = PackedStringArray(["Noto Sans Arabic UI", "Noto Sans Arabic", "Noto Naskh Arabic", "Roboto", "Arial"])
	_font.font_weight = 700

	_root = Control.new()
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)

	var black := ColorRect.new()
	black.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	black.color = Color.BLACK
	black.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(black)

	# الصور المتناوبة (طبقتان: الأمامية تتلاشى فوق الخلفية)
	_bg_holder = Control.new()
	_bg_holder.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_bg_holder.clip_contents = true
	_bg_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_bg_holder)
	for i in 2:
		var tr := TextureRect.new()
		tr.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_bg_holder.add_child(tr)
		_layers.append(tr)
	if not BGS.is_empty():
		_img_i = randi() % BGS.size()
		_layers[0].texture = BGS[_img_i]
	_layers[1].modulate.a = 0.0

	# تعتيم خفيف من الأسفل ليبان النص فوق أي صورة
	var grad := Gradient.new()
	grad.set_color(0, Color(0, 0, 0, 0.0))
	grad.set_color(1, Color(0, 0, 0, 0.62))
	var gtex := GradientTexture2D.new()
	gtex.gradient = grad
	gtex.fill_from = Vector2(0, 0)
	gtex.fill_to = Vector2(0, 1)
	gtex.width = 4
	gtex.height = 128
	var shade := TextureRect.new()
	shade.texture = gtex
	shade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	shade.stretch_mode = TextureRect.STRETCH_SCALE
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	shade.anchor_left = 0.0
	shade.anchor_right = 1.0
	shade.anchor_top = 0.5
	shade.anchor_bottom = 1.0
	_root.add_child(shade)

	# تعتيم يُستعمل أثناء كتابة الاسم
	_dim = ColorRect.new()
	_dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_dim.color = Color(0, 0, 0, 0.0)
	_dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_dim)

	# الشريطان السينمائيان
	var top_bar := ColorRect.new()
	top_bar.color = Color.BLACK
	top_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_bar.anchor_left = 0.0
	top_bar.anchor_right = 1.0
	top_bar.anchor_top = 0.0
	top_bar.anchor_bottom = BAR_FRAC
	_root.add_child(top_bar)
	var bottom_bar := ColorRect.new()
	bottom_bar.color = Color.BLACK
	bottom_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom_bar.anchor_left = 0.0
	bottom_bar.anchor_right = 1.0
	bottom_bar.anchor_top = 1.0 - BAR_FRAC
	bottom_bar.anchor_bottom = 1.0
	_root.add_child(bottom_bar)

	# عناصر التحميل (تختفي أثناء كتابة الاسم)
	_ui = Control.new()
	_ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_ui)

	# خط التقدم الحقيقي فوق الشريط السفلي
	var track := ColorRect.new()
	track.color = Color(1, 1, 1, 0.14)
	track.mouse_filter = Control.MOUSE_FILTER_IGNORE
	track.anchor_left = 0.0
	track.anchor_right = 1.0
	track.anchor_top = 1.0 - BAR_FRAC
	track.anchor_bottom = 1.0 - BAR_FRAC
	track.offset_bottom = maxf(3.0, 4.0 * _k)
	_ui.add_child(track)
	_fill = ColorRect.new()
	_fill.color = LAVENDER
	_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fill.anchor_left = 0.0
	_fill.anchor_right = 0.0
	_fill.anchor_top = 0.0
	_fill.anchor_bottom = 1.0
	track.add_child(_fill)

	# النصيحة: أسفل اليسار (مربع داكن شفاف + أيقونة i)
	var pill := PanelContainer.new()
	pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pill.anchor_left = 0.0
	pill.anchor_right = 0.0
	pill.anchor_top = 1.0 - BAR_FRAC
	pill.anchor_bottom = 1.0 - BAR_FRAC
	pill.offset_left = 24.0 * _k
	pill.offset_right = 24.0 * _k
	pill.offset_top = -18.0 * _k
	pill.offset_bottom = -18.0 * _k
	pill.grow_horizontal = Control.GROW_DIRECTION_END
	pill.grow_vertical = Control.GROW_DIRECTION_BEGIN
	pill.add_theme_stylebox_override("panel", _box(Color(0.02, 0.02, 0.035, 0.68), 12, 14, 9))
	_ui.add_child(pill)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(14 * _k))
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pill.add_child(row)
	var icon := InfoIcon.new()
	icon.custom_minimum_size = Vector2(34, 34) * _k
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(icon)
	_tip = _label(22, TEXT)
	row.add_child(_tip)

	# أسفل اليمين: النسبة + الحالة + الدائرة الدوّارة (داخل الشريط الأسود)
	var right := HBoxContainer.new()
	right.alignment = BoxContainer.ALIGNMENT_END
	right.add_theme_constant_override("separation", int(16 * _k))
	right.mouse_filter = Control.MOUSE_FILTER_IGNORE
	right.anchor_left = 1.0
	right.anchor_right = 1.0
	right.anchor_top = 1.0 - BAR_FRAC
	right.anchor_bottom = 1.0
	right.offset_left = -760.0 * _k
	right.offset_right = -28.0 * _k
	_ui.add_child(right)
	_pct = _label(20, MUTED)
	_pct.custom_minimum_size = Vector2(70.0 * _k, 0.0)
	_pct.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	right.add_child(_pct)
	_status = _label(26, TEXT)
	right.add_child(_status)
	var spin := Spinner.new()
	spin.custom_minimum_size = Vector2(38, 38) * _k
	spin.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	spin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	right.add_child(spin)

	_build_name_card()
	var badge := Label.new()   # admin only: Rust or GDScript (ui/EngineBadge.gd)
	badge.set_script(preload("res://ui/EngineBadge.gd"))
	_root.add_child(badge)
	_root.visible = false


# ───────────────────────────── أدوات البناء ─────────────────────────────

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
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


func _build_name_card() -> void:
	_name_card = Control.new()
	_name_card.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_name_card.mouse_filter = Control.MOUSE_FILTER_STOP
	_name_card.visible = false
	_root.add_child(_name_card)

	_name_panel = PanelContainer.new()
	_name_panel.anchor_left = 0.5
	_name_panel.anchor_right = 0.5
	_name_panel.anchor_top = NAME_Y
	_name_panel.anchor_bottom = NAME_Y
	_name_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_name_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	_name_panel.custom_minimum_size = Vector2(640.0 * _k, 0.0)
	var sb := _box(Color(0.035, 0.04, 0.07, 0.80), 26, 34, 26)
	sb.set_border_width_all(maxi(1, int(1.5 * _k)))
	sb.border_color = Color(1, 1, 1, 0.16)
	sb.shadow_color = Color(0, 0, 0, 0.5)
	sb.shadow_size = int(30 * _k)
	_name_panel.add_theme_stylebox_override("panel", sb)
	_name_card.add_child(_name_panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", int(14 * _k))
	_name_panel.add_child(box)

	var title := _label(36, TEXT)
	title.text = "أهلاً بك"
	box.add_child(title)
	var sub := _label(20, MUTED)
	sub.text = "اكتب اسمك ليظهر للاعبين الآخرين"
	box.add_child(sub)

	_name_edit = LineEdit.new()
	_name_edit.max_length = PP.MAX_NAME
	_name_edit.placeholder_text = "اسمك هنا"
	_name_edit.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_name_edit.custom_minimum_size = Vector2(0, 66.0 * _k)
	_name_edit.add_theme_font_override("font", _font)
	_name_edit.add_theme_font_size_override("font_size", maxi(10, int(30 * _k)))
	_name_edit.add_theme_color_override("font_color", TEXT)
	_name_edit.add_theme_color_override("font_placeholder_color", Color(1, 1, 1, 0.35))
	_name_edit.add_theme_color_override("caret_color", LAVENDER)
	_name_edit.add_theme_color_override("selection_color", Color(0.6, 0.58, 0.95, 0.45))
	var edit_n := _box(Color(1, 1, 1, 0.08), 16, 18, 8)
	edit_n.set_border_width_all(maxi(1, int(2 * _k)))
	edit_n.border_color = Color(1, 1, 1, 0.22)
	var edit_f := _box(Color(1, 1, 1, 0.11), 16, 18, 8)
	edit_f.set_border_width_all(maxi(1, int(2 * _k)))
	edit_f.border_color = LAVENDER
	_name_edit.add_theme_stylebox_override("normal", edit_n)
	_name_edit.add_theme_stylebox_override("focus", edit_f)
	_name_edit.text_submitted.connect(func(_s: String): _submit_name())
	_name_edit.text_changed.connect(func(_s: String): _name_msg.text = "")
	box.add_child(_name_edit)

	_name_msg = _label(18, DANGER)
	_name_msg.custom_minimum_size = Vector2(0, 24.0 * _k)
	box.add_child(_name_msg)

	var go := Button.new()
	go.text = "متابعة"
	go.focus_mode = Control.FOCUS_NONE
	go.custom_minimum_size = Vector2(0, 68.0 * _k)
	go.add_theme_font_override("font", _font)
	go.add_theme_font_size_override("font_size", maxi(10, int(28 * _k)))
	go.add_theme_color_override("font_color", INK)
	go.add_theme_color_override("font_hover_color", INK)
	go.add_theme_color_override("font_pressed_color", INK)
	go.add_theme_stylebox_override("normal", _box(LAVENDER, 18, 20, 10))
	go.add_theme_stylebox_override("hover", _box(LAVENDER.lightened(0.35), 18, 20, 10))
	go.add_theme_stylebox_override("pressed", _box(LAVENDER.darkened(0.12), 18, 20, 10))
	go.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	go.pressed.connect(_submit_name)
	box.add_child(go)


# ───────────────────────────── كتابة الاسم ─────────────────────────────

## يعرض خانة الاسم فوق نفس الخلفية المتحركة. يرجع الاسم بعد الضغط على متابعة/إدخال.
func ask_name(prefill := "") -> String:
	if not active:
		open("", 1.0)
	_name_edit.text = prefill
	_name_msg.text = ""
	_name_open = true
	_kb_shift = 0.0
	_name_panel.offset_top = 0.0
	_name_panel.offset_bottom = 0.0
	_name_card.modulate.a = 0.0
	_name_card.visible = true
	var tw := create_tween().set_parallel(true)
	tw.tween_property(_ui, "modulate:a", 0.0, 0.25)
	tw.tween_property(_dim, "color:a", 0.5, 0.35)
	tw.tween_property(_name_card, "modulate:a", 1.0, 0.35)
	await tw.finished
	_name_edit.grab_focus()
	_name_edit.caret_column = _name_edit.text.length()
	var result: String = await name_entered
	_name_open = false
	_name_edit.release_focus()
	DisplayServer.virtual_keyboard_hide()
	var tw2 := create_tween().set_parallel(true)
	tw2.tween_property(_name_card, "modulate:a", 0.0, 0.25)
	tw2.tween_property(_dim, "color:a", 0.0, 0.3)
	tw2.tween_property(_ui, "modulate:a", 1.0, 0.3)
	await tw2.finished
	_name_card.visible = false
	return result


func _submit_name() -> void:
	if not _name_open:
		return
	var n := _name_edit.text.strip_edges()
	if n.is_empty():
		_name_msg.text = "اكتب اسمك أولاً"
		_name_panel.pivot_offset = _name_panel.size * 0.5
		var tw := create_tween()
		tw.tween_property(_name_panel, "scale", Vector2(1.03, 1.03), 0.08)
		tw.tween_property(_name_panel, "scale", Vector2.ONE, 0.12)
		return
	name_entered.emit(n)


# ───────────────────────────── التحميل ─────────────────────────────

func open(status: String, start := 0.0) -> void:
	if _fade != null and _fade.is_valid():
		_fade.kill()
	_set_status(status)
	if not active:
		active = true
		_shown = start
		_target = start
		_tip_i = randi() % TIPS.size()
		_tip.text = TIPS[_tip_i]
		_tip.modulate.a = 1.0
		_tip_t = 0.0
		_restart_backgrounds()
		_ui.modulate.a = 1.0
		_dim.color.a = 0.0
		_name_card.visible = false
		_name_open = false
		_root.modulate.a = 0.0
		_root.visible = true
		_fade = create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
		_fade.tween_property(_root, "modulate:a", 1.0, 0.08)
	else:
		_root.modulate.a = 1.0
	_update_bar()


func set_progress(v: float, status := "") -> void:
	_target = maxf(_target, clampf(v, 0.0, 1.0)) # التقدم لا يرجع للخلف أبداً
	if status != "":
		_set_status(status)


## يكمل الشريط إلى 100% ويبقى ظاهراً.
func wait_full() -> void:
	_target = 1.0
	var guard := 0
	while active and _shown < 0.995 and guard < 300:
		guard += 1
		await get_tree().process_frame
	await get_tree().process_frame


## يكمل الشريط إلى 100% ثم يخفي الشاشة بتلاشي.
func finish() -> void:
	_set_status("جاهز")
	await wait_full()
	if not active:
		return
	if _fade != null and _fade.is_valid():
		_fade.kill()
	_fade = create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_fade.tween_property(_root, "modulate:a", 0.0, 0.15)
	_fade.tween_callback(func():
		_root.visible = false
		active = false)


func close_now() -> void:
	if _fade != null and _fade.is_valid():
		_fade.kill()
	_root.visible = false
	_name_card.visible = false
	_name_open = false
	active = false


func _set_status(text_value: String) -> void:
	_status.text = text_value


func _update_bar() -> void:
	_fill.anchor_right = clampf(_shown, 0.0, 1.0)
	_pct.text = "%d%%" % int(round(_shown * 100.0))


# ───────────────────────────── الصور المتناوبة ─────────────────────────────

func _restart_backgrounds() -> void:
	if _bg_tw != null and _bg_tw.is_valid():
		_bg_tw.kill()
	# كل مرة تفتح الشاشة نبدأ بصورة مختلفة
	_front = 0
	if not BGS.is_empty():
		_img_i = (_img_i + 1 + randi() % maxi(1, BGS.size() - 1)) % BGS.size()
		_layers[0].texture = BGS[_img_i]
	_layers[0].modulate.a = 1.0
	_layers[1].modulate.a = 0.0
	_ages = [0.0, 0.0]
	_pivots = [Vector2(0.5, 0.5), Vector2(0.5, 0.5)]
	_img_t = 0.0


func _advance_bg() -> void:
	if BGS.is_empty():
		return
	var old := _front
	var nxt := 1 - _front
	_img_i = (_img_i + 1) % BGS.size()
	var l := _layers[nxt]
	l.texture = BGS[_img_i]
	l.modulate.a = 0.0
	_ages[nxt] = 0.0
	_pivots[nxt] = Vector2(randf_range(0.3, 0.7), randf_range(0.35, 0.65))
	_bg_holder.move_child(l, -1)
	_front = nxt
	if _bg_tw != null and _bg_tw.is_valid():
		_bg_tw.kill()
	_bg_tw = create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_bg_tw.tween_property(l, "modulate:a", 1.0, FADE)
	_bg_tw.tween_callback(func(): _layers[old].modulate.a = 0.0)


func _tick_bg(delta: float) -> void:
	_img_t += delta
	_ages[0] += delta
	_ages[1] += delta
	if _img_t >= HOLD:
		_img_t = 0.0
		_advance_bg()
	var span := HOLD + FADE * 2.0
	for i in 2:
		var l := _layers[i]
		if l.modulate.a <= 0.001:
			continue
		var s := 1.0 + ZOOM * clampf(_ages[i] / span, 0.0, 1.0)
		l.scale = Vector2(s, s)
		l.pivot_offset = Vector2(l.size.x * _pivots[i].x, l.size.y * _pivots[i].y)


func _next_tip() -> void:
	_tip_i = (_tip_i + 1) % TIPS.size()
	var tw := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_property(_tip, "modulate:a", 0.0, 0.18)
	tw.tween_callback(func(): _tip.text = TIPS[_tip_i])
	tw.tween_property(_tip, "modulate:a", 1.0, 0.25)


func _process(delta: float) -> void:
	if not active:
		return
	_t += delta
	_shown += (_target - _shown) * minf(1.0, delta * 25.0)
	if _target - _shown < 0.002:
		_shown = _target
	_update_bar()
	_tick_bg(delta)
	if not _name_open:
		_tip_t += delta
		if _tip_t > TIP_EVERY:
			_tip_t = 0.0
			_next_tip()
	else:
		_lift_above_keyboard(delta)


## على الجوال: يرفع بطاقة الاسم فوق لوحة المفاتيح حتى لا تغطي الخانة والزر.
func _lift_above_keyboard(delta: float) -> void:
	var kb := float(DisplayServer.virtual_keyboard_get_height())
	var win_h := float(DisplayServer.window_get_size().y)
	var vp_h := get_viewport().get_visible_rect().size.y
	var kb_v := kb / win_h * vp_h if win_h > 1.0 else 0.0
	var want := 0.0
	if kb_v > 1.0:
		var bottom := vp_h * NAME_Y + _name_panel.size.y * 0.5
		want = bottom + 14.0 * _k - (vp_h - kb_v)
		var max_shift := maxf(0.0, vp_h * NAME_Y - _name_panel.size.y * 0.5 - 4.0 * _k)
		want = clampf(want, 0.0, max_shift)
	_kb_shift = lerpf(_kb_shift, want, minf(1.0, delta * 12.0))
	_name_panel.offset_top = -_kb_shift
	_name_panel.offset_bottom = -_kb_shift


# ───────────────────────────── عناصر مرسومة ─────────────────────────────

class Spinner extends Control:
	var _spin := 0.0

	func _process(delta: float) -> void:
		if not is_visible_in_tree():
			return
		_spin += delta * 5.0
		queue_redraw()

	func _draw() -> void:
		var c := size * 0.5
		var r := minf(size.x, size.y) * 0.5 - 3.0
		if r <= 1.0:
			return
		draw_arc(c, r, 0.0, TAU, 48, Color(1, 1, 1, 0.18), 3.0, true)
		draw_arc(c, r, _spin, _spin + PI * 1.1, 32, Color.WHITE, 3.0, true)


class InfoIcon extends Control:
	func _draw() -> void:
		var c := size * 0.5
		var r := minf(size.x, size.y) * 0.5
		draw_circle(c, r, Color.WHITE)
		var ink := Color(0.12, 0.12, 0.16)
		draw_circle(Vector2(c.x, c.y - r * 0.42), r * 0.13, ink)
		draw_rect(Rect2(c.x - r * 0.11, c.y - r * 0.12, r * 0.22, r * 0.56), ink)
