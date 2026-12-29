extends "res://ui/settings/SettingsApi.gd"


func _ready() -> void:
	layer = 129
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_to_group("settings_screen")
	GS.ensure_loaded()
	_build_overlays()
	_build_ui()
	_root.visible = false
	_root.process_mode = Node.PROCESS_MODE_DISABLED   # closed = nothing inside runs
	GS.apply(get_tree())
	_apply_overlays()
	# the player / touch HUD may finish their own _ready after us: apply again one frame later
	await get_tree().process_frame
	GS.apply(get_tree())


func _exit_tree() -> void:
	if _disabled_3d:
		get_tree().root.disable_3d = false


# ------------------------------------------------------------------ public API
func is_open() -> bool:
	return _open


func open(tab: String = "graphics") -> void:
	if _open:
		return
	_open = true
	_root.process_mode = Node.PROCESS_MODE_INHERIT
	_root.visible = true
	_lock_game(true)
	_skip_anim = true
	_select_tab(tab)
	_skip_anim = false
	_refresh_all()
	# the world behind a full-screen menu is hidden anyway: stop drawing it (the preview draws its own copy)
	get_tree().root.disable_3d = true
	_disabled_3d = true
	_root.modulate.a = 0.0
	_root.position.y = 28.0
	var tw := create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(_root, "modulate:a", 1.0, 0.22)
	tw.tween_property(_root, "position:y", 0.0, 0.22)
	opened.emit()


func close() -> void:
	if not _open:
		return
	_open = false
	_root.visible = false
	_root.process_mode = Node.PROCESS_MODE_DISABLED
	# the live preview shares the game world: it used to keep drawing it EVERY frame after the settings were closed
	if _preview_view != null:
		_preview_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_t_index = -1
	_t_mode = 0
	_fling = 0.0
	_lock_game(false)
	_flush_save()
	if _disabled_3d:
		get_tree().root.disable_3d = false
		_disabled_3d = false
	GS.apply(get_tree())
	closed.emit()


func _unhandled_input(event: InputEvent) -> void:
	if _open and event.is_action_pressed("ui_cancel"):
		GS.back_frame = Engine.get_process_frames()
		UiSfx.play(get_tree(), UiSfx.BACK)
		close()
		get_viewport().set_input_as_handled()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST and _open:
		GS.back_frame = Engine.get_process_frames()
		close()


func _process(delta: float) -> void:
	# scroll inertia after a finger swipe
	if _fling_scroll != null and is_instance_valid(_fling_scroll) and absf(_fling) > 25.0:
		_fling_scroll.scroll_vertical += int(_fling * delta)
		_fling *= exp(-5.0 * delta)
	else:
		_fling = 0.0
	# debounced save
	if _dirty_time >= 0.0:
		_dirty_time += delta
		if _dirty_time > 0.6:
			_flush_save()
	if _reset_armed > 0.0:
		_reset_armed -= delta
		if _reset_armed <= 0.0 and _reset_button != null:
			_reset_button.text = "استعادة الإعدادات الافتراضية"
			_style_reset(false)
	if _fps_label != null and _fps_layer.visible:
		var gov: Node = get_tree().get_first_node_in_group("frame_governor")
		if gov != null and gov.has_method("stats_data"):
			var d: Dictionary = gov.call("stats_data")
			if not d.is_empty() and d != _fps_shown:
				_fps_shown = d
				(_fps_label as FpsPanel).set_data(d)
				_fps_vp.render_target_update_mode = SubViewport.UPDATE_ONCE   # repaint the picture 2x/s only
	_update_dynamic_resolution(delta)
	if _open and _current_tab == "graphics":
		_update_preview(delta)


# ------------------------------------------------------------------ overlays (FPS, vignette, dynamic resolution)
func _build_overlays() -> void:
	_vignette_layer = CanvasLayer.new()
	_vignette_layer.layer = 5 # under the HUD (10) and the death screen (50)
	add_child(_vignette_layer)
	_vignette_rect = TextureRect.new()
	_vignette_rect.texture = _bake_vignette()   # a small picture stretched over the screen (was a full-screen shader)
	_vignette_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_vignette_rect.stretch_mode = TextureRect.STRETCH_SCALE
	_vignette_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_vignette_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vignette_layer.add_child(_vignette_rect)
	_cine = CinematicFilter.new()
	add_child(_cine)
	add_child(preload("res://ui/AdminKillPanel.gd").new())

	_fps_layer = CanvasLayer.new()
	_fps_layer.layer = 140
	add_child(_fps_layer)
	_fps_label = FpsPanel.new()
	# The panel (boxes, icons, ~30 texts) is painted into its own picture; the screen draws one quad.
	_fps_vp = SubViewport.new()
	_fps_vp.disable_3d = true
	_fps_vp.transparent_bg = true
	_fps_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_fps_layer.add_child(_fps_vp)
	_fps_vp.add_child(_fps_label)
	_fps_vp.size = Vector2i(_fps_label.custom_minimum_size.ceil())
	var pic := TextureRect.new()
	pic.texture = _fps_vp.get_texture()
	pic.position = Vector2(112, 6)
	pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var pm := ShaderMaterial.new()
	pm.shader = preload("res://ui/baked_ui.gdshader")
	pic.material = pm
	_fps_layer.add_child(pic)


static func _bake_vignette() -> ImageTexture:
	var img := Image.create(160, 90, false, Image.FORMAT_RGBA8)
	for y in 90:
		for x in 160:
			var uv := Vector2((x + 0.5) / 160.0 - 0.5, (y + 0.5) / 90.0 - 0.5)
			img.set_pixel(x, y, Color(0, 0, 0, smoothstep(0.22, 1.0, uv.length_squared() * 1.9)))
	return SafeTex.from_image(img)


func _apply_overlays() -> void:
	_fps_layer.visible = bool(GS.get_value("show_fps"))
	var v: float = float(GS.get_value("vignette"))
	_vignette_rect.visible = v > 0.01
	_vignette_rect.modulate.a = v
	if _cine != null:
		_cine.set_base(float(GS.get_value("cinematic")))


## Lowers the 3D render scale when the frame rate drops below the target and raises it again when there is headroom.
## The step grows with how far the frame rate is below the target (a phone at 15 FPS needs a big cut at once, not 0.05 per second),
## the floor is 0.4, and the check runs twice a second. Going up again is slow and careful so the picture does not pump.
var _cpu_ema: float = 0.0   # smoothed ms per frame spent in scripts + physics (Performance.TIME_PROCESS / TIME_PHYSICS_PROCESS)


func _update_dynamic_resolution(delta: float) -> void:
	if not bool(GS.get_value("dynamic_res")):
		if _dyn_scale < 0.999 and not _open:
			_dyn_scale = 1.0
		return
	# One frame is too noisy to judge (the log showed 20-230 ms swings): smooth it over ~1 s.
	var cpu_now: float = (Performance.get_monitor(Performance.TIME_PROCESS) + Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)) * 1000.0
	_cpu_ema = lerpf(_cpu_ema, minf(cpu_now, 250.0), 0.04)
	_dyn_timer += delta
	if _dyn_timer < 0.5:
		return
	_dyn_timer = 0.0
	var target: float = float(GS.get_value("dynamic_target_fps"))
	var cap: int = int(GS.get_value("fps_limit"))
	if cap > 0:
		target = minf(target, float(cap))   # a 30 FPS cap can never reach a 60 FPS target: do not shrink the picture for nothing
	var fps: float = Engine.get_frames_per_second()
	var gov: Node = get_tree().get_first_node_in_group("frame_governor")
	if gov != null and gov.has_method("stats_data"):
		var dd: Dictionary = gov.call("stats_data")
		if not dd.is_empty():
			fps = float(dd["fps_real"])   # the real speed: the shown FPS is snapped by VSync (60/30/20) and made this loop shrink the picture forever
	var base: float = float(GS.eff("render_scale"))   # eff: CrashGuard may hold the resolution lower than the setting (low memory / ramp)
	var cur: float = get_tree().root.scaling_3d_scale
	# CPU-bound (scripts + physics take most of the frame, e.g. a police chase): a smaller picture saves NOTHING there. The live log showed the scale
	# falling to 0.40 with only 100-250 draw calls while scripts took 50-230 ms: a blurry picture and the same low FPS. So the scale is not cut then.
	var cpu_bound: bool = _cpu_ema > 1000.0 / maxf(fps, 1.0) * 0.55
	if cpu_bound and fps < target - 1.0:
		if cur < base:
			cur = minf(base, cur + 0.04)   # take back what an earlier GPU-bound moment took
	elif fps < target - 6.0:
		var deficit: float = clampf((target - fps) / target, 0.0, 1.0)   # 0 .. 1
		# Far below the target (e.g. 15 of 30 FPS) a smaller picture hardly helps: much of the cost does not depend on the resolution
		# (HUD, sky, vertices, upscaler) and the frame rate moves in steps with the screen refresh (60/30/20/15). Do not shrink below 0.55 then.
		var floor_scale: float = 0.55 if fps < target * 0.6 else 0.4
		# never RAISE the scale on the way down (the old maxf(0.55, ...) turned a base scale of 0.4 into 0.55 whenever FPS < 60% of the target = more GPU load)
		cur = minf(cur, maxf(floor_scale, cur - (0.04 + 0.12 * deficit)))
	elif fps > target - 1.0 and cur < base:
		cur = minf(base, cur + 0.02)
	if not is_equal_approx(cur, get_tree().root.scaling_3d_scale):
		get_tree().root.scaling_3d_mode = GS.upscale_mode_for(cur)
		get_tree().root.scaling_3d_scale = cur
	_dyn_scale = cur


## Implemented in SettingsLayout.gd (declared here so this script compiles).
func _style_reset(_armed: bool) -> void:
	pass
