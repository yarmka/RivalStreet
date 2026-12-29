extends CheckButton
## Reference toggle: 52x30 pill, off #2a3448, on accent->accent2 gradient, white 24px knob with a shadow. Still a CheckButton (BaseButton, toggle_mode),
## so the touch layer (_find_at / _press_button) works unchanged. The control is 56x44 for fingers; the pill is drawn centred in it.

const UI = preload("res://ui/UIKit.gd")
const PILL := Vector2(52, 30)

var _t: float = 0.0
var _goal: bool = false
var _tween: Tween
var _first: bool = true


func _init() -> void:
	focus_mode = Control.FOCUS_NONE
	text = ""
	custom_minimum_size = Vector2(56, 44)
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var empty := StyleBoxEmpty.new()
	for n in ["normal", "pressed", "hover", "hover_pressed", "disabled", "focus"]:
		add_theme_stylebox_override(n, empty)
	var blank: Texture2D = ImageTexture.create_from_image(Image.create(1, 1, false, Image.FORMAT_RGBA8))
	for n in ["checked", "unchecked", "checked_disabled", "unchecked_disabled", "checked_mirrored", "unchecked_mirrored", "checked_disabled_mirrored", "unchecked_disabled_mirrored"]:
		add_theme_icon_override(n, blank)


func _draw() -> void:
	var on: bool = button_pressed
	if _first:
		_first = false
		_goal = on
		_t = 1.0 if on else 0.0
	elif on != _goal:
		_goal = on
		if _tween != null and _tween.is_valid():
			_tween.kill()
		_tween = create_tween()
		_tween.tween_method(_set_t, _t, 1.0 if on else 0.0, 0.2).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	var origin: Vector2 = ((size - PILL) * 0.5).round()
	var rect := Rect2(origin, PILL)
	draw_style_box(UI.box(UI.REF_TOGGLE_OFF, 15), rect)
	if _t > 0.001:
		draw_texture_rect(UI.grad_tex(UI.REF_ACCENT, UI.REF_ACCENT2, 52, 30, 15.0), rect, false, Color(1, 1, 1, _t))
	var rtl: bool = is_layout_rtl()
	var x_off: float = 3.0 + 22.0 * _t
	var cx: float = (rect.position.x + PILL.x - x_off - 12.0) if rtl else (rect.position.x + x_off + 12.0)
	var cy: float = rect.position.y + 15.0
	draw_circle(Vector2(cx, cy + 2.0), 12.5, Color(0, 0, 0, 0.28))
	draw_circle(Vector2(cx, cy), 12.0, Color.WHITE)
	if disabled:
		draw_rect(rect, Color(0, 0, 0, 0))


func _set_t(v: float) -> void:
	_t = v
	queue_redraw()
