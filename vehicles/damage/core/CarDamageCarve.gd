extends "res://vehicles/damage/core/CarDamageState.gd"
## CarDamage: قص القطع من مجسم السيارة وقت التحميل، ومساعدات الإعداد (static).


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


static func stays_in_body(id: String, node_name: String) -> bool:
	return CARS.has(id) and node_name in CARS[id].BODY_PANELS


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
	if nb.size.x < 0.0001 or nb.size.y < 0.0001 or nb.size.z < 0.0001:   # model units: the Supra glb is only ~0.04 wide
		return
	var wheels := _wheel_zones(model_node)   # read once, before anything moves
	for k in todo:
		_carve_part(model_node, k, cfg[k]["carve"], nb, wheels)
		if (cfg[k] as Dictionary).has("seg"):
			_segment_part(model_node, k)
	for k in todo:   # trim mounted on a panel (its middle piece when the panel breaks in pieces)
		var par := String((cfg[k] as Dictionary).get("parent", ""))
		if par.is_empty():
			continue
		var sub := model_node.find_child(k, false, false) as Node3D
		var host := model_node.find_child(par, false, false) as Node3D
		if sub == null or host == null:
			continue
		var mid := host.get_node_or_null("Seg_C") as Node3D
		sub.reparent(mid if mid != null else host, true)


## [centre, radius] (MODEL space) of every tyre: body panel rules never take what sits inside it (hub, inner rim, caliper)
static func _wheel_zones(model_node: Node3D) -> Array:
	var boxes := {}
	var inv := model_node.global_transform.affine_inverse()
	for n in model_node.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		var a: Node = mi
		while a != null and a != model_node:
			var nm := String(a.name)
			if nm.begins_with("tire") or nm.begins_with("Rim"):
				var b: AABB = (inv * mi.global_transform) * mi.get_aabb()
				var key := nm.right(2) if nm.length() < 8 else nm.substr(nm.find("_") + 1, 2)
				boxes[key] = (boxes[key] as AABB).merge(b) if boxes.has(key) else b
				break
			a = a.get_parent()
	var out: Array = []
	for k in boxes:
		var bx: AABB = boxes[k]
		out.append([bx.get_center(), bx.size.y * 0.5 * 1.02])
	return out


static func _on_door(n0: Node, root: Node) -> bool:
	var n: Node = n0
	while n != null and n != root:
		if String(n.name).contains("Door"):
			return true
		n = n.get_parent()
	return false


## M4 style break lines: a carved bumper becomes Seg_L / Seg_C / Seg_R, a skirt Seg_F / Seg_B (each cracks and falls on its own)
static func _segment_part(model_node: Node3D, pname: String) -> void:
	var part := model_node.find_child(pname, false, false) as Node3D
	if part == null:
		return
	var inv := model_node.global_transform.affine_inverse()
	var pb := _model_bounds_any(part, inv)
	var skirt := pname.contains("Skirt")
	var cuts: Array = [["Seg_F", {"min": Vector3(-9, -9, 0.5)}]] if skirt else [["Seg_L", {"min": Vector3(0.34, -9, -9)}], ["Seg_R", {"max": Vector3(-0.34, 9, 9)}]]
	var meshes: Array = part.get_children()
	for c in cuts:
		var seg := Node3D.new()
		seg.name = c[0]
		part.add_child(seg)
		for m in meshes:
			var mi := m as MeshInstance3D
			if mi != null and mi.visible:
				_split_mesh(mi, seg, inv, pb, c[1])
		if seg.get_child_count() == 0:
			part.remove_child(seg)
			seg.free()
	var rest := Node3D.new()
	rest.name = "Seg_B" if skirt else "Seg_C"
	part.add_child(rest)
	for m in meshes:
		var mi := m as MeshInstance3D
		if mi == null:
			continue
		if mi.visible:
			mi.reparent(rest, true)
		else:
			part.remove_child(mi)
			mi.free()


static func _model_bounds_any(node: Node3D, inv: Transform3D) -> AABB:
	var out := AABB()
	var first := true
	for n in node.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		var b: AABB = (inv * mi.global_transform) * mi.get_aabb()
		out = b if first else out.merge(b)
		first = false
	return out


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


static func _carve_part(model_node: Node3D, pname: String, rules: Array, nb: AABB, wheels: Array = []) -> void:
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
		var body := bool(r.get("body", false))   # a body panel: never out of a door, never out of a wheel
		if body:
			r = r.duplicate()
			for i in wheels.size():
				r["_wc%d" % i] = wheels[i][0]
				r["_wr%d" % i] = float(wheels[i][1])
		var pats: Array = r["src"] if r["src"] is Array else [r["src"]]
		var found: Array = []
		for pat in pats:
			found.append_array(model_node.find_children(String(pat), "MeshInstance3D", true, false))
		for n in found:
			var mi := n as MeshInstance3D
			if mi == null or mi.mesh == null or _skip_node(mi, model_node) or (body and _on_door(mi, model_node)):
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
	if String(r.get("by", "tri")) == "tri":   # cheap early out: the Land Cruiser has 1600+ meshes
		var mb: AABB = xf * mi.get_aabb()
		var a := _norm(mb.position, nb)
		var b := _norm(mb.end, nb)
		var rlo: Vector3 = r.get("min", Vector3(-9, -9, -9))
		var rhi: Vector3 = r.get("max", Vector3(9, 9, 9))
		if a.x > rhi.x or a.y > rhi.y or a.z > rhi.z or b.x < rlo.x or b.y < rlo.y or b.z < rlo.z:
			return false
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
			var wz: Array = []
			var wi := 0
			while r.has("_wc%d" % wi):
				wz.append([r["_wc%d" % wi], r["_wr%d" % wi]])
				wi += 1
			var xc := nb.position.x + nb.size.x * 0.5
			var mnx: float = float(r.get("min_nx", 0.0))   # > 0: only triangles that face sideways (|normal.x| >= this): the side window, not the windscreen
			for t in tri_n:
				var c := (verts[idx[t * 3]] + verts[idx[t * 3 + 1]] + verts[idx[t * 3 + 2]]) / 3.0
				var mc := xf * c
				if _in_box(_norm(mc, nb), lo, hi):
					var in_wheel := false
					for w in wz:
						var wc: Vector3 = w[0]
						if (mc.x - xc) * (wc.x - xc) > 0.0 and Vector2(mc.y - wc.y, mc.z - wc.z).length() < float(w[1]):
							in_wheel = true
							break
					if in_wheel:
						continue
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


static func _opaque(mi: MeshInstance3D) -> bool:
	for s in mi.mesh.get_surface_count():
		var mat := mi.get_active_material(s)
		if mat == null:
			continue
		if mat is BaseMaterial3D and (mat as BaseMaterial3D).transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
			return false
		if CarDeform.GLASS_MATS.has(String(mat.resource_name)):
			return false
	return true


static func _pin_scale(pin: Vector3, sc: Vector3) -> Transform3D:
	return Transform3D(Basis.from_scale(sc), pin - Vector3(sc.x * pin.x, sc.y * pin.y, sc.z * pin.z))
