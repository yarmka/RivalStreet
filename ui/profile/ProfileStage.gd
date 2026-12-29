extends "res://ui/profile/ProfileActions.gd"


# ───────────────────────────── المشهد ثلاثي الأبعاد (الكراج) ─────────────────────────────

func _build_stage() -> void:
	var container := SubViewportContainer.new()
	container.stretch = true
	container.mouse_filter = Control.MOUSE_FILTER_STOP
	container.gui_input.connect(_on_stage_input)
	container.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(container)
	_stage_vp = SubViewport.new()
	_stage_vp.own_world_3d = true
	_stage_vp.msaa_3d = Viewport.MSAA_DISABLED   # MSAA ثقيل على الجوال
	_stage_vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
	_stage_vp.scaling_3d_scale = 0.75
	_stage_vp.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	container.add_child(_stage_vp)

	_stage = GarageStage.new()
	_stage.debug_keys = false # مفاتيح 1/2 للاختبار تتعارض مع كتابة الاسم
	_stage_vp.add_child(_stage)
	if is_instance_valid(_stage.character):
		_char_base_yaw = _stage.character.rotation.y


func _build_avatar_viewport() -> void:
	# كاميرا قريبة على الرأس تشارك نفس عالم المجسم
	_avatar_vp = SubViewport.new()
	_avatar_vp.own_world_3d = false
	_avatar_vp.world_3d = _stage_vp.world_3d
	_avatar_vp.msaa_3d = Viewport.MSAA_DISABLED
	# كان يرسم المشهد كامل مرة ثانية كل إطار فقط لأيقونة الرأس -> الآن يُرسم مرة واحدة
	_avatar_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var cam := Camera3D.new()
	cam.fov = 26.0
	cam.far = 60.0
	var aenv := Environment.new()
	aenv.background_mode = Environment.BG_COLOR
	aenv.background_color = Color(0.03, 0.16, 0.34)
	aenv.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	aenv.ambient_light_color = Color(0.55, 0.65, 0.85)
	aenv.ambient_light_energy = 0.4
	aenv.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	aenv.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	cam.environment = aenv
	_avatar_vp.add_child(cam)
	# الكاميرا تنظر لرأس الشخصية أينما وُضعت في الكراج، من الجهة التي تواجهها
	var head := Vector3(0, 1.88, 0)
	var fwd := Vector3(0, 0, 1)
	if _stage != null and is_instance_valid(_stage.character):
		head += _stage.character.global_position
		fwd = Vector3(sin(_char_base_yaw), 0.0, cos(_char_base_yaw))
	var cam_pos := head + fwd * 1.45 + Vector3(0, 0.05, 0)
	cam.transform = Transform3D(Basis.looking_at(head - cam_pos, Vector3.UP), cam_pos)
	cam.current = true


func _flat_pick_button(t: String) -> Button:
	var b := Button.new()
	b.text = t
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_override("font", _font)
	b.add_theme_font_size_override("font_size", maxi(10, int(22 * _k)))
	b.add_theme_stylebox_override("normal", _style(Color(0.03, 0.2, 0.3, 0.95), 12, CYAN, 1.5))
	b.add_theme_stylebox_override("hover", _style(Color(0.05, 0.3, 0.42, 0.95), 12, CYAN, 1.5))
	b.add_theme_stylebox_override("pressed", _style(Color(0.02, 0.15, 0.22, 0.95), 12, CYAN, 1.5))
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	return b


func _refresh_picture() -> void:
	if _pic != null:
		PP.load_profile()
		_pic.texture = PP.avatar
		var has_pic: bool = PP.avatar != null
		if _pic_clip != null:
			_pic_clip.visible = has_pic
		if _avc != null:
			_avc.visible = not has_pic
		if not has_pic:
			_avatar_snapshot()


func _avatar_snapshot() -> void:
	if _avatar_vp == null or not is_inside_tree():
		return
	await get_tree().create_timer(0.6).timeout
	if is_instance_valid(_avatar_vp):
		_avatar_vp.render_target_update_mode = SubViewport.UPDATE_ONCE


func _pick_picture() -> void:
	if _file_dialog == null:
		_file_dialog = FileDialog.new()
		_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_file_dialog.use_native_dialog = true
		_file_dialog.title = "اختر صورة"
		_file_dialog.filters = PackedStringArray(["*.png, *.jpg, *.jpeg, *.webp ; Images"])
		_file_dialog.process_mode = Node.PROCESS_MODE_ALWAYS
		_file_dialog.file_selected.connect(func(path: String):
			if PP.set_avatar_from_path(path):
				_refresh_picture()
				_show_toast("تم حفظ الصورة")
			else:
				_show_toast("تعذر قراءة الصورة"))
		add_child(_file_dialog)
	_file_dialog.popup_centered_ratio(0.8)
