extends RefCounted
## Design kit of the phone (colours, sizes and widgets of RivalStreet_Phone.html). Everything is placed in DESIGN pixels
## (the phone screen is 372 x 820) and scaled by PhoneSystem through PhoneTheme.s.
## The phone is laid out right-to-left like the design: every control is placed by hand inside left-to-right containers.
## Use through:  const T = preload("res://ui/PhoneTheme.gd")

const UI = preload("res://ui/UIKit.gd")
const PS = preload("res://ui/PhoneSettings.gd")
const Art = preload("res://ui/PhoneArt.gd")

const W: float = 372.0   # screen width of the design
const H: float = 820.0   # screen height of the design

# palette (:root of the design)
const INK := Color(0.957, 0.965, 0.984)
const MUT := Color(0.957, 0.965, 0.984, 0.58)
const FAINT := Color(0.957, 0.965, 0.984, 0.34)
const GLASS := Color("#151922")
const GLASS2 := Color("#1d222d")
const LINE := Color(1, 1, 1, 0.07)
const OK := Color("#34d399")
const BAD := Color("#ff5d6c")
const WARN := Color("#fbbf24")
const APP_BG := Color("#0c0e13")
const MIL_BG := Color("#060a07")
const MIL_ACC := Color("#9acc4d")
const SHEET_BG := Color("#12151c")

static var s: float = 1.0          # design px -> screen px (set by PhoneSystem when the phone is built)
static var _glyph_cache: Dictionary = {}


static func px(v: float) -> int:
	return int(round(v * s))


static func pf(v: float) -> float:
	return v * s


static func acc() -> Color:
	return PS.accent()


# ------------------------------------------------------------------ boxes + text
## Flat rounded box; radius / border in design px.
static func box(color: Color, radius: float, border: Color = Color(0, 0, 0, 0), border_w: float = 0.0) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.set_corner_radius_all(maxi(0, px(radius)))
	sb.border_color = border
	sb.set_border_width_all(0 if border_w <= 0.0 else maxi(1, px(border_w)))
	sb.anti_aliasing = true
	return sb


static func label(text: String, size: float, color: Color = INK, bold: bool = false, align: int = HORIZONTAL_ALIGNMENT_RIGHT) -> Label:
	var l: Label = UI.label(text, px(size * 1.18 if size <= 18.0 else size), color, bold)   # bigger small text
	l.horizontal_alignment = align as HorizontalAlignment
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.layout_direction = Control.LAYOUT_DIRECTION_LTR
	return l


## Places a control with an absolute rectangle (design px) inside its parent.
static func place(c: Control, x: float, y: float, w: float, h: float) -> Control:
	c.layout_direction = Control.LAYOUT_DIRECTION_LTR
	c.set_anchors_preset(Control.PRESET_TOP_LEFT)
	c.position = Vector2(pf(x), pf(y))
	c.size = Vector2(pf(w), pf(h))
	return c


static func panel(color: Color, radius: float, border: Color = Color(0, 0, 0, 0), border_w: float = 0.0) -> Panel:
	var p := Panel.new()
	p.add_theme_stylebox_override("panel", box(color, radius, border, border_w))
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.layout_direction = Control.LAYOUT_DIRECTION_LTR
	return p


# ------------------------------------------------------------------ svg glyphs (24x24 stroke icons of the design)
## Texture of an svg `body` (inner svg markup) in a `view` x `view` box, drawn white (tint it with modulate).
static func svg_texture(body: String, view_w: float, view_h: float, size_px: float, stroke_w: float = 0.0, filled: bool = false) -> Texture2D:
	var key: String = "%s|%s|%s|%s|%s" % [body, view_w, view_h, int(size_px), stroke_w]
	if _glyph_cache.has(key):
		return _glyph_cache[key]
	var attrs: String = "fill='none'"
	if filled:
		attrs = "fill='#ffffff'"
	if stroke_w > 0.0:
		attrs += " stroke='#ffffff' stroke-width='%s' stroke-linecap='round' stroke-linejoin='round'" % str(stroke_w)
	var svg: String = "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 %s %s' width='%s' height='%s' %s>%s</svg>" % [str(view_w), str(view_h), str(view_w), str(view_h), attrs, body]
	var img := Image.new()
	var res: Variant = img.load_svg_from_string(svg, maxf(size_px / view_w, 0.1))
	if res is Image:
		img = res
	var tex: Texture2D = null
	if not img.is_empty():
		img.convert(Image.FORMAT_RGBA8)
		img.generate_mipmaps()
		tex = SafeTex.from_image(img)
	_glyph_cache[key] = tex
	return tex


## A glyph of the design (Art.GLYPH) as a TextureRect of `size` design px, tinted `color`.
static func glyph(name: String, size: float, color: Color = INK, stroke_w: float = 1.9) -> TextureRect:
	var t := TextureRect.new()
	t.texture = svg_texture(String(Art.GLYPH.get(name, "")), 24.0, 24.0, pf(size) * 2.0, stroke_w)
	t.modulate = color
	t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	t.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	t.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	t.layout_direction = Control.LAYOUT_DIRECTION_LTR
	return t


## Invisible flat button over a rectangle; `cb` is called on a tap. Pressing is shown with a soft white veil.
static func tap(parent: Control, x: float, y: float, w: float, h: float, cb: Callable, radius: float = 12.0) -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.flat = true
	for st in ["normal", "hover", "focus", "disabled"]:
		b.add_theme_stylebox_override(st, StyleBoxEmpty.new())
	b.add_theme_stylebox_override("pressed", box(Color(1, 1, 1, 0.06), radius))
	b.layout_direction = Control.LAYOUT_DIRECTION_LTR
	parent.add_child(b)
	place(b, x, y, w, h)
	b.pressed.connect(cb)
	return b


# ------------------------------------------------------------------ status bar (time on the right, signal / wifi / battery on the left)
## Builds the 3 status icons (signal bars, wifi, battery) at design position (x, y), 17+16+24 wide with 6 gaps.
static func status_icons(parent: Control, x: float, y: float, color: Color) -> void:
	# signal: 17 x 12
	var sig := "<rect x='0' y='8' width='3' height='4' rx='1'/><rect x='4.7' y='5.5' width='3' height='6.5' rx='1'/><rect x='9.4' y='3' width='3' height='9' rx='1'/><rect x='14' y='0' width='3' height='12' rx='1'/>"
	var t1 := TextureRect.new()
	t1.texture = svg_texture(sig, 17.0, 12.0, pf(17.0) * 2.0, 0.0, true)
	var wifi := "<path d='M1 4.3a10 10 0 0 1 14 0M3.6 7a6.3 6.3 0 0 1 8.8 0M6.2 9.6a2.6 2.6 0 0 1 3.6 0'/>"
	var t2 := TextureRect.new()
	t2.texture = svg_texture(wifi, 16.0, 12.0, pf(16.0) * 2.0, 1.8)
	for t in [t1, t2]:
		(t as TextureRect).modulate = color
		(t as TextureRect).expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		(t as TextureRect).stretch_mode = TextureRect.STRETCH_SCALE
		(t as TextureRect).mouse_filter = Control.MOUSE_FILTER_IGNORE
		parent.add_child(t)
	place(t1, x, y + 1.0, 17.0, 12.0)
	place(t2, x + 23.0, y + 1.0, 16.0, 12.0)
	# battery 24 x 12: border 1.5, radius 4, tip on the left, fill on the right (mirrored like the right-to-left design)
	var bx: float = x + 45.0
	var bat := panel(Color(0, 0, 0, 0), 4.0, Color(color.r, color.g, color.b, 0.9), 1.5)
	parent.add_child(bat)
	place(bat, bx, y + 1.0, 24.0, 12.0)
	var fill := panel(Color(color.r, color.g, color.b, 0.9), 1.5)
	parent.add_child(fill)
	place(fill, bx + 24.0 - 1.5 - 1.5 - 15.1, y + 1.0 + 3.0, 15.1, 6.0)
	var tip := panel(Color(color.r, color.g, color.b, 0.9), 1.0)
	parent.add_child(tip)
	place(tip, bx - 2.5, y + 1.0 + 4.5, 2.0, 4.0)
