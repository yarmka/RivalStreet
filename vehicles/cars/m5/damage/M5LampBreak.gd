extends RefCounted
## لمبات M5: أي لمبة تنصدم (أمامية، نهارية DRL، خلفية، استوب) تتشقق وتنطفي للأبد حتى التصليح.
## الصدمة القوية تطيّرها من مكانها.

const SHADER := preload("res://vehicles/cars/m5/damage/m5_broken_lamp.gdshader")
const MIN_FORCE := 35.0     # طلقة وحدة على اللمبة نفسها تكفي
const POP_FORCE := 520.0    # تقريباً 36 كم/س مباشرة: اللمبة تطلع من مكانها
const DEBRIS_LIFE := 30.0

var _car: Node3D
var _model: Node3D
var _lamps: Array = []      # {mi, box, broken, popped, prev}
var _debris: Array = []


func setup(car: Node3D, model: Node3D) -> void:
	_car = car
	_model = model
	var inv := model.global_transform.affine_inverse()
	for n in model.find_children("Lamp_*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		_lamps.append({"mi": mi, "box": (inv * mi.global_transform) * mi.get_aabb(), "broken": false, "popped": false, "prev": []})


func on_hit(point: Vector3, world_pos: Vector3, dir: Vector3, force: float) -> void:
	if force < MIN_FORCE:
		return
	# الطلقة لازم تصيب اللمبة، والصدمة توصل لمسافة أكبر
	var reach := lerpf(0.06, 0.45, clampf((force - 90.0) / 300.0, 0.0, 1.0))
	for l in _lamps:
		if l["popped"]:
			continue
		var box: AABB = l["box"]
		var d := point - point.clamp(box.position, box.end)
		d.y *= 0.6   # نقاط التصادم تجي أوطى من اللمبة (من الصدام)
		if d.length() > reach:
			continue
		if not l["broken"]:
			_smash(l, world_pos, dir)
		if force >= POP_FORCE and not l["popped"]:
			_pop(l, dir)


func _smash(l: Dictionary, world_pos: Vector3, dir: Vector3) -> void:
	var mi: MeshInstance3D = l["mi"]
	if not is_instance_valid(mi):
		return
	l["broken"] = true
	var mat := ShaderMaterial.new()
	mat.shader = SHADER
	var nm := String(mi.name)
	if nm.contains("Tail"):
		mat.set_shader_parameter("lens", Color(0.55, 0.03, 0.02))
	var prev: Array = []
	for s in mi.mesh.get_surface_count():
		prev.append(mi.get_surface_override_material(s))
		mi.set_surface_override_material(s, mat)
	l["prev"] = prev
	mi.material_overlay = null
	_shards(world_pos, dir, nm.contains("Tail"))
	_tell_car(l, true)


## يطفي كل ضوء مرتبط باللمبة (توهج، نهاري، كشاف، إضاءة خلفية)
func _tell_car(l: Dictionary, broken: bool) -> void:
	var mi: MeshInstance3D = l["mi"]
	if _car == null or not _car.has_method("set_lamp_broken"):
		return
	_car.call("set_lamp_broken", mi, broken)
	if broken and String(mi.name).begins_with("Lamp_Head") and _car.has_method("break_headlight_at"):
		_car.call("break_headlight_at", _model.global_transform * (l["box"] as AABB).get_center())


func _pop(l: Dictionary, dir: Vector3) -> void:
	var mi: MeshInstance3D = l["mi"]
	if not is_instance_valid(mi) or not mi.is_inside_tree():
		return
	l["popped"] = true
	var scene := mi.get_tree().current_scene
	if scene == null:
		mi.visible = false
		return
	var gt := mi.global_transform
	var sc := gt.basis.get_scale()
	var ab := mi.get_aabb()
	var body := RigidBody3D.new()
	body.mass = 0.6
	body.collision_layer = 0
	body.collision_mask = 1
	body.continuous_cd = true
	scene.add_child(body)
	body.global_transform = Transform3D(gt.basis.orthonormalized(), gt * ab.get_center())
	var copy := MeshInstance3D.new()
	copy.mesh = mi.mesh
	for s in mi.mesh.get_surface_count():
		copy.set_surface_override_material(s, mi.get_surface_override_material(s))
	copy.scale = sc
	copy.position = -ab.get_center() * sc
	copy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.add_child(copy)
	var shape := CollisionShape3D.new()
	var bx := BoxShape3D.new()
	bx.size = (ab.size * sc).abs().max(Vector3.ONE * 0.05)
	shape.shape = bx
	body.add_child(shape)
	var chassis := _car.get("chassis") as RigidBody3D
	var base := chassis.linear_velocity if chassis != null else Vector3.ZERO
	if chassis != null:
		body.add_collision_exception_with(chassis)
	body.linear_velocity = base + dir.normalized() * 2.0 + Vector3.UP * 2.0
	body.angular_velocity = Vector3(randf_range(-6, 6), randf_range(-6, 6), randf_range(-6, 6))
	mi.visible = false
	_debris.append(body)
	scene.get_tree().create_timer(DEBRIS_LIFE).timeout.connect(func() -> void:
		if is_instance_valid(body):
			body.queue_free())


func _shards(world_pos: Vector3, dir: Vector3, red: bool) -> void:
	var scene: Node = _car.get_tree().current_scene if _car.is_inside_tree() else null
	if scene == null:
		return
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.8, 0.05, 0.03, 0.85) if red else Color(0.85, 0.92, 1.0, 0.8)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.roughness = 0.05
	mat.metallic = 0.4
	var piece := PrismMesh.new()
	piece.size = Vector3(0.035, 0.028, 0.006)
	piece.material = mat
	var p := CPUParticles3D.new()
	p.mesh = piece
	p.amount = 24
	p.one_shot = true
	p.explosiveness = 1.0
	p.lifetime = 0.9
	p.local_coords = false
	p.direction = (-dir.normalized() + Vector3.UP * 0.6).normalized()
	p.spread = 55.0
	p.initial_velocity_min = 1.0
	p.initial_velocity_max = 3.5
	p.gravity = Vector3(0, -9.8, 0)
	p.particle_flag_rotate_y = true
	p.angle_min = 0.0
	p.angle_max = 360.0
	p.scale_amount_min = 0.4
	p.scale_amount_max = 1.3
	scene.add_child(p)
	p.global_position = world_pos
	p.emitting = true
	p.finished.connect(p.queue_free)


func is_damaged() -> bool:
	for l in _lamps:
		if l["broken"]:
			return true
	return false


func repair() -> void:
	for l in _lamps:
		var mi: MeshInstance3D = l["mi"]
		if not is_instance_valid(mi):
			continue
		if l["broken"]:
			var prev: Array = l["prev"]
			for s in prev.size():
				mi.set_surface_override_material(s, prev[s])
			mi.visible = true
			_tell_car(l, false)
		l["broken"] = false
		l["popped"] = false
	for b in _debris:
		if is_instance_valid(b):
			b.queue_free()
	_debris.clear()
