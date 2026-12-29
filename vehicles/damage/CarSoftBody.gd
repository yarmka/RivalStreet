class_name CarSoftBody
extends Node
## Soft body for crashes only. A hidden CAGE of nodes joined by beams sits around the car. A crash moves the cage nodes (plastic: they stay where the
## crash put them), then every body vertex follows the cage (trilinear). The car therefore bends as ONE body: a nose that folds in, a frame that bows like
## a banana after a side hit, a hood that buckles. Nothing is simulated while driving, so it costs nothing until a crash.
## Vertex work runs on worker threads; meshes are swapped on the main thread. Every car gets its own meshes, reset() puts the originals back.
## Units: the cage lives in MODEL space; all depths are written in metres and divided by the model's scale.

const NX := 5
const NY := 4
const NZ := 13
# the SHARP part of a hit: the shape of the thing that was hit is pressed into the metal, with folds
const MAX_STAMPS := 8
const STAMP_DEPTH_FLAT := 0.16     # m: how much further a flat wall / car presses the face (the cage already did the big move)
const STAMP_DEPTH_POLE := 0.36     # m: a pole / tree cuts a deep narrow notch
const STAMP_BAND := 0.75           # m above / below the contact
const CREASE_LEN := 0.95           # m: folds reach this far behind the contact
const CREASE_WAVE := 0.34          # m between two folds
const CREASE_AMP := 0.075          # m: height of a fold at severity 1

# paint damage: scratches, bare metal and the other object's colour, baked per vertex (CUSTOM0) so it travels with broken pieces too
const DMG_SHADER := """
shader_type spatial;
render_mode cull_back;
varying vec4 dm;
varying vec3 lp;
void vertex() { dm = CUSTOM0; lp = VERTEX; VERTEX += NORMAL * 0.0012; }
float h(vec3 p) { return fract(sin(dot(p, vec3(12.9898, 78.233, 37.719))) * 43758.5453); }
float vn(vec3 p) {
	vec3 i = floor(p); vec3 f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(h(i), h(i + vec3(1,0,0)), f.x), mix(h(i + vec3(0,1,0)), h(i + vec3(1,1,0)), f.x), f.y),
		mix(mix(h(i + vec3(0,0,1)), h(i + vec3(1,0,1)), f.x), mix(h(i + vec3(0,1,1)), h(i + vec3(1,1,1)), f.x), f.y), f.z);
}
void fragment() {
	if (dm.a < 0.04) discard;
	float scratch = vn(lp * vec3(34.0, 95.0, 5.0)) * 0.7 + vn(lp * vec3(9.0, 40.0, 3.0)) * 0.3;
	float patch = vn(lp * 8.0) * 0.65 + vn(lp * 27.0) * 0.35;
	bool line = scratch > 1.0 - dm.a * 0.46;
	bool bare = patch > 1.12 - dm.a * 0.55;
	if (!line && !bare) discard;
	float t = vn(lp * 17.0 + 4.0);
	vec3 col = mix(vec3(0.50, 0.51, 0.53), vec3(0.075, 0.072, 0.07), step(0.55, vn(lp * 46.0)));
	float metal = 0.75;
	if (t > 0.56) { col = dm.rgb; metal = 0.15; }   // paint / dust left behind by the other thing
	ALBEDO = col;
	METALLIC = metal;
	ROUGHNESS = mix(0.38, 0.75, h(floor(lp * 60.0)));
}
"""
static var _dmg_shader: Shader = null

# FRACTURE: the skin is cut into uneven cells (by place, so all layers crack alike). Near a hard hit a cell tilts out of the panel
# (open cracks) or tears out completely and falls as a real piece of the car.
const CELL_PLASTIC := 0.38          # model units: size of one broken piece (bumper, grille, lamp...)
const CELL_STEEL := 0.62            # steel only splits, in long pieces
const MIN_PIECE_M2 := 0.006         # smaller than this stays on the car (no confetti)
const MAX_PIECES := 26              # pieces thrown per crash
# ENGINE: front hits tear real chunks off the engine; they are cut from its own triangles
const ENGINE_CELL := 0.3            # m: size of one chunk
const ENGINE_MAX_LOSS := 0.65       # the block itself always stays
const MAX_ENGINE_PIECES := 14       # chunks thrown per crash
# CRUMPLE: uneven sharp facets on top of the folds, so no two places bend alike
const BUCKLE_CELL := 0.38           # m: size of one facet (about two triangles of the skin)
const BUCKLE_AMP := 0.13            # m at severity 1
const NO_FRACTURE := ["seats", "rearseats", "Dashboard", "Interior", "sunvisor", "Engine", "InnerFill", "Box", "plds", "Steering", "Plate"]
const BRITTLE := ["Bumper", "Skirt", "bumpers", "skirt", "grill", "spoiler", "diffuser", "mirror", "light", "lamp"]   # plastic shatters sooner than steel
var on_piece: Callable              # (world triangles, normals, uvs, material)
var _spawned: Dictionary = {}       # cells already thrown

const MAX_NODE := 0.85       # m: the farthest a cage node can ever move
const DV_MIN := 3.0          # m/s of speed lost: below this the body does not move
const DV_FULL := 25.0        # m/s (90 km/h): severity 1.0
const SKIP := ["tire", "Tire", "Rim", "rim", "brake", "Brake", "Wheel", "wheel", "Steering"]   # only what turns on its own stays rigid: the cabin and engine are crushed with the body

var _model: Node3D
var _scale := 1.0            # metres per model unit
var _box := AABB()
var _d := PackedVector3Array()      # cage node offsets (model units)
var _items: Array = []       # {mi, orig, mesh, xf (mesh -> model), surfs (null until read)}
var _prepped := false
var _warm_i := 0
var _task := -1
var _jobs: Array = []
var _dirty := false
var _stamps: Array = []     # {c, n (into the car), sev, r (pole radius, 0 = flat), w (half width), col, seed} in model units
var _dmg_mat: ShaderMaterial = null
var _thrown := 0
var _engine_hits: Array = []     # {c (model space), loss 0..1}
var _thrown_engine := 0


func setup(model: Node3D) -> void:
	_model = model
	_d.resize(NX * NY * NZ)
	_d.fill(Vector3.ZERO)


func _ready() -> void:
	set_process(true)


func _exit_tree() -> void:
	_wait()


func _wait() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_group_task_completion(_task)
		_task = -1


# ───────────── prepare (one mesh per frame, long before the first crash) ─────────────

func _skip(mi: MeshInstance3D) -> bool:
	if bool(mi.get_meta("no_dent", false)):   # the driver, lights added by code
		return true
	var n: Node = mi
	while n != null and n != _model:
		var nm := String(n.name)
		for pre in SKIP:
			if nm.begins_with(pre):
				return true
		n = n.get_parent()
	return false


func _prep() -> void:
	if _prepped or _model == null or not _model.is_inside_tree():
		return
	_prepped = true
	_scale = maxf(_model.global_transform.basis.get_scale().x, 0.0001)
	var inv := _model.global_transform.affine_inverse()
	var first := true
	for node in _model.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null or _skip(mi):
			continue
		var xf: Transform3D = inv * mi.global_transform
		var b: AABB = xf * mi.get_aabb()
		_box = b if first else _box.merge(b)
		first = false
		_items.append({"mi": mi, "orig": mi.mesh, "mesh": null, "xf": xf, "surfs": null})
		if mi.has_meta("glass_pane"):
			_items.back()["pane"] = true
	_box = _box.grow(0.05)


func _read(it: Dictionary) -> void:
	if it["surfs"] != null:
		return
	var src: Mesh = it["orig"]
	var out: Array = []
	for s in src.get_surface_count():
		var arrays := src.surface_get_arrays(s)
		var xf: Transform3D = it["xf"]
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var pos: PackedVector3Array = xf * verts   # model space, once
		var bounds := AABB(pos[0], Vector3.ZERO) if not pos.is_empty() else AABB()
		for p in pos:
			bounds = bounds.expand(p)
		var idx := PackedInt32Array()
		if arrays[Mesh.ARRAY_INDEX] != null:
			idx = arrays[Mesh.ARRAY_INDEX]
		out.append({"arrays": arrays, "mat": src.surface_get_material(s), "pos": pos, "bounds": bounds, "vn": _vertex_normals(verts, idx)})
	it["surfs"] = out


## CarGlass cuts the windows into separate panes (maybe after _prep): they have to bend with their frames
func _collect_panes() -> void:
	var known := {}
	for it in _items:
		if is_instance_valid(it["mi"]):
			known[(it["mi"] as Object).get_instance_id()] = true
	var inv := _model.global_transform.affine_inverse()
	for node in _model.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null or not mi.has_meta("glass_pane") or known.has(mi.get_instance_id()):
			continue
		_items.append({"mi": mi, "orig": mi.mesh, "mesh": null, "xf": inv * mi.global_transform, "surfs": null, "pane": true})


## the crack decals on a pane ride with it
func _move_cracks(it: Dictionary) -> void:
	var xf: Transform3D = it["xf"]
	var back := xf.affine_inverse()
	for c in (it["mi"] as Node).get_children():
		var n := c as Node3D
		if n == null or n.has_meta("glass_pane"):
			continue
		if not n.has_meta("soft_home"):
			n.set_meta("soft_home", n.position)
		var home: Vector3 = n.get_meta("soft_home")
		var at: Vector3 = xf * home
		n.position = back * (at + sample(at))


## current meshes become the source (CarLights / CarDamage may have replaced a mesh after _prep and before the first crash)
func _refresh_sources() -> void:
	for it in _items:
		if not is_instance_valid(it["mi"]):
			continue
		var mi: MeshInstance3D = it["mi"]
		if mi.mesh != it["mesh"] and mi.mesh != it["orig"]:
			it["orig"] = mi.mesh
			it["surfs"] = null


func _process(_delta: float) -> void:
	if _task >= 0:
		if not WorkerThreadPool.is_group_task_completed(_task):
			return
		_wait()
		_commit()
	if _dirty:
		_dirty = false
		_start()
		return
	_prep()
	while _warm_i < _items.size():
		var it: Dictionary = _items[_warm_i]
		_warm_i += 1
		if is_instance_valid(it["mi"]):
			_read(it)
			return
	if _prepped:
		set_process(false)


# ───────────── the cage ─────────────

func _node_pos(i: int, j: int, k: int) -> Vector3:
	return _box.position + _box.size * Vector3(float(i) / (NX - 1), float(j) / (NY - 1), float(k) / (NZ - 1))


## Cage offset at a point given in MODEL space (model units).
func sample(p: Vector3) -> Vector3:
	if not _prepped or _box.size.x <= 0.0:
		return Vector3.ZERO
	var u := (p - _box.position) / _box.size
	var fx := clampf(u.x, 0.0, 1.0) * (NX - 1)
	var fy := clampf(u.y, 0.0, 1.0) * (NY - 1)
	var fz := clampf(u.z, 0.0, 1.0) * (NZ - 1)
	var i := mini(int(fx), NX - 2)
	var j := mini(int(fy), NY - 2)
	var k := mini(int(fz), NZ - 2)
	var out := Vector3.ZERO
	for c in 8:
		var a := c & 1
		var b := (c >> 1) & 1
		var e := (c >> 2) & 1
		var w: float = (fx - i if a == 1 else 1.0 - (fx - i)) * (fy - j if b == 1 else 1.0 - (fy - j)) * (fz - k if e == 1 else 1.0 - (fz - k))
		out += _d[(i + a) + NX * ((j + b) + NY * (k + e))] * w
	return out


## pos_m = contact point in MODEL space, push_m = the way the obstacle pushed the car (MODEL space), dv = speed lost (m/s).
## Returns the severity 0..1.3 of this hit (0 = too soft to bend anything).
func crash(pos_m: Vector3, push_m: Vector3, dv: float, obstacle: Dictionary = {}) -> float:
	_prep()
	if not _prepped or _items.is_empty() or dv <= DV_MIN or push_m.length_squared() < 0.0001:
		return 0.0
	_collect_panes()
	var sev := clampf((dv - DV_MIN) / (DV_FULL - DV_MIN), 0.0, 1.3)
	var push := push_m.normalized()
	var c := _box.get_center()
	var half := _box.size * 0.5
	var cu := clampf((pos_m.x - c.x) / half.x, -1.0, 1.0)   # where across the car the hit was
	var cw := clampf((pos_m.z - c.z) / half.z, -1.0, 1.0)   # ... and along it
	var load := PackedVector3Array()
	load.resize(_d.size())
	var side := absf(push.x) > absf(push.z) and absf(push.x) > absf(push.y)
	var top := absf(push.y) > absf(push.x) and absf(push.y) > absf(push.z)
	var pole := bool(obstacle.get("pole", false))
	if not top:
		_add_stamp(pos_m, push, sev, obstacle)
		_thrown = 0
		_thrown_engine = 0
		if cw > 0.45 and sev > 0.22 and _engine_hits.size() < 8:   # the nose (+Z) took it
			_engine_hits.append({"c": pos_m, "loss": clampf((sev - 0.22) * 0.8, 0.08, 0.45)})
	for k in NZ:
		for j in NY:
			for i in NX:
				var p := _node_pos(i, j, k)
				var u := (p.x - c.x) / half.x
				var v := (p.y - _box.position.y) / _box.size.y
				var w := (p.z - c.z) / half.z
				var d := Vector3.ZERO     # metres
				if top:
					var roof := smoothstep(0.45, 0.85, v) * exp(-pow((w + 0.1) / 0.45, 2.0))
					d.y = -0.28 * sev * roof
				elif side:
					var s := signf(push.x)             # +1 = pushed towards +X (hit on the -X side)
					var near := clampf(0.5 - 0.5 * u * s, 0.0, 1.0)   # 1 on the struck side, 0 on the far side
					var zz := (w - cw) * half.z * _scale   # m from the contact along the car
					var low := 1.0 - 0.6 * smoothstep(0.55, 0.95, v)
					# the dent itself: deep on the struck side
					d.x = s * 0.42 * sev * pow(near, 1.6) * exp(-pow(zz / 0.85, 2.0)) * low
					# the frame bows: the middle goes with the hit, both ends stay behind (the whole car takes the shape of a banana)
					var bow := exp(-pow(zz / 1.5, 2.0)) - 0.42
					d.x += s * 0.26 * pow(sev, 1.3) * bow
					d.y = 0.05 * sev * near * exp(-pow(zz / 0.6, 2.0)) * smoothstep(0.2, 0.5, v)   # the sill / floor kinks upwards
				else:
					var front := push.z < 0.0
					var ww := w if front else -w
					var along := smoothstep(0.30, 1.0, ww)          # the crumple zone: nothing in the cabin
					var x_c := cu * half.x * _scale
					var x_n := u * half.x * _scale
					var full := absf(cu) < 0.3
					var across := 1.0 if full else clampf(1.15 - absf(x_n - x_c) / 1.45, 0.0, 1.0)   # offset crash: one corner takes it
					if pole:
						across = clampf(1.15 - absf(x_n - x_c) / 0.95, 0.18, 1.0)   # a pole folds the car around itself
					var depth := (0.66 if front else 0.52) * sev
					var dir := -1.0 if front else 1.0
					d.z = dir * depth * pow(along, 0.85) * across
					# the length that goes in has to go somewhere: hood / boot lid buckle up, fenders bulge out
					var ridge := maxf(0.0, 1.0 - absf(ww - (0.66 if front else 0.80)) / 0.20)
					d.y = 0.22 * sev * ridge * across * smoothstep(0.40, 0.62, v)
					d.x = u * 0.09 * sev * ridge * across * (1.0 if j % 2 == 1 else -0.35)
					if front and v > 0.6:
						d.y -= 0.05 * sev * smoothstep(0.85, 1.0, ww) * across   # the nose tip dips
					if not full:
						d.x += -signf(cu) * 0.20 * sev * along * absf(cu)   # a corner hit twists the whole end sideways
				load[i + NX * (j + NY * k)] = d / _scale
	# the beams: every node is tied to its neighbours, so a load spreads a little instead of tearing one spot
	for pass_i in 1:
		var sm := load.duplicate()
		for k in NZ:
			for j in NY:
				for i in NX:
					var sum := Vector3.ZERO
					var n := 0
					for o in [[1, 0, 0], [-1, 0, 0], [0, 1, 0], [0, -1, 0], [0, 0, 1], [0, 0, -1]]:
						var a: int = i + o[0]
						var b: int = j + o[1]
						var e: int = k + o[2]
						if a >= 0 and a < NX and b >= 0 and b < NY and e >= 0 and e < NZ:
							sum += load[a + NX * (b + NY * e)]
							n += 1
					var at := i + NX * (j + NY * k)
					sm[at] = load[at].lerp(sum / float(n), 0.22)
		load = sm
	var cap := MAX_NODE / _scale
	for i in _d.size():
		var grow := 1.0 - 0.45 * clampf(_d[i].length() / cap, 0.0, 1.0)   # crushed metal gets stiffer
		_d[i] = (_d[i] + load[i] * grow).limit_length(cap)
	_dirty = true
	set_process(true)
	return sev


## one impression of the obstacle. A second hit at the same place presses the same one deeper.
func _add_stamp(pos_m: Vector3, push: Vector3, sev: float, obstacle: Dictionary) -> void:
	var n := Vector3(push.x, 0.0, push.z).normalized()
	var r := float(obstacle.get("radius", 0.0)) if bool(obstacle.get("pole", false)) else 0.0
	var col: Color = obstacle.get("color", Color(0.55, 0.53, 0.5))
	for st in _stamps:
		if (st["c"] as Vector3).distance_to(pos_m) * _scale < 0.45 and (st["n"] as Vector3).dot(n) > 0.8:
			st["sev"] = minf(1.3, float(st["sev"]) + sev * 0.5)
			st["col"] = col
			return
	if _stamps.size() >= MAX_STAMPS:
		_stamps.pop_front()
	_stamps.append({"c": pos_m, "n": n, "sev": sev, "r": r / _scale, "w": float(obstacle.get("half_w", 0.7)) / _scale, "col": col, "seed": fposmod(float(hash(Vector3i((pos_m / 0.5).round()))), 628.0) * 0.01})


## worker: the sharp shape of one vertex. p = original place (model), returns [offset, paint damage 0..1, colour]
static func _stamp_at(p: Vector3, stamps: Array, unit: float) -> Array:
	var off := Vector3.ZERO
	var paint := 0.0
	var col := Color.BLACK
	for st in stamps:
		var rel: Vector3 = p - (st["c"] as Vector3)
		if rel.length_squared() > (2.2 * unit) * (2.2 * unit):
			continue
		var n: Vector3 = st["n"]
		var sev: float = st["sev"]
		var t := rel.dot(n)                      # depth behind the contact face
		var lat := rel - n * t
		var across := Vector2(lat.x, lat.z).length()
		var band := clampf((STAMP_BAND * unit + 0.3 * unit - absf(lat.y)) / (0.3 * unit), 0.0, 1.0)
		var r: float = st["r"]
		var w := 0.0
		var depth := 0.0
		if r > 0.0:      # pole: a round core with straight walls = a crisp notch
			w = clampf((2.1 * r - across) / (1.45 * r), 0.0, 1.0) * band
			depth = STAMP_DEPTH_POLE * unit * sev * w
		else:            # wall / car: the face is pressed FLAT
			var half: float = st["w"]
			w = clampf((half + 0.22 * unit - across) / (0.22 * unit), 0.0, 1.0) * band
			depth = STAMP_DEPTH_FLAT * unit * sev * w
		if w <= 0.0:
			continue
		if t < depth and t > -0.5 * unit:
			off += n * minf((depth - t) * 0.86, 0.55 * unit)
		var k := clampf(1.0 - t / (CREASE_LEN * unit), 0.0, 1.0) * w * clampf(sev - 0.12, 0.0, 1.0)
		if k > 0.0 and t > -0.3 * unit:
			var side := n.cross(Vector3.UP)
			var u := lat.dot(side) / unit
			var seed_v: float = st["seed"]
			# the layers of a panel (skin, inner trim) must fold TOGETHER or one pokes through the other: the fold never depends on the direction
			# that crosses the layers (nose / tail hit: folds run across the car; side hit: folds stand upright in the door)
			var flank := absf(n.x) > absf(n.z)
			var along := u if flank else t / unit
			var wobble := 0.0 if flank else sin(u * 6.1 + seed_v) * 0.38
			var phase := along / CREASE_WAVE + wobble + sin(lat.y / unit * 9.0 + seed_v * 2.0) * 0.22
			var uneven := 0.4 + absf(_noise(p / (0.5 * unit) + Vector3.ONE * seed_v)) * 1.3   # deep fold here, hardly any there
			var fold := (absf(phase - floorf(phase) - 0.5) * 2.0 - 0.5) * CREASE_AMP * unit * k * uneven   # ridged: sharp crests, not waves
			if flank:
				off += n * absf(fold) * 0.9 + Vector3.UP * fold * 0.3   # upright creases, only ever inwards
			else:
				off += (Vector3.UP * 0.85 + side * sin(u * 4.3 + seed_v) * 0.55) * fold
		var buckle := w * clampf(sev - 0.15, 0.0, 1.0) * clampf(1.0 - maxf(t, 0.0) / (1.1 * unit), 0.0, 1.0)
		if buckle > 0.0 and t > -0.3 * unit:
			# by place only, so the layers of a panel move together
			var q: Vector3 = p / (BUCKLE_CELL * unit) + Vector3.ONE * float(st["seed"])
			var a := _noise(q)
			var b := _noise(q * 1.7 + Vector3(11.3, 5.1, 7.7))
			off += (n * (a * 0.7 + b * 0.3 + 0.35) * BUCKLE_AMP + (Vector3.UP * b + n.cross(Vector3.UP) * a) * BUCKLE_AMP * 0.4) * unit * buckle
		var m := w * clampf(1.0 - (t - depth) / (0.4 * unit), 0.0, 1.0) * clampf(sev * 1.6, 0.0, 1.0)
		if m > paint:
			paint = m
			col = st["col"]
	return [off, paint, col]


static func _vertex_normals(verts: PackedVector3Array, index: PackedInt32Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	out.resize(verts.size())
	var count := index.size() if not index.is_empty() else verts.size()
	var i := 0
	while i + 2 < count:
		var a := index[i] if not index.is_empty() else i
		var b := index[i + 1] if not index.is_empty() else i + 1
		var c := index[i + 2] if not index.is_empty() else i + 2
		var f := (verts[b] - verts[a]).cross(verts[c] - verts[a])
		out[a] += f
		out[b] += f
		out[c] += f
		i += 3
	return out


## the damage overlay goes on top of whatever the mesh already carries (black inner face, scrape marks)
func _put_overlay(mi: MeshInstance3D) -> void:
	if _dmg_mat == null:
		if _dmg_shader == null:
			_dmg_shader = Shader.new()
			_dmg_shader.code = DMG_SHADER
		_dmg_mat = ShaderMaterial.new()
		_dmg_mat.shader = _dmg_shader
		_dmg_mat.resource_name = "PaintDamage"
	var ov: Material = mi.material_overlay
	if ov == null:
		mi.material_overlay = _dmg_mat
		return
	var m: Material = ov
	while m != null:
		if m == _dmg_mat:
			return
		m = m.next_pass
	if ov.resource_name == "InnerBack":
		_dmg_mat.next_pass = ov
		mi.material_overlay = _dmg_mat
	elif ov.resource_name == "ScrapePaint":
		if ov.next_pass != null and ov.next_pass.resource_name == "InnerBack":
			_dmg_mat.next_pass = ov.next_pass
		ov.next_pass = _dmg_mat


func _take_overlay_off(mi: MeshInstance3D) -> void:
	if _dmg_mat == null:
		return
	if mi.material_overlay == _dmg_mat:
		mi.material_overlay = _dmg_mat.next_pass
		return
	var m: Material = mi.material_overlay
	while m != null:
		if m.next_pass == _dmg_mat:
			m.next_pass = _dmg_mat.next_pass
			return
		m = m.next_pass


# ───────────── meshes follow the cage ─────────────

func _start() -> void:
	_refresh_sources()
	_jobs.clear()
	for it in _items:
		if not is_instance_valid(it["mi"]):
			continue
		_read(it)
		var trail := str(_model.get_path_to(it["mi"]))
		var frac: bool = not it.has("pane") and CarDamage._opaque(it["mi"])
		for word in NO_FRACTURE:
			if trail.contains(word):
				frac = false
		var brittle := 1.0
		for word in BRITTLE:
			if trail.to_lower().contains(word.to_lower()):
				brittle = 1.35
		_jobs.append({"item": it, "surfs": it["surfs"], "xf": it["xf"], "out": [], "frac": frac, "brittle": brittle, "debris": [],
			"engine": trail.contains("Engine"), "engine_hits": _engine_hits.duplicate(true)})
	if _jobs.is_empty():
		return
	var cage := _d.duplicate()
	var box := _box
	_task = WorkerThreadPool.add_group_task(_work.bind(_jobs, cage, box, _stamps.duplicate(true), 1.0 / _scale), _jobs.size(), -1, true, "CarSoftBody")


## worker: only touches its own job. New position = old + cage offset; normals go through the inverse of the deformation's gradient.
func _work(index: int, jobs: Array, cage: PackedVector3Array, box: AABB, stamps: Array, unit: float) -> void:
	var job: Dictionary = jobs[index]
	var xf: Transform3D = job["xf"]
	var inv := xf.affine_inverse()
	var cells := Vector3(NX - 1, NY - 1, NZ - 1)
	var result: Array = []
	var changed := false
	for sf in job["surfs"]:
		var arrays: Array = (sf["arrays"] as Array).duplicate()
		var verts: PackedVector3Array = (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).duplicate()
		var has_n: bool = arrays[Mesh.ARRAY_NORMAL] != null
		var norm := PackedVector3Array()
		if has_n:
			norm = (arrays[Mesh.ARRAY_NORMAL] as PackedVector3Array).duplicate()
			has_n = norm.size() == verts.size()
		var idx := PackedInt32Array()
		if arrays[Mesh.ARRAY_INDEX] != null:
			idx = arrays[Mesh.ARRAY_INDEX]
		var paint := PackedByteArray()
		paint.resize(verts.size() * 4)
		var old_verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var moved := false
		var pos: PackedVector3Array = sf["pos"]
		# only the stamps that can reach this surface (most of the car is nowhere near the hit)
		var near: Array = []
		var reach := Vector3.ONE * 2.2 * unit
		for st in stamps:
			if (sf["bounds"] as AABB).intersects(AABB((st["c"] as Vector3) - reach, reach * 2.0)):
				near.append(st)
		var reach_sq := (2.2 * unit) * (2.2 * unit)
		for v in (verts.size() if _cage_touches(cage, box, sf["bounds"]) or not near.is_empty() else 0):
			var p: Vector3 = pos[v]
			var u: Vector3 = (p - box.position) / box.size
			var fx := clampf(u.x, 0.0, 1.0) * cells.x
			var fy := clampf(u.y, 0.0, 1.0) * cells.y
			var fz := clampf(u.z, 0.0, 1.0) * cells.z
			var i := mini(int(fx), NX - 2)
			var j := mini(int(fy), NY - 2)
			var k := mini(int(fz), NZ - 2)
			var tx := fx - i
			var ty := fy - j
			var tz := fz - k
			var at := i + NX * (j + NY * k)
			var x00 := cage[at].lerp(cage[at + 1], tx)
			var x10 := cage[at + NX].lerp(cage[at + NX + 1], tx)
			var x01 := cage[at + NX * NY].lerp(cage[at + NX * NY + 1], tx)
			var x11 := cage[at + NX * NY + NX].lerp(cage[at + NX * NY + NX + 1], tx)
			var d := x00.lerp(x10, ty).lerp(x01.lerp(x11, ty), tz)
			var close := false
			for s0 in near:
				if p.distance_squared_to(s0["c"]) <= reach_sq:
					close = true
					break
			if close:
				var st: Array = _stamp_at(p, near, unit)
				d += st[0]
				var amount: float = st[1]
				if amount > 0.0:
					var c: Color = st[2]
					paint[v * 4] = int(c.r * 255.0)
					paint[v * 4 + 1] = int(c.g * 255.0)
					paint[v * 4 + 2] = int(c.b * 255.0)
					paint[v * 4 + 3] = int(amount * 255.0)
			if d.length_squared() < 1e-9:
				continue
			verts[v] = inv * (p + d)
			moved = true
		if has_n and moved:
			# turn every normal by as much as the faces around it turned: folds stay sharp, smooth areas stay smooth
			var before: PackedVector3Array = sf["vn"]
			var after := _vertex_normals(verts, idx)
			for v in verts.size():
				var a0 := before[v]
				var a1 := after[v]
				if a0.length_squared() < 1e-16 or a1.length_squared() < 1e-16:
					continue
				a0 = a0.normalized()
				a1 = a1.normalized()
				if a0.dot(a1) < 0.99995 and a0.dot(a1) > -0.99:
					norm[v] = (Quaternion(a0, a1) * norm[v]).normalized()
		arrays[Mesh.ARRAY_VERTEX] = verts
		if has_n:
			arrays[Mesh.ARRAY_NORMAL] = norm
		arrays[Mesh.ARRAY_CUSTOM0] = paint
		var cracked := false
		if bool(job["frac"]) and not near.is_empty():
			cracked = _fracture(arrays, pos, xf, near, unit, float(job["brittle"]), result.size(), job["debris"], float((stamps[0] as Dictionary)["seed"]))
		if bool(job["engine"]) and not (job["engine_hits"] as Array).is_empty():
			cracked = _shed_engine(arrays, pos, job["engine_hits"], unit, result.size(), job["debris"])
		changed = changed or moved or cracked
		result.append({"arrays": arrays, "mat": sf["mat"]})
	job["out"] = result if changed else []   # an untouched mesh is not rebuilt


static func _hash(c: Vector3i, salt: float) -> float:
	var v := sin(float(c.x) * 12.9898 + float(c.y) * 78.233 + float(c.z) * 37.719 + salt) * 43758.5453
	return v - floorf(v)


## true when any cage node around this box has moved
static func _cage_touches(cage: PackedVector3Array, box: AABB, b: AABB) -> bool:
	var cells := Vector3(NX - 1, NY - 1, NZ - 1)
	var lo := ((b.position - box.position) / box.size).clamp(Vector3.ZERO, Vector3.ONE) * cells
	var hi := ((b.end - box.position) / box.size).clamp(Vector3.ZERO, Vector3.ONE) * cells
	for k in range(int(lo.z), mini(int(hi.z) + 2, NZ)):
		for j in range(int(lo.y), mini(int(hi.y) + 2, NY)):
			for i in range(int(lo.x), mini(int(hi.x) + 2, NX)):
				if cage[i + NX * (j + NY * k)].length_squared() > 1e-8:
					return true
	return false


## how hard the crash hit this place (0 = untouched)
static func _impact_at(p: Vector3, stamps: Array, unit: float) -> float:
	var best := 0.0
	for st in stamps:
		var rel: Vector3 = p - (st["c"] as Vector3)
		var n: Vector3 = st["n"]
		var t := rel.dot(n)
		var across := (rel - n * t).length()
		var r: float = st["r"]
		var half: float = 2.4 * r if r > 0.0 else float(st["w"]) + 0.2 * unit
		var w := clampf((half - across) / (0.5 * unit), 0.0, 1.0) * clampf(1.0 - t / (0.65 * unit), 0.0, 1.0)
		best = maxf(best, w * float(st["sev"]))
	return best


## worker: cracks and holes. Deterministic: the same crash list always breaks the same cells.
func _fracture(arrays: Array, rest: PackedVector3Array, xf: Transform3D, stamps: Array, unit: float, brittle: float, surface: int, debris: Array, salt: float) -> bool:
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var count := verts.size()
	var idx := PackedInt32Array()
	if arrays[Mesh.ARRAY_INDEX] != null:
		idx = arrays[Mesh.ARRAY_INDEX]
	else:
		idx.resize(count)
		for i in count:
			idx[i] = i
	var groups: Dictionary = {}     # cell -> [mode, strength, triangle starts]
	var keep := PackedInt32Array()
	var plastic := brittle > 1.0
	var size := CELL_PLASTIC if plastic else CELL_STEEL
	var broke := false
	for f in range(0, idx.size() - 2, 3):
		var p: Vector3 = (rest[idx[f]] + rest[idx[f + 1]] + rest[idx[f + 2]]) / 3.0   # rest = model space
		var power := _impact_at(p, stamps, unit) * brittle
		if power < 0.24:
			keep.append_array(idx.slice(f, f + 3))
			continue
		var q := p + Vector3(sin(p.y * 17.0 + p.z * 11.0), sin(p.z * 19.0 + p.x * 13.0), sin(p.x * 15.0 + p.y * 9.0)) * 0.085   # crooked borders
		var cell := Vector3i((q / size).floor())
		if not groups.has(cell):
			var h := _hash(cell, salt)
			var mode := 0
			if plastic and power > 0.46 and h < (power - 0.46) * 0.9:   # plastic breaks off, steel only splits
				mode = 2      # torn out
			elif h < (power - 0.18) * 1.25:
				mode = 1      # cracked loose
			groups[cell] = [mode, minf(power, 1.0), PackedInt32Array()]
		var g: Array = groups[cell]
		if g[0] == 0:
			keep.append_array(idx.slice(f, f + 3))
		else:
			var list: PackedInt32Array = g[2]
			list.append(f)
			g[2] = list
	var added := PackedInt32Array()   # source vertex of every new vertex
	var turns: Array[Basis] = []
	var moved := verts.duplicate()
	var has_n: bool = arrays[Mesh.ARRAY_NORMAL] != null
	var inv := xf.affine_inverse()
	for cell in groups:
		var g: Array = groups[cell]
		var list: PackedInt32Array = g[2]
		if list.is_empty():
			continue
		broke = true
		if g[0] == 2:
			var area := 0.0
			for f in list:
				area += (verts[idx[f + 1]] - verts[idx[f]]).cross(verts[idx[f + 2]] - verts[idx[f]]).length() * 0.5
			var k_m := xf.basis.get_scale().x / unit   # mesh units -> metres
			if area * k_m * k_m < MIN_PIECE_M2:
				g[0] = 1
		if g[0] == 2:
			var tri := PackedVector3Array()
			var nr := PackedVector3Array()
			var uv := PackedVector2Array()
			for f in list:
				for c in 3:
					var v := idx[f + c]
					tri.append(verts[v])
					if has_n:
						nr.append((arrays[Mesh.ARRAY_NORMAL] as PackedVector3Array)[v])
					if arrays[Mesh.ARRAY_TEX_UV] != null:
						uv.append((arrays[Mesh.ARRAY_TEX_UV] as PackedVector2Array)[v])
			debris.append({"key": [cell, surface], "tri": tri, "n": nr, "uv": uv, "surface": surface})
			continue
		# a loose cell: its own copy of the vertices, shrunk a little (open crack all around) and tilted out of line
		var mid := Vector3.ZERO
		for f in list:
			mid += verts[idx[f]] + verts[idx[f + 1]] + verts[idx[f + 2]]
		mid /= float(list.size() * 3)
		var h1 := _hash(cell, salt + 1.7)
		var h2 := _hash(cell, salt + 5.1)
		var axis := Vector3(h1 - 0.5, h2 - 0.5, _hash(cell, salt + 9.3) - 0.5).normalized()
		var turn := Basis(axis, (0.1 + 0.3 * h2 if plastic else 0.03 + 0.08 * h2) * float(g[1]) * (1.0 if h1 > 0.5 else -1.0))
		var into: Vector3 = (stamps[0] as Dictionary)["n"]
		var sink: Vector3 = inv.basis * (into * (h1 * 0.035 * unit))
		var copies: Dictionary = {}
		for f in list:
			for c in 3:
				var v := idx[f + c]
				if not copies.has(v):
					copies[v] = count + added.size()
					added.append(v)
					moved.append(mid + turn * ((verts[v] - mid) * (0.92 if plastic else 0.975)) + sink)
					turns.append(turn)
				keep.append(copies[v])
	# every other attribute follows its source vertex
	for a in arrays.size():
		if a == Mesh.ARRAY_INDEX or a == Mesh.ARRAY_VERTEX or arrays[a] == null:
			continue
		var data = arrays[a]
		var stride: int = data.size() / count
		if stride < 1:
			continue
		var out = data.duplicate()
		for v in added:
			out.append_array(data.slice(v * stride, (v + 1) * stride))
		arrays[a] = out
	if has_n:   # the tilted flakes catch the light differently: that is what makes the break visible
		var bent: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		for i in added.size():
			bent[count + i] = turns[i] * bent[count + i]
		arrays[Mesh.ARRAY_NORMAL] = bent
	if keep.is_empty():
		keep = PackedInt32Array([0, 0, 0])
	arrays[Mesh.ARRAY_VERTEX] = moved
	arrays[Mesh.ARRAY_INDEX] = keep
	return broke


## worker: the chunks of the engine nearest to each hit come off (the same crash list always takes the same chunks)
func _shed_engine(arrays: Array, rest: PackedVector3Array, hits: Array, unit: float, surface: int, debris: Array) -> bool:
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var idx := PackedInt32Array()
	if arrays[Mesh.ARRAY_INDEX] != null:
		idx = arrays[Mesh.ARRAY_INDEX]
	else:
		for i in verts.size():
			idx.append(i)
	var cells: Dictionary = {}      # cell -> triangle starts
	for f in range(0, idx.size() - 2, 3):
		var p: Vector3 = (rest[idx[f]] + rest[idx[f + 1]] + rest[idx[f + 2]]) / 3.0
		var cell := Vector3i((p / (ENGINE_CELL * unit)).floor())
		var list: PackedInt32Array = cells.get(cell, PackedInt32Array())
		list.append(f)
		cells[cell] = list
	var gone: Dictionary = {}
	var limit := int(cells.size() * ENGINE_MAX_LOSS)
	for hit in hits:
		var order: Array = []
		for cell in cells:
			if not gone.has(cell):
				var mid := (Vector3(cell) + Vector3.ONE * 0.5) * ENGINE_CELL * unit
				order.append([mid.distance_to(hit["c"]) + _hash(cell, 3.7) * 0.8 * unit, cell])
		order.sort_custom(func(a, b): return a[0] < b[0])
		var take := mini(int(ceil(cells.size() * float(hit["loss"]))), limit - gone.size())
		for i in clampi(take, 0, order.size()):
			gone[order[i][1]] = true
	if gone.is_empty():
		return false
	var keep := PackedInt32Array()
	for cell in cells:
		var list: PackedInt32Array = cells[cell]
		if not gone.has(cell):
			for f in list:
				keep.append_array(idx.slice(f, f + 3))
			continue
		var tri := PackedVector3Array()
		var nr := PackedVector3Array()
		var uv := PackedVector2Array()
		for f in list:
			for c in 3:
				var v := idx[f + c]
				tri.append(verts[v])
				if arrays[Mesh.ARRAY_NORMAL] != null:
					nr.append((arrays[Mesh.ARRAY_NORMAL] as PackedVector3Array)[v])
				if arrays[Mesh.ARRAY_TEX_UV] != null:
					uv.append((arrays[Mesh.ARRAY_TEX_UV] as PackedVector2Array)[v])
		debris.append({"key": [cell, surface], "tri": tri, "n": nr, "uv": uv, "surface": surface})
	if keep.is_empty():
		keep = PackedInt32Array([0, 0, 0])
	arrays[Mesh.ARRAY_INDEX] = keep
	return true


## worker: uneven value noise, -1..1. Linear on purpose: flat facets with sharp edges, like bent sheet metal.
static func _noise(q: Vector3) -> float:
	var i := Vector3i(q.floor())
	var f := q - q.floor()
	var a := lerpf(_hash(i, 2.1), _hash(i + Vector3i(1, 0, 0), 2.1), f.x)
	var b := lerpf(_hash(i + Vector3i(0, 1, 0), 2.1), _hash(i + Vector3i(1, 1, 0), 2.1), f.x)
	var c := lerpf(_hash(i + Vector3i(0, 0, 1), 2.1), _hash(i + Vector3i(1, 0, 1), 2.1), f.x)
	var d := lerpf(_hash(i + Vector3i(0, 1, 1), 2.1), _hash(i + Vector3i(1, 1, 1), 2.1), f.x)
	return lerpf(lerpf(a, b, f.y), lerpf(c, d, f.y), f.z) * 2.0 - 1.0


## main thread: the torn cells fall off (once each)
func _throw_debris(mi: MeshInstance3D, job: Dictionary) -> void:
	if not on_piece.is_valid() or not mi.is_visible_in_tree():
		return
	var xf := mi.global_transform
	var nb := xf.basis.orthonormalized()
	for d in job["debris"]:
		var key: Array = [mi.get_instance_id(), d["key"]]
		if _spawned.has(key):
			continue
		_spawned[key] = true
		var engine := bool(job["engine"])
		if (d["tri"] as PackedVector3Array).size() < 6 or (_thrown_engine >= MAX_ENGINE_PIECES if engine else _thrown >= MAX_PIECES):
			continue
		if engine:
			_thrown_engine += 1
		else:
			_thrown += 1
		var tri := PackedVector3Array()
		for v in d["tri"]:
			tri.append(xf * v)
		var nr := PackedVector3Array()
		for n in d["n"]:
			nr.append((nb * n).normalized())
		on_piece.call(tri, nr, d["uv"], mi.get_active_material(int(d["surface"])))


func _commit() -> void:
	for job in _jobs:
		var it: Dictionary = job["item"]
		if not is_instance_valid(it["mi"]) or (job["out"] as Array).is_empty():
			continue
		var mi: MeshInstance3D = it["mi"]
		var am := ArrayMesh.new()
		var k := 0
		for sf in job["out"]:
			am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, sf["arrays"], [], {}, Mesh.ARRAY_CUSTOM_RGBA8_UNORM << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
			if sf["mat"] != null:
				am.surface_set_material(k, sf["mat"])
			k += 1
		am.custom_aabb = (it["orig"] as Mesh).get_aabb().grow(MAX_NODE / _scale)
		var overrides: Array = []
		for s in mi.mesh.get_surface_count():
			overrides.append(mi.get_surface_override_material(s))
		it["mesh"] = am
		mi.mesh = am
		for s in mini(overrides.size(), am.get_surface_count()):
			if overrides[s] != null:
				mi.set_surface_override_material(s, overrides[s])
		_throw_debris(mi, job)
		if it.has("pane"):
			_move_cracks(it)
		elif CarDamage._opaque(mi):
			_put_overlay(mi)
	_jobs.clear()


## true while the last crash is still being worked into the meshes
func busy() -> bool:
	return _dirty or _task >= 0


## repair(): the original body back
func reset() -> void:
	_wait()
	_dirty = false
	_jobs.clear()
	_d.fill(Vector3.ZERO)
	_stamps.clear()
	_spawned.clear()
	_thrown = 0
	_engine_hits.clear()
	_thrown_engine = 0
	for it in _items:
		if not is_instance_valid(it["mi"]) or it["mesh"] == null:
			continue
		var mi: MeshInstance3D = it["mi"]
		_take_overlay_off(mi)
		if mi.mesh == it["mesh"]:
			var overrides: Array = []
			for s in mi.mesh.get_surface_count():
				overrides.append(mi.get_surface_override_material(s))
			mi.mesh = it["orig"]
			for s in mini(overrides.size(), mi.mesh.get_surface_count()):
				mi.set_surface_override_material(s, overrides[s])
		it["mesh"] = null
