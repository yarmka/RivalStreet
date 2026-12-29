extends "res://ui/profile/ProfileApi.gd"


## يُستدعى قبل add_child: يزيح عناصر الجهة اليمنى لتبقى بجانب شريط التنقل لا تحته.
func set_right_inset(px: float) -> void:
	_inset = px


func setup(font: Font, player_name: String, color_idx: int) -> void:
	_font = font
	_name = player_name
	_color_idx = clampi(color_idx, 0, PP.COLORS.size() - 1)


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	if _font == null:
		_font = SystemFont.new()
	_k = clampf(get_viewport().get_visible_rect().size.y / REF_H, 0.45, 1.8)
	_build_stage()
	_build_avatar_viewport()
	_build_ui()


# ───────────────────────────── مساعدات ─────────────────────────────

func _place(c: Control, x: float, y: float, w: float, h: float, from_right := false, parent: Control = null) -> void:
	var host: Control = parent if parent != null else self
	host.add_child(c)
	if from_right:
		c.anchor_left = 1.0
		c.anchor_right = 1.0
		c.offset_left = (x - REF_W) * _k - _inset
		c.offset_right = (x + w - REF_W) * _k - _inset
	else:
		c.anchor_left = 0.0
		c.anchor_right = 0.0
		c.offset_left = x * _k
		c.offset_right = (x + w) * _k
	c.anchor_top = 0.0
	c.anchor_bottom = 0.0
	c.offset_top = y * _k
	c.offset_bottom = (y + h) * _k


func _style(bg: Color, radius: float, border: Color, bw: float) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.set_corner_radius_all(int(radius * _k))
	s.set_border_width_all(maxi(0, int(bw * _k)))
	s.border_color = border
	s.anti_aliasing = true
	return s


func _lbl(text_value: String, px: float, color: Color, h_align := HORIZONTAL_ALIGNMENT_LEFT) -> Label:
	var l := Label.new()
	l.text = text_value
	l.add_theme_font_override("font", _font)
	l.add_theme_font_size_override("font_size", maxi(8, int(px * _k)))
	l.add_theme_color_override("font_color", color)
	l.horizontal_alignment = h_align
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


func _hit_button(cx: float, cy: float, w: float, h: float, from_right := false, parent: Control = null) -> Button:
	var b := Button.new()
	b.flat = true
	b.focus_mode = Control.FOCUS_NONE
	var empty := StyleBoxEmpty.new()
	for s in ["normal", "hover", "pressed", "focus", "disabled"]:
		b.add_theme_stylebox_override(s, empty)
	_place(b, cx - w * 0.5, cy - h * 0.5, w, h, from_right, parent)
	return b


func _center_child(b: Control, child: Control, cw: float, ch: float, w: float, h: float) -> void:
	child.custom_minimum_size = Vector2(cw, ch) * _k
	child.size = Vector2(cw, ch) * _k
	child.position = (Vector2(w, h) * _k - child.size) * 0.5
	child.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(child)


func _glyph_button(kind: String, cx: float, cy: float, gw: float, gh: float, hw: float, hh: float, from_right := false, color := WHITE_SOFT) -> Button:
	var b := _hit_button(cx, cy, hw, hh, from_right)
	_center_child(b, Glyph.new(kind, color, 3.0 * _k), gw, gh, hw, hh)
	return b


func _green_button(text_value: String) -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_stylebox_override("normal", _style(GREEN, 15, Color(0.75, 1.0, 0.82, 0.9), 1.5))
	b.add_theme_stylebox_override("hover", _style(GREEN.lightened(0.12), 15, Color(0.85, 1.0, 0.9), 1.5))
	b.add_theme_stylebox_override("pressed", _style(GREEN.darkened(0.15), 15, Color(0.75, 1.0, 0.82, 0.9), 1.5))
	b.add_theme_stylebox_override("focus", _style(Color(0, 0, 0, 0), 15, Color(0, 0, 0, 0), 0))
	var row := HBoxContainer.new()
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", int(14 * _k))
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(row)
	var l := _lbl(text_value, 27, DARK_TEXT)
	row.add_child(l)
	var ic := Icons.make("check", Vector2(30, 30) * _k, DARK_TEXT)
	row.add_child(ic)
	return b


func _panel(x: float, y: float, w: float, h: float, from_right: bool) -> Panel:
	var p := Panel.new()
	var s := _style(PANEL_BG, 20, CYAN_DIM, 2.0)
	s.shadow_color = Color(0.1, 0.9, 1.0, 0.22)
	s.shadow_size = int(14 * _k)
	p.add_theme_stylebox_override("panel", s)
	_place(p, x, y, w, h, from_right)
	return p


func _header(panel: Panel, w: float, icon: Control, icon_cx: float, icon_size: float, text_value: String, text_x: float) -> void:
	var band := Panel.new()
	var bs := _style(Color(0.01, 0.05, 0.08, 0.6), 20, Color(0, 0, 0, 0), 0)
	bs.corner_radius_bottom_left = 0
	bs.corner_radius_bottom_right = 0
	band.add_theme_stylebox_override("panel", bs)
	band.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_place(band, 0, 0, w, 80, false, panel)
	var line := ColorRect.new()
	line.color = Color(0.25, 0.80, 0.90, 0.35)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_place(line, 0, 80, w, 1.5, false, panel)
	icon.custom_minimum_size = Vector2(icon_size, icon_size) * _k
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_place(icon, icon_cx - icon_size * 0.5, 40 - icon_size * 0.5, icon_size, icon_size, false, panel)
	_place(_lbl(text_value, 25, WHITE_SOFT), text_x, 20, 260, 40, false, panel)


## Garage on/off. Off = scripts, animations, audio and both 3D viewports of the profile / garage stop completely (not just hidden).
func set_active(on: bool) -> void:
	process_mode = Node.PROCESS_MODE_INHERIT if on else Node.PROCESS_MODE_DISABLED
	if _stage_vp != null and is_instance_valid(_stage_vp):
		_stage_vp.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE if on else SubViewport.UPDATE_DISABLED
	if not on and _avatar_vp != null and is_instance_valid(_avatar_vp):
		_avatar_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED


## PERF: draws the (hidden) garage ONE time while the player is still on the main page, so the GPU compiles the garage shaders / pipelines and
## allocates its shadow + render targets THEN, not on the frame the player first taps "garage" (that was the strong first-entry lag).
## UPDATE_ONCE switches itself back to disabled after the draw. Skipped if the garage is already active (set_active(true) owns the mode then).
func warm_render() -> void:
	if _stage_vp == null or not is_instance_valid(_stage_vp) or process_mode != Node.PROCESS_MODE_DISABLED:
		return
	_stage_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	if is_instance_valid(_stage_vp) and process_mode == Node.PROCESS_MODE_DISABLED:
		_stage_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED

