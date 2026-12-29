extends Node3D
## Section 7: every building of the new city. Lots follow the plan of the reference HTML (plan units x S = metres):
## old buildings and New York towers from the packed GLBs, everything without a model is built here in code.

const S: float = 0.75
## same street plan as NewCity.HZ / VX
const HZ := [-325.0, -200.0, -65.0, 75.0, 205.0, 325.0]
const VX := [-475.0, -350.0, -230.0, 230.0, 350.0, 475.0]
const CityMesh = preload("res://world/city2/CityMesh.gd")
const CityModels = preload("res://world/city2/CityModels.gd")
const CitySidewalk = preload("res://world/city2/CitySidewalk.gd")

## [x, z, keep-out half size] plan units: no grid building there.
const SPECIAL := [[290, 5, 62], [290, -135, 46], [-290, 140, 52], [-412, 140, 52], [-290, 265, 52], [-412, -132, 55], [412, 265, 52],
		[290, 140, 52], [290, 265, 52], [-412, 265, 45], [412, 5, 62], [378, -190, 28],
		[-290, 10, 26], [-412, -262, 26]]   # the last two: player spawn points

const NY_LOW := ["b1_0", "b2_1", "b3_2", "b4_3", "b5_4", "b6_5"]
const NY_HIGH := ["g1_8", "g2_9", "g3_10", "g4_11", "g5_12", "g6_13"]
## [model, wanted plan x, plan z, height m]
const LANDMARKS := [["emp_state*", -290.0, 40.0, 170.0], ["christler*", -410.0, 0.0, 145.0], ["tower_one*", -405.0, 95.0, 155.0],
		["metlife*", -290.0, -30.0, 105.0], ["woolworth*", -180.0, -30.0, 110.0], ["new_york_times*", -410.0, 45.0, 130.0],
		["flatiron*", -180.0, 100.0, 40.0]]
const BeaconFx = preload("res://world/BeaconFx.gd")

## ---- textured GLB sets (assets/city2/new): garage, Chicago blocks, roadside shop + cafe, rural buildings
const GLB := "res://assets/city2/new/"
const R_HOUSES := ["Rural_HouseOld_1", "Rural_UnmobileHome_1", "Rural_WoodenBuilding_2", "Rural_WoodenBuilding_3", "Rural_WoodenBuilding_5"]
const R_SHEDS := ["Rural_QuonsetHut_1", "Rural_WoodenBuilding_1", "Rural_WoodenBuilding_4", "Rural_WoodenBuilding_5"]
const R_STORES := ["Rural_StoreSmall_1", "Rural_StoreSmall_2", "Rural_StoreSmall_3", "Rural_StoreSmall_4", "Rural_StoreSmall_5",
		"Rural_StoreSmall_6", "Rural_StoreSmall_7", "Rural_StoreSmall_8"]
const R_DINERS := ["Rural_Diner_1", "Rural_Diner_2"]
## ONLY two garages: [plan x, plan z, yaw]. West = next to the city centre, east = the other side of the river.
const GARAGES := [[-412.0, 140.0, 0.0], [412.0, 265.0, 0.0]]
## Chicago blocks: [model, plan x, plan z, yaw, scale]. Industrial district in the west + one on the east shore.
const CHICAGO := [["ChiA", -290.0, -132.0, 0.0, 0.62], ["ChiB", -290.0, -262.0, 0.0, 0.58], ["ChiA", 412.0, 140.0, PI * 0.5, 0.64]]   # was 0.8 / 0.75 / 0.85 (60 m tall, 65 m wide blocks)
const MAX_ROAD_SHOPS: int = 3   # roadside shop + cafe compounds in the market district
var _reserved: Array = []      # Rect2 (plan units) kept free for the Chicago blocks
var _glb_n: int = 0
var _glb_last: String = ""
var _glb_origin: Vector3 = Vector3.ZERO
var _garage_mesh: ArrayMesh = null
var _road_shops: int = 0
var _placed: Array = []         # [key, plan x, plan z, half x, half z] of every placed model: duplicate / overlap checks
const ROAD_CLEAR: float = 15.5  # plan units from a street centre line to the nearest wall (street + sidewalk = 15)
const OLD_APART := ["Filler_Housing", "group84", "Projects", "Filler_Liquor1"]
const OLD_CENTRE := ["LM_Paramount1", "LM_Clinic2", "group84", "LM_Liquor", "Filler_GunShop"]
const OLD_SHOPS := ["LM_Laundrette", "LM_PawnShop1", "LM_Liquor", "Filler_GunShop"]
const OLD_FACTORY := ["FFactory"]

var _city: Node3D
var _rng: RandomNumberGenerator
var _m: CityMesh
var _models: CityModels
var _mats: Dictionary = {}
var _night_mats: Array = []     # [material, full energy]
var _cabins: Array = []
var _cable := PackedVector3Array()
var _t: float = 0.0
var _lots: Array = []          # [Rect2 in plan units, is asphalt]
var _night_wait: float = 0.0
var _beacons := PackedVector3Array()   # tops of the skyscrapers (city local, metres): red warning lights (world/BeaconFx.gd)


## Builds everything. Returns the plan positions (Vector2) of the trees; NewCity draws them.
func build(city: Node3D, rng: RandomNumberGenerator) -> Array:
	_city = city
	_rng = rng
	_m = CityMesh.new(self)
	_models = CityModels.new(self)
	var ny: Array = NY_LOW + NY_HIGH
	for l in LANDMARKS:
		ny.append(l[0])
	var old: Array = []
	for n in OLD_APART + OLD_CENTRE + OLD_SHOPS + OLD_FACTORY:
		if not old.has(n):
			old.append(n)
	_models.load_all(ny, old)
	_load_glbs()
	_reserve_chicago()
	_gun_shop()   # placed BEFORE the grid: its footprint is reserved, so no lot is built under it
	var trees: Array = []
	_grid(trees)
	_mosque(290.0, -135.0)
	_stadium(290.0, 5.0)
	_garages()
	_chicago()
	_stunt_park(-412.0, -132.0)
	_park(412.0, 5.0, trees)
	_marina()
	_cable_car(Vector2(412.0, -28.0), Vector2(378.0, -190.0))
	# floors under the special places [x, z, half x, half z, asphalt]
	for r in [[290, -135, 34, 34, false], [290, 5, 52, 46, false], [290, 140, 38, 38, false], [290, 265, 36, 36, false],
			[-290, 265, 30, 30, false], [-412, 265, 32, 32, false], [412, 300, 24, 22, false], [-276, 140, 30, 30, false],
			[-412, 140, 34, 53, true], [412, 265, 40, 48, true], [-412, -132, 42, 40, true],
			[412, -28, 10, 10, false], [378, -190, 10, 10, false]]:
		_lots.append([Rect2(r[0] - r[2], r[1] - r[3], r[2] * 2, r[3] * 2), r[4]])
	city.set_lots(_lots)
	if not _beacons.is_empty():
		var bfx: Node3D = BeaconFx.new()
		bfx.name = "BeaconFx"
		city.add_child(bfx)
		bfx.call("setup", _beacons)
	_models.commit()
	_m.commit()
	_update_night()
	return trees


# ---------------------------------------------------------------- helpers
func _mat(key: String, c: Color, rough: float = 0.85, metal: float = 0.0) -> StandardMaterial3D:
	if not _mats.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = c
		m.roughness = rough
		m.metallic = metal
		_add_detail(key, m)
		_mats[key] = m
	return _mats[key]


# ---------------------------------------------------------------- surface textures (no more flat plain colours)
## kind of surface texture per material key, texture size in metres (the CityMesh UVs are metres)
const DETAIL := {
	"brickred": ["brick", 2.0], "tile": ["tile", 2.5], "wood": ["wood", 2.0], "asphalt": ["asphalt", 4.0], "grass": ["grass", 3.0],
	"metal": ["metal", 2.0], "dark": ["metal", 2.0], "orange": ["metal", 2.0], "shopfront": ["metal", 2.0],
	"stone": ["stone", 4.0], "plinth": ["stone", 4.0],
	"roof": ["plaster", 5.0], "white": ["plaster", 5.0], "mosque": ["plaster", 5.0], "trim": ["plaster", 5.0],
}
static var _detail_cache: Dictionary = {}


func _add_detail(key: String, m: StandardMaterial3D) -> void:
	var d: Array = DETAIL.get(key, [])
	if d.is_empty():
		return
	m.albedo_texture = _detail_tex(String(d[0]))
	var k: float = 1.0 / float(d[1])
	m.uv1_scale = Vector3(k, k, 1.0)


## Small tileable grey-scale pattern (128 x 128, mean about 0.85): the material colour multiplies it, so the colour stays as it was.
func _detail_tex(kind: String) -> ImageTexture:
	if _detail_cache.has(kind):
		return _detail_cache[kind]
	var n: int = 128
	var big := FastNoiseLite.new()
	big.seed = hash(kind)
	big.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	big.frequency = 0.05
	big.fractal_octaves = 3
	var fine := FastNoiseLite.new()
	fine.seed = hash(kind) + 7
	fine.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	fine.frequency = 0.22
	var bi: Image = big.get_seamless_image(n, n)
	var fi: Image = fine.get_seamless_image(n, n)
	var img := Image.create(n, n, false, Image.FORMAT_RGB8)
	for y in n:
		for x in n:
			var a: float = bi.get_pixel(x, y).r
			var f: float = fi.get_pixel(x, y).r
			var v: float = 0.86 + 0.14 * (0.6 * a + 0.4 * f)
			if kind == "brick":
				var row: int = y / 16
				var xx: int = (x + 16 * (row % 2)) % 32
				if y % 16 < 2 or xx < 2:
					v = 0.55 + 0.15 * f   # mortar
				else:
					v = 0.70 + 0.30 * (0.5 * a + 0.5 * f)
			elif kind == "tile":
				var row2: int = y / 16
				var xx2: int = (x + 16 * (row2 % 2)) % 32
				var shade: float = 0.72 + 0.28 * float(y % 16) / 15.0   # each row of tiles is darker at its lower edge
				v = shade * (0.82 + 0.18 * f)
				if xx2 < 1:
					v *= 0.7
			elif kind == "wood":
				var g: float = 0.5 + 0.5 * sin(TAU * 7.0 * float(x) / float(n) + a * 5.0)
				v = 0.62 + 0.38 * g * (0.8 + 0.2 * f)
			elif kind == "asphalt":
				v = 0.68 + 0.32 * f
			elif kind == "grass":
				v = 0.62 + 0.38 * (0.4 * a + 0.6 * f)
			elif kind == "metal":
				v = 0.86 + 0.14 * f
			elif kind == "stone":
				v = 0.80 + 0.20 * (0.5 * a + 0.5 * f)
				if y % 32 < 1 or (x + 32 * ((y / 32) % 2)) % 64 < 1:
					v *= 0.7
			img.set_pixel(x, y, Color(v, v, v))
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_detail_cache[kind] = tex
	return tex


## Wall with one window per 3 x 3.2 m; some windows light up at night. UVs of CityMesh are metres.
func _facade(key: String, wall: Color, glass: Color) -> StandardMaterial3D:
	if _mats.has(key):
		return _mats[key]
	var cell := 16
	var img := Image.create(cell * 8, cell * 8, false, Image.FORMAT_RGB8)
	var lit := Image.create(cell * 8, cell * 8, false, Image.FORMAT_RGB8)
	img.fill(wall)
	lit.fill(Color.BLACK)
	var r := RandomNumberGenerator.new()
	r.seed = hash(key)
	for y in 8:
		for x in 8:
			var rc := Rect2i(x * cell + 3, y * cell + 3, cell - 6, cell - 7)
			img.fill_rect(rc, glass)
			if r.randf() < 0.35:
				lit.fill_rect(rc, Color(1.0, 0.8, 0.48))
	img.generate_mipmaps()
	lit.generate_mipmaps()
	var m := StandardMaterial3D.new()
	m.albedo_texture = ImageTexture.create_from_image(img)
	m.uv1_scale = Vector3(1.0 / 24.0, 1.0 / 25.6, 1.0)
	m.roughness = 0.8
	m.emission_enabled = true
	m.emission = Color.BLACK
	m.emission_texture = ImageTexture.create_from_image(lit)
	m.emission_energy_multiplier = 0.0
	_night_mats.append([m, 2.6 if key in ["shop", "cafe"] else 1.4])   # commercial is brighter
	_mats[key] = m
	return m


func _glow(key: String, c: Color) -> StandardMaterial3D:
	if _mats.has(key):
		return _mats[key]
	var m := _mat(key, c)
	m.emission_enabled = true
	m.emission = c
	m.emission_energy_multiplier = 0.0
	_night_mats.append([m, 2.0])
	return m


func _y(px: float, pz: float) -> float:
	return _city.mesh_y(px * S, pz * S)


## [lowest, highest] ground under a w x d (metres) footprint.
func _ground(px: float, pz: float, w: float, d: float) -> Vector2:
	var lo := 1e9
	var hi := -1e9
	for i in 3:
		for j in 3:
			var y: float = _city.mesh_y(px * S + (i - 1) * w * 0.5, pz * S + (j - 1) * d * 0.5)
			lo = minf(lo, y)
			hi = maxf(hi, y)
	return Vector2(lo, hi)


## Level floor on a slope: returns the floor height, the plinth below it is solid.
func _plinth(px: float, pz: float, w: float, d: float) -> float:
	var g: Vector2 = _ground(px, pz, w, d)
	var top: float = g.y + 0.05
	if top - g.x > 0.07:   # any visible gap under a floor gets a solid foundation (no more floating houses)
		var h: float = top - g.x + 1.0
		_m.block(_mat("plinth", Color(0.55, 0.53, 0.5)), Vector3(px * S, top - h * 0.5, pz * S), Vector3(w, h, d))
	return top


func _face_street(x: float, z: float) -> float:
	var bz := 1e9
	var bx := 1e9
	for a in HZ:
		if absf(a - z) < absf(bz):
			bz = a - z
	for a in VX:
		if absf(a - x) < absf(bx):
			bx = a - x
	var slope: float = cos(z * 0.008) * 0.88
	var rel: float = x - _city.river_x(z)
	var off: float = rel - (88.0 if rel > 0.0 else -88.0)
	if absf(off) / sqrt(1.0 + slope * slope) < minf(absf(bz), absf(bx)):   # a river bank road is the nearest
		var side: float = -signf(off)
		return atan2(side, -side * slope)
	if absf(bz) <= absf(bx):
		return 0.0 if bz > 0.0 else PI
	return PI * 0.5 if bx > 0.0 else -PI * 0.5


func _road_d(x: float, z: float) -> float:
	var d := 1e9
	for a in HZ:
		d = minf(d, absf(z - a))
	for a in VX:
		d = minf(d, absf(x - a))
	return minf(d, absf(absf(x - _city.river_x(z)) - 88.0))


## Keeps a footprint (half extents ex / ez in plan units, axis aligned) off the street + sidewalk strip: shifts it sideways by the missing
## distance (max 8 plan units, so a lot never jumps into the next one). Before: towers on the 25-unit lots stood 2 m into the sidewalk.
func _nudge(px: float, pz: float, ex: float, ez: float) -> Vector2:
	var x: float = px
	var z: float = pz
	for _i in 2:
		for a in HZ:
			var dz: float = z - a
			var need: float = ez + ROAD_CLEAR
			if absf(dz) < need and absf(dz) > 4.0 and need - absf(dz) <= 8.0:
				z = a + signf(dz) * need
		for a in VX:
			var dx: float = x - a
			var need2: float = ex + ROAD_CLEAR
			if absf(dx) < need2 and absf(dx) > 4.0 and need2 - absf(dx) <= 8.0:
				x = a + signf(dx) * need2
		var sl: float = cos(z * 0.008) * 0.88
		var nrm: float = sqrt(1.0 + sl * sl)
		var off: float = (x - _city.river_x(z)) - (88.0 if x > _city.river_x(z) else -88.0)
		var need3: float = ROAD_CLEAR * nrm + ex + ez * absf(sl)
		if absf(off) < need3 and absf(off) > 8.0 and need3 - absf(off) <= 8.0:
			x += signf(off) * (need3 - absf(off))
	return Vector2(x, z)


## True when a model of the same name already stands within `r` plan units (no two identical towers side by side).
func _same_near(key: String, x: float, z: float, r: float) -> bool:
	for q in _placed:
		if q[0] == key and Vector2(q[1] - x, q[2] - z).length() < r:
			return true
	return false


## True when the axis aligned footprint [x, z, ex, ez] (plan units) is clear of every street, special place and placed model.
func _free_spot(x: float, z: float, ex: float, ez: float) -> bool:
	for a in HZ:
		if absf(z - a) < ez + ROAD_CLEAR:
			return false
	for a in VX:
		if absf(x - a) < ex + ROAD_CLEAR:
			return false
	var sl: float = cos(z * 0.008) * 0.88
	var nrm: float = sqrt(1.0 + sl * sl)
	for sx in [-1.0, 0.0, 1.0]:
		for sz in [-1.0, 0.0, 1.0]:
			var qx: float = x + sx * ex
			var qz: float = z + sz * ez
			if absf(absf(qx - _city.river_x(qz)) - 88.0) < ROAD_CLEAR * nrm + 2.0:
				return false
			if absf(qx - _city.river_x(qz)) < 104.0 or _city.height_plan(qx, qz) < 6.0 * S:
				return false
	for sp in SPECIAL:
		if absf(x - sp[0]) < ex + sp[2] and absf(z - sp[1]) < ez + sp[2]:
			return false
	for rr in _reserved:
		if (rr as Rect2).intersects(Rect2(x - ex, z - ez, ex * 2.0, ez * 2.0)):
			return false
	for q in _placed:
		if absf(q[1] - x) < ex + q[3] + 3.0 and absf(q[2] - z) < ez + q[4] + 3.0:
			return false
	return true


## Places a GLB building inside a w x d x h (metres) lot with ONE scale for all axes. False (nothing placed) if it would be lower than min_h.
func _model(key: String, px: float, pz: float, w: float, d: float, h: float, yaw: float, min_h: float) -> bool:
	if not _models.has(key):
		return false
	var sz: Vector3 = _models.size_of(key)
	var c: float = absf(cos(yaw))
	var n: float = absf(sin(yaw))
	# footprint of the turned model per unit of scale (bank roads give any angle)
	var ux: float = sz.x * c + sz.z * n
	var uz: float = sz.x * n + sz.z * c
	var u: float = minf(h / sz.y, minf(w / ux, d / uz))
	if sz.y * u < min_h:
		return false
	var fw: float = ux * u
	var fd: float = uz * u
	var nd: Vector2 = _nudge(px, pz, fw * 0.5 / S, fd * 0.5 / S)
	px = nd.x
	pz = nd.y
	_placed.append([key, px, pz, fw * 0.5 / S, fd * 0.5 / S])
	var g: Vector2 = _ground(px, pz, fw, fd)
	var base: float = _plinth(px, pz, fw + 0.4, fd + 0.4) if g.y - g.x > 0.8 else g.x - 0.05
	_models.put(key, Vector3(px * S, base, pz * S), yaw, Vector3(u, u, u), _window_level(key))
	var rot := Basis(Vector3.UP, yaw)
	var origin := Vector3(px * S, base, pz * S)
	var bxs: Array = CityModels.boxes_of(key)
	# floor: a thin slab under the whole footprint, so small buildings never have a hole in the ground collision
	_m.solid(origin + Vector3(0.0, -0.2, 0.0), Vector3(sz.x * u, 0.6, sz.z * u), rot)
	if bxs.is_empty():   # no data: one box around the whole model
		_m.solid(origin + Vector3(0.0, sz.y * u * 0.5, 0.0), Vector3(sz.x * u, sz.y * u, sz.z * u), rot)
	else:                # tight boxes that follow the real shape (L / U shaped, towers on podiums ...)
		var top_y: float = -INF
		var top_b: Array = bxs[0]
		for b in bxs:
			_m.solid(origin + rot * (Vector3(b[0], b[1], b[2]) * u), Vector3(b[3], b[4], b[5]) * u, rot)
			if float(b[1]) + float(b[4]) * 0.5 > top_y:
				top_y = float(b[1]) + float(b[4]) * 0.5
				top_b = b
		# spire / antenna above the highest box (the height map behind the boxes drops thin tips): a slim box from that box up to the model's top
		var gap: float = (sz.y - top_y) * u
		if gap > 1.0:
			var sw: float = clampf(minf(float(top_b[3]), float(top_b[5])) * u * 0.3, 0.5, 2.0)
			_m.solid(origin + rot * (Vector3(float(top_b[0]), (top_y + sz.y) * 0.5, float(top_b[2])) * u), Vector3(sw, gap, sw), rot)
	return true


func _window_level(key: String) -> float:
	if key == "GunShop" or OLD_SHOPS.has(key):
		return 2.0
	if OLD_APART.has(key) or OLD_CENTRE.has(key):
		return 1.0
	return 0.8 if OLD_FACTORY.has(key) else 1.4


## Tries the models of the list from a random one on until one is tall enough.
func _pick(names: Array, x: float, z: float, w: float, d: float, h: float, min_h: float) -> bool:
	var first: int = _rng.randi() % names.size()
	for pass_i in 2:   # pass 0: skip a model that already stands next door (same building twice in a row looks copy-pasted)
		for i in names.size():
			var nm: String = names[(first + i) % names.size()]
			if pass_i == 0 and _same_near(nm, x, z, 46.0):
				continue
			if _model(nm, x, z, w, d, h, _face_street(x, z), min_h):
				return true
	return false


# ---------------------------------------------------------------- street grid lots
func _grid(trees: Array) -> void:
	var downtown: Array = []
	var market: Array = []
	var x := -448.0
	while x <= 450.0:
		var z := -300.0
		while z <= 300.0:
			var y: float = _city.height_plan(x, z)
			var skip: bool = y < 6.0 * S or absf(x - _city.river_x(z)) < 104.0 or _road_d(x, z) < 25.0
			for sp in SPECIAL:
				if maxf(absf(x - sp[0]), absf(z - sp[1])) < sp[2]:
					skip = true
					break
			for rr in _reserved:
				if (rr as Rect2).intersects(Rect2(x - 14.0, z - 14.0, 28.0, 28.0)):   # whole lot, not just its centre: sheds used to overlap the Chicago blocks
					skip = true
					break
			if not skip:
				var west: bool = x < _city.river_x(z)
				var steep: bool = absf(_city.height_plan(x + 10, z) - _city.height_plan(x - 10, z)) + absf(_city.height_plan(x, z + 10) - _city.height_plan(x, z - 10)) > 7.0 * S
				var p := Vector2(x, z)
				if steep:
					trees.append(p)
				else:
					if not (not west and z < -65.0) and not (not west and z >= 75.0 and x <= 360.0):
						_lot(x, z, false)
				if steep or trees.has(p):
					pass
				elif west and z < -65.0:
					_industry(x, z)
				elif west and z < 205.0:
					downtown.append(p)
				elif west:
					_old(OLD_APART, x, z, 16.0, 13.0, 20.0)
				elif z < -65.0:
					_villa(x, z)
					trees.append(p + Vector2(11.0, 9.0))
				elif z < 75.0:
					_old(OLD_CENTRE, x, z, 15.0, 15.0, 22.0)
				elif x > 360.0:
					_resort(x, z)
				else:
					market.append(p)
			z += 27.0
		x += 27.0
	_downtown(downtown)
	_market(market)


## Floor of one grid lot, stretched to the sidewalk of any street right next to it.
func _lot(x: float, z: float, asphalt: bool) -> void:
	var x0: float = x - 13.5
	var x1: float = x + 13.5
	var z0: float = z - 13.5
	var z1: float = z + 13.5
	for a in VX:
		if a < x and x - a < 40.0:
			x0 = minf(x0, a + 12.0)
		elif a > x and a - x < 40.0:
			x1 = maxf(x1, a - 12.0)
	for a in HZ:
		if a < z and z - a < 40.0:
			z0 = minf(z0, a + 12.0)
		elif a > z and a - z < 40.0:
			z1 = maxf(z1, a - 12.0)
	_lots.append([Rect2(x0, z0, x1 - x0, z1 - z0), asphalt])


## Shop forecourt: asphalt, 4 parking bays, 2 lamp posts and a dropped kerb.
func _forecourt(x: float, z: float) -> void:
	_lot(x, z, true)
	var yaw: float = _face_street(x, z)
	var b := Basis(Vector3.UP, yaw)
	var c := Vector3(x * S, _y(x, z), z * S)
	var white := _mat("white", Color(0.93, 0.92, 0.88))
	for i in 5:
		_m.box(white, c + b * Vector3(-5.4 + i * 2.7, 0.04, 7.6), Vector3(0.12, 0.02, 4.0), b)
	for sx in [-6.8, 6.8]:
		_m.cyl(_mat("dark", Color(0.17, 0.18, 0.2)), c + b * Vector3(sx, 0, 9.0), 0.12, 0.09, 5.0, 6)
		_m.box(_glow("parklamp", Color(1.0, 0.85, 0.55)), c + b * Vector3(sx, 5.1, 9.0), Vector3(0.6, 0.25, 0.6), b)
		_m.solid(c + b * Vector3(sx, 2.5, 9.0), Vector3(0.3, 5.0, 0.3), b)
	var reach: float = _road_d(x, z) * S - 5.0
	if reach > 24.0:
		return
	var p: Vector3 = c + b * Vector3(-5.5, 0, 6.0)
	var q: Vector3 = c + b * Vector3(5.5, 0, maxf(reach, 7.0))
	CitySidewalk.add_gap(Rect2(p.x, p.z, q.x - p.x, q.z - p.z).abs())


func _old(names: Array, x: float, z: float, w: float, d: float, h: float) -> void:
	if not _pick(names, x, z, w, d, h, 6.0 if names == OLD_SHOPS else 9.0):
		_block_house(x, z, 12.0, 11.0, 12.0)


## Plain code building: fallback when a model is missing.
func _block_house(x: float, z: float, w: float, d: float, h: float) -> void:
	var y: float = _plinth(x, z, w, d)
	_m.block(_facade("brick", Color("#b9795a"), Color("#3b3f4a")), Vector3(x * S, y + h * 0.5, z * S), Vector3(w, h, d),
			Basis.IDENTITY, "concrete", _mat("roof", Color(0.43, 0.42, 0.4)))


func _nearest(lots: Array, want: Vector2) -> Vector2:
	var best := Vector2.INF
	for p in lots:
		if best == Vector2.INF or p.distance_squared_to(want) < best.distance_squared_to(want):
			best = p
	return best


func _downtown(lots: Array) -> void:
	for l in LANDMARKS:
		var p: Vector2 = _nearest(lots, Vector2(l[1], l[2]))
		if p != Vector2.INF and _model(l[0], p.x, p.y, 19.0, 19.0, l[3], _face_street(p.x, p.y), 30.0):
			lots.erase(p)
			_beacons.append(Vector3(p.x * S, _y(p.x, p.y) + float(l[3]) + 1.5, p.y * S))
	var spiral: Vector2 = _nearest(lots, Vector2(-180.0, 20.0))
	if spiral != Vector2.INF:
		_twist_tower(spiral.x, spiral.y)
		lots.erase(spiral)
	for p in lots:
		var high: bool = _rng.randf() < 0.55
		var list: Array = NY_HIGH if high else NY_LOW
		var h: float = _rng.randf_range(80.0, 140.0) if high else _rng.randf_range(24.0, 45.0)
		var lw: float = 18.5 if high else 16.0   # 21 m towers on a 20.25 m grid touched each other: 18.5 leaves a gap
		if not _pick(list, p.x, p.y, lw, lw, h, 35.0 if high else 18.0):
			_block_house(p.x, p.y, 13.0, 13.0, h)
		if high and h >= 60.0:   # skyscraper: red warning light on the roof
			_beacons.append(Vector3(p.x * S, _y(p.x, p.y) + h + 1.5, p.y * S))


## The city's own landmark: a twisting glass tower.
func _twist_tower(x: float, z: float) -> void:
	var y: float = _plinth(x, z, 22.0, 22.0)
	var glass := _facade("twist", Color("#4d6275"), Color("#8db4c9"))
	var trim := _mat("trim", Color(0.9, 0.9, 0.88), 0.4, 0.2)
	var floors := 40      # was 24 floors, 12 m wide
	var wide: float = 18.0
	for i in floors:
		var k: float = 1.0 - 0.35 * float(i) / float(floors)
		var b := Basis(Vector3.UP, float(i) * 0.042)
		var cy: float = y + i * 4.0 + 1.8
		_m.box(glass, Vector3(x * S, cy, z * S), Vector3(wide * k, 3.6, wide * k), b)
		_m.box(trim, Vector3(x * S, cy + 2.0, z * S), Vector3((wide + 0.8) * k, 0.4, (wide + 0.8) * k), b)
	_m.cyl(trim, Vector3(x * S, y + floors * 4.0, z * S), 0.7, 0.0, 26.0, 6)
	_m.box(_glow("beacon", Color(1.0, 0.15, 0.1)), Vector3(x * S, y + floors * 4.0 + 26.0, z * S), Vector3(1.0, 1.0, 1.0))
	_beacons.append(Vector3(x * S, y + floors * 4.0 + 26.5, z * S))
	_m.solid(Vector3(x * S, y + floors * 2.0, z * S), Vector3(wide * 0.82, floors * 4.0, wide * 0.82))
	# the 26 m mast on the roof (cone, 0.7 m radius at the foot): three stacked boxes that follow the taper, so it is solid all the way up
	var mast_y: float = y + floors * 4.0
	for seg in [[0.0, 9.0, 1.3], [9.0, 18.0, 0.8], [18.0, 26.0, 0.4]]:
		_m.solid(Vector3(x * S, mast_y + (float(seg[0]) + float(seg[1])) * 0.5, z * S), Vector3(float(seg[2]), float(seg[1]) - float(seg[0]), float(seg[2])))


func _industry(x: float, z: float) -> void:
	if _rng.randf() < 0.25 and _model(OLD_FACTORY[0], x, z, 16.0, 13.0, 12.0, _face_street(x, z), 6.0):
		return
	if _glb_pick(R_SHEDS, x, z, 18.0, 15.0, 1.3, 0.6):
		return
	var metal := _mat("metal", Color(0.55, 0.6, 0.63), 0.45, 0.6)
	var wall := _facade("factory", Color("#c9d3d6"), Color("#5a7f96"))
	var dark := _mat("dark", Color(0.17, 0.18, 0.2))
	var yaw: float = _face_street(x, z)
	var b := Basis(Vector3.UP, yaw)
	var y: float = _plinth(x, z, 16.0, 16.0)
	var c := Vector3(x * S, y, z * S)
	if _rng.randf() < 0.22:   # storage silos + chimney
		for o in [Vector3(-3.5, 0, -3.0), Vector3(3.5, 0, -3.0), Vector3(-3.5, 0, 4.0)]:
			_m.cyl(metal, c + o, 3.0, 3.0, 10.0)
			_m.cyl(metal, c + o + Vector3(0, 10, 0), 3.0, 0.0, 2.0)
			_m.solid(c + o + Vector3(0, 5, 0), Vector3(5.2, 10, 5.2))
		_m.cyl(_mat("brickred", Color(0.6, 0.27, 0.2)), c + Vector3(4.5, 0, 4.5), 1.3, 0.9, 27.0)
		_m.solid(c + Vector3(4.5, 13, 4.5), Vector3(2.2, 26, 2.2))
		return
	_m.block(wall, c + Vector3(0, 3.0, 0), Vector3(15.0, 7.0, 11.0), b, "concrete", metal)
	for i in 3:   # sawtooth roof
		var x0: float = -7.5 + i * 5.0
		var a0: Vector3 = c + b * Vector3(x0, 6.5, 5.5)
		var a1: Vector3 = c + b * Vector3(x0 + 5.0, 6.5, 5.5)
		var at: Vector3 = c + b * Vector3(x0 + 5.0, 9.0, 5.5)
		var back: Vector3 = b * Vector3(0, 0, -11.0)
		_m.tri(wall, a0, a1, at, b.z)
		_m.tri(wall, a0 + back, a1 + back, at + back, -b.z)
		_m.quad(metal, a0, at, at + back, a0 + back, -b.x + Vector3.UP * 2.0)
		_m.quad(dark, a1, a1 + back, at + back, at, b.x)
	_m.box(dark, c + b * Vector3(-3.5, 1.9, 5.55), Vector3(4.0, 3.8, 0.15), b)


func _villa(x: float, z: float) -> void:
	if _glb_pick(R_HOUSES, x, z, 15.0, 14.0, 1.7, 0.7):
		return
	var yaw: float = _face_street(x, z)
	var b := Basis(Vector3.UP, yaw)
	var y: float = _plinth(x, z, 14.0, 14.0)
	var c := Vector3(x * S, y, z * S)
	var pick: int = _rng.randi() % 3
	var colours := [Color("#e2d6bd"), Color("#efe9e0"), Color("#d8c0a0")]
	var wall := _facade("villa%d" % pick, colours[pick], Color("#4a6070"))
	var tile := _mat("tile", Color(0.61, 0.29, 0.22))
	var wood := _mat("wood", Color(0.42, 0.28, 0.17))
	var stone := _mat("stone", Color(0.72, 0.69, 0.62))
	_m.block(wall, c + b * Vector3(-1.5, 3.0, -1.5), Vector3(8.0, 6.4, 7.0), b, "concrete", _mat("roof", Color(0.43, 0.42, 0.4)))
	_m.roof(tile, c + b * Vector3(-1.5, 6.2, -1.5), 9.0, 8.0, 2.4, b)
	_m.block(wall, c + b * Vector3(4.2, 1.6, -2.0), Vector3(3.4, 3.4, 5.0), b, "concrete", _mat("roof", Color(0.43, 0.42, 0.4)))
	_m.roof(tile, c + b * Vector3(4.2, 3.3, -2.0), 4.0, 5.6, 1.0, b)
	_m.box(wood, c + b * Vector3(-1.5, 1.2, 2.05), Vector3(1.4, 2.4, 0.12), b)
	_m.box(wood, c + b * Vector3(4.2, 1.3, 0.55), Vector3(2.6, 2.4, 0.12), b)
	for side in [-1.0, 1.0]:   # low garden wall, side and back
		_m.block(stone, c + b * Vector3(side * 6.8, 0.5, 0.0), Vector3(0.25, 1.0, 13.6), b)
	_m.block(stone, c + b * Vector3(0, 0.5, -6.8), Vector3(13.6, 1.0, 0.25), b)
	_m.box(_mat("pool", Color(0.15, 0.65, 0.78), 0.1, 0.2), c + b * Vector3(3.6, 0.06, 4.0), Vector3(4.0, 0.12, 3.0), b)


func _resort(x: float, z: float) -> void:
	if _glb_pick(R_STORES, x, z, 17.0, 17.0, 1.3, 0.6):
		return
	var yaw: float = _face_street(x, z)
	var b := Basis(Vector3.UP, yaw)
	var y: float = _plinth(x, z, 16.0, 13.0)
	var c := Vector3(x * S, y, z * S)
	var floors: int = 6 + _rng.randi() % 7
	var h: float = floors * 3.2
	var white := _mat("white", Color(0.93, 0.92, 0.88))
	var wall := _facade("resort", Color("#e2d6bd") if floors % 2 == 0 else Color("#c9d3d6"), Color("#5a7f96"))
	_m.block(wall, c + Vector3(0, h * 0.5, 0) + b * Vector3(0, 0, -1.0), Vector3(15.0, h, 7.0), b, "concrete", white)
	for i in range(1, floors):
		_m.box(white, c + b * Vector3(0, i * 3.2, 3.0), Vector3(15.4, 0.2, 1.2), b)
		_m.box(white, c + b * Vector3(0, i * 3.2 + 0.55, 3.55), Vector3(15.4, 0.9, 0.08), b)
	_m.box(white, c + b * Vector3(0, h + 0.3, -1.0), Vector3(16.0, 0.6, 8.0), b)
	_m.box(_mat("pool", Color(0.15, 0.65, 0.78), 0.1, 0.2), c + b * Vector3(-3.0, 0.06, 4.8), Vector3(7.0, 0.12, 2.6), b)


func _market(lots: Array) -> void:
	var cafe: Vector2 = _nearest(lots, Vector2(180.0, 230.0))
	for p in lots:
		if p == cafe:
			_lot(p.x, p.y, false)
			_cafe(p.x, p.y)
		elif _rng.randf() < 0.3:
			_forecourt(p.x, p.y)
			_old(OLD_SHOPS, p.x, p.y, 15.0, 13.0, 14.0)
		else:
			_forecourt(p.x, p.y)
			_shop(p.x, p.y)


## The one enterable gun shop: takes the flattest market lot (and removes it from the list).
func _gun_shop() -> void:
	if not _models.has("GunShop"):
		return
	# The model is 114 x 31 m at scale 1: at 0.7 it was 80 m wide, stood across a street and was 4x any other shop. Now 0.6 (door still 2.2 m high),
	# and it is placed on the free spot (clear of streets, special places and other buildings) that is flattest and closest to the market.
	var u := 0.6
	var gsz: Vector3 = _models.size_of("GunShop") * u
	var best := Vector2.INF
	var best_score := 1e9
	var zz := -330.0
	while zz <= 330.0:
		var xx := -470.0
		while xx <= 470.0:
			var yw: float = _face_street(xx, zz)
			var q: float = absf(fposmod(yw, PI * 0.5))
			if minf(q, PI * 0.5 - q) < 0.01:
				var turned: bool = absf(sin(yw)) > 0.5
				var ex: float = (gsz.z if turned else gsz.x) * 0.5 / S
				var ez: float = (gsz.x if turned else gsz.z) * 0.5 / S
				if _free_spot(xx, zz, ex + 2.0, ez + 2.0):
					var gg: Vector2 = _ground(xx, zz, ex * 2.0 * S, ez * 2.0 * S)
					var sc: float = (gg.y - gg.x) * 10.0 + Vector2(xx - 250.0, zz - 215.0).length() * 0.02
					if sc < best_score:
						best_score = sc
						best = Vector2(xx, zz)
			xx += 6.0
		zz += 6.0
	if best == Vector2.INF:
		push_warning("[CityBuildings] no free spot for the gun shop")
		return
	var yaw0: float = _face_street(best.x, best.y)
	var turned0: bool = absf(sin(yaw0)) > 0.5
	_placed.append(["GunShop", best.x, best.y, (gsz.z if turned0 else gsz.x) * 0.5 / S, (gsz.z if not turned0 else gsz.x) * 0.5 / S])
	var gex: float = (gsz.z if turned0 else gsz.x) * 0.5 / S
	var gez: float = (gsz.x if turned0 else gsz.z) * 0.5 / S
	_reserved.append(Rect2(best.x - gex - 6.0, best.y - gez - 6.0, gex * 2.0 + 12.0, gez * 2.0 + 12.0))
	_lots.append([Rect2(best.x - gex - 3.0, best.y - gez - 3.0, gex * 2.0 + 6.0, gez * 2.0 + 6.0), true])   # asphalt apron around the shop
	var yaw: float = yaw0
	var rot := Basis(Vector3.UP, yaw)
	var y: float = _plinth(best.x, best.y, gex * 2.0 * S + 0.4, gez * 2.0 * S + 0.4)
	var origin := Vector3(best.x * S, y, best.y * S)
	_models.put("GunShop", origin, yaw, Vector3(u, u, u), 2.0)
	# collision from the real triangles, so the doorway stays open
	var faces := PackedVector3Array()
	var place := Transform3D(rot * Basis.from_scale(Vector3(u, u, u)), origin)
	for part in _models.parts_of("GunShop"):
		var xf: Transform3D = place * (part[1] as Transform3D)
		for v in (part[0] as Mesh).get_faces():
			faces.append(xf * v)
	var shape := ConcavePolygonShape3D.new()
	shape.backface_collision = true
	shape.set_faces(faces)
	var body := StaticBody3D.new()
	body.name = "GunShopBody"
	body.set_meta("surface", "concrete")
	var cs := CollisionShape3D.new()
	cs.shape = shape
	body.add_child(cs)
	add_child(body)
	# ramp up to the floor when the ground in front of the door is lower
	var front: Vector3 = origin + rot * Vector3(0, 0, 7.6)
	var rise: float = y - _city.mesh_y(front.x, front.z)
	if rise > 0.1:
		var run: float = maxf(rise * 3.0, 1.0)
		var tilt := rot * Basis(Vector3.RIGHT, atan2(rise, run))
		var mid: Vector3 = origin + rot * Vector3(0, 0, 5.6 + run * 0.5) + Vector3(0, -rise * 0.5 - 0.1, 0)
		_m.block(_mat("plinth", Color(0.55, 0.53, 0.5)), mid, Vector3(4.0, 0.2, Vector2(run, rise).length()), tilt)


func _shop(x: float, z: float) -> void:
	if _road_shops < MAX_ROAD_SHOPS and _rng.randf() < 0.3 and _glb("RoadShop", x, z, _face_street(x, z) + PI * 0.5, 0.9, true):
		_road_shops += 1
		return
	if _glb_pick(R_STORES, x, z, 18.0, 17.0, 1.3, 0.6):
		return
	var b := Basis(Vector3.UP, _face_street(x, z))
	var y: float = _plinth(x, z, 13.0, 11.0)
	var c := Vector3(x * S, y, z * S)
	var pick: int = _rng.randi() % 3
	var colours := [Color(0.62, 0.29, 0.22), Color(0.18, 0.56, 0.42), Color(0.85, 0.69, 0.29)]
	var awning := _mat("awning%d" % pick, colours[pick])
	_m.block(_facade("shop", Color("#e2d6bd"), Color("#4a5563")), c + Vector3(0, 2.4, 0), Vector3(12.0, 4.8, 9.0), b, "concrete", _mat("roof", Color(0.43, 0.42, 0.4)))
	_m.box(awning, c + b * Vector3(0, 3.1, 5.3), Vector3(12.0, 0.18, 2.0), b * Basis(Vector3.RIGHT, 0.18))
	_m.box(awning, c + b * Vector3(0, 5.2, 0), Vector3(12.6, 0.5, 9.6), b)
	_m.box(_glow("shopsign%d" % pick, colours[pick].lightened(0.35)), c + b * Vector3(0, 4.2, 4.58), Vector3(7.0, 0.9, 0.12), b)
	_m.box(_shopfront(), c + b * Vector3(0, 1.3, 4.55), Vector3(8.0, 2.6, 0.1), b)


## Dark glass by day, lit from inside at night.
func _shopfront() -> StandardMaterial3D:
	if not _mats.has("shopfront"):
		var m := _mat("shopfront", Color(0.17, 0.18, 0.2), 0.3)
		m.emission_enabled = true
		m.emission = Color(1.0, 0.8, 0.5)
		m.emission_energy_multiplier = 0.0
		_night_mats.append([m, 1.6])
	return _mats["shopfront"]


func _cafe(x: float, z: float) -> void:
	if _glb("RoadShop", x, z, _face_street(x, z) + PI * 0.5, 0.9, true):
		_road_shops += 1
		return
	if _glb_pick(R_DINERS, x, z, 18.0, 17.0, 1.3, 0.6):
		return
	var yaw: float = _face_street(x, z)
	var b := Basis(Vector3.UP, yaw)
	var y: float = _plinth(x, z, 15.0, 15.0)
	var c := Vector3(x * S, y, z * S)
	var wood := _mat("wood", Color(0.42, 0.28, 0.17))
	var red := _mat("tile", Color(0.61, 0.29, 0.22))
	var white := _mat("white", Color(0.93, 0.92, 0.88))
	_m.block(_facade("cafe", Color("#b9795a"), Color("#8db4c9")), c + b * Vector3(0, 2.1, -3.0), Vector3(12.0, 4.2, 7.0), b, "concrete", _mat("roof", Color(0.43, 0.42, 0.4)))
	_m.box(wood, c + b * Vector3(0, 4.4, -3.0), Vector3(12.8, 0.4, 7.8), b)
	for tx in [-4.0, 0.0, 4.0]:   # terrace tables with umbrellas
		var t: Vector3 = c + b * Vector3(tx, 0, 3.6)
		_m.cyl(wood, t, 0.08, 0.08, 2.4, 6)
		_m.cyl(white, t + Vector3(0, 0.75, 0), 0.7, 0.7, 0.08, 10)
		_m.cyl(red, t + Vector3(0, 2.2, 0), 1.5, 0.0, 0.6, 8)
		_m.solid(t + Vector3(0, 0.4, 0), Vector3(1.0, 0.8, 1.0), b)
	var at: Vector3 = c + b * Vector3(0, 4.7, 0.6)
	_city._place("res://assets/city2/new/neon-sign-open.glb", at.x / S, at.z / S, 3.0, rad_to_deg(yaw), false, false, at.y)


# ---------------------------------------------------------------- textured GLB buildings
func _load_glbs() -> void:
	_models.load_glb(GLB + "parking_garage.glb", {"Garage": ["@scene"]}, 1.0)
	_models.load_glb(GLB + "chicago_buildings.glb", {"ChiA": ["*black*", "Bricks_4", "Bulbs_5"], "ChiB": ["Building_6"]}, 1.0, ["ChiA", "ChiB"])
	_models.load_glb(GLB + "roadside_shop_cafe.glb", {"RoadShop": ["roadsideshop"]}, 0.05, ["RoadShop"])   # the file is in 1/20 m units
	var rg := {}
	for n in R_HOUSES + R_SHEDS + R_STORES + R_DINERS:
		rg[n] = [n]
	# sheds / huts stay as they are (no windows painted over corrugated metal); houses, shops and diners get lit windows
	var glow: Array = []
	for n in R_HOUSES + R_STORES + R_DINERS:
		glow.append(n)
	_models.load_glb(GLB + "rural_buildings.glb", rg, 1.0, glow)


## Footprint (plan units) of a model turned by yaw and scaled by k.
func _glb_foot(key: String, yaw: float, k: float) -> Vector2:
	var sz: Vector3 = _models.size_of(key) * k
	var c: float = absf(cos(yaw))
	var n: float = absf(sin(yaw))
	return Vector2(sz.x * c + sz.z * n, sz.x * n + sz.z * c)


## ONE textured GLB building, one scale for all axes. trimesh = collision from the real triangles (garage: you can drive / walk in), else tight boxes.
## drop = how many model metres the floor sits above the model's lowest point.
func _glb(key: String, px: float, pz: float, yaw: float, k: float, trimesh: bool = false, drop: float = 0.0) -> bool:
	if not _models.has(key):
		return false
	var sz: Vector3 = _models.size_of(key) * k
	var f: Vector2 = _glb_foot(key, yaw, k)
	if not key.begins_with("Chi"):
		var nd: Vector2 = _nudge(px, pz, f.x * 0.5 / S, f.y * 0.5 / S)
		px = nd.x
		pz = nd.y
	_placed.append([key, px, pz, f.x * 0.5 / S, f.y * 0.5 / S])
	var g: Vector2 = _ground(px, pz, f.x, f.y)
	var base: float = _plinth(px, pz, f.x + 0.4, f.y + 0.4) if g.y - g.x > 0.8 else g.x - 0.05
	base -= drop * k
	var origin := Vector3(px * S, base, pz * S)
	var rot := Basis(Vector3.UP, yaw)
	_glb_origin = origin
	_models.put(key, origin, yaw, Vector3(k, k, k), _glb_level(key))
	_m.solid(origin + Vector3(0.0, -0.2, 0.0), Vector3(sz.x, 0.6, sz.z), rot)   # floor slab: no hole in the ground collision
	if trimesh:
		var place := Transform3D(rot * Basis.from_scale(Vector3(k, k, k)), origin)
		var faces := PackedVector3Array()
		for part in _models.parts_of(key):
			var xf: Transform3D = place * (part[1] as Transform3D)
			for v in (part[0] as Mesh).get_faces():
				faces.append(xf * v)
		var shape := ConcavePolygonShape3D.new()
		shape.backface_collision = true
		shape.set_faces(faces)
		var body := StaticBody3D.new()
		_glb_n += 1
		body.name = "GlbBody%d" % _glb_n
		body.set_meta("surface", "concrete")
		var cs := CollisionShape3D.new()
		cs.shape = shape
		body.add_child(cs)
		add_child(body)
	else:
		_m.solid(origin + rot * Vector3(0.0, sz.y * 0.5, 0.0), sz, rot)
	return true


## Picks a model of the list that fits the lot (scale k between kmin and kmax, never the same model twice in a row).
func _glb_pick(names: Array, x: float, z: float, w: float, d: float, kmax: float, kmin: float) -> bool:
	var yaw: float = _face_street(x, z)
	var first: int = _rng.randi() % names.size()
	for i in names.size():
		var key: String = names[(first + i) % names.size()]
		if not _models.has(key) or (key == _glb_last and i < names.size() - 1):
			continue
		var f: Vector2 = _glb_foot(key, yaw, 1.0)
		var k: float = minf(kmax, minf(w / f.x, d / f.y))
		if k < kmin:
			continue
		if _glb(key, x, z, yaw, k):
			_glb_last = key
			return true
	return false


func _reserve_chicago() -> void:
	for c in CHICAGO:
		if not _models.has(c[0]):
			continue
		var f: Vector2 = _glb_foot(c[0], c[3], c[4]) / S + Vector2(6.0, 6.0)
		_reserved.append(Rect2(c[1] - f.x * 0.5, c[2] - f.y * 0.5, f.x, f.y))


func _chicago() -> void:
	for c in CHICAGO:
		if not _glb(c[0], c[1], c[2], c[3], c[4]):
			continue
		var f: Vector2 = _glb_foot(c[0], c[3], c[4]) / S + Vector2(4.0, 4.0)
		_lots.append([Rect2(c[1] - f.x * 0.5, c[2] - f.y * 0.5, f.x, f.y), false])


## Window-pass level (CityWindows): 1 = homes, 1.4 = towers, 2 = shops / commercial (with a lit ground-floor shopfront).
func _glb_level(key: String) -> float:
	if key.begins_with("Chi"):
		return 1.4
	if key == "RoadShop" or key.begins_with("Rural_Store") or key.begins_with("Rural_Diner"):
		return 2.0
	return 1.0


# ---- parking garage at night: ceiling lights + a soft pool of light on the floor under each one
# Positions were measured on the real garage mesh: only where a floor AND the ceiling above it exist and no ramp / beam is in between.
# [floor y, ceiling y, [[x, z], ...]] in the model's own metres (before centring: z -2.485, y +0.5 are added below).
const GARAGE_LIGHTS := [[0.0, 3.25, [[-15.0, -15.0],[-15.0, -5.0],[-15.0, 5.0],[-15.0, 15.0],[-11.0, -15.0],[-11.0, -5.0],[-11.0, 5.0],[-11.0, 15.0],[-7.0, -15.0],[-7.0, -5.0],[-7.0, 5.0],[-7.0, 15.0],[-3.0, -15.0],[-3.0, -5.0],[-3.0, 5.0],[-3.0, 15.0],[1.0, -15.0],[1.0, -5.0],[1.0, 5.0],[1.0, 15.0],[5.0, -5.0],[5.0, 5.0],[9.0, -15.0],[9.0, -5.0],[9.0, 5.0],[9.0, 15.0],[13.0, -15.0],[13.0, -5.0],[13.0, 5.0],[13.0, 15.0]]],[3.5, 7.0, [[-11.0, -5.0],[-11.0, 5.0],[-7.0, -5.0],[-7.0, 5.0],[-3.0, -5.0],[-3.0, 5.0],[1.0, -5.0],[1.0, 5.0],[5.0, -5.0],[5.0, 5.0],[9.0, -5.0],[9.0, 5.0],[13.0, -5.0],[13.0, 5.0]]],[7.25, 10.5, [[-11.0, -5.0],[-11.0, 5.0],[-7.0, -5.0],[-7.0, 5.0],[-3.0, -5.0],[-3.0, 5.0],[1.0, -5.0],[1.0, 5.0],[5.0, -5.0],[5.0, 5.0],[9.0, -5.0],[9.0, 5.0],[13.0, -5.0],[13.0, 5.0]]]]
const GARAGE_SHIFT := Vector3(0.0, 0.5, 2.485)
const FIXTURE_SHADER := """
shader_type spatial;
render_mode unshaded, shadows_disabled;
global uniform float city_night;
void fragment() {
	ALBEDO = mix(vec3(0.62, 0.63, 0.62), vec3(1.0, 0.93, 0.72) * 2.2, city_night);
}
"""
const POOL_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;
global uniform float city_night;
void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = clamp(1.0 - dot(p, p), 0.0, 1.0);
	ALBEDO = vec3(1.0, 0.84, 0.55) * r * r * 0.55 * city_night;
}
"""


func _garage_lights(origin: Vector3, yaw: float) -> void:
	if _garage_mesh == null:
		_garage_mesh = _build_garage_light_mesh()
	var mi := MeshInstance3D.new()
	_glb_n += 1
	mi.name = "GarageLights%d" % _glb_n
	mi.mesh = _garage_mesh
	mi.transform = Transform3D(Basis(Vector3.UP, yaw), origin)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = 220.0
	add_child(mi)


func _build_garage_light_mesh() -> ArrayMesh:
	var fixtures := SurfaceTool.new()
	var pools := SurfaceTool.new()
	fixtures.begin(Mesh.PRIMITIVE_TRIANGLES)
	pools.begin(Mesh.PRIMITIVE_TRIANGLES)
	for lv in GARAGE_LIGHTS:
		var fy: float = float(lv[0]) + GARAGE_SHIFT.y
		var cy: float = float(lv[1]) + GARAGE_SHIFT.y
		for p in lv[2]:
			var c := Vector3(float(p[0]), 0.0, float(p[1]) + GARAGE_SHIFT.z)
			_add_box(fixtures, Vector3(c.x, cy - 0.08, c.z), Vector3(1.6, 0.06, 0.20))
			_add_pool(pools, Vector3(c.x, fy + 0.03, c.z), 2.3)
	var m := ArrayMesh.new()
	var fm := ShaderMaterial.new()
	fm.shader = Shader.new()
	fm.shader.code = FIXTURE_SHADER
	fixtures.set_material(fm)
	fixtures.commit(m)
	var pm := ShaderMaterial.new()
	pm.shader = Shader.new()
	pm.shader.code = POOL_SHADER
	pools.set_material(pm)
	pools.commit(m)
	return m


func _add_pool(st: SurfaceTool, c: Vector3, r: float) -> void:
	var q: Array = [Vector3(-r, 0, -r), Vector3(r, 0, -r), Vector3(r, 0, r), Vector3(-r, 0, r)]
	var uv: Array = [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]
	for i in [0, 2, 1, 0, 3, 2]:   # clockwise seen from above (Godot front side)
		st.set_uv(uv[i])
		st.add_vertex(c + (q[i] as Vector3))


func _add_box(st: SurfaceTool, c: Vector3, s: Vector3) -> void:
	var h: Vector3 = s * 0.5
	var faces: Array = [
		[Vector3(-h.x, -h.y, h.z), Vector3(h.x, -h.y, h.z), Vector3(h.x, h.y, h.z), Vector3(-h.x, h.y, h.z)],
		[Vector3(h.x, -h.y, -h.z), Vector3(-h.x, -h.y, -h.z), Vector3(-h.x, h.y, -h.z), Vector3(h.x, h.y, -h.z)],
		[Vector3(h.x, -h.y, h.z), Vector3(h.x, -h.y, -h.z), Vector3(h.x, h.y, -h.z), Vector3(h.x, h.y, h.z)],
		[Vector3(-h.x, -h.y, -h.z), Vector3(-h.x, -h.y, h.z), Vector3(-h.x, h.y, h.z), Vector3(-h.x, h.y, -h.z)],
		[Vector3(-h.x, h.y, h.z), Vector3(h.x, h.y, h.z), Vector3(h.x, h.y, -h.z), Vector3(-h.x, h.y, -h.z)],
		[Vector3(-h.x, -h.y, -h.z), Vector3(h.x, -h.y, -h.z), Vector3(h.x, -h.y, h.z), Vector3(-h.x, -h.y, h.z)],
	]
	for f in faces:
		for idx in [0, 2, 1, 0, 3, 2]:
			st.add_vertex(c + (f[idx] as Vector3))


## The two parking garages (the code-built ones stay only as a fallback when the GLB is missing).
func _garages() -> void:
	for g in GARAGES:
		var px: float = g[0]
		var pz: float = g[1]
		if not _glb("Garage", px, pz, g[2], 1.0, true, 0.5):
			if px < 0.0:
				_garage(px, pz)
			else:
				_parking(px, pz)
			continue
		_garage_lights(_glb_origin, g[2])
		# open the pavement where the two street ends of the garage lot meet the roads
		for a in HZ:
			if absf(a - pz) < 90.0:
				var edge: float = a + (8.0 if a < pz else -16.0)
				CitySidewalk.add_gap(Rect2(px * S - 9.0, edge * S, 18.0, 8.0 * S))


# ---------------------------------------------------------------- landmarks
func _mosque(px: float, pz: float) -> void:
	var y: float = _plinth(px, pz, 40.0, 40.0)
	var c := Vector3(px * S, y, pz * S)
	var wall := _mat("mosque", Color(0.93, 0.9, 0.82))
	var gold := _mat("gold", Color(0.85, 0.69, 0.29), 0.3, 0.8)
	var dark := _mat("dark", Color(0.17, 0.18, 0.2))
	var b := Basis(Vector3.UP, _face_street(px, pz))
	# prayer hall (back), arcade and courtyard (front)
	_m.block(wall, c + b * Vector3(0, 5.0, -7.0), Vector3(28.0, 10.0, 18.0), b)
	_m.cyl(wall, c + b * Vector3(0, 10.0, -7.0), 7.5, 7.5, 2.0, 16)
	_m.dome(gold, c + b * Vector3(0, 12.0, -7.0), 7.5)
	_m.cyl(gold, c + b * Vector3(0, 19.4, -7.0), 0.18, 0.0, 2.6, 6)
	for sx in [-10.0, 10.0]:
		_m.dome(gold, c + b * Vector3(sx, 10.0, -11.0), 2.8, 12, 4)
		_m.dome(gold, c + b * Vector3(sx, 10.0, -3.0), 2.8, 12, 4)
	for i in range(-2, 3):   # doors and windows
		_m.box(dark, c + b * Vector3(i * 5.2, 2.6 if i == 0 else 3.2, 2.05), Vector3(3.0 if i == 0 else 1.6, 5.2 if i == 0 else 3.6, 0.12), b)
		_m.cyl(gold, c + b * Vector3(i * 5.2, 10.0, 1.8), 0.35, 0.0, 1.1, 6)
	for i in 8:
		var ax: float = -17.5 + i * 5.0
		if absf(ax) > 3.0:
			_m.block(wall, c + b * Vector3(ax, 1.75, 17.0), Vector3(1.0, 3.5, 1.0), b)
	_m.box(wall, c + b * Vector3(0, 3.8, 17.0), Vector3(37.0, 0.7, 1.4), b)
	for sx in [-18.0, 18.0]:
		_m.block(wall, c + b * Vector3(sx, 1.75, 6.0), Vector3(1.0, 3.5, 22.0), b)
		var base: Vector3 = c + b * Vector3(sx, 0, 17.0)
		_m.cyl(wall, base, 1.7, 1.4, 26.0, 10)
		_m.cyl(gold, base + Vector3(0, 20.0, 0), 2.3, 2.3, 0.5, 10)
		_m.cyl(wall, base + Vector3(0, 26.0, 0), 1.0, 1.0, 4.0, 10)
		_m.cyl(gold, base + Vector3(0, 30.0, 0), 1.4, 0.0, 4.5, 10)
		_m.solid(base + Vector3(0, 13.0, 0), Vector3(2.8, 26.0, 2.8), b)
	_m.cyl(wall, c + b * Vector3(0, 0, 9.0), 2.2, 2.2, 0.7, 8)
	_m.solid(c + b * Vector3(0, 0.35, 9.0), Vector3(3.6, 0.7, 3.6), b)
	_steps(c + b * Vector3(0, 0, 20.0), b, 7.0)


## Stairs from a plinth floor down to the street side ground (`top` = middle of the floor edge).
func _steps(top: Vector3, b: Basis, width: float) -> void:
	var out_dir: Vector3 = b.z
	var probe: Vector3 = top + out_dir * 4.0
	var drop: float = top.y - _city.mesh_y(probe.x, probe.z)
	if drop < 0.3:
		return
	var run: float = maxf(drop * 1.8, 2.0)
	var ang: float = atan2(drop, run)
	var rb: Basis = b * Basis(Vector3.RIGHT, ang)
	var mid: Vector3 = top + out_dir * run * 0.5 + Vector3(0, -drop * 0.5, 0) - rb.y * 0.25
	_m.block(_mat("plinth", Color(0.55, 0.53, 0.5)), mid, Vector3(width, 0.5, Vector2(run, drop).length() + 0.6), rb)


func _stadium(px: float, pz: float) -> void:
	var y: float = _plinth(px, pz, 68.0, 56.0)
	var c := Vector3(px * S, y, pz * S)
	var white := _mat("white", Color(0.93, 0.92, 0.88))
	var metal := _mat("metal", Color(0.55, 0.6, 0.63), 0.45, 0.6)
	var seats := [_mat("seatblue", Color(0.12, 0.3, 0.62)), _mat("seatred", Color(0.7, 0.2, 0.18))]
	_m.box(_mat("grass", Color(0.2, 0.5, 0.2)), c + Vector3(0, 0.05, 0), Vector3(40.0, 0.1, 26.0))
	_m.box(white, c + Vector3(0, 0.11, 0), Vector3(0.2, 0.02, 26.0))
	for side in [-1.0, 1.0]:
		_m.box(white, c + Vector3(0, 0.11, side * 13.0), Vector3(40.0, 0.02, 0.2))
		_m.box(white, c + Vector3(side * 20.0, 0.11, 0), Vector3(0.2, 0.02, 26.0))
		for post in [-3.0, 3.0]:
			_m.block(white, c + Vector3(side * 20.2, 1.2, post), Vector3(0.18, 2.4, 0.18))
		_m.block(white, c + Vector3(side * 20.2, 2.45, 0), Vector3(0.18, 0.18, 6.2))
	var seg := 32
	for i in seg:
		var a: float = TAU * (float(i) + 0.5) / float(seg)
		if absf(cos(a)) > 0.985:   # two entrances, east and west
			continue
		for tier in 3:
			var rx: float = 25.0 + tier * 3.0
			var rz: float = 18.5 + tier * 3.0
			var p := Vector3(cos(a) * rx, 0, sin(a) * rz)
			var tang := Vector3(-sin(a) * rx, 0, cos(a) * rz)
			var b := Basis(Vector3.UP, atan2(-tang.z, tang.x))
			var length: float = tang.length() * TAU / float(seg) + 0.35
			var h: float = 1.0 + tier * 1.5
			_m.block(white, c + p + Vector3(0, h * 0.5, 0), Vector3(length, h, 3.0), b, "concrete", seats[tier % 2])
		var out := Vector3(cos(a) * 33.0, 0, sin(a) * 26.5)
		var tg := Vector3(-sin(a) * 33.0, 0, cos(a) * 26.5)
		_m.box(metal, c + out + Vector3(0, 5.0, 0), Vector3(tg.length() * TAU / float(seg) + 0.3, 10.0, 0.4), Basis(Vector3.UP, atan2(-tg.z, tg.x)))
		_m.solid(c + out + Vector3(0, 5.0, 0), Vector3(tg.length() * TAU / float(seg), 10.0, 0.4), Basis(Vector3.UP, atan2(-tg.z, tg.x)))
	var lamp := _glow("floodlamp", Color(1.0, 0.97, 0.85))
	for sx in [-32.0, 32.0]:
		for sz in [-26.0, 26.0]:
			_m.cyl(metal, c + Vector3(sx, 0, sz), 0.6, 0.35, 24.0, 8)
			_m.box(lamp, c + Vector3(sx, 24.6, sz), Vector3(3.6, 1.8, 1.0), Basis(Vector3.UP, atan2(-sx, -sz)))
			_m.solid(c + Vector3(sx, 12.0, sz), Vector3(1.0, 24.0, 1.0))


func _garage(px: float, pz: float) -> void:
	var y: float = _plinth(px, pz, 44.0, 40.0)
	var c := Vector3(px * S, y, pz * S)
	var metal := _mat("metal", Color(0.55, 0.6, 0.63), 0.45, 0.6)
	var orange := _mat("orange", Color(0.88, 0.48, 0.16))
	var dark := _mat("dark", Color(0.17, 0.18, 0.2))
	_m.block(metal, c + Vector3(0, 5.0, -9.0), Vector3(42.0, 10.0, 20.0))
	_m.box(orange, c + Vector3(0, 10.5, -9.0), Vector3(43.5, 1.0, 21.5))
	for i in [-1.0, 0.0, 1.0]:
		_m.box(dark, c + Vector3(i * 13.5, 3.4, 1.06), Vector3(10.0, 6.8, 0.12))
		_m.box(orange, c + Vector3(i * 13.5, 7.1, 1.1), Vector3(10.6, 0.5, 0.2))
	_m.box(dark, c + Vector3(0, 0.04, 10.0), Vector3(42.0, 0.08, 18.0))


func _parking(px: float, pz: float) -> void:
	var y: float = _plinth(px, pz, 60.0, 60.0)
	var c := Vector3(px * S, y, pz * S)
	var white := _mat("white", Color(0.93, 0.92, 0.88))
	_m.box(_mat("asphalt", Color(0.2, 0.21, 0.23), 0.95), c + Vector3(0, 0.03, 0), Vector3(58.0, 0.06, 58.0))
	for row in [-20.0, 0.0, 20.0]:
		for i in 14:
			_m.box(white, c + Vector3(-26.0 + i * 4.0, 0.07, row), Vector3(0.15, 0.02, 7.0))
	for sx in [-27.0, 27.0]:
		for sz in [-27.0, 27.0]:
			_m.cyl(_mat("dark", Color(0.17, 0.18, 0.2)), c + Vector3(sx, 0, sz), 0.2, 0.15, 7.0, 6)
			_m.box(_glow("parklamp", Color(1.0, 0.85, 0.55)), c + Vector3(sx, 7.1, sz), Vector3(1.0, 0.4, 1.0))
			_m.solid(c + Vector3(sx, 3.5, sz), Vector3(0.45, 7.0, 0.45))


func _stunt_park(px: float, pz: float) -> void:
	var y: float = _plinth(px, pz, 60.0, 56.0)
	var c := Vector3(px * S, y, pz * S)
	var orange := _mat("orange", Color(0.88, 0.48, 0.16))
	var red := _mat("tile", Color(0.61, 0.29, 0.22))
	_m.box(_mat("asphalt", Color(0.2, 0.21, 0.23), 0.95), c + Vector3(0, 0.03, 0), Vector3(58.0, 0.06, 54.0))
	# [x, z, yaw] : the ramp rises toward its own -z
	for r in [[-16.0, 0.0, -PI * 0.5], [16.0, 0.0, PI * 0.5], [0.0, 17.0, 0.0]]:
		var b := Basis(Vector3.UP, r[2]) * Basis(Vector3.RIGHT, 0.3)
		var rise: float = sin(0.3) * 12.0
		var mid: Vector3 = c + Vector3(r[0], rise * 0.5 - 0.2, r[1])
		_m.block(orange, mid, Vector3(8.0, 0.4, 12.0), b, "metal")
	for i in range(-2, 3):
		_m.cyl(red, c + Vector3(i * 7.0, 0, -22.0), 1.2, 1.2, 2.0, 10)
		_m.solid(c + Vector3(i * 7.0, 1.0, -22.0), Vector3(2.1, 2.0, 2.1))
	_steps(c + Vector3(0, 0, 28.0), Basis.IDENTITY, 12.0)
	_steps(c + Vector3(30.0, 0, 0), Basis(Vector3.UP, PI * 0.5), 10.0)


func _park(px: float, pz: float, trees: Array) -> void:
	var y: float = _plinth(px, pz, 46.0, 52.0)
	var c := Vector3(px * S, y, pz * S)
	var stone := _mat("stone", Color(0.72, 0.69, 0.62))
	var water := _mat("pool", Color(0.15, 0.65, 0.78), 0.1, 0.2)
	var wood := _mat("wood", Color(0.42, 0.28, 0.17))
	_m.box(_mat("grass", Color(0.2, 0.5, 0.2)), c + Vector3(0, 0.03, 0), Vector3(45.0, 0.06, 51.0))
	_m.box(stone, c + Vector3(0, 0.07, 0), Vector3(5.0, 0.04, 51.0))
	_m.box(stone, c + Vector3(0, 0.08, 0), Vector3(45.0, 0.04, 5.0))
	# fountain
	_m.cyl(stone, c, 6.0, 6.0, 0.8, 20)
	_m.cyl(water, c + Vector3(0, 0.82, 0), 5.4, 5.4, 0.05, 20)
	_m.cyl(stone, c, 0.8, 0.6, 3.0, 10)
	_m.cyl(water, c + Vector3(0, 3.0, 0), 2.2, 2.2, 0.15, 14)
	_m.cyl(water, c + Vector3(0, 3.1, 0), 0.35, 0.0, 2.2, 8)
	_m.solid(c + Vector3(0, 0.4, 0), Vector3(9.5, 0.8, 9.5))
	_m.solid(c + Vector3(0, 1.5, 0), Vector3(1.4, 3.0, 1.4))   # the pedestal in the middle of the basin
	for i in 4:
		var b := Basis(Vector3.UP, i * PI * 0.5)
		_m.block(wood, c + b * Vector3(4.0, 0.45, 9.5), Vector3(2.6, 0.2, 0.8), b, "wood")
	for sx in [-22.0, 22.0]:
		for sz in [-26.0, 0.0, 26.0]:
			trees.append(Vector2(px + sx, pz + sz))


func _marina() -> void:
	var wood := _mat("wood", Color(0.42, 0.28, 0.17))
	var white := _mat("white", Color(0.93, 0.92, 0.88))
	var deck: float = maxf(_y(150.0, 408.0), 0.6) + 0.1
	for x in [110.0, 150.0, 190.0]:
		var wx: float = x * S
		_m.block(wood, Vector3(wx, deck - 0.25, 450.0 * S), Vector3(4.5, 0.5, 90.0 * S), Basis.IDENTITY, "wood")
		var z := 412.0
		while z <= 492.0:
			_m.cyl(wood, Vector3(wx - 2.0, -3.0, z * S), 0.2, 0.2, deck + 3.6, 6)
			_m.cyl(wood, Vector3(wx + 2.0, -3.0, z * S), 0.2, 0.2, deck + 3.6, 6)
			z += 20.0
		for bz in [438.0, 462.0, 486.0]:
			_boat(Vector3(wx + 6.2, 0.0, bz * S), white, _rng.randf() < 0.5)
	_m.block(wood, Vector3(150.0 * S, deck - 0.25, 408.0 * S), Vector3(90.0 * S, 0.5, 5.0), Basis.IDENTITY, "wood")


func _boat(p: Vector3, hull: Material, sail: bool) -> void:
	var deck_mat := _mat("seatblue", Color(0.12, 0.3, 0.62))
	_m.box(hull, p + Vector3(0, 0.15, 0), Vector3(3.0, 1.1, 7.0), Basis.IDENTITY, deck_mat)
	var a: Vector3 = p + Vector3(-1.5, 0.7, 3.5)
	var b: Vector3 = p + Vector3(1.5, 0.7, 3.5)
	var tip: Vector3 = p + Vector3(0, 0.7, 6.0)
	var keel: Vector3 = p + Vector3(0, -0.4, 3.5)
	_m.tri(deck_mat, a, b, tip, Vector3.UP)
	_m.tri(hull, a, tip, keel, Vector3(-1, -0.3, 0.5))
	_m.tri(hull, b, tip, keel, Vector3(1, -0.3, 0.5))
	if sail:
		_m.cyl(hull, p + Vector3(0, 0.7, 0.5), 0.08, 0.08, 8.0, 6)
		for side in [Vector3.RIGHT, Vector3.LEFT]:
			_m.tri(hull, p + Vector3(0, 2.0, 0.4), p + Vector3(0, 8.4, 0.4), p + Vector3(0, 2.0, -3.0), side)
	else:
		_m.box(hull, p + Vector3(0, 1.3, -0.6), Vector3(2.0, 1.2, 2.8))
	_m.solid(p + Vector3(0, 0.15, 0), Vector3(3.0, 1.1, 7.0), Basis.IDENTITY, "wood")


# ---------------------------------------------------------------- cable car (park -> hill top)
func _cable_car(a: Vector2, b: Vector2) -> void:
	var metal := _mat("metal", Color(0.55, 0.6, 0.63), 0.45, 0.6)
	var red := _mat("tile", Color(0.61, 0.29, 0.22))
	var dark := _mat("dark", Color(0.17, 0.18, 0.2))
	var ends: Array = []
	for p in [a, b]:
		var y: float = _plinth(p.x, p.y, 9.0, 9.0)
		var c := Vector3(p.x * S, y, p.y * S)
		for sx in [-3.8, 3.8]:
			for sz in [-3.8, 3.8]:
				_m.block(metal, c + Vector3(sx, 4.0, sz), Vector3(0.4, 8.0, 0.4))
		_m.box(red, c + Vector3(0, 8.3, 0), Vector3(9.4, 0.6, 9.4))
		ends.append(c + Vector3(0, 7.6, 0))
	var from: Vector3 = ends[0]
	var to: Vector3 = ends[1]
	_cable = PackedVector3Array([from])
	for t in [0.2, 0.62, 0.82]:
		var q: Vector3 = from.lerp(to, t)
		var ground: float = _city.mesh_y(q.x, q.z)
		q.y = maxf(q.y, ground + 12.0)
		_m.cyl(metal, Vector3(q.x, ground - 0.5, q.z), 0.7, 0.4, q.y - ground + 0.5, 8)
		_m.box(metal, q, Vector3(3.6, 0.3, 0.8), Basis(Vector3.UP, atan2(to.x - from.x, to.z - from.z)))
		_m.solid(Vector3(q.x, (ground + q.y) * 0.5, q.z), Vector3(1.1, q.y - ground, 1.1))
		_cable.append(q)
	_cable.append(to)
	for i in _cable.size() - 1:
		var seg: Vector3 = _cable[i + 1] - _cable[i]
		var bs := Basis.looking_at(seg.normalized(), Vector3.UP)
		for off in [-1.5, 1.5]:
			_m.box(dark, (_cable[i] + _cable[i + 1]) * 0.5 + bs.x * off, Vector3(0.1, 0.1, seg.length()), bs)
	for i in 2:
		var cab := Node3D.new()
		cab.name = "Cabin%d" % i
		add_child(cab)
		var parts := [[Vector3(2.0, 1.1, 2.4), Vector3(0, -3.0, 0), red], [Vector3(1.9, 0.9, 2.3), Vector3(0, -2.0, 0), _mat("glass", Color(0.45, 0.65, 0.75), 0.1, 0.4)],
				[Vector3(2.2, 0.2, 2.6), Vector3(0, -1.45, 0), red], [Vector3(0.12, 1.4, 0.12), Vector3(0, -0.7, 0), dark]]
		for d in parts:
			var bm := BoxMesh.new()
			bm.size = d[0]
			bm.material = d[2]
			var mi := MeshInstance3D.new()
			mi.mesh = bm
			mi.position = d[1]
			cab.add_child(mi)
		_cabins.append(cab)
	_move_cabins()


func _cable_point(k: float) -> Vector3:
	var f: float = clampf(k, 0.0, 1.0) * float(_cable.size() - 1)
	var i: int = mini(int(f), _cable.size() - 2)
	return _cable[i].lerp(_cable[i + 1], f - float(i))


func _move_cabins() -> void:
	if _cable.size() < 2:
		return
	for i in _cabins.size():
		var ph: float = fmod(_t / 45.0 + float(i), 2.0)   # 45 s each way, the two cabins pass each other
		var k: float = ph if ph <= 1.0 else 2.0 - ph
		var p: Vector3 = _cable_point(k)
		var ahead: Vector3 = _cable_point(minf(k + 0.02, 1.0)) - _cable_point(maxf(k - 0.02, 0.0))
		var side: Vector3 = ahead.cross(Vector3.UP).normalized()
		(_cabins[i] as Node3D).position = p + side * (1.5 if i == 0 else -1.5)
		(_cabins[i] as Node3D).rotation.y = atan2(ahead.x, ahead.z)


# ---------------------------------------------------------------- night lights
func _update_night() -> void:
	var sy: float = 1.0
	var dn: Node = get_tree().get_first_node_in_group("day_night") if is_inside_tree() else null
	if dn != null and dn.has_method("sun_direction"):
		sy = (dn.sun_direction() as Vector3).y
	var night: float = 1.0 - smoothstep(-0.18, 0.02, sy)
	for e in _night_mats:
		(e[0] as StandardMaterial3D).emission_energy_multiplier = float(e[1]) * night
	if _models != null:
		for m in _models.glow_mats:
			(m as BaseMaterial3D).emission_energy_multiplier = 1.8 * night


func _process(delta: float) -> void:
	_t += delta
	_move_cabins()
	_night_wait -= delta
	if _night_wait <= 0.0:
		_night_wait = 0.5
		_update_night()
