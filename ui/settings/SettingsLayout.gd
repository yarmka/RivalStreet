extends "res://ui/settings/SettingsInput.gd"


var _margin_box: MarginContainer
var _bg_glow: TextureRect
var _tab_list: VBoxContainer
var _tab_ind: Control
var _ind_tween: Tween
var _ind_ready: bool = false

# page transitions / toast / responsive tiers
var _page_tween: Tween
var _anim_items: Array = []
var _toast: PanelContainer
var _toast_label: Label
var _toast_tween: Tween
var _side: PanelContainer
var _side_v: VBoxContainer
var _outer_row: HBoxContainer
var _title_lbl: Label
var _back_btn: Button
var _tier_applied: int = -1
var _resp: Dictionary = {}   # kind -> Array of registered nodes (cards, rows, labels ...), restyled by _apply_responsive

## Reference media queries: [0] normal, [1] landscape height <= 620, [2] landscape height <= 480.
const TIERS: Array[Dictionary] = [
	{"side_w": 272, "side_pad": 16, "side_r": 24, "side_sep": 8, "title": 30, "tab_font": 18, "tab_icon": 24, "tab_h": 52, "back_h": 48, "reset_h": 48, "reset_font": 15,
		"outer": 16, "gap": 16, "card_mh": 18, "card_mv": 4, "card_r": 20, "row_pad": 14, "row_min": 64, "row_gap": 16, "t_title": 16, "t_hint": 13,
		"h2": 14, "h2_top": 22, "h2_bot": 10, "val": 14, "val_w": 64, "seg": 14, "seg_h": 40, "toast_b": 24, "toast_f": 14, "wrap": false},
	{"side_w": 244, "side_pad": 8, "side_r": 18, "side_sep": 4, "title": 26, "tab_font": 18, "tab_icon": 23, "tab_h": 50, "back_h": 44, "reset_h": 40, "reset_font": 14,
		"outer": 8, "gap": 8, "card_mh": 14, "card_mv": 2, "card_r": 16, "row_pad": 10, "row_min": 58, "row_gap": 12, "t_title": 17, "t_hint": 14,
		"h2": 15, "h2_top": 14, "h2_bot": 8, "val": 15, "val_w": 64, "seg": 15, "seg_h": 46, "toast_b": 24, "toast_f": 14, "wrap": false},
	{"side_w": 168, "side_pad": 6, "side_r": 16, "side_sep": 3, "title": 18, "tab_font": 14, "tab_icon": 18, "tab_h": 44, "back_h": 38, "reset_h": 36, "reset_font": 12,
		"outer": 6, "gap": 6, "card_mh": 12, "card_mv": 0, "card_r": 14, "row_pad": 8, "row_min": 44, "row_gap": 10, "t_title": 13, "t_hint": 11,
		"h2": 12, "h2_top": 12, "h2_bot": 6, "val": 12, "val_w": 52, "seg": 13, "seg_h": 38, "toast_b": 10, "toast_f": 12, "wrap": true},
]


## Moving highlight behind the active tab (reference .ind): translucent blue/teal gradient, blue 1px border, blue glow.
class TabIndicator extends Control:
	const UI = preload("res://ui/UIKit.gd")
	var _fill: StyleBoxTexture
	var _glow: StyleBoxFlat
	var _edge: StyleBoxFlat

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		_fill = UI.grad_box(Color(0.294118, 0.552941, 1.0, 0.30), Color(0.152941, 0.827451, 0.764706, 0.14), 16, 0, 0)
		_glow = StyleBoxFlat.new()
		_glow.bg_color = Color(0, 0, 0, 0)
		_glow.set_corner_radius_all(16)
		_glow.shadow_color = Color(0.294118, 0.552941, 1.0, 0.18)
		_glow.shadow_size = 12
		_glow.shadow_offset = Vector2(0, 8)
		_edge = StyleBoxFlat.new()
		_edge.bg_color = Color(0, 0, 0, 0)
		_edge.set_corner_radius_all(16)
		_edge.set_border_width_all(1)
		_edge.border_color = Color(0.294118, 0.552941, 1.0, 0.5)
		_edge.anti_aliasing = true

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		draw_style_box(_glow, r)
		draw_style_box(_fill, r)
		draw_style_box(_edge, r)


# ------------------------------------------------------------------ UI construction
func _build_ui() -> void:
	_root = Control.new()
	_root.name = "SettingsRoot"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.clip_contents = true
	add_child(_root)

	var bg := ColorRect.new()
	bg.color = UI.REF_BG
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(bg)

	# reference body background: radial-gradient(1200px 600px at 85% -10%, #14233f, transparent 60%)
	var gr := Gradient.new()
	gr.offsets = PackedFloat32Array([0.0, 0.6, 1.0])
	gr.colors = PackedColorArray([Color(0.078431, 0.137255, 0.247059, 1.0), Color(0.078431, 0.137255, 0.247059, 0.0), Color(0.078431, 0.137255, 0.247059, 0.0)])
	var gt := GradientTexture2D.new()
	gt.gradient = gr
	gt.fill = GradientTexture2D.FILL_RADIAL
	gt.fill_from = Vector2(0.5, 0.5)
	gt.fill_to = Vector2(1.0, 0.5)
	gt.width = 256
	gt.height = 128
	_bg_glow = TextureRect.new()
	_bg_glow.texture = gt
	_bg_glow.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_bg_glow.stretch_mode = TextureRect.STRETCH_SCALE
	_bg_glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_bg_glow)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 16)
	_root.add_child(margin)
	# keep clear of notches / system bars (recomputed on every resize / rotation and every time the screen opens)
	_margin_box = margin
	_apply_safe_margins()
	get_viewport().size_changed.connect(_apply_safe_margins)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	margin.add_child(row)
	_outer_row = row

	# ---- sidebar
	var side := PanelContainer.new()
	side.custom_minimum_size = Vector2(272, 0)
	side.add_theme_stylebox_override("panel", UI.box(UI.REF_SIDE, 24, UI.REF_LINE, 1, 16, 16))
	row.add_child(side)
	_side = side
	var sv := VBoxContainer.new()
	sv.add_theme_constant_override("separation", 8)
	side.add_child(sv)
	_side_v = sv
	_back_btn = _make_back_button()
	sv.add_child(_back_btn)
	var title_box: Control = _make_title()
	_title_lbl = title_box.get_child(0) as Label
	sv.add_child(title_box)

	# tabs: a plain Control holds the highlight and the VBox of tab buttons (a container would lay the highlight out like a tab)
	var holder := Control.new()
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sv.add_child(holder)
	_tab_ind = TabIndicator.new()
	_tab_ind.size = Vector2.ZERO
	holder.add_child(_tab_ind)
	_tab_list = VBoxContainer.new()
	_tab_list.add_theme_constant_override("separation", 4)
	_tab_list.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	holder.add_child(_tab_list)
	for tab in TABS:
		_tab_list.add_child(_make_tab_button(tab))
	_tab_list.minimum_size_changed.connect(func() -> void:
		holder.custom_minimum_size.y = _tab_list.get_combined_minimum_size().y)
	_tab_list.sort_children.connect(func() -> void:
		if _ind_tween == null or not _ind_tween.is_running():
			_place_indicator(false))
	holder.custom_minimum_size.y = _tab_list.get_combined_minimum_size().y

	sv.add_child(UI.spacer(0, true))
	_reset_button = Button.new()
	_reset_button.text = "استعادة الإعدادات الافتراضية"
	_reset_button.focus_mode = Control.FOCUS_NONE
	_reset_button.custom_minimum_size = Vector2(0, 48)
	_reset_button.add_theme_font_override("font", UI.font_w(600))
	_reset_button.add_theme_font_size_override("font_size", 15)
	_style_reset(false)
	_reset_button.pressed.connect(_on_reset_pressed)
	sv.add_child(_reset_button)

	# ---- content
	_content_holder = Control.new()
	_content_holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content_holder.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_content_holder.clip_contents = true
	row.add_child(_content_holder)

	_pages["graphics"] = _build_graphics_page()
	_pages["audio"] = _build_audio_page()
	_pages["controls"] = _build_controls_page()
	_pages["game"] = _build_game_page()
	_pages["errors"] = _build_errors_page()
	for id in _pages.keys():
		var page: Control = _pages[id]
		page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_content_holder.add_child(page)
		page.visible = false
	_content_holder.resized.connect(_fit_preview)
	_fit_preview()
	# soft press sounds on EVERY button of the screen (tabs, toggles, choices, presets, back, reset, tests)
	UiSfx.wire(_root, get_tree())
	_build_toast()
	_apply_responsive(true)
	_apply_safe_margins()


## "رجوع": card2 button with a chevron icon (reference .back).
func _make_back_button() -> Button:
	var back := Button.new()
	back.focus_mode = Control.FOCUS_NONE
	back.custom_minimum_size = Vector2(0, 48)
	var n := UI.box(UI.REF_CARD2, 14, Color(0, 0, 0, 0), 0, 14, 12)
	var hv := UI.box(Color(0.133333, 0.176471, 0.258824, 1.0), 14, Color(0, 0, 0, 0), 0, 14, 12)
	back.add_theme_stylebox_override("normal", n)
	back.add_theme_stylebox_override("hover", hv)
	back.add_theme_stylebox_override("pressed", hv)
	back.add_theme_stylebox_override("focus", n)
	var h := HBoxContainer.new()
	h.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	h.offset_left = 14
	h.offset_right = -14
	h.add_theme_constant_override("separation", 10)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ic := Icons.make("ref_back", Vector2(20, 20), UI.REF_TEXT)
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(ic)
	var l := UI.rlabel("رجوع", 15, UI.REF_TEXT, 600)
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(l)
	back.add_child(h)
	back.pressed.connect(close)
	back.set_meta(UiSfx.META_KIND, UiSfx.BACK)
	return back


## "الإعدادات": 30 bold with the accent -> accent2 gradient painted on the text itself (canvas shader, x measured in the label's own space).
func _make_title() -> Control:
	var m := MarginContainer.new()
	m.mouse_filter = Control.MOUSE_FILTER_IGNORE
	m.add_theme_constant_override("margin_left", 6)
	m.add_theme_constant_override("margin_right", 6)
	m.add_theme_constant_override("margin_top", 14)
	m.add_theme_constant_override("margin_bottom", 10)
	var l := UI.rlabel("الإعدادات", 30, Color.WHITE, 700)
	l.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var sh := Shader.new()
	sh.code = "shader_type canvas_item;\nuniform vec4 c1 : source_color = vec4(1.0);\nuniform vec4 c2 : source_color = vec4(1.0);\nuniform float span = 100.0;\nvarying float vx;\nvoid vertex() { vx = VERTEX.x; }\nvoid fragment() { COLOR = vec4(mix(c1.rgb, c2.rgb, clamp(vx / span, 0.0, 1.0)), COLOR.a); }\n"
	var mat := ShaderMaterial.new()
	mat.shader = sh
	mat.set_shader_parameter("c1", UI.REF_ACCENT)
	mat.set_shader_parameter("c2", UI.REF_ACCENT2)
	l.material = mat
	l.resized.connect(func() -> void: mat.set_shader_parameter("span", maxf(l.size.x, 1.0)))
	m.add_child(l)
	return m


func _reg(kind: String, n: Object) -> void:
	if not _resp.has(kind):
		_resp[kind] = []
	(_resp[kind] as Array).append(n)


func _compute_tier() -> int:
	var vs: Vector2 = get_viewport().get_visible_rect().size
	if vs.x <= vs.y:
		return 0
	if vs.y <= 480.0:
		return 2
	if vs.y <= 620.0:
		return 1
	return 0


func _live(kind: String) -> Array:
	var out: Array = []
	for n in (_resp.get(kind, []) as Array):
		if is_instance_valid(n):
			out.append(n)
	return out


## Applies the media-query numbers of the reference (sidebar, cards, rows, fonts, wrapping) for the current screen size.
func _apply_responsive(force: bool = false) -> void:
	var t: int = _compute_tier()
	if t == _tier_applied and not force:
		return
	_tier_applied = t
	var c: Dictionary = TIERS[t]
	if _side != null:
		_side.custom_minimum_size.x = float(c["side_w"])
		_side.add_theme_stylebox_override("panel", UI.box(UI.REF_SIDE, int(c["side_r"]), UI.REF_LINE, 1, int(c["side_pad"]), int(c["side_pad"])))
		_side_v.add_theme_constant_override("separation", int(c["side_sep"]))
		_tab_list.add_theme_constant_override("separation", 4 if t < 2 else 3)
	if _outer_row != null:
		_outer_row.add_theme_constant_override("separation", int(c["gap"]))
	if _title_lbl != null:
		_title_lbl.add_theme_font_size_override("font_size", int(c["title"]))
	if _back_btn != null:
		_back_btn.custom_minimum_size.y = float(c["back_h"])
	if _reset_button != null:
		_reset_button.custom_minimum_size.y = float(c["reset_h"])
		_reset_button.add_theme_font_size_override("font_size", int(c["reset_font"]))
	for key in _tab_buttons.keys():
		var b: Button = _tab_buttons[key]
		b.custom_minimum_size.y = float(c["tab_h"])
		var txt: Node = b.get_node_or_null("Row/Text")
		if txt != null:
			(txt as Label).add_theme_font_size_override("font_size", int(c["tab_font"]))
		var ic: Node = b.get_node_or_null("Row/Icon")
		if ic != null:
			var isz: float = float(c["tab_icon"])
			(ic as Control).custom_minimum_size = Vector2(isz, isz)
			(ic as Control).pivot_offset = Vector2(isz, isz) * 0.5
	for n in _live("cards"):
		(n as PanelContainer).add_theme_stylebox_override("panel", UI.box(UI.REF_CARD, int(c["card_r"]), UI.REF_LINE, 1, int(c["card_mh"]), int(c["card_mv"])))
	var pad: int = int(c["row_pad"])
	for n in _live("rowm"):
		(n as MarginContainer).add_theme_constant_override("margin_top", pad)
		(n as MarginContainer).add_theme_constant_override("margin_bottom", pad)
	for n in _live("rowh"):
		var h: Control = n as Control
		h.custom_minimum_size.y = float(int(c["row_min"]) - pad * 2)
		h.set("gap", float(c["row_gap"]))
		h.set("force_wrap", bool(c["wrap"]) and bool(h.get_meta("wrapable", false)))
		h.queue_sort()
	for n in _live("titles"):
		(n as Label).add_theme_font_size_override("font_size", int(c["t_title"]))
	for n in _live("hints"):
		(n as Label).add_theme_font_size_override("font_size", int(c["t_hint"]))
	for n in _live("h2"):
		(n as Label).add_theme_font_size_override("font_size", int(c["h2"]))
	for n in _live("h2m"):
		var m: MarginContainer = n as MarginContainer
		m.add_theme_constant_override("margin_top", 4 if bool(m.get_meta("first", false)) else int(c["h2_top"]))
		m.add_theme_constant_override("margin_bottom", int(c["h2_bot"]))
	for n in _live("vals"):
		(n as Label).add_theme_font_size_override("font_size", int(c["val"]))
	for n in _live("valboxes"):
		(n as Control).custom_minimum_size.x = float(c["val_w"])
	for n in _live("segs"):
		var sb: Button = n as Button
		sb.add_theme_font_size_override("font_size", int(c["seg"]))
		sb.custom_minimum_size.y = float(c["seg_h"])
	_fit_preview()


## Side margins = 16 px + the notch / system-bar area. The old code did this once in _ready, before the window had its final size,
## and without a limit, so a wrong first reading left the whole screen shifted. Each side is capped at 15 % of the width.
func _apply_safe_margins() -> void:
	if _margin_box == null:
		return
	_apply_responsive()
	var base_m: int = int(TIERS[maxi(_tier_applied, 0)]["outer"])
	var l: int = base_m
	var r: int = base_m
	var sa := DisplayServer.get_display_safe_area()
	var scr := DisplayServer.screen_get_size()
	var vis := get_viewport().get_visible_rect().size
	if scr.x > 0 and sa.size.x > 0 and vis.x > 0.0:
		l += int(clampf(float(sa.position.x) / float(scr.x) * vis.x, 0.0, vis.x * 0.15))
		r += int(clampf(float(scr.x - sa.end.x) / float(scr.x) * vis.x, 0.0, vis.x * 0.15))
	_margin_box.add_theme_constant_override("margin_left", l)
	_margin_box.add_theme_constant_override("margin_right", r)
	_margin_box.add_theme_constant_override("margin_top", base_m)
	_margin_box.add_theme_constant_override("margin_bottom", base_m)
	if _bg_glow != null:
		_bg_glow.size = Vector2(2400, 1200)
		_bg_glow.position = Vector2(vis.x * 0.85 - 1200.0, -vis.y * 0.1 - 600.0)


## Preview column: 340 px (270 on screens up to 620 px tall, 210 up to 480), never more than half of the content, so it always stays on screen.
func _fit_preview() -> void:
	if _preview_panel == null or _content_holder == null:
		return
	var vh: float = get_viewport().get_visible_rect().size.y
	var w: float = 400.0
	if vh <= 480.0:
		w = 300.0
	elif vh <= 620.0:
		w = 340.0
	_preview_panel.custom_minimum_size.x = minf(w, _content_holder.size.x * 0.46)


func _make_tab_button(tab: Dictionary) -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 52)
	var clear := UI.box(Color(0, 0, 0, 0), 16, Color(0, 0, 0, 0), 0, 14, 14)
	b.add_theme_stylebox_override("normal", clear)
	b.add_theme_stylebox_override("hover", UI.box(UI.REF_CARD, 16, Color(0, 0, 0, 0), 0, 14, 14))
	b.add_theme_stylebox_override("pressed", clear)
	b.add_theme_stylebox_override("focus", clear)
	var h := HBoxContainer.new()
	h.name = "Row"
	h.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	h.offset_left = 14
	h.offset_right = -14
	h.add_theme_constant_override("separation", 14)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ic := Icons.make(String(tab["icon"]), Vector2(24, 24), UI.REF_MUTED)
	ic.name = "Icon"
	ic.pivot_offset = Vector2(12, 12)
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(ic)
	var l := UI.rlabel(String(tab["title"]), 18, UI.REF_MUTED, 600)
	l.name = "Text"
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(l)
	b.add_child(h)
	b.pressed.connect(_select_tab.bind(String(tab["id"])))
	_tab_buttons[String(tab["id"])] = b
	return b


## The errors tab and the performance tests exist only for the player named "yarm".
func _apply_dev_access() -> void:
	var dev: bool = PP.is_dev()
	var eb: Button = _tab_buttons.get("errors") as Button
	if eb != null:
		eb.visible = dev
	for n in _dev_nodes:
		if is_instance_valid(n):
			n.visible = dev


## Slides the highlight to the active tab: 0.5 s, soft ease-out (reference cubic-bezier(.22,1,.36,1)). `animate` is false for the first placement and for re-layout.
func _place_indicator(animate: bool) -> void:
	if _tab_ind == null:
		return
	var b: Button = _tab_buttons.get(_current_tab) as Button
	if b == null or not b.visible or b.size.x < 1.0:
		return
	if _ind_tween != null and _ind_tween.is_valid():
		_ind_tween.kill()
	if animate and _ind_ready:
		_ind_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_QUINT).set_ease(Tween.EASE_OUT)
		_ind_tween.tween_property(_tab_ind, "position", b.position, 0.5)
		_ind_tween.tween_property(_tab_ind, "size", b.size, 0.5)
	else:
		_tab_ind.position = b.position
		_tab_ind.size = b.size
		_ind_ready = true


func _tab_index(id: String) -> int:
	for i in range(TABS.size()):
		if String(TABS[i]["id"]) == id:
			return i
	return 0


func _select_tab(id: String) -> void:
	_apply_safe_margins()
	if id == "errors" and not PP.is_dev():
		id = "graphics"
	_apply_dev_access()
	var old_id: String = _current_tab
	var old_page: Control = _pages.get(old_id) as Control
	var new_page: Control = _pages.get(id) as Control
	var animate: bool = _open and not _skip_anim and old_id != id and old_page != null and new_page != null and old_page.visible
	_current_tab = id
	_reset_page_anim()
	for key in _pages.keys():
		(_pages[key] as Control).visible = key == id or (animate and key == old_id)
	if animate:
		_animate_pages(old_page, new_page, 1 if _tab_index(id) > _tab_index(old_id) else -1)
	for key in _tab_buttons.keys():
		var b: Button = _tab_buttons[key]
		var active: bool = key == id
		var txt: Node = b.get_node_or_null("Row/Text")
		if txt != null:
			(txt as Label).add_theme_color_override("font_color", Color.WHITE if active else UI.REF_MUTED)
		var ic: Node = b.get_node_or_null("Row/Icon")
		if ic != null and ic is Icons.IconView:
			(ic as Icons.IconView).tint = Color.WHITE if active else UI.REF_MUTED
			(ic as Icons.IconView).queue_redraw()
			var target := Vector2.ONE * (1.12 if active else 1.0)
			if (ic as Control).scale != target:
				var tw := create_tween().set_trans(Tween.TRANS_QUINT).set_ease(Tween.EASE_OUT)
				tw.tween_property(ic, "scale", target, 0.35)
	_place_indicator(true)
	if id == "graphics":
		_apply_preview_settings()
		if _preview_view != null:
			_preview_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	elif _preview_view != null:
		_preview_view.render_target_update_mode = SubViewport.UPDATE_DISABLED


## Puts every page back to its resting state (also used when a transition is interrupted).
func _reset_page_anim() -> void:
	if _page_tween != null and _page_tween.is_valid():
		_page_tween.kill()
	_page_tween = null
	for key in _pages.keys():
		var p: Control = _pages[key]
		p.modulate = Color.WHITE
		p.scale = Vector2.ONE
		p.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for n in _anim_items:
		if is_instance_valid(n):
			(n as CanvasItem).modulate.a = 1.0
	_anim_items.clear()


func _set_page_y(v: float, page: Control) -> void:
	if is_instance_valid(page):
		page.offset_top = v
		page.offset_bottom = v


func _page_items(page: Control) -> Array:
	var items: Array = []
	var scroll: Node = page
	if page is HBoxContainer:
		scroll = page.get_child(0)
	var box: Node = scroll.get_child(0) if scroll.get_child_count() > 0 else null
	if box != null:
		for ch in box.get_children():
			if ch is Control and (ch as Control).visible and (ch is MarginContainer or ch is PanelContainer or ch is VBoxContainer):
				items.append(ch)
	if page is HBoxContainer and _preview_panel != null and page.get_child_count() > 1:
		items.insert(mini(2, items.size()), page.get_child(1))
	return items


## Reference page switch: the leaving page fades out with a 14 px slide (0.2 s), the entering one slides in 22 px (0.42 s) and its
## headings / cards appear one after another (45 ms apart, first 14). Direction follows the tab order. (No blur: Godot has no per-node blur.)
func _animate_pages(old_page: Control, new_page: Control, dir: int) -> void:
	for p in [old_page, new_page]:
		(p as Control).pivot_offset = (p as Control).size * 0.5
	new_page.modulate.a = 0.0
	new_page.scale = Vector2(0.99, 0.99)
	new_page.offset_top = float(dir) * 22.0
	new_page.offset_bottom = float(dir) * 22.0
	var items: Array = _page_items(new_page)
	for i in range(mini(items.size(), 14)):
		(items[i] as CanvasItem).modulate.a = 0.0
		_anim_items.append(items[i])
	var tw := create_tween().set_parallel(true)
	_page_tween = tw
	tw.tween_property(old_page, "modulate:a", 0.0, 0.2).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	tw.tween_property(old_page, "scale", Vector2(0.985, 0.985), 0.2).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	tw.tween_method(_set_page_y.bind(old_page), 0.0, float(-dir) * 14.0, 0.2).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	tw.tween_property(new_page, "modulate:a", 1.0, 0.42).set_delay(0.06).set_trans(Tween.TRANS_QUINT).set_ease(Tween.EASE_OUT)
	tw.tween_property(new_page, "scale", Vector2.ONE, 0.42).set_delay(0.06).set_trans(Tween.TRANS_QUINT).set_ease(Tween.EASE_OUT)
	tw.tween_method(_set_page_y.bind(new_page), float(dir) * 22.0, 0.0, 0.42).set_delay(0.06).set_trans(Tween.TRANS_QUINT).set_ease(Tween.EASE_OUT)
	for i in range(mini(items.size(), 14)):
		tw.tween_property(items[i], "modulate:a", 1.0, 0.52).set_delay(0.09 + float(i) * 0.045).set_trans(Tween.TRANS_QUINT).set_ease(Tween.EASE_OUT)
	tw.chain().tween_callback(func() -> void:
		if is_instance_valid(old_page) and old_page != _pages.get(_current_tab):
			old_page.visible = false
		_reset_page_anim())


# ------------------------------------------------------------------ toast
func _build_toast() -> void:
	_toast = PanelContainer.new()
	_toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast.add_theme_stylebox_override("panel", UI.box(Color(0.117647, 0.164706, 0.250980, 1.0), 30, Color(UI.REF_ACCENT.r, UI.REF_ACCENT.g, UI.REF_ACCENT.b, 0.4), 1, 18, 10))
	_toast_label = UI.rlabel("", 14, UI.REF_TEXT, 500)
	_toast_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast.add_child(_toast_label)
	_toast.modulate.a = 0.0
	_toast.visible = false
	_root.add_child(_toast)


## Reference toast: slides up 20 px while fading in (0.25 s), stays until 1.8 s, then fades out.
func _show_toast(msg: String) -> void:
	if _toast == null or not _open:
		return
	var c: Dictionary = TIERS[maxi(_tier_applied, 0)]
	_toast_label.text = msg
	_toast_label.add_theme_font_size_override("font_size", int(c["toast_f"]))
	_toast.reset_size()
	_toast.size = _toast.get_combined_minimum_size()
	var x: float = (_root.size.x - _toast.size.x) * 0.5
	var y: float = _root.size.y - _toast.size.y - float(c["toast_b"])
	_toast.position = Vector2(x, y + 20.0)
	_toast.visible = true
	if _toast_tween != null and _toast_tween.is_valid():
		_toast_tween.kill()
	var tw := create_tween().set_parallel(true)
	_toast_tween = tw
	tw.tween_property(_toast, "modulate:a", 1.0, 0.25)
	tw.tween_property(_toast, "position:y", y, 0.25).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.chain().tween_interval(1.55)
	tw.chain().tween_property(_toast, "modulate:a", 0.0, 0.25)
	tw.tween_property(_toast, "position:y", y + 20.0, 0.25)
	tw.chain().tween_callback(func() -> void: _toast.visible = false)


## Reset button look: translucent red + red border; armed (first press) = solid red with white text.
func _style_reset(armed: bool) -> void:
	var red: Color = UI.REF_DANGER
	var edge := Color(red.r, red.g, red.b, 0.25)
	var n: StyleBoxFlat
	var hv: StyleBoxFlat
	if armed:
		n = UI.box(red, 14, edge, 1, 13, 13)
		hv = UI.box(red.lightened(0.08), 14, edge, 1, 13, 13)
	else:
		n = UI.box(Color(red.r, red.g, red.b, 0.12), 14, edge, 1, 13, 13)
		hv = UI.box(Color(red.r, red.g, red.b, 0.2), 14, edge, 1, 13, 13)
	_reset_button.add_theme_stylebox_override("normal", n)
	_reset_button.add_theme_stylebox_override("hover", hv)
	_reset_button.add_theme_stylebox_override("pressed", hv)
	_reset_button.add_theme_stylebox_override("focus", n)
	var tc: Color = Color.WHITE if armed else UI.REF_DANGER_TEXT
	for c in ["font_color", "font_hover_color", "font_pressed_color", "font_disabled_color"]:
		_reset_button.add_theme_color_override(c, tc)


func _on_reset_pressed() -> void:
	if _reset_armed <= 0.0:
		_reset_armed = 3.0
		_reset_button.text = "اضغط مرة أخرى للتأكيد"
		_style_reset(true)
		return
	_reset_armed = 0.0
	_reset_button.text = "استعادة الإعدادات الافتراضية"
	_style_reset(false)
	GS.reset_all()
	_dirty_time = -1.0
	GS.apply(get_tree())
	_apply_overlays()
	_apply_preview_settings()
	_refresh_all()


# ------------------------------------------------------------------ row builders
func _make_page() -> Array:
	## returns [page root, VBox to fill]
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 0)
	scroll.add_child(box)
	return [scroll, box]
