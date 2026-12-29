extends RefCounted
## App icons + wallpapers of the in-game phone, drawn in code from the exact vector art of the phone design
## (ui/PhoneArt.gd = generated from RivalStreet_Phone.html). Textures are generated once and cached.
## Use through:  const PhoneIcons = preload("res://ui/PhoneIcons.gd")
##   PhoneIcons.icon("ride")  -> Texture2D          PhoneIcons.title("ride") -> "طلب مركبة"
##   PhoneIcons.wallpaper(i)  -> Texture2D          PhoneIcons.all_ids()     -> every app id
##   PhoneIcons.GRID / PhoneIcons.DOCK              -> home screen layout (the "world" app is for the owner only)

const Art = preload("res://ui/PhoneArt.gd")

const ICON_SIZE: int = 192

## id -> {title, c (icon colour, hex), owner (only for the server owner / admin)}
const DEFS: Dictionary = {
	"call": {"title": "الاتصال", "c": "#26a35a"},
	"messages": {"title": "الرسائل", "c": "#3478f6"},
	"ride": {"title": "طلب مركبة", "c": "#20232b"},
	"military": {"title": "المعدات العسكرية", "c": "#46592c"},
	"weather": {"title": "الطقس", "c": "#2f86d6"},
	"browser": {"title": "المتصفح", "c": "#2f66d8"},
	"camera": {"title": "الكاميرا", "c": "#3b404c"},
	"clock": {"title": "الساعة", "c": "#2a2e38"},
	"files": {"title": "الملفات", "c": "#e0962a"},
	"store": {"title": "المتجر", "c": "#2a93a8"},
	"settings": {"title": "الإعدادات", "c": "#6a7488"},
	"world": {"title": "إعدادات العالم", "c": "#5a5fd0", "owner": true},
}

const GRID: Array[String] = ["ride", "military", "weather", "clock", "files", "store", "settings", "world"]
const DOCK: Array[String] = ["call", "messages", "browser", "camera"]
const ORDER: Array[String] = ["ride", "military", "weather", "clock", "files", "store", "settings", "world", "call", "messages", "browser", "camera"]

## Built-in picture wallpapers.
const WALLS: Array[String] = [
	"res://ui/wallpapers/wall1.webp", "res://ui/wallpapers/wall2.webp", "res://ui/wallpapers/wall3.webp",
	"res://ui/wallpapers/wall4.webp", "res://ui/wallpapers/wall5.webp", "res://ui/wallpapers/wall6.webp",
]

static var _cache: Dictionary = {}
static var _wall_cache: Dictionary = {}


static func all_ids() -> Array[String]:
	return ORDER


static func title(id: String) -> String:
	return String((DEFS.get(id, {}) as Dictionary).get("title", id))


static func is_owner_app(id: String) -> bool:
	return bool((DEFS.get(id, {}) as Dictionary).get("owner", false))


## Main colour of an app (used for buttons / headers inside the app).
static func accent(id: String) -> Color:
	var d: Dictionary = DEFS.get(id, {})
	if d.is_empty():
		return Color(0.23, 0.51, 0.96)
	return Color.html(String(d["c"]))


static func icon(id: String) -> Texture2D:
	if _cache.has(id):
		return _cache[id]
	var tex: Texture2D = null
	if DEFS.has(id):
		tex = _build_icon(id, ICON_SIZE)
	_cache[id] = tex
	return tex


# ------------------------------------------------------------------ icon drawing
## Coverage (0..1) of a rounded square of half size `h` and corner radius `r`, centred at (center, center).
static func _cov(px: float, py: float, h: float, r: float, center: float) -> float:
	var qx: float = absf(px - center) - (h - r)
	var qy: float = absf(py - center) - (h - r)
	var outside: float = Vector2(maxf(qx, 0.0), maxf(qy, 0.0)).length()
	var sdf: float = outside + minf(maxf(qx, qy), 0.0) - r
	return clampf(0.5 - sdf, 0.0, 1.0)


static func _build_icon(id: String, n: int) -> Texture2D:
	var c: Color = accent(id)
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	var h: float = float(n) * 0.5
	var r: float = float(n) * 0.25            # border-radius: 25%
	var k: float = float(n) / 58.0            # 1 css px of the design
	var top: Color = c.lerp(Color.WHITE, 0.14) # color-mix(c 86%, #fff)
	for y in range(n):
		var ty: float = (float(y) + 0.5) / float(n)
		var base: Color = top.lerp(c, clampf(ty / 0.7, 0.0, 1.0)) # linear-gradient(180deg, top, c 70%)
		for x in range(n):
			var fx: float = float(x) + 0.5
			var fy: float = float(y) + 0.5
			var a: float = _cov(fx, fy, h, r, h)
			if a <= 0.0:
				continue
			var col: Color = base
			# inset 0 0 0 1px rgba(255,255,255,.10)
			var inner: float = _cov(fx, fy, h - k, maxf(r - k, 0.0), h)
			col = col.lerp(Color.WHITE, 0.10 * a * (1.0 - inner))
			# inset 0 1px 0 rgba(255,255,255,.16)
			var shifted: float = _cov(fx, fy - k, h, r, h)
			col = col.lerp(Color.WHITE, 0.16 * a * (1.0 - shifted))
			col.a = a
			img.set_pixel(x, y, col)
	# glyph layer: 66% of the icon, centred (svg viewBox 48)
	var side: int = int(round(float(n) * 0.66))
	var art: String = String(Art.APP.get(id, "")).replace("%IC%", "#" + c.to_html(false))
	var svg_text: String = "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 48 48' width='48' height='48'>" + art + "</svg>"
	var glyph := Image.new()
	var res: Variant = glyph.load_svg_from_string(svg_text, float(side) / 48.0)
	if res is Image:
		glyph = res
	if not glyph.is_empty():
		glyph.convert(Image.FORMAT_RGBA8)
		var pos := Vector2i((n - glyph.get_width()) / 2, (n - glyph.get_height()) / 2)
		img.blend_rect(glyph, Rect2i(Vector2i.ZERO, glyph.get_size()), pos)
	img.generate_mipmaps()
	return SafeTex.from_image(img)


# ------------------------------------------------------------------ wallpaper
## Built-in wallpaper `index` (see WALLS).
static func wallpaper(index: int = 0) -> Texture2D:
	var i: int = clampi(index, 0, WALLS.size() - 1)
	if not _wall_cache.has(i):
		_wall_cache[i] = load(WALLS[i]) as Texture2D
	return _wall_cache[i]
