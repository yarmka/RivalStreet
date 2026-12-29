extends RefCounted

const ExtraSfx = preload("res://audio/ExtraSfx.gd")
## Bullet visuals (all procedural, work in the Mobile renderer):
##  tracer()       a fast thin white line from the muzzle to the impact point
##  muzzle_flash() a very short flash + light at the muzzle
##  impact()       what the bullet does depends on the surface it hit (see surface_kind): wood = splinters, metal = a few sparks,
##                 stone / concrete = small sparks + dust, asphalt / sand / dirt = dust, water = splash, car = sparks.
##                 A different bullet mark for each. On a car the mark sits on the visible body and is parented to the mesh,
##                 so it travels with the car (and with a part that breaks off).
##  blood()        a small red puff where a player is hit
## Use through:  const BulletFx = preload("res://weapons/BulletFx.gd")

const GameSfx = preload("res://audio/GameSfx.gd")
const SurfaceLookup = preload("res://world/SurfaceLookup.gd")
const CarMeshRay = preload("res://weapons/CarMeshRay.gd")
const FireFx = preload("res://weapons/FireFx.gd")
const MuzzleFlash = preload("res://weapons/MuzzleFlash.gd")

const MAX_MARKS := 60
const MARK_LIFE := 25.0

static var _marks: Array = []
static var _tex_puff: ImageTexture
static var _tracer_mat: StandardMaterial3D


# ───────────────────────────── textures ─────────────────────────────

static func _radial(size: int, inner: float, outer: float) -> ImageTexture:
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var c := (float(size) - 1.0) * 0.5
	for y in size:
		for x in size:
			var r := Vector2(float(x) - c, float(y) - c).length() / c
			var a := 1.0 - smoothstep(inner, outer, r)
			img.set_pixel(x, y, Color(1, 1, 1, a))
	return SafeTex.from_image(img)


static func _puff_texture() -> ImageTexture:
	if _tex_puff == null:
		_tex_puff = _radial(48, 0.0, 1.0)
	return _tex_puff


# ───────────────────────────── tracer ─────────────────────────────

## Bullet speed of every gun (m/s): the tracer flies at this speed and the hit lands when the bullet arrives. Was 420 (now 0.5x).
const BULLET_SPEED := 157.5   # m/s (was 210: -25 %)


static var _tracer_mesh: ArrayMesh
static var _tracer_tex: ImageTexture


## The bullet's glow: a thin line (two crossed strips, so it reads from every side) whose two ends fade out smoothly. Length 1 along Z, centred.
static func tracer_mesh() -> ArrayMesh:
	if _tracer_mesh != null:
		return _tracer_mesh
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in 2:
		var a := Vector3(0.5, 0.0, 0.0) if k == 0 else Vector3(0.0, 0.5, 0.0)
		var v0 := -a + Vector3(0.0, 0.0, -0.5)
		var v1 := a + Vector3(0.0, 0.0, -0.5)
		var v2 := a + Vector3(0.0, 0.0, 0.5)
		var v3 := -a + Vector3(0.0, 0.0, 0.5)
		for t in [[v0, Vector2(0.0, 0.0)], [v1, Vector2(0.0, 0.0)], [v2, Vector2(1.0, 0.0)], [v0, Vector2(0.0, 0.0)], [v2, Vector2(1.0, 0.0)], [v3, Vector2(1.0, 0.0)]]:
			st.set_uv(t[1])
			st.add_vertex(t[0])
	_tracer_mesh = st.commit()
	return _tracer_mesh


## Brightness along the line: 0 at both ends, full in the middle.
static func tracer_texture() -> ImageTexture:
	if _tracer_tex != null:
		return _tracer_tex
	var w := 64
	var img := Image.create(w, 2, false, Image.FORMAT_RGBA8)
	for x in w:
		var u := float(x) / float(w - 1)
		var a := smoothstep(0.0, 0.04, u) * pow(1.0 - u, 0.8)   # bright head (u = 0), long fading tail
		for y in 2:
			img.set_pixel(x, y, Color(1.0, 1.0, 0.92, a))
	_tracer_tex = SafeTex.from_image(img)
	return _tracer_tex


class Tracer extends MeshInstance3D:
	static var pool: Array = []   # recycled Tracer nodes (no create / free per shot)
	var a: Vector3
	var dir: Vector3
	var total := 1.0
	var speed := 420.0
	var seg := 0.22
	var head := 0.0
	var thick := 0.012
	var up := Vector3.UP

	func _ready() -> void:
		top_level = true
		cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	## Called after add_child on every use (new or recycled).
	func start() -> void:
		head = 0.0
		visible = true
		set_process(true)
		up = Vector3.UP if absf(dir.y) < 0.98 else Vector3.RIGHT
		_place()

	func _process(delta: float) -> void:
		head += speed * delta
		if head - seg >= total:
			set_process(false)
			visible = false
			_park.call_deferred()
			return
		_place()

	func _park() -> void:
		if get_parent() != null:
			get_parent().remove_child(self)
		if pool.size() < 24:
			pool.append(self)
		else:
			queue_free()

	func _place() -> void:
		var s0 := clampf(head - seg, 0.0, total)
		var s1 := clampf(head, 0.0, total)
		var len := maxf(s1 - s0, 0.05)
		var mid := a + dir * (s0 + s1) * 0.5
		var b := Basis.looking_at(dir, up) * Basis.from_scale(Vector3(thick, thick, len))
		global_transform = Transform3D(b, mid)


## A fast white line from `from` to `to`. cam_pos is only used to keep the line visible at long range.
static func tracer(parent: Node, from: Vector3, to: Vector3, cam_pos: Vector3 = Vector3.ZERO) -> void:
	if parent == null or not parent.is_inside_tree():
		return
	var v := to - from
	var dist := v.length()
	if dist < 0.5:
		return
	if _tracer_mat == null:
		_tracer_mat = StandardMaterial3D.new()
		_tracer_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_tracer_mat.albedo_color = Color(1.0, 1.0, 0.95, 1.0)
		_tracer_mat.albedo_texture = tracer_texture()
		_tracer_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_tracer_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var t: Tracer = null
	while not Tracer.pool.is_empty() and t == null:
		var c = Tracer.pool.pop_back()
		if is_instance_valid(c) and c.get_parent() == null:
			t = c
	if t == null:
		t = Tracer.new()
	var thick := 0.012 + (from.distance_to(cam_pos) + dist * 0.5) * 0.0006
	t.mesh = tracer_mesh()
	t.thick = thick
	t.material_override = _tracer_mat
	t.a = from
	t.dir = v / dist
	t.total = dist
	t.speed = BULLET_SPEED
	t.seg = 2.5
	parent.add_child(t)
	t.start()


# ───────────────────────────── muzzle flash ─────────────────────────────

static var _tex_glow: ImageTexture
static var _tex_smoke_mat: StandardMaterial3D


## Soft round glow (no spikes).
static func _glow_texture() -> ImageTexture:
	if _tex_glow != null:
		return _tex_glow
	var size := 48
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var u := (float(x) + 0.5) / float(size) * 2.0 - 1.0
			var v := (float(y) + 0.5) / float(size) * 2.0 - 1.0
			var r := sqrt(u * u + v * v)
			var a := clampf(exp(-r * r * 5.0) * (1.0 - r), 0.0, 1.0)
			img.set_pixel(x, y, Color(1.0, 1.0, 1.0, a))
	_tex_glow = SafeTex.from_image(img)
	return _tex_glow


## Persistent muzzle flash (hidden; WeaponArmIK moves it to the muzzle each frame while visible). See MuzzleFlash.gd.
static func make_muzzle_flash() -> Node3D:
	var n := MuzzleFlash.new()
	n.build(_glow_texture())
	n.top_level = true
	n.visible = false
	return n


static var _spark_mat: StandardMaterial3D
static var _spark_mesh: QuadMesh
static var _spark_ramp: Gradient


## Burning powder grains thrown out of the barrel: a few thin hot streaks. Seen mostly in the dark.
static func muzzle_sparks(parent: Node, pos: Vector3, dir: Vector3, kind: String) -> void:
	if parent == null or not parent.is_inside_tree() or FireFx.night < 0.25:
		return
	if randf() > (1.0 if kind == "shotgun" else 0.45):
		return
	if _spark_mat == null:
		_spark_mat = StandardMaterial3D.new()
		_spark_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_spark_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_spark_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		_spark_mat.cull_mode = BaseMaterial3D.CULL_DISABLED   # not billboarded: align_y lays the streak along its flight
		_spark_mat.vertex_color_use_as_albedo = true
		_spark_mat.albedo_texture = _glow_texture()
		_spark_mesh = QuadMesh.new()
		_spark_mesh.size = Vector2(0.012, 0.07)
		_spark_mesh.material = _spark_mat
		_spark_ramp = Gradient.new()
		_spark_ramp.set_color(0, Color(1.0, 0.85, 0.45, 1.0))
		_spark_ramp.set_color(1, Color(1.0, 0.25, 0.02, 0.0))
	var kind_key := "msparks_big" if kind == "shotgun" else "msparks"   # amount is fixed per pool (changing it reallocates)
	var p := _fx_take(kind_key, parent) as CPUParticles3D
	var fresh := p == null
	if fresh:
		p = CPUParticles3D.new()
		p.one_shot = true
		p.emitting = false
		p.amount = 14 if kind == "shotgun" else 6
		p.lifetime = 0.22
		p.lifetime_randomness = 0.6
		p.explosiveness = 1.0
		p.local_coords = false
		p.initial_velocity_min = 4.0
		p.initial_velocity_max = 13.0
		p.gravity = Vector3(0.0, -5.0, 0.0)
		p.damping_min = 8.0
		p.damping_max = 18.0
		p.particle_flag_align_y = true
		p.color_ramp = _spark_ramp
		p.mesh = _spark_mesh
		p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		parent.add_child(p)
	p.direction = dir
	p.spread = 24.0 if kind == "shotgun" else 14.0
	p.global_position = pos
	p.restart()
	p.emitting = true
	_fx_use(kind_key, p, 0.4, fresh)


# ───────────────────────────── pooling (no node create / free per shot) ─────────────────────────────

const FX_POOL_MAX := 12                 # per kind
static var _fx_pools: Dictionary = {}   # kind -> Array of reusable nodes


## A finished node of this kind under `parent`, or null.
static func _fx_take(kind: String, parent: Node) -> Node3D:
	var pool: Array = _fx_pools.get_or_add(kind, [])
	var now := Time.get_ticks_msec()
	for i in range(pool.size() - 1, -1, -1):
		var c = pool[i]
		if not is_instance_valid(c) or c.is_queued_for_deletion():
			pool.remove_at(i)
		elif c.get_parent() == parent and now >= int(c.get_meta("free_at", 0)):
			return c
	return null


## Marks the node busy for `life` seconds. A new node joins the pool; when the pool is full it frees itself as before.
static func _fx_use(kind: String, n: Node3D, life: float, fresh: bool) -> void:
	n.set_meta("free_at", Time.get_ticks_msec() + int(life * 1000.0))
	if not fresh:
		return
	var pool: Array = _fx_pools.get_or_add(kind, [])
	if pool.size() < FX_POOL_MAX:
		pool.append(n)
	else:
		n.get_tree().create_timer(life).timeout.connect(n.queue_free)


static var _smoke_quad: QuadMesh


## A thin wisp of grey gunsmoke drifting forward from the muzzle after a shot.
static func muzzle_smoke(parent: Node, pos: Vector3, dir: Vector3) -> void:
	if parent == null or not parent.is_inside_tree():
		return
	if _tex_smoke_mat == null:
		_tex_smoke_mat = StandardMaterial3D.new()
		_tex_smoke_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_tex_smoke_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_tex_smoke_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		_tex_smoke_mat.vertex_color_use_as_albedo = true
		_tex_smoke_mat.albedo_texture = _glow_texture()
	var p := _fx_take("smoke", parent) as CPUParticles3D
	var fresh := p == null
	if fresh:
		p = CPUParticles3D.new()
	p.one_shot = true
	p.amount = 3
	p.lifetime = 0.8
	p.explosiveness = 1.0
	p.direction = dir
	p.spread = 14.0
	p.initial_velocity_min = 0.5
	p.initial_velocity_max = 1.4
	p.gravity = Vector3(0.0, 0.35, 0.0)
	p.damping_min = 1.2
	p.damping_max = 2.0
	p.scale_amount_min = 0.7
	p.scale_amount_max = 1.2
	if _smoke_quad == null:   # شبكة وحدة لكل الدخان (كانت تنبني جديدة مع كل طلقة)
		_smoke_quad = QuadMesh.new()
		_smoke_quad.size = Vector2.ONE * 0.16
		_smoke_quad.material = preload("res://weapons/FireFx.gd").smoke_material(0.0)
	p.mesh = _smoke_quad
	p.color = Color(0.82, 0.82, 0.8, 0.30)
	if fresh:
		parent.add_child(p)
	p.global_position = pos
	p.restart()
	_fx_use("smoke", p, 1.4, fresh)


static var _shell_mesh: CylinderMesh
static var _shell_mat: StandardMaterial3D


## Ejected brass: a tiny cylinder on a ballistic arc (tween, no physics body = FPS-safe), spins, fades out and frees itself.
static func eject_shell(parent: Node, pos: Vector3, right: Vector3, up: Vector3) -> void:
	if parent == null or not parent.is_inside_tree():
		return
	if _shell_mesh == null:
		_shell_mesh = CylinderMesh.new()
		_shell_mesh.top_radius = 0.0045
		_shell_mesh.bottom_radius = 0.0045
		_shell_mesh.height = 0.019
		_shell_mesh.radial_segments = 6
		_shell_mat = StandardMaterial3D.new()
		_shell_mat.albedo_color = Color(0.85, 0.66, 0.25)
		_shell_mat.metallic = 0.9
		_shell_mat.roughness = 0.35
		_shell_mesh.material = _shell_mat
	var m := _fx_take("shell", parent) as MeshInstance3D
	var fresh := m == null
	if fresh:
		m = MeshInstance3D.new()
		m.mesh = _shell_mesh
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		parent.add_child(m)
	m.visible = true
	m.global_position = pos
	m.rotation = Vector3.ZERO
	var v := right.normalized() * randf_range(1.6, 2.4) + up.normalized() * randf_range(1.2, 1.9) + Vector3(randf_range(-0.2, 0.2), 0.0, randf_range(-0.2, 0.2))
	var spin := Vector3(randf_range(-18.0, 18.0), randf_range(-18.0, 18.0), randf_range(-18.0, 18.0))
	var tw := m.create_tween()
	var step := func(t: float) -> void:
		if is_instance_valid(m):
			m.global_position = pos + v * t + Vector3(0.0, -4.9 * t * t, 0.0)
			m.rotation = spin * t
	tw.tween_method(step, 0.0, 0.5, 0.5)
	tw.tween_callback(_shell_tink.bind(m))   # about when it reaches the ground: the little "tink"
	tw.tween_method(step, 0.5, 0.8, 0.3)
	tw.tween_callback(m.hide)
	_fx_use("shell", m, 0.9, fresh)


static var _tink_last: int = 0


## The casing's own sound, from where it is. At most one every 60 ms and only near the camera (a burst of shots is not a pile of voices).
static func _shell_tink(m: Node3D) -> void:
	if m == null or not is_instance_valid(m) or not m.is_inside_tree():
		return
	var now: int = Time.get_ticks_msec()
	if now - _tink_last < 60:
		return
	var cam := m.get_viewport().get_camera_3d()
	if cam == null or cam.global_position.distance_to(m.global_position) > 25.0:
		return
	_tink_last = now
	var p := AudioStreamPlayer3D.new()
	p.stream = ExtraSfx.tink()
	p.unit_size = 2.5
	p.max_distance = 25.0
	p.volume_db = randf_range(-20.0, -15.0)
	p.pitch_scale = randf_range(0.85, 1.2)
	p.bus = &"SFX" if AudioServer.get_bus_index("SFX") != -1 else &"Master"
	m.get_parent().add_child(p)
	p.global_position = m.global_position
	p.finished.connect(p.queue_free)
	p.play()


static func _new_flash() -> Node3D:
	var n := MuzzleFlash.new()
	n.build(_glow_texture())
	return n


## A short flash for guns without their own flash node (police, turret, helicopter). The node is recycled, not rebuilt each shot.
static func muzzle_flash(parent: Node, pos: Vector3, dir: Vector3 = Vector3.FORWARD) -> void:
	if parent == null or not parent.is_inside_tree():
		return
	var n: Node3D = null
	while not _flash_pool.is_empty() and n == null:
		var c = _flash_pool.pop_back()
		if is_instance_valid(c):
			n = c
	if n == null:
		n = _new_flash()
	parent.add_child(n)
	var d := dir.normalized() if dir.length_squared() > 0.0001 else Vector3.FORWARD
	var up := Vector3.UP if absf(d.y) < 0.98 else Vector3.RIGHT
	n.global_transform = Transform3D(Basis.looking_at(d, up) * Basis(Vector3(0.0, 0.0, 1.0), randf() * TAU), pos)
	n.call("fire", "mg", 0.05)
	parent.get_tree().create_timer(0.05).timeout.connect(func() -> void:
		if is_instance_valid(n):
			if n.get_parent() != null:
				n.get_parent().remove_child(n)
			if _flash_pool.size() < 6:
				_flash_pool.append(n)
			else:
				n.queue_free())


# ───────────────────────────── smoke / blood / marks ─────────────────────────────

## ── Shared resources: one material / mesh / curve per kind instead of new ones for every hit (less CPU, no GPU uploads) ──
static var _puff_mat: StandardMaterial3D
static var _puff_curve: Curve
static var _puff_quads: Dictionary = {}     # size -> QuadMesh
static var _puff_ramps: Dictionary = {}     # color -> Gradient
static var _unit_box: BoxMesh
static var _flash_pool: Array = []          # recycled muzzle-flash nodes (no create / free per shot)


static func unit_box() -> BoxMesh:
	if _unit_box == null:
		_unit_box = BoxMesh.new()
		_unit_box.size = Vector3.ONE
	return _unit_box


static func _puff(parent: Node, pos: Vector3, normal: Vector3, color: Color, count: int, life: float, grav_y: float, speed: float, size: float) -> void:
	if _puff_mat == null:
		_puff_mat = StandardMaterial3D.new()
		_puff_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_puff_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_puff_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		_puff_mat.billboard_keep_scale = true
		_puff_mat.vertex_color_use_as_albedo = true
		_puff_mat.albedo_texture = _puff_texture()
		_puff_curve = Curve.new()
		_puff_curve.add_point(Vector2(0.0, 0.45))
		_puff_curve.add_point(Vector2(1.0, 1.5))
	var p := _fx_take("puff", parent) as CPUParticles3D
	var fresh := p == null
	if fresh:
		p = CPUParticles3D.new()
	p.one_shot = true
	p.emitting = false
	p.amount = count
	p.lifetime = life
	p.explosiveness = 1.0
	p.direction = normal
	p.spread = 45.0
	p.initial_velocity_min = speed * 0.4
	p.initial_velocity_max = speed
	p.gravity = Vector3(0.0, grav_y, 0.0)
	p.damping_min = 1.5
	p.damping_max = 3.0
	p.scale_amount_curve = _puff_curve
	var ramp: Gradient = _puff_ramps.get(color)
	if ramp == null:
		ramp = Gradient.new()
		ramp.set_color(0, color)
		ramp.set_color(1, Color(color.r, color.g, color.b, 0.0))
		_puff_ramps[color] = ramp
	p.color_ramp = ramp
	var qk: float = snappedf(size, 0.001)
	var quad: QuadMesh = _puff_quads.get(qk)
	if quad == null:
		quad = QuadMesh.new()
		quad.size = Vector2.ONE * size
		quad.material = _puff_mat
		_puff_quads[qk] = quad
	p.mesh = quad
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if fresh:
		parent.add_child(p)
	p.global_position = pos
	p.restart()
	_fx_use("puff", p, life + 0.3, fresh)


## True when the collider is part of a car (the player's car: group "cars" on the parent; traffic cars: group "traffic_cars" on the body itself).
static func is_car(collider: Object) -> bool:
	var n := collider as Node
	while n != null:
		if n.is_in_group("cars") or n.is_in_group("traffic_cars"):
			return true
		n = n.get_parent()
	return false


## Round change (FPS map): all bullet marks disappear at once.
static func clear_marks() -> void:
	for m in _marks:
		if is_instance_valid(m):
			m.queue_free()
	_marks.clear()




# ───────────────────────────── surfaces: what a bullet does where it lands ─────────────────────────────

## Name hints for bodies that carry no "surface" tag (they would all count as concrete): looked for in the body's own name / its parent's.
const HINT_WOOD := ["wood", "crate", "plank", "pallet", "fence", "table", "bench", "chair"]
const HINT_METAL := ["metal", "steel", "iron", "pipe", "lamp", "container", "dumpster", "barrel"]


static func _name_hint(n: Node) -> String:
	var txt := String(n.name).to_lower()
	var par := n.get_parent()
	if par != null:
		txt += " " + String(par.name).to_lower()
	for h in HINT_WOOD:
		if txt.contains(h):
			return "wood"
	for h in HINT_METAL:
		if txt.contains(h):
			return "metal"
	return ""


## "car" for any car body, otherwise the material of the ground / wall: wood, metal, concrete, tile, asphalt, sand, wet_sand, water, grass, gravel, mud.
static func surface_kind(collider: Object, pos: Vector3) -> String:
	if is_car(collider):
		return "car"
	var s: String = SurfaceLookup.resolve(collider, pos)
	if s == "concrete" and collider is Node and not (collider as Node).has_meta("surface"):
		var hint := _name_hint(collider as Node)
		if hint != "":
			return hint
	return s


## A body that moves (crate, helicopter, ...) carries its bullet marks with it; the static world keeps them in the scene.
static func _moving_parent(collider: Object) -> Node:
	if collider is RigidBody3D or collider is AnimatableBody3D:
		return collider as Node
	return null


## Moves a physics hit of a CAR onto the visible body: hit["position"] / hit["normal"] become the point and the normal of the real mesh
## (paint, glass, tyre) and hit["mesh"] the MeshInstance3D that was hit. Returns false when the bullet line misses the model
## (then the physics hit stays as it is). `dir` = the way the bullet flies.
static func refine_hit(hit: Dictionary, dir: Vector3) -> bool:
	var col = hit.get("collider")
	if col == null or not is_car(col):
		return false
	var r: Dictionary = CarMeshRay.refine(col, hit["position"], dir)
	if r.is_empty():
		return false
	hit["position"] = r["position"]
	hit["normal"] = r["normal"]
	hit["mesh"] = r["mesh"]
	return true


## Builds every texture / material once (called while loading, so the first shot never hitches).
static var _warm_i: int = 0


## One texture / material per call (the loader calls it once a frame, so nothing freezes). Returns true while something is left.
static func warm_step() -> bool:
	var keys: Array = MARKS.keys()
	if _warm_i < keys.size():
		_mark_quad(String(keys[_warm_i]))
	elif _warm_i == keys.size():
		_chip_mesh("wood")
		_chip_mesh("stone")
		_chip_mesh("dirt")
	_warm_i += 1
	return _warm_i <= keys.size()


## The hit itself. `collider` = what the bullet hit (the shooter knows it; for the other players it is null and is found again with a small
## ray at the impact point, so everybody sees the same material). `dir` = the bullet's direction (a car is searched along it).
## `mesh` = the car mesh that was hit when refine_hit() already found it.
static func impact(parent: Node, pos: Vector3, normal: Vector3, collider: Object = null, dir: Vector3 = Vector3.ZERO, mesh: Node = null) -> void:
	if parent == null or not parent.is_inside_tree():
		return
	var n := normal.normalized() if normal.length() > 0.1 else Vector3.UP
	if collider == null:
		var p3 := parent as Node3D
		if p3 != null:
			var q := PhysicsRayQueryParameters3D.create(pos + n * 0.5, pos - n * 0.5, 1)
			var r: Dictionary = p3.get_world_3d().direct_space_state.intersect_ray(q)
			if not r.is_empty():
				collider = r.get("collider") as Object
	var kind := surface_kind(collider, pos)
	var holder: Node = parent
	if kind == "car":
		if mesh == null or not is_instance_valid(mesh):
			var rr: Dictionary = CarMeshRay.refine(collider, pos, dir if dir.length() > 0.1 else -n)
			if not rr.is_empty():
				pos = rr["position"]
				n = rr["normal"]
				mesh = rr["mesh"]
		if mesh != null and is_instance_valid(mesh):
			holder = mesh   # the mark lives ON the body: it drives away with the car
		GameSfx.play_at(parent, "impact_car", pos)
	else:
		var mp := _moving_parent(collider)
		if mp != null:
			holder = mp
	var at := pos + n * 0.01
	match kind:
		"car":
			_mark(holder, pos, n, "car")
			CollisionSparks.burst(parent, at, n, 0.7, true, 24, dir)
		"metal":
			_mark(holder, pos, n, "metal")
			CollisionSparks.burst(parent, at, n, 0.9, true, 32, dir)
		"wood":
			_mark(holder, pos, n, "wood")
			_chips(parent, at, n, "wood", 9)   # only splinters: no smoke, no dust
		"tile":
			_mark(holder, pos, n, "stone")
			_stone_sparks(parent, at, n, 6, dir)
			_puff(parent, pos + n * 0.03, n, Color(0.86, 0.86, 0.84, 0.45), 4, 0.6, 0.25, 1.2, 0.17)
			_chips(parent, at, n, "stone", 4)
		"asphalt":
			_mark(holder, pos, n, "asphalt")   # smoke only: no sparks
			_puff(parent, pos + n * 0.03, n, Color(0.36, 0.36, 0.36, 0.45), 5, 0.65, 0.25, 1.3, 0.18)
		"sand":
			_mark(holder, pos, n, "sand")
			_puff(parent, pos + n * 0.03, n, Color(0.86, 0.75, 0.53, 0.6), 7, 0.8, 0.1, 1.6, 0.2)
		"wet_sand":
			_mark(holder, pos, n, "sand")
			_puff(parent, pos + n * 0.03, n, Color(0.55, 0.46, 0.33, 0.55), 4, 0.6, -0.5, 1.2, 0.15)
		"grass":
			_mark(holder, pos, n, "dirt")
			_puff(parent, pos + n * 0.03, n, Color(0.38, 0.31, 0.17, 0.5), 5, 0.7, 0.0, 1.4, 0.17)
			_chips(parent, at, n, "dirt", 5)
		"mud":
			_mark(holder, pos, n, "dirt")
			_puff(parent, pos + n * 0.03, n, Color(0.27, 0.19, 0.11, 0.55), 4, 0.6, -0.4, 1.2, 0.16)
			_chips(parent, at, n, "dirt", 5)
		"gravel":
			_mark(holder, pos, n, "asphalt")
			_stone_sparks(parent, at, n, 5, dir)
			_puff(parent, pos + n * 0.03, n, Color(0.55, 0.5, 0.44, 0.5), 5, 0.65, 0.2, 1.4, 0.18)
			_chips(parent, at, n, "stone", 4)
		"water":
			_puff(parent, pos + n * 0.02, Vector3.UP, Color(0.88, 0.95, 1.0, 0.85), 10, 0.6, -9.0, 3.4, 0.05)   # droplets
			_puff(parent, pos + n * 0.03, Vector3.UP, Color(0.9, 0.96, 1.0, 0.35), 3, 0.7, 0.2, 0.8, 0.22)      # a little mist
		_:   # concrete and anything unknown: small sparks + dust
			_mark(holder, pos, n, "stone")
			_stone_sparks(parent, at, n, 8, dir)
			_puff(parent, pos + n * 0.03, n, Color(0.82, 0.81, 0.77, 0.5), 5, 0.7, 0.25, 1.4, 0.2)
			_chips(parent, at, n, "stone", 4)


## Stone / concrete: sparks + the little glow only on 30% of the hits (the dust / smoke always comes). Metal and cars always spark; wood never.
const STONE_SPARK_CHANCE: float = 0.3


static func _stone_sparks(parent: Node, at: Vector3, n: Vector3, count: int, dir: Vector3) -> void:
	if randf() < STONE_SPARK_CHANCE:
		CollisionSparks.burst(parent, at, n, 0.35, true, count, dir)


static func blood(parent: Node, pos: Vector3, dir: Vector3) -> void:
	if parent == null or not parent.is_inside_tree():
		return
	var fly := dir.normalized() if dir.length() > 0.1 else Vector3.DOWN
	# fine red mist at the wound
	_puff(parent, pos, -fly, Color(0.42, 0.0, 0.01, 0.75), 7, 0.35, -1.0, 1.4, 0.13)
	# drops: a few back toward the shooter, more out of the exit side
	_drops(parent, pos, -fly, 10, 2.4, 55.0)
	_drops(parent, pos + fly * 0.12, fly, 22, 5.0, 24.0)
	_car_stain(parent, pos, fly, 1.8)    # the exit spray reaches a car behind the victim
	_car_stain(parent, pos, -fly, 2.2)   # the car that ran the victim over / a car on the shooter's side
	_car_stain(parent, pos, Vector3.DOWN, 1.6)   # standing / lying on a car
	_blood_splat(parent, pos + Vector3(fly.x, 0.0, fly.z) * randf_range(0.2, 0.9))


static var _drop_quad: QuadMesh


static func _drops(parent: Node, pos: Vector3, dir: Vector3, count: int, speed: float, spread: float) -> void:
	if _drop_quad == null:
		var m := StandardMaterial3D.new()
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		m.billboard_keep_scale = true
		m.vertex_color_use_as_albedo = true
		m.albedo_texture = _puff_texture()
		m.roughness = 0.25   # wet
		m.emission_enabled = true
		m.emission = Color(0.06, 0.0, 0.0)   # still red at night
		_drop_quad = QuadMesh.new()
		_drop_quad.size = Vector2(0.022, 0.065)
		_drop_quad.material = m
	var p := _fx_take("blood", parent) as CPUParticles3D
	var fresh := p == null
	if fresh:
		p = CPUParticles3D.new()
	p.one_shot = true
	p.emitting = false
	p.amount = count
	p.lifetime = 0.55
	p.explosiveness = 0.95
	p.randomness = 0.8
	p.direction = dir
	p.spread = spread
	p.initial_velocity_min = speed * 0.25
	p.initial_velocity_max = speed
	p.gravity = Vector3(0.0, -9.8, 0.0)
	p.particle_flag_align_y = true
	p.scale_amount_min = 0.35
	p.scale_amount_max = 1.3
	p.color = Color(0.36, 0.0, 0.008, 1.0)
	p.mesh = _drop_quad
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if fresh:
		parent.add_child(p)
	p.global_position = pos
	p.restart()
	_fx_use("blood", p, 0.8, fresh)


static var _splat_quads: Array = []
static var _splat_texs: Array = []
static var _splats: Array = []
static var _splat_ms: int = 0
const MAX_SPLATS := 30


static func _splat_texture(sd: int) -> ImageTexture:
	var rng := RandomNumberGenerator.new()
	rng.seed = sd
	var blobs: Array = [[Vector2.ZERO, 0.34]]
	for k in 26:
		var a := rng.randf() * TAU
		var d := rng.randf_range(0.2, 0.9)
		blobs.append([Vector2.from_angle(a) * d, rng.randf_range(0.025, 0.17) * (1.0 - d * 0.6)])
	var img := Image.create(48, 48, false, Image.FORMAT_RGBA8)
	for y in 48:
		for x in 48:
			var u := Vector2(x, y) / 23.5 - Vector2.ONE
			var a := 0.0
			for b in blobs:
				a = maxf(a, 1.0 - smoothstep(float(b[1]) * 0.75, float(b[1]) * 1.15, u.distance_to(b[0])))
			img.set_pixel(x, y, Color(1, 1, 1, a))
	return SafeTex.from_image(img)


static func _splat_res() -> Array:
	if _splat_texs.is_empty():
		for k in 3:
			_splat_texs.append(_splat_texture(41 + k))
	return _splat_texs


## First thing on the line, skipping people (their own bodies are not a surface).
static func _blood_ray(p3: Node3D, from: Vector3, to: Vector3) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, to, 1)
	var skip: Array[RID] = []
	for k in 4:
		q.exclude = skip
		var r: Dictionary = p3.get_world_3d().direct_space_state.intersect_ray(q)
		if r.is_empty() or is_car(r["collider"]) or not (r["collider"] is CharacterBody3D or r["collider"] is RigidBody3D):
			return r
		skip.append(r["rid"])
	return {}


static var _car_stain_ms: Dictionary = {}   # direction -> last time
const MAX_CAR_STAINS := 6   # per car (the Mobile renderer draws at most 8 decals on one mesh)


## A sticker of blood on the car's VISIBLE paint / glass (not on its collision box). It is a child of the hit mesh, so it drives with the car.
static func _car_stain(parent: Node, pos: Vector3, dir: Vector3, reach: float) -> void:
	var p3 := parent as Node3D
	if p3 == null or p3.get_world_3d() == null:
		return
	var key := dir.snapped(Vector3.ONE * 0.5)
	var now := Time.get_ticks_msec()
	if now - int(_car_stain_ms.get(key, -1000)) < 120:
		return
	var hit := _blood_ray(p3, pos, pos + dir * reach)
	if hit.is_empty() or not is_car(hit["collider"]):
		return
	# the box only says "which car, roughly where": the real surface is found on the meshes. No mesh there = no stain.
	var r: Dictionary = CarMeshRay.refine(hit["collider"], hit["position"], dir)
	if r.is_empty():
		return
	_car_stain_ms[key] = now
	var car := CarMeshRay.car_root(hit["collider"])
	var old: Array = car.get_meta("blood_stains", [])
	old = old.filter(func(x) -> bool: return is_instance_valid(x))
	while old.size() >= MAX_CAR_STAINS:
		old.pop_front().queue_free()
	var d := Decal.new()
	var size := randf_range(0.28, 0.55)
	d.size = Vector3(size, 0.22, size)
	d.texture_albedo = _splat_res().pick_random()
	d.modulate = Color(0.28, 0.004, 0.01, 0.95)
	d.upper_fade = 0.05
	d.lower_fade = 0.05
	d.add_to_group("round_fx")
	(r["mesh"] as Node).add_child(d)
	var n: Vector3 = r["normal"]
	var side := n.cross(Vector3.FORWARD if absf(n.z) < 0.9 else Vector3.RIGHT).normalized()
	d.global_transform = Transform3D(Basis(side, n, side.cross(n)).rotated(n, randf() * TAU), r["position"])   # -Y projects into the body
	old.append(d)
	car.set_meta("blood_stains", old)
	var tw := d.create_tween()
	tw.tween_interval(40.0)
	tw.tween_property(d, "modulate:a", 0.0, 5.0)
	tw.tween_callback(d.queue_free)


## The city has one flat collision slab, but the DRAWN streets lie a little higher (2 cm; 20 cm on the east streets): without this
## the splash is hidden under the asphalt.
static func _visible_ground(collider: Object, at: Vector3) -> Vector3:
	if collider == null or String(collider.get_meta("surface", "")) != "city_grid":
		return at
	if SurfaceLookup.resolve(collider, at) != "asphalt" and TrafficLanes.road_lift(Vector2(at.x, at.z)) <= 0.0:
		return at
	var road := NpcPathData.ground_y - NpcPathData.SIDEWALK_Y + 0.02 + TrafficLanes.road_lift(Vector2(at.x, at.z))
	if NpcPathData._NC.active:
		road = NpcPathData.ground_at(at.x, at.z)
	return Vector3(at.x, maxf(at.y, road), at.z)


## A splash on the ground under the spray; only where the whole splash lies on flat solid ground (never in the air).
static func _blood_splat(parent: Node, pos: Vector3) -> void:
	var p3 := parent as Node3D
	var now := Time.get_ticks_msec()
	if p3 == null or p3.get_world_3d() == null or now - _splat_ms < 90:
		return
	var r := _blood_ray(p3, pos, pos + Vector3.DOWN * 3.0)
	if r.is_empty() or is_car(r["collider"]) or not (r["collider"] is StaticBody3D or r["collider"] is CSGShape3D or r["collider"] is GridMap):
		return
	var at: Vector3 = r["position"]
	if (r["normal"] as Vector3).y < 0.8:
		return
	var size := randf_range(0.3, 0.65)
	for off in [Vector3.RIGHT, Vector3.LEFT, Vector3.FORWARD, Vector3.BACK]:   # no overhang past a kerb / step / box edge
		var edge: Vector3 = at + off * size * 0.45
		var n0: Vector3 = r["normal"]
		edge.y -= (n0.x * off.x + n0.z * off.z) / n0.y * size * 0.45   # follows a slope
		var under := _blood_ray(p3, edge + Vector3.UP * 0.12, edge + Vector3.DOWN * 0.07)
		if under.is_empty() or is_car(under["collider"]):
			return
	_splat_ms = now
	if _splat_quads.is_empty():
		for k in 3:
			var m := StandardMaterial3D.new()
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.albedo_color = Color(0.24, 0.004, 0.008, 0.92)
			m.albedo_texture = _splat_res()[k]
			m.roughness = 0.18
			var quad := QuadMesh.new()
			quad.size = Vector2.ONE
			quad.orientation = PlaneMesh.FACE_Y
			quad.material = m
			_splat_quads.append(quad)
	var mi := MeshInstance3D.new()
	mi.mesh = _splat_quads.pick_random()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.add_to_group("round_fx")
	parent.add_child(mi)
	var n: Vector3 = r["normal"]
	var side := n.cross(Vector3.FORWARD if absf(n.z) < 0.9 else Vector3.RIGHT).normalized()
	var b := Basis(side, n, side.cross(n)).rotated(n, randf() * TAU)
	mi.global_transform = Transform3D(b.scaled_local(Vector3(size, 1.0, size)), _visible_ground(r["collider"], at) + n * randf_range(0.008, 0.016))
	var tw := mi.create_tween()
	tw.tween_interval(20.0)
	tw.tween_property(mi, "scale", Vector3(0.01, 1.0, 0.01), 5.0)   # dries away (instance transparency does not work on Mobile)
	tw.tween_callback(mi.queue_free)
	_splats.append(mi)
	while _splats.size() > MAX_SPLATS:
		var old = _splats.pop_front()
		if is_instance_valid(old):
			old.queue_free()


# ───────────────────────────── chips (splinters / stone bits / clods) ─────────────────────────────

static var _chip_meshes: Dictionary = {}     # kind -> BoxMesh (its material is shared)
static var _chip_ramps: Dictionary = {}      # kind -> Gradient (each chip picks its own colour from it)


static func _chip_mesh(kind: String) -> BoxMesh:
	var bm: BoxMesh = _chip_meshes.get(kind)
	if bm != null:
		return bm
	bm = BoxMesh.new()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.95
	mat.metallic_specular = 0.1
	var g := Gradient.new()
	match kind:
		"wood":   # a thin splinter, long in its flight direction, pale fresh wood to dark bark
			bm.size = Vector3(0.007, 0.055, 0.014)
			g.set_color(0, Color(0.83, 0.66, 0.42))
			g.set_color(1, Color(0.45, 0.29, 0.15))
		"dirt":   # clods / grass bits
			bm.size = Vector3(0.022, 0.022, 0.022)
			g.set_color(0, Color(0.36, 0.28, 0.16))
			g.set_color(1, Color(0.30, 0.38, 0.16))
		_:        # stone bits
			bm.size = Vector3(0.017, 0.014, 0.017)
			g.set_color(0, Color(0.80, 0.79, 0.76))
			g.set_color(1, Color(0.48, 0.47, 0.45))
	bm.material = mat
	_chip_ramps[kind] = g
	_chip_meshes[kind] = bm
	return bm


static var _chip_last: int = 0


static func _chips(parent: Node, pos: Vector3, normal: Vector3, kind: String, count: int) -> void:
	var now: int = Time.get_ticks_msec()
	if now - _chip_last < 18:   # a burst of pellets is not a hundred particle nodes
		return
	_chip_last = now
	var p := _fx_take("chips", parent) as CPUParticles3D
	var fresh := p == null
	if fresh:
		p = CPUParticles3D.new()
	p.one_shot = true
	p.emitting = false
	p.amount = count
	p.lifetime = 0.7 if kind == "wood" else 0.55
	p.explosiveness = 1.0
	p.randomness = 0.7
	p.direction = normal
	p.spread = 62.0 if kind == "wood" else 55.0
	p.initial_velocity_min = 1.2
	p.initial_velocity_max = 4.2 if kind == "wood" else 3.2
	p.gravity = Vector3(0.0, -9.8, 0.0)
	p.damping_min = 0.4
	p.damping_max = 1.4
	p.scale_amount_min = 0.55
	p.scale_amount_max = 1.5
	p.particle_flag_align_y = kind == "wood"   # a splinter flies lengthwise
	p.mesh = _chip_mesh(kind)
	p.color_initial_ramp = _chip_ramps[kind]
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if fresh:
		parent.add_child(p)
	p.global_position = pos
	p.restart()
	_fx_use("chips", p, p.lifetime + 0.3, fresh)


# ───────────────────────────── bullet marks (one look per material) ─────────────────────────────

## size = quad size (m); core = the hole (radius 0..1 of the quad, colour); rim = the damaged area around it (radius, colour, strength);
## wob = how ragged the outline is; rays = cracks / splinters / flakes running out of the hole; ray_len = their length.
const MARKS := {
	"car": {"size": 0.075, "core_r": 0.20, "core": Color(0.03, 0.03, 0.035), "rim_r": 0.52, "rim": Color(0.80, 0.82, 0.86), "rim_a": 0.55, "wob": 0.28, "rays": 5, "ray_len": 0.95, "seed": 3},
	"metal": {"size": 0.065, "core_r": 0.21, "core": Color(0.04, 0.04, 0.045), "rim_r": 0.50, "rim": Color(0.60, 0.62, 0.66), "rim_a": 0.55, "wob": 0.30, "rays": 4, "ray_len": 0.9, "seed": 7},
	"wood": {"size": 0.13, "core_r": 0.17, "core": Color(0.06, 0.035, 0.02), "rim_r": 0.66, "rim": Color(0.82, 0.64, 0.40), "rim_a": 0.92, "wob": 0.55, "rays": 9, "ray_len": 1.0, "seed": 11},
	"stone": {"size": 0.17, "core_r": 0.15, "core": Color(0.09, 0.09, 0.09), "rim_r": 0.72, "rim": Color(0.88, 0.87, 0.84), "rim_a": 0.85, "wob": 0.60, "rays": 6, "ray_len": 1.0, "seed": 17},
	"asphalt": {"size": 0.12, "core_r": 0.20, "core": Color(0.04, 0.04, 0.04), "rim_r": 0.58, "rim": Color(0.48, 0.48, 0.48), "rim_a": 0.50, "wob": 0.50, "rays": 4, "ray_len": 0.8, "seed": 23},
	"dirt": {"size": 0.15, "core_r": 0.30, "core": Color(0.10, 0.075, 0.045), "rim_r": 0.70, "rim": Color(0.28, 0.21, 0.13), "rim_a": 0.55, "wob": 0.60, "rays": 0, "ray_len": 0.0, "seed": 29},
	"sand": {"size": 0.15, "core_r": 0.28, "core": Color(0.50, 0.41, 0.27), "rim_r": 0.70, "rim": Color(0.66, 0.56, 0.38), "rim_a": 0.40, "wob": 0.55, "rays": 0, "ray_len": 0.0, "seed": 31},
}
const MARK_TEX_SIZE := 32

static var _mark_quads: Dictionary = {}     # kind -> QuadMesh (the texture and the lit material are shared by all marks of a kind)


static func _hash2(x: float, y: float) -> float:
	var v := sin(x * 12.9898 + y * 78.233) * 43758.5453
	return v - floorf(v)


static func _mark_texture(cfg: Dictionary) -> ImageTexture:
	var size := MARK_TEX_SIZE
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var c := (float(size) - 1.0) * 0.5
	var sd: float = float(cfg["seed"])
	var core_r: float = cfg["core_r"]
	var rim_r: float = cfg["rim_r"]
	var wob: float = cfg["wob"]
	var rim_c: Color = cfg["rim"]
	var core_c: Color = cfg["core"]
	var rim_a: float = cfg["rim_a"]
	var rays: int = int(cfg["rays"])
	var ray_len: float = cfg["ray_len"]
	var ray_ang: Array[float] = []
	for k in rays:
		ray_ang.append((float(k) + _hash2(sd, float(k))) / float(rays) * TAU)
	for y in size:
		for x in size:
			var u := (float(x) - c) / c
			var v := (float(y) - c) / c
			var r := sqrt(u * u + v * v)
			var th := atan2(v, u)
			# ragged outline: the same angle always gives the same radius
			var w := 1.0 + wob * (0.50 * sin(3.0 * th + sd) + 0.30 * sin(5.0 * th + sd * 1.7) + 0.20 * sin(9.0 * th + sd * 2.9))
			var r_core := core_r * (1.0 + 0.35 * (w - 1.0))
			var r_rim := rim_r * w
			var grain := 0.65 + 0.35 * _hash2(float(x) + sd, float(y))
			var col := rim_c
			var a := 0.0
			if r < r_rim:
				a = rim_a * pow(1.0 - smoothstep(r_core, r_rim, r), 0.8) * grain
			# cracks / splinters / flakes
			for ang in ray_ang:
				var dth := absf(fposmod(th - ang + PI, TAU) - PI)
				var width := 0.07 / maxf(r * 3.0, 0.4)
				var ra := (1.0 - smoothstep(width * 0.4, width, dth)) * (1.0 - smoothstep(0.35, ray_len, r)) * rim_a * 0.9
				if r > r_core and ra > a:
					a = ra
			if r < r_core:
				col = core_c
				a = 1.0 - smoothstep(r_core * 0.82, r_core, r) * 0.6
			elif r < r_core * 1.5:
				col = core_c.lerp(rim_c, smoothstep(r_core, r_core * 1.5, r))   # dark edge of the hole fades into the damage
				a = maxf(a, 0.9 * (1.0 - smoothstep(r_core, r_core * 1.5, r)))
			img.set_pixel(x, y, Color(col.r, col.g, col.b, clampf(a, 0.0, 1.0)))
	return SafeTex.from_image(img)


static func _mark_quad(kind: String) -> QuadMesh:
	var q: QuadMesh = _mark_quads.get(kind)
	if q != null:
		return q
	var cfg: Dictionary = MARKS.get(kind, MARKS["stone"])
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_texture = _mark_texture(cfg)
	mat.roughness = 1.0
	mat.metallic_specular = 0.0
	mat.disable_receive_shadows = true
	q = QuadMesh.new()
	q.size = Vector2.ONE * float(cfg["size"])
	q.material = mat
	_mark_quads[kind] = q
	return q


## A bullet mark of this kind, stuck on the surface. `holder` is where it is parented: the scene (static world), the body that carries it
## (crate, helicopter) or the car mesh that was hit, so the mark moves with it (it is placed by GLOBAL transform, so the holder's scale does not matter).
static func _mark(holder: Node, pos: Vector3, n: Vector3, kind: String) -> void:
	if holder == null or not is_instance_valid(holder) or not holder.is_inside_tree():
		return
	var mi := MeshInstance3D.new()
	mi.mesh = _mark_quad(kind)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.add_to_group("round_fx")
	holder.add_child(mi)
	# QuadMesh faces +Z: turn that axis onto the surface normal, then roll randomly.
	var up := Vector3.UP if absf(n.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
	var sc := randf_range(0.8, 1.25)
	var b := Basis.looking_at(-n, up) * Basis(Vector3.BACK, randf() * TAU) * Basis.from_scale(Vector3(sc, sc, 1.0))
	mi.global_transform = Transform3D(b, pos + n * 0.006)
	_marks.append(mi)
	while _marks.size() > MAX_MARKS:
		var old = _marks.pop_front()
		if is_instance_valid(old):
			old.queue_free()
	var tw := mi.create_tween()
	tw.tween_interval(MARK_LIFE)
	tw.tween_property(mi, "transparency", 1.0, 3.0)   # per-instance fade: the material is shared by all marks
	tw.tween_callback(mi.queue_free)
