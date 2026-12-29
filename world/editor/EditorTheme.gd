extends RefCounted
## One dark, readable look for every editor panel.

static func box(color: Color, pad := 8.0) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = color
	s.set_corner_radius_all(6)
	s.set_content_margin_all(pad)
	s.content_margin_left = pad + 4.0
	s.content_margin_right = pad + 4.0
	return s


static func make() -> Theme:
	var t := Theme.new()
	var panel := box(Color(0.09, 0.11, 0.14, 0.96), 8.0)
	panel.set_border_width_all(1)
	panel.border_color = Color(0.25, 0.32, 0.42)
	t.set_stylebox("panel", "PanelContainer", panel)
	t.set_color("font_color", "Label", Color(0.82, 0.86, 0.92))
	var focus := box(Color(0, 0, 0, 0), 6.0)
	focus.set_border_width_all(1)
	focus.border_color = Color(0.3, 0.65, 1.0)
	t.set_stylebox("focus", "LineEdit", focus)
	for pair in [["normal", Color(0.19, 0.22, 0.27)], ["hover", Color(0.26, 0.30, 0.37)],
			["pressed", Color(0.22, 0.46, 0.74)], ["disabled", Color(0.14, 0.15, 0.18, 0.8)]]:
		t.set_stylebox(pair[0], "Button", box(pair[1], 5.0))
	t.set_stylebox("normal", "LineEdit", box(Color(0.06, 0.07, 0.09), 6.0))
	t.default_font_size = 13
	return t


static func mark(b: Button, on: bool) -> void:
	if on:
		b.add_theme_stylebox_override("normal", box(Color(0.20, 0.52, 0.84), 3.0))
		b.add_theme_stylebox_override("hover", box(Color(0.25, 0.58, 0.90), 3.0))
	else:
		b.remove_theme_stylebox_override("normal")
		b.remove_theme_stylebox_override("hover")
