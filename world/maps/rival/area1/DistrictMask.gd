## Where the built areas are (no wild grass, trees or rocks there). Safe to read from worker threads.
const PXM := 20400.0 / 2304.0
static var roads := {}   # 4 m cells under the roads drawn in the city editor

static var ways := {}    # 4 m cells under the highway and apron lanes of area 1 (Motorway.gd)

static var field := PackedVector2Array():   # the airport fence: everything inside is mown
	set(v):
		field = v
		var r := Rect2()
		for i in v.size():
			r = Rect2(v[i], Vector2.ZERO) if i == 0 else r.expand(v[i])
		field_rect = r
static var field_rect := Rect2()

static var solid := {}  # 4 m cells under the assets placed by the editor

static var veg := {}    # painted vegetation bytes per 16-texel tile (PaintMap): 0 natural, 1 cleared, 2..255 grass

static func veg_at(x: float, z: float) -> int:
	if veg.is_empty():
		return 0
	var gx := floori((x + 10200.0 - PXM * 0.5) / PXM * 5.0 + 0.5)
	var gz := floori((z + 9600.0 - PXM * 0.5) / PXM * 5.0 + 0.5)
	var key := Vector2i(floori(gx / 80.0), floori(gz / 80.0))
	var t = veg.get(key)
	return t[(gz - key.y * 80) * 80 + gx - key.x * 80] if t != null else 0

## City pavement (streets, sidewalks, building aprons): one byte per 4 m cell inside city_rect.
static var city := PackedByteArray()
static var city_rect := Rect2i()   # in cells

static func paved(x: float, z: float) -> bool:
	var r := city_rect
	var c := Vector2i(floori(x / 4.0), floori(z / 4.0))
	if not r.has_point(c):
		return false
	var i := (c.y - r.position.y) * r.size.x + c.x - r.position.x
	return i < city.size() and city[i] != 0

static func blocked(x: float, z: float) -> bool:
	if paved(x, z):
		return true
	var at := Vector2(x, z)
	if field_rect.has_point(at) and Geometry2D.is_point_in_polygon(at, field):
		return true
	var cell := Vector2i(floori(x / 4.0), floori(z / 4.0))
	if roads.has(cell) or solid.has(cell) or ways.has(cell):
		return true
	var painted := veg_at(x, z)
	if painted == 1:
		return true
	return false   # the old built-area mask is off: that land is normal terrain again
