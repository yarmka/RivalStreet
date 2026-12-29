extends RefCounted
## Port and coast of area 2: level coast, warehouses on the piers (instead of the old plain boxes),
## container yard, cranes, ships, corniche along the water and a beach below it. Same result on every client.
const PLAN := "res://world/maps/rival/area2/plan.json"
const CityProject = preload("res://world/editor/CityProject.gd")
const UMBRELLA := "res://assets/city2/new/beach-umbrella-v1-lod1.glb"
const BENCH := "res://assets/city2/props/park_bench_long.glb"
const WALL := Color(0.62, 0.61, 0.57)
const ROOFS := [Color(0.16, 0.18, 0.2), Color(0.26, 0.28, 0.3), Color(0.24, 0.12, 0.09)]
const DOOR := Color(0.1, 0.11, 0.13)
const RAIL := Color(0.75, 0.76, 0.78)
const SAND := Color(0.5, 0.41, 0.25)

var d: Node3D          # CityDistrict
var _near := {}        # 64 m cell -> building entries


## The city is level: the terrain strip that fell towards the sea under the coast streets is raised to the city height
## (drawing, collision and height_at all read these values). One texel of margin so the polygon edge is level too.
static func level_coast(t: Node3D) -> void:
	var plan: Dictionary = CityProject.plan(PLAN)
	var y: float = plan["y"]
	var px: float = t.PXM
	var h: PackedFloat32Array = t._h
	for poly: Array in plan["lands"]:
		var lo := 1.0e9
		var hi := -1.0e9
		for p in poly:
			lo = minf(lo, p[1])
			hi = maxf(hi, p[1])
		for row in range(int((lo - t._z0) / px) - 1, int((hi - t._z0) / px) + 3):
			for dz in [-px, 0.0, px]:
				var z: float = t._z0 + row * px + dz
				var cut := []
				for i in poly.size():
					var a: Array = poly[i]
					var b: Array = poly[(i + 1) % poly.size()]
					if (float(a[1]) > z) != (float(b[1]) > z):
						cut.append(lerpf(a[0], b[0], (z - a[1]) / (b[1] - a[1])))
				cut.sort()
				for k in range(0, cut.size() - 1, 2):
					for col in range(int((cut[k] - t._x0) / px), int((cut[k + 1] - t._x0) / px) + 2):
						var at: int = row * t.TW + col
						if h[at] < y:
							h[at] = y
	for road: Array in plan["roads"]:   # some coast streets run just outside the polygon
		var pts: Array = road[1]
		for i in pts.size() - 1:
			var a := Vector2(pts[i][0], pts[i][1])
			var b := Vector2(pts[i + 1][0], pts[i + 1][1])
			var n := int(a.distance_to(b) / (px * 0.5)) + 1
			for k in n + 1:
				var q := a.lerp(b, float(k) / n)
				var i0 := int((q.x - t._x0) / px)
				var j0 := int((q.y - t._z0) / px)
				for row in range(j0 - 1, j0 + 3):
					for col in range(i0 - 1, i0 + 3):
						var at: int = row * t.TW + col
						if h[at] < y:
							h[at] = y
	t._h = h


func build(district: Node3D) -> void:
	d = district
	_port()
	await d._breath()
	await _coast()


# ───────────── port ─────────────
func _port() -> void:
	var piers: Array = d.P["piers"]
	if piers.size() < 11:   # an edited plan with other piers: only the coast
		return
	for i in 6:   # the finger piers: long sheds down the middle
		_pier_sheds(piers[i], 3 if i < 5 else 2)
	for q in [[4376.0, -1311.3, 70.0, 34.0], [4466.0, -1311.3, 70.0, 34.0], [4556.0, -1311.3, 70.0, 34.0], [4926.0, -1311.3, 68.0, 40.0], [5686.0, -1549.3, 36.0, 50.0]]:
		_shed(Vector2(q[0], q[1]), Vector2.RIGHT, q[2], q[3], 9.0, ROOFS[1])
	_shed(Vector2(4916.0, -1071.3), Vector2(-0.12, 1.0).normalized(), 190.0, 42.0, 11.0, ROOFS[0])   # cruise terminal
	for x in [5496.0, 5616.0, 5736.0, 5856.0]:
		_shed(Vector2(x, -1401.4), Vector2.RIGHT, 90.0, 38.0, 10.0, ROOFS[int(x / 120.0) % 2])
	var stacks: Array = d.P.get("stacks", []).duplicate()
	var gantries := [[5532.0, -1233.3, 0.0, 30.0], [5756.0, -1135.3, 0.0, 30.0], [4398.0, -1129.3, 0.0, 30.0]]
	for yard: Array in [[Vector2(5416.0, -1311.4), 34, 24], [Vector2(4326.0, -1211.4), 11, 13]]:
		for i in int(yard[1]):
			for j in int(yard[2]):
				if j % 4 == 3 or i % 9 == 8:
					continue   # driving lanes
				var p: Vector2 = yard[0] + Vector2(i * 16.0, j * 14.0)
				if gantries.any(func(g): return absf(p.x - g[0]) < 23.0 and absf(p.y - g[1]) < 12.0):
					continue
				stacks.append([p.x, p.y, 0.0, 1 + (i * 7 + j * 3) % 4, (i / 3 + j / 2) % 5])
	d.P["stacks"] = stacks
	d.P["gantries"] = d.P.get("gantries", []) + gantries
	d.P["cranes"] = [[5446.0, -916.3, 90], [5596.0, -914.3, 90], [5746.0, -913.3, 90], [5896.0, -911.3, 90], [4356.0, -945.3, 90], [4506.0, -945.3, 90]]
	d.P["ships"] = d.P["ships"] + [[5576.0, -836.3, 0, 150], [5856.0, -833.3, 0, 120], [4431.0, -866.3, 0, 130], [5061.0, -1061.3, 99, 170], [3001.0, -1141.3, 88, 55]]


func _pier_sheds(pier: Array, parts: int) -> void:
	var a: Vector2 = d._v(pier[0])
	var b: Vector2 = d._v(pier[1])
	var root := (a + b) * 0.5
	var tip: Vector2 = (d._v(pier[2]) + d._v(pier[3])) * 0.5
	var along := (tip - root).normalized()
	var length := root.distance_to(tip) - 50.0
	var width := a.distance_to(b) - 18.0
	var each := (length - 8.0 * (parts - 1)) / parts
	for i in parts:
		_shed(root + along * (30.0 + each * 0.5 + i * (each + 8.0)), along, each, width, 8.0, ROOFS[(i + parts) % 3 if parts == 2 else 0])


## Gabled warehouse: walls, two roof planes, gable ends and dark loading doors on both long sides.
func _shed(c: Vector2, ax: Vector2, length: float, width: float, h: float, roof: Color) -> void:
	var az := ax.orthogonal()
	var y: float = d.P["y"]
	var st: SurfaceTool = d._st(d._walls, c)
	var rise := width * 0.14
	var at := func(u: float, v: float, up: float) -> Vector3:
		var p := c + ax * u + az * v
		return Vector3(p.x, y + up, p.y)
	var hl := length * 0.5
	var hw := width * 0.5
	for s in [-1.0, 1.0]:
		var side := Vector3(az.x * s, 0, az.y * s)
		_plane(st, [at.call(-hl, s * hw, 0.0), at.call(hl, s * hw, 0.0), at.call(hl, s * hw, h), at.call(-hl, s * hw, h)], side, WALL)
		_plane(st, [at.call(-hl, s * hw, h), at.call(hl, s * hw, h), at.call(hl, 0.0, h + rise), at.call(-hl, 0.0, h + rise)], (side * rise + Vector3.UP * hw).normalized(), roof)
		var end := Vector3(ax.x * s, 0, ax.y * s)
		_plane(st, [at.call(s * hl, -hw, 0.0), at.call(s * hl, hw, 0.0), at.call(s * hl, hw, h), at.call(s * hl, -hw, h)], end, WALL)
		_plane(st, [at.call(s * hl, -hw, h), at.call(s * hl, hw, h), at.call(s * hl, 0.0, h + rise), at.call(s * hl, 0.0, h + rise)], end, WALL)
		for k in int(length / 14.0):
			var u := -hl + 9.0 + k * 14.0
			_plane(st, [at.call(u - 3.0, s * (hw + 0.08), 0.0), at.call(u + 3.0, s * (hw + 0.08), 0.0), at.call(u + 3.0, s * (hw + 0.08), 4.5), at.call(u - 3.0, s * (hw + 0.08), 4.5)], side, DOOR)
	d._solid(c, ax.angle(), Vector3(length, h + rise * 0.5, width), y)


func _plane(st: SurfaceTool, q: Array, n: Vector3, col: Color) -> void:
	if (q[1] - q[0]).cross(q[2] - q[0]).dot(n) > 0.0:   # front faces are clockwise
		q.reverse()
	d._face(st, q, n, col, 4.0, [Vector2(0, 0), Vector2(8, 0), Vector2(8, 3), Vector2(0, 3)])


# ───────────── corniche and beach ─────────────
func _coast() -> void:
	for e in d.P["buildings"]:
		var k := Vector2i((d._v(e) / 64.0).floor())
		if not _near.has(k):
			_near[k] = []
		_near[k].append(e)
	var host := d.get_parent()
	if host == null or not host.has_method("height_at"):
		return
	var piers := []
	for pier in d.P["piers"]:
		var v := PackedVector2Array()
		for p in pier:
			v.append(d._v(p))
		piers.append(v)
	var palms := []
	var benches := []
	var shades := []
	for poly: Array in d.P["lands"]:
		var land := PackedVector2Array()
		for p in poly:
			land.append(d._v(p))
		var run := 0.0
		for i in land.size():
			var a := land[i]
			var b := land[(i + 1) % land.size()]
			var dir := (b - a).normalized()
			var out := dir.orthogonal()
			if Geometry2D.is_point_in_polygon((a + b) * 0.5 + out * 3.0, land):
				out = -out
			var steps := int(a.distance_to(b) / 4.0)
			for k in steps:
				var p0 := a + dir * (k * 4.0)
				var p1 := p0 + dir * 4.0
				var mid := p0 + dir * 2.0
				var shore := _shore(host, mid, out)
				if shore < 0.0:
					continue   # inland edge
				run += 4.0
				if k % 16 == 0:
					await d._breath()
				var on_pier := false
				for v: PackedVector2Array in piers:
					on_pier = on_pier or Geometry2D.is_point_in_polygon(mid + out * 2.0, v)
				var walk := mid - out * 5.0
				if not d._streets.on_asphalt(walk, -1, 4.2) and _free(walk, 4.0):
					d._quad(p0 - out, p1 - out, p1 - out * 9.0, p0 - out * 9.0, 0.19, Color(0.62, 0.55, 0.47), 1.0)
					d._pave(walk, dir, 3.0, 6.0)
					var tree := mid - out * 7.5
					if int(run) % 20 == 0 and _free(tree, 2.0) and not d._streets.on_asphalt(tree, -1, 2.0):
						palms.append([tree.x, tree.y])
					var seat := mid - out * 2.6
					if int(run) % 32 == 12:
						benches.append(d._xf(seat, d._gy(seat.x, seat.y) + 0.2, atan2(out.x, out.y)))
				if not on_pier and shore <= 18.0:   # only where the water is right below
					_railing(p0 - out * 0.8, p1 - out * 0.8, dir)
				# beach: only on the open west / south-west shore, clear of the quays
				if out.x < -0.6 and shore > 12.0:
					var s0 := out * maxf(shore - 20.0, 3.0)
					var s1 := out * (shore + 4.0)
					d._quad(p0 + s0, p1 + s0, p1 + s1, p0 + s1, 0.35, SAND, 3.0)
					d._pave(mid + (s0 + s1) * 0.5, out, (s1 - s0).length() * 0.5, 4.0)
					if int(run) % 36 == 0:
						var u := mid + out * maxf(shore - 9.0, 6.0)
						shades.append(d._xf(u, d._gy(u.x, u.y) + 0.3, run, Vector3(1.3, 1.3, 1.3)))
	d.DistrictMask.city = d._paved
	d.P["palms"] = d.P["palms"] + palms
	d._put(BENCH, benches, 90.0, 150.0)
	d._put(UMBRELLA, shades, 300.0, 200.0)


## Distance from the city edge to the water line (-1 = no sea on this side).
func _shore(host: Node, p: Vector2, out: Vector2) -> float:
	for k in range(1, 26):
		var q := p + out * (k * 6.0)
		if host.height_at(q.x, q.y) < 0.4:
			return k * 6.0
	return -1.0


func _free(p: Vector2, margin: float) -> bool:
	var cell := Vector2i((p / 64.0).floor())
	for x in [-1, 0, 1]:
		for z in [-1, 0, 1]:
			for e in _near.get(cell + Vector2i(x, z), []):
				var q: Vector2 = (p - d._v(e)).rotated(-deg_to_rad(float(e[7])))
				if absf(q.x) < float(e[2]) * 0.5 + margin and absf(q.y) < float(e[3]) * 0.5 + margin:
					return false
	return true


func _railing(a: Vector2, b: Vector2, dir: Vector2) -> void:
	var mid := (a + b) * 0.5
	var y: float = d._gy(mid.x, mid.y) + 0.15
	var side := dir.orthogonal()
	d._box(a, dir, side, 0.16, 0.16, y, 1.1, RAIL, RAIL, 4.0)
	d._box(mid, dir, side, a.distance_to(b), 0.09, y + 1.0, 0.1, RAIL, RAIL, 4.0)
	d._solid(mid, dir.angle(), Vector3(a.distance_to(b), 1.1, 0.2), y)
