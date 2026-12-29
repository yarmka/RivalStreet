extends Node3D
## عشب حول الكاميرا حتى 200 م + تشغيل الرياح (globals) للعشب والأشجار.
## طبقتين: قريب كثيف (< 60 م) وبعيد خفيف (حتى 200 م). الخلايا تنبني في WorkerThreadPool.

const DistrictMask = preload("res://world/maps/rival/area1/DistrictMask.gd")
const GS := preload("res://ui/GameSettings.gd")
const SHADER := preload("res://world/maps/rival/grass.gdshader")
const CELL := [16.0, 48.0]
const SPACING := [0.9, 3.0]
const NEAR_R := 48.0
const FAR_R := 200.0
const LOW_R := 130.0          # when the foliage setting is under 0.5
const HIDE_ABOVE := 150.0     # camera this high over the ground: grass is not visible anyway

var _height: Callable
var _splat := PackedByteArray()
var _splat_size := Vector2i.ZERO
var _bpp := 3
var _origin := Vector2.ZERO
var _texel := 16.6
var _map := Vector2i.ZERO

var _meshes: Array[ArrayMesh] = []
var _mats: Array[ShaderMaterial] = []
var _cells: Array = [{}, {}]    # Vector2i -> Node3D (null = being built)
var _jobs: Array = []
var _timer := 0.0
var _foliage := -1.0
var _density := 1.0
var _far_r := FAR_R
var _phase := 0.0
var _weather: Node


func setup(height_fn: Callable, splat: Image, origin: Vector2, texel: float, map: Vector2i) -> void:
	_height = height_fn
	_splat = splat.get_data()
	_splat_size = splat.get_size()
	_bpp = 3 if splat.get_format() == Image.FORMAT_RGB8 else 4
	_origin = origin
	_texel = texel
	_map = map


func _ready() -> void:
	_meshes = [_make_clump(7, 0.42, 0.018, 2), _make_clump(5, 0.9, 0.08, 1)]
	for i in 2:
		var m := ShaderMaterial.new()
		m.shader = SHADER
		_mats.append(m)
	RenderingServer.global_shader_parameter_set("wind_dir", Vector2(1.0, 0.32).normalized())


## `blades` curved leaves spread inside `radius`, height about 1 (the instance scale gives the metres). bends = 2: a quad + a tip
## (3 triangles, the blade arches over), bends = 1: one triangle (far layer).
func _make_clump(blades: int, radius: float, half_w: float, bends: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = blades * 7919
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var normals := PackedVector3Array()
	for i in blades:
		var a := rng.randf() * TAU
		var r := sqrt(rng.randf()) * radius / 0.34   # divided by the average instance scale
		var base := Vector3(cos(a) * r, 0.0, sin(a) * r)
		var b := rng.randf() * TAU
		var side := Vector3(cos(b), 0.0, sin(b)) * (half_w / 0.34)
		var lean := Vector3(rng.randf_range(-0.55, 0.55), rng.randf_range(0.65, 1.35), rng.randf_range(-0.55, 0.55))
		if bends < 2:
			verts.append_array([base - side, base + side, base + lean])
			uvs.append_array([Vector2(0, 0), Vector2(1, 0), Vector2(0.5, 1)])
		else:
			var mid := base + Vector3(lean.x * 0.35, lean.y * 0.68, lean.z * 0.35)
			var tip := base + lean
			var l := base - side
			var rr := base + side
			var ml := mid - side * 0.65
			var mr := mid + side * 0.65
			verts.append_array([l, rr, mr, l, mr, ml, ml, mr, tip])
			var h := 0.6
			uvs.append_array([Vector2(0, 0), Vector2(1, 0), Vector2(1, h), Vector2(0, 0), Vector2(1, h), Vector2(0, h), Vector2(0, h), Vector2(1, h), Vector2(0.5, 1)])
		while normals.size() < verts.size():
			normals.append(Vector3.UP)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_TEX_UV] = uvs
	arr[Mesh.ARRAY_NORMAL] = normals
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return mesh


func _hash(i: int, j: int, k: int) -> float:
	return float(hash(Vector3i(i, j, k)) & 0xFFFF) / 65535.0


## 0 = no grass here (sea, beach, rock, steep, snow), 1 = full grass.
func _amount(x: float, z: float, h: float) -> float:
	var painted := DistrictMask.veg_at(x, z)
	if painted >= 2 and h > 0.3 and not DistrictMask.paved(x, z) and not DistrictMask.ways.has(Vector2i(floori(x / 4.0), floori(z / 4.0))) and not DistrictMask.solid.has(Vector2i(floori(x / 4.0), floori(z / 4.0))) and not DistrictMask.roads.has(Vector2i(floori(x / 4.0), floori(z / 4.0))):
		return (painted - 2) / 253.0   # painted grass, also where none grows by itself
	if h < 6.0 or h > 930.0 or DistrictMask.blocked(x, z):
		return 0.0
	if absf(x) > _map.x * _texel * 0.5 or absf(z) > _map.y * _texel * 0.5:
		return 0.0
	var u := clampi(int((x - _origin.x) / _texel + 0.5) * _splat_size.x / _map.x, 0, _splat_size.x - 1)
	var v := clampi(int((z - _origin.y) / _texel + 0.5) * _splat_size.y / _map.y, 0, _splat_size.y - 1)
	var p := (v * _splat_size.x + u) * _bpp
	var forest := _splat[p] / 255.0
	var farm := _splat[p + 1] / 255.0
	var rock := _splat[p + 2] / 255.0
	if rock > 0.4:
		return 0.0
	var dx: float = _height.call(x + 2.0, z) - _height.call(x - 2.0, z)
	var dz: float = _height.call(x, z + 2.0) - _height.call(x, z - 2.0)
	if Vector2(dx, dz).length() / 4.0 > 0.55:
		return 0.0
	return (1.0 - 0.6 * forest) * (1.0 - 0.5 * farm)


## Worker thread: instance buffer of one cell, positions relative to the cell corner.
func _gen(layer: int, key: Vector2i, density: float, out: Dictionary) -> void:
	var size: float = CELL[layer]
	var sp: float = SPACING[layer]
	var n := int(round(size / sp))
	var x0 := key.x * size
	var z0 := key.y * size
	var base_y: float = _height.call(x0 + size * 0.5, z0 + size * 0.5)
	var buf := PackedFloat32Array()
	var lo := 1e9
	var hi := -1e9
	for j in n:
		for i in n:
			var gi := key.x * n + i
			var gj := key.y * n + j
			var x := x0 + (i + _hash(gi, gj, 11 + layer)) * sp
			var z := z0 + (j + _hash(gi, gj, 23 + layer)) * sp
			var h: float = _height.call(x, z)
			if _hash(gi, gj, 37 + layer) >= _amount(x, z, h) * density:
				continue
			var s := lerpf(0.22, 0.46, _hash(gi, gj, 41))
			var a := _hash(gi, gj, 43) * TAU
			var c := cos(a) * s
			var sn := sin(a) * s
			var y := h - 0.05 - base_y
			lo = minf(lo, y)
			hi = maxf(hi, y)
			buf.append_array([c, 0.0, sn, x - x0, 0.0, s, 0.0, y, -sn, 0.0, c, z - z0])
	out["buf"] = buf
	out["pos"] = Vector3(x0, base_y, z0)
	out["box"] = AABB(Vector3(-4.0, lo - 1.0, -4.0), Vector3(size + 8.0, maxf(hi - lo, 0.0) + 3.0, size + 8.0))


func _make_cell(layer: int, out: Dictionary) -> Node3D:
	var node := Node3D.new()
	var buf: PackedFloat32Array = out["buf"]
	node.position = out["pos"]
	if not buf.is_empty():
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _meshes[layer]
		mm.instance_count = buf.size() / 12
		mm.buffer = buf
		var mi := MultiMeshInstance3D.new()
		mi.multimesh = mm
		mi.material_override = _mats[layer]
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.custom_aabb = out["box"]
		node.add_child(mi)
	add_child(node)
	return node


func _update_wind(delta: float) -> void:
	if not is_instance_valid(_weather):
		_weather = get_tree().get_first_node_in_group("weather_controller")
	var w := 0.15
	if is_instance_valid(_weather):
		w = clampf(float(_weather.call("wind_strength")), 0.0, 1.0)
	_phase += delta * (1.2 + w * 3.0)
	RenderingServer.global_shader_parameter_set("wind_power", w)
	RenderingServer.global_shader_parameter_set("wind_phase", _phase)


func _apply_quality() -> void:
	var f := float(GS.eff("foliage"))
	if is_equal_approx(f, _foliage):
		return
	_foliage = f
	_density = clampf(f / 0.8, 0.4, 1.0)
	_far_r = FAR_R if f >= 0.5 else LOW_R
	_mats[0].set_shader_parameter("fade", Vector4(-2.0, -1.0, NEAR_R - 12.0, NEAR_R))
	_mats[1].set_shader_parameter("fade", Vector4(NEAR_R - 16.0, NEAR_R, _far_r - 30.0, _far_r))
	# rebuild with the new density
	_drain()
	for layer in 2:
		for node in _cells[layer].values():
			if node != null:
				(node as Node).queue_free()
		_cells[layer].clear()


func _drain() -> void:
	for job in _jobs:
		WorkerThreadPool.wait_for_task_completion(job["task"])
	_jobs.clear()


func _process(delta: float) -> void:
	_update_wind(delta)
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var p := cam.global_position

	# one finished cell per frame
	for n in _jobs.size():
		var job: Dictionary = _jobs[n]
		if WorkerThreadPool.is_task_completed(job["task"]):
			WorkerThreadPool.wait_for_task_completion(job["task"])
			_cells[job["layer"]][job["key"]] = _make_cell(job["layer"], job["out"])
			_jobs.remove_at(n)
			break

	_timer -= delta
	if _timer > 0.0:
		return
	_timer = 0.15
	_apply_quality()
	var ground: float = _height.call(p.x, p.z)
	visible = p.y - ground < HIDE_ABOVE
	if not visible:
		return

	var wanted: Array = []
	for layer in 2:
		var size: float = CELL[layer]
		var reach: float = (NEAR_R if layer == 0 else _far_r) + 4.0
		var c := Vector2i(floori(p.x / size), floori(p.z / size))
		var rr := int(ceil(reach / size)) + 1
		for dj in range(-rr, rr + 1):
			for di in range(-rr, rr + 1):
				var key := c + Vector2i(di, dj)
				if _cells[layer].has(key):
					continue
				var mid := Vector2((key.x + 0.5) * size - p.x, (key.y + 0.5) * size - p.z)
				var edge := mid.length() - size * 0.71
				if edge < reach:
					wanted.append([edge + layer * 20.0, layer, key])
		for key in _cells[layer].keys():
			var node = _cells[layer][key]
			var k: Vector2i = key
			if node != null and Vector2((k.x + 0.5) * size - p.x, (k.y + 0.5) * size - p.z).length() > reach + size * 1.5:
				(node as Node).queue_free()
				_cells[layer].erase(key)

	wanted.sort_custom(func(a, b): return a[0] < b[0])
	for w in wanted:
		if _jobs.size() >= 2:
			break
		var out := {}
		_cells[w[1]][w[2]] = null
		_jobs.append({"layer": w[1], "key": w[2], "out": out, "task": WorkerThreadPool.add_task(_gen.bind(w[1], w[2], _density, out))})
	if not _jobs.is_empty():
		_timer = 0.0   # still filling: hand out the next cell on the next frame


## Cells touching the rectangle are built again (painted / erased in the city editor).
func refresh(rect: Rect2) -> void:
	for job in _jobs:
		_cells[job["layer"]].erase(job["key"])
	_drain()
	for layer in 2:
		for key in _cells[layer].keys():
			if rect.intersects(Rect2(Vector2(key) * CELL[layer], Vector2.ONE * CELL[layer])):
				if _cells[layer][key] != null:
					(_cells[layer][key] as Node).queue_free()
				_cells[layer].erase(key)
	_timer = 0.0


func _exit_tree() -> void:
	_drain()
