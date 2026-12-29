class_name MotoDamage
extends Node
## ضرر الدراجة: طعج حقيقي (CarDeform)، قطع تنكسر وتطير كأجسام فيزيائية، شوكة تنعوج، شرار وشظايا وصوت ودخان.
## ابن للدراجة (MotoBike): يقرأ صدماتها من bike.hits. استدعاء دراجة جديدة = دراجة سليمة.

const CrashSfx = preload("res://vehicles/audio/CrashSfx.gd")
const DEBRIS_SECS := 45.0
## [أقل سرعة صدمة تكسرها م/ث، أسماء العقد (تطير قطعة وحدة)]
const PARTS := [
	[3.5, ["mirror_R", "mirror_stalk_R"]],
	[3.5, ["mirror_L", "mirror_stalk_L"]],
	[4.0, ["turn_signal_front_R", "turn_signal_front_clamp_R"]],
	[4.0, ["turn_signal_front_L", "turn_signal_front_clamp_L"]],
	[4.0, ["turn_signal_rear_R"]],
	[4.0, ["turn_signal_rear_L"]],
	[5.0, ["brake_lever_R"]],
	[5.0, ["clutch_lever_L"]],
	[6.0, ["license_plate", "plate_backing", "plate_bracket", "plate_light_housing", "plate_holder_arm"]],
	[7.5, ["front_fender", "front_fender_hose_bridge"]],
	[9.0, ["headlight_lens_glass", "headlight_bezel", "headlight_drl_ring"]],
	[13.0, ["headlight_housing", "headlight_reflector", "headlight_projector_fins", "headlight_upper_led", "headlight_upper_reflector",
		"headlight_lower_led", "headlight_lower_reflector", "headlight_side_led_R", "headlight_side_led_L", "headlight_side_reflector_R",
		"headlight_side_reflector_L", "headlight_center_bar", "headlight_center_strip"]],
	[9.0, ["radiator_side_cover_R", "radiator_vent_R_1", "radiator_vent_R_2", "radiator_vent_R_3"]],
	[9.0, ["radiator_side_cover_L"]],
	[9.0, ["rear_hugger_fender", "hugger_support"]],
	[10.0, ["tail_fairing", "tail_trim_1", "tail_trim_2", "tail_trim_3"]],
	[11.0, ["muffler", "exhaust_joint"]],
	[12.0, ["passenger_seat"]],
	[12.0, ["engine_side_cover_R"]],
	[14.0, ["fuel_cap"]],
	# هوندا شادو
	[4.0, ["turn_front_body_R", "turn_lens_frontR"]],
	[4.0, ["turn_front_body_L", "turn_lens_frontL"]],
	[4.0, ["turn_rear_body_R", "turn_lens_rearR"]],
	[4.0, ["turn_rear_body_L", "turn_lens_rearL"]],
	[9.0, ["headlight_lens"]],
	[9.0, ["rear_fender"]],
]

var bike: MotoBike
var rig: MotoRig
var player: CharacterPlayer
var headlight_broken := false
var hit_log: Array = []      # آخر الصدمات (تنرسل أونلاين): [رقم, القوة, مكان, اتجاه, سرعة] بفضاء الدراجة
var _seq := 0
var _seen := 0
var _model: Node3D
var _deform: CarDeform
var _sfx: Node
var _gone := {}
var _smoke := false
var _scrape_t := 0.0


func setup(moto: MotoBike, moto_rig: MotoRig, who: CharacterPlayer) -> void:
	bike = moto
	rig = moto_rig
	player = who
	_model = rig.model.get_node_or_null("Model") as Node3D
	if _model == null:
		_model = rig.model
	# العجلات ما تنطعج أبداً (كانت تطلع معوجة ومضلعة بعد الصدمة)
	for wheel in ["FrontWheel", "RearWheel"]:
		var w := rig.model.find_child(wheel, true, false)
		if w != null:
			for mi in w.find_children("*", "MeshInstance3D", true, false):
				mi.set_meta("no_dent", true)
	_deform = CarDeform.new()
	add_child(_deform)
	_deform.setup(_model)
	_deform.mass_kg = MotoBike.MASS
	_deform.stiffness_scale = 1.5
	_sfx = CrashSfx.new()
	add_child(_sfx)


func _physics_process(delta: float) -> void:
	if bike == null:
		return
	while not bike.hits.is_empty():
		var h: Dictionary = bike.hits.pop_front()
		_record(h)
		_hit(h)
	_condition()
	# زحطة على جنبها: شرار مستمر
	_scrape_t -= delta
	if bike.crashed and not bike.freeze and bike.touching and bike.linear_velocity.length() > 3.0 and _scrape_t <= 0.0:
		_scrape_t = 0.09
		var at := bike.global_position
		at.y = bike.contact_y + 0.04
		CollisionSparks.burst(get_tree().current_scene, at, Vector3.UP, clampf(bike.linear_velocity.length() / 20.0, 0.2, 0.8))


func _hit(h: Dictionary) -> void:
	var impact: float = h.impact
	var point: Vector3 = h.point
	var normal: Vector3 = h.normal
	var vel: Vector3 = h.velocity
	var scene := get_tree().current_scene as Node3D
	var strength := clampf((impact - 2.0) / 18.0, 0.1, 1.0)
	_sfx.call("play_hit", strength)
	CollisionSparks.burst(scene, point, normal, strength)
	CrashDebris.burst(scene, point, normal, impact)
	if not bike.remote:
		bike.health = maxf(0.0, bike.health - maxf(0.0, impact - 3.0) * 3.2)

	var reach := 0.4 + impact * 0.03
	for part in PARTS:
		if impact >= float(part[0]):
			_break_off(part[1], point, reach, impact, normal, vel)
	# الطعج بعد الكسر: القطع اللي طارت ما تنحسب
	_deform.crush(point, normal, 0.5 * MotoBike.MASS * impact * impact * 0.7, 0.4)

	_condition()


## حالة المكينة والدخان حسب الدم (صدمات أو رصاص أو انفجار).
func _condition() -> void:
	bike.power = clampf(bike.health / 240.0, 0.45, 1.0)
	if not bike.remote:
		bike.engine_ok = bike.health > 0.0
	if bike.health < 160.0 and not _smoke:
		_smoke = true
		CrashDebris.engine_smoke(bike, Vector3(0.0, 0.55, 0.15))


func _record(h: Dictionary) -> void:
	var inv := bike.global_transform.affine_inverse()
	_seq += 1
	hit_log.append([_seq, float(h.impact), inv * (h.point as Vector3), inv.basis * (h.normal as Vector3), inv.basis * (h.velocity as Vector3)])
	if hit_log.size() > 8:
		hit_log.pop_front()


## نسخة اللاعب الثاني: نفس الطعج والقطع اللي صارت عند صاحبها.
func replay(entries: Array) -> void:
	for e in entries.slice(0, 8):
		if not (e is Array) or e.size() != 5 or not (e[0] is int and e[1] is float and e[2] is Vector3 and e[3] is Vector3 and e[4] is Vector3):
			continue
		if e[0] <= _seen or not (is_finite(e[1]) and e[2].is_finite() and e[3].is_finite() and e[4].is_finite()):
			continue
		_seen = e[0]
		var xf := bike.global_transform
		_hit({"impact": clampf(e[1], 0.0, 90.0), "point": xf * (e[2] as Vector3).limit_length(3.0),
			"normal": (xf.basis * (e[3] as Vector3)).normalized(), "velocity": xf.basis * (e[4] as Vector3).limit_length(90.0)})


## المجموعة تنفصل إذا كانت قريبة من نقطة الصدمة وتصير جسم فيزيائي.
func _break_off(names: Array, point: Vector3, reach: float, impact: float, normal: Vector3, vel: Vector3) -> void:
	var key := String(names[0])
	if _gone.has(key):
		return
	var meshes: Array[MeshInstance3D] = []
	var box := AABB()
	for n in names:
		var mi := rig.model.find_child(String(n), true, false) as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var b: AABB = mi.global_transform * mi.get_aabb()
		box = b if meshes.is_empty() else box.merge(b)
		meshes.append(mi)
	if meshes.is_empty():
		return
	if point.distance_to(box.get_center()) - box.size.length() * 0.5 > reach:
		return
	_gone[key] = true
	if key.begins_with("headlight"):
		headlight_broken = true
		for fx in rig.model.find_children("fx_headlight*", "Node3D", true, false):
			(fx as Node3D).visible = false
	var body := RigidBody3D.new()
	body.mass = 1.2
	body.collision_layer = 0   # تصطدم بالعالم فقط، وما تعيق أحد
	body.collision_mask = 1
	body.continuous_cd = true
	var shape := CollisionShape3D.new()
	var s := BoxShape3D.new()
	s.size = box.size.clamp(Vector3.ONE * 0.05, Vector3.ONE)
	shape.shape = s
	body.add_child(shape)
	get_tree().current_scene.add_child(body)
	body.global_position = box.get_center()
	body.reset_physics_interpolation()
	body.add_collision_exception_with(bike)
	if player != null and is_instance_valid(player):
		body.add_collision_exception_with(player)
	for mi in meshes:
		mi.reparent(body)
	var scatter := Vector3(randf_range(-1.0, 1.0), randf_range(0.3, 1.0), randf_range(-1.0, 1.0))
	body.linear_velocity = vel * 0.55 + normal * impact * 0.18 + scatter * (1.0 + impact * 0.12)
	body.angular_velocity = Vector3(randf_range(-9.0, 9.0), randf_range(-9.0, 9.0), randf_range(-9.0, 9.0))
	get_tree().create_timer(DEBRIS_SECS).timeout.connect(body.queue_free)


## تتفكك الدراجة لقطع فيزيائية (العجلتين وحدها والباقي مجموعات حسب مكانه).
static func shatter(moto_rig: MotoRig, scene: Node, vel: Vector3, who: Node) -> void:
	var groups := {}
	var inv := moto_rig.global_transform.affine_inverse()
	for node in moto_rig.model.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.mesh == null or not mi.is_visible_in_tree():
			continue
		var box: AABB = mi.global_transform * mi.get_aabb()
		var c := inv * box.get_center()
		var key := "%d_%d" % [clampi(int(floor((c.z + 1.2) / 0.6)), 0, 3), int(c.y > 0.65)]
		for pre in ["mirror", "muffler", "front_fender", "headlight", "fuel"]:
			if String(mi.name).begins_with(pre):
				key = pre
		var up := mi.get_parent()
		while up != null and up != moto_rig.model:
			if up.name == &"FrontWheel" or up.name == &"RearWheel":
				key = String(up.name)
			up = up.get_parent()
		if not groups.has(key):
			groups[key] = {"meshes": [], "box": box}
		groups[key].meshes.append(mi)
		groups[key].box = (groups[key].box as AABB).merge(box)
	var burnt := StandardMaterial3D.new()
	burnt.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	burnt.albedo_color = Color(0.03, 0.02, 0.015, 0.7)
	burnt.roughness = 1.0
	var center := moto_rig.global_position + Vector3.UP * 0.35
	for key in groups:
		var box: AABB = groups[key].box
		var body := RigidBody3D.new()
		body.mass = 4.0
		body.collision_layer = 0
		body.collision_mask = 1
		body.continuous_cd = true
		var shape := CollisionShape3D.new()
		var s := BoxShape3D.new()
		s.size = (box.size * 0.8).clamp(Vector3.ONE * 0.08, Vector3.ONE * 1.2)
		shape.shape = s
		body.add_child(shape)
		scene.add_child(body)
		body.global_position = box.get_center()
		body.reset_physics_interpolation()
		if who is PhysicsBody3D:
			body.add_collision_exception_with(who)
		for mi in groups[key].meshes:
			mi.reparent(body)
			mi.material_overlay = burnt
		var out := (box.get_center() - center).normalized()
		body.linear_velocity = vel * 0.4 + out * randf_range(2.5, 6.0) + Vector3.UP * randf_range(2.5, 6.0)
		body.angular_velocity = Vector3(randf_range(-9.0, 9.0), randf_range(-9.0, 9.0), randf_range(-9.0, 9.0))
		scene.get_tree().create_timer(DEBRIS_SECS).timeout.connect(body.queue_free)
