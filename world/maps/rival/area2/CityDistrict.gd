@tool
extends "res://world/maps/rival/area1/AirportDistrict.gd"
## Area 2 of the reference map: the dense waterfront city with its viaducts, port and parks.
## Layout = plan.json (tools/area2_bake.py). Ground, building, model and MultiMesh helpers come from the airport script.
const CITY_PLAN := "res://world/maps/rival/area2/plan.json"
const A := "res://assets/city2/"
const DistrictMask = preload("res://world/maps/rival/area1/DistrictMask.gd")
const CityModels = preload("res://world/city2/CityModels.gd")
const CityFarLod = preload("res://world/city2/CityFarLod.gd")
const CityStreets = preload("res://world/maps/rival/area2/CityStreets.gd")
const CityPort = preload("res://world/maps/rival/area2/CityPort.gd")
# hand-placed buildings: element 10 of a plan entry is the model; element 7 turns it (its front is the model's +Z)
const CITY_SET := "res://assets/city2/reused/city_building_set_1.glb"
const NY_SET := "res://assets/city2/reused/new_york_buildings.glb"
const SHOP_SET := "res://assets/city2/new/roadside_shop_cafe.glb"
const CHI_SET := "res://assets/city2/new/chicago_buildings.glb"
const RURAL_SET := "res://assets/city2/new/rural_buildings.glb"   # low houses and small stores for the outskirts
const CHI_UNIT := 0.32   # the Chicago blocks are 90 m wide in the file: this gives 4-storey shop fronts
const GROUND_CITY := "res://world/maps/rival/area2/city_ground_pbr.gdshader"   # loaded after CityGlobals.ensure() (it reads the lamp light)
const LampFx = preload("res://world/LampFx.gd")
const FOLIAGE := "res://world/maps/rival/area2/city_foliage.gdshader"
const FoliageTex = preload("res://world/maps/rival/FoliageTex.gd")
const HILL_SEAT := 0.75   # where a model building sits between its lowest (0) and highest (1) ground corner
const PLINTH := Color(0.36, 0.35, 0.33)
const LAMP_HEAD := 7.3   # street_light_prop.glb (4.15 m) x 1.8
const APRON := 6.0        # paved margin around every building
const SIDE_COL := Color(0.5, 0.5, 0.5)   # 0.5 = the tile texture unchanged
static var _tex_cache := {}
var _paved := PackedByteArray()
var _paved_rect := Rect2i()
const STACK := [Color(0.42, 0.07, 0.05), Color(0.05, 0.16, 0.36), Color(0.06, 0.25, 0.13), Color(0.55, 0.3, 0.04), Color(0.5, 0.5, 0.5)]
var plan_file := CITY_PLAN   # area 3 (the port) is the same builder with another plan
# lighter city for phones: keep one of every N (1 = keep all)
const KEEP_ONE_IN := {"lamps": 3, "trees": 3, "av_trees": 3, "palms": 2, "parked": 5}
const DROP_BUILDING_IN := 0   # 0 = none: plan.json already holds the thinned list

var _streets: CityStreets
var _deck := {}         # chunk -> SurfaceTool (deck asphalt)
var _flat := false      # piers stand level over the water, whatever the ground does
var _faces := {}        # chunk -> PackedVector3Array (driveable collision)

static func city_spawn() -> Vector3:
	var d: Dictionary = CityProject.plan(CITY_PLAN)
	var p := _open_spawn(d, Vector2(d["spawn"][0], d["spawn"][1]))
	return Vector3(p.x, d.get("spawn_y", d["y"]), p.y)


## The planned spot may lie under a bridge: take the nearest pavement in the open instead (same result for every player).
static func _open_spawn(d: Dictionary, from: Vector2) -> Vector2:
	if _spawn_clear(d, from):
		return from
	var best := from
	var best_d := 1.0e18
	for r in d["roads"]:
		var pts: Array = r[1]
		for i in pts.size() - 1:
			var a := Vector2(pts[i][0], pts[i][1])
			var b := Vector2(pts[i + 1][0], pts[i + 1][1])
			if Geometry2D.get_closest_point_to_segment(from, a, b).distance_to(from) > 250.0:
				continue
			var side := (b - a).normalized().orthogonal() * (float(r[0]) * 0.5 + 2.5)
			for k in int(a.distance_to(b) / 8.0):
				for s in [1.0, -1.0]:
					var q: Vector2 = a.move_toward(b, k * 8.0 + 4.0) + side * s
					var dd := q.distance_squared_to(from)
					if dd < best_d and _spawn_clear(d, q):
						best = q
						best_d = dd
	return best


## Room for the four spawn markers (6 m apart along +x): no bridge overhead, no building, not on the asphalt.
static func _spawn_clear(d: Dictionary, p: Vector2) -> bool:
	for k in 4:
		var q := p + Vector2(k * 6.0, 0.0)
		for dk in d["decks"]:
			for i in dk[1].size() - 1:
				var a := Vector2(dk[1][i][0], dk[1][i][1])
				var b := Vector2(dk[1][i + 1][0], dk[1][i + 1][1])
				if Geometry2D.get_closest_point_to_segment(q, a, b).distance_to(q) < float(dk[0]) * 0.5 + 5.0:
					return false
		for r in d["roads"]:
			var pts: Array = r[1]
			for i in pts.size() - 1:
				var a := Vector2(pts[i][0], pts[i][1])
				var b := Vector2(pts[i + 1][0], pts[i + 1][1])
				if Geometry2D.get_closest_point_to_segment(q, a, b).distance_to(q) < float(r[0]) * 0.5 + 0.5:
					return false
		for e in d["buildings"]:
			if q.distance_to(Vector2(e[0], e[1])) < Vector2(e[2], e[3]).length() * 0.5 + 1.5:
				return false
	return true


func _ready() -> void:
	P = CityProject.plan(plan_file).duplicate()   # thinned below: the stored plan stays whole
	_thin()
	Y = P["y"]
	_rng.seed = 202
	seg_m = 9.0 if P.get("relief", false) else 1.0e9
	_slice = Time.get_ticks_msec()
	await _city_ground()
	await _breath()
	var facade := _facade_mat()
	await _city_buildings(facade)
	_viaducts()
	await _breath()
	if plan_file == CITY_PLAN:
		await CityPort.new().build(self)
	await _port_yard()
	var gm := _ground_mat()
	if P.get("relief", false):
		gm.set_shader_parameter("ground_y", -1000.0)   # every city layer takes the same small bias...
		gm.set_shader_parameter("far_bias", 0.012)     # ...plus this one far away
	_commit(_ground, gm, false)
	await _breath()
	var dm := _ground_mat()
	dm.set_shader_parameter("ground_y", 100000.0)   # no depth bias up in the air
	_commit(_deck, dm, true)
	_commit(_walls, facade, true)
	await _breath()
	_city_models()
	await _breath()
	await _city_props()
	_collide()
	_finish()


# bridge ramps that crossed a street at car height: n -> [metres kept at street level, slope after that]
const RAMP_FIX := {0: [30.0, 0.09], 1: [30.0, 0.12], 2: [20.0, 0.07]}

## Keeps the start of those ramps flat until the cross street is behind, then climbs steeper.
func _fix_ramps() -> void:
	var decks: Array = P["decks"].duplicate(true)   # the stored plan stays whole
	for n in RAMP_FIX:
		if n >= decks.size():
			continue
		var pts: Array = decks[n][1]
		var top := 0.0
		for q in pts:
			top = maxf(top, float(q[2]))
		var run := 0.0
		for i in pts.size():
			if i > 0:
				run += _v(pts[i - 1]).distance_to(_v(pts[i]))
			if run > 260.0:
				break
			pts[i][2] = clampf((run - float(RAMP_FIX[n][0])) * float(RAMP_FIX[n][1]), 0.15, top)
	P["decks"] = decks


## Does a bridge deck pass through this building?
func _hits_deck(e: Array) -> bool:
	var c := Vector2(e[0], e[1])
	var ax := Vector2.from_angle(deg_to_rad(e[7])) * float(e[2]) * 0.5
	var az := Vector2.from_angle(deg_to_rad(float(e[7]) + 90.0)) * float(e[3]) * 0.5
	var foot := PackedVector2Array([c - ax - az, c + ax - az, c + ax + az, c - ax + az])
	for dk in P["decks"]:
		var half: float = float(dk[0]) * 0.5
		var pts: Array = dk[1]
		for i in pts.size() - 1:
			var a := _v(pts[i])
			var b := _v(pts[i + 1])
			if Geometry2D.get_closest_point_to_segment(c, a, b).distance_to(c) > half + ax.length() + az.length():
				continue
			if (float(pts[i][2]) + float(pts[i + 1][2])) * 0.5 >= float(e[4]) + 1.0:
				continue   # the deck goes over the roof
			var side := (b - a).normalized().orthogonal() * half
			if not Geometry2D.intersect_polygons(foot, PackedVector2Array([a + side, b + side, b - side, a - side])).is_empty():
				return true
	return false


func _thin() -> void:
	if P.has("decks"):
		if plan_file == CITY_PLAN:
			_fix_ramps()
		P["buildings"] = P["buildings"].filter(func(e): return not _hits_deck(e))
	if plan_file == CITY_PLAN:   # the plain boxes on the quays: CityPort builds warehouses there instead
		P["buildings"] = P["buildings"].filter(func(e): return not (e.size() > 8 and e.size() <= 10 and String(e[8]) == "box"))
	for key in KEEP_ONE_IN:
		if P.has(key):
			var kept := []
			for i in range(0, P[key].size(), KEEP_ONE_IN[key]):
				kept.append(P[key][i])
			P[key] = kept
	if DROP_BUILDING_IN > 0:
		var kept := []
		for i in P["buildings"].size():
			if i % DROP_BUILDING_IN != DROP_BUILDING_IN - 1 or P["buildings"][i].size() > 10:
				kept.append(P["buildings"][i])
		P["buildings"] = kept


# ───────────── ground ─────────────
func _ground_mat() -> ShaderMaterial:
	CityGlobals.ensure()
	var m := ShaderMaterial.new()
	m.shader = load(GROUND_CITY)
	m.set_shader_parameter("albedo_arr", load("res://assets/terrain/terrain_albedo.jpg"))
	m.set_shader_parameter("asphalt_tex", _mip("res://assets/map/asphalt/asphalt_col.jpg"))
	m.set_shader_parameter("sidewalk_tex", _mip("res://assets/city2/sidewalk_tiles_color.jpg"))
	return m


## These textures are imported without mipmaps: build them once, or the streets shimmer far away.
static func _mip(path: String) -> Texture2D:
	if not _tex_cache.has(path):
		var t := load(path) as Texture2D
		var img := t.get_image()
		if img.is_compressed():
			img.decompress()
		img.generate_mipmaps()
		_tex_cache[path] = ImageTexture.create_from_image(img)
	return _tex_cache[path]


## Marks the 4 m cells whose centre lies in the oriented rectangle: no grass, bushes or trees there.
func _pave(centre: Vector2, ux: Vector2, half_u: float, half_v: float) -> void:
	var uy := ux.orthogonal()
	var ext := Vector2(absf(ux.x) * half_u + absf(uy.x) * half_v, absf(ux.y) * half_u + absf(uy.y) * half_v)
	for cz in range(floori((centre.y - ext.y) / 4.0), floori((centre.y + ext.y) / 4.0) + 1):
		for cx in range(floori((centre.x - ext.x) / 4.0), floori((centre.x + ext.x) / 4.0) + 1):
			var d := Vector2(cx * 4.0 + 2.0, cz * 4.0 + 2.0) - centre
			if absf(d.dot(ux)) <= half_u and absf(d.dot(uy)) <= half_v and _paved_rect.has_point(Vector2i(cx, cz)):
				_paved[(cz - _paved_rect.position.y) * _paved_rect.size.x + cx - _paved_rect.position.x] = 1


## Sidewalks along every street, a paved apron round every building, and the no-vegetation mask.
func _pavement() -> void:
	var box := Rect2(_v(P["lands"][0][0]), Vector2.ZERO) if not P["lands"].is_empty() else Rect2()
	for poly in P["lands"]:
		for p in poly:
			box = box.expand(_v(p))
	box = box.grow(40.0)
	_paved_rect = Rect2i(Vector2i((box.position / 4.0).floor()), Vector2i((box.size / 4.0).ceil()) + Vector2i.ONE)
	_paved.resize(_paved_rect.size.x * _paved_rect.size.y)
	_paved.fill(0)
	await _streets.pave()
	for e in P["buildings"]:
		var c := _v(e)
		var ux := Vector2.from_angle(deg_to_rad(float(e[7])))
		var hu := float(e[2]) * 0.5 + APRON
		var hv := float(e[3]) * 0.5 + APRON
		var uy := ux.orthogonal()
		_quad(c - ux * hu - uy * hv, c + ux * hu - uy * hv, c + ux * hu + uy * hv, c - ux * hu + uy * hv, 0.08, SIDE_COL, 1.0)
		_pave(c, ux, hu + 1.0, hv + 1.0)
		await _breath()
	DistrictMask.city = PackedByteArray()      # grass workers never see a half-written mask
	DistrictMask.city_rect = _paved_rect
	DistrictMask.city = _paved


func _gy(x: float, z: float) -> float:
	if _flat or not P.get("relief", false):
		return Y
	var host := get_parent()
	return host.height_at(x, z) if host != null and host.has_method("height_at") else Y


func _city_ground() -> void:
	_streets = CityStreets.new()
	await _streets.build(self, P)   # streets, junctions, sidewalks, markings, park paths
	for key: String in _streets.props:   # furniture placed from the street network: never inside a street
		P[key] = _streets.props[key]
	P["trees"] = P["trees"].filter(func(t): return not _streets.on_asphalt(_v(t), -1, 5.0) and not _streets.on_path(_v(t)))
	await _pavement()
	for p in P["parks"]:      # paths across the lawns
		_line([p[0], p[p.size() / 2]], 3.0, 0.14, Color(0.5, 0.43, 0.3), 1.0)
	for p in ([] if P.get("relief", false) else P["yards"]):   # on hills the painted terrain is the yard
		_polygon(p, 0.09, Color(0.2, 0.2, 0.2), 1.0)   # port yard (flat ground)
	for q in P.get("patches", []):      # beach, sports fields, ponds: [rgb, lift, polygon]
		_polygon(q[2], float(q[1]), Color(q[0][0], q[0][1], q[0][2]), 1.0)
	for q in P.get("walks", []):        # trails and park walks: [width, points, rgb]
		_line(q[1], float(q[0]), 0.18, Color(q[2][0], q[2][1], q[2][2]), 1.0)
	for q in P.get("breakwaters", []):  # low rock walls and marina docks: [height above sea, polygon]
		var keep := Y
		Y = float(q[0])
		_solid_deck(q[1], Color(0.3, 0.29, 0.27))
		Y = keep
	# quay walls down into the water and the piers
	for poly in P["lands"]:
		for i in poly.size():
			_wall_down(_v(poly[i]), _v(poly[(i + 1) % poly.size()]))
	for hole in P.get("holes", []):
		for i in hole.size():
			_wall_down(_v(hole[i]), _v(hole[(i + 1) % hole.size()]))
	for pier in P["piers"]:
		_flat = true
		_polygon(pier, 0.06, Color(0.36, 0.35, 0.33), 1.0)
		_flat = false
		var v := PackedVector2Array()
		for p in pier:
			v.append(_v(p))
		var idx := Geometry2D.triangulate_polygon(v)
		for t in range(0, idx.size(), 3):
			for j in 3:
				_face_at(v[idx[t]], Vector3(v[idx[t + j]].x, Y + 0.06, v[idx[t + j]].y))
		for i in v.size():
			_wall_down(v[i], v[(i + 1) % v.size()])


## Flat driveable slab standing in the water at height Y.
func _solid_deck(poly: Array, col: Color) -> void:
	_flat = true
	_polygon(poly, 0.06, col, 1.0)
	_flat = false
	var v := PackedVector2Array()
	for p in poly:
		v.append(_v(p))
	var idx := Geometry2D.triangulate_polygon(v)
	for t in range(0, idx.size(), 3):
		for j in 3:
			_face_at(v[idx[t]], Vector3(v[idx[t + j]].x, Y + 0.06, v[idx[t + j]].y))
	for i in v.size():
		_wall_down(v[i], v[(i + 1) % v.size()])


func _minus_holes(parts: Array) -> Array:
	for h in P.get("holes", []):
		var hole := PackedVector2Array()
		for p in h:
			hole.append(_v(p))
		var out := []
		for part in parts:
			var cut := Geometry2D.clip_polygons(part, hole)
			# a hole fully inside a cell comes back as two rings: cut the cell in halves through it
			if cut.size() == 2 and Geometry2D.is_polygon_clockwise(cut[0]) != Geometry2D.is_polygon_clockwise(cut[1]):
				var c := Vector2.ZERO
				for p in hole:
					c += p / hole.size()
				for half in [Rect2(c.x - 3000.0, c.y - 3000.0, 3000.0, 6000.0), Rect2(c.x, c.y - 3000.0, 3000.0, 6000.0)]:
					var rect := PackedVector2Array([half.position, Vector2(half.end.x, half.position.y), half.end, Vector2(half.position.x, half.end.y)])
					for piece in Geometry2D.intersect_polygons(part, rect):
						out.append_array(Geometry2D.clip_polygons(piece, hole))
			else:
				out.append_array(cut)
		parts = out
	return parts


func _land(points: Array) -> void:
	var land := PackedVector2Array()
	for p in points:
		land.append(_v(p))
	var box := Rect2(land[0], Vector2.ZERO)
	for p in land:
		box = box.expand(p)
	for i in range(floori(box.position.x / CHUNK), floori(box.end.x / CHUNK) + 1):
		for j in range(floori(box.position.y / CHUNK), floori(box.end.y / CHUNK) + 1):
			var o := Vector2(i, j) * CHUNK
			var cell := PackedVector2Array([o, o + Vector2(CHUNK, 0), o + Vector2(CHUNK, CHUNK), o + Vector2(0, CHUNK)])
			for part in _minus_holes(Geometry2D.intersect_polygons(cell, land)):
				var idx := Geometry2D.triangulate_polygon(part)
				for k in range(0, idx.size(), 3):
					_tri(part[idx[k]], part[idx[k + 1]], part[idx[k + 2]], 0.04, Color(0.3, 0.29, 0.28), 1.0)   # pavement slabs


func _wall_down(a: Vector2, b: Vector2) -> void:
	var st := _st(_walls, (a + b) * 0.5)
	var col := Color(0.33, 0.32, 0.3)
	var l := a.distance_to(b)
	for flip in [false, true]:   # seen from the sea and from a basin alike
		var p := b if flip else a
		var q := a if flip else b
		var n := (q - p).normalized().orthogonal()
		_face(st, [Vector3(p.x, Y + 0.05, p.y), Vector3(q.x, Y + 0.05, q.y), Vector3(q.x, -6.0, q.y), Vector3(p.x, -6.0, p.y)],
			Vector3(n.x, 0, n.y), col, 4.0, [Vector2(0, Y), Vector2(l, Y), Vector2(l, 0), Vector2(0, 0)])


# ───────────── buildings and empty lots ─────────────
func _city_buildings(facade: Material) -> void:
	var base := Y
	# one chunk at a time, committed when done: the whole city is never held in SurfaceTools at once
	var list: Array = P["buildings"].duplicate()
	list.sort_custom(func(a, b): return _chunk_of(a) < _chunk_of(b))
	var chunk := Vector2i.MAX
	var models := _building_models(list)
	var far := CityFarLod.new()
	for e in list:
		var c := Vector2(e[0], e[1])
		if _chunk_of(e) != chunk:
			_commit_wall_chunk(chunk, facade)
			chunk = _chunk_of(e)
		await _breath()
		var ax := Vector2.from_angle(deg_to_rad(e[7])) * float(e[2]) * 0.5
		var az := Vector2.from_angle(deg_to_rad(float(e[7]) + 90.0)) * float(e[3]) * 0.5
		var low := 1.0e9
		var high := -1.0e9
		for q in [c - ax - az, c + ax - az, c + ax + az, c - ax + az]:
			var g := _gy(q.x, q.y)
			low = minf(low, g)
			high = maxf(high, g)
		Y = low
		if e.size() > 10 and models.has(String(e[10])):
			var ang := deg_to_rad(float(e[7]))
			var base_y := lerpf(low, high, HILL_SEAT)
			if base_y - low > 0.2:   # on a slope: a concrete base under the model, down to the low corner
				_plinth(c, ax, az, low, base_y)
				_solid(c, ang, Vector3(float(e[2]), base_y - low, float(e[3])), low)
			models.put(String(e[10]), Vector3(c.x, base_y + 0.08, c.y), -ang, Vector3.ONE)
			far.add(models, String(e[10]), Vector3(c.x, base_y + 0.08, c.y), -ang)
			_solid(c, ang, Vector3(float(e[2]), float(e[4]), float(e[3])), base_y)
			continue
		var f: Array = e.duplicate()
		f[4] = float(e[4]) + (high - low)      # the uphill side keeps its full height
		_city_building(f)
	for e in P.get("lots", []):
		await _breath()
		Y = _gy(e[0], e[1])
		_lot(e)
	models.commit()
	var stand_ins := far.commit(self)
	for it in models.instances:   # near = full models, far = the cell's stand-in
		var mmi: MultiMeshInstance3D = it[0]
		var mid: Vector2 = (Vector2(it[1]) + Vector2(0.5, 0.5)) * CityModels.CHUNK
		var cell := CityFarLod.cell_of(Vector3(mid.x, 0.0, mid.y))
		if stand_ins.has(cell):
			mmi.visibility_parent = mmi.get_path_to(stand_ins[cell])
	Y = base


## World height of a building's roof (seated the same way _city_buildings seats it).
func _roof_y(e: Array) -> float:
	var c := Vector2(e[0], e[1])
	var ax := Vector2.from_angle(deg_to_rad(e[7])) * float(e[2]) * 0.5
	var az := Vector2.from_angle(deg_to_rad(float(e[7]) + 90.0)) * float(e[3]) * 0.5
	var low := 1.0e9
	var high := -1.0e9
	for q in [c - ax - az, c + ax - az, c + ax + az, c - ax + az]:
		var g := _gy(q.x, q.y)
		low = minf(low, g)
		high = maxf(high, g)
	if e.size() > 10:
		return lerpf(low, high, HILL_SEAT) + 0.08 + float(e[4])
	return high + float(e[4])


## Four concrete walls and a lid from `bottom` to `top` under a model building that stands on a slope. ax / az = half sides.
func _plinth(c: Vector2, ax: Vector2, az: Vector2, bottom: float, top: float) -> void:
	var u := ax.normalized()
	var v := az.normalized()
	_box(c, u, v, ax.length() * 2.0, az.length() * 2.0, bottom - 0.3, top - bottom + 0.38, PLINTH, PLINTH, 4.0)


## Loads only the models that the plan really uses.
func _building_models(list: Array) -> CityModels:
	var used := {}
	for e in list:
		if e.size() > 10:
			used[String(e[10])] = true
	var m := CityModels.new(self)
	m.lods = true
	if used.is_empty():
		return m
	var sets := {CITY_SET: [0.01, {}], NY_SET: [20.0, {}], SHOP_SET: [0.05, {}], CHI_SET: [CHI_UNIT, {}], RURAL_SET: [1.0, {}]}
	for key: String in used:
		if key == "RoadShop":
			sets[SHOP_SET][1][key] = ["roadsideshop"]
		elif key == "ChiRed":
			sets[CHI_SET][1][key] = ["Building_6"]
		elif key == "ChiDark":
			sets[CHI_SET][1][key] = ["Building black*"]
		elif key.begins_with("Rural_"):
			sets[RURAL_SET][1][key] = [key]
		elif key.begins_with("LM_") or key.begins_with("Filler_") or key == "Projects":
			sets[CITY_SET][1][key] = [key]
		else:
			sets[NY_SET][1][key] = [key]
	for path: String in sets:
		if not sets[path][1].is_empty():
			m.load_glb(path, sets[path][1], sets[path][0])
	return m


func _chunk_of(e: Array) -> Vector2i:
	return Vector2i(floori(float(e[0]) / CHUNK), floori(float(e[1]) / CHUNK))


func _commit_wall_chunk(k: Vector2i, mat: Material) -> void:
	if _walls.has(k):
		_commit({k: _walls[k]}, mat, true)
		_walls.erase(k)


# ───────────── container yard ─────────────
func _port_yard() -> void:
	for e in P.get("stacks", []):
		await _breath()
		var c := Vector2(e[0], e[1])
		var ax := Vector2.from_angle(deg_to_rad(e[2]))
		var az := ax.orthogonal()
		var levels: int = int(e[3])
		for i in levels:
			var col: Color = STACK[(int(e[4]) + (i if _rng.randf() < 0.25 else 0)) % STACK.size()]
			_box(c, ax, az, 12.2, 10.6, Y + 0.12 + i * 2.62, 2.58, col, col * 1.15, 8.0, 8.0)   # four boxes side by side
		_solid(c, ax.angle(), Vector3(12.2, levels * 2.62, 10.6), Y)
	var yellow := Color(0.8, 0.52, 0.04)
	for e in P.get("gantries", []):       # yard cranes straddling a block of stacks
		var c := Vector2(e[0], e[1])
		var ax := Vector2.from_angle(deg_to_rad(e[2]))
		var az := ax.orthogonal()
		var span: float = e[3]
		for s in [-1.0, 1.0]:
			for t in [-1.0, 1.0]:
				var leg: Vector2 = c + ax * s * span * 0.5 + az * t * 5.0
				_box(leg, ax, az, 1.2, 1.2, Y, 20.0, yellow, yellow, 4.0)
				_solid(leg, ax.angle(), Vector3(1.2, 20, 1.2), Y)
			_box(c + ax * s * span * 0.5, ax, az, 1.4, 11.0, Y + 1.2, 1.0, yellow * 0.6, yellow * 0.6, 4.0)
		for t in [-1.0, 1.0]:
			_box(c + az * t * 4.0, ax, az, span + 3.0, 1.2, Y + 20.0, 1.6, yellow, yellow, 4.0)
		_box(c + ax * _rng.randf_range(-0.3, 0.3) * span, ax, az, 4.0, 7.0, Y + 18.2, 1.8, Color(0.6, 0.6, 0.6), yellow, 4.0)


# ───────────── viaducts ─────────────
func _face_at(at: Vector2, v: Vector3) -> void:
	var k := Vector2i(floori(at.x / CHUNK), floori(at.y / CHUNK))
	if not _faces.has(k):
		_faces[k] = []
	(_faces[k] as Array).append(v)


func _strip(a: Vector3, b: Vector3, c: Vector3, d: Vector3, col: Color, kind: float, drive: bool) -> void:
	var at := Vector2(a.x, a.z)
	var st := _st(_deck, at)
	var q := [a, b, c, d]
	var order := [0, 1, 2, 0, 2, 3]
	var up: Vector3 = (q[2] - q[0]).cross(q[1] - q[0])
	if up.y < 0.0:
		order = [0, 2, 1, 0, 3, 2]
	for i in order:
		st.set_color(col)
		st.set_uv(Vector2(kind, 0.0))
		st.set_normal(Vector3.UP)
		st.add_vertex(q[i])
		if drive:
			_face_at(at, q[i])


func _on_other_deck(p: Vector2, me: int, h: float) -> bool:
	var decks: Array = P["decks"]
	for n in decks.size():
		if n == me:
			continue
		var w: float = decks[n][0]
		var pts: Array = decks[n][1]
		for i in pts.size() - 1:
			var a := _v(pts[i])
			var b := _v(pts[i + 1])
			if Geometry2D.get_closest_point_to_segment(p, a, b).distance_to(p) < w * 0.5 - 0.6 and absf(float(pts[i][2]) - h) < 2.5:
				return true
	return false


func _on_road(p: Vector2, margin: float) -> bool:
	for r in P["roads"]:
		var pts: Array = r[1]
		for i in pts.size() - 1:
			if Geometry2D.get_closest_point_to_segment(p, _v(pts[i]), _v(pts[i + 1])).distance_to(p) < float(r[0]) * 0.5 + margin:
				return true
	return false


func _viaducts() -> void:
	var asphalt := Color(0.5, 0.36, 0.11)   # the warm sandy highway of the reference
	var concrete := Color(0.55, 0.53, 0.49)
	var yellow := Color(0.95, 0.72, 0.1)
	var white := Color(0.8, 0.8, 0.76)
	var decks: Array = P["decks"]
	for n in decks.size():
		var w: float = decks[n][0]
		var pts: Array = decks[n][1]
		var ground := []          # the ground under the deck, evened out so the roadway rides smoothly
		for i in pts.size():
			ground.append(_gy(pts[i][0], pts[i][1]))
		var base := []
		for i in pts.size():
			var sum := 0.0
			var cnt := 0
			for k in range(maxi(0, i - 8), mini(pts.size(), i + 9)):
				sum += ground[k]
				cnt += 1
			# a ramp that is coming down meets the street itself: no step where the smoothed ground is above a dip
			base.append(lerpf(ground[i], maxf(sum / cnt, ground[i]), clampf(float(pts[i][2]) / 3.0, 0.0, 1.0)))
		var left := []
		var right := []
		for i in pts.size():
			var d := (_v(pts[mini(i + 1, pts.size() - 1)]) - _v(pts[maxi(i - 1, 0)])).normalized()
			var side := d.orthogonal() * w * 0.5
			var p := _v(pts[i])
			var y := float(base[i]) + float(pts[i][2])
			left.append(Vector3(p.x + side.x, y, p.y + side.y))
			right.append(Vector3(p.x - side.x, y, p.y - side.y))
		var dist := 0.0
		for i in pts.size() - 1:
			var a := _v(pts[i])
			var b := _v(pts[i + 1])
			var l := a.distance_to(b)
			var d := (b - a) / maxf(l, 0.01)
			var h: float = pts[i][2]
			_strip(left[i], left[i + 1], right[i + 1], right[i], asphalt, 2.0, true)
			var up := Vector3(0, 0.04, 0)
			for side in [left, right]:
				var other: Array = right if side == left else left
				var e0: Vector3 = side[i].lerp(other[i], 0.035)
				var e1: Vector3 = side[i + 1].lerp(other[i + 1], 0.035)
				_strip(e0 + up, e1 + up, e1.lerp(other[i + 1], 0.02) + up, e0.lerp(other[i], 0.02) + up, yellow, 3.0, false)
				if i % 2 == 0:
					var m0: Vector3 = side[i].lerp(other[i], 0.27)
					var m1: Vector3 = side[i + 1].lerp(other[i + 1], 0.27)
					_strip(m0 + up, m1 + up, m1.lerp(other[i + 1], 0.016) + up, m0.lerp(other[i], 0.016) + up, white, 3.0, false)
				# slab edge and crash barrier (open where two roadways join)
				var mid := (Vector2(side[i].x, side[i].z) + Vector2(side[i + 1].x, side[i + 1].z)) * 0.5
				var at_street: bool = h < 0.5 and float(pts[i + 1][2]) < 0.5 and (_on_road(mid, 0.5) or _on_road(Vector2(side[i].x, side[i].z), 0.5) or _on_road(Vector2(side[i + 1].x, side[i + 1].z), 0.5))
				if not at_street and not _on_other_deck(mid, n, h):
					var out := (mid - (a + b) * 0.5).normalized()
					var st := _st(_walls, mid)
					var depth := minf(1.6, h + 0.2)
					var s0: Vector3 = side[i]
					var s1: Vector3 = side[i + 1]
					for flip in [false, true]:
						var p0 := s1 if flip else s0
						var p1 := s0 if flip else s1
						var nn := Vector3(out.x, 0, out.y) * (-1.0 if flip else 1.0)
						_face(st, [p0 + Vector3(0, 1.0, 0), p1 + Vector3(0, 1.0, 0), p1 - Vector3(0, depth, 0), p0 - Vector3(0, depth, 0)],
							nn, concrete, 4.0, [Vector2(0, 2.6), Vector2(l, 2.6), Vector2(l, 0), Vector2(0, 0)])
					for v in [s0, s1, s1 + Vector3(0, 1.0, 0), s0, s1 + Vector3(0, 1.0, 0), s0 + Vector3(0, 1.0, 0)]:
						_face_at(a, v)
			# underside
			if h > 2.0:
				var dn := Vector3(0, 1.6, 0)
				_face(_st(_walls, a), [left[i] - dn, left[i + 1] - dn, right[i + 1] - dn, right[i] - dn], Vector3.DOWN, concrete * 0.8, 4.0,
					[Vector2.ZERO, Vector2(l, 0), Vector2(l, w), Vector2(0, w)])
				_face(_st(_walls, a), [right[i] - dn, right[i + 1] - dn, left[i + 1] - dn, left[i] - dn], Vector3.DOWN, concrete * 0.8, 4.0,
					[Vector2.ZERO, Vector2(l, 0), Vector2(l, w), Vector2(0, w)])
			dist += l
			# pillars
			if dist > 42.0 and h > 4.0 and not _on_road(a, 1.8):
				dist = 0.0
				var side := d.orthogonal()
				var top := float(base[i]) + h
				_box(a, d, side, 2.4, w * 0.45, float(ground[i]) - 7.0, top - 1.6 - float(ground[i]) + 7.0, concrete, concrete, 4.0)
				_box(a, d, side, 3.0, w * 0.92, top - 2.8, 1.3, concrete, concrete, 4.0)
				_solid(a, d.angle(), Vector3(2.4, top - 2.8 - float(ground[i]), w * 0.45), ground[i])
		_gantries(pts, w, n, base)


const SIGNS := ["AIRPORT  ↑", "CITY CENTRE  →", "PORT  ↑", "HARBOUR FRONT  →", "NORTH BRIDGE  ↑"]

func _gantries(pts: Array, w: float, n: int, base: Array) -> void:
	var run := 150.0
	for i in pts.size() - 1:
		var a := _v(pts[i])
		var b := _v(pts[i + 1])
		run += a.distance_to(b)
		var h: float = pts[i][2]
		if run < 520.0 or h < 8.0 or _on_other_deck(a, n, h):
			continue
		run = 0.0
		var d := (b - a).normalized()
		var s := d.orthogonal()
		var y := float(base[i]) + h
		var steel := Color(0.35, 0.37, 0.4)
		for k in [-1.0, 1.0]:
			_box(a + s * k * (w * 0.5 - 0.3), d, s, 0.4, 0.4, y, 7.0, steel, steel, 4.0)
		_box(a, d, s, 0.4, w - 0.4, y + 6.6, 0.4, steel, steel, 4.0)
		_box(a, d, s, 0.25, w * 0.62, y + 5.2, 2.6, Color(0.02, 0.22, 0.1), steel, 4.0)
		var t := Label3D.new()
		t.text = SIGNS[(i + n) % SIGNS.size()]
		t.font_size = 96
		t.pixel_size = minf(0.017, w * 0.6 / 1000.0)
		t.position = Vector3(a.x - d.x * 0.2, y + 6.5, a.y - d.y * 0.2)
		t.rotation.y = atan2(-d.x, -d.y)
		t.visibility_range_end = 300.0
		add_child(t)


func _collide() -> void:
	if Engine.is_editor_hint():
		return
	for k in _faces:
		var body := StaticBody3D.new()
		body.set_meta("surface", "asphalt")
		var cs := CollisionShape3D.new()
		var shape := ConcavePolygonShape3D.new()
		shape.backface_collision = true
		shape.set_faces(PackedVector3Array(_faces[k]))
		cs.shape = shape
		body.add_child(cs)
		add_child(body)


# ───────────── the project's models ─────────────
func _xf(at: Vector2, y: float, yaw: float, s := Vector3.ONE) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, yaw) * Basis.from_scale(s), Vector3(at.x, y, at.y))


## The same transform leaned with the ground under it (parked cars on the hills).
func _on_slope(t: Transform3D) -> Transform3D:
	var x := t.origin.x
	var z := t.origin.z
	var up := Vector3(_gy(x - 2.0, z) - _gy(x + 2.0, z), 4.0, _gy(x, z - 2.0) - _gy(x, z + 2.0)).normalized()
	t.basis = Basis(Quaternion(Vector3.UP, up)) * t.basis
	return t


## Parts of a model moved so that its footprint centre is the origin and its lowest point is y = 0.
func _grounded(parts: Array) -> Array:
	if parts.is_empty():
		return parts
	var box: AABB = (parts[0][1] as Transform3D) * (parts[0][0] as Mesh).get_aabb()
	for e in parts:
		box = box.merge((e[1] as Transform3D) * (e[0] as Mesh).get_aabb())
	var c := Vector3(box.get_center().x, box.position.y, box.get_center().z)
	var out := []
	for e in parts:
		var x: Transform3D = e[1]
		x.origin -= c
		out.append([e[0], x, e[2]])
	return out


func _put(file: String, xfs: Array, reach: float, cell := CHUNK) -> void:
	_scatter(_grounded(_load_parts(file)), xfs, reach, cell)


## A cheap stand-in tree (about 60 triangles) used beyond a short distance.
func _far_tree(palm: bool) -> Array:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.18
	trunk.bottom_radius = 0.3
	trunk.height = 8.0 if palm else 3.0
	trunk.radial_segments = 4
	trunk.rings = 0
	trunk.cap_top = false
	trunk.cap_bottom = false
	var crown := SphereMesh.new()
	crown.radius = 2.6 if palm else 3.6
	crown.height = 2.0 if palm else 6.4
	crown.radial_segments = 6
	crown.rings = 3
	for part in [[trunk, Color(0.2, 0.13, 0.07), trunk.height * 0.5], [crown, Color(0.14, 0.29, 0.07), 9.0 if palm else 5.2]]:
		var arr: Array = (part[0] as PrimitiveMesh).get_mesh_arrays()
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var n: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
		var leaves: bool = part[0] == crown
		for i in (arr[Mesh.ARRAY_INDEX] as PackedInt32Array):
			var p: Vector3 = v[i]
			var col: Color = part[1]
			if leaves:
				var k := fposmod(sin(p.x * 12.9 + p.y * 78.2 + p.z * 37.7) * 4375.85, 1.0)
				p *= 0.72 + 0.5 * k   # same point = same push, so the crown stays closed
				col = col.darkened(0.62).lerp(col.darkened(0.15), clampf(p.y / crown.radius * 0.5 + 0.5, 0.0, 1.0))
			st.set_color(col)
			st.set_normal(n[i])
			st.add_vertex(p + Vector3(0, part[2], 0))
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.roughness = 1.0
	st.set_material(m)
	return [[st.commit(), Transform3D.IDENTITY, null]]


func _city_models() -> void:
	var by := {}
	for e in P["special"]:
		var at := Vector2(e[1], e[2])
		var s: float = e[4]
		var yaw := -deg_to_rad(e[3])
		if not by.has(e[0]):
			by[e[0]] = []
		by[e[0]].append(_xf(at, _gy(at.x, at.y) + 0.12, yaw, Vector3(s, s, s)))
		var half: float = e[5]
		_solid(at, -yaw, Vector3(half * 0.9, 8, half * 0.7), _gy(at.x, at.y))
	for f in by:
		_put(A + f + ".glb", by[f], 2500.0)
	var boxes := []
	for e in P["containers"]:
		for level in int(e[2]):
			boxes.append(_xf(Vector2(e[0], e[1]), _gy(e[0], e[1]) + 0.12 + level * 2.6, deg_to_rad(12), Vector3(7.0, 1.37, 1.35)))
		_solid(Vector2(e[0], e[1]), deg_to_rad(-12), Vector3(12, 2.6 * int(e[2]), 2.4), _gy(e[0], e[1]))
	_put(A + "new/shipping-container.glb", boxes, 1200.0)
	var ships := []
	for e in P["ships"]:
		var s: float = float(e[3]) / 1.9
		var a := deg_to_rad(e[2])
		ships.append(_xf(Vector2(e[0], e[1]), -4.0, atan2(cos(a), sin(a)), Vector3(s, s, s)))
	_put(A + "new/cargo-container-ship.glb", ships, 5000.0)
	var tanks := _piece(_load_parts(KIT_PATH), "tanks") if P.has("tanks") else []
	var tank_at := []
	for e in P.get("tanks", []):
		tank_at.append(_xf(Vector2(e[0], e[1]), Y + 0.12, -deg_to_rad(e[2]), Vector3(1.4, 1.4, 1.4)))
		_solid(Vector2(e[0], e[1]), deg_to_rad(e[2]), Vector3(30, 20, 90), Y)
	_scatter(tanks, tank_at, 3000.0)
	var cranes := []
	for e in P["cranes"]:
		var a := deg_to_rad(e[2])
		cranes.append(_xf(Vector2(e[0], e[1]), _gy(e[0], e[1]) + 0.1, atan2(cos(a), sin(a)), Vector3(30, 30, 30)))
	_put(A + "new/port-container-crane.glb", cranes, 3500.0)


func _list(key: String, scale_: float, jitter: float, lift := 0.1) -> Array:
	var out := []
	for e in P[key]:
		var s := scale_ * _rng.randf_range(1.0 - jitter, 1.0 + jitter)
		out.append(_xf(_v(e), _gy(e[0], e[1]) + lift, _rng.randf() * TAU, Vector3(s, s, s)))
	return out


## Some of the project's models glow by themselves (white leaves and lamp posts in daylight).
func _no_glow(parts: Array) -> Array:
	for part in parts:
		var mesh: Mesh = part[0]
		for i in mesh.get_surface_count():
			var m := mesh.surface_get_material(i) as BaseMaterial3D
			if m != null:
				m.emission_enabled = false
	return parts


## Night light of the street lamps (world/LampFx.gd): glow on every bulb, a soft shaft in the air and a light pool baked
## into one small texture that the street shaders read. No real lights.
func _lamp_light(lamps: Array) -> void:
	if lamps.is_empty() or Engine.is_editor_hint():
		return
	CityGlobals.ensure()
	var heads := []
	for x: Transform3D in lamps:
		heads.append(x.origin + Vector3(0, LAMP_HEAD, 0))
	var fx := LampFx.new()
	fx.name = "LampFx"
	add_child(fx)
	fx.setup(heads)


## The tree models with the foliage shader. The mesh is copied first: TreeSystem reads the original materials of the same file.
func _foliage(parts: Array) -> Array:
	CityGlobals.ensure()
	var sh: Shader = load(FOLIAGE)
	var out := []
	for e in parts:
		var mesh: Mesh = (e[0] as Mesh).duplicate()
		var top: float = mesh.get_aabb().end.y
		for i in mesh.get_surface_count():
			var src := mesh.surface_get_material(i) as BaseMaterial3D
			if src == null:
				continue
			var m := ShaderMaterial.new()
			m.shader = sh
			var leaf := src.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED
			m.set_shader_parameter("albedo_tex", FoliageTex.keyed(src.albedo_texture) if leaf else src.albedo_texture)
			m.set_shader_parameter("tint", src.albedo_color)
			m.set_shader_parameter("alpha_cut", 0.45 if leaf else 0.0)
			m.set_shader_parameter("mesh_h", top)
			mesh.surface_set_material(i, m)
		out.append([mesh, e[1], e[2]])
	return out


func _city_props() -> void:
	# trees: the project's maple / palm close by, a 60-triangle stand-in farther away
	var far := _far_tree(false)
	var maple := _foliage(_grounded(_load_parts(A + "trees/maple_tree.glb")))
	await _breath()
	var park := _list("trees", 1.0, 0.25)
	_scatter(maple, park, 70.0, 100.0)
	_scatter(far, park, 2500.0, 100.0, 70.0)
	await _breath()
	var av := _list("av_trees", 0.8, 0.12)
	_scatter(maple, av, 90.0, 100.0)
	_scatter(far, av, 1200.0, 100.0, 90.0)
	await _breath()
	var palms := _list("palms", 0.9, 0.2)
	_scatter(_foliage(_grounded(_load_parts(A + "reused/palm_trees.glb"))), palms, 140.0, 100.0)
	_scatter(_far_tree(true), palms, 1500.0, 100.0, 140.0)
	await _breath()
	var lamps := []
	var stops := []
	var benches := []
	var bins := []
	var hydrants := []
	var i := 0
	for e in P["lamps"]:
		var a: float = e[2]
		var at := _v(e)
		var yaw := atan2(cos(a), sin(a))
		var y := _gy(at.x, at.y) + 0.12
		lamps.append(_xf(at, y, yaw, Vector3(1.8, 1.8, 1.8)))
		var along := Vector2.from_angle(a).orthogonal()
		i += 1
		if i % 37 == 0:
			stops.append(_xf(at + along * 6.0, y, yaw))
		elif i % 7 == 0:
			benches.append(_xf(at + along * 3.0, y, yaw + PI * 0.5))
		if i % 5 == 0:
			bins.append(_xf(at + along * 1.2, y, yaw))
		if i % 11 == 0:
			hydrants.append(_xf(at - along * 1.5, y, yaw))
	_scatter(_no_glow(_grounded(_load_parts(A + "props/street_light_prop.glb"))), lamps, 220.0, 200.0)
	_lamp_light(lamps)
	await _breath()
	_put(A + "props/bus_stop.glb", stops, 180.0, 200.0)
	_put(A + "props/park_bench_long.glb", benches, 80.0, 100.0)
	_put(A + "props/trash_can_large.glb", bins, 70.0, 100.0)
	_put(A + "props/fire_hydrant.glb", hydrants, 70.0, 100.0)
	await _breath()
	var signals := []
	for e in P["signals"]:
		var a: float = e[2]
		signals.append(_xf(_v(e), _gy(e[0], e[1]) + 0.12, atan2(cos(a), sin(a))))
	_put(A + "traffic/traffic_signal_pole_arm.glb", signals, 200.0, 200.0)
	await _breath()
	var boards := []
	var n := 0
	for e in P["buildings"]:
		n += 1
		if n % 29 == 0 and float(e[4]) < 24.0:
			boards.append(_xf(_v(e), _roof_y(e) + 0.05, -deg_to_rad(e[7])))
	_put(A + "props/billboard.glb", boards, 350.0, 250.0)
	await _breath()
	var cars := {}
	for e in P["parked"]:
		var m: String = CARS[_rng.randi() % CARS.size()]
		if not cars.has(m):
			cars[m] = []
		var a: float = e[2]
		cars[m].append(_on_slope(_xf(_v(e), _gy(e[0], e[1]) + 0.3, atan2(cos(a), sin(a)))))
	for m in cars:
		await _breath()
		_scatter(_load_parts("res://vehicles/traffic/models/%s.glb" % m), cars[m], 130.0, 150.0)
