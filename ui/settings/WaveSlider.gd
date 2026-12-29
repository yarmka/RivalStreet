extends Control
## Volume slider of the reference (section 4).
## The HSlider is real and invisible: the touch layer (SettingsInput._find_at / _slider_to) still targets it.
## Track, fill, three animated waves and the thumb are drawn by a click-through overlay Control on top of it.

const UI = preload("res://ui/UIKit.gd")

const PAD: float = 20.0          # half of the 40px grabber: the thumb centre travels PAD .. width-PAD (same maths as _slider_to)
const BASE_FROM_BOTTOM: float = 15.0
const WAVE_STEP: float = 2.0
# [frequency, speed, phase, color, amplitude factor]
const WAVES: Array = [
	[0.016, 2.1, 0.0, Color(40.0 / 255.0, 140.0 / 255.0, 1.0, 0.95), 1.0],
	[0.024, -1.6, 2.0, Color(120.0 / 255.0, 205.0 / 255.0, 1.0, 0.6), 0.8],
	[0.011, 1.2, 4.0, Color(1.0, 1.0, 1.0, 0.3), 0.6],
]
const FILL_A := Color(0.184314, 0.525490, 1.0, 1.0)   # #2f86ff
const FILL_B := Color(0.352941, 0.721569, 1.0, 1.0)   # #5ab8ff
const THUMB_BLUE := Color(0.239216, 0.607843, 1.0, 1.0)   # #3d9bff
const RING_BLUE := Color(0.294118, 0.552941, 1.0, 1.0)

static var _blank: Texture2D

var slider: HSlider
var key: String = ""
var hot_getter: Callable = Callable()     # (key: String) -> float 0..1, how loud the test tone is for this slider
var muted_getter: Callable = Callable()   # () -> bool

var _ov: Control
var _en: float = 0.0
var _ring: float = 5.0
var _active: float = 0.0
var _track_box: StyleBoxFlat
var _glow_box: StyleBoxFlat
var _fill_box: StyleBoxTexture


func _init(k: String = "", lo: float = 0.0, hi: float = 1.0, step: float = 0.01) -> void:
	key = k
	layout_direction = Control.LAYOUT_DIRECTION_LTR   # the reference slider is direction:ltr
	mouse_filter = Control.MOUSE_FILTER_PASS
	custom_minimum_size = Vector2(120, 54)
	slider = HSlider.new()
	slider.min_value = lo
	slider.max_value = hi
	slider.step = step
	slider.scrollable = false
	slider.focus_mode = Control.FOCUS_NONE
	slider.layout_direction = Control.LAYOUT_DIRECTION_LTR
	slider.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var empty := StyleBoxEmpty.new()
	slider.add_theme_stylebox_override("slider", empty)
	slider.add_theme_stylebox_override("grabber_area", empty)
	slider.add_theme_stylebox_override("grabber_area_highlight", empty)
	var blank: Texture2D = _blank_texture()
	slider.add_theme_icon_override("grabber", blank)
	slider.add_theme_icon_override("grabber_highlight", blank)
	slider.add_theme_icon_override("grabber_disabled", blank)
	slider.value_changed.connect(func(_v: float) -> void: _active = 0.3)
	add_child(slider)

	_ov = Control.new()
	_ov.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ov.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_ov.draw.connect(_draw_overlay)
	add_child(_ov)

	_track_box = StyleBoxFlat.new()
	_track_box.bg_color = Color(1, 1, 1, 0.26)
	_track_box.set_corner_radius_all(3)
	_track_box.anti_aliasing = true
	_glow_box = StyleBoxFlat.new()
	_glow_box.bg_color = Color(63.0 / 255.0, 150.0 / 255.0, 1.0, 0.55)
	_glow_box.set_corner_radius_all(3)
	_glow_box.shadow_color = Color(63.0 / 255.0, 150.0 / 255.0, 1.0, 0.55)
	_glow_box.shadow_size = 12
	_glow_box.anti_aliasing = true
	_fill_box = StyleBoxTexture.new()
	_fill_box.texture = UI.grad_tex(FILL_A, FILL_B, 32, 6, 3.0)
	_fill_box.texture_margin_left = 3.0
	_fill_box.texture_margin_right = 3.0


static func _blank_texture() -> Texture2D:
	if _blank != null:
		return _blank
	var img := Image.create(40, 40, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	_blank = SafeTex.from_image(img)
	return _blank


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	var target: float = 0.0
	if hot_getter.is_valid():
		target = float(hot_getter.call(key))
	_en += (target - _en) * (1.0 - exp(-15.0 * delta))
	_active = maxf(_active - delta, 0.0)
	_ring = lerpf(_ring, 9.0 if _active > 0.0 else 5.0, 1.0 - exp(-14.0 * delta))
	_ov.queue_redraw()


func _draw_overlay() -> void:
	var w: float = _ov.size.x
	var h: float = _ov.size.y
	if w < PAD * 2.0 + 8.0 or h < 30.0:
		return
	var span: float = maxf(slider.max_value - slider.min_value, 0.000001)
	var p: float = clampf((slider.value - slider.min_value) / span, 0.0, 1.0)
	var cw: float = w - PAD * 2.0
	var px: float = p * cw
	var base: float = h - BASE_FROM_BOTTOM
	var muted: bool = muted_getter.is_valid() and bool(muted_getter.call())
	var hot: float = _en

	# track (6px) and fill with glow
	_ov.draw_style_box(_track_box, Rect2(PAD, base - 3.0, cw, 6.0))
	if px >= 1.0:
		var fr := Rect2(PAD, base - 3.0, maxf(px, 6.0), 6.0)
		_ov.draw_style_box(_glow_box, fr)
		_ov.draw_style_box(_fill_box, fr)

	# three waves, only over the filled part
	if px >= 14.0:
		var wt: float = float(Time.get_ticks_msec()) / 1000.0
		var vol: float = clampf(slider.value, 0.0, 1.0)
		var amp: float = (3.0 + 17.0 * (0.3 + 0.7 * vol)) * (0.12 if muted else 1.0) + hot * 24.0
		amp = minf(base - 2.0, amp)
		for layer in WAVES:
			var f: float = layer[0]
			var sp: float = layer[1]
			var ph: float = layer[2]
			var col: Color = layer[3]
			var k: float = layer[4]
			var pts := PackedVector2Array()
			var x: float = WAVE_STEP * 0.5
			while x <= px:
				var u: float = x / px
				var env: float = pow(sin(PI * minf(1.0, u)), 0.85)
				var wv: float = pow(0.5 + 0.5 * sin(x * f * 6.0 + wt * sp + ph + sin(x * 0.02 + wt * 0.7)), 1.4)
				pts.append(Vector2(PAD + x, base + 3.0))
				pts.append(Vector2(PAD + x, base - amp * k * env * wv))
				x += WAVE_STEP
			if pts.size() >= 2:
				_ov.draw_multiline(pts, col, WAVE_STEP)

	# thumb: 24px blue, 3px white border, translucent ring; grows with the sound energy
	var c := Vector2(PAD + px, base)
	var sc: float = 1.0 + hot * 0.18
	var ring_a: float = 0.30 + 0.05 * clampf((_ring - 5.0) / 4.0, 0.0, 1.0)
	_ov.draw_circle(c + Vector2(0, 3.0 * sc), 12.0 * sc + 3.0, Color(0, 0, 0, 0.18), true, -1.0, true)
	_ov.draw_circle(c, (12.0 + _ring) * sc, Color(RING_BLUE.r, RING_BLUE.g, RING_BLUE.b, ring_a), true, -1.0, true)
	_ov.draw_circle(c, 12.0 * sc, Color.WHITE, true, -1.0, true)
	_ov.draw_circle(c, 9.0 * sc, THUMB_BLUE, true, -1.0, true)
