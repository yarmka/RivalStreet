extends RefCounted
## Batches all code-built geometry: one ArrayMesh per 150 m chunk with one surface per material, one StaticBody per chunk.

const CHUNK: float = 150.0

## Section 6: footprints of the buildings (x, z, radius, top y; world metres, 4 numbers each) for the skyline reflection
## (world/DayNightCycle.gd). Only things bigger than a garden shed.
static var skyline := PackedFloat32Array()
const SKY_MIN_H: float = 6.0
const SKY_MIN_W: float = 4.0

var _chunks: Dictionary = {}   # Vector2i -> {Material: [verts, normals, uvs]}
var _bodies: Dictionary = {}   # Vector2i -> {surface name: StaticBody3D}
var _root: Node3D


func _init(root: Node3D) -> void:
	_root = root
	skyline = PackedFloat32Array()   # a new city build starts a new list


func _key(p: Vector3) -> Vector2i:
	return Vector2i(int(floor(p.x / CHUNK)), int(floor(p.z / CHUNK)))


func _surf(p: Vector3, mat: Material) -> Array:
	var k: Vector2i = _key(p)
	if not _chunks.has(k):
		_chunks[k] = {}
	var c: Dictionary = _chunks[k]
	if not c.has(mat):
		c[mat] = [PackedVector3Array(), PackedVector3Array(), PackedVector2Array()]
	return c[mat]


## Triangle whose visible side faces `out_dir` (Godot front faces are clockwise).
func tri(mat: Material, a: Vector3, b: Vector3, c: Vector3, out_dir: Vector3, ua := Vector2.ZERO, ub := Vector2.ZERO, uc := Vector2.ZERO) -> void:
	var n: Vector3 = (b - a).cross(c - a)
	if n.length_squared() < 0.0000001:
		return
	if n.dot(out_dir) > 0.0:   # counter-clockwise seen from outside: swap
		var tp: Vector3 = b
		b = c
		c = tp
		var tu: Vector2 = ub
		ub = uc
		uc = tu
	else:
		n = -n
	n = n.normalized()   # now points outwards
	# the arrays are copies when taken out of the list: write them back
	var s: Array = _surf(a, mat)
	var v: PackedVector3Array = s[0]
	var nn: PackedVector3Array = s[1]
	var uv: PackedVector2Array = s[2]
	s[0] = null
	s[1] = null
	s[2] = null
	v.append(a); v.append(b); v.append(c)
	nn.append(n); nn.append(n); nn.append(n)
	uv.append(ua); uv.append(ub); uv.append(uc)
	s[0] = v
	s[1] = nn
	s[2] = uv


## a-b bottom edge, c-d top edge (a, b, c, d go around the face). UVs are in metres.
func quad(mat: Material, a: Vector3, b: Vector3, c: Vector3, d: Vector3, out_dir: Vector3) -> void:
	var w: float = a.distance_to(b)
	var h: float = a.distance_to(d)
	tri(mat, a, b, c, out_dir, Vector2(0, 0), Vector2(w, 0), Vector2(w, -h))   # windows are counted from the floor up
	tri(mat, a, c, d, out_dir, Vector2(0, 0), Vector2(w, -h), Vector2(0, -h))


## Box centred at `pos`, any rotation. `top` = other material for the top face.
func box(mat: Material, pos: Vector3, size: Vector3, basis := Basis.IDENTITY, top: Material = null) -> void:
	var h: Vector3 = size * 0.5
	var p: Array = []
	for i in 8:
		p.append(pos + basis * Vector3(h.x if i & 1 else -h.x, h.y if i & 2 else -h.y, h.z if i & 4 else -h.z))
	quad(mat, p[4], p[5], p[7], p[6], basis.z)
	quad(mat, p[1], p[0], p[2], p[3], -basis.z)
	quad(mat, p[5], p[1], p[3], p[7], basis.x)
	quad(mat, p[0], p[4], p[6], p[2], -basis.x)
	quad(top if top != null else mat, p[6], p[7], p[3], p[2], basis.y)
	quad(mat, p[0], p[1], p[5], p[4], -basis.y)


## Vertical cylinder / cone / frustum standing on `base`.
func cyl(mat: Material, base: Vector3, r0: float, r1: float, h: float, seg: int = 12) -> void:
	var up := Vector3(0, h, 0)
	for i in seg:
		var a0: float = TAU * float(i) / float(seg)
		var a1: float = TAU * float(i + 1) / float(seg)
		var d0 := Vector3(cos(a0), 0, sin(a0))
		var d1 := Vector3(cos(a1), 0, sin(a1))
		var out_dir: Vector3 = d0 + d1
		if r1 > 0.001:
			quad(mat, base + d0 * r0, base + d1 * r0, base + up + d1 * r1, base + up + d0 * r1, out_dir)
			tri(mat, base + up, base + up + d0 * r1, base + up + d1 * r1, Vector3.UP)
		else:
			tri(mat, base + d0 * r0, base + d1 * r0, base + up, out_dir + Vector3(0, r0 / maxf(h, 0.1), 0))


## Half sphere dome.
func dome(mat: Material, base: Vector3, r: float, seg: int = 16, rings: int = 5) -> void:
	for j in rings:
		var e0: float = PI * 0.5 * float(j) / float(rings)
		var e1: float = PI * 0.5 * float(j + 1) / float(rings)
		for i in seg:
			var a0: float = TAU * float(i) / float(seg)
			var a1: float = TAU * float(i + 1) / float(seg)
			var p00 := Vector3(cos(a0) * cos(e0), sin(e0), sin(a0) * cos(e0))
			var p10 := Vector3(cos(a1) * cos(e0), sin(e0), sin(a1) * cos(e0))
			var p01 := Vector3(cos(a0) * cos(e1), sin(e1), sin(a0) * cos(e1))
			var p11 := Vector3(cos(a1) * cos(e1), sin(e1), sin(a1) * cos(e1))
			var out_dir: Vector3 = p00 + p10 + p01 + p11
			tri(mat, base + p00 * r, base + p10 * r, base + p11 * r, out_dir)
			tri(mat, base + p00 * r, base + p11 * r, base + p01 * r, out_dir)


## Hip roof over a w x d footprint whose eaves are centred at `pos`.
func roof(mat: Material, pos: Vector3, w: float, d: float, h: float, basis := Basis.IDENTITY) -> void:
	var a: Vector3 = pos + basis * Vector3(-w * 0.5, 0, d * 0.5)
	var b: Vector3 = pos + basis * Vector3(w * 0.5, 0, d * 0.5)
	var c: Vector3 = pos + basis * Vector3(w * 0.5, 0, -d * 0.5)
	var e: Vector3 = pos + basis * Vector3(-w * 0.5, 0, -d * 0.5)
	var half_ridge: float = maxf(w - d, 0.0) * 0.5
	var r0: Vector3 = pos + basis * Vector3(-half_ridge, h, 0)
	var r1: Vector3 = pos + basis * Vector3(half_ridge, h, 0)
	var up := Vector3(0, 0.6, 0)
	tri(mat, a, b, r1, basis.z + up)
	tri(mat, a, r1, r0, basis.z + up)
	tri(mat, c, e, r0, -basis.z + up)
	tri(mat, c, r0, r1, -basis.z + up)
	tri(mat, b, c, r1, basis.x + up)
	tri(mat, e, a, r0, -basis.x + up)


func solid(pos: Vector3, size: Vector3, basis := Basis.IDENTITY, surface: String = "concrete") -> void:
	if size.y >= SKY_MIN_H and maxf(size.x, size.z) >= SKY_MIN_W:
		skyline.append(pos.x)
		skyline.append(pos.z)
		skyline.append((size.x + size.z) * 0.25 * 1.05)
		skyline.append(pos.y + size.y * 0.5)
	var k: Vector2i = _key(pos)
	if not _bodies.has(k):
		_bodies[k] = {}
	var d: Dictionary = _bodies[k]
	if not d.has(surface):
		var sb := StaticBody3D.new()
		sb.name = "Body_%d_%d_%s" % [k.x, k.y, surface]
		sb.set_meta("surface", surface)
		_root.add_child(sb)
		d[surface] = sb
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = size
	cs.shape = sh
	cs.transform = Transform3D(basis, pos)
	(d[surface] as StaticBody3D).add_child(cs)


## Visible box with collision.
func block(mat: Material, pos: Vector3, size: Vector3, basis := Basis.IDENTITY, surface: String = "concrete", top: Material = null) -> void:
	box(mat, pos, size, basis, top)
	solid(pos, size, basis, surface)


func commit() -> void:
	for k in _chunks:
		var mesh := ArrayMesh.new()
		for mat in _chunks[k]:
			var s: Array = _chunks[k][mat]
			var arr: Array = []
			arr.resize(Mesh.ARRAY_MAX)
			arr[Mesh.ARRAY_VERTEX] = s[0]
			arr[Mesh.ARRAY_NORMAL] = s[1]
			arr[Mesh.ARRAY_TEX_UV] = s[2]
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
			mesh.surface_set_material(mesh.get_surface_count() - 1, mat)
		var mi := MeshInstance3D.new()
		mi.name = "Built_%d_%d" % [k.x, k.y]
		mi.mesh = mesh
		_root.add_child(mi)
	_chunks.clear()
