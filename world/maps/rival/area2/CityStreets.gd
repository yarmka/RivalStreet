extends RefCounted
## Meshes of the street network (RoadNet.gd): asphalt, junctions with rounded corners, raised kerb and sidewalk (with collision),
## lane markings, zebra + stop line on every arm of every junction, dead-end turning heads, park paths.
## Also returns the street furniture positions (lamps, avenue trees, signals, parked cars) so none of them stands in a street.

const RoadNet = preload("res://world/maps/rival/area2/RoadNet.gd")
const CHUNK := 350.0
const SW := 4.0          # sidewalk width
const FILLET := 6.0      # kerb radius at a junction corner
const ROAD_Y := 0.14     # heights above the ground
const PAINT_Y := 0.17
const TOP_Y := 0.29      # sidewalk top: a 15 cm kerb
const LIP := 0.07        # slope of the kerb face (metres run)
const APRON_W := 2.5     # flat paving behind the sidewalk
const FLAT_Y := 0.065
const PIECE := 7.0        # longest ground triangle side: the streets follow the hills
const WHITE := Color(0.74, 0.74, 0.71)
const YELLOW := Color(0.78, 0.56, 0.05)
const WALK := Color(0.5, 0.5, 0.5)
const KERB := Color(0.66, 0.66, 0.65)
const PAINT_REACH := 900.0

var net: RoadNet
var props := {"lamps": [], "av_trees": [], "signals": [], "parked": []}
var _d: Node3D           # CityDistrict
var _road := {}          # chunk -> SurfaceTool
var _walk := {}
var _paint := {}
var _road_faces := {}    # chunk -> PackedVector3Array
var _walk_faces := {}
var _setback: Array = [] # per edge: [at node a, at node b]
var _segs := {}          # 64 m cell -> [[a, b, half width, edge]]
var _low_decks: Array = []   # [a, b, half width, height]: flyover ramps near the ground: no sidewalk (< 2.5 m), trees or lamps (< 10 m)
var _rng := RandomNumberGenerator.new()
var _clear: Array = []    # plan["clear"]: [x, z, r] roundabouts built by the airport district
var bulbs: Array = []     # [centre, radius] of the planted turning circles at dead ends
var _open: Array = []     # plan["open_ends"]: streets that run into a road built elsewhere (highway, airport): no kerb cap


func build(district: Node3D, plan: Dictionary) -> void:
	_d = district
	_rng.seed = 909
	net = RoadNet.new()
	net.build(plan["roads"], plan["buildings"], plan["lands"])
	await _d._breath()
	_clear = plan.get("clear", [])
	_open = plan.get("open_ends", [])
	_index(plan)
	_setbacks()
	for n in net.nodes.size():
		_junction(n)
		if n % 64 == 0:
			await _d._breath()
	for e in net.edges.size():
		_street(e)
		if e % 64 == 0:
			await _d._breath()
	for poly in plan.get("green_parks", []):
		_park_paths(poly)
	await _d._breath()
	_commit()
	print("city dead ends with a turning circle: ", bulbs.size())


## 4 m cells of the streets and sidewalks: no grass, bushes or wild trees there.
func pave() -> void:
	for e in net.edges.size():
		var pts: PackedVector2Array = net.edges[e]["pts"]
		for i in pts.size() - 1:
			var a := pts[i]
			var b := pts[i + 1]
			_d._pave((a + b) * 0.5, (b - a).normalized(), a.distance_to(b) * 0.5 + 8.0, net.edges[e]["w"] * 0.5 + SW + 1.0)
		if e % 64 == 0:
			await _d._breath()
	for b in bulbs:
		_d._pave(b[0], Vector2.RIGHT, b[1] + SW + 1.0, b[1] + SW + 1.0)


# ───────────── lookups ─────────────
func _index(plan: Dictionary) -> void:
	for e in net.edges.size():
		var pts: PackedVector2Array = net.edges[e]["pts"]
		for i in pts.size() - 1:
			var box := Rect2(pts[i], Vector2.ZERO).expand(pts[i + 1]).grow(14.0)
			for x in range(floori(box.position.x / 64.0), floori(box.end.x / 64.0) + 1):
				for y in range(floori(box.position.y / 64.0), floori(box.end.y / 64.0) + 1):
					var k := Vector2i(x, y)
					if not _segs.has(k):
						_segs[k] = []
					_segs[k].append([pts[i], pts[i + 1], float(net.edges[e]["w"]) * 0.5, e])
	for dk in plan.get("decks", []):
		for i in dk[1].size() - 1:
			if float(dk[1][i][2]) < 10.0:
				_low_decks.append([Vector2(dk[1][i][0], dk[1][i][1]), Vector2(dk[1][i + 1][0], dk[1][i + 1][1]), float(dk[0]) * 0.5, float(dk[1][i][2])])


## Is p on the asphalt of a street (other than edge `me`)?
func on_asphalt(p: Vector2, me: int, margin: float) -> bool:
	for s in _segs.get(Vector2i((p / 64.0).floor()), []):
		if s[3] != me and Geometry2D.get_closest_point_to_segment(p, s[0], s[1]).distance_to(p) < s[2] + margin:
			return true
	return false


func _on_low_deck(p: Vector2, top := 10.0) -> bool:
	for s in _low_decks:
		if s[3] < top and Geometry2D.get_closest_point_to_segment(p, s[0], s[1]).distance_to(p) < s[2]:
			return true
	return false


static func _ccw(d: Vector2) -> Vector2:
	return Vector2(-d.y, d.x)


## The arms of a node, sorted by angle: [edge, direction, half width, setback].
func _arms(n: int) -> Array:
	var out := []
	for e in net.arms[n]:
		var ed: Dictionary = net.edges[e]
		var at: int = 0 if ed["a"] == n else 1
		out.append([e, net.direction(e, n), float(ed["w"]) * 0.5, _setback[e][at] if not _setback.is_empty() else 0.0])
	out.sort_custom(func(a, b): return a[1].angle() < b[1].angle())
	return out


## How far from each node the straight part of a street starts.
func _setbacks() -> void:
	var out := []
	for e in net.edges.size():
		out.append([0.0, 0.0])
	for n in net.nodes.size():
		var list := _arms(n)
		var need := []
		need.resize(list.size())
		need.fill(0.0)
		for i in list.size():
			var j := (i + 1) % list.size()
			if j == i:
				continue
			var a: Array = list[i]
			var b: Array = list[j]
			var gap := fposmod(b[1].angle() - a[1].angle(), TAU)
			if gap > PI - 0.12:
				continue
			var x: Variant = Geometry2D.line_intersects_line(_ccw(a[1]) * a[2], a[1], -_ccw(b[1]) * b[2], b[1])
			if x == null:
				continue
			var round_ := minf(FILLET / tan(maxf(gap, 0.3) * 0.5), 10.0)
			need[i] = maxf(need[i], (x as Vector2).dot(a[1]) + round_)
			need[j] = maxf(need[j], (x as Vector2).dot(b[1]) + round_)
		for i in list.size():
			var e: int = list[i][0]
			out[e][0 if net.edges[e]["a"] == n else 1] = clampf(need[i], 0.0, net.length(e) * 0.47)
	_setback = out


# ───────────── mesh helpers ─────────────
func _st(set_: Dictionary, p: Vector3) -> SurfaceTool:
	var k := Vector2i(floori(p.x / CHUNK), floori(p.z / CHUNK))
	if not set_.has(k):
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		set_[k] = st
	return set_[k]


func _v3(p: Vector2, lift: float) -> Vector3:
	return Vector3(p.x, _d._gy(p.x, p.y) + lift, p.y)


## One triangle facing `n`. kind: 1 paving, 2 asphalt, 3 paint (city_ground_pbr.gdshader).
func _tri(set_: Dictionary, a: Vector3, b: Vector3, c: Vector3, n: Vector3, col: Color, kind: float, faces: Variant) -> void:
	if (c - a).cross(b - a).dot(n) < 0.0:
		var t := b
		b = c
		c = t
	var st := _st(set_, a)
	for v in [a, b, c]:
		st.set_color(col)
		st.set_uv(Vector2(kind, 0.0))
		st.set_normal(n)
		st.add_vertex(v)
	if faces != null:
		var k := Vector2i(floori(a.x / CHUNK), floori(a.z / CHUNK))
		if not faces.has(k):
			faces[k] = []
		(faces[k] as Array).append_array([a, b, c])


func _quad3(set_: Dictionary, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3, col: Color, kind: float, faces: Variant) -> void:
	_tri(set_, a, b, c, n, col, kind, faces)
	_tri(set_, a, c, d, n, col, kind, faces)


func _asphalt(a: Vector2, b: Vector2, c: Vector2, d: Vector2) -> void:
	_quad3(_road, _v3(a, ROAD_Y), _v3(b, ROAD_Y), _v3(c, ROAD_Y), _v3(d, ROAD_Y), Vector3.UP, Color.BLACK, 2.0, _road_faces)


## Kerb face + sidewalk top + outer skirt between the kerb line p0-p1 and the back of the sidewalk o0-o1.
func _sidewalk(p0: Vector2, p1: Vector2, o0: Vector2, o1: Vector2, me: int) -> void:
	var n := ceili(maxf(p0.distance_to(p1), o0.distance_to(o1)) / PIECE - 0.05)
	if n <= 1:
		_sidewalk_piece(p0, p1, o0, o1, me)
		return
	for i in n:
		var a := float(i) / n
		var b := float(i + 1) / n
		_sidewalk_piece(p0.lerp(p1, a), p0.lerp(p1, b), o0.lerp(o1, a), o0.lerp(o1, b), me)


func _sidewalk_piece(p0: Vector2, p1: Vector2, o0: Vector2, o1: Vector2, me: int) -> void:
	var m := (p0 + p1 + o0 + o1) * 0.25
	if on_asphalt(m, me, -0.4) or on_asphalt((o0 + o1) * 0.5, me, -0.8) or _on_low_deck(m, 2.5):
		return
	var out0 := (o0 - p0).normalized()
	var out1 := (o1 - p1).normalized()
	var t0 := p0 + out0 * LIP
	var t1 := p1 + out1 * LIP
	var side := Vector3(-out0.x, 0.0, -out0.y)
	_quad3(_walk, _v3(p0, ROAD_Y - 0.02), _v3(p1, ROAD_Y - 0.02), _v3(t1, TOP_Y), _v3(t0, TOP_Y), (side + Vector3.UP * 0.4).normalized(), KERB, 1.0, _walk_faces)
	var k0 := p0 + out0 * 0.3
	var k1 := p1 + out1 * 0.3
	_quad3(_walk, _v3(t0, TOP_Y), _v3(t1, TOP_Y), _v3(k1, TOP_Y), _v3(k0, TOP_Y), Vector3.UP, KERB, 1.0, _walk_faces)
	_quad3(_walk, _v3(k0, TOP_Y), _v3(k1, TOP_Y), _v3(o1, TOP_Y), _v3(o0, TOP_Y), Vector3.UP, WALK, 1.0, _walk_faces)
	_quad3(_walk, _v3(o0, TOP_Y), _v3(o1, TOP_Y), _v3(o1, 0.0), _v3(o0, 0.0), -side, KERB * 0.8, 1.0, _walk_faces)
	# flat paving behind the sidewalk: no slivers of grass between it and the buildings' aprons
	var f0 := o0 + out0 * APRON_W
	var f1 := o1 + out1 * APRON_W
	if not on_asphalt((f0 + f1) * 0.5, me, 0.0) and not _on_low_deck(m, 2.5):
		_quad3(_walk, _v3(o0, FLAT_Y), _v3(o1, FLAT_Y), _v3(f1, FLAT_Y), _v3(f0, FLAT_Y), Vector3.UP, WALK, 1.0, null)


func _curve(a: Vector2, c: Vector2, b: Vector2, steps: int) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in steps + 1:
		var t := float(i) / steps
		out.append(a.lerp(c, t).lerp(c.lerp(b, t), t))
	return out


## Control point of a kerb curve: where the two kerb lines meet (the middle when they are parallel or meet too far away).
func _control(at: Vector2, a: Array, b: Array, extra: float, p: Vector2, q: Vector2) -> Vector2:
	var x: Variant = Geometry2D.line_intersects_line(at + _ccw(a[1]) * (a[2] + extra), a[1], at - _ccw(b[1]) * (b[2] + extra), b[1])
	var mid := (p + q) * 0.5
	if x == null or (x as Vector2).distance_to(mid) > 30.0:
		return mid
	var gap := fposmod(b[1].angle() - a[1].angle(), TAU)
	if gap < PI and ((x as Vector2 - at).dot(a[1]) > a[3] + 0.5 or (x as Vector2 - at).dot(b[1]) > b[3] + 0.5):
		return mid
	return x


# ───────────── junctions and dead ends ─────────────
func _junction(n: int) -> void:
	var list := _arms(n)
	if list.is_empty():
		return
	var at := net.nodes[n]
	if list.size() == 1:
		for o in _open:
			if at.distance_to(Vector2(o[0], o[1])) < 24.0:
				return
		_dead_end(at, list[0])
		return
	var rim := PackedVector2Array()
	for i in list.size():
		var a: Array = list[i]
		var b: Array = list[(i + 1) % list.size()]
		var right: Vector2 = at + a[1] * a[3] - _ccw(a[1]) * a[2]
		var left: Vector2 = at + a[1] * a[3] + _ccw(a[1]) * a[2]
		var next: Vector2 = at + b[1] * b[3] - _ccw(b[1]) * b[2]
		rim.append(right)
		var gap := fposmod(b[1].angle() - a[1].angle(), TAU)
		var steps := 1 if absf(gap - PI) < 0.12 else 6
		var inner := _curve(left, _control(at, a, b, 0.0, left, next), next, steps)
		var outer := _curve(left + _ccw(a[1]) * SW, _control(at, a, b, SW, left + _ccw(a[1]) * SW, next - _ccw(b[1]) * SW), next - _ccw(b[1]) * SW, steps)
		rim.append_array(inner.slice(0, steps))
		for k in steps:
			_sidewalk(inner[k], inner[k + 1], outer[k], outer[k + 1], -1)
	for i in rim.size():
		var p := rim[i]
		var q := rim[(i + 1) % rim.size()]
		if p.distance_squared_to(q) > 0.01:
			_fan(at, p, q)
	if list.size() >= 4 and posmod(n * 7919, 3) == 0:
		for a in list:
			var p: Vector2 = at + a[1] * (a[3] + 4.6) - _ccw(a[1]) * (a[2] + 0.7)
			if not on_asphalt(p, a[0], 0.3):
				props["signals"].append([p.x, p.y, a[1].angle()])


## Junction asphalt from the centre to one piece of the rim. A sharp junction can be hundreds of metres long: cut into
## small triangles so it lies on the hills.
func _fan(at: Vector2, p: Vector2, q: Vector2) -> void:
	var n := maxi(1, ceili(maxf(at.distance_to(p), at.distance_to(q)) / PIECE))
	var m := maxi(1, ceili(p.distance_to(q) / PIECE))
	for i in n:
		var a := float(i) / n
		var b := float(i + 1) / n
		for j in m:
			var p0 := at.lerp(p.lerp(q, float(j) / m), a)
			var p1 := at.lerp(p.lerp(q, float(j + 1) / m), a)
			var q0 := at.lerp(p.lerp(q, float(j) / m), b)
			var q1 := at.lerp(p.lerp(q, float(j + 1) / m), b)
			_quad3(_road, _v3(p0, ROAD_Y), _v3(q0, ROAD_Y), _v3(q1, ROAD_Y), _v3(p1, ROAD_Y), Vector3.UP, Color.BLACK, 2.0, _road_faces)


func _dead_end(at: Vector2, a: Array) -> void:
	if _cul_de_sac(at, a):
		return
	var d: Vector2 = a[1]
	var h: float = a[2]
	var from := _ccw(d).angle()
	for k in 8:
		var u := Vector2.from_angle(from + PI * k / 8.0)
		var v := Vector2.from_angle(from + PI * (k + 1) / 8.0)
		_quad3(_road, _v3(at, ROAD_Y), _v3(at + u * h, ROAD_Y), _v3(at + v * h, ROAD_Y), _v3(at, ROAD_Y), Vector3.UP, Color.BLACK, 2.0, _road_faces)
		_sidewalk(at + u * h, at + v * h, at + u * (h + SW), at + v * (h + SW), a[0])


## A round turning place with a planted island, where there is room for it beyond the end of the street.
func _cul_de_sac(at: Vector2, a: Array) -> bool:
	var d: Vector2 = a[1]
	var h: float = a[2]
	for extra: float in [7.0, 4.5]:
		var r := h + extra
		var c := at - d * sqrt(r * r - h * h)    # the circle passes through both kerb corners
		if _on_low_deck(c) or not _bulb_fits(c, r, d, a[0]):
			continue
		var half := asin(h / r)
		var from := d.angle() + half
		var arc := TAU - half * 2.0
		for k in 20:
			var u := Vector2.from_angle(from + arc * k / 20.0)
			var v := Vector2.from_angle(from + arc * (k + 1) / 20.0)
			_quad3(_road, _v3(c, ROAD_Y), _v3(c + u * r, ROAD_Y), _v3(c + v * r, ROAD_Y), _v3(c, ROAD_Y), Vector3.UP, Color.BLACK, 2.0, _road_faces)
			_sidewalk(c + u * r, c + v * r, c + u * (r + SW), c + v * (r + SW), a[0])
		var back := c + Vector2.from_angle(from) * r
		var other := c + Vector2.from_angle(from - half * 2.0) * r
		_quad3(_road, _v3(c, ROAD_Y), _v3(other, ROAD_Y), _v3(at, ROAD_Y), _v3(back, ROAD_Y), Vector3.UP, Color.BLACK, 2.0, _road_faces)
		var ri := r * 0.34
		for k in 14:
			var u := Vector2.from_angle(TAU * k / 14.0)
			var v := Vector2.from_angle(TAU * (k + 1) / 14.0)
			_quad3(_walk, _v3(c + u * ri, ROAD_Y), _v3(c + v * ri, ROAD_Y), _v3(c + v * (ri - 0.15), TOP_Y), _v3(c + u * (ri - 0.15), TOP_Y), Vector3(u.x, 0.6, u.y).normalized(), WHITE, 1.0, _walk_faces)
			_quad3(_walk, _v3(c, TOP_Y), _v3(c + u * (ri - 0.15), TOP_Y), _v3(c + v * (ri - 0.15), TOP_Y), _v3(c, TOP_Y), Vector3.UP, Color(0.09, 0.2, 0.05), 1.0, _walk_faces)
		props["av_trees"].append([c.x, c.y])
		bulbs.append([c, r])
		var key := Vector2i((c / 64.0).floor())
		for x in range(-1, 2):
			for y in range(-1, 2):
				var k2 := key + Vector2i(x, y)
				if not _segs.has(k2):
					_segs[k2] = []
				_segs[k2].append([c, c, r, -2])
		return true
	return false


func _bulb_fits(c: Vector2, r: float, d: Vector2, me: int) -> bool:
	for k in 24:
		var u := Vector2.from_angle(TAU * k / 24.0)
		if u.dot(d) > 0.8:
			continue             # the side the street comes in from
		for reach: float in [r * 0.6, r, r + SW]:
			var q: Vector2 = c + u * reach
			if net._blocked(q, 0.5) or not net._on_land(q) or on_asphalt(q, me, 0.5):
				return false
	return true


# ───────────── streets between junctions ─────────────
## Point and direction at distance s along an edge: [point, direction].
func _at(pts: PackedVector2Array, s: float) -> Array:
	var left := s
	for i in pts.size() - 1:
		var l := pts[i].distance_to(pts[i + 1])
		if left <= l or i == pts.size() - 2:
			var d := (pts[i + 1] - pts[i]) / maxf(l, 0.001)
			return [pts[i] + d * left, d]
		left -= l
	return [pts[0], Vector2.RIGHT]


func _cuts(s0: float, s1: float, step: float) -> PackedFloat32Array:
	var n := maxi(1, ceili((s1 - s0) / step))
	var out := PackedFloat32Array()
	for i in n + 1:
		out.append(lerpf(s0, s1, float(i) / n))
	return out


## A painted strip along the street, `off` metres to the side (positive = _ccw of the edge direction).
func _stripe(pts: PackedVector2Array, s0: float, s1: float, off: float, w: float, col: Color) -> void:
	if s1 - s0 < 0.3:
		return
	var cuts := _cuts(s0, s1, 14.0)
	for i in cuts.size() - 1:
		var a := _at(pts, cuts[i])
		var b := _at(pts, cuts[i + 1])
		var na := _ccw(a[1])
		var nb := _ccw(b[1])
		_quad3(_paint, _v3(a[0] + na * (off - w * 0.5), PAINT_Y), _v3(b[0] + nb * (off - w * 0.5), PAINT_Y),
			_v3(b[0] + nb * (off + w * 0.5), PAINT_Y), _v3(a[0] + na * (off + w * 0.5), PAINT_Y), Vector3.UP, col, 3.0, null)


func _street(e: int) -> void:
	var ed: Dictionary = net.edges[e]
	var pts: PackedVector2Array = ed["pts"]
	var w: float = ed["w"]
	var h := w * 0.5
	var total := net.length(e)
	var s0: float = _setback[e][0]
	var s1: float = total - _setback[e][1]
	if s1 - s0 > 0.05:
		var cuts := _cuts(s0, s1, 6.0)
		for i in cuts.size() - 1:
			var a := _at(pts, cuts[i])
			var b := _at(pts, cuts[i + 1])
			var na := _ccw(a[1])
			var nb := _ccw(b[1])
			_asphalt(a[0] - na * h, b[0] - nb * h, b[0] + nb * h, a[0] + na * h)
			for k in [-1.0, 1.0]:
				_sidewalk(a[0] + na * h * k, b[0] + nb * h * k, a[0] + na * (h + SW) * k, b[0] + nb * (h + SW) * k, e)
	_markings(e, pts, w, s0, s1)
	_furniture(e, pts, h, s0, s1)


func _markings(e: int, pts: PackedVector2Array, w: float, s0: float, s1: float) -> void:
	var h := w * 0.5
	var ends := [net.arms[net.edges[e]["a"]].size() >= 3, net.arms[net.edges[e]["b"]].size() >= 3]
	var free := s1 - s0
	var from := s0
	var to := s1
	if free >= 11.0:
		for end in 2:
			if not ends[end]:
				continue
			var base := s0 if end == 0 else s1
			var go := 1.0 if end == 0 else -1.0
			var off := -h + 0.9
			while off < h - 0.6:        # zebra
				_stripe(pts, minf(base + go * 0.4, base + go * 3.4), maxf(base + go * 0.4, base + go * 3.4), off, 0.55, WHITE)
				off += 1.2
			# stop line: only across the lanes that drive INTO this junction (right-hand traffic)
			var lane := -go * (h * 0.5 - 0.1)
			_stripe(pts, minf(base + go * 4.3, base + go * 4.8), maxf(base + go * 4.3, base + go * 4.8), lane, h - 0.5, WHITE)
			if end == 0:
				from = s0 + 4.8
			else:
				to = s1 - 4.8
	elif ends[0] or ends[1]:
		return
	if to - from < 4.0:
		return
	var solid_a := minf(12.0, (to - from) * 0.5) if ends[0] else 0.0
	var solid_b := minf(12.0, (to - from) * 0.5) if ends[1] else 0.0
	if w >= 15.0:
		for off in [-0.22, 0.22]:
			_stripe(pts, from, to, off, 0.16, YELLOW)
		for off in [-h * 0.5, h * 0.5]:
			_dashes(pts, from, to, off)
	else:
		if ends[0]:
			_stripe(pts, from, from + solid_a, 0.0, 0.18, YELLOW)
		if ends[1]:
			_stripe(pts, to - solid_b, to, 0.0, 0.18, YELLOW)
		_dashes(pts, from + solid_a + (2.0 if ends[0] else 0.0), to - solid_b - (2.0 if ends[1] else 0.0), 0.0)
	if w >= 10.0:                        # edge lines: the parking strip along the kerb
		for off in [-(h - 2.2), h - 2.2]:
			_stripe(pts, from, to, off, 0.12, WHITE)


func _dashes(pts: PackedVector2Array, from: float, to: float, off: float) -> void:
	var s := from
	while s < to - 1.0:
		_stripe(pts, s, minf(s + 3.0, to), off, 0.16, WHITE)
		s += 8.0


func _furniture(e: int, pts: PackedVector2Array, h: float, s0: float, s1: float) -> void:
	var kept := {"lamps": props["lamps"].size(), "av_trees": props["av_trees"].size(), "parked": props["parked"].size()}
	var side := 1.0 if e % 2 == 0 else -1.0
	var s := s0 + 5.0
	while s < s1 - 4.0:              # lamps, alternating sides
		var a := _at(pts, s)
		var n := _ccw(a[1]) * side
		var p: Vector2 = a[0] + n * (h + 0.8)
		if not on_asphalt(p, e, 0.5) and not _on_low_deck(p):
			props["lamps"].append([p.x, p.y, (-n).angle()])
		side = -side
		s += 48.0
	for k in [-1.0, 1.0]:
		s = s0 + 9.0
		while s < s1 - 7.0:          # avenue trees in the sidewalk
			var a := _at(pts, s)
			var p: Vector2 = a[0] + _ccw(a[1]) * k * (h + 1.2)
			if not on_asphalt(p, e, 1.0) and not _on_low_deck(p) and not net._blocked(p, 1.0):
				props["av_trees"].append([p.x, p.y])
			s += 26.0
		s = s0 + 9.0
		while s < s1 - 9.0:          # cars in the parking strip, heading with the traffic of that side
			if _rng.randf() < 0.07:
				var a := _at(pts, s)
				var p: Vector2 = a[0] + _ccw(a[1]) * k * (h - 1.15)
				if not on_asphalt(p, e, 1.2) and not _on_low_deck(p):
					var go: Vector2 = a[1] * k
					props["parked"].append([p.x, p.y, go.angle()])
			s += 7.0
	for key: String in kept:     # nothing on a roundabout
		for i in range(props[key].size() - 1, int(kept[key]) - 1, -1):
			for c in _clear:
				if Vector2(props[key][i][0], props[key][i][1]).distance_to(Vector2(c[0], c[1])) < float(c[2]):
					props[key].remove_at(i)
					break


# ───────────── park paths ─────────────
var _paths := {}   # 4 m cells under a park path (park trees stay off them)

func on_path(p: Vector2) -> bool:
	return _paths.has(Vector2i((p / 4.0).floor()))


func _path(line: PackedVector2Array, w: float, lift: float) -> void:
	for i in line.size() - 1:
		var a := line[i]
		var b := line[i + 1]
		var cuts := _cuts(0.0, a.distance_to(b), 8.0)
		var d := (b - a).normalized()
		var n := _ccw(d) * w * 0.5
		for c in cuts.size() - 1:
			var p := a + d * (cuts[c] - 0.6)
			var q := a + d * (cuts[c + 1] + 0.6)
			var y := lift + 0.001 * float(i % 3)
			if on_asphalt((p + q) * 0.5, -1, SW):
				continue
			_quad3(_walk, _v3(p - n, y), _v3(q - n, y), _v3(q + n, y), _v3(p + n, y), Vector3.UP, Color(0.56, 0.49, 0.38), 1.0, null)
		var s := 0.0
		while s < a.distance_to(b):
			for o in [-1.0, 0.0, 1.0]:
				_paths[Vector2i(((a + d * s + _ccw(d) * o * w * 0.6) / 4.0).floor())] = true
			s += 3.0


## A walk round the park and curved walks from its sides to the middle.
func _park_paths(poly: Array) -> void:
	var v := PackedVector2Array()
	var centre := Vector2.ZERO
	for p in poly:
		v.append(Vector2(p[0], p[1]))
		centre += Vector2(p[0], p[1]) / poly.size()
	var ring := PackedVector2Array()
	for p in v:
		ring.append(p.lerp(centre, clampf(14.0 / maxf(p.distance_to(centre), 1.0), 0.0, 0.3)))
	ring.append(ring[0])
	_path(ring, 3.2, 0.11)
	var plaza := PackedVector2Array()
	for i in 17:
		plaza.append(centre + Vector2.from_angle(TAU * i / 16.0) * 11.0)
	_path(plaza, 4.0, 0.12)
	for i in v.size():
		var mid := ring[i].lerp(ring[i + 1], 0.5)     # the walks end on the ring, not past it
		if mid.distance_to(centre) < 30.0:
			continue
		var d := (mid - centre).normalized()
		var bend := centre.lerp(mid, 0.5) + _ccw(d) * centre.distance_to(mid) * (0.16 if i % 2 == 0 else -0.16)
		_path(_curve(centre + d * 11.0, bend, mid, 10), 2.6, 0.13)
		if i % 2 == 0:
			var corner := ring[(i + 1) % v.size()]
			var b2 := centre.lerp(corner, 0.55) + _ccw((corner - centre).normalized()) * 18.0
			_path(_curve(centre + (corner - centre).normalized() * 11.0, b2, corner, 10), 2.2, 0.14)


# ───────────── nodes ─────────────
func _commit() -> void:
	var mat: Material = _d._ground_mat()
	mat.set_shader_parameter("ground_y", -1000.0)
	mat.set_shader_parameter("far_bias", 0.004)
	var lines: Material = mat.duplicate()
	lines.set_shader_parameter("far_bias", 0.005)
	for pair in [[_road, mat, 0.0], [_walk, mat, 0.0], [_paint, lines, PAINT_REACH]]:
		for k in pair[0]:
			var mi := MeshInstance3D.new()
			mi.mesh = (pair[0][k] as SurfaceTool).commit()
			mi.material_override = pair[1]
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mi.visibility_range_end = pair[2]
			_d.add_child(mi)
		pair[0].clear()
	if Engine.is_editor_hint():
		return
	for pair in [[_road_faces, "asphalt"], [_walk_faces, "concrete"]]:
		for k in pair[0]:
			var body := StaticBody3D.new()
			body.set_meta("surface", pair[1])
			var cs := CollisionShape3D.new()
			var shape := ConcavePolygonShape3D.new()
			shape.backface_collision = true
			shape.set_faces(PackedVector3Array(pair[0][k]))
			cs.shape = shape
			body.add_child(cs)
			_d.add_child(body)
		pair[0].clear()
