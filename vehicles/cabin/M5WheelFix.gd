extends RefCounted
## M5: the glb keeps the wheel hub, lower spoke, buttons and paddles inside the body meshes (Engine / Interior / Carbon / Coloured),
## so only the rim turned. This moves those loose pieces under the SteeringWheel node. Values are glb metres.

const CENTER := Vector3(0.395, 0.91, 0.398)
const AXIS := Vector3(0.0, -0.398, 0.917)   # steering column direction (away from the driver)
const SOURCES: Array[String] = ["Engine", "Interior", "Carbon", "Coloured"]

static var _cache := {}   # source mesh -> [kept mesh, moved mesh] (computed once for all M5s)


static func apply(model: Node3D, wheel: Node3D) -> void:
	if model == null or wheel == null:
		return
	var wheel_xf := _to_root(wheel, model)
	for nm in SOURCES:
		var mi := model.find_child(nm, true, false) as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var src := mi.mesh
		var xf := _to_root(mi, model)
		if not _cache.has(src):
			_cache[src] = _split(src, xf)
		var parts: Array = _cache[src]
		if parts.is_empty():
			continue
		var moved := MeshInstance3D.new()
		moved.name = "SW_" + nm
		moved.mesh = parts[1]
		moved.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		moved.visibility_range_end = mi.visibility_range_end
		moved.visibility_range_end_margin = mi.visibility_range_end_margin
		moved.material_override = mi.material_override
		wheel.add_child(moved)
		moved.transform = wheel_xf.affine_inverse() * xf
		for s in moved.mesh.get_surface_count():
			var ov := mi.get_surface_override_material(int(moved.mesh.get_meta("src_surfaces")[s]))
			if ov != null:
				moved.set_surface_override_material(s, ov)
		var old_overrides: Array = []
		for s in src.get_surface_count():
			old_overrides.append(mi.get_surface_override_material(s))
		mi.mesh = parts[0]
		for s in mi.mesh.get_surface_count():
			mi.set_surface_override_material(s, old_overrides[int(mi.mesh.get_meta("src_surfaces")[s])])


static func _to_root(n: Node3D, root: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var p: Node = n
	while p != null and p != root:
		if p is Node3D:
			xf = (p as Node3D).transform * xf
		p = p.get_parent()
	return xf


static func _find(par: PackedInt32Array, i: int) -> int:
	while par[i] != i:
		par[i] = par[par[i]]
		i = par[i]
	return i


## returns [body without the wheel pieces, wheel pieces] or [] when nothing has to move
static func _split(src: Mesh, xf: Transform3D) -> Array:
	var keep := ArrayMesh.new()
	var move := ArrayMesh.new()
	var keep_from: Array[int] = []
	var move_from: Array[int] = []
	var axis := AXIS.normalized()
	for s in src.get_surface_count():
		var arr := src.surface_get_arrays(s)
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var idx := PackedInt32Array()
		if arr[Mesh.ARRAY_INDEX] != null:
			idx = arr[Mesh.ARRAY_INDEX]
		if idx.is_empty():
			idx.resize(verts.size())
			for i in verts.size():
				idx[i] = i
		# weld by position (UV / normal seams must not split a piece), near vertices only
		var ids := {}
		var vid := PackedInt32Array()
		vid.resize(verts.size())
		vid.fill(-1)
		var par := PackedInt32Array()
		var bad := PackedByteArray()
		for i in verts.size():
			var p := xf * verts[i]
			if p.distance_squared_to(CENTER) > 0.09:
				continue
			var key := Vector3i((p * 10000.0).round())
			if not ids.has(key):
				ids[key] = par.size()
				par.append(par.size())
				var d := (p - CENTER).dot(axis)
				var r := (p - CENTER - axis * d).length()
				bad.append(1 if (r >= 0.2 or d <= -0.09 or d >= 0.11) else 0)
			vid[i] = ids[key]
		for t in range(0, idx.size(), 3):
			var a := vid[idx[t]]
			var b := vid[idx[t + 1]]
			var c := vid[idx[t + 2]]
			if a >= 0 and b >= 0 and c >= 0:
				par[_find(par, b)] = _find(par, a)
				par[_find(par, c)] = _find(par, a)
			else:   # the piece reaches far outside the wheel: it belongs to the body
				for v in [a, b, c]:
					if v >= 0:
						bad[v] = 1
		var info := {}   # piece root -> [bad, min depth, max depth, side offset sum, count]
		for i in verts.size():
			if vid[i] < 0:
				continue
			var root := _find(par, vid[i])
			var p := xf * verts[i]
			var d := (p - CENTER).dot(axis)
			if not info.has(root):
				info[root] = [false, d, d, 0.0, 0]
			var e: Array = info[root]
			e[0] = e[0] or bad[vid[i]] == 1
			e[1] = minf(e[1], d)
			e[2] = maxf(e[2], d)
			e[3] += p.x - CENTER.x
			e[4] += 1
		var k_idx := PackedInt32Array()
		var m_idx := PackedInt32Array()
		for t in range(0, idx.size(), 3):
			var go := false
			if vid[idx[t]] >= 0 and vid[idx[t + 1]] >= 0 and vid[idx[t + 2]] >= 0:
				var e: Array = info[_find(par, vid[idx[t]])]
				# the wiper / indicator stalks sit deep and off to the side: they stay on the column
				var stalk: bool = (e[1] + e[2]) * 0.5 > 0.065 and absf(e[3] / e[4]) > 0.1
				var column: bool = (e[1] + e[2]) * 0.5 > 0.08
				go = not e[0] and not stalk and not column
			for j in 3:
				if go:
					m_idx.append(idx[t + j])
				else:
					k_idx.append(idx[t + j])
		var mat := src.surface_get_material(s)
		for pair in [[keep, k_idx, keep_from], [move, m_idx, move_from]]:
			var list: PackedInt32Array = pair[1]
			if list.is_empty():
				continue
			var out := arr.duplicate()
			out[Mesh.ARRAY_INDEX] = list
			var am: ArrayMesh = pair[0]
			am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out)
			am.surface_set_material(am.get_surface_count() - 1, mat)
			(pair[2] as Array).append(s)
	if move.get_surface_count() == 0:
		return []
	keep.set_meta("src_surfaces", keep_from)
	move.set_meta("src_surfaces", move_from)
	return [keep, move]
