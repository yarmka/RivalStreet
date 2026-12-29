extends RefCounted
## City editor, section 2: the asset library.
##   res://city_assets/<category>/   GLB / GLTF / TSCN files found by themselves (shipped with the game)
##   user://city_assets/<category>/  GLB / GLTF added on the device after export
##   BUILTIN                         the models the city already uses (listed only when the file exists)
## Optional settings next to a file, same name with .json (all keys optional):
##   {"name": "عمود إنارة", "height": 7.5, "collision": "box", "night_light": true, "distance": 250}
##   size (one of): "height" (m), "length" (largest horizontal side, m), "scale" (factor)
##   "collision": "box" | "mesh" | "trunk" (thin post in the middle) | "none" | [w, h, d] metres
##   "night_light": true, or {"height": m, "color": "#ffd9a0", "energy": 2.0, "range": 14.0}
##   "distance": metres the asset is drawn up to (0 = no limit)

const NightLight = preload("res://world/editor/AssetNightLight.gd")
const RES_ROOT := "res://city_assets/"
const USER_ROOT := "user://city_assets/"
const MODEL_EXT := ["glb", "gltf", "tscn"]
const USER_EXT := ["glb", "gltf"]   # no scenes from the device: a .tscn can carry scripts
const IMAGE_EXT := ["png", "jpg", "jpeg", "webp"]
const OTHER := "other"              # files lying directly in city_assets/

## Standard categories, in list order. A new folder becomes a category by itself (shown with the folder name).
const TITLES := {"lights": "إنارة", "trees": "أشجار", "buildings": "مباني", "cars": "سيارات", "props": "أغراض",
	"fences": "أسوار", "signs": "لوحات وإشارات", "ships": "سفن", "cranes": "رافعات", "roads": "طرق", "textures": "خامات", OTHER: "متفرقة"}

## Defaults by category: [collision, draw distance].
const DEFAULTS := {"lights": ["trunk", 250.0], "trees": ["trunk", 150.0], "buildings": ["box", 1200.0], "cars": ["box", 150.0],
	"props": ["box", 120.0], "fences": ["box", 150.0], "signs": ["trunk", 200.0], "ships": ["box", 3000.0],
	"cranes": ["box", 2500.0], "roads": ["none", 150.0]}

static var _list := {}   # category -> Array of entries
static var _ids := {}    # id -> entry


static func title_of(category: String) -> String:
	return TITLES.get(category, category)


static func categories() -> Array:
	_ensure()
	var out: Array = TITLES.keys()
	out.erase(OTHER)
	var extra: Array = _list.keys().filter(func(c): return not TITLES.has(c))
	extra.sort()
	out.append_array(extra)
	if _list.has(OTHER):
		out.append(OTHER)
	return out


static func entries(category: String) -> Array:
	_ensure()
	return _list.get(category, [])


## {} when the id is unknown (the file was removed).
static func find(id: String) -> Dictionary:
	_ensure()
	return _ids.get(id, {})


static func _ensure() -> void:
	if _list.is_empty():
		rescan()


static func rescan() -> void:
	_list = {}
	_ids = {}
	for b in _builtin():
		var path: String = b[2]
		if ResourceLoader.exists(path):
			_add(b[0], "city:" + String(b[1]), path, "city", b[3])
	_scan_root(RES_ROOT, "res")
	_scan_root(USER_ROOT, "user")
	for c in _list:
		(_list[c] as Array).sort_custom(func(a, b): return String(a["name"]).naturalnocasecmp_to(b["name"]) < 0)


static func _files(dir: String) -> PackedStringArray:
	if dir.begins_with("res://"):   # also right in the exported game, where the source files are remapped
		var out := PackedStringArray()
		for n in ResourceLoader.list_directory(dir):
			if not n.ends_with("/"):
				out.append(n)
		return out
	return DirAccess.get_files_at(dir) if DirAccess.dir_exists_absolute(dir) else PackedStringArray()


static func _folders(dir: String) -> PackedStringArray:
	if dir.begins_with("res://"):
		var out := PackedStringArray()
		for n in ResourceLoader.list_directory(dir):
			if n.ends_with("/"):
				out.append(n.trim_suffix("/"))
		return out
	return DirAccess.get_directories_at(dir) if DirAccess.dir_exists_absolute(dir) else PackedStringArray()


static func _scan_root(root: String, source: String) -> void:
	_scan_dir(root, root, OTHER, source)
	for folder in _folders(root):
		if folder.begins_with("_"):   # the city's own models (tools/move_city_assets.gd): already listed by _builtin
			continue
		_scan_dir(root, root + folder + "/", folder, source)


## Sub folders belong to their top category.
static func _scan_dir(root: String, dir: String, category: String, source: String) -> void:
	var allowed: Array = MODEL_EXT if source == "res" else USER_EXT
	if category == "textures":
		allowed = IMAGE_EXT
	for file in _files(dir):
		if file.get_extension().to_lower() in allowed:
			var path: String = dir + file
			_add(category, source + ":" + path.trim_prefix(root), path, source, _read_cfg(path.get_basename() + ".json"))
	if dir != root:
		for folder in _folders(dir):
			_scan_dir(root, dir + folder + "/", category, source)


static func _read_cfg(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var d = JSON.parse_string(FileAccess.get_file_as_string(path))
	if d is Dictionary:
		return d
	push_warning("AssetLibrary: bad settings file " + path)
	return {}


static func _add(category: String, id: String, path: String, source: String, cfg: Dictionary) -> void:
	var def: Array = DEFAULTS.get(category, ["box", 300.0])
	var e := {"id": id, "category": category, "path": path, "source": source,
		"name": str(cfg.get("name", path.get_file().get_basename())),
		"node": str(cfg.get("node", "")),
		"collision": cfg.get("collision", def[0]),
		"distance": _num(cfg.get("distance"), def[1]),
		"night_light": cfg.get("night_light", false),
		"height": _num(cfg.get("height"), 0.0),
		"length": _num(cfg.get("length"), 0.0),
		"scale": _num(cfg.get("scale"), 0.0)}
	if not _list.has(category):
		_list[category] = []
	_list[category].append(e)
	_ids[id] = e


static func _num(v: Variant, fallback: float) -> float:
	return float(v) if (v is float or v is int) else fallback


# ───────────── building one copy ─────────────
## A ready node: model standing on y = 0 and centred, scaled, with collision / night light / draw distance. null = cannot load.
## Meta "size" (Vector3, metres) is set on the result.
static func instantiate(id: String) -> Node3D:
	var e := find(id)
	if e.is_empty():
		return null
	var model := _picture(e) if e["category"] == "textures" else _model(e)
	if model == null:
		push_warning("AssetLibrary: cannot load " + String(e["path"]))
		return null
	var meshes: Array = []   # [MeshInstance3D, transform relative to the holder]
	_collect(model, Transform3D.IDENTITY, meshes)
	var box := AABB()
	for i in meshes.size():
		var b: AABB = (meshes[i][1] as Transform3D) * (meshes[i][0] as MeshInstance3D).mesh.get_aabb()
		box = b if i == 0 else box.merge(b)
	var sc := 1.0
	if e["height"] > 0.0:
		sc = e["height"] / maxf(box.size.y, 0.0001)
	elif e["length"] > 0.0:
		sc = e["length"] / maxf(maxf(box.size.x, box.size.z), 0.0001)
	elif e["scale"] > 0.0:
		sc = e["scale"]
	var fit := Transform3D(Basis.from_scale(Vector3.ONE * sc),
			-Vector3(box.get_center().x, box.position.y, box.get_center().z) * sc)
	model.transform = fit * model.transform
	var size := box.size * sc
	var holder := Node3D.new()
	holder.name = String(e["name"]).validate_node_name()
	holder.add_child(model)
	holder.set_meta("asset_id", id)
	holder.set_meta("size", size)
	for m in meshes:
		var mi := m[0] as MeshInstance3D
		if e["distance"] > 0.0:
			mi.visibility_range_end = e["distance"]
	_add_collision(holder, e["collision"], size, meshes, fit)
	_add_light(holder, e["night_light"], size, e["distance"])
	return holder


static func _collect(node: Node, xf: Transform3D, out: Array) -> void:
	if node is Node3D:
		xf = xf * (node as Node3D).transform
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		out.append([node, xf])
	for c in node.get_children():
		_collect(c, xf, out)


static func _model(e: Dictionary) -> Node3D:
	var path: String = e["path"]
	var scene: Node = null
	if e["source"] == "user":
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		if doc.append_from_file(path, state) != OK:
			return null
		scene = doc.generate_scene(state)
	else:
		var ps := load(path) as PackedScene
		if ps == null:
			return null
		scene = ps.instantiate()
	if scene == null:
		return null
	var root := Node3D.new()
	if String(e["node"]).is_empty():
		root.add_child(scene)
		return root
	# one model out of a packed file: copy only its meshes, where they are in the file
	var found: Array = scene.find_children(e["node"], "Node3D", true, false)
	if not found.is_empty():
		var picked := found[0] as Node3D
		var above := Transform3D.IDENTITY
		var p := picked.get_parent()
		while p != null:
			if p is Node3D:
				above = (p as Node3D).transform * above
			p = p.get_parent()
		var meshes: Array = []
		_collect(picked, above, meshes)
		for m in meshes:
			var src := m[0] as MeshInstance3D
			var mi := MeshInstance3D.new()
			mi.mesh = src.mesh
			mi.material_override = src.material_override
			for i in src.get_surface_override_material_count():
				mi.set_surface_override_material(i, src.get_surface_override_material(i))
			mi.transform = m[1]
			root.add_child(mi)
	scene.free()
	if root.get_child_count() == 0:
		root.free()
		return null
	return root


## A texture is shown as a flat 2 x 2 m square.
static func _picture(e: Dictionary) -> Node3D:
	var tex: Texture2D = null
	if e["source"] == "user":
		var img := Image.load_from_file(e["path"])
		if img != null:
			tex = ImageTexture.create_from_image(img)
	else:
		tex = load(e["path"]) as Texture2D
	if tex == null:
		return null
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = tex
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(2, 2)
	mesh.material = mat
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position.y = 0.05
	var root := Node3D.new()
	root.add_child(mi)
	return root


static func _add_collision(holder: Node3D, kind: Variant, size: Vector3, meshes: Array, fit: Transform3D) -> void:
	var box_size := Vector3.ZERO
	if kind is Array:
		if kind.size() == 3:
			box_size = Vector3(_num(kind[0], 1.0), _num(kind[1], 1.0), _num(kind[2], 1.0))
	elif str(kind) == "box":
		box_size = size
	elif str(kind) == "trunk":
		var w := minf(0.5, minf(size.x, size.z))
		box_size = Vector3(w, minf(size.y, 3.0), w)
	elif str(kind) != "mesh":
		return
	# a .tscn that brings its own collision keeps it
	if not holder.find_children("*", "CollisionObject3D", true, false).is_empty():
		return
	var body := StaticBody3D.new()
	body.name = "Collision"
	body.set_meta("surface", "concrete")
	if str(kind) == "mesh":
		for m in meshes:
			var xf: Transform3D = fit * (m[1] as Transform3D)
			var faces: PackedVector3Array = (m[0] as MeshInstance3D).mesh.get_faces()
			for i in faces.size():
				faces[i] = xf * faces[i]   # baked: the physics shape itself is never scaled
			if faces.is_empty():
				continue
			var shape := ConcavePolygonShape3D.new()
			shape.set_faces(faces)
			var cs := CollisionShape3D.new()
			cs.shape = shape
			body.add_child(cs)
	elif box_size.x > 0.0 and box_size.y > 0.0 and box_size.z > 0.0:
		var shape := BoxShape3D.new()
		shape.size = box_size
		var cs := CollisionShape3D.new()
		cs.shape = shape
		cs.position.y = box_size.y * 0.5
		body.add_child(cs)
	holder.add_child(body)


static func _add_light(holder: Node3D, cfg: Variant, size: Vector3, distance: float) -> void:
	if not (cfg is Dictionary or (cfg is bool and cfg)):
		return
	var d: Dictionary = cfg if cfg is Dictionary else {}
	var light := NightLight.new()
	light.position.y = _num(d.get("height"), size.y * 0.92)
	light.light_color = Color.from_string(str(d.get("color", "#ffd9a0")), Color(1.0, 0.85, 0.63))
	light.light_energy = _num(d.get("energy"), 2.0)
	light.omni_range = _num(d.get("range"), 14.0)
	light.distance_fade_enabled = true
	light.distance_fade_begin = minf(60.0, distance) if distance > 0.0 else 60.0
	light.distance_fade_length = 20.0
	holder.add_child(light)


# ───────────── adding from the device ─────────────
## Copies a .glb chosen on the device into user://city_assets/<category>/.
static func add_user_file(path: String, category: String) -> Error:
	var data := FileAccess.get_file_as_bytes(path)
	var file := path.get_file()
	var ext := file.get_extension().to_lower()
	if category == "textures":
		if ext not in IMAGE_EXT:   # Android may hand over an address without the file name
			ext = "png" if data.slice(1, 4).get_string_from_ascii() == "PNG" else ("jpg" if data.size() > 1 and data[0] == 0xff and data[1] == 0xd8 else "")
		if ext.is_empty():
			return ERR_FILE_UNRECOGNIZED
	elif data.slice(0, 4).get_string_from_ascii() != "glTF":
		return ERR_FILE_UNRECOGNIZED
	else:
		ext = "glb"
	var base := file.get_basename().validate_filename()
	if base.is_empty() or file.get_extension().to_lower() not in (USER_EXT + IMAGE_EXT):
		base = "asset_" + Time.get_datetime_string_from_system().replace(":", "").replace("-", "")
	var dir := USER_ROOT + ("" if category == OTHER else category + "/")
	DirAccess.make_dir_recursive_absolute(dir)
	var target := dir + base + "." + ext
	var n := 2
	while FileAccess.file_exists(target):   # never overwrite: a placed item keeps its own file
		target = dir + "%s_%d.%s" % [base, n, ext]
		n += 1
	var f := FileAccess.open(target, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_buffer(data)
	var err := f.get_error()
	f.close()
	if err == OK:
		rescan()
	return err


# ───────────── models the city already has ─────────────
## [category, id, path, settings]. Sizes are the ones the city itself uses.
static func _builtin() -> Array:
	var c := "res://assets/city2/"
	var p := c + "props/"
	var t := c + "traffic/"
	var n := c + "new/"
	var f := "res://assets/forest/Trees/"
	var b := "res://assets/build/barriers/"
	var out := [
		["lights", "street_light", p + "street_light_prop.glb", {"name": "عمود إنارة", "height": 7.5, "night_light": true}],
		["trees", "maple", c + "trees/maple_tree.glb", {"name": "قيقب"}],
		["trees", "palm_a", "res://assets/map/palm_trees.glb", {"name": "نخلة 1", "node": "palm_a", "height": 10.0}],
		["trees", "palm_b", "res://assets/map/palm_trees.glb", {"name": "نخلة 2", "node": "palm_b", "height": 11.0}],
		["buildings", "fire_station", n + "fire-station-v1-lod0.glb", {"name": "مركز إطفاء"}],
		["buildings", "hospital", n + "hospital-building-v2-lod0.glb", {"name": "مستشفى"}],
		["buildings", "school", n + "school-building.glb", {"name": "مدرسة"}],
		["buildings", "gas_station", n + "small_red_gas_station.glb", {"name": "محطة وقود", "collision": "mesh"}],
		["buildings", "gun_shop", n + "gun_shop.glb", {"name": "محل أسلحة", "height": 8.0}],
		["buildings", "parking", n + "parking_garage.glb", {"name": "مواقف متعددة", "collision": "mesh"}],
		["buildings", "road_shop", n + "roadside_shop_cafe.glb", {"name": "محل ومقهى", "node": "roadsideshop", "scale": 0.05}],
		["buildings", "restaurant", "res://assets/map/hungry_jacks_restaurant_low_poly.glb", {"name": "مطعم", "length": 22.0}],
		["buildings", "police", "res://assets/map/indian_bike_driving_3d_police_station.glb", {"name": "مركز شرطة", "length": 26.0}],
		["buildings", "airport", "res://assets/airport/airport.glb", {"name": "مبنى المطار", "collision": "mesh", "distance": 3000}],
		["ships", "cargo_ship", n + "cargo-container-ship.glb", {"name": "سفينة شحن", "length": 100.0}],
		["cranes", "port_crane", n + "port-container-crane.glb", {"name": "رافعة ميناء", "height": 34.0}],
		["props", "container", n + "shipping-container.glb", {"name": "حاوية", "length": 6.0}],
		["props", "umbrella", n + "beach-umbrella-v1-lod1.glb", {"name": "مظلة شاطئ", "collision": "trunk"}],
		["signs", "neon_open", n + "neon-sign-open.glb", {"name": "لوحة نيون", "length": 3.0, "collision": "none"}],
		["signs", "billboard", p + "billboard.glb", {"name": "لوحة إعلانية", "collision": "trunk", "distance": 350}],
		["signs", "signal_arm", t + "traffic_signal_pole_arm.glb", {"name": "إشارة بذراع"}],
		["signs", "signal_mid", t + "traffic_signal_mast_mid.glb", {"name": "إشارة عمود متوسط"}],
		["signs", "signal_long", t + "traffic_signal_mast_long.glb", {"name": "إشارة عمود طويل"}],
		["signs", "signal_ped", t + "ped_signal_pole.glb", {"name": "إشارة مشاة"}],
		["fences", "post_barrier", p + "post_barrier.glb", {"name": "حاجز أعمدة"}],
		["fences", "hedgehog", b + "hedgehog.glb", {"name": "حاجز حديد"}],
		["fences", "oil_drum", b + "oil_drum.glb", {"name": "برميل"}],
		["fences", "tank_big", b + "tank_big.glb", {"name": "خزان كبير"}],
		["fences", "tank_small", b + "tank_small.glb", {"name": "خزان صغير"}],
	]
	var props := {"atm": "صراف", "bench_a": "مقعد", "bus_stop": "موقف باص", "concrete_bench": "مقعد خرساني", "dumpster": "حاوية نفايات",
		"fire_hydrant": "صنبور حريق", "pallet": "طبلية", "park_bench_long": "مقعد حديقة طويل", "park_bench_short": "مقعد حديقة قصير",
		"parking_meter": "عداد مواقف", "post_box": "صندوق بريد", "tarp_crates": "صناديق مغطاة", "trash_can_cap": "سلة بغطاء",
		"trash_can_large": "سلة كبيرة", "trash_can_small": "سلة صغيرة", "trash_commercial": "سلة تجارية", "utility": "كابينة خدمات"}
	for k in props:
		out.append(["props", k, p + k + ".glb", {"name": props[k]}])
	var road := {"drain": "تصريف", "grate": "شبك تصريف", "manhole": "غطاء صرف", "storm_drain": "مصرف مطر"}
	for k in road:
		out.append(["roads", k, p + k + ".glb", {"name": road[k]}])
	for k in ["Birch_025", "Birch_124", "Birch_154"]:
		out.append(["trees", k, f + "Birch/" + k + ".gltf", {}])
	for k in ["Oak_038", "Oak_585", "Oak_658", "Oak_813", "Oak_920"]:
		out.append(["trees", k, f + "Oak/" + k + ".gltf", {}])
	for i in 6:
		out.append(["trees", "fir%d" % i, "res://assets/trees_lod/firs_near.glb", {"name": "تنوب %d" % (i + 1), "node": "fir%d" % i}])
	for k in ["compact", "coupe", "hatchback", "minivan", "offroad", "pickup", "police_gt500", "police_suv", "sedan", "sport", "suv", "wagon"]:
		out.append(["cars", k, "res://vehicles/traffic/models/" + k + ".glb", {}])
	# buildings packed together in one file
	var rural := ["Diner_1", "Diner_2", "HouseOld_1", "QuonsetHut_1", "UnmobileHome_1", "TrailerH_1", "TrailerH_2"]
	for i in range(1, 9):
		rural.append("StoreSmall_%d" % i)
	for i in range(1, 6):
		rural.append("WoodenBuilding_%d" % i)
	for k in rural:
		out.append(["buildings", "rural_" + k, n + "rural_buildings.glb", {"name": "ريفي " + k, "node": "Rural_" + k}])
	out.append(["buildings", "chicago_a", n + "chicago_buildings.glb", {"name": "شيكاغو أ", "node": "*black*", "scale": 0.62}])
	out.append(["buildings", "chicago_b", n + "chicago_buildings.glb", {"name": "شيكاغو ب", "node": "Building_6", "scale": 0.58}])
	var ny := "res://assets/city2/reused/new_york_buildings.glb"
	for k in ["b1_0", "b2_1", "b3_2", "b4_3", "b5_4", "b6_5"]:
		out.append(["buildings", "ny_" + k, ny, {"name": "نيويورك " + k, "node": k, "height": 30.0}])
	for k in ["g1_8", "g2_9", "g3_10", "g4_11", "g5_12", "g6_13"]:
		out.append(["buildings", "ny_" + k, ny, {"name": "نيويورك " + k, "node": k, "height": 60.0}])
	for l in [["emp_state", "إمباير ستيت", 170.0], ["christler", "كرايسلر", 145.0], ["tower_one", "برج ون", 155.0], ["metlife", "متلايف", 105.0],
			["woolworth", "وولورث", 110.0], ["new_york_times", "نيويورك تايمز", 130.0], ["flatiron", "فلات آيرن", 40.0]]:
		out.append(["buildings", "ny_" + String(l[0]), ny, {"name": l[1], "node": String(l[0]) + "*", "height": l[2]}])
	var old := "res://assets/city2/reused/city_building_set_1.glb"
	for k in ["Filler_Housing", "group84", "Projects", "Filler_Liquor1", "LM_Paramount1", "LM_Clinic2", "LM_Liquor", "Filler_GunShop",
			"LM_Laundrette", "LM_PawnShop1", "FFactory"]:
		out.append(["buildings", "old_" + k, old, {"name": "قديم " + k, "node": k, "height": 15.0}])
	return out
