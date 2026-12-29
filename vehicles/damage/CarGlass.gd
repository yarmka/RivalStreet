class_name CarGlass
extends Node
## Realistic window damage for EVERY car (player cars + traffic cars). Each window pane breaks on its own.
##
## How it works
##  - Most car models have ONE glass mesh for all the windows (windscreen + side + rear together). The first time a bullet / blast
##    touches the car, the glass surfaces are cut into separate PANES (triangles that share an edge = one pane; measured on every
##    model of the game: this gives one pane per window, a double layer window stays one pane or two panes that break together).
##    The cut is cached per mesh, so the next car of the same model pays nothing. A car nobody shoots costs nothing at all.
##  - Pane stages: 0 whole -> 1 cracked all over (a web of cracks, ONLY on this pane) -> 2 shattered (shards fly, the pane is gone).
##  - A bullet adds a crack at the exact spot on the pane it touched. Enough hits on the SAME pane spread the web over that pane,
##    more hits shatter that pane. Heavy shots (sniper, rocket) crack a pane at once and shatter it with the next hit.
##  - An RPG blast shatters the panes near it and cracks the ones further away.
##  - A shattered pane is a hole: Bullet.gd asks bullet_passes() and the bullet flies on through the empty window frame.
## The metadata "car_glass" on the collider tells WeaponController / Bullet that the car has this component.
## Use: CarGlass.attach(car_node, model_node, collider_body)

const GLASS_MATS := ["Material_699", "Window", "Material.001", "Glass", "GlassClear"]   # glass material names (same list as GlassTint + the clear layer of the Supra)
const HEAVY := 150.0            # one bullet at least this strong (sniper, rocket) cracks the pane at once, the next one shatters it
const CRACK_ALL := 240.0        # load from lighter guns on ONE pane that spreads the cracks over the whole pane ...
const SHATTER_MORE := 200.0     # ... and this much more shatters the pane
const BLAST_R := 9.0            # m: an RPG blast hurts every pane closer than this
const BLAST_SHATTER_R := 6.0    # m: panes closer than this are blown out, the ones further only crack
const CRACK_TEX := 192          # px of one crack picture (drawn by code, a new one for every bullet)
const CRACK_MERGE := 0.05       # m: a bullet this close to an older crack adds nothing
const MAX_CRACKS_PANE := 40     # cracks kept per pane (the oldest go first)
const CRASH_MIN_LOAD := 120.0     # crash load (CarDamage CRASH_GAIN scale) on a pane below which nothing happens at all
const CRASH_REACH_MIN := 1.1     # m: how far from the impact a window still feels a LIGHT crash ...
const CRASH_REACH_MAX := 3.6     # ... and a very hard one (the whole car shakes: far panes crack too)
const CRASH_WEB := 520.0         # load on one pane that spreads the cracks over the whole pane
const CRASH_SHATTER := 1400.0     # load on one pane that blows it out at once (a cracked pane needs half of it)
const LAMP_WORDS := ["lamp", "headlight", "head_light", "taillight", "tail_light", "tail_lamp", "foglight", "fog_light", "light", "drl", "blinker", "indicator", "signal", "brake", "red_glass", "redglass", "glassred"]   # head / tail lamps never break: no cracks, no shards (their glass is left alone)
const LAMP_END := 0.38          # a small pane further than this share of the car length from its middle is a lamp too (models whose lamp glass has no lamp name)
const LAMP_MAX_SIZE := 0.9      # m: ... and only if it is smaller than this (a window is bigger)
const TWIN_DIST := 0.12         # m: two panes whose centres are this close are the same window (inner layer / clear layer) and break together

static var _cache: Dictionary = {}   # "mesh id:surface" -> Array of pane definitions (shared by every car of the same model)
static var _hidden_mat: StandardMaterial3D

var host: Node3D
var model: Node3D
var _prepared := false
var _srcs: Array = []     # the original glass surfaces that were hidden: {"mi", "s", "prev", "node", "vis"}
var _panes: Array = []    # {"mi", "def", "stage", "dmg", "cracks", "twins", "primary"}


static func attach(h: Node3D, m: Node3D, collider: CollisionObject3D) -> CarGlass:
	if h == null or m == null or collider == null:
		return null
	var g := CarGlass.new()
	g.name = "CarGlass"
	g.host = h
	g.model = m
	h.add_child(g)
	collider.set_meta("car_glass", g)
	return g


# ───────────── hits ─────────────

## A bullet touched the car at world_pos (WeaponController._resolve_shot). Only the pane it really touched takes damage.
func bullet_hit(world_pos: Vector3, dir: Vector3, wid: String = "", sniper: bool = false) -> void:
	var f := float(CarDamage.FORCE.get(wid, CarDamage.FORCE_DEFAULT))
	if sniper:
		f = maxf(f, float(CarDamage.FORCE["sniper"]))
	_hit(world_pos, dir, f)


## RPG blast (Car.blast_hit / TrafficCar.blast_hit): close panes are blown out, far ones crack. Each pane decides by ITS OWN distance.
func blast(blast_pos: Vector3, _k: float = 1.0) -> void:
	_prepare()
	for p in _panes:
		if not p["primary"] or int(p["stage"]) >= 2:
			continue
		var mi := p["mi"] as MeshInstance3D
		if not is_instance_valid(mi):
			continue
		var c := _pane_box(p).get_center()
		var dd := c.distance_to(blast_pos)
		if dd > BLAST_R:
			continue
		if dd <= BLAST_SHATTER_R or int(p["stage"]) == 1:
			_shatter(p, (c - blast_pos).normalized())
		else:
			_spread(p)


## true when the bullet that touched the car at world_pos went through a SHATTERED pane (the window frame is empty there),
## so Bullet.gd lets it fly on to the driver.
func bullet_passes(world_pos: Vector3, dir: Vector3 = Vector3.ZERO) -> bool:
	if not _prepared or dir.length() < 0.01:
		return false
	var d := dir.normalized()
	var a := world_pos - d * 0.35
	var b := world_pos + d * 0.5
	for p in _panes:
		if int(p["stage"]) < 2 or not p["primary"]:
			continue
		var mi := p["mi"] as MeshInstance3D
		if not is_instance_valid(mi):
			continue
		var inv := mi.global_transform.affine_inverse()
		if not (p["def"]["tm"] as TriangleMesh).intersect_segment(inv * a, inv * b).is_empty():
			return true
	return false


## new glass (the car was repaired / respawned): panes and cracks go, the original glass comes back
func repair() -> void:
	if not _prepared:
		return
	for p in _panes:
		var mi := p["mi"] as MeshInstance3D
		if is_instance_valid(mi):
			mi.queue_free()   # the cracks are its children
	_panes.clear()
	for r in _srcs:
		var smi := r["mi"] as MeshInstance3D
		if not is_instance_valid(smi):
			continue
		if bool(r["node"]):
			smi.visible = bool(r["vis"])
		else:
			smi.set_surface_override_material(int(r["s"]), r["prev"] as Material)
	_srcs.clear()
	_prepared = false


## A CRASH (CarDamage._crumple_add, one contact: world position + its share of the crash load). The harder the hit and the closer the pane,
## the more and the bigger the cracks: a light bump only chips a few star cracks at the impact, a hard one webs the whole pane, a very hard one
## (or a second hard one on an already cracked pane) blows the pane out. Panes far from the impact feel less, a huge hit still reaches them.
func crash_hit(world_pos: Vector3, dir: Vector3, force: float) -> void:
	if force < CRASH_MIN_LOAD:
		return
	_prepare()
	var k := clampf(force / 1400.0, 0.0, 1.0)
	var reach := lerpf(CRASH_REACH_MIN, CRASH_REACH_MAX, k)
	for p in _panes:
		if not p["primary"] or int(p["stage"]) >= 2:
			continue
		var mi := p["mi"] as MeshInstance3D
		if not is_instance_valid(mi) or not mi.is_visible_in_tree():
			continue
		var box := _pane_box(p)
		var dd := world_pos.distance_to(world_pos.clamp(box.position, box.end))   # distance to the pane itself (a big windscreen is "near" along its whole size)
		if dd >= reach:
			continue
		var eff := force * pow(1.0 - dd / reach, 1.4)
		if eff < CRASH_MIN_LOAD * 0.5:
			continue
		p["dmg"] = float(p["dmg"]) + eff
		var stage := int(p["stage"])
		if eff >= CRASH_SHATTER or (stage == 1 and (eff >= CRASH_SHATTER * 0.5 or float(p["dmg"]) >= CRASH_SHATTER * 0.7)):
			_shatter(p, dir if dir.length() > 0.01 else Vector3.UP)
			continue
		if stage == 0:
			var cnt := clampi(int(eff / 70.0), 1, 7)
			var sz_k := clampf(eff / 650.0, 0.0, 1.0)
			_crack_near(p, world_pos, cnt, clampf(0.45 + eff / 600.0, 0.5, 1.0), lerpf(0.5, 1.15, sz_k))
		if int(p["stage"]) == 0 and (eff >= CRASH_WEB or float(p["dmg"]) >= CRASH_WEB * 1.4):
			_spread(p)


## `count` cracks on THIS pane as close as possible to `near` (world): the nearest of a few random spots on the real glass, spread apart.
func _crack_near(p: Dictionary, near: Vector3, count: int, strength: float, size: float) -> void:
	var mi := p["mi"] as MeshInstance3D
	var def: Dictionary = p["def"]
	var cum: Array = def["cum"]
	var faces: PackedVector3Array = def["faces"]
	if not is_instance_valid(mi) or cum.is_empty() or float(def["area"]) <= 0.0:
		return
	var gt := mi.global_transform
	var centre: Vector3 = host.global_transform * Vector3(0.0, 0.9, 0.0) if host != null else gt.origin
	var cand: Array = []   # [distance, world pos, world normal]
	for _i in 36:
		var r := randf() * float(cum[cum.size() - 1])
		var fi := 0
		while fi < cum.size() - 1 and float(cum[fi]) < r:
			fi += 1
		var u := randf()
		var v := randf()
		if u + v > 1.0:
			u = 1.0 - u
			v = 1.0 - v
		var p0 := faces[fi * 3]
		var wp: Vector3 = gt * (p0 + (faces[fi * 3 + 1] - p0) * u + (faces[fi * 3 + 2] - p0) * v)
		var wn: Vector3 = (gt.basis * (faces[fi * 3 + 1] - p0).cross(faces[fi * 3 + 2] - p0)).normalized()
		if wn.dot(wp - centre) < 0.0:
			wn = -wn   # facing out of the car
		cand.append([wp.distance_to(near), wp, wn])
	cand.sort_custom(func(a, b) -> bool: return float(a[0]) < float(b[0]))
	var placed: Array[Vector3] = []
	for c in cand:
		if placed.size() >= count:
			break
		var cp: Vector3 = c[1]
		var far_enough := true
		for q in placed:
			if q.distance_to(cp) < size * 0.55:
				far_enough = false
				break
		if not far_enough:
			continue
		placed.append(cp)
		_place_crack(p, cp, c[2], strength, false, size * randf_range(0.85, 1.2))


func _hit(world_pos: Vector3, dir: Vector3, force: float) -> void:
	if dir.length() < 0.01:
		return
	_prepare()
	var d := dir.normalized()
	var a := world_pos - d * 0.35
	var b := world_pos + d * 0.5
	var best_p: Dictionary = {}
	var best_pos := Vector3.ZERO
	var best_n := Vector3.UP
	var best_dist := INF
	for p in _panes:
		if not p["primary"] or int(p["stage"]) >= 2:
			continue
		var mi := p["mi"] as MeshInstance3D
		if not is_instance_valid(mi) or not mi.is_visible_in_tree():
			continue
		var gt := mi.global_transform
		var h: Dictionary = (p["def"]["tm"] as TriangleMesh).intersect_segment(gt.affine_inverse() * a, gt.affine_inverse() * b)
		if h.is_empty():
			continue
		var wp: Vector3 = gt * (h["position"] as Vector3)
		var dist := wp.distance_to(world_pos)
		if dist < best_dist:
			best_dist = dist
			best_p = p
			best_pos = wp
			best_n = (gt.basis * (h["normal"] as Vector3)).normalized()
	if best_p.is_empty():
		return   # the bullet touched the body, not a window: the glass stays as it is
	var n := best_n
	if n.dot(d) > 0.0:
		n = -n   # the crack faces the shooter
	best_p["dmg"] = float(best_p["dmg"]) + force
	var heavy := force >= HEAVY
	if int(best_p["stage"]) == 1 and (heavy or float(best_p["dmg"]) >= SHATTER_MORE):
		_shatter(best_p, d)   # this pane was already cracked all over and got hit again: it collapses into pieces
		return
	_place_crack(best_p, best_pos, n, clampf(force / 220.0, 0.0, 1.0), true, 0.0)   # a crack at the exact spot: small for a pistol, big for a sniper
	if int(best_p["stage"]) == 0 and (heavy or float(best_p["dmg"]) >= CRACK_ALL):
		_spread(best_p)


# ───────────── cutting the glass into panes ─────────────

func _prepare() -> void:
	if _prepared or model == null:
		return
	_prepared = true
	var found := _find_surfaces(model, false)
	if found.is_empty():
		found = _find_surfaces(model, true)   # no known glass material name: look for glass-like meshes by their node names
	found = found.filter(func(f) -> bool: return not _lamp_surface(f["mi"] as MeshInstance3D, int(f["s"])))   # lamps are not windows
	var by_mi := {}
	for f in found:
		by_mi[f["mi"]] = int(by_mi.get(f["mi"], 0)) + 1
	var car_box := _model_box()
	for f in found:
		var mi := f["mi"] as MeshInstance3D
		var s := int(f["s"])
		var defs := _split_surface(mi.mesh, s)
		if defs.is_empty() or mi.get_parent() == null:
			continue
		var mat := mi.get_active_material(s)   # the car's own material (tint from the garage included)
		for d in defs:
			var pmi := MeshInstance3D.new()
			pmi.name = "GlassPane%d" % _panes.size()
			pmi.mesh = d["mesh"] as Mesh
			pmi.set_surface_override_material(0, mat)
			pmi.cast_shadow = mi.cast_shadow
			pmi.visible = mi.visible
			pmi.set_meta("glass_pane", true)
			var lamp_pane := _lamp_pane(d, mi, car_box)
			if int(by_mi[mi]) < mi.mesh.get_surface_count():
				# the glass is only ONE surface of a bigger mesh (e.g. the Challenger's door = ONE MeshInstance3D with several surfaces): the pane becomes
				# a CHILD of that mesh. As a sibling (before) it stayed in the air at the closed-door place when the door opened, swung or broke off.
				mi.add_child(pmi)
				pmi.transform = Transform3D.IDENTITY
			else:
				mi.get_parent().add_child(pmi)
				pmi.transform = mi.transform   # same parent + same transform: it rides with the door / the body tilt like the original glass
			if lamp_pane:
				continue   # drawn as before, but it is not a pane that can crack or shatter
			_panes.append({"mi": pmi, "def": d, "stage": 0, "dmg": 0.0, "cracks": [], "twins": [], "primary": true})
		_srcs.append({"mi": mi, "s": s, "prev": mi.get_surface_override_material(s), "node": int(by_mi[mi]) >= mi.mesh.get_surface_count(), "vis": mi.visible})
	for r in _srcs:   # only now hide the originals (the panes above copied their visibility first)
		var smi := r["mi"] as MeshInstance3D
		if bool(r["node"]):
			smi.visible = false
		else:
			smi.set_surface_override_material(int(r["s"]), _invisible())
	# panes of the same window (inner + outer layer, tinted + clear layer) break together: the first is the "primary", the rest follow it
	for i in _panes.size():
		var p: Dictionary = _panes[i]
		if not p["primary"]:
			continue
		var bi := _pane_box(p)
		for j in range(i + 1, _panes.size()):
			var q: Dictionary = _panes[j]
			if not q["primary"]:
				continue
			var bj := _pane_box(q)
			var li := bi.size.length()
			if bi.get_center().distance_to(bj.get_center()) < TWIN_DIST and absf(li - bj.size.length()) < 0.25 * li:
				q["primary"] = false
				(p["twins"] as Array).append(q)


## true when this glass surface belongs to a head / tail lamp (by the node names up to the model root, or the material name)
func _lamp_surface(mi: MeshInstance3D, s: int) -> bool:
	var names: Array[String] = []
	var n: Node = mi
	while n != null and n != model:
		names.append(String(n.name).to_lower())
		n = n.get_parent()
	var mat: Material = mi.mesh.surface_get_material(s) if mi.mesh != null else null
	if mat != null:
		names.append(String(mat.resource_name).to_lower())
	for nm in names:
		if nm.contains("sky"):
			continue
		for w in LAMP_WORDS:
			if nm.contains(w):
				return true
	return false


## the box of the whole car model in the host's space (to know where its ends are)
func _model_box() -> AABB:
	var box := AABB()
	var first := true
	var inv := host.global_transform.affine_inverse() if host != null else Transform3D.IDENTITY
	for n in model.find_children("*", "MeshInstance3D", true, false):
		var m := n as MeshInstance3D
		if m == null or m.mesh == null:
			continue
		var b: AABB = inv * m.global_transform * m.get_aabb()
		if first:
			box = b
			first = false
		else:
			box = box.merge(b)
	return box


## a small pane at the very front / rear of the car = a lamp lens (its mesh had no lamp name)
func _lamp_pane(def: Dictionary, mi: MeshInstance3D, car_box: AABB) -> bool:
	if car_box.size.z <= 0.5:
		return false
	var inv := host.global_transform.affine_inverse() if host != null else Transform3D.IDENTITY
	var b: AABB = inv * mi.global_transform * (def["aabb"] as AABB)
	var mid_z := car_box.position.z + car_box.size.z * 0.5
	return absf(b.get_center().z - mid_z) > car_box.size.z * LAMP_END and b.size.length() < LAMP_MAX_SIZE * 1.5 and maxf(b.size.x, maxf(b.size.y, b.size.z)) < LAMP_MAX_SIZE


func _pane_box(p: Dictionary) -> AABB:
	return (p["mi"] as MeshInstance3D).global_transform * (p["def"]["aabb"] as AABB)


static func _invisible() -> StandardMaterial3D:
	if _hidden_mat == null:
		_hidden_mat = StandardMaterial3D.new()
		_hidden_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_hidden_mat.albedo_color = Color(1, 1, 1, 0)
		_hidden_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return _hidden_mat


static func _find_surfaces(root: Node, by_name: bool) -> Array:
	var out: Array = []
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null or bool(mi.get_meta("glass_pane", false)) or _in_dashboard(mi):
			continue
		for s in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(s) as BaseMaterial3D
			if src == null:
				continue
			var ok := _glass_mat(String(src.resource_name))
			if by_name and not ok:
				ok = src.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED and _glassy_name(mi)
			if ok:
				out.append({"mi": mi, "s": s})
	return out


static func _glass_mat(nm: String) -> bool:
	return GLASS_MATS.has(nm) or (nm.begins_with("Glass_") and nm.substr(6).is_valid_int())   # traffic cars: Glass_0 .. Glass_8


static func _glassy_name(n: Node) -> bool:
	var nm := String(n.name).to_lower()
	var par := n.get_parent()
	if par != null:
		nm += " " + String(par.name).to_lower()
	if not (nm.contains("glass") or nm.contains("window")):
		return false
	for bad in ["head", "tail", "light", "lamp", "red", "amber"]:
		if nm.contains(bad):
			return false
	return true


static func _in_dashboard(n: Node) -> bool:
	var p := n
	while p != null:
		if String(p.name).begins_with("Dashboard"):
			return true
		p = p.get_parent()
	return false


## Cuts one surface into panes: triangles that share an edge form one pane.
## Returns [{"mesh": ArrayMesh, "tm": TriangleMesh, "faces", "cum", "area", "aabb"}], cached per mesh + surface.
static func _split_surface(mesh: Mesh, s: int) -> Array:
	var key := "%d:%d" % [mesh.get_instance_id(), s]
	if _cache.has(key):
		return _cache[key]
	var out: Array = []
	_cache[key] = out
	if MeshSafe.prim(mesh, s) != Mesh.PRIMITIVE_TRIANGLES:
		return out
	var arr := mesh.surface_get_arrays(s)
	var vv: Variant = arr[Mesh.ARRAY_VERTEX]
	if not (vv is PackedVector3Array) or (vv as PackedVector3Array).size() < 3:
		return out
	var vs: PackedVector3Array = vv
	var nv: Variant = arr[Mesh.ARRAY_NORMAL]
	var has_n := nv is PackedVector3Array and (nv as PackedVector3Array).size() == vs.size()
	var uvv: Variant = arr[Mesh.ARRAY_TEX_UV]
	var has_uv := uvv is PackedVector2Array and (uvv as PackedVector2Array).size() == vs.size()
	var iv: Variant = arr[Mesh.ARRAY_INDEX]
	var tv := PackedInt32Array()
	if iv is PackedInt32Array and (iv as PackedInt32Array).size() >= 3:
		tv = iv
	else:
		tv.resize(vs.size() - vs.size() % 3)
		for i in tv.size():
			tv[i] = i
	# vertices at the same place (the mesh splits them for normals / uvs) count as ONE vertex
	var q := maxf(mesh.get_aabb().size.length() * 0.00002, 0.000001)
	var weld := {}
	var wid := PackedInt32Array()
	wid.resize(vs.size())
	for i in vs.size():
		var p := vs[i]
		var k := Vector3i(roundi(p.x / q), roundi(p.y / q), roundi(p.z / q))
		if weld.has(k):
			wid[i] = int(weld[k])
		else:
			var nid := weld.size()
			weld[k] = nid
			wid[i] = nid
	var tcount := tv.size() / 3
	var tn: Array[Vector3] = []
	tn.resize(tcount)
	var par: Array[int] = []
	par.resize(tcount)
	for t in tcount:
		par[t] = t
		var a := vs[tv[t * 3]]
		tn[t] = (vs[tv[t * 3 + 1]] - a).cross(vs[tv[t * 3 + 2]] - a).normalized()
	var edges := {}
	for t in tcount:
		for e in 3:
			var wa := wid[tv[t * 3 + e]]
			var wb := wid[tv[t * 3 + (e + 1) % 3]]
			if wa == wb:
				continue
			var ek := (mini(wa, wb) << 32) | maxi(wa, wb)
			if not edges.has(ek):
				edges[ek] = t
				continue
			var ru := int(edges[ek])
			while par[ru] != ru:
				par[ru] = par[par[ru]]
				ru = par[ru]
			var rt := t
			while par[rt] != rt:
				par[rt] = par[par[rt]]
				rt = par[rt]
			if ru != rt:
				par[ru] = rt
	var groups := {}
	for t in tcount:
		var r := t
		while par[r] != r:
			par[r] = par[par[r]]
			r = par[r]
		if not groups.has(r):
			groups[r] = []
		(groups[r] as Array).append(t)
	for r in groups:
		var pv := PackedVector3Array()
		var pn := PackedVector3Array()
		var pu := PackedVector2Array()
		for t in (groups[r] as Array):
			for e in 3:
				var vi := tv[t * 3 + e]
				pv.append(vs[vi])
				pn.append((nv as PackedVector3Array)[vi] if has_n else tn[t])
				if has_uv:
					pu.append((uvv as PackedVector2Array)[vi])
		var ar: Array = []
		ar.resize(Mesh.ARRAY_MAX)
		ar[Mesh.ARRAY_VERTEX] = pv
		ar[Mesh.ARRAY_NORMAL] = pn
		if has_uv:
			ar[Mesh.ARRAY_TEX_UV] = pu
		var am := ArrayMesh.new()
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, ar)
		var tm := am.generate_triangle_mesh()
		if tm == null:
			continue
		var faces := tm.get_faces()
		var cum: Array[float] = []
		var tot := 0.0
		for fi in range(0, faces.size() - 2, 3):
			tot += (faces[fi + 1] - faces[fi]).cross(faces[fi + 2] - faces[fi]).length() * 0.5
			cum.append(tot)
		out.append({"mesh": am, "tm": tm, "faces": faces, "cum": cum, "area": tot, "aabb": am.get_aabb()})
	return out


# ───────────── cracks ─────────────

## one crack quad on a pane (n faces the viewer); merge = skip when it would sit on an older crack; it is shrunk to stay inside the pane
func _place_crack(p: Dictionary, pos: Vector3, n: Vector3, strength: float, merge: bool, size_override: float) -> void:
	var mi := p["mi"] as MeshInstance3D
	if not is_instance_valid(mi):
		return
	pos += n * 0.004
	var cracks: Array = p["cracks"]
	if merge:
		for c in cracks:
			if is_instance_valid(c) and (c as Node3D).global_position.distance_to(pos) < CRACK_MERGE:
				return
	var sz := size_override if size_override > 0.0 else lerpf(0.27, 0.55, strength) * randf_range(0.85, 1.2)
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mat.render_priority = 8   # always drawn AFTER the glass: before, the tinted glass sometimes covered the crack so it looked gone
	mat.albedo_texture = _crack_texture(strength)
	mat.albedo_color = Color(1.0, 1.0, 1.0, 1.0)   # the picture carries its own colours (dark core + thin light fringe), no white tint
	mat.roughness = 0.2
	var node := MeshInstance3D.new()
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.add_child(node)
	var up := Vector3.UP if absf(n.dot(Vector3.UP)) < 0.95 else Vector3.RIGHT
	var basis := Basis.looking_at(-n, up) * Basis(Vector3(0, 0, 1), randf() * TAU)   # +Z of the quad = the glass normal, random roll
	node.global_transform = Transform3D(basis, pos)
	# the picture is CUT to the real glass triangles of this pane: no part of it can ever lie outside the window
	var cm := _clipped_crack_mesh(p, node.global_transform, sz)
	if cm == null:
		node.queue_free()
		return
	cm.surface_set_material(0, mat)
	node.mesh = cm
	cracks.append(node)
	while cracks.size() > MAX_CRACKS_PANE:
		var old = cracks.pop_front()
		if is_instance_valid(old):
			(old as Node).queue_free()


## The crack square (sz x sz, in the plane of `ct`) intersected with the pane's own triangles: a mesh that covers ONLY glass.
## Sutherland-Hodgman against the four sides of the square, per triangle. UV = position in the square. Null = no glass there.
func _clipped_crack_mesh(p: Dictionary, ct: Transform3D, sz: float) -> ArrayMesh:
	var mi := p["mi"] as MeshInstance3D
	var faces: PackedVector3Array = p["def"]["faces"]
	var to_crack := ct.affine_inverse() * mi.global_transform   # pane-local -> crack-local
	var h := sz * 0.5
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var nrm := PackedVector3Array()
	for fi in range(0, faces.size() - 2, 3):
		var poly: Array = [to_crack * faces[fi], to_crack * faces[fi + 1], to_crack * faces[fi + 2]]
		var near := false
		for v in poly:
			if absf((v as Vector3).z) < 0.12:
				near = true
		if not near:
			continue   # another layer / far side of the car
		for side in 4:
			if poly.is_empty():
				break
			var out: Array = []
			for i in poly.size():
				var a: Vector3 = poly[i]
				var b: Vector3 = poly[(i + 1) % poly.size()]
				var da: float = _edge_dist(a, side, h)
				var db: float = _edge_dist(b, side, h)
				if da >= 0.0:
					out.append(a)
				if (da >= 0.0) != (db >= 0.0):
					out.append(a.lerp(b, da / (da - db)))
			poly = out
		if poly.size() < 3:
			continue
		for i in range(1, poly.size() - 1):
			for v in [poly[0], poly[i], poly[i + 1]]:
				var q: Vector3 = v
				verts.append(Vector3(q.x, q.y, q.z + 0.004))   # hugs the glass, a hair in front of it
				uvs.append(Vector2(q.x / sz + 0.5, 0.5 - q.y / sz))
				nrm.append(Vector3(0, 0, 1))
	if verts.is_empty():
		return null
	var ar: Array = []
	ar.resize(Mesh.ARRAY_MAX)
	ar[Mesh.ARRAY_VERTEX] = verts
	ar[Mesh.ARRAY_NORMAL] = nrm
	ar[Mesh.ARRAY_TEX_UV] = uvs
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, ar)
	return am


static func _edge_dist(v: Vector3, side: int, h: float) -> float:
	match side:
		0:
			return v.x + h
		1:
			return h - v.x
		2:
			return v.y + h
	return h - v.y


## (old, unused now: the crack is cut to the glass) the biggest crack size (<= want) whose four edge points still lie on the pane
func _fit_size(p: Dictionary, pos: Vector3, n: Vector3, want: float) -> float:
	var mi := p["mi"] as MeshInstance3D
	var tm := p["def"]["tm"] as TriangleMesh
	var inv := mi.global_transform.affine_inverse()
	var t1 := n.cross(Vector3.UP)
	if t1.length() < 0.1:
		t1 = n.cross(Vector3.RIGHT)
	t1 = t1.normalized()
	var t2 := n.cross(t1).normalized()
	var sz := want
	for _i in 6:
		var ok := 0
		for k in 4:
			var off := (t1 if k < 2 else t2) * (sz * 0.45) * (1.0 if k % 2 == 0 else -1.0)
			if not tm.intersect_segment(inv * (pos + off + n * 0.12), inv * (pos + off - n * 0.12)).is_empty():
				ok += 1
		if ok >= 4:
			return sz
		sz *= 0.8
	return maxf(sz, 0.13)


## stage 1: a web of big cracks over THIS pane only (random spots on the real pane surface, kept inside it)
func _spread(p: Dictionary) -> void:
	if int(p["stage"]) != 0:
		return
	p["stage"] = 1
	p["dmg"] = 0.0
	var mi := p["mi"] as MeshInstance3D
	if not is_instance_valid(mi):
		return
	var area := float(p["def"]["area"]) * mi.global_transform.basis.get_scale().x * mi.global_transform.basis.get_scale().x
	var count := clampi(int(area / 0.08), 5, 20)
	for i in count:
		if int(p["stage"]) != 1 or not is_instance_valid(mi):
			return   # it shattered meanwhile (or the car was repaired)
		_random_crack(p)
		if i % 3 == 2:
			await get_tree().process_frame   # a few pictures per frame: no hitch


func _random_crack(p: Dictionary) -> void:
	var mi := p["mi"] as MeshInstance3D
	var def: Dictionary = p["def"]
	var cum: Array = def["cum"]
	var faces: PackedVector3Array = def["faces"]
	if cum.is_empty() or float(def["area"]) <= 0.0:
		return
	var gt := mi.global_transform
	var inv := gt.affine_inverse()
	var centre: Vector3 = host.global_transform * Vector3(0.0, 0.9, 0.0) if host != null else gt.origin
	for attempt in 12:
		var r := randf() * float(cum[cum.size() - 1])
		var fi := 0
		while fi < cum.size() - 1 and float(cum[fi]) < r:
			fi += 1
		var u := randf()
		var v := randf()
		if u + v > 1.0:
			u = 1.0 - u
			v = 1.0 - v
		var p0 := faces[fi * 3]
		var lp := p0 + (faces[fi * 3 + 1] - p0) * u + (faces[fi * 3 + 2] - p0) * v
		var wp: Vector3 = gt * lp
		var wn: Vector3 = (gt.basis * (faces[fi * 3 + 1] - p0).cross(faces[fi * 3 + 2] - p0)).normalized()
		if wn.dot(wp - centre) < 0.0:
			wn = -wn   # facing out of the car
		var sz := randf_range(0.6, 1.05) * (1.0 - float(attempt) * 0.04)
		var t1 := wn.cross(Vector3.UP)
		if t1.length() < 0.1:
			t1 = wn.cross(Vector3.RIGHT)
		t1 = t1.normalized()
		var t2 := wn.cross(t1).normalized()
		var ok := 0
		for k in 4:   # keep it inside the pane: four points around it must lie on the glass too
			var off := (t1 if k < 2 else t2) * (sz * 0.3) * (1.0 if k % 2 == 0 else -1.0)
			if not (def["tm"] as TriangleMesh).intersect_segment(inv * (wp + off + wn * 0.12), inv * (wp + off - wn * 0.12)).is_empty():
				ok += 1
		if ok >= 3 or attempt == 11:
			_place_crack(p, wp, wn, 1.0, false, sz)
			return


# ───────────── shattering ─────────────

## stage 2: THIS pane collapses into small pieces and is gone (its cracks go with it); the other panes stay as they are
func _shatter(p: Dictionary, dir: Vector3) -> void:
	if int(p["stage"]) >= 2:
		return
	p["stage"] = 2
	var all: Array = [p]
	all.append_array(p["twins"])
	for x in all:
		var xd: Dictionary = x
		xd["stage"] = 2
		for c in (xd["cracks"] as Array):
			if is_instance_valid(c):
				(c as Node).queue_free()
		(xd["cracks"] as Array).clear()
	var mi := p["mi"] as MeshInstance3D
	var remnant: ArrayMesh = null
	var armored: bool = host != null and String(host.get("car_id") if host.get("car_id") != null else "") in ["matv"]   # the armoured car: the pane just disappears (its glass mesh made a cloud of blue spikes after a rocket)
	if is_instance_valid(mi):
		if mi.is_visible_in_tree():
			_emit_shards(mi, dir, 1.0)   # fine glass dust and sparkles
			_emit_shards(mi, dir, 0.0)   # a few bigger pieces that fall faster
		var sc := maxf(mi.global_transform.basis.get_scale().x, 0.0001)
		if not armored:
			remnant = _remnant_mesh(p["def"] as Dictionary, sc)   # the jagged pieces that stay stuck in the frame
	for x in all:
		var xmi := (x as Dictionary)["mi"] as MeshInstance3D
		if not is_instance_valid(xmi):
			continue
		if is_same(x, p) and remnant != null:
			xmi.mesh = remnant
			xmi.set_surface_override_material(0, _shard_material())
		else:
			xmi.visible = false


## Pieces of glass that stay in the window frame after the pane shatters: jagged teeth growing from the pane's border (the edges that belong to
## one triangle only) towards the middle, lying in the glass surface with a tiny random tilt so each one catches the light on its own.
static func _remnant_mesh(def: Dictionary, sc: float) -> ArrayMesh:
	var faces: PackedVector3Array = def["faces"]
	if faces.size() < 3:
		return null
	var q := maxf((def["aabb"] as AABB).size.length() * 0.0001, 0.000001)
	var edges := {}   # edge key -> {"a", "b", "c", "n"}
	for fi in range(0, faces.size() - 2, 3):
		for e in 3:
			var a: Vector3 = faces[fi + e]
			var b: Vector3 = faces[fi + (e + 1) % 3]
			var c: Vector3 = faces[fi + (e + 2) % 3]
			var ka := str(Vector3i(roundi(a.x / q), roundi(a.y / q), roundi(a.z / q)))
			var kb := str(Vector3i(roundi(b.x / q), roundi(b.y / q), roundi(b.z / q)))
			var key := ka + kb if ka < kb else kb + ka
			if edges.has(key):
				(edges[key] as Dictionary)["n"] = int((edges[key] as Dictionary)["n"]) + 1
			else:
				edges[key] = {"a": a, "b": b, "c": c, "n": 1}
	# a glass mesh whose triangles are not welded has "border" edges everywhere (not only at the frame): no spikes for it, or they cover the whole car
	var border := 0
	for k in edges:
		if int((edges[k] as Dictionary)["n"]) == 1:
			border += 1
	if border > 0 and float(border) > float(edges.size()) * 0.6:
		return null
	var pv := PackedVector3Array()
	var pn := PackedVector3Array()
	var teeth := 0
	for key in edges:
		var ed: Dictionary = edges[key]
		if int(ed["n"]) != 1:
			continue
		var a: Vector3 = ed["a"]
		var b: Vector3 = ed["b"]
		var c: Vector3 = ed["c"]
		var elen := a.distance_to(b)
		if elen < 0.0001:
			continue
		var dir := (b - a) / elen
		var inward := (c - a) - dir * (c - a).dot(dir)
		if inward.length() < 0.00001:
			continue
		inward = inward.normalized()
		var nrm := (b - a).cross(c - a).normalized()
		var cur := 0.0
		while cur < elen and teeth < 700:
			var w := minf(randf_range(0.025, 0.075) / sc, elen - cur)
			if w < 0.008 / sc:
				break
			if randf() > 0.2:   # some gaps: the edge is irregular
				var l := randf_range(0.015, 0.10) / sc
				if randf() < 0.18:
					l = randf_range(0.10, 0.22) / sc   # a few long daggers
				var p0 := a + dir * cur
				var p1 := a + dir * (cur + w)
				var apex := (p0 + p1) * 0.5 + inward * l + dir * (randf_range(-0.4, 0.4) * w) + nrm * (randf_range(-0.005, 0.005) / sc)
				var fn := (p1 - p0).cross(apex - p0).normalized()
				pv.append(p0)
				pv.append(p1)
				pv.append(apex)
				for _k in 3:
					pn.append(fn)
				teeth += 1
				if randf() < 0.35:   # a thin sliver next to it
					var q0 := p1
					var q1 := p1 + dir * (w * 0.5)
					var qa := (q0 + q1) * 0.5 + inward * (l * randf_range(0.4, 0.9))
					var fn2 := (q1 - q0).cross(qa - q0).normalized()
					pv.append(q0)
					pv.append(q1)
					pv.append(qa)
					for _k in 3:
						pn.append(fn2)
			cur += w * randf_range(0.8, 1.0)
	if pv.is_empty():
		return null
	var ar: Array = []
	ar.resize(Mesh.ARRAY_MAX)
	ar[Mesh.ARRAY_VERTEX] = pv
	ar[Mesh.ARRAY_NORMAL] = pn
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, ar)
	return am


static var _shard_mat: StandardMaterial3D

static func _shard_material() -> StandardMaterial3D:
	if _shard_mat == null:
		_shard_mat = StandardMaterial3D.new()
		_shard_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_shard_mat.albedo_color = Color(0.7, 0.82, 0.88, 0.55)
		_shard_mat.roughness = 0.06
		_shard_mat.metallic_specular = 1.0
		_shard_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return _shard_mat


func _emit_shards(mi: MeshInstance3D, dir: Vector3, fine: float) -> void:
	var scene := get_tree().current_scene
	if scene == null:
		return
	var ab := mi.get_aabb()
	var gt := mi.global_transform
	var sc := gt.basis.get_scale()
	var c := CPUParticles3D.new()
	c.one_shot = true
	c.emitting = false
	var big := fine < 0.5
	c.amount = clampi(int(ab.size.length() * sc.x * (12.0 if big else 60.0)), 8 if big else 30, 40 if big else 140)
	c.lifetime = 1.3 if big else 1.1
	c.lifetime_randomness = 0.35
	c.explosiveness = 0.97
	c.local_coords = false
	c.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	c.emission_box_extents = (ab.size * sc.abs()) * 0.5
	c.direction = dir if dir.length() > 0.01 else Vector3.UP
	c.spread = 70.0 if big else 80.0
	c.initial_velocity_min = 0.6 if big else 1.0
	c.initial_velocity_max = 2.4 if big else 4.5
	c.gravity = Vector3(0.0, -9.8, 0.0)
	c.damping_min = 0.3
	c.damping_max = 1.0
	c.angle_min = 0.0
	c.angle_max = 360.0
	c.angular_velocity_min = -540.0
	c.angular_velocity_max = 540.0
	c.scale_amount_min = 0.5 if not big else 1.2
	c.scale_amount_max = 1.7 if not big else 2.2
	var ramp := Gradient.new()
	ramp.set_color(0, Color(1, 1, 1, 0.9))
	ramp.add_point(0.65, Color(1, 1, 1, 0.8))
	ramp.set_color(ramp.get_point_count() - 1, Color(1, 1, 1, 0.0))
	c.color_ramp = ramp
	var qm := QuadMesh.new()
	qm.size = Vector2(0.05, 0.05)
	var m := StandardMaterial3D.new()
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.vertex_color_use_as_albedo = true
	m.albedo_color = Color(0.78, 0.9, 1.0, 1.0)
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.billboard_keep_scale = true
	qm.material = m
	c.mesh = qm
	c.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	scene.add_child(c)
	c.global_transform = Transform3D(gt.basis.orthonormalized(), gt * ab.get_center())
	c.restart()
	c.emitting = true
	get_tree().create_timer(2.8).timeout.connect(func() -> void:
		if is_instance_valid(c):
			c.queue_free())


## Realistic crack pictures: a thin DARK core with a faint light fringe beside it (the way the edge of a crack looks in real glass), faint
## darker / lighter facets between the cracks, and a small frosted white spot at the impact. A few variants are made once and shared.
const CRACK_VARIANTS := 5
static var _crack_cache: Dictionary = {}   # strength bucket -> Array of ImageTexture


const CRACK_BAKED := "res://baked/misc/glass_cracks.res"   # مخبوز بـ tools/BakeCracks.gd: كل الصور جاهزة (بدل رسمها بالكود كل تشغيل)
static var _baked_loaded := false


static func _load_baked_cracks() -> void:
	_baked_loaded = true
	if not ResourceLoader.exists(CRACK_BAKED):
		return
	var r: Resource = load(CRACK_BAKED)
	if r == null or not (r.get("data") is Dictionary):
		return
	var d: Dictionary = r.get("data")
	for b in 3:
		var list: Array = []
		for i in CRACK_VARIANTS:
			var img := d.get("%d:%d" % [b, i]) as Image
			if img != null:
				list.append(ImageTexture.create_from_image(img))
		if list.size() >= CRACK_VARIANTS:
			_crack_cache[b] = list


static func _crack_texture(strength: float) -> ImageTexture:
	if not _baked_loaded:
		_load_baked_cracks()
	var bucket := clampi(roundi(strength * 2.0), 0, 2)
	var list: Array = _crack_cache.get(bucket, [])
	if list.size() >= CRACK_VARIANTS:
		return list[randi() % list.size()] as ImageTexture
	var tex := _make_crack_texture(float(bucket) * 0.5)
	list.append(tex)
	_crack_cache[bucket] = list
	return tex


static func _make_crack_texture(strength: float) -> ImageTexture:
	var n := CRACK_TEX
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var c := Vector2(n * 0.5, n * 0.5)
	var rmax := n * 0.47
	var spokes := randi_range(10, 15) + int(strength * 7.0)   # denser web
	var base := randf() * TAU
	var angs := PackedFloat32Array()
	var lens: Array[float] = []
	var lines: Array = []   # {"pts": PackedVector2Array, "w": float}
	for i in spokes:
		var ang := base + TAU * float(i) / float(spokes) + randf_range(-0.35, 0.35)
		var length := rmax * randf_range(0.55, 1.0) * lerpf(0.85, 1.0, strength)
		angs.append(fposmod(ang, TAU))
		lens.append(length)
		var pts := _crack_walk(c, ang, length)
		lines.append({"pts": pts, "w": 1.0})
		if pts.size() > 4 and randf() < 0.9:   # a branch off the spoke
			var bi := randi_range(2, pts.size() - 2)
			var bang := ang + (randf_range(0.45, 1.0) if randf() < 0.5 else -randf_range(0.45, 1.0))
			lines.append({"pts": _crack_walk(pts[bi], bang, length * randf_range(0.25, 0.6)), "w": 0.85})
			if pts.size() > 6 and randf() < 0.5:   # a second, smaller branch on the other side
				var bj := randi_range(2, pts.size() - 2)
				lines.append({"pts": _crack_walk(pts[bj], ang - (bang - ang) * randf_range(0.6, 1.0), length * randf_range(0.15, 0.35)), "w": 0.7})
	var sorted := angs.duplicate()
	sorted.sort()
	var rings: Array[float] = []
	for r in randi_range(3, 6):   # broken rings: a chord from one spoke to the next
		rings.append(rmax * randf_range(0.14, 0.7))
	for r in rings:
		for i in sorted.size():
			if randf() < 0.3:
				continue
			var a1 := float(sorted[i])
			var a2 := float(sorted[(i + 1) % sorted.size()])
			var p1 := c + Vector2.from_angle(a1) * r * randf_range(0.92, 1.08)
			var p2 := c + Vector2.from_angle(a2) * r * randf_range(0.92, 1.08)
			var mid := (p1 + p2) * 0.5 + Vector2.from_angle(randf() * TAU) * randf_range(0.0, 2.5)
			lines.append({"pts": PackedVector2Array([p1, mid, p2]), "w": 0.75})
	# facets: each piece between two spokes and two rings gets a faint dark or light tint (made small, then blown up soft)
	var tn := 48
	var tint := Image.create(tn, tn, false, Image.FORMAT_RGBA8)
	tint.fill(Color(0, 0, 0, 0))
	var table := PackedFloat32Array()
	table.resize(sorted.size() * (rings.size() + 1))
	for i in table.size():
		table[i] = randf()
	var rs := rings.duplicate()
	rs.sort()
	for y in tn:
		for x in tn:
			var pp := Vector2((x + 0.5) * float(n) / float(tn), (y + 0.5) * float(n) / float(tn)) - c
			var d := pp.length()
			if d > rmax:
				continue
			var ang := fposmod(pp.angle(), TAU)
			var si := 0
			while si < sorted.size() and float(sorted[si]) < ang:
				si += 1
			si = si % sorted.size()
			var ri := 0
			while ri < rs.size() and float(rs[ri]) < d:
				ri += 1
			var v := float(table[si * (rings.size() + 1) + ri])
			if v < 0.35:
				tint.set_pixel(x, y, Color(0.0, 0.0, 0.0, 0.16))
			elif v > 0.65:
				tint.set_pixel(x, y, Color(0.85, 0.93, 1.0, 0.20))
	tint.resize(n, n, Image.INTERPOLATE_BILINEAR)
	img.blend_rect(tint, Rect2i(0, 0, n, n), Vector2i.ZERO)
	# the light fringe first (one pixel beside the crack), the dark core on top of it
	for l in lines:
		_crack_line(img, l["pts"] as PackedVector2Array, c, rmax, float(l["w"]), true)
	for l in lines:
		_crack_line(img, l["pts"] as PackedVector2Array, c, rmax, float(l["w"]), false)
	# the impact: a small frosted white spot (crushed glass) with a soft halo
	for y in range(int(c.y) - 9, int(c.y) + 10):
		for x in range(int(c.x) - 9, int(c.x) + 10):
			var dd := Vector2(x, y).distance_to(c)
			if dd < 9.0:
				var al := (1.0 - dd / 9.0) * 0.30 + (0.35 if dd < 2.4 else 0.0) * randf_range(0.6, 1.0)
				_px(img, x, y, Color(0.9, 0.95, 1.0, clampf(al, 0.0, 0.8)))
	return SafeTex.from_image(img)


static func _crack_walk(from: Vector2, ang: float, length: float) -> PackedVector2Array:
	var pts := PackedVector2Array([from])
	var p := from
	var a := ang
	var done := 0.0
	while done < length:
		var step := randf_range(3.0, 6.0)
		a += randf_range(-0.2, 0.2)   # the crack wanders
		p += Vector2.from_angle(a) * step
		pts.append(p)
		done += step
	return pts


## thin lines, a bit thicker near the impact. fringe = true draws the light edge (shifted one pixel), false the dark core.
static func _crack_line(img: Image, pts: PackedVector2Array, centre: Vector2, rmax: float, w: float, fringe: bool) -> void:
	for i in range(pts.size() - 1):
		var a := pts[i]
		var b := pts[i + 1]
		var steps := maxi(int(a.distance_to(b) * 1.5), 1)
		for s in range(steps + 1):
			var p := a.lerp(b, float(s) / float(steps))
			var k := clampf(1.0 - p.distance_to(centre) / rmax, 0.0, 1.0)   # 1 at the impact, 0 at the rim
			var al := minf(w * lerpf(0.65, 1.0, k), 1.0)
			var x := int(round(p.x))
			var y := int(round(p.y))
			if fringe:
				_px(img, x + 1, y + 1, Color(0.9, 0.95, 1.0, al * 0.7))
				_px(img, x - 1, y, Color(0.9, 0.95, 1.0, al * 0.25))
			else:
				_px(img, x, y, Color(0.02, 0.03, 0.04, al))
				_px(img, x + 1, y, Color(0.02, 0.03, 0.04, al * 0.6))   # every crack is about 2 px wide
				if k > 0.45:   # near the impact it is 3 px wide
					_px(img, x, y + 1, Color(0.02, 0.03, 0.04, al * 0.55))
					_px(img, x - 1, y, Color(0.02, 0.03, 0.04, al * 0.4))


## "over" blend of one pixel
static func _px(img: Image, x: int, y: int, col: Color) -> void:
	if x < 0 or y < 0 or x >= img.get_width() or y >= img.get_height() or col.a <= 0.0:
		return
	var o := img.get_pixel(x, y)
	var a := col.a + o.a * (1.0 - col.a)
	if a <= 0.0:
		return
	var k := o.a * (1.0 - col.a)
	img.set_pixel(x, y, Color((col.r * col.a + o.r * k) / a, (col.g * col.a + o.g * k) / a, (col.b * col.a + o.b * k) / a, a))


# ───────────── network (late joiners) ─────────────

## [[pane index, stage]] of every cracked (1) / shattered (2) pane
func net_stages() -> Array:
	var out: Array = []
	if not _prepared:
		return out
	for i in _panes.size():
		var st := int((_panes[i] as Dictionary)["stage"])
		if st > 0:
			out.append([i, st])
	return out


func net_apply_stages(list: Array) -> void:
	_prepare()
	for e in list:
		var i := int((e as Array)[0])
		if i < 0 or i >= _panes.size():
			continue
		var p: Dictionary = _panes[i]
		var st := int((e as Array)[1])
		if st >= 2:
			_shatter(p, Vector3.UP)
		elif st == 1:
			_spread(p)
