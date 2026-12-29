extends RefCounted
## Blood stains on the ground (flat textured quads, work in every renderer). Used after a high fall and while bleeding.
## BloodStains.add(parent, position, normal, size, life_seconds, is_drip)  -> the stain grows like a spreading pool,
## darkens as it dries and fades out at the end of its life. Drips are capped so a long bleed never piles up nodes.
## Use through:  const BloodStains = preload("res://world/BloodStains.gd")

const VARIANTS := 4
const TEX_SIZE := 96
const MAX_DRIPS := 36

static var _tex: Array = []
static var _drips: Array = []


class Stain extends MeshInstance3D:
	var age: float = 0.0
	var life: float = 200.0
	var grow_time: float = 6.0
	var full_size: float = 1.0
	var mat: StandardMaterial3D

	func _process(delta: float) -> void:
		age += delta
		if age >= life:
			queue_free()
			return
		var g: float = clampf(age / maxf(grow_time, 0.01), 0.0, 1.0)
		g = 1.0 - pow(1.0 - g, 3.0)
		var s: float = lerpf(0.30, 1.0, g)
		scale = Vector3(s, 1.0, s)
		var dry: float = clampf(age / (life * 0.7), 0.0, 1.0)          # the blood darkens while it dries
		var fade: float = clampf((life - age) / 30.0, 0.0, 1.0)         # last 30 s: fade out
		mat.albedo_color = Color(lerpf(1.0, 0.62, dry), lerpf(1.0, 0.55, dry), lerpf(1.0, 0.55, dry), fade)


## Round change (FPS map): every stain disappears at once.
static func clear_all(tree: SceneTree) -> void:
	_drips.clear()
	if tree != null:
		for n in tree.get_nodes_in_group("round_fx"):
			if n is MeshInstance3D and n.get_script() != null and "grow_time" in n:
				n.queue_free()


## Build the textures once (call it early, e.g. when the player is created, to avoid a hitch at the first splat).
static func warm_up() -> void:
	if not _tex.is_empty():
		return
	for v in VARIANTS:
		_tex.append(_make_texture(1000 + v * 77))


static func add(parent: Node, pos: Vector3, normal: Vector3, size: float, life: float = 220.0, is_drip: bool = false, on_surface: bool = false) -> void:
	if parent == null or not parent.is_inside_tree():
		return
	warm_up()
	var st := Stain.new()
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(size, size)
	st.mesh = mesh
	var m := StandardMaterial3D.new()
	m.albedo_texture = _tex[randi() % VARIANTS]
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.roughness = 0.22
	m.metallic_specular = 0.7
	m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_OPAQUE_ONLY
	st.mat = m
	st.material_override = m
	st.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	st.life = life
	st.grow_time = 2.0 if is_drip else 7.0
	st.full_size = size
	st.add_to_group("round_fx")
	parent.add_child(st)
	var n := normal.normalized() if normal.length() > 0.1 else Vector3.UP
	if n.dot(Vector3.UP) < 0.2 and not on_surface:    # on_surface: stick to walls / car bodies with their real normal
		n = Vector3.UP
	var basis := Basis(Quaternion(Vector3.UP, n)) * Basis(Vector3.UP, randf() * TAU)
	st.global_transform = Transform3D(basis, pos + n * ((0.02 if on_surface else 0.012) + randf() * 0.004))
	st.scale = Vector3(0.3, 1.0, 0.3)
	if is_drip:
		_drips.append(st)
		while _drips.size() > MAX_DRIPS:
			var old = _drips.pop_front()
			if is_instance_valid(old):
				old.queue_free()


## Irregular dark-red blob: a few overlapping circles (metaball field) plus tiny satellite drops.
static func _make_texture(seed_value: int) -> ImageTexture:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var lobes: Array = []
	for i in rng.randi_range(6, 9):
		var a := rng.randf() * TAU
		var d := rng.randf_range(0.0, 0.26)
		lobes.append([0.5 + cos(a) * d, 0.5 + sin(a) * d, rng.randf_range(0.07, 0.17)])
	for i in rng.randi_range(5, 8):
		var a := rng.randf() * TAU
		var d := rng.randf_range(0.30, 0.43)
		lobes.append([0.5 + cos(a) * d, 0.5 + sin(a) * d, rng.randf_range(0.012, 0.035)])
	var img := Image.create(TEX_SIZE, TEX_SIZE, false, Image.FORMAT_RGBA8)
	for y in TEX_SIZE:
		for x in TEX_SIZE:
			var u := (float(x) + 0.5) / float(TEX_SIZE)
			var v := (float(y) + 0.5) / float(TEX_SIZE)
			var f := 0.0
			for l in lobes:
				var dx: float = u - float(l[0])
				var dy: float = v - float(l[1])
				f += float(l[2]) * float(l[2]) / (dx * dx + dy * dy + 0.00001)
			var a := smoothstep(0.85, 1.25, f)
			var core := clampf((f - 1.0) / 3.0, 0.0, 1.0)
			var col := Color(0.50, 0.03, 0.03).lerp(Color(0.27, 0.01, 0.02), core)
			img.set_pixel(x, y, Color(col.r, col.g, col.b, a * 0.94))
	return SafeTex.from_image(img)
