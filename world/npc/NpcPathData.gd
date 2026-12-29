extends RefCounted
class_name NpcPathData
## The sidewalk routes of the citizens (CityRoot local metres, same space as world/CityLayout.gd).
## Nothing is baked by a tool or stored in the repo: ROUTES is generated on the device from the street plan of the new city
## (world/city2/CityNet.gd), the same plan the ground shader paints, so a route always lies on the painted paving.
## world/city2/PathBake.gd (run by boot/BakeManager.gd on the loading screen) validates the routes and warms the smooth_route / bounds caches.
## Row format: [closed (1 loop / 0 open), x0, z0, x1, z1, ...]. Generated: do not edit by hand.
## Runtime: NpcPathData.world_offset = CityRoot.global_position (x, z) is set by NpcManager; the minimap reads the same routes.

const SIDEWALK_Y: float = 0.16        # sidewalk surface height in CityRoot space (collision data)
const CORNER_RADIUS: float = 1.2      # corners are rounded at runtime (smooth_route) so nobody turns on the spot
const MIN_ROUTE_LENGTH: float = 20.0

static var world_offset: Vector2 = Vector2(86.4, 24.0)   # CityRoot.position in Map.tscn (overwritten by NpcManager)
static var ground_y: float = 0.0                         # world height of the sidewalk (overwritten by NpcManager)
static var show_on_minimap: bool = true                  # the minimap draws the sidewalk routes (ui/Minimap.gd)
static var _cache: Dictionary = {}
static var _raw_cache: Dictionary = {}
static var _bounds_cache: Dictionary = {}

const _Net = preload("res://world/city2/CityNet.gd")
const _NC = preload("res://world/city2/NewCity.gd")
const _SW = preload("res://world/city2/CitySidewalk.gd")
static var ROUTES: Array = _Net.routes()
static var city_y: float = 0.0                           # world height of the CityRoot origin (set by NpcManager)


## World height a citizen stands on at world x / z: the new city has hills and bridges, so it follows the street surface.
static func ground_at(x: float, z: float) -> float:
	if _NC.active:
		return city_y + _NC.road_y(x - world_offset.x, z - world_offset.y) + _SW.rise_at(x - world_offset.x, z - world_offset.y) + 0.02
	return ground_y


static func count() -> int:
	return ROUTES.size()


static func is_closed(i: int) -> bool:
	return int((ROUTES[i] as Array)[0]) == 1


## Raw corner points of route i in CityRoot space.
static func raw_points(i: int) -> PackedVector2Array:
	if _raw_cache.has(i):
		return _raw_cache[i]
	var row: Array = ROUTES[i]
	var pts := PackedVector2Array()
	var k: int = 1
	while k + 1 < row.size():
		pts.append(Vector2(float(row[k]), float(row[k + 1])))
		k += 2
	_raw_cache[i] = pts
	return pts


## Bounding box of route i in CityRoot space (cached) - lets the minimap skip routes that are far from the player.
static func bounds(i: int) -> Rect2:
	if _bounds_cache.has(i):
		return _bounds_cache[i]
	var pts: PackedVector2Array = raw_points(i)
	var r := Rect2(pts[0], Vector2.ZERO) if pts.size() > 0 else Rect2()
	for p in pts:
		r = r.expand(p)
	_bounds_cache[i] = r
	return r


## Route i with rounded corners: {"pts": PackedVector2Array (CityRoot space), "cum": PackedFloat32Array (distance at each point),
## "length": float, "closed": bool}. Cached.
static func smooth_route(i: int) -> Dictionary:
	if _cache.has(i):
		return _cache[i]
	var raw: PackedVector2Array = raw_points(i)
	var closed: bool = is_closed(i)
	var out := PackedVector2Array()
	var n: int = raw.size()
	for k in n:
		var cur: Vector2 = raw[k]
		var has_prev: bool = closed or k > 0
		var has_next: bool = closed or k < n - 1
		if not (has_prev and has_next):
			out.append(cur)
			continue
		var prev: Vector2 = raw[(k - 1 + n) % n]
		var nxt: Vector2 = raw[(k + 1) % n]
		var d0: float = cur.distance_to(prev)
		var d1: float = cur.distance_to(nxt)
		var r: float = minf(CORNER_RADIUS, minf(d0, d1) * 0.45)
		if r < 0.05:
			out.append(cur)
			continue
		var a: Vector2 = cur + (prev - cur).normalized() * r
		var b: Vector2 = cur + (nxt - cur).normalized() * r
		for s in 6:
			var t: float = float(s) / 5.0
			out.append(a.lerp(cur, t).lerp(cur.lerp(b, t), t))   # quadratic bezier a -> cur -> b
	var cum := PackedFloat32Array()
	var total: float = 0.0
	for k in out.size():
		if k > 0:
			total += out[k].distance_to(out[k - 1])
		cum.append(total)
	if closed and out.size() > 1:
		total += out[out.size() - 1].distance_to(out[0])
	var res: Dictionary = {"pts": out, "cum": cum, "length": total, "closed": closed}
	_cache[i] = res
	return res


## Point and travel direction (both CityRoot space, direction normalised) at distance s along a smooth route.
static func sample(route: Dictionary, s: float) -> Array:
	var pts: PackedVector2Array = route["pts"]
	var cum: PackedFloat32Array = route["cum"]
	var length: float = float(route["length"])
	var n: int = pts.size()
	if route["closed"]:
		s = fposmod(s, length)
	else:
		s = clampf(s, 0.0, length)
	var k: int = clampi(cum.bsearch(s) - 1, 0, n - 1)
	var a: Vector2 = pts[k]
	var b: Vector2
	var seg_start: float = cum[k]
	if k + 1 < n:
		b = pts[k + 1]
	elif route["closed"]:
		b = pts[0]
	else:
		b = a + Vector2(0.0, 0.01)
		if k > 0:
			b = a + (a - pts[k - 1])
	var seg: float = maxf(a.distance_to(b), 0.0001)
	var t: float = clampf((s - seg_start) / seg, 0.0, 1.0)
	return [a.lerp(b, t), (b - a) / seg]


## CityRoot-space point -> world x/z.
static func to_world(p: Vector2) -> Vector2:
	return p + world_offset
