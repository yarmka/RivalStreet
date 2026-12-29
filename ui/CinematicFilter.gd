class_name CinematicFilter
extends CanvasLayer
## Cinematic colour filter over the 3D picture (ui/cinematic_filter.gdshader). Owned by ui/SettingsScreen.gd.
##   set_base(0..1)   the permanent look = the "الفلتر السينمائي" slider of the settings (0 = off: the layer is hidden, no cost)
## The map-entry cinematic (Player.begin_map_intro / play_map_intro / _finish_intro) talks to it through the group "cinematic_filter":
##   intro_begin()    black screen + the strongest look (while the loading screen is still up)
##   intro_reveal(s)  fades in from black over s seconds
##   intro_end(s)     the look relaxes back to the permanent level over s seconds
## It sits under the HUD (10) and the vignette overlay (5 -> this is 6), and is hidden in the main menu (the 3D view is off there).

const SHADER: Shader = preload("res://ui/cinematic_filter.gdshader")

var _rect: ColorRect          # full shader (reads the screen): ONLY during the entry cinematic
var _cheap: TextureRect       # normal play: a small baked picture, no screen copy, no per-pixel maths
var _baked_for := -1.0
var _mat: ShaderMaterial
var _base := 0.7
var _intro := 0.0
var _fade := 0.0
var _tw: Tween
var _check := 0.0


func _ready() -> void:
	layer = 6
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_to_group("cinematic_filter")
	_rect = ColorRect.new()
	_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rect.color = Color.WHITE
	_mat = ShaderMaterial.new()
	_mat.shader = SHADER
	_rect.material = _mat
	add_child(_rect)
	_cheap = TextureRect.new()
	_cheap.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_cheap.stretch_mode = TextureRect.STRETCH_SCALE
	_cheap.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_cheap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_cheap)
	_refresh()


func set_base(a: float) -> void:
	_base = clampf(a, 0.0, 1.0)
	_refresh()


func intro_begin() -> void:
	_kill()
	_intro = 1.0
	_fade = 1.0
	_refresh()


func intro_reveal(secs: float = 1.8) -> void:
	_kill()
	_tw = create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_tw.tween_method(_set_fade, _fade, 0.0, secs).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)


func intro_end(secs: float = 2.0) -> void:
	_kill()
	_tw = create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS).set_parallel(true)
	_tw.tween_method(_set_intro, _intro, 0.0, secs).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_tw.tween_method(_set_fade, _fade, 0.0, minf(secs, 0.8))


func _kill() -> void:
	if _tw != null and _tw.is_valid():
		_tw.kill()
	_tw = null


func _set_intro(v: float) -> void:
	_intro = v
	_refresh()


func _set_fade(v: float) -> void:
	_fade = v
	_refresh()


func _refresh() -> void:
	if _mat == null:
		return
	_mat.set_shader_parameter("amount", _base)
	_mat.set_shader_parameter("intro", _intro)
	_mat.set_shader_parameter("fade", _fade)
	_update_visible()


func _update_visible() -> void:
	if _rect == null or _cheap == null:
		return
	var vp := get_viewport()
	var in_game: bool = vp != null and not vp.disable_3d
	var cinematic: bool = _intro > 0.001 or _fade > 0.001
	_rect.visible = in_game and cinematic
	_cheap.visible = in_game and not cinematic and _base > 0.01
	if _cheap.visible and not is_equal_approx(_baked_for, _base):
		_baked_for = _base
		_cheap.texture = _bake(_base)


## The permanent look as one picture: slightly lifted blacks + corner shade (same numbers as the shader).
static func _bake(k: float) -> ImageTexture:
	var img := Image.create(160, 90, false, Image.FORMAT_RGBA8)
	var lift := Color(0.45, 0.50, 0.65)
	var a1: float = 0.04 * k
	for y in 90:
		for x in 160:
			var c := Vector2((x + 0.5) / 160.0 - 0.5, (y + 0.5) / 90.0 - 0.5)
			var v: float = smoothstep(0.20, 0.95, c.length_squared() * 2.3) * 0.30 * k
			var a: float = 1.0 - (1.0 - a1) * (1.0 - v)
			var m: float = a1 * (1.0 - v) / maxf(a, 0.0001)
			img.set_pixel(x, y, Color(lift.r * m, lift.g * m, lift.b * m, a))
	return SafeTex.from_image(img)


func _process(delta: float) -> void:
	_check -= delta
	if _check <= 0.0:
		_check = 0.25
		_update_visible()
