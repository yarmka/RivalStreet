extends RefCounted
## Where may snow lie? Built once per map (when snow is coming) by asking the ground what it is made of at every cell (2 m or more).
## NO snow on: asphalt (streets), grass, wet sand, water. Everything else (pavement, sand, rock, gravel, mud ...) is covered.
## Extra places without snow: SnowMask.add_zone(Rect2(x, z, width, depth)) in WORLD metres (call it before the snow comes, or call reset() to rebuild).
##
## One RGBA8 texture, the same layout as the puddle basin map:  R = snow allowed 0 / 1,  G / B = ground height (16 bit),  A = 255.
## world/surface_weather.gdshader reads it (no snow layer on the blocked cells), world/WeatherController.gd (footprints) and world/SnowTracks.gd (tyre tracks) ask allowed_at().
## The height is there so that roofs, crate tops and bridges above a blocked street keep their snow (only the ground level is masked).
## Sources: the new city (NewCity.surface_at) or the mountain forest (ForestCore.surface_at), found by PuddleMap.pick_source. Another map: no mask (ready = false): snow everywhere.

const _PuddleMap = preload("res://world/PuddleMap.gd")
const _NewCity = preload("res://world/city2/NewCity.gd")

const H_MIN: float = -60.0
const H_RANGE: float = 220.0
const NO_SNOW: PackedStringArray = ["asphalt", "grass", "wet_sand", "water"]
const PER_FRAME: int = 350              # cells asked per frame while baking (the baking runs in the background, a few seconds)

static var ready: bool = false
static var baking: bool = false
static var failed: bool = false
static var img: Image = null
static var tex: ImageTexture = null
static var rx0: float = 0.0
static var rz0: float = 0.0
static var cell: float = 2.0
static var gw: int = 0
static var gh: int = 0
static var zones: Array = []            # Rect2 in world x / z
static var _kind: String = ""


static func reset() -> void:
	ready = false
	baking = false
	failed = false
	img = null
	tex = null


## A place that never gets snow (world metres, x / z). Rebuilds the map the next time snow comes.
static func add_zone(rect: Rect2) -> void:
	zones.append(rect)
	reset()


static func is_stale(tree: SceneTree) -> bool:
	if not ready:
		return false
	var src: Dictionary = _PuddleMap.pick_source(tree)
	return src.is_empty() or String(src["kind"]) != _kind or absf(float(src["x0"]) - rx0) > 0.5 or absf(float(src["z0"]) - rz0) > 0.5


static func _allowed(src: Dictionary, x: float, z: float, y: float) -> bool:
	for zr in zones:
		if (zr as Rect2).has_point(Vector2(x, z)):
			return false
	var surf: String
	if String(src["kind"]) == "city":
		surf = _NewCity.surface_at(x - float(src["ox"]), z - float(src["oz"]))
	else:
		var node: Object = src["node"]
		if node == null or not is_instance_valid(node):
			return true
		surf = String(node.call("surface_at", Vector3(x, y, z)))
	return not NO_SNOW.has(surf)


## Builds the map in small pieces (one piece per frame).
static func bake(tree: SceneTree) -> void:
	if ready or baking or failed:
		return
	baking = true
	var src: Dictionary = _PuddleMap.pick_source(tree)
	if src.is_empty():
		failed = true
		baking = false
		return
	var x0: float = src["x0"]
	var z0: float = src["z0"]
	var x1: float = src["x1"]
	var z1: float = src["z1"]
	var c: float = maxf(2.0, maxf(x1 - x0, z1 - z0) / 450.0)
	var w: int = int(ceil((x1 - x0) / c)) + 1
	var h: int = int(ceil((z1 - z0) / c)) + 1
	var bytes := PackedByteArray()
	bytes.resize(w * h * 4)
	var n: int = 0
	for j in h:
		var z: float = z0 + float(j) * c
		for i in w:
			var x: float = x0 + float(i) * c
			var gy: float = _PuddleMap._ground(src, x, z)
			var k: int = (j * w + i) * 4
			var hq: int = clampi(int((gy - H_MIN) / H_RANGE * 65535.0), 0, 65535)
			bytes[k] = 255 if _allowed(src, x, z, gy) else 0
			bytes[k + 1] = hq >> 8
			bytes[k + 2] = hq & 255
			bytes[k + 3] = 255
			n += 1
			if n % PER_FRAME == 0:
				await tree.process_frame
	var image: Image = Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, bytes)
	img = image
	tex = SafeTex.from_image(image)
	rx0 = x0
	rz0 = z0
	cell = c
	gw = w
	gh = h
	_kind = String(src["kind"])
	ready = tex != null
	failed = not ready
	baking = false


## 0..1 how much snow may lie at world x / z (bilinear). 1 where there is no map or the point lies outside it.
static func allowed_at(x: float, z: float) -> float:
	if not ready or img == null:
		return 1.0
	var fx: float = (x - rx0) / cell
	var fz: float = (z - rz0) / cell
	if fx < 0.0 or fz < 0.0 or fx > float(gw - 1) or fz > float(gh - 1):
		return 1.0
	var ix: int = mini(int(fx), gw - 2)
	var iz: int = mini(int(fz), gh - 2)
	var tx: float = fx - float(ix)
	var tz: float = fz - float(iz)
	var a: float = img.get_pixel(ix, iz).r
	var b: float = img.get_pixel(ix + 1, iz).r
	var c2: float = img.get_pixel(ix, iz + 1).r
	var d2: float = img.get_pixel(ix + 1, iz + 1).r
	return lerpf(lerpf(a, b, tx), lerpf(c2, d2, tx), tz)


## Snow allowed for something that stands at world x / y / z: a roof or a bridge far from the ground level keeps its snow.
static func allowed_at_y(x: float, y: float, z: float) -> float:
	if not ready or img == null:
		return 1.0
	var ix: int = roundi((x - rx0) / cell)
	var iz: int = roundi((z - rz0) / cell)
	if ix < 0 or iz < 0 or ix >= gw or iz >= gh:
		return 1.0
	var p: Color = img.get_pixel(ix, iz)
	var gy: float = (p.g * 255.0 * 256.0 + p.b * 255.0) / 65535.0 * H_RANGE + H_MIN
	if absf(y - gy) > 1.3:
		return 1.0
	return allowed_at(x, z)
