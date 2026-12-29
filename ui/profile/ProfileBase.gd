extends Control
## الثوابت والمتغيرات والإشارات المشتركة

signal closed
signal applied(player_name: String, color_index: int)
signal settings_requested
## يصدر عند دخول/خروج الكراج (منطقة السيارات): القائمة الرئيسية تخفي شريط التنقل داخل الكراج
signal garage_changed(in_garage: bool)

const Icons = preload("res://ui/Icons.gd")
const PP = preload("res://ui/PlayerProfile.gd")
const UiFx = preload("res://ui/UiFx.gd")
const CarEditPanelScript = preload("res://ui/car_edit/CarEditPanel.gd")
const StickerGizmoScript = preload("res://ui/StickerGizmo.gd")

const REF_W := 1672.0
const REF_H := 941.0
## مدة حركة الكاميرا بين مشهد الشخصية ومنطقة السيارات (ثانية)
const CAM_MOVE_TIME := 1.4
## تكبير واجهة صفحة البروفايل (الشريط العلوي + لوحة الملف الشخصي + لوحة المظهر + زر الكراج). 1.2 = +20%.
## لا يشمل واجهة الكراج (CarEditPanel) لأن لوحتها تملأ ارتفاع الشاشة أصلاً.
const HUD_SCALE := 1.2

const CYAN := Color(0.30, 0.90, 0.96)
const CYAN_DIM := Color(0.22, 0.80, 0.88, 0.60)
const PANEL_BG := Color(0.025, 0.07, 0.11, 0.84)
const GREEN := Color(0.40, 0.92, 0.56)
const DARK_TEXT := Color(0.02, 0.10, 0.06)
const WHITE_SOFT := Color(0.93, 0.97, 1.0)

## ألوان المجسم تأتي من PlayerProfile (نفس الألوان التي يُلوَّن بها اللاعب داخل اللعبة).
## ألوان صور الاسكنات الخمس (الأول متاح، الباقي "قريبا")
const SKIN_TINTS: Array[Color] = [
	Color(0.30, 0.72, 0.95), Color(0.08, 0.08, 0.10), Color(0.80, 0.82, 0.86),
	Color(0.85, 0.62, 0.12), Color(0.52, 0.22, 0.88),
]

var _font: Font
var _name: String = "Player"
var _color_idx: int = 0
var _k: float = 1.0

var _stage_vp: SubViewport
var _avatar_vp: SubViewport
var _stage: GarageStage
var _gizmo: Control   # مربع التحكم بالملصق فوق السيارة
var _char_base_yaw := 0.0
## "character" = مشهد الشخصية والبروفايل، "cars" = منطقة السيارات المفتوحة
var _mode := "character"
var _left_panel: Panel
var _right_panel: Panel
var _mode_btn: Button
var _mode_glyph: Glyph
var _panels_tween: Tween
var _cars_ui: Control
var _car_name: Label
var _cars_tween: Tween
var _swipe_dx := 0.0
var _swipe_lock := 0
var _garage_ui  # CarEditPanel: واجهة الكراج (تبويبات + إحصائيات)
var _title_lbl: Label
var _top_nodes: Array = []  # الشريط العلوي (يختفي داخل الكراج: الكراج له زر رجوع خاص)
var _arrow_btns: Array = []
var _name_edit: LineEdit
var _dots: Array[ColorDot] = []
var _thumb0: SkinThumb
var _skin_thumbs: Array = []
## معرّف السكن لكل خانة بالترتيب (فارغ = مقفول "قريبا"). أضف سكناً جديداً هنا + في CharacterSkin.SKINS.
const SkinPreviewScript = preload("res://ui/SkinPreview.gd")
const SKIN_IDS: Array[StringName] = [&"ybot", &"swat", &"ch18", &"ch08", &"ch15"]
var _toast: PanelContainer
var _toast_label: Label
var _toast_tween: Tween
var _dragging := false
var _touch_ms := 0   # آخر لمسة حقيقية: نتجاهل الماوس المحاكى منها (كان السحب يتضاعف)
var _inset: float = 0.0  # عرض شريط التنقل على اليمين بالبكسل: اللوحة اليمنى تبتعد عنه


# ───────────────────────────── حفظ تعديلات الكراج ─────────────────────────────
# التعديلات (لوحة، زجاج...) تبقى مسودة لحد ما تضغط "حفظ" عند الخروج؛ بعد الحفظ أي سيارة تطلبها في اللعبة تجيك بنفس الشكل،
# واللاعبين الثانيين يشوفون سيارتك بتعديلاتك وإنت تشوف سياراتهم بتعديلاتهم.

var _save_dlg: Control


var _gp: Dictionary = {}   # garage pinch: touch index -> screen position
var _gp_dist := 0.0


# ───────────────────────────── عناصر مرسومة ─────────────────────────────

class TapControl extends Control:
	signal tapped

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_STOP

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			tapped.emit()
			accept_event()
		elif event is InputEventScreenTouch and event.pressed:
			tapped.emit()
			accept_event()


class Glyph extends Control:
	var kind: String = "chevron_l"
	var tint: Color = Color.WHITE
	var line_w: float = 3.0

	func _init(kind_in: String = "chevron_l", tint_in: Color = Color.WHITE, width_in: float = 3.0) -> void:
		kind = kind_in
		tint = tint_in
		line_w = width_in
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		match kind:
			"chevron_l":
				draw_polyline(PackedVector2Array([Vector2(w * 0.8, h * 0.08), Vector2(w * 0.2, h * 0.5), Vector2(w * 0.8, h * 0.92)]), tint, line_w, true)
			"chevron_r":
				draw_polyline(PackedVector2Array([Vector2(w * 0.2, h * 0.08), Vector2(w * 0.8, h * 0.5), Vector2(w * 0.2, h * 0.92)]), tint, line_w, true)
			"fullscreen":
				var a: float = 0.32
				var m: float = 0.06
				draw_polyline(PackedVector2Array([Vector2(w * m, h * a), Vector2(w * m, h * m), Vector2(w * a, h * m)]), tint, line_w, true)
				draw_polyline(PackedVector2Array([Vector2(w * (1.0 - a), h * m), Vector2(w * (1.0 - m), h * m), Vector2(w * (1.0 - m), h * a)]), tint, line_w, true)
				draw_polyline(PackedVector2Array([Vector2(w * m, h * (1.0 - a)), Vector2(w * m, h * (1.0 - m)), Vector2(w * a, h * (1.0 - m))]), tint, line_w, true)
				draw_polyline(PackedVector2Array([Vector2(w * (1.0 - a), h * (1.0 - m)), Vector2(w * (1.0 - m), h * (1.0 - m)), Vector2(w * (1.0 - m), h * (1.0 - a))]), tint, line_w, true)
			"pencil":
				draw_line(Vector2(w * 0.34, h * 0.66), Vector2(w * 0.80, h * 0.20), tint, w * 0.20, true)
				draw_colored_polygon(PackedVector2Array([Vector2(w * 0.14, h * 0.88), Vector2(w * 0.22, h * 0.62), Vector2(w * 0.40, h * 0.80)]), tint)
				draw_line(Vector2(w * 0.50, h * 0.92), Vector2(w * 0.92, h * 0.92), tint, maxf(1.5, line_w * 0.6), true)
			"car":
				draw_polyline(PackedVector2Array([Vector2(w * 0.04, h * 0.70), Vector2(w * 0.04, h * 0.52), Vector2(w * 0.20, h * 0.46), Vector2(w * 0.32, h * 0.18), Vector2(w * 0.68, h * 0.18), Vector2(w * 0.82, h * 0.46), Vector2(w * 0.96, h * 0.52), Vector2(w * 0.96, h * 0.70), Vector2(w * 0.04, h * 0.70)]), tint, line_w * 0.8, true)
				draw_line(Vector2(w * 0.20, h * 0.46), Vector2(w * 0.82, h * 0.46), tint, line_w * 0.6, true)
				draw_circle(Vector2(w * 0.27, h * 0.74), h * 0.15, tint)
				draw_circle(Vector2(w * 0.73, h * 0.74), h * 0.15, tint)
			"hanger":
				draw_arc(Vector2(w * 0.5, h * 0.22), w * 0.12, deg_to_rad(-210.0), deg_to_rad(80.0), 20, tint, line_w, true)
				draw_polyline(PackedVector2Array([Vector2(w * 0.5, h * 0.34), Vector2(w * 0.5, h * 0.5), Vector2(w * 0.06, h * 0.80), Vector2(w * 0.94, h * 0.80), Vector2(w * 0.5, h * 0.5)]), tint, line_w, true)


class ColorDot extends TapControl:
	var col: Color = Color.WHITE
	var selected: bool = false

	func _init(c: Color = Color.WHITE) -> void:
		col = c

	func _draw() -> void:
		var center: Vector2 = size * 0.5
		var m: float = minf(size.x, size.y)
		var r: float = m * 0.34
		draw_circle(center, r, col)
		draw_circle(center + Vector2(-r * 0.25, -r * 0.30), r * 0.38, Color(1, 1, 1, 0.28))
		draw_arc(center, r, 0.0, TAU, 40, Color(1, 1, 1, 0.25), 1.5, true)
		if selected:
			draw_arc(center, m * 0.46, 0.0, TAU, 56, Color(0.30, 0.90, 0.96), maxf(2.0, m * 0.07), true)
			draw_arc(center, m * 0.46, 0.0, TAU, 56, Color(0.30, 0.90, 0.96, 0.25), maxf(5.0, m * 0.16), true)


class SkinThumb extends TapControl:
	## The icon is a LIVE 3D model of the skin (ui/SkinPreview.gd: same model / skin / idle pose as the player); the flat pictures below
	## are only a fallback if the 3D model could not be built. The selected skin is animated and turns slowly, the others are posed once.
	var tint: Color = Color(0.3, 0.7, 0.95):
		set(v):
			tint = v
			if preview != null and is_instance_valid(preview):
				preview.call("set_tint", v)
	var selected: bool = false:
		set(v):
			selected = v
			if preview != null and is_instance_valid(preview):
				preview.set("live", v)
	var locked: bool = false
	var is_ybot: bool = false
	var skin_id: StringName = &""
	var order: int = 0            # position in the row: spreads the building of the 3D models over a few frames
	var preview: Control = null
	## أيقونات اختيارية للسكنات الإضافية: ضع ui/icons/skin_ch18.png و skin_ch08.png و skin_ch15.png؛ وبدونها تظهر أيقونة SWAT ملوّنة مؤقتاً.
	const EXTRA_ICONS := {&"ch18": "res://ui/icons/skin_ch18.png", &"ch08": "res://ui/icons/skin_ch08.png", &"ch15": "res://ui/icons/skin_ch15.png"}
	static var _extra_tex: Dictionary = {}
	static var YBOT_TEX: Texture2D = (load("res://ui/icons/skin_ybot.png") if ResourceLoader.exists("res://ui/icons/skin_ybot.png") else null)
	static var SWAT_TEX: Texture2D = (load("res://ui/icons/skin_swat.png") if ResourceLoader.exists("res://ui/icons/skin_swat.png") else null)

	func _ready() -> void:
		if locked or skin_id == &"":
			return
		var pv: Control = SkinPreviewScript.new()
		pv.set("skin_id", skin_id)
		pv.set("tint", tint)
		pv.set("delay_frames", 3 + order * 6)
		pv.set("live", selected)
		pv.connect("failed", func() -> void:
			if is_instance_valid(pv):
				pv.queue_free()
			preview = null
			queue_redraw())
		preview = pv
		add_child(pv)
		_layout_preview()
		resized.connect(_layout_preview)

	func _layout_preview() -> void:
		if preview == null or not is_instance_valid(preview) or size.x <= 0.0:
			return
		var pad: float = 3.0 * (size.x / 62.0)
		preview.position = Vector2(pad, pad)
		preview.size = Vector2(size.x - pad * 2.0, size.y * 0.78 - pad)

	func _draw() -> void:
		var u: float = size.x / 62.0
		var green := Color(0.40, 0.92, 0.56)
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.04, 0.17, 0.26, 0.92) if selected else Color(0.03, 0.09, 0.14, 0.9)
		sb.set_corner_radius_all(int(10.0 * u))
		sb.set_border_width_all(maxi(1, int((2.5 if selected else 1.2) * u)))
		sb.border_color = green if selected else Color(0.25, 0.45, 0.60, 0.55)
		if selected:
			sb.shadow_color = Color(0.4, 0.95, 0.55, 0.35)
			sb.shadow_size = int(8.0 * u)
		sb.anti_aliasing = true
		sb.draw(get_canvas_item(), Rect2(Vector2.ZERO, size))
		if preview == null:
			_draw_figure(u)
		if locked:
			var dim := StyleBoxFlat.new()
			dim.bg_color = Color(0, 0, 0, 0.45)
			dim.set_corner_radius_all(int(10.0 * u))
			dim.draw(get_canvas_item(), Rect2(Vector2.ZERO, size))
		if selected:
			var c := Vector2(size.x * 0.5, size.y * 0.86)
			var r: float = size.x * 0.17
			draw_circle(c, r, green)
			draw_polyline(PackedVector2Array([c + Vector2(-0.45, 0.0) * r, c + Vector2(-0.10, 0.40) * r, c + Vector2(0.50, -0.38) * r]), Color(0.02, 0.20, 0.08), maxf(2.0, 2.0 * u), true)

	func _draw_figure(u: float) -> void:
		# صورة حقيقية للسكن (ui/icons/skin_*.png) بدل الرسم
		var tex: Texture2D = YBOT_TEX if (is_ybot or locked) else SWAT_TEX
		var placeholder := false
		if EXTRA_ICONS.has(skin_id) and not locked:
			if not _extra_tex.has(skin_id) and ResourceLoader.exists(EXTRA_ICONS[skin_id]):
				_extra_tex[skin_id] = ResourceTrace.load_res(EXTRA_ICONS[skin_id]) as Texture2D
			var et: Texture2D = _extra_tex.get(skin_id)
			placeholder = et == null
			tex = et if et != null else SWAT_TEX
		if tex == null:
			return
		var pad: float = 4.0 * u
		var box := Rect2(Vector2(pad, pad), size - Vector2(pad, pad) * 2.0)
		var ts: Vector2 = tex.get_size()
		var sc: float = minf(box.size.x / ts.x, box.size.y / ts.y)
		var dsz: Vector2 = ts * sc
		var r := Rect2(box.position + (box.size - dsz) * 0.5, dsz)
		var mod := Color.WHITE
		if is_ybot or locked:
			mod = tint
		elif placeholder:
			mod = Color(1.0, 0.78, 0.55)
		draw_texture_rect(tex, r, false, mod)


# ───────────────────────── صورة الملف الشخصي ─────────────────────────

var _pic: TextureRect
var _pic_clip: Panel
var _avc: SubViewportContainer
var _file_dialog: FileDialog
