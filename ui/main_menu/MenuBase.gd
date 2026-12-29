extends CanvasLayer
## الثوابت والمتغيرات والإشارات المشتركة

const PP = preload("res://ui/PlayerProfile.gd")
const Icons = preload("res://ui/Icons.gd")
const UiFx = preload("res://ui/UiFx.gd")
const LoadingScreenScript = preload("res://ui/LoadingScreen.gd")
const LOGO = preload("res://ui/icons/logo.png")
const Prefetch = preload("res://boot/Prefetch.gd")
const WarmUp = preload("res://boot/WarmUp.gd")

## غيّر الرقم لو غيّرت شكل الماب وتبي المعاينة تنعاد (المعاينة تنحفظ في user:// عشان ما تنبني كل تشغيل).
const PREVIEW_CACHE_VER := 1
const PREVIEW_CACHE_DIR := "user://map_previews/"
## صور البطاقات الثابتة (مصوّرة مسبقاً بأعلى جودة). اسم الملف = اسم ملف الماب: res://ui/icons/maps/Mountain_Forest.png
const MAP_IMG_DIR := "res://ui/icons/maps/"
## false = لا يبني ولا يصوّر أي ماب وقت التشغيل أبداً (الصور الثابتة فقط)
const LIVE_PREVIEW_FALLBACK := false
const ProfileScreenScript = preload("res://ui/profile/ProfileScreen.gd")

const REF_W := 1600.0
const REF_H := 720.0
const BG := Color(0.025, 0.03, 0.055, 1.0)
const BTN := Color(0.115, 0.125, 0.145, 0.94)
const BTN_HOVER := Color(0.17, 0.18, 0.21, 0.96)
const TEXT := Color(0.96, 0.97, 0.98)
const MUTED := Color(0.58, 0.60, 0.64)
const NAV_BG := Color(0.93, 0.92, 0.96)
const NAV_ICON := Color(0.62, 0.62, 0.66)
const NAV_DARK := Color(0.09, 0.09, 0.11)
const ACCENT := Color(0.45, 0.78, 0.48)
const LAVENDER := Color(0.88, 0.87, 0.96)
const INK := Color(0.10, 0.10, 0.14)
## [أيقونة، مركز الدائرة (y مرجعي)، الصفحة]  — الصفحة الفارغة = ليست صفحة (الإعدادات شاشة مستقلة)
const NAV_ITEMS: Array = [["home", 173.0, "main"], ["globe", 298.0, "mp"], ["person", 422.0, "profile"], ["gear", 546.0, ""]]
const PAGE_ORDER: Array[String] = ["main", "mp", "profile"]

var _root: Control
var _font: SystemFont
var _k := 1.0
var _started := false
var _room_lost := false   # section 7: the host left while my map was still loading: back to the menu as soon as it is up
var _loading_map := false
var _touch_controls: Node
var _fps_hud: Node   # عداد نتيجة ماب الـFPS
var _team_select: Node   # شاشة اختيار الفريق (ماب الـFPS فقط)
var _select_again: bool = false   # رجعنا لاختيار الفريق بعد نهاية مباراة
var _selected_map := "res://world/maps/Rival_Terrain.tscn"
var _map_items: Array[Dictionary] = []
var _previews: Dictionary = {}   # path -> Texture2D
var _cards: Dictionary = {}      # path -> MapCard
var _player_limit := 10
var _profile_screen: Control
var _settings_covering: bool = false   # the full-screen settings are open over the menu
var _target: Control
var _page_main: Control
var _page_mp: Control
var _page_name := "main"
var _page_tw: Tween
var _nav: Panel
var _nav_all: Array = []  # كل عناصر شريط التنقل (الخلفية + القرص + الأيقونات + الأزرار) لإخفائها كاملة
var _nav_disc: Panel
var _nav_icons: Dictionary = {}
var _disc_cy := 173.0
var _rooms_box: VBoxContainer
var _rooms: Array = []
var _toast: Label
var _greet: Label
var _toast_tween: Tween
var _last_size := Vector2.ZERO
var _lan: LanNet
var _overlay: Control
var _intro_done := false
var _loading: Node
var _music: Node   # أغنية الواجهة (MenuMusic.gd)
var _boot_profile_pending := false
var _map_scroll: ScrollContainer   # قائمة المابات (تمرير باللمس يدوي، انظر _input)
var _map_touch := -1               # رقم الإصبع اللي يسحب القائمة (-1 = ما أحد)
var _map_vel := 0.0                # سرعة السحب الأخيرة (للانزلاق بعد رفع الإصبع)


static var _bg_tex: Texture2D
static var _blur_failed := false   # the photo could not be baked on this device: use the old shader path, do not retry on every rebuild
static var _blur_tex: Texture2D   # the menu photo blurred ONCE on the CPU (see MenuCore._menu_blur_texture)


# ───────────────────────────── عناصر مرسومة ─────────────────────────────

class MapCard extends Control:
	signal tapped
	const LIFT := 16.0
	const REST := 24.0
	var _k := 1.0
	var _shadow: Panel
	var _face: Panel
	var _tex: TextureRect
	var _dim: ColorRect
	var _border: Panel
	var _pill: Control
	var _press_pos := Vector2.ZERO
	var _pressing := false
	var _tw: Tween

	func _rs(radius: float, bg: Color) -> StyleBoxFlat:
		var sb := StyleBoxFlat.new()
		sb.bg_color = bg
		sb.set_corner_radius_all(int(radius * _k))
		sb.anti_aliasing = true
		return sb

	func _full(c: Control, top: float) -> void:
		c.anchor_left = 0.0
		c.anchor_right = 1.0
		c.anchor_top = 0.0
		c.anchor_bottom = 1.0
		c.offset_left = 0.0
		c.offset_right = 0.0
		c.offset_top = top * _k
		c.offset_bottom = -REST * _k

	func setup(map_name: String, font: Font, k: float, preview: Texture2D, selected: bool) -> void:
		_k = k
		mouse_filter = Control.MOUSE_FILTER_PASS
		_shadow = Panel.new()
		var ss := _rs(30, Color(0, 0, 0, 0.35))
		ss.shadow_color = Color(0, 0, 0, 0.55)
		ss.shadow_size = int(22 * k)
		ss.shadow_offset = Vector2(0, 10 * k)
		_shadow.add_theme_stylebox_override("panel", ss)
		_shadow.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_shadow)
		_face = Panel.new()
		_face.add_theme_stylebox_override("panel", _rs(30, Color(0.08, 0.10, 0.14)))
		_face.clip_children = CanvasItem.CLIP_CHILDREN_AND_DRAW
		_face.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_face)
		_tex = TextureRect.new()
		_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		_tex.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_face.add_child(_tex)
		var g := Gradient.new()
		g.set_color(0, Color(0, 0, 0, 0.0))
		g.set_color(1, Color(0, 0, 0, 0.82))
		var gt := GradientTexture2D.new()
		gt.gradient = g
		gt.fill_from = Vector2(0.5, 0.42)
		gt.fill_to = Vector2(0.5, 1.0)
		gt.width = 8
		gt.height = 128
		var shade := TextureRect.new()
		shade.texture = gt
		shade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		shade.stretch_mode = TextureRect.STRETCH_SCALE
		shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_face.add_child(shade)
		_dim = ColorRect.new()
		_dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_face.add_child(_dim)
		var nm := Label.new()
		nm.text = map_name
		nm.add_theme_font_override("font", font)
		nm.add_theme_font_size_override("font_size", int(44 * k))
		nm.add_theme_color_override("font_color", Color.WHITE)
		nm.mouse_filter = Control.MOUSE_FILTER_IGNORE
		nm.anchor_top = 1.0
		nm.anchor_bottom = 1.0
		nm.anchor_right = 1.0
		nm.offset_left = 26 * k
		nm.offset_top = -78 * k
		nm.offset_bottom = -14 * k
		nm.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_face.add_child(nm)
		_pill = Panel.new()
		var ps := _rs(20, Color(0.88, 0.87, 0.96))
		_pill.add_theme_stylebox_override("panel", ps)
		_pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_pill.anchor_left = 1.0
		_pill.anchor_right = 1.0
		_pill.offset_left = -150 * k
		_pill.offset_right = -22 * k
		_pill.offset_top = 22 * k
		_pill.offset_bottom = 66 * k
		var pl := Label.new()
		pl.text = "المحدد"
		pl.add_theme_font_override("font", font)
		pl.add_theme_font_size_override("font_size", int(20 * k))
		pl.add_theme_color_override("font_color", Color(0.10, 0.10, 0.14))
		pl.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		pl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		pl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		pl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_pill.add_child(pl)
		_face.add_child(_pill)
		_border = Panel.new()
		var bs := _rs(30, Color(0, 0, 0, 0))
		bs.draw_center = false
		bs.set_border_width_all(maxi(2, int(3 * k)))
		bs.border_color = Color(0.88, 0.87, 0.96, 0.9)
		_border.add_theme_stylebox_override("panel", bs)
		_border.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_border.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_face.add_child(_border)
		if preview != null:
			_tex.texture = preview
		set_selected(selected, false)

	func set_preview(t: Texture2D) -> void:
		_tex.texture = t

	func set_selected(on: bool, animate: bool = true) -> void:
		var top: float = (REST - LIFT) if on else REST
		var bottom: float = -(REST + LIFT) if on else -REST
		var dim_a: float = 0.22 if on else 0.0
		if _tw != null and _tw.is_valid():
			_tw.kill()
		if not animate:
			for c in [_shadow, _face]:
				(c as Control).anchor_left = 0.0
				(c as Control).anchor_right = 1.0
				(c as Control).anchor_top = 0.0
				(c as Control).anchor_bottom = 1.0
				(c as Control).offset_left = 0.0
				(c as Control).offset_right = 0.0
				(c as Control).offset_top = top * _k
				(c as Control).offset_bottom = bottom * _k - 0.0
			_dim.color = Color(0, 0, 0, dim_a)
			_border.modulate.a = 1.0 if on else 0.0
			_pill.modulate.a = 1.0 if on else 0.0
			return
		_tw = create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		for c in [_shadow, _face]:
			_tw.tween_property(c, "offset_top", top * _k, 0.22)
			_tw.tween_property(c, "offset_bottom", bottom * _k, 0.22)
		_tw.tween_property(_dim, "color:a", dim_a, 0.22)
		_tw.tween_property(_border, "modulate:a", 1.0 if on else 0.0, 0.22)
		_tw.tween_property(_pill, "modulate:a", 1.0 if on else 0.0, 0.22)

	func _gui_input(event: InputEvent) -> void:
		var is_press := false
		var is_release := false
		var pos := Vector2.ZERO
		if event is InputEventScreenTouch:
			is_press = event.pressed
			is_release = not event.pressed
			pos = event.position
		elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			is_press = event.pressed
			is_release = not event.pressed
			pos = event.position
		if is_press:
			_press_pos = pos
			_pressing = true
		elif is_release and _pressing:
			_pressing = false
			if pos.distance_to(_press_pos) < 16.0 * _k:
				tapped.emit() # ما نستهلك الحدث: السحب يبقى للتمرير


class LimitSlider extends Control:
	signal value_changed(v: int)
	var min_v := 1
	var max_v := 30
	var value := 10
	var _drag := false

	func _set_from(x: float) -> void:
		var r := size.y * 0.30
		var f := clampf((x - r) / maxf(size.x - 2.0 * r, 1.0), 0.0, 1.0)
		var v := min_v + int(round(f * float(max_v - min_v)))
		if v != value:
			value = v
			value_changed.emit(v)
			queue_redraw()

	func _gui_input(event: InputEvent) -> void:
		var handled := false
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			_drag = event.pressed
			if event.pressed:
				_set_from(event.position.x)
			handled = true
		elif event is InputEventMouseMotion and _drag:
			_set_from(event.position.x)
			handled = true
		elif event is InputEventScreenTouch:
			_drag = event.pressed
			if event.pressed:
				_set_from(event.position.x)
			handled = true
		elif event is InputEventScreenDrag and _drag:
			_set_from(event.position.x)
			handled = true
		if handled:
			accept_event()

	func _draw() -> void:
		var r := size.y * 0.30
		var f := float(value - min_v) / float(max_v - min_v)
		var cy := size.y * 0.5
		var th := size.y * 0.16
		var x0 := r
		var x1 := size.x - r
		var xv := x0 + (x1 - x0) * f
		var accent := Color(0.88, 0.87, 0.96)
		draw_line(Vector2(x0, cy), Vector2(x1, cy), Color(1, 1, 1, 0.14), th, true)
		draw_circle(Vector2(x0, cy), th * 0.5, Color(1, 1, 1, 0.14))
		draw_circle(Vector2(x1, cy), th * 0.5, Color(1, 1, 1, 0.14))
		draw_line(Vector2(x0, cy), Vector2(xv, cy), accent, th, true)
		draw_circle(Vector2(x0, cy), th * 0.5, accent)
		draw_circle(Vector2(xv, cy), r * 1.25, Color(accent, 0.18))
		draw_circle(Vector2(xv, cy), r, Color.WHITE)
		draw_circle(Vector2(xv, cy), r * 0.42, accent.darkened(0.15))


class SignalBars extends Control:
	var ping := 0

	func _draw() -> void:
		var strength := 4 if ping < 60 else (3 if ping < 120 else (2 if ping < 200 else 1))
		var col := Color(0.30, 0.85, 0.40) if strength >= 3 else (Color(0.95, 0.80, 0.25) if strength == 2 else Color(0.90, 0.25, 0.25))
		var bw := size.x / 7.0
		for i in 4:
			var bh := size.y * (0.30 + 0.70 * float(i + 1) / 4.0)
			draw_rect(Rect2(float(i) * bw * 1.7, size.y - bh, bw, bh), col if i < strength else Color(1, 1, 1, 0.16))


class GridGlyph extends Control:
	var col: Color

	func _init(c: Color = Color.GRAY) -> void:
		col = c

	func _draw() -> void:
		var g := size.x * 0.06
		var w := (size.x - g) * 0.5
		var h1 := (size.y - g) * 0.62
		var h2 := (size.y - g) * 0.38
		draw_rect(Rect2(0, 0, w, h1), col)
		draw_rect(Rect2(w + g, 0, w, h2), col)
		draw_rect(Rect2(0, h1 + g, w, h2), col)
		draw_rect(Rect2(w + g, h2 + g, w, h1), col)


class PoliceLights extends Control:
	## أضواء شرطة من الطرفين: أحمر يسار وأزرق يمين، تومض وتختفي وترجع.
	var _red: TextureRect
	var _blue: TextureRect
	var _edge_l: TextureRect
	var _edge_r: TextureRect
	var _t := 0.0

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		var g := Gradient.new()
		g.set_color(0, Color(1, 1, 1, 0.9))
		g.set_color(1, Color(1, 1, 1, 0.0))
		g.add_point(0.35, Color(1, 1, 1, 0.38))
		var gt := GradientTexture2D.new()
		gt.gradient = g
		gt.fill = GradientTexture2D.FILL_RADIAL
		gt.fill_from = Vector2(0.5, 0.5)
		gt.fill_to = Vector2(1.0, 0.5)
		gt.width = 256
		gt.height = 256
		var add := CanvasItemMaterial.new()
		add.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
		_red = _glow(gt, add, -0.32, 0.32)
		_blue = _glow(gt, add, 0.68, 1.32)
		_edge_l = _edge(0.0, 0.03, add)
		_edge_r = _edge(0.97, 1.0, add)

	func _glow(tex: Texture2D, mat: Material, l: float, r: float) -> TextureRect:
		var t := TextureRect.new()
		t.texture = tex
		t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		t.stretch_mode = TextureRect.STRETCH_SCALE
		t.material = mat
		t.mouse_filter = Control.MOUSE_FILTER_IGNORE
		t.anchor_left = l
		t.anchor_right = r
		t.anchor_top = -0.25
		t.anchor_bottom = 1.25
		add_child(t)
		return t

	## A thin light strip on the screen edge that fades inwards. It used to be a hard 0.6% wide rect that only looked soft because a full-screen
	## blur shader ran over it every frame; the soft falloff is now inside this small baked gradient, so no screen blur is needed.
	func _edge(l: float, r: float, mat: Material) -> TextureRect:
		var g := Gradient.new()
		g.set_color(0, Color(1, 1, 1, 1.0))
		g.set_color(1, Color(1, 1, 1, 0.0))
		var gt := GradientTexture2D.new()
		gt.gradient = g
		gt.fill = GradientTexture2D.FILL_LINEAR
		gt.width = 64
		gt.height = 4
		var from_left: bool = l < 0.5
		gt.fill_from = Vector2(0.0, 0.5) if from_left else Vector2(1.0, 0.5)
		gt.fill_to = Vector2(1.0, 0.5) if from_left else Vector2(0.0, 0.5)
		var c := TextureRect.new()
		c.texture = gt
		c.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		c.stretch_mode = TextureRect.STRETCH_SCALE
		c.material = mat
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
		c.anchor_left = l
		c.anchor_right = r
		c.anchor_bottom = 1.0
		add_child(c)
		return c

	func _pulse(t: float) -> float:
		var u := fposmod(t, 1.6)
		var best := 0.0
		for p in [0.0, 0.22, 0.44]:
			best = maxf(best, clampf(1.0 - absf(u - p) / 0.10, 0.0, 1.0))
		return best

	func _process(delta: float) -> void:
		if not is_visible_in_tree():
			return
		_t += delta
		var a := _pulse(_t)
		var b := _pulse(_t + 0.8)
		# the old blur pass also darkened the lights by 28%: same look now that the lights sit on top of the baked photo
		_red.modulate = Color(1.0, 0.10, 0.12, a * 0.62)
		_blue.modulate = Color(0.12, 0.35, 1.0, b * 0.62)
		_edge_l.modulate = Color(1.0, 0.15, 0.15, a * 0.55)
		_edge_r.modulate = Color(0.2, 0.45, 1.0, b * 0.55)
