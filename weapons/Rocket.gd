extends Node3D
## RPG rocket. The motor ignites a moment after launch (speeds up with a fire tail + smoke trail), burns for BURN_TIME,
## then goes out and the rocket drops under gravity until it hits something. A hit (world or a player's hit-zone)
## makes the explosion (ExplosionFx). Only the shooter's rocket explodes by itself and sends the blast over the network;
## the copy on the other devices (local_authority = false) only flies for show and disappears when the blast arrives.
## Use:  var rk = Rocket.new();  rk.setup(muzzle, dir, player.get_rid(), true);  scene.add_child(rk)

const FireFx = preload("res://weapons/FireFx.gd")
const ExplosionFx = preload("res://weapons/ExplosionFx.gd")
const BulletFx = preload("res://weapons/BulletFx.gd")

const SPEED_SCALE := 0.5       # RPG rocket flies at half the old speed
const START_SPEED := 20.0 * SPEED_SCALE
const MAX_SPEED := 62.0 * SPEED_SCALE
const ACCEL := 95.0 * SPEED_SCALE
const IGNITE_DELAY := 0.12     # s after leaving the tube before the motor fires
const BURN_TIME := 5.2         # s of thrust (+1 s: it flies one second longer before it falls)
const GRAVITY := 9.8
const MAX_LIFE := 17.0
const VISUAL_SCALE := 1.5
const TRAIL_AABB := AABB(Vector3(-700.0, -700.0, -700.0), Vector3(1400.0, 1400.0, 1400.0))

var velocity := Vector3.ZERO
var local_authority := true
var owner_peer := 0

var _start := Vector3.ZERO
var _dir := Vector3.FORWARD
var _owner_rid := RID()
var _age := 0.0
var _speed := START_SPEED
var _motor := false
var _burnt := false
var _done := false
var _fire: CPUParticles3D
var _smoke: CPUParticles3D
var _glow: MeshInstance3D
var _glow_mat: StandardMaterial3D
var _light: OmniLight3D


func setup(from: Vector3, dir: Vector3, owner_rid: RID, authority: bool) -> void:
	_start = from
	_dir = dir.normalized()
	_owner_rid = owner_rid
	local_authority = authority
	velocity = _dir * START_SPEED


func _ready() -> void:
	if not local_authority:
		add_to_group("remote_rocket")
	var up := Vector3.UP if absf(_dir.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
	global_transform = Transform3D(Basis.looking_at(_dir, up), _start)
	_build_body()
	_build_trail()
	_follow_trail()


func _mat(col: Color, metal := 0.3, rough := 0.55) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.metallic = metal
	m.roughness = rough
	return m


func _build_body() -> void:
	var s := VISUAL_SCALE
	# the rocket points to -Z (like a camera / looking_at)
	var body := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.04 * s
	cyl.bottom_radius = 0.04 * s
	cyl.height = 0.55 * s
	cyl.material = _mat(Color(0.30, 0.34, 0.24))
	body.mesh = cyl
	body.rotation.x = PI * 0.5
	add_child(body)
	var head := MeshInstance3D.new()
	var cone := CylinderMesh.new()
	cone.top_radius = 0.0
	cone.bottom_radius = 0.075 * s
	cone.height = 0.26 * s
	cone.material = _mat(Color(0.20, 0.23, 0.17), 0.4, 0.5)
	head.mesh = cone
	head.rotation.x = -PI * 0.5
	head.position = Vector3(0.0, 0.0, -0.40 * s)
	add_child(head)
	for sz in [Vector3(0.012, 0.17, 0.12), Vector3(0.17, 0.012, 0.12)]:
		var fin := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = (sz as Vector3) * s
		bm.material = _mat(Color(0.16, 0.17, 0.15), 0.5, 0.6)
		fin.mesh = bm
		fin.position = Vector3(0.0, 0.0, 0.26 * s)
		add_child(fin)
	for n in find_children("*", "MeshInstance3D", true, false):
		(n as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _build_trail() -> void:
	var tail := Vector3(0.0, 0.0, 0.34 * VISUAL_SCALE)
	# fire tail (stays in world space so it streaks behind)
	_fire = CPUParticles3D.new()
	_fire.emitting = false
	_fire.amount = 44
	_fire.lifetime = 0.32
	_fire.local_coords = false
	_fire.direction = Vector3(0.0, 0.0, 1.0)
	_fire.spread = 9.0
	_fire.initial_velocity_min = 3.0
	_fire.initial_velocity_max = 8.0
	var fc := Curve.new()
	fc.add_point(Vector2(0.0, 1.0))
	fc.add_point(Vector2(1.0, 0.15))
	_fire.scale_amount_curve = fc
	_fire.color_ramp = ExplosionFx._ramp([[0.0, Color(1.0, 0.97, 0.75, 1.0)], [0.35, Color(1.0, 0.55, 0.12, 0.9)], [1.0, Color(0.6, 0.12, 0.02, 0.0)]])
	var flame_quad := QuadMesh.new()
	flame_quad.size = Vector2.ONE * 0.85
	flame_quad.material = FireFx.flame_material(true)
	_fire.mesh = flame_quad
	_fire.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_fire.visibility_aabb = TRAIL_AABB
	_trail_root().add_child(_fire)
	# smoke trail: dense enough that the puffs overlap at rocket speed
	_smoke = CPUParticles3D.new()
	_smoke.emitting = false
	_smoke.amount = 560
	_smoke.lifetime = 8.0
	_smoke.local_coords = false
	_smoke.direction = Vector3(0.0, 0.0, 1.0)
	_smoke.spread = 12.0
	_smoke.initial_velocity_min = 0.4
	_smoke.initial_velocity_max = 2.0
	_smoke.gravity = Vector3(0.0, 0.25, 0.0)
	_smoke.damping_min = 1.0
	_smoke.damping_max = 2.0
	_smoke.angle_min = -180.0
	_smoke.angle_max = 180.0
	var sc := Curve.new()
	sc.add_point(Vector2(0.0, 0.5))
	sc.add_point(Vector2(0.25, 1.8))
	sc.add_point(Vector2(1.0, 3.6))
	_smoke.scale_amount_curve = sc
	_smoke.color_ramp = ExplosionFx._ramp([[0.0, Color(0.9, 0.86, 0.8, 0.6)], [0.15, Color(0.72, 0.71, 0.7, 0.5)], [0.7, Color(0.55, 0.55, 0.56, 0.28)], [1.0, Color(0.5, 0.5, 0.52, 0.0)]])
	_smoke.mesh = _quad(1.0, false, false)
	(_smoke.mesh as QuadMesh).material = FireFx.smoke_material(0.0)   # lit by sun / moon, so it follows the time of day by itself
	_smoke.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_smoke.visibility_aabb = TRAIL_AABB   # big box: the long trail must not be culled once the rocket stops moving
	_trail_root().add_child(_smoke)
	# glow at the nozzle + a small light that lights the ground under the rocket
	_glow = MeshInstance3D.new()
	var gq := QuadMesh.new()
	gq.size = Vector2.ONE * 1.3
	_glow_mat = StandardMaterial3D.new()
	_glow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_glow_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_glow_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_glow_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	_glow_mat.albedo_texture = BulletFx._glow_texture()
	_glow_mat.albedo_color = Color(1.0, 0.6, 0.2, 0.0)
	gq.material = _glow_mat
	_glow.mesh = gq
	_glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_glow.position = tail
	add_child(_glow)
	_light = OmniLight3D.new()
	_light.light_color = Color(1.0, 0.6, 0.25)
	_light.light_energy = 0.0
	_light.omni_range = 9.0
	_light.shadow_enabled = false
	_light.position = tail
	add_child(_light)


## The trail particles live in the scene root (not under the rocket), so they stay when the rocket is freed.
func _trail_root() -> Node:
	var root := get_tree().current_scene
	return root if root != null else self


func _follow_trail() -> void:
	var b := global_transform.basis.orthonormalized()
	var o := global_transform * Vector3(0.0, 0.0, 0.34 * VISUAL_SCALE)
	for p in [_fire, _smoke]:
		if p != null and is_instance_valid(p) and p.is_inside_tree():
			(p as Node3D).global_transform = Transform3D(b, o)


func _quad(size: float, additive: bool, rotate: bool) -> QuadMesh:
	var q := QuadMesh.new()
	q.size = Vector2.ONE * size
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if additive:
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.vertex_color_use_as_albedo = true
	m.albedo_texture = ExplosionFx._blob_texture()
	m.billboard_keep_scale = true
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.particles_anim_h_frames = 1
	m.particles_anim_v_frames = 1
	m.particles_anim_loop = false
	q.material = m
	return q


## Remote copy only: flies `t` seconds at once (its packet arrived late).
func advance(t: float) -> void:
	while t > 0.001 and not _done and not local_authority:
		var step := minf(t, 1.0 / 60.0)
		_physics_process(step)
		t -= step


func _physics_process(delta: float) -> void:
	if _done:
		return
	_age += delta
	if not _motor and not _burnt and _age >= IGNITE_DELAY:
		_motor = true
		_fire.emitting = true
		_smoke.emitting = true
		_light.light_energy = 3.0 * FireFx.light_mul()
	if _motor and _age >= IGNITE_DELAY + BURN_TIME:
		_motor = false
		_burnt = true
		_fire.emitting = false
		_light.light_energy = 0.0
	if _motor:
		_speed = minf(_speed + ACCEL * delta, MAX_SPEED)
		velocity = velocity.normalized() * _speed
		_glow_mat.albedo_color.a = randf_range(0.65, 1.0) * FireFx.glow_mul()
		_glow.scale = Vector3.ONE * randf_range(0.8, 1.25)
		_light.light_energy = randf_range(2.4, 3.6) * FireFx.light_mul()
	else:
		velocity.y -= GRAVITY * delta
		velocity *= 1.0 - 0.04 * delta
		_glow_mat.albedo_color.a = move_toward(_glow_mat.albedo_color.a, 0.0, delta * 6.0)
	var from := global_position
	var to := from + velocity * delta
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collision_mask = 3   # 1 = world, 2 = hit-zones of the other players
	if _owner_rid.is_valid():
		q.exclude = [_owner_rid]
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	if not hit.is_empty():
		_detonate(hit["position"], hit["normal"])
		return
	global_position = to
	if velocity.length_squared() > 0.01:
		var d := velocity.normalized()
		var up := Vector3.UP if absf(d.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
		global_transform = Transform3D(Basis.looking_at(d, up), to)
	_follow_trail()
	if _age > MAX_LIFE or to.y < -60.0:
		_detonate(to, Vector3.UP)


## The trail keeps living (and fades out by itself) after the rocket is gone: only the emission stops.
func _release_trail() -> void:
	for p in [_fire, _smoke]:
		if p == null or not is_instance_valid(p) or not p.is_inside_tree():
			continue
		p.emitting = false
		if p.get_parent() == self:
			var root := get_tree().current_scene
			if root != null:
				p.reparent(root, true)
		p.get_tree().create_timer(p.lifetime + 0.8).timeout.connect(p.queue_free)


func _exit_tree() -> void:
	if not _done:
		_done = true
		_release_trail()


func _detonate(pos: Vector3, normal: Vector3) -> void:
	_done = true
	_release_trail()
	if not local_authority:
		# waits (hidden) for the real blast that the shooter's device sends
		visible = false
		get_tree().create_timer(3.0).timeout.connect(queue_free)
		return
	var root := get_tree().current_scene
	var n := normal.normalized() if normal.length() > 0.1 else Vector3.UP
	ExplosionFx.explode(root, pos + n * 0.05, n, true, multiplayer.get_unique_id() if multiplayer.multiplayer_peer != null else 1)   # I fired it (offline / host = 1)
	var lan = root.get_node_or_null("MainMenu/LanNet") if root != null else null
	if lan != null and lan.has_method("send_blast"):
		lan.call("send_blast", pos + n * 0.05, n)
	queue_free()


## The blast of this (remote) rocket arrived: the show copy disappears.
func finish_remote() -> void:
	if _done and not visible:
		queue_free()
		return
	_done = true
	_release_trail()
	queue_free()
