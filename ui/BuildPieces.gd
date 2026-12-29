extends RefCounted
## Geometry and materials of every build piece (category x material). Origin = bottom centre of the piece, metres.
## make(cat, mat, true) = see-through preview (no physics), make(cat, mat, false) = the real piece (StaticBody3D, world layer 1).

const W := 4.0    # wall / floor / roof width
const H := 3.0    # wall height
const T := 0.3    # wall thickness

## material -> [colour, roughness, metallic, footstep surface]
const MATS := {
	"wood": [Color(0.55, 0.36, 0.18), 0.9, 0.0, "wood"],
	"iron": [Color(0.45, 0.47, 0.50), 0.55, 0.8, "metal"],
	"steel": [Color(0.72, 0.76, 0.82), 0.35, 0.9, "metal"],
	"stone": [Color(0.52, 0.50, 0.47), 0.95, 0.0, "concrete"],
	"brick": [Color(0.62, 0.27, 0.20), 0.9, 0.0, "concrete"],
	"glass": [Color(0.60, 0.85, 0.95, 0.35), 0.1, 0.0, "tile"],
	"sandbag": [Color(0.70, 0.62, 0.40), 0.95, 0.0, "sand"],
	"concrete": [Color(0.60, 0.60, 0.58), 0.95, 0.0, "concrete"],
	"wire": [Color(0.40, 0.40, 0.43), 0.5, 0.7, "metal"],
	# barrier models (flat colour = debris colour and fallback when the .glb is missing)
	"tank_big": [Color(0.50, 0.36, 0.28), 0.9, 0.3, "metal"],
	"tank_small": [Color(0.50, 0.36, 0.28), 0.9, 0.3, "metal"],
	"hedgehog": [Color(0.40, 0.32, 0.26), 0.85, 0.5, "metal"],
	"oil_drum": [Color(0.35, 0.38, 0.33), 0.6, 0.6, "metal"],
}

## Barrier models (origin = bottom centre, metres, already small: ~2-4k triangles each). material id -> file in the assets repo.
const BARRIER_MODELS := {
	"tank_big": "res://assets/build/barriers/tank_big.glb",
	"tank_small": "res://assets/build/barriers/tank_small.glb",
	"hedgehog": "res://assets/build/barriers/hedgehog.glb",
	"oil_drum": "res://assets/build/barriers/oil_drum.glb",
}

## Textures of the build pieces: res://assets/build/textures/<name>_albedo.<ext> (+ optional <name>_normal / <name>_rough).
## <name> = "<category>_<material>" (only that piece, e.g. wall_brick) or "<material>" (every piece of that material, e.g. brick).
## Missing file = the flat colour of MATS is used, nothing breaks. One texture covers 2 x 2 m.
const TEX_DIR := "res://assets/build/textures/"
const TEX_EXT := ["png", "jpg", "jpeg", "webp"]

## Prices (riyal, paid from ui/Wallet.gd): base price of the category x the multiplier of the material. Edit the numbers here.
const BASE_PRICE := {"wall": 20, "door_wall": 30, "window": 25, "floor": 20, "roof": 25, "fence": 10, "stairs": 30, "ramp": 25, "tower": 80}
const MAT_MULT := {"wood": 1.0, "iron": 2.0, "steel": 3.5, "stone": 1.8, "brick": 1.6, "glass": 1.5}
const BARRIER_PRICE := {"sandbag": 15, "concrete": 30, "wire": 20, "tank_big": 60, "tank_small": 45, "hedgehog": 35, "oil_drum": 12}

## Demolishing gives this share of the price back. Upgrades: wood -> iron -> steel (you pay the difference).
const REFUND_RATIO := 0.5
const UPGRADE_CHAIN := ["wood", "iron", "steel"]

## Health (section 7). material -> [hp of a wall-sized piece, bullet damage multiplier, blast (RPG) damage multiplier].
## One M4 bullet does 18, an RPG does up to 260 at the centre of the blast (see WeaponController / ExplosionFx), so e.g. wood (200 hp):
## about 11 bullets or 1 rocket; steel (800 hp x 0.3 bullets): ~150 bullets (about 37 sniper shots) or 5 rockets. Edit the numbers here.
const MAT_STATS := {
	"wood": [200.0, 1.0, 1.0],
	"iron": [450.0, 0.5, 0.8],
	"steel": [800.0, 0.3, 0.7],
	"stone": [500.0, 0.5, 0.9],
	"brick": [400.0, 0.6, 1.0],
	"glass": [30.0, 1.5, 1.5],
	"sandbag": [250.0, 0.5, 1.2],
	"concrete": [1000.0, 0.3, 0.8],
	"wire": [120.0, 0.4, 1.0],
	"tank_big": [1100.0, 0.3, 0.8],
	"tank_small": [900.0, 0.3, 0.8],
	"hedgehog": [700.0, 0.35, 0.8],
	"oil_drum": [160.0, 0.8, 1.2],
}
## Thin / small pieces break sooner, big ones later (multiplies the hp of the material).
const CAT_HP_MUL := {"wall": 1.0, "door_wall": 0.9, "window": 0.9, "floor": 1.2, "roof": 0.8, "fence": 0.5, "stairs": 1.2, "ramp": 1.2, "tower": 2.0, "barrier": 1.0}
## Sound of the break (audio/GameSfx.gd ids that already exist).
const BREAK_SOUND := {"iron": "impact_metal", "steel": "impact_metal", "wire": "impact_metal", "tank_big": "impact_metal", "tank_small": "impact_metal", "hedgehog": "impact_metal", "oil_drum": "impact_metal"}

## Performance: pieces further than this from the camera are not drawn at all (and cast no shadow). The tower is seen from afar.
const VIS_RANGE := 180.0
const VIS_RANGE_TOWER := 320.0

const Piece = preload("res://ui/BuildPiece.gd")

static var _mat_cache: Dictionary = {}
static var _mesh_cache: Dictionary = {}     # "cat|mat" -> one merged mesh for the whole piece (1 draw call instead of 1 per box)
static var _shape_cache: Dictionary = {}    # "x,y,z" -> BoxShape3D shared by every piece that has a box of that size
static var _ramp_cache: Array = []          # [PrismMesh, ConvexPolygonShape3D]
static var _tex_cache: Dictionary = {}      # "cat|mat" -> {} (no texture) or {key, albedo, normal, rough}
static var _model_cache: Dictionary = {}    # barrier mat -> {} (file missing) or {parts: [[Mesh, Transform3D]], mat: StandardMaterial3D}


static func next_material(mat: String) -> String:
	var i := UPGRADE_CHAIN.find(mat)
	if i < 0 or i >= UPGRADE_CHAIN.size() - 1:
		return ""
	return UPGRADE_CHAIN[i + 1]


## Change the material of a real (built) piece (upgrade): the new material comes with full health.
static func set_material(piece: Node3D, mat: String) -> void:
	piece.set_meta("mat", mat)
	piece.set_meta("surface", String((MATS.get(mat, MATS["wood"]) as Array)[3]))
	if piece.has_method("setup"):
		_configure(piece, String(piece.get_meta("cat", "wall")), mat)
	else:
		var m := _material(mat, false, String(piece.get_meta("cat", "wall")))
		for ch in piece.get_children():
			if ch is MeshInstance3D:
				(ch as MeshInstance3D).material_override = m


## Every built piece is this many times stronger than the table above says (walls, roofs, floors, barriers ...).
const HP_BOOST := 3.0

## hp of a piece of this category and material.
static func max_hp(cat: String, mat: String) -> float:
	var st: Array = MAT_STATS.get(mat, MAT_STATS["wood"])
	return float(st[0]) * float(CAT_HP_MUL.get(cat, 1.0)) * HP_BOOST


static func _configure(piece: Node3D, cat: String, mat: String) -> void:
	var st: Array = MAT_STATS.get(mat, MAT_STATS["wood"])
	var col: Color = (MATS.get(mat, MATS["wood"]) as Array)[0]
	col.a = 1.0
	piece.call("setup", cat, mat, max_hp(cat, mat), float(st[1]), float(st[2]), bounds(cat, mat).size,
		[_stage_material(mat, 0, cat), _stage_material(mat, 1, cat), _stage_material(mat, 2, cat)], col, String(BREAK_SOUND.get(mat, "impact_hard")))


## Is this (category, material) pair something make() can build? (used when loading a save file)
static func is_valid(cat: String, mat: String) -> bool:
	return MATS.has(mat) and (BASE_PRICE.has(cat) or cat == "barrier")


## A real piece at a place (used by ui/BuildSave.gd to bring back the saved buildings).
static func spawn(cat: String, mat: String, pos: Vector3, yaw: float, hp: float, paid: int, holder: Node) -> Node3D:
	if holder == null or not is_valid(cat, mat):
		return null
	var piece := make(cat, mat, false)
	holder.add_child(piece)
	piece.global_transform = Transform3D(Basis(Vector3.UP, yaw), pos)
	piece.add_to_group("built_piece")
	piece.set_meta("cat", cat)
	piece.set_meta("mat", mat)
	piece.set_meta("price", paid if paid > 0 else price(cat, mat))
	if hp > 0.0 and piece.has_method("set_hp"):
		piece.call("set_hp", hp)
	return piece


static func price(cat: String, mat: String) -> int:
	if cat == "barrier":
		return int(BARRIER_PRICE.get(mat, 20))
	return int(round(float(BASE_PRICE.get(cat, 20)) * float(MAT_MULT.get(mat, 1.0))))


## Boxes of a piece: [[centre, size], ...]. (The ramp is a prism, see make().)
static func parts(cat: String, mat: String) -> Array:
	var a: Array = []
	match cat:
		"wall":
			a.append([Vector3(0, H * 0.5, 0), Vector3(W, H, T)])
		"door_wall":   # opening 1.3 x 2.3 m in the middle
			a.append([Vector3(-1.325, H * 0.5, 0), Vector3(1.35, H, T)])
			a.append([Vector3(1.325, H * 0.5, 0), Vector3(1.35, H, T)])
			a.append([Vector3(0, 2.65, 0), Vector3(1.3, 0.7, T)])
		"window":   # opening 1.6 x 1.2 m, sill at 1.0 m
			a.append([Vector3(0, 0.5, 0), Vector3(W, 1.0, T)])
			a.append([Vector3(0, 2.6, 0), Vector3(W, 0.8, T)])
			a.append([Vector3(-1.4, 1.6, 0), Vector3(1.2, 1.2, T)])
			a.append([Vector3(1.4, 1.6, 0), Vector3(1.2, 1.2, T)])
		"floor":
			a.append([Vector3(0, 0.1, 0), Vector3(W, 0.2, W)])
		"roof":   # hangs at wall height
			a.append([Vector3(0, H + 0.1, 0), Vector3(W, 0.2, W)])
		"fence":
			a.append([Vector3(0, 0.75, 0), Vector3(W, 1.5, 0.12)])
		"barrier":
			match mat:
				"concrete":
					a.append([Vector3(0, 0.65, 0), Vector3(3.0, 1.3, 0.6)])
				"wire":
					a.append([Vector3(0, 0.5, 0), Vector3(3.0, 1.0, 0.3)])
				"tank_big":   # models: collision boxes only (the look comes from the .glb)
					a.append([Vector3(0, 0.51, 0), Vector3(2.0, 1.02, 0.62)])
				"tank_small":
					a.append([Vector3(0, 0.52, 0), Vector3(1.17, 1.04, 1.4)])
				"hedgehog":
					a.append([Vector3(0, 0.7, 0), Vector3(1.6, 1.4, 1.6)])
				"oil_drum":
					a.append([Vector3(0, 0.46, 0), Vector3(0.63, 0.92, 0.63)])
				_:
					a.append([Vector3(0, 0.5, 0), Vector3(2.0, 1.0, 0.7)])
		"stairs":   # 10 steps of 0.3 m, 2 m wide, 4 m long, rises toward -Z
			for i in 10:
				var hgt := 0.3 * float(i + 1)
				a.append([Vector3(0, hgt * 0.5, 2.0 - 0.4 * (float(i) + 0.5)), Vector3(2.0, hgt, 0.4)])
		"tower":   # 4 legs, platform, low walls, roof on 4 posts
			for sx in [-0.9, 0.9]:
				for sz in [-0.9, 0.9]:
					a.append([Vector3(sx, 2.0, sz), Vector3(0.3, 4.0, 0.3)])
					a.append([Vector3(sx * 1.2, 5.1, sz * 1.2), Vector3(0.2, 1.8, 0.2)])
			a.append([Vector3(0, 4.1, 0), Vector3(2.6, 0.2, 2.6)])
			a.append([Vector3(0, 4.65, -1.2), Vector3(2.4, 0.9, 0.1)])
			a.append([Vector3(0, 4.65, 1.2), Vector3(2.4, 0.9, 0.1)])
			a.append([Vector3(-1.2, 4.65, 0), Vector3(0.1, 0.9, 2.4)])
			a.append([Vector3(1.2, 4.65, 0), Vector3(0.1, 0.9, 2.4)])
			a.append([Vector3(0, 6.075, 0), Vector3(3.0, 0.15, 3.0)])
	return a


## Bounding box of a piece (origin at its bottom centre).
static func bounds(cat: String, mat: String) -> AABB:
	if cat == "ramp":
		return AABB(Vector3(-2.0, 0.0, -1.0), Vector3(4.0, 1.5, 2.0))
	var box := AABB()
	var first := true
	for p in parts(cat, mat):
		var c: Vector3 = p[0]
		var s: Vector3 = p[1]
		var b := AABB(c - s * 0.5, s)
		box = b if first else box.merge(b)
		first = false
	return box


## Texture files of a (category, material): "<cat>_<mat>" first, then "<mat>". {} = none found (flat colour).
static func _tex_set(cat: String, mat: String) -> Dictionary:
	var ck := "%s|%s" % [cat, mat]
	if _tex_cache.has(ck):
		return _tex_cache[ck]
	var res := {}
	for nm in [cat + "_" + mat, mat]:
		var a := _find_tex(String(nm), "albedo")
		if a != null:
			res = {"key": String(nm), "albedo": a, "normal": _find_tex(String(nm), "normal"), "rough": _find_tex(String(nm), "rough")}
			break
	_tex_cache[ck] = res
	return res


static func _find_tex(nm: String, kind: String) -> Texture2D:
	for e in TEX_EXT:
		var path := "%s%s_%s.%s" % [TEX_DIR, nm, kind, e]
		if ResourceLoader.exists(path):
			return ResourceTrace.load_res(path) as Texture2D
	return null


static func _mat_key(cat: String, mat: String) -> String:
	var key := mat
	if not BARRIER_MODELS.has(mat):
		var ts := _tex_set(cat, mat)
		if not ts.is_empty():
			key = String(ts["key"])
	return key + "#ramp" if cat == "ramp" else key


## The .glb of a barrier model: its meshes (with their transforms) and the material (texture included) it came with.
static func _model(mat: String) -> Dictionary:
	if _model_cache.has(mat):
		return _model_cache[mat]
	var res := {}
	var path := String(BARRIER_MODELS.get(mat, ""))
	if path != "" and ResourceLoader.exists(path):
		var ps := ResourceTrace.load_res(path) as PackedScene
		var root: Node = null
		if ps != null:
			root = ps.instantiate()
		if root != null:
			var found: Array = []
			_collect_meshes(root, Transform3D.IDENTITY, found)
			root.free()
			if not found.is_empty():
				var smat: StandardMaterial3D = null
				for f in found:
					var sm := (f[0] as Mesh).surface_get_material(0)
					if sm is StandardMaterial3D:
						smat = sm as StandardMaterial3D
						break
				if smat == null:
					smat = StandardMaterial3D.new()
					smat.albedo_color = (MATS[mat] as Array)[0]
				res = {"parts": found, "mat": smat}
	_model_cache[mat] = res
	return res


static func _collect_meshes(n: Node, xf: Transform3D, out: Array) -> void:
	for ch in n.get_children():
		var cx := xf
		if ch is Node3D:
			cx = xf * (ch as Node3D).transform
		if ch is MeshInstance3D and (ch as MeshInstance3D).mesh != null:
			out.append([(ch as MeshInstance3D).mesh, cx])
		_collect_meshes(ch, cx, out)


static func _material(mat: String, ghost: bool, cat: String = "") -> StandardMaterial3D:
	var d: Array = MATS.get(mat, MATS["wood"])
	if ghost:
		var g := StandardMaterial3D.new()
		g.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		g.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		g.cull_mode = BaseMaterial3D.CULL_DISABLED
		g.albedo_color = Color(0.2, 1.0, 0.3, 0.45)
		return g
	if BARRIER_MODELS.has(mat):
		var md := _model(mat)
		if not md.is_empty():
			return md["mat"]
	var key := _mat_key(cat, mat)
	if _mat_cache.has(key):
		return _mat_cache[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = d[0]
	m.roughness = d[1]
	m.metallic = d[2]
	var ts := _tex_set(cat, mat)
	if not ts.is_empty() and not BARRIER_MODELS.has(mat):
		m.albedo_texture = ts["albedo"]
		m.albedo_color = Color(1, 1, 1, (d[0] as Color).a)   # the texture gives the colour (glass keeps its see-through alpha)
		m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		if ts["normal"] != null:
			m.normal_enabled = true
			m.normal_texture = ts["normal"]
		if ts["rough"] != null:
			m.roughness_texture = ts["rough"]
			m.roughness = 1.0
		if mat == "wire":   # chain-link: the png has transparent holes
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
			m.alpha_scissor_threshold = 0.5
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
	if cat == "ramp":   # the prism mesh has stretched UVs: map the texture in space instead (1 tile = 2 m)
		m.uv1_triplanar = true
		m.uv1_scale = Vector3(0.5, 0.5, 0.5)
	if (d[0] as Color).a < 1.0:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat_cache[key] = m
	return m


## stage 0 = intact, 1 = cracked (< 66 % hp), 2 = badly cracked (< 33 %). Cached: every piece of a material shares them.
static func _stage_material(mat: String, stage: int, cat: String = "") -> StandardMaterial3D:
	if stage <= 0:
		return _material(mat, false, cat)
	var key := "%s#%d" % [_mat_key(cat, mat), stage]
	if _mat_cache.has(key):
		return _mat_cache[key]
	var base := _material(mat, false, cat)
	var m := base.duplicate() as StandardMaterial3D
	var k := 0.84 if stage == 1 else 0.64
	m.albedo_color = Color(base.albedo_color.r * k, base.albedo_color.g * k, base.albedo_color.b * k, base.albedo_color.a)
	if not BARRIER_MODELS.has(mat):   # the models only get darker (their UVs are an atlas, a crack tile would not fit)
		m.detail_enabled = true
		m.detail_blend_mode = BaseMaterial3D.BLEND_MODE_MUL
		m.detail_uv_layer = BaseMaterial3D.DETAIL_UV_1
		m.detail_albedo = _crack_texture(stage)
	_mat_cache[key] = m
	return m


## Dark jagged lines on white (multiplied over the colour). Tiles every 2 m (the mesh UVs are in half metres).
static func _crack_texture(stage: int) -> ImageTexture:
	var size := 128
	var img := Image.create(size, size, true, Image.FORMAT_RGBA8)
	img.fill(Color(1, 1, 1, 1))
	var rng := RandomNumberGenerator.new()
	rng.seed = 7001 + stage
	var lines := 4 if stage == 1 else 10
	for i in lines:
		var p := Vector2(rng.randf_range(0.0, float(size)), rng.randf_range(0.0, float(size)))
		var a := rng.randf() * TAU
		var steps := rng.randi_range(16, 34)
		for s in steps:
			a += rng.randf_range(-0.7, 0.7)
			p += Vector2.from_angle(a) * rng.randf_range(2.0, 4.0)
			var x := posmod(int(p.x), size)
			var y := posmod(int(p.y), size)
			img.set_pixel(x, y, Color(0.08, 0.08, 0.08, 1))
			img.set_pixel((x + 1) % size, y, Color(0.2, 0.2, 0.2, 1))
			img.set_pixel(x, (y + 1) % size, Color(0.2, 0.2, 0.2, 1))
	img.generate_mipmaps()
	return SafeTex.from_image(img)


static func set_ghost_ok(ghost: Node3D, ok: bool) -> void:
	var m := ghost.get_meta("ghost_mat", null) as StandardMaterial3D
	if m != null:
		m.albedo_color = Color(0.2, 1.0, 0.3, 0.45) if ok else Color(1.0, 0.2, 0.2, 0.45)


# faces of a box: [normal, u, v] with u x v = normal (the winding below is clockwise seen from outside, as Godot wants)
const _FACES := [
	[Vector3(0, 0, 1), Vector3(1, 0, 0), Vector3(0, 1, 0)],
	[Vector3(0, 0, -1), Vector3(-1, 0, 0), Vector3(0, 1, 0)],
	[Vector3(1, 0, 0), Vector3(0, 0, -1), Vector3(0, 1, 0)],
	[Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 1, 0)],
	[Vector3(0, 1, 0), Vector3(1, 0, 0), Vector3(0, 0, -1)],
	[Vector3(0, -1, 0), Vector3(1, 0, 0), Vector3(0, 0, 1)],
]


## All the boxes of a piece as ONE mesh (one surface): the tower is 25 boxes, the stairs 10: they used to be that many draw calls.
static func _merged_mesh(cat: String, mat: String) -> ArrayMesh:
	var key := "%s|%s" % [cat, mat if cat == "barrier" else ""]
	if _mesh_cache.has(key):
		return _mesh_cache[key]
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var tans := PackedFloat32Array()   # needed by normal maps
	var idx := PackedInt32Array()
	for p in parts(cat, mat):
		var c: Vector3 = p[0]
		var h: Vector3 = (p[1] as Vector3) * 0.5
		for f in _FACES:
			var n: Vector3 = f[0]
			var u: Vector3 = f[1]
			var v: Vector3 = f[2]
			var ctr := c + Vector3(n.x * h.x, n.y * h.y, n.z * h.z)
			var eu := u * (absf(u.x) * h.x + absf(u.y) * h.y + absf(u.z) * h.z)
			var ev := v * (absf(v.x) * h.x + absf(v.y) * h.y + absf(v.z) * h.z)
			var base := verts.size()
			for corner in [ctr - eu - ev, ctr + eu - ev, ctr + eu + ev, ctr - eu + ev]:
				var cv: Vector3 = corner
				verts.append(cv)
				norms.append(n)
				uvs.append(Vector2(cv.dot(u), -cv.dot(v)) * 0.5)   # V grows downwards: textures stand upright
				tans.append_array(PackedFloat32Array([u.x, u.y, u.z, 1.0]))
			idx.append_array(PackedInt32Array([base, base + 2, base + 1, base, base + 3, base + 2]))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TANGENT] = tans
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_mesh_cache[key] = mesh
	return mesh


static func _box_shape(size: Vector3) -> BoxShape3D:
	var key := "%.3f,%.3f,%.3f" % [size.x, size.y, size.z]
	if _shape_cache.has(key):
		return _shape_cache[key]
	var bs := BoxShape3D.new()
	bs.size = size
	_shape_cache[key] = bs
	return bs


static func _ramp_res() -> Array:
	if _ramp_cache.is_empty():
		var pm := PrismMesh.new()
		pm.size = Vector3(4.0, 1.5, 2.0)
		pm.left_to_right = 1.0
		_ramp_cache = [pm, pm.create_convex_shape()]
	return _ramp_cache


static func make(cat: String, mat: String, ghost: bool = false) -> Node3D:
	var root: Node3D
	if ghost:
		root = Node3D.new()
	else:
		var body := Piece.new()
		body.collision_layer = 1
		body.collision_mask = 1
		body.set_meta("surface", String((MATS.get(mat, MATS["wood"]) as Array)[3]))
		body.set_meta("cat", cat)
		body.set_meta("mat", mat)
		root = body
	var m := _material(mat, ghost, cat)
	if ghost:
		root.set_meta("ghost_mat", m)
	var far := VIS_RANGE_TOWER if cat == "tower" else VIS_RANGE
	var model := _model(mat) if (cat == "barrier" and BARRIER_MODELS.has(mat)) else {}
	var meshes: Array = []   # [Mesh, Transform3D]
	if cat == "ramp":   # right-angled prism rising toward +X
		var rr := _ramp_res()
		meshes.append([rr[0], Transform3D(Basis.IDENTITY, Vector3(0, 0.75, 0))])
		if not ghost:
			var cs := CollisionShape3D.new()
			cs.shape = rr[1]
			cs.position = Vector3(0, 0.75, 0)
			root.add_child(cs)
	else:
		if not model.is_empty():
			meshes = model["parts"]
		else:
			meshes.append([_merged_mesh(cat, mat), Transform3D.IDENTITY])
		if not ghost:
			for p in parts(cat, mat):
				var cs := CollisionShape3D.new()
				cs.shape = _box_shape(p[1])
				cs.position = p[0]
				root.add_child(cs)
	for mp in meshes:
		var mi := MeshInstance3D.new()
		mi.mesh = mp[0]
		mi.transform = mp[1]
		mi.material_override = m
		if not ghost:
			mi.visibility_range_end = far
			mi.visibility_range_end_margin = 10.0
		root.add_child(mi)
	if not ghost:
		_configure(root, cat, mat)
	return root
