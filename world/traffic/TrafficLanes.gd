extends RefCounted
class_name TrafficLanes
## Section 1 (car traffic): the road graph of the cars, independent of the pedestrian routes (world/npc/NpcPathData.gd).
## Same space as world/CityLayout.gd: CityRoot local metres, (x, z) as Vector2. Use to_world() for world space.
## Nothing is baked by a tool or stored in the repo: NODES / EDGES are generated on the device from the street plan of the new city
## (world/city2/CityNet.gd, same plan as the painted asphalt). world/city2/PathBake.gd (run by boot/BakeManager.gd on the loading screen)
## checks every lane and that the whole graph is connected. Generated: do not edit by hand.
## NODES: x, z, half width of the horizontal street here, half width of the vertical street here (0 = no such street), repeated.
## EDGES: a, b, street width, repeated. Every edge carries two one-way lanes (right-hand traffic, a->b and b->a).
## Section 2 (AI) builds on: lane_points(), connector(), next_nodes(), is_junction(), edge_count()/edge_ends().

const _Net = preload("res://world/city2/CityNet.gd")
static var NODES: Array = _Net.traffic_nodes()
static var EDGES: Array = _Net.traffic_edges()

const LANE_OFFSET_K: float = 0.25     # lane centre = street width * 0.25 right of the street centre line
const STOP_SETBACK: float = 0.5       # stop line distance from the crossing street's kerb

const _Layout = preload("res://world/CityLayout.gd")
const EAST_ROAD_LIFT: float = 0.18    # the east streets (CityLayout.ROADS) are a plane 0.20 m above the CityRoot origin, the glb streets are at 0.02: cars there sank 18 cm into the asphalt

## Extra height of the road surface at world x/z (0 on the glb streets, EAST_ROAD_LIFT on the added east streets).
static func road_lift(wp: Vector2) -> float:
	var p: Vector2 = wp - NpcPathData.world_offset
	var rd: Array = _Layout.ROADS
	for i in range(0, rd.size(), 5):
		if p.x >= float(rd[i]) - 0.5 and p.x <= float(rd[i + 2]) + 0.5 and p.y >= float(rd[i + 1]) - 0.5 and p.y <= float(rd[i + 3]) + 0.5:
			return EAST_ROAD_LIFT
	return 0.0


static var show_on_minimap: bool = true   # the minimap draws the car lanes (ui/Minimap.gd)
static var _adj: Array = []
static var _width: Dictionary = {}
static var _built: bool = false


static func _ensure() -> void:
	if _built:
		return
	_built = true
	_adj.clear()
	for i in node_count():
		_adj.append([])
	for k in range(0, EDGES.size(), 3):
		var a: int = int(EDGES[k])
		var b: int = int(EDGES[k + 1])
		var w: float = float(EDGES[k + 2])
		(_adj[a] as Array).append(b)
		(_adj[b] as Array).append(a)
		_width[a * 1000 + b] = w
		_width[b * 1000 + a] = w


@warning_ignore("integer_division")
static func node_count() -> int:
	return NODES.size() / 4


@warning_ignore("integer_division")
static func edge_count() -> int:
	return EDGES.size() / 3


static var _wb: Rect2 = Rect2()   # in CityRoot space (the world offset is added on every call: NpcManager sets it at runtime)
static var _wb_ok: bool = false


## World rectangle that holds every road node, grown by `margin` metres. A traffic car outside of it has left the map.
static func world_bounds(margin: float = 30.0) -> Rect2:
	if not _wb_ok:
		var n: int = node_count()
		if n == 0:
			return Rect2(-1.0e6, -1.0e6, 2.0e6, 2.0e6)
		var lo: Vector2 = node_pos(0)
		var hi: Vector2 = lo
		for i in range(1, n):
			var w: Vector2 = node_pos(i)
			lo = lo.min(w)
			hi = hi.max(w)
		_wb = Rect2(lo, hi - lo)
		_wb_ok = true
	return Rect2(to_world(_wb.position), _wb.size).grow(margin)


## Local position of node i (CityRoot space).
static func node_pos(i: int) -> Vector2:
	return Vector2(float(NODES[i * 4]), float(NODES[i * 4 + 1]))


## Half extent of the crossing box at node i: x = half width of the vertical street (along x), y = of the horizontal street (along z).
static func node_half_widths(i: int) -> Vector2:
	return Vector2(float(NODES[i * 4 + 3]), float(NODES[i * 4 + 2]))


static func edge_ends(k: int) -> Vector2i:
	return Vector2i(int(EDGES[k * 3]), int(EDGES[k * 3 + 1]))


static func edge_width(a: int, b: int) -> float:
	_ensure()
	return float(_width.get(a * 1000 + b, 11.0))


static func neighbours(i: int) -> Array:
	_ensure()
	return _adj[i]


## A crossing where cars must give way / wait (3 or more streets meet).
static func is_junction(i: int) -> bool:
	_ensure()
	return (_adj[i] as Array).size() >= 3


static func is_dead_end(i: int) -> bool:
	_ensure()
	return (_adj[i] as Array).size() == 1


## Nodes a car that came from `from_node` and stands at `at` may drive to (it only turns back at a dead end).
static func next_nodes(from_node: int, at: int) -> Array:
	_ensure()
	var out: Array = []
	for n in (_adj[at] as Array):
		if int(n) != from_node:
			out.append(int(n))
	if out.is_empty():
		out.append(from_node)
	return out


static func to_world(p: Vector2) -> Vector2:
	return NpcPathData.to_world(p)


## Distance from node i, along direction d, where the cars stop (kerb of the crossing street + setback).
static func _cut(i: int, d: Vector2) -> float:
	_ensure()
	if (_adj[i] as Array).size() == 1:
		return 0.0
	var hw: float = float(NODES[i * 4 + 3]) if absf(d.x) > absf(d.y) else float(NODES[i * 4 + 2])
	return hw + STOP_SETBACK if hw > 0.0 else 0.0


## Right-hand lane of the edge a->b: [start, end] in CityRoot space. `end` is the stop line before node b.
static func lane_points(a: int, b: int) -> PackedVector2Array:
	var pa: Vector2 = node_pos(a)
	var pb: Vector2 = node_pos(b)
	var d: Vector2 = (pb - pa).normalized()
	var n := Vector2(-d.y, d.x)          # right of the driving direction (x right, z towards the viewer)
	var off: float = edge_width(a, b) * LANE_OFFSET_K
	var cut_a: float = _cut(a, d)
	var cut_b: float = _cut(b, d)
	var room: float = maxf(pa.distance_to(pb) - 1.0, 0.0)   # very short streets: shrink both cuts so the lane never runs backwards
	if cut_a + cut_b > room and cut_a + cut_b > 0.0:
		var k: float = room / (cut_a + cut_b)
		cut_a *= k
		cut_b *= k
	var s: Vector2 = pa + d * cut_a + n * off
	var e: Vector2 = pb - d * cut_b + n * off
	return PackedVector2Array([s, e])


## Path through the crossing at b for a car that drives a->b->c (c == a is a U-turn at a dead end): from the stop line
## of lane a->b to the start of lane b->c, as a cubic curve with `steps` segments.
static func connector(a: int, b: int, c: int, steps: int = 8) -> PackedVector2Array:
	var pb: Vector2 = node_pos(b)
	var d_in: Vector2 = (pb - node_pos(a)).normalized()
	var d_out: Vector2 = (node_pos(c) - pb).normalized()
	var p0: Vector2 = lane_points(a, b)[1]
	var p3: Vector2 = lane_points(b, c)[0]
	var k: float = maxf(p0.distance_to(p3) * (0.7 if c == a else 0.5), 0.5)
	var p1: Vector2 = p0 + d_in * k
	var p2: Vector2 = p3 - d_out * k
	var out := PackedVector2Array()
	for s in range(steps + 1):
		var t: float = float(s) / float(steps)
		var u: float = 1.0 - t
		out.append(p0 * (u * u * u) + p1 * (3.0 * u * u * t) + p2 * (3.0 * u * t * t) + p3 * (t * t * t))
	return out
