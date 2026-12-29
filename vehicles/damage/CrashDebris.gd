class_name CrashDebris
extends RefCounted
## Pieces thrown out by a crash: black trim, painted chips and glass crumbs fly (particles), a short dust puff, and some stay on the road.
## Cheap for phones: CPU particles, shared meshes, one MultiMesh ring for everything lying on the ground.

const MAX_GROUND := 220
const MIN_SPEED := 4.0   # m/s closing speed

static var _ground: MultiMeshInstance3D = null
static var _next := 0
static var _last_ms := 0
static var _meshes: Array = []


static func _mat(c: Color, metallic: float, rough: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.metallic = metallic
	m.roughness = rough
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	if c.a < 1.0:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return m


## a thin irregular triangle: reads as a broken shard, not as a cube
static func _shard(size: float, mat: Material) -> ArrayMesh:
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-size, 0, -size * 0.4), Vector3(size, 0.004, -size * 0.1), Vector3(-size * 0.2, 0, size * 0.7)])
	a[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP])
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	m.surface_set_material(0, mat)
	return m


## dir = the way the pieces mostly fly (away from the obstacle), closing = speed of the hit (m/s)
static func burst(parent: Node3D, pos: Vector3, dir: Vector3, closing: float) -> void:
	if parent == null or not parent.is_inside_tree() or closing < MIN_SPEED or not pos.is_finite():
		return
	var now := Time.get_ticks_msec()
	if now - _last_ms < 120:
		return
	_last_ms = now
	if _meshes.is_empty():
		_meshes = [_shard(0.07, _mat(Color(0.04, 0.04, 0.045), 0.0, 0.6)), _shard(0.05, _mat(Color(0.55, 0.57, 0.6), 0.7, 0.35)), _shard(0.022, _mat(Color(0.75, 0.9, 0.95, 0.7), 0.3, 0.05))]
	var k := clampf((closing - MIN_SPEED) / 18.0, 0.0, 1.0)
	var d := Vector3(dir.x, 0.0, dir.z)
	d = d.normalized() if d.length_squared() > 0.001 else Vector3.FORWARD
	for i in _meshes.size():
		var p := CPUParticles3D.new()
		p.mesh = _meshes[i]
		p.one_shot = true
		p.explosiveness = 0.95
		p.amount = int(lerpf(5.0, 22.0 if i == 2 else 12.0, k))
		p.lifetime = 0.75
		p.local_coords = false
		p.direction = (d + Vector3.UP * 0.8).normalized()
		p.spread = 55.0
		p.initial_velocity_min = 1.5
		p.initial_velocity_max = 3.0 + closing * 0.3
		p.gravity = Vector3(0, -9.8, 0)
		p.particle_flag_rotate_y = true
		p.angle_min = -180.0
		p.angle_max = 180.0
		p.scale_amount_min = 0.5
		p.scale_amount_max = 1.4
		parent.add_child(p)
		p.global_position = pos
		p.emitting = true
		parent.get_tree().create_timer(1.2).timeout.connect(p.queue_free)
	_litter(parent, pos, d, k)


static func _litter(parent: Node3D, pos: Vector3, d: Vector3, k: float) -> void:
	var q := PhysicsRayQueryParameters3D.create(pos + Vector3.UP * 0.5, pos + Vector3.DOWN * 4.0, 1)
	var hit := parent.get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return
	var y: float = (hit["position"] as Vector3).y
	if not is_instance_valid(_ground) or _ground.get_parent() != parent:
		_ground = MultiMeshInstance3D.new()
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _meshes[0]
		mm.instance_count = MAX_GROUND
		mm.visible_instance_count = 0
		_ground.multimesh = mm
		_ground.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		parent.add_child(_ground)
		_next = 0
	for i in int(lerpf(6.0, 24.0, k)):
		var off := d * randf_range(0.1, 1.0 + 3.0 * k) + Vector3(randf_range(-0.8, 0.8), 0.0, randf_range(-0.8, 0.8))
		var at := Vector3(pos.x + off.x, y + 0.012, pos.z + off.z)
		var b := Basis(Vector3.UP, randf() * TAU).scaled(Vector3.ONE * randf_range(0.4, 1.3))
		_ground.multimesh.set_instance_transform(_next % MAX_GROUND, _ground.global_transform.affine_inverse() * Transform3D(b, at))
		_next += 1
	_ground.multimesh.visible_instance_count = mini(_next, MAX_GROUND)


## Steam / smoke from a crushed engine bay, with a coolant puddle under it. Returns the node (free it on repair).
static func engine_smoke(body: Node3D, local_pos: Vector3) -> Node3D:
	var root := Node3D.new()
	root.name = "EngineSmoke"
	body.add_child(root)
	root.position = local_pos
	var q := QuadMesh.new()
	q.size = Vector2(0.35, 0.35)
	q.material = preload("res://weapons/FireFx.gd").smoke_material(0.0)
	q.size = Vector2(0.55, 0.55)
	var p := CPUParticles3D.new()
	p.mesh = q
	p.angle_min = -180.0
	p.angle_max = 180.0
	p.amount = 18
	p.lifetime = 1.8
	p.local_coords = false
	p.direction = Vector3.UP
	p.spread = 14.0
	p.initial_velocity_min = 0.4
	p.initial_velocity_max = 0.9
	p.gravity = Vector3(0, 0.5, 0)
	p.scale_amount_min = 0.6
	p.scale_amount_max = 1.8
	var ramp := Gradient.new()
	ramp.set_color(0, Color(0.75, 0.75, 0.77, 0.45))
	ramp.set_color(1, Color(0.5, 0.5, 0.52, 0.0))
	p.color_ramp = ramp
	root.add_child(p)
	if body.is_inside_tree():
		var from := root.global_position
		var ray := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 3.0, 1)
		var hit := body.get_world_3d().direct_space_state.intersect_ray(ray)
		if not hit.is_empty():
			var puddle := MeshInstance3D.new()
			var disc := CylinderMesh.new()
			disc.top_radius = 0.45
			disc.bottom_radius = 0.45
			disc.height = 0.004
			disc.radial_segments = 14
			disc.rings = 1
			disc.material = _mat(Color(0.03, 0.05, 0.03, 0.75), 0.4, 0.08)
			puddle.mesh = disc
			puddle.top_level = true   # it stays on the road when the car drives away
			root.add_child(puddle)
			puddle.global_position = (hit["position"] as Vector3) + Vector3.UP * 0.008
	return root
