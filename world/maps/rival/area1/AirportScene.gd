@tool
extends "res://world/maps/rival/area1/AirportDistrict.gd"
## Area 1 as the game builds it: the traced airport, but every building is one of the project's own models,
## plus the service loops, west highway, residential unit, forest and perimeter fence (tools/area1_models.py).
## Everything is seeded from the plan, so all online players see the same district.
const CityModels = preload("res://world/city2/CityModels.gd")
const CityFarLod = preload("res://world/city2/CityFarLod.gd")
const Motorway = preload("res://world/maps/rival/area1/Motorway.gd")
const CityDistrict = preload("res://world/maps/rival/area2/CityDistrict.gd")
const DistrictMask = preload("res://world/maps/rival/area1/DistrictMask.gd")
const A := "res://assets/city2/"
## path -> [metres per unit, {model key: node patterns}]
const SETS := {
	A + "new/parking_garage.glb": [1.0, {"Garage": ["@scene"]}],
	A + "new/chicago_buildings.glb": [0.32, {"ChiRed": ["Building_6"], "ChiDark": ["Building black*"]}],
	A + "new/rural_buildings.glb": [1.0, {"Rural_QuonsetHut_1": ["Rural_QuonsetHut_1"], "Rural_HouseOld_1": ["Rural_HouseOld_1"],
		"Rural_WoodenBuilding_2": ["Rural_WoodenBuilding_2"], "Rural_StoreSmall_2": ["Rural_StoreSmall_2"]}],
	A + "reused/city_building_set_1.glb": [0.01, {"Projects": ["Projects"], "LM_Clinic2": ["LM_Clinic2"], "Filler_Housing": ["Filler_Housing"],
		"Filler_Apartments2": ["Filler_Apartments2"], "LM_Paramount1": ["LM_Paramount1"], "LM_Paramount7": ["LM_Paramount7"]}],
}
const HOMES := ["Filler_Housing", "Filler_Apartments2", "Rural_HouseOld_1", "Rural_WoodenBuilding_2", "Rural_HouseOld_1", "Rural_WoodenBuilding_2"]

var models: CityModels
var far: CityFarLod
var _kit_xf := {}   # piece name -> [Transform3D]
var _kit: Array = []
var placed := 0


func _ready() -> void:
	P = CityProject.plan(PLAN)
	Y = P["y"]
	_rng.seed = 101
	_slice = Time.get_ticks_msec()
	_facade_mat()   # makes sure the night globals exist before the window shaders load
	_build_ground()
	_extra_ground()
	await _breath()
	models = CityModels.new(self)
	models.lods = true
	for path: String in SETS:
		models.load_glb(path, SETS[path][1], SETS[path][0])
		await _breath()
	far = CityFarLod.new()
	_kit = _load_parts(KIT_PATH)
	await _sites()
	await _homes()
	_commit_models()
	_commit(_ground, _ground_mat(), false)
	await _breath()
	_place_kit()
	await _breath()
	_place_rural()
	await _breath()
	P["planes"] = P["planes"] + P.get("extra_planes", [])
	_place_planes()
	_place_apron_gear()
	await _breath()
	_place_props()
	_place_fence()
	await _forest()
	print("AirportScene: %d building models" % placed)
	_finish()


## Same pieces as the parent, but all copies of a piece in one MultiMesh per 600 m cell (the parent made one per
## building, hundreds of draw calls from the air).
func _place_kit() -> void:
	for e in P["kit"]:
		var parts := _piece(_kit, e[0])
		if parts.is_empty():
			continue
		var c := _v(e[1])
		var k: float = e[3]
		if not _kit_xf.has(e[0]):
			_kit_xf[e[0]] = []
		_kit_xf[e[0]].append(Transform3D(Basis(Vector3.UP, -deg_to_rad(e[2])).scaled(Vector3(k, k, k)), Vector3(c.x, Y + 0.2, c.y)))
		if e[0] == "tower":
			_solid(c, 0.0, Vector3(13, 50, 13) * k, Y)
		elif e[0] == "terminal":
			_solid(c, deg_to_rad(e[2]), Vector3(260, 16, 60) * k, Y)
		else:
			_solid(c, deg_to_rad(e[2]), _box_of(parts).size * k, Y)
	for name_: String in _kit_xf:
		_scatter(_piece(_kit, name_), _kit_xf[name_], 9000.0, 600.0)


## Far-reaching props (terminals, hangars, rural blocks, planes): bigger cells and as few surfaces as possible.
## The airport kit has ~16 plain-colour materials, each one a draw call: they become vertex colours of one.
func _scatter(parts: Array, xfs: Array, reach: float, cell := CHUNK, begin := 0.0) -> void:
	if reach >= 2500.0 and not parts.is_empty():
		parts = _flatten(parts)
		cell = maxf(cell, 700.0)
	super._scatter(parts, xfs, reach, cell, begin)


var _flat_cache := {}


func _flatten(parts: Array) -> Array:
	var id := hash(parts)
	if _flat_cache.has(id):
		return _flat_cache[id]
	var plain := SurfaceTool.new()
	plain.begin(Mesh.PRIMITIVE_TRIANGLES)
	var any := false
	var other := {}   # material -> SurfaceTool (textured, glowing or see-through: kept as they are)
	for part in parts:
		var mesh: Mesh = part[0]
		var xf: Transform3D = part[1]
		var basis := xf.basis.inverse().transposed()
		for i in mesh.get_surface_count():
			var mat: Material = part[2] if part[2] != null else mesh.surface_get_material(i)
			var std := mat as BaseMaterial3D
			if std == null or std.albedo_texture != null or std.emission_enabled or std.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
				if not other.has(mat):
					var st := SurfaceTool.new()
					st.set_material(mat)
					other[mat] = st
				(other[mat] as SurfaceTool).append_from(mesh, i, xf)
				continue
			var arr := mesh.surface_get_arrays(i)
			var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var nr: PackedVector3Array = arr[Mesh.ARRAY_NORMAL] if arr[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
			var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
			var n := idx.size() if not idx.is_empty() else v.size()
			for k in n:
				var j := idx[k] if not idx.is_empty() else k
				plain.set_color(std.albedo_color)
				plain.set_normal((basis * nr[j]).normalized() if not nr.is_empty() else Vector3.UP)
				plain.add_vertex(xf * v[j])
				any = true
	var out := ArrayMesh.new()
	if any:
		var m := StandardMaterial3D.new()
		m.vertex_color_use_as_albedo = true
		m.vertex_color_is_srgb = true
		m.roughness = 0.85
		plain.set_material(m)
		plain.index()
		plain.commit(out)
	for mat in other:
		(other[mat] as SurfaceTool).commit(out)
	var res := [[out, Transform3D.IDENTITY, null]]
	_flat_cache[id] = res
	return res


func _put_model(key: String, c: Vector2, ang: float, s := Vector3.ONE, y := Y) -> void:
	var size := models.size_of(key) * s
	var pos := Vector3(c.x, y + 0.08, c.y)
	models.put(key, pos, -ang, s)
	far.add(models, key, pos, -ang, s)
	_solid(c, ang, size, y)
	placed += 1


func _commit_models() -> void:
	models.commit()
	var stand_ins := far.commit(self)
	for it in models.instances:
		var mmi: MultiMeshInstance3D = it[0]
		var mid: Vector2 = (Vector2(it[1]) + Vector2(0.5, 0.5)) * CityModels.CHUNK
		var cell := CityFarLod.cell_of(Vector3(mid.x, 0.0, mid.y))
		if stand_ins.has(cell):
			mmi.visibility_parent = mmi.get_path_to(stand_ins[cell])


## The buildings around the airfield, placed one by one by tools/area1_airport.py.
func _sites() -> void:
	for e in P.get("sites", []):
		await _breath()
		var k: float = e[3]
		if models.has(e[0]):
			_put_model(e[0], _v(e[1]), deg_to_rad(float(e[2])), Vector3(k, k, k))


## airport.glb exports the hangar doors 4.9 m in front of their shells: pull them onto the end wall,
## and give the bare white shells steel arches and a door frame.
func _piece(all: Array, name_: String) -> Array:
	var parts := super(all, name_)
	if name_ != "hangars":
		return parts
	var out: Array = []
	var shells: Array[AABB] = []
	for part in parts:
		var box: AABB = (part[1] as Transform3D) * (part[0] as Mesh).get_aabb()
		if box.size.z < 2.0:
			var x: Transform3D = part[1]
			x.origin.z -= 4.9
			out.append([part[0], x, part[2]])
		else:
			shells.append(box)
			var skin := StandardMaterial3D.new()
			skin.albedo_color = Color(0.56, 0.6, 0.65)
			out.append([part[0], part[1], skin])
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for box in shells:
		var mid := box.get_center()
		var r := box.size.x * 0.5 + 0.12
		for i in 6:
			var z := box.position.z + 0.1 + (box.size.z - 0.6) * i / 5.0
			for k in 12:
				var p0 := Vector2.from_angle(PI * k / 12.0) * r
				var p1 := Vector2.from_angle(PI * (k + 1) / 12.0) * r
				_slab(st, Vector3(mid.x + p0.x, mid.y + p0.y, z), Vector3(mid.x + p1.x, mid.y + p1.y, z), Vector3(0, 0, 0.45))
		# door frame and track, on the end wall
		var zf := box.end.z + 0.62
		for x: float in [-9.6, 9.6]:
			_slab(st, Vector3(mid.x + x - 0.3, 0.0, zf), Vector3(mid.x + x + 0.3, 0.0, zf), Vector3(0, 11.8, 0))
		_slab(st, Vector3(mid.x - 9.9, 11.0, zf), Vector3(mid.x + 9.9, 11.0, zf), Vector3(0, 0.8, 0))
		for x: float in [-4.5, 0.0, 4.5]:
			_slab(st, Vector3(mid.x + x - 0.07, 0.0, zf), Vector3(mid.x + x + 0.07, 0.0, zf), Vector3(0, 11.0, 0))
	var frame := StandardMaterial3D.new()
	frame.albedo_color = Color(0.2, 0.23, 0.27)
	frame.cull_mode = BaseMaterial3D.CULL_DISABLED
	st.set_material(frame)
	out.append([st.commit(), Transform3D.IDENTITY, frame])
	return out


## A flat strip from a to b, extruded by e.
func _slab(st: SurfaceTool, a: Vector3, b: Vector3, e: Vector3) -> void:
	var n := (b - a).cross(e).normalized()
	for v: Vector3 in [a, b, b + e, a, b + e, a + e]:
		st.set_normal(n)
		st.add_vertex(v)


func _box_of(parts: Array) -> AABB:
	var box: AABB = (parts[0][1] as Transform3D) * (parts[0][0] as Mesh).get_aabb()
	for part in parts:
		box = box.merge((part[1] as Transform3D) * (part[0] as Mesh).get_aabb())
	return box


## A prop with its base centre on the origin (some files are exported away from it).
func _model(path: String) -> Array:
	var parts := _load_parts(path)
	if parts.is_empty():
		return parts
	var box := _box_of(parts)
	var shift := Vector3(box.get_center().x, box.position.y, box.get_center().z)
	for part in parts:
		var x: Transform3D = part[1]
		x.origin -= shift
		part[1] = x
	print("prop %s %s" % [path.get_file(), box.size])
	return parts


# ───────────── residential unit ─────────────
func _h(p: Vector2) -> float:
	var host := get_parent()
	return host.height_at(p.x, p.y) if host != null and host.has_method("height_at") else Y


func _h_xz(x: float, z: float) -> float:
	return _h(Vector2(x, z))


## The fence also stays open where a city street comes in (tools/area1_roads.py).
func _crosses(p: Vector2, dir: Vector2) -> bool:
	for g in P.get("gates", []):
		if Geometry2D.get_closest_point_to_segment(p, _v(g[0]), _v(g[1])).distance_to(p) < float(g[2]) * 0.5 + 4.0:
			return true
	return super(p, dir)


## A strip that lies on the real ground (outside the flat airport).
func _road(pts: Array, w: float, lift: float, col: Color, kind: float) -> void:
	for i in pts.size() - 1:
		var a := _v(pts[i])
		var b := _v(pts[i + 1])
		var n := maxi(1, int(a.distance_to(b) / 8.0))
		var side := (b - a).normalized().orthogonal() * w * 0.5
		for k in n:
			var p := a.lerp(b, float(k) / n)
			var q := a.lerp(b, float(k + 1) / n)
			if _h(p) < 1.0 or _h(q) < 1.0:
				continue
			var st := _st(_ground, p)
			var quad := [p + side, p - side, q - side, q + side]
			for j in [0, 2, 1, 0, 3, 2]:
				var v: Vector2 = quad[j]
				st.set_color(col)
				st.set_uv(Vector2(kind, 0.0))
				st.set_normal(Vector3.UP)
				st.add_vertex(Vector3(v.x, _h(v) + lift, v.y))


func _extra_ground() -> void:
	var concrete := Color(0.3, 0.3, 0.29)
	var asphalt := Color(0.055, 0.058, 0.065)
	var yellow := Color(0.75, 0.55, 0.06)
	for p in P["paved"]:
		_polygon(p, 0.07, concrete, 1.0)
	for p in P["lawns"]:
		_polygon(p, 0.09, Color(0.9, 0.95, 0.85), 0.0)
	for l in P.get("curves", []):
		_line(l, 24.0, 0.17, concrete, 1.0)
		_line(l, 0.9, 0.2, yellow, 3.0)
	for l in P.get("curve_links", []):
		_line(l, 24.0, 0.18, concrete, 1.0)
		_line(l, 0.9, 0.21, yellow, 3.0)
	Motorway.new().build(self, P.get("motorway", []), _ground_mat(), _h_xz, P.get("turnarounds", []))
	var clear: Array = []
	for r in P.get("motorway", []):
		clear.append([r[1], float(r[0]) * 0.5 + 6.0])
	for l in P.get("curves", []) + P.get("curve_links", []):
		clear.append([l, 16.0])
	if P.has("home") and P["home"].has("exit"):
		clear.append([P["home"]["exit"], 10.0])
	var palm: Array = []
	for t in P.get("turnarounds", []):      # trees on every island, nothing wild on the ring
		var c := Vector2(t[0], t[1])
		clear.append([[[c.x - 1.0, c.y], [c.x + 1.0, c.y]], float(t[2]) + 4.0])
		for k in 6:
			var q := c + Vector2.from_angle(TAU * k / 6.0) * float(t[2]) * 0.27
			palm.append(Transform3D(Basis.IDENTITY, Vector3(q.x, float(t[3]) + 0.5, q.y)))
	if not palm.is_empty():
		var city := CityDistrict.new()       # its foliage shader: the raw model renders white
		_scatter_world(city._foliage(city._grounded(_load_parts(A + "trees/maple_tree.glb"))), palm, 600.0)
		city.free()
	# no wild grass, bushes or trees anywhere inside the airport fence
	var mown := PackedVector2Array()
	for p in P.get("fence", P["poly"]):
		mown.append(_v(p))
	DistrictMask.field = mown   # assigned whole: the setter measures it
	if P.has("home"):                       # only the garden trees between the houses
		var H: Dictionary = P["home"]
		var half := Vector2.from_angle(deg_to_rad(float(H["du"]))) * float(H["u"]) * 0.5
		var mid := _v(H["c"])
		clear.append([[[mid.x - half.x, mid.y - half.y], [mid.x + half.x, mid.y + half.y]], float(H["v"]) * 0.5 + 14.0])
	Motorway.keep_clear(self, clear)
	# apron paint: taxilanes, lead-ins, stop bars, safety and holding lines (tools/area1_airport.py)
	var paint := {"y": yellow, "r": Color(0.55, 0.05, 0.03), "w": Color(0.75, 0.75, 0.72)}
	for l in P.get("lines", []):
		_line(l[2], float(l[0]), 0.22 if l[1] == "y" else 0.215, paint[l[1]], 3.0)
	for m in P.get("marks", []):
		var up := Vector2.from_angle(deg_to_rad(float(m[2])))
		var right := -up.orthogonal()
		var text: String = m[0]
		for i in text.length():
			_digit_at(text[i], _v(m[1]) + right * (i - text.length() * 0.5) * 9.0, up, right, Vector2(6.0, 12.0), 1.4, 0.23, yellow)
	if P.has("home"):
		_road(P["home"]["link"], 14.0, 0.6, asphalt, 2.0)
		if P["home"].has("exit"):
			_road(P["home"]["exit"], 14.0, 0.45, Color(0.42, 0.41, 0.39), 1.0)
			_road(P["home"]["exit"], 9.0, 0.5, asphalt, 2.0)


func _homes() -> void:
	if not P.has("home"):
		return
	var H: Dictionary = P["home"]
	var c := _v(H["c"])
	var ang := deg_to_rad(float(H["du"]))
	var ax := Vector2.from_angle(ang)
	var az := ax.orthogonal()
	var u: float = H["u"]
	var v: float = H["v"]
	var at := func(x: float, z: float) -> Array:
		var q := c + ax * x + az * z
		return [q.x, q.y]
	var asphalt := Color(0.055, 0.058, 0.065)
	var walk := Color(0.42, 0.41, 0.39)
	var rows := [-v * 0.5, -v * 0.25, 0.0, v * 0.25, v * 0.5]
	for z: float in rows:
		var l := [at.call(-u * 0.5, z), at.call(u * 0.5, z)]
		_road(l, 14.0, 0.4, walk, 1.0)
		_road(l, 9.0, 0.5, asphalt, 2.0)
	for x: float in [-u * 0.5, 0.0, u * 0.5]:
		var l := [at.call(x, -v * 0.5), at.call(x, v * 0.5)]
		_road(l, 14.0, 0.45, walk, 1.0)
		_road(l, 9.0, 0.55, asphalt, 2.0)
	var trees: Array = []
	var cars := {}
	for row in rows.size() - 1:
		for side in [-1.0, 1.0]:
			var z: float = (rows[row] + rows[row + 1]) * 0.5 + side * v * 0.063
			var x := -u * 0.5 + 24.0
			while x < u * 0.5 - 22.0:
				var key: String = HOMES[absi(hash([row, int(side), int(x)])) % HOMES.size()]
				if absf(x) < 22.0 or not models.has(key):
					x += 12.0
					continue
				var m := models.size_of(key)
				var p := c + ax * (x + m.x * 0.5 - 8.0) + az * z
				if x + m.x < u * 0.5 - 6.0 and absf(x + m.x * 0.5 - 8.0) > m.x * 0.5 + 9.0:
					_put_model(key, p, ang + (0.0 if side > 0.0 else PI), Vector3.ONE, _h(p))
					var t := p + ax * (m.x * 0.5 + 4.0)
					trees.append(t)
				x += m.x + 9.0
				await _breath()
			var cz: float = rows[row] + 3.0
			for k in 4:
				var q := c + ax * (-u * 0.4 + k * u * 0.23) + az * cz
				var name_: String = CARS[(row + k) % CARS.size()]
				if not cars.has(name_):
					cars[name_] = []
				cars[name_].append(Transform3D(Basis(Vector3.UP, atan2(ax.x, ax.y)), Vector3(q.x, _h(q) + 0.6, q.y)))
	for name_: String in cars:
		_scatter_world(_load_parts("res://vehicles/traffic/models/%s.glb" % name_), cars[name_], 250.0)
	var leaf := CityDistrict.new()
	var tree: Array = leaf._foliage(leaf._grounded(_load_parts(A + "trees/maple_tree.glb")))   # leaves cut out, not white
	var xfs: Array = []
	for t: Vector2 in trees:
		xfs.append(Transform3D(Basis.IDENTITY, Vector3(t.x, _h(t), t.y)))
	leaf.free()
	_scatter_world(tree, xfs, 500.0)


## Green ground under the forest: a 16 m grid that follows the terrain (the terrain there is bare brown).
func _forest_floor(poly: PackedVector2Array, inner: PackedVector2Array, lines: Array, box: Rect2) -> void:
	const S := 16.0
	var x := box.position.x
	while x < box.end.x:
		var z := box.position.y
		while z < box.end.y:
			var mid := Vector2(x + S * 0.5, z + S * 0.5)
			var corners := [Vector2(x, z), Vector2(x + S, z), Vector2(x + S, z + S), Vector2(x, z + S)]
			z += S
			if not Geometry2D.is_point_in_polygon(mid, poly) or Geometry2D.is_point_in_polygon(mid, inner):
				continue
			var ys: Array = []
			for c: Vector2 in corners:
				ys.append(_h(c))
			if ys.min() < 6.0:
				continue
			var free := true
			for line: Array in lines:
				for i in line.size() - 1:
					if Geometry2D.get_closest_point_to_segment(mid, _v(line[i]), _v(line[i + 1])).distance_to(mid) < 22.0:
						free = false
						break
				if not free:
					break
			if not free:
				continue
			var st := _st(_ground, mid)
			for j in [0, 1, 2, 0, 2, 3]:
				var c: Vector2 = corners[j]
				st.set_color(Color(0.62, 0.85, 0.5))
				st.set_uv(Vector2(0.0, 0.0))
				st.set_normal(Vector3.UP)
				st.add_vertex(Vector3(c.x, float(ys[j]) + 0.18, c.y))
		x += S
		await _breath()
	var m := _ground_mat()
	m.set_shader_parameter("far_bias", 0.001)   # the distant terrain is coarser: keep the floor over it
	_commit(_ground, m, false)


## _scatter measures from the district's flat level; these already carry their own ground height.
func _scatter_world(parts: Array, xfs: Array, reach: float) -> void:
	_scatter(parts, xfs, reach, 350.0)


# ───────────── apron, fence, forest ─────────────
func _place_apron_gear() -> void:
	var by := {"new/shipping-container": [], "props/pallet": [], "props/tarp_crates": []}
	var trucks: Array = []
	for e in P["planes"]:
		var c := _v(e[0])
		var ax := Vector2.from_angle(deg_to_rad(e[1]))
		var az := ax.orthogonal()
		var i := 0
		for key: String in by:
			var p := c + ax * (-24.0 - 8.0 * i) + az * (26.0 - 5.0 * i)
			by[key].append(Transform3D(Basis(Vector3.UP, -ax.angle()), Vector3(p.x, Y + 0.2, p.y)))
			i += 1
		var q := c + ax * 14.0 - az * 30.0
		trucks.append(Transform3D(Basis(Vector3.UP, atan2(ax.x, ax.y)), Vector3(q.x, Y + 0.25, q.y)))
	for key: String in by:
		_scatter(_model(A + key + ".glb"), by[key], 500.0)
	_scatter(_load_parts("res://vehicles/traffic/models/pickup.glb"), trucks, 350.0)


func _place_fence() -> void:
	var poly: Array = P.get("fence", P["poly"])
	var xfs: Array = []
	for i in poly.size():
		var a := _v(poly[i])
		var b := _v(poly[(i + 1) % poly.size()])
		var l := a.distance_to(b)
		var d := (b - a) / l
		var s := 0.0
		while s < l:
			var p := a + d * s
			if absf(s - l * 0.5) > 25.0 and not _crosses(p, d):   # a gate in the middle of each side
				xfs.append(Transform3D(Basis(Vector3.UP, -d.angle()), Vector3(p.x, _h(p), p.y)))
			s += 6.0
	_scatter(_model(A + "props/post_barrier.glb"), xfs, 250.0, 350.0)


func _forest() -> void:
	if not P.has("forest"):
		return
	var poly := PackedVector2Array()
	for p in P["forest"]:
		poly.append(_v(p))
	var inner := PackedVector2Array()
	for p in P["poly"]:
		inner.append(_v(p))
	var lines: Array = P["paths"] + P.get("curves", [])
	lines += P.get("curve_links", [])
	for r in P.get("motorway", []):
		lines.append(r[1])
	if P.has("home") and P["home"].has("exit"):
		lines.append(P["home"]["exit"])
	var home := _v(P["home"]["c"])
	# the far fir cards (20 triangles each): thousands of them stay cheap on a phone
	var all := _load_parts("res://assets/trees_lod/firs_far.glb")
	for part in all:
		var x: Transform3D = part[1]
		x.origin = Vector3.ZERO
		part[1] = x
	var box := Rect2(poly[0], Vector2.ZERO)
	for p in poly:
		box = box.expand(p)
	var r := RandomNumberGenerator.new()
	r.seed = 7
	var xfs: Array = []
	await _forest_floor(poly, inner, lines, box)
	var x := box.position.x
	while x < box.end.x:
		var z := box.position.y
		while z < box.end.y:
			var p := Vector2(x + r.randf_range(-10, 10), z + r.randf_range(-10, 10))
			var sc := r.randf_range(0.6, 1.0)
			z += 21.0
			if not Geometry2D.is_point_in_polygon(p, poly) or Geometry2D.is_point_in_polygon(p, inner) or p.distance_to(home) < float(P["home"]["u"]) * 0.65 or _h(p) < 2.0:
				continue
			var free := true
			for line: Array in lines:
				for i in line.size() - 1:
					if Geometry2D.get_closest_point_to_segment(p, _v(line[i]), _v(line[i + 1])).distance_to(p) < 16.0:
						free = false
						break
				if not free:
					break
			if free:
				xfs.append(Transform3D(Basis(Vector3.UP, r.randf() * TAU).scaled(Vector3(sc, sc, sc)), Vector3(p.x, _h(p) - 0.2, p.y)))
		x += 21.0
		await _breath()
	var kinds := mini(2, all.size())   # two kinds: each extra kind is one more draw call per cell
	for k in kinds:
		var some: Array = []
		for i in range(k, xfs.size(), kinds):
			some.append(xfs[i])
		_scatter([all[k]], some, 2500.0, 700.0)
