extends "res://player/parts/PlayerSpawn.gd"


func _unhandled_input(event: InputEvent) -> void:
	if OS.is_debug_build() and event is InputEventKey and event.pressed and not event.echo:
		var key_event := event as InputEventKey
		if key_event.physical_keycode == KEY_F1:
			take_damage(25.0, -global_basis.z)
		elif key_event.physical_keycode == KEY_F2:
			health.kill(-global_basis.z)
		elif key_event.physical_keycode == KEY_F3:
			respawn()
	if _intro_active:   # the cinematic: any tap / click / key skips it (after 0.8 s)
		if _intro_playing and not false and Time.get_ticks_msec() >= _intro_skip_at:
			if (event is InputEventScreenTouch and event.pressed) or (event is InputEventMouseButton and event.pressed) \
					or (event is InputEventKey and event.pressed and not event.echo):
				_intro_skip = true
		return
	if _dead or _knocked:
		return
	if controls_locked:
		if _drive_cam_fresh():   # driving: the mouse can still turn the camera
			if event is InputEventMouseButton and event.pressed and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
				Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
			elif event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
				_apply_look(event.relative * mouse_sensitivity)
		return
	if event.is_action_pressed("camera_toggle"):
		toggle_camera()
	elif event.is_action_pressed("crouch"):
		if _move_sys == null or not (_move_sys.try_slide() or _move_sys.try_cover()):   # sprinting + crouch = slide; weapon + wall ahead = cover
			set_crouched(not _is_crouched)
	elif event.is_action_pressed("ui_cancel"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseButton and event.pressed and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_apply_look(event.relative * mouse_sensitivity)


func _apply_look(delta: Vector2) -> void:
	# The camera orbits on its own; the player body is never rotated by looking around.
	delta *= lerpf(1.0, AIM_LOOK_SCALE, _aim_ease) # finer aiming while zoomed
	delta /= lerpf(1.0, sqrt(maxf(scope_zoom, 1.0)), scope_ease)
	if _drive_cam_fresh():
		_dc_look_t = Time.get_ticks_msec()   # the car camera stops re-centring while you look around
	_camera_yaw = wrapf(_camera_yaw - delta.x, -PI, PI)
	_pitch = clampf(_pitch - (-delta.y if invert_look_y else delta.y), -1.25, 1.15)
	camera_pivot.rotation = Vector3(_pitch, _camera_yaw, 0.0)


func toggle_camera() -> void:
	# Cycles through CAMERA_MODES (close, far behind, high, top-down, low cinematic, first person).
	if _camera_transition_active or _dead or _knocked:
		return
	set_camera_mode((_camera_mode + 1) % CAMERA_MODES.size())


func set_camera_mode(index: int) -> void:
	if _camera_transition_active or _dead or _knocked:
		return
	_camera_mode = clampi(index, 0, CAMERA_MODES.size() - 1)
	_refresh_camera_mode_values()
	_first_person = bool(CAMERA_MODES[_camera_mode]["fp"])
	_show_camera_mode_name(String(CAMERA_MODES[_camera_mode]["name"]))
	_camera_transition_active = true
	_run_camera_transition()


## Copies the current mode's distance / height / shoulder into the values the camera code uses.
func _refresh_camera_mode_values() -> void:
	var mode: Dictionary = CAMERA_MODES[_camera_mode]
	if bool(mode["base"]):
		_cam_distance = third_person_distance * camera_distance_scale
		_cam_height = third_person_height
		_cam_shoulder = third_person_shoulder_offset
	elif not bool(mode["fp"]):
		_cam_distance = float(mode["distance"]) * camera_distance_scale
		_cam_height = float(mode["height"])
		_cam_shoulder = float(mode["shoulder"])


## Called by the settings screen after camera_distance_scale changed.
func apply_camera_distance_scale() -> void:
	_refresh_camera_mode_values()
	if not _first_person and not _dead and not _knocked:
		_target_spring_length = _cam_distance


func _show_camera_mode_name(text: String) -> void:
	var layer: Node = get_node_or_null("CameraTransitionLayer")
	if layer == null:
		return
	if _cam_mode_label == null or not is_instance_valid(_cam_mode_label):
		_cam_mode_label = Label.new()
		_cam_mode_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_cam_mode_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
		_cam_mode_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
		_cam_mode_label.offset_top = 64.0
		_cam_mode_label.add_theme_font_size_override("font_size", 26)
		_cam_mode_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
		_cam_mode_label.add_theme_constant_override("outline_size", 7)
		layer.add_child(_cam_mode_label)
	_cam_mode_label.text = "الكاميرا: " + text
	_cam_mode_label.modulate.a = 1.0
	if _cam_mode_tween != null and _cam_mode_tween.is_valid():
		_cam_mode_tween.kill()
	_cam_mode_tween = create_tween()
	_cam_mode_tween.tween_interval(1.1)
	_cam_mode_tween.tween_property(_cam_mode_label, "modulate:a", 0.0, 0.5)


func _setup_camera_blur() -> void:
	var shader := ResourceTrace.load_res("res://ui/camera_transition_blur.gdshader") as Shader
	if shader == null:
		push_warning("Camera transition shader could not be loaded.")
		return

	var overlay_layer := CanvasLayer.new()
	overlay_layer.name = "CameraTransitionLayer"
	overlay_layer.layer = 100
	add_child(overlay_layer)

	_camera_blur_rect = ColorRect.new()
	_camera_blur_rect.name = "CameraBlurOverlay"
	_camera_blur_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_camera_blur_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_camera_blur_rect.color = Color.WHITE
	_camera_blur_material = ShaderMaterial.new()
	_camera_blur_material.shader = shader
	_camera_blur_material.set_shader_parameter("blur_amount", 0.0)
	_camera_blur_rect.material = _camera_blur_material
	# PERFORMANCE: this rect covers the whole screen and its shader reads the screen texture (9 taps). A visible rect makes the GPU
	# copy the screen and run the shader on every pixel EVERY frame, even at blur_amount 0 (it draws nothing). On Mali (tile GPU)
	# that copy also breaks the render pass. So it stays hidden and is only shown while a camera transition is blurring (_set_camera_blur).
	_camera_blur_rect.visible = false
	overlay_layer.add_child(_camera_blur_rect)


func _run_camera_transition() -> void:
	if _camera_blur_material == null:
		visual_root.visible = true
		_configure_camera(false)
		await _wait_for_camera_transition()
		_camera_transition_active = false
		return

	var blur_in := create_tween()
	blur_in.tween_method(_set_camera_blur, 0.0, 1.0, 0.18)
	await blur_in.finished

	visual_root.visible = true # the body stays visible in first person; only the head is hidden (see _update_pose_layers)
	_configure_camera(false)
	await _wait_for_camera_transition()

	var blur_out := create_tween()
	blur_out.tween_method(_set_camera_blur, 1.0, 0.0, 0.24)
	await blur_out.finished
	_camera_transition_active = false


func _set_camera_blur(value: float) -> void:
	if _camera_blur_material != null:
		var amount: float = clampf(value, 0.0, 1.0)
		if _camera_blur_rect != null and is_instance_valid(_camera_blur_rect):
			_camera_blur_rect.visible = amount > 0.005   # hidden when there is nothing to blur: no full-screen pass
		_camera_blur_material.set_shader_parameter("blur_amount", amount)


func _wait_for_camera_transition() -> void:
	var started_at := Time.get_ticks_msec()
	while is_inside_tree():
		var length_ready := absf(spring_arm.spring_length - _target_spring_length) <= 0.025
		var height_ready := absf(_pivot_base_y - _camera_target_height()) <= 0.015
		if length_ready and height_ready:
			break
		if Time.get_ticks_msec() - started_at >= 1800:
			break
		await get_tree().process_frame


func _configure_camera(instant: bool) -> void:
	_target_spring_length = 0.0 if _first_person else _cam_distance
	if not instant:
		var mode_pitch: float = float(CAMERA_MODES[_camera_mode].get("pitch", third_person_start_pitch))
		_pitch = mode_pitch # the new mode's viewing angle (applied while the transition blur covers the screen)
		camera_pivot.rotation = Vector3(_pitch, _camera_yaw, 0.0)
	if instant:
		spring_arm.spring_length = _target_spring_length
		_pivot_base_y = _camera_target_height()
		camera_pivot.position.y = _pivot_base_y
		spring_arm.position = Vector3(0.0 if _first_person else _cam_shoulder, 0.0, -FIRST_PERSON_CAMERA_FORWARD if _first_person else 0.0)
		visual_root.visible = true


func _camera_target_height() -> float:
	if _is_crouched:
		return crouch_camera_height * PLAYER_SIZE_MULT
	return (first_person_height if _first_person else lerpf(_cam_height, first_person_height, scope_ease)) * PLAYER_SIZE_MULT


func set_crouched(value: bool) -> void:
	if _rolling or value == _is_crouched or _standing_shape == null:
		return # the roll shrinks and restores the capsule itself
	var current_shape := collision_shape.shape as CapsuleShape3D
	if current_shape == null:
		return
	if value:
		_is_crouched = true
		current_shape.height = maxf(current_shape.radius * 2.0, minf(_standing_capsule_height, 1.15 * PLAYER_SIZE_MULT))
		collision_shape.position.y = _standing_capsule_position - (_standing_capsule_height - current_shape.height) * 0.5
		return

	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = _standing_shape
	query.transform = global_transform * Transform3D(Basis.IDENTITY, Vector3.UP * _standing_capsule_position)
	query.margin = 0.0
	query.exclude = [get_rid()]
	query.collision_mask = collision_mask
	query.collide_with_areas = false
	query.collide_with_bodies = true
	if not get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty():
		return
	_is_crouched = false
	current_shape.height = _standing_capsule_height
	collision_shape.position.y = _standing_capsule_position
