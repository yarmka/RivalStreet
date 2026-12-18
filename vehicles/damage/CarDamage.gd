class_name CarDamage
extends Node
## Breakable visible car parts (bumper / rear step / hood / trunk / mirrors / doors / spoiler). One child node on the car. ALL four player cars (CFG).
## The Nissan parts are real nodes of the glb ("Part_*", made by the offline split of nissan_4x4.glb). The other cars use the nodes their glb already
## has (doors, Supra hood + trunk, spoilers) and CarDamage.prepare() cuts the rest out of their meshes at load time (BMW bumpers + hood,
## Challenger front / rear fascia + mirrors) so no new asset is needed. If a car has no part at all, this node removes itself.
## Hits: a bullet adds a SHOCK LOAD to the nearest anchor of the part it touched. The load fades (DECAY) so one bullet or a slow trickle
## does nothing, a burst adds up and breaks the anchor. A small share of every hit stays for good (fatigue). Crashes and blasts add load too.
## A part with 2 anchors (bumper, step) loses ONE side first: it hangs from the other side, and falls only when that one breaks too.
## The hood pops up on its hinge when the latch breaks and flies off when the hinge breaks. A mirror droops, then falls. The door has one anchor.
## Broken parts become cheap RigidBody3D debris (no collision with the car, the player or bullets).
## PASSENGER DOOR: the Nissan and Challenger glb have only a Driver_Door node (the passenger side is part of the body meshes). prepare() cuts a
## "Passenger_Door" out of them with the "mirror" carve: the body is symmetric and the driver side already has a hole where its door is, so
## every body triangle inside the MIRRORED door box that has NO twin on the driver side belongs to the door (the frame triangles have a twin and stay).
## The BMW (Passenger_Door) and the Supra (DoorRF) have the node in their glb already. The doors never swing (Car.gd only moves the driver's): they break off.

# ───────────── TUNE HERE ─────────────
const FORCE := {"pistol": 55.0, "uzi": 40.0, "m4": 70.0, "akm": 85.0, "sniper": 210.0, "shotgun": 45.0, "rpg": 900.0}   # load per bullet
const FORCE_DEFAULT := 60.0
const DECAY := 0.55            # 1/s: how fast the shock load fades (a lone bullet is forgotten in ~2 s)
const KIND_STRENGTH := {"hood": 1.6, "bar": 2.0}   # per part kind: hood latch and bumpers are weaker so they open / hang in an ordinary crash (the rest keep STRENGTH)
const STRENGTH := 4.0          # every part holds this many times more load before it breaks (was 2.2: doors / hood / mirrors came off in ordinary crashes)
const WEAR_SHARE := 0.03       # share of every hit that stays for good (was 0.06: small bumps slowly weakened every part)
const REACH := 0.22            # model units around a part's box that still count as touching it
const CRASH_FREE_DV := 1.5     # m/s of speed lost in ONE physics step that is still harmless
const CRASH_GAIN := 60.0       # load per m/s above that
const CRASH_MIN_DV := 2.5      # m/s of SIDEWAYS / FORWARD speed lost in ONE physics step before it counts as a crash at all (bumps, kerbs, the ground
                               # edge of a bumper shape at 100+ km/h gave big contact impulses and broke the car apart for no reason)
const BLAST_R := 9.0           # m: a rocket blast loads every part closer than this
const BLAST_FORCE := 1400.0
const MAX_DEBRIS := 14

# ───────────── EXPLOSION (car health) ─────────────
## The car has HP. Bullets, crashes and blasts take it away. At BURN_HP the car catches fire (flames + smoke, HP keeps falling by itself), at 0 it EXPLODES
## like an RPG hit (ExplosionFx: kills the driver / people close by, throws the car, breaks the parts, the blast is sent to the other players) and
## stays as a charred wreck that cannot be driven until it is called again from the phone (CarSystem repairs it then).
const CAR_HP := 600.0
const MATV_HP := 6000.0   # the M-ATV (heavier)
const HOOD_MAX_OPEN := 1.75      # rad (100 deg): how far a hood with a broken latch swings open before it hits its stop
const HOOD_BREAK_SPEED := 18.0   # m/s (80 km/h): a hood whose latch is broken (open) tears off at this speed
const BURN_HP := 30.0            # at or below this HP the car is on fire
const BURN_DRAIN := 3.0          # HP per second while it burns (30 HP = about 10 s to the explosion)
const HP_PER_FORCE := 0.04       # HP lost per point of bullet FORCE (m4 70 = 2.8 HP, akm 3.4, sniper 8.4, pistol 2.2): about 90 M4 bullets
const HP_BULLET := 5.0           # HP lost per bullet anywhere on the car
const HP_BULLET_FRONT := 8.0     # ... per bullet on the engine / hood / front part
const FRONT_FROM := 0.6          # the front zone starts at this share of the body length (0 = rear, 1 = nose)
const HP_PER_MS := 2.5           # crash: HP lost per m/s of speed lost in the hit (10 m/s = 25 HP, 30 m/s = 75 HP)
const HP_PER_CRASH := 0.02       # HP lost per point of crash load (a 10 m/s wall hit = about 9 HP)
const BLAST_HP := 475.0          # x k (0.2..1 by distance) of a close RPG: k > 0.67 destroys the car at once, further away it only sets it on fire
const FIRE_BIG_S := 45.0         # seconds the wreck burns with big flames
const FIRE_SMOKE_S := 150.0      # seconds the wreck smokes (then the fire node is removed)
const ExplosionFxS = preload("res://weapons/ExplosionFx.gd")

## Cars whose bumpers (every part named "*Bumper*") can NEVER break: bullets, crashes and blasts still load them, but their anchors never give way.
## Remove a car id from this list to make its bumpers breakable again. (The Nissan keeps its breakable bumper / step.)
## The Audi RS6 has no bumper part (its bumper covers are welded into ONE body piece with the fenders and sills, a cut would leave a jagged edge), so it is listed too: if a bumper part is added later it stays attached like the others.
const UNBREAKABLE_BUMPER_CARS: Array[String] = ["audi"]
const GROUND_CLEAR := 0.05   # m (model space): the lowest a hanging part may sag
const DEBRIS_MAX_SPEED := 16.0   # m/s cap for a broken part (no more rockets)
const DEBRIS_MAX_SPIN := 9.0     # rad/s cap
const DEBRIS_LIFE := 40.0      # seconds a broken part stays on the ground

## kind: "bar" (2 anchors: +X end / -X end), "hood" (latch + hinge; "flip": true = a trunk lid, hinged at the FRONT), "single" (1 anchor, droops with the stress), "door" (1 anchor, no pose: Car.gd moves the driver door)
## "hole": true = once this part is gone its place is an opening that bullets fly through (real doors only, not spoilers)
## anchors: n = place inside the part's box (0..1 on MODEL x / y / z: x sideways, y up, z forward), limit = load that breaks it, after = anchor index that must be dead first
## find: node name pattern (default key + "*").  shape: true = own collision shape on the chassis (Car._add_part_shapes).  extra: loose nodes that go with the part.
## carve: [{src: mesh name pattern, by: "all" (move the whole mesh) | "tri" (triangles whose centre is in the box) | "comp" (connected pieces whose centre is in the box),
##          optional min_nx (by "tri"): only triangles with |normal.x| >= min_nx (sideways facing) are taken,
##          "mirror" (+ mirror_of: node name of the door on the other side): the triangles of the MIRRORED door box that have no twin on that side (see PASSENGER DOOR above),
##          min / max: box in BODY units (x -1..1 across the width, y 0..1 up, z 0..1 rear to front), max_size: biggest piece (same units),
##          optional tri_min / tri_max (by "comp" only): the pieces are chosen by their centre as usual, but only their triangles whose centre is inside this box are taken
##          (the Audi's front + rear door skin is ONE piece: tri_min z cuts the front door out of it)}]  (see prepare())
const Cars := preload("res://vehicles/cars/CarRegistry.gd")
const MeshBank = preload("res://boot/MeshBank.gd")   # نتيجة القص تنقرأ مخبوزة بدل ما تنحسب كل تشغيل
const CFG := {
	"matv": Cars.MATV.DAMAGE,
	"landcruiser": Cars.LANDCRUISER.DAMAGE,
	"nissan": Cars.NISSAN.DAMAGE,
	"supra": Cars.SUPRA.DAMAGE,
	"bmw": Cars.BMW.DAMAGE,
	"challenger": Cars.CHALLENGER.DAMAGE,
	"audi": Cars.AUDI.DAMAGE,
	"m5": Cars.M5.DAMAGE,
}

# ───────────── per-car config helpers (Car.gd uses these) ─────────────

static func pattern_of(key: String, c: Dictionary) -> String:
	return String(c.get("find", key + "*"))


## parts that get their OWN collision shape on the chassis (Car._add_part_shapes)
static func shape_keys(id: String) -> Array[String]:
	var out: Array[String] = []
	if not CFG.has(id):
		return out
	for k in CFG[id]:
		if bool((CFG[id][k] as Dictionary).get("shape", false)):
			out.append(String(k))
	return out


## the node pattern of the hood that has its own shape ("" = this car has none)
static func hood_pattern(id: String) -> String:
	if not CFG.has(id):
		return ""
	for k in CFG[id]:
		var c: Dictionary = CFG[id][k]
		if String(c["kind"]) == "hood" and bool(c.get("shape", false)):
			return pattern_of(String(k), c)
	return ""


## true when a node of the model is one of the parts with an own shape: Car._body_bounds leaves it out of the big body box
static func skips_body(id: String, node_name: String) -> bool:
	if not CFG.has(id):
		return false
	for k in CFG[id]:
		var c: Dictionary = CFG[id][k]
		if bool(c.get("shape", false)) and node_name.match(pattern_of(String(k), c)):
			return true
	return false


# ───────────── prepare: cut parts out of the glb meshes (BMW / Challenger) ─────────────

## Called by Car.gd BEFORE the collision is built. For every CFG part that has "carve" rules a new Node3D "<key>" is made under the model and the
## triangles named by the rules are moved into it (the same materials, so colour / glass tint / stickers still work). The original mesh keeps the rest.
## The glb resources are shared by all cars of that model, so a NEW ArrayMesh is assigned to the node: the glb itself is never changed.
static func prepare(model_node: Node3D, id: String) -> void:
	if model_node == null or not CFG.has(id):
		return
	var cfg: Dictionary = CFG[id]
	var todo: Array[String] = []
	for k in cfg:
		if (cfg[k] as Dictionary).has("carve"):
			todo.append(String(k))
	if todo.is_empty():
		return
	var nb := _model_bounds(model_node)
	if nb.size.x < 0.1 or nb.size.y < 0.1 or nb.size.z < 0.1:
		return
	for k in todo:
		_carve_part(model_node, k, cfg[k]["carve"], nb)


static func _is_wheel_name(nm: String) -> bool:
	return nm.begins_with("tire") or nm.begins_with("Tire") or nm.begins_with("Rim") or nm.begins_with("brake") or nm.begins_with("Brake") \
		or nm.begins_with("Wheel") or nm.begins_with("Caliper")


## a mesh of a wheel, or already inside a carved Part_*: not a source for carving and not part of the body bounds
static func _skip_node(n0: Node, root: Node) -> bool:
	var n: Node = n0
	while n != null and n != root:
		var nm := String(n.name)
		if _is_wheel_name(nm) or nm.begins_with("Part_"):
			return true
		n = n.get_parent()
	return false


static func _model_bounds(model_node: Node3D) -> AABB:
	var inv := model_node.global_transform.affine_inverse()
	var out := AABB()
	var first := true
	for n in model_node.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null or _skip_node(mi, model_node):
			continue
		var b: AABB = (inv * mi.global_transform) * mi.get_aabb()
		out = b if first else out.merge(b)
		first = false
	return out


## body units: x -1..1 across the width, y 0..1 from the lowest to the highest point, z 0..1 from the rear to the front
static func _norm(p: Vector3, nb: AABB) -> Vector3:
	return Vector3((p.x - (nb.position.x + nb.size.x * 0.5)) / (nb.size.x * 0.5), (p.y - nb.position.y) / nb.size.y, (p.z - nb.position.z) / nb.size.z)


static func _in_box(v: Vector3, lo: Vector3, hi: Vector3) -> bool:
	return v.x >= lo.x and v.y >= lo.y and v.z >= lo.z and v.x <= hi.x and v.y <= hi.y and v.z <= hi.z


static func _carve_part(model_node: Node3D, pname: String, rules: Array, nb: AABB) -> void:
	var part := Node3D.new()
	part.name = pname
	model_node.add_child(part)
	var inv := model_node.global_transform.affine_inverse()
	var any := false
	for r0 in rules:
		var r: Dictionary = r0
		if String(r.get("by", "tri")) == "mirror":
			# the door on the other side of the car: its box in MODEL space and the car's middle plane (x) the box is mirrored about
			var dn := model_node.find_child(String(r["mirror_of"]), true, false) as Node3D
			if dn == null:
				push_warning("CarDamage: mirror door not found for " + pname)
				continue
			var db := _model_bounds_of(dn, model_node)
			if db.size.x < 0.05 or db.size.y < 0.05 or db.size.z < 0.05:
				continue
			r = r.duplicate()
			r["_box"] = db
			r["_xc"] = nb.position.x + nb.size.x * 0.5
		var found: Array = model_node.find_children(String(r["src"]), "MeshInstance3D", true, false)
		for n in found:
			var mi := n as MeshInstance3D
			if mi == null or mi.mesh == null or _skip_node(mi, model_node):
				continue
			if String(r.get("by", "tri")) == "all":
				mi.reparent(part, true)   # the whole mesh belongs to the part: no copy
				any = true
			elif _split_mesh(mi, part, inv, nb, r):
				any = true
	if not any:
		model_node.remove_child(part)
		part.free()
		push_warning("CarDamage: nothing to carve for " + pname)


## the box (MODEL space) of the meshes of one node (a door), without the Part_* children (the mirror that sits inside the Nissan's driver door)
static func _model_bounds_of(node: Node3D, model_node: Node3D) -> AABB:
	var inv := model_node.global_transform.affine_inverse()
	var out := AABB()
	var first := true
	var list: Array = node.find_children("*", "MeshInstance3D", true, false)
	if node is MeshInstance3D:
		list.append(node)   # the Challenger's door is ONE MeshInstance3D with 4 surfaces (no child nodes)
	for n in list:
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null or _skip_node(mi, model_node):
			continue
		var b: AABB = (inv * mi.global_transform) * mi.get_aabb()
		out = b if first else out.merge(b)
		first = false
	return out


const MIRROR_CELL := 0.004   # m: two centres closer than about this are "the same triangle" on the two sides of the car


static func _qkey(v: Vector3) -> Vector3i:
	return Vector3i(roundi(v.x / MIRROR_CELL), roundi(v.y / MIRROR_CELL), roundi(v.z / MIRROR_CELL))


## true when a centre of the set is in the cell of v or in one of the 26 cells around it (rounding on a cell border must not lose a twin)
static func _has_twin(cells: Dictionary, v: Vector3) -> bool:
	var k := _qkey(v)
	for dx in range(-1, 2):
		for dy in range(-1, 2):
			for dz in range(-1, 2):
				if cells.has(Vector3i(k.x + dx, k.y + dy, k.z + dz)):
					return true
	return false


static func _uf_find(parent: PackedInt32Array, a: int) -> int:
	var r := a
	while parent[r] != r:
		r = parent[r]
	var c := a
	while parent[c] != r:
		var nx := parent[c]
		parent[c] = r
		c = nx
	return r


static func _uf_union(parent: PackedInt32Array, a: int, b: int) -> void:
	var ra := _uf_find(parent, a)
	var rb := _uf_find(parent, b)
	if ra != rb:
		parent[ra] = rb


## A new surface made from the OLD vertex arrays + a shorter index list still carries EVERY vertex of the source mesh, and Godot takes the surface's AABB
## from ALL its vertices, not only the indexed ones. So a carved hood / door / tailgate had the box of the WHOLE body: the hood hinge sat at the
## rear of the car (the hood stood up on the roof), the door hinge at the nose (the door swung far away from the car), the debris box / collision
## hull were car sized. This keeps only the vertices the index list really uses (every per-vertex array is cut to them) and renumbers the indices.
@warning_ignore("integer_division")
static func _compact(arrays: Array, idx: PackedInt32Array) -> Array:
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var n := verts.size()
	var remap := PackedInt32Array()
	remap.resize(n)
	remap.fill(-1)
	var used := PackedInt32Array()
	var new_idx := PackedInt32Array()
	new_idx.resize(idx.size())
	for i in idx.size():
		var v := idx[i]
		var r := remap[v]
		if r < 0:
			r = used.size()
			remap[v] = r
			used.append(v)
		new_idx[i] = r
	var out: Array = []
	out.resize(Mesh.ARRAY_MAX)
	for a in Mesh.ARRAY_MAX:
		if a == Mesh.ARRAY_INDEX:
			out[a] = new_idx
			continue
		var src: Variant = arrays[a]
		if src == null:
			continue
		var sz: int = src.size()
		if sz == 0 or n == 0 or sz % n != 0:
			continue
		var stride := sz / n   # 1 for positions / normals / uv, 4 for tangents / bones / weights, ...
		var dst: Variant = src.duplicate()
		dst.resize(used.size() * stride)
		for k in used.size():
			var si: int = used[k] * stride
			var di: int = k * stride
			for q in stride:
				dst[di + q] = src[si + q]
		out[a] = dst
	return out


## Moves the chosen triangles of mi into a new MeshInstance3D under part. false = nothing was chosen (mi is left as it was).
@warning_ignore("integer_division")
static func _split_mesh(mi: MeshInstance3D, part: Node3D, inv: Transform3D, nb: AABB, r: Dictionary) -> bool:
	var src := mi.mesh as ArrayMesh   # imported glb meshes are ArrayMesh (surface_get_primitive_type lives there)
	if src == null:
		return false
	var n_surf := src.get_surface_count()
	for s in n_surf:
		if src.surface_get_primitive_type(s) != Mesh.PRIMITIVE_TRIANGLES:
			return false
	var xf: Transform3D = inv * mi.global_transform   # mesh space -> model space
	# المخبوز: نفس الميش + نفس التحويل + نفس القاعدة = نفس النتيجة، فنقرأها جاهزة ونتخطى surface_get_arrays والحساب كله.
	var bkey: String = MeshBank.hash_of(String(mi.name) + "|" + MeshBank.mesh_sig(src) + "|" + MeshBank.xf_str(xf) + "|" + MeshBank.aabb_str(nb) + "|" + MeshBank.rule_str(r))
	var hit: Variant = MeshBank.fetch("car_split", bkey)
	if hit != null:
		var h: Dictionary = hit
		if not bool(h.get("took", false)):
			return false
		return _assemble_split(mi, part, xf, src, h["take"], h["keep"])
	var by := String(r.get("by", "tri"))
	var lo: Vector3 = r.get("min", Vector3(-9, -9, -9))
	var hi: Vector3 = r.get("max", Vector3(9, 9, 9))
	var max_sz: Vector3 = r.get("max_size", Vector3(99, 99, 99))
	var all_arrays: Array = []
	var take_idx: Array = []
	var keep_idx: Array = []
	var took := 0
	for s in n_surf:
		var arrays: Array = src.surface_get_arrays(s)
		all_arrays.append(arrays)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var idx := PackedInt32Array()
		var raw: Variant = arrays[Mesh.ARRAY_INDEX]
		if raw != null and (raw as PackedInt32Array).size() > 0:
			idx = raw as PackedInt32Array
		else:
			idx.resize(verts.size())
			for i in verts.size():
				idx[i] = i
		var tri_n := idx.size() / 3
		var sel := PackedByteArray()
		sel.resize(tri_n)
		if by == "comp":
			# connected pieces: vertices at the same place are one vertex (hard edges split them in the mesh), then union-find over the triangles
			var weld := PackedInt32Array()
			weld.resize(verts.size())
			var keys := {}
			for i in verts.size():
				var m := xf * verts[i]
				var kk := Vector3i(roundi(m.x * 2000.0), roundi(m.y * 2000.0), roundi(m.z * 2000.0))
				if keys.has(kk):
					weld[i] = int(keys[kk])
				else:
					var wid := keys.size()
					keys[kk] = wid
					weld[i] = wid
			var parent := PackedInt32Array()
			parent.resize(keys.size())
			for i in parent.size():
				parent[i] = i
			for t in tri_n:
				_uf_union(parent, weld[idx[t * 3]], weld[idx[t * 3 + 1]])
				_uf_union(parent, weld[idx[t * 3 + 1]], weld[idx[t * 3 + 2]])
			var troot := PackedInt32Array()
			troot.resize(tri_n)
			var cmin := {}
			var cmax := {}
			for t in tri_n:
				var rt := _uf_find(parent, weld[idx[t * 3]])
				troot[t] = rt
				for q in 3:
					var m2 := xf * verts[idx[t * 3 + q]]
					if cmin.has(rt):
						cmin[rt] = (cmin[rt] as Vector3).min(m2)
						cmax[rt] = (cmax[rt] as Vector3).max(m2)
					else:
						cmin[rt] = m2
						cmax[rt] = m2
			var pick := {}
			for rt in cmin:
				var a := _norm(cmin[rt], nb)
				var b := _norm(cmax[rt], nb)
				var sz := (b - a).abs()
				pick[rt] = _in_box((a + b) * 0.5, lo, hi) and sz.x <= max_sz.x and sz.y <= max_sz.y and sz.z <= max_sz.z
			var tlo: Vector3 = r.get("tri_min", Vector3(-9, -9, -9))
			var thi: Vector3 = r.get("tri_max", Vector3(9, 9, 9))
			var tri_box := r.has("tri_min") or r.has("tri_max")
			for t in tri_n:
				if bool(pick[troot[t]]):
					if tri_box:   # only the triangles of a picked piece whose centre is inside this box (a piece that holds two parts)
						var tc := (verts[idx[t * 3]] + verts[idx[t * 3 + 1]] + verts[idx[t * 3 + 2]]) / 3.0
						if not _in_box(_norm(xf * tc, nb), tlo, thi):
							continue
					sel[t] = 1
		elif by == "mirror":
			# the body is symmetric. The driver's side keeps only the frame around its door (the door itself is the Driver_Door node), so:
			# a triangle inside the mirrored door box whose mirror image is NOT one of the driver side's triangles is part of the door
			var dbox: AABB = r["_box"]
			var xc: float = r["_xc"]
			var mbox := AABB(Vector3(2.0 * xc - dbox.end.x, dbox.position.y, dbox.position.z), dbox.size)
			var cents := PackedVector3Array()
			cents.resize(tri_n)
			var twins := {}
			for t in tri_n:
				var cm := xf * ((verts[idx[t * 3]] + verts[idx[t * 3 + 1]] + verts[idx[t * 3 + 2]]) / 3.0)
				cents[t] = cm
				if dbox.has_point(cm):
					twins[_qkey(cm)] = true
			for t in tri_n:
				if mbox.has_point(cents[t]) and cents[t].z <= float(r.get("max_z", 1e9)) and not _has_twin(twins, Vector3(2.0 * xc - cents[t].x, cents[t].y, cents[t].z)):
					sel[t] = 1
		else:   # "tri": the centre of each triangle decides
			var mnx: float = float(r.get("min_nx", 0.0))   # > 0: only triangles that face sideways (|normal.x| >= this): the side window, not the windscreen
			for t in tri_n:
				var c := (verts[idx[t * 3]] + verts[idx[t * 3 + 1]] + verts[idx[t * 3 + 2]]) / 3.0
				if _in_box(_norm(xf * c, nb), lo, hi):
					if mnx > 0.0:
						var nrm := (xf.basis * (verts[idx[t * 3 + 1]] - verts[idx[t * 3]])).cross(xf.basis * (verts[idx[t * 3 + 2]] - verts[idx[t * 3]])).normalized()
						if absf(nrm.x) < mnx:
							continue
					sel[t] = 1
		var tk := PackedInt32Array()
		var kp := PackedInt32Array()
		for t in tri_n:
			if sel[t] == 1:
				tk.append(idx[t * 3])
				tk.append(idx[t * 3 + 1])
				tk.append(idx[t * 3 + 2])
			else:
				kp.append(idx[t * 3])
				kp.append(idx[t * 3 + 1])
				kp.append(idx[t * 3 + 2])
		took += tk.size()
		take_idx.append(tk)
		keep_idx.append(kp)
	if took == 0:
		MeshBank.put("car_split", bkey, {"took": false})
		return false
	var take_list: Array = []
	var keep_list: Array = []
	for s in n_surf:
		var arrays2: Array = all_arrays[s]
		var tk2: PackedInt32Array = take_idx[s]
		var kp2: PackedInt32Array = keep_idx[s]
		if tk2.size() > 0:
			take_list.append({"s": s, "a": _compact(arrays2, tk2)})   # ONLY the vertices of the taken triangles (see _compact)
		if kp2.size() > 0:
			keep_list.append({"s": s, "a": _compact(arrays2, kp2)})
	MeshBank.put("car_split", bkey, {"took": true, "take": take_list, "keep": keep_list})
	return _assemble_split(mi, part, xf, src, take_list, keep_list)


## يبني ميش الجزء + ميش الباقي من القوائم الجاهزة (محسوبة حياً أو مخبوزة) ويركّبها. نفس آخر الدالة القديمة بالضبط.
static func _assemble_split(mi: MeshInstance3D, part: Node3D, xf: Transform3D, src: ArrayMesh, take_list: Array, keep_list: Array) -> bool:
	var take_mesh := ArrayMesh.new()
	var keep_mesh := ArrayMesh.new()
	var take_ov: Array = []
	var keep_ov: Array = []
	for e0 in take_list:
		var e: Dictionary = e0
		var si: int = int(e["s"])
		take_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, e["a"])
		take_mesh.surface_set_material(take_mesh.get_surface_count() - 1, src.surface_get_material(si))
		take_ov.append(mi.get_surface_override_material(si))
	for e1 in keep_list:
		var e2: Dictionary = e1
		var sj: int = int(e2["s"])
		keep_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, e2["a"])
		keep_mesh.surface_set_material(keep_mesh.get_surface_count() - 1, src.surface_get_material(sj))
		keep_ov.append(mi.get_surface_override_material(sj))
	var nm := MeshInstance3D.new()
	nm.name = mi.name
	nm.mesh = take_mesh
	for i in take_ov.size():
		nm.set_surface_override_material(i, take_ov[i])
	nm.transform = xf
	nm.layers = mi.layers
	nm.cast_shadow = mi.cast_shadow
	nm.visibility_range_end = mi.visibility_range_end
	part.add_child(nm)
	if keep_mesh.get_surface_count() == 0:
		mi.visible = false
	else:
		mi.mesh = keep_mesh
		for i in keep_ov.size():
			mi.set_surface_override_material(i, keep_ov[i])
	return true


# the box of the part's meshes in MODEL space
func _model_box(root: Node3D, inv: Transform3D) -> AABB:
	var out := AABB()
	var first := true
	var list: Array = root.find_children("*", "MeshInstance3D", true, false)
	if root is MeshInstance3D:
		list.append(root)
	for n in list:
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null or not mi.visible:
			continue
		var b: AABB = (inv * mi.global_transform) * mi.get_aabb()
		out = b if first else out.merge(b)
		first = false
	return out


## loose nodes that belong to a part (the Supra's hood stays and pistons): hidden when the part is gone, back with repair()
func _show_extras(pname: String, on: bool) -> void:
	if model == null or not CFG.has(car_id) or not (CFG[car_id] as Dictionary).has(pname):
		return
	for nm in (CFG[car_id][pname] as Dictionary).get("extra", []):
		var n := model.find_child(String(nm), true, false) as Node3D
		if n != null:
			n.visible = on


static var _debris: Array = []
static var _mat: PhysicsMaterial

var car: Node3D
var model: Node3D
var chassis: RigidBody3D
var car_id := ""
var _parts: Array[Dictionary] = []
var _mine: Array = []   # the debris bodies of THIS car (kept above the ground every physics step)
var hp := CAR_HP
var _replay := false      # true while an event from another device is replayed here (never sent back out)
var _originated := false  # this device decided a hit on this car (shooter / driver): it decides burn-down and the explosion
var _got_remote := false  # another device sent a hit on this car
var max_hp := CAR_HP   # the health ring (TouchControls) and the repair read this
var burning := false
var exploded := false
var _fire: Node3D
var _fire_parts: Array = []
var _fire_light: OmniLight3D
var _fire_t := 0.0


static func attach(c: Node3D, m: Node3D, body: RigidBody3D, id: String) -> CarDamage:
	if not CFG.has(id) or c == null or m == null or body == null:
		return null
	var d := CarDamage.new()
	d.name = "CarDamage"
	d.car = c
	d.model = m
	d.chassis = body
	d.car_id = id
	if id == "matv":
		d.max_hp = MATV_HP
		d.hp = MATV_HP
	c.add_child(d)
	return d


func _ready() -> void:
	var cfg: Dictionary = CFG[car_id]
	var inv_model := model.global_transform.affine_inverse()
	for pname in cfg:
		var c: Dictionary = cfg[pname]
		var node := model.find_child(pattern_of(String(pname), c), true, false) as Node3D
		if node == null:
			continue
		var box := _local_box(node)
		if box.size.length() < 0.001:
			continue
		# the part's place in MODEL space (x sideways, y up, z forward) whatever way its own node is turned / scaled in the glb:
		# anchors, hit distances and the hanging pose all work in model space and are converted to the node's space here
		var to_model: Transform3D = inv_model * node.global_transform
		var mbox := _model_box(node, inv_model)
		if mbox.size.length() < 0.001:
			continue
		var from_model := to_model.affine_inverse()
		var anchors: Array = []
		for a in c["anchors"]:
			var n: Vector3 = a["n"]
			var lim := float(a["limit"]) * float(KIND_STRENGTH.get(String(c.get("kind", "")), STRENGTH))
			if car_id in UNBREAKABLE_BUMPER_CARS and String(pname).contains("Bumper"):
				lim = INF   # unbreakable bumper: the load can never reach the limit
			anchors.append({"n": n, "pos": from_model * (mbox.position + mbox.size * n), "limit": lim, "load": 0.0, "wear": 0.0,
				"dead": false, "after": int(a.get("after", -1))})
		var to_car := car.global_transform.affine_inverse() * node.global_transform
		var cbox := AABB(to_car * box.get_endpoint(0), Vector3.ZERO)
		for ei in range(1, 8):
			cbox = cbox.expand(to_car * box.get_endpoint(ei))   # the part's place in car space (a hole there once the part is gone)
		_parts.append({"name": String(pname), "car_box": cbox, "node": node, "cfg": c, "kind": String(c["kind"]), "box": box, "mbox": mbox, "to_model": to_model,
			"rest": node.transform, "anch": anchors, "loose": 0.0, "t": randf() * 6.0, "gone": false, "posed": false, "ang": 0.0, "vel": 0.0})
	if _parts.is_empty() and not cfg.is_empty():
		push_warning("CarDamage: the model has no breakable parts (car " + car_id + "): damage is off")
		queue_free()
		return
	# the BMW / Challenger glbs now carry the Supra's engine as a real node ("EngineCopy", baked into the model): no runtime copy any more
	chassis.set_meta("car_damage", self)


# ───────────── engine copy (BMW / Challenger get the Supra's engine) ─────────────

const SUPRA_GLB := "res://vehicles/toyota_gr_supra/toyota_gr_supra_small.glb"


## transform of a node inside an instance that is not in the tree (walks the parents up to root, root excluded)
static func _xf_in(n: Node3D, root: Node) -> Transform3D:
	var t := Transform3D.IDENTITY
	var c: Node = n
	while c != null and c != root:
		if c is Node3D:
			t = (c as Node3D).transform * t
		c = c.get_parent()
	return t


static func _box_in(n: Node3D, root: Node) -> AABB:
	var out := AABB()
	var first := true
	var list: Array = n.find_children("*", "MeshInstance3D", true, false)
	if n is MeshInstance3D:
		list.append(n)
	for m in list:
		var mi := m as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var b: AABB = _xf_in(mi, root) * mi.get_aabb()
		out = b if first else out.merge(b)
		first = false
	return out


## Copies the Supra's "Engine" node under the hood of this car: same size ratio to the hood and the same place under it as in the Supra.
func _install_engine() -> void:
	if model.get_node_or_null("EngineCopy") != null:
		return
	var hood: Dictionary = {}
	for p in _parts:
		if String(p["kind"]) == "hood":
			hood = p
			break
	if hood.is_empty() or not ResourceLoader.exists(SUPRA_GLB):
		return
	var ps := ResourceTrace.load_res(SUPRA_GLB) as PackedScene
	if ps == null:
		return
	var inst := ps.instantiate() as Node3D
	if inst == null:
		return
	var eng := inst.find_child("Engine", true, false) as Node3D
	var sh := inst.find_child("Hood_Paint", true, false) as Node3D
	if eng == null or sh == null:
		inst.free()
		return
	var e_box := _box_in(eng, inst)
	var h_box := _box_in(sh, inst)
	var hb: AABB = hood["mbox"]
	if e_box.size.length() < 0.01 or h_box.size.x < 0.05 or h_box.size.z < 0.05 or hb.size.x < 0.05 or hb.size.z < 0.05:
		inst.free()
		return
	var xf_e := _xf_in(eng, inst)
	var k := clampf(minf(hb.size.x / h_box.size.x, hb.size.z / h_box.size.z) * 0.92, 0.2, 4.0)
	var cz := hb.position.z + (e_box.get_center().z - h_box.position.z) / h_box.size.z * hb.size.z
	var top_y := hb.position.y - maxf(h_box.position.y - e_box.end.y, 0.0) * k   # same gap under the hood as in the Supra
	var target := Vector3(hb.get_center().x, top_y - e_box.size.y * k * 0.5, cz)
	inst.remove_child(eng)
	eng.name = "EngineCopy"
	model.add_child(eng)
	eng.transform = Transform3D(Basis.IDENTITY, target) * Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * k), Vector3.ZERO) * Transform3D(Basis.IDENTITY, -e_box.get_center()) * xf_e
	inst.free()


# ───────────── hits ─────────────

## A bullet touched the chassis at world_pos (WeaponController._resolve_shot).
func bullet_hit(world_pos: Vector3, dir: Vector3, wid: String = "", sniper: bool = false) -> void:
	var f := float(FORCE.get(wid, FORCE_DEFAULT))
	if sniper:
		f = maxf(f, float(FORCE["sniper"]))
	var wi := _wheel_at(world_pos)
	if wi >= 0 and car != null and car.has_method("tyre_shot"):
		car.call("tyre_shot", wi, _replay)   # the tyre loses its air (Car.gd); a replayed hit also works on a car driven by someone else
	_lose_hp(HP_BULLET_FRONT if (wi < 0 and _is_front_hit(world_pos)) else HP_BULLET, false)   # fixed HP per bullet (the part loads below still use the weapon force)
	_hit_world(world_pos, dir, f, _in_wheel_zone(world_pos))   # the windows are handled by CarGlass.gd


## True when the bullet hit the engine / hood / the front of the car.
func _is_front_hit(world_pos: Vector3) -> bool:
	if car == null:
		return false
	var lp := car.global_transform.affine_inverse() * world_pos
	var bb := _body_box()
	return lp.z >= bb.position.z + bb.size.z * FRONT_FROM


## RPG blast (Car.blast_hit): every part near the blast takes a big load on ALL its anchors.
func blast(blast_pos: Vector3, k: float = 1.0) -> void:
	_lose_hp(BLAST_HP * clampf(k, 0.0, 1.0), true)   # first: a destroyed car is charred BEFORE its parts fly off (they copy the charring)
	for p in _parts:
		if p["gone"]:
			continue
		var node: Node3D = p["node"]
		var cl: Vector3 = (p["to_model"] as Transform3D).affine_inverse() * (p["mbox"] as AABB).get_center()
		var cw: Vector3 = node.global_transform * cl
		var d := cw.distance_to(blast_pos)
		if d > BLAST_R:
			continue
		var f := (1.0 - d / BLAST_R) * BLAST_FORCE
		var dir := (cw - blast_pos).normalized()
		var anchors: Array = p["anch"]
		for i in anchors.size():
			var a: Dictionary = anchors[i]
			if a["dead"] or p["gone"]:
				continue
			a["load"] += f
			a["wear"] += f * WEAR_SHARE
			if float(a["load"]) + float(a["wear"]) >= float(a["limit"]):
				_break_anchor(p, i, dir, f)


## True if the point is on / right next to one of the 4 tyres (a shot at a tyre must not load the door or bumper behind it).
## Index of the tyre (0 FL, 1 FR, 2 RL, 3 RR) the point is on / right next to, -1 if none.
func _wheel_at(world_pos: Vector3) -> int:
	if car == null:
		return -1
	var r := float(car.get("_whl_r")) if car.get("_whl_r") != null else 0.38
	for i in 4:
		var w := car.get_node_or_null("WheelSteer%d" % i) as Node3D
		if w != null and w.global_position.distance_to(world_pos) < r * 1.15:
			return i
	return -1


func _in_wheel_zone(world_pos: Vector3) -> bool:
	if car == null:
		return false
	var r := float(car.get("_whl_r")) if car.get("_whl_r") != null else 0.38
	for i in 4:
		var w := car.get_node_or_null("WheelSteer%d" % i) as Node3D
		if w != null and w.global_position.distance_to(world_pos) < r * 1.15:
			return true
	return false


func _hit_world(world_pos: Vector3, dir: Vector3, force: float, tyre_shot := false) -> void:
	var best: Dictionary = {}
	var best_s := INF
	for p in _parts:
		if p["gone"]:
			continue
		var node: Node3D = p["node"]
		var lp: Vector3 = node.global_transform.affine_inverse() * world_pos   # the part's own space (follows its pose)
		var mp: Vector3 = (p["to_model"] as Transform3D) * lp               # ... in model units (the glb nodes of the other cars are scaled / turned)
		var b: AABB = p["mbox"]
		var d := mp.distance_to(mp.clamp(b.position, b.end))
		if d > (0.02 if tyre_shot else REACH):   # a tyre shot only counts for a part that is really hit, not one merely near the tyre
			continue
		var s := d * 10.0 + b.get_volume() * 0.05
		if s < best_s:
			best_s = s
			best = p
	if best.is_empty():
		return
	var bnode: Node3D = best["node"]
	_load_part(best, bnode.global_transform.affine_inverse() * world_pos, force, dir)


func _load_part(p: Dictionary, lp: Vector3, force: float, dir: Vector3) -> void:
	var anchors: Array = p["anch"]
	var b: AABB = p["mbox"]
	var mp: Vector3 = (p["to_model"] as Transform3D) * lp
	var un := Vector3.ZERO
	for k in 3:
		un[k] = (mp[k] - b.position[k]) / maxf(b.size[k], 0.001)
	var ws: Array[float] = []
	var tot := 0.0
	for i in anchors.size():
		var a: Dictionary = anchors[i]
		var w := 0.0
		var after := int(a["after"])
		if not a["dead"] and (after < 0 or bool((anchors[after] as Dictionary)["dead"])):
			w = 1.0 / pow(0.04 + un.distance_squared_to(a["n"]), 2.0)
		ws.append(w)
		tot += w
	if tot <= 0.0:
		return
	for i in anchors.size():
		if ws[i] <= 0.0 or p["gone"]:
			continue
		var a: Dictionary = anchors[i]
		var dmg := force * ws[i] / tot
		a["load"] += dmg
		a["wear"] += dmg * WEAR_SHARE
		if float(a["load"]) + float(a["wear"]) >= float(a["limit"]):
			_break_anchor(p, i, dir, force)


func _break_anchor(p: Dictionary, ai: int, dir: Vector3, force: float) -> void:
	var a: Dictionary = (p["anch"] as Array)[ai]
	a["dead"] = true
	var alive := 0
	for x in p["anch"]:
		if not x["dead"]:
			alive += 1
	var node: Node3D = p["node"]
	var wp: Vector3 = node.global_transform * (a["pos"] as Vector3)
	CollisionSparks.burst(get_tree().current_scene, wp, Vector3.UP, 1.0)
	if alive == 0:
		_detach(p, dir, force)
	elif String(p["kind"]) == "bar":
		_set_shape(String(p["name"]), false)   # a part that hangs by one side is no longer solid


# ───────────── crumple + driving damage (cars section 3) ─────────────
## Every crash dents the zone it hit (front / rear / left / right) a little more, for good (until repair): the body is drawn shorter /
## narrower there, the bouncing back of the car shrinks (a crumple zone eats the energy), and the damage reaches the driving:
##   - front damage = a weaker engine and a lower top speed (power_factor),
##   - a hit near a wheel bends it: that wheel drags and grips less, and the car pulls towards the damaged side (pull_bias / wheel_damage).
const CRUMPLE_FORCE := 1400.0    # crash load (see CRASH_GAIN) that dents a zone completely: a 10 m/s hit is about a third of it
const DENT_LEN := 0.0            # share of the car's length a fully dented front / rear loses
const DENT_SIDE := 0.0           # share of the width a fully dented side loses
const DENT_ABSORB := 0.85        # how much of the bounce a fully dented zone takes away
const DENT_BOUNCE := 0.12        # the chassis' bounce on a clean car (CarCollision)
const WHEEL_TEAR_FORCE := 2800.0   # crash load of ONE contact that can tear a wheel off (about a 21 m/s hit), together with a badly bent wheel
const HEADLIGHT_FORCE := 650.0   # crash load of ONE contact that can smash a head lamp (about an 8 m/s hit) - and only if it lands right on that lamp
const STALL_FORCE := 300.0      # (not used any more: a crash never switches the engine off, it only weakens it, see ENG_WEAR_*)
const ENG_WEAR_FRONT := 1100.0   # crash load on the FRONT that wears the engine out completely (a 10 m/s front hit is about 0.45 of it)
const ENG_WEAR_OTHER := 2800.0   # the same for a hit anywhere else on the body
var eng_dmg := 0.0               # 0..1 engine wear from crashes (power_factor); repair() resets it
const PULL_MAX := 0.12           # rad of steering the pull of a fully damaged front corner adds
var dent := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])        # 0 front, 1 rear, 2 left (+X), 3 right: 0..1
var wheel_dmg := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])   # 0..1 per wheel: FL, FR, RL, RR (the order of the car's wheels)
var _vis := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])        # the dent as drawn (it eases towards `dent`)
var _xf0 := Transform3D.IDENTITY
var _mbox0 := AABB()
var _vis_ready := false


## One contact of a crash: world position + its share of the crash load.
func _crumple_add(world_pos: Vector3, force: float, push_dir: Vector3 = Vector3.ZERO) -> void:
	if chassis == null or not chassis.has_meta("body_box") or force <= 0.0:
		return
	var bb: AABB = chassis.get_meta("body_box")
	var lp: Vector3 = chassis.to_local(world_pos)
	var nx: float = (lp.x - bb.get_center().x) / maxf(bb.size.x * 0.5, 0.3)
	var nz: float = (lp.z - bb.get_center().z) / maxf(bb.size.z * 0.5, 0.5)
	var w: Array[float] = [smoothstep(0.35, 0.9, nz), smoothstep(0.35, 0.9, -nz), smoothstep(0.45, 0.95, nx), smoothstep(0.45, 0.95, -nx)]
	var base: float = clampf(force / CRUMPLE_FORCE, 0.0, 0.5)
	# the push direction decides too: a glancing side-swipe at the front corner dents the SIDE, a head-on hit at the same spot dents the FRONT
	var dw: Array[float] = [1.0, 1.0, 1.0, 1.0]
	if push_dir.length_squared() > 0.0001:
		var ld: Vector3 = chassis.global_basis.inverse() * push_dir.normalized()   # the way the obstacle pushed the car, in car space
		var raw: Array[float] = [maxf(-ld.z, 0.0), maxf(ld.z, 0.0), maxf(-ld.x, 0.0), maxf(ld.x, 0.0)]
		var mx: float = maxf(maxf(raw[0], raw[1]), maxf(raw[2], raw[3]))
		if mx > 0.05:
			for i in 4:
				dw[i] = 0.35 + 0.65 * raw[i] / mx
	for i in 4:
		if w[i] > 0.0:
			dent[i] = minf(1.0, dent[i] + base * w[i] * dw[i] * (1.0 - 0.5 * dent[i]))   # a crushed zone is stiff: it dents less and less
	# tyres never take crash damage (no bending, no tearing off); only a bullet can still burst one (tyre_shot)
	# a crash never hurts the engine any more (no wear, no power loss): eng_dmg stays 0
	var gl_n: Node = chassis.get_meta("car_glass") if chassis.has_meta("car_glass") else null   # the windows crack by the crash load (CarGlass.crash_hit)
	if gl_n != null and is_instance_valid(gl_n) and gl_n.has_method("crash_hit"):
		gl_n.call("crash_hit", world_pos, push_dir if push_dir.length_squared() > 0.0001 else -chassis.linear_velocity, force)
	if force >= HEADLIGHT_FORCE and _is_front_hit(world_pos) and car != null and car.has_method("break_headlight_at"):
		car.call("break_headlight_at", world_pos)   # only the lamp that was hit directly is smashed; the other one keeps working
	_crumple_sync()


const SAG_MAX := 0.035   # m: most ride height a fully crushed corner loses


## Ride height lost at wheel i (0 FL, 1 FR, 2 RL, 3 RR) because the body zones next to it are crushed: a crumpled nose / side presses on that axle.
func corner_sag(i: int) -> float:
	return SAG_MAX * _corner_dent(i)


## 0..1: how crushed the body is around wheel i (its axle end 60 %, its side 40 %).
func _corner_dent(i: int) -> float:
	var axle: float = dent[0] if i < 2 else dent[1]
	var side: float = dent[2] if i % 2 == 0 else dent[3]
	return clampf(axle * 0.6 + side * 0.4, 0.0, 1.0)


## Damper strength of wheel i after crashes (1 = new): a crushed corner has a bent mount / worn damper, so the body keeps bouncing there.
func corner_damper(i: int) -> float:
	return 1.0 - 0.45 * _corner_dent(i)


## Air drag multiplier: a crushed body and missing doors / hood / bumpers catch more wind.
func drag_mul() -> float:
	return 1.0 + 0.25 * (dent[0] + dent[1] + dent[2] + dent[3]) * 0.25 + 0.05 * float(gone_n)


# mass that left the car with the parts that tore off (kg) and the mass-weighted sum of where they were (car space): the car gets lighter and its balance moves
var lost_kg := 0.0
var lost_moment := Vector3.ZERO
var gone_n := 0


var _deformer: CarDeform = null


## The body mesh crush of ONE crash (CarDeform.gd): the energy the body absorbed, spread over the width of the contact patch.
func _deform(world_pos: Vector3, push_dir: Vector3, energy_j: float, width_m: float) -> void:
	if model == null or not is_instance_valid(model):
		return
	if _deformer == null:
		_deformer = CarDeform.new()
		_deformer.name = "CarDeform"
		add_child(_deformer)
		_deformer.setup(model)
		_deformer.stiffness_scale = float(CRUSH_STIFFNESS.get(car_id, 1.0))
		_deformer.on_crush = _on_crush
	if chassis != null:
		_deformer.mass_kg = maxf(chassis.mass, 1.0)
	_deformer.crush(world_pos, push_dir, energy_j, width_m)


## stiffness of the body against crushing (1 = a normal car; the armoured truck barely dents)
const CRUSH_STIFFNESS := {"matv": 3.5, "landcruiser": 1.3, "nissan": 1.15}
const ABSORB_SHARE := ImpactModel.ABSORB_SHARE   # share of m dv^2 the body absorbs in a hit (the rest is the bounce)


## All contacts of one crash -> one crush of the mesh. The speed change of the car is rebuilt from the loads (the same for the device that drives and the
## devices that replay the crash: total load = (dv - CRASH_FREE_DV) * CRASH_GAIN), the energy the body absorbed is 0.4 m dv^2, the contact patch is as wide
## as the contacts are spread.
func _crush_from_forces(poss: PackedVector3Array, forces: PackedFloat32Array, push_dir: Vector3) -> void:
	if chassis == null or poss.is_empty() or poss.size() != forces.size() or push_dir.length_squared() < 0.0001:
		return
	var tf := 0.0
	for f in forces:
		tf += f
	if tf <= 0.0:
		return
	var dv: float = tf / CRASH_GAIN + CRASH_FREE_DV
	var energy: float = ABSORB_SHARE * maxf(chassis.mass, 1.0) * dv * dv
	var centre := Vector3.ZERO
	for i in poss.size():
		centre += poss[i] * (forces[i] / tf)
	var spread := 0.0
	for i in poss.size():
		for j in range(i + 1, poss.size()):
			spread = maxf(spread, poss[i].distance_to(poss[j]))
	_deform(centre, push_dir, energy, clampf(spread + 0.5, 0.9, 2.0))
	if chassis.is_inside_tree():
		CrashDebris.burst(chassis.get_tree().current_scene as Node3D, centre, push_dir, dv * 1.6)


## Pushes the dent to the places that read it (the chassis: bounce, physics material).
func _crumple_sync() -> void:
	if chassis == null:
		return
	var worst: float = maxf(maxf(dent[0], dent[1]), maxf(dent[2], dent[3]))
	var k: float = 1.0 - DENT_ABSORB * worst
	chassis.set_meta("crumple_e", k)   # CrashPhysics: the restitution of a car-to-car hit
	var pm := chassis.physics_material_override
	if pm != null:
		pm.bounce = DENT_BOUNCE * k


# ───────────── the collision shapes follow the crush ─────────────
## A crushed nose that still collides where the old nose was would float in front of the wall. After a crush the convex hulls of the chassis (belly, cabin,
## the parts) are pressed back with the same rule as the mesh: the push fades from the contact face to zero at the cabin. Deferred (never inside the physics step).
var _shapes_orig: Array = []   # {hull: ConvexPolygonShape3D, pts: PackedVector3Array}: the undamaged hulls (repair puts them back)


func _on_crush(world_pos: Vector3, world_dir: Vector3, depth: float, _mode: String, zone_len: float, width: float) -> void:
	if chassis == null or not is_instance_valid(chassis) or depth < 0.02:
		return
	var dl: Vector3 = (chassis.global_transform.basis.inverse() * world_dir).normalized()
	call_deferred("_shrink_shapes", chassis.to_local(world_pos), dl, depth, zone_len, width)


func _shrink_shapes(pl: Vector3, dl: Vector3, depth: float, lz: float, width: float) -> void:
	if chassis == null or not is_instance_valid(chassis) or lz <= 0.01:
		return
	var th: Vector3 = Vector3.UP.cross(dl)
	if th.length_squared() < 0.04:
		th = Vector3.RIGHT
	th = th.normalized()
	var tv: Vector3 = dl.cross(th).normalized()
	var ah: float = maxf(width * 0.5, 0.15)
	var av: float = 0.5
	var q_out: float = 1.0 + 0.55
	var hulls: Array = []
	for c in chassis.get_children():
		var cs := c as CollisionShape3D
		if cs == null:
			continue
		var hull := cs.shape as ConvexPolygonShape3D
		if hull != null:
			hulls.append(hull)
	if hulls.is_empty():
		return
	# the front-most point under the footprint (all hulls together)
	var s0 := 1.0e20
	for hull in hulls:
		for pt in (hull as ConvexPolygonShape3D).points:
			var rel: Vector3 = pt - pl
			var x: float = rel.dot(th) / ah
			var y: float = rel.dot(tv) / av
			if x * x + y * y < 1.69:
				s0 = minf(s0, pt.dot(dl))
	if s0 > 1.0e19:
		return
	for hull in hulls:
		var h := hull as ConvexPolygonShape3D
		var known := false
		for e in _shapes_orig:
			if e["hull"] == h:
				known = true
		if not known:
			_shapes_orig.append({"hull": h, "pts": h.points})
		var pts: PackedVector3Array = h.points
		var changed := false
		for i in pts.size():
			var pt2: Vector3 = pts[i]
			var rel2: Vector3 = pt2 - pl
			var t: float = (pt2.dot(dl) - s0) / lz
			if t >= 1.0:
				continue
			var qx: float = rel2.dot(th) / ah
			var qy: float = rel2.dot(tv) / av
			var q: float = sqrt(qx * qx + qy * qy)
			if q >= q_out:
				continue
			var w: float = 1.0 - smoothstep(1.0, q_out, q)
			var tc: float = maxf(t, 0.0)
			var g: float = 1.0 - (0.6 * tc + 0.4 * smoothstep(0.0, 1.0, tc))
			pts[i] = pt2 + dl * (depth * w * g)
			changed = true
		if changed:
			h.points = pts


func _restore_shapes() -> void:
	for e in _shapes_orig:
		var h: ConvexPolygonShape3D = e["hull"]
		if is_instance_valid(h):
			h.points = e["pts"]
	_shapes_orig.clear()


func _tick_crumple(delta: float) -> void:
	var moving := false
	for i in 4:
		if absf(_vis[i] - dent[i]) > 0.0005:
			_vis[i] = move_toward(_vis[i], dent[i], delta * 1.2)
			moving = true
	if moving:
		_apply_crumple_visual()


static func _pin_scale(pin: Vector3, sc: Vector3) -> Transform3D:
	return Transform3D(Basis.from_scale(sc), pin - Vector3(sc.x * pin.x, sc.y * pin.y, sc.z * pin.z))


## The body drawn shorter at a dented end (the other end stays) and narrower at a dented side. Works in model space
## (x sideways, +X = driver's side, y up, z forward) on top of the transform the model had when the car was built.
func _apply_crumple_visual() -> void:
	if model == null or not is_instance_valid(model):
		return
	_vis_init()
	var b: AABB = _mbox0
	var t := Transform3D.IDENTITY
	t = _pin_scale(Vector3(0.0, b.position.y, b.position.z), Vector3(1.0, 1.0 - 0.04 * _vis[0], 1.0 - DENT_LEN * _vis[0])) * t
	t = _pin_scale(Vector3(0.0, b.position.y, b.end.z), Vector3(1.0, 1.0 - 0.04 * _vis[1], 1.0 - DENT_LEN * _vis[1])) * t
	t = _pin_scale(Vector3(b.position.x, 0.0, 0.0), Vector3(1.0 - DENT_SIDE * _vis[2], 1.0, 1.0)) * t
	t = _pin_scale(Vector3(b.end.x, 0.0, 0.0), Vector3(1.0 - DENT_SIDE * _vis[3], 1.0, 1.0)) * t
	model.transform = _xf0 * _sway_xf() * t
	_move_body_nodes()


## Nodes that are children of the CAR but belong to the BODY (the instrument cluster): they must lean, dive and bounce with it. Their pose is rest * the
## sway of the body (the same rotation about the same pivot the model gets, written in the car's space).
var _body_nodes: Array = []   # {n: Node3D, rest: Transform3D}


func attach_to_body(n: Node3D) -> void:
	if n == null or not is_instance_valid(n):
		return
	_vis_init()
	_body_nodes.append({"n": n, "rest": n.transform})


## The sway of the body as a transform in the car's space (identity when the body is at rest).
func body_delta() -> Transform3D:
	if not _vis_ready or not _sw_on:
		return Transform3D.IDENTITY
	return _xf0 * _sway_xf() * _xf0.affine_inverse()


func _move_body_nodes() -> void:
	if _body_nodes.is_empty():
		return
	var dl: Transform3D = _xf0 * _sway_xf() * _xf0.affine_inverse()
	for e in _body_nodes:
		var bn: Node3D = e["n"]
		if is_instance_valid(bn):
			bn.transform = dl * (e["rest"] as Transform3D)


func _vis_init() -> void:
	if _vis_ready:
		return
	_xf0 = model.transform
	_mbox0 = _model_box(model, model.global_transform.affine_inverse())
	_vis_ready = true


# ───────────── body sway (section 4: visual only, the chassis physics is untouched) ─────────────
## The body leans on springs above the chassis: it dives when braking, squats when accelerating and rolls outwards in a turn. Pitch / roll are
## driven by the chassis' real acceleration (seen in the car's own axes) and written on `model` after _xf0 (the same place as the dents).
const SWAY_FREQ := 8.0           # rad/s of the body spring
const SWAY_DAMP := 0.38          # damping ratio (under 1 = it rocks a little after a change)
const SWAY_PITCH_PER_ACC := 0.0038   # rad per m/s^2 of braking / acceleration
const SWAY_ROLL_PER_ACC := 0.0032    # rad per m/s^2 of cornering
const SWAY_PITCH_MAX := 0.040     # rad (about 5.7 deg)
const SWAY_ROLL_MAX := 0.045
const SWAY_CRASH_K := 0.05       # rad/s of body spin per m/s of crash speed change
const SWAY_LAND_K := 0.16        # heave speed per m/s of landing fall
const SWAY_ACC_CLAMP := 16.0     # m/s^2: a crash spike must not throw the body (the crash has its own kick, section 5)
var _sw_p := 0.0       # pitch, + = nose down
var _sw_pv := 0.0
var _sw_r := 0.0       # roll, + = the top leans to -X (the right side)
var _sw_rv := 0.0
var _sw_af := 0.0      # smoothed acceleration along the car (+ forward)
var _sw_al := 0.0      # smoothed acceleration sideways (+ towards the driver's side)
var _sw_v0 := Vector3.ZERO
var _sw_y := 0.0       # heave: the body sinks on the springs (m, - = down)
var _sw_yv := 0.0
var _sw_air := 0.0     # seconds without ground under the wheels
var _sw_vy_min := 0.0  # fastest fall during that time
var _sw_on := false
const SWAY_HEAVE_MAX := 0.06


func _sway_xf() -> Transform3D:
	if not _sw_on:
		return Transform3D.IDENTITY
	var piv := Vector3(_mbox0.get_center().x, _mbox0.position.y + 0.3 * _mbox0.size.y, _mbox0.get_center().z)
	var sp := _sw_p
	var sr := _sw_r
	var sy := _sw_y
	if car != null and String(car.get("car_id")) == "supra":   # only ~0.12 m under its body: a big visual sway pushed it into the road
		sp = clampf(sp, -0.008, 0.008)   # about 2 cm at the nose
		sr = clampf(sr, -0.020, 0.020)
		sy = clampf(sy, -0.012, 0.030)
	var b := Basis(Vector3.RIGHT, sp) * Basis(Vector3.BACK, sr)
	# the heave is in METRES but this transform lives in the MODEL's own units: the Supra model is scaled ~112x, so 0.012 "m" threw its body 1.3 m (bug: the body flew
	# up / down on every landing and crash). Convert metres to model units.
	var ms := maxf(_xf0.basis.get_scale().y, 0.0001)
	return Transform3D(b, piv - b * piv + Vector3(0.0, sy / ms, 0.0))


## A push of the body spring (section 5: a crash / a jump landing hits the shock absorbers): rad/s of pitch (+ nose down) and roll.
func sway_kick(pitch_v: float, roll_v: float, heave_v: float = 0.0) -> void:
	_sw_pv = clampf(_sw_pv + pitch_v, -3.0, 3.0)
	_sw_rv = clampf(_sw_rv + roll_v, -3.0, 3.0)
	_sw_yv = clampf(_sw_yv + heave_v, -2.5, 2.5)
	_sw_on = true


## A crash's speed change `dv_world` (m/s, flat) as a kick of the body spring: a hit from the front dives the nose, one from the side rolls the body.
func sway_crash(dv_world: Vector3) -> void:
	if chassis == null:
		return
	var l: Vector3 = chassis.global_transform.basis.inverse() * dv_world
	sway_kick(-l.z * SWAY_CRASH_K, l.x * SWAY_CRASH_K, -minf(absf(l.z) + absf(l.x), 14.0) * 0.025)


func _sample_sway(delta: float) -> void:
	if chassis == null or delta <= 0.0:
		return
	var v := chassis.linear_velocity
	if chassis.freeze:
		_sw_af = lerpf(_sw_af, 0.0, 0.3)
		_sw_al = lerpf(_sw_al, 0.0, 0.3)
	else:
		var a_loc: Vector3 = chassis.global_transform.basis.inverse() * ((v - _sw_v0) / delta)
		var k := 1.0 - exp(-delta * 12.0)
		_sw_af = lerpf(_sw_af, clampf(a_loc.z, -SWAY_ACC_CLAMP, SWAY_ACC_CLAMP), k)
		_sw_al = lerpf(_sw_al, clampf(a_loc.x, -SWAY_ACC_CLAMP, SWAY_ACC_CLAMP), k)
	_sw_v0 = v
	if chassis.freeze or car == null:
		return
	var gr: int = int(car.get("_grounded")) if car.get("_grounded") != null else 4
	if gr <= 0:
		_sw_air += delta
		_sw_vy_min = minf(_sw_vy_min, v.y)
	else:
		if _sw_air > 0.25 and _sw_vy_min < -3.0:   # landing after a jump: the shock absorbers take the fall and push back
			sway_kick(0.0, 0.0, _sw_vy_min * SWAY_LAND_K)
		_sw_air = 0.0
		_sw_vy_min = 0.0


func _tick_sway(delta: float) -> void:
	if model == null or not is_instance_valid(model):
		return
	var dt := minf(delta, 0.05)
	var pt := clampf(-_sw_af * SWAY_PITCH_PER_ACC, -SWAY_PITCH_MAX, SWAY_PITCH_MAX)
	var rt := clampf(_sw_al * SWAY_ROLL_PER_ACC, -SWAY_ROLL_MAX, SWAY_ROLL_MAX)
	if not _sw_on and absf(pt) < 0.002 and absf(rt) < 0.002:
		return
	var w2 := SWAY_FREQ * SWAY_FREQ
	var c2 := 2.0 * SWAY_DAMP * SWAY_FREQ
	_sw_pv += (w2 * (pt - _sw_p) - c2 * _sw_pv) * dt
	_sw_p += _sw_pv * dt
	_sw_rv += (w2 * (rt - _sw_r) - c2 * _sw_rv) * dt
	_sw_r += _sw_rv * dt
	_sw_yv += (w2 * (0.0 - _sw_y) - c2 * _sw_yv) * dt
	_sw_y = clampf(_sw_y + _sw_yv * dt, -SWAY_HEAVE_MAX, SWAY_HEAVE_MAX)
	var calm := absf(_sw_p) < 0.0008 and absf(_sw_r) < 0.0008 and absf(_sw_pv) < 0.01 and absf(_sw_rv) < 0.01 and absf(_sw_y) < 0.0005 and absf(_sw_yv) < 0.01 and absf(pt) < 0.002 and absf(rt) < 0.002
	if calm:
		_sw_p = 0.0
		_sw_r = 0.0
		_sw_pv = 0.0
		_sw_rv = 0.0
		_sw_y = 0.0
		_sw_yv = 0.0
		if _sw_on:
			_sw_on = false
			_apply_crumple_visual()   # settle exactly at rest
		return
	_sw_on = true
	_apply_crumple_visual()


## Engine / top speed factor 0.15..1 from the crash wear (every hit, the front most), the front dent and the lost HP. It drops FAST: two solid
## front hits leave the engine at about a quarter of its power (the car still runs, it just crawls).
func power_factor() -> float:
	return 1.0   # the engine is never weakened by crashes / lost HP / dents any more


## Steering the car pulls by itself (+ = left): a bent front-left wheel / dented left front drags that side, so the car goes that way.
func pull_bias() -> float:
	return clampf((wheel_dmg[0] - wheel_dmg[1]) * PULL_MAX + (dent[2] - dent[3]) * dent[0] * 0.04, -PULL_MAX, PULL_MAX)


func wheel_damage(i: int) -> float:
	return wheel_dmg[i] if i >= 0 and i < 4 else 0.0


func net_dent() -> Array:
	return [dent[0], dent[1], dent[2], dent[3], wheel_dmg[0], wheel_dmg[1], wheel_dmg[2], wheel_dmg[3], eng_dmg]


func net_apply_dent(a: Array) -> void:
	if a.size() < 8:
		return
	for i in 4:
		dent[i] = clampf(float(a[i]), 0.0, 1.0)
		wheel_dmg[i] = clampf(float(a[4 + i]), 0.0, 1.0)
	if a.size() >= 9:
		eng_dmg = clampf(float(a[8]), 0.0, 1.0)
	_crumple_sync()


# ───────────── crash ─────────────

var _prev_v := Vector3.ZERO


func _physics_process(delta: float) -> void:
	_keep_debris_above_ground()
	if chassis == null:
		return
	_sample_sway(delta)
	var hv := Vector3(chassis.linear_velocity.x, 0.0, chassis.linear_velocity.z)
	var pv_flat := Vector3(_prev_v.x, 0.0, _prev_v.z)
	var lost := (pv_flat - hv).length()   # how much speed one step took away (a wall does, a bump or a kerb does not)
	_prev_v = chassis.linear_velocity
	if chassis.freeze or chassis.get_contact_count() <= 0 or lost < CRASH_MIN_DV:
		return
	var st: PhysicsDirectBodyState3D = PhysicsServer3D.body_get_direct_state(chassis.get_rid())
	if st == null:
		return
	var mass := maxf(chassis.mass, 1.0)
	var imps: Array[float] = []
	var poss: Array[Vector3] = []
	var tot := 0.0
	for i in st.get_contact_count():
		if st.get_contact_local_normal(i).y >= 0.35:
			continue   # road / slope under the car
		var dv := st.get_contact_impulse(i).length() / mass
		imps.append(dv)
		poss.append(st.get_contact_local_position(i))
		tot += dv
	if tot <= CRASH_FREE_DV:
		return
	var total := (tot - CRASH_FREE_DV) * CRASH_GAIN
	sway_crash(hv - pv_flat)   # the hit shakes the shock absorbers (section 5)
	_originated = true
	_lose_hp(lost * HP_PER_MS, false)   # by the speed lost in the hit
	var dir := chassis.linear_velocity.normalized()
	var n_ev := mini(imps.size(), 8)
	var ev_pos := PackedVector3Array()
	var ev_f := PackedFloat32Array()
	for i in imps.size():
		var f_i := total * imps[i] / tot
		_hit_world(poss[i], dir, f_i)
		_crumple_add(poss[i], f_i, hv - pv_flat)
		if i < n_ev:
			ev_pos.append(poss[i])
			ev_f.append(f_i)
	_crush_from_forces(ev_pos, ev_f, hv - pv_flat)   # the real crush of the body mesh (CarDeform.gd)
	var lan = _lan()
	if lan != null and lan.has_method("send_car_crash"):
		lan.call("send_car_crash", car, lost * HP_PER_MS, ev_pos, dir, ev_f)   # the other devices replay the same crash on their copy


## A hit with a kinematic car (traffic / police) solved by CrashPhysics.rb_vs_body: the engine ignores that pair, so there is no engine contact
## for the code above to read. Same load / HP rules, fed with the exact speed change of this car (dv, m/s) at the real contact point.
func solver_crash(world_pos: Vector3, dir: Vector3, dv: float) -> void:
	if chassis == null or chassis.freeze or dv < CRASH_MIN_DV or dv <= CRASH_FREE_DV:
		return
	var total := (dv - CRASH_FREE_DV) * CRASH_GAIN
	sway_crash(dir * dv)
	_originated = true
	_lose_hp(dv * HP_PER_MS, false)
	_hit_world(world_pos, dir, total)
	_crumple_add(world_pos, total, dir)
	_crush_from_forces(PackedVector3Array([world_pos]), PackedFloat32Array([total]), dir)
	var lan = _lan()
	if lan != null and lan.has_method("send_car_crash"):
		lan.call("send_car_crash", car, dv * HP_PER_MS, PackedVector3Array([world_pos]), dir, PackedFloat32Array([total]))


# ───────────── sprung doors ─────────────
const SPRUNG_AT := 0.45      # share of the door's strength: past it the latch breaks (before the hinges do)
var _v_prev := Vector3.ZERO


## A door with a broken latch: it is thrown open / shut by the car's braking, speed-up and cornering, slams and bounces.
func _swing_door(p: Dictionary, delta: float) -> void:
	if chassis == null or car == null or delta <= 0.0:
		return
	var v := chassis.linear_velocity
	if v.length() < 1.5:
		return   # standing: the door stays where it is (the boarding animations own it)
	var mbox: AABB = p["mbox"]
	var s := 1.0 if mbox.get_center().x > 0.0 else -1.0
	var acc: Vector3 = chassis.global_basis.inverse() * _acc
	var f := clampf(float(p["ang"]), 0.0, 1.0)
	var vel := float(p["vel"])
	# braking (deceleration along +z) throws it shut / open about its front hinge, a turn pushes it out, the air pushes it shut
	var torque := clampf(-acc.z * 0.22, -4.0, 4.0) + clampf(-acc.x * s * 0.3, -3.0, 3.0) - 0.004 * v.length_squared() * f + randf_range(-0.6, 0.6)
	vel = (vel + torque * delta) * exp(-0.8 * delta)
	f += vel * delta
	if f <= 0.0:
		f = 0.0
		vel = absf(vel) * 0.45   # slams and bounces back
	elif f >= 1.0:
		f = 1.0
		vel = -absf(vel) * 0.3
	p["ang"] = f
	p["vel"] = vel
	if String(p["name"]) == "Driver_Door" and car.has_method("set_door"):
		car.call("set_door", f)
		return
	var node: Node3D = p["node"]
	var rest: Transform3D = p["rest"]
	var par: Transform3D = (p["to_model"] as Transform3D) * rest.affine_inverse()   # parent space -> model space
	var hinge := Vector3(lerpf(mbox.position.x, mbox.end.x, 0.5), 0.0, mbox.end.z)
	var rot := Transform3D(Basis.IDENTITY, hinge) * Transform3D(Basis(Vector3.UP, deg_to_rad(-62.0) * f * s), Vector3.ZERO) * Transform3D(Basis.IDENTITY, -hinge)
	node.transform = par.affine_inverse() * rot * par * rest


var _acc := Vector3.ZERO
var _smoke: Node3D = null


# ───────────── pose (hanging parts) ─────────────

func _process(delta: float) -> void:
	_tick_fire(delta)
	_tick_crumple(delta)
	_tick_sway(delta)
	var spd := chassis.linear_velocity.length() if chassis != null else 0.0
	if chassis != null and delta > 0.0:
		var vn := chassis.linear_velocity
		_acc = _acc.lerp(((vn - _v_prev) / delta).limit_length(20.0), minf(1.0, delta * 8.0))
		_v_prev = vn
		if _smoke == null and dent[0] > 0.45 and car != null and chassis.has_meta("body_box"):
			var bb: AABB = chassis.get_meta("body_box")
			_smoke = CrashDebris.engine_smoke(chassis, Vector3(bb.get_center().x, bb.get_center().y + bb.size.y * 0.1, bb.end.z - 0.5))
	var fade := exp(-DECAY * delta)
	for p in _parts:
		if p["gone"]:
			continue
		var stress := 0.0
		var dead := 0
		for a in p["anch"]:
			a["load"] = float(a["load"]) * fade
			if a["dead"]:
				dead += 1
			else:
				stress = maxf(stress, clampf((float(a["load"]) + float(a["wear"])) / float(a["limit"]), 0.0, 1.0))
		p["loose"] = move_toward(float(p["loose"]), 1.0 if dead > 0 else 0.0, delta * 2.5)
		if String(p["kind"]) == "door" and dead == 0 and String(p["name"]).contains("Door"):
			if stress >= SPRUNG_AT and not p.get("sprung", false):
				p["sprung"] = true   # the latch gave way: the door stays on its hinges and swings
				p["ang"] = 0.12
				p["vel"] = 1.2
			if p.get("sprung", false):
				_swing_door(p, delta)
				continue
		if dead == 0 and stress < 0.3 and not p["posed"]:
			continue
		if String(p["kind"]) == "hood" and not bool((p["cfg"] as Dictionary).get("flip", false)) and spd > HOOD_BREAK_SPEED and (p["anch"] as Array)[0]["dead"] and not (p["anch"] as Array)[1]["dead"]:
			var wind := -chassis.linear_velocity.normalized() if chassis != null else Vector3.BACK
			_break_anchor(p, 1, (wind + Vector3.UP * 0.7).normalized(), 500.0)   # the open hood is torn off by the wind
			continue
		_pose(p, delta, spd, stress)


func _pose(p: Dictionary, delta: float, spd: float, stress: float) -> void:
	var node: Node3D = p["node"]
	var kind: String = p["kind"]
	if kind == "door":
		return   # Car.gd owns the door transform
	p["t"] = float(p["t"]) + delta * (3.0 + spd * 0.5)
	var wob := sin(float(p["t"]) * 2.3) * clampf(spd * 0.012, 0.0, 0.4)
	var loose := float(p["loose"])
	var rest: Transform3D = p["rest"]
	var tm: Transform3D = p["to_model"]
	var bn: Basis = tm.basis.orthonormalized()
	var anchors: Array = p["anch"]
	var h := Vector3.ZERO
	var br := Basis.IDENTITY
	if kind == "bar":
		var s := 0.0
		if anchors[0]["dead"] and not anchors[1]["dead"]:
			s = 1.0          # the +X end is loose: it hangs from the -X end
			h = anchors[1]["pos"]
		elif anchors[1]["dead"] and not anchors[0]["dead"]:
			s = -1.0
			h = anchors[0]["pos"]
		if s == 0.0:
			return
		# a bar hanging from ONE end can only sag until its free end touches the road, so the sag is capped by the hinge height
		# (before: it swung down to 38 deg and ended up under the ground or floating without a reason)
		var mbox: AABB = p["mbox"]
		var hinge_y: float = (tm * h).y
		var reach := maxf(mbox.size.x, 0.1)
		var max_ang := asin(clampf((hinge_y - GROUND_CLEAR) / reach, 0.05, 1.0))
		var tgt := max_ang * (0.55 + 0.45 * loose)
		var dt := minf(delta, 0.033)
		var vel := float(p["vel"])
		var ang := float(p["ang"])
		if not bool(p["posed"]):
			vel += 3.0   # the other end has just snapped: it whips down
		vel += ((tgt - ang) * 40.0 - vel * 6.0) * dt   # a small spring + damper: it swings once when the other side snaps, then rests
		ang += vel * dt
		if ang > max_ang:
			ang = max_ang   # it hits the road and bounces
			vel = -absf(vel) * 0.35
		elif ang < 0.0:
			ang = 0.0
			vel = absf(vel) * 0.3
		p["scrape"] = ang >= max_ang * 0.97
		p["vel"] = vel
		p["ang"] = ang
		var swing := wob * 0.10 * (1.0 - ang / maxf(max_ang, 0.01) * 0.6)
		var roll := -s * clampf(ang + swing, 0.0, max_ang)
		var yaw := -s * float(p["cfg"]["dir_z"]) * (0.03 + 0.09 * loose) + wob * 0.03
		br = Basis(Vector3(0, 0, 1), roll) * Basis(Vector3(0, 1, 0), yaw)
	elif kind == "hood":
		h = anchors[1]["pos"]
		var ang := stress * 0.05 * sin(float(p["t"]) * 9.0)
		if anchors[0]["dead"]:
			# a hood with a broken latch is a hinged plate: the wind lifts it, gravity closes it, it bounces off its two stops
			var hdt := minf(delta, 0.033)
			var ha := float(p.get("hang", 0.0))
			var hv := float(p.get("hvel", 0.0))
			if not bool(p.get("hopen", false)):
				p["hopen"] = true
				hv = 1.5 + spd * 0.15   # the crash itself throws it up
			hv += (spd * spd * 0.03 * (0.4 + 0.6 * loose) - 2.5 * cos(ha) - hv * 1.2) * hdt
			ha += hv * hdt
			if ha > HOOD_MAX_OPEN:
				ha = HOOD_MAX_OPEN
				hv = -absf(hv) * 0.3
			elif ha < 0.04:
				ha = 0.04
				hv = absf(hv) * 0.25 if absf(hv) > 0.2 else 0.0
			p["hang"] = ha
			p["hvel"] = hv
			ang = ha
		br = Basis(Vector3(1, 0, 0), ang if bool(p["cfg"].get("flip", false)) else -ang)   # a trunk lid is hinged at the front: it lifts the other way
	else:   # single: droops about its base with the stress
		h = anchors[0]["pos"]
		br = Basis(Vector3(0, 0, 1), float(p["cfg"]["sign"]) * lerpf(0.0, 0.8, stress * stress) + wob * 0.05)
	p["posed"] = true
	var brl: Basis = bn.inverse() * br * bn   # the turn was worked out in model axes: the same turn in the node's own axes
	node.transform = rest * Transform3D(Basis.IDENTITY, h) * Transform3D(brl, Vector3.ZERO) * Transform3D(Basis.IDENTITY, -h)
	if kind == "bar" and bool(p.get("scrape", false)) and spd > 5.0 and Time.get_ticks_msec() - int(p.get("spark_ms", 0)) > 120:
		p["spark_ms"] = Time.get_ticks_msec()   # a hanging bumper dragging on the road throws sparks
		var free_a: Dictionary = anchors[0] if anchors[0]["dead"] else anchors[1]
		CollisionSparks.burst(get_tree().current_scene, node.global_transform * (free_a["pos"] as Vector3), Vector3.UP, 0.5)


# ───────────── detach: the part becomes a RigidBody3D ─────────────

func _detach(p: Dictionary, dir: Vector3, force: float) -> void:
	if not bool(p["gone"]):
		var pm: float = float(p["cfg"]["mass"])
		lost_kg += pm
		lost_moment += (p["car_box"] as AABB).get_center() * pm
		gone_n += 1
	p["gone"] = true
	_set_shape(String(p["name"]), false)
	_on_part_gone(String(p["name"]))
	var root: Node3D = p["node"]
	var scene := get_tree().current_scene
	var meshes: Array = []
	var rel := root.global_transform.affine_inverse()
	var list: Array = root.find_children("*", "MeshInstance3D", true, false)
	if root is MeshInstance3D:
		list.append(root)
	for n in list:
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null or not mi.is_visible_in_tree():
			continue
		meshes.append({"mi": mi, "xf": rel * mi.global_transform})
	if meshes.is_empty() or scene == null:
		root.visible = false
		return
	var box := _local_box(root)
	var gt := root.global_transform
	var sc := gt.basis.get_scale().x
	var c := box.get_center()
	var rb := RigidBody3D.new()
	rb.mass = float(p["cfg"]["mass"])
	rb.collision_layer = 0   # nobody collides with it: bullets, the player and cars ignore it
	rb.collision_mask = 1    # it only falls on the world
	if _mat == null:
		_mat = PhysicsMaterial.new()
		_mat.bounce = 0.02   # was 0.25: a metal panel does not bounce like a ball
		_mat.friction = 0.35   # was 0.9: a door / hood leaned against a wall or crates and stayed standing in the air; now it slides down and lies flat
	rb.physics_material_override = _mat
	scene.add_child(rb)
	rb.global_transform = Transform3D(gt.basis.orthonormalized(), gt * c)
	for e in meshes:
		var src: MeshInstance3D = e["mi"]
		var xf: Transform3D = e["xf"]
		var m := MeshInstance3D.new()
		m.mesh = src.mesh
		for s in src.mesh.get_surface_count():
			var ov := src.get_surface_override_material(s)
			if ov != null:
				m.set_surface_override_material(s, ov)
		m.transform = Transform3D(xf.basis * sc, (xf.origin - c) * sc)
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		rb.add_child(m)
	# the shape of the part: ONE box per mesh (its box, scale baked). Building a convex hull of a dense hood / door mesh at the moment it breaks
	# froze the game for a moment (the lag when parts broke); a box costs nothing and is stable for a plate lying on the road.
	var made := 0
	for e in meshes:
		var src2: MeshInstance3D = e["mi"]
		var xf2: Transform3D = e["xf"]
		var ab2 := src2.get_aabb()
		if ab2.size.length() < 0.001:
			continue
		var tb := Transform3D(xf2.basis * sc, (xf2.origin - c) * sc)
		var bx := BoxShape3D.new()
		bx.size = (ab2.size * tb.basis.get_scale().abs()).max(Vector3.ONE * 0.04)
		var cs2 := CollisionShape3D.new()
		cs2.shape = bx
		cs2.transform = Transform3D(tb.basis.orthonormalized(), tb * ab2.get_center())
		rb.add_child(cs2)
		made += 1
	if made == 0:
		var cs := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = (box.size * sc).max(Vector3.ONE * 0.12)
		cs.shape = bs
		rb.add_child(cs)
	rb.continuous_cd = true   # a fast spinning thin part no longer tunnels through the road
	rb.set_meta("half_h", maxf(minf(box.size.x, minf(box.size.y, box.size.z)) * sc * 0.5, 0.04))
	# the 8 corners of the part's box in the body's own space + its thinnest axis: _settle_state() uses them to see if the part REALLY lies on the ground
	var corners := PackedVector3Array()
	var cmin := Vector3(INF, INF, INF)
	var cmax := Vector3(-INF, -INF, -INF)
	for e in meshes:
		var s3: MeshInstance3D = e["mi"]
		var xf3: Transform3D = e["xf"]
		var tb3 := Transform3D(xf3.basis * sc, (xf3.origin - c) * sc)
		var ab3 := s3.get_aabb()
		for ci in 8:
			var cp := tb3 * ab3.get_endpoint(ci)
			corners.append(cp)
			cmin = cmin.min(cp)
			cmax = cmax.max(cp)
	rb.set_meta("corners", corners)
	var dims := cmax - cmin
	var thin := Vector3.ZERO
	var ds := [dims.x, dims.y, dims.z]
	var smallest := minf(dims.x, minf(dims.y, dims.z))
	var biggest := maxf(dims.x, maxf(dims.y, dims.z))
	if smallest < biggest * 0.3:   # a plate (door, hood, trunk lid): it must not stay standing on its edge
		var ti := ds.find(smallest)
		thin = Vector3(1, 0, 0) if ti == 0 else (Vector3(0, 1, 0) if ti == 1 else Vector3(0, 0, 1))
	rb.set_meta("thin", thin)
	# the part starts INSIDE the body box, so it may not touch the car at first; it is thrown OUT of the car (away from its centre)
	# and only when it is clear of the body it collides with the car like everything else (before: it fell through the car for good)
	rb.add_collision_exception_with(chassis)
	rb.set_meta("exc", true)
	rb.set_meta("born", Time.get_ticks_msec())
	var kick := clampf(force * 0.006, 1.0, 6.0)   # was 1.5..12 m/s: parts shot like cannonballs
	var d := dir.normalized() if dir.length() > 0.01 else Vector3.UP
	var off: Vector3 = car.to_local(gt * c) - _body_box().get_center()
	off.y = maxf(off.y, 0.0) * 0.5 + 0.15
	var outd: Vector3 = (car.global_transform.basis * off).normalized()
	var thrown := outd * (2.5 + kick * 0.5) + d * kick * 0.4 + Vector3.UP * (1.0 + kick * 0.15) + Vector3(randf_range(-0.5, 0.5), 0.0, randf_range(-0.5, 0.5))
	var calm_k := 0.7 if String(p["kind"]) == "hood" else 1.0   # a hood / trunk lid just drops off near the car, it is not thrown far
	rb.linear_velocity = chassis.linear_velocity + thrown * calm_k
	# it tumbles around the axis across its way out (like a thrown plank), not randomly around all three axes
	var spin_axis := outd.cross(Vector3.UP)
	if spin_axis.length() < 0.1:
		spin_axis = Vector3.RIGHT
	rb.angular_velocity = (spin_axis.normalized() * randf_range(-2.5, 2.5) * (0.5 + kick * 0.15) + Vector3(randf_range(-0.6, 0.6), randf_range(-0.6, 0.6), randf_range(-0.6, 0.6))) * calm_k
	rb.linear_damp = 0.5     # air drag
	rb.angular_damp = 3.0    # the spin dies down fast, it lies still instead of rolling on
	root.visible = false
	_debris.append(rb)
	_mine.append(rb)
	while _debris.size() > MAX_DEBRIS:
		var old = _debris.pop_front()
		if is_instance_valid(old):
			(old as Node).queue_free()
	get_tree().create_timer(DEBRIS_LIFE).timeout.connect(func() -> void:
		if not is_instance_valid(rb):
			return
		var tw := rb.create_tween().set_parallel(true)   # shrinks away instead of vanishing in one frame
		for ch in rb.get_children():
			if ch is MeshInstance3D:
				tw.tween_property(ch, "scale", Vector3.ONE * 0.01, 0.8)
		tw.chain().tween_callback(rb.queue_free))


## true when the part (by its CFG name, e.g. "Driver_Door") exists on this car and is broken off (Car.gd: no door to grab when getting in / out).
func is_part_gone(pname: String) -> bool:
	for p in _parts:
		if String(p["name"]) == pname:
			return bool(p["gone"])
	return false


## Put every part back (nothing calls this yet: for the garage / respawn).
## Anything to repair: health below full, a part broken off / hanging loose.
func is_damaged() -> bool:
	if hp < max_hp - 0.01 or exploded or burning:
		return true
	for d in dent:
		if d > 0.001:
			return true
	for p in _parts:
		if p["gone"] or float(p["loose"]) > 0.0:
			return true
		for a in p["anch"]:
			if a["dead"]:
				return true
	return false


func repair() -> void:
	if car != null and car.has_method("fix_headlights"):
		car.call("fix_headlights")
	if not _replay:
		var lan = _lan()
		if lan != null and lan.has_method("send_car_repair"):
			lan.call("send_car_repair", car)
		_originated = false
		_got_remote = false
	hp = max_hp
	burning = false
	exploded = false
	_stop_fire()
	for i in 4:
		dent[i] = 0.0
		wheel_dmg[i] = 0.0
	eng_dmg = 0.0
	lost_kg = 0.0
	lost_moment = Vector3.ZERO
	gone_n = 0
	if is_instance_valid(_smoke):
		_smoke.queue_free()
	_smoke = null
	var scr: Node = car.get_node_or_null("ScrapeFx") if car != null else null
	if scr != null:
		scr.call("clear")
	if _deformer != null:
		_deformer.reset()   # the body mesh is smooth again
	_restore_shapes()   # ... and the collision shapes are as long as before
	if car != null and car.has_method("_restore_wheels"):
		car.call("_restore_wheels")
	_crumple_sync()
	for p in _parts:
		p["gone"] = false
		if p.get("sprung", false):
			p["sprung"] = false
			if String(p["name"]) == "Driver_Door" and car.has_method("set_door"):
				car.call("set_door", 0.0)
			else:
				(p["node"] as Node3D).transform = p["rest"]
		p["loose"] = 0.0
		p["posed"] = false
		for a in p["anch"]:
			a["dead"] = false
			a["load"] = 0.0
			a["wear"] = 0.0
		var node: Node3D = p["node"]
		node.visible = true
		_show_extras(String(p["name"]), true)
		p["ang"] = 0.0
		p["vel"] = 0.0
		_set_shape(String(p["name"]), true)
		if p["kind"] != "door":
			node.transform = p["rest"]
	var gl: Node = car.get_node_or_null("CarGlass") if car != null else null
	if gl != null and gl.has_method("repair"):
		gl.call("repair")   # new windows
	var ex: Node = car.get_node_or_null("ExhaustFx") if car != null else null
	if ex != null and ex.has_method("show_tubes"):
		ex.call("show_tubes")


# the box of the part's meshes in the part's own space
func _local_box(root: Node3D) -> AABB:
	var out := AABB()
	var first := true
	var rel := root.global_transform.affine_inverse()
	var list: Array = root.find_children("*", "MeshInstance3D", true, false)
	if root is MeshInstance3D:
		list.append(root)
	for n in list:
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null or not mi.visible:
			continue
		var b: AABB = (rel * mi.global_transform) * mi.get_aabb()
		if first:
			out = b
			first = false
		else:
			out = out.merge(b)
	return out


# ───────────── health / fire / explosion ─────────────

## amount of HP lost. from_blast: the damage came from an explosion that is already being shown (an RPG, or this car's own blast), so no new explosion is made.
func _lose_hp(amount: float, from_blast: bool) -> void:
	if exploded or amount <= 0.0:
		return
	hp -= amount
	var hold := false
	if hp <= 0.0 and not from_blast and not _may_explode():
		hp = 1.0   # the device that decided the hit explodes the car: the blast comes over the network (send_blast)
		hold = true
	if hp <= 0.0 and not hold:
		hp = 0.0
		if from_blast:
			exploded = true
			_stop_fire()
			_wreck()
			_start_fire(true)
		else:
			_explode()
	elif hp <= BURN_HP * (max_hp / CAR_HP) and not burning:   # (the fire threshold and its drain scale with the car's max HP)
		burning = true
		_start_fire(false)


func _tick_fire(delta: float) -> void:
	if _fire == null:
		return
	_fire_t += delta
	if _fire_light != null and is_instance_valid(_fire_light):
		_fire_light.light_energy = (6.0 if exploded else 3.0) * (0.75 + 0.25 * sin(_fire_t * 23.0) * sin(_fire_t * 7.0 + 1.0))
	if burning and not exploded and _may_explode():
		_lose_hp(BURN_DRAIN * (max_hp / CAR_HP) * delta, false)


## the car blows up (this device decided it): the same explosion as an RPG, shown to the other players too
func _explode() -> void:
	if exploded or car == null or not car.is_inside_tree():
		return
	exploded = true
	_stop_fire()
	_wreck()   # charred before the blast, so the flying parts are charred too
	var pos: Vector3 = car.global_position + car.global_transform.basis.y * 0.7
	var root := get_tree().current_scene
	ExplosionFxS.explode(root, pos, Vector3.UP, true, multiplayer.get_unique_id() if multiplayer.multiplayer_peer != null else 1, false)   # a car blast: no shock wave
	var lan = root.get_node_or_null("MainMenu/LanNet") if root != null else null
	if lan != null and lan.has_method("send_blast"):
		lan.call("send_blast", pos, Vector3.UP, true)
	_start_fire(true)


func _wreck() -> void:
	if car != null and car.has_method("set_burnt"):
		car.call("set_burnt")


func _stop_fire() -> void:
	if _fire != null and is_instance_valid(_fire):
		_fire.queue_free()
	_fire = null
	_fire_light = null
	_fire_parts.clear()


## a loop of particles on the car (flames + smoke + flickering light). big = the wreck, small = a car that only starts to burn.
func _start_fire(big: bool) -> void:
	push_warning("BREADCRUMB car: fire start")
	if car == null or not car.is_inside_tree():
		return
	_stop_fire()
	_fire = Node3D.new()
	_fire.name = "CarFire"
	car.add_child(_fire)
	var bb := _body_box()
	_fire.position = Vector3(bb.get_center().x, bb.position.y + bb.size.y * 0.85, bb.get_center().z + bb.size.z * 0.22)
	var flame := ExplosionFxS._ramp([[0.0, Color(1.0, 0.97, 0.78, 0.95)], [0.22, Color(1.0, 0.68, 0.18, 0.9)], [0.55, Color(0.92, 0.28, 0.05, 0.6)], [1.0, Color(0.22, 0.04, 0.01, 0.0)]])
	var smoke := ExplosionFxS._ramp([[0.0, Color(0.12, 0.11, 0.10, 0.7)], [0.5, Color(0.22, 0.21, 0.21, 0.5)], [1.0, Color(0.4, 0.4, 0.4, 0.0)]])
	var f := _loop(Vector2(0.9 if big else 0.45, 0.4), flame, 26 if big else 10, 0.8, 0.8, 2.4, 0.6, true, 1.1 if big else 0.6)
	var sm := _loop(Vector2(0.8, 3.0), smoke, 22 if big else 12, 4.0, 1.5, 3.5, 1.0, false, 1.6 if big else 0.8)
	_fire_parts = [f, sm]
	var embers: CPUParticles3D = ExplosionFxS.make_embers(_fire, 0.9 if big else 0.5) if int(preload("res://ui/GameSettings.gd").get_value("sky_fx")) >= 1 else null
	_fire_light = OmniLight3D.new()
	_fire_light.light_color = Color(1.0, 0.55, 0.2)
	_fire_light.omni_range = 9.0 if big else 5.0
	_fire_light.position = Vector3(0, 0.5, 0)
	_fire.add_child(_fire_light)
	_fire_t = 0.0
	if big:
		var fire := _fire
		# Timers live INSIDE the fire node: when the car / fire is freed they go with it and never call a lambda whose captures are gone
		var t_big := Timer.new()
		t_big.one_shot = true
		t_big.wait_time = FIRE_BIG_S
		t_big.autostart = true
		fire.add_child(t_big)
		t_big.timeout.connect(func() -> void:
			if fire == _fire and exploded:
				(f as CPUParticles3D).emitting = false
				if is_instance_valid(embers):
					embers.emitting = false
				if _fire_light != null and is_instance_valid(_fire_light):
					_fire_light.queue_free()
					_fire_light = null)
		var t_smoke := Timer.new()
		t_smoke.one_shot = true
		t_smoke.wait_time = FIRE_SMOKE_S
		t_smoke.autostart = true
		fire.add_child(t_smoke)
		t_smoke.timeout.connect(func() -> void:
			if fire == _fire:
				_stop_fire())


func _loop(sc: Vector2, ramp: Gradient, count: int, life: float, vmin: float, vmax: float, spread_k: float, add: bool, radius: float) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.amount = count
	p.lifetime = life
	p.local_coords = false
	p.direction = Vector3.UP
	p.spread = 25.0 * spread_k
	p.initial_velocity_min = vmin * 0.5
	p.initial_velocity_max = vmax * 0.6
	p.gravity = Vector3(0.0 if add else 0.7, 1.0 if not add else 2.0, 0.0 if add else 0.25)   # the smoke leans with the wind
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = radius
	p.randomness = 0.7
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, sc.x))
	curve.add_point(Vector2(1.0, sc.y))
	p.scale_amount_curve = curve
	p.angle_min = -14.0 if add else -180.0   # flames stay upright (a tongue), smoke tumbles
	p.angle_max = 14.0 if add else 180.0
	p.color_ramp = ramp
	var quad := QuadMesh.new()
	quad.size = Vector2(1.1, 1.65) if add else Vector2.ONE * 2.2
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if add:
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.vertex_color_use_as_albedo = true
	m.albedo_texture = ExplosionFxS._flame_texture() if add else ExplosionFxS._blob_texture()
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.billboard_keep_scale = true
	m.particles_anim_h_frames = 1
	m.particles_anim_v_frames = 1
	m.particles_anim_loop = false
	quad.material = m
	p.mesh = quad
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_fire.add_child(p)
	p.emitting = true
	return p


# ───────────── helpers ─────────────

## The rear step carries the stub tailpipes of the Nissan (its glb has none): when the step is gone they go with it.
func _on_part_gone(pname: String) -> void:
	_show_extras(pname, false)
	if pname != "Part_StepR" or car == null:
		return
	var ex: Node = car.get_node_or_null("ExhaustFx")
	if ex != null and ex.has_method("hide_tubes"):
		ex.call("hide_tubes")


## Safety net: if a broken part ended up UNDER the road (it was pushed in by the crash or tunnelled), lift it back onto the surface.
func _keep_debris_above_ground() -> void:
	if _mine.is_empty() or not is_inside_tree():
		return
	var space := get_viewport().world_3d.direct_space_state
	var i := _mine.size() - 1
	while i >= 0:
		var rb = _mine[i]
		if not is_instance_valid(rb):
			_mine.remove_at(i)
		else:
			var body := rb as RigidBody3D
			if not body.freeze:
				_stabilise_debris(body, space)
		i -= 1


## Keeps one broken part calm: caps its speed, fixes it only if it is REALLY under the road, and freezes it once it lies still
## (before: every physics step it was teleported up by a ray that could hit a roof / bridge / car above it, so parts bobbed, flew and fell again).
func _stabilise_debris(body: RigidBody3D, space: PhysicsDirectSpaceState3D) -> void:
	var dt := get_physics_process_delta_time()
	var age := float(Time.get_ticks_msec() - int(body.get_meta("born", 0))) / 1000.0
	if body.linear_velocity.length() > DEBRIS_MAX_SPEED:
		body.linear_velocity = body.linear_velocity.normalized() * DEBRIS_MAX_SPEED
	if body.angular_velocity.length() > DEBRIS_MAX_SPIN:
		body.angular_velocity = body.angular_velocity.normalized() * DEBRIS_MAX_SPIN
	var c := body.global_position
	var half := float(body.get_meta("half_h", 0.1))
	var skip: Array[RID] = [body.get_rid()]
	if chassis != null:
		skip.append(chassis.get_rid())
	# 1) only if the part's centre is below a STATIC surface that is just above it: lift it onto that surface
	var q := PhysicsRayQueryParameters3D.create(c + Vector3.UP * 0.5, c - Vector3.UP * 0.05, 1, skip)
	var hit := space.intersect_ray(q)
	if not hit.is_empty():
		var col = hit.get("collider")
		if not (col is RigidBody3D or col is CharacterBody3D) and (hit["normal"] as Vector3).y > 0.6:
			var gy: float = (hit["position"] as Vector3).y
			if gy - c.y > 0.02:
				body.global_position.y = gy + half
				if body.linear_velocity.y < 0.0:
					body.linear_velocity.y = 0.0
	# 2) lying still: look (every 0.3 s) if it REALLY lies on the ground. A part that hangs in the air (leans on a wall / crates / a pole, or sleeps on
	# something that drove away) or stands on its edge is pushed again; after a few tries it fades away. Only a part flat on STATIC ground is frozen.
	if body.linear_velocity.length() < 0.4 and body.angular_velocity.length() < 0.9:
		body.set_meta("calm", float(body.get_meta("calm", 0.0)) + dt)
	else:
		body.set_meta("calm", 0.0)
	var calm := float(body.get_meta("calm", 0.0))
	if (age > 1.0 and calm > 0.3) or (age > 9.0 and body.linear_velocity.length() < 1.5):
		var chk := float(body.get_meta("chk", 0.0)) - dt
		if chk > 0.0:
			body.set_meta("chk", chk)
			return
		body.set_meta("chk", 0.3)
		var st := _settle_state(body, space, skip)
		if st == 1 or st == 2:
			_unstick(body, st)
		elif st == 0 and (calm > 0.7 or age > 9.0):
			body.linear_velocity = Vector3.ZERO
			body.angular_velocity = Vector3.ZERO
			body.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
			body.freeze = true


## 0 = lies flat on static ground, 3 = lies on something that can move (a car roof: never frozen), 1 = hangs in the air, 2 = stands on its edge.
func _settle_state(body: RigidBody3D, space: PhysicsDirectSpaceState3D, skip: Array[RID]) -> int:
	var corners: PackedVector3Array = body.get_meta("corners", PackedVector3Array())
	if corners.is_empty():
		return 0
	var gt := body.global_transform
	var low := Vector3.ZERO
	var low_y := INF
	for v in corners:
		var w := gt * v
		if w.y < low_y:
			low_y = w.y
			low = w
	var q := PhysicsRayQueryParameters3D.create(Vector3(low.x, low.y + 0.4, low.z), Vector3(low.x, low.y - 3.0, low.z), 1, skip)
	var hit := space.intersect_ray(q)
	if hit.is_empty() or low_y - float((hit["position"] as Vector3).y) > 0.3:
		return 1   # nothing under its lowest point: it is held up by a wall / pole / crate edge
	var thin: Vector3 = body.get_meta("thin", Vector3.ZERO)
	if thin != Vector3.ZERO and absf((gt.basis * thin).normalized().y) < 0.6:
		return 2
	var col = hit.get("collider")
	if col is RigidBody3D or col is CharacterBody3D:
		return 3
	return 0


func _unstick(body: RigidBody3D, st: int) -> void:
	var n := int(body.get_meta("unstick", 0)) + 1
	body.set_meta("unstick", n)
	if n > 5:
		_fade_debris(body)   # it does not settle: it shrinks away instead of floating
		return
	body.sleeping = false
	body.set_meta("calm", 0.0)
	var side := Vector3(randf_range(-1.0, 1.0), 0.0, randf_range(-1.0, 1.0)).normalized()
	body.apply_central_impulse((side * 0.7 + Vector3.UP * 0.15) * body.mass)
	if st == 2:   # tip a plate that stands on its edge over onto its flat side
		var thin: Vector3 = body.get_meta("thin", Vector3.UP)
		var nrm := (body.global_transform.basis * thin).normalized()
		var ax := nrm.cross(Vector3.UP if nrm.y >= 0.0 else Vector3.DOWN)
		if ax.length() < 0.05:
			ax = Vector3.RIGHT
		body.apply_torque_impulse(ax.normalized() * body.mass * 0.5)
	else:
		body.apply_torque_impulse(Vector3(randf_range(-1.0, 1.0), 0.0, randf_range(-1.0, 1.0)) * body.mass * 0.15)


func _fade_debris(body: RigidBody3D) -> void:
	if bool(body.get_meta("fading", false)):
		return
	body.set_meta("fading", true)
	var tw := body.create_tween().set_parallel(true)
	for ch in body.get_children():
		if ch is MeshInstance3D:
			tw.tween_property(ch, "scale", Vector3.ONE * 0.01, 0.6)
	tw.chain().tween_callback(body.queue_free)


## Switch the part's own collision shape on the chassis (made in Car._add_part_shapes) on / off. Deferred: this runs from physics callbacks.
func _set_shape(pname: String, on: bool) -> void:
	if chassis == null:
		return
	var shapes: Dictionary = chassis.get_meta("part_shapes", {})
	var cs := shapes.get(pname) as CollisionShape3D
	if cs != null and is_instance_valid(cs):
		cs.set_deferred("disabled", not on)


## the car's body box in car space (Car._build_collision stores it on the chassis)
func _body_box() -> AABB:
	if chassis != null and chassis.has_meta("body_box"):
		return chassis.get_meta("body_box") as AABB
	return AABB(Vector3(-0.9, 0.3, -2.25), Vector3(1.8, 1.08, 4.5))


## A bullet that touched the chassis at world_pos: true when it hit the HOLE of a broken door (nothing is there any more), so the
## bullet flies on and can hit the driver (Bullet.gd asks this). Works for EVERY door that has "hole": true in CFG (driver, passenger, Supra DoorRF);
## a broken spoiler is also kind "door" but leaves no hole, so it is not flagged.
func bullet_passes(world_pos: Vector3, dir: Vector3 = Vector3.ZERO) -> bool:
	var lp := car.global_transform.affine_inverse() * world_pos
	for p in _parts:
		if p["gone"] and bool((p["cfg"] as Dictionary).get("hole", false)) and (p["car_box"] as AABB).grow(0.12).has_point(lp):
			return true
	return false


# ───────────── network: hits decided on another device are replayed here ─────────────

func _lan() -> Node:
	var root := get_tree().current_scene if is_inside_tree() else null
	return root.get_node_or_null("MainMenu/LanNet") if root != null else null


## Who burns the car down and explodes it: the device that decided the hits; with no network event at all (RPG only), the host / offline player.
func _may_explode() -> bool:
	if _originated:
		return true
	if _got_remote:
		return false
	return multiplayer.is_server()


## Called by the shooter's device when its bullet hit this car (WeaponShooting): this device now decides the explosion.
func net_origin() -> void:
	_originated = true


func net_bullet(world_pos: Vector3, dir: Vector3, wid: String, sniper: bool) -> void:
	_got_remote = true
	_replay = true
	bullet_hit(world_pos, dir, wid, sniper)
	if chassis != null and chassis.has_meta("car_glass"):
		var cgl = chassis.get_meta("car_glass")
		if cgl != null and is_instance_valid(cgl):
			cgl.call("bullet_hit", world_pos, dir, wid, sniper)
	_replay = false


func net_crash(hp_loss: float, poss: PackedVector3Array, dir: Vector3, forces: PackedFloat32Array) -> void:
	_got_remote = true
	_replay = true
	_lose_hp(hp_loss, false)
	for i in poss.size():
		_hit_world(poss[i], dir, forces[i])
		_crumple_add(poss[i], forces[i], dir)
	_crush_from_forces(poss, forces, dir)
	_replay = false


func net_repair() -> void:
	_replay = true
	if car != null and bool(car.get("_burnt")) and car.has_method("repair_wreck"):
		car.call("repair_wreck")
	else:
		if car != null and car.has_method("_fix_tyres"):
			car.call("_fix_tyres")
		repair()
	_replay = false
	_originated = false
	_got_remote = false


## a hit of another device is about to be replayed here (helicopter gun): this device does not decide the explosion
func net_origin_remote() -> void:
	_got_remote = true


## State for a newcomer: [hp, exploded, burning, [gone part names], [flat tyre indexes], [glass stages]]. Empty = nothing to send.
func net_snapshot() -> Array:
	if not is_damaged() and not (car != null and bool(car.get("_burnt"))):
		var gl0: Node = car.get_node_or_null("CarGlass") if car != null else null
		if gl0 == null or not gl0.has_method("net_stages") or (gl0.call("net_stages") as Array).is_empty():
			return []
	var gone: Array = []
	for p in _parts:
		if bool(p["gone"]):
			gone.append(String(p["name"]))
	var flat: Array = []
	var fo = car.get("_flat_on") if car != null else null
	if fo is Array:
		for i in 4:
			if bool((fo as Array)[i]):
				flat.append(i)
	var stages: Array = []
	var gl: Node = car.get_node_or_null("CarGlass") if car != null else null
	if gl != null and gl.has_method("net_stages"):
		stages = gl.call("net_stages")
	return [hp, exploded, burning, gone, flat, stages, net_dent()]


func net_apply_snapshot(a: Array) -> void:
	if a.size() < 6:
		return
	_got_remote = true
	_replay = true
	for p in _parts:
		if (a[3] as Array).has(String(p["name"])) and not bool(p["gone"]):
			p["gone"] = true   # silently: no flying debris for a part that broke before this player came
			(p["node"] as Node3D).visible = false
			_set_shape(String(p["name"]), false)
			_on_part_gone(String(p["name"]))
	hp = float(a[0])
	if bool(a[1]) and not exploded:
		exploded = true
		_wreck()
		_start_fire(true)
	elif bool(a[2]) and not burning:
		burning = true
		_start_fire(false)
	if car != null and car.has_method("tyre_shot"):
		for i in (a[4] as Array):
			car.call("tyre_shot", int(i), true)
	var gl: Node = car.get_node_or_null("CarGlass") if car != null else null
	if gl != null and gl.has_method("net_apply_stages"):
		gl.call("net_apply_stages", a[5])
	if a.size() >= 7:
		net_apply_dent(a[6] as Array)
	_replay = false
