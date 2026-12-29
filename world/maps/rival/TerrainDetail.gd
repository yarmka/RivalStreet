extends RefCounted
## City editor, section 5: the sculpted part of the terrain. A difference added on top of the baked heights, on the
## fine grid (FS nodes per texel, about 1.8 m), kept only for edited tiles (the same tiles as the 2 m collision).
## Also the holes (cave / tunnel openings). Saved in the city project under "terrain".

const Project = preload("res://world/editor/CityProject.gd")
const N := 80              # fine nodes per tile side (RivalTerrain.FN)
const FS := 5.0
const MAX_TILES := 512     # layers of the shader's texture

var heights := {}          # Vector2i -> PackedFloat32Array (N * N), the difference in metres
var holes := {}            # Vector2i -> PackedByteArray (N * N), 1 = hole
var lowest := {}           # Vector2i -> smallest difference in the tile (never above 0)
var _layer := {}           # Vector2i -> layer in the texture array
var _index: Image
var _index_tex: ImageTexture
var _array: Texture2DArray
var _mat: ShaderMaterial


func load_all() -> void:
	for key in Project.terrain_keys():
		var k: PackedStringArray = String(key).split(",")
		_decode(Vector2i(int(k[0]), int(k[1])), Project.terrain_value(key))


func attach(mat: ShaderMaterial, w: int, d: int) -> void:
	_mat = mat
	_index = Image.create(w / 16, d / 16, false, Image.FORMAT_RF)
	_index_tex = ImageTexture.create_from_image(_index)
	_mat.set_shader_parameter("detail_index", _index_tex)
	if not heights.is_empty():
		upload(heights.keys())


func room_for(keys: Array) -> bool:
	var need := 0
	for k in keys:
		if not heights.has(k):
			need += 1
	return heights.size() + need <= MAX_TILES


func ensure(key: Vector2i) -> void:
	if heights.has(key):
		return
	var h := PackedFloat32Array()
	h.resize(N * N)
	heights[key] = h
	lowest[key] = 0.0


## Difference at fine node (gx, gz).
func node(gx: int, gz: int) -> float:
	var key := Vector2i(floori(gx / 80.0), floori(gz / 80.0))
	var h = heights.get(key)
	return h[(gz - key.y * N) * N + gx - key.x * N] if h != null else 0.0


## Difference at texel coordinates (u, v), bilinear on the fine grid.
func at(u: float, v: float) -> float:
	var x := u * FS
	var z := v * FS
	var i := int(x)
	var j := int(z)
	var fx := x - i
	return lerpf(lerpf(node(i, j), node(i + 1, j), fx), lerpf(node(i, j + 1), node(i + 1, j + 1), fx), z - j)


func is_hole(gx: int, gz: int) -> bool:
	var key := Vector2i(floori(gx / 80.0), floori(gz / 80.0))
	var o = holes.get(key)
	return o != null and o[(gz - key.y * N) * N + gx - key.x * N] != 0


func set_node(gx: int, gz: int, diff: float, hole: int) -> void:
	var key := Vector2i(floori(gx / 80.0), floori(gz / 80.0))
	var at_ := (gz - key.y * N) * N + gx - key.x * N
	var h: PackedFloat32Array = heights[key]
	h[at_] = diff
	heights[key] = h
	lowest[key] = minf(lowest[key], diff)
	if hole >= 0:
		if not holes.has(key):
			if hole == 0:
				return
			var empty := PackedByteArray()
			empty.resize(N * N)
			holes[key] = empty
		var o: PackedByteArray = holes[key]
		o[at_] = hole
		holes[key] = o


# ───────────── project ─────────────
## The stored form of a tile ({} = not edited). Also the undo snapshot.
func snapshot(key: Vector2i) -> Dictionary:
	if not heights.has(key):
		return {}
	var out := {"h": Marshalls.raw_to_base64((heights[key] as PackedFloat32Array).to_byte_array().compress(FileAccess.COMPRESSION_GZIP))}
	if holes.has(key) and (holes[key] as PackedByteArray).count(1) > 0:
		out["o"] = Marshalls.raw_to_base64((holes[key] as PackedByteArray).compress(FileAccess.COMPRESSION_GZIP))
	return out


func restore(key: Vector2i, value: Dictionary) -> void:
	heights.erase(key)
	holes.erase(key)
	lowest.erase(key)
	_decode(key, value)
	Project.set_terrain("%d,%d" % [key.x, key.y], value)


func _decode(key: Vector2i, value: Dictionary) -> void:
	if not value.has("h"):
		return
	var h := Marshalls.base64_to_raw(value["h"]).decompress(N * N * 4, FileAccess.COMPRESSION_GZIP).to_float32_array()
	if h.size() != N * N:
		return
	heights[key] = h
	var low := 0.0
	for x in h:
		low = minf(low, x)
	lowest[key] = low
	if value.has("o"):
		holes[key] = Marshalls.base64_to_raw(value["o"]).decompress(N * N, FileAccess.COMPRESSION_GZIP)


# ───────────── shader textures ─────────────
## Layer of a tile = its N * N nodes plus the first row / column of the next tiles.
func _image(key: Vector2i) -> Image:
	var data := PackedFloat32Array()
	data.resize(81 * 81 * 2)
	var gx := key.x * N
	var gz := key.y * N
	for j in 81:
		for i in 81:
			var p := (j * 81 + i) * 2
			data[p] = node(gx + i, gz + j)
			data[p + 1] = 1.0 if is_hole(gx + i, gz + j) else 0.0
	return Image.create_from_data(81, 81, false, Image.FORMAT_RGF, data.to_byte_array())


func upload(keys: Array) -> void:
	if _mat == null:
		return
	if _array == null:
		var blank := Image.create(81, 81, false, Image.FORMAT_RGF)
		var all: Array[Image] = []
		for i in MAX_TILES:
			all.append(blank)
		_array = Texture2DArray.new()
		_array.create_from_images(all)
		_mat.set_shader_parameter("detail", _array)
		_mat.set_shader_parameter("use_detail", true)
	var added := false
	for key in keys:
		if key.x < 0 or key.y < 0 or key.x >= _index.get_width() or key.y >= _index.get_height():
			continue
		if not _layer.has(key):
			if _layer.size() >= MAX_TILES:
				continue
			_layer[key] = _layer.size()
			_index.set_pixel(key.x, key.y, Color(_layer[key] + 1, 0, 0))
			added = true
		_array.update_layer(_image(key), _layer[key])
	if added:
		_index_tex.update(_index)
