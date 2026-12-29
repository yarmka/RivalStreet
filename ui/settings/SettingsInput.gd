extends "res://ui/settings/SettingsCore.gd"


# ------------------------------------------------------------------ game lock + touch layer
## While the settings are open the player must not move and the HUD must not react to touches.
func _lock_game(lock: bool) -> void:
	var tc: Node = get_tree().get_first_node_in_group("touch_controls")
	var pl: Node = get_tree().get_first_node_in_group("player")
	if lock:
		if _game_locked:
			return
		_game_locked = true
		_prev_blocked = tc != null and bool(tc.get("input_blocked"))
		if tc != null and tc.has_method("set_input_blocked"):
			tc.call("set_input_blocked", true)
		if pl != null:
			pl.call("set_lock", &"settings", true)
	else:
		if not _game_locked:
			return
		_game_locked = false
		if tc != null and tc.has_method("set_input_blocked"):
			tc.call("set_input_blocked", _prev_blocked)
		if pl != null:
			pl.call("set_lock", &"settings", false)


func _input(event: InputEvent) -> void:
	if not _open or Input.is_emulating_mouse_from_touch():
		return
	var um: Node = get_tree().get_first_node_in_group("update_manager")
	if um != null and bool(um.call("is_screen_open")):
		return   # نافذة التحديث فوق الإعدادات: هي اللي تستلم اللمس
	if event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		if st.pressed:
			_touch_down(st.index, st.position)
		else:
			_touch_up(st.index, st.position)
		get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag:
		var sd := event as InputEventScreenDrag
		_touch_drag(sd.index, sd.position, sd.relative)
		get_viewport().set_input_as_handled()


func _find_at(node: Node, pos: Vector2, hit: Dictionary) -> void:
	if node is CanvasItem and not (node as CanvasItem).visible:
		return
	if node is SubViewportContainer:
		return
	if node is ScrollContainer:
		if not (node as ScrollContainer).get_global_rect().has_point(pos):
			return
		hit["scroll"] = node
	elif node is HSlider:
		if (node as HSlider).get_global_rect().grow_individual(0.0, 14.0, 0.0, 14.0).has_point(pos):
			hit["slider"] = node
	elif node is BaseButton:
		var b := node as BaseButton
		if not b.disabled and b.get_global_rect().has_point(pos):
			hit["button"] = b
	for child in node.get_children():
		_find_at(child, pos, hit)


func _touch_down(index: int, pos: Vector2) -> void:
	if _t_index != -1:
		return
	_fling = 0.0
	var hit: Dictionary = {"slider": null, "button": null, "scroll": null}
	_find_at(_root, pos, hit)
	_t_index = index
	_t_start = pos
	_t_mode = 0
	_t_slider = hit["slider"]
	_t_button = hit["button"]
	_t_scroll = hit["scroll"]
	if _t_scroll != null:
		_t_scroll_from = _t_scroll.scroll_vertical


func _touch_drag(index: int, pos: Vector2, rel: Vector2) -> void:
	if index != _t_index:
		return
	if _t_mode == 0:
		var d: Vector2 = pos - _t_start
		if d.length() < TAP_SLOP:
			return
		if _t_slider != null and absf(d.x) > absf(d.y):
			_t_mode = 1
		elif _t_scroll != null:
			_t_mode = 2
			_t_button = null
		else:
			_t_mode = 3
	if _t_mode == 1:
		_slider_to(_t_slider, pos.x)
	elif _t_mode == 2 and _t_scroll != null:
		_t_scroll.scroll_vertical = _t_scroll_from - int(pos.y - _t_start.y)
		_fling = lerpf(_fling, -rel.y / maxf(get_process_delta_time(), 0.001), 0.4)


func _touch_up(index: int, pos: Vector2) -> void:
	if index != _t_index:
		return
	var mode: int = _t_mode
	var slider: HSlider = _t_slider
	var button: BaseButton = _t_button
	var scroll: ScrollContainer = _t_scroll
	_t_index = -1
	_t_mode = 0
	_t_slider = null
	_t_button = null
	_t_scroll = null
	if mode == 0:
		if slider != null:
			_slider_to(slider, pos.x)
		elif button != null:
			_press_button(button)
	elif mode == 2:
		_fling_scroll = scroll


func _slider_to(s: HSlider, x: float) -> void:
	if s == null or not is_instance_valid(s):
		return
	var r: Rect2 = s.get_global_rect()
	var pad: float = 20.0 # half the thumb
	var t: float = clampf((x - r.position.x - pad) / maxf(r.size.x - pad * 2.0, 1.0), 0.0, 1.0)
	if s.is_layout_rtl():
		t = 1.0 - t
	s.value = s.min_value + t * (s.max_value - s.min_value) # snaps to step, emits value_changed


func _press_button(b: BaseButton) -> void:
	if b == null or not is_instance_valid(b) or b.disabled:
		return
	if b.toggle_mode:
		b.button_pressed = not b.button_pressed
	else:
		b.pressed.emit()


# ------------------------------------------------------------------ saving / applying
func _changed(key: String) -> void:
	var graphics_keys: Array[String] = ["render_scale", "upscaler", "msaa", "fxaa", "shadow_quality", "shadow_distance", "anisotropy",
		"mesh_detail", "view_distance", "foliage", "fog", "debanding", "vignette", "cinematic", "dynamic_res"]
	if graphics_keys.has(key):
		GS.set_value("preset", GS.detect_preset())
		_update_preset_buttons()
	GS.apply(get_tree())
	_apply_overlays()
	_apply_preview_settings()
	_dirty_time = 0.0


func _flush_save() -> void:
	if _dirty_time >= 0.0:
		_dirty_time = -1.0
		GS.save_settings()
		if _open:
			_show_toast("تم حفظ الإعدادات تلقائياً")


func _refresh_all() -> void:
	for r in _refreshers:
		r.call()
	_update_preset_buttons()
