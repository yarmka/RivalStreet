extends RefCounted
## One time: city editor saves made on the 0.8 map (user://city/) are converted to the 0.6 map (user://city_s60/).
## Edits on the district ground move with it (same as the plans); edits elsewhere follow the shrunk terrain (x 0.75).
## The old file is only read. Made by tools/shrink_map_75.py's numbers.

const OLD_FILE := "user://city/city.rscity"
const NEW_DIR := "user://city_s60/"
const NEW_FILE := NEW_DIR + "city.rscity"
const DONE := NEW_DIR + "migrated"   # so that "back to original" does not bring the old edits again
const K := 0.75
const P := 27200.0 / 3072.0
const SHIFT := Vector2(-590.0 * P + 3400.0, -217.0 * P + 3200.0)
const NODE_SHIFT := Vector2i(2950, 1085)
const OLD_ORIGIN := Vector2(-13600.0 + P * 0.5, -12800.0 + P * 0.5)
const NEW_ORIGIN := Vector2(-10200.0 + P * 0.5, -9600.0 + P * 0.5)
const N := 80
const ZONE := "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAB8AAAAAAAAAAAAAAAAAAAAAHwAAAAAAAAAAAAAAAAAAAAA/AAAAAAAAAAAAAAAAAAAAAP+fAQAAAAAAAAAAAAAAAAAA//9/AAAAAAAAAAAAAAAAAAD///8DAAAAAAAAAAAAAAAAAP///wcAAAAAAAAAAAAAAAAA////BwAAAAAAAAAAAAAAAAD///8PAAAAAAAAAAAAAAAAAP///x8AAAAAAAAAAAAAAAAA/v//HwAAAAAAAAAAAAAAAAD+//8/AAAAAAAAAAAAAAAAAP////8BAAAAAAAAAAAAAAD8/////wMAAAAAAAAAAAAAAP//////BwAAAAAAAAAAAACA//////8HAAAAAAAAAAAAAID//////w8AAAAAAAAAAAAAgP//////HwAAAAAAAAAAAACA//////9/AAAAAAAAAAAAAID//////38AAAAAAAAAAAAAgP///////wAAAAAAAAAAAACA////////AAAAAAAAAAAAAID///////8AAAAAAAAAAAAAgP///////wAAAAAAAAAAAACA//////9/AAAAAAAAAAAAAID//////38AAAAAAAAAAAAAgP///////wAAAAAAAAAAAAAA////////AAAAAAAAAAAAAAD+//////8AAAAAAAAAAAAAAPz//////wAAAAAAAAAAAAAA+P//////AAAAAAAAAAAAAAD4//////8AAAAAAAAAAAAAAPj//////wAAAAAAAAAAAAAA8P//////AAAAAAAAAAAAAADg//////8AAAAAAAAAAAAAAOD//////wAAAAAAAAAAAAAA4P//////AAAAAAAAAAAAAADA//////8AAAAAAAAAAAAAAMD/////fwAAAAAAAAAAAAAAgP////8/AAAAAAAAAAAAAAAA/gDg/x8AAAAAAAAAAAAAAAAAAMD/DwAAAAAAAAAAAAAAAAAAgP8HAAAAAAAAAAAAAAAAAAAA/wcAAAAAAAAAAAAAAAAAAAD8AwAAAAAAAAAAAAAAAAAAAOABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=="   # 136 x 128 cells of 200 m (old map): 1 = district ground

static var _zone := PackedByteArray()


static func run() -> void:
	if FileAccess.file_exists(DONE) or FileAccess.file_exists(NEW_FILE) or not FileAccess.file_exists(OLD_FILE):
		return
	var raw := FileAccess.get_file_as_bytes(OLD_FILE)
	if raw.size() < 18 or raw[0] != 0x1f or raw[1] != 0x8b:
		return
	var doc = JSON.parse_string(raw.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP).get_string_from_utf8())
	if not (doc is Dictionary) or doc.get("format", "") != "rscity" or not (doc.get("areas") is Dictionary):
		return
	convert_doc(doc)
	DirAccess.make_dir_recursive_absolute(NEW_DIR)
	var f := FileAccess.open(NEW_FILE, FileAccess.WRITE)
	if f == null:
		return
	f.store_buffer(JSON.stringify(doc, "", false, true).to_utf8_buffer().compress(FileAccess.COMPRESSION_GZIP))
	var ok := f.get_error() == OK
	f.close()
	if ok:
		var m := FileAccess.open(DONE, FileAccess.WRITE)
		if m != null:
			m.store_string("1")
		print("CityMigrate75: old city edits converted")


static func convert_doc(doc: Dictionary) -> void:
	for area in doc["areas"].values():
		area["meta"] = _walk(area["meta"])
		for cat: String in area["items"]:
			for e: Dictionary in area["items"][cat]:
				var v = e["v"]
				if cat == "assets":          # [id, x, y, z, ...]
					var at := Vector2(v[1], v[3])
					var to := move(at)
					if not in_zone(at):
						v[2] = float(v[2]) * K
					v[1] = to.x
					v[3] = to.y
				elif cat == "special":       # [name, x, z, ...]
					var to := move(Vector2(v[1], v[2]))
					v[1] = to.x
					v[2] = to.y
				elif cat == "eroads":
					var pts: Array = v["pts"]
					var inside: bool = not pts.is_empty() and in_zone(Vector2(pts[0][0], pts[0][1]))
					v["pts"] = _walk(pts)
					if not inside:
						var ys := []
						for y in v.get("ys", []):
							ys.append(float(y) * K)
						v["ys"] = ys
				else:
					e["v"] = _walk(v)
	doc["terrain"] = _tiles(doc.get("terrain", {}), ["h", "o"])
	var paint: Dictionary = doc.get("paint", {})
	if paint.has("g"):
		paint["g"] = _tiles(paint["g"], ["m", "k", "v"])
	if paint.has("veg"):
		var cells := {}
		for list: Array in paint["veg"].values():
			for e: Array in list:          # [kind, x, z, scale, yaw]
				var to := move(Vector2(e[1], e[2]))
				e[1] = to.x
				e[2] = to.y
				var key := "%d,%d" % [floori(to.x / 64.0), floori(to.y / 64.0)]
				if not cells.has(key):
					cells[key] = []
				cells[key].append(e)
		paint["veg"] = cells


static func in_zone(p: Vector2) -> bool:
	if _zone.is_empty():
		_zone = Marshalls.base64_to_raw(ZONE)
	var c := floori((p.x + 13600.0) / 200.0)
	var r := floori((p.y + 12800.0) / 200.0)
	if c < 0 or r < 0 or c >= 136 or r >= 128:
		return false
	var i := r * 136 + c
	return (_zone[i >> 3] >> (i & 7)) & 1 == 1


static func move(p: Vector2) -> Vector2:
	return p + SHIFT if in_zone(p) else p * K


## Every list that starts with two big numbers is a point (colours are all below 2).
static func _walk(v: Variant) -> Variant:
	if v is Dictionary:
		var d := {}
		for k in v:
			d[k] = _walk(v[k])
		return d
	if v is Array:
		if v.size() >= 2 and (v[0] is float or v[0] is int) and (v[1] is float or v[1] is int) \
				and maxf(absf(v[0]), absf(v[1])) > 2.0:
			var to := move(Vector2(v[0], v[1]))
			var out: Array = v.duplicate()
			out[0] = to.x
			out[1] = to.y
			return out
		var list := []
		for x in v:
			list.append(_walk(x))
		return list
	return v


## Sculpted / painted tiles (80 x 80 nodes, 5 nodes per height texel). "h" is float32 metres, the rest bytes.
static func _tiles(src: Dictionary, channels: Array) -> Dictionary:
	var made := {}   # Vector2i -> {channel: array}
	var step := P / 5.0
	for name_: String in src:
		var parts := name_.split(",")
		var base := Vector2i(int(parts[0]), int(parts[1])) * N
		var data := {}
		for c: String in channels:
			if src[name_].has(c):
				var bytes := Marshalls.base64_to_raw(src[name_][c]).decompress(N * N * (4 if c == "h" else 1), FileAccess.COMPRESSION_GZIP)
				data[c] = bytes.to_float32_array() if c == "h" else bytes
		var mid := OLD_ORIGIN + Vector2(base + Vector2i(N / 2, N / 2)) * step
		var inside := in_zone(mid)
		var lo := base - NODE_SHIFT
		var hi := lo + Vector2i(N - 1, N - 1)
		if not inside:
			lo = Vector2i((((OLD_ORIGIN + Vector2(base) * step) * K - NEW_ORIGIN) / step).floor())
			hi = Vector2i((((OLD_ORIGIN + Vector2(base + Vector2i(N, N)) * step) * K - NEW_ORIGIN) / step).ceil())
		for gz in range(lo.y, hi.y + 1):
			for gx in range(lo.x, hi.x + 1):
				var at := Vector2i(gx, gz) + NODE_SHIFT - base
				if not inside:
					at = Vector2i((((NEW_ORIGIN + Vector2(gx, gz) * step) / K - OLD_ORIGIN) / step).round()) - base
				if at.x < 0 or at.y < 0 or at.x >= N or at.y >= N:
					continue
				var from := at.y * N + at.x
				var key := Vector2i(floori(gx / 80.0), floori(gz / 80.0))
				var to := (gz - key.y * N) * N + gx - key.x * N
				for c: String in data:
					var value = data[c][from]
					if value == 0:
						continue
					if not made.has(key):
						made[key] = {}
					if not made[key].has(c):
						var empty = PackedFloat32Array() if c == "h" else PackedByteArray()
						empty.resize(N * N)
						made[key][c] = empty
					var arr = made[key][c]
					arr[to] = value * K if c == "h" and not inside else value
					made[key][c] = arr
	var out := {}
	for key: Vector2i in made:
		var tile := {}
		for c: String in channels:
			var arr = made[key].get(c)
			if arr == null:
				if c == "o":
					continue
				arr = PackedFloat32Array() if c == "h" else PackedByteArray()
				arr.resize(N * N)
			var bytes: PackedByteArray = arr.to_byte_array() if c == "h" else arr
			tile[c] = Marshalls.raw_to_base64(bytes.compress(FileAccess.COMPRESSION_GZIP))
		out["%d,%d" % [key.x, key.y]] = tile
	return out
