class_name CarShards
extends RefCounted
## Real broken pieces thrown out by a crash: they are cut from the car's own panels (DEBRIS_GLB in the car's damage file, nothing is built by code here).
## Each piece is a RigidBody3D with a box shape: it falls, bounces and lies on the road, then shrinks away after LIFE seconds.
## Kept light for phones: at most MAX_ALIVE pieces, no shadows, one shared box per piece kind, bodies sleep when still.

const LIFE := 25.0
const MAX_ALIVE := 60
const MIN_DV := 6.0          # m/s: softer hits break nothing off

static var _cache: Dictionary = {}    # car id -> {zone: [{mesh, shape}]}
static var _alive: Array = []
static var _bounce: PhysicsMaterial = null


static func _load(id: String) -> Dictionary:
	if _cache.has(id):
		return _cache[id]
	var out := {}
	var path: String = CarDamage.CARS[id].DEBRIS_GLB if CarDamage.CARS.has(id) else ""
	if path != "" and ResourceLoader.exists(path):
		var ps := load(path) as PackedScene
		if ps != null:
			var inst := ps.instantiate()
			for n in inst.find_children("Deb_*", "MeshInstance3D", true, false):
				var mi := n as MeshInstance3D
				var zone := String(mi.name).split("_")[1]
				var shape := BoxShape3D.new()
				shape.size = mi.mesh.get_aabb().size.max(Vector3.ONE * 0.04)
				if not out.has(zone):
					out[zone] = []
				(out[zone] as Array).append({"mesh": mi.mesh, "shape": shape, "center": mi.mesh.get_aabb().get_center()})
			inst.free()
	_cache[id] = out
	return out


## zone: "front" / "rear" / "side". away = the way the pieces fly. paint = the car's own body material (the painted shards get its colour).
static func burst(scene: Node, id: String, zone: String, pos: Vector3, away: Vector3, car_velocity: Vector3, dv: float, paint: Material, chassis: PhysicsBody3D) -> void:
	if scene == null or not scene.is_inside_tree() or dv < MIN_DV or not pos.is_finite():
		return
	var pool: Array = _load(id).get(zone, [])
	if pool.is_empty():
		return
	if _bounce == null:
		_bounce = PhysicsMaterial.new()
		_bounce.bounce = 0.22
		_bounce.friction = 0.7
	var count := clampi(int((dv - MIN_DV) * 1.2) + 5, 5, 22)
	var order := range(pool.size())
	order.shuffle()
	var dir := away.normalized() if away.length_squared() > 0.001 else Vector3.UP
	for i in mini(count, pool.size()):
		var piece: Dictionary = pool[order[i]]
		var rb := RigidBody3D.new()
		rb.mass = 0.6
		rb.collision_layer = 0      # nothing is pushed or blocked by a shard
		rb.collision_mask = 1       # ... but the shard lands on the road, walls and cars
		rb.physics_material_override = _bounce
		rb.continuous_cd = false
		var mi := MeshInstance3D.new()
		mi.mesh = piece["mesh"]
		mi.position = -(piece["center"] as Vector3)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visibility_range_end = 60.0
		if paint != null:
			for s in mi.mesh.get_surface_count():
				var m := mi.mesh.surface_get_material(s)
				if m != null and m.resource_name == "Material_692":
					mi.set_surface_override_material(s, paint)
		rb.add_child(mi)
		var cs := CollisionShape3D.new()
		cs.shape = piece["shape"]
		rb.add_child(cs)
		if chassis != null:
			rb.add_collision_exception_with(chassis)   # it starts inside the body: it must not be shot out of it
		scene.add_child(rb)
		var off := Vector3(randf_range(-0.45, 0.45), randf_range(0.0, 0.35), randf_range(-0.45, 0.45))
		rb.global_transform = Transform3D(Basis.from_euler(Vector3(randf() * TAU, randf() * TAU, randf() * TAU)), pos + off + dir * 0.25)
		var rnd := Vector3(randf_range(-1.0, 1.0), randf_range(0.1, 1.0), randf_range(-1.0, 1.0))
		rb.linear_velocity = (car_velocity * 0.6 + (dir * 0.6 + rnd) * randf_range(1.5, 2.0 + dv * 0.18)).limit_length(18.0)
		rb.angular_velocity = Vector3(randf_range(-9.0, 9.0), randf_range(-9.0, 9.0), randf_range(-9.0, 9.0))
		rb.angular_damp = 1.5
		_alive.append(rb)
		var tw := rb.create_tween()
		tw.tween_interval(LIFE - 0.8 + randf_range(-0.5, 0.5))
		tw.tween_property(mi, "scale", Vector3.ONE * 0.01, 0.8)
		tw.tween_callback(rb.queue_free)
	_trim()


static var _two_sided: Dictionary = {}


## One piece torn out of a mesh: `tris` = triangle corners in world space (3 per triangle) with their normals. It becomes a small rigid body.
static func piece(scene: Node, tris: PackedVector3Array, normals: PackedVector3Array, uvs: PackedVector2Array, material: Material,
		velocity: Vector3, chassis: PhysicsBody3D) -> void:
	if scene == null or not scene.is_inside_tree() or tris.size() < 3:
		return
	var center := Vector3.ZERO
	for v in tris:
		center += v
	center /= float(tris.size())
	if not center.is_finite():
		return
	var local := tris.duplicate()
	var box := AABB(local[0] - center, Vector3.ZERO)
	for i in local.size():
		local[i] -= center
		box = box.expand(local[i])
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = local
	if normals.size() == local.size():
		arrays[Mesh.ARRAY_NORMAL] = normals
	if uvs.size() == local.size():
		arrays[Mesh.ARRAY_TEX_UV] = uvs
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var rb := RigidBody3D.new()
	rb.mass = 0.5
	rb.collision_layer = 0
	rb.collision_mask = 1
	if _bounce == null:
		_bounce = PhysicsMaterial.new()
		_bounce.bounce = 0.22
		_bounce.friction = 0.7
	rb.physics_material_override = _bounce
	var mi := MeshInstance3D.new()
	mi.mesh = am
	if material is BaseMaterial3D:   # a torn sheet is seen from both sides
		if not _two_sided.has(material):
			var dup := material.duplicate() as BaseMaterial3D
			dup.cull_mode = BaseMaterial3D.CULL_DISABLED
			_two_sided[material] = dup
		mi.material_override = _two_sided[material]
	else:
		mi.material_override = material
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = 60.0
	rb.add_child(mi)
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = box.size.max(Vector3.ONE * 0.035)
	cs.shape = shape
	cs.position = box.get_center()
	rb.add_child(cs)
	if chassis != null:
		rb.add_collision_exception_with(chassis)
	scene.add_child(rb)
	rb.global_position = center
	rb.linear_velocity = velocity
	rb.angular_velocity = Vector3(randf_range(-8.0, 8.0), randf_range(-8.0, 8.0), randf_range(-8.0, 8.0))
	rb.angular_damp = 1.2
	_alive.append(rb)
	var tw := rb.create_tween()
	tw.tween_interval(LIFE - 0.8 + randf_range(-0.5, 0.5))
	tw.tween_property(mi, "scale", Vector3.ONE * 0.01, 0.8)
	tw.tween_callback(rb.queue_free)
	_trim()


## A whole small part (its meshes as they are now) leaves the car as one rigid body. `center` / `size` = its world box.
static func whole(scene: Node, meshes: Array, center: Vector3, size: Vector3, velocity: Vector3, chassis: PhysicsBody3D) -> void:
	if scene == null or not scene.is_inside_tree() or not center.is_finite():
		return
	if _bounce == null:
		_bounce = PhysicsMaterial.new()
		_bounce.bounce = 0.22
		_bounce.friction = 0.7
	var rb := RigidBody3D.new()
	rb.mass = 0.8
	rb.collision_layer = 0
	rb.collision_mask = 1
	rb.physics_material_override = _bounce
	var holder := Node3D.new()
	rb.add_child(holder)
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size.max(Vector3.ONE * 0.035)
	cs.shape = shape
	rb.add_child(cs)
	if chassis != null:
		rb.add_collision_exception_with(chassis)
	scene.add_child(rb)
	rb.global_position = center
	for n in meshes:
		var src := n as MeshInstance3D
		if src == null or src.mesh == null or not src.is_visible_in_tree():
			continue
		var mi := MeshInstance3D.new()
		mi.mesh = src.mesh
		mi.material_override = src.material_override
		for s in src.mesh.get_surface_count():
			mi.set_surface_override_material(s, src.get_surface_override_material(s))
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visibility_range_end = 60.0
		holder.add_child(mi)
		mi.global_transform = src.global_transform
	rb.linear_velocity = velocity
	rb.angular_velocity = Vector3(randf_range(-9.0, 9.0), randf_range(-9.0, 9.0), randf_range(-9.0, 9.0))
	rb.angular_damp = 1.2
	_alive.append(rb)
	var tw := rb.create_tween()
	tw.tween_interval(LIFE - 0.8 + randf_range(-0.5, 0.5))
	tw.tween_property(holder, "scale", Vector3.ONE * 0.01, 0.8)
	tw.tween_callback(rb.queue_free)
	_trim()


static func _trim() -> void:
	for i in range(_alive.size() - 1, -1, -1):
		if not is_instance_valid(_alive[i]):
			_alive.remove_at(i)
	while _alive.size() > MAX_ALIVE:
		var old: Node = _alive.pop_front()
		old.queue_free()


static func clear() -> void:
	for n in _alive:
		if is_instance_valid(n):
			(n as Node).queue_free()
	_alive.clear()
