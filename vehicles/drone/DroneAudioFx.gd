extends "res://vehicles/drone/DroneTracking.gd"


# ---------------------------------------------------------------- sound
func _make_loop(path: String) -> AudioStream:
	if not ResourceLoader.exists(path):
		return null
	var st := ResourceTrace.load_res(path) as AudioStream
	if st is AudioStreamOggVorbis:
		(st as AudioStreamOggVorbis).loop = true
	return st


func _make_player(path: String, unit: float, maxd: float) -> AudioStreamPlayer3D:
	var st := _make_loop(path)
	if st == null:
		return null
	var p := AudioStreamPlayer3D.new()
	p.stream = st
	p.bus = &"SFX" if AudioServer.get_bus_index("SFX") != -1 else &"Master"
	p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	p.unit_size = unit
	p.max_distance = maxd
	p.max_polyphony = 1
	p.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_PHYSICS_STEP   # passing by: the pitch drops as it flies away
	p.volume_db = -80.0
	add_child(p)
	p.play(randf() * maxf(st.get_length(), 0.1))   # random start: two drones never sound in sync
	return p


func _build_audio() -> void:
	_snd_idle = _make_player(SND_IDLE, 7.0, 260.0)
	_snd_fast = _make_player(SND_FAST, 9.0, 300.0)
	_snd_far = _make_player(SND_FAR, 38.0, 900.0)


func _stop_audio() -> void:
	for p in [_snd_idle, _snd_fast, _snd_far]:
		if p != null and is_instance_valid(p):
			p.stop()


## Per rendered frame: how fast / how hard the motors work -> idle <-> fast cross-fade, pitch and volume;
## the distance to the listener (the current camera) -> close layers fade out, a deep, muffled, echoing layer takes over.
func _update_audio(delta: float) -> void:
	if _snd_idle == null and _snd_fast == null and _snd_far == null:
		return
	var cam3 := get_viewport().get_camera_3d()
	var dist := 0.0 if cam3 == null else global_position.distance_to(cam3.global_position)
	var piloted := state == State.PILOT and not _lost
	var target_s := clampf(vel.length() / 22.0, 0.0, 1.0)
	if piloted:
		target_s = maxf(target_s, clampf((thrust_g - 1.0) / (MAX_THRUST_G - 1.0), 0.0, 1.0))
	if strike_active:
		target_s = 1.0
	_snd_s = lerpf(_snd_s, target_s, 1.0 - exp(-1.6 * delta))
	var motor := clampf(_prop_w / 160.0, 0.0, 1.0)   # motors dying (flat battery / lost link): lower and quieter
	var pit := lerpf(0.97, 1.04, _snd_s) * lerpf(0.55, 1.0, motor)
	_snd_pitch = lerpf(_snd_pitch, pit, 1.0 - exp(-2.0 * delta))
	var vol := lerpf(0.88, 1.0, _snd_s) * motor
	var g_idle := cos(_snd_s * PI * 0.5)    # equal-power cross-fade: constant loudness while the layers swap
	var g_fast := sin(_snd_s * PI * 0.5)
	var near_w := 1.0 - smoothstep(SND_FAR_START, SND_NEAR_END, dist)
	var far_w := smoothstep(SND_FAR_START * 0.6, SND_NEAR_END * 0.8, dist)
	var cut := lerpf(16000.0, 1700.0, smoothstep(15.0, 170.0, dist))   # the air eats the high frequencies with distance
	if _snd_idle != null:
		_snd_idle.volume_db = linear_to_db(maxf(g_idle * near_w * vol, 0.0001)) - 2.0
		_snd_idle.pitch_scale = _snd_pitch
		_snd_idle.attenuation_filter_cutoff_hz = cut
	if _snd_fast != null:
		_snd_fast.volume_db = linear_to_db(maxf(g_fast * near_w * vol, 0.0001)) - 1.0
		_snd_fast.pitch_scale = _snd_pitch * 0.98
		_snd_fast.attenuation_filter_cutoff_hz = cut
	if _snd_far != null:
		_snd_far.volume_db = linear_to_db(maxf(far_w * vol, 0.0001)) + 3.0
		_snd_far.pitch_scale = _snd_pitch * lerpf(0.95, 0.88, far_w)   # deeper the further it is


## After piloting: the body turns upright again (keeps its heading) before the normal hover / follow code orients it.
func _level_out(delta: float) -> void:
	var fwd := -global_transform.basis.z
	fwd.y = 0.0
	if fwd.length() < 0.1:
		fwd = global_transform.basis.y
		fwd.y = 0.0
	if fwd.length() < 0.1:
		fwd = Vector3.FORWARD
	var target := Basis.looking_at(fwd.normalized(), Vector3.UP)
	var nb := global_transform.basis.orthonormalized().slerp(target, 1.0 - exp(-7.0 * delta))
	global_transform = Transform3D(nb.orthonormalized(), global_position)
	if nb.y.dot(Vector3.UP) > 0.9995:
		_leveling = false
		rotation.x = 0.0
		rotation.z = 0.0


# ---------------------------------------------------------------- propellers (visual, per rendered frame)
func _build_props() -> void:
	var blade_mat := StandardMaterial3D.new()
	blade_mat.albedo_color = Color(0.06, 0.06, 0.07)
	blade_mat.roughness = 0.6
	var disc_mat := StandardMaterial3D.new()
	disc_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	disc_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	disc_mat.albedo_color = Color(0.75, 0.8, 0.85, 0.0)
	disc_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var blade_mesh := BoxMesh.new()
	blade_mesh.size = Vector3(PROP_R, 0.012, 0.05)
	var disc_mesh := CylinderMesh.new()
	disc_mesh.top_radius = PROP_R
	disc_mesh.bottom_radius = PROP_R
	disc_mesh.height = 0.004
	disc_mesh.radial_segments = 24
	disc_mesh.rings = 1
	for i in PROP_POS.size():
		var hub := Node3D.new()
		hub.position = PROP_POS[i]
		_tilt.add_child(hub)
		var blades := Node3D.new()
		hub.add_child(blades)
		for k in 3:
			var arm := Node3D.new()
			arm.rotation.y = TAU * float(k) / 3.0
			blades.add_child(arm)
			var mi := MeshInstance3D.new()
			mi.mesh = blade_mesh
			mi.material_override = blade_mat
			mi.position = Vector3(PROP_R * 0.5, 0.0, 0.0)
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			arm.add_child(mi)
		var disc := MeshInstance3D.new()
		disc.mesh = disc_mesh
		disc.material_override = disc_mat.duplicate()
		disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		hub.add_child(disc)
		_props.append({"hub": hub, "blades": blades, "disc": disc, "dir": 1.0 if (i == 0 or i == 3) else -1.0})


func _process(delta: float) -> void:
	_update_audio(delta)
	if _props.is_empty():
		return
	if state != State.PILOT:
		_prop_w = lerpf(_prop_w, 260.0, 1.0 - exp(-3.0 * delta))
	_prop_ang = fmod(_prop_ang + _prop_w * delta, TAU * 100.0)
	var fast := _prop_w > PROP_BLADE_RPM_LIMIT
	var a := clampf((_prop_w - 30.0) / 160.0, 0.0, 1.0) * 0.30
	for pr in _props:
		var blades: Node3D = pr["blades"]
		blades.visible = not fast
		blades.rotation.y = _prop_ang * float(pr["dir"])
		var disc: MeshInstance3D = pr["disc"]
		disc.visible = a > 0.01
		if disc.visible:
			(disc.material_override as StandardMaterial3D).albedo_color.a = a
