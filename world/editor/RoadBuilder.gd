extends Node3D
## City editor, section 7: builds the roads drawn in the editor (project items "eroads"), also in the game.
## Item value = {pts:[[x,z]], curve, w, lanes, walk, lines, cross, lights, mode: follow/flatten/bridge/tunnel,
##               height (bridge), slope (max %), ys: [] heights of the dense path (all modes but follow)}

const Project = preload("res://world/editor/CityProject.gd")
const Library = preload("res://world/editor/AssetLibrary.gd")
const DistrictMask = preload("res://world/maps/rival/area1/DistrictMask.gd")
const AREA := "area2"
const CAT := "eroads"
const STEP_M := 3.0
const CLEAR := 5.5         # tunnel height

var _t                      # RivalTerrain
var _live := {}             # id -> {node, sig}
var _mat: StandardMaterial3D


func setup(terrain: Node3D) -> void:
	_t = terrain


func _ready() -> void:
	add_to_group("editor_roads")
	_mat = StandardMaterial3D.new()
	_mat.vertex_color_use_as_albedo = true
	_mat.roughness = 0.9
	_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	sync()


static func defaults() -> Dictionary:
	return {"pts": [], "curve": true, "w": 9.0, "lanes": 2, "walk": 2.0, "lines": true, "cross": false, "lights": false,
		"mode": "follow", "height": 7.0, "slope": 8.0, "ys": []}


## The control points (smoothed when "curve") resampled every STEP_M metres. A closed road repeats its first point.
static func path(v: Dictionary) -> PackedVector2Array:
	var c := PackedVector2Array()
	for p in v["pts"]:
		c.append(Vector2(p[0], p[1]))
	if c.size() < 2:
		return c
	var closed := c.size() > 3 and c[0].distance_to(c[c.size() - 1]) < 0.5
	var raw := PackedVector2Array([c[0]])
	for i in c.size() - 1:
		var p0 := c[i - 1] if i > 0 else (c[c.size() - 2] if closed else c[0])
		var p3 := c[i + 2] if i + 2 < c.size() else (c[1] if closed else c[i + 1])
		var n := maxi(1, int(c[i].distance_to(c[i + 1]) / STEP_M))
		for k in range(1, n + 1):
			var f := float(k) / n
			raw.append(c[i].cubic_interpolate(c[i + 1], p0, p3, f) if v["curve"] else c[i].lerp(c[i + 1], f))
	return raw


## Heights of the dense path for the flatten / bridge / tunnel modes (stored in the road when it is made).
func profile(v: Dictionary) -> Array:
	var pts := path(v)
	var n := pts.size()
	if v["mode"] == "follow" or n < 2:
		return []
	var run := PackedFloat32Array([0.0])
	for i in range(1, n):
		run.append(run[i - 1] + pts[i].distance_to(pts[i - 1]))
	var h := PackedFloat32Array()
	for p in pts:
		h.append(maxf(_t.height_at(p.x, p.y), 0.8))
	var s: float = float(v["slope"]) / 100.0
	var out: Array = []
	for i in n:
		var line := lerpf(h[0], h[n - 1], run[i] / maxf(run[n - 1], 0.01))
		if v["mode"] == "tunnel":
			out.append(snappedf(line, 0.01))
		elif v["mode"] == "bridge":
			var up := minf(h[0] + s * run[i], h[n - 1] + s * (run[n - 1] - run[i]))
			out.append(snappedf(maxf(minf(up, line + float(v["height"])), h[i] + 0.2), 0.01))
		else:
			var sum := 0.0
			var count := 0
			for k in range(maxi(0, i - 6), mini(n, i + 7)):
				sum += h[k]
				count += 1
			out.append(sum / count)
	if v["mode"] == "flatten":   # limit the slope both ways
		for i in range(1, n):
			var d := (run[i] - run[i - 1]) * s
			out[i] = clampf(out[i], out[i - 1] - d, out[i - 1] + d)
		for i in range(n - 2, -1, -1):
			var d := (run[i + 1] - run[i]) * s
			out[i] = snappedf(clampf(out[i], out[i + 1] - d, out[i + 1] + d), 0.01)
	return out


## Height of the road at dense point i (before the small lift of the surface).
func height_of(v: Dictionary, pts: PackedVector2Array, i: int) -> float:
	var ys: Array = v["ys"]
	if ys.size() == pts.size():
		return float(ys[i])
	return maxf(_t.height_at(pts[i].x, pts[i].y), 0.6)


# ───────────── junctions ─────────────
## Where two roads cross or one ends on another at the same height: [{at, y, r}]
func _junctions(roads: Array) -> Array:
	var out: Array = []
	for a in roads.size():
		for b in range(a + 1, roads.size()):
			var ra: Dictionary = roads[a]
			var rb: Dictionary = roads[b]
			if not (ra["box"] as Rect2).intersects(rb["box"]):
				continue
			var r: float = maxf(ra["v"]["w"], rb["v"]["w"]) * 0.62
			var pa: PackedVector2Array = ra["pts"]
			var pb: PackedVector2Array = rb["pts"]
			var found: Array = []
			for i in pa.size() - 1:
				for j in pb.size() - 1:
					var hit = Geometry2D.segment_intersects_segment(pa[i], pa[i + 1], pb[j], pb[j + 1])
					if hit != null:
						found.append([hit, i, j])
			for end in [[pa, 0, pb, false], [pa, pa.size() - 1, pb, false], [pb, 0, pa, true], [pb, pb.size() - 1, pa, true]]:
				var p: Vector2 = end[0][end[1]]
				var other: PackedVector2Array = end[2]
				for j in other.size() - 1:
					if Geometry2D.get_closest_point_to_segment(p, other[j], other[j + 1]).distance_to(p) < r:
						found.append([p, j if end[3] else end[1], end[1] if end[3] else j])
						break
			for f in found:
				var ya := height_of(ra["v"], pa, mini(f[1], pa.size() - 1))
				var yb := height_of(rb["v"], pb, mini(f[2], pb.size() - 1))
				if absf(ya - yb) > 1.5 or out.any(func(o): return (o["at"] as Vector2).distance_to(f[0]) < r):
					continue
				out.append({"at": f[0], "y": maxf(ya, yb), "r": r})
	return out


# ───────────── build ─────────────
## Makes the scene match the project. force = build all again (the ground changed).
func sync(force := false) -> void:
	var roads: Array = []
	for e in Project.peek(AREA, CAT):
		var v: Dictionary = e["v"]
		var pts := path(v)
		if pts.size() < 2:
			continue
		var box := Rect2(pts[0], Vector2.ZERO)
		for p in pts:
			box = box.expand(p)
		roads.append({"id": int(e["id"]), "v": v, "pts": pts, "box": box.grow(float(v["w"]))})
	var joins := _junctions(roads)
	var seen := {}
	var cells := {}
	var mask := {}
	for r in roads:
		var id: int = r["id"]
		seen[id] = true
		var mine := joins.filter(func(j): return (r["box"] as Rect2).grow(float(j["r"])).has_point(j["at"]))
		var sig := str(r["v"], mine)
		_cells(r, cells, mask)
		if not force and _live.has(id) and _live[id]["sig"] == sig:
			continue
		if _live.has(id):
			(_live[id]["node"] as Node).queue_free()
		var node := _build(r["v"], r["pts"], mine)
		add_child(node)
		_live[id] = {"node": node, "sig": sig}
	for id in _live.keys():
		if not seen.has(id):
			(_live[id]["node"] as Node).queue_free()
			_live.erase(id)
	DistrictMask.roads = mask   # a new dictionary: the vegetation threads read it
	_t.set_open_cells(cells)


## Vegetation mask (4 m cells) and the far-collision cells a tunnel passes through.
func _cells(r: Dictionary, cells: Dictionary, mask: Dictionary) -> void:
	var v: Dictionary = r["v"]
	var half: float = float(v["w"]) * 0.5 + float(v["walk"]) + 2.0
	var pts: PackedVector2Array = r["pts"]
	for i in pts.size():
		if v["mode"] == "tunnel":
			var c: Vector2i = _t.coarse_cell(pts[i])
			for dy in [-1, 0, 1]:
				for dx in [-1, 0, 1]:
					cells[c + Vector2i(dx, dy)] = true
			continue
		for x in range(floori((pts[i].x - half) / 4.0), floori((pts[i].x + half) / 4.0) + 1):
			for z in range(floori((pts[i].y - half) / 4.0), floori((pts[i].y + half) / 4.0) + 1):
				mask[Vector2i(x, z)] = true


func _quad(st: SurfaceTool, faces: PackedVector3Array, a: Vector3, b: Vector3, c: Vector3, d: Vector3, col: Color, solid := true) -> void:
	var n := (c - a).cross(b - a).normalized()
	if n.y < -0.01:
		n = -n
	for p in [a, b, c, b, d, c]:
		st.set_color(col)
		st.set_normal(n)
		st.add_vertex(p)
	if solid:
		faces.append_array([a, b, c, b, d, c])


func _build(v: Dictionary, pts: PackedVector2Array, joins: Array) -> Node3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var faces := PackedVector3Array()
	var asphalt := Color(0.05, 0.053, 0.06)
	var white := Color(0.75, 0.75, 0.72)
	var yellow := Color(0.75, 0.55, 0.06)
	var paving := Color(0.42, 0.41, 0.39)
	var concrete := Color(0.32, 0.32, 0.31)
	var w: float = v["w"]
	var half := w * 0.5
	var walk: float = v["walk"]
	var mode: String = v["mode"]
	var n := pts.size()
	var side := PackedVector2Array()
	for i in n:
		side.append((pts[mini(i + 1, n - 1)] - pts[maxi(i - 1, 0)]).normalized().orthogonal())
	# a point of the road surface: dense point i, "off" metres to the side
	var at := func(i: int, off: float, lift: float) -> Vector3:
		var p: Vector2 = pts[i] + side[i] * off
		var y := height_of(v, pts, i)
		if mode == "follow":
			y = maxf(_t.height_at(p.x, p.y), 0.6)
		return Vector3(p.x, y + 0.2 + lift, p.y)
	var run := 0.0
	var lanes := maxi(1, int(v["lanes"]))
	for i in n - 1:
		var mid := (pts[i] + pts[i + 1]) * 0.5
		var in_join := joins.any(func(j): return (j["at"] as Vector2).distance_to(mid) < float(j["r"]) + 1.0)
		var cut := 4   # lateral pieces so that the road hugs the ground
		for k in cut:
			var a := -half + w * k / cut
			var b := -half + w * (k + 1) / cut
			_quad(st, faces, at.call(i, a, 0.0), at.call(i, b, 0.0), at.call(i + 1, a, 0.0), at.call(i + 1, b, 0.0), asphalt)
		if v["lines"] and not in_join:
			var marks: Array = [[-half + 0.3, white], [half - 0.3, white]]
			if lanes >= 4:
				marks.append_array([[-0.2, yellow], [0.2, yellow]])
			elif lanes >= 2:
				marks.append([0.0, yellow])
			if fmod(run, 9.0) < 3.0:
				for l in range(1, lanes):
					var off := -half + w * l / lanes
					if absf(off) > 0.5:
						marks.append([off, white])
			for m in marks:
				_quad(st, faces, at.call(i, m[0] - 0.08, 0.02), at.call(i, m[0] + 0.08, 0.02), at.call(i + 1, m[0] - 0.08, 0.02),
						at.call(i + 1, m[0] + 0.08, 0.02), m[1], false)
		for s in [-1.0, 1.0]:
			if walk > 0.05 and not in_join and mode != "tunnel":
				var a: float = s * half
				var b: float = s * (half + walk)
				_quad(st, faces, at.call(i, a, 0.14), at.call(i, b, 0.14), at.call(i + 1, a, 0.14), at.call(i + 1, b, 0.14), paving)
				for edge in [a, b]:
					_quad(st, faces, at.call(i, edge, -0.3), at.call(i, edge, 0.14), at.call(i + 1, edge, -0.3), at.call(i + 1, edge, 0.14), concrete)
			var rim: float = s * (half + (walk if mode != "tunnel" else 0.4))
			if mode == "bridge" and height_of(v, pts, i) - _t.height_at(pts[i].x, pts[i].y) > 1.5:
				_quad(st, faces, at.call(i, rim, -0.8), at.call(i, rim, 1.1), at.call(i + 1, rim, -0.8), at.call(i + 1, rim, 1.1), concrete)
			if mode == "tunnel" and _t.height_at(pts[i].x, pts[i].y) > height_of(v, pts, i) + 1.0:
				_quad(st, faces, at.call(i, rim, -0.3), at.call(i, rim, CLEAR), at.call(i + 1, rim, -0.3), at.call(i + 1, rim, CLEAR), concrete)
		if mode == "tunnel" and _t.height_at(pts[i].x, pts[i].y) > height_of(v, pts, i) + 1.0:
			var r := half + 0.4
			_quad(st, faces, at.call(i, -r, CLEAR), at.call(i, r, CLEAR), at.call(i + 1, -r, CLEAR), at.call(i + 1, r, CLEAR), concrete)
		if mode == "bridge":
			var top := height_of(v, pts, i)
			var ground: float = _t.height_at(pts[i].x, pts[i].y)
			if top - ground > 0.8:   # underside of the deck, then a pillar every 30 m
				_quad(st, faces, at.call(i, -half, -0.8), at.call(i, half, -0.8), at.call(i + 1, -half, -0.8), at.call(i + 1, half, -0.8), concrete)
			if i % 10 == 5 and top - ground > 2.0:
				var c := [at.call(i, -1.0, -0.8), at.call(i, 1.0, -0.8), at.call(i + 1, 1.0, -0.8), at.call(i + 1, -1.0, -0.8)]
				for k in 4:
					var p: Vector3 = c[k]
					var q: Vector3 = c[(k + 1) % 4]
					_quad(st, faces, Vector3(p.x, ground - 3.0, p.z), p, Vector3(q.x, ground - 3.0, q.z), q, concrete)
		if v["cross"] and (i == 1 or i == n - 3) and not in_join:
			var off := -half + 0.7
			while off < half - 0.7:
				_quad(st, faces, at.call(i, off, 0.025), at.call(i, off + 0.5, 0.025), at.call(i + 1, off, 0.025), at.call(i + 1, off + 0.5, 0.025), white, false)
				off += 1.1
		run += pts[i].distance_to(pts[i + 1])
	for j in joins:   # the junction surface covers both roads
		var c: Vector2 = j["at"]
		var ring := func(k: int) -> Vector3:
			var p: Vector2 = c + Vector2.from_angle(TAU * k / 24.0) * float(j["r"])
			var y: float = maxf(_t.height_at(p.x, p.y), 0.6) if mode == "follow" else float(j["y"])
			return Vector3(p.x, y + 0.215, p.y)
		var middle := Vector3(c.x, float(j["y"]) + 0.215, c.y)
		for k in 24:
			_quad(st, faces, middle, ring.call(k), middle, ring.call(k + 1), asphalt)
	var node := Node3D.new()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = _mat
	node.add_child(mi)
	var body := StaticBody3D.new()
	body.set_meta("surface", "asphalt")
	var shape := ConcavePolygonShape3D.new()
	shape.backface_collision = true
	shape.set_faces(faces)
	var cs := CollisionShape3D.new()
	cs.shape = shape
	body.add_child(cs)
	node.add_child(body)
	if v["lights"]:
		for end in [[1, 1.0], [n - 2, -1.0]]:
			var i: int = end[0]
			var signal_node := Library.instantiate("city:signal_arm")
			if signal_node != null:
				node.add_child(signal_node)
				signal_node.position = at.call(i, end[1] * (half + 0.6), 0.0)
				var dir := side[i].orthogonal() * float(end[1])
				signal_node.rotation.y = atan2(dir.x, dir.y)
	return node


## Physics bodies of the roads (the editor's ground rays go through them).
func bodies() -> Array[RID]:
	var out: Array[RID] = []
	for e in _live.values():
		for b in (e["node"] as Node).find_children("*", "CollisionObject3D", true, false):
			out.append((b as CollisionObject3D).get_rid())
	return out
