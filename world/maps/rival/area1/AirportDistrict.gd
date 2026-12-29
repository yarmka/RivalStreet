@tool
extends Node3D
## Area 1 of the reference map: the airport. Layout = plan.json (traced from the reference, see tools/area1_bake.py).
## The terrain under it is flat (plan "y"), so every ground layer is a thin mesh a few cm above it.
const PLAN := "res://world/maps/rival/area1/plan.json"
const GROUND := preload("res://world/maps/rival/area1/ground.gdshader")
const FACADE := "res://world/maps/rival/area1/facade.gdshader"   # loaded after the night global exists
const CityProject = preload("res://world/editor/CityProject.gd")
const CityGlobals = preload("res://world/city2/CityGlobals.gd")
const CHUNK := 700.0
const KIT_PATH := "res://assets/airport/airport.glb"
const PLANE_PATH := "res://assets/airplane/Boeing747.glb"
const LAMP_PATH := "res://assets/city2/props/street_light_prop.glb"
const RURAL_PATH := "res://assets/city2/new/rural_buildings.glb"
const CARS := ["sedan", "suv", "hatchback", "pickup", "minivan", "compact"]

var P: Dictionary
var Y := 18.0
var _rng := RandomNumberGenerator.new()
var seg_m := 1.0e9   # longest ground quad: small where the ground is not flat
var _ground := {}     # chunk -> SurfaceTool
var _walls := {}      # chunk -> SurfaceTool
var _solids := {}     # chunk -> StaticBody3D

signal district_built
var spread := false   # true: build over several frames (the loading screen stays alive)
var is_built := false
var _slice := 0


## Gives the engine a frame when this one has been busy long enough (Android kills a frozen app).
func _breath() -> void:
	if spread and Time.get_ticks_msec() - _slice > 30:
		await get_tree().process_frame
		_slice = Time.get_ticks_msec()


## The collision bodies enter the tree complete: adding shapes one by one to a live body gets slower with every shape.
func _finish() -> void:
	for body: Node in _solids.values():
		if body.get_parent() == null:
			add_child(body)
	is_built = true
	district_built.emit()

static func spawn_point() -> Vector3:
	var d: Dictionary = CityProject.plan(PLAN)
	return Vector3(d["spawn"][0], d["y"], d["spawn"][1])


func _ready() -> void:
	P = CityProject.plan(PLAN)
	Y = P["y"]
	_rng.seed = 101
	_slice = Time.get_ticks_msec()
	_build_ground()
	await _breath()
	_build_buildings()
	await _breath()
	_commit(_ground, _ground_mat(), false)
	_commit(_walls, _facade_mat(), true)
	await _breath()
	_place_kit()
	await _breath()
	_place_rural()
	await _breath()
	_place_planes()
	await _breath()
	_place_props()
	_finish()


## Height of the ground under a point (the airport is flat; the city overrides this).
func _gy(_x: float, _z: float) -> float:
	return Y


func _v(a: Array) -> Vector2:
	return Vector2(a[0], a[1])


func _st(set_: Dictionary, p: Vector2) -> SurfaceTool:
	var k := Vector2i(floori(p.x / CHUNK), floori(p.y / CHUNK))
	if not set_.has(k):
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		set_[k] = st
	return set_[k]


# ───────────── ground ─────────────
## kind (UV.x): 0 grass, 1 concrete, 2 asphalt, 3 paint
func _tri(a: Vector2, b: Vector2, c: Vector2, lift: float, col: Color, kind: float) -> void:
	var st := _st(_ground, (a + b + c) / 3.0)
	if (b - a).cross(c - a) < 0.0:   # Godot front faces are clockwise seen from above
		var t := b
		b = c
		c = t
	for p in [a, b, c]:
		st.set_color(col)
		st.set_uv(Vector2(kind, 0.0))
		st.set_normal(Vector3.UP)
		st.add_vertex(Vector3(p.x, _gy(p.x, p.y) + lift, p.y))


func _quad(a: Vector2, b: Vector2, c: Vector2, d: Vector2, lift: float, col: Color, kind: float) -> void:
	var n := clampi(int(ceil(maxf(a.distance_to(b), d.distance_to(c)) / seg_m)), 1, 400)
	var m := clampi(int(ceil(maxf(a.distance_to(d), b.distance_to(c)) / seg_m)), 1, 40)
	for i in n:
		for j in m:
			var p0 := a.lerp(b, float(i) / n).lerp(d.lerp(c, float(i) / n), float(j) / m)
			var p1 := a.lerp(b, float(i + 1) / n).lerp(d.lerp(c, float(i + 1) / n), float(j) / m)
			var p2 := a.lerp(b, float(i + 1) / n).lerp(d.lerp(c, float(i + 1) / n), float(j + 1) / m)
			var p3 := a.lerp(b, float(i) / n).lerp(d.lerp(c, float(i) / n), float(j + 1) / m)
			_tri(p0, p1, p2, lift, col, kind)
			_tri(p0, p2, p3, lift, col, kind)


func _polygon(pts: Array, lift: float, col: Color, kind: float) -> void:
	var v := PackedVector2Array()
	for p in pts:
		v.append(_v(p))
	var idx := Geometry2D.triangulate_polygon(v)
	for i in range(0, idx.size(), 3):
		_tri_fine(v[idx[i]], v[idx[i + 1]], v[idx[i + 2]], lift, col, kind)


## A triangle of any size laid on the ground: split until no edge is longer than seg_m (flat ground: never split).
func _tri_fine(a: Vector2, b: Vector2, c: Vector2, lift: float, col: Color, kind: float) -> void:
	var ab := a.distance_to(b)
	var bc := b.distance_to(c)
	var ca := c.distance_to(a)
	var longest := maxf(ab, maxf(bc, ca))
	if longest <= seg_m * 1.5:
		_tri(a, b, c, lift, col, kind)
	elif longest == ab:
		_tri_fine(a, (a + b) * 0.5, c, lift, col, kind)
		_tri_fine((a + b) * 0.5, b, c, lift, col, kind)
	elif longest == bc:
		_tri_fine(a, b, (b + c) * 0.5, lift, col, kind)
		_tri_fine(a, (b + c) * 0.5, c, lift, col, kind)
	else:
		_tri_fine(a, b, (c + a) * 0.5, lift, col, kind)
		_tri_fine((c + a) * 0.5, b, c, lift, col, kind)


func _bar(a: Vector2, b: Vector2, w: float, lift: float, col: Color, kind: float) -> void:
	var n := (b - a).normalized().orthogonal() * w * 0.5
	_quad(a + n, b + n, b - n, a - n, lift, col, kind)


func _disc(c: Vector2, r: float, lift: float, col: Color, kind: float) -> void:
	for i in 12:
		_tri(c, c + Vector2.from_angle(TAU * i / 12.0) * r, c + Vector2.from_angle(TAU * (i + 1) / 12.0) * r, lift, col, kind)


func _line(pts: Array, w: float, lift: float, col: Color, kind: float) -> void:
	for i in pts.size() - 1:
		var a := _v(pts[i])
		var b := _v(pts[i + 1])
		var n := maxi(1, int(a.distance_to(b) / 200.0))   # short pieces keep the chunks small
		for k in n:
			_bar(a.lerp(b, float(k) / n), a.lerp(b, float(k + 1) / n), w, lift, col, kind)
		if i > 0:
			_disc(a, w * 0.5, lift, col, kind)


## True when p lies on a street / taxiway / runway that runs in another direction (a junction): no paint there.
func _crosses(p: Vector2, dir: Vector2) -> bool:
	var lines := []
	for r in P["roads"] + P["taxi"]:
		lines.append([r[1], r[0]])
	for r in P["runways"]:
		lines.append([[r[0], r[1]], r[2]])
	for l in lines:
		var pts: Array = l[0]
		for i in pts.size() - 1:
			var a := _v(pts[i])
			var b := _v(pts[i + 1])
			if absf((b - a).normalized().dot(dir)) < 0.8 and Geometry2D.get_closest_point_to_segment(p, a, b).distance_to(p) < float(l[1]) * 0.5 + 1.0:
				return true
	return false


func _dashes(pts: Array, dash: float, gap: float, w: float, lift: float, col: Color) -> void:
	for i in pts.size() - 1:
		var a := _v(pts[i])
		var b := _v(pts[i + 1])
		var l := a.distance_to(b)
		var d := (b - a) / maxf(l, 0.01)
		var s := 0.0
		while s < l:
			if not _crosses(a + d * (s + dash * 0.5), d):
				_bar(a + d * s, a + d * minf(s + dash, l), w, lift, col, 3.0)
			s += dash + gap


func _offset(pts: Array, off: float) -> Array:
	var out := []
	for i in pts.size():
		var d := (_v(pts[mini(i + 1, pts.size() - 1)]) - _v(pts[maxi(i - 1, 0)])).normalized()
		var p := _v(pts[i]) + d.orthogonal() * off
		out.append([p.x, p.y])
	return out


func _build_ground() -> void:
	var grass := Color(0.9, 0.9, 0.9)   # same look as the terrain grass around the district
	var concrete := Color(0.22, 0.22, 0.215)
	var asphalt := Color(0.055, 0.058, 0.065)
	var white := Color(0.75, 0.75, 0.72)
	var yellow := Color(0.75, 0.55, 0.06)
	# the lawn under everything, cut into cells so no triangle is kilometres long
	var poly := PackedVector2Array()
	for p in P["poly"]:
		poly.append(_v(p))
	var box := Rect2(poly[0], Vector2.ZERO)
	for p in poly:
		box = box.expand(p)
	for i in range(floori(box.position.x / CHUNK), floori(box.end.x / CHUNK) + 1):
		for j in range(floori(box.position.y / CHUNK), floori(box.end.y / CHUNK) + 1):
			var o := Vector2(i, j) * CHUNK
			var cell := PackedVector2Array([o, o + Vector2(CHUNK, 0), o + Vector2(CHUNK, CHUNK), o + Vector2(0, CHUNK)])
			for part in Geometry2D.intersect_polygons(cell, poly):
				var idx := Geometry2D.triangulate_polygon(part)
				for k in range(0, idx.size(), 3):
					_tri(part[idx[k]], part[idx[k + 1]], part[idx[k + 2]], 0.04, grass, 0.0)
	for t in P["taxi"]:
		var w: float = t[0]
		_line(t[1], w, 0.16, Color(0.3, 0.3, 0.29), 1.0)
		_dashes(t[1], 14.0, 0.0, 0.8, 0.19, yellow)
	for r in P["roads"]:
		var w: float = r[0]
		_line(r[1], w + 6.0, 0.12, Color(0.42, 0.41, 0.39), 1.0)   # pavement
		_line(r[1], w, 0.14, asphalt, 2.0)
		_dashes(r[1], 4.0, 6.0, 0.25, 0.215, white)
	for h in P["highway"]:
		var w: float = h[0]
		_line(h[1], w + 5.0, 0.22, Color(0.5, 0.42, 0.24), 1.0)
		_line(h[1], w, 0.25, asphalt, 2.0)
		_line(_offset(h[1], w * 0.5 - 1.0), 0.45, 0.28, yellow, 3.0)
		_line(_offset(h[1], -w * 0.5 + 1.0), 0.45, 0.28, yellow, 3.0)
		_line(h[1], 0.9, 0.28, yellow, 3.0)
		if w > 20.0:
			_dashes(_offset(h[1], w * 0.25), 8.0, 12.0, 0.4, 0.28, white)
			_dashes(_offset(h[1], -w * 0.25), 8.0, 12.0, 0.4, 0.28, white)
	var i := 0
	for r in P["runways"]:
		_runway(_v(r[0]), _v(r[1]), r[2], 0.32 + 0.04 * i, ["13", "31"] if i == 0 else ["22", "04"], asphalt, white)
		i += 1
	# dirt paths of the park / forest north of the airport: they follow the ground
	for path in P["paths"]:
		_draped(path, 9.0, Color(0.42, 0.34, 0.22))


func _draped(pts: Array, w: float, col: Color) -> void:
	var host := get_parent()
	if host == null or not host.has_method("height_at"):
		return
	for i in pts.size() - 1:
		var a := _v(pts[i])
		var b := _v(pts[i + 1])
		var n := maxi(1, int(a.distance_to(b) / 8.0))
		var side := (b - a).normalized().orthogonal() * w * 0.5
		for k in n:
			var p := a.lerp(b, float(k) / n)
			var q := a.lerp(b, float(k + 1) / n)
			if host.height_at(p.x, p.y) < 1.0:
				continue
			var st := _st(_ground, p)
			var quad := [p + side, p - side, q - side, q + side]
			for j in [0, 2, 1, 0, 3, 2]:
				var c: Vector2 = quad[j]
				st.set_color(col)
				st.set_uv(Vector2(1.0, 0.0))
				st.set_normal(Vector3.UP)
				st.add_vertex(Vector3(c.x, host.height_at(c.x, c.y) + 0.25, c.y))


## Painted numbers as strokes in a 1 x 1 box (x to the right, y away from the viewer).
const GLYPHS := {
	"0": [[0, 0, 0, 1, 1, 1, 1, 0, 0, 0]],
	"1": [[0.1, 0.75, 0.55, 1, 0.55, 0]],
	"2": [[0, 0.8, 0.25, 1, 0.75, 1, 1, 0.8, 1, 0.6, 0, 0, 1, 0]],
	"3": [[0, 1, 1, 1, 0.4, 0.6, 0.75, 0.55, 1, 0.38, 1, 0.16, 0.75, 0, 0, 0]],
	"4": [[0.75, 0, 0.75, 1, 0, 0.3, 1, 0.3]],
	"5": [[1, 1, 0, 1, 0, 0.55, 0.75, 0.55, 1, 0.38, 1, 0.17, 0.75, 0, 0, 0]],
	"6": [[0.85, 1, 0, 0.45, 0, 0, 1, 0, 1, 0.45, 0, 0.45]],
	"7": [[0, 1, 1, 1, 0.3, 0]],
	"8": [[0, 0, 0, 1, 1, 1, 1, 0, 0, 0], [0, 0.5, 1, 0.5]],
	"9": [[0.15, 0, 1, 0.55, 1, 1, 0, 1, 0, 0.55, 1, 0.55]],
}

## o = lower left corner, size = (width, height), stroke = line width in metres.
func _digit_at(ch: String, o: Vector2, up: Vector2, right: Vector2, size: Vector2, stroke: float, lift: float, col: Color) -> void:
	for g: Array in GLYPHS[ch]:
		var pts: Array = []
		for i in range(0, g.size(), 2):
			var p: Vector2 = o + right * float(g[i]) * size.x + up * float(g[i + 1]) * size.y
			pts.append([p.x, p.y])
		_line(pts, stroke, lift, col, 3.0)


func _runway(a: Vector2, b: Vector2, w: float, lift: float, names: Array, asphalt: Color, white: Color) -> void:
	var l := a.distance_to(b)
	var d := (b - a) / l
	var s := d.orthogonal()
	_line([[a.x, a.y], [b.x, b.y]], w + 16.0, lift - 0.02, Color(0.27, 0.27, 0.26), 1.0)   # shoulders
	_line([[a.x, a.y], [b.x, b.y]], w, lift, asphalt, 2.0)
	var m := lift + 0.02
	for k in [-1.0, 1.0]:
		_line([[a.x + s.x * k * (w * 0.5 - 2.0), a.y + s.y * k * (w * 0.5 - 2.0)], [b.x + s.x * k * (w * 0.5 - 2.0), b.y + s.y * k * (w * 0.5 - 2.0)]], 1.2, m, white, 3.0)
	_dashes([[a.x + d.x * 180.0, a.y + d.y * 180.0], [b.x - d.x * 180.0, b.y - d.y * 180.0]], 36.0, 26.0, 1.4, m, white)
	for end in 2:
		var o := a if end == 0 else b
		var f := d if end == 0 else -d
		var r := -f.orthogonal()   # the pilot's right hand side
		for k in range(-6, 7):
			if k != 0:
				_bar(o + f * 12.0 + r * k * (w / 14.0), o + f * 52.0 + r * k * (w / 14.0), w / 30.0, m, white, 3.0)
		var num: String = names[end]
		_digit_at(num[0], o + f * 68.0 - r * 14.0, f, r, Vector2(11.0, 30.0), 3.6, m, white)
		_digit_at(num[1], o + f * 68.0 + r * 3.0, f, r, Vector2(11.0, 30.0), 3.6, m, white)
		for dist in [220.0, 340.0]:
			for k in [-1.0, 1.0]:
				_bar(o + f * dist + r * k * w * 0.2, o + f * (dist + 50.0) + r * k * w * 0.2, 8.0 if dist < 300.0 else 3.0, m, white, 3.0)


# ───────────── buildings ─────────────
const WALL := {"term": Color(0.62, 0.66, 0.7), "office": Color(0.68, 0.66, 0.61), "hall": Color(0.55, 0.57, 0.6), "ring": Color(0.7, 0.69, 0.66), "shed": Color(0.6, 0.6, 0.58)}
const ROOF := {"w": Color(0.82, 0.82, 0.8), "g": Color(0.52, 0.53, 0.54), "d": Color(0.3, 0.31, 0.33)}
## facade style (UV2.x): 0 roof, 1 ribbon glass, 2 punched windows, 3 metal cladding, 4 plain
const STYLE := {"term": 1.0, "office": 2.0, "hall": 3.0, "ring": 2.0, "shed": 3.0}

func _face(st: SurfaceTool, p: Array, n: Vector3, col: Color, style: float, uv: Array) -> void:
	for i in [0, 1, 2, 0, 2, 3]:
		st.set_color(col)
		st.set_normal(n)
		st.set_uv(uv[i])
		st.set_uv2(Vector2(style, 0.0))
		st.add_vertex(p[i])


## A box standing at y0. ax / az = its two ground axes (unit vectors).
func _box(c: Vector2, ax: Vector2, az: Vector2, lu: float, lv: float, y0: float, h: float, wall: Color, roof: Color, style: float, roof_style := 0.0) -> void:
	var st := _st(_walls, c)
	var k := [c - ax * lu * 0.5 - az * lv * 0.5, c + ax * lu * 0.5 - az * lv * 0.5, c + ax * lu * 0.5 + az * lv * 0.5, c - ax * lu * 0.5 + az * lv * 0.5]
	for i in 4:
		var a: Vector2 = k[i]
		var b: Vector2 = k[(i + 1) % 4]
		var out := ((a + b) * 0.5 - c).normalized()
		if (b - a).orthogonal().dot(out) > 0.0:
			var t := a
			a = b
			b = t
		var l := a.distance_to(b)
		_face(st, [Vector3(a.x, y0 + h, a.y), Vector3(b.x, y0 + h, b.y), Vector3(b.x, y0, b.y), Vector3(a.x, y0, a.y)],
			Vector3(out.x, 0, out.y), wall, style, [Vector2(0, h), Vector2(l, h), Vector2(l, 0), Vector2(0, 0)])
	var top := []
	for i in 4:
		top.append(Vector3(k[i].x, y0 + h, k[i].y))
	if (k[1] - k[0]).cross(k[2] - k[0]) < 0.0:
		top.reverse()
	_face(st, top, Vector3.UP, roof, roof_style, [Vector2.ZERO, Vector2(lu, 0), Vector2(lu, lv), Vector2(0, lv)])


func _solid(c: Vector2, ang: float, size: Vector3, y0: float) -> void:
	if Engine.is_editor_hint():
		return
	var k := Vector2i(floori(c.x / CHUNK), floori(c.y / CHUNK))
	if not _solids.has(k):
		var body := StaticBody3D.new()
		body.set_meta("surface", "concrete")
		_solids[k] = body
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	cs.shape = shape
	cs.position = Vector3(c.x, y0 + size.y * 0.5, c.y)
	cs.rotation.y = -ang
	(_solids[k] as StaticBody3D).add_child(cs)


## One building block with parapet and roof machines.
func _block(c: Vector2, ang: float, lu: float, lv: float, h: float, kind: String, roof: Color) -> void:
	var ax := Vector2.from_angle(ang)
	var az := ax.orthogonal()
	var wall: Color = WALL[kind] * _rng.randf_range(0.9, 1.06)
	wall.a = 1.0
	_box(c, ax, az, lu, lv, Y, h, wall, roof, STYLE[kind])
	_solid(c, ang, Vector3(lu, h, lv), Y)
	var trim := Color(0.72, 0.72, 0.7)
	for s in [-1.0, 1.0]:
		_box(c + az * s * (lv * 0.5 - 0.4), ax, az, lu, 0.8, Y + h, 1.1, trim, trim, 4.0)
		_box(c + ax * s * (lu * 0.5 - 0.4), ax, az, 0.8, lv - 1.6, Y + h, 1.1, trim, trim, 4.0)
	if kind == "shed" or kind == "hall":   # skylight ridges
		var n := int(lu / 24.0)
		for i in n:
			_box(c + ax * (-lu * 0.5 + (i + 0.5) * lu / n), ax, az, 6.0, lv * 0.8, Y + h, 1.6, trim * 0.9, trim * 0.75, 4.0)
	else:
		for i in int(lu * lv / 900.0):
			var p := c + ax * _rng.randf_range(-0.38, 0.38) * lu + az * _rng.randf_range(-0.38, 0.38) * lv
			_box(p, ax, az, _rng.randf_range(4, 11), _rng.randf_range(3, 8), Y + h, _rng.randf_range(1.2, 3.2), Color(0.45, 0.46, 0.47), Color(0.55, 0.56, 0.57), 4.0)


func _build_buildings() -> void:
	for e in P["buildings"]:
		_city_building(e)
	for e in P.get("lots", []):
		_lot(e)


func _commit(set_: Dictionary, mat: Material, shadows: bool) -> void:
	for k in set_:
		var mi := MeshInstance3D.new()
		mi.mesh = (set_[k] as SurfaceTool).commit()
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
	set_.clear()


func _ground_mat() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = GROUND
	m.set_shader_parameter("albedo_arr", load("res://assets/terrain/terrain_albedo.jpg"))
	return m


func _facade_mat() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	CityGlobals.ensure()
	m.shader = load(FACADE)
	return m


# ───────────── varied city buildings ─────────────
const TONES := [Color(0.82, 0.82, 0.8), Color(0.86, 0.84, 0.79), Color(0.74, 0.75, 0.76), Color(0.76, 0.68, 0.54), Color(0.88, 0.87, 0.84),
	Color(0.66, 0.69, 0.72), Color(0.79, 0.69, 0.57), Color(0.8, 0.8, 0.77), Color(0.84, 0.77, 0.63), Color(0.6, 0.62, 0.66)]
const BRICK := [Color(0.52, 0.24, 0.16), Color(0.6, 0.34, 0.22), Color(0.66, 0.5, 0.36), Color(0.56, 0.22, 0.15)]
const GLASS := [Color(0.42, 0.56, 0.68), Color(0.5, 0.62, 0.64), Color(0.55, 0.6, 0.66), Color(0.66, 0.7, 0.74), Color(0.48, 0.62, 0.74), Color(0.66, 0.6, 0.5)]
const TILES := [Color(0.35, 0.12, 0.08), Color(0.18, 0.2, 0.24), Color(0.28, 0.17, 0.1), Color(0.12, 0.22, 0.18), Color(0.4, 0.38, 0.34)]

## One plain wing with its parapet and roof machines.
func _wing(c: Vector2, ax: Vector2, lu: float, lv: float, y0: float, h: float, wall: Color, roof: Color, style: float) -> void:
	var az := ax.orthogonal()
	var trim := Color(0.7, 0.7, 0.68)
	_box(c, ax, az, lu, lv, y0, h, wall, roof, style)
	var top := y0 + h
	if _rng.randf() < 0.75:
		for s in [-1.0, 1.0]:
			_box(c + az * s * (lv * 0.5 - 0.25), ax, az, lu, 0.5, top, _rng.randf_range(0.6, 1.2), wall * 1.15, trim, 4.0)
			_box(c + ax * s * (lu * 0.5 - 0.25), ax, az, 0.5, lv - 1.0, top, 0.9, wall * 1.15, trim, 4.0)
	for i in _rng.randi_range(0, 3):
		var p := c + ax * _rng.randf_range(-0.3, 0.3) * lu + az * _rng.randf_range(-0.3, 0.3) * lv
		_box(p, ax, az, _rng.randf_range(2.0, 7.0), _rng.randf_range(2.0, 5.0), top, _rng.randf_range(0.8, 3.0), Color(0.45, 0.46, 0.47), Color(0.55, 0.56, 0.57), 4.0)


func _gable(c: Vector2, ax: Vector2, lu: float, lv: float, y: float, rise: float, tile: Color, wall: Color) -> void:
	var az := ax.orthogonal()
	var st := _st(_walls, c)
	var p := func(u: float, v: float, h: float) -> Vector3:
		var q := c + ax * u * lu * 0.5 + az * v * lv * 0.5
		return Vector3(q.x, y + h, q.y)
	var uvq := [Vector2.ZERO, Vector2(lu, 0), Vector2(lu, lv), Vector2(0, lv)]
	for s in [-1.0, 1.0]:
		var quad := [p.call(-1.05, s * 1.1, -0.15), p.call(1.05, s * 1.1, -0.15), p.call(1.05, 0.0, rise), p.call(-1.05, 0.0, rise)]
		var out := Vector3(az.x * s, 0.8, az.y * s).normalized()
		for order in [quad, [quad[3], quad[2], quad[1], quad[0]]]:
			_face(st, order, out, tile, 4.0, uvq)
		var end := [p.call(s, -1.0, 0.0), p.call(s, 1.0, 0.0), p.call(s, 0.0, rise), p.call(s, 0.0, rise)]
		var n := Vector3(ax.x * s, 0, ax.y * s)
		for order in [end, [end[1], end[0], end[3], end[2]]]:
			_face(st, order, n, wall, 4.0, uvq)


## entry: x, z, length, width, height, kind, roof, angle(deg)[, shape, seed]
func _city_building(e: Array) -> void:
	# every building keeps its own colours and roof things, whatever is added or removed around it
	var keep := _rng.state
	_rng.seed = hash([int(e[9]) if e.size() > 9 else 0, String(e[5]), int(e[0]) if e.size() <= 9 else 0])
	_shape_building(e)
	_rng.state = keep


func _pyramid(c: Vector2, ax: Vector2, lu: float, lv: float, y: float, rise: float, tile: Color) -> void:
	var az := ax.orthogonal()
	var st := _st(_walls, c)
	var top := Vector3(c.x, y + rise, c.y)
	var k: Array = []
	for q in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
		var p: Vector2 = c + ax * q.x * lu * 0.52 + az * q.y * lv * 0.52
		k.append(Vector3(p.x, y, p.y))
	var uv := [Vector2.ZERO, Vector2(lu, 0), Vector2(lu, lv), Vector2(0, lv)]
	for i in 4:
		var a: Vector3 = k[i]
		var b: Vector3 = k[(i + 1) % 4]
		var n := (b - a).cross(top - a).normalized()
		if n.y < 0.0:
			n = -n
		_face(st, [a, b, top, top], n, tile, 4.0, uv)
		_face(st, [b, a, top, top], n, tile, 4.0, uv)


func _shape_building(e: Array) -> void:
	var c := Vector2(e[0], e[1])
	var lu: float = e[2]
	var lv: float = e[3]
	var h: float = e[4]
	var kind: String = e[5]
	var roof: Color = ROOF[e[6]] * _rng.randf_range(0.85, 1.1)
	roof.a = 1.0
	var ang := deg_to_rad(e[7])
	var shape: String = e[8] if e.size() > 8 else "box"
	var ax := Vector2.from_angle(ang)
	var az := ax.orthogonal()
	var wall: Color = TONES[_rng.randi() % TONES.size()] * _rng.randf_range(0.86, 1.1)
	var style := 2.0
	match kind:
		"brick", "house":
			wall = BRICK[_rng.randi() % BRICK.size()] if _rng.randf() < 0.6 else wall
		"flat":
			style = 6.0
		"office", "term":
			style = 1.0
		"shed", "hall":
			style = 3.0
		"tower":
			wall = GLASS[_rng.randi() % GLASS.size()]
			style = 5.0
	var opt: Dictionary = e[10] if e.size() > 10 else {}
	if int(opt.get("style", 0)) > 0:
		style = float(opt["style"])
	if String(opt.get("wall", "")) != "":
		wall = Color.from_string(opt["wall"], wall)
	wall.a = 1.0
	match shape:
		"house":
			_box(c, ax, az, lu, lv, Y, h, wall, roof, style)
			_gable(c, ax, lu, lv, Y + h, minf(lv, 12.0) * _rng.randf_range(0.22, 0.4), TILES[_rng.randi() % TILES.size()], wall)
			if _rng.randf() < 0.5:   # a lean-to at one side
				_box(c + ax * (lu * 0.5 + 1.8), ax, az, 3.6, lv * 0.6, Y, h * 0.5, wall * 0.9, roof, 4.0)
		"L":
			var t := _rng.randf_range(0.42, 0.56)
			var s := -1.0 if _rng.randf() < 0.5 else 1.0
			_wing(c + az * s * lv * (1.0 - t) * 0.5, ax, lu, lv * t, Y, h, wall, roof, style)
			_wing(c - az * s * lv * t * 0.5 - ax * s * lu * (1.0 - t) * 0.5, ax, lu * t, lv * (1.0 - t), Y, h * _rng.randf_range(0.6, 1.0), wall, roof, style)
		"U", "court":
			var t := minf(lu, lv) * _rng.randf_range(0.24, 0.32)
			_wing(c + az * (lv - t) * 0.5, ax, lu, t, Y, h, wall, roof, style)
			for s in [-1.0, 1.0]:
				_wing(c + ax * s * (lu - t) * 0.5 - az * t * 0.5, ax, t, lv - t, Y, h * _rng.randf_range(0.75, 1.0), wall, roof, style)
			if shape == "court":
				_wing(c - az * (lv - t) * 0.5, ax, lu - t * 2.0, t, Y, h * _rng.randf_range(0.5, 0.9), wall, roof, style)
		"step":
			var y := Y
			var su := lu
			var sv := lv
			var shift := Vector2.ZERO
			var parts := _rng.randi_range(2, 3)
			for i in parts:
				var ph: float = h * ([0.45, 0.35, 0.2][i] if parts == 3 else [0.6, 0.4][i])
				_wing(c + shift, ax, su, sv, y, ph, wall if i == 0 else wall * 1.08, roof, style)
				y += ph
				su *= _rng.randf_range(0.6, 0.82)
				sv *= _rng.randf_range(0.6, 0.82)
				shift += ax * _rng.randf_range(-0.1, 0.1) * su + az * _rng.randf_range(-0.1, 0.1) * sv
		"cyl":
			var r := minf(lu, lv) * 0.5
			for i in 4:   # four turned boxes read as a round shaft
				var a2 := ax.rotated(PI * i / 8.0)
				_box(c, a2, a2.orthogonal(), r * 1.85, r * 0.76, Y + i * 0.12, h - i * 0.1, wall, roof, style)
			_box(c, ax, az, r * 0.5, r * 0.5, Y + h, _rng.randf_range(3.0, 8.0), wall * 0.7, roof, 4.0)
		_:
			_wing(c, ax, lu, lv, Y, h, wall, roof, style)
	if kind == "tower":
		_box(c, ax, az, 0.8, 0.8, Y + h, _rng.randf_range(5.0, 18.0), Color(0.7, 0.7, 0.68), roof, 4.0)
	if kind == "shop" or kind == "tower" or (kind == "flat" and _rng.randf() < 0.5):
		if shape == "box" or shape == "step":
			_box(c, ax, az, lu + 0.5, lv + 0.5, Y, 4.2, wall * 0.8, Color(0.55, 0.55, 0.53), 7.0)
	match String(opt.get("top", "")):
		"gable":
			_gable(c, ax, lu, lv, Y + h, clampf(lv * 0.3, 2.0, 7.0), TILES[_rng.randi() % TILES.size()], wall)
		"pyramid":
			_pyramid(c, ax, lu, lv, Y + h, clampf(minf(lu, lv) * 0.4, 3.0, 20.0), TILES[_rng.randi() % TILES.size()])
	_solid(c, ang, Vector3(lu, h, lv), Y)


func _lot(e: Array) -> void:
	var c := Vector2(e[0], e[1])
	var lu: float = e[2]
	var lv: float = e[3]
	var ax := Vector2.from_angle(deg_to_rad(e[4]))
	var az := ax.orthogonal()
	var pad := func(col: Color, kind: float, lift: float) -> void:
		_quad(c - ax * lu * 0.5 - az * lv * 0.5, c + ax * lu * 0.5 - az * lv * 0.5, c + ax * lu * 0.5 + az * lv * 0.5, c - ax * lu * 0.5 + az * lv * 0.5, lift, col, kind)
	match e[5]:
		"parking":
			pad.call(Color(0.1, 0.1, 0.11), 2.0, 0.09)
			var x := -lu * 0.5 + 3.0
			while x < lu * 0.5 - 2.0:
				for s in [-1.0, 1.0]:
					_bar(c + ax * x + az * s * lv * 0.14, c + ax * x + az * s * lv * 0.42, 0.14, 0.21, Color(0.7, 0.7, 0.68), 3.0)
				x += 3.1
		"garden":
			pad.call(Color(0.9, 0.95, 0.85), 0.0, 0.09)
			_bar(c - ax * lu * 0.5, c + az * _rng.randf_range(-0.3, 0.3) * lv, 2.0, 0.13, Color(0.5, 0.45, 0.33), 1.0)
			_bar(c + az * _rng.randf_range(-0.3, 0.3) * lv, c + ax * lu * 0.5 + az * lv * 0.3, 2.0, 0.13, Color(0.5, 0.45, 0.33), 1.0)
		"court":
			pad.call(Color(0.35, 0.12, 0.08) if _rng.randf() < 0.5 else Color(0.07, 0.2, 0.13), 3.0, 0.09)
			for s in [-0.45, 0.0, 0.45]:
				_bar(c + ax * s * lu - az * lv * 0.45, c + ax * s * lu + az * lv * 0.45, 0.2, 0.21, Color(0.8, 0.8, 0.77), 3.0)
		"site":   # a building going up, with its crane
			pad.call(Color(0.27, 0.19, 0.1), 1.0, 0.09)
			var grey := Color(0.5, 0.49, 0.46)
			var floors := _rng.randi_range(2, 6)
			for f in floors:
				_box(c, ax, az, lu * 0.55, lv * 0.55, Y + 3.4 * (f + 1), 0.35, grey, grey, 4.0)
				for s in [-1.0, 1.0]:
					for t in [-1.0, 1.0]:
						_box(c + ax * s * lu * 0.25 + az * t * lv * 0.25, ax, az, 0.5, 0.5, Y + 3.4 * f, 3.4, grey, grey, 4.0)
			var yellow := Color(0.85, 0.55, 0.05)
			var mast := c + ax * lu * 0.38 + az * lv * 0.3
			var mh := 3.4 * floors + 14.0
			_box(mast, ax, az, 1.2, 1.2, Y, mh, yellow, yellow, 4.0)
			_box(mast - ax * lu * 0.25, ax, az, lu * 0.75, 0.8, Y + mh, 0.9, yellow, yellow, 4.0)
			_solid(c, ax.angle(), Vector3(lu * 0.55, 3.4 * floors, lv * 0.55), Y)


# ───────────── existing models ─────────────
## Every mesh of a scene as [mesh, transform in the scene].
func _parts(n: Node, t: Transform3D, out: Array) -> void:
	if n is Node3D:
		t = t * (n as Node3D).transform
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		out.append([(n as MeshInstance3D).mesh, t, n])
	for c in n.get_children():
		_parts(c, t, out)


func _load_parts(path: String) -> Array:
	if not ResourceLoader.exists(path):
		push_warning("AirportDistrict: missing " + path)
		return []
	var s: Node = (load(path) as PackedScene).instantiate()
	var out := []
	_parts(s, Transform3D.IDENTITY, out)
	for e in out:
		var mi: MeshInstance3D = e[2]
		e[2] = mi.material_override
	s.free()
	return out


## All meshes of a model that share a material become one surface (one draw call instead of hundreds).
func _merge(parts: Array) -> Array:
	var tools := {}
	for part in parts:
		var mesh: Mesh = part[0]
		for i in mesh.get_surface_count():
			var mat: Material = part[2] if part[2] != null else mesh.surface_get_material(i)
			var key := [mat, mesh.surface_get_format(i) & (Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_TANGENT | Mesh.ARRAY_FORMAT_TEX_UV | Mesh.ARRAY_FORMAT_COLOR | Mesh.ARRAY_FORMAT_TEX_UV2)]
			if not tools.has(key):
				var st := SurfaceTool.new()
				st.set_material(mat)
				tools[key] = st
			(tools[key] as SurfaceTool).append_from(mesh, i, part[1])
	var out := ArrayMesh.new()
	for key in tools:
		(tools[key] as SurfaceTool).commit(out)
	return [[out, Transform3D.IDENTITY, null]]


## The same model many times (one MultiMesh per mesh and per chunk). xfs place the model's origin.
func _scatter(parts: Array, xfs: Array, reach: float, cell := CHUNK, begin := 0.0) -> void:
	if parts.is_empty() or xfs.is_empty():
		return
	if parts.size() > 20:   # hundreds of tiny meshes; models with few meshes keep their own LODs
		parts = _merge(parts)
	var groups := {}
	for x: Transform3D in xfs:
		var k := Vector2i(floori(x.origin.x / cell), floori(x.origin.z / cell))
		if not groups.has(k):
			groups[k] = []
		groups[k].append(x)
	for k in groups:
		var origin := Vector3((k.x + 0.5) * cell, Y, (k.y + 0.5) * cell)
		for part in parts:
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = part[0]
			mm.instance_count = groups[k].size()
			for i in mm.instance_count:
				var x: Transform3D = groups[k][i] * (part[1] as Transform3D)
				x.origin -= origin
				mm.set_instance_transform(i, x)
			var mi := MultiMeshInstance3D.new()
			mi.multimesh = mm
			mi.material_override = part[2]
			mi.position = origin
			mi.visibility_range_end = reach
			mi.visibility_range_begin = begin
			if reach < 500.0:   # small street things: no shadow pass
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(mi)


## The project's own rural / industrial buildings, set out in rows inside the lots the bake tool marked.
const RURAL := ["Rural_WoodenBuilding_4", "Rural_QuonsetHut_1", "Rural_StoreSmall_2", "Rural_StoreSmall_4", "Rural_StoreSmall_6",
	"Rural_WoodenBuilding_1", "Rural_StoreSmall_8", "Rural_WoodenBuilding_3"]

func _place_rural() -> void:
	var all := _load_parts_named(RURAL_PATH)
	var kinds := {}
	for n in RURAL:
		var parts := []
		var box := AABB()
		for e in all:
			if String(e[3]).begins_with(n):
				var b: AABB = (e[1] as Transform3D) * (e[0] as Mesh).get_aabb()
				box = b if parts.is_empty() else box.merge(b)
				parts.append(e)
		if parts.is_empty():
			continue
		var centre := Vector3(box.get_center().x, box.position.y, box.get_center().z)
		var moved := []
		for e in parts:
			var x: Transform3D = e[1]
			x.origin -= centre
			moved.append([e[0], x, e[2]])
		kinds[n] = [moved, box.size, []]
	if kinds.is_empty():
		return
	var names := kinds.keys()
	for e in P["models"]:
		var c := Vector2(e[0], e[1])
		var ang := deg_to_rad(e[4])
		var ax := Vector2.from_angle(ang)
		var az := ax.orthogonal()
		var k: Array = kinds[names[int(e[5]) % names.size()]]
		var sz: Vector3 = k[1]
		var turn := 0.0 if sz.x >= sz.z else PI * 0.5   # long side along the lot
		var long_ := maxf(sz.x, sz.z)
		var short_ := minf(sz.x, sz.z)
		var sc := clampf(minf(float(e[2]) / long_, float(e[3]) / short_) * 0.9, 1.0, 1.9)
		var nu := maxi(1, int(float(e[2]) / (long_ * sc + 6.0)))
		var nv := maxi(1, int(float(e[3]) / (short_ * sc + 8.0)))
		for i in nu:
			for j in nv:
				var p := c + ax * ((i + 0.5) / nu - 0.5) * float(e[2]) + az * ((j + 0.5) / nv - 0.5) * float(e[3])
				k[2].append(Transform3D(Basis(Vector3.UP, turn - ang).scaled(Vector3(sc, sc, sc)), Vector3(p.x, Y + 0.1, p.y)))
				_solid(p, ang, Vector3(long_, sz.y, short_) * sc, Y)
	for n in kinds:
		_scatter(kinds[n][0], kinds[n][2], 2500.0)


## Like _load_parts, with the node name as a fourth value.
func _load_parts_named(path: String) -> Array:
	if not ResourceLoader.exists(path):
		return []
	var s: Node = (load(path) as PackedScene).instantiate()
	var out := []
	_parts(s, Transform3D.IDENTITY, out)
	for e in out:
		var mi: MeshInstance3D = e[2]
		e[2] = mi.material_override
		e.append(mi.name)
	s.free()
	return out


## airport.glb holds a whole little airport: it is cut into its pieces by position.
func _piece(all: Array, name_: String) -> Array:
	var rng_x: Array = {"terminal": [-150.0, 150.0], "tower": [185.0, 225.0], "hangars": [-410.0, -360.0], "tanks": [365.0, 395.0], "firestation": [280.0, 320.0]}[name_]
	var out := []
	var box := AABB()
	for part in all:
		var b: AABB = (part[1] as Transform3D) * (part[0] as Mesh).get_aabb()
		var c := b.get_center()
		if c.x < rng_x[0] or c.x > rng_x[1] or (name_ == "terminal" and c.z > 200.0):
			continue
		box = b if out.is_empty() else box.merge(b)
		out.append(part)
	if out.is_empty():
		return out
	var centre := Vector3(box.get_center().x, 0.0, box.get_center().z)
	var moved := []
	for part in out:
		var x: Transform3D = part[1]
		x.origin -= centre
		moved.append([part[0], x, part[2]])
	return moved


func _place_kit() -> void:
	var all := _load_parts(KIT_PATH)
	for e in P["kit"]:
		var parts := _piece(all, e[0])
		if parts.is_empty():
			continue
		var c := _v(e[1])
		var s: float = e[3]
		var yaw := -deg_to_rad(e[2])
		_scatter(parts, [Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3(s, s, s)), Vector3(c.x, Y + 0.2, c.y))], 9000.0)
		var box: AABB = (parts[0][1] as Transform3D) * (parts[0][0] as Mesh).get_aabb()
		for part in parts:
			box = box.merge((part[1] as Transform3D) * (part[0] as Mesh).get_aabb())
		if e[0] == "tower":
			_solid(c, 0.0, Vector3(13, 50, 13) * s, Y)
		elif e[0] != "terminal":
			_solid(c, deg_to_rad(e[2]), box.size * s, Y)
		else:
			_solid(c, deg_to_rad(e[2]), Vector3(260, 16, 60) * s, Y)


func _place_planes() -> void:
	var parts := _load_parts(PLANE_PATH)
	var xfs := []
	for e in P["planes"]:
		var c := _v(e[0])
		var a := deg_to_rad(e[1])
		# the model's nose points to +Z
		xfs.append(Transform3D(Basis(Vector3.UP, PI * 0.5 - a), Vector3(c.x, Y + 0.3, c.y)))
		_solid(c, a, Vector3(56, 8, 8), Y)
	_scatter(parts, xfs, 3500.0)


func _place_props() -> void:
	# street lamps along both sides of the streets
	var lamps := []
	for r in P["roads"]:
		var pts: Array = r[1]
		for side in [-1.0, 1.0]:
			for i in pts.size() - 1:
				var a := _v(pts[i])
				var b := _v(pts[i + 1])
				var d := (b - a).normalized()
				var s: float = 25.0 if side > 0.0 else 50.0
				while s < a.distance_to(b):
					var p: Vector2 = a + d * s + d.orthogonal() * side * (float(r[0]) * 0.5 + 2.0)
					var f: Vector2 = -d.orthogonal() * side
					lamps.append(Transform3D(Basis(Vector3.UP, atan2(f.x, f.y)), Vector3(p.x, Y + 0.1, p.y)))
					s += 150.0
	_scatter(_load_parts(LAMP_PATH), lamps, 600.0)
	# parked cars in the lots, rows aligned with the main runway
	var ax := Vector2.from_angle(deg_to_rad(P["du"]))
	var az := ax.orthogonal()
	var by_model := {}
	for lot in P["cars"]:
		var c := _v(lot[0])
		var w: float = lot[1]
		var d: float = lot[2]
		_bar(c - ax * w * 0.5, c + ax * w * 0.5, d, 0.2, Color(0.09, 0.09, 0.1), 2.0)
		var row := -d * 0.5 + 6.0
		while row < d * 0.5 - 5.0:
			var col := -w * 0.5 + 3.0
			while col < w * 0.5 - 3.0:
				_bar(c + ax * (col - 1.6) + az * (row - 2.8), c + ax * (col - 1.6) + az * (row + 2.8), 0.15, 0.23, Color(0.7, 0.7, 0.68), 3.0)
				if _rng.randf() < 0.05:
					var m: String = CARS[_rng.randi() % CARS.size()]
					var p := c + ax * col + az * row
					if not by_model.has(m):
						by_model[m] = []
					by_model[m].append(Transform3D(Basis(Vector3.UP, atan2(az.x, az.y)), Vector3(p.x, Y + 0.25, p.y)))
				col += 3.2
			row += 12.0
	_commit(_ground, _ground_mat(), false)
	for m in by_model:
		_scatter(_load_parts("res://vehicles/traffic/models/%s.glb" % m), by_model[m], 250.0)
