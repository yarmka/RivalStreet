extends Control
## الثوابت والمتغيرات والإشارات المشتركة

signal back_pressed
signal edit_toggled(is_open: bool)
## true وأنت داخل تبويب الملصقات (تحريك يدوي فقط بدون دوران تلقائي)
signal manual_camera(on: bool)
## يصدر لما المستخدم يغيّر لون من العجلة (key: body/rim/caliper/light/glass/neon) — للربط بالسيارة لاحقًا
signal color_changed(key: String, color: Color)
## يصدر لما المستخدم يكتب نص لوحة السيارة (الربط بالسيارة في ProfileScreen -> GarageCarDisplay.set_plate_text)
signal plate_changed(car_id: String, text: String)
## يصدر لما يتغير شفافية أو لون زجاج الهيكل (transparency 0..1) — للربط بالسيارة
signal glass_changed(car_id: String, transparency: float, tint: Color)
## يصدر لما يتغير أي تعديل شكل (لون الهيكل/اللمعة/الجنوط/الكاليبر/الأضواء/النيون/الارتفاع) — الربط: GarageCarDisplay.set_look
signal look_changed(car_id: String)
## يصدر لما المستخدم يضغط ملصقاً من الشريط السفلي (تبويب الملصقات) — الربط بالسيارة (إضافة Decal) في نظام الملصقات
signal sticker_picked(car_id: String, sticker_id: String)
## يصدر بعد أي تغيير في ملصقات السيارة (إضافة/حذف/نقل/حجم/زاوية/شفافية/قلب/لون/ترتيب) — الربط: GarageCarDisplay.set_decals
signal decals_changed(car_id: String)

const CarIcons = preload("res://ui/CarIcons.gd")
const StickerDB = preload("res://ui/StickerDB.gd")

const REF_W := 1672.0
const YELLOW := Color(0.98, 0.86, 0.08)
const DARK := Color(0.05, 0.05, 0.06, 0.84)
const LINE := Color(1, 1, 1, 0.16)
const WHITE := Color(0.97, 0.97, 0.98)
const MUTED := Color(0.72, 0.74, 0.78)
const TEAL := Color(0.08, 0.46, 0.42, 0.95)
const PURPLE := Color(0.52, 0.22, 0.92)

const BODY: Array[Color] = [
	Color(0.85, 0.10, 0.12), Color(0.95, 0.45, 0.08), Color(0.96, 0.80, 0.12), Color(0.20, 0.72, 0.35),
	Color(0.10, 0.55, 0.90), Color(0.40, 0.22, 0.85), Color(0.92, 0.92, 0.95), Color(0.10, 0.10, 0.12),
]
const LIGHTS: Array[Color] = [
	Color(1.0, 1.0, 1.0), Color(1.0, 0.92, 0.65), Color(0.60, 0.85, 1.0), Color(0.75, 0.55, 1.0), Color(0.55, 1.0, 0.70),
]
const GLASS: Array[Color] = [
	Color(0.05, 0.05, 0.06), Color(0.10, 0.25, 0.40), Color(0.30, 0.30, 0.34), Color(0.35, 0.15, 0.15), Color(0.10, 0.30, 0.22),
]
const RIMS: Array[Color] = [
	Color(0.80, 0.82, 0.86), Color(0.10, 0.10, 0.12), Color(0.85, 0.65, 0.15), Color(0.85, 0.12, 0.14),
	Color(0.10, 0.55, 0.90), Color(0.55, 0.30, 0.85), Color(0.30, 0.30, 0.34),
]
const CALIPERS: Array[Color] = [
	Color(0.90, 0.10, 0.12), Color(0.96, 0.80, 0.12), Color(0.10, 0.55, 0.90), Color(0.95, 0.45, 0.08), Color(0.20, 0.72, 0.35), Color(0.92, 0.92, 0.95),
]
const NEON: Array[Color] = [
	Color(0.20, 0.95, 1.0), Color(1.0, 0.25, 0.60), Color(0.60, 0.30, 1.0), Color(0.30, 1.0, 0.45), Color(1.0, 0.85, 0.20), Color(1.0, 0.30, 0.25),
]

## [الاسم، الأيقونة]  — نفس ترتيب وشكل تبويبات الصورة (7 تبويبات)
const TABS: Array = [
	["الهيكل", "bumper"], ["الجنوط", "wheel"], ["الأضواء", "light"], ["الارتفاع", "spring"],
	["الملصقات", "can"], ["الطلاء", "roller"], ["النيون", "star"],
]
## لكل تبويب: [عدد الخيارات في الشريط السفلي، اسم الخيار] — مربعات سوداء مؤقتة لحين إضافة المجسمات
const TILES: Array = [[8, "هيكل"], [12, "جنط"], [6, "ضوء"], [3, "ارتفاع"], [8, "ملصق"], [10, "لون"], [6, "نيون"]]
const STAT_NAMES: Array[String] = ["القوة", "0–100", "التماسك", "الفرامل", "الطول", "قاعدة العجلات"]

var _font: Font
var _k := 1.0
var _main: Control
var _edit: Control
var _edit_bar: Panel
var _edit_panel: Panel
var _tiles_row: HBoxContainer
var _opts_vbox: VBoxContainer
var _opts_title: Label
var _opts_icon: Control
var _car_lbl: Label
var _badge_lbl: Label
var _stat_vals: Array[Label] = []
var _stat_fills: Array[Panel] = []
var _box_vals: Array[Label] = []
var _sel_tab := -1
var _car_id := "bmw"   # السيارة المعروضة الآن (من set_car)
var _tw: Tween
var _stk_cat := 0        # فلتر تصنيف الملصقات (0 = الكل، وإلا رقم التصنيف في StickerDB.CATEGORIES + 1)
var _stk_sel := ""       # آخر ملصق ضُغط عليه
var _stk_chips: Array = []   # أزرار التصنيف في تبويب الملصقات (لتحديث المحدد بعد استيراد صورة)
var _gal_dialog: FileDialog   # نافذة اختيار صورة من معرض الجوال (تُنشأ عند أول ضغطة)
var _stk_chk: ImageTexture   # خلفية مربعات الشفافية لمربعات الملصقات (تُبنى مرة واحدة)
var _dc_box: VBoxContainer   # قسم ملصقات السيارة في القائمة اليمنى (يُعاد بناؤه عند تغيّر البنية فقط، مو أثناء سحب المنزلقات)
var _dc_sel := -1            # رقم الملصق المحدد في قائمة السيارة
var _dc_lock := true         # قفل نسبة العرض/الطول
var _dc_msg: Label
var _dc_sliders: Dictionary = {}   # مفتاح -> DSlider
var _dc_pad: DPad

# تمرير باللمس: المشروع مطفّي emulate_mouse_from_touch فالـ ScrollContainer ما يتحرك بسحب الإصبع، فنمرّره بأنفسنا (بدون ما نستهلك الحدث)
const TS_SLOP := 14.0
var _opts_sc: ScrollContainer     # القائمة اليمنى (عمودي)
var _tiles_sc: ScrollContainer    # شريط الخيارات السفلي (أفقي)
var _ts_index := -1
var _ts_start := Vector2.ZERO
var _ts_mode := 0                 # 0 = لم يتحدد، 1 = تمرير، 3 = تجاهل (السحب لعنصر آخر)
var _ts_sc: ScrollContainer
var _ts_horiz := false
var _ts_from := 0
var _ts_fling := 0.0


var _color_opts: Array = []


## لوحة السيارة (نفس تصميم اللوحة داخل موديل السيارة: أبيض بإطار أسود وشريط أزرق بمثلث) بأربع خانات قابلة للكتابة.
## ملاحظة: اللمس هنا لا يتحول لماوس (emulate_mouse_from_touch=false) فنعالج اللمس بأنفسنا ونعطي التركيز للخانة برمجياً.
class PlateView extends Control:
	signal text_edited(text: String)
	const ASPECT := 0.4 / 0.2035          # نفس أبعاد اللوحة على السيارة
	# مستطيلات الخانات بنسب من اللوحة (x, y, w, h): أعلى يسار، أعلى يمين، أسفل يسار، أسفل يمين
	const CELL_RECTS := [Rect2(0.045, 0.09, 0.375, 0.39), Rect2(0.435, 0.09, 0.375, 0.39), Rect2(0.045, 0.52, 0.375, 0.39), Rect2(0.435, 0.52, 0.375, 0.39)]
	var _les: Array[LineEdit] = []

	func _init(parts: PackedStringArray = PackedStringArray()) -> void:
		mouse_filter = Control.MOUSE_FILTER_STOP
		clip_contents = true
		var ink := Color(0.04, 0.05, 0.09)                             # نفس لون الحروف على السيارة
		var empty := StyleBoxEmpty.new()
		for i in PlateText.CELLS:
			var le := LineEdit.new()
			le.text = PlateText.separate(String(parts[i])) if i < parts.size() else ""
			le.max_length = 0   # الحد (4 حروف) نطبّقه بأنفسنا في _on_changed لأن فواصل فصل الحروف العربية تزيد عدد الأحرف
			le.alignment = HORIZONTAL_ALIGNMENT_CENTER
			le.editable = true
			le.focus_mode = Control.FOCUS_ALL
			le.mouse_filter = Control.MOUSE_FILTER_IGNORE     # اللمس يوصل للوحة وهي تفتح الخانة المضغوطة
			le.virtual_keyboard_enabled = true
			le.context_menu_enabled = false
			le.add_theme_font_override("font", PlateText.plate_font())   # نفس خط Label3D على السيارة
			for c in ["font_color", "font_selected_color", "font_uneditable_color"]:
				le.add_theme_color_override(c, ink)
			le.add_theme_color_override("caret_color", Color(0.85, 0.1, 0.1))
			le.add_theme_color_override("selection_color", Color(0.2, 0.4, 0.9, 0.35))
			for sn in ["normal", "focus", "read_only"]:
				le.add_theme_stylebox_override(sn, empty)
			le.placeholder_text = "···"
			le.add_theme_color_override("font_placeholder_color", Color(0.04, 0.05, 0.09, 0.25))
			le.text_changed.connect(_on_changed.bind(i))
			le.text_submitted.connect(func(_t: String) -> void: le.release_focus())
			le.focus_entered.connect(queue_redraw)
			le.focus_exited.connect(queue_redraw)
			# مكان الخانة بنسب من حجم اللوحة (يتبع الحجم تلقائياً)
			var r: Rect2 = CELL_RECTS[i]
			le.anchor_left = r.position.x
			le.anchor_top = r.position.y
			le.anchor_right = r.end.x
			le.anchor_bottom = r.end.y
			le.offset_left = 0
			le.offset_top = 0
			le.offset_right = 0
			le.offset_bottom = 0
			add_child(le)
			_les.append(le)
		resized.connect(_layout)

	func _ready() -> void:
		_layout()

	## الخانة تحت إصبعك → تركيز عليها. نفتح عند رفع الإصبع/الماوس (بعد ما ينتهي نظام التركيز الداخلي وإلا يسحب التركيز)
	func _gui_input(event: InputEvent) -> void:
		var pressed: bool = (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT) \
			or (event is InputEventScreenTouch and event.pressed)
		var released: bool = (event is InputEventMouseButton and not event.pressed and event.button_index == MOUSE_BUTTON_LEFT) \
			or (event is InputEventScreenTouch and not event.pressed)
		if pressed:
			accept_event()
		elif released:
			_focus_cell(_cell_at(event.position))
			accept_event()

	func _cell_at(pos: Vector2) -> int:
		var n := Vector2(pos.x / maxf(1.0, size.x), pos.y / maxf(1.0, size.y))
		var best := 0
		var bd := INF
		for i in CELL_RECTS.size():
			var r: Rect2 = CELL_RECTS[i]
			var d := n.distance_squared_to(r.get_center())
			if d < bd:
				bd = d
				best = i
		return best

	func _focus_cell(i: int) -> void:
		var le := _les[i]
		le.call_deferred("grab_focus")
		le.set_deferred("caret_column", le.text.length())
		if DisplayServer.has_feature(DisplayServer.FEATURE_VIRTUAL_KEYBOARD):
			DisplayServer.virtual_keyboard_show(PlateText.strip_joiners(le.text), Rect2(global_position, size), DisplayServer.KEYBOARD_TYPE_DEFAULT, PlateText.CELL_MAX, PlateText.strip_joiners(le.text).length())

	func _on_changed(t: String, i: int) -> void:
		var le := _les[i]
		var raw := PlateText.clean_live(t)      # حروف كبيرة فوراً زي ما تظهر على السيارة (وحد 4 حروف)
		var u := PlateText.separate(raw)        # العربي: حروف مفرقة تلقائياً
		if u != t:
			var k: int = PlateText.strip_joiners(t.substr(0, le.caret_column)).length()
			le.text = u
			le.caret_column = PlateText.caret_after(u, mini(k, raw.length()))
		var parts := PackedStringArray()
		for x in _les:
			parts.append(PlateText.strip_joiners(x.text))
		text_edited.emit(PlateText.join_parts(parts))

	func _layout() -> void:
		var h := size.x / ASPECT
		if absf(custom_minimum_size.y - h) > 0.5:
			custom_minimum_size.y = h
		var fs := maxi(8, int(h * 0.19))
		for le in _les:
			le.add_theme_font_size_override("font_size", fs)
		queue_redraw()

	func _draw() -> void:
		var w := size.x
		var h := size.x / ASPECT
		var r := Rect2(0, 0, w, h)
		var black := Color(0.05, 0.05, 0.06)
		var white := Color(0.93, 0.93, 0.91)
		var blue := Color(0.10, 0.52, 0.86)
		var rad := h * 0.07
		_rr(r, black, rad)
		var b := h * 0.045
		var inner := r.grow(-b)
		_rr(inner, white, rad * 0.6)
		# الشريط الأزرق على اليمين
		var sw := w * 0.105
		var strip := Rect2(inner.end.x - sw - b * 0.3, inner.position.y + b * 0.3, sw, inner.size.y - b * 0.6)
		_rr(strip, blue, rad * 0.5)
		# مثلث أسود أعلى الشريط
		var cx := strip.position.x + sw * 0.5
		var ty := strip.position.y + strip.size.y * 0.10
		var tw := sw * 0.40
		draw_colored_polygon(PackedVector2Array([Vector2(cx, ty), Vector2(cx + tw, ty + tw * 1.5), Vector2(cx - tw, ty + tw * 1.5)]), black)
		# سيفان متقاطعان أسفل الشريط
		var sy := strip.position.y + strip.size.y * 0.82
		draw_line(Vector2(cx - tw, sy - tw), Vector2(cx + tw, sy + tw), black, maxf(1.5, h * 0.018), true)
		draw_line(Vector2(cx + tw, sy - tw), Vector2(cx - tw, sy + tw), black, maxf(1.5, h * 0.018), true)
		# فواصل اللوحة (4 مربعات) زي اللوحة الحقيقية
		var lc := Color(0.05, 0.05, 0.06, 0.55)
		var lx := strip.position.x - b * 0.6
		var mx := (inner.position.x + lx) * 0.5
		draw_line(Vector2(mx, inner.position.y), Vector2(mx, inner.end.y), lc, maxf(1.0, h * 0.012))
		draw_line(Vector2(inner.position.x, h * 0.5), Vector2(lx, h * 0.5), lc, maxf(1.0, h * 0.012))
		draw_line(Vector2(lx, inner.position.y), Vector2(lx, inner.end.y), black, maxf(1.0, h * 0.015))

		# إطار أصفر حول الخانة اللي تكتب فيها
		for i in _les.size():
			if _les[i].has_focus():
				var cr: Rect2 = CELL_RECTS[i]
				draw_rect(Rect2(cr.position.x * w, cr.position.y * h, cr.size.x * w, cr.size.y * h), Color(0.98, 0.86, 0.08), false, maxf(2.0, h * 0.02))

	func _rr(rc: Rect2, c: Color, rad: float) -> void:
		var sb := StyleBoxFlat.new()
		sb.bg_color = c
		sb.set_corner_radius_all(int(rad))
		sb.anti_aliasing = true
		draw_style_box(sb, rc)


# ───────────────────────────── رسم الأيقونات (مرسومة بالكود) ─────────────────────────────

class IconBox extends Control:
	var kind := ""
	var col := Color.WHITE
	var lw := 3.0

	func _init(k: String = "", c: Color = Color.WHITE, w: float = 3.0) -> void:
		kind = k
		col = c
		lw = w

	func _draw() -> void:
		var m := minf(size.x, size.y)
		var r := Rect2((size - Vector2(m, m)) * 0.5, Vector2(m, m))
		CarIcons.draw_icon(self, kind, r, col, lw)


# ───────────────────────────── عناصر مرسومة ─────────────────────────────

class Tap extends Control:
	signal tapped
	## أكبر حركة (بكسل) تُعتبر ضغطة؛ أكثر منها = تمرير/سحب فما يُحسب ضغط
	const MOVE_LIMIT := 22.0
	var _last := 0
	var _tp_held := false
	var _tp_down := Vector2.ZERO

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_PASS  # الحدث يوصل للـ ScrollContainer فيقدر يمرّر القائمة

	## الضغطة تُحسب عند رفع الإصبع وبدون سحب (كان يُحسب عند اللمس فتنضغط الخيارات بالغلط أثناء التمرير)
	func _gui_input(event: InputEvent) -> void:
		var pos := Vector2.ZERO
		var is_down := false
		if event is InputEventMouseButton:
			var mb := event as InputEventMouseButton
			if mb.button_index != MOUSE_BUTTON_LEFT:
				return
			is_down = mb.pressed
			pos = mb.position
		elif event is InputEventScreenTouch:
			var st := event as InputEventScreenTouch
			if st.canceled:
				_tp_held = false
				return
			is_down = st.pressed
			pos = st.position
		else:
			return
		if is_down:
			_tp_held = true
			_tp_down = pos
			return
		if not _tp_held:
			return
		_tp_held = false
		if (pos - _tp_down).length() > MOVE_LIMIT:
			return
		var now := Time.get_ticks_msec()
		if now - _last < 120:
			return   # لمسة الشاشة + الماوس المحاكى لنفس الضغطة
		_last = now
		tapped.emit()


class BackBox extends Tap:
	var font: Font
	var k := 1.0

	func _init(f: Font = null, kk: float = 1.0) -> void:
		super()
		font = f
		k = kk

	func _draw() -> void:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.98, 0.86, 0.08)
		sb.set_corner_radius_all(int(3 * k))
		draw_style_box(sb, Rect2(Vector2.ZERO, size))
		var dark := Color(0.06, 0.06, 0.03)
		var c := Vector2(size.x * 0.5, size.y * 0.36)
		var h := size.y * 0.20
		draw_polyline(PackedVector2Array([c + Vector2(h * 0.55, -h), c + Vector2(-h * 0.55, 0), c + Vector2(h * 0.55, h)]), dark, 4.0 * k, true)
		if font != null:
			var px := maxi(8, int(size.y * 0.17))
			var t := "رجوع"
			var ts := font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, px)
			draw_string(font, Vector2((size.x - ts.x) * 0.5, size.y * 0.90), t, HORIZONTAL_ALIGNMENT_LEFT, -1, px, dark)


class ListBtn extends Tap:
	var font: Font
	var k := 1.0

	func _init(f: Font = null, kk: float = 1.0) -> void:
		super()
		font = f
		k = kk

	func _draw() -> void:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.06, 0.06, 0.07, 0.85)
		sb.border_color = Color(1, 1, 1, 0.16)
		sb.set_border_width_all(maxi(1, int(1.5 * k)))
		sb.set_corner_radius_all(int(3 * k))
		draw_style_box(sb, Rect2(Vector2.ZERO, size))
		var c := Vector2(size.x * 0.5, size.y * 0.36)
		var h := size.y * 0.16
		draw_polyline(PackedVector2Array([c + Vector2(-h, h * 0.5), c + Vector2(0, -h * 0.5), c + Vector2(h, h * 0.5)]), Color(0.97, 0.97, 0.98), 4.0 * k, true)
		if font != null:
			var px := maxi(8, int(size.y * 0.16))
			var t := "السيارات"
			var ts := font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, px)
			draw_string(font, Vector2((size.x - ts.x) * 0.5, size.y * 0.86), t, HORIZONTAL_ALIGNMENT_LEFT, -1, px, Color(0.85, 0.87, 0.90))


class TabBtn extends Tap:
	var text := ""
	var icon := ""
	var font: Font
	var k := 1.0
	var _down := false

	func _init(t: String = "", ic: String = "", f: Font = null, kk: float = 1.0) -> void:
		super()
		text = t
		icon = ic
		font = f
		k = kk

	func _draw() -> void:
		var sb := StyleBoxFlat.new()
		sb.set_corner_radius_all(int(2 * k))
		sb.bg_color = Color(0.09, 0.09, 0.10, 0.90)
		sb.border_color = Color(1, 1, 1, 0.13)
		sb.set_border_width_all(maxi(1, int(1.5 * k)))
		draw_style_box(sb, Rect2(Vector2.ZERO, size))
		var col := Color(0.97, 0.97, 0.98)
		var isz := size.y * 0.44
		CarIcons.draw_icon(self, icon, Rect2(Vector2((size.x - isz) * 0.5, size.y * 0.10), Vector2(isz, isz)), col, maxf(1.6, 2.6 * k))
		if font != null:
			var fpx := maxi(8, int(size.y * 0.21))
			var ts := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fpx)
			draw_string(font, Vector2((size.x - ts.x) * 0.5, size.y * 0.90), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fpx, col)


class Tile extends Tap:
	var text := ""
	var icon := ""
	var font: Font
	var k := 1.0
	var selected := false

	func _init(t: String = "", ic: String = "", f: Font = null, kk: float = 1.0) -> void:
		super()
		text = t
		icon = ic
		font = f
		k = kk

	func _draw() -> void:
		var sb := StyleBoxFlat.new()
		sb.set_corner_radius_all(int(6 * k))
		sb.anti_aliasing = true
		sb.bg_color = Color(0.0, 0.0, 0.0, 0.96)
		sb.border_color = Color(0.98, 0.86, 0.08) if selected else Color(1, 1, 1, 0.16)
		sb.set_border_width_all(maxi(1, int((3.0 if selected else 1.5) * k)))
		draw_style_box(sb, Rect2(Vector2.ZERO, size))
		var isz := size.y * 0.42
		CarIcons.draw_icon(self, icon, Rect2(Vector2((size.x - isz) * 0.5, size.y * 0.14), Vector2(isz, isz)), Color(1, 1, 1, 0.20), maxf(1.6, 2.4 * k))
		if font != null:
			var fpx := maxi(8, int(size.y * 0.15))
			var ts := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fpx)
			var col := Color(0.98, 0.86, 0.08) if selected else Color(0.85, 0.87, 0.90)
			draw_string(font, Vector2((size.x - ts.x) * 0.5, size.y * 0.88), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fpx, col)


class StickerTile extends Tap:
	var id := ""
	var font: Font
	var k := 1.0
	var selected := false
	var chk: ImageTexture

	func _init(sid: String = "", f: Font = null, kk: float = 1.0, checker: ImageTexture = null) -> void:
		super()
		id = sid
		font = f
		k = kk
		chk = checker

	func _draw() -> void:
		var sb := StyleBoxFlat.new()
		sb.set_corner_radius_all(int(6 * k))
		sb.anti_aliasing = true
		sb.bg_color = Color(0.0, 0.0, 0.0, 0.96)
		sb.border_color = Color(0.98, 0.86, 0.08) if selected else Color(1, 1, 1, 0.16)
		sb.set_border_width_all(maxi(1, int((3.0 if selected else 1.5) * k)))
		draw_style_box(sb, Rect2(Vector2.ZERO, size))
		var m := 6.0 * k
		var area := Rect2(m, m, size.x - m * 2.0, size.y * 0.70 - m)
		if chk != null:
			draw_texture_rect(chk, area, true)
		var th := StickerDB.thumb(id)
		if th != null:
			var sc := minf(area.size.x / float(th.get_width()), area.size.y / float(th.get_height()))
			var ts := th.get_size() * sc
			draw_texture_rect(th, Rect2(area.position + (area.size - ts) * 0.5, ts), false)
		if font != null:
			var label := StickerDB.name_of(id)
			var fpx := maxi(8, int(size.y * 0.13))
			var tsz := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fpx)
			while tsz.x > size.x - 10.0 * k and fpx > 8:
				fpx -= 1
				tsz = font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fpx)
			var col := Color(0.98, 0.86, 0.08) if selected else Color(0.85, 0.87, 0.90)
			draw_string(font, Vector2((size.x - tsz.x) * 0.5, size.y * 0.91), label, HORIZONTAL_ALIGNMENT_LEFT, -1, fpx, col)


class Swatch extends Tap:
	var col: Color = Color.WHITE
	var selected := false
	var wheel := false

	func _init(c: Color = Color.WHITE, w := false) -> void:
		super()
		col = c
		wheel = w

	func _draw() -> void:
		var center := size * 0.5
		var m := minf(size.x, size.y)
		var r := m * 0.36
		if wheel:
			var n := 36
			for i in range(n):
				var a0 := TAU * float(i) / n
				var a1 := TAU * float(i + 1) / n + 0.02
				draw_arc(center, r * 0.72, a0, a1, 4, Color.from_hsv(float(i) / n, 0.85, 1.0), r * 0.56, true)
			draw_circle(center, r * 0.30, Color(0.05, 0.05, 0.06))
		else:
			draw_circle(center, r, col)
			draw_circle(center + Vector2(-r * 0.25, -r * 0.30), r * 0.36, Color(1, 1, 1, 0.26))
			draw_arc(center, r, 0.0, TAU, 40, Color(1, 1, 1, 0.25), 1.5, true)
		if selected:
			draw_arc(center, m * 0.47, 0.0, TAU, 56, Color(0.98, 0.86, 0.08), maxf(2.0, m * 0.07), true)


class Chip extends Tap:
	var text := ""
	var font: Font
	var fpx := 18
	var k := 1.0
	var selected := false

	func _init(t: String = "", f: Font = null, px: int = 18, kk: float = 1.0) -> void:
		super()
		text = t
		font = f
		fpx = px
		k = kk

	func _draw() -> void:
		var sb := StyleBoxFlat.new()
		sb.set_corner_radius_all(int(4 * k))
		sb.anti_aliasing = true
		if selected:
			sb.bg_color = Color(0.17, 0.15, 0.04, 0.95)
			sb.border_color = Color(0.98, 0.86, 0.08)
			sb.set_border_width_all(maxi(1, int(2 * k)))
		else:
			sb.bg_color = Color(1, 1, 1, 0.06)
			sb.border_color = Color(1, 1, 1, 0.16)
			sb.set_border_width_all(maxi(1, int(1.5 * k)))
		draw_style_box(sb, Rect2(Vector2.ZERO, size))
		if font == null:
			return
		var ts := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fpx)
		var col := Color(0.98, 0.86, 0.08) if selected else Color(0.85, 0.87, 0.90)
		draw_string(font, Vector2((size.x - ts.x) * 0.5, (size.y + ts.y) * 0.5 - ts.y * 0.2), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fpx, col)


class Toggle extends Tap:
	var on := false

	func _init(v := false) -> void:
		super()
		on = v
		tapped.connect(func() -> void:
			on = not on
			queue_redraw())

	func _draw() -> void:
		var w := minf(size.x, size.y * 1.8)
		var h := size.y * 0.62
		var r := Rect2(0, (size.y - h) * 0.5, w, h)
		var sb := StyleBoxFlat.new()
		sb.set_corner_radius_all(int(h * 0.5))
		sb.anti_aliasing = true
		sb.bg_color = Color(0.98, 0.86, 0.08, 0.95) if on else Color(1, 1, 1, 0.10)
		sb.border_color = Color(1, 1, 1, 0.22)
		sb.set_border_width_all(1)
		draw_style_box(sb, r)
		var kx := r.position.x + (r.size.x - h * 0.5 - 4.0) if on else r.position.x + h * 0.5 + 4.0
		draw_circle(Vector2(kx, r.position.y + h * 0.5), h * 0.38, Color(0.08, 0.08, 0.04) if on else Color(0.96, 0.97, 0.98))


## بوابة اللمس للمنزلقات: السحب الأفقي/النقرة يخص المنزلق، والسحب العمودي يمرّ للقائمة فتتمرّر بالإصبع.
## (قبل: المنزلق كان يلتقط أي لمسة فيمنع تمرير القائمة لأنه يغطي معظمها)
class TouchGate extends RefCounted:
	var start := Vector2.ZERO
	var down := false
	var locked := false

	## true = الحدث للمنزلق (طبّق القيمة واعمل accept_event)، false = اتركه يمرّ للتمرير
	func filter(event: InputEvent) -> bool:
		if event is InputEventMouseButton:
			return event.pressed
		if event is InputEventMouseMotion:
			return Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
		if event is InputEventScreenTouch:
			if event.pressed:
				start = event.position
				down = true
				locked = false
				return false
			var tap: bool = down and not locked and event.position.distance_to(start) < 14.0
			down = false
			locked = false
			return tap
		if event is InputEventScreenDrag:
			if not down:
				return false
			if locked:
				return true
			var d: Vector2 = event.position - start
			if absf(d.x) > 10.0 and absf(d.x) >= absf(d.y):
				locked = true
				return true
			return false
		return false


class Bar extends Control:
	var _gate := TouchGate.new()
	signal value_changed(v: float)
	var value := 0.5

	func _init(v := 0.5) -> void:
		value = v
		mouse_filter = Control.MOUSE_FILTER_PASS  # STOP كان يمنع وصول السحب العمودي للـ ScrollContainer

	func _gui_input(event: InputEvent) -> void:
		if _gate.filter(event):
			var pad := size.y * 0.4
			value = clampf((event.position.x - pad) / maxf(1.0, size.x - pad * 2.0), 0.0, 1.0)
			value_changed.emit(value)
			queue_redraw()
			accept_event()

	func _draw() -> void:
		var pad := size.y * 0.4
		var y := size.y * 0.5
		var th := maxf(4.0, size.y * 0.14)
		var x0 := pad
		var x1 := size.x - pad
		draw_line(Vector2(x0, y), Vector2(x1, y), Color(1, 1, 1, 0.14), th, true)
		var xv := lerpf(x0, x1, value)
		draw_line(Vector2(x0, y), Vector2(xv, y), Color(0.98, 0.86, 0.08), th, true)
		draw_circle(Vector2(xv, y), size.y * 0.32, Color(0.98, 0.86, 0.08, 0.25))
		draw_circle(Vector2(xv, y), size.y * 0.22, Color(0.96, 0.97, 0.98))


## خيار لون كامل: صف (عنوان + دائرة اللون) وتحته عجلة ألوان + شريط سطوع تظهر عند الضغط
class ColorOpt extends VBoxContainer:
	signal opened
	signal changed(c: Color)
	var color := Color.WHITE
	var _hsv := Vector3(0, 0, 1)
	var _wheel: Wheel
	var _val: ValBar
	var _dot: Dot
	var _body: VBoxContainer
	var _k := 1.0

	func _init(title: String = "", init: Color = Color.WHITE, font: Font = null, k: float = 1.0) -> void:
		_k = k
		color = init
		_hsv = Vector3(init.h, init.s, init.v)
		add_theme_constant_override("separation", int(8 * k))
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var row := HBoxContainer.new()
		row.mouse_filter = Control.MOUSE_FILTER_PASS
		add_child(row)
		var l := Label.new()
		l.text = title
		l.add_theme_font_override("font", font)
		l.add_theme_font_size_override("font_size", maxi(8, int(23 * k)))
		l.add_theme_color_override("font_color", Color(0.97, 0.97, 0.98))
		l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.custom_minimum_size = Vector2(10, 72) * k
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(l)
		_dot = Dot.new(init)
		_dot.custom_minimum_size = Vector2(76, 72) * k
		row.add_child(_dot)
		_dot.tapped.connect(_toggle)
		_body = VBoxContainer.new()
		_body.add_theme_constant_override("separation", int(8 * k))
		_body.visible = false
		add_child(_body)
		_wheel = Wheel.new(_hsv)
		_wheel.custom_minimum_size = Vector2(10, 300) * k
		_wheel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_body.add_child(_wheel)
		_val = ValBar.new(_hsv)
		_val.custom_minimum_size = Vector2(10, 56) * k
		_val.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_body.add_child(_val)
		_wheel.picked.connect(func(h: float, s: float) -> void:
			_hsv.x = h
			_hsv.y = s
			_apply())
		_val.picked.connect(func(v: float) -> void:
			_hsv.z = v
			_apply())

	func _apply() -> void:
		color = Color.from_hsv(_hsv.x, _hsv.y, _hsv.z)
		_dot.col = color
		_dot.queue_redraw()
		_wheel.hsv = _hsv
		_wheel.queue_redraw()
		_val.hsv = _hsv
		_val.queue_redraw()
		changed.emit(color)

	func _toggle() -> void:
		if _body.visible:
			collapse()
		else:
			_body.visible = true
			_dot.open = true
			_dot.queue_redraw()
			opened.emit()

	func collapse() -> void:
		_body.visible = false
		_dot.open = false
		_dot.queue_redraw()


class Dot extends Control:
	signal tapped
	var col := Color.WHITE
	var open := false
	var _last := 0
	var _tp_held := false
	var _tp_down := Vector2.ZERO

	func _init(c: Color = Color.WHITE) -> void:
		col = c
		mouse_filter = Control.MOUSE_FILTER_PASS

	func _gui_input(event: InputEvent) -> void:
		var pos := Vector2.ZERO
		var is_down := false
		if event is InputEventMouseButton:
			var mb := event as InputEventMouseButton
			if mb.button_index != MOUSE_BUTTON_LEFT:
				return
			is_down = mb.pressed
			pos = mb.position
		elif event is InputEventScreenTouch:
			var st := event as InputEventScreenTouch
			if st.canceled:
				_tp_held = false
				return
			is_down = st.pressed
			pos = st.position
		else:
			return
		if is_down:
			_tp_held = true
			_tp_down = pos
			return
		if not _tp_held:
			return
		_tp_held = false
		if (pos - _tp_down).length() > 22.0:
			return
		var now := Time.get_ticks_msec()
		if now - _last < 120:
			return
		_last = now
		tapped.emit()

	func _draw() -> void:
		var c := size * 0.5
		var m := minf(size.x, size.y)
		var r := m * 0.36
		var n := 36
		for i in range(n):
			var a0 := TAU * float(i) / n
			var a1 := TAU * float(i + 1) / n + 0.03
			draw_arc(c, r + m * 0.085, a0, a1, 3, Color.from_hsv(float(i) / n, 0.9, 1.0), m * 0.10, true)
		draw_circle(c, r, col)
		draw_circle(c + Vector2(-r * 0.25, -r * 0.30), r * 0.34, Color(1, 1, 1, 0.22))
		if open:
			draw_arc(c, m * 0.49, 0.0, TAU, 48, Color(0.98, 0.86, 0.08), maxf(2.0, m * 0.04), true)


class Wheel extends Control:
	signal picked(h: float, s: float)
	static var _tex: ImageTexture
	var hsv := Vector3(0, 0, 1)

	func _init(v: Vector3 = Vector3(0, 0, 1)) -> void:
		hsv = v
		mouse_filter = Control.MOUSE_FILTER_STOP

	static func _texture() -> ImageTexture:
		if _tex == null:
			var n := 128
			var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
			var half := n * 0.5
			for y in range(n):
				for x in range(n):
					var dx := (x + 0.5 - half) / half
					var dy := (y + 0.5 - half) / half
					var d := sqrt(dx * dx + dy * dy)
					if d > 1.0:
						img.set_pixel(x, y, Color(0, 0, 0, 0))
					else:
						var h := fposmod(atan2(dy, dx) / TAU, 1.0)
						img.set_pixel(x, y, Color.from_hsv(h, d, 1.0, clampf((1.0 - d) * half, 0.0, 1.0)))
			_tex = SafeTex.from_image(img)
		return _tex

	func _rect() -> Rect2:
		var m := minf(size.x, size.y)
		return Rect2((size - Vector2(m, m)) * 0.5, Vector2(m, m))

	func _gui_input(event: InputEvent) -> void:
		var down: bool = Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
		if (event is InputEventMouseButton and event.pressed) or (event is InputEventMouseMotion and down) or event is InputEventScreenDrag or (event is InputEventScreenTouch and event.pressed):
			var r := _rect()
			var c := r.position + r.size * 0.5
			var v: Vector2 = event.position - c
			var s := clampf(v.length() / (r.size.x * 0.5), 0.0, 1.0)
			var h := fposmod(v.angle() / TAU, 1.0)
			hsv.x = h
			hsv.y = s
			picked.emit(h, s)
			queue_redraw()
			accept_event()

	func _draw() -> void:
		var r := _rect()
		draw_texture_rect(_texture(), r, false, Color(hsv.z, hsv.z, hsv.z, 1.0))
		var c := r.position + r.size * 0.5
		var a := hsv.x * TAU
		var p := c + Vector2(cos(a), sin(a)) * hsv.y * r.size.x * 0.5
		draw_circle(p, r.size.x * 0.045, Color(0, 0, 0, 0.55))
		draw_arc(p, r.size.x * 0.04, 0.0, TAU, 20, Color(1, 1, 1), maxf(2.0, r.size.x * 0.012), true)


class ValBar extends Control:
	var _gate := TouchGate.new()
	signal picked(v: float)
	var hsv := Vector3(0, 0, 1)

	func _init(v: Vector3 = Vector3(0, 0, 1)) -> void:
		hsv = v
		mouse_filter = Control.MOUSE_FILTER_PASS  # STOP كان يمنع وصول السحب العمودي للـ ScrollContainer

	func _gui_input(event: InputEvent) -> void:
		if _gate.filter(event):
			var pad := size.y * 0.4
			hsv.z = clampf((event.position.x - pad) / maxf(1.0, size.x - pad * 2.0), 0.0, 1.0)
			picked.emit(hsv.z)
			queue_redraw()
			accept_event()

	func _draw() -> void:
		var pad := size.y * 0.4
		var y0 := size.y * 0.5 - size.y * 0.16
		var h := size.y * 0.32
		var steps := 24
		var w := (size.x - pad * 2.0) / steps
		for i in range(steps):
			var v := float(i) / (steps - 1)
			draw_rect(Rect2(pad + i * w, y0, w + 1.0, h), Color.from_hsv(hsv.x, hsv.y, v))
		var xv := pad + (size.x - pad * 2.0) * hsv.z
		draw_circle(Vector2(xv, size.y * 0.5), size.y * 0.30, Color(0, 0, 0, 0.35))
		draw_circle(Vector2(xv, size.y * 0.5), size.y * 0.22, Color(0.97, 0.97, 0.98))


## منزلق بعنوان وقيمة ظاهرة (0..1 داخلياً). يحوّل اللوحة للقيمة الحقيقية
class DSlider extends Control:
	var _gate := TouchGate.new()
	signal changed(t: float)
	var title := ""
	var val_text := ""
	var t := 0.5
	var font: Font
	var k := 1.0

	func _init(ttl: String = "", f: Font = null, kk: float = 1.0) -> void:
		title = ttl
		font = f
		k = kk
		mouse_filter = Control.MOUSE_FILTER_PASS  # STOP كان يمنع وصول السحب العمودي للـ ScrollContainer
		custom_minimum_size = Vector2(10, 84) * kk

	func set_state(nt: float, txt: String) -> void:
		t = clampf(nt, 0.0, 1.0)
		val_text = txt
		queue_redraw()

	func _gui_input(event: InputEvent) -> void:
		if _gate.filter(event):
			var pad := size.y * 0.30
			t = clampf((event.position.x - pad) / maxf(1.0, size.x - pad * 2.0), 0.0, 1.0)
			changed.emit(t)
			queue_redraw()
			accept_event()

	func _draw() -> void:
		var pad := size.y * 0.30
		var y := size.y * 0.72
		var th := maxf(4.0, size.y * 0.09)
		var x0 := pad
		var x1 := size.x - pad
		if font != null:
			var fpx := maxi(8, int(21 * k))
			draw_string(font, Vector2(pad * 0.4, size.y * 0.30), title, HORIZONTAL_ALIGNMENT_LEFT, size.x * 0.62, fpx, Color(0.72, 0.74, 0.78))
			draw_string(font, Vector2(size.x * 0.40, size.y * 0.30), val_text, HORIZONTAL_ALIGNMENT_RIGHT, size.x * 0.60 - pad * 0.4, fpx, Color(0.98, 0.86, 0.08))
		draw_line(Vector2(x0, y), Vector2(x1, y), Color(1, 1, 1, 0.14), th, true)
		var xv := lerpf(x0, x1, t)
		draw_line(Vector2(x0, y), Vector2(xv, y), Color(0.98, 0.86, 0.08), th, true)
		draw_circle(Vector2(xv, y), size.y * 0.21, Color(0.98, 0.86, 0.08, 0.25))
		draw_circle(Vector2(xv, y), size.y * 0.14, Color(0.96, 0.97, 0.98))


## لوحة سحب ثنائية الأبعاد: تحريك الملصق على سطح السيارة (يمين/يسار = u، فوق/تحت = v)
class DPad extends Control:
	signal moved(u: float, v: float)
	var u := 0.0
	var v := 0.0
	var tex: Texture2D
	var surf_name := ""
	var font: Font
	var k := 1.0

	func _init(f: Font = null, kk: float = 1.0) -> void:
		font = f
		k = kk
		mouse_filter = Control.MOUSE_FILTER_STOP

	func setup(t: Texture2D, sname: String, nu: float, nv: float) -> void:
		tex = t
		surf_name = sname
		u = nu
		v = nv
		queue_redraw()

	func _gui_input(event: InputEvent) -> void:
		var pressed_left: bool = Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
		if (event is InputEventMouseButton and event.pressed) or (event is InputEventMouseMotion and pressed_left) or event is InputEventScreenDrag or (event is InputEventScreenTouch and event.pressed):
			u = clampf(event.position.x / maxf(1.0, size.x) * 2.0 - 1.0, -1.0, 1.0)
			v = clampf(event.position.y / maxf(1.0, size.y) * 2.0 - 1.0, -1.0, 1.0)
			moved.emit(u, v)
			queue_redraw()
			accept_event()

	func _draw() -> void:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.02, 0.02, 0.03, 0.9)
		sb.border_color = Color(1, 1, 1, 0.22)
		sb.set_border_width_all(maxi(1, int(1.5 * k)))
		sb.set_corner_radius_all(int(6 * k))
		draw_style_box(sb, Rect2(Vector2.ZERO, size))
		var gc := Color(1, 1, 1, 0.09)
		for i in range(1, 4):
			draw_line(Vector2(size.x * i / 4.0, 0), Vector2(size.x * i / 4.0, size.y), gc, 1.0)
			draw_line(Vector2(0, size.y * i / 4.0), Vector2(size.x, size.y * i / 4.0), gc, 1.0)
		draw_line(Vector2(size.x * 0.5, 0), Vector2(size.x * 0.5, size.y), Color(0.98, 0.86, 0.08, 0.28), 1.5)
		draw_line(Vector2(0, size.y * 0.5), Vector2(size.x, size.y * 0.5), Color(0.98, 0.86, 0.08, 0.28), 1.5)
		var pos := Vector2((u * 0.5 + 0.5) * size.x, (v * 0.5 + 0.5) * size.y)
		if tex != null:
			var box := 54.0 * k
			var sc := minf(box / float(tex.get_width()), box / float(tex.get_height()))
			var ts := tex.get_size() * sc
			draw_texture_rect(tex, Rect2(pos - ts * 0.5, ts), false, Color(1, 1, 1, 0.85))
		draw_circle(pos, 7.0 * k, Color(0.98, 0.86, 0.08, 0.35))
		draw_circle(pos, 4.0 * k, Color(0.98, 0.86, 0.08))
		if font != null:
			draw_string(font, Vector2(10.0 * k, 24.0 * k), surf_name, HORIZONTAL_ALIGNMENT_LEFT, size.x - 20.0 * k, maxi(8, int(19 * k)), Color(0.72, 0.74, 0.78))


## خانة ملصق في قائمة ملصقات السيارة (للتحديد)
class DecalTile extends Tap:
	var id := ""
	var idx := 0
	var k := 1.0
	var chk: ImageTexture
	var font: Font
	var selected := false

	func _init(sid: String = "", i: int = 0, kk: float = 1.0, checker: ImageTexture = null, f: Font = null) -> void:
		super()
		id = sid
		idx = i
		k = kk
		chk = checker
		font = f

	func _draw() -> void:
		var sb := StyleBoxFlat.new()
		sb.set_corner_radius_all(int(6 * k))
		sb.anti_aliasing = true
		sb.bg_color = Color(0, 0, 0, 0.96)
		sb.border_color = Color(0.98, 0.86, 0.08) if selected else Color(1, 1, 1, 0.16)
		sb.set_border_width_all(maxi(1, int((3.0 if selected else 1.5) * k)))
		draw_style_box(sb, Rect2(Vector2.ZERO, size))
		var m := 5.0 * k
		var area := Rect2(m, m, size.x - m * 2.0, size.y - m * 2.0)
		if chk != null:
			draw_texture_rect(chk, area, true)
		var th := StickerDB.thumb(id)
		if th != null:
			var sc := minf(area.size.x / float(th.get_width()), area.size.y / float(th.get_height()))
			var ts := th.get_size() * sc
			draw_texture_rect(th, Rect2(area.position + (area.size - ts) * 0.5, ts), false)
		if font != null:
			draw_string(font, Vector2(m + 3.0 * k, size.y - m - 2.0 * k), str(idx + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(8, int(17 * k)), Color(0.98, 0.86, 0.08))
