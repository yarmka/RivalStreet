extends "res://ui/settings/SettingsRows.gd"


# ------------------------------------------------------------------ pages
var _info_fps: Label
var _info_res: Label
var _info_mode: Label
var _prev_vig: TextureRect
var _prev_cine: ColorRect
var _prev_cine_mat: ShaderMaterial
var _info_timer: float = 0.0


func _build_graphics_page() -> Control:
	var holder := HBoxContainer.new()
	holder.add_theme_constant_override("separation", 16)
	var pg := _make_page()
	var scroll: ScrollContainer = pg[0]
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var box: VBoxContainer = pg[1]
	holder.add_child(scroll)

	# preset row
	_section(box, "مستوى الجودة")
	var pc := _card(box)
	var pm := MarginContainer.new()   # reference .presets: padding 14px 0
	pm.add_theme_constant_override("margin_top", 14)
	pm.add_theme_constant_override("margin_bottom", 14)
	pm.mouse_filter = Control.MOUSE_FILTER_PASS
	var pr := GridContainer.new()
	pr.columns = 6
	pr.add_theme_constant_override("h_separation", 8)
	pr.add_theme_constant_override("v_separation", 8)
	for i in range(GS.PRESET_NAMES.size()):
		var b := Button.new()
		b.text = GS.PRESET_NAMES[i]
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = Vector2(0, 50)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_override("font", UI.font_w(700))
		b.add_theme_font_size_override("font_size", 15)
		if i == GS.PRESET_CUSTOM:
			b.disabled = true # "custom" is picked automatically when a value is changed by hand
		_style_preset(b, false)
		b.pressed.connect(_on_preset_pressed.bind(i))
		pr.add_child(b)
		_preset_buttons.append(b)
	pm.add_child(pr)
	pc.add_child(pm)

	_section(box, "الدقة والحواف")
	var c1 := _card(box)
	_row_slider(c1, "دقة العرض ثلاثي الأبعاد", "render_scale", 0.4, 1.0, 0.05, "pct", "أقل = أداء أعلى")
	_row_segment(c1, "تكبير الصورة", "upscaler", ["عادي", "FSR"], [0, 1], "FSR يحسّن الحدة عند خفض الدقة")
	_row_segment(c1, "تنعيم الحواف MSAA", "msaa", ["إيقاف", "2x", "4x", "8x"], [0, 1, 2, 3])
	_row_toggle(c1, "تنعيم FXAA", "fxaa")

	_section(box, "الظلال")
	var c2 := _card(box)
	_row_segment(c2, "جودة الظلال", "shadow_quality", ["إيقاف", "منخفضة", "متوسطة", "عالية", "ألترا"], [0, 1, 2, 3, 4], "إيقاف الظلال يرفع الأداء كثيراً")
	_row_slider(c2, "مسافة الظلال", "shadow_distance", 20.0, 200.0, 5.0, "m")

	_section(box, "التفاصيل")
	var c3 := _card(box)
	_row_segment(c3, "فلترة الخامات", "anisotropy", ["إيقاف", "2x", "4x", "8x", "16x"], [0, 1, 2, 3, 4])
	_row_segment(c3, "تفاصيل المجسمات", "mesh_detail", ["منخفض", "متوسط", "عالٍ", "ألترا"], [0, 1, 2, 3])
	_row_slider(c3, "مسافة الرؤية", "view_distance", 80.0, 20000.0, 10.0, "m")
	_row_slider(c3, "كثافة الغابة والعشب", "foliage", 0.3, 1.0, 0.05, "pct", "أقل = أداء أعلى (الأشجار والعشب أثقل شيء على كرت الشاشة)")

	_section(box, "المؤثرات البصرية")
	var c4 := _card(box)
	_row_segment(c4, "مؤثرات السماء والواقعية", "sky_fx", ["منخفضة", "متوسطة", "عالية"], [0, 1, 2], "أشعة الشمس، انعكاس المباني ولمعة الطلاء، الضباب، الجمر، رذاذ الماء. أقل = أداء أعلى")
	_row_toggle(c4, "الضباب", "fog")
	_row_toggle(c4, "إزالة تدرجات الألوان (Debanding)", "debanding")
	_row_slider(c4, "التعتيم السينمائي للأطراف", "vignette", 0.0, 0.8, 0.05, "pct")
	_row_slider(c4, "الفلتر السينمائي", "cinematic", 0.0, 1.0, 0.05, "pct")

	_section(box, "الألوان")
	var c5 := _card(box)
	_row_slider(c5, "السطوع", "brightness", 0.7, 1.4, 0.02, "x")
	_row_slider(c5, "التباين", "contrast", 0.8, 1.4, 0.02, "x")
	_row_slider(c5, "التشبّع", "saturation", 0.6, 1.5, 0.02, "x")

	_section(box, "الأداء")
	var c6 := _card(box)
	_row_segment(c6, "حد الإطارات", "fps_limit", ["30", "45", "60", "90", "120", "حر"], [30, 45, 60, 90, 120, 0])
	_row_segment(c6, "دقة الفيزياء", "physics_hz", ["30", "45", "60", "90", "120"], [30, 45, 60, 90, 120])
	_row_toggle(c6, "المزامنة العمودية (VSync)", "vsync")
	_row_toggle(c6, "دقة ديناميكية", "dynamic_res", "تخفض الدقة تلقائياً عند هبوط الإطارات")
	_row_toggle(c6, "حماية من الكراشات", "crash_guard", "تخفف الجرافيك تلقائياً لما الجوال يثقل أو الذاكرة تقل، وترفع الإعدادات الكبيرة بالتدريج، وترجّع آخر إعدادات ثابتة لو اللعبة سكّرت")
	_row_toggle(c6, "عرض عدّاد الإطارات", "show_fps")
	var dev_box := VBoxContainer.new()   # performance log + tests: only for the player named "yarm"
	dev_box.add_theme_constant_override("separation", 0)
	c6.add_child(dev_box)
	_divider(dev_box)
	_row_perf_record(dev_box)
	_row_gpu_scan(dev_box)
	dev_box.visible = PP.is_dev()
	_dev_nodes.append(dev_box)
	box.add_child(UI.spacer(40))

	holder.add_child(_build_preview())
	return holder


func _build_preview() -> Control:
	_preview_panel = PanelContainer.new()
	_preview_panel.custom_minimum_size = Vector2(340, 0)   # _fit_preview() (SettingsLayout) picks 340 / 270 / 210 by screen height
	_preview_panel.size_flags_vertical = Control.SIZE_SHRINK_BEGIN   # reference align-items:start
	_preview_panel.add_theme_stylebox_override("panel", UI.box(UI.REF_CARD, 22, UI.REF_LINE, 1, 14, 14))
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	_preview_panel.add_child(v)

	# header: pulsing green dot (opacity 1 -> .35 -> 1 every 1.6 s) + title
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	var dot := Panel.new()
	dot.custom_minimum_size = Vector2(8, 8)
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ds := UI.box(UI.REF_OK, 4)
	ds.shadow_color = Color(UI.REF_OK.r, UI.REF_OK.g, UI.REF_OK.b, 0.7)
	ds.shadow_size = 5
	dot.add_theme_stylebox_override("panel", ds)
	head.add_child(dot)
	var pulse := dot.create_tween().set_loops()   # bound to the dot: paused while the settings are closed
	pulse.tween_property(dot, "modulate:a", 0.35, 0.8).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	pulse.tween_property(dot, "modulate:a", 1.0, 0.8).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	var t := UI.rlabel("معاينة مباشرة", 17, UI.REF_TEXT, 700)
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(t)
	v.add_child(head)

	# frame: radius 14, ratio 480:330, clips the picture and both overlays to the rounded shape
	var frame := Control.new()
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	frame.resized.connect(func() -> void:
		var want: float = frame.size.x * 330.0 / 480.0
		if absf(frame.custom_minimum_size.y - want) > 0.5:
			frame.custom_minimum_size.y = want)
	v.add_child(frame)
	var clip := Panel.new()
	clip.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip.add_theme_stylebox_override("panel", UI.box(Color.BLACK, 14))
	clip.clip_children = CanvasItem.CLIP_CHILDREN_AND_DRAW
	frame.add_child(clip)

	var svc := SubViewportContainer.new()
	svc.stretch = true
	svc.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	svc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip.add_child(svc)
	_preview_view = SubViewport.new()
	_preview_view.handle_input_locally = false
	_preview_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_preview_view.size = Vector2i(380, 260)
	svc.add_child(_preview_view)
	_preview_cam = Camera3D.new()
	_preview_cam.fov = 60.0
	_preview_cam.near = 0.05
	_preview_cam.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF   # يمنع تحذير Interpolated Camera3D خارج الفيزياء
	_preview_view.add_child(_preview_cam)
	# share the running world: same sun, same environment, same player, so every change is visible
	_preview_view.world_3d = get_viewport().world_3d
	_preview_cam.current = true

	# the two overlays live INSIDE the preview viewport: the soft-light filter reads that small picture, not the whole screen
	var ol := CanvasLayer.new()
	ol.layer = 1
	_preview_view.add_child(ol)
	_prev_vig = TextureRect.new()
	_prev_vig.texture = _bake_preview_vignette()
	_prev_vig.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_prev_vig.stretch_mode = TextureRect.STRETCH_SCALE
	_prev_vig.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_prev_vig.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ol.add_child(_prev_vig)
	_prev_cine = ColorRect.new()
	_prev_cine.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_prev_cine.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sh := Shader.new()
	sh.code = CINE_SHADER
	_prev_cine_mat = ShaderMaterial.new()
	_prev_cine_mat.shader = sh
	_prev_cine_mat.set_shader_parameter("c1", Color(0.094118, 0.764706, 0.752941, 1.0))
	_prev_cine_mat.set_shader_parameter("c2", Color(1.0, 0.541176, 0.239216, 1.0))
	_prev_cine.material = _prev_cine_mat
	_prev_cine.resized.connect(func() -> void: _prev_cine_mat.set_shader_parameter("sz", _prev_cine.size))
	ol.add_child(_prev_cine)

	# info: (FPS | resolution) then one full-width line
	var info := VBoxContainer.new()
	info.add_theme_constant_override("separation", 6)
	v.add_child(info)
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 6)
	info.add_child(top)
	_info_fps = _info_cell(top)
	_info_res = _info_cell(top)
	_info_mode = _info_cell(info)
	_preview_info = _info_mode
	return _preview_panel


func _info_cell(parent: Control) -> Label:
	var p := PanelContainer.new()
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.add_theme_stylebox_override("panel", UI.box(UI.REF_CARD2, 10, Color(0, 0, 0, 0), 0, 10, 7))
	var l := UI.rlabel("", 13, Color(0.776471, 0.823529, 0.901961, 1.0), 500)
	l.clip_text = true
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.custom_minimum_size = Vector2(10, 0)
	p.add_child(l)
	parent.add_child(p)
	return l


## Reference #vig: radial-gradient(ellipse at center, transparent 45%, #000 120%) over the preview (farthest-corner = 100%).
static func _bake_preview_vignette() -> ImageTexture:
	var w: int = 96
	var h: int = 66
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in range(h):
		for x in range(w):
			var u: float = ((x + 0.5) / float(w) - 0.5) * 2.0
			var vv: float = ((y + 0.5) / float(h) - 0.5) * 2.0
			var t: float = sqrt(u * u + vv * vv) / sqrt(2.0)
			img.set_pixel(x, y, Color(0, 0, 0, clampf((t - 0.45) / (1.2 - 0.45), 0.0, 1.0)))
	return SafeTex.from_image(img)


## Reference #cine: linear-gradient(160deg, #18c3c0, #ff8a3d) with mix-blend-mode soft-light at opacity = cinematic x 0.8 (W3C soft-light formula).
const CINE_SHADER := "shader_type canvas_item;
uniform sampler2D screen_tex : hint_screen_texture, filter_linear;
uniform vec4 c1 : source_color = vec4(1.0);
uniform vec4 c2 : source_color = vec4(1.0);
uniform vec2 sz = vec2(100.0, 100.0);
uniform float amount = 0.0;
vec3 soft_light(vec3 b, vec3 s) {
	vec3 d = mix(sqrt(b), ((16.0 * b - 12.0) * b + 4.0) * b, step(b, vec3(0.25)));
	vec3 low = b - (1.0 - 2.0 * s) * b * (1.0 - b);
	vec3 high = b + (2.0 * s - 1.0) * (d - b);
	return mix(high, low, step(s, vec3(0.5)));
}
void fragment() {
	vec3 base = texture(screen_tex, SCREEN_UV).rgb;
	vec2 dir = vec2(0.34202, 0.93969);
	float len = abs(sz.x * dir.x) + abs(sz.y * dir.y);
	float t = clamp(dot(UV * sz - sz * 0.5, dir) / len + 0.5, 0.0, 1.0);
	vec3 grad = mix(c1.rgb, c2.rgb, t);
	COLOR = vec4(mix(base, soft_light(base, grad), amount), 1.0);
}
"


func _apply_preview_settings() -> void:
	if _preview_view == null:
		return
	GS.apply_viewport(_preview_view, true)
	_preview_cam.far = float(GS.get_value("view_distance"))
	_preview_cam.fov = 48.0   # narrower than the game camera: the subject fills the preview
	# overlays follow the sliders live: vignette opacity = min(1, vignette x 1.25), filter opacity = cinematic x 0.8
	var vg: float = minf(1.0, float(GS.get_value("vignette")) * 1.25)
	_prev_vig.visible = vg > 0.004
	_prev_vig.modulate.a = vg
	var cn: float = float(GS.get_value("cinematic")) * 0.8
	_prev_cine.visible = cn > 0.004
	_prev_cine_mat.set_shader_parameter("amount", cn)
	_refresh_preview_info()


func _refresh_preview_info() -> void:
	if _info_fps == null:
		return
	var sc: float = clampf(float(GS.get_value("render_scale")), 0.4, 1.0)
	var shadow_names: Array[String] = ["بدون ظلال", "ظلال منخفضة", "ظلال متوسطة", "ظلال عالية", "ظلال ألترا"]
	var msaa_names: Array[String] = ["بدون MSAA", "MSAA 2x", "MSAA 4x", "MSAA 8x"]
	_info_fps.text = "FPS %d" % int(Engine.get_frames_per_second())
	_info_res.text = "%d×%d" % [int(round(480.0 * sc)), int(round(330.0 * sc))]
	_info_mode.text = "%s | %s%s | النمط: %s" % [
		shadow_names[clampi(int(GS.get_value("shadow_quality")), 0, 4)],
		msaa_names[clampi(int(GS.get_value("msaa")), 0, 3)],
		" + FXAA" if bool(GS.get_value("fxaa")) else "",
		GS.PRESET_NAMES[clampi(int(GS.get_value("preset")), 0, GS.PRESET_NAMES.size() - 1)],
	]


func _update_preview(delta: float) -> void:
	if _preview_cam == null:
		return
	_preview_angle += delta * 0.35
	var focus := Vector3(0.0, 1.1, 20.0)
	var players: Array[Node] = get_tree().get_nodes_in_group("player")
	if not players.is_empty() and players[0] is Node3D:
		focus = (players[0] as Node3D).global_position + Vector3(0.0, 1.1, 0.0)
	var pos := focus + Vector3(sin(_preview_angle) * 2.2, 0.35, cos(_preview_angle) * 2.2)   # was 3.4 m: the character looked far away
	_preview_cam.global_position = pos
	_preview_cam.look_at(focus, Vector3.UP)
	_info_timer += delta
	if _info_timer >= 0.5:
		_info_timer = 0.0
		_refresh_preview_info()


func _on_preset_pressed(i: int) -> void:
	GS.apply_preset(i)
	GS.apply(get_tree())
	_apply_overlays()
	_apply_preview_settings()
	_refresh_all()
	_dirty_time = 0.0


func _style_preset(b: Button, active: bool) -> void:
	var n: StyleBox
	var tc: Color
	if active:
		n = UI.grad_box(UI.REF_ACCENT, UI.REF_ACCENT2, 14, 6, 14)
		tc = UI.REF_DARK_TEXT
	else:
		n = UI.box(UI.REF_CARD2, 14, Color(0, 0, 0, 0), 0, 6, 14)
		tc = UI.REF_SEG_TEXT
	for st in ["normal", "hover", "pressed", "focus", "disabled"]:
		b.add_theme_stylebox_override(st, n)
	for c in ["font_color", "font_hover_color", "font_pressed_color", "font_disabled_color"]:
		b.add_theme_color_override(c, tc)


func _update_preset_buttons() -> void:
	var cur: int = int(GS.get_value("preset"))
	for i in range(_preset_buttons.size()):
		var b := _preset_buttons[i]
		_style_preset(b, i == cur)
		if i == GS.PRESET_CUSTOM:
			b.disabled = cur != GS.PRESET_CUSTOM
			b.modulate.a = 1.0 if cur == GS.PRESET_CUSTOM else 0.35
