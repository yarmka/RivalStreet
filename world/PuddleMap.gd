extends RefCounted
## The puddle basin map: where does water REALLY collect? Built once per map (and once per weather start) by scanning the whole ground height field.
## For every cell (3-4 m) the ground height is sampled; a cell is a BASIN where it lies lower than its surroundings (the average height of the
## 9 m and of the 21 m neighbourhood minus its own height). Water collects there first and spreads outwards while the rain goes on; on ordinary
## flat ground (streets, plazas, grass) small puddles appear only in heavy rain, so puddles are neither random nor limited to a few spots.
##
## The result is one RGBA8 texture:  R = basin amount 0..1,  G / B = ground height (16 bit, H_MIN .. H_MIN + H_RANGE), A = 255.
## world/surface_weather.gdshader reads it for the picture, world/PuddleQuery.gd reads the SAME image for the splashes (CPU).
## Sources of the height: the new city (NewCity.height_at) or the mountain forest (ForestCore.height_at). Anything else: no map (ready stays
## false) and the puddles fall back to the plain noise blobs.

const _NewCity = preload("res://world/city2/NewCity.gd")

const H_MIN: float = -60.0
const H_RANGE: float = 220.0
const GROUND_TOL: float = 1.3          # a surface farther than this above / below the ground level (roofs, crate tops, bridges) gets no puddle

static var ready: bool = false
static var baking: bool = false
static var failed: bool = false
static var img: Image = null
static var tex: ImageTexture = null
static var rx0: float = 0.0
static var rz0: float = 0.0
static var cell: float = 3.0
static var gw: int = 0
static var gh: int = 0
static var _kind: String = ""


static func reset() -> void:
	ready = false
	baking = false
	failed = false
	img = null
	tex = null


## Which map is loaded and where is its ground? {} when nothing is known. Keys: kind, x0, z0, x1, z1, ox, oz, oy, node, water.
static func pick_source(tree: SceneTree) -> Dictionary:
	if _NewCity.active:
		var ox: float = 0.0
		var oz: float = 0.0
		var oy: float = 0.0
		var cr: Node = tree.root.find_child("CityRoot", true, false)
		if cr is Node3D:
			ox = (cr as Node3D).global_position.x
			oz = (cr as Node3D).global_position.z
			oy = (cr as Node3D).global_position.y
		return {"kind": "city", "x0": -450.0 + ox, "z0": -337.5 + oz, "x1": 450.0 + ox, "z1": 337.5 + oz, "ox": ox, "oz": oz, "oy": oy, "node": null, "water": _NewCity.WATER_Y + oy + 0.05}
	return {}


## True when the baked map belongs to another map than the one loaded now (the player changed the map): it must be built again.
static func is_stale(tree: SceneTree) -> bool:
	if not ready:
		return false
	var src: Dictionary = pick_source(tree)
	return src.is_empty() or String(src["kind"]) != _kind or absf(float(src["x0"]) - rx0) > 0.5 or absf(float(src["z0"]) - rz0) > 0.5


static func _ground(src: Dictionary, x: float, z: float) -> float:
	var ox: float = float(src["ox"])
	var oz: float = float(src["oz"])
	var oy: float = float(src["oy"])
	if String(src["kind"]) == "city":
		return _NewCity.height_at(x - ox, z - oz) + oy
	var node: Object = src["node"]
	if node == null or not is_instance_valid(node):
		return 0.0
	return float(node.call("height_at", x - ox, z - oz)) + oy


## Builds the map in small pieces (one piece per frame): about 70 000 height samples, two blurs, one image.
static func bake(tree: SceneTree) -> void:
	if ready or baking or failed:
		return
	baking = true
	var src: Dictionary = pick_source(tree)
	if src.is_empty():
		failed = true
		baking = false
		return
	var x0: float = src["x0"]
	var z0: float = src["z0"]
	var x1: float = src["x1"]
	var z1: float = src["z1"]
	var c: float = maxf(3.0, maxf(x1 - x0, z1 - z0) / 300.0)
	var w: int = int(ceil((x1 - x0) / c)) + 1
	var h: int = int(ceil((z1 - z0) / c)) + 1
	var hs := PackedFloat32Array()
	hs.resize(w * h)
	var n: int = 0
	for j in h:
		var z: float = z0 + float(j) * c
		for i in w:
			hs[j * w + i] = _ground(src, x0 + float(i) * c, z)
			n += 1
			if n % 2500 == 0:
				await tree.process_frame
	await tree.process_frame
	var b9: PackedFloat32Array = _blur(hs, w, h, 3)
	await tree.process_frame
	var b21: PackedFloat32Array = _blur(hs, w, h, 7)
	await tree.process_frame
	var water: float = float(src["water"])
	var bytes := PackedByteArray()
	bytes.resize(w * h * 4)
	for k in w * h:
		var hh: float = hs[k]
		var dep: float = 0.5 * (b9[k] - hh) + 0.5 * (b21[k] - hh)   # metres lower than the surroundings
		var basin: float = smoothstep(0.006, 0.12, dep)   # shallower dips also count as basins (more puddles)
		if hh < water:
			basin = 0.0   # under the sea / river: no puddles
		var hq: int = clampi(int((hh - H_MIN) / H_RANGE * 65535.0), 0, 65535)
		bytes[k * 4] = int(clampf(basin, 0.0, 1.0) * 255.0)
		bytes[k * 4 + 1] = hq >> 8
		bytes[k * 4 + 2] = hq & 255
		bytes[k * 4 + 3] = 255
		if k % 30000 == 29999:
			await tree.process_frame
	var image: Image = Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, bytes)
	img = image
	tex = SafeTex.from_image(image)
	rx0 = x0
	rz0 = z0
	cell = c
	gw = w
	gh = h
	_kind = String(src["kind"])
	ready = tex != null
	failed = not ready
	baking = false


## Separable box blur with clamped edges (running sums: the cost does not depend on the radius).
static func _blur(src: PackedFloat32Array, w: int, h: int, r: int) -> PackedFloat32Array:
	var tmp := PackedFloat32Array()
	tmp.resize(w * h)
	var out := PackedFloat32Array()
	out.resize(w * h)
	var inv: float = 1.0 / float(2 * r + 1)
	for j in h:
		var row: int = j * w
		var s: float = 0.0
		for d in range(-r, r + 1):
			s += src[row + clampi(d, 0, w - 1)]
		for i in w:
			tmp[row + i] = s * inv
			s += src[row + clampi(i + r + 1, 0, w - 1)] - src[row + clampi(i - r, 0, w - 1)]
	for i in w:
		var s2: float = 0.0
		for d in range(-r, r + 1):
			s2 += tmp[clampi(d, 0, h - 1) * w + i]
		for j in h:
			out[j * w + i] = s2 * inv
			s2 += tmp[clampi(j + r + 1, 0, h - 1) * w + i] - tmp[clampi(j - r, 0, h - 1) * w + i]
	return out


## Basin amount 0..1 at world x / z (bilinear), or -1 when there is no map or the point lies outside it.
static func basin_at(x: float, z: float) -> float:
	if not ready or img == null:
		return -1.0
	var fx: float = (x - rx0) / cell
	var fz: float = (z - rz0) / cell
	if fx < 0.0 or fz < 0.0 or fx > float(gw - 1) or fz > float(gh - 1):
		return -1.0
	var ix: int = mini(int(fx), gw - 2)
	var iz: int = mini(int(fz), gh - 2)
	var tx: float = fx - float(ix)
	var tz: float = fz - float(iz)
	var a: float = img.get_pixel(ix, iz).r
	var b: float = img.get_pixel(ix + 1, iz).r
	var c2: float = img.get_pixel(ix, iz + 1).r
	var d2: float = img.get_pixel(ix + 1, iz + 1).r
	return lerpf(lerpf(a, b, tx), lerpf(c2, d2, tx), tz)


## Ground height (m) stored in the map at world x / z (nearest cell); NAN outside the map.
static func ground_at(x: float, z: float) -> float:
	if not ready or img == null:
		return NAN
	var ix: int = roundi((x - rx0) / cell)
	var iz: int = roundi((z - rz0) / cell)
	if ix < 0 or iz < 0 or ix >= gw or iz >= gh:
		return NAN
	var p: Color = img.get_pixel(ix, iz)
	return (p.g * 255.0 * 256.0 + p.b * 255.0) / 65535.0 * H_RANGE + H_MIN
