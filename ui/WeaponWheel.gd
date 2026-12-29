extends CanvasLayer
## Weapon wheel (opened by tapping the band above the health bar). Layout copied from the reference screenshot (1600x720):
## a dark ring split into equal segments, one white silhouette per weapon, the equipped one in red,
## the weapon name between two arrows in the middle. Segments = WeaponDB.LIST.size(), so no empty slots.
## Tap a weapon = equip + close. Arrows = previous / next weapon. Tap outside the ring = close.

signal weapon_selected(index: int)
signal closed

const WeaponDB = preload("res://ui/WeaponDB.gd")
const UIKit = preload("res://ui/UIKit.gd")
const WeaponSfx = preload("res://ui/WeaponSfx.gd")

## Dark gradient from the screen edges while the wheel is open (and a short fade after it closes).
const VIGNETTE := """
shader_type canvas_item;
uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear_mipmap;
uniform float strength = 0.0;
void fragment() {
	vec3 sharp = textureLod(screen_texture, SCREEN_UV, 0.0).rgb;
	vec3 blur = textureLod(screen_texture, SCREEN_UV, 3.0).rgb;
	vec3 c = mix(sharp, blur, clamp(strength * 1.2, 0.0, 1.0));
	c *= 1.0 - 0.72 * strength;
	COLOR = vec4(c, 1.0);
}
"""

const REF_CENTER_Y := 368.0
const R_OUT := 330.0
const R_IN := 212.0
const R_ICON := 272.0
const ARROW_DX := 107.0
const ARROW_R := 36.0
const SEG_FILL := Color(0.10, 0.09, 0.09, 0.58)
const SEG_FILL_ALT := Color(0.30, 0.28, 0.27, 0.50)
const SEG_RED := Color(0.86, 0.14, 0.12, 0.74)
const RIM := Color(0.0, 0.0, 0.0, 0.40)
const GAP := Color(0.55, 0.45, 0.36, 0.55)

var is_open: bool = false
var _s: float = 1.0
var _center: Vector2 = Vector2(576, 324)
var _t: float = 0.0
var _canvas: Control
var _vignette: ColorRect
var _vmat: ShaderMaterial
var _swallow_until: int = 0
var _scale_before: float = -1.0   # 3D scale saved while the background is fully blurred (-1 = not lowered)
var _scale_low: float = 0.0


func _ready() -> void:
	layer = 12
	var sh := Shader.new()
	sh.code = VIGNETTE
	_vmat = ShaderMaterial.new()
	_vmat.shader = sh
	_vignette = ColorRect.new()
	_vignette.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vignette.material = _vmat
	add_child(_vignette)
	_canvas = Control.new()
	_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_canvas)
	_canvas.draw.connect(_draw_wheel)
	visible = false


## scale = HUD scale of TouchControls, safe = safe-area rect (screen px).
func open(scale: float, safe: Rect2) -> void:
	_s = scale
	_center = Vector2(safe.position.x + safe.size.x * 0.5, safe.position.y + REF_CENTER_Y * _s)
	is_open = true
	_t = 0.0
	visible = true
	_swallow_until = Time.get_ticks_msec() + 150
	_canvas.queue_redraw()


func close() -> void:
	if not is_open:
		return
	is_open = false   # stays visible until the fade-out finishes
	closed.emit()


func _process(delta: float) -> void:
	if not visible:
		return
	_t = move_toward(_t, 1.0 if is_open else 0.0, delta * (7.0 if is_open else 5.0))
	_vmat.set_shader_parameter("strength", _t * 0.88)
	# fully open = the background is blurred to 1/8 and darkened: half 3D resolution under it cannot be seen. The HUD is not affected.
	_low_3d(is_open and _t >= 1.0)
	if not is_open and _t <= 0.0:
		visible = false
	_canvas.queue_redraw()


func _low_3d(on: bool) -> void:
	if on == (_scale_before >= 0.0):
		return
	var vp := get_tree().root
	if on:
		_scale_before = vp.scaling_3d_scale
		_scale_low = maxf(_scale_before * 0.5, 0.25)
		vp.scaling_3d_scale = _scale_low
	else:
		if is_equal_approx(vp.scaling_3d_scale, _scale_low):   # changed by someone else meanwhile: keep theirs
			vp.scaling_3d_scale = _scale_before
		_scale_before = -1.0


func _exit_tree() -> void:
	_low_3d(false)


func _segment_angle(i: int) -> float:
	var vis: Array[int] = WeaponDB.visible_indices()
	var n := vis.size()
	var step := TAU / float(n)
	var fist := maxi(vis.find(WeaponDB.index_of("fist")), 0)
	return PI * 0.5 + float(i - fist) * step   # the fist segment sits at the bottom (screen angle 90 deg)


func _input(event: InputEvent) -> void:
	if not is_open:
		return
	var pos := Vector2.ZERO
	if event is InputEventScreenTouch and (event as InputEventScreenTouch).pressed:
		pos = (event as InputEventScreenTouch).position
	elif event is InputEventMouseButton and (event as InputEventMouseButton).pressed and not DisplayServer.is_touchscreen_available():
		pos = (event as InputEventMouseButton).position
	elif event is InputEventScreenTouch or event is InputEventScreenDrag or event is InputEventMouseButton or event is InputEventMouseMotion:
		get_viewport().set_input_as_handled()
		return
	else:
		return
	get_viewport().set_input_as_handled()
	if Time.get_ticks_msec() < _swallow_until:
		return
	var d := pos - _center
	var vis: Array[int] = WeaponDB.visible_indices()
	var cur := WeaponDB.current_index()
	var cur_pos := maxi(vis.find(cur), 0)
	if (pos - (_center + Vector2(-ARROW_DX, 0) * _s)).length() <= ARROW_R * _s * 1.15:
		WeaponSfx.play(self, "tick")
		weapon_selected.emit(vis[posmod(cur_pos - 1, vis.size())])
		return
	if (pos - (_center + Vector2(ARROW_DX, 0) * _s)).length() <= ARROW_R * _s * 1.15:
		WeaponSfx.play(self, "tick")
		weapon_selected.emit(vis[posmod(cur_pos + 1, vis.size())])
		return
	var dist := d.length()
	if dist >= R_IN * _s and dist <= R_OUT * _s * 1.04:
		var n := vis.size()
		var best := 0
		var best_diff := 99.0
		for i in n:
			var diff := absf(angle_difference(_segment_angle(i), d.angle()))
			if diff < best_diff:
				best_diff = diff
				best = i
		if vis[best] != cur:
			WeaponSfx.play(self, "equip")   # sound only when the weapon really changes
		weapon_selected.emit(vis[best])
		close()
		return
	if dist > R_OUT * _s:
		close()


func _ring_poly(a0: float, a1: float, r0: float, r1: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var steps := maxi(6, int(absf(a1 - a0) / 0.06))
	for k in steps + 1:
		var a := lerpf(a0, a1, float(k) / float(steps))
		pts.append(_center + Vector2(cos(a), sin(a)) * r1)
	for k in range(steps, -1, -1):
		var a := lerpf(a0, a1, float(k) / float(steps))
		pts.append(_center + Vector2(cos(a), sin(a)) * r0)
	return pts


func _draw_wheel() -> void:
	if _t <= 0.001:
		return
	var c := _canvas
	var k := _s * lerpf(0.92, 1.0, _t)
	var a_mul := _t
	var vis: Array[int] = WeaponDB.visible_indices()
	var n := vis.size()
	var step := TAU / float(n)
	var cur := maxi(vis.find(WeaponDB.current_index()), 0)
	var r_in := R_IN * k
	var r_out := R_OUT * k
	# inner glass disc
	c.draw_circle(_center, r_in, Color(0.12, 0.11, 0.11, 0.30 * a_mul), true, -1.0, true)
	for i in n:
		var mid := _segment_angle(i)
		var a0 := mid - step * 0.5
		var a1 := mid + step * 0.5
		var col := SEG_RED if i == cur else (SEG_FILL if i % 2 == 0 else SEG_FILL_ALT)
		col.a *= a_mul
		c.draw_colored_polygon(_ring_poly(a0, a1, r_in, r_out), col)
		var g := GAP
		g.a *= a_mul
		c.draw_line(_center + Vector2(cos(a0), sin(a0)) * r_in, _center + Vector2(cos(a0), sin(a0)) * r_out, g, 2.0 * k, true)
		if i == cur:
			c.draw_arc(_center, r_out - 2.0 * k, a0, a1, 24, Color(0.95, 0.2, 0.18, 0.9 * a_mul), 4.0 * k, true)
	# icons
	for i in n:
		var d := WeaponDB.data(vis[i])
		var tex: Texture2D = WeaponDB.icon(String(d["id"]))
		if tex == null:
			continue
		var mid := _segment_angle(i)
		var sz := tex.get_size() * k
		var p := _center + Vector2(cos(mid), sin(mid)) * R_ICON * k
		c.draw_texture_rect(tex, Rect2(p - sz * 0.5, sz), false, Color(1, 1, 1, 0.97 * a_mul))
	# name between the two arrows
	var font: Font = UIKit.font(true)
	var name_text := String(WeaponDB.data(vis[cur])["name"])
	var fs := int(26.0 * k)
	var tw := font.get_string_size(name_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	c.draw_string(font, _center + Vector2(-tw * 0.5, fs * 0.36), name_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(1, 1, 1, 0.95 * a_mul))
	for side in [-1.0, 1.0]:
		var ap: Vector2 = _center + Vector2(ARROW_DX * side, 0.0) * k
		c.draw_circle(ap, ARROW_R * k, Color(0.32, 0.30, 0.30, 0.62 * a_mul), true, -1.0, true)
		var h := 12.0 * k
		var tri := PackedVector2Array([ap + Vector2(side * h * 0.9, 0.0), ap + Vector2(-side * h * 0.7, -h), ap + Vector2(-side * h * 0.7, h)])
		c.draw_colored_polygon(tri, Color(0.9, 0.9, 0.9, 0.9 * a_mul))
