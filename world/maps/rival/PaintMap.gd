extends RefCounted
## City editor, section 6: the painted ground. Per cell of the sculpting grid (about 1.8 m):
##   m = material id (0 = not painted), k = how much it covers, v = vegetation (0 natural, 1 cleared, 2..255 painted grass).
## Kept only for painted tiles. Saved in the city project under "paint".

const Project = preload("res://world/editor/CityProject.gd")
const Library = preload("res://world/editor/AssetLibrary.gd")
const DistrictMask = preload("res://world/maps/rival/area1/DistrictMask.gd")
const N := 80
const MAX_TILES := 512
const CUSTOM_FIRST := 7    # material ids 1..6 are built in, 7..14 come from city_assets/textures
const CUSTOM_MAX := 8
const CUSTOM_PX := 512

var tiles := {}            # Vector2i -> {"m": PackedByteArray, "k": PackedByteArray, "v": PackedByteArray}
var _layer := {}
var _index: Image
var _index_tex: ImageTexture
var _array: Texture2DArray
var _custom: Texture2DArray
var _mat: ShaderMaterial


func load_all() -> void:
	tiles.clear()
	DistrictMask.veg = {}
	for key in Project.paint_keys("g"):
		var k: PackedStringArray = String(key).split(",")
		var tile := Vector2i(int(k[0]), int(k[1]))
		_decode(tile, Project.paint_value("g", key, {}))
	publish(tiles.keys())


func attach(mat: ShaderMaterial, w: int, d: int) -> void:
	_mat = mat
	_index = Image.create(w / 16, d / 16, false, Image.FORMAT_RF)
	_index_tex = ImageTexture.create_from_image(_index)
	_mat.set_shader_parameter("paint_index", _index_tex)
	var ids: Array = Project.paint_value("meta", "tex", [])
	for i in ids.size():
		_load_custom(i, String(ids[i]))
	if not tiles.is_empty():
		upload(tiles.keys())


func room_for(keys: Array) -> bool:
	var need := 0
	for k in keys:
		if not tiles.has(k):
			need += 1
	return tiles.size() + need <= MAX_TILES


func ensure(key: Vector2i) -> void:
	if tiles.has(key):
		return
	var t := {}
	for c in ["m", "k", "v"]:
		var a := PackedByteArray()
		a.resize(N * N)
		t[c] = a
	tiles[key] = t


## [material, cover, vegetation] of a fine node.
func get_node_value(gx: int, gz: int) -> Vector3i:
	var key := Vector2i(floori(gx / 80.0), floori(gz / 80.0))
	var t = tiles.get(key)
	if t == null:
		return Vector3i.ZERO
	var at := (gz - key.y * N) * N + gx - key.x * N
	return Vector3i(t["m"][at], t["k"][at], t["v"][at])


## The tile must exist (ensure).
func set_node_value(gx: int, gz: int, value: Vector3i) -> void:
	var key := Vector2i(floori(gx / 80.0), floori(gz / 80.0))
	var at := (gz - key.y * N) * N + gx - key.x * N
	var t: Dictionary = tiles[key]
	var m: PackedByteArray = t["m"]
	var k: PackedByteArray = t["k"]
	var v: PackedByteArray = t["v"]
	m[at] = value.x
	k[at] = value.y
	v[at] = value.z
	t["m"] = m
	t["k"] = k
	t["v"] = v


## Hands the vegetation bytes to the grass / tree / rock threads (a new dictionary every time).
func publish(keys: Array) -> void:
	var veg: Dictionary = DistrictMask.veg.duplicate()
	for key in keys:
		if tiles.has(key):
			veg[key] = (tiles[key]["v"] as PackedByteArray).duplicate()
		else:
			veg.erase(key)
	DistrictMask.veg = veg


# ───────────── project ─────────────
## The stored form of a tile ({} = not painted). Also the undo snapshot.
func snapshot(key: Vector2i) -> Dictionary:
	if not tiles.has(key):
		return {}
	var t: Dictionary = tiles[key]
	if t["m"].count(0) == N * N and t["v"].count(0) == N * N:
		return {}
	var out := {}
	for c in ["m", "k", "v"]:
		out[c] = Marshalls.raw_to_base64((t[c] as PackedByteArray).compress(FileAccess.COMPRESSION_GZIP))
	return out


## Writes the tile as it is now into the project.
func store(key: Vector2i) -> void:
	Project.set_paint("g", "%d,%d" % [key.x, key.y], snapshot(key))


func restore(key: Vector2i, value: Dictionary) -> void:
	tiles.erase(key)
	_decode(key, value)
	Project.set_paint("g", "%d,%d" % [key.x, key.y], value)
	publish([key])


func _decode(key: Vector2i, value: Dictionary) -> void:
	if not value.has("m"):
		return
	var t := {}
	for c in ["m", "k", "v"]:
		var a := Marshalls.base64_to_raw(value[c]).decompress(N * N, FileAccess.COMPRESSION_GZIP)
		if a.size() != N * N:
			return
		t[c] = a
	tiles[key] = t


# ───────────── custom textures ─────────────
## Material id of a texture asset, -1 when all slots are taken or the file cannot be read.
func custom_id(asset: String) -> int:
	var ids: Array = Project.paint_value("meta", "tex", [])
	var at := ids.find(asset)
	if at >= 0:
		return CUSTOM_FIRST + at
	if ids.size() >= CUSTOM_MAX or not _load_custom(ids.size(), asset):
		return -1
	ids = ids.duplicate()
	ids.append(asset)
	Project.set_paint("meta", "tex", ids)
	return CUSTOM_FIRST + ids.size() - 1


func _load_custom(slot: int, asset: String) -> bool:
	var e := Library.find(asset)
	if e.is_empty() or slot >= CUSTOM_MAX:
		return false
	var img: Image = null
	if e["source"] == "user":
		img = Image.load_from_file(e["path"])
	else:
		var tex := load(e["path"]) as Texture2D
		if tex != null:
			img = tex.get_image()
	if img == null or (img.is_compressed() and img.decompress() != OK):
		return false
	img.convert(Image.FORMAT_RGBA8)
	img.resize(CUSTOM_PX, CUSTOM_PX)
	img.generate_mipmaps()
	if _custom == null:
		var blank := Image.create(CUSTOM_PX, CUSTOM_PX, true, Image.FORMAT_RGBA8)
		var all: Array[Image] = []
		for i in CUSTOM_MAX:
			all.append(blank)
		_custom = Texture2DArray.new()
		_custom.create_from_images(all)
		_mat.set_shader_parameter("paint_custom", _custom)
	_custom.update_layer(img, slot)
	return true


# ───────────── shader textures ─────────────
## 81 x 81: the tile plus the first row / column of the next ones. R = material, G = cover.
func _image(key: Vector2i) -> Image:
	var data := PackedByteArray()
	data.resize(81 * 81 * 2)
	for dz in 2:
		for dx in 2:
			var t = tiles.get(key + Vector2i(dx, dz))
			if t == null:
				continue
			var m: PackedByteArray = t["m"]
			var k: PackedByteArray = t["k"]
			for j in (1 if dz == 1 else N):
				for i in (1 if dx == 1 else N):
					var p := ((dz * N + j) * 81 + dx * N + i) * 2
					data[p] = m[j * N + i]
					data[p + 1] = k[j * N + i]
	return Image.create_from_data(81, 81, false, Image.FORMAT_RG8, data)


func upload(keys: Array) -> void:
	if _mat == null or keys.is_empty():
		return
	if _array == null:
		var blank := Image.create(81, 81, false, Image.FORMAT_RG8)
		var all: Array[Image] = []
		for i in MAX_TILES:
			all.append(blank)
		_array = Texture2DArray.new()
		_array.create_from_images(all)
		_mat.set_shader_parameter("paint_tiles", _array)
		_mat.set_shader_parameter("use_paint", true)
	var added := false
	for key in keys:
		if key.x < 0 or key.y < 0 or key.x >= _index.get_width() or key.y >= _index.get_height():
			continue
		if not _layer.has(key):
			if not tiles.has(key) or _layer.size() >= MAX_TILES:
				continue
			_layer[key] = _layer.size()
			_index.set_pixel(key.x, key.y, Color(_layer[key] + 1, 0, 0))
			added = true
		_array.update_layer(_image(key), _layer[key])
	if added:
		_index_tex.update(_index)
