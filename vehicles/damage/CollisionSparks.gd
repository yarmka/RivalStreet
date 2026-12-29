extends RefCounted
class_name CollisionSparks
## Realistic sparks where a car hits something / a bullet hits a car body: thin glowing streaks (stretched along
## their motion, soft round falloff, no square quads) plus a very short faint light flash.
## CollisionSparks.burst(parent, world_pos, surface_normal, strength 0..1, bullet)

static var _mat: StandardMaterial3D
static var _tex: GradientTexture2D
static var _last_ms: int = -10000
static var _pool: Array = []     # recycled emitters (each with its light): no node creation / freeing per hit
const POOL_MAX := 8


static func _make_tex() -> GradientTexture2D:
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1, 1))
	g.set_color(1, Color(1, 1, 1, 0))
	var t := GradientTexture2D.new()
	t.gradient = g
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.5, 0.5)
	t.fill_to = Vector2(0.5, 0.0)
	t.width = 32
	t.height = 32
	return t


## `count` > 0 (bullets only): how many sparks (a car body / metal throws a few more, concrete only one or two).
static func burst(parent: Node, pos: Vector3, normal: Vector3, strength: float, bullet: bool = false, count: int = 0, incoming: Vector3 = Vector3.ZERO) -> void:
	if parent == null or not parent.is_inside_tree():
		return
	var now := Time.get_ticks_msec()
	if now - _last_ms < (14 if bullet else 80):
		return
	_last_ms = now
	var s := clampf(strength, 0.2, 1.0)
	if bullet:
		_bullet_sparks(parent, pos, normal, s, count if count > 0 else 16, incoming)
		return
	if _mat == null:
		_tex = _make_tex()
		_mat = StandardMaterial3D.new()
		_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		_mat.vertex_color_use_as_albedo = true
		_mat.albedo_texture = _tex
		_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		_mat.billboard_keep_scale = true
		_mat.disable_receive_shadows = true
		_mat.albedo_color = Color(1.8, 1.8, 1.8)   # over-bright: reads in daylight
	var n := normal.normalized() if normal.length() > 0.1 else Vector3.UP
	var p: CPUParticles3D = null
	for c in _pool:
		if is_instance_valid(c) and not c.emitting and c.get_parent() == parent:
			p = c
			break
	var fresh := p == null
	if fresh:
		p = _make_emitter()
		parent.add_child(p)
		if _pool.size() < POOL_MAX:
			_pool.append(p)
		else:
			parent.get_tree().create_timer(1.3).timeout.connect(p.queue_free)
	var hits: int = count if count > 0 else (16 if bullet else int(lerpf(20.0, 44.0, s)))
	p.amount = hits
	p.lifetime = 0.42 if bullet else 0.6
	p.lifetime_randomness = 0.7   # some die at once, a few fly far
	p.initial_velocity_min = 1.5 if bullet else 2.0 + 2.0 * s
	p.initial_velocity_max = 5.0 + 7.0 * s
	p.spread = 75.0 if bullet else 65.0
	# a bullet's sparks leave along the ricochet, not straight out
	var out := n
	if incoming.length() > 0.1:
		var refl := incoming.normalized().bounce(n)
		out = (n + refl).normalized() if (n + refl).length() > 0.1 else n
	p.direction = out
	(p.mesh as QuadMesh).size = Vector2(0.009, 0.11 if bullet else 0.16)
	var e := p.get_node("Embers") as CPUParticles3D   # hot crumbs: scatter wide, slower, fall and cool
	e.amount = maxi(3, hits / 2)
	e.direction = n
	e.initial_velocity_max = 2.0 + 2.0 * s
	var f := p.get_node("Flash") as MeshInstance3D   # white-hot point of contact
	f.scale = Vector3.ONE * (0.08 + 0.1 * s) * randf_range(0.8, 1.2)
	f.visible = true
	var ftw := f.create_tween()
	ftw.tween_property(f, "scale", Vector3.ONE * 0.01, 0.07)
	ftw.tween_callback(f.hide)
	p.global_position = pos
	p.restart()
	p.emitting = true
	e.restart()
	e.emitting = true
	var l := p.get_node("Glow") as OmniLight3D     # faint warm glow, fades out fast
	l.light_energy = (0.7 if bullet else 1.4) * s
	l.omni_range = 1.6 if bullet else 3.0
	var tw := l.create_tween()
	tw.tween_property(l, "light_energy", 0.0, 0.12 if bullet else 0.25)


static func _make_emitter() -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.one_shot = true
	p.emitting = false
	p.explosiveness = 1.0
	p.randomness = 0.6
	p.gravity = Vector3(0.0, -9.8, 0.0)
	p.damping_min = 1.0
	p.damping_max = 3.0
	p.particle_flag_align_y = true            # streak follows the direction of travel
	p.scale_amount_min = 0.5
	p.scale_amount_max = 1.0
	var ramp := Gradient.new()
	ramp.set_color(0, Color(1.0, 0.92, 0.65, 1.0))
	ramp.add_point(0.4, Color(1.0, 0.55, 0.15, 0.8))
	ramp.set_color(ramp.get_point_count() - 1, Color(0.7, 0.15, 0.0, 0.0))
	p.color_ramp = ramp
	var curve := Curve.new()                  # shrinks while it cools down
	curve.add_point(Vector2(0.0, 1.0))
	curve.add_point(Vector2(1.0, 0.2))
	p.scale_amount_curve = curve
	var q := QuadMesh.new()                   # thin streak, not a square
	q.material = _mat
	p.mesh = q
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var e := CPUParticles3D.new()
	e.name = "Embers"
	e.one_shot = true
	e.emitting = false
	e.explosiveness = 0.9
	e.lifetime = 0.9
	e.lifetime_randomness = 0.6
	e.spread = 90.0
	e.initial_velocity_min = 0.4
	e.gravity = Vector3(0.0, -9.8, 0.0)
	e.scale_amount_min = 0.4
	e.scale_amount_max = 1.0
	e.color_ramp = ramp
	var eq := QuadMesh.new()
	eq.size = Vector2.ONE * 0.016
	eq.material = _mat
	e.mesh = eq
	e.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.add_child(e)
	var f := MeshInstance3D.new()
	f.name = "Flash"
	var fm := _mat.duplicate() as StandardMaterial3D
	fm.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	fm.vertex_color_use_as_albedo = false
	fm.albedo_color = Color(1.0, 0.85, 0.55)
	var fq := QuadMesh.new()
	fq.material = fm
	f.mesh = fq
	f.visible = false
	f.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.add_child(f)
	var l := OmniLight3D.new()
	l.name = "Glow"
	l.light_color = Color(1.0, 0.65, 0.3)
	l.light_energy = 0.0
	l.shadow_enabled = false
	p.add_child(l)
	return p


# ───────────── bullet on metal: every spark is simulated (a hot streak that flies, falls, bounces and cools) ─────────────

static var _bpool: Array = []


static func _bullet_sparks(parent: Node, pos: Vector3, normal: Vector3, s: float, count: int, incoming: Vector3) -> void:
	var b: BulletSparks = null
	for i in range(_bpool.size() - 1, -1, -1):
		var c = _bpool[i]
		if not is_instance_valid(c):
			_bpool.remove_at(i)
		elif not c.visible and c.get_parent() == parent:
			b = c
			break
	if b == null:
		b = BulletSparks.new()
		parent.add_child(b)
		if _bpool.size() < 10:
			_bpool.append(b)
		else:
			b.free_after = true
	b.start(pos, normal.normalized() if normal.length() > 0.1 else Vector3.UP, s, count, incoming)


class BulletSparks extends MeshInstance3D:
	static var mat: StandardMaterial3D
	static var glow_mat: StandardMaterial3D
	var p: PackedVector3Array
	var v: PackedVector3Array
	var life: PackedFloat32Array
	var width: PackedFloat32Array
	var t := 0.0
	var n := Vector3.UP
	var s := 1.0
	var light: OmniLight3D
	var free_after := false

	static func _material(tex: GradientTexture2D) -> StandardMaterial3D:
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		m.vertex_color_use_as_albedo = true
		m.albedo_texture = tex
		m.albedo_color = Color(2.0, 2.0, 2.0)
		return m

	func _init() -> void:
		top_level = true
		cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mesh = ImmediateMesh.new()
		light = OmniLight3D.new()
		light.light_color = Color(1.0, 0.48, 0.1)   # orange
		light.shadow_enabled = false
		add_child(light)
		if mat == null:
			var g := Gradient.new()
			g.offsets = PackedFloat32Array([0.0, 0.5, 1.0])
			g.colors = PackedColorArray([Color(1, 1, 1, 0), Color(1, 1, 1, 1), Color(1, 1, 1, 0)])
			var line := GradientTexture2D.new()
			line.gradient = g
			line.width = 16
			line.height = 4
			mat = _material(line)
			glow_mat = _material(CollisionSparks._make_tex())

	func start(pos: Vector3, normal: Vector3, strength: float, count: int, incoming: Vector3) -> void:
		global_transform = Transform3D(Basis(), pos)
		reset_physics_interpolation()
		n = normal
		s = strength
		t = 0.0
		p.resize(count)
		v.resize(count)
		life.resize(count)
		width.resize(count)
		var out := n
		if incoming.length() > 0.1:
			var r := n + incoming.normalized().bounce(n)
			if r.length() > 0.1:
				out = r.normalized()
		for i in count:
			var rnd := Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1)).normalized()
			var d := (out + rnd * randf_range(0.25, 1.1)).normalized()
			if d.dot(n) < 0.05:
				d = d.bounce(n)
			p[i] = Vector3.ZERO
			v[i] = d * lerpf(1.5, 5.0 + 7.0 * s, randf() * randf())   # most are slow, a few shoot far
			life[i] = lerpf(0.08, 0.6, randf() * randf())
			width[i] = randf_range(0.0025, 0.006)
		visible = true
		set_process(true)
		_draw_sparks()

	func _process(delta: float) -> void:
		t += delta
		if t > 0.62:
			(mesh as ImmediateMesh).clear_surfaces()
			visible = false
			set_process(false)
			if free_after:
				queue_free()
			return
		for i in p.size():
			v[i] = v[i] * maxf(1.0 - 2.0 * delta, 0.0) + Vector3(0.0, -9.8 * delta, 0.0)
			p[i] += v[i] * delta
			if p[i].dot(n) < 0.0 and v[i].dot(n) < 0.0:   # skips off the plate it came from
				v[i] = v[i].bounce(n) * 0.45
		_draw_sparks()

	func _quad(im: ImmediateMesh, a: Vector3, b: Vector3, side: Vector3, head: Color, tail: Color) -> void:
		var pts := [a + side, a - side, b - side, a + side, b - side, b + side]
		var uvs := [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 0), Vector2(1, 1), Vector2(0, 1)]
		for k in 6:
			im.surface_set_color(head if k in [0, 1, 3] else tail)
			im.surface_set_uv(uvs[k])
			im.surface_add_vertex(pts[k])

	func _draw_sparks() -> void:
		var im := mesh as ImmediateMesh
		im.clear_surfaces()
		var cam := get_viewport().get_camera_3d()
		var eye := (cam.global_position if cam != null else global_position + Vector3.UP) - global_position
		var fade := clampf(1.0 - t / 0.22, 0.0, 1.0)
		light.light_energy = 3.5 * s * fade * randf_range(0.75, 1.15)
		light.omni_range = 2.0 + 2.0 * s
		light.position = n * 0.12
		var open := false
		for i in p.size():
			if t >= life[i]:
				continue
			if not open:
				im.surface_begin(Mesh.PRIMITIVE_TRIANGLES, mat)
				open = true
			var k := t / life[i]
			var col := Color(1.0, 0.95, 0.75).lerp(Color(1.0, 0.5, 0.08), minf(k * 2.0, 1.0))
			if k > 0.5:
				col = col.lerp(Color(0.7, 0.1, 0.0), (k - 0.5) * 2.0)
			col.a = 1.0 - k * k
			var tail := p[i] - v[i] * minf(0.028, t)
			var side := v[i].cross(eye - p[i]).normalized() * width[i]
			_quad(im, p[i], tail, side, col, Color(col.r, col.g * 0.6, col.b * 0.4, 0.0))
		if open:
			im.surface_end()
		if fade > 0.0 and cam != null:   # hot orange glow at the point of contact
			var right := cam.global_basis.x * (0.05 + 0.08 * s) * fade
			var up := cam.global_basis.y * (0.05 + 0.08 * s) * fade
			var c := Color(1.0, 0.6, 0.2, fade)
			im.surface_begin(Mesh.PRIMITIVE_TRIANGLES, glow_mat)
			_quad(im, n * 0.02 + up, n * 0.02 - up, right, c, c)
			im.surface_end()
