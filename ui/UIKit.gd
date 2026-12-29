extends RefCounted
## Small shared toolkit for the code-built UIs (settings, chat, phone): fonts, flat styleboxes, labels, buttons.
## Use through:  const UI = preload("res://ui/UIKit.gd")

const TEXT := Color(0.95, 0.96, 0.98)
const MUTED := Color(0.62, 0.66, 0.72)
const ACCENT := Color(0.26, 0.60, 0.98)
const DANGER := Color(0.86, 0.22, 0.24)
const GOOD := Color(0.30, 0.80, 0.45)
const SURFACE := Color(0.10, 0.11, 0.14, 0.97)
const SURFACE_2 := Color(0.15, 0.17, 0.21, 1.0)
const SURFACE_3 := Color(0.20, 0.23, 0.28, 1.0)

static var _font: SystemFont
static var _font_bold: SystemFont


static func font(bold: bool = false) -> SystemFont:
	if _font == null:
		_font = SystemFont.new()
		_font.font_names = PackedStringArray(["Noto Sans Arabic UI", "Noto Sans Arabic", "Noto Naskh Arabic", "Roboto", "Arial", "sans-serif"])
		_font.font_weight = 450
		_font_bold = SystemFont.new()
		_font_bold.font_names = _font.font_names
		_font_bold.font_weight = 700
	return _font_bold if bold else _font


static func box(color: Color, radius: int = 14, border: Color = Color(0, 0, 0, 0), border_w: int = 0, mh: int = 16, mv: int = 10) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.set_corner_radius_all(radius)
	sb.border_color = border
	sb.set_border_width_all(border_w)
	sb.content_margin_left = mh
	sb.content_margin_right = mh
	sb.content_margin_top = mv
	sb.content_margin_bottom = mv
	sb.anti_aliasing = true
	return sb


static func label(text: String, size: int = 22, color: Color = TEXT, bold: bool = false) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", font(bold))
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


static func button(text: String, color: Color = SURFACE_3, size: int = 22, min_h: int = 56, radius: int = 14) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, min_h)
	b.add_theme_font_override("font", font(true))
	b.add_theme_font_size_override("font_size", size)
	b.add_theme_color_override("font_color", TEXT)
	b.add_theme_color_override("font_hover_color", Color.WHITE)
	b.add_theme_color_override("font_pressed_color", Color.WHITE)
	b.add_theme_color_override("font_disabled_color", TEXT)
	style_button(b, color, radius)
	return b


static func style_button(b: Button, color: Color, radius: int = 14) -> void:
	b.add_theme_stylebox_override("normal", box(color, radius))
	b.add_theme_stylebox_override("hover", box(color.lightened(0.10), radius))
	b.add_theme_stylebox_override("pressed", box(color.darkened(0.15), radius))
	b.add_theme_stylebox_override("focus", box(color, radius))
	b.add_theme_stylebox_override("disabled", box(color, radius))


static func slider_style(s: HSlider, accent: Color = ACCENT) -> void:
	var track := StyleBoxFlat.new()
	track.bg_color = Color(1, 1, 1, 0.14)
	track.set_corner_radius_all(6)
	track.content_margin_top = 5
	track.content_margin_bottom = 5
	var fill := StyleBoxFlat.new()
	fill.bg_color = accent
	fill.set_corner_radius_all(6)
	fill.content_margin_top = 5
	fill.content_margin_bottom = 5
	s.add_theme_stylebox_override("slider", track)
	s.add_theme_stylebox_override("grabber_area", fill)
	s.add_theme_stylebox_override("grabber_area_highlight", fill)
	# round thumb drawn from a generated texture
	var tex := _thumb_texture()
	s.add_theme_icon_override("grabber", tex)
	s.add_theme_icon_override("grabber_highlight", tex)
	s.add_theme_icon_override("grabber_disabled", tex)


static var _thumb: Texture2D


static func _thumb_texture() -> Texture2D:
	if _thumb != null:
		return _thumb
	var size := 40
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var c := Vector2(size, size) * 0.5
	for y in range(size):
		for x in range(size):
			var d: float = Vector2(x + 0.5, y + 0.5).distance_to(c)
			var a: float = clampf(c.x - 1.5 - d, 0.0, 1.0)
			var shadow: float = clampf(c.x - d, 0.0, 1.0) * 0.35
			if a > 0.0:
				img.set_pixel(x, y, Color(1, 1, 1, a))
			elif shadow > 0.0:
				img.set_pixel(x, y, Color(0, 0, 0, shadow))
	_thumb = SafeTex.from_image(img)
	return _thumb


static func spacer(h: float = 0.0, expand: bool = false) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(0, h)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if expand:
		c.size_flags_vertical = Control.SIZE_EXPAND_FILL
	return c


# ------------------------------------------------------------------ settings reference look (rivalstreet_settings.html)
# Separate REF_* constants: the old constants above are shared with chat / phone / HUD screens and must keep their look.
const REF_BG := Color(0.031373, 0.043137, 0.066667, 1.0)
const REF_SIDE := Color(0.050980, 0.070588, 0.105882, 1.0)
const REF_CARD := Color(0.070588, 0.098039, 0.145098, 1.0)
const REF_CARD2 := Color(0.098039, 0.133333, 0.2, 1.0)
const REF_LINE := Color(1, 1, 1, 0.07)
const REF_TEXT := Color(0.933333, 0.947059, 0.972549, 1.0)
const REF_MUTED := Color(0.529412, 0.576471, 0.650980, 1.0)
const REF_ACCENT := Color(0.294118, 0.552941, 1.0, 1.0)
const REF_ACCENT2 := Color(0.152941, 0.827451, 0.764706, 1.0)
const REF_DANGER := Color(1.0, 0.364706, 0.4, 1.0)
const REF_OK := Color(0.298039, 0.850980, 0.541176, 1.0)
const REF_BLUE2 := Color(0.227451, 0.435294, 0.878431, 1.0)
const REF_TOGGLE_OFF := Color(0.164706, 0.203922, 0.282353, 1.0)
const REF_SEG_TEXT := Color(0.721569, 0.764706, 0.839216, 1.0)
const REF_SEG_HOVER := Color(0.141176, 0.184314, 0.270588, 1.0)
const REF_VAL_TEXT := Color(0.811765, 0.878431, 1.0, 1.0)
const REF_DANGER_TEXT := Color(1.0, 0.603922, 0.627451, 1.0)
const REF_DARK_TEXT := Color(0.023529, 0.062745, 0.121569, 1.0)

static var _font_w: Dictionary = {}
static var _tex_cache: Dictionary = {}


## Same font family as font(), any weight (reference uses 500 / 600 / 700). IBM Plex Sans Arabic is not bundled, so the current font stays.
static func font_w(weight: int) -> SystemFont:
	if not _font_w.has(weight):
		var f := SystemFont.new()
		f.font_names = font(false).font_names
		f.font_weight = weight
		_font_w[weight] = f
	return _font_w[weight]


static func rlabel(text: String, size: int, color: Color = REF_TEXT, weight: int = 500) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", font_w(weight))
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


## Horizontal two-colour gradient with rounded ends, as a 9-slice friendly texture.
static func grad_tex(c1: Color, c2: Color, w: int, h: int, radius: float) -> Texture2D:
	var key := "g%s%s%d_%d_%d" % [c1.to_html(), c2.to_html(), w, h, int(radius)]
	if _tex_cache.has(key):
		return _tex_cache[key]
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in range(h):
		for x in range(w):
			var col: Color = c1.lerp(c2, float(x) / float(maxi(w - 1, 1)))
			var px: float = x + 0.5
			var py: float = y + 0.5
			var dx: float = maxf(maxf(radius - px, px - (w - radius)), 0.0)
			var dy: float = maxf(maxf(radius - py, py - (h - radius)), 0.0)
			col.a *= clampf(radius - sqrt(dx * dx + dy * dy) + 0.5, 0.0, 1.0)
			img.set_pixel(x, y, col)
	var t: Texture2D = SafeTex.from_image(img)
	_tex_cache[key] = t
	return t


static func grad_box(c1: Color, c2: Color, radius: int, mh: int = 14, mv: int = 9) -> StyleBoxTexture:
	var sb := StyleBoxTexture.new()
	var s: int = radius * 2 + 8
	sb.texture = grad_tex(c1, c2, s, s, float(radius))
	sb.set_texture_margin_all(float(radius))
	sb.content_margin_left = mh
	sb.content_margin_right = mh
	sb.content_margin_top = mv
	sb.content_margin_bottom = mv
	return sb


## Selected seg button: blue gradient + soft blue shadow (0 4px 14px rgba(75,141,255,.35)) baked into the texture and drawn outside the rect.
static func seg_selected_box(radius: int = 12, mh: int = 14, mv: int = 9) -> StyleBoxTexture:
	const PAD: int = 16
	var key := "seg%d" % radius
	var body: int = radius * 2 + 8
	var s: int = body + PAD * 2
	var tex: Texture2D
	if _tex_cache.has(key):
		tex = _tex_cache[key]
	else:
		var img := Image.create(s, s, false, Image.FORMAT_RGBA8)
		for y in range(s):
			for x in range(s):
				var px: float = x + 0.5
				var py: float = y + 0.5
				# body rounded rect
				var bx: float = px - PAD
				var by: float = py - PAD
				var dx: float = maxf(maxf(radius - bx, bx - (body - radius)), 0.0)
				var dy: float = maxf(maxf(radius - by, by - (body - radius)), 0.0)
				var ba: float = clampf(radius - sqrt(dx * dx + dy * dy) + 0.5, 0.0, 1.0)
				var bcol: Color = REF_ACCENT.lerp(REF_BLUE2, clampf(bx / float(body), 0.0, 1.0))
				# shadow: same rect moved 4px down, blurred over ~12px
				var sdx: float = maxf(maxf(radius - bx, bx - (body - radius)), 0.0)
				var sdy: float = maxf(maxf(radius - (by - 4.0), (by - 4.0) - (body - radius)), 0.0)
				var sd: float = sqrt(sdx * sdx + sdy * sdy) - radius
				var sa: float = 0.35 * pow(clampf(1.0 - (sd + 4.0) / 16.0, 0.0, 1.0), 2.0)
				if sd < -4.0:
					sa = 0.35
				var oa: float = ba + sa * (1.0 - ba)
				var col := Color(0, 0, 0, 0)
				if oa > 0.0:
					var rgb := Vector3(bcol.r, bcol.g, bcol.b) * ba + Vector3(REF_ACCENT.r, REF_ACCENT.g, REF_ACCENT.b) * sa * (1.0 - ba)
					rgb /= oa
					col = Color(rgb.x, rgb.y, rgb.z, oa)
				img.set_pixel(x, y, col)
		tex = SafeTex.from_image(img)
		_tex_cache[key] = tex
	var sb := StyleBoxTexture.new()
	sb.texture = tex
	sb.set_texture_margin_all(float(PAD + radius))
	sb.set_expand_margin_all(float(PAD))
	sb.content_margin_left = mh
	sb.content_margin_right = mh
	sb.content_margin_top = mv
	sb.content_margin_bottom = mv
	return sb


## Reference buttons. kind: "primary" (.btn blue gradient) | "sec" (.btn.sec card2) | "red" (.btn.red) | "seg" | "seg_on".
static func ref_button(text: String, kind: String = "sec", size: int = 14, min_h: int = 40) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, min_h)
	b.add_theme_font_override("font", font_w(700))
	b.add_theme_font_size_override("font_size", size)
	b.add_theme_color_override("font_color", REF_TEXT)
	b.add_theme_color_override("font_hover_color", Color.WHITE)
	b.add_theme_color_override("font_pressed_color", Color.WHITE)
	b.add_theme_color_override("font_disabled_color", REF_TEXT)
	ref_button_style(b, kind)
	return b


static func ref_button_style(b: Button, kind: String) -> void:
	var normal: StyleBox
	var hover: StyleBox
	var txt: Color = REF_TEXT
	match kind:
		"primary":
			normal = grad_box(REF_ACCENT, REF_BLUE2, 12, 18, 11)
			hover = grad_box(REF_ACCENT.lightened(0.08), REF_BLUE2.lightened(0.08), 12, 18, 11)
			txt = Color.WHITE
		"red":
			normal = box(REF_DANGER, 12, Color(0, 0, 0, 0), 0, 18, 11)
			hover = box(REF_DANGER.lightened(0.08), 12, Color(0, 0, 0, 0), 0, 18, 11)
			txt = Color.WHITE
		"seg":
			normal = box(REF_CARD2, 12, Color(0, 0, 0, 0), 0, 14, 9)
			hover = box(REF_SEG_HOVER, 12, Color(0, 0, 0, 0), 0, 14, 9)
			txt = REF_SEG_TEXT
		"seg_on":
			normal = seg_selected_box(12, 14, 9)
			hover = seg_selected_box(12, 14, 9)
			txt = Color.WHITE
		_:
			normal = box(REF_CARD2, 12, Color(0, 0, 0, 0), 0, 18, 11)
			hover = box(Color(0.133333, 0.176471, 0.258824, 1.0), 12, Color(0, 0, 0, 0), 0, 18, 11)
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", normal)
	b.add_theme_stylebox_override("focus", normal)
	b.add_theme_stylebox_override("disabled", normal)
	for c in ["font_color", "font_hover_color", "font_pressed_color", "font_disabled_color"]:
		b.add_theme_color_override(c, txt)


## Slider of the reference: 6px track, accent->accent2 fill, white 22px thumb with a translucent blue ring. Thumb texture stays 40x40 (touch code assumes it).
static var _ref_thumb: Texture2D


static func ref_slider_style(s: HSlider) -> void:
	var track := StyleBoxFlat.new()
	track.bg_color = Color(1, 1, 1, 0.12)
	track.set_corner_radius_all(3)
	track.content_margin_top = 3
	track.content_margin_bottom = 3
	track.anti_aliasing = true
	var fill := StyleBoxTexture.new()
	fill.texture = grad_tex(REF_ACCENT, REF_ACCENT2, 32, 6, 3.0)
	fill.texture_margin_left = 3
	fill.texture_margin_right = 3
	fill.content_margin_top = 3
	fill.content_margin_bottom = 3
	s.add_theme_stylebox_override("slider", track)
	s.add_theme_stylebox_override("grabber_area", fill)
	s.add_theme_stylebox_override("grabber_area_highlight", fill)
	var tex := _ref_thumb_texture()
	s.add_theme_icon_override("grabber", tex)
	s.add_theme_icon_override("grabber_highlight", tex)
	s.add_theme_icon_override("grabber_disabled", tex)


static func _ref_thumb_texture() -> Texture2D:
	if _ref_thumb != null:
		return _ref_thumb
	var size := 40
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var c := Vector2(size, size) * 0.5
	for y in range(size):
		for x in range(size):
			var d: float = Vector2(x + 0.5, y + 0.5).distance_to(c)
			var white: float = clampf(11.0 - d + 0.5, 0.0, 1.0)
			var ring: float = clampf(15.0 - d + 0.5, 0.0, 1.0) * 0.25
			var shd: float = clampf(1.0 - (Vector2(x + 0.5, y + 2.5).distance_to(c) - 8.0) / 12.0, 0.0, 1.0) * 0.4
			var col := Color(0, 0, 0, 0)
			if white > 0.0:
				col = Color(1, 1, 1, white)
				if white < 1.0:
					col = col.lerp(Color(REF_ACCENT.r, REF_ACCENT.g, REF_ACCENT.b, maxf(ring, shd)), 1.0 - white)
					col.a = maxf(col.a, white)
			elif ring > 0.0:
				col = Color(REF_ACCENT.r, REF_ACCENT.g, REF_ACCENT.b, maxf(ring, shd * 0.5))
			elif shd > 0.0:
				col = Color(0, 0, 0, shd * 0.5)
			img.set_pixel(x, y, col)
	_ref_thumb = SafeTex.from_image(img)
	return _ref_thumb
