extends RefCounted
## Section 3: the 6 bridges and the two quay walls. Everything is measured in u = x - river_x(z) (plan units), so the deck ends and
## the walls follow the curve of the river. Deck = asphalt 11.4 m + raised sidewalks (5.55 m each), 22.5 m in all, like the streets.
const NC = preload("res://world/city2/NewCity.gd")
const SW = preload("res://world/city2/CitySidewalk.gd")
const S: float = 0.75
const END: float = 66.0       # plan units: the deck meets the flat ground here
const OVERLAP: float = 4.0     # plan units: the deck continues past END over the street
const HALF_W: float = 11.25   # m: same as the street sidewalks (CitySidewalk.D1 = 15 plan units), so deck and street join flush
const CURB: float = 5.7       # m
const DECK_DZ: float = 15.0   # plan units: the deck height follows the ground over this offset from the street centre line
const KINDS := [0, 2, 1, 2, 1, 0]   # suspension, stone girder, arch
const GLOW := "shader_type spatial;\nglobal uniform float city_night;\nvoid fragment() { ALBEDO = vec3(0.9, 0.85, 0.7); EMISSION = vec3(1.0, 0.75, 0.4) * city_night * 3.0; }"

var _root: Node3D
var _surf: Dictionary = {}   # Material -> [verts, normals, uvs]
var _body: StaticBody3D
var _faces := PackedVector3Array()
var _asph: StandardMaterial3D
var _white: StandardMaterial3D
var _stone: StandardMaterial3D
var _steel: StandardMaterial3D
var _metal: StandardMaterial3D
var _walk: StandardMaterial3D
var _lamp: ShaderMaterial


## Deck top (metres) at u (plan units) across the river, street z (plan units), offset dz (plan units): welded to the ground at both ends.
static func deck_y(u: float, z: float, dz: float) -> float:
	var zz: float = z + dz
	var rx: float = NC.river_x(zz)
	var a: float = NC.height_plan(rx - END, zz)
	var b: float = NC.height_plan(rx + END, zz)
	return lerpf(a, b, NC._sm(-END, END, u)) + 0.02


func _mat(c: Color, rough: float = 0.85, metal: float = 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m


func build(root: Node3D, asphalt: Texture2D) -> void:
	_root = root
	_asph = _mat(Color(0.8, 0.8, 0.8), 0.95)
	_asph.albedo_texture = asphalt
	_asph.uv1_triplanar = true
	_asph.uv1_world_triplanar = true
	_asph.uv1_scale = Vector3(0.2, 0.2, 0.2)
	_white = _mat(Color(0.93, 0.93, 0.9), 0.7)
	_stone = _mat(Color(0.64, 0.61, 0.56), 0.95)
	_steel = _mat(Color(0.72, 0.26, 0.18), 0.5, 0.3)
	_metal = _mat(Color(0.3, 0.32, 0.35), 0.45, 0.7)
	_walk = SW.pad_material()
	_lamp = ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = GLOW
	_lamp.shader = sh
	_body = StaticBody3D.new()
	_body.name = "BridgeParts"
	_body.set_meta("surface", "concrete")
	root.add_child(_body)
	for n in 6:
		_bridge(float(NC.HZ[n]), KINDS[n])
	_quays()
	_commit(root)


func _bridge(z: float, kind: int) -> void:
	_faces = PackedVector3Array()
	var steps: int = 24
	var span: float = END + OVERLAP   # the deck runs a little INTO the street at both ends: no gap, whatever the ground does there
	for i in steps:
		var u0: float = -span + span * 2.0 * i / steps
		var u1: float = -span + span * 2.0 * (i + 1) / steps
		# [offset across (m), height above the road] going from one edge to the other
		var sec := [[-HALF_W, 0.15], [-CURB, 0.15], [-CURB, 0.0], [CURB, 0.0], [CURB, 0.15], [HALF_W, 0.15]]
		for k in sec.size() - 1:
			var a: Vector3 = _p(u0, z, sec[k][0], sec[k][1])
			var b: Vector3 = _p(u1, z, sec[k][0], sec[k][1])
			var c: Vector3 = _p(u1, z, sec[k + 1][0], sec[k + 1][1])
			var d: Vector3 = _p(u0, z, sec[k + 1][0], sec[k + 1][1])
			var out: Vector3 = Vector3.UP
			if k == 1:
				out = Vector3.BACK
			elif k == 3:
				out = Vector3.FORWARD
			_quad(_asph if k == 2 else _walk, a, b, c, d, out)
			_faces.append_array([a, b, c, a, c, d])
		for s in [-1.0, 1.0]:   # fascia
			_quad(_stone, _p(u0, z, s * HALF_W, 0.15), _p(u1, z, s * HALF_W, 0.15), _p(u1, z, s * HALF_W, -0.9), _p(u0, z, s * HALF_W, -0.9), Vector3(0, 0, s))
		_quad(_stone, _p(u0, z, -HALF_W, -0.9), _p(u1, z, -HALF_W, -0.9), _p(u1, z, HALF_W, -0.9), _p(u0, z, HALF_W, -0.9), Vector3.DOWN)
		# markings
		for s in [-1.0, 1.0]:
			_line(u0, u1, z, s * 4.95, 0.45)
		if i % 2 == 0:
			_line(u0, (u0 + u1) * 0.5 + 2.0, z, 0.0, 0.45)
		for s in [-1.0, 1.0]:   # parapet: stone base + top rail + post
			var q0: Vector3 = _p(u0, z, s * (HALF_W + 0.15), 0.0)
			var q1: Vector3 = _p(u1, z, s * (HALF_W + 0.15), 0.0)
			_beam(_stone, q0 + Vector3(0, 0.35, 0), q1 + Vector3(0, 0.35, 0), 0.3, 0.5)
			_beam(_metal, q0 + Vector3(0, 1.15, 0), q1 + Vector3(0, 1.15, 0), 0.12, 0.1)
			for t in 3:
				var q: Vector3 = q0.lerp(q1, t / 3.0)
				_beam(_metal, q + Vector3(0, 0.6, 0), q + Vector3(0, 1.15, 0), 0.08, 0.08)
			_solid((q0 + q1) * 0.5 + Vector3(0, 0.65, 0), q1 - q0, 1.3, 0.3)
	var deck := StaticBody3D.new()
	deck.set_meta("surface", "asphalt")
	deck.set_meta("foot_surface", NC.BRIDGE_FOOT)
	var cps := ConcavePolygonShape3D.new()
	cps.backface_collision = true
	cps.set_faces(_faces)
	var cs := CollisionShape3D.new()
	cs.shape = cps
	deck.add_child(cs)
	_root.add_child(deck)
	# (the lamps on the bridges are the normal street lamps now: world/city2/CityNet.gd adds them to the same list as every other lamp)
	for s in [-1.0, 1.0]:   # stone abutments, under the deck only
		var top_y: float = deck_y(s * 63.0, z, 0.0) - 0.9
		var c: Vector3 = _p(s * 63.0, z, 0.0, 0.0)
		c.y = (top_y - 5.0) * 0.5
		_beam(_stone, c + Vector3(-2.2, 0, 0), c + Vector3(2.2, 0, 0), HALF_W * 2.0, top_y + 5.0)
		_solid(c, Vector3(4.4, 0, 0), top_y + 5.0, HALF_W * 2.0)
	if kind == 2:   # stone piers, fully below the deck
		for u in [-34.0, 0.0, 34.0]:
			var top_y: float = deck_y(u, z, 0.0) - 0.9
			var c: Vector3 = _p(u, z, 0.0, 0.0)
			c.y = (top_y - 6.0) * 0.5
			_beam(_stone, c + Vector3(-1.8, 0, 0), c + Vector3(1.8, 0, 0), 15.0, top_y + 6.0)
			_solid(c, Vector3(3.6, 0, 0), top_y + 6.0, 15.0)
		return
	for s in [-1.0, 1.0]:
		var off: float = s * (HALF_W + 0.7)
		if kind == 0:
			for u in [-34.0, 34.0]:
				var q: Vector3 = _p(u, z, off, 0.0)
				_beam(_steel, Vector3(q.x, -6.0, q.z), q + Vector3(0, 29.0, 0), 1.2, 1.2)
				_solid(Vector3(q.x, (q.y + 23.0) * 0.5, q.z), Vector3(1.2, 0, 0), q.y + 35.0, 1.2)
		var prev := Vector3.ZERO
		var u := -END
		while u <= END + 0.1:
			var a: float = absf(u)
			var h: float
			if kind == 0:
				h = 8.0 + 34.5 * pow(a / 34.0, 2.0) if a <= 34.0 else 42.5 - 42.0 * (a - 34.0) / 32.0
			else:
				h = 18.0 * maxf(0.0, 1.0 - pow(u / END, 2.0))
			var q: Vector3 = _p(u, z, off, h * S)
			if u > -END:
				_beam(_steel if kind == 0 else _white, prev, q, 0.45, 0.45)
				_beam_solid(prev, q, 0.45, 0.45)   # the arch rib / main cable is solid too (it passes right beside the parapet)
			_beam(_white, _p(u, z, off, 0.0), q, 0.12, 0.12)
			prev = q
			u += 6.0


## Real quay walls: top at street level, coping and rail, open under the bridges.
func _quays() -> void:
	var z: float = -420.0
	while z < 420.0:
		var mid: float = z + 5.0
		var under := false
		for hz in NC.HZ:
			if absf(mid - float(hz)) < 17.0:
				under = true
		if not under:
			for s in [-1.0, 1.0]:
				var a := Vector3((NC.river_x(z) + s * 65.0) * S, NC.height_plan(NC.river_x(z) + s * 68.0, z) + 0.12, z * S)
				var b := Vector3((NC.river_x(z + 10.0) + s * 65.0) * S, NC.height_plan(NC.river_x(z + 10.0) + s * 68.0, z + 10.0) + 0.12, (z + 10.0) * S)
				if a.y < 1.0:
					continue
				var h: float = (a.y + b.y) * 0.5 + 5.0
				var down := Vector3(0, -h * 0.5, 0)
				_beam(_stone, a + down, b + down, 3.0, h)
				_solid((a + b) * 0.5 + down, b - a, h, 3.0)
				var edge := Vector3(-s * 1.3, 0, 0)
				_beam(_metal, a + edge + Vector3(0, 1.05, 0), b + edge + Vector3(0, 1.05, 0), 0.1, 0.1)
				for t in 3:
					var p: Vector3 = a.lerp(b, t / 3.0) + edge
					_beam(_metal, p, p + Vector3(0, 1.05, 0), 0.08, 0.08)
				_solid((a + b) * 0.5 + edge + Vector3(0, 0.55, 0), b - a, 1.1, 0.15)
		z += 10.0


## Point of the deck: u across the river, off metres from the street centre line, lift above the road.
func _p(u: float, z: float, off: float, lift: float) -> Vector3:
	var dz: float = off / S
	return Vector3((NC.river_x(z + dz) + u) * S, deck_y(u, z, clampf(dz, -DECK_DZ, DECK_DZ)) + lift, z * S + off)


func _line(u0: float, u1: float, z: float, off: float, w: float) -> void:
	_quad(_white, _p(u0, z, off - w * 0.5, 0.012), _p(u1, z, off - w * 0.5, 0.012), _p(u1, z, off + w * 0.5, 0.012), _p(u0, z, off + w * 0.5, 0.012), Vector3.UP)


func _solid(c: Vector3, dir: Vector3, height: float, width: float) -> void:
	var sh := BoxShape3D.new()
	sh.size = Vector3(width, height, Vector2(dir.x, dir.z).length() + 0.05)
	var cs := CollisionShape3D.new()
	cs.shape = sh
	cs.position = c
	cs.rotation.y = atan2(dir.x, dir.z)
	_body.add_child(cs)


## Collision box along a -> b (tilted, unlike _solid which only turns around the vertical axis), cross section w x h.
func _beam_solid(a: Vector3, b: Vector3, w: float, h: float) -> void:
	var d: Vector3 = b - a
	if d.length() < 0.05:
		return
	var f: Vector3 = d.normalized()
	var ref: Vector3 = Vector3.UP if absf(f.y) < 0.99 else Vector3.RIGHT
	var x: Vector3 = ref.cross(f).normalized()
	var y: Vector3 = f.cross(x)
	var sh := BoxShape3D.new()
	sh.size = Vector3(w, h, d.length() + 0.05)
	var cs := CollisionShape3D.new()
	cs.shape = sh
	cs.transform = Transform3D(Basis(x, y, f), (a + b) * 0.5)
	_body.add_child(cs)


## Box from a to b with cross section w x h.
func _beam(m: Material, a: Vector3, b: Vector3, w: float, h: float) -> void:
	var f: Vector3 = (b - a).normalized()
	var ref: Vector3 = Vector3.UP if absf(f.y) < 0.99 else Vector3.RIGHT
	var x: Vector3 = ref.cross(f).normalized()
	var y: Vector3 = f.cross(x)
	x *= w * 0.5
	y *= h * 0.5
	var p := [a - x - y, a + x - y, a + x + y, a - x + y, b - x - y, b + x - y, b + x + y, b - x + y]
	var mid: Vector3 = (a + b) * 0.5
	for q in [[0, 1, 2, 3], [4, 5, 6, 7], [0, 1, 5, 4], [3, 2, 6, 7], [1, 2, 6, 5], [0, 3, 7, 4]]:
		var out: Vector3 = (p[q[0]] + p[q[1]] + p[q[2]] + p[q[3]]) * 0.25 - mid
		_quad(m, p[q[0]], p[q[1]], p[q[2]], p[q[3]], out)


func _quad(m: Material, a: Vector3, b: Vector3, c: Vector3, d: Vector3, out: Vector3) -> void:
	_tri(m, a, b, c, out)
	_tri(m, a, c, d, out)


func _tri(m: Material, a: Vector3, b: Vector3, c: Vector3, out: Vector3) -> void:
	var n: Vector3 = (b - a).cross(c - a)
	if n.length_squared() < 0.0000001:
		return
	if n.dot(out) > 0.0:   # Godot front faces are clockwise
		var t: Vector3 = b
		b = c
		c = t
	else:
		n = -n
	if not _surf.has(m):
		_surf[m] = [PackedVector3Array(), PackedVector3Array()]
	# Arrays taken out of a Variant list are copies: append to the copy and write it back (same trick as CityMesh).
	# (The old line `(s[0] as PackedVector3Array).append_array(...)` appended to a temporary copy, so every surface stayed
	# empty and the bridges were invisible - only their collision existed.)
	var s: Array = _surf[m]
	var v: PackedVector3Array = s[0]
	var nn: PackedVector3Array = s[1]
	s[0] = null
	s[1] = null
	n = n.normalized()
	v.append(a)
	v.append(b)
	v.append(c)
	nn.append(n)
	nn.append(n)
	nn.append(n)
	s[0] = v
	s[1] = nn


func _commit(root: Node3D) -> void:
	for m in _surf:
		var arr: Array = []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = _surf[m][0]
		arr[Mesh.ARRAY_NORMAL] = _surf[m][1]
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		mesh.surface_set_material(0, m)
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		root.add_child(mi)
