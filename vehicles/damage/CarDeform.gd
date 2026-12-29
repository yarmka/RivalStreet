class_name CarDeform
extends Node
## Real body crush, driven by the ENERGY of the hit (not by a made-up strength). Built from what crash engineering uses:
##  - How deep the metal crushes: the Campbell / CRASH3 model of NHTSA crash reconstruction. A car face is a spring with a stiffness per metre of width:
##    force = A + B*C, energy per metre = A*C + B*C^2/2 (+ A^2/2B stays elastic, a bump below it leaves no mark). So C = (sqrt(2*B*e) - A) / B for the
##    energy per metre e = E / width. Front, rear, side and roof have their own A / B (the side is soft, the front is stiff). A second hit on metal that is
##    already crushed continues on the SAME curve, so a crushed zone gets harder: the same hit dents less and less (work hardening).
##  - The shape of the crush: a crumple zone of length Lz in front of the rigid passenger cell. The obstacle is a flat face of the width of the contact patch
##    (a wall = wide and flat, a pole = narrow): the skin under it is pushed back as a FLAT plane, the zone behind is compressed along the push direction (the
##    push fades to zero at the cabin), the sheet drawn in towards the impact axis, and the metal that has nowhere to go BUCKLES outwards in progressive axial
##    folds (hood rises, fenders bulge) with a fold spacing of about 17 cm, like a real crumple structure.
##  - Resolution: low-poly car panels have only a few big triangles, a dent needs vertices. Edges that are long and inside the dent are split (red-green
##    refinement: the edge is split once and BOTH triangles that share it are re-triangulated, so no T-junction = no crack), up to a triangle budget.
##  - No cracks between triangles that share a position (hard edges, UV seams): the bulge direction is the normal WELDED by position, so coincident
##    vertices always move exactly the same way.
## All vertex work runs on worker threads (pure PackedArray maths, no scene access), in two stages: 1 MEASURE (where is the front-most skin under the footprint,
## how crushed is it already) and 2 APPLY (split + move + new normals). The meshes are rebuilt on the main thread. Every car instance gets its OWN ArrayMesh
## (the models share their meshes); reset() puts the original mesh back. Wheels / tyres / glass / the steering wheel are never touched.
## Use: var d := CarDeform.new(); add_child(d); d.setup(model_node); d.mass_kg = 1500.0
##      d.crush(world_pos, world_dir_the_obstacle_pushed, energy_joules, patch_width_m)       # (dent(pos, dir, strength 0..1) is the old call, kept)
##      d.on_crush = func(pos, dir, depth_m, mode, zone_len_m, width_m): ...                 # called on the main thread when a crush was solved

const MAX_DISP := 0.34         # m: the farthest any vertex may be from where the model had it (was 0.9)
const MAX_CRUSH := {"front": 0.30, "rear": 0.28, "side": 0.20, "top": 0.14}   # m: the body can NOT be crushed deeper than this in total, however many hits (a real crumple zone bottoms out on the engine / cabin: after that the metal only scrapes)
const MIN_ENERGY := 2500.0    # J: below this a bump leaves no mark
const MAX_BACKLOG := 2
const ZONE_CAP := 0.72         # the crumple zone can be crushed to this share of its length (above it the folds would turn inside out)
const FALL_N := 0.55           # how far (x the half width of the contact patch) the dent fades out sideways
const FOLD_LAMBDA := 0.17      # m: spacing of the buckling folds
const EDGE_TARGET := 0.17      # m: edges longer than this inside a dent are split
const TRI_BUDGET_CAR := 10000  # extra triangles a car may get in total (a cheap phone GPU must still draw it)
const TRI_BUDGET_HIT := 2000   # ... per hit
const MAX_SUB_PASSES := 2
const SKIP_PREFIX := ["tire", "Tire", "Rim", "rim", "brake", "Brake", "Wheel", "wheel", "Disc", "disc", "Caliper", "caliper", "Pivot_", "Steering", "steering",
	"seats", "rearseats", "rear_seatbackrest", "seatbelt", "Dashboard", "InteriorAlcntr", "sunvisors", "interior_mirror", "plds", "Engine", "Box003"]   # the cabin and the engine are rigid: they never bend (and cost no time)
const GLASS_MATS := ["Material_699", "Window", "Material.001", "Glass", "GlassClear"]
# stiffness per metre of width in SI: [A (N/m), B (N/m^2)], the order of magnitude of the NHTSA / CRASH3 passenger car categories
const STIFF := {
	"front": [55000.0, 1500000.0],
	"rear": [45000.0, 1100000.0],
	"side": [34000.0, 650000.0],
	"top": [22000.0, 320000.0],
}
const ST_IDLE := 0
const ST_MEASURE := 1
const ST_APPLY := 2

var mass_kg := 1500.0            # the car's mass (the callers turn a speed change into energy with it)
var stiffness_scale := 1.0       # 1 = a normal car, more = stiffer (armoured)
var on_crush: Callable = Callable()

var _model: Node3D
var _items: Array = []       # {mi, orig_mesh, mesh, surfs (null until the first hit near it), sc, dead}
var _prepped := false
var _box := AABB()           # the model's box in model space
var _dims := Vector3.ONE     # ... in metres (x sideways, y up, z along the car)
var _backlog: Array = []     # [{p: Vector3 world, d: Vector3 world, e: float J, w: float m}]
var _tasks: Array = []       # [{id, item, job}]
var _done: Array = []        # finished tasks of the running stage
var _dirty: Dictionary = {}  # item index -> true: surfaces changed, mesh must be rebuilt
var _stage := ST_IDLE
var _ev: Dictionary = {}     # the event being solved (world p / d, geometry of the footprint)
var _tri_added := 0


func setup(model: Node3D) -> void:
	_model = model


## The old call: strength 0..1 (1 = about a 14 m/s wall hit). Turned into energy.
func dent(world_pos: Vector3, world_dir: Vector3, strength: float) -> void:
	var v: float = lerpf(2.0, 14.0, clampf(strength, 0.0, 1.0))
	crush(world_pos, world_dir, 0.4 * mass_kg * v * v, 0.0)


## world_dir = the direction the obstacle pushed the car (the skin moves that way, into the car). energy = what the body absorbed (J).
## width = width of the contact patch (m), 0 = a typical one for the side that was hit.
func crush(world_pos: Vector3, world_dir: Vector3, energy_j: float, width_m: float = 0.0) -> void:
	if _model == null or not is_instance_valid(_model) or energy_j < MIN_ENERGY or world_dir.length_squared() < 0.0001:
		return
	if not world_pos.is_finite() or not world_dir.is_finite() or not is_finite(energy_j):
		return
	if _backlog.size() >= MAX_BACKLOG:
		_backlog.pop_front()
	_backlog.append({"p": world_pos, "d": world_dir.normalized(), "e": energy_j, "w": width_m})
	set_process(true)


## Back to the undamaged body (repair / a recycled traffic car).
func reset() -> void:
	for t in _tasks:
		WorkerThreadPool.wait_for_task_completion(int(t["id"]))
	_tasks.clear()
	_done.clear()
	_backlog.clear()
	_dirty.clear()
	_stage = ST_IDLE
	_ev = {}
	for it in _items:
		var mi: MeshInstance3D = it["mi"] if is_instance_valid(it["mi"]) else null   # a freed mesh (part broke off) must not be assigned to a typed var
		if is_instance_valid(mi) and it["orig_mesh"] != null and mi.mesh == it["mesh"]:
			mi.mesh = it["orig_mesh"]
	_items.clear()
	_prepped = false
	_warm_i = 0
	_tri_added = 0
	set_process(true)


var warm := false           # true (player cars): read the meshes ahead of the first crash
var _warm_i := 0             # next mesh whose arrays are read ahead of time (one per frame)


func _ready() -> void:
	set_process(true)


func _exit_tree() -> void:
	for t in _tasks:
		WorkerThreadPool.wait_for_task_completion(int(t["id"]))
	_tasks.clear()


func _skip_node(mi: MeshInstance3D) -> bool:
	if bool(mi.get_meta("glass_pane", false)) or bool(mi.get_meta("no_dent", false)):
		return true
	var n: Node = mi
	while n != null and n != _model:
		var nm := String(n.name)
		for pre in SKIP_PREFIX:
			if nm.begins_with(pre):
				return true
		n = n.get_parent()
	return false


# ───────────── prepare ─────────────

## Finds the meshes that may be dented (cheap: no vertex data is read yet, that happens per mesh the first time a hit is near it).
func _prep() -> void:
	_prepped = true
	_items.clear()
	var inv_model: Transform3D = _model.global_transform.affine_inverse()
	var box := AABB()
	var first := true
	for node in _model.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null or _skip_node(mi):
			continue
		var gt: Transform3D = mi.global_transform
		var sc: float = maxf(gt.basis.get_scale().length() / 1.7320508, 0.0001)
		_items.append({"mi": mi, "orig_mesh": mi.mesh, "mesh": null, "surfs": null, "sc": sc, "dead": false})
		var bb: AABB = (inv_model * gt) * mi.get_aabb()
		if first:
			box = bb
			first = false
		else:
			box = box.merge(bb)
	_box = box
	var ms: Vector3 = _model.global_transform.basis.get_scale()
	_dims = Vector3(box.size.x * absf(ms.x), box.size.y * absf(ms.y), box.size.z * absf(ms.z))
	_dims = Vector3(maxf(_dims.x, 0.5), maxf(_dims.y, 0.5), maxf(_dims.z, 0.5))


## glass at the very front / rear and low down = a head / tail lamp cover, not a window
func _is_lamp(mi: MeshInstance3D, verts: PackedVector3Array) -> bool:
	var xf: Transform3D = _model.global_transform.affine_inverse() * mi.global_transform
	var b := AABB(xf * verts[0], Vector3.ZERO)
	for v in verts:
		b = b.expand(xf * v)
	var zc: float = absf(b.get_center().z - _box.get_center().z) / maxf(_box.size.z, 0.01)
	var yc: float = (b.get_center().y - _box.position.y) / maxf(_box.size.y, 0.01)
	return zc > 0.36 and yc < 0.66


## Reads the vertex data of one mesh (main thread, once, only for meshes a hit reaches).
func _ensure_surfaces(it: Dictionary) -> void:
	if it["surfs"] != null:
		return
	var src: Mesh = it["orig_mesh"]
	var surfs: Array = []
	for s in src.get_surface_count():
		var arrays: Array = src.surface_get_arrays(s)
		var mat: Material = src.surface_get_material(s)
		if arrays.size() <= Mesh.ARRAY_VERTEX or arrays[Mesh.ARRAY_VERTEX] == null:
			surfs.append({"skip": true, "arrays": arrays, "mat": mat, "prim": Mesh.PRIMITIVE_TRIANGLES, "sub": false})
			continue
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var mname := String(mat.resource_name) if mat != null else ""
		var glass: bool = GLASS_MATS.has(mname) or (mname.begins_with("Glass_") and mname.substr(6).is_valid_int())
		if glass and verts.size() >= 3 and _is_lamp(it["mi"], verts):
			glass = false   # a lamp lens is crushed with the body around it (it used to float in front of the dent)
		var skip: bool = glass or verts.size() < 3
		var sf: Dictionary = {"skip": skip, "arrays": arrays, "mat": mat, "prim": Mesh.PRIMITIVE_TRIANGLES, "sub": false}
		if not skip:
			sf["verts"] = verts.duplicate()
			sf["orig"] = verts
			sf["wn"] = PackedVector3Array()   # normals welded by position: made by the worker the first time they are needed
			sf["norm"] = arrays[Mesh.ARRAY_NORMAL] if arrays[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
			sf["tan"] = arrays[Mesh.ARRAY_TANGENT] if arrays[Mesh.ARRAY_TANGENT] != null else PackedFloat32Array()
			sf["col"] = arrays[Mesh.ARRAY_COLOR] if arrays[Mesh.ARRAY_COLOR] != null else PackedColorArray()
			sf["uv"] = arrays[Mesh.ARRAY_TEX_UV] if arrays[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
			sf["uv2"] = arrays[Mesh.ARRAY_TEX_UV2] if arrays[Mesh.ARRAY_TEX_UV2] != null else PackedVector2Array()
			sf["idx"] = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
			var idx: PackedInt32Array = sf["idx"]
			var plain: bool = arrays[Mesh.ARRAY_BONES] == null and arrays[Mesh.ARRAY_WEIGHTS] == null
			for ci in [Mesh.ARRAY_CUSTOM0, Mesh.ARRAY_CUSTOM1, Mesh.ARRAY_CUSTOM2, Mesh.ARRAY_CUSTOM3]:
				if arrays.size() > ci and arrays[ci] != null:
					plain = false
			# only an indexed, un-skinned mesh can be split (a non-indexed one could not share its new vertices between the two triangles of an edge)
			sf["sub"] = plain and idx.size() >= 3 and verts.size() < 250000
		surfs.append(sf)
	it["surfs"] = surfs


# ───────────── the state machine (main thread) ─────────────

func _process(_delta: float) -> void:
	var still: Array = []
	for t in _tasks:
		if WorkerThreadPool.is_task_completed(int(t["id"])):
			WorkerThreadPool.wait_for_task_completion(int(t["id"]))
			_done.append(t)
		else:
			still.append(t)
	_tasks = still
	if not _tasks.is_empty():
		return
	if _backlog.is_empty() and _stage == ST_IDLE and _warm_one():
		return
	if _stage == ST_MEASURE:
		_after_measure()
	elif _stage == ST_APPLY:
		_after_apply()
	if _stage == ST_IDLE:
		if _backlog.is_empty():
			set_process(false)
		else:
			_begin(_backlog.pop_front())


## Reads one mesh's vertex data (and welds its normals) while nothing is crashing, so the FIRST hit does not stop to do it. false = all done.
func _warm_one() -> bool:
	if not warm or _model == null or not is_instance_valid(_model) or not _model.is_inside_tree():
		return false
	if not _prepped:
		_prep()
		return true
	while _warm_i < _items.size():
		var it: Dictionary = _items[_warm_i]
		_warm_i += 1
		if bool(it["dead"]) or not is_instance_valid(it["mi"]) or it["surfs"] != null:
			continue
		_ensure_surfaces(it)
		for sf in it["surfs"]:
			if not bool(sf["skip"]):
				_weld_normals(sf)
		return true
	return false


## Works out the geometry of the hit (which side, how long the crumple zone is, how wide the patch is) and starts stage 1.
func _begin(ev: Dictionary) -> void:
	_stage = ST_IDLE
	if _model == null or not is_instance_valid(_model) or not _model.is_inside_tree():
		return
	if not _prepped:
		_prep()
	if _items.is_empty():
		return
	var d_w: Vector3 = ev["d"]
	var mb: Basis = _model.global_transform.basis.orthonormalized()
	var dm: Vector3 = mb.inverse() * d_w   # the push direction in the car's own axes (x sideways, y up, z forward)
	var mode := "side"
	if absf(dm.y) > 0.7 and absf(dm.y) > absf(dm.x) and absf(dm.y) > absf(dm.z):
		mode = "top"
	elif absf(dm.z) >= absf(dm.x):
		mode = "front" if dm.z < 0.0 else "rear"
	var lz: float = 0.35
	var width: float = float(ev["w"])
	var av: float = clampf(0.30 * _dims.y, 0.30, 0.60)
	if mode == "front" or mode == "rear":
		lz = clampf(0.22 * _dims.z, 0.7, 1.15)
		if width <= 0.0:
			width = 0.55 * _dims.x
	elif mode == "side":
		lz = clampf(0.20 * _dims.x, 0.28, 0.5)
		if width <= 0.0:
			width = 0.40 * _dims.z
	else:
		width = width if width > 0.0 else 0.8
		av = width * 0.5
	width = clampf(width, 0.35, 2.2)
	var th_w: Vector3 = Vector3.UP.cross(d_w)
	if th_w.length_squared() < 0.04:
		th_w = Vector3.RIGHT
	th_w = th_w.normalized()
	var tv_w: Vector3 = d_w.cross(th_w).normalized()
	_ev = {
		"p": ev["p"], "d": d_w, "th": th_w, "tv": tv_w, "e": float(ev["e"]), "mode": mode, "lz": lz,
		"width": width, "ah": maxf(width * 0.5, 0.15), "av": av,
	}
	# stage 1: the front-most skin under the footprint and how crushed it already is (cheap: done right now, not a frame later)
	_dispatch(ST_MEASURE, {})
	if _stage == ST_MEASURE:
		for t in _tasks:
			WorkerThreadPool.wait_for_task_completion(int(t["id"]))
			_done.append(t)
		_tasks.clear()
		_after_measure()


## Starts one worker task per mesh near the hit. `extra` is merged into every job.
func _dispatch(stage: int, extra: Dictionary) -> void:
	var p_w: Vector3 = _ev["p"]
	var lz: float = _ev["lz"]
	var reach: float = maxf(float(_ev["ah"]), float(_ev["av"])) * (1.0 + FALL_N) + lz + 0.35
	for i in _items.size():
		var it: Dictionary = _items[i]
		var mi: MeshInstance3D = it["mi"] if is_instance_valid(it["mi"]) else null   # a freed mesh (part broke off) must not be assigned to a typed var
		if bool(it["dead"]) or not is_instance_valid(mi) or not mi.is_inside_tree():
			continue
		if it["mesh"] != null and mi.mesh != it["mesh"]:
			continue   # something else replaced this mesh (glass cut, part detached): leave it alone
		var gt: Transform3D = mi.global_transform
		var box_w: AABB = gt * mi.get_aabb()
		if not box_w.grow(reach).has_point(p_w):
			continue
		var sc: float = maxf(gt.basis.get_scale().length() / 1.7320508, 0.0001)
		it["sc"] = sc
		var inv: Transform3D = gt.affine_inverse()
		var dl: Vector3 = inv.basis * (_ev["d"] as Vector3)
		var thl: Vector3 = inv.basis * (_ev["th"] as Vector3)
		var tvl: Vector3 = inv.basis * (_ev["tv"] as Vector3)
		if dl.length_squared() < 1e-10 or thl.length_squared() < 1e-10 or tvl.length_squared() < 1e-10:
			continue
		_ensure_surfaces(it)
		var job: Dictionary = {
			"surfs": it["surfs"], "p": inv * p_w, "dir": dl.normalized(), "th": thl.normalized(), "tv": tvl.normalized(),
			"down": (inv.basis * Vector3.DOWN).normalized(), "sc": sc, "ah": _ev["ah"], "av": _ev["av"], "fall": FALL_N,
			"lz": lz, "minu": 1.0e20, "c1": 0.0, "hit": false, "added": 0,
		}
		job.merge(extra, true)
		var id: int
		if stage == ST_MEASURE:
			id = WorkerThreadPool.add_task(_measure.bind(job), true, "CarDeform measure")
		else:
			id = WorkerThreadPool.add_task(_apply.bind(job), true, "CarDeform apply")
		_tasks.append({"id": id, "item": i, "job": job})
	_done.clear()
	_stage = stage
	if _tasks.is_empty():
		_stage = ST_IDLE   # the hit is not near any mesh


## Stage 1 is done: solve the crush depth from the energy, then start stage 2.
func _after_measure() -> void:
	var minu: float = 1.0e20
	var c1: float = 0.0
	for t in _done:
		var job: Dictionary = t["job"]
		minu = minf(minu, float(job["minu"]))
		c1 = maxf(c1, float(job["c1"]))
	_done.clear()
	_stage = ST_IDLE
	if minu > 1.0e19:
		return   # no skin under the footprint: the contact point is off the body
	var mode: String = _ev["mode"]
	var ab: Array = STIFF[mode]
	var a: float = float(ab[0]) * stiffness_scale
	var b: float = float(ab[1]) * stiffness_scale
	var lz: float = _ev["lz"]
	var cap: float = minf(ZONE_CAP * lz, float(MAX_CRUSH.get(mode, 0.4)))   # c1 = what is already crushed here, so the depth stops growing at the cap
	var dc: float = _solve_crush(float(_ev["e"]), float(_ev["width"]), a, b, c1, cap)
	if dc < 0.004:
		return
	if on_crush.is_valid():
		on_crush.call(_ev["p"], _ev["d"], dc, mode, lz, float(_ev["width"]))
	var left: int = maxi(TRI_BUDGET_CAR - _tri_added, 0)
	_dispatch(ST_APPLY, {"u0": minu, "dc": dc, "lam": FOLD_LAMBDA, "et": EDGE_TARGET * (1.0 if left > 8000 else 1.8), "budget": mini(TRI_BUDGET_HIT, left)})


## Campbell / CRASH3: energy -> permanent crush depth (m) of a face of this width that is already crushed by c1.
static func _solve_crush(energy: float, width: float, a: float, b: float, c1: float, cap: float) -> float:
	var e: float = energy / maxf(width, 0.2)
	var e_eff: float = maxf(0.0, e - a * a / (2.0 * b))   # the first A^2/2B is elastic: it springs back
	var prior: float = a * c1 + b * c1 * c1 * 0.5            # what crushing the metal up to c1 already cost: the same curve goes on
	var c2: float = (-a + sqrt(a * a + 2.0 * b * (e_eff + prior))) / b
	return clampf(c2 - c1, 0.0, maxf(cap - c1, 0.0))


## Stage 2 is done: rebuild the meshes that changed.
func _after_apply() -> void:
	for t in _done:
		var job: Dictionary = t["job"]
		_tri_added += int(job["added"])
		if bool(job["hit"]):
			_dirty[int(t["item"])] = true
	_done.clear()
	for k in _dirty.keys():
		_rebuild(int(k))
	_dirty.clear()
	_stage = ST_IDLE


# ───────────── worker thread: touches only the arrays inside `job` ─────────────

func _measure(job: Dictionary) -> void:
	var p: Vector3 = job["p"]
	var d: Vector3 = job["dir"]
	var th: Vector3 = job["th"]
	var tv: Vector3 = job["tv"]
	var sc: float = job["sc"]
	var ah: float = job["ah"]
	var av: float = job["av"]
	var minu: float = 1.0e20
	var c1: float = 0.0
	for sf in job["surfs"]:
		if bool(sf["skip"]):
			continue
		var verts: PackedVector3Array = sf["verts"]
		var orig: PackedVector3Array = sf["orig"]
		for i in verts.size():
			var rel: Vector3 = (verts[i] - p) * sc
			var x: float = rel.dot(th) / ah
			var y: float = rel.dot(tv) / av
			var q2: float = x * x + y * y
			if q2 >= 1.0:
				continue
			minu = minf(minu, rel.dot(d))
			if q2 < 0.36:
				c1 = maxf(c1, ((verts[i] - orig[i]) * sc).dot(d))   # how far this skin was already pushed in
	job["minu"] = minu
	job["c1"] = c1


func _apply(job: Dictionary) -> void:
	var budget: int = int(job["budget"])
	var any := false
	for sf in job["surfs"]:
		if bool(sf["skip"]) or not _touches(sf, job):
			continue
		if (sf["wn"] as PackedVector3Array).size() != (sf["verts"] as PackedVector3Array).size():
			_weld_normals(sf)
		if bool(sf["sub"]):
			for pass_i in MAX_SUB_PASSES:
				if budget <= 0:
					break
				var added: int = _split_pass(sf, job, budget)
				if added <= 0:
					break
				budget -= added
				job["added"] = int(job["added"]) + added
				sf["changed"] = true
		if _displace(sf, job):
			sf["changed"] = true
			any = true
	job["hit"] = any


## Does any part of this surface lie inside the dent? (cheap test, so the other panels cost almost nothing)
func _touches(sf: Dictionary, job: Dictionary) -> bool:
	var verts: PackedVector3Array = sf["verts"]
	if verts.size() < 3:
		return false
	var p: Vector3 = job["p"]
	var d: Vector3 = job["dir"]
	var th: Vector3 = job["th"]
	var tv: Vector3 = job["tv"]
	var sc: float = job["sc"]
	var ah: float = float(job["ah"]) * (1.0 + float(job["fall"])) * 1.1
	var av: float = float(job["av"]) * (1.0 + float(job["fall"])) * 1.1
	var u0: float = job["u0"]
	var lz: float = job["lz"]
	# the bounding box of the surface in the (push, side, up) frame of the dent against the dent's own box
	var lo := Vector3(1.0e20, 1.0e20, 1.0e20)
	var hi := Vector3(-1.0e20, -1.0e20, -1.0e20)
	for i in verts.size():
		var rel: Vector3 = (verts[i] - p) * sc
		var pr := Vector3(rel.dot(d) - u0, rel.dot(th), rel.dot(tv))
		lo = Vector3(minf(lo.x, pr.x), minf(lo.y, pr.y), minf(lo.z, pr.z))
		hi = Vector3(maxf(hi.x, pr.x), maxf(hi.y, pr.y), maxf(hi.z, pr.z))
	return hi.x > -0.15 * lz and lo.x < 0.95 * lz and hi.y > -ah and lo.y < ah and hi.z > -av and lo.z < av


## normal of every vertex welded by position: vertices that sit on the same spot (hard edges, UV seams) get the SAME direction, so they move together
func _weld_normals(sf: Dictionary) -> void:
	var orig: PackedVector3Array = sf["orig"]
	var norm: PackedVector3Array = sf["norm"]
	var n: int = orig.size()
	var wn := PackedVector3Array()
	wn.resize(n)
	if norm.size() != n:
		sf["wn"] = wn   # no normals in this mesh: all zero = no outward bulge
		return
	var acc: Dictionary = {}
	for i in n:
		var o: Vector3 = orig[i]
		var key := Vector3i(roundi(o.x * 10000.0), roundi(o.y * 10000.0), roundi(o.z * 10000.0))
		if acc.has(key):
			acc[key] = (acc[key] as Vector3) + norm[i]
		else:
			acc[key] = norm[i]
	for i in n:
		var o2: Vector3 = orig[i]
		var key2 := Vector3i(roundi(o2.x * 10000.0), roundi(o2.y * 10000.0), roundi(o2.z * 10000.0))
		var s: Vector3 = acc[key2]
		wn[i] = s.normalized() if s.length_squared() > 1e-12 else Vector3.ZERO
	sf["wn"] = wn


## One pass of edge splitting (red-green refinement): every long edge inside the dent gets a vertex in the middle, and EVERY triangle that has such an
## edge is cut by the pattern of its split edges (1, 2 or 3), so the mesh stays closed. Returns the number of triangles added.
func _split_pass(sf: Dictionary, job: Dictionary, budget: int) -> int:
	var verts: PackedVector3Array = sf["verts"]
	var idx: PackedInt32Array = sf["idx"]
	var nv: int = verts.size()
	var tc: int = idx.size() / 3
	var p: Vector3 = job["p"]
	var d: Vector3 = job["dir"]
	var th: Vector3 = job["th"]
	var tv: Vector3 = job["tv"]
	var sc: float = job["sc"]
	var ah: float = job["ah"]
	var av: float = job["av"]
	var u0: float = job["u0"]
	var lz: float = job["lz"]
	var et2: float = float(job["et"]) * float(job["et"])
	var q_max: float = 1.0 + float(job["fall"]) + 0.1
	# every vertex in the frame of the dent (push, side, up) in metres
	var pu := PackedFloat32Array()
	var ps := PackedFloat32Array()
	var pv := PackedFloat32Array()
	pu.resize(nv)
	ps.resize(nv)
	pv.resize(nv)
	for i in nv:
		var rel: Vector3 = (verts[i] - p) * sc
		pu[i] = rel.dot(d) - u0
		ps[i] = rel.dot(th)
		pv[i] = rel.dot(tv)
	var u_lo: float = -0.15 * lz
	var u_hi: float = 0.95 * lz
	var s_lim: float = ah * q_max
	var v_lim: float = av * q_max
	# Which edges are split is decided PER EDGE from its two end points only (never from the triangle around it): the two sides of a hard edge / UV seam are
	# different triangles with the same end points, and both must decide the same, or a crack opens there.
	var marked: Dictionary = {}   # edge key -> priority (the closest to the impact first)
	for t in tc:
		var a: int = idx[t * 3]
		var b: int = idx[t * 3 + 1]
		var c: int = idx[t * 3 + 2]
		for k in 3:
			var e0: int = a if k == 0 else (b if k == 1 else c)
			var e1: int = b if k == 0 else (c if k == 1 else a)
			var key: int = (mini(e0, e1) << 32) | maxi(e0, e1)
			if marked.has(key):
				continue
			var u_a: float = pu[e0]
			var u_b: float = pu[e1]
			var s_a: float = ps[e0]
			var s_b: float = ps[e1]
			var v_a: float = pv[e0]
			var v_b: float = pv[e1]
			# both end points on the same outer side of the dent's box: the edge cannot reach it (cheap, and the same for both sides of a seam)
			if (u_a < u_lo and u_b < u_lo) or (u_a > u_hi and u_b > u_hi):
				continue
			if (s_a < -s_lim and s_b < -s_lim) or (s_a > s_lim and s_b > s_lim):
				continue
			if (v_a < -v_lim and v_b < -v_lim) or (v_a > v_lim and v_b > v_lim):
				continue
			if ((verts[e0] - verts[e1]) * sc).length_squared() <= et2:
				continue
			var mu: float = (u_a + u_b) * 0.5
			var ms: float = (s_a + s_b) * 0.5 / ah
			var mv: float = (v_a + v_b) * 0.5 / av
			var mq: float = ms * ms + mv * mv
			if mq >= q_max * q_max or mu < u_lo or mu > u_hi:
				continue
			marked[key] = mq + (mu / lz) * (mu / lz) * 0.25
	if marked.is_empty():
		return 0
	if int(marked.size() * 1.7) > budget:
		# over the budget: keep the edges closest to the impact. Equal priority = the two coincident edges of a seam: kept or dropped TOGETHER.
		var limit: int = int(budget / 1.7)
		if limit <= 0:
			return 0
		var prios: Array = marked.values()
		prios.sort()
		var thr: float = float(prios[mini(limit, prios.size()) - 1])
		for key in marked.keys():
			if float(marked[key]) > thr:
				marked.erase(key)
		if marked.is_empty():
			return 0
	# the new vertices (every attribute of the mesh is carried: position, original position, welded normal, normal, tangent, colour, uv, uv2)
	var orig: PackedVector3Array = sf["orig"]
	var wn: PackedVector3Array = sf["wn"]
	var norm: PackedVector3Array = sf["norm"]
	var tng: PackedFloat32Array = sf["tan"]
	var col: PackedColorArray = sf["col"]
	var uv: PackedVector2Array = sf["uv"]
	var uv2: PackedVector2Array = sf["uv2"]
	var has_n: bool = norm.size() == nv
	var has_t: bool = tng.size() == nv * 4
	var has_c: bool = col.size() == nv
	var has_u: bool = uv.size() == nv
	var has_u2: bool = uv2.size() == nv
	for key in marked.keys():
		var a2: int = int(key) >> 32
		var b2: int = int(key) & 0xFFFFFFFF
		marked[key] = verts.size()
		verts.append((verts[a2] + verts[b2]) * 0.5)
		orig.append((orig[a2] + orig[b2]) * 0.5)
		var wsum: Vector3 = wn[a2] + wn[b2]
		wn.append(wsum.normalized() if wsum.length_squared() > 1e-12 else wn[a2])
		if has_n:
			var nsum: Vector3 = norm[a2] + norm[b2]
			norm.append(nsum.normalized() if nsum.length_squared() > 1e-12 else norm[a2])
		if has_t:
			tng.append((tng[a2 * 4] + tng[b2 * 4]) * 0.5)
			tng.append((tng[a2 * 4 + 1] + tng[b2 * 4 + 1]) * 0.5)
			tng.append((tng[a2 * 4 + 2] + tng[b2 * 4 + 2]) * 0.5)
			tng.append(tng[a2 * 4 + 3])
		if has_c:
			col.append(col[a2].lerp(col[b2], 0.5))
		if has_u:
			uv.append((uv[a2] + uv[b2]) * 0.5)
		if has_u2:
			uv2.append((uv2[a2] + uv2[b2]) * 0.5)
	# the new triangles
	var out := PackedInt32Array()
	for t in tc:
		var v0: int = idx[t * 3]
		var v1: int = idx[t * 3 + 1]
		var v2: int = idx[t * 3 + 2]
		var m01: int = int(marked.get((mini(v0, v1) << 32) | maxi(v0, v1), -1))
		var m12: int = int(marked.get((mini(v1, v2) << 32) | maxi(v1, v2), -1))
		var m20: int = int(marked.get((mini(v2, v0) << 32) | maxi(v2, v0), -1))
		var n_split: int = int(m01 >= 0) + int(m12 >= 0) + int(m20 >= 0)
		if n_split == 0:
			out.append(v0)
			out.append(v1)
			out.append(v2)
		elif n_split == 3:
			out.append_array(PackedInt32Array([v0, m01, m20, m01, v1, m12, m20, m12, v2, m01, m12, m20]))
		elif n_split == 1:
			var ia: int = v0
			var ib: int = v1
			var ic: int = v2
			var im: int = m01
			if m12 >= 0:
				ia = v1
				ib = v2
				ic = v0
				im = m12
			elif m20 >= 0:
				ia = v2
				ib = v0
				ic = v1
				im = m20
			out.append_array(PackedInt32Array([ia, im, ic, im, ib, ic]))
		else:
			# two split edges: rotate so that the corner between them is `b` and the unsplit edge is c-a
			var ra: int = v0
			var rb: int = v1
			var rc: int = v2
			var mab: int = m01
			var mbc: int = m12
			if m01 < 0:        # splits are e12 and e20: corner at v2
				ra = v1
				rb = v2
				rc = v0
				mab = m12
				mbc = m20
			elif m12 < 0:      # splits are e20 and e01: corner at v0
				ra = v2
				rb = v0
				rc = v1
				mab = m20
				mbc = m01
			out.append_array(PackedInt32Array([mab, rb, mbc]))
			# the quad a, mab, mbc, c is cut along its shorter diagonal
			var d1: float = (verts[ra] - verts[mbc]).length_squared()
			var d2: float = (verts[mab] - verts[rc]).length_squared()
			if d1 <= d2:
				out.append_array(PackedInt32Array([ra, mab, mbc, ra, mbc, rc]))
			else:
				out.append_array(PackedInt32Array([ra, mab, rc, mab, mbc, rc]))
	sf["verts"] = verts
	sf["orig"] = orig
	sf["wn"] = wn
	sf["norm"] = norm
	sf["tan"] = tng
	sf["col"] = col
	sf["uv"] = uv
	sf["uv2"] = uv2
	sf["idx"] = out
	return (out.size() - idx.size()) / 3


## Moves the vertices: the skin under the contact patch is pushed back as a flat plane, the crumple zone behind is compressed along the push (zero at the
## cabin), the sheet is drawn in towards the impact axis and buckles outwards in folds. Returns true when something moved.
func _displace(sf: Dictionary, job: Dictionary) -> bool:
	var verts: PackedVector3Array = sf["verts"]
	var orig: PackedVector3Array = sf["orig"]
	var wn: PackedVector3Array = sf["wn"]
	var n: int = verts.size()
	if wn.size() != n or orig.size() != n:
		return false
	var p: Vector3 = job["p"]
	var d: Vector3 = job["dir"]
	var th: Vector3 = job["th"]
	var tv: Vector3 = job["tv"]
	var down: Vector3 = job["down"]
	var sc: float = job["sc"]
	var isc: float = 1.0 / sc
	var ah: float = job["ah"]
	var av: float = job["av"]
	var u0: float = job["u0"]
	var lz: float = job["lz"]
	var dc: float = job["dc"]
	var lam: float = job["lam"]
	var maxd: float = MAX_DISP * isc
	var q_out: float = 1.0 + float(job["fall"])
	var pull_k: float = 0.025 * minf(1.0, dc / 0.30)
	var moved := PackedByteArray()
	moved.resize(n)
	var any := false
	for i in n:
		var v: Vector3 = verts[i]
		var rel: Vector3 = (v - p) * sc
		var ud: float = rel.dot(d)
		var t: float = (ud - u0) / lz
		if t >= 1.0:
			continue
		var us: float = rel.dot(th)
		var uh: float = rel.dot(tv)
		var x: float = us / ah
		var y: float = uh / av
		var q: float = sqrt(x * x + y * y)
		if q >= q_out:
			continue
		var w: float = 1.0 - smoothstep(1.0, q_out, q)
		if w <= 0.002:
			continue
		var tc: float = maxf(t, 0.0)
		var g: float = 1.0
		if t > 0.0:
			g = 1.0 - (0.6 * tc + 0.4 * smoothstep(0.0, 1.0, tc))   # the push fades to zero at the rigid cabin
		var amp: float = dc * w
		var disp: Vector3 = d * (amp * g)
		var nn: Vector3 = wn[i]
		if nn.length_squared() > 0.25:
			# the metal that has nowhere to go buckles OUT (not on the face that touches the obstacle): progressive axial folds
			var ks: float = 1.0 - absf(nn.dot(d))
			var env: float = sin(PI * clampf(tc, 0.0, 1.0))
			var phase: float = tc * lz / lam * TAU + sin(us * 7.3) * 1.7
			var bulge: float = (0.30 + 0.70 * (0.5 + 0.5 * sin(phase))) * env
			var outk: float = 0.08 * amp * ks * bulge
			if nn.dot(down) > 0.5:
				outk *= 0.25   # the underside does not fold down into the road
			disp += nn * outk
		var lat: Vector3 = rel - d * ud
		disp -= lat * (pull_k * w * g)   # the sheet is drawn in towards the impact axis
		var nz: float = sin(us * 23.0 + uh * 17.0) * cos(ud * 19.0 - us * 11.0)   # a little unevenness (low frequency: no sparkle); the same for every panel
		disp += d * (0.015 * amp * g * nz)
		# sharp creases: sheet metal folds along lines, it does not bend like rubber (triangle wave = hard ridges)
		var cr: float = absf(fposmod(us * 2.9 + uh * 4.7 + sin(ud * 6.0), 2.0) - 1.0) - 0.5
		disp += d * (0.05 * amp * g * cr)
		var nvp: Vector3 = v + disp * isc
		var tot: Vector3 = nvp - orig[i]
		var tl: float = tot.length()
		if tl > maxd:
			nvp = orig[i] + tot * (maxd / tl)
		if not nvp.is_finite():
			continue   # never write NaN / inf into a mesh (it draws as a giant sheet across the screen)
		verts[i] = nvp
		moved[i] = 1
		any = true
	if not any:
		return false
	sf["verts"] = verts
	_recalc_normals(sf, moved)
	return true


## New normals / tangents for the moved vertices and the ones next to them (from the triangles around them; the rest keeps the model's own normals).
func _recalc_normals(sf: Dictionary, moved: PackedByteArray) -> void:
	var verts: PackedVector3Array = sf["verts"]
	var norm: PackedVector3Array = sf["norm"]
	var idx: PackedInt32Array = sf["idx"]
	var n: int = verts.size()
	if norm.size() != n or moved.size() != n:
		return
	var acc := PackedVector3Array()
	acc.resize(n)
	var adj := PackedByteArray()
	adj.resize(n)
	var tcount: int = idx.size() / 3
	for t in tcount:
		var a: int = idx[t * 3]
		var b: int = idx[t * 3 + 1]
		var c: int = idx[t * 3 + 2]
		if moved[a] == 0 and moved[b] == 0 and moved[c] == 0:
			continue
		var fn: Vector3 = (verts[b] - verts[a]).cross(verts[c] - verts[a])   # (area weighted)
		acc[a] += fn
		acc[b] += fn
		acc[c] += fn
		adj[a] = 1
		adj[b] = 1
		adj[c] = 1
	# which way the triangles of this mesh face (the winding convention): the sign that agrees with the model's own normals
	var agree := 0.0
	for i in n:
		if adj[i] == 1 and moved[i] == 0:
			agree += acc[i].dot(norm[i])
	if agree == 0.0:
		for i in n:
			if adj[i] == 1:
				agree += acc[i].dot(norm[i])
	var sgn: float = -1.0 if agree < 0.0 else 1.0
	var tng: PackedFloat32Array = sf["tan"]
	var has_t: bool = tng.size() == n * 4
	for i in n:
		if adj[i] == 0 or acc[i].length_squared() < 1e-14:
			continue
		var nrm: Vector3 = (acc[i] * sgn).normalized()
		norm[i] = nrm
		if has_t:
			var tg := Vector3(tng[i * 4], tng[i * 4 + 1], tng[i * 4 + 2])
			tg = tg - nrm * nrm.dot(tg)
			if tg.length_squared() > 1e-10:
				tg = tg.normalized()
				tng[i * 4] = tg.x
				tng[i * 4 + 1] = tg.y
				tng[i * 4 + 2] = tg.z
	sf["norm"] = norm
	if has_t:
		sf["tan"] = tng


# ───────────── main thread: put the changed arrays back into a mesh ─────────────

func _valid(sf: Dictionary) -> bool:
	if bool(sf["skip"]):
		return true
	var n: int = (sf["verts"] as PackedVector3Array).size()
	var idx: PackedInt32Array = sf["idx"]
	var nn: int = (sf["norm"] as PackedVector3Array).size()
	if nn != 0 and nn != n:
		return false
	var nt: int = (sf["tan"] as PackedFloat32Array).size()
	if nt != 0 and nt != n * 4:
		return false
	var nc: int = (sf["col"] as PackedColorArray).size()
	if nc != 0 and nc != n:
		return false
	var nu: int = (sf["uv"] as PackedVector2Array).size()
	if nu != 0 and nu != n:
		return false
	var nu2: int = (sf["uv2"] as PackedVector2Array).size()
	if nu2 != 0 and nu2 != n:
		return false
	if idx.size() % 3 != 0:
		return false
	if not bool(sf.get("changed", false)):
		return true   # (the indices of a surface nobody touched are the model's own)
	for k in idx:
		if k < 0 or k >= n:
			return false
	return true


func _rebuild(i: int) -> void:
	var it: Dictionary = _items[i]
	var mi: MeshInstance3D = it["mi"] if is_instance_valid(it["mi"]) else null   # a freed mesh (part broke off) must not be assigned to a typed var
	if not is_instance_valid(mi):
		return
	if it["mesh"] != null and mi.mesh != it["mesh"]:
		return
	for sf in it["surfs"]:
		if not _valid(sf):
			push_warning("CarDeform: inconsistent mesh arrays, the original mesh is put back: " + String(mi.name))
			if it["orig_mesh"] != null:
				mi.mesh = it["orig_mesh"]
			it["dead"] = true
			return
	var am := ArrayMesh.new()
	var k := 0
	for sf in it["surfs"]:
		var arrays: Array = (sf["arrays"] as Array).duplicate()
		if not bool(sf["skip"]):
			arrays[Mesh.ARRAY_VERTEX] = sf["verts"]
			if (sf["norm"] as PackedVector3Array).size() > 0:
				arrays[Mesh.ARRAY_NORMAL] = sf["norm"]
			if (sf["tan"] as PackedFloat32Array).size() > 0:
				arrays[Mesh.ARRAY_TANGENT] = sf["tan"]
			if (sf["col"] as PackedColorArray).size() > 0:
				arrays[Mesh.ARRAY_COLOR] = sf["col"]
			if (sf["uv"] as PackedVector2Array).size() > 0:
				arrays[Mesh.ARRAY_TEX_UV] = sf["uv"]
			if (sf["uv2"] as PackedVector2Array).size() > 0:
				arrays[Mesh.ARRAY_TEX_UV2] = sf["uv2"]
			if (sf["idx"] as PackedInt32Array).size() > 0:
				arrays[Mesh.ARRAY_INDEX] = sf["idx"]
		am.add_surface_from_arrays(int(sf["prim"]), arrays)
		if sf["mat"] != null:
			am.surface_set_material(k, sf["mat"])
		sf["changed"] = false
		k += 1
	var old_aabb: AABB = (it["orig_mesh"] as Mesh).get_aabb()
	am.custom_aabb = old_aabb.grow(MAX_DISP / maxf(float(it["sc"]), 0.0001))
	it["mesh"] = am
	mi.mesh = am
