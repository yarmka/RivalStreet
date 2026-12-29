extends Node3D
## حوض المحرك: محرك المجسم نفسه مقطّع داخل glb كل سيارة (عقدة "EngineBay" وأبناؤها "EB_*" بخامات المحرك الأصلية).
## take() يفصلها أول ما ينفتح المجسم، وما تدخل المشهد إلا لما ينفتح / ينكسر الكبوت أو تجي صدمة، وقتها ينخفي المحرك القطعة الواحدة.

const DEBRIS_LIFE := 20.0
const BIG := 1000.0
## مكان القطعة -> قوة الصدمة (dv) اللي تفكها
const HOLD := {"Core": 30.0, "Rear": 22.0, "Top": 19.0, "Side": 15.0, "Front": 12.0}

var car_id := ""
var chassis: RigidBody3D
var model: Node3D
var hood: Dictionary = {}               # the hood's part entry in CarDamage
var _comps: Array = []                  # {n, rest, hold, gone}
var _old: Array = []                    # the glb's own engine meshes, hidden while ours is shown
var _debris: Array = []
var _shown := false
var _t := 0.0
var _src: Node3D                        # the glb's "EngineBay" node, out of the tree until the first reveal


## pulls the glb's "EngineBay" node out of a freshly instanced car model (null = this glb has none)
static func take(p_model: Node) -> Node3D:
	var n := p_model.find_child("EngineBay", true, false) as Node3D
	if n != null:
		n.get_parent().remove_child(n)
		n.owner = null
	return n


## for views that never open the hood (garage, thumbnails)
static func strip(p_model: Node) -> void:
	var n := take(p_model)
	if n != null:
		n.free()


func setup(p_model: Node3D, p_chassis: RigidBody3D, p_id: String, p_hood: Dictionary, p_src: Node3D) -> void:
	model = p_model
	chassis = p_chassis
	car_id = p_id
	hood = p_hood
	_src = p_src
	transform = p_src.transform   # baked per car: at the hood, 1 unit = 1 metre
	visible = false


func _process(delta: float) -> void:
	_t += delta
	if _shown or _t < 0.25:
		return
	_t = 0.0
	if hood.is_empty():
		return
	var open: bool = hood["gone"] or float(hood["loose"]) > 0.0
	for a in hood["anch"]:
		open = open or bool(a["dead"])
	if open:
		reveal()


func reveal() -> void:
	if _shown:
		return
	_shown = true
	if _comps.is_empty():
		_adopt()
	visible = true
	_old.clear()
	var inv := model.global_transform.affine_inverse()
	var box: AABB = (hood["mbox"] as AABB)
	for n in model.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		var path := String(model.get_path_to(mi))
		if is_ancestor_of(mi) or not mi.visible or path.contains("Door") or path.contains("Hood"):
			continue
		if not (path.begins_with("Engine") or path.contains("/Engine")):   # also the meshes under the M4's "EngineCopy" node
			continue
		var b: AABB = (inv * mi.global_transform) * mi.get_aabb()
		if b.position.z > box.position.z - box.size.z * 0.35:   # only what sits in the engine bay, never a whole-car mesh
			mi.visible = false
			_old.append(mi)


## same crash on every device (called from CarDamage's replayed hit), so the same parts break
func crash(world_pos: Vector3, push_dir: Vector3, dv: float, soft: CarSoftBody) -> void:
	reveal()
	var thrown := 0
	for c in _comps:
		var n: MeshInstance3D = c["n"]
		if c["gone"]:
			continue
		var k := 1.0 - smoothstep(0.45, 1.6, n.global_position.distance_to(world_pos))
		var v := dv * k
		var rest: Vector3 = c["rest"]
		if soft != null:   # pushed back with the frame
			var at: Vector3 = transform * rest
			n.position = rest + transform.basis.inverse() * soft.sample(at)
		if v >= float(c["hold"]) and thrown < 8:
			thrown += 1
			c["gone"] = true
			_throw(n, push_dir, v)
		elif v >= float(c["hold"]) * 0.45:   # its mounts bent
			var h := float(hash(String(n.name)) % 100) / 100.0 - 0.5
			n.rotation = Vector3(h * 0.5, h * 0.3, -h * 0.4) * clampf(v / float(c["hold"]), 0.0, 1.0)


func _throw(n: MeshInstance3D, push_dir: Vector3, v: float) -> void:
	n.visible = false
	var scene := get_tree().current_scene
	if scene == null or n.mesh == null:
		return
	var box := n.mesh.get_aabb()
	var rb := RigidBody3D.new()
	rb.mass = 4.0
	rb.collision_layer = 0
	rb.collision_mask = 1
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = box.size.max(Vector3.ONE * 0.05)
	cs.shape = sh
	rb.add_child(cs)
	var copy := MeshInstance3D.new()
	copy.mesh = n.mesh
	copy.position = -box.get_center()
	rb.add_child(copy)
	scene.add_child(rb)
	var gt := n.global_transform
	rb.global_transform = Transform3D(gt.basis.orthonormalized(), gt * box.get_center())
	if chassis != null:
		rb.add_collision_exception_with(chassis)
		rb.linear_velocity = chassis.linear_velocity * 0.7 - push_dir.normalized() * minf(v * 0.15, 3.0) + Vector3.UP * 2.5
	rb.angular_velocity = Vector3(randf_range(-6, 6), randf_range(-6, 6), randf_range(-6, 6))
	_debris.append(rb)
	get_tree().create_timer(DEBRIS_LIFE).timeout.connect(func() -> void:
		if is_instance_valid(rb):
			rb.queue_free())


func repair() -> void:
	for c in _comps:
		var n: MeshInstance3D = c["n"]
		n.position = c["rest"]
		n.rotation = Vector3.ZERO
		n.visible = true
		c["gone"] = false
	for rb in _debris:
		if is_instance_valid(rb):
			rb.queue_free()
	_debris.clear()
	for mi in _old:
		if is_instance_valid(mi):
			mi.visible = true
	_old.clear()
	_shown = false
	visible = false


func _exit_tree() -> void:
	for rb in _debris:
		if is_instance_valid(rb):
			rb.queue_free()
	_debris.clear()


# ───────────── قطع المجسم ─────────────

func _adopt() -> void:
	for c in _src.get_children():
		var mi := c as MeshInstance3D
		if mi == null:
			continue
		_src.remove_child(mi)
		mi.owner = null
		mi.name = String(mi.name).trim_prefix("EB_")
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visibility_range_end = 45.0
		mi.set_meta("no_dent", true)   # moved / thrown by crash() above, not bent by the soft body
		add_child(mi)
		_comps.append({"n": mi, "rest": mi.position, "hold": HOLD.get(String(mi.name).get_slice("_", 0), BIG), "gone": false})


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and is_instance_valid(_src):
		_src.free()
