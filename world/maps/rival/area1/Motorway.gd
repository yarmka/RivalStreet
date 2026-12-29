@tool
extends RefCounted
## The west highway of area 1 (plan["motorway"], written by tools/area1_roads.py): a ribbon that follows its own
## height profile, with sloped shoulders on land and decks, barriers and piers where it crosses water.
## Has its own collision. Built only from the plan, so every online player gets the same road.

const DistrictMask = preload("res://world/maps/rival/area1/DistrictMask.gd")
const CHUNK := 600.0
const ASPHALT := Color(0.055, 0.058, 0.065)
const EARTH := Color(0.5, 0.42, 0.24)
const CONCRETE := Color(0.34, 0.34, 0.33)
const YELLOW := Color(0.78, 0.56, 0.05)
const WHITE := Color(0.74, 0.74, 0.71)

var _mesh := {}    # chunk -> SurfaceTool
var _road := {}    # chunk -> collision faces (asphalt)
var _walls := {}   # chunk -> collision faces (barriers, piers)


## No grass, bushes or trees on these roads. lines: [[points [[x, z, ...], ...], half width], ...]
static func keep_clear(host: Node3D, lines: Array) -> void:
	var cells := {}
	var rect := Rect2()
	for l in lines:
		var pts: Array = l[0]
		var half: float = l[1]
		for i in pts.size() - 1:
			var a := Vector2(pts[i][0], pts[i][1])
			var b := Vector2(pts[i + 1][0], pts[i + 1][1])
			var box := Rect2(a, Vector2.ZERO).expand(b).grow(half)
			rect = box if not rect.has_area() else rect.merge(box)
			for x in range(floori(box.position.x / 4.0), floori(box.end.x / 4.0) + 1):
				for y in range(floori(box.position.y / 4.0), floori(box.end.y / 4.0) + 1):
					var c := Vector2(x, y) * 4.0 + Vector2(2.0, 2.0)
					if Geometry2D.get_closest_point_to_segment(c, a, b).distance_to(c) < half:
						cells[Vector2i(x, y)] = true
	DistrictMask.ways = cells   # a new dictionary: the vegetation threads read it
	if DistrictMask.field_rect.has_area():
		rect = DistrictMask.field_rect if not rect.has_area() else rect.merge(DistrictMask.field_rect)
	var terrain := host.get_parent()
	if terrain != null and terrain.has_method("refresh_vegetation"):
		terrain.refresh_vegetation(rect, false)


## roads: [[width, [[x, z, y, bridge], ...]], ...]   height: Callable(x, z) -> ground height
func build(host: Node3D, roads: Array, mat: ShaderMaterial, height: Callable, rounds: Array = []) -> void:
	for r in roads:
		_ribbon(float(r[0]) * 0.5, r[1], height)
	for t in rounds:
		_roundabout(Vector3(t[0], t[3], t[1]), float(t[2]))
	var m: ShaderMaterial = mat.duplicate()
	m.set_shader_parameter("ground_y", -1000.0)   # not a flat layer: no per-height depth bias
	m.set_shader_parameter("far_bias", 0.006)
	for k in _mesh:
		var mi := MeshInstance3D.new()
		mi.mesh = (_mesh[k] as SurfaceTool).commit()
		mi.material_override = m
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		host.add_child(mi)
	_mesh.clear()
	if Engine.is_editor_hint():
		return
	for pair in [[_road, "asphalt"], [_walls, "concrete"]]:
		for k in pair[0]:
			var body := StaticBody3D.new()
			body.set_meta("surface", pair[1])
			var cs := CollisionShape3D.new()
			var shape := ConcavePolygonShape3D.new()
			shape.backface_collision = true
			shape.set_faces(PackedVector3Array(pair[0][k]))
			cs.shape = shape
			body.add_child(cs)
			host.add_child(body)
		pair[0].clear()


func _quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3, col: Color, kind: float, faces: Variant) -> void:
	var k := Vector2i(floori(a.x / CHUNK), floori(a.z / CHUNK))
	if not _mesh.has(k):
		var s := SurfaceTool.new()
		s.begin(Mesh.PRIMITIVE_TRIANGLES)
		_mesh[k] = s
	var st: SurfaceTool = _mesh[k]
	for t: Array in [[a, b, c], [a, c, d]]:
		if (t[2] - t[0]).cross(t[1] - t[0]).dot(n) < 0.0:
			t = [t[0], t[2], t[1]]
		for v: Vector3 in t:
			st.set_color(col)
			st.set_uv(Vector2(kind, 0.0))
			st.set_normal(n)
			st.add_vertex(v)
		if faces != null:
			if not faces.has(k):
				faces[k] = []
			(faces[k] as Array).append_array(t)


func _ribbon(half: float, pts: Array, height: Callable) -> void:
	var p: Array[Vector3] = []
	var side: Array[Vector3] = []
	for e in pts:
		p.append(Vector3(e[0], e[2], e[1]))
	p[0] += (p[0] - p[1]).normalized() * 1.5      # ends overlap the street they join: no sliver of a gap
	p[-1] += (p[-1] - p[-2]).normalized() * 1.5
	for i in p.size():
		var d := p[mini(i + 1, p.size() - 1)] - p[maxi(i - 1, 0)]
		side.append(Vector3(-d.z, 0.0, d.x).normalized())
	for i in p.size() - 1:
		var bridge: bool = pts[i][3] == 1 or pts[i + 1][3] == 1
		# a strip between the offsets o0..o1 (metres right of the centre line), at the given lifts
		var strip := func(o0: float, o1: float, l0: float, l1: float, col: Color, kind: float, faces: Variant) -> void:
			_quad(p[i] + side[i] * o0 + Vector3(0, l0, 0), p[i + 1] + side[i + 1] * o0 + Vector3(0, l0, 0),
				p[i + 1] + side[i + 1] * o1 + Vector3(0, l1, 0), p[i] + side[i] * o1 + Vector3(0, l1, 0), Vector3.UP, col, kind, faces)
		strip.call(-half, half, 0.14, 0.14, ASPHALT, 2.0, _road)
		for k: float in [-1.0, 1.0]:
			strip.call(k * 0.14, k * 0.3, 0.17, 0.17, YELLOW, 3.0, null)
			strip.call(k * (half - 2.2), k * (half - 2.0), 0.17, 0.17, WHITE, 3.0, null)
			if i % 2 == 0:
				strip.call(k * half * 0.5 - 0.08, k * half * 0.5 + 0.08, 0.17, 0.17, WHITE, 3.0, null)
			if not bridge:
				strip.call(k * half, k * (half + 3.0), 0.14, -0.35, EARTH, 1.0, _road)
				continue
			var out := side[i] * k
			var a := p[i] + side[i] * (k * half) + Vector3(0, 0.14, 0)
			var b := p[i + 1] + side[i + 1] * (k * half) + Vector3(0, 0.14, 0)
			var a2 := a + out * 0.8
			var b2 := b + side[i + 1] * (k * 0.8)
			var up := Vector3(0, 1.0, 0)
			var down := Vector3(0, -1.3, 0)
			strip.call(k * half, k * (half + 0.8), 0.14, 0.14, CONCRETE, 1.0, _road)
			_quad(a2 + down, b2 + down, b2 + up, a2 + up, out, CONCRETE, 1.0, _walls)   # outer face + barrier
			_quad(a, b, b + up, a + up, -out, CONCRETE * 1.15, 1.0, _walls)            # inner face
			_quad(a + up, b + up, b2 + up, a2 + up, Vector3.UP, CONCRETE * 1.3, 1.0, null)
		if bridge:
			strip.call(-half - 0.8, half + 0.8, -1.16, -1.16, CONCRETE * 0.6, 1.0, null)   # underside
			if i % 5 == 2:
				_pier(p[i], side[i], half * 0.6, float(height.call(p[i].x, p[i].z)))


## Turning roundabout at an open road end: ring of asphalt, sloped rim, kerbed green island.
## The asphalt lies above the street sidewalks (0.29) so the roads that enter it stop at its edge.
func _roundabout(c: Vector3, r: float) -> void:
	var ri := r * 0.38
	for k in 40:
		var u := Vector3(cos(TAU * k / 40.0), 0.0, sin(TAU * k / 40.0))
		var v := Vector3(cos(TAU * (k + 1) / 40.0), 0.0, sin(TAU * (k + 1) / 40.0))
		var ring := func(r0: float, r1: float, l0: float, l1: float, col: Color, kind: float, faces: Variant) -> void:
			_quad(c + u * r0 + Vector3(0, l0, 0), c + v * r0 + Vector3(0, l0, 0), c + v * r1 + Vector3(0, l1, 0), c + u * r1 + Vector3(0, l1, 0), Vector3.UP, col, kind, faces)
		ring.call(ri, r, 0.31, 0.31, ASPHALT, 2.0, _road)
		ring.call(r, r + 2.5, 0.31, -0.3, CONCRETE, 1.0, _road)
		ring.call(r - 1.2, r - 1.0, 0.33, 0.33, WHITE, 3.0, null)
		ring.call(ri + 0.8, ri + 1.0, 0.33, 0.33, YELLOW, 3.0, null)
		ring.call(ri - 0.6, ri, 0.55, 0.31, WHITE if k % 2 == 0 else ASPHALT, 3.0, _walls)
		ring.call(ri * 0.45, ri - 0.6, 0.55, 0.55, Color(0.09, 0.2, 0.05), 1.0, _walls)
		ring.call(0.0, ri * 0.45, 0.6, 0.6, Color(0.42, 0.41, 0.39), 1.0, _walls)


func _pier(top: Vector3, side: Vector3, w: float, ground: float) -> void:
	var y0 := minf(ground, top.y - 2.0) - 2.0
	var fwd := side.cross(Vector3.UP).normalized() * 1.4
	var c := [side * w + fwd, -side * w + fwd, -side * w - fwd, side * w - fwd]
	for i in 4:
		var a: Vector3 = c[i]
		var b: Vector3 = c[(i + 1) % 4]
		_quad(Vector3(top.x, y0, top.z) + a, Vector3(top.x, y0, top.z) + b, Vector3(top.x, top.y - 1.16, top.z) + b,
			Vector3(top.x, top.y - 1.16, top.z) + a, (a + b).normalized(), CONCRETE * 0.85, 1.0, _walls)
