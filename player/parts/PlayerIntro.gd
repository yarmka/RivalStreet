extends "res://player/parts/PlayerHealth.gd"


# ───────────────────────────── map-entry cinematic ─────────────────────────────
## Step 1, called by the main menu while the loading screen is still up: the camera is already high above the city,
## the player is locked and cannot be hurt. Works the same alone and in multiplayer (every player sees his own intro).
func begin_map_intro() -> void:
	if is_puppet or _intro_active:
		return
	_intro_active = true
	_intro_playing = false
	_intro_skip = false
	set_lock(&"intro", true)
	if health != null:
		health.invulnerable = true
	_intro_cam = Camera3D.new()
	_intro_cam.name = "IntroCamera"
	_intro_cam.top_level = true
	_intro_cam.near = 0.5
	_intro_cam.far = maxf(camera.far, 1500.0)
	_intro_cam.fov = INTRO_FOV
	add_child(_intro_cam)
	var aim: Vector3 = global_position
	var c: Variant = SpawnPoints.center(get_tree())
	if c is Vector3:
		aim = c as Vector3
	aim.y = 0.0
	var pos: Vector3 = aim + Vector3(0.0, INTRO_HEIGHT, INTRO_BACK)
	if false:
		pos = aim + Vector3(0.0, INTRO_FPS_HEIGHT, INTRO_FPS_BACK)
	_intro_cam.global_transform = Transform3D(Basis.looking_at(aim - pos, Vector3.UP), pos)
	_intro_cam.make_current()
	_build_intro_bars()
	get_tree().call_group("cinematic_filter", "intro_begin")   # black screen + the strongest cinematic look (ui/CinematicFilter.gd)


func is_intro_active() -> bool:
	return _intro_active


## Step 2, called when the loading screen has faded out: about a second of the aerial view, then the camera flies down and
## lands exactly on the player's own camera. Awaitable; emits intro_finished at the end.
func play_map_intro() -> void:
	if not _intro_active or _intro_playing:
		return
	_intro_playing = true
	_intro_skip_at = Time.get_ticks_msec() + 800
	while get_tree().paused:
		await get_tree().process_frame
	var bar_h: float = get_viewport().get_visible_rect().size.y * 0.11
	get_tree().call_group("cinematic_filter", "intro_reveal", 2.0)   # fade in from black
	var bars := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	bars.tween_method(_set_intro_bars, 0.0, bar_h, 1.0).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	# 1) the city from above, with a slow drift forward
	var start: Transform3D = _intro_cam.global_transform
	var t: float = 0.0
	if false:
		pass
	else:
		while t < INTRO_HOLD and not _intro_skip and _intro_active:
			await get_tree().process_frame
			if not is_instance_valid(_intro_cam):
				break
			t += get_process_delta_time()
			var hk: float = clampf(t / INTRO_HOLD, 0.0, 1.0)
			# slow drift forward + a slow turn: the aerial shot is never still
			_intro_cam.global_transform = Transform3D(Basis(Vector3.UP, -0.07 * hk) * start.basis, start.origin + start.basis * Vector3(0.0, 0.0, -20.0) * hk)
	# 2) fly down to the player's camera (its position is read live, so the landing is seamless)
	if is_instance_valid(_intro_cam) and not _intro_skip and _intro_active:
		var from: Transform3D = _intro_cam.global_transform
		var u: float = 0.0
		while u < 1.0 and not _intro_skip and _intro_active:
			await get_tree().process_frame
			if not is_instance_valid(_intro_cam):
				break
			u = minf(1.0, u + get_process_delta_time() / INTRO_FLY)
			var k: float = ease(u, -2.0)
			var goal: Transform3D = camera.global_transform
			var ctrl: Vector3 = goal.origin + Vector3.UP * (from.origin.y - goal.origin.y) * 0.45
			ctrl.x = lerpf(goal.origin.x, from.origin.x, 0.25)
			ctrl.z = lerpf(goal.origin.z, from.origin.z, 0.25)
			var p: Vector3 = from.origin.lerp(ctrl, k).lerp(ctrl.lerp(goal.origin, k), k)   # quadratic Bezier
			var q: Quaternion = Quaternion(from.basis.orthonormalized()).slerp(Quaternion(goal.basis.orthonormalized()), k)
			var bq: Basis = Basis(q)
			bq = bq.rotated(bq.z, sin(k * PI) * 0.11)   # a slow roll in the middle of the dive (zero at both ends)
			_intro_cam.global_transform = Transform3D(bq, p)
			_intro_cam.fov = lerpf(INTRO_FOV, camera.fov, k) + sin(k * PI) * 5.0   # a little lens push in the middle
	_finish_intro()


## نقطة للكاميرا السينمائية بدون جدار بينها وبين look (شعاع من look؛ لو ضرب جدار نقرّب الكاميرا قبله).
func _intro_clear_cam(look: Vector3, want: Vector3) -> Vector3:
	var q := PhysicsRayQueryParameters3D.create(look, want, 1, [get_rid()])
	var hit: Dictionary = get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return want
	var h: Vector3 = hit["position"]
	var back: Vector3 = look - h
	return h + (back.normalized() * 0.7 if back.length() > 0.01 else Vector3.ZERO)


func _intro_glide(goal: Transform3D, dur: float, fov: float) -> void:
	if not _intro_active or not is_instance_valid(_intro_cam):
		return
	var from: Transform3D = _intro_cam.global_transform
	var fov0: float = _intro_cam.fov
	var u: float = 0.0
	while u < 1.0 and _intro_active:
		await get_tree().process_frame
		if not is_instance_valid(_intro_cam):
			return
		u = minf(1.0, u + get_process_delta_time() / dur)
		var k: float = u * u * (3.0 - 2.0 * u)
		var q: Quaternion = Quaternion(from.basis.orthonormalized()).slerp(Quaternion(goal.basis.orthonormalized()), k)
		_intro_cam.global_transform = Transform3D(Basis(q), from.origin.lerp(goal.origin, k))
		_intro_cam.fov = lerpf(fov0, fov, k)


## stands still on the current shot with a very slow push-in
func _intro_hold_cam(sec: float) -> void:
	if not _intro_active or not is_instance_valid(_intro_cam):
		return
	var base: Transform3D = _intro_cam.global_transform
	var t: float = 0.0
	while t < sec and _intro_active:
		await get_tree().process_frame
		if not is_instance_valid(_intro_cam):
			return
		t += get_process_delta_time()
		_intro_cam.global_transform = Transform3D(base.basis, base.origin + base.basis * Vector3(0.0, 0.0, -1.2) * clampf(t / sec, 0.0, 1.0))


func _finish_intro() -> void:
	if not _intro_active:
		return
	_intro_active = false
	_intro_playing = false
	camera.make_current()
	if is_instance_valid(_intro_cam):
		_intro_cam.queue_free()
	_intro_cam = null
	set_lock(&"intro", false)
	_reset_camera_follow()
	get_tree().call_group("cinematic_filter", "intro_end", 2.0)   # the entry look relaxes to the permanent level
	var layer := _intro_layer
	if is_instance_valid(layer):
		var out := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
		out.tween_method(_set_intro_bars, _intro_bar_top.size.y if is_instance_valid(_intro_bar_top) else 0.0, 0.0, 0.9).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		out.tween_callback(layer.queue_free)
	_intro_layer = null
	intro_finished.emit()
	await get_tree().create_timer(1.5).timeout   # a short protection after the landing
	if is_instance_valid(self) and health != null:
		health.invulnerable = false


func _build_intro_bars() -> void:
	_intro_layer = CanvasLayer.new()
	_intro_layer.name = "IntroBars"
	_intro_layer.layer = 99
	add_child(_intro_layer)
	_intro_bar_top = ColorRect.new()
	_intro_bar_top.color = Color.BLACK
	_intro_bar_top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_intro_bar_top.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_intro_bar_bottom = ColorRect.new()
	_intro_bar_bottom.color = Color.BLACK
	_intro_bar_bottom.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_intro_bar_bottom.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	_intro_layer.add_child(_intro_bar_top)
	_intro_layer.add_child(_intro_bar_bottom)
	_set_intro_bars(0.0)


func _set_intro_bars(h: float) -> void:
	if is_instance_valid(_intro_bar_top):
		_intro_bar_top.offset_top = 0.0
		_intro_bar_top.offset_bottom = h
	if is_instance_valid(_intro_bar_bottom):
		_intro_bar_bottom.offset_top = -h
		_intro_bar_bottom.offset_bottom = 0.0
