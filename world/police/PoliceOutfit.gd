class_name PoliceOutfit
extends RefCounted
## Police section 3: the look of a patrol cop on the player's own body (Player.tscn, Y Bot skin):
##   blue shirt + sleeves, black trousers + boots, skin-colour head and hands, and "POLICE" written on the belly (and on the back).
## How: once per game the Y Bot mesh is copied with a vertex colour per vertex (the colour of the bone that moves the vertex most), and
## the body materials use the vertex colour as albedo. The copy is cached and shared by every cop (no cost per cop).
## If anything is missing (no skeleton / no mesh) the cop simply keeps the normal Y Bot look: nothing breaks.

const MeshBank = preload("res://boot/MeshBank.gd")   # خبز نتائج _coloured و _low

const BLUE := Color(0.10, 0.23, 0.58)
const BLACK := Color(0.035, 0.035, 0.045)
const SKIN := Color(0.80, 0.62, 0.50)
const TEXT_BONES: Array[String] = ["Spine", "Spine1"]   # the belly text sits on the first of these that exists
const TEXT_SIZE_PX: float = 0.0012                       # Label3D pixel_size (metres per pixel): ~28 cm wide text

static var _cache: Dictionary = {}   # source mesh instance id -> coloured ArrayMesh
static var _low_cache: Dictionary = {}   # source mesh instance id -> low-poly ArrayMesh (shared by every cop)
const LOW_RATIO: float = 0.35            # a cop body keeps ~35 % of the player's triangles (enough for a cop, not a hero model)


static func apply_patrol(body: Node) -> void:
	var skel: Skeleton3D = body.get("_target_skeleton") as Skeleton3D
	for node in body.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var cm: ArrayMesh = _coloured(mi, skel)
		if cm == null:
			continue
		mi.mesh = cm
		for s in cm.get_surface_count():
			var mat := mi.get_surface_override_material(s) as StandardMaterial3D
			if mat == null:
				var base := cm.surface_get_material(s) as StandardMaterial3D
				mat = base.duplicate() as StandardMaterial3D if base != null else StandardMaterial3D.new()
				mi.set_surface_override_material(s, mat)
			mat.vertex_color_use_as_albedo = true
			mat.albedo_color = Color.WHITE
			mat.albedo_texture = null
	_add_text(body, skel)


## Section 7: only the white "POLICE" text on a body that keeps its own skin (SWAT).
static func add_label(body: Node) -> void:
	_add_text(body, body.get("_target_skeleton") as Skeleton3D)


static func _region_color(bone: String) -> Color:
	var b := bone.to_lower()
	for k in ["head", "neck", "hand", "thumb", "index", "middle", "ring", "pinky", "jaw", "eye"]:
		if b.contains(k):
			return SKIN
	if b.contains("arm") or b.contains("shoulder") or b.contains("spine"):
		return BLUE
	return BLACK   # hips, legs, feet, toes


static func _bone_name(mi: MeshInstance3D, skel: Skeleton3D, idx: int) -> String:
	if mi.skin != null and idx >= 0 and idx < mi.skin.get_bind_count():
		var n: String = mi.skin.get_bind_name(idx)
		if n != "":
			return n
		if skel != null:
			return skel.get_bone_name(mi.skin.get_bind_bone(idx))
	return ""


static func _coloured(mi: MeshInstance3D, skel: Skeleton3D) -> ArrayMesh:
	var src := mi.mesh as ArrayMesh
	if src == null:
		return null
	var key: int = src.get_instance_id()
	if _cache.has(key):
		return _cache[key]
	var bkey: String = MeshBank.hash_of(MeshBank.mesh_sig(src) + "|col|" + (str(mi.skin.get_bind_count()) if mi.skin != null else "0"))
	var hit: Variant = MeshBank.fetch("police_col", bkey)
	if hit != null:
		var hd: Dictionary = hit
		var cm: ArrayMesh = _from_bank(src, hd["surfs"])
		_cache[key] = cm
		return cm
	var out := ArrayMesh.new()
	var b_arrs: Array = []
	var b_prims: Array = []
	var b_flags: Array = []
	for s in src.get_surface_count():
		var arr: Array = src.surface_get_arrays(s)
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var n: int = verts.size()
		var bones: Variant = arr[Mesh.ARRAY_BONES]
		var weights: Variant = arr[Mesh.ARRAY_WEIGHTS]
		var per: int = 0
		if bones != null and weights != null and n > 0:
			per = (bones as PackedInt32Array).size() / n
		var idx_color: Dictionary = {}   # bind index -> colour (computed once per bone)
		var cols := PackedColorArray()
		cols.resize(n)
		for i in n:
			var col: Color = BLACK
			if per > 0:
				var best: int = 0
				var bw: float = -1.0
				for k in per:
					var w: float = (weights as PackedFloat32Array)[i * per + k]
					if w > bw:
						bw = w
						best = (bones as PackedInt32Array)[i * per + k]
				if not idx_color.has(best):
					idx_color[best] = _region_color(_bone_name(mi, skel, best))
				col = idx_color[best]
			cols[i] = col
		arr[Mesh.ARRAY_COLOR] = cols
		var flags: int = Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS if per == 8 else 0
		out.add_surface_from_arrays(MeshSafe.prim(src, s), arr, [], {}, flags)
		out.surface_set_material(s, src.surface_get_material(s))
		b_arrs.append(arr)
		b_prims.append(MeshSafe.prim(src, s))
		b_flags.append(flags)
	MeshBank.put("police_col", bkey, {"surfs": _pack(b_arrs, b_prims, b_flags)})
	_cache[key] = out
	return out


## "POLICE" on the belly and on the back: two Label3D nodes on a spine bone, placed once the body stands in the world.
static func _add_text(body: Node, skel: Skeleton3D) -> void:
	if skel == null:
		return
	var bi: int = -1
	for want in TEXT_BONES:
		for i in skel.get_bone_count():
			if skel.get_bone_name(i).ends_with(want):
				bi = i
				break
		if bi >= 0:
			break
	if bi < 0:
		return
	var ba := BoneAttachment3D.new()
	ba.name = "PoliceText"
	ba.bone_name = skel.get_bone_name(bi)
	skel.add_child(ba)
	var front := _label()
	var back := _label()
	ba.add_child(front)
	ba.add_child(back)
	_place_text.call_deferred(body, ba, front, back)


static func _label() -> Label3D:
	var l := Label3D.new()
	l.text = "POLICE"
	l.font_size = 32   # lighter glyph atlas: half the font size, double the pixel size = the same ~28 cm text
	l.pixel_size = TEXT_SIZE_PX * 2.0
	l.modulate = Color(1, 1, 1, 1)
	l.outline_modulate = Color(0, 0, 0, 1)
	l.outline_size = 5
	l.double_sided = false
	l.shaded = false
	l.no_depth_test = false
	l.visibility_range_end = 25.0   # unreadable further away: saves two draw calls per officer
	return l


## Runs a frame later: the body already has its world pose, so the text is put 13 cm in front of / behind the bone, facing outwards.
static func _place_text(body: Node, ba: BoneAttachment3D, front: Label3D, back: Label3D) -> void:
	if not is_instance_valid(body) or not is_instance_valid(ba) or not ba.is_inside_tree():
		return
	var vr: Node3D = body.get("visual_root") as Node3D
	if vr == null or not vr.is_inside_tree():
		return
	var yaw: float = float(body.get_parent().get("facing")) if body.get_parent() != null and body.get_parent().get("facing") != null else 0.0
	var fwd := Basis(Vector3.UP, yaw) * Vector3(0, 0, -1)
	var c: Vector3 = ba.global_position
	front.global_transform = Transform3D(Basis.looking_at(-fwd, Vector3.UP), c + fwd * 0.13)
	back.global_transform = Transform3D(Basis.looking_at(fwd, Vector3.UP), c - fwd * 0.13)


## Low-poly cop body: every skinned mesh of the body is swapped (once per game, cached) for a simplified copy with ~LOW_RATIO of
## the triangles (meshoptimizer through ImporterMesh.generate_lods; bones / weights / colours / UVs are kept, so the animation,
## ragdoll and hit boxes are untouched). Call it AFTER the skin / outfit is set. If simplifying fails the mesh simply stays as it is.
static func make_low(body: Node) -> void:
	for node in body.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or not (mi.mesh is ArrayMesh) or mi.mesh.get_surface_count() == 0:
			continue
		if ((mi.mesh as ArrayMesh).surface_get_format(0) & Mesh.ARRAY_FORMAT_BONES) == 0:
			continue   # only the skinned body (not the pistol / text)   (من الفورمات: بدون قراءة الميش من الـ GPU)
		var low: ArrayMesh = _low(mi.mesh as ArrayMesh)
		if low == null:
			continue
		var mats: Array = []
		for s in mi.mesh.get_surface_count():
			mats.append(mi.get_surface_override_material(s))
		mi.mesh = low
		for s in mini(mats.size(), low.get_surface_count()):
			if mats[s] != null:
				mi.set_surface_override_material(s, mats[s])
		mi.lod_bias = 0.5   # from a distance the engine may go even lower


static func _low(src: ArrayMesh) -> ArrayMesh:
	var key: int = src.get_instance_id()
	if _low_cache.has(key):
		return _low_cache[key]
	var bkey: String = MeshBank.hash_of(MeshBank.mesh_sig(src) + "|low|" + str(MeshBank._q(LOW_RATIO)))
	var hit: Variant = MeshBank.fetch("police_low", bkey)
	if hit != null:
		var hd: Dictionary = hit
		var res: ArrayMesh = null
		if not bool(hd.get("none", false)):
			res = _from_bank(src, hd["surfs"])
		_low_cache[key] = res
		return res
	var im := ImporterMesh.new()
	var flags: Array = []
	for s in src.get_surface_count():
		var arr: Array = src.surface_get_arrays(s)
		if arr[Mesh.ARRAY_INDEX] == null or arr[Mesh.ARRAY_VERTEX] == null:
			MeshBank.put("police_low", bkey, {"none": true})
			_low_cache[key] = null
			return null
		var per: int = (arr[Mesh.ARRAY_BONES] as PackedInt32Array).size() / maxi((arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size(), 1) if arr[Mesh.ARRAY_BONES] != null else 0
		var f: int = Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS if per == 8 else 0
		flags.append(f)
		im.add_surface(MeshSafe.prim(src, s), arr, [], {}, src.surface_get_material(s), "", f)
	im.generate_lods(25.0, 60.0, [])
	var out := ArrayMesh.new()
	var reduced := false
	var b_arrs: Array = []
	var b_prims: Array = []
	var b_flags: Array = []
	for s in im.get_surface_count():
		var arr: Array = im.get_surface_arrays(s)
		var full: int = (arr[Mesh.ARRAY_INDEX] as PackedInt32Array).size()
		var best: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		for l in im.get_surface_lod_count(s):   # the LOD closest to LOW_RATIO (LODs go from fine to coarse)
			var idx: PackedInt32Array = im.get_surface_lod_indices(s, l)
			if idx.size() >= 3 and float(idx.size()) >= float(full) * LOW_RATIO * 0.6:
				best = idx
				if float(idx.size()) <= float(full) * LOW_RATIO:
					break
		if best.size() < full:
			reduced = true
		arr[Mesh.ARRAY_INDEX] = best
		out.add_surface_from_arrays(MeshSafe.prim(src, s), arr, [], {}, int(flags[s]))
		out.surface_set_material(s, src.surface_get_material(s))
		b_arrs.append(arr)
		b_prims.append(MeshSafe.prim(src, s))
		b_flags.append(int(flags[s]))
	if not reduced:
		out = null
		MeshBank.put("police_low", bkey, {"none": true})
	else:
		MeshBank.put("police_low", bkey, {"surfs": _pack(b_arrs, b_prims, b_flags)})
	_low_cache[key] = out
	return out


# ───────────── الخبز (MeshBank) ─────────────

## يحفظ مصفوفات كل سطح (surface) كما هي: [{a, p, f}]
static func _pack(arrs: Array, prims: Array, flags: Array) -> Array:
	var out: Array = []
	for i in arrs.size():
		out.append({"a": arrs[i], "p": int(prims[i]), "f": int(flags[i])})
	return out


## يبني ArrayMesh من القائمة المخبوزة، والمواد من الميش الأصلي.
static func _from_bank(src: ArrayMesh, surfs: Array) -> ArrayMesh:
	var out := ArrayMesh.new()
	for i in surfs.size():
		var e: Dictionary = surfs[i]
		out.add_surface_from_arrays(int(e["p"]), e["a"], [], {}, int(e["f"]))
		out.surface_set_material(i, src.surface_get_material(i))
	return out
