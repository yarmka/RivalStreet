@tool
extends Node3D
## Rival Terrain 20.4x19.2 km. Heightmap PNG (R,G = 16-bit) -> full float array.
##  * drawing: TerrainLOD.gd (continuous LOD, heights sampled on the GPU)
##  * collision: whole map 66 m trimesh (min-pooled, BELOW the fine one) + 2.08 m HeightMapShape3D tiles around the player (worker threads)
##  * mountains are raised in code: everything above BOOST_FROM grows by BOOST_K
##  * sea: IslandWater (same sea/rivers as the old island map), everything below y = 0 is water
const AirportDistrict = preload("res://world/maps/rival/area1/AirportScene.gd")
const CityDistrict = preload("res://world/maps/rival/area2/CityDistrict.gd")
const CityPort = preload("res://world/maps/rival/area2/CityPort.gd")
const CityRelief = preload("res://world/maps/rival/area2/CityRelief.gd")
const DistrictMask = preload("res://world/maps/rival/area1/DistrictMask.gd")
const WaterQuery = preload("res://world/WaterQuery.gd")
const IslandWater = preload("res://world/maps/island/IslandWater.gd")
const NavyBoat = preload("res://vehicles/boat/NavyBoat.gd")
const BoatSystem = preload("res://vehicles/boat/BoatSystem.gd")
const ScatterSystem = preload("res://world/maps/rival/ScatterSystem.gd")
const TreeSystem = preload("res://world/maps/rival/TreeSystem.gd")
const TerrainDetail = preload("res://world/maps/rival/TerrainDetail.gd")
const PaintMap = preload("res://world/maps/rival/PaintMap.gd")
const VegPaint = preload("res://world/maps/rival/VegPaint.gd")
const CityProject = preload("res://world/editor/CityProject.gd")
const RoadBuilder = preload("res://world/editor/RoadBuilder.gd")
const PlacedAssets = preload("res://world/editor/PlacedAssets.gd")
const CityProjectPanel = preload("res://world/editor/CityProjectPanel.gd")
const TW := 2304   # baked by tools: eroded + detailed heights, 8.85 m per texel
const TH := 2160
const MAP_SCALE := 0.6   # the whole map (length, width and height) relative to the first 34 x 32 km version
const SX := 34000.0 * MAP_SCALE
const SZ := 32000.0 * MAP_SCALE
const PXM := SX / TW
const GrassSystem = preload("res://world/maps/rival/GrassSystem.gd")
const TerrainLOD = preload("res://world/maps/rival/TerrainLOD.gd")
const STEP := 6          # coarse: texels per vertex
const CH := 64           # coarse cells per chunk side
const FT := 16           # fine tile = FT texels
const FS := 5            # fine subdivisions per texel -> 2.2 m
const FN := FT * FS      # cells per fine tile side (80)
const BUILD_R := 640.0
const FREE_R := 960.0

signal map_ready          # the loading screen waits for this (MenuGame)
var map_is_ready := false
var _h := PackedFloat32Array()
var _mat: ShaderMaterial
var _x0 := -SX * 0.5 + PXM * 0.5
var _z0 := -SZ * 0.5 + PXM * 0.5
var _tiles := {}         # Vector2i -> {"node": Node3D} or {"task": int, "out": Dictionary}
var _timer := 0.0
var detail := TerrainDetail.new()   # sculpted differences and holes (city editor)
var _sculpting := false
var paint := PaintMap.new()   # painted ground (city editor)
var veg: VegPaint             # painted trees and rocks
var _coarse := {}        # Vector2i chunk -> collision body
var _open_cells := {}  # coarse cells a tunnel passes through
var _dirty := {}         # detail tiles changed since the coarse collision was built

## 0 = normal ground, 1 = dark blue map look (MapView3D drives this from the camera distance).
func set_map_blue(v: float) -> void:
	if _mat != null:
		_mat.set_shader_parameter("map_blue", clampf(v, 0.0, 1.0))


func _ready() -> void:
	add_to_group("rival_terrain")
	set_meta("world_limit", 20000.0 * MAP_SCALE)
	_h = _heights()
	CityPort.level_coast(self)   # the coast streets stay at city height
	CityRelief.apply(self)   # the hills of the city
	detail.load_all()   # sculpted tiles of the city project
	paint.load_all()
	var simg := Image.new()
	simg.load_png_from_buffer(FileAccess.get_file_as_bytes("res://world/maps/rival/splat.png.bin"))
	_mat = ShaderMaterial.new()
	_mat.shader = load("res://world/maps/rival/rival_terrain.gdshader")
	_mat.set_shader_parameter("splat", ImageTexture.create_from_image(simg))
	_mat.set_shader_parameter("albedo_arr", load("res://assets/terrain/terrain_albedo.jpg"))
	_mat.set_shader_parameter("normal_arr", load("res://assets/terrain/terrain_normal.jpg"))
	_add_maps()
	detail.attach(_mat, TW, TH)
	paint.attach(_mat, TW, TH)
	print("RivalTerrain: heightmap loaded, building...")
	_add_sea()
	_spawn()
	_add_districts()   # not awaited: the rest of the map is set up meanwhile
	var lod := TerrainLOD.new()
	lod.material = _mat
	lod.height_fn = height_at
	add_child(lod)
	_build_coarse()
	if not Engine.is_editor_hint():
		var eroads := RoadBuilder.new()
		eroads.setup(self)
		add_child(eroads)   # before the vegetation: its mask keeps trees off the roads
		add_child(PlacedAssets.new())
		add_child(CityProjectPanel.new())
		var trees := TreeSystem.new()
		trees.name = "Trees"
		trees.setup(height_at, simg, Vector2(_x0, _z0), PXM, Vector2i(TW, TH))
		add_child(trees)
		var grass := GrassSystem.new()
		grass.name = "Grass"
		grass.setup(height_at, simg, Vector2(_x0, _z0), PXM, Vector2i(TW, TH))
		add_child(grass)
		var props := ScatterSystem.new()
		props.name = "Scatter"
		props.setup(height_at)
		add_child(props)
		veg = VegPaint.new()
		veg.setup(height_at, trees, props)
		add_child(veg)
	if Engine.is_editor_hint():
		print("RivalTerrain: land near the centre is at ", _land_point(), " - put the editor camera there (Perspective > Settings: Z Far = 60000)")

## One district after the other, each spread over frames.
func _add_districts() -> void:
	var spread := not Engine.is_editor_hint()
	for area in DISTRICTS:
		var district: Node3D = AirportDistrict.new() if area == "area1" else CityDistrict.new()
		district.name = DISTRICTS[area]
		if area == "area3" or area == "area4":
			district.plan_file = CityProject.PLAN_PATH % area
		district.spread = spread
		if spread:
			_built[area] = _signature(area)
		add_child(district)
		if spread and not district.is_built:
			await district.district_built
	# grass and bushes made before the streets existed are generated again without them
	var city := Rect2(Vector2(DistrictMask.city_rect.position) * 4.0, Vector2(DistrictMask.city_rect.size) * 4.0)
	refresh_vegetation(city, false)
	map_is_ready = true
	map_ready.emit()

## Height (32 bit, read texel by texel) and normal textures for the LOD shader.
func _add_maps() -> void:
	var himg := Image.create_from_data(TW, TH, false, Image.FORMAT_RF, _h.to_byte_array())
	var nb := _normals()
	var nimg := Image.create_from_data(TW, TH, false, Image.FORMAT_RG8, nb)
	nimg.generate_mipmaps()
	_mat.set_shader_parameter("height_map", ImageTexture.create_from_image(himg))
	_mat.set_shader_parameter("normal_map", ImageTexture.create_from_image(nimg))
	_mat.set_shader_parameter("map_origin", Vector2(_x0, _z0))
	_mat.set_shader_parameter("texel_m", PXM)

const HEIGHT_SRC := "res://world/maps/rival/height_d16.bin"   # 10 cm steps, stored as differences (small)

## Full float heights are rebuilt on the first run, then cached in user://.
func _heights() -> PackedFloat32Array:
	var path := "user://baked/rival/height_s60_%s.bin" % FileAccess.get_md5(HEIGHT_SRC)
	if FileAccess.file_exists(path):
		var cached := _unpack(path, TW * TH * 4)
		if cached.size() == TW * TH * 4:
			return cached.to_float32_array()
	var d := _unpack(HEIGHT_SRC, TW * TH * 2)
	var col := PackedInt32Array()
	col.resize(TW)
	var out := PackedFloat32Array()
	out.resize(TW * TH)
	for y in TH:
		var acc := 0
		for x in TW:
			var i := y * TW + x
			col[x] += d.decode_s16(i * 2)
			acc += col[x]
			out[i] = acc * 0.1 * MAP_SCALE
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_buffer(out.to_byte_array().compress(FileAccess.COMPRESSION_GZIP))
		f.close()
	return out

## Normals are baked from the heights on the first run, then cached in user://.
func _normals() -> PackedByteArray:
	var path := "user://baked/rival/normal_s60_%s_r%d.bin" % [FileAccess.get_md5(HEIGHT_SRC), CityRelief.VERSION]
	if FileAccess.file_exists(path):
		var cached := _unpack(path, TW * TH * 2)
		if cached.size() == TW * TH * 2:
			return cached
	var rows := []
	rows.resize(TH)
	var task := WorkerThreadPool.add_group_task(_normal_row.bind(rows), TH)
	WorkerThreadPool.wait_for_group_task_completion(task)
	var out := PackedByteArray()
	for row in rows:
		out.append_array(row)
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_buffer(out.compress(FileAccess.COMPRESSION_GZIP))
		f.close()
	return out

func _normal_row(y: int, rows: Array) -> void:
	var row := PackedByteArray()
	row.resize(TW * 2)
	for x in TW:
		var gx := (hat(x + 1, y) - hat(x - 1, y)) / (2.0 * PXM)
		var gz := (hat(x, y + 1) - hat(x, y - 1)) / (2.0 * PXM)
		var k := 127.5 / sqrt(gx * gx + gz * gz + 1.0)
		row[x * 2] = int(128.0 - gx * k)
		row[x * 2 + 1] = int(128.0 - gz * k)
	rows[y] = row

func _unpack(path: String, size: int) -> PackedByteArray:
	return FileAccess.get_file_as_bytes(path).decompress(size, FileAccess.COMPRESSION_GZIP)

func hat(x: int, y: int) -> float:
	return _h[clampi(y, 0, TH - 1) * TW + clampi(x, 0, TW - 1)]

func height_at(x: float, z: float) -> float:
	var u := clampf((x - _x0) / PXM, 0.0, TW - 1.001)
	var v := clampf((z - _z0) / PXM, 0.0, TH - 1.001)
	var i := int(u)
	var j := int(v)
	var fu := u - i
	var fv := v - j
	var a := _h[j * TW + i]
	var b := _h[j * TW + i + 1]
	var c := _h[(j + 1) * TW + i]
	var d := _h[(j + 1) * TW + i + 1]
	var out := lerpf(lerpf(a, b, fu), lerpf(c, d, fu), fv)
	return out if detail.heights.is_empty() else out + detail.at(u, v)

# ───────────── sculpting (city editor) ─────────────
func node_of(p: Vector2) -> Vector2i:
	return Vector2i(floori((p.x - _x0) / PXM * FS), floori((p.y - _z0) / PXM * FS))

func node_max() -> Vector2i:
	return Vector2i((TW - 2) * FS, (TH - 2) * FS)

func node_pos(gx: int, gz: int) -> Vector2:
	return Vector2(_x0 + gx * PXM / FS, _z0 + gz * PXM / FS)

func node_base(gx: int, gz: int) -> float:
	var i := gx / FS
	var j := gz / FS
	var fu := float(gx % FS) / FS
	var fv := float(gz % FS) / FS
	return lerpf(lerpf(hat(i, j), hat(i + 1, j), fu), lerpf(hat(i, j + 1), hat(i + 1, j + 1), fu), fv)

func node_height(gx: int, gz: int) -> float:
	return node_base(gx, gz) + detail.node(gx, gz)

## Stops the tile workers: they read the heights that are about to change.
func sculpt_begin() -> void:
	_sculpting = true
	for key in _tiles.keys():
		var t: Dictionary = _tiles[key]
		if t.has("task"):
			WorkerThreadPool.wait_for_task_completion(t["task"])
			_tiles.erase(key)

func sculpt_end() -> void:
	_sculpting = false
	_timer = 0.0

## Tiles that were edited (or undone): their 2 m collision is built again.
func terrain_changed(keys: Array) -> void:
	for key in keys:
		if veg != null:
			veg.ground_changed(Rect2(node_pos(key.x * FN, key.y * FN), Vector2.ONE * FT * PXM))
		_dirty[key] = true
		if _tiles.has(key):
			var t: Dictionary = _tiles[key]
			if t.has("task"):
				WorkerThreadPool.wait_for_task_completion(t["task"])
			else:
				(t["node"] as Node).queue_free()
			_tiles.erase(key)

## Grass, wild trees and rocks under the rectangle are generated again.
func refresh_vegetation(rect: Rect2, grass_only: bool) -> void:
	if not rect.has_area():
		return
	for n in (["Grass"] if grass_only else ["Grass", "Trees", "Scatter"]):
		var system := get_node_or_null(n)
		if system != null:
			system.refresh(rect)

# ───────────── the city's districts (rebuilt after an edit in the city editor) ─────────────
# areas 1 (airport) and 2 (city) are on; 3 and 4 are still off. All of them:
# {"area1": "Area1Airport", "area2": "Area2City", "area3": "Area3Port", "area4": "Area4Surroundings"}
const DISTRICTS := {"area1": "Area1Airport", "area2": "Area2City"}
var _built := {}     # area -> signature of the plan it was built from

## What the district draws (placed assets and drawn roads are built by their own nodes).
func _signature(area: String) -> int:
	var plan := CityProject.plan(CityProject.PLAN_PATH % area)
	var keys := plan.keys()
	keys.sort()
	var parts: Array = []
	for k in keys:
		if k in ["assets", "eroads"] or (plan[k] is Array and plan[k].is_empty()):
			continue
		parts.append([k, plan[k]])
	return parts.hash()

## Builds again the districts whose plan changed. force = also the ones that lie on the terrain.
func refresh_city(force := false) -> void:
	for area in DISTRICTS:
		var sig := _signature(area)
		var relief: bool = force and area in ["area2", "area4"]
		if sig == _built.get(area) and not relief:
			continue
		var old := get_node_or_null(DISTRICTS[area])
		if old != null:
			remove_child(old)
			old.queue_free()
		var district: Node3D = AirportDistrict.new() if area == "area1" else CityDistrict.new()
		district.name = DISTRICTS[area]
		if area == "area3" or area == "area4":
			district.plan_file = CityProject.PLAN_PATH % area
		add_child(district)
		_built[area] = sig

func coarse_cell(p: Vector2) -> Vector2i:
	return Vector2i(floori((p.x - _x0) / (PXM * STEP)), floori((p.y - _z0) / (PXM * STEP)))

## Cells the tunnels need open: the chunks that changed are built again.
func set_open_cells(cells: Dictionary) -> void:
	if cells == _open_cells:
		return
	var chunks := {}
	for set_ in [cells, _open_cells]:
		for c in set_:
			if cells.has(c) != _open_cells.has(c):
				chunks[Vector2i(c.x / CH, c.y / CH)] = true
	_open_cells = cells
	for c in chunks:
		if _coarse.has(c * CH):
			_coarse_chunk(c.x * CH, c.y * CH)

## The far collision follows the sculpting (called when the editor closes).
func rebuild_coarse() -> void:
	var span := CH * STEP / float(FT)   # tiles per coarse chunk
	var chunks := {}
	for k in _dirty:
		for dy in [-1, 0, 1]:
			for dx in [-1, 0, 1]:
				chunks[Vector2i(floori((k.x + dx) / span), floori((k.y + dy) / span))] = true
	_dirty.clear()
	for c in chunks:
		if _coarse.has(c * CH):
			_coarse_chunk(c.x * CH, c.y * CH)

func _water_at(x: float, z: float) -> float:
	return 0.0 if height_at(x, z) < 0.0 else WaterQuery.NO_WATER

func _add_sea() -> void:
	if Engine.is_editor_hint():   # editor: a flat blue sheet at y = 0 (the real sea needs the running game)
		var pm := PlaneMesh.new()
		pm.size = Vector2(SX * 1.3, SZ * 1.3)
		var wm := StandardMaterial3D.new()
		wm.albedo_color = Color(0.03, 0.2, 0.32, 0.8)
		wm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		var wi := MeshInstance3D.new()
		wi.mesh = pm
		wi.material_override = wm
		add_child(wi)
		return
	WaterQuery.lake_fn = Callable(self, "_water_at")
	var w := IslandWater.new()
	w.name = "RivalWater"
	add_child(w)
	w.build()
	_add_boat()

## One navy boat on the nearest deep water around the city spawn point.
func _add_boat() -> void:
	var from := CityDistrict.city_spawn()
	for ring in range(1, 1500):
		var r := ring * 10.0
		var steps := maxi(16, int(TAU * r / 20.0))
		for k in steps:
			var a := TAU * k / steps
			var x := from.x + cos(a) * r
			var z := from.z + sin(a) * r
			if height_at(x, z) < -2.0 and height_at(x + 6.0, z) < -1.0 and height_at(x - 6.0, z) < -1.0 \
					and height_at(x, z + 6.0) < -1.0 and height_at(x, z - 6.0) < -1.0:
				var boat := NavyBoat.new()
				boat.name = "NavyBoat"
				boat.position = Vector3(x, -0.2, z)
				add_child(boat)
				var calls := BoatSystem.new()
				calls.name = "BoatSystem"
				calls.map = self
				calls.boat = boat
				add_child(calls)
				print("NavyBoat at ", boat.position, " (", int(r), " m from spawn)")
				return

# ───────────── coarse layer ─────────────
func _build_coarse() -> void:
	if Engine.is_editor_hint():
		return
	for cz in range(0, TH / STEP - 1, CH):
		for cx in range(0, TW / STEP - 1, CH):
			_coarse_chunk(cx, cz)
			await get_tree().process_frame

## Vertex = the lowest texel around it (+-STEP): the coarse surface can never poke above the fine one.
func _coarse_vertex(i: int, j: int) -> Vector3:
	var m := 1e9
	for dy in range(-STEP, STEP + 1, 3):
		for dx in range(-STEP, STEP + 1, 3):
			m = minf(m, hat(i * STEP + dx, j * STEP + dy))
	if not detail.lowest.is_empty():
		var low := 0.0
		for ty in range(floori((j * STEP - STEP) / float(FT)), floori((j * STEP + STEP) / float(FT)) + 1):
			for tx in range(floori((i * STEP - STEP) / float(FT)), floori((i * STEP + STEP) / float(FT)) + 1):
				low = minf(low, detail.lowest.get(Vector2i(tx, ty), 0.0))
		m += low
	return Vector3(_x0 + i * PXM * STEP, m - 1.5, _z0 + j * PXM * STEP)

## A coarse cell that covers a hole is left out.
func _cell_open(i: int, j: int) -> bool:
	if _open_cells.has(Vector2i(i, j)):
		return true
	if detail.holes.is_empty():
		return false
	for gz in range(j * STEP * FS, (j + 1) * STEP * FS + 1):
		for gx in range(i * STEP * FS, (i + 1) * STEP * FS + 1):
			if detail.is_hole(gx, gz):
				return true
	return false

func _coarse_chunk(cx: int, cz: int) -> void:
	var w := TW / STEP
	var h := TH / STEP
	var ex := mini(cx + CH, w - 1)
	var ez := mini(cz + CH, h - 1)
	var nx := ex - cx + 1
	var v := PackedVector3Array()
	for j in range(cz, ez + 1):
		for i in range(cx, ex + 1):
			v.append(_coarse_vertex(i, j))
	var faces := PackedVector3Array()
	for j in ez - cz:
		for i in ex - cx:
			if _cell_open(cx + i, cz + j):
				continue
			var p := j * nx + i
			faces.append_array([v[p], v[p + 1], v[p + nx], v[p + 1], v[p + nx + 1], v[p + nx]])
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	var body := StaticBody3D.new()
	var cshape := CollisionShape3D.new()
	cshape.shape = shape
	body.add_child(cshape)
	add_child(body)
	var key := Vector2i(cx, cz)
	if _coarse.has(key):
		(_coarse[key] as Node).queue_free()
	_coarse[key] = body

# ───────────── fine layer (2 m) ─────────────
func _focus() -> Vector3:
	if Engine.is_editor_hint():   # follow the editor 3D camera so the 2 m tiles appear where you are working
		var ei = Engine.get_singleton("EditorInterface")
		var cam_e: Camera3D = ei.get_editor_viewport_3d(0).get_camera_3d()
		return cam_e.global_position if cam_e != null else Vector3.ZERO
	var p := get_tree().get_first_node_in_group("player") as Node3D
	if p != null:
		return p.global_position
	var cam := get_viewport().get_camera_3d()
	return cam.global_position if cam != null else Vector3.ZERO

func _process(delta: float) -> void:
	_timer -= delta
	# collect finished tiles
	for key in _tiles.keys():
		var t: Dictionary = _tiles[key]
		if t.has("task") and WorkerThreadPool.is_task_completed(t["task"]):
			WorkerThreadPool.wait_for_task_completion(t["task"])
			_tiles[key] = _make_tile(key, t["out"])
			return   # one mesh per frame
	if _timer > 0.0 or _sculpting:
		return
	_timer = 0.25
	var f := _focus()
	var span := FT * PXM
	var c0 := Vector2i(floori((f.x + SX * 0.5) / span), floori((f.z + SZ * 0.5) / span))
	var rr := int(ceil(BUILD_R / span)) + 1
	var wanted := []
	for dj in range(-rr, rr + 1):
		for di in range(-rr, rr + 1):
			var k := Vector2i(c0.x + di, c0.y + dj)
			if k.x < 0 or k.y < 0 or k.x >= TW / FT or k.y >= TH / FT:
				continue
			var cx := -SX * 0.5 + (k.x + 0.5) * span
			var cz := -SZ * 0.5 + (k.y + 0.5) * span
			var d := Vector2(cx - f.x, cz - f.z).length()
			if d < BUILD_R + span * 0.5 and not _tiles.has(k):
				wanted.append([d, k])
	wanted.sort_custom(func(a, b): return a[0] < b[0])
	var running := 0
	for t in _tiles.values():
		if t.has("task"):
			running += 1
	for e in wanted:
		if running >= 2:
			break
		var out := {}
		var key: Vector2i = e[1]
		_tiles[key] = {"task": WorkerThreadPool.add_task(_gen_tile.bind(key, out)), "out": out}
		running += 1
	for key in _tiles.keys():   # free far tiles
		var t: Dictionary = _tiles[key]
		if t.has("node"):
			var fk: Vector2i = key
			var cx: float = -SX * 0.5 + (fk.x + 0.5) * span
			var cz: float = -SZ * 0.5 + (fk.y + 0.5) * span
			if Vector2(cx - f.x, cz - f.z).length() > FREE_R + span * 0.5:
				(t["node"] as Node).queue_free()
				_tiles.erase(key)

## The 2 m ground under `pos`, built now. A player put down before the worker thread delivered it landed on the coarse
## layer below and stayed under the hill.
func ensure_ground(pos: Vector3) -> void:
	var span := FT * PXM
	var key := Vector2i(floori((pos.x - _x0) / span), floori((pos.z - _z0) / span))
	if key.x < 0 or key.y < 0 or key.x >= TW / FT or key.y >= TH / FT:
		return
	var t: Dictionary = _tiles.get(key, {})
	if t.has("node"):
		return
	var out := {}
	if t.has("task"):
		WorkerThreadPool.wait_for_task_completion(t["task"])
		out = t["out"]
	else:
		_gen_tile(key, out)
	_tiles[key] = _make_tile(key, out)

func _gen_tile(key: Vector2i, out: Dictionary) -> void:
	var n := FN + 1
	var cs := PXM / FS
	var ox := _x0 + key.x * FT * PXM
	var oz := _z0 + key.y * FT * PXM
	var hh := PackedFloat32Array()
	hh.resize((n + 2) * (n + 2))   # 1-sample border for the normals
	for j in n + 2:
		for i in n + 2:
			hh[j * (n + 2) + i] = height_at(ox + (i - 1) * cs, oz + (j - 1) * cs)
	var col := PackedFloat32Array()
	col.resize(n * n)
	for j in n:
		for i in n:
			col[j * n + i] = hh[(j + 1) * (n + 2) + i + 1]
			if not detail.holes.is_empty() and detail.is_hole(key.x * FN + i, key.y * FN + j):
				col[j * n + i] = NAN   # a hole in the height map shape
	out["c"] = col
	out["ox"] = ox
	out["oz"] = oz

func _make_tile(_key: Vector2i, out: Dictionary) -> Dictionary:
	var body := StaticBody3D.new()
	body.set_meta("surface", "grass")
	var cs := PXM / FS
	var shape := HeightMapShape3D.new()
	shape.map_width = FN + 1
	shape.map_depth = FN + 1
	shape.map_data = out["c"]
	var cshape := CollisionShape3D.new()
	cshape.shape = shape
	cshape.scale = Vector3(cs, 1.0, cs)
	body.add_child(cshape)
	body.position = Vector3(out["ox"] + FN * 0.5 * cs, 0.0, out["oz"] + FN * 0.5 * cs)
	add_child(body)
	return {"node": body}

func _land_point() -> Vector3:
	var best := Vector3.ZERO
	var bd := 1e20
	for j in range(0, TH, 8):
		for i in range(0, TW, 8):
			var y := hat(i, j)
			if y > 3.0:
				var p := Vector3(_x0 + i * PXM, y, _z0 + j * PXM)
				var d := Vector2(p.x, p.z).length_squared()
				if d < bd:
					bd = d
					best = p
	return best

func _spawn() -> void:
	if Engine.is_editor_hint():
		return
	var best := CityDistrict.city_spawn()   # area 2 (city); AirportDistrict.spawn_point() = airport, _land_point() = old centre
	best.y = maxf(height_at(best.x, best.z), best.y)   # the city has hills
	var sp := Node3D.new()
	sp.name = "SpawnPoints"
	add_child(sp)
	for k in 4:
		var m := Marker3D.new()
		m.position = best + Vector3(k * 6.0, 2.0, 0)
		m.add_to_group("spawn_point")
		sp.add_child(m)
