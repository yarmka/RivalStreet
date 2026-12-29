extends CanvasLayer
class_name DeathScreen
## Death sequence, built entirely in code (no extra scene needed):
##  1. the whole screen fades to black & white (ui/death_grayscale.gdshader),
##  2. a thin line opens in the middle of the screen into a dark band and the red word "wasted" appears on it,
##  3. where the old respawn button was, a round timer counts RESPAWN_DELAY seconds: a dark disc with a red ring around
##     it, and the red ring shrinks (no numbers), then the player respawns by itself,
##  4. every sound in the game plays slowed down (AudioServer.playback_speed_scale) for the whole death time.
## Extra polish: smooth red damage vignette (gradient, not hard rectangles) + a slow red pulse at low health,
## death look with film grain / chromatic fringe / red heartbeat vignette, red hairlines on the band, a light sweep
## across the band, and the whole HUD fades out while dead (TouchControls does that).
## It listens to the player's HealthComponent (died / revived), so Player.gd needs no extra calls.

const RESPAWN_DELAY: float = 5.0
const SPECTATE_DELAY: float = 2.6   # ماب الـFPS: بعد "wasted" الشاشة تتنظف ويبدأ المشاهد
const LOW_HEALTH_RATIO: float = 0.30
const HIT_DECAY: float = 1.6
const SLOW_AUDIO_SCALE: float = 0.35
const SLOW_TIME_SCALE: float = 0.3   # the whole game (physics, animation, particles) runs in slow motion while the death screen is up
const GRAY_FADE_TIME: float = 0.7
const BAND_HEIGHT_RATIO: float = 0.24
const TEXT_COLOR := Color(0.80, 0.06, 0.09, 1.0)
const RING_COLOR := Color(0.88, 0.06, 0.08, 1.0)
const DEATH_TEXT: String = "wasted"

var _player: Node
var _dead: bool = false
var _respawn_sent: bool = false
var _t: float = 0.0
var _gray_amount: float = 0.0
var _timer_alpha: float = 0.0
var _view: Vector2 = Vector2(1152.0, 648.0)
var _s: float = 1.0
var _root: Control
var _gray_rect: ColorRect
var _gray_material: ShaderMaterial
var _band: ColorRect
var _label: Label
var _timer_canvas: Control
var _vig_rect: ColorRect
var _vig_material: ShaderMaterial
var _hit: float = 0.0
var _low: float = 0.0
var _clock: float = 0.0
var _line_top: ColorRect
var _line_bottom: ColorRect
var _sweep: ColorRect
var _fx_tween: Tween
var _audio_tween: Tween
var _time_tween: Tween
var _spec: Node = null


func _ready() -> void:
	layer = 50 # above the touch HUD (10), below the pause menu and the camera blur
	_root = Control.new()
	_root.name = "DeathRoot"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)

	_vig_rect = ColorRect.new()
	_vig_rect.name = "DamageVignette"
	_vig_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_vig_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var vshader := ResourceTrace.load_res("res://ui/damage_vignette.gdshader") as Shader
	if vshader != null:
		_vig_material = ShaderMaterial.new()
		_vig_material.shader = vshader
		_vig_rect.material = _vig_material
		_vig_rect.color = Color.WHITE
	else:
		_vig_rect.visible = false
	_root.add_child(_vig_rect)

	_gray_rect = ColorRect.new()
	_gray_rect.name = "Gray"
	_gray_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_gray_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var shader := ResourceTrace.load_res("res://ui/death_grayscale.gdshader") as Shader
	if shader != null:
		_gray_material = ShaderMaterial.new()
		_gray_material.shader = shader
		_gray_material.set_shader_parameter("amount", 0.0)
		_gray_rect.material = _gray_material
		_gray_rect.color = Color.WHITE
	else:
		push_warning("DeathScreen: grayscale shader could not be loaded, using a grey tint instead.")
		_gray_rect.color = Color(0.5, 0.5, 0.5, 0.0)
	_gray_rect.visible = false
	_root.add_child(_gray_rect)

	_band = ColorRect.new()
	_band.name = "Band"
	_band.color = Color(0.0, 0.0, 0.0, 0.66)
	_band.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_band.visible = false
	_root.add_child(_band)

	_line_top = ColorRect.new()
	_line_top.color = Color(0.85, 0.05, 0.08, 0.9)
	_line_top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_line_top.visible = false
	_root.add_child(_line_top)
	_line_bottom = ColorRect.new()
	_line_bottom.color = Color(0.85, 0.05, 0.08, 0.9)
	_line_bottom.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_line_bottom.visible = false
	_root.add_child(_line_bottom)
	_sweep = ColorRect.new()
	_sweep.color = Color(1.0, 0.25, 0.22, 0.10)
	_sweep.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_sweep.visible = false
	_root.add_child(_sweep)

	_label = Label.new()
	_label.name = "WastedLabel"
	_label.text = DEATH_TEXT
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var font := FontVariation.new()
	font.base_font = ThemeDB.fallback_font
	font.variation_embolden = 0.9
	font.variation_transform = Transform2D(Vector2(1.0, 0.0), Vector2(0.2, 1.0), Vector2.ZERO) # synthetic italic
	_label.add_theme_font_override("font", font)
	_label.add_theme_color_override("font_color", TEXT_COLOR)
	_label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.85))
	_label.add_theme_constant_override("shadow_offset_x", 3)
	_label.add_theme_constant_override("shadow_offset_y", 4)
	_label.visible = false
	_root.add_child(_label)

	_timer_canvas = Control.new()
	_timer_canvas.name = "RespawnTimer"
	_timer_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_timer_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_timer_canvas.draw.connect(_draw_timer)
	_root.add_child(_timer_canvas)

	get_viewport().size_changed.connect(_layout)
	_layout()
	_bind_player()


func _exit_tree() -> void:
	# never leave the whole game's audio slowed down
	AudioServer.playback_speed_scale = 1.0
	Engine.time_scale = 1.0
	if get_viewport() != null and get_viewport().size_changed.is_connected(_layout):
		get_viewport().size_changed.disconnect(_layout)


func _layout() -> void:
	if _root == null:
		return
	_view = get_viewport().get_visible_rect().size
	_s = clampf(minf(_view.x / 1600.0, _view.y / 720.0), 0.4, 1.4)
	var band_height: float = _view.y * BAND_HEIGHT_RATIO
	_band.size = Vector2(_view.x, band_height)
	_band.position = Vector2(0.0, (_view.y - band_height) * 0.5)
	_band.pivot_offset = _band.size * 0.5
	var line_h: float = maxf(2.0, 2.5 * _s)
	_line_top.size = Vector2(_view.x, line_h)
	_line_top.position = Vector2(0.0, _band.position.y - line_h * 0.5)
	_line_bottom.size = Vector2(_view.x, line_h)
	_line_bottom.position = Vector2(0.0, _band.position.y + band_height - line_h * 0.5)
	_sweep.size = Vector2(_view.x * 0.18, band_height)
	_label.size = _band.size
	_label.position = _band.position
	_label.pivot_offset = _label.size * 0.5
	_label.add_theme_font_size_override("font_size", int(band_height * 0.66))
	_timer_canvas.queue_redraw()


func _bind_player() -> void:
	var players: Array[Node] = get_tree().get_nodes_in_group("player")
	if players.is_empty():
		return
	var candidate: Node = players[0]
	var health = candidate.get("health") # the player's HealthComponent (left untyped on purpose)
	if health == null:
		return
	_player = candidate
	if not health.died.is_connected(_on_died):
		health.died.connect(_on_died)
	if not health.damaged.is_connected(_on_damaged):
		health.damaged.connect(_on_damaged)
	if not health.health_changed.is_connected(_on_health_changed):
		health.health_changed.connect(_on_health_changed)
	_on_health_changed(health.health, health.max_health)
	if not health.revived.is_connected(_on_revived):
		health.revived.connect(_on_revived)
	if health.is_dead and not _dead:
		_on_died(Vector3.ZERO)


func _process(delta: float) -> void:
	if _player == null or not is_instance_valid(_player):
		_player = null
		_bind_player()
	_clock += delta
	_hit = maxf(0.0, _hit - delta * HIT_DECAY)
	var beat: float = pow(maxf(0.0, sin(_clock * (TAU / 1.1))), 6.0) # slow heartbeat
	if _vig_material != null:
		var vig_i: float = 0.0 if _dead else _hit
		var vig_l: float = 0.0 if _dead else _low
		# a full-screen shader pass costs fill-rate on every frame even when it draws nothing (alpha 0):
		# keep the rect hidden unless there is a hit flash or a low-health warning to show
		var vig_on: bool = vig_i > 0.003 or vig_l > 0.003
		if _vig_rect.visible != vig_on:
			_vig_rect.visible = vig_on
		if vig_on:
			_vig_material.set_shader_parameter("intensity", vig_i)
			_vig_material.set_shader_parameter("low", vig_l)
			_vig_material.set_shader_parameter("pulse", beat)
	if _gray_material != null and _dead:
		_gray_material.set_shader_parameter("pulse", beat)
		_gray_material.set_shader_parameter("time_s", fposmod(_clock, 100.0))
	if _dead:
		if _sweep.visible:
			var k: float = fposmod(_t * 0.35, 1.0)
			_sweep.position = Vector2(lerpf(-_sweep.size.x, _view.x, k), _band.position.y)
		_t += delta / maxf(Engine.time_scale, 0.05)   # real seconds: the slow motion does not stretch the respawn time
		var hold: bool = _fps_hold()
		# ماب الـFPS: ما يرجع يظهر وسط الجولة، ينتظر لين تبدأ الجولة الجاية
		if _t >= RESPAWN_DELAY and not _respawn_sent and _player != null and not hold:
			_respawn_sent = true
			_slow_time(false)
			_player.call("respawn")
	if _timer_alpha > 0.005 or _dead:
		_timer_canvas.queue_redraw()


func _on_died(_hit_direction: Vector3) -> void:
	_dead = true
	_respawn_sent = false
	_t = 0.0
	_kill_fx_tween()
	_set_gray(0.0)
	_gray_rect.visible = true
	_band.visible = true
	_line_top.visible = true
	_line_bottom.visible = true
	_line_top.modulate.a = 0.0
	_line_bottom.modulate.a = 0.0
	_sweep.visible = true
	_sweep.modulate.a = 0.0
	_band.scale = Vector2(1.0, 0.012) # starts as a thin line in the middle of the screen
	_band.modulate.a = 0.0
	_label.visible = true
	_label.modulate.a = 0.0
	_label.scale = Vector2(1.18, 1.18)
	_timer_alpha = 0.0

	_fx_tween = create_tween()
	_fx_tween.set_ignore_time_scale(true)
	_fx_tween.set_parallel(true)
	_fx_tween.tween_method(_set_gray, 0.0, 1.0, GRAY_FADE_TIME).set_trans(Tween.TRANS_SINE)
	_fx_tween.tween_property(_band, "modulate:a", 1.0, 0.2).set_delay(0.2)
	_fx_tween.tween_property(_band, "scale:y", 1.0, 0.45).set_delay(0.35).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_fx_tween.tween_property(_line_top, "modulate:a", 1.0, 0.4).set_delay(0.6)
	_fx_tween.tween_property(_line_bottom, "modulate:a", 1.0, 0.4).set_delay(0.6)
	_fx_tween.tween_property(_sweep, "modulate:a", 1.0, 0.6).set_delay(1.0)
	_fx_tween.tween_property(_label, "modulate:a", 1.0, 0.5).set_delay(0.7)
	_fx_tween.tween_property(_label, "scale", Vector2.ONE, 0.8).set_delay(0.7).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_fx_tween.tween_property(self, "_timer_alpha", 1.0, 0.5).set_delay(0.9)
	_slow_audio(true)
	_slow_time(true)


func _on_damaged(amount: float, _hit_direction: Vector3) -> void:
	_hit = clampf(maxf(_hit, 0.55 + amount * 0.02), 0.0, 1.0)


func _on_health_changed(current: float, maximum: float) -> void:
	_low = clampf(1.0 - (current / maxf(maximum, 0.001)) / LOW_HEALTH_RATIO, 0.0, 1.0) if current > 0.0 else 0.0


func _fps_hold() -> bool:
	var lan: Node = get_tree().get_first_node_in_group("lan_net")
	return lan != null and lan.has_method("fps_hold_respawn") and bool(lan.call("fps_hold_respawn"))


func _fps_has_targets() -> bool:
	var lan: Node = get_tree().get_first_node_in_group("lan_net")
	return lan != null and lan.has_method("fps_spectate_list") and not (lan.call("fps_spectate_list") as Array).is_empty()


func _end_spectate() -> void:
	if _spec != null and is_instance_valid(_spec):
		_spec.queue_free()
	_spec = null


func _on_revived() -> void:
	_end_spectate()
	_hit = 0.0
	_dead = false
	_respawn_sent = false
	_kill_fx_tween()
	_fx_tween = create_tween()
	_fx_tween.set_ignore_time_scale(true)
	_fx_tween.set_parallel(true)
	_fx_tween.tween_method(_set_gray, _gray_amount, 0.0, 0.35)
	_fx_tween.tween_property(_band, "modulate:a", 0.0, 0.25)
	_fx_tween.tween_property(_label, "modulate:a", 0.0, 0.25)
	_fx_tween.tween_property(_line_top, "modulate:a", 0.0, 0.25)
	_fx_tween.tween_property(_line_bottom, "modulate:a", 0.0, 0.25)
	_fx_tween.tween_property(_sweep, "modulate:a", 0.0, 0.25)
	_fx_tween.tween_property(self, "_timer_alpha", 0.0, 0.2)
	_fx_tween.tween_callback(_hide_all).set_delay(0.4)
	_slow_audio(false)
	_slow_time(false)


func _hide_all() -> void:
	_gray_rect.visible = false
	_band.visible = false
	_label.visible = false
	_line_top.visible = false
	_line_bottom.visible = false
	_sweep.visible = false
	_timer_alpha = 0.0
	_set_gray(0.0)
	_timer_canvas.queue_redraw()


func _kill_fx_tween() -> void:
	if _fx_tween != null and _fx_tween.is_valid():
		_fx_tween.kill()


func _set_gray(value: float) -> void:
	_gray_amount = clampf(value, 0.0, 1.0)
	if _gray_material != null:
		_gray_material.set_shader_parameter("amount", _gray_amount)
	elif _gray_rect != null:
		_gray_rect.color = Color(0.5, 0.5, 0.5, 0.5 * _gray_amount)


## Every sound slows down while the player is dead (pitch and speed together), then returns to normal.
func _slow_audio(slow: bool) -> void:
	if _audio_tween != null and _audio_tween.is_valid():
		_audio_tween.kill()
	_audio_tween = create_tween()
	_audio_tween.set_ignore_time_scale(true)
	_audio_tween.set_trans(Tween.TRANS_SINE)
	var target: float = SLOW_AUDIO_SCALE if slow else 1.0
	var duration: float = 0.4 if slow else 0.5
	_audio_tween.tween_property(AudioServer, "playback_speed_scale", target, duration)


## Slow motion of the whole game while the player is dead (single player only: online, every device must run at the same speed).
func _slow_time(slow: bool) -> void:
	if _time_tween != null and _time_tween.is_valid():
		_time_tween.kill()
	if slow:
		var lan: Node = get_tree().get_first_node_in_group("lan_net")
		if _fps_hold() or (lan != null and lan.has_method("is_online") and bool(lan.call("is_online"))):
			return
	_time_tween = create_tween()
	_time_tween.set_ignore_time_scale(true)
	_time_tween.set_trans(Tween.TRANS_SINE)
	_time_tween.tween_property(Engine, "time_scale", SLOW_TIME_SCALE if slow else 1.0, 0.35 if slow else 0.25)


## The respawn timer: a dark disc, a red ring around it, and the ring shrinks clockwise until it is gone. No numbers.
func _draw_timer() -> void:
	if _timer_alpha <= 0.005 or _fps_hold():
		return
	var c: Control = _timer_canvas
	var centre := Vector2(_view.x * 0.5, _view.y * 0.80)
	var a: float = _timer_alpha
	var disc_radius: float = 54.0 * _s
	var ring_radius: float = disc_radius + 17.0 * _s
	var ring_width: float = 9.0 * _s
	var remaining: float = clampf(1.0 - _t / RESPAWN_DELAY, 0.0, 1.0)

	c.draw_circle(centre, disc_radius, Color(0.07, 0.07, 0.08, 0.84 * a), true, -1.0, true)
	c.draw_arc(centre, disc_radius, 0.0, TAU, 40, Color(0.86, 0.84, 0.83, 0.5 * a), 2.0 * _s, true)
	# faint track so the shrinking is easy to follow
	c.draw_arc(centre, ring_radius, 0.0, TAU, 48, Color(0.55, 0.04, 0.05, 0.22 * a), ring_width, true)
	if remaining > 0.002:
		var start_angle: float = -PI * 0.5 + TAU * (1.0 - remaining)
		var end_angle: float = -PI * 0.5 + TAU
		var ring := RING_COLOR
		ring.a = a
		c.draw_arc(centre, ring_radius, start_angle, end_angle, 48, ring, ring_width, true)
