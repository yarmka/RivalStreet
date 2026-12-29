extends Node3D
## أشجار خريطة Rival. كل نوع له مكانه حسب الارتفاع والغابة (splat) والميلان، ولا شجرة خارج مكانها:
##   نخيل = الشاطئ | بلوط = السهول المشجرة | بتولا = التلال المنخفضة | قيقب = التلال | صنوبر = الجبال
## 3 مستويات: مجسم كامل (<220م) ثم لوحة 2D لكل شجرة (<1400م) ثم ربع الأشجار (حتى 5000م).
## الأبعاد "فعلية" = البعد ÷ الزوم، فالسنايبر يرجّع المجسم الكامل. اللي ورا الكاميرا ما ينرسم.

const DistrictMask = preload("res://world/maps/rival/area1/DistrictMask.gd")
const FoliageTex = preload("res://world/maps/rival/FoliageTex.gd")
const MESH_SHADER := preload("res://world/maps/rival/tree_mesh.gdshader")
const CARD_SHADER := preload("res://world/maps/rival/tree_card.gdshader")

enum { PALM, OAK, BIRCH, MAPLE, FIR }
const F := "res://assets/forest/Trees/"
# [النوع، الملف، اسم العقدة ("" = كل المجسم)، الطول بالمتر، تفتيح]
const VARIANTS := [
	[PALM, "res://assets/map/palm_trees.glb", "palm_a", 10.0, 1.0],
	[PALM, "res://assets/map/palm_trees.glb", "palm_b", 11.0, 1.0],
	[OAK, F + "Oak/Oak_038.gltf", "", 17.0, 1.3],
	[OAK, F + "Oak/Oak_585.gltf", "", 18.0, 1.3],
	[OAK, F + "Oak/Oak_658.gltf", "", 14.0, 1.3],
	[OAK, F + "Oak/Oak_813.gltf", "", 20.0, 1.3],
	[OAK, F + "Oak/Oak_920.gltf", "", 18.0, 1.3],
	[BIRCH, F + "Birch/Birch_025.gltf", "", 16.0, 1.3],
	[BIRCH, F + "Birch/Birch_124.gltf", "", 14.0, 1.3],
	[BIRCH, F + "Birch/Birch_154.gltf", "", 15.0, 1.3],
	[MAPLE, "res://assets/city2/trees/maple_tree.glb", "", 10.0, 1.0],
	[FIR, "res://assets/trees_lod/firs_near.glb", "fir0", 22.0, 1.2],
	[FIR, "res://assets/trees_lod/firs_near.glb", "fir1", 22.0, 1.2],
	[FIR, "res://assets/trees_lod/firs_near.glb", "fir2", 22.0, 1.2],
	[FIR, "res://assets/trees_lod/firs_near.glb", "fir3", 15.0, 1.2],
	[FIR, "res://assets/trees_lod/firs_near.glb", "fir4", 15.0, 1.2],
	[FIR, "res://assets/trees_lod/firs_near.glb", "fir5", 15.0, 1.2],
]
const COLS := 6
const ROWS := 3
const TILE_PX := 256
const SPACING := 14.0
const NEAR_M := 220.0
const MID_M := 1400.0
const FAR_M := 5000.0
# المستويات: 0 مجسم، 1 لوحات، 2 لوحات مخففة
const CELL := [128.0, 512.0, 1024.0]
const STEP := [1, 1, 2]

var _height: Callable
var _splat := PackedByteArray()
var _splat_size := Vector2i.ZERO
var _bpp := 3
var _origin := Vector2.ZERO
var _texel := 16.6
var _map := Vector2i.ZERO
var _noise := FastNoiseLite.new()

var _vars: Array = []        # {mesh, k, aspect, type}
var _by_type := {}
var _mesh_mats: Array[ShaderMaterial] = []
var _card_mats: Array[ShaderMaterial] = []
var _card_mesh: ArrayMesh
var _cells: Array = [{}, {}, {}]   # Vector2i -> Node3D (null = قيد البناء)
var _jobs: Array = []
var _ready_ok := false
var _shown_zoom := 1.0   # الزوم المطبّق: ما يزيد إلا بعد ما تجهز الخلايا، عشان ما تختفي شجرة
var _pending := 0
var _timer := 0.0


func setup(height_fn: Callable, splat: Image, origin: Vector2, texel: float, map: Vector2i) -> void:
	_height = height_fn
	_splat = splat.get_data()
	_splat_size = splat.get_size()
	_bpp = 3 if splat.get_format() == Image.FORMAT_RGB8 else 4
	_origin = origin
	_texel = texel
	_map = map
	_noise.seed = 9157
	_noise.frequency = 0.004


func _ready() -> void:
	for v in VARIANTS:
		_load_variant(v)
	if _vars.is_empty():
		push_warning("TreeSystem: ما انلقت مجسمات الأشجار")
		return
	_card_mesh = _make_card()
	var atlas: Texture2D = await _bake_atlas()
	for level in 2:
		var m := ShaderMaterial.new()
		m.shader = CARD_SHADER
		m.set_shader_parameter("atlas", atlas)
		m.set_shader_parameter("tiles", Vector2(COLS, ROWS))
		_card_mats.append(m)
	_ready_ok = true


func _load_variant(v: Array) -> void:
	if not ResourceLoader.exists(v[1]):
		return
	var root: Node = (load(v[1]) as PackedScene).instantiate()
	var parts: Array = []
	_collect(root, Transform3D.IDENTITY, v[2], parts)
	var mesh := ArrayMesh.new()
	var box := AABB()
	for i in parts.size():
		var mi: MeshInstance3D = parts[i][0]
		var xf: Transform3D = parts[i][1]
		if v[2] != "":
			xf.origin = Vector3.ZERO   # نسخة من باك: نرجعها للمركز
		var b := xf * mi.mesh.get_aabb()
		box = b if i == 0 else box.merge(b)
		for s in mi.mesh.get_surface_count():
			var st := SurfaceTool.new()
			st.append_from(mi.mesh, s, xf)
			st.commit(mesh)
			var src := mi.get_active_material(s) as BaseMaterial3D
			var m := ShaderMaterial.new()
			m.shader = MESH_SHADER
			if src != null:
				m.set_shader_parameter("albedo_tex", src.albedo_texture if src.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED else FoliageTex.keyed(src.albedo_texture))
				m.set_shader_parameter("tint", src.albedo_color)
				m.set_shader_parameter("alpha_cut", 0.0 if src.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED else 0.45)
			m.set_shader_parameter("lift", v[4])
			mesh.surface_set_material(mesh.get_surface_count() - 1, m)
			_mesh_mats.append(m)
	root.free()
	if parts.is_empty() or box.size.y < 0.1:
		return
	var half := maxf(maxf(absf(box.position.x), absf(box.end.x)), maxf(absf(box.position.z), absf(box.end.z)))
	if not _by_type.has(v[0]):
		_by_type[v[0]] = []
	_by_type[v[0]].append(_vars.size())
	# k = تكبير المجسم للطول المطلوب، w و h = أبعاد المجسم الأصلية
	for s in mesh.get_surface_count():
		(mesh.surface_get_material(s) as ShaderMaterial).set_shader_parameter("mesh_h", box.end.y)
	_vars.append({"mesh": mesh, "k": float(v[3]) / box.end.y, "w": half * 2.0, "h": box.end.y})


func _collect(n: Node, xf: Transform3D, want: String, out: Array) -> void:
	if n is Node3D:
		xf = xf * (n as Node3D).transform
	if n is MeshInstance3D and (want == "" or String(n.name).begins_with(want)):
		out.append([n, xf])
	for c in n.get_children():
		_collect(c, xf, want, out)


## لوحة وحدة: العرض -0.5..0.5 والطول 0..1
func _make_card() -> ArrayMesh:
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-0.5, 0, 0), Vector3(0.5, 0, 0), Vector3(0.5, 1, 0), Vector3(-0.5, 1, 0)])
	a[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP])
	a[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0)])
	a[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 2, 1, 0, 3, 2])
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	return m


## يصوّر كل شجرة مرة وحدة وقت التحميل في أطلس، فما نحتاج أصول جديدة.
func _bake_atlas() -> Texture2D:
	var vp := SubViewport.new()
	vp.size = Vector2i(COLS, ROWS) * TILE_PX
	vp.own_world_3d = true
	vp.transparent_bg = true
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(vp)
	for i in _vars.size():
		var v: Dictionary = _vars[i]
		var mi := MeshInstance3D.new()
		mi.mesh = v["mesh"]
		for s in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(s) as ShaderMaterial
			var m := StandardMaterial3D.new()
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
			m.albedo_texture = src.get_shader_parameter("albedo_tex")
			var tint = src.get_shader_parameter("tint")
			var lift: float = src.get_shader_parameter("lift")
			var c: Color = tint if tint != null else Color.WHITE
			m.albedo_color = Color(c.r * lift, c.g * lift, c.b * lift)
			var cut = src.get_shader_parameter("alpha_cut")
			if cut != null and cut > 0.0:
				m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
				m.alpha_scissor_threshold = cut
			mi.set_surface_override_material(s, m)
		# كل خانة 1×1 بوحدات الكاميرا
		mi.scale = Vector3(1.0 / v["w"], 1.0 / v["h"], 1.0 / v["w"])
		mi.position = Vector3(i % COLS + 0.5, ROWS - 1 - i / COLS, 0.0)
		vp.add_child(mi)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = ROWS
	cam.position = Vector3(COLS * 0.5, ROWS * 0.5, 10.0)
	vp.add_child(cam)
	cam.current = true
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := vp.get_texture().get_image()
	vp.queue_free()
	img.convert(Image.FORMAT_RGBA8)
	img.fix_alpha_edges()
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _hash(i: int, j: int, k: int) -> float:
	return float(hash(Vector3i(i, j, k)) & 0xFFFF) / 65535.0


## نوع الشجرة المناسب لهذا المكان، أو -1 = ممنوع شجر هنا.
func _species(x: float, z: float, h: float, r: float) -> int:
	if h < 1.2:
		return -1
	var u := int((x - _origin.x) / _texel + 0.5)
	var v := int((z - _origin.y) / _texel + 0.5)
	u = clampi(u * _splat_size.x / _map.x, 0, _splat_size.x - 1)
	v = clampi(v * _splat_size.y / _map.y, 0, _splat_size.y - 1)
	var p := (v * _splat_size.x + u) * _bpp
	var forest := _splat[p] / 255.0
	var rock := _splat[p + 2] / 255.0
	var dx: float = _height.call(x + 4.0, z) - _height.call(x - 4.0, z)
	var dz: float = _height.call(x, z + 4.0) - _height.call(x, z - 4.0)
	if Vector2(dx, dz).length() / 8.0 > 0.6 or rock > 0.5:
		return -1
	if h < 5.0:
		return PALM if r < 0.10 else -1
	if forest + _noise.get_noise_2d(x, z) * 0.35 < 0.5:
		return -1
	if _noise.get_noise_2d(x * 3.1 + 517.0, z * 3.1) > 0.28 and r < 0.85:
		return -1   # clearings inside the forest
	var jh := h + _noise.get_noise_2d(z * 0.5, x * 0.5) * 90.0
	jh /= 0.6   # map scale
	if jh < 140.0:
		return OAK
	if jh < 280.0:
		return BIRCH
	if jh < 430.0:
		return MAPLE
	if jh < 1600.0:
		return FIR
	return -1


## يشتغل في Thread: يجهز بيانات خلية وحدة.
func _gen(level: int, key: Vector2i, out: Dictionary) -> void:
	var size: float = CELL[level]
	var x0 := key.x * size
	var z0 := key.y * size
	var step: int = STEP[level]
	var sp: float = SPACING * step
	var bufs := {}   # مستوى 0: رقم الشجرة -> buffer ، غيره: 0 -> buffer
	var lo := 1e9
	var hi := -1e9
	for j in range(floori(z0 / sp), floori((z0 + size) / sp) + 1):
		for i in range(floori(x0 / sp), floori((x0 + size) / sp) + 1):
			var gi := i * step   # نفس مواقع المستوى الأقرب، عشان ما تنط الأشجار
			var gj := j * step
			var x := (gi + _hash(gi, gj, 1) * 0.8) * SPACING
			var z := (gj + _hash(gi, gj, 2) * 0.8) * SPACING
			if x < x0 or x >= x0 + size or z < z0 or z >= z0 + size:
				continue
			if absf(x) > _map.x * _texel * 0.5 or absf(z) > _map.y * _texel * 0.5:
				continue
			var h: float = _height.call(x, z)
			var type := -1 if DistrictMask.blocked(x, z) else _species(x, z, h, _hash(gi, gj, 3))
			if type < 0 or not _by_type.has(type):
				continue
			var list: Array = _by_type[type]
			var id: int = list[int(_hash(gi, gj, 4) * 0.999 * list.size())]
			var v: Dictionary = _vars[id]
			var s: float = v["k"] * lerpf(0.55, 1.3, sqrt(_hash(gi, gj, 5)))
			var y := h - 0.25
			lo = minf(lo, y)
			hi = maxf(hi, y)
			var slot := id if level == 0 else 0
			if not bufs.has(slot):
				bufs[slot] = PackedFloat32Array()
			var b: PackedFloat32Array = bufs[slot]
			if level == 0:
				var a := _hash(gi, gj, 6) * TAU
				var c := cos(a) * s
				var n := sin(a) * s
				b.append_array([c, 0.0, n, x, 0.0, s, 0.0, y, -n, 0.0, c, z])
			else:
				var wide := 1.0 if level == 1 else 1.6   # البعيد: أعرض شوي يعوّض التخفيف
				var w: float = v["w"] * s * wide
				b.append_array([w, 0.0, 0.0, x, 0.0, v["h"] * s, 0.0, y, 0.0, 0.0, w, z, id, 0.0, 0.0, 0.0])
			bufs[slot] = b
	out["bufs"] = bufs
	out["box"] = AABB(Vector3(x0 - 20.0, lo, z0 - 20.0), Vector3(size + 40.0, maxf(hi - lo, 0.0) + 40.0, size + 40.0))


func _make_cell(level: int, out: Dictionary) -> Node3D:
	var node := Node3D.new()
	var bufs: Dictionary = out["bufs"]
	for slot in bufs:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = level > 0
		mm.mesh = _vars[slot]["mesh"] if level == 0 else _card_mesh
		var b: PackedFloat32Array = bufs[slot]
		mm.instance_count = b.size() / (12 if level == 0 else 16)
		mm.buffer = b
		var mi := MultiMeshInstance3D.new()
		mi.multimesh = mm
		mi.custom_aabb = out["box"]   # صندوق دقيق = اللي ورا الكاميرا ينشال من الرسم
		if level > 0:
			mi.material_override = _card_mats[level - 1]
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.add_child(mi)
	add_child(node)
	return node


func _process(delta: float) -> void:
	if not _ready_ok:
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var p := cam.global_position
	# الزوم: 1 عند زاوية 75، ويكبر مع السنايبر
	var zoom := clampf(tan(deg_to_rad(37.5)) / tan(deg_to_rad(cam.fov * 0.5)), 1.0, 6.0)
	_shown_zoom = zoom if _pending == 0 else minf(_shown_zoom, zoom)
	var near_m := NEAR_M
	for m in _mesh_mats:
		m.set_shader_parameter("cam_pos", p)
		m.set_shader_parameter("zoom", _shown_zoom)
		m.set_shader_parameter("near_m", near_m)
	for i in _card_mats.size():
		var m := _card_mats[i]
		m.set_shader_parameter("cam_pos", p)
		m.set_shader_parameter("zoom", _shown_zoom)
		m.set_shader_parameter("from_m", near_m if i == 0 else MID_M)
		m.set_shader_parameter("to_m", MID_M if i == 0 else FAR_M)

	# خلية وحدة جاهزة كل فريم
	for n in _jobs.size():
		var job: Dictionary = _jobs[n]
		if WorkerThreadPool.is_task_completed(job["task"]):
			WorkerThreadPool.wait_for_task_completion(job["task"])
			_cells[job["level"]][job["key"]] = _make_cell(job["level"], job["out"])
			_jobs.remove_at(n)
			break

	_timer -= delta
	if _timer > 0.0:
		return
	_timer = 0.1
	var fwd := -cam.global_basis.z
	var f2 := Vector2(fwd.x, fwd.z).normalized()
	var ranges := [near_m, MID_M, FAR_M]
	var cone := cos(deg_to_rad(minf(cam.fov * 1.2, 80.0)))
	var pending := 0
	var wanted: Array = []
	for level in 3:
		var size: float = CELL[level]
		var reach: float = ranges[level]
		# مع الزوم نمد المسافة قدام الكاميرا فقط
		var long_reach := minf(reach * zoom, FAR_M)
		var c := Vector2i(floori(p.x / size), floori(p.z / size))
		var rr := int(ceil(long_reach / size)) + 1
		var keep := {}
		for dj in range(-rr, rr + 1):
			for di in range(-rr, rr + 1):
				var key := c + Vector2i(di, dj)
				var mid := Vector2((key.x + 0.5) * size - p.x, (key.y + 0.5) * size - p.z)
				var edge := maxf(mid.length() - size * 0.71, 0.0)
				var ahead := mid.normalized().dot(f2)
				var in_scope := zoom > 1.2 and ahead > cone and edge < long_reach
				if edge >= reach and not in_scope:
					continue
				keep[key] = true
				if level < 2 and _cells[level].get(key) == null:
					pending += 1
				if not _cells[level].has(key):
					# الأقرب واللي قدامك أول
					wanted.append([edge - ahead * size + level * 50.0, level, key])
		for key in _cells[level].keys():
			var node = _cells[level][key]
			if node != null and not keep.has(key):
				var far_d := Vector2((key.x + 0.5) * size - p.x, (key.y + 0.5) * size - p.z).length()
				if far_d > long_reach + size:
					node.queue_free()
					_cells[level].erase(key)
	_pending = pending
	wanted.sort_custom(func(a, b): return a[0] < b[0])
	for w in wanted:
		if _jobs.size() >= 3:
			break
		var out := {}
		_cells[w[1]][w[2]] = null
		_jobs.append({"level": w[1], "key": w[2], "out": out, "task": WorkerThreadPool.add_task(_gen.bind(w[1], w[2], out))})


## Cells touching the rectangle are built again (erased / restored in the city editor).
func refresh(rect: Rect2) -> void:
	for job in _jobs:
		WorkerThreadPool.wait_for_task_completion(job["task"])
		_cells[job["level"]].erase(job["key"])
	_jobs.clear()
	for level in 3:
		for key in _cells[level].keys():
			if rect.intersects(Rect2(Vector2(key) * CELL[level], Vector2.ONE * CELL[level])):
				if _cells[level][key] != null:
					(_cells[level][key] as Node).queue_free()
				_cells[level].erase(key)
	_timer = 0.0


func _exit_tree() -> void:
	for job in _jobs:
		WorkerThreadPool.wait_for_task_completion(job["task"])
