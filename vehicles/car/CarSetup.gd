extends "res://vehicles/car/CarApi.gd"

const LProf = preload("res://boot/LoadProfiler.gd")   # يقيس وقت كل جزء من بناء السيارة (يظهر في اللوق: SLOWEST-STEP)

var _dash: Node3D   # the new instrument cluster (vehicles/CarDashboard.gd); null when the car has none


## true = البناء في الخلفية / بطلب من الجوال: خطوة في كل فريم بدل تعليق واحد طويل (CarSystem يضبط "staged")
func _breathe() -> void:
	if has_meta("staged") and is_inside_tree():
		await get_tree().process_frame


func _ready() -> void:
	process_priority = 100   # run after the player: the seated body (visual_root) is placed last each frame, nothing can push the driver forward
	VehicleImpact.attach(self)   # section 2: hits citizens while this device drives it
	_apply_profile()
	seats = SeatsScript.new(car_id, SIZE_MULT)   # SECTION 1 (passengers): the seat layout of this car
	var scene := ResourceTrace.load_res(String(_prof["model"])) as PackedScene
	if scene == null:
		push_warning("Car: model not found: " + String(_prof["model"]))
		set_meta("built", true)
		return
	_model = scene.instantiate()
	add_child(_model)
	await _breathe()
	_fit_model()
	for _mi in _model.find_children("*", "MeshInstance3D", true, false):   # PERF: far cars are not drawn (no more 227 draw calls from parked cars)
		(_mi as MeshInstance3D).visibility_range_end = 150.0
		(_mi as MeshInstance3D).visibility_range_end_margin = 10.0
	_add_missing_plates()   # SECTION 8: a car glb without LicensePlate_* nodes (the Audi) gets a rear one from its profile
	var _pt := Time.get_ticks_msec()
	CarDamage.prepare(_model, car_id)   # cuts the breakable parts that are no own nodes in the glb (BMW bumpers / hood, Challenger fascia / mirrors) out of their meshes
	LProf.rec("car %s: damage prepare (قص الأجزاء)" % car_id, _pt, true)
	await _breathe()
	apply_local_look()   # شكل سيارتي المحفوظ من الكراج (لوحة + زجاج)
	visibility_changed.connect(func() -> void:
		if is_visible_in_tree():
			_decals_refresh())
	_decals_refresh()
	await _breathe()
	_pt = Time.get_ticks_msec()
	_build_wheels()
	LProf.rec("car %s: wheels" % car_id, _pt, true)
	await _breathe()
	_pt = Time.get_ticks_msec()
	_build_collision()
	LProf.rec("car %s: collision" % car_id, _pt, true)
	_door = _model.find_child("Driver_Door*", true, false) as Node3D
	if _door != null:
		_door_rest = _door.transform
		_door.set_meta("_rest_xf", _door_rest)   # CarDecals reads the CLOSED door pose from here, so the stickers ride with the door
		_door_parent = _rel(_door.get_parent() as Node3D)
		var box := _aabb_of(_door)
		_hinge = Vector3(lerpf(box.position.x, box.end.x, 0.6), 0.0, box.end.z)   # front edge: the hinge
	else:
		push_warning("Car: Driver_Door node not found, the door will not open")
	_setup_seat_doors()
	_mirrors_on_doors()
	var scr: Node3D = preload("res://vehicles/damage/ScrapeFx.gd").new()
	scr.name = "ScrapeFx"
	scr.set("car", self)
	add_child(scr)
	_build_ui()
	await _breathe()
	_pt = Time.get_ticks_msec()
	_build_extras()
	LProf.rec("car %s: extras (أضواء+دركسون)" % car_id, _pt, true)
	await _breathe()
	_pt = Time.get_ticks_msec()
	_dmg = CarDamage.attach(self, _model, chassis, car_id)   # bumper / step / hood / mirrors / door can be shot or crashed off
	_glass = CarGlass.attach(self, _model, chassis)   # windows: only the pane that is hit cracks / shatters (every car, with or without Part_* nodes)
	LProf.rec("car %s: damage+glass attach" % car_id, _pt, true)
	await _breathe()
	_pt = Time.get_ticks_msec()
	_dash = CarDashboard.attach(self, _model, car_id)   # SECTION 2 (dashboard): the new instrument cluster replaces the old one (vehicles/CarDashboard.gd)
	if _dash != null and _dmg != null:
		_dmg.attach_to_body(_dash)   # the cluster is part of the BODY: it leans, dives and bounces with it (before, only the model moved and the dials stood still)
	LProf.rec("car %s: dashboard" % car_id, _pt, true)
	await _breathe()
	_pt = Time.get_ticks_msec()
	CarMirrorScreens.attach(self, CarMirrors.resolve(self, _model, car_id), CarMirrorCams.eye_for(_prof))   # MIRRORS: side mirrors = a small camera + screen with a glass look (no real reflection); live only while I drive this car
	LProf.rec("car %s: mirrors" % car_id, _pt, true)
	_eng = EngineSfxScript.new()
	_eng.name = "EngineSfx"
	_eng.muted = not bool(_prof["engine_sound"])
	if car_id == "nissan" or car_id == "challenger" or car_id == "landcruiser":
		_eng.prefix = car_id   # the Nissan and the Dodge Challenger have their own recorded engine sound (audio/car/eng_<car_id>_*.wav); a missing file falls back to the BMW one (e.g. the start-up sound stays the old one)
	if car_id == "challenger":
		_eng.rev_set = "challenger"   # Challenger: 6 recorded rpm loops (audio/car/eng_challenger_r1..r6.wav), seamless; idle / start stay its own recordings
	if car_id == "m5":
		_eng.rev_set = "m5"   # M5: 6 recorded rpm levels + separate throttle-stomp clips (audio/car/eng_m5_r1..r6.wav, eng_m5_stomp1..5.wav); idle / start / door / turbo stay the old ones
	if car_id == "supra":
		_gbx.gear_top = Gearbox.TOP_5   # the Supra has a 5-speed gearbox
	if _prof.has("gear_top"):
		_gbx.gear_top = _prof["gear_top"]   # per-car gear top speeds (m/s) from the car data: lets a fast car reach its real top speed
	_eng.gearbox = _gbx   # the engine sound follows the gearbox of the physics
	add_child(_eng)
	_tyre = TyreSfxScript.new()
	_tyre.name = "TyreSfx"
	add_child(_tyre)
	_crash = CrashSfxScript.new()
	_crash.name = "CrashSfx"
	add_child(_crash)
	_fx = TyreFxScript.new()
	_fx.name = "TyreFx"
	add_child(_fx)
	if not (car_id in NO_EXHAUST_IDS) and not (car_id in ARMORED_IDS):   # the Nissan and the armored truck have NO exhaust at all: no stub pipes, no glowing tips, no sparks, no backfire flames / pops (_exh stays null)
		_exh = ExhaustFxScript.new()   # exhaust sparks + backfire (vehicles/ExhaustFx.gd)
		_exh.name = "ExhaustFx"
		add_child(_exh)
		var rear_z := _aabb_of(_model).position.z   # the rear end of the fitted model (-Z = back)
		var ex := float(_prof["exh_x"])
		var ey := float(_prof["exh_y"])
		var ez := float(_prof.get("exh_z", 0.03))   # how far the pipe mouth sits in front of the rear end (m)
		var tips: Array[Vector3] = [Vector3(ex, ey, rear_z + ez), Vector3(-ex, ey, rear_z + ez)]
		if _prof.has("exh_x2"):   # a car with 4 tailpipes (2 each side)
			var ex2 := float(_prof["exh_x2"])
			tips.append(Vector3(ex2, ey, rear_z + ez))
			tips.append(Vector3(-ex2, ey, rear_z + ez))
		_exh.setup(tips)
		if _dmg != null:
			_dmg.attach_to_body(_exh)   # pipes + flames lean and bounce with the body
		# the muffler mesh itself glows when it pops a lot (found by name; a glb without one gets glowing pipe stubs at the tips)
		var exh_meshes: Array = []
		for n in _model.find_children("*", "MeshInstance3D", true, false):
			if String(n.name).to_lower().contains("exhaust"):
				exh_meshes.append(n)
		if exh_meshes.is_empty():
			if not bool(_prof.get("model_exhaust", false)):   # the glb has its own pipes (under another node name): no generated stubs
				_exh.add_tip_tubes(float(_prof.get("exh_r", 0.045)))
		else:
			_exh.set_glow_meshes(exh_meshes)
		_gbx.shifted.connect(_exh.on_shift)   # sparks + a bang between every gear and the next
	if car_id in ARMORED_IDS:
		_turret = ArmoredTurretScript.new()
		_turret.name = "ArmoredTurret"
		_turret.set("car", self)
		add_child(_turret)
	if show_debug:
		_debug_overlay(_model.scale.x)
	if show_markers:
		_marker(handle_pos, Color.RED)
		_marker(seat_hips, Color.GREEN)
		_marker(wheel_center, Color.BLUE)
	add_to_group("cars")   # world/LanNet.gd syncs every car of this group (بعد اكتمال البناء فقط)
	set_meta("built", true)


## SECTION 8: PlateText.apply writes the plate text on nodes named LicensePlate_*: a glb without them (Audi RS6) gets a rear node here (glb metres, the model is scaled afterwards)
func _add_missing_plates() -> void:
	if _model == null or not _prof.has("plate_rear") or _model.find_child("LicensePlate_*", true, false) != null:
		return
	var n := Node3D.new()
	n.name = "LicensePlate_Rear"
	var k := float(_prof.get("plate_scale", 1.0))   # the label layout is made for a 0.40 x 0.20 m plate
	n.transform = Transform3D(Basis(Vector3.UP, PI).scaled(Vector3(k, k, k)), _prof["plate_rear"] as Vector3)   # the text faces -Z (the back of the car)
	_model.add_child(n)


func _apply_profile() -> void:
	_prof = PROFILES.get(car_id, PROFILES["bmw"])
	real_wheelbase = float(_prof["wheelbase"])
	real_length = float(_prof["length"])
	half_track = float(_prof["half_track"])
	front_yaw_fix = float(_prof["yaw_fix"])
	awd_ok = bool(_prof["awd"])
	handle_pos = _prof["handle"]
	seat_hips = _prof["hips"]
	wheel_center = _prof["wheel"]
	_whl_r = float(_prof["tyre_r"])
	WHEEL_R = float(_prof.get("wheel_r", 0.34 * SIZE_MULT))
	p_mass = float(_prof.get("mass", MASS))
	p_launch = float(_prof.get("launch", LAUNCH_FORCE))
	p_power = float(_prof.get("power", ENGINE_POWER))
	p_max_speed = float(_prof.get("max_speed", MAX_SPEED))
	p_brake = float(_prof.get("brake", BRAKE_FORCE))
	p_reverse = float(_prof.get("reverse", REVERSE_FORCE))
	p_drag = float(_prof.get("drag", 0.3))
	p_downforce = float(_prof.get("downforce", DOWNFORCE))
	p_crr = float(_prof.get("crr", 0.013))
	p_drive = String(_prof.get("drive", "rwd"))
	p_awd_front = float(_prof.get("awd_front", AWD_FRONT))
	p_awd_always = bool(_prof.get("awd_always", false))
	p_grip_f = float(_prof.get("grip_f", GRIP_FRONT))
	p_grip_r = float(_prof.get("grip_r", GRIP_REAR))
	p_soft_grip = float(_prof.get("soft_grip", 1.0))
	p_soft_roll = float(_prof.get("soft_roll", 1.0))
	p_abs = bool(_prof.get("abs", true))
	p_lsd = float(_prof.get("lsd", Drivetrain.LSD_DEFAULT))
	p_brake_bias = float(_prof.get("brake_bias", Drivetrain.BRAKE_FRONT_BIAS))
	p_aero_front = float(_prof.get("aero_front", AeroModel.FRONT_SHARE))
	p_roll_f = float(_prof.get("roll_f", 0.66))
	p_roll_r = float(_prof.get("roll_r", 0.74))
	p_stiff = float(_prof.get("stiff", 1.0))
	p_arb = float(_prof.get("arb", 1.0))
	p_tq = _prof.get("torque", p_tq)
	p_tq_norm = CarPerfScript.torque_norm(p_tq)
	p_spring_len = float(_prof.get("spring_len", SPRING_LEN))
	p_belly_y = float(_prof.get("belly_y", 0.30))
	p_com_y = float(_prof.get("com_y", 0.32 * SIZE_MULT))
	p_k = p_mass / MASS * p_stiff   # (stiffer springs also sit lower under the same weight: CarCollision uses the same p_k for the ride height)
	p_cam_dh = float(_prof.get("cam_dh", 0.0))
	p_foot_y = float(_prof.get("foot_y", FOOT_FLOOR_Y))
	p_eye = _prof.get("eye", Vector3.ZERO)


func _marker(p: Vector3, c: Color) -> void:
	var m := MeshInstance3D.new()
	var sp := SphereMesh.new()
	sp.radius = 0.04
	sp.height = 0.08
	m.mesh = sp
	var mat := StandardMaterial3D.new()
	mat.albedo_color = c
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.material_override = mat
	m.position = p
	add_child(m)


## the side mirrors are own nodes next to the doors: hang each one on its front door (after the hinge was measured) so it opens with it
func _mirrors_on_doors() -> void:
	var doors: Array[Node] = [_model.find_child("Driver_Door*", true, false), _model.find_child("Passenger_Door", true, false)]
	for nm in ["Part_MirrorL", "Part_MirrorR", "Part_MirrorPX", "Part_MirrorNX"]:
		var m := _model.find_child(nm, true, false) as Node3D
		if m == null:
			continue
		var door := doors[0 if _aabb_of(m).get_center().x > 0.0 else 1] as Node3D
		if door != null and not door.is_ancestor_of(m):
			m.reparent(door, true)
