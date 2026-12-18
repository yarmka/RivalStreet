extends Node3D
## Section 4: the trees and forests of the island map. Same tree models as the Mountain Forest map: oak, birch (assets/forest/Trees/),
## maple and pine (ForestEnv.trees()). Nothing new to upload.
##
## WHERE trees stand comes from IslandShape.trees_in_cell (Rust, GDScript twin): dense where the HTML ground colour is forest green,
## thin in the grass, none on beaches, desert, rock, snow, steep ground, above the tree line or inside a city pad. Pines grow higher up.
## Fixed hashes: every player sees the same forest. The map is cut in square cells of CELL metres; the cells around the camera are made
## on worker threads and shown as one MultiMesh per tree model (one draw call each); cells far behind are freed.
## 32 cylinder colliders follow the player (trunks), a tree keeps its slot while it stays near.
## The leaves do not sway yet (the wind of the forest map is fed by ForestScatter only).

const Env = preload("res://world/maps/ForestEnv.gd")

const TREE_DIR: String = "res://assets/forest/Trees/"
const LOD_DIR: String = "res://assets/trees_lod/"
const OAKS: Array[String] = ["Oak_658", "Oak_038", "Oak_585", "Oak_920", "Oak_813"]
const BIRCHES: Array[String] = ["Birch_124", "Birch_154", "Birch_025"]
const CELL: float = 512.0
const RANGE: float = 6500.0         # trees are drawn up to this far (the new LOD trees cost ~20 triangles each out there)
const MID_RANGE: float = 1800.0     # new LOD trees: every tree is a 20-triangle billboard up to here, beyond it every FAR_KEEP-th one
const LOD_NEAR: float = 150.0       # new LOD trees (assets/trees_lod): the real mesh (2-3k triangles) only inside this distance
const GRASS_RANGE: float = 70.0     # grass cards (assets/trees_lod/plants.glb, 6-24 triangles each)
const BUSH_RANGE: float = 220.0     # bushes (40-90 triangles each)
const SHRUB_NEAR: float = 110.0     # small firs: real mesh (~300 triangles) inside this, a 20-triangle billboard (every 3rd one, bigger) out to SHRUB_FAR
const SHRUB_FAR: float = 650.0
const NEAR_RANGE: float = 320.0     # old oak / birch / maple / pine: every tree is drawn up to here (phone budget ~1000 trees) ...
const FAR_KEEP: int = 6             # ... beyond it only every 6th tree, 1.7 x bigger, so the forest still looks closed but costs ~6 x less
const FAR_SCALE: float = 1.7
const COLLIDER_RADIUS: float = 30.0
const POOL: int = 32
const TRUNK_H: float = 24.0
const TICK: float = 0.25
const FAST_TICK: float = 0.15       # while cells are still missing (start of the game, driving fast) the streaming re-plans this often instead of every TICK
const START_PER_TICK: int = 5       # cells whose data is computed per plan (was 3)
const BUILD_BUDGET_US: int = 2500   # main-thread time per frame for turning finished cells into nodes (it always builds at least one)
const SCALE_BASE := [0.85, 0.9, 0.8, 0.8]     # per kind: oak, birch, maple, pine
const SCALE_VAR := [0.35, 0.35, 0.35, 0.4]
const FALLBACK := [[0, 1, 2, 3], [1, 0, 2, 3], [2, 0, 1, 3], [3, 2, 0, 1]]   # kind -> kinds to try when a model list is empty

var _shape: RefCounted
## per kind: Array of models {"near": Mesh, "far": Mesh or null (20-triangle billboard), "single": bool (one cheap mesh for every distance), "near_end": float}
var _lists: Array = [[], [], [], []]
var _cells: Dictionary = {}            # Vector2i -> {"nodes": Array, "trunks": Array}
var _tasks: Dictionary = {}            # Vector2i -> {"id": int, "data": PackedFloat32Array}
var _shapes: Array[CollisionShape3D] = []
var _slot_of: Dictionary = {}          # tree id (Vector3i) -> slot
var _slot_id: Array = []
var _grass: Array = []                 # Array[Mesh]
var _bush: Array = []                  # Array[Mesh]
var _shrub: Array = []                 # Array of {"near": Mesh, "far": Mesh}
var _timer: float = 0.0
var _max_tasks: int = clampi(OS.get_processor_count() - 2, 2, 4)   # background cell jobs at once (was fixed 4)


func setup(shape: RefCounted) -> void:
	_shape = shape
	for nm in OAKS:
		var m: Mesh = _load_tree_mesh(TREE_DIR + "Oak/" + nm + ".gltf")
		if m != null:
			(_lists[0] as Array).append(_old_model(m))
	for nm in BIRCHES:
		var m2: Mesh = _load_tree_mesh(TREE_DIR + "Birch/" + nm + ".gltf")
		if m2 != null:
			(_lists[1] as Array).append(_old_model(m2))
	var env: Dictionary = Env.trees()
	for m3 in Array(env["maples"]):
		(_lists[2] as Array).append(_old_model(m3 as Mesh))
	for m4 in Array(env["pines"]):
		(_lists[3] as Array).append(_old_model(m4 as Mesh))
	_add_lod_trees()
	_add_plants()
	if (_lists[0] as Array).is_empty() and (_lists[1] as Array).is_empty() and (_lists[2] as Array).is_empty() and (_lists[3] as Array).is_empty():
		push_warning("IslandTrees: no tree models found (assets/forest/Trees, assets/forest/Env): no trees on the island")
		set_process(false)
		return
	var body := StaticBody3D.new()
	body.name = "TrunkColliders"
	body.set_meta("surface", "grass")
	add_child(body)
	for i in POOL:
		var cs := CollisionShape3D.new()
		cs.shape = CylinderShape3D.new()
		cs.disabled = true
		body.add_child(cs)
		_shapes.append(cs)
		_slot_id.append(null)
	set_process(true)


func _exit_tree() -> void:
	for key in _tasks.keys():
		WorkerThreadPool.wait_for_task_completion(_tasks[key].id)
	_tasks.clear()


static func _old_model(m: Mesh) -> Dictionary:
	return {"near": m, "far": null, "single": false, "near_end": NEAR_RANGE}


## The new trees (assets/trees_lod, made from the two uploaded packs, textures shrunk, LODs cut down):
##   * 6 firs (kind 3, the pines): firs_near.glb = the pack's LOD2 (2-3k triangles, only inside LOD_NEAR),
##     firs_far.glb = the pack's billboard LOD (20 triangles) that is drawn from LOD_NEAR out to the horizon;
##   * 7 low poly trees (~100 triangles each, kinds 0-2): the same cheap mesh at every distance.
func _add_lod_trees() -> void:
	var near: Dictionary = _load_set(LOD_DIR + "firs_near.glb")
	var far: Dictionary = _load_set(LOD_DIR + "firs_far.glb")
	for i in 6:
		var nm: String = "fir%d" % i
		if near.has(nm) and far.has(nm):
			(_lists[3] as Array).append({"near": near[nm], "far": far[nm], "single": false, "near_end": LOD_NEAR})
	var lp: Dictionary = _load_set(LOD_DIR + "lowpoly_trees.glb")
	for i in 7:
		var nm2: String = "lp%d" % i
		if lp.has(nm2):
			var md := {"near": lp[nm2], "far": lp[nm2], "single": true, "near_end": MID_RANGE}
			for kind in [0, 1, 2]:
				(_lists[kind] as Array).append(md)


## Grass cards, bushes and small firs of the two packs (assets/trees_lod/plants.glb). They are scattered around the trees of a cell
## (fixed numbers from the tree data: same on every player) and follow the same LOD idea: tiny meshes, drawn only near, small firs get a billboard.
func _add_plants() -> void:
	var pl: Dictionary = _load_set(LOD_DIR + "plants.glb")
	for nm in ["g0", "g1"]:
		if pl.has(nm):
			_grass.append(pl[nm])
	for nm in ["b0", "b1", "b2"]:
		if pl.has(nm):
			_bush.append(pl[nm])
	for i in 3:
		if pl.has("sf%d" % i) and pl.has("sf%d_far" % i):
			_shrub.append({"near": pl["sf%d" % i], "far": pl["sf%d_far" % i]})


func _plant_node(mesh: Mesh, xf: Array, vis_begin: float, vis_end: float) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = xf.size()
	var buf := PackedFloat32Array()
	buf.resize(xf.size() * 12)
	var q: int = 0
	for t in xf:
		var tr: Transform3D = t
		var b: Basis = tr.basis
		var org: Vector3 = tr.origin
		buf[q] = b.x.x; buf[q + 1] = b.y.x; buf[q + 2] = b.z.x; buf[q + 3] = org.x
		buf[q + 4] = b.x.y; buf[q + 5] = b.y.y; buf[q + 6] = b.z.y; buf[q + 7] = org.y
		buf[q + 8] = b.x.z; buf[q + 9] = b.y.z; buf[q + 10] = b.z.z; buf[q + 11] = org.z
		q += 12
	mm.buffer = buf
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	mmi.visibility_range_begin = vis_begin
	mmi.visibility_range_end = vis_end
	mmi.set_meta("no_weather_overlay", true)
	add_child(mmi)
	return mmi


## Undergrowth of a tier 0 cell: per tree 2 grass cards, every 2nd tree a bush, every 3rd a small fir (+ its billboard layer).
func _build_plants(data: PackedFloat32Array, nodes: Array) -> void:
	var grass: Dictionary = {}
	var bush: Dictionary = {}
	var shrub_n: Dictionary = {}
	var shrub_f: Dictionary = {}
	for i in data.size() / 7:
		var o: int = i * 7
		var h1: float = data[o + 4]
		var h2: float = data[o + 5]
		var yaw: float = data[o + 3]
		var y: float = data[o + 2] - 0.05
		if not _grass.is_empty():
			for k in 2:
				var a: float = yaw * 3.1 + float(k) * 2.4
				var d: float = 1.5 + h2 * 5.0 + float(k) * 2.0
				var gi: int = (i + k) % _grass.size()
				var sc: float = 0.8 + h1 * 0.6
				_add_xf(grass, Vector2i(gi, 0), Transform3D(Basis(Vector3.UP, a * 2.0).scaled(Vector3.ONE * sc), Vector3(data[o] + cos(a) * d, y, data[o + 1] + sin(a) * d)))
		if not _bush.is_empty() and i % 2 == 0:
			var a2: float = yaw * 5.3
			var d2: float = 2.5 + h1 * 5.0
			var bi: int = i % _bush.size()
			_add_xf(bush, Vector2i(bi, 0), Transform3D(Basis(Vector3.UP, a2).scaled(Vector3.ONE * (0.8 + h2 * 0.7)), Vector3(data[o] + cos(a2) * d2, y, data[o + 1] + sin(a2) * d2)))
		if not _shrub.is_empty() and i % 3 == 0:
			var a3: float = yaw * 2.7
			var d3: float = 3.0 + h2 * 6.0
			var si: int = (i / 3) % _shrub.size()
			var p3 := Vector3(data[o] + cos(a3) * d3, y, data[o + 1] + sin(a3) * d3)
			var sc3: float = 0.8 + h1 * 0.6
			_add_xf(shrub_n, Vector2i(si, 0), Transform3D(Basis(Vector3.UP, a3).scaled(Vector3.ONE * sc3), p3))
			if i % 9 == 0:
				_add_xf(shrub_f, Vector2i(si, 0), Transform3D(Basis(Vector3.UP, a3).scaled(Vector3.ONE * sc3 * 2.2), p3))
	for bk in grass.keys():
		nodes.append(_plant_node(_grass[(bk as Vector2i).x] as Mesh, grass[bk], 0.0, GRASS_RANGE))
	for bk in bush.keys():
		nodes.append(_plant_node(_bush[(bk as Vector2i).x] as Mesh, bush[bk], 0.0, BUSH_RANGE))
	for bk in shrub_n.keys():
		nodes.append(_plant_node((_shrub[(bk as Vector2i).x] as Dictionary)["near"] as Mesh, shrub_n[bk], 0.0, SHRUB_NEAR))
	for bk in shrub_f.keys():
		nodes.append(_plant_node((_shrub[(bk as Vector2i).x] as Dictionary)["far"] as Mesh, shrub_f[bk], SHRUB_NEAR, SHRUB_FAR))


## Meshes of a .glb by node name; foliage = alpha scissor (no blending), two sided, no shiny.
static func _load_set(path: String) -> Dictionary:
	var out: Dictionary = {}
	var ps := ResourceTrace.load_res(path) as PackedScene
	if ps == null:
		push_warning("IslandTrees: missing " + path)
		return out
	var inst: Node = ps.instantiate()
	for n in inst.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		var m: Mesh = mi.mesh.duplicate()
		for s in m.get_surface_count():
			var src := m.surface_get_material(s) as StandardMaterial3D
			if src == null:
				continue
			var mat := src.duplicate() as StandardMaterial3D
			if mat.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
				mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
				mat.alpha_scissor_threshold = 0.5
			mat.cull_mode = BaseMaterial3D.CULL_DISABLED
			mat.roughness = 1.0
			mat.metallic = 0.0
			mat.metallic_specular = 0.1
			m.surface_set_material(s, mat)
		out[String(mi.name)] = m
	inst.free()
	return out


## A tree mesh whose leaf material is made cheap (same rules as ForestScatter._load_tree_mesh).
static func _load_tree_mesh(path: String) -> Mesh:
	var ps := ResourceTrace.load_res(path) as PackedScene
	if ps == null:
		push_warning("IslandTrees: missing " + path)
		return null
	var inst: Node = ps.instantiate()
	var found: Array[Node] = inst.find_children("*", "MeshInstance3D", true, false)
	var out: Mesh = null
	if found.size() > 0 and (found[0] as MeshInstance3D).mesh != null:
		out = (found[0] as MeshInstance3D).mesh.duplicate()
		for s in out.get_surface_count():
			var src := out.surface_get_material(s) as StandardMaterial3D
			if src == null:
				continue
			var m := src.duplicate() as StandardMaterial3D
			if m.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED and m.albedo_texture != null:
				out.surface_set_material(s, Env.leaf_material(m.albedo_texture, Color(0.85, 1.0, 0.75) * m.albedo_color, 0.5, 0.15))
				continue
			if m.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
				m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
				m.alpha_scissor_threshold = 0.5
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
			out.surface_set_material(s, m)
	inst.free()
	return out


func _process(delta: float) -> void:
	_collect()
	_timer -= delta
	if _timer > 0.0:
		return
	_timer = TICK
	var cam: Camera3D = get_viewport().get_camera_3d()
	var player := get_tree().get_first_node_in_group("player") as Node3D
	var focus: Vector3 = cam.global_position if cam != null else (player.global_position if player != null else Vector3.ZERO)
	if _want(focus) > 0:
		_timer = FAST_TICK
	_colliders(player.global_position if player != null else focus)


## Distance (m) from p to the square of a cell (0 inside it).
func _cell_dist(key: Vector2i, p: Vector3) -> float:
	var x0: float = float(key.x) * CELL
	var z0: float = float(key.y) * CELL
	var dx: float = maxf(maxf(x0 - p.x, p.x - (x0 + CELL)), 0.0)
	var dz: float = maxf(maxf(z0 - p.z, p.z - (z0 + CELL)), 0.0)
	return sqrt(dx * dx + dz * dz)


## 0 = the cell is (nearly) around the player: real meshes; 1 = billboards for every tree; 2 = only the thinned far forest.
func _tier_of(d: float) -> int:
	if d < maxf(NEAR_RANGE, LOD_NEAR) + 40.0:
		return 0
	if d < MID_RANGE:
		return 1
	return 2


func _want(p: Vector3) -> int:   # returns how many wanted cells are still missing or too coarse
	var cx: int = floori(p.x / CELL)
	var cz: int = floori(p.z / CELL)
	var r: int = int(ceil(RANGE / CELL))
	var cand: Array = []
	for dz in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var key := Vector2i(cx + dx, cz + dz)
			var d: float = _cell_dist(key, p)
			if d <= RANGE:
				cand.append([d, key])
	cand.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])   # nearest cells first
	var started: int = 0
	var missing: int = 0
	for c in cand:
		var key2: Vector2i = c[1]
		var tier: int = _tier_of(float(c[0]))
		if _cells.has(key2) and int(_cells[key2].tier) <= tier:
			continue   # already as detailed as needed (a cell the camera walked away from keeps its detail until it is freed)
		missing += 1
		if _tasks.has(key2) or started >= START_PER_TICK or _tasks.size() >= _max_tasks:
			continue
		var holder: Dictionary = {"id": 0, "data": PackedFloat32Array(), "tier": tier}
		var shape: RefCounted = _shape
		holder.id = WorkerThreadPool.add_task(func() -> void: holder.data = shape.trees_in_cell(key2.x, key2.y, CELL))
		_tasks[key2] = holder
		started += 1
	for key in _cells.keys():
		var k: Vector2i = key
		if _cell_dist(k, p) > RANGE + CELL:
			for n in (_cells[key].nodes as Array):
				(n as Node).queue_free()
			_cells.erase(key)
	return missing


func _collect() -> void:
	var done: int = 0
	var t0: int = Time.get_ticks_usec()
	for key in _tasks.keys():
		if done >= 1 and Time.get_ticks_usec() - t0 > BUILD_BUDGET_US:
			break
		if WorkerThreadPool.is_task_completed(_tasks[key].id):
			WorkerThreadPool.wait_for_task_completion(_tasks[key].id)
			var data: PackedFloat32Array = _tasks[key].data
			var tier: int = int(_tasks[key].tier)
			_tasks.erase(key)
			if _cells.has(key):   # the camera came closer: the coarse version is replaced by a finer one
				for n in (_cells[key].nodes as Array):
					(n as Node).queue_free()
			_cells[key] = _build_cell(key, data, tier)
			done += 1


## The model list for a kind (falls back to another kind when its models are missing); [] = no model at all.
func _list_for(kind: int) -> Array:
	for k in (FALLBACK[kind] as Array):
		if not (_lists[k] as Array).is_empty():
			return _lists[k]
	return []


func _add_xf(d: Dictionary, bk: Vector2i, xf: Transform3D) -> void:
	if not d.has(bk):
		d[bk] = []
	(d[bk] as Array).append(xf)


## tier 0: layer A (real meshes) + layer B (billboards of the new trees);  tier 1: B + C;  tier 2: C only.
## A = every tree with its real mesh (new firs up to LOD_NEAR, old trees up to NEAR_RANGE, low poly trees up to MID_RANGE)
## B = every new fir as a 20-triangle billboard from LOD_NEAR to MID_RANGE
## C = every FAR_KEEP-th tree, bigger, from MID_RANGE (old trees: from NEAR_RANGE) out to RANGE: billboards for the new firs, the cheap mesh for low poly trees
func _build_cell(key: Vector2i, data: PackedFloat32Array, tier: int) -> Dictionary:
	var layer_a: Dictionary = {}
	var layer_b: Dictionary = {}
	var layer_c: Dictionary = {}
	var trunks: Array = []         # [id, centre, radius, height]  (only in tier 0 cells: nobody walks into the others)
	for i in data.size() / 7:
		var o: int = i * 7
		var kind: int = clampi(int(data[o + 6]), 0, 3)
		var list: Array = _list_for(kind)
		if list.is_empty():
			continue
		var vi: int = mini(int(data[o + 5] * list.size()), list.size() - 1)
		var md: Dictionary = list[vi]
		var sc: float = float(SCALE_BASE[kind]) + float(SCALE_VAR[kind]) * data[o + 4]
		var pos := Vector3(data[o], data[o + 2] - 0.25, data[o + 1])
		var bk := Vector2i(kind, vi)
		var has_far: bool = md["far"] != null
		var single: bool = bool(md["single"])
		var yaw_b := Basis(Vector3.UP, data[o + 3])
		if tier == 0 or (tier == 1 and single):
			_add_xf(layer_a, bk, Transform3D(yaw_b.scaled(Vector3.ONE * sc), pos))
		if tier <= 1 and has_far and not single:
			_add_xf(layer_b, bk, Transform3D(yaw_b.scaled(Vector3.ONE * sc), pos))
		if i % FAR_KEEP == 0:
			_add_xf(layer_c, bk, Transform3D(yaw_b.scaled(Vector3.ONE * sc * FAR_SCALE), pos))
		if tier == 0:
			trunks.append([Vector3i(key.x, key.y, i), pos + Vector3(0.0, TRUNK_H * 0.5 * sc, 0.0), 0.45 * sc, TRUNK_H * sc])
	var nodes: Array = []
	for layer in 3:
		var src: Dictionary = layer_a if layer == 0 else (layer_b if layer == 1 else layer_c)
		for bk in src.keys():
			var xf: Array = src[bk]
			var model: Dictionary = (_list_for((bk as Vector2i).x) as Array)[(bk as Vector2i).y]
			var has_far2: bool = model["far"] != null
			var single2: bool = bool(model["single"])
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = (model["near"] if layer == 0 else (model["far"] if has_far2 else model["near"])) as Mesh
			mm.instance_count = xf.size()
			var buf := PackedFloat32Array()   # one upload: 12 floats per tree (3x4 matrix, row by row)
			buf.resize(xf.size() * 12)
			var q: int = 0
			for t in xf:
				var tr: Transform3D = t
				var b: Basis = tr.basis
				var org: Vector3 = tr.origin
				buf[q] = b.x.x; buf[q + 1] = b.y.x; buf[q + 2] = b.z.x; buf[q + 3] = org.x
				buf[q + 4] = b.x.y; buf[q + 5] = b.y.y; buf[q + 6] = b.z.y; buf[q + 7] = org.y
				buf[q + 8] = b.x.z; buf[q + 9] = b.y.z; buf[q + 10] = b.z.z; buf[q + 11] = org.z
				q += 12
			mm.buffer = buf
			var mmi := MultiMeshInstance3D.new()
			mmi.multimesh = mm
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
			var near_end: float = float(model["near_end"])
			if layer == 0:
				mmi.visibility_range_end = near_end + 20.0
			elif layer == 1:
				mmi.visibility_range_begin = near_end
				mmi.visibility_range_end = MID_RANGE + 60.0
			else:
				mmi.visibility_range_begin = MID_RANGE if (has_far2 or single2) else NEAR_RANGE
				mmi.visibility_range_end = RANGE + 60.0
			mmi.set_meta("no_weather_overlay", true)
			add_child(mmi)
			nodes.append(mmi)
	if tier == 0:
		_build_plants(data, nodes)
	return {"nodes": nodes, "trunks": trunks, "tier": tier}


## The nearest trunks (up to POOL) around the player get a cylinder collider. A tree keeps its slot while it is near (no shape rewrites = no physics spikes).
func _colliders(p: Vector3) -> void:
	var cx: int = floori(p.x / CELL)
	var cz: int = floori(p.z / CELL)
	var near: Array = []
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var key := Vector2i(cx + dx, cz + dz)
			if not _cells.has(key):
				continue
			for t in (_cells[key].trunks as Array):
				var c: Vector3 = t[1]
				var d: float = Vector2(c.x - p.x, c.z - p.z).length()
				if d < COLLIDER_RADIUS:
					near.append([d, t])
	near.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var wanted: Dictionary = {}
	for i in mini(near.size(), POOL):
		wanted[(near[i][1] as Array)[0]] = near[i][1]
	for slot in POOL:
		var id: Variant = _slot_id[slot]
		if id != null and not wanted.has(id):
			_shapes[slot].disabled = true
			_slot_of.erase(id)
			_slot_id[slot] = null
	for id in wanted.keys():
		if _slot_of.has(id):
			continue
		var free: int = _slot_id.find(null)
		if free < 0:
			break
		var t: Array = wanted[id]
		var cs: CollisionShape3D = _shapes[free]
		var cyl := cs.shape as CylinderShape3D
		cyl.radius = t[2]
		cyl.height = t[3]
		cs.position = t[1]
		cs.disabled = false
		_slot_of[id] = free
		_slot_id[free] = id
