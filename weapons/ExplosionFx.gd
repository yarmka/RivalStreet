extends RefCounted
## Rocket launch + explosion: fire, smoke, sparks, shock ring, scorch mark, light flash, sound, camera shake,
## damage to the local player (instant kill near the blast, thrown back), pushing crates / bodies, damage to blocks.
## Every client runs explode() itself: the shooter's rocket sends the blast position over LanNet and each device
## decides what the blast does to its OWN local player.
## Use through:  const ExplosionFx = preload("res://weapons/ExplosionFx.gd")

const WeaponSfx = preload("res://ui/WeaponSfx.gd")
const BulletFx = preload("res://weapons/BulletFx.gd")
const FireFx = preload("res://weapons/FireFx.gd")

## Distances from the blast centre (metres, measured to the player's chest).
const KILL_RADIUS := 10.0       # inside = dies at once
const DAMAGE_RADIUS := 24.0     # outside KILL: damage 60 -> 8 with distance, plus a light push
const SHOCK_RADIUS := 50.0      # the visible circular shockwave grows out to this distance
const SHOCK_FADE_FROM := 12.0   # ...and fades away between this radius and SHOCK_RADIUS
const SHOCK_TIME := 1.8         # seconds for the wave to reach SHOCK_RADIUS
const WORLD_RADIUS := 6.0       # blocks / crates / dead bodies
const CAR_RADIUS := 7.5         # a car whose body centre is closer than this to the blast is thrown, flips and its driver dies
const WORLD_DAMAGE := 260.0     # at the centre (blocks have 150 hp, crates 100 hp)
const MAX_SCORCH := 14
const SCORCH_LIFE := 70.0
## Effects quality follows the graphics setting (sky_fx 0/1/2) -> fewer / smaller particles on weak devices.
static var QUALITY := 1.0
static var _fx_level := 2
## Chain reactions (car -> car -> car) used to draw N full explosions in ONE frame. Visuals of a blast close in time+space to the last one are thinned.
const MERGE_TIME := 0.35
const MERGE_DIST := 14.0
static var _last_fx_ms := -100000
static var _last_fx_pos := Vector3(INF, INF, INF)
static var _recent_fx := 0
## Shared materials / meshes: one material per kind instead of a new StandardMaterial3D for every emitter (fewer uniform sets, less CPU per blast).
static var _mat_cache := {}
static var _quad_cache := {}

static var _scorch: Array = []
static var _tex_blob: ImageTexture
static var _tex_flame: ImageTexture
static var _tex_scorch: ImageTexture
static var _tex_ring: ImageTexture
static var _shock_shader: Shader


static func _refresh_quality() -> void:
	var lvl := 2
	var gs = load("res://ui/GameSettings.gd")
	if gs != null:
		lvl = int(gs.get_value("sky_fx"))
	_fx_level = clampi(lvl, 0, 2)
	QUALITY = [0.4, 0.65, 1.0][_fx_level]


static func _particle_mat(add: bool, sparks: bool) -> StandardMaterial3D:
	var key := int(add) * 2 + int(sparks)
	if _mat_cache.has(key):
		return _mat_cache[key]
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if add:
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.vertex_color_use_as_albedo = true
	m.albedo_texture = _blob_texture()
	m.billboard_keep_scale = true
	if sparks:
		m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	else:
		m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		m.particles_anim_h_frames = 1
		m.particles_anim_v_frames = 1
		m.particles_anim_loop = false
	_mat_cache[key] = m
	return m


static func _quad(size: float, add: bool, sparks: bool) -> QuadMesh:
	var key := "%0.2f_%d_%d" % [size, int(add), int(sparks)]
	if _quad_cache.has(key):
		return _quad_cache[key]
	var q := QuadMesh.new()
	q.size = Vector2.ONE * size
	if sparks:
		q.material = _particle_mat(add, sparks)
	elif add:
		q.material = FireFx.flame_material(true)
	else:
		q.material = FireFx.smoke_material(0.7)
	_quad_cache[key] = q
	return q


# ───────────────────────────── textures ─────────────────────────────

static func _blob_texture() -> ImageTexture:
	if _tex_blob == null:
		var size := 96
		var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
		var nz := FastNoiseLite.new()
		nz.seed = 7
		nz.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		nz.fractal_type = FastNoiseLite.FRACTAL_FBM
		nz.fractal_octaves = 4
		nz.frequency = 0.045
		var c := (float(size) - 1.0) * 0.5
		for y in size:
			for x in size:
				var r := Vector2(float(x) - c, float(y) - c).length() / c
				var n := nz.get_noise_2d(float(x), float(y)) * 0.5 + 0.5
				var edge := 0.55 + (n - 0.5) * 0.7
				var a := 1.0 - smoothstep(edge - 0.45, edge + 0.25, r)
				img.set_pixel(x, y, Color(1, 1, 1, clampf(a, 0.0, 1.0)))
		_tex_blob = SafeTex.from_image(img)
	return _tex_blob


static func _flame_texture() -> ImageTexture:
	## A real flame tongue (64 x 96): wide and bright at the base, a ragged teardrop that narrows and flickers to a tip, hot white core.
	if _tex_flame == null:
		var w := 64
		var h := 96
		var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
		var nz := FastNoiseLite.new()
		nz.seed = 31
		nz.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		nz.fractal_type = FastNoiseLite.FRACTAL_FBM
		nz.fractal_octaves = 3
		nz.frequency = 0.05
		for y in h:
			var t := float(y) / float(h - 1)             # 0 = tip (top), 1 = base (bottom)
			var half := lerpf(0.04, 0.46, pow(t, 0.75))  # half width at this height
			var sway := nz.get_noise_2d(0.0, float(y) * 1.3) * 0.16 * (1.0 - t)   # the tip leans / licks sideways
			for x in w:
				var u := (float(x) / float(w - 1)) - 0.5 - sway
				var n := nz.get_noise_2d(float(x) * 1.6, float(y) * 1.1) * 0.5 + 0.5
				var edge := half * (0.78 + 0.5 * n)
				var d := absf(u)
				var a := 1.0 - smoothstep(edge * 0.35, edge, d)
				a *= smoothstep(0.0, 0.10, t) * (1.0 - smoothstep(0.88, 1.0, t) * 0.55)   # soft tip, soft bottom
				var core := (1.0 - smoothstep(0.0, edge * 0.55, d)) * smoothstep(0.35, 1.0, t)
				var v := clampf(0.55 + core * 0.45 + (n - 0.5) * 0.25, 0.0, 1.0)         # brighter in the middle, darker ragged edges
				img.set_pixel(x, y, Color(v, v, v, clampf(a, 0.0, 1.0)))
		_tex_flame = SafeTex.from_image(img)
	return _tex_flame


## Embers / sparks that rise from a fire and get carried sideways by the wind, glowing and fading: tiny additive dots (a looping emitter, a child of `parent`).
static func make_embers(parent: Node3D, radius: float) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.amount = 28
	p.lifetime = 1.9
	p.local_coords = false
	p.direction = Vector3.UP
	p.spread = 38.0
	p.initial_velocity_min = 1.2
	p.initial_velocity_max = 4.2
	p.gravity = Vector3(0.9, 1.4, 0.35)   # warm air lifts them, the wind pushes them sideways
	p.damping_min = 0.2
	p.damping_max = 0.8
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = radius
	p.randomness = 0.8
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, 1.0))
	curve.add_point(Vector2(1.0, 0.15))
	p.scale_amount_curve = curve
	p.scale_amount_min = 0.5
	p.scale_amount_max = 1.2
	p.color_ramp = _ramp([[0.0, Color(1.0, 0.92, 0.55, 1.0)], [0.4, Color(1.0, 0.55, 0.12, 0.85)], [1.0, Color(0.6, 0.1, 0.02, 0.0)]])
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE * 0.11
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.vertex_color_use_as_albedo = true
	m.albedo_texture = _blob_texture()
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.billboard_keep_scale = true
	m.particles_anim_h_frames = 1
	m.particles_anim_v_frames = 1
	m.particles_anim_loop = false
	quad.material = m
	p.mesh = quad
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(p)
	p.emitting = true
	return p


static func _scorch_texture() -> ImageTexture:
	if _tex_scorch == null:
		var size := 96
		var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
		var nz := FastNoiseLite.new()
		nz.seed = 21
		nz.frequency = 0.06
		var c := (float(size) - 1.0) * 0.5
		for y in size:
			for x in size:
				var r := Vector2(float(x) - c, float(y) - c).length() / c
				var n := nz.get_noise_2d(float(x), float(y)) * 0.5 + 0.5
				var edge := 0.62 + (n - 0.5) * 0.55
				var core := 1.0 - smoothstep(edge - 0.40, edge, r)
				var halo := (1.0 - smoothstep(0.2, 1.0, r)) * 0.25
				var a := clampf(core * 0.92 + halo, 0.0, 1.0)
				img.set_pixel(x, y, Color(0.04, 0.035, 0.03, a))
		_tex_scorch = SafeTex.from_image(img)
	return _tex_scorch


static func _ring_texture() -> ImageTexture:
	if _tex_ring == null:
		var size := 64
		var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
		var c := (float(size) - 1.0) * 0.5
		for y in size:
			for x in size:
				var r := Vector2(float(x) - c, float(y) - c).length() / c
				var a := smoothstep(0.70, 0.90, r) * (1.0 - smoothstep(0.90, 1.0, r))
				img.set_pixel(x, y, Color(1, 1, 1, a))
		_tex_ring = SafeTex.from_image(img)
	return _tex_ring


# ───────────────────────────── helpers ─────────────────────────────

static func _ramp(stops: Array) -> Gradient:
	var g := Gradient.new()
	var offs := PackedFloat32Array()
	var cols := PackedColorArray()
	for st in stops:
		offs.append(float(st[0]))
		cols.append(st[1])
	g.offsets = offs
	g.colors = cols
	return g


## One burst of particles. o: count, life, dir, spread, vmin, vmax, grav, damp, size, scale (Vector2: start/end), ramp, add (additive),
## burst (explosiveness), radius (emission sphere), spin (random rotation), sparks (true = plain billboard, no rotation).
static func _emit(parent: Node, pos: Vector3, o: Dictionary) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.one_shot = true
	p.emitting = false
	p.amount = maxi(2, int(float(o.get("count", 20)) * QUALITY))
	var life := float(o.get("life", 1.0))
	if life > 3.0:
		life = 3.0 + (life - 3.0) * QUALITY * 0.5   # 14 s smoke -> ~8.5 s high, ~4.4 s low
	p.lifetime = life
	p.explosiveness = float(o.get("burst", 1.0))
	p.randomness = 0.7
	p.direction = o.get("dir", Vector3.UP)
	p.spread = float(o.get("spread", 45.0))
	p.initial_velocity_min = float(o.get("vmin", 2.0))
	p.initial_velocity_max = float(o.get("vmax", 6.0))
	p.gravity = Vector3(0.0, float(o.get("grav", 0.0)), 0.0)
	var damp := float(o.get("damp", 0.0))
	p.damping_min = damp * 0.7
	p.damping_max = damp * 1.3
	var rad := float(o.get("radius", 0.0))
	if rad > 0.0:
		p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
		p.emission_sphere_radius = rad
	var sc: Vector2 = o.get("scale", Vector2(1.0, 1.0))
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, sc.x))
	curve.add_point(Vector2(1.0, sc.y))
	p.scale_amount_curve = curve
	p.scale_amount_min = 0.75
	p.scale_amount_max = 1.25
	if bool(o.get("spin", true)) and not bool(o.get("sparks", false)):
		p.angle_min = -180.0
		p.angle_max = 180.0
		p.angular_velocity_min = -40.0
		p.angular_velocity_max = 40.0
	p.color_ramp = o["ramp"]
	p.mesh = _quad(float(o.get("size", 1.0)), bool(o.get("add", false)), bool(o.get("sparks", false)))
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(p)
	p.global_position = pos
	p.emitting = true
	parent.get_tree().create_timer(p.lifetime * 1.35 + 0.3).timeout.connect(p.queue_free)
	return p


static func _light(parent: Node, pos: Vector3, energy: float, rng: float, life: float) -> void:
	var l := OmniLight3D.new()
	l.light_color = Color(1.0, 0.62, 0.28)
	l.light_energy = energy * FireFx.light_mul()
	l.omni_range = rng
	l.shadow_enabled = false
	parent.add_child(l)
	l.global_position = pos
	var tw := l.create_tween()
	tw.tween_property(l, "light_energy", 0.0, life).set_ease(Tween.EASE_OUT)
	tw.tween_callback(l.queue_free)


static func _flash_sprite(parent: Node, pos: Vector3, size: float, life: float, col: Color) -> void:
	var mi := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2.ONE
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	m.billboard_keep_scale = true
	m.albedo_texture = BulletFx._glow_texture()
	m.albedo_color = Color(col.r, col.g, col.b, col.a * FireFx.glow_mul())
	q.material = m
	mi.mesh = q
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	mi.global_position = pos
	mi.scale = Vector3.ONE * size * 0.3
	var tw := mi.create_tween()
	tw.set_parallel(true)
	tw.tween_property(mi, "scale", Vector3.ONE * size, life * 0.6).set_ease(Tween.EASE_OUT)
	tw.tween_property(m, "albedo_color:a", 0.0, life)
	tw.chain().tween_callback(mi.queue_free)


static func _ring(parent: Node, pos: Vector3, n: Vector3, max_r: float, life: float) -> void:
	var mi := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2.ONE
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.albedo_texture = _ring_texture()
	m.albedo_color = Color(1.0, 0.78, 0.5, 0.85)
	q.material = m
	mi.mesh = q
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	var up := Vector3.UP if absf(n.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
	mi.global_transform = Transform3D(Basis.looking_at(-n, up), pos + n * 0.08)
	mi.scale = Vector3(1.0, 1.0, 1.0)
	var tw := mi.create_tween()
	tw.set_parallel(true)
	tw.tween_property(mi, "scale", Vector3(max_r * 2.0, max_r * 2.0, 1.0), life).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	tw.tween_property(m, "albedo_color:a", 0.0, life)
	tw.chain().tween_callback(mi.queue_free)


## Air-blast shockwave: an invisible sphere that BENDS the picture behind it (screen refraction) with a thin bright condensation
## rim, growing fast to SHOCK_RADIUS (80 m) like the visible pressure wave of a real explosion. A low dust ring runs along the ground.
static func _shockwave(root: Node, pos: Vector3, n: Vector3) -> void:
	if _fx_level < 2:
		return   # screen-copy refraction is the most expensive part of the blast on phones
	if _shock_shader == null:
		_shock_shader = Shader.new()
		_shock_shader.code = """shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never;
uniform sampler2D screen_tex : hint_screen_texture, filter_linear;
uniform float strength = 1.0;
void fragment() {
	vec3 nrm = normalize(NORMAL);
	float f = pow(1.0 - abs(dot(nrm, normalize(VIEW))), 2.2);
	float rim = smoothstep(0.55, 0.95, f);
	vec2 off = nrm.xy * f * 0.016 * strength;
	vec3 col = texture(screen_tex, SCREEN_UV + off).rgb;
	col += vec3(1.0, 0.95, 0.85) * rim * 0.04 * strength;
	ALBEDO = col;
	ALPHA = smoothstep(0.08, 0.30, f) * clamp(strength * 0.4, 0.0, 0.4);
}
"""
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 1.0
	sm.height = 2.0
	sm.radial_segments = 20
	sm.rings = 10
	var mat := ShaderMaterial.new()
	mat.shader = _shock_shader
	mat.set_shader_parameter("strength", 1.0)
	sm.material = mat
	mi.mesh = sm
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.custom_aabb = AABB(Vector3.ONE * -1.0, Vector3.ONE * 2.0)
	root.add_child(mi)
	mi.global_position = pos + n * 0.3
	mi.scale = Vector3.ONE * 2.0
	var tw := mi.create_tween()
	tw.set_parallel(true)
	tw.tween_method(func(r: float):
		mi.scale = Vector3.ONE * r
		mat.set_shader_parameter("strength", 1.0 - smoothstep(SHOCK_FADE_FROM, SHOCK_RADIUS, r)),
		2.0, SHOCK_RADIUS, SHOCK_TIME).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUAD)
	tw.chain().tween_callback(mi.queue_free)


static func _scorch_mark(parent: Node, pos: Vector3, n: Vector3, size: float) -> void:
	var mi := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2.ONE * size
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.albedo_texture = _scorch_texture()
	q.material = m
	mi.mesh = q
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	var up := Vector3.UP if absf(n.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
	var b := Basis.looking_at(-n, up) * Basis(Vector3.BACK, randf() * TAU)
	mi.global_transform = Transform3D(b, pos + n * 0.02)
	_scorch.append(mi)
	while _scorch.size() > MAX_SCORCH:
		var old = _scorch.pop_front()
		if is_instance_valid(old):
			old.queue_free()
	var tw := mi.create_tween()
	tw.tween_interval(SCORCH_LIFE)
	tw.tween_property(m, "albedo_color:a", 0.0, 5.0)
	tw.tween_callback(mi.queue_free)


## 3D sound at a position, delayed by the travel time of sound (capped), loud and low.
static func _sound3d(parent: Node, pos: Vector3, kind: String, db: float, unit: float, delay: float = 0.0, flat: bool = false) -> void:
	var tree := parent.get_tree()
	var play := func():
		if not is_instance_valid(parent) or not parent.is_inside_tree():
			return
		var ap := AudioStreamPlayer3D.new()
		ap.stream = WeaponSfx.stream(kind)
		ap.volume_db = db
		ap.unit_size = unit
		ap.max_distance = 500.0
		if flat:   # far blast: no roll-off, the level is set by the caller (so it is still heard from far away)
			ap.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED
			ap.max_distance = 0.0
		ap.bus = "SFX" if AudioServer.get_bus_index("SFX") != -1 else "Master"
		parent.add_child(ap)
		ap.global_position = pos
		ap.finished.connect(ap.queue_free)
		ap.play()
	if delay <= 0.02:
		play.call()
	else:
		tree.create_timer(delay).timeout.connect(play)


static func _space(root: Node) -> PhysicsDirectSpaceState3D:
	var p := root.get_tree().get_first_node_in_group("player") as Node3D
	if p != null:
		return p.get_world_3d().direct_space_state
	var r3 := root as Node3D
	return r3.get_world_3d().direct_space_state if r3 != null else null


# ───────────────────────────── launch (back-blast) ─────────────────────────────

## Fire jet and smoke cloud BEHIND the tube + a puff in front. dir = direction the rocket flies.
## Draws the launch AND explosion effects once, for real, in a tiny hidden viewport far below the map (same world, nobody sees it),
## so the GPU builds every shader / pipeline / light variant now and the first real RPG shot does not hitch. Returns the viewport.
const WARM_POS := Vector3(0.0, -500.0, 0.0)


static func warm(root: Node) -> SubViewport:
	if root == null or not root.is_inside_tree():
		return null
	var vp := SubViewport.new()
	vp.size = Vector2i(128, 128)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	var cam := Camera3D.new()
	vp.add_child(cam)
	cam.global_position = WARM_POS
	cam.current = true
	var p := WARM_POS + Vector3(0.0, 0.0, -3.0)
	launch(vp, p, Vector3.FORWARD)
	_visuals(vp, p + Vector3(0.0, 0.0, -1.0), Vector3(0.0, 0.0, 1.0))
	_scorch_mark(vp, p + Vector3(0.0, -1.0, 0.0), Vector3.UP, 1.0)
	root.get_tree().create_timer(1.0).timeout.connect(func():
		if is_instance_valid(vp):
			vp.queue_free())
	return vp


static func launch(root: Node, muzzle: Vector3, dir: Vector3) -> void:
	if root == null or not root.is_inside_tree():
		return
	var back := -dir.normalized()
	var fire := _ramp([[0.0, Color(1.0, 0.95, 0.7, 1.0)], [0.3, Color(1.0, 0.55, 0.12, 0.9)], [1.0, Color(0.5, 0.1, 0.02, 0.0)]])
	var smoke := _ramp([[0.0, Color(0.75, 0.72, 0.68, 0.7)], [0.4, Color(0.5, 0.5, 0.5, 0.45)], [1.0, Color(0.4, 0.4, 0.4, 0.0)]])
	_emit(root, muzzle + back * 0.25, {"count": 26, "life": 0.38, "dir": back, "spread": 16.0, "vmin": 10.0, "vmax": 26.0,
			"size": 1.0, "scale": Vector2(1.0, 0.25), "ramp": fire, "add": true})
	_emit(root, muzzle + back * 0.6, {"count": 24, "life": 2.8, "dir": back, "spread": 60.0, "vmin": 2.0, "vmax": 10.0, "damp": 1.8,
			"grav": 0.6, "size": 1.8, "scale": Vector2(0.5, 2.8), "ramp": smoke, "radius": 0.25})
	_emit(root, muzzle + dir * 0.6, {"count": 12, "life": 1.8, "dir": dir, "spread": 35.0, "vmin": 3.0, "vmax": 9.0, "damp": 2.0,
			"size": 1.1, "scale": Vector2(0.5, 2.0), "ramp": smoke})
	_flash_sprite(root, muzzle + back * 0.3, 2.6, 0.14, Color(1.0, 0.8, 0.5, 0.9))
	_light(root, muzzle, 5.0, 16.0, 0.2)
	_sound3d(root, muzzle, "rpg_shot", 3.0, 25.0)


# ───────────────────────────── explosion ─────────────────────────────

## pos / normal: the impact point and the surface normal. world_damage: only the shooter's device damages blocks (sent to everyone).
static func explode(root: Node, pos: Vector3, normal: Vector3, world_damage: bool, shooter: int = 0, shock: bool = true) -> void:
	if root == null or not root.is_inside_tree():
		return
	push_warning("BREADCRUMB explosion: start")   # a freeze after this line = the explosion build
	var n := normal.normalized() if normal.length() > 0.1 else Vector3.UP
	_visuals(root, pos, n, shock)   # shock = false: a CAR explosion (no shock wave, no ground dust ring)
	_sound(root, pos)
	_local_player(root, pos)
	_world(root, pos, world_damage)
	# frame +1: citizens (raycasts) ; frame +2: cars (a car that explodes here starts its own blast on a NEW frame, not inside this one)
	root.get_tree().process_frame.connect(_late_citizens.bind(root, pos, shooter), CONNECT_ONE_SHOT)


static func _late_citizens(root: Node, pos: Vector3, shooter: int) -> void:
	if not is_instance_valid(root) or not root.is_inside_tree():
		return
	NpcWorld.report_danger(pos, 160.0, false)   # RivalStreet S5: citizens flee from the blast
	_citizens(root, pos, shooter)
	root.get_tree().process_frame.connect(_late_vehicles.bind(root, pos, shooter), CONNECT_ONE_SHOT)


static func _late_vehicles(root: Node, pos: Vector3, shooter: int) -> void:
	if is_instance_valid(root) and root.is_inside_tree():
		_vehicles(root, pos, shooter)


## Cars (traffic cars + the players' cars): thrown away a little, tumble by the side that was hit, driver dies at once.
## Traffic cars: host / offline only (a puppet follows the snapshots). shooter = peer that fired (gets the NPC driver's reward).
static func _vehicles(root: Node, pos: Vector3, shooter: int) -> void:
	var tree := root.get_tree()
	for n in tree.get_nodes_in_group("traffic_cars"):
		if is_instance_valid(n) and n.has_method("blast_hit"):
			n.call("blast_hit", pos, shooter)
	for n in tree.get_nodes_in_group("cars"):
		if is_instance_valid(n) and n.has_method("blast_hit"):
			n.call("blast_hit", pos, shooter)
	for n in tree.get_nodes_in_group("police_cars"):   # police cars (+ the Tiger): health, they explode at 0
		if is_instance_valid(n) and n.has_method("blast_hit"):
			n.call("blast_hit", pos, shooter)
	for n in tree.get_nodes_in_group("motorcycles"):   # دراجتي: صاروخ / مسيرة / انفجار
		if is_instance_valid(n) and n.has_method("blast_hit"):
			n.call("blast_hit", pos, shooter)
	for g in ["helicopters", "heli_puppets"]:   # one rocket destroys a helicopter completely
		for n in tree.get_nodes_in_group(g):
			if is_instance_valid(n) and n.has_method("blast_hit"):
				n.call("blast_hit", pos, shooter)


## Citizens (NpcActor, local to every device): blast damage like the player gets, weaker behind walls.
static func _citizens(root: Node, pos: Vector3, shooter: int = 0) -> void:
	var space := _space(root)
	var victims: Array = root.get_tree().get_nodes_in_group("npc")
	victims.append_array(root.get_tree().get_nodes_in_group("police"))   # police on foot (PoliceCop.blast_hit): the RPG hurts them too
	for node in victims:
		var a := node as Node3D
		if a == null or not a.has_method("blast_hit"):
			continue
		var c := a.global_position + Vector3.UP * 1.0
		var d := c.distance_to(pos)
		if d > DAMAGE_RADIUS:
			continue
		var eff := d
		if space != null and d > 1.5:
			var q := PhysicsRayQueryParameters3D.create(pos + Vector3.UP * 0.4, c)
			q.collision_mask = 1
			if not space.intersect_ray(q).is_empty():
				eff = d * 1.8
		var dir := c - pos
		dir.y = maxf(dir.y, 0.0) + maxf(0.45 * dir.length(), 0.35)
		dir = dir.normalized()
		a.set("credit_peer", shooter)   # whoever fired gets NPC_KILL_REWARD if this kills it
		if eff <= KILL_RADIUS:
			a.call("blast_hit", 999.0, dir, lerpf(4.5, 3.0, clampf(eff / KILL_RADIUS, 0.0, 1.0)))
		elif eff <= DAMAGE_RADIUS:
			var t := (eff - KILL_RADIUS) / (DAMAGE_RADIUS - KILL_RADIUS)
			a.call("blast_hit", lerpf(60.0, 8.0, t), dir, lerpf(4.0, 1.0, t))


static func _visuals(root: Node, pos: Vector3, n: Vector3, shock: bool = true) -> void:
	_refresh_quality()
	var now := Time.get_ticks_msec()
	var chained := (now - _last_fx_ms) < int(MERGE_TIME * 1000.0)
	_recent_fx = _recent_fx + 1 if chained else 0
	var near_last := chained and pos.distance_to(_last_fx_pos) < MERGE_DIST
	_last_fx_ms = now
	_last_fx_pos = pos
	if near_last or _recent_fx >= 2:
		# second/third car of a chain reaction: a small fireball only (the first blast already filled the screen with smoke)
		var fire2 := _ramp([[0.0, Color(1.0, 0.9, 0.6, 1.0)], [0.5, Color(0.9, 0.35, 0.08, 0.6)], [1.0, Color(0.1, 0.04, 0.02, 0.0)]])
		_flash_sprite(root, pos + n * 0.9, 20.0, 0.3, Color(1.0, 0.7, 0.3, 1.0))
		_emit(root, pos + n * 0.6, {"count": 18, "life": 1.2, "dir": n, "spread": 100.0, "vmin": 3.0, "vmax": 10.0, "damp": 2.4, "grav": 3.5,
				"size": 3.6, "scale": Vector2(0.5, 1.8), "ramp": fire2, "add": true, "radius": 1.0})
		_scorch_mark(root, pos, n, 6.0)
		return
	var c := pos + n * 0.6
	# fiery flash: range 90 m lit EVERY mesh around (per-object light limit on the Mobile renderer) -> 28 m is enough and far cheaper
	_light(root, pos + n * 1.5, 18.0, 28.0, 0.6)
	_flash_sprite(root, c + n * 0.3, 40.0, 0.18, Color(1.0, 1.0, 0.9, 1.0))
	_flash_sprite(root, c + n * 0.8, 28.0, 0.45, Color(1.0, 0.55, 0.12, 1.0))
	if _fx_level >= 1:
		_flash_sprite(root, c + n * 1.2, 18.0, 0.8, Color(1.0, 0.32, 0.06, 1.0))
	if shock:
		_shockwave(root, pos, n)
	var fire := _ramp([[0.0, Color(1.0, 0.96, 0.7, 1.0)], [0.18, Color(1.0, 0.68, 0.2, 0.95)], [0.5, Color(0.85, 0.28, 0.06, 0.65)],
			[1.0, Color(0.1, 0.04, 0.02, 0.0)]])
	var core := _ramp([[0.0, Color(1.0, 1.0, 0.85, 1.0)], [0.4, Color(1.0, 0.8, 0.35, 0.8)], [1.0, Color(1.0, 0.4, 0.1, 0.0)]])
	var spark := _ramp([[0.0, Color(1.0, 0.95, 0.6, 1.0)], [0.5, Color(1.0, 0.55, 0.1, 0.9)], [1.0, Color(1.0, 0.3, 0.05, 0.0)]])
	# smoke is lit orange by the fire at first, then turns dark soot, then grey and thins out
	var smoke := _ramp([[0.0, Color(0.42, 0.25, 0.12, 0.85)], [0.12, Color(0.18, 0.16, 0.15, 0.85)], [0.5, Color(0.26, 0.25, 0.25, 0.6)],
			[1.0, Color(0.42, 0.42, 0.43, 0.0)]])
	var dust := _ramp([[0.0, Color(0.55, 0.47, 0.36, 0.6)], [0.5, Color(0.6, 0.55, 0.48, 0.3)], [1.0, Color(0.62, 0.58, 0.52, 0.0)]])
	var debris := _ramp([[0.0, Color(0.16, 0.12, 0.09, 1.0)], [0.8, Color(0.16, 0.12, 0.09, 0.9)], [1.0, Color(0.16, 0.12, 0.09, 0.0)]])
	# fast fire jets thrown out by the first instant of the blast
	_emit(root, c, {"count": 40, "life": 0.5, "dir": n, "spread": 110.0, "vmin": 6.0, "vmax": 16.0, "damp": 3.5,
			"size": 6.0, "scale": Vector2(0.8, 1.6), "ramp": core, "add": true, "radius": 0.4})
	# hot white core flash, then the rolling fireball that rises and cools
	_emit(root, c, {"count": 14, "life": 0.55, "dir": n, "spread": 90.0, "vmin": 2.0, "vmax": 8.0, "damp": 3.0,
			"size": 3.0, "scale": Vector2(0.6, 1.5), "ramp": core, "add": true, "radius": 0.5})
	_emit(root, c, {"count": 34, "life": 1.4, "dir": n, "spread": 100.0, "vmin": 3.0, "vmax": 11.0, "damp": 2.4, "grav": 3.5,
			"size": 3.8, "scale": Vector2(0.5, 1.9), "ramp": fire, "add": true, "radius": 1.0, "burst": 0.85})
	# sparks and embers (some stay in the air a long time)
	_emit(root, c, {"count": 60, "life": 1.8, "dir": n, "spread": 75.0, "vmin": 14.0, "vmax": 34.0, "grav": -16.0, "size": 0.14,
			"scale": Vector2(1.0, 0.3), "ramp": spark, "add": true, "sparks": true})
	# rocks / debris
	_emit(root, c, {"count": 22, "life": 2.4, "dir": n, "spread": 65.0, "vmin": 9.0, "vmax": 24.0, "grav": -20.0, "size": 0.3,
			"scale": Vector2(1.0, 0.8), "ramp": debris, "sparks": true})
	# billowing dark smoke that expands slowly and hangs around
	_emit(root, c + n * 0.5, {"count": 28, "life": 12.0, "dir": n, "spread": 60.0, "vmin": 2.5, "vmax": 9.0, "damp": 1.5, "grav": 1.2,
			"size": 4.5, "scale": Vector2(0.6, 2.6), "ramp": smoke, "radius": 1.5, "burst": 0.6})
	# rising column (mushroom stem) that drifts up and spreads
	_emit(root, c + n * 0.8, {"count": 18, "life": 14.0, "dir": n, "spread": 12.0, "vmin": 6.0, "vmax": 13.0, "damp": 1.1, "grav": 1.8,
			"size": 4.0, "scale": Vector2(0.6, 3.0), "ramp": smoke, "burst": 0.3, "radius": 0.7})
	# dust ring rolling out along the ground
	if shock:
		_emit(root, pos + n * 0.4, {"count": 26, "life": 5.0, "dir": n, "spread": 88.0, "vmin": 6.0, "vmax": 15.0, "damp": 2.4,
				"size": 3.4, "scale": Vector2(0.6, 2.6), "ramp": dust, "radius": 0.8})
	# flames that keep burning on the ground a while, with thin smoke over them
	_emit(root, pos + n * 0.3, {"count": 16, "life": 3.6, "dir": n, "spread": 28.0, "vmin": 0.6, "vmax": 2.4, "grav": 1.2,
			"size": 1.5, "scale": Vector2(1.0, 0.3), "ramp": fire, "add": true, "burst": 0.15, "radius": 2.0})
	_scorch_mark(root, pos, n, 7.5)


static func _sound(root: Node, pos: Vector3) -> void:
	var cam := root.get_viewport().get_camera_3d()
	var d := cam.global_position.distance_to(pos) if cam != null else 0.0
	# القريب: انفجار كامل. المتوسط: أعلى الأصوات تضعف + صدى. البعيد: دمدمة مكتومة + صدى طويل (الهواء يمتص الأصوات العالية).
	var kind := "boom"
	var db := 9.0
	if d >= 130.0:
		kind = "boom_f"
		db = 5.0
	elif d >= 45.0:
		kind = "boom_m"
		db = 7.0
	if d >= 130.0:
		# far: constant level that only fades slowly with distance (still clearly audible at 1 km), arrives late like real sound
		db = lerpf(9.0, -1.0, clampf((d - 130.0) / 900.0, 0.0, 1.0))
		_sound3d(root, pos, "boom_f", db, 55.0, minf(d / 343.0, 3.0), true)
		return
	_sound3d(root, pos, kind, db, 55.0, minf(d / 343.0, 2.0))


## Camera shake + damage + knock-back for the local player of THIS device.
static func _local_player(root: Node, pos: Vector3) -> void:
	var p := root.get_tree().get_first_node_in_group("player") as Node3D
	if p == null or bool(p.get("is_puppet")):
		return
	var c := p.global_position + Vector3.UP * 1.0
	var d := c.distance_to(pos)
	var sh := clampf(1.0 - d / SHOCK_RADIUS, 0.0, 1.0)
	if sh > 0.0:
		if p.has_method("add_trauma"):
			p.call("add_trauma", 0.12 + 0.75 * sh * sh, c - pos)   # pushed away from the blast
		else:
			p.set("_camera_shake_strength", maxf(float(p.get("_camera_shake_strength")), 0.03 + 0.22 * sh * sh))
	if p.has_method("is_dead") and bool(p.call("is_dead")):
		return
	if d > DAMAGE_RADIUS:
		return
	# a wall between the player and the blast makes it weaker (the distance counts as longer)
	var eff := d
	var space := p.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(pos + Vector3.UP * 0.4, c)
	q.collision_mask = 1
	var ex: Array[RID] = []
	if p is CollisionObject3D:
		ex.append((p as CollisionObject3D).get_rid())
	q.exclude = ex
	if d > 1.5 and not space.intersect_ray(q).is_empty():
		eff = d * 1.8
	var dir := c - pos
	dir.y = maxf(dir.y, 0.0) + maxf(0.45 * dir.length(), 0.35)   # always thrown a bit upwards
	dir = dir.normalized()
	if eff <= KILL_RADIUS:
		var push := lerpf(4.5, 3.0, clampf(eff / KILL_RADIUS, 0.0, 1.0))
		if p.has_method("blast_hit"):
			p.call("blast_hit", 999.0, dir, push)
	elif eff <= DAMAGE_RADIUS:
		var t := (eff - KILL_RADIUS) / (DAMAGE_RADIUS - KILL_RADIUS)
		if p.has_method("blast_hit"):
			p.call("blast_hit", lerpf(60.0, 8.0, t), dir, lerpf(4.0, 1.0, t))


## Blocks / crates / dead bodies around the blast (one shape query). Damage only from the shooter's device.
static func _world(root: Node, pos: Vector3, apply_damage: bool) -> void:
	var space := _space(root)
	if space == null:
		return
	var shape := SphereShape3D.new()
	shape.radius = WORLD_RADIUS
	var qp := PhysicsShapeQueryParameters3D.new()
	qp.shape = shape
	qp.transform = Transform3D(Basis.IDENTITY, pos)
	qp.collision_mask = 1 | (1 << 7)
	var res := space.intersect_shape(qp, 48)
	var seen := {}
	var lan := root.get_node_or_null("MainMenu/LanNet")
	for r in res:
		var col = r["collider"]
		if col == null or seen.has(col) or not (col is Node3D):
			continue
		seen[col] = true
		if (col as Node).is_in_group("player") or (col as Node).is_in_group("remote_player") or (col as Node).is_in_group("police_cars"):
			continue   # (police cars take blasts through blast_hit, see _vehicles)
		# a car's chassis: Car.blast_hit() decides. (No "is CarVehicle" here on purpose: naming the class made a script dependency cycle
		# Car chain -> CharacterPlayer -> WeaponBase -> ExplosionFx -> CarVehicle -> Car chain, so Car.gd failed to compile. Cars join the "cars" group in CarSetup.)
		var col_par: Node = (col as Node).get_parent()
		if col_par != null and col_par.is_in_group("cars"):
			continue
		var cp: Vector3 = (col as Node3D).global_position
		var d := pos.distance_to(cp)
		for prop in ["block_size", "crate_size"]:
			var ext = col.get(prop)
			if ext is Vector3:
				d = maxf(0.0, d - minf((ext as Vector3).length() * 0.35, 3.0))
		var k := clampf(1.0 - d / WORLD_RADIUS, 0.0, 1.0)
		if k <= 0.0:
			continue
		if col is RigidBody3D or col is PhysicalBone3D:
			var dir := (cp - pos)
			dir.y = maxf(dir.y, 0.0) + 0.6
			col.apply_central_impulse(dir.normalized() * 36.0 * k * maxf(float(col.get("mass")), 0.5))
		if apply_damage and col.has_method("take_damage"):
			var dmg := WORLD_DAMAGE * k * k
			col.call("take_damage", dmg)
			if lan != null and lan.has_method("send_world_damage"):
				lan.call("send_world_damage", col, dmg)
