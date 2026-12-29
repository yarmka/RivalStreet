extends RefCounted
## Far stand-ins for the model buildings (HLOD): beyond FAR_AT the full models of a CELL are replaced by ONE mesh of
## plain blocks in the model's own average wall / roof colour. Godot swaps them itself (visibility_parent).

const CityModels = preload("res://world/city2/CityModels.gd")
const CELL := 300.0       # one stand-in mesh (= one draw call) per cell
const FAR_AT := 400.0     # camera to cell centre
const MARGIN := 20.0      # no flicker on the border

const CODE := """
shader_type spatial;
render_mode cull_back;
void fragment() {
	vec3 c = pow(COLOR.rgb, vec3(2.2));
	if (COLOR.a > 0.5) {   // wall: window grid, fades to its own average before it can shimmer
		vec2 g = UV / vec2(2.6, 3.2);
		vec2 f = fract(g);
		float win = step(0.22, f.x) * step(f.x, 0.78) * step(0.3, f.y) * step(f.y, 0.8);
		float fade = clamp(1.6 - 3.0 * max(fwidth(g.x), fwidth(g.y)), 0.0, 1.0);
		c *= mix(1.0, mix(1.12, 0.68, win), fade);
	}
	ALBEDO = c;
	ROUGHNESS = 0.9;
}
"""

var _info := {}    # key -> {"boxes", "wall", "roof", "eave"}
var _cells := {}   # Vector2i -> SurfaceTool
var _images := {}  # Texture2D -> small Image


func add(models: CityModels, key: String, pos: Vector3, yaw: float, sc := Vector3.ONE) -> void:
	if not _info.has(key):
		_info[key] = _measure(models, key)
	var d: Dictionary = _info[key]
	var k := cell_of(pos)
	if not _cells.has(k):
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		_cells[k] = st
	var xf := Transform3D(Basis(Vector3.UP, yaw) * Basis.from_scale(sc), pos)
	for b in d["boxes"]:
		_block(_cells[k], xf, b, d["wall"], d["roof"], d["eave"])


static func cell_of(pos: Vector3) -> Vector2i:
	return Vector2i(floori(pos.x / CELL), floori(pos.z / CELL))


## Adds the cell meshes to `root` and returns them: cell -> MeshInstance3D (the visibility parent of its detail).
func commit(root: Node3D) -> Dictionary:
	var sh := Shader.new()
	sh.code = CODE
	var mat := ShaderMaterial.new()
	mat.shader = sh
	var out := {}
	for k in _cells:
		var mi := MeshInstance3D.new()
		mi.name = "Far_%d_%d" % [k.x, k.y]
		mi.mesh = (_cells[k] as SurfaceTool).commit()
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visibility_range_begin = FAR_AT
		mi.visibility_range_begin_margin = MARGIN
		root.add_child(mi)
		out[k] = mi
	_cells.clear()
	_images.clear()
	return out


## Blocks, average colours and roof shape of one model, read from its own triangles.
func _measure(models: CityModels, key: String) -> Dictionary:
	var mesh: Mesh = models.parts_of(key)[0][0]
	var size: Vector3 = models.size_of(key)
	var wall := Vector3.ZERO
	var roof := Vector3.ZERO
	var wall_a := 0.0
	var roof_a := 0.0
	var flat_a := 0.0
	var flat_h := 0.0
	var slope_a := 0.0
	var slope_low := 0.0
	for s in mesh.get_surface_count():
		var arr: Array = mesh.surface_get_arrays(s)
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var uv := PackedVector2Array()
		if arr[Mesh.ARRAY_TEX_UV] != null:
			uv = arr[Mesh.ARRAY_TEX_UV]
		var vcol := PackedColorArray()
		if arr[Mesh.ARRAY_COLOR] != null:
			vcol = arr[Mesh.ARRAY_COLOR]
		var idx := PackedInt32Array()
		if arr[Mesh.ARRAY_INDEX] != null:
			idx = arr[Mesh.ARRAY_INDEX]
		if idx.is_empty():
			for i in v.size():
				idx.append(i)
		var mat := mesh.surface_get_material(s) as BaseMaterial3D
		var img: Image = _image(mat.albedo_texture) if mat != null else null
		var tint: Color = mat.albedo_color if mat != null else Color(0.6, 0.6, 0.6)
		for t in range(0, idx.size() - 2, 3):
			var a := v[idx[t]]
			var cr := (v[idx[t + 2]] - a).cross(v[idx[t + 1]] - a)   # Godot front faces are clockwise
			var area := cr.length() * 0.5
			if area < 0.0001:
				continue
			var ny := cr.y / (area * 2.0)
			if ny < -0.35:
				continue
			var col := tint
			if vcol.size() == v.size() and mat != null and mat.vertex_color_use_as_albedo:
				col *= vcol[idx[t]]
			if img != null and uv.size() == v.size():
				var c := Color(0, 0, 0, 0)
				for w in [Vector3(0.34, 0.33, 0.33), Vector3(0.7, 0.15, 0.15), Vector3(0.15, 0.7, 0.15), Vector3(0.15, 0.15, 0.7)]:
					var q: Vector2 = uv[idx[t]] * w.x + uv[idx[t + 1]] * w.y + uv[idx[t + 2]] * w.z
					q = q * Vector2(mat.uv1_scale.x, mat.uv1_scale.y) + Vector2(mat.uv1_offset.x, mat.uv1_offset.y)
					c += img.get_pixel(int(fposmod(q.x, 1.0) * (img.get_width() - 1)), int(fposmod(q.y, 1.0) * (img.get_height() - 1))) * 0.25
				col *= c
			elif img == null and mat != null and mat.albedo_texture != null:
				col *= Color(0.55, 0.52, 0.48)   # texture could not be read back: never a white block
			var rgb := Vector3(col.r, col.g, col.b) * area
			var h := (a.y + v[idx[t + 1]].y + v[idx[t + 2]].y) / 3.0
			if ny > 0.35 and h > size.y * 0.3:
				roof += rgb
				roof_a += area
				if ny > 0.95:
					flat_a += area
					flat_h += h * area
				else:
					slope_low = minf(minf(a.y, minf(v[idx[t + 1]].y, v[idx[t + 2]].y)), slope_low) if slope_a > 0.0 else minf(a.y, minf(v[idx[t + 1]].y, v[idx[t + 2]].y))
					slope_a += area
			elif absf(ny) <= 0.35:
				wall += rgb
				wall_a += area
	var wc := wall / wall_a if wall_a > 0.0 else Vector3(0.55, 0.52, 0.48)
	var rc := roof / roof_a if roof_a > 0.0 else wc * 0.8
	var eave := 0.0   # 0 = flat roof
	if slope_a > flat_a and slope_low > size.y * 0.25:
		eave = slope_low
	# the three biggest collision boxes keep L shapes and towers; without them one block up to the flat roof
	var boxes: Array = CityModels.boxes_of(key).duplicate()
	boxes.sort_custom(func(p, q): return float(p[3]) * p[4] * p[5] > float(q[3]) * q[4] * q[5])
	boxes = boxes.slice(0, 3)
	if boxes.is_empty():
		var top := size.y
		if eave == 0.0 and flat_a > 0.0:
			top = clampf(flat_h / flat_a, size.y * 0.6, size.y)
		boxes = [[0.0, top * 0.5, 0.0, size.x, top, size.z]]
	else:
		eave = 0.0
		boxes = _fit(boxes, CityModels.boxes_of(key), size)
	return {"boxes": boxes, "wall": Color(wc.x, wc.y, wc.z, 1.0), "roof": Color(rc.x, rc.y, rc.z, 0.0), "eave": eave}


## building_boxes.json is in the units of the source file (cm for some sets): stretch it onto the loaded model's size.
func _fit(boxes: Array, all: Array, size: Vector3) -> Array:
	var lo := Vector3.ONE * 1.0e9
	var hi := -lo
	for b in all:
		var c := Vector3(b[0], b[1], b[2])
		var h := Vector3(b[3], b[4], b[5]) * 0.5
		lo = lo.min(c - h)
		hi = hi.max(c + h)
	var k := size / (hi - lo).max(Vector3.ONE * 0.001)
	var out := []
	for b in boxes:
		out.append([b[0] * k.x, b[1] * k.y, b[2] * k.z, b[3] * k.x, b[4] * k.y, b[5] * k.z])
	return out


func _image(tex: Texture2D) -> Image:
	if tex == null:
		return null
	if not _images.has(tex):
		var img := tex.get_image()
		if img != null:
			img = img.duplicate()
			if img.is_compressed() and img.decompress() != OK:
				img = null
			else:
				img.clear_mipmaps()
				img.resize(128, 128, Image.INTERPOLATE_BILINEAR)
		_images[tex] = img
	return _images[tex]


## One block (walls + roof; a gable when eave > 0). box = [centre x, y, z, size x, y, z] in the model frame.
func _block(st: SurfaceTool, xf: Transform3D, b: Array, wall: Color, roof: Color, eave: float) -> void:
	var c := Vector3(b[0], b[1], b[2])
	var h := Vector3(b[3], b[4], b[5]) * 0.5
	var y0 := c.y - h.y
	var top := c.y + h.y
	var y1 := eave if eave > 0.0 else top
	var p := [Vector3(c.x - h.x, 0, c.z - h.z), Vector3(c.x + h.x, 0, c.z - h.z), Vector3(c.x + h.x, 0, c.z + h.z), Vector3(c.x - h.x, 0, c.z + h.z)]
	for i in 4:
		var a: Vector3 = p[i]
		var d: Vector3 = p[(i + 1) % 4]
		var l := a.distance_to(d)
		var n := (d - a).cross(Vector3.UP).normalized()
		_quad(st, xf, [a + Vector3(0, y0, 0), d + Vector3(0, y0, 0), d + Vector3(0, y1, 0), a + Vector3(0, y1, 0)], n, wall,
			[Vector2(0, y0), Vector2(l, y0), Vector2(l, y1), Vector2(0, y1)])
	var u := Vector3(0, y1, 0)
	if eave <= 0.0:
		_quad(st, xf, [p[0] + u, p[1] + u, p[2] + u, p[3] + u], Vector3.UP, roof, [])
		return
	var along_x := h.x >= h.z
	var r0 := Vector3(c.x - h.x, top, c.z) if along_x else Vector3(c.x, top, c.z - h.z)
	var r1 := Vector3(c.x + h.x, top, c.z) if along_x else Vector3(c.x, top, c.z + h.z)
	var s0: Array = [p[0] + u, p[1] + u] if along_x else [p[3] + u, p[0] + u]
	var s1: Array = [p[2] + u, p[3] + u] if along_x else [p[1] + u, p[2] + u]
	for side in [[s0[0], s0[1], r1 if along_x else r0, r0 if along_x else r1], [s1[0], s1[1], r0 if along_x else r1, r1 if along_x else r0]]:
		var n2: Vector3 = (side[2] - side[0]).cross(side[1] - side[0]).normalized()
		if n2.y < 0.0:
			n2 = -n2
		_quad(st, xf, side, n2, roof, [])
	for end in [[p[3] + u, p[0] + u, r0], [p[1] + u, p[2] + u, r1]] if along_x else [[p[0] + u, p[1] + u, r0], [p[2] + u, p[3] + u, r1]]:
		var n3: Vector3 = (end[1] - end[0]).cross(Vector3.UP).normalized()
		_quad(st, xf, [end[0], end[1], end[2]], n3, wall, [Vector2(0, y1), Vector2(end[0].distance_to(end[1]), y1), Vector2(0, top)])


## Triangle or quad whose front faces n (the winding is fixed here).
func _quad(st: SurfaceTool, xf: Transform3D, q: Array, n: Vector3, col: Color, uv: Array) -> void:
	var order := [0, 1, 2] if q.size() == 3 else [0, 1, 2, 0, 2, 3]
	for t in range(0, order.size(), 3):
		var tri := [order[t], order[t + 1], order[t + 2]]
		if (q[tri[1]] - q[tri[0]]).cross(q[tri[2]] - q[tri[0]]).dot(n) > 0.0:   # front = clockwise
			tri = [tri[0], tri[2], tri[1]]
		for i in tri:
			st.set_color(col)
			st.set_uv(uv[i] if not uv.is_empty() else Vector2.ZERO)
			st.set_normal((xf.basis * n).normalized())
			st.add_vertex(xf * (q[i] as Vector3))
