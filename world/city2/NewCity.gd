extends Node3D
## New RivalStreet city (900 x 675 m): river with 6 bridges, hills, beach all around, street grid painted by a shader,
## buildings from CityBuildings.gd, and the compressed props from assets/city2.
## Everything is built here in code from the plan in the HTML (units there x S = metres here).
## Phase 1: terrain + collision, river/sea, roads (shader), bridges, buildings, props, spawn points, sea wall.
## This node is named CityRoot at the origin: traffic / citizens / police find it there. Their data is baked on the device (BakeManager), terrain/sea/collision are built here at runtime.

const S: float = 0.75                 # plan units -> metres
const PW: float = 1200.0              # plan width / depth
const PD: float = 900.0
const CELL: float = 4.5               # metres per terrain cell (visual and collision are the same grid)
const NX: int = 201                   # 900 / 4.5 + 1
const NZ: int = 151                   # 675 / 4.5 + 1
const HZ := [-325.0, -200.0, -65.0, 75.0, 205.0, 325.0]
const VX := [-475.0, -350.0, -230.0, 230.0, 350.0, 475.0]
const CityBuildings = preload("res://world/city2/CityBuildings.gd")
## The ground shader reads the night / lamp-light globals, so it is loaded in _build_terrain AFTER CityGlobals.ensure() (a preload would run too early).
const GROUND_SHADER_PATH := "res://world/city2/city_ground.gdshader"
const CityGlobals = preload("res://world/city2/CityGlobals.gd")
const CityBake = preload("res://world/city2/CityBake.gd")
const CityWindows = preload("res://world/city2/CityWindows.gd")
const CityModels = preload("res://world/city2/CityModels.gd")
const CitySidewalk = preload("res://world/city2/CitySidewalk.gd")
const GS = preload("res://ui/GameSettings.gd")
const WATER_Y: float = -0.2          # level of the sea / river plane
const BRIDGE_FOOT: String = "bridge_walk"   # footsteps on the bridge decks: same sound as the streets (asphalt on the road, concrete on the sidewalk); the deck stays "asphalt" for tyres and bullets
const WATER_SHADER: Shader = preload("res://world/city2/city_water.gdshader")
static var GRASS_TEX: Texture2D = (load("res://assets/terrain/forest_floor_color.jpg") if ResourceLoader.exists("res://assets/terrain/forest_floor_color.jpg") else null)
static var ASPHALT_TEX: Texture2D = (load("res://assets/map/asphalt/asphalt_col.jpg") if ResourceLoader.exists("res://assets/map/asphalt/asphalt_col.jpg") else null)
static var SAND_TEX: Texture2D = (load("res://assets/terrain/beach_color.jpg") if ResourceLoader.exists("res://assets/terrain/beach_color.jpg") else null)
static var ROCK_TEX: Texture2D = (load("res://assets/terrain/rock_color.jpg") if ResourceLoader.exists("res://assets/terrain/rock_color.jpg") else null)
const PAVING_TEX: Texture2D = preload("res://assets/city2/sidewalk_tiles_color.jpg")   # was sidewalk_pavers.jpg (file not shipped)

var _rng := RandomNumberGenerator.new()
var _heights := PackedFloat32Array()
var _water: MeshInstance3D

## Sections 2-3: true while the new city is in the tree. Traffic cars and citizens then follow road_y() instead of a flat plane.
static var active: bool = false
static var lot_img: Image = null        # section 2: R = concrete slab, G = forecourt asphalt (2 plan units per pixel)
var _ground_mat: ShaderMaterial
static var _H := PackedFloat32Array()   # the terrain grid (same array as the ground mesh / collision)


# ---------------------------------------------------------------- terrain function (plan units in, metres out)
static func _cl(v: float, a: float, b: float) -> float:
	return maxf(a, minf(b, v))

static func _sm(a: float, b: float, v: float) -> float:
	var t := _cl((v - a) / (b - a), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)

static func river_x(z: float) -> float:
	return sin(z * 0.008) * 110.0

static func _hill(x: float, z: float, a: float, b: float, r: float, h: float) -> float:
	return h * (1.0 - _sm(0.0, r, Vector2(x - a, z - b).length()))

static func _edge(x: float, z: float) -> float:
	var m := minf(PW * 0.5 - absf(x), PD * 0.5 - absf(z))
	return m + sin(x * 0.025 + z * 0.019) * 11.0 * (1.0 - _sm(60.0, 110.0, m))

## Level building pads [x, z, half x, half z (plan units), old height (unused now)]: the big places stand on flat ground. Their height is
## now the levelled city field at the pad centre (PADS[i][4] is kept only so the bake signature stays the same). Around a pad the terrain is
## only allowed to rise / fall by PAD_SLOPE, so there are no cliffs and the streets stay drivable.
const PADS := [[290.0, -135.0, 30.0, 30.0, 42.0], [290.0, 5.0, 46.0, 39.0, 22.0], [412.0, 5.0, 32.0, 36.0, 22.0],
		[412.0, 268.0, 44.0, 48.0, 36.0], [290.0, 140.0, 34.0, 34.0, 18.0], [290.0, 265.0, 32.0, 32.0, 24.0],
		[-412.0, -132.0, 40.0, 38.0, 6.0]]
const PAD_SLOPE: float = 0.4

# ---- section 1: streets are flat across and gently graded along (max 4 %), terrain is levelled around them
## City field: the hills are lowered to the largest surface that stays below them with a gradient of FIELD_G (a lower Lipschitz envelope,
## built once on the terrain grid). Streets then follow it, so a street never has to cross a big height difference.
const FIELD_G: float = 0.05    # was 0.022 (terrain looked flat): streets now climb at most ~5-7 %
## Street profile: between two junctions the height is eased from one junction height to the next; around each junction it is flat
## (PLATEAU plan units each side), so every crossing is level and both streets agree on its height.
const PLATEAU: float = 20.0
const ROAD_CORE: float = 15.0          # asphalt + sidewalk half width (plan units): exactly flat across
const ROAD_SHOULDER: float = 12.0      # plan units over which the flat street blends back into the ground (slope far below 25 %)
const CITY_X: float = 489.0            # streets are drawn / levelled up to here (beyond it the beach starts to fall away)
const CITY_Z: float = 339.0
const BANK_ROAD_OFF: float = 88.0      # river bank road: |x - river_x(z)| = 88

static var _fld := PackedFloat32Array()      # levelled field, plan units, on the terrain grid (NX x NZ, 6 plan units apart)
static var _hz_nodes := PackedFloat32Array() # HZ as floats (nodes of the vertical streets / bank roads)
static var _h_nodes: Array = []              # per horizontal street: PackedFloat32Array of junction x (west -> east)
static var _h_vals: Array = []               # ... and the junction heights (plan units)
static var _v_vals: Array = []               # per vertical street: junction heights along HZ
static var _b_vals: Array = []               # per bank road (west, east): junction heights along HZ
static var _pad_h := PackedFloat32Array()    # pad heights, plan units


static func _dry_plan(x: float, z: float) -> float:
	var d := absf(x - river_x(z))
	var hills: float = _hill(x, z, 370, -190, 300, 110) + _hill(x, z, 440, 270, 230, 70) + _hill(x, z, -520, -380, 260, 80) \
			+ _hill(x, z, -380, 250, 200, 45) + _hill(x, z, 60, -330, 170, 38)
	# gentle rolling swell (kept small so the street grid stays smooth; the lot pads and street profiles follow it)
	var roll: float = (sin(x * 0.019 + 1.3) * sin(z * 0.023 + 0.4) + 0.6 * sin(x * 0.041 + z * 0.037 + 2.0)) * 3.2 + 3.2
	return 8.0 + (hills + roll) * _sm(80, 220, d)


## Called once (first height query): builds the field and the junction tables. ~30 k cells, a few ms.
static func _build_tables() -> void:
	var f := PackedFloat32Array()
	f.resize(NX * NZ)
	for j in range(NZ):
		for i in range(NX):
			f[j * NX + i] = _dry_plan(-600.0 + float(i) * 6.0, -450.0 + float(j) * 6.0)
	var a: float = FIELD_G * 6.0
	var b: float = a * 1.41421356
	for _it in 2:
		for j in range(NZ):
			for i in range(NX):
				var k: int = j * NX + i
				var v: float = f[k]
				if i > 0:
					v = minf(v, f[k - 1] + a)
				if j > 0:
					v = minf(v, f[k - NX] + a)
					if i > 0:
						v = minf(v, f[k - NX - 1] + b)
					if i < NX - 1:
						v = minf(v, f[k - NX + 1] + b)
				f[k] = v
		for j in range(NZ - 1, -1, -1):
			for i in range(NX - 1, -1, -1):
				var k: int = j * NX + i
				var v: float = f[k]
				if i < NX - 1:
					v = minf(v, f[k + 1] + a)
				if j < NZ - 1:
					v = minf(v, f[k + NX] + a)
					if i < NX - 1:
						v = minf(v, f[k + NX + 1] + b)
					if i > 0:
						v = minf(v, f[k + NX - 1] + b)
				f[k] = v
	_fld = f
	_hz_nodes = PackedFloat32Array()
	for z in HZ:
		_hz_nodes.append(float(z))
	_h_nodes = []
	_h_vals = []
	for z in HZ:
		var r: float = river_x(z)
		var ns := PackedFloat32Array([VX[0], VX[1], VX[2], r - BANK_ROAD_OFF, r + BANK_ROAD_OFF, VX[3], VX[4], VX[5]])
		var vs := PackedFloat32Array()
		for n in ns:
			vs.append(_field(n, z))
		_h_nodes.append(ns)
		_h_vals.append(vs)
	_v_vals = []
	for x in VX:
		var vs := PackedFloat32Array()
		for z in HZ:
			vs.append(_field(x, z))
		_v_vals.append(vs)
	_b_vals = []
	for side in [-1.0, 1.0]:
		var vs := PackedFloat32Array()
		for z in HZ:
			vs.append(_field(river_x(z) + side * BANK_ROAD_OFF, z))
		_b_vals.append(vs)
	_pad_h = PackedFloat32Array()
	for p in PADS:
		_pad_h.append(_field(float(p[0]), float(p[1])))


## Levelled field at plan x / z (bilinear on the terrain grid).
static func _field(x: float, z: float) -> float:
	var fx: float = clampf((x + 600.0) / 6.0, 0.0, float(NX - 1) - 0.0001)
	var fz: float = clampf((z + 450.0) / 6.0, 0.0, float(NZ - 1) - 0.0001)
	var i: int = int(fx)
	var j: int = int(fz)
	var u: float = fx - float(i)
	var v: float = fz - float(j)
	var k: int = j * NX + i
	return (_fld[k] * (1.0 - u) + _fld[k + 1] * u) * (1.0 - v) + (_fld[k + NX] * (1.0 - u) + _fld[k + NX + 1] * u) * v


## Street profile along one street: flat at every junction, eased (max slope ~1.4 x field gradient) between two of them.
static func _prof(nodes: PackedFloat32Array, vals: PackedFloat32Array, t: float) -> float:
	var n: int = nodes.size()
	if t <= nodes[0]:
		return vals[0]
	if t >= nodes[n - 1]:
		return vals[n - 1]
	var k: int = 0
	while t > nodes[k + 1]:
		k += 1
	var a: float = nodes[k] + PLATEAU
	var b: float = nodes[k + 1] - PLATEAU
	if t <= a:
		return vals[k]
	if t >= b:
		return vals[k + 1]
	var u: float = (t - a) / (b - a)
	var e: float = u + (u * u * (3.0 - 2.0 * u) - u) * 0.35
	return vals[k] + (vals[k + 1] - vals[k]) * e


## Ground without the street corridors: levelled field + river + beach + the level pads (metres).
static func _base_height(x: float, z: float) -> float:
	var d := absf(x - river_x(z))
	var g: float = _field(x, z)
	g = -7.0 + (g + 7.0) * _sm(52, 66, d)
	var e := _edge(x, z)
	if e < 100.0:
		# waterline at e ~ 15, then a long gently rising sand beach (~1.35 m at e = 72), then the grass bank up to the city at e = 100
		var beach := -7.0 + 6.9 * _sm(0, 16, e) + 1.9 * _sm(16, 72, e) + 0.8 * _sm(72, 100, e)
		g = minf(g, beach + maxf(0.0, g - 2.6) * _sm(74, 100, e))
		# low dunes on the sand + soft mounds on the bank (far from the river and the streets, so roads are never touched)
		var far: float = _sm(100.0, 140.0, absf(x - river_x(z)))
		var dunes: float = (sin(x * 0.11 + z * 0.05) * sin(z * 0.09 - x * 0.03) * 0.35 + 0.35) * _sm(24, 40, e) * (1.0 - _sm(60, 74, e))
		var mounds: float = (sin(x * 0.045 + 0.7) * sin(z * 0.05 + 1.9) * 0.5 + 0.5) * 2.2 * _sm(74, 84, e) * (1.0 - _sm(92, 100, e))
		g += (dunes + mounds) * far
	g *= S
	g = _lot_pad(x, z, g)
	var lo := -1e9
	var hi := 1e9
	for k in PADS.size():
		var p: Array = PADS[k]
		var away: float = Vector2(maxf(absf(x - p[0]) - p[2], 0.0), maxf(absf(z - p[1]) - p[3], 0.0)).length() * S * PAD_SLOPE
		var ph: float = _pad_h[k] * S
		lo = maxf(lo, ph - away)
		hi = minf(hi, ph + away)
	return clampf(g, lo, maxf(lo, hi))


## Section 2: every grid lot of CityBuildings._grid is level (flat square of 19 plan units, eased out to the neighbours).
static func _lot_pad(x: float, z: float, g: float) -> float:
	var cx: float = -448.0 + round((x + 448.0) / 27.0) * 27.0
	var cz: float = -300.0 + round((z + 300.0) / 27.0) * 27.0
	if cx < -448.0 or cx > 450.0 or cz < -300.0 or cz > 300.0:
		return g
	var w: float = (1.0 - _sm(9.5, 13.5, absf(x - cx))) * (1.0 - _sm(9.5, 13.5, absf(z - cz)))
	if w <= 0.0 or absf(cx - river_x(cz)) < 104.0 or _edge(cx, cz) < 100.0:
		return g
	for a in HZ:
		if absf(cz - a) < 25.0:
			return g
	for a in VX:
		if absf(cx - a) < 25.0:
			return g
	for sp in CityBuildings.SPECIAL:
		if maxf(absf(cx - sp[0]), absf(cz - sp[1])) < sp[2]:
			return g
	return lerpf(g, _field(cx, cz) * S, w)


## Ground height in metres at plan coordinates (x, z). Cheap: one bilinear sample + a few comparisons (called tens of thousands of times).
## level ground pad under the gas station (plan coords): flat inside, blends back into the hill before the roads
const GAS_AT := Vector2(-290.0, 265.0)
static func height_plan(x: float, z: float) -> float:
	var y := _height_raw(x, z)
	var k: float = maxf((absf(x - GAS_AT.x) - 35.0) / 13.0, (absf(z - GAS_AT.y) - 31.0) / 13.0)
	if k >= 1.0:
		return y
	return lerpf(_height_raw(GAS_AT.x, GAS_AT.y), y, smoothstep(0.0, 1.0, maxf(k, 0.0)))


static func _height_raw(x: float, z: float) -> float:
	if _fld.is_empty():
		_build_tables()
	var base: float = _base_height(x, z)
	if absf(x) > CITY_X + ROAD_SHOULDER or absf(z) > CITY_Z + ROAD_SHOULDER:
		return base
	var d := absf(x - river_x(z))
	var wr: float = _sm(63.0, 66.0, d)          # the bridges (section 3) own the river itself
	var wh: float = _sm(56.0, 62.0, d)          # horizontal streets reach the bridge ends flat
	if wh <= 0.0:
		return base
	var reach: float = ROAD_CORE + ROAD_SHOULDER
	var fx: float = 1.0 - _sm(CITY_X, CITY_X + ROAD_SHOULDER, absf(x))
	var fz: float = 1.0 - _sm(CITY_Z, CITY_Z + ROAD_SHOULDER, absf(z))
	var sw: float = 0.0
	var acc: float = 0.0
	for k in 6:
		var dz: float = absf(z - float(HZ[k]))
		if dz < reach:
			var w: float = (1.0 - _sm(ROAD_CORE, reach, dz)) * fx * wh
			sw += w
			acc += w * (_prof(_h_nodes[k], _h_vals[k], x) * S - base)
	for m in 6:
		var dx: float = absf(x - float(VX[m]))
		if dx < reach:
			var w: float = (1.0 - _sm(ROAD_CORE, reach, dx)) * fz * wr
			sw += w
			acc += w * (_prof(_hz_nodes, _v_vals[m], z) * S - base)
	var s: float = cos(z * 0.008) * 0.88            # d river_x / dz
	var xc: float = river_x(z)
	for bi in 2:
		var off: float = (x - xc) - (BANK_ROAD_OFF if bi == 1 else -BANK_ROAD_OFF)
		var db: float = absf(off) / sqrt(1.0 + s * s)
		var core: float = 22.0 if (off > 0.0) == (bi == 0) else ROAD_CORE
		if db < core + ROAD_SHOULDER:
			var w: float = (1.0 - _sm(core, core + ROAD_SHOULDER, db)) * fz * wr
			var zp: float = z + off * s / (1.0 + s * s)   # foot of the perpendicular: no cross slope on the curved bank roads
			sw += w
			acc += w * (_prof(_hz_nodes, _b_vals[bi], zp) * S - base)
	if sw > 0.0:
		return base + acc / maxf(1.0, sw)
	return base

## Ground height in metres at WORLD x / z.
static func height_at(wx: float, wz: float) -> float:
	return height_plan(wx / S, wz / S)

static func p2w(x: float, z: float) -> Vector3:
	return Vector3(x * S, height_plan(x, z), z * S)

## Places shown as icons on the minimap: [icon id (ui/Icons.gd), world x, world z]. Same plan positions as _build_props (the police station is
## corrected by the minimap from its real node, it can be shifted into the slab).
static func map_places() -> Array:
	return [["poi_police", -207.0, 140.0 * S], ["poi_gas", -290.0 * S, 265.0 * S], ["poi_hospital", 290.0 * S, 140.0 * S],
			["poi_school", 290.0 * S, 265.0 * S], ["poi_fire", -412.0 * S, 265.0 * S], ["poi_food", 412.0 * S, 300.0 * S]]

## Height of the drawn ground mesh at CityRoot-local x / z (the same triangles as the terrain mesh, so cars never float or sink).
static func mesh_y(wx: float, wz: float) -> float:
	if _H.is_empty():
		return height_at(wx, wz)
	var fx: float = clampf((wx + 450.0) / CELL, 0.0, float(NX - 1) - 0.0001)
	var fz: float = clampf((wz + 337.5) / CELL, 0.0, float(NZ - 1) - 0.0001)
	var i: int = int(floor(fx))
	var j: int = int(floor(fz))
	var u: float = fx - float(i)
	var v: float = fz - float(j)
	var a: float = _H[j * NX + i]
	var b: float = _H[j * NX + i + 1]
	var c: float = _H[(j + 1) * NX + i]
	var d: float = _H[(j + 1) * NX + i + 1]
	if u + v <= 1.0:
		return a + u * (b - a) + v * (c - a)
	return d + (1.0 - u) * (c - d) + (1.0 - v) * (b - d)

## Street surface height at CityRoot-local x / z: the bridge deck on the 6 bridges, the ground mesh everywhere else.
static func road_y(wx: float, wz: float) -> float:
	var px: float = wx / S
	var pz: float = wz / S
	var u: float = px - river_x(pz)
	if absf(u) < 66.0:
		for z in HZ:
			if absf(pz - z) <= 12.0:
				return load("res://world/city2/CityBridges.gd").deck_y(u, z, pz - z)
	return mesh_y(wx, wz)


func _exit_tree() -> void:
	active = false
	_H = PackedFloat32Array()


## Marks this node as the new city (other systems find it as "CityRoot", positioned at the origin).
func is_new_city() -> bool:
	return true


func _ready() -> void:
	active = true
	CityGlobals.ensure()
	CitySidewalk.reset_gaps()
	lot_img = null
	_rng.seed = 11
	_build_terrain()
	_build_water()
	_build_sea_limits()
	_build_bridges()
	_build_buildings()
	_build_sidewalks()
	_build_props()
	_build_spawns()
	_build_dressing()


# ---------------------------------------------------------------- section 2: sidewalks + lot floors
func _build_sidewalks() -> void:
	# entrances of the special places (same rects as ENT in city_ground.gdshader): the kerb is cut there
	for r in [[-424.0, 165.0, -400.0, 197.5], [396.0, 212.5, 428.0, 226.3], [396.0, 303.7, 428.0, 317.5], [142.0, 332.5, 158.0, 362.0]]:
		CitySidewalk.add_gap(Rect2(r[0] * S, r[1] * S, (r[2] - r[0]) * S, (r[3] - r[1]) * S))
	var root := Node3D.new()
	root.name = "Sidewalks"
	add_child(root)
	CitySidewalk.new().build(root, self)


func set_lots(rects: Array) -> void:
	var img := Image.create(600, 450, false, Image.FORMAT_RGB8)
	img.fill(Color.BLACK)
	for r in rects:
		var q: Rect2 = r[0]
		var p := Vector2i(int(floor((q.position.x + 600.0) * 0.5)), int(floor((q.position.y + 450.0) * 0.5)))
		var e := Vector2i(int(ceil((q.end.x + 600.0) * 0.5)), int(ceil((q.end.y + 450.0) * 0.5)))
		img.fill_rect(Rect2i(p, e - p), Color(0, 1, 0) if r[1] else Color(1, 0, 0))
	lot_img = img
	_ground_mat.set_shader_parameter("lot_mask", ImageTexture.create_from_image(img))


# ---------------------------------------------------------------- section 5: street furniture
## Lamps (baked light, breakable), palms and traffic lights: world/CityDressing.gd builds them from world/city2/CityNet.gd.
func _build_dressing() -> void:
	var d := Node3D.new()
	d.name = "CityDressing"
	d.set_script(load("res://world/CityDressing.gd"))
	add_child(d)


# ---------------------------------------------------------------- section 6: what is the ground made of?
## The same maths as city_ground.gdshader (painted streets), so the footsteps match what the player sees.
## Returns "asphalt" (street), "concrete" (sidewalk paving + kerb + stone banks), "sand" (beach: SurfaceLookup adds wet sand / wading),
## "gravel" (rock above 31 m) or "grass". x / z are CityRoot-local metres.
static func surface_at(wx: float, wz: float) -> String:
	var w: float = street_dist(wx, wz)
	if w < 7.5:
		return "asphalt"
	if w < 15.0:
		return "concrete"
	if lot_img != null:
		var px := Vector2i(int((wx / S + 600.0) * 0.5), int((wz / S + 450.0) * 0.5))
		if px.x >= 0 and px.y >= 0 and px.x < 600 and px.y < 450:
			var c: Color = lot_img.get_pixelv(px)
			if c.g > 0.5:
				return "asphalt"
			if c.r > 0.5:
				return "concrete"
	var h: float = mesh_y(wx, wz)
	var rd: float = absf(wx / S - river_x(wz / S))
	if rd < 63.0 and h >= 0.0:
		return "concrete"
	if h < 1.7:
		return "sand"
	if h > 31.0:
		return "gravel"
	return "grass"


## Footstep material on a bridge deck: the same answer the streets give (road = asphalt, sidewalk = concrete).
static func bridge_surface(wz: float) -> String:
	var qz: float = wz / S
	var d: float = 1.0e9
	for z in HZ:
		d = minf(d, absf(qz - float(z)))
	return "asphalt" if d < 7.5 else "concrete"


## Plan-unit distance to the nearest painted street centre line (1e9 = no street: outside the painted area or in the river).
static func street_dist(wx: float, wz: float) -> float:
	var qx: float = wx / S
	var qz: float = wz / S
	var rd: float = absf(qx - river_x(qz))
	if absf(qx) >= CITY_X or absf(qz) >= CITY_Z or rd <= 64.0:
		return 1.0e9
	var sl: float = cos(qz * 0.008) * 0.88
	var d: float = absf(rd - BANK_ROAD_OFF) / sqrt(1.0 + sl * sl)   # perpendicular distance to the (slanted) bank road, like the shader
	for z in HZ:
		d = minf(d, absf(qz - float(z)))
	for x in VX:
		d = minf(d, absf(qx - float(x)))
	return d


## Sidewalk paving + kerb (what the citizens may stand on).
static func is_paving(wx: float, wz: float) -> bool:
	var w: float = street_dist(wx, wz)
	return w >= 7.5 and w < 15.0


# ---------------------------------------------------------------- terrain
## Same inputs => same signature: grid size, the street/pad constants and 64 samples of the height function.
## If you change the terrain maths, change TERRAIN_BAKE_VERSION too (or delete baked/city/terrain.res).
const TERRAIN_BAKE_VERSION := 5   # 5 = hillier field, wide beach; 4 = section 3 (flat bridge approaches)


static func _terrain_sig() -> String:
	var parts := PackedStringArray([str(TERRAIN_BAKE_VERSION), str(NX), str(NZ), str(CELL), str(S), str(PAD_SLOPE), str(PADS), str(HZ), str(VX), str(GAS_AT)])
	for k in 64:
		var x: float = -440.0 + float(k % 8) * 125.0
		var z: float = -330.0 + float(k / 8) * 94.0
		parts.append(str(snappedf(height_at(x, z), 0.001)))
	return "|".join(parts).sha256_text()


func _build_terrain() -> void:
	var x0 := -450.0
	var z0 := -337.5
	var sig: String = _terrain_sig()
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	var baked: Dictionary = CityBake.load_terrain(sig, NX * NZ, (NX - 1) * (NZ - 1) * 6)
	if not baked.is_empty():
		_heights = baked["h"]
		verts = baked["v"]
		norms = baked["n"]
		uvs = baked["u"]
		idx = baked["i"]
	else:
		_heights.resize(NX * NZ)
		for j in range(NZ):
			for i in range(NX):
				_heights[j * NX + i] = height_at(x0 + i * CELL, z0 + j * CELL)
		verts.resize(NX * NZ)
		norms.resize(NX * NZ)
		uvs.resize(NX * NZ)
		for j in range(NZ):
			for i in range(NX):
				var k := j * NX + i
				verts[k] = Vector3(x0 + i * CELL, _heights[k], z0 + j * CELL)
				var hl := _heights[j * NX + maxi(i - 1, 0)]
				var hr := _heights[j * NX + mini(i + 1, NX - 1)]
				var hu := _heights[maxi(j - 1, 0) * NX + i]
				var hd := _heights[mini(j + 1, NZ - 1) * NX + i]
				norms[k] = Vector3(hl - hr, 2.0 * CELL, hu - hd).normalized()
				uvs[k] = Vector2(float(i) / float(NX - 1), float(j) / float(NZ - 1))
		idx.resize((NX - 1) * (NZ - 1) * 6)
		var n := 0
		for j in range(NZ - 1):
			for i in range(NX - 1):
				var a := j * NX + i
				var b := a + 1
				var c := a + NX
				var d := c + 1
				idx[n] = a; idx[n + 1] = b; idx[n + 2] = c
				idx[n + 3] = b; idx[n + 4] = d; idx[n + 5] = c
				n += 6
		CityBake.save_terrain(sig, {"h": _heights, "v": verts, "n": norms, "u": uvs, "i": idx})
	_H = _heights
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mat := ShaderMaterial.new()
	mat.shader = load(GROUND_SHADER_PATH) as Shader
	mat.set_shader_parameter("grass_tex", GRASS_TEX)
	mat.set_shader_parameter("asphalt_tex", ASPHALT_TEX)
	mat.set_shader_parameter("sand_tex", SAND_TEX)
	mat.set_shader_parameter("rock_tex", ROCK_TEX)
	mat.set_shader_parameter("paving_tex", PAVING_TEX)
	_ground_mat = mat
	mesh.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.name = "Terrain"
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	# collision: one HeightMapShape3D on the same grid (cheap)
	var shape := HeightMapShape3D.new()
	shape.map_width = NX
	shape.map_depth = NZ
	shape.map_data = _heights
	var body := StaticBody3D.new()
	body.name = "TerrainBody"
	body.set_meta("surface", "city_grid")
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.scale = Vector3(CELL, 1.0, CELL)
	body.add_child(cs)
	add_child(body)


func _build_water() -> void:
	var pm := PlaneMesh.new()
	pm.size = Vector2(4400.0, 4400.0)
	pm.subdivide_width = 1
	pm.subdivide_depth = 1
	var mat := ShaderMaterial.new()
	mat.shader = WATER_SHADER
	pm.material = mat
	_water = MeshInstance3D.new()
	_water.name = "Water"
	_water.mesh = pm
	_water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_water.position = Vector3(0, WATER_Y, 0)
	_water.set_meta("no_weather_overlay", true)
	add_child(_water)
	# deep floor under the sea so the water never shows the void
	var floor_mesh := PlaneMesh.new()
	floor_mesh.size = Vector2(4400.0, 4400.0)
	var fm := StandardMaterial3D.new()
	fm.albedo_color = Color(0.16, 0.2, 0.2)
	floor_mesh.material = fm
	var fi := MeshInstance3D.new()
	fi.name = "SeaFloor"
	fi.mesh = floor_mesh
	fi.position = Vector3(0, -6.0, 0)
	fi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(fi)
	var fb := StaticBody3D.new()
	fb.name = "SeaFloorBody"
	var fcs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(4400.0, 2.0, 4400.0)
	fcs.shape = box
	fcs.position = Vector3(0, -7.0, 0)
	fb.add_child(fcs)
	add_child(fb)


## Invisible walls around the beach so nobody walks out into the deep sea.
func _build_sea_limits() -> void:
	var body := StaticBody3D.new()
	body.name = "SeaLimit"
	var ext := Vector2(450.0 + 40.0, 337.5 + 40.0)
	for s in [[Vector3(ext.x, 20, 0), Vector3(2, 60, ext.y * 2)], [Vector3(-ext.x, 20, 0), Vector3(2, 60, ext.y * 2)],
			[Vector3(0, 20, ext.y), Vector3(ext.x * 2, 60, 2)], [Vector3(0, 20, -ext.y), Vector3(ext.x * 2, 60, 2)]]:
		var cs := CollisionShape3D.new()
		var b := BoxShape3D.new()
		b.size = s[1]
		cs.shape = b
		cs.position = s[0]
		body.add_child(cs)
	add_child(body)


# ---------------------------------------------------------------- small mesh helpers
func _mat(c: Color, rough: float = 0.8, metal: float = 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m

func _box(parent: Node3D, size: Vector3, pos: Vector3, mat: Material, collide: bool = false, yaw: float = 0.0) -> MeshInstance3D:
	var bm := BoxMesh.new()
	bm.size = size
	bm.material = mat
	var mi := MeshInstance3D.new()
	mi.mesh = bm
	mi.position = pos
	mi.rotation.y = yaw
	parent.add_child(mi)
	if collide:
		var sb := StaticBody3D.new()
		sb.set_meta("surface", "concrete")
		var cs := CollisionShape3D.new()
		var sh := BoxShape3D.new()
		sh.size = size
		cs.shape = sh
		sb.add_child(cs)
		mi.add_child(sb)
	return mi

func _bar(parent: Node3D, a: Vector3, b: Vector3, r: float, mat: Material) -> void:
	var cm := CylinderMesh.new()
	cm.top_radius = r
	cm.bottom_radius = r
	cm.height = a.distance_to(b)
	cm.radial_segments = 6
	cm.rings = 1
	cm.material = mat
	var mi := MeshInstance3D.new()
	mi.mesh = cm
	parent.add_child(mi)
	mi.position = (a + b) * 0.5
	var dir := (b - a).normalized()
	var up := Vector3.UP
	if absf(dir.dot(up)) > 0.999:
		mi.rotation = Vector3.ZERO if dir.y > 0.0 else Vector3(PI, 0, 0)
	else:
		var axis := up.cross(dir).normalized()
		mi.transform.basis = Basis(axis, up.angle_to(dir))


# ---------------------------------------------------------------- bridges (plan: suspension, arch, girder on the 6 cross streets)
func _build_bridges() -> void:
	var root := Node3D.new()
	root.name = "Bridges"
	add_child(root)
	load("res://world/city2/CityBridges.gd").new().build(root, ASPHALT_TEX)


# ---------------------------------------------------------------- buildings (section 7: world/city2/CityBuildings.gd) + trees
func _build_buildings() -> void:
	var root: Node3D = CityBuildings.new()
	root.name = "Buildings"
	add_child(root)
	var trees: Array = root.build(self, _rng)
	if trees.is_empty():
		return
	var items: Array = []
	for t in trees:
		items.append([t.x, t.y, _rng.randf() * 360.0, 0.0])
	_place_many("res://assets/city2/trees/maple_tree.glb", items, 7.0, true, -1000.0, 170.0)


# ---------------------------------------------------------------- props (GLBs from assets/city2 + old police station)
func _aabb_of(n: Node, xf: Transform3D, out: Array) -> void:
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		var a: AABB = xf * (n as MeshInstance3D).get_aabb()
		out[0] = a if out[0] == null else (out[0] as AABB).merge(a)
	for c in n.get_children():
		if c is Node3D:
			_aabb_of(c, xf * (c as Node3D).transform, out)


## Triangle collision for every mesh under `n` (xf = n's transform relative to the holder). The scale is baked into the points,
## so the shapes are never scaled nodes. backface_collision: nobody falls through a thin wall or a canopy from behind.
func _add_trimesh_shapes(n: Node, xf: Transform3D, body: StaticBody3D) -> void:
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null and (n as MeshInstance3D).visible:
		var faces: PackedVector3Array = (n as MeshInstance3D).mesh.get_faces()
		if faces.size() >= 3:
			var pts := PackedVector3Array()
			pts.resize(faces.size())
			for i in faces.size():
				pts[i] = xf * faces[i]
			var sh := ConcavePolygonShape3D.new()
			sh.backface_collision = true
			sh.set_faces(pts)
			var c := CollisionShape3D.new()
			c.shape = sh
			body.add_child(c)
	for c in n.get_children():
		if c is Node3D:
			_add_trimesh_shapes(c, xf * (c as Node3D).transform, body)


## Loads a scene, scales it so its longest horizontal side (or height if `by_height`) is `target` metres,
## sits it on the ground at plan (x, z) and adds a box collision of its footprint.
## Section 7: far props stop being drawn (each model is several draw calls). Strong phones see 100 %, weak GPUs 60 % of the distance.
static func _far_scale() -> float:
	return 0.6 if GS.is_weak_gpu() else 1.0


func _set_far(n: Node, dist: float) -> void:
	if n is GeometryInstance3D:
		var g := n as GeometryInstance3D
		g.visibility_range_end = dist
		g.visibility_range_end_margin = dist * 0.1
		g.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
	for c in n.get_children():
		_set_far(c, dist)


func _place(path: String, px: float, pz: float, target: float, yaw_deg: float = 0.0, by_height: bool = false, collide: bool = true, y_off: float = -1000.0, far: float = 0.0, trimesh: bool = false) -> Node3D:
	var ps := load(path) as PackedScene
	if ps == null:
		push_warning("NewCity: cannot load " + path)
		return null
	var inst := ps.instantiate() as Node3D
	var holder := Node3D.new()
	holder.name = path.get_file().get_basename()
	add_child(holder)
	holder.add_child(inst)
	var out := [null]
	_aabb_of(inst, Transform3D.IDENTITY, out)
	if out[0] == null:
		return holder
	var bb: AABB = out[0]
	var ref: float = bb.size.y if by_height else maxf(bb.size.x, bb.size.z)
	var sc: float = target / maxf(ref, 0.0001) if target > 0.0 else 1.0   # target <= 0: the model's own size (metres)
	inst.scale = Vector3(sc, sc, sc)
	inst.position = Vector3(-(bb.position.x + bb.size.x * 0.5) * sc, -bb.position.y * sc, -(bb.position.z + bb.size.z * 0.5) * sc)
	var p := p2w(px, pz)
	holder.position = Vector3(p.x, p.y if y_off < -999.0 else y_off, p.z)
	holder.rotation.y = deg_to_rad(yaw_deg)
	if collide and y_off < -999.0:   # on a slope: sit on the LOWEST ground under the footprint, never hang in the air
		var half := Vector2(bb.size.x, bb.size.z) * sc * 0.5
		for ix in [-1.0, 0.0, 1.0]:
			for iz in [-1.0, 0.0, 1.0]:
				var o := Vector3(ix * half.x, 0.0, iz * half.y).rotated(Vector3.UP, holder.rotation.y)
				holder.position.y = minf(holder.position.y, mesh_y(holder.position.x + o.x, holder.position.z + o.z))
	if far > 0.0:
		_set_far(inst, far * _far_scale())
	if collide:
		var sb := StaticBody3D.new()
		sb.set_meta("surface", "concrete")
		if y_off < -999.0:   # on the ground (not the ship in the water): a floor slab under the whole footprint, so the station and small buildings always have a floor
			var fcs := CollisionShape3D.new()
			var fsh := BoxShape3D.new()
			fsh.size = Vector3(bb.size.x * sc, 0.6, bb.size.z * sc)
			fcs.shape = fsh
			fcs.position = Vector3(0.0, -0.2, 0.0)
			sb.add_child(fcs)
		var cs := CollisionShape3D.new()
		var bxs: Array = [] if trimesh else CityModels.boxes_of(path)
		if trimesh:   # collision made from the model's own triangles (pillars, pumps, canopy posts, walls are exactly where they are drawn)
			cs.free()
			var had: int = sb.get_child_count()   # the floor slab, when there is one
			_add_trimesh_shapes(inst, inst.transform, sb)
			if sb.get_child_count() == had:   # nothing usable in the model: fall back to one box so it is never walk-through
				var fb := CollisionShape3D.new()
				var fbs := BoxShape3D.new()
				fbs.size = bb.size * sc
				fb.shape = fbs
				fb.position = Vector3(0, bb.size.y * sc * 0.5, 0)
				sb.add_child(fb)
		elif bxs.is_empty():   # no data: one box around the whole model
			var sh := BoxShape3D.new()
			sh.size = bb.size * sc
			cs.shape = sh
			cs.position = Vector3(0, bb.size.y * sc * 0.5, 0)
			sb.add_child(cs)
		else:                # tight boxes made from the real shape (building_boxes.json)
			cs.free()
			for b in bxs:
				var c2 := CollisionShape3D.new()
				var s2 := BoxShape3D.new()
				s2.size = Vector3(b[3], b[4], b[5]) * sc
				c2.shape = s2
				c2.position = Vector3(b[0], b[1], b[2]) * sc
				sb.add_child(c2)
		holder.add_child(sb)
	return holder


## Many copies of ONE glb (containers, umbrellas): the scene is read and measured once and every mesh part is drawn by MultiMeshInstance3Ds,
## instead of load + instantiate + AABB walk + a node tree per copy (same scale / grounding / far rules as _place, no collision).
## items = [[plan x, plan z, yaw degrees, extra height metres], ...]. Copies are grouped in 100 m cells so the far distance still works per cell.
## A model with per-surface material overrides falls back to the old one-by-one _place.
const MANY_CELL: float = 100.0


func _mesh_parts(n: Node, xf: Transform3D, out: Array) -> bool:
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		var mi := n as MeshInstance3D
		for si in mi.get_surface_override_material_count():
			if mi.get_surface_override_material(si) != null:
				return false
		out.append([mi.mesh, xf, mi.material_override, mi.cast_shadow])
	for c in n.get_children():
		if c is Node3D:
			if not _mesh_parts(c, xf * (c as Node3D).transform, out):
				return false
	return true


func _place_many(path: String, items: Array, target: float, by_height: bool = false, y_off: float = -1000.0, far: float = 0.0, collide_many: bool = false) -> void:
	if items.is_empty():
		return
	var ps := load(path) as PackedScene
	if ps == null:
		push_warning("NewCity: cannot load " + path)
		return
	var inst := ps.instantiate() as Node3D
	var parts: Array = []
	var ok: bool = inst != null and _mesh_parts(inst, Transform3D.IDENTITY, parts) and not parts.is_empty()
	var out := [null]
	if ok:
		_aabb_of(inst, Transform3D.IDENTITY, out)
		ok = out[0] != null
	if not ok:
		if inst != null:
			inst.free()
		for it in items:   # fallback: exactly the old behaviour
			var h := _place(path, float(it[0]), float(it[1]), target, float(it[2]), by_height, false, y_off, far)
			if h != null:
				h.position.y += float(it[3])
		return
	var bb: AABB = out[0]
	var ref: float = bb.size.y if by_height else maxf(bb.size.x, bb.size.z)
	var sc: float = target / maxf(ref, 0.0001)
	var rot: Basis = inst.transform.basis.orthonormalized()
	var fit := Transform3D(rot * Basis.from_scale(Vector3(sc, sc, sc)),
			Vector3(-(bb.position.x + bb.size.x * 0.5) * sc, -bb.position.y * sc, -(bb.position.z + bb.size.z * 0.5) * sc))
	inst.free()
	var cells: Dictionary = {}   # Vector2i -> Array of Transform3D (holder transforms)
	for it in items:
		var p := p2w(float(it[0]), float(it[1]))
		var pos := Vector3(p.x, p.y if y_off < -999.0 else y_off, p.z) + Vector3(0.0, float(it[3]), 0.0)
		var key := Vector2i(int(floor(pos.x / MANY_CELL)), int(floor(pos.z / MANY_CELL)))
		if not cells.has(key):
			cells[key] = []
		(cells[key] as Array).append(Transform3D(Basis(Vector3.UP, deg_to_rad(float(it[2]))), pos))
	var base_name: String = path.get_file().get_basename()
	var bxs: Array = CityModels.boxes_of(path)
	if not bxs.is_empty() and collide_many:   # one body, one tight box per copy (containers are solid)
		var body := StaticBody3D.new()
		body.name = base_name + "_Body"
		body.set_meta("surface", "metal")
		for key in cells:
			for xf in (cells[key] as Array):
				for b in bxs:
					var cb := CollisionShape3D.new()
					var sb2 := BoxShape3D.new()
					sb2.size = Vector3(b[3], b[4], b[5]) * sc
					cb.shape = sb2
					cb.transform = (xf as Transform3D) * Transform3D(Basis(), Vector3(b[0], b[1], b[2]) * sc)
					body.add_child(cb)
		add_child(body)
	for key in cells:
		var list: Array = cells[key]
		for pi in parts.size():
			var part: Array = parts[pi]
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = part[0] as Mesh
			mm.instance_count = list.size()
			for k in list.size():
				mm.set_instance_transform(k, (list[k] as Transform3D) * fit * (part[1] as Transform3D))
			var mmi := MultiMeshInstance3D.new()
			mmi.name = "%s_%d_%d_%d" % [base_name, key.x, key.y, pi]
			mmi.multimesh = mm
			if part[2] != null:
				mmi.material_override = part[2] as Material
			mmi.cast_shadow = int(part[3]) as GeometryInstance3D.ShadowCastingSetting
			add_child(mmi)
			if far > 0.0:
				_set_far(mmi, far * _far_scale())


func _windows(holder: Node3D, level: float) -> void:
	if holder != null:
		CityWindows.apply(holder, level, holder.position.y)


func _build_props() -> void:
	# landmarks (plan positions from the HTML)
	# police station with its yard (group "police_station": cops and cars come out of it). Yard faces west, gate to the south street.
	var station_at := Vector3(-207.0, mesh_y(-207.0, 140.0 * S), 140.0 * S)
	var before: int = get_child_count()
	PoliceStation.build(self, station_at, 180.0, true)
	for i in range(before, get_child_count()):
		CityWindows.apply(get_child(i), 1.4, station_at.y)
	var gas := _place("res://assets/city2/new/small_red_gas_station.glb", -290, 265, 0.0, 0.0, false, true, -1000.0, 0.0, true)   # trimesh: the old box list was not lined up with the drawn model
	if gas != null:
		gas.position.y += 0.14   # its own forecourt must sit above the lot paving
	_windows(gas, 2.0)
	_windows(_place("res://assets/city2/new/hospital-building-v2-lod0.glb", 290, 140, 0.0), 1.4)
	_windows(_place("res://assets/city2/new/school-building.glb", 290, 265, 0.0), 1.0)
	_windows(_place("res://assets/city2/new/fire-station-v1-lod0.glb", -412, 265, 0.0), 1.4)
	_windows(_place("res://assets/map/hungry_jacks_restaurant_low_poly.glb", 412, 300, 22.0), 2.0)
	# port: cranes, container stacks, the ship in the water
	for z in [-190.0, -110.0]:
		_place("res://assets/city2/new/port-container-crane.glb", -545, z, 34.0, 90.0, true, true, -1000.0, 450.0)
	var boxes: Array = []   # [plan x, plan z, yaw, extra height]: all containers are drawn as MultiMeshes by _place_many
	for i in range(24):
		var cx := -520.0 + float(i % 4) * 9.0
		var cz := -180.0 + float(i / 4) * 8.0
		var lvl := 1 if _rng.randf() < 0.3 else 0
		for l in range(lvl + 1):
			boxes.append([cx, cz, 0.0, 2.6 * float(l)])
	_place_many("res://assets/city2/new/shipping-container.glb", boxes, 6.0, false, -1000.0, 260.0, true)
	_place("res://assets/city2/new/cargo-container-ship.glb", -645, -150, 100.0, 90.0, false, true, -1.0, 700.0)
	# beach umbrellas along the sand
	var placed := 0
	var tries := 0
	var umbrellas: Array = []
	while placed < 40 and tries < 2000:
		tries += 1
		var ux := _rng.randf() * 1170.0 - 585.0
		var uz := _rng.randf() * 870.0 - 435.0
		var e := _edge(ux, uz)
		var y := height_plan(ux, uz)
		if e > 22.0 and e < 66.0 and absf(ux - river_x(uz)) > 75.0 and y > 0.2:
			umbrellas.append([ux, uz, _rng.randf() * 360.0, 0.0])
			placed += 1
	_place_many("res://assets/city2/new/beach-umbrella-v1-lod1.glb", umbrellas, 3.2, true, -1000.0, 150.0)


# ---------------------------------------------------------------- spawn points (4, on streets)
func _build_spawns() -> void:
	var root := Node3D.new()
	root.name = "SpawnPoints"
	add_child(root)
	var pts := [[-290.0, 10.0, 0.0], [232.0, 265.0, PI], [-412.0, -262.0, 0.5], [-7.2, -262.0, 0.0]]
	var i := 1
	for p in pts:
		var m := Marker3D.new()
		m.name = "Spawn%d" % i
		var w := p2w(p[0], p[1])
		m.position = Vector3(w.x, w.y + 1.0, w.z)
		m.set_meta("yaw", p[2])
		m.add_to_group("spawn_point")
		root.add_child(m)
		i += 1
