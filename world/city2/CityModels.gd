extends RefCounted
## Pulls single buildings out of the two packed city GLBs and draws all copies as MultiMeshes (per 150 m chunk).

const CHUNK: float = 150.0
const CityWindows = preload("res://world/city2/CityWindows.gd")
const NY_PATH := "res://assets/city2/reused/new_york_buildings.glb"
const OLD_PATH := "res://assets/city2/reused/city_building_set_1.glb"

const GUNSHOP_PATH := "res://assets/city2/new/gun_shop.glb"
const BOXES_PATH := "res://world/city2/building_boxes.json"
## Tight collision boxes per model (made from the real triangles: top-down height map merged into <= 10 boxes).
## Each box = [centre x, centre y, centre z, size x, size y, size z] in the model frame (middle of the footprint, y = 0 on the ground, unscaled).
static var _boxes: Dictionary = {}
static var _boxes_loaded: bool = false

var _types: Dictionary = {}    # key -> {"parts": [[Mesh, Transform3D]], "size": Vector3}
var _queue: Dictionary = {}    # [key, part index, chunk] -> Array[Transform3D]
var _levels: Dictionary = {}  # same key as _queue -> Array[Color] (base y, window level)
var _dressed: Dictionary = {}  # Mesh -> Mesh with the window pass
var glow_mats: Array = []      # night windows of the old buildings
var _plain: Dictionary = {}   # keys of the textured GLB sets (garage, Chicago, rural ...): drawn as they are, no window pass
var _root: Node3D
var lods: bool = false   # load_glb: rebuild the mesh LODs that merging the parts throws away
var instances: Array = []   # [MultiMeshInstance3D, chunk] made by commit()


func _init(root: Node3D) -> void:
	_root = root


func load_all(ny_names: Array, old_names: Array) -> void:
	_load_set(NY_PATH, ny_names)
	_load_set(OLD_PATH, old_names)
	_load_single("GunShop", GUNSHOP_PATH)


## A GLB that holds one building: the whole scene is the model.
func _load_single(key: String, path: String) -> void:
	var ps := load(path) as PackedScene
	if ps == null:
		push_warning("CityModels: cannot load " + path)
		return
	var scene := ps.instantiate() as Node3D
	_extract(key, scene, scene)
	scene.free()


## GLB with one or several buildings. groups = {key: [node name patterns, or "@scene" for the whole file]}, unit = metres per model unit,
## glow = keys whose walls get lit night windows (the others are drawn exactly as the file has them).
## All parts of a building are merged into ONE mesh with one surface per material (few draw calls), centred, base on y = 0, already scaled.
func load_glb(path: String, groups: Dictionary, unit: float = 1.0, glow: Array = []) -> void:
	var ps := load(path) as PackedScene
	if ps == null:
		push_warning("CityModels: cannot load " + path)
		return
	var scene := ps.instantiate() as Node3D
	for key in groups:
		var nodes: Array = []
		for nm in groups[key]:
			if String(nm) == "@scene":
				nodes.append(scene)
				continue
			var found: Array = scene.find_children(String(nm), "Node3D", true, false)
			if found.is_empty():
				push_warning("CityModels: no node '%s' in %s" % [nm, path])
			else:
				nodes.append(found[0])
		_extract_glb(String(key), nodes, scene, unit)
		if glow.has(key):
			_plain.erase(String(key))   # these get the night-window pass like the NY buildings (CityWindows.dress)
	scene.free()


func _extract_glb(key: String, nodes: Array, scene: Node, unit: float) -> void:
	var items: Array = []
	var total := AABB()
	for node in nodes:
		var list: Array = (node as Node).find_children("*", "MeshInstance3D", true, false)
		if node is MeshInstance3D:
			list.append(node)
		for c in list:
			var mi := c as MeshInstance3D
			if mi.mesh == null:
				continue
			var xf: Transform3D = _to_root(mi, scene)
			var bb: AABB = xf * mi.mesh.get_aabb()
			total = bb if items.is_empty() else total.merge(bb)
			items.append([mi.mesh, xf])
	if items.is_empty():
		push_warning("CityModels: no meshes for " + key)
		return
	var to_base := Transform3D(Basis.from_scale(Vector3.ONE * unit), Vector3.ZERO) \
			* Transform3D(Basis.IDENTITY, -Vector3(total.get_center().x, total.position.y, total.get_center().z))
	var by_mat: Dictionary = {}
	for it in items:
		var mesh: Mesh = it[0]
		var xf2: Transform3D = to_base * (it[1] as Transform3D)
		for i in mesh.get_surface_count():
			var mat: Material = mesh.surface_get_material(i)
			var mk: Variant = mat if mat != null else "none"
			if not by_mat.has(mk):
				var st := SurfaceTool.new()
				st.begin(Mesh.PRIMITIVE_TRIANGLES)
				st.set_material(mat)
				by_mat[mk] = st
			(by_mat[mk] as SurfaceTool).append_from(mesh, i, xf2)
	var out := ArrayMesh.new()
	for mk in by_mat:
		(by_mat[mk] as SurfaceTool).commit(out)
	if lods:
		out = _with_lods(out)
	var ab: AABB = out.get_aabb()
	_types[key] = {"parts": [[out, Transform3D.IDENTITY, ab]], "size": ab.size}
	_plain[key] = true


## Same surfaces plus simplified index lists, which Godot picks by itself with distance (mesh_lod_threshold).
func _with_lods(mesh: ArrayMesh) -> ArrayMesh:
	var im := ImporterMesh.new()
	for s in mesh.get_surface_count():
		var arr: Array = mesh.surface_get_arrays(s)
		if arr[Mesh.ARRAY_INDEX] == null:
			return mesh
		im.add_surface(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, mesh.surface_get_material(s))
	im.generate_lods(25.0, 60.0, [])
	return im.get_mesh()


## Boxes of a model key (or res path); empty = no data (the caller falls back to its bounding box).
static func boxes_of(key: String) -> Array:
	if not _boxes_loaded:
		_boxes_loaded = true
		if FileAccess.file_exists(BOXES_PATH):
			var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(BOXES_PATH))
			if d is Dictionary:
				_boxes = d
	var b: Variant = _boxes.get(key)
	return b as Array if b is Array else []


func has(key: String) -> bool:
	return _types.has(key)


func parts_of(key: String) -> Array:
	return _types[key]["parts"]


func size_of(key: String) -> Vector3:
	return _types[key]["size"]


func _load_set(path: String, names: Array) -> void:
	var ps := load(path) as PackedScene
	if ps == null:
		push_warning("CityModels: cannot load " + path)
		return
	var scene := ps.instantiate() as Node3D
	for nm in names:
		var node: Node = null
		var found: Array = scene.find_children(String(nm), "Node3D", true, false)
		if not found.is_empty():
			node = found[0]
		if node == null:
			push_warning("CityModels: no building '%s' in %s" % [nm, path])
			continue
		_extract(String(nm), node as Node3D, scene)
	scene.free()


func _to_root(n: Node3D, scene: Node) -> Transform3D:
	var t := Transform3D.IDENTITY
	var p: Node = n
	while p != null:
		if p is Node3D:
			t = (p as Node3D).transform * t
		if p == scene:
			break
		p = p.get_parent()
	return t


## Drops the pieces of the old street plan (road slabs, flat ground decals) that came with the buildings.
func _clean(mesh: Mesh) -> Mesh:
	var keep: Array = []
	for i in mesh.get_surface_count():
		var m: Material = mesh.surface_get_material(i)
		if m == null or not m.resource_name.contains("RoadsGround"):
			keep.append(i)
	if keep.size() == mesh.get_surface_count():
		return mesh
	if keep.is_empty():
		return null
	var out := ArrayMesh.new()
	for i in keep:
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, mesh.surface_get_arrays(i))
		out.surface_set_material(out.get_surface_count() - 1, mesh.surface_get_material(i))
	return out


## Same mesh mirrored in x with the triangle order reversed.
func _mirrored(mesh: Mesh) -> ArrayMesh:
	var out := ArrayMesh.new()
	for i in mesh.get_surface_count():
		var a: Array = mesh.surface_get_arrays(i)
		var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
		for k in v.size():
			v[k].x = -v[k].x
		a[Mesh.ARRAY_VERTEX] = v
		if a[Mesh.ARRAY_NORMAL] != null:
			var n: PackedVector3Array = a[Mesh.ARRAY_NORMAL]
			for k in n.size():
				n[k].x = -n[k].x
			a[Mesh.ARRAY_NORMAL] = n
		if a[Mesh.ARRAY_TANGENT] != null:
			var t: PackedFloat32Array = a[Mesh.ARRAY_TANGENT]
			for k in range(0, t.size(), 4):
				t[k] = -t[k]
				t[k + 3] = -t[k + 3]
			a[Mesh.ARRAY_TANGENT] = t
		var idx := PackedInt32Array()
		if a[Mesh.ARRAY_INDEX] != null:
			idx = a[Mesh.ARRAY_INDEX]
		if idx.is_empty():
			for k in v.size():
				idx.append(k)
		for k in range(0, idx.size() - 2, 3):
			var swap: int = idx[k + 1]
			idx[k + 1] = idx[k + 2]
			idx[k + 2] = swap
		a[Mesh.ARRAY_INDEX] = idx
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
		out.surface_set_material(i, mesh.surface_get_material(i))
	return out


func _extract(key: String, node: Node3D, scene: Node) -> void:
	var list: Array = node.find_children("*", "MeshInstance3D", true, false)
	if node is MeshInstance3D:
		list.append(node)
	var parts: Array = []
	var total := AABB()
	for c in list:
		var mi := c as MeshInstance3D
		if mi.mesh == null:
			continue
		var mesh: Mesh = _clean(mi.mesh)
		if mesh == null:
			continue
		var xf: Transform3D = _to_root(mi, scene)
		var bb: AABB = xf * mesh.get_aabb()
		if xf.basis.determinant() < 0.0:   # mirrored part: a MultiMesh would show it inside out
			print("CityModels: mirrored part %s/%s det=%.3f" % [key, mi.name, xf.basis.determinant()])
			mesh = _mirrored(mesh)
			xf = xf * Transform3D(Basis.from_scale(Vector3(-1, 1, 1)), Vector3.ZERO)
		parts.append([mesh, xf, bb])
		total = bb if parts.size() == 1 else total.merge(bb)
		for i in mesh.get_surface_count():
			var m := mesh.surface_get_material(i) as BaseMaterial3D
			if m != null and m.resource_name.contains("GLOW") and not glow_mats.has(m):
				glow_mats.append(m)
	# flat plates lying on the old ground are not part of the building
	var solid_parts: Array = []
	var clean := AABB()
	for p in parts:
		var bb2: AABB = p[2]
		if bb2.size.y < total.size.y * 0.004 and bb2.position.y < total.position.y + total.size.y * 0.05:
			continue
		clean = bb2 if solid_parts.is_empty() else clean.merge(bb2)
		solid_parts.append(p)
	if solid_parts.is_empty():
		return
	var to_base := Transform3D(Basis.IDENTITY, -Vector3(clean.get_center().x, clean.position.y, clean.get_center().z))
	for p in solid_parts:
		p[1] = to_base * (p[1] as Transform3D)
	_types[key] = {"parts": solid_parts, "size": clean.size}


## `pos` = ground point under the middle of the building, `sc` = per-axis scale.
func put(key: String, pos: Vector3, yaw: float, sc: Vector3, level: float = 1.0) -> void:
	var xf := Transform3D(Basis(Vector3.UP, yaw) * Basis.from_scale(sc), pos)
	var chunk := Vector2i(int(floor(pos.x / CHUNK)), int(floor(pos.z / CHUNK)))
	var parts: Array = _types[key]["parts"]
	for i in parts.size():
		var q: Array = [key, i, chunk]
		if not _queue.has(q):
			_queue[q] = []
			_levels[q] = []
		(_levels[q] as Array).append(Color(pos.y, level, 0.0, 1.0))
		(_queue[q] as Array).append(xf * (parts[i][1] as Transform3D))


func commit() -> void:
	var win: ShaderMaterial = CityWindows.material(1.0, 0.0)
	for q in _queue:
		var list: Array = _queue[q]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		var src: Mesh = _types[q[0]]["parts"][q[1]][0]
		if _plain.has(q[0]):
			mm.mesh = src
		else:
			if not _dressed.has(src):
				_dressed[src] = CityWindows.dress(src, win)
			mm.mesh = _dressed[src]
		mm.instance_count = list.size()
		for i in list.size():
			mm.set_instance_transform(i, list[i])
			mm.set_instance_custom_data(i, _levels[q][i])
		var inst := MultiMeshInstance3D.new()
		inst.multimesh = mm
		_root.add_child(inst)
		instances.append([inst, q[2]])
	_queue.clear()
	_levels.clear()
