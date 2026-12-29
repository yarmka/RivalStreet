extends Node3D
## Rocks, bushes and fallen logs around the camera. Meshes are made in code; one MultiMesh per kind and cell.
## Rocks: slopes and shores. Bushes and logs: grassland and forest edges, in clumps.

const DistrictMask = preload("res://world/maps/rival/area1/DistrictMask.gd")
const CELL := 64.0
const SPACING := 7.0
const REACH := 260.0

var _height: Callable
var _meshes: Array[Mesh] = []
var _cells := {}
var _noise := FastNoiseLite.new()
var _timer := 0.0


func setup(height_fn: Callable) -> void:
	_height = height_fn
	_noise.seed = 4411
	_noise.frequency = 0.012


func _ready() -> void:
	_meshes = [_blob(1.0, 0.65, 0.35, Color(0.34, 0.31, 0.27), 11), _blob(1.0, 0.8, 0.45, Color(0.09, 0.15, 0.035), 23), _log()]


## Low-poly lumpy ball (flat shaded).
func _blob(r: float, squash: float, rough: float, col: Color, seed_: int) -> Mesh:
	var s := SphereMesh.new()
	s.radius = r
	s.height = r * 2.0
	s.radial_segments = 9
	s.rings = 5
	var arr := s.get_mesh_arrays()
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(-1)
	for i in idx:
		var p := v[i]
		var key := Vector3i((p * 100.0).round())
		var k := 1.0 + (float(hash(key + Vector3i(seed_, 0, 0)) & 1023) / 1023.0 - 0.5) * 2.0 * rough
		p *= k
		p.y *= squash
		st.set_color(col * lerpf(0.55, 1.15, clampf(p.y / r + 0.5, 0.0, 1.0)))
		st.add_vertex(p)
	st.generate_normals()
	st.set_material(_mat())
	return st.commit()


func _log() -> Mesh:
	var c := CylinderMesh.new()
	c.top_radius = 0.22
	c.bottom_radius = 0.30
	c.height = 4.0
	c.radial_segments = 8
	c.rings = 1
	var m := _mat()
	m.albedo_color = Color(0.16, 0.10, 0.06)
	m.vertex_color_use_as_albedo = false
	c.material = m
	var st := SurfaceTool.new()
	st.append_from(c, 0, Transform3D(Basis(Vector3.RIGHT, PI * 0.5), Vector3.ZERO))
	st.set_material(m)
	return st.commit()


func _mat() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.roughness = 1.0
	return m


func _rnd(i: int, j: int, k: int) -> float:
	return float(hash(Vector3i(i, j, k)) & 0xFFFF) / 65535.0


func _build(key: Vector2i) -> Node3D:
	var xf: Array = [[], [], []]
	var i0 := floori(key.x * CELL / SPACING)
	var j0 := floori(key.y * CELL / SPACING)
	var n := int(CELL / SPACING)
	for j in range(j0, j0 + n):
		for i in range(i0, i0 + n):
			var x := (i + _rnd(i, j, 1)) * SPACING
			var z := (j + _rnd(i, j, 2)) * SPACING
			if DistrictMask.blocked(x, z):
				continue
			var h: float = _height.call(x, z)
			if h < 0.3 or h > 1140.0:
				continue
			var slope := Vector2(_height.call(x + 3.0, z) - h, _height.call(x, z + 3.0) - h).length() / 3.0
			var r := _rnd(i, j, 3)
			var clump := _noise.get_noise_2d(x, z)
			var kind := -1
			var s := 1.0
			if (h < 3.5 and clump > 0.1 and r < 0.35) or (slope > 0.3 and slope < 1.1 and r < 0.25 + clump * 0.4):
				kind = 0
				s = 0.25 + pow(_rnd(i, j, 4), 3.0) * 2.2
			elif h > 6.0 and h < 660.0 and slope < 0.45 and clump > 0.22 and r < 0.45:
				kind = 1
				s = 0.5 + _rnd(i, j, 4) * 0.9
			elif h > 12.0 and h < 540.0 and slope < 0.2 and clump > 0.3 and r > 0.985:
				kind = 2
			if kind < 0:
				continue
			var b := Basis(Vector3.UP, _rnd(i, j, 5) * TAU).scaled(Vector3.ONE * s)
			var y: float = h + [0.05, 0.35, 0.18][kind] * s
			xf[kind].append(Transform3D(b, Vector3(x, y, z)))
	var node := Node3D.new()
	for k in 3:
		if xf[k].is_empty():
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _meshes[k]
		mm.instance_count = xf[k].size()
		for t in xf[k].size():
			mm.set_instance_transform(t, xf[k][t])
		var mi := MultiMeshInstance3D.new()
		mi.multimesh = mm
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visibility_range_end = REACH
		node.add_child(mi)
	add_child(node)
	return node


func refresh(rect: Rect2) -> void:
	for key in _cells.keys():
		if rect.intersects(Rect2(Vector2(key) * CELL, Vector2.ONE * CELL)):
			(_cells[key] as Node).queue_free()
			_cells.erase(key)


func _process(delta: float) -> void:
	_timer -= delta
	if _timer > 0.0:
		return
	_timer = 0.05   # one new cell per tick
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var p := cam.global_position
	var c := Vector2i(floori(p.x / CELL), floori(p.z / CELL))
	var rr := int(ceil(REACH / CELL))
	for key in _cells.keys():
		if maxi(absi(key.x - c.x), absi(key.y - c.y)) > rr + 1:
			_cells[key].queue_free()
			_cells.erase(key)
	if p.y - float(_height.call(p.x, p.z)) > 200.0:
		return
	for ring in rr + 1:
		for dj in range(-ring, ring + 1):
			for di in range(-ring, ring + 1):
				var key := c + Vector2i(di, dj)
				if not _cells.has(key):
					_cells[key] = _build(key)
					return
