@tool
extends Control

const Icons = preload("res://ui/Icons.gd")
const UIKit = preload("res://ui/UIKit.gd")
const WeaponDB = preload("res://ui/WeaponDB.gd")
const Wallet = preload("res://ui/Wallet.gd")
const _NC = preload("res://world/city2/NewCity.gd")
## Editable minimap panel + health strip (everything here is normal nodes: open ui/Minimap.tscn and move/recolor them).
## Size is 355 x 190 in the 1600x720 reference layout; TouchControls places it at the top-right and scales it.
## Ammo count (magazine / reserve), a direction arrow, a vehicle icon and the weapon icon are drawn directly on the lower part of the map (no dark band).
## Under it: the health bar. Call set_ammo(mag, reserve) to update the numbers, set_weapon(id) to change the weapon icon.
## Behind the band: a radar map. No buildings are drawn; only people close to the player show up, as red dots
## (nodes in the groups radar_target / npc / enemy / remote_player, or another node of the group "player").
## The radar is rotated with the camera, so up on the map = the direction you look.
## Tapping the band opens the weapon wheel (TouchControls does the hit test, see BAND_RECT).

@export var normal_color: Color = Color(0.90, 0.87, 0.86, 0.92)
@export var ammo_mag: int = 32
@export var ammo_reserve: int = 320
@export var panel_color: Color = Color(0.06, 0.05, 0.05, 0.64)
@export var weapon_color: Color = Color(0.93, 0.94, 0.96, 0.96)
@export var map_color: Color = Color(0.43, 0.43, 0.44, 0.90)
@export var map_line_color: Color = Color(0, 0, 0, 0.13)
@export var blip_color: Color = Color(0.95, 0.12, 0.10, 1.0)
## Pixels per metre on the radar (map is 345 x 158 px, the player is in its centre).
@export_range(0.5, 6.0) var radar_px_per_m: float = 1.5
@export var damage_color: Color = Color(0.92, 0.10, 0.08, 0.96)
## Seconds the bar stays fully red after a hit, then it fades back to normal_color over damage_fade seconds.
@export var damage_hold: float = 1.2
@export var damage_fade: float = 0.6
## Recovery: when health goes up the bar turns a little green and fades back to white.
@export var heal_color: Color = Color(0.40, 0.92, 0.45, 0.96)
@export var heal_hold: float = 0.35
@export var heal_fade: float = 0.75
@export_range(0.0, 1.0) var preview_health: float = 1.0:
	set(value):
		preview_health = value
		_ratio = value
		_trail = value
		_apply()

@onready var _fill: ColorRect = get_node_or_null("HealthStrip/Fill")
@onready var _trail_rect: ColorRect = get_node_or_null("HealthStrip/Trail")
@onready var _strip: Control = get_node_or_null("HealthStrip")

const BAND_RECT := Rect2(10.0, 96.0, 345.0, 56.0)
const MAP_RECT := Rect2(0.0, 0.0, 355.0, 152.0)
## Any tap inside this rect (map + band + health bar) opens the weapon wheel.
const PANEL_RECT := Rect2(0.0, 0.0, 355.0, 190.0)
## The map is cut at an angle on its left side (like the reference): x of the left edge at the top and at the bottom of the map.
const CUT_TOP_X := 66.0
const CUT_BOTTOM_X := 0.0
const RADAR_GROUPS := ["radar_target", "npc", "enemy", "remote_player"]

var weapon_id: String = ""
var _player: Node
var _blips: Array = []   # Vector2 offsets from the map centre (px)
var _blip_kinds: Array = []   # per blip: 0 = other, 1 = police (red, flashes red/blue), 2 = special forces (flashes dark blue/black)
var _flash_ph: int = 0
var _ratio: float = 1.0
var _trail: float = 1.0
var _red_time: float = 0.0
var _green_time: float = 0.0
var _blip_timer: float = 0.0
var _was_animating: bool = false
var _p_xz := Vector2.ZERO    # player position (world x, z) for the map grid
var _yaw := 0.0              # camera yaw: up on the map = where you look
var _have_pose := false


# ---------------------------------------------------------------- baked picture
# The whole panel (map, lanes, money, ammo, icons) is painted into a SubViewport ONLY when something changes.
# Every other frame the screen draws one textured quad. In the editor it still paints directly.
const BAKE_RECT := Rect2(-300.0, 0.0, 660.0, 168.0)   # money sits left of the panel, so the picture is wider than it
const BAKED_SHADER: Shader = preload("res://ui/baked_ui.gdshader")
var _c: CanvasItem = self      # where the paint calls go
var _vp: SubViewport = null

# PERF (task 2): the static city picture (water + sidewalks + streets) is painted ONCE into its own SubViewport texture in WORLD space; the radar then
# draws it as ONE textured quad (the map shape, with UVs that carry the player offset + camera yaw), so the slanted map shape is the mask and there is
# no Geometry2D.intersect_polygons / per-street polygon any more. Lanes, routes, blips, grid stay dynamic. Without the texture (editor, other maps,
# before the bake is ready) the old CPU path below is used unchanged.
const BASE_TEXELS_PER_M: float = 1.5     # texture detail: 1.5 texels per metre (~11 MB of VRAM; 1.0 = ~5 MB but softer streets)
const BASE_MARGIN_M: float = 250.0       # water around the city plan: the radar reaches ~250 m past the player at the lowest zoom
const PERF_LOG: bool = false             # true on the device: prints the average _draw_map time every 50 repaints + the bake time (logcat / Output)
var _base_vp: SubViewport = null
var _base_layer: Control = null          # first child of _vp: map gradient + the baked city picture (premultiplied, like the whole panel)
var _base_ready: bool = false
var _base_rect := Rect2()                # world rectangle (x, z in metres) that the texture covers
var _pf_us: int = 0
var _pf_n: int = 0


func _setup_bake() -> void:
	if Engine.is_editor_hint():
		return
	_vp = SubViewport.new()
	_vp.disable_3d = true
	_vp.transparent_bg = true
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_vp)
	_base_layer = Control.new()
	_base_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_base_layer.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	var bm := ShaderMaterial.new()
	bm.shader = BAKED_SHADER   # the city texture is a transparent viewport picture = premultiplied
	_base_layer.material = bm
	_base_layer.draw.connect(_paint_base)
	_vp.add_child(_base_layer)   # added BEFORE the surface: it is painted under the grid / lanes / blips
	var surface := Control.new()
	surface.mouse_filter = Control.MOUSE_FILTER_IGNORE
	surface.draw.connect(_paint)
	_vp.add_child(surface)
	_c = surface
	var m := ShaderMaterial.new()
	m.shader = BAKED_SHADER
	material = m   # only this node: the health strip children keep the normal material
	item_rect_changed.connect(_request_bake)
	get_viewport().size_changed.connect(_request_bake)


func _request_bake() -> void:
	if _vp == null:
		queue_redraw()
		return
	# real screen pixels per panel unit, so the baked text stays sharp
	var k: float = clampf(get_viewport().get_final_transform().get_scale().x * scale.x, 0.5, 3.0)
	var px := Vector2i((BAKE_RECT.size * k).ceil())
	if _vp.size != px:
		_vp.size = px
	_vp.canvas_transform = Transform2D(0.0, Vector2(k, k), 0.0, -BAKE_RECT.position * k)
	if _base_layer != null:
		_base_layer.queue_redraw()
	(_c as Control).queue_redraw()
	_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	queue_redraw()


func _draw() -> void:
	if _vp == null:
		_paint()
		return
	draw_texture_rect(_vp.get_texture(), Rect2(BAKE_RECT.position, Vector2(_vp.size) / _vp.canvas_transform.get_scale()), false)


func _ready() -> void:
	_ppm = radar_px_per_m
	_setup_bake()
	_apply()
	_request_bake()
	if not Engine.is_editor_hint():
		Wallet.listeners.append(_on_money)
		tree_exiting.connect(func() -> void: Wallet.listeners.erase(_on_money))


## Money counter: top-left of the map (just left of the panel), right-aligned, green, with the riyal logo after the number.
## A popup ("+50" green / "-40" red) slides down under it for _GAIN_TIME seconds. Move it with MONEY_RIGHT / MONEY_TOP.
const _GAIN_TIME := 1.8
const MONEY_RIGHT := -16.0   # x of the right edge of the money, in panel pixels (negative = left of the panel)
const MONEY_TOP := 8.0       # y of the top of the money line
const MONEY_PX := 28         # number size
var _gain_t := 0.0
var _gain_amt := 0
var _gain_head := false


func _on_money(delta: int, tag: String) -> void:
	if tag == "refund":
		_request_bake()
		return
	if delta != 0:
		_gain_t = _GAIN_TIME
		_gain_amt = delta
		_gain_head = tag == "headshot"
	_request_bake()


## Draws "<text> <logo>" with the right edge at `right_x` and the text baseline at `base_y`.
func _money_line(font: Font, right_x: float, base_y: float, txt: String, px: int, col: Color, outline: Color) -> void:
	var logo_h: float = float(px) * 0.86
	var lw: float = Wallet.icon_width(logo_h)
	var tw: float = font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
	var tp := Vector2(right_x - lw - 7.0 - tw, base_y)
	_c.draw_string_outline(font, tp, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, px, 5, outline)
	_c.draw_string(font, tp, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, px, col)
	var lp := Vector2(right_x - lw, base_y - logo_h * 0.92)
	# dark halo under the logo so it stays readable on any background, then the logo itself
	for o in [Vector2(1.5, 1.5), Vector2(-1.5, 1.5), Vector2(1.5, -1.5), Vector2(-1.5, -1.5)]:
		Wallet.draw_icon(_c, lp + o, logo_h, Color(outline.r, outline.g, outline.b, outline.a * 0.7))
	Wallet.draw_icon(_c, lp, logo_h, col)


func _draw_money() -> void:
	var font: Font = UIKit.font(true)
	var bal: int = 0 if Engine.is_editor_hint() else Wallet.balance()
	var ol := Color(0, 0, 0, 0.6)
	var base := MONEY_TOP + float(MONEY_PX)
	_money_line(font, MONEY_RIGHT, base, Wallet.fmt(bal), MONEY_PX, Wallet.GREEN, ol)
	if _gain_t > 0.0:
		var k: float = 1.0 - _gain_t / _GAIN_TIME
		var a: float = clampf(_gain_t / 0.5, 0.0, 1.0)
		var loss: bool = _gain_amt < 0
		var gcol: Color = Color(1.0, 0.30, 0.28, a) if loss else (Color(1.0, 0.82, 0.25, a) if _gain_head else Color(Wallet.GREEN.r, Wallet.GREEN.g, Wallet.GREEN.b, a))
		var gtxt := ("-%d" % absi(_gain_amt)) if loss else ("+%d" % _gain_amt)
		_money_line(font, MONEY_RIGHT, base + 30.0 + 12.0 * k, gtxt, 22, gcol, Color(0, 0, 0, 0.6 * a))


func set_health(ratio: float) -> void:
	var new_ratio := clampf(ratio, 0.0, 1.0)
	if new_ratio > _ratio + 0.0005 and _red_time <= 0.0:
		_green_time = heal_hold + heal_fade
	_ratio = new_ratio
	if _ratio > _trail:
		_trail = _ratio
	_apply()


func flash_damage() -> void:
	_red_time = damage_hold + damage_fade
	_green_time = 0.0


func _process(delta: float) -> void:
	if Engine.is_editor_hint():
		return
	_blip_timer -= delta
	if _blip_timer <= 0.0:
		_blip_timer = 0.2 if _idle_ticks > 3 else 1.0 / 10.0   # 10 Hz while something changes (the redraw rate of grid + lanes + routes), 5 Hz when nothing does
		if is_visible_in_tree() or Engine.is_editor_hint():   # a hidden radar (menus, cutscenes) is not scanned at all
			_update_blips()
			_ensure_base()
	var animating: bool = _red_time > 0.0 or _green_time > 0.0 or absf(_trail - _ratio) > 0.0001
	if _gain_t > 0.0:
		_gain_t = maxf(0.0, _gain_t - delta)
		_request_bake()
	_red_time = maxf(0.0, _red_time - delta)
	_green_time = maxf(0.0, _green_time - delta)
	_trail = move_toward(_trail, _ratio, delta * 0.35)
	if animating or _was_animating:
		_apply() # layout / colour only while the bar is actually changing
	_was_animating = animating


func _apply() -> void:
	if _fill == null or _strip == null:
		return
	var w := _strip.size.x
	_fill.size.x = w * _ratio
	if _trail_rect != null:
		_trail_rect.size.x = w * maxf(_trail, _ratio)
	var blend := clampf(_red_time / maxf(damage_fade, 0.01), 0.0, 1.0) if _red_time > 0.0 else 0.0
	var col := normal_color.lerp(damage_color, blend)
	if _green_time > 0.0 and blend <= 0.0:
		var g := clampf(_green_time / maxf(heal_fade, 0.01), 0.0, 1.0)
		g = g * g * (3.0 - 2.0 * g) # smooth ease back to white
		col = normal_color.lerp(heal_color, g)
	_fill.color = col


func set_ammo(mag: int, reserve: int) -> void:
	ammo_mag = mag
	ammo_reserve = reserve
	_request_bake()


## Show a weapon in the band (icon + its ammo from WeaponDB). Fists have no ammo, so the numbers disappear.
func set_weapon(id: String) -> void:
	weapon_id = id
	var a: Array = WeaponDB.ammo(id)
	ammo_mag = int(a[0])
	ammo_reserve = int(a[1])
	_request_bake()


const ARROW_MAX_M := 240.0     # police farther than this get no edge arrow
const ARROW_MAX_N := 6         # at most this many edge arrows (the nearest ones)
const ARROW_RX := 150.0        # the arrows sit on this ellipse inside the map (clear of the slanted left corner)
const ARROW_RY := 62.0
const ZOOM_MIN_K := 0.55       # the radar zooms out to this share of radar_px_per_m at full speed
var _ppm: float = 1.5          # current radar pixels per metre (speed zoom)
var _reach: float = 100.0      # how far (m) the grid / lanes / routes are drawn: grows when the radar zooms out
var _speed: float = 0.0
var _sp_xz := Vector2.ZERO
var _sp_ms: int = 0
var _blip_dirs: Array = []     # per blip: facing on the map (Vector2) for vehicle icons
var _edges: Array = []         # [offset Vector2, kind, direction Vector2, alpha, metres]: arrows for police outside the radar
var _idle_ticks: int = 0       # ticks in a row in which nothing changed (the radar then updates less often)
const ARROW_MARGIN := 11.0     # half the size of an edge arrow (px): it must stay this far inside the map shape


## Distance (px) from a point in panel space to the nearest edge of the radar shape (top, bottom, right, slanted left cut).
## Positive = inside. The old test used a plain rectangle, so dots in the top-left corner were drawn outside the slanted cut.
func _inset_dist(p: Vector2) -> float:
	var w := MAP_RECT.end.x
	var h := MAP_RECT.size.y
	var b: float = (CUT_TOP_X - CUT_BOTTOM_X) / h
	var d_left: float = (p.x + b * p.y - CUT_TOP_X) / sqrt(1.0 + b * b)
	return minf(minf(p.y, h - p.y), minf(w - p.x, d_left))


## Radius (px) of what _draw_unit paints per kind: a dot must be this far inside the map or it is not shown (police get an arrow instead).
func _blip_margin(kind: int) -> float:
	match kind:
		0:
			return 7.5
		1, 2:
			return 8.5
		3:
			return 10.0
		4:
			return 12.0
		_:
			return 11.0


## Longest distance t <= t_max along the ray ctr + u * t at which a marker of radius `margin` is still inside the map shape.
func _ray_fit(u: Vector2, margin: float, t_max: float) -> float:
	var ctr := MAP_RECT.position + MAP_RECT.size * 0.5
	var w := MAP_RECT.end.x
	var h := MAP_RECT.size.y
	var b: float = (CUT_TOP_X - CUT_BOTTOM_X) / h
	var nb: float = sqrt(1.0 + b * b)
	var t: float = t_max
	if u.y > 0.0001:
		t = minf(t, (h - margin - ctr.y) / u.y)
	elif u.y < -0.0001:
		t = minf(t, (margin - ctr.y) / u.y)
	if u.x > 0.0001:
		t = minf(t, (w - margin - ctr.x) / u.x)
	var f0: float = ctr.x + b * ctr.y - CUT_TOP_X
	var s: float = u.x + b * u.y
	if s < -0.0001:
		t = minf(t, (f0 - margin * nb) / -s)
	return maxf(t, 0.0)


func _update_blips() -> void:
	var before: Array = _blips
	var before_kinds: Array = _blip_kinds
	var before_dirs: Array = _blip_dirs
	var before_edges: Array = _edges
	_blips = []
	_blip_kinds = []
	_blip_dirs = []
	_edges = []
	if _player == null or not is_instance_valid(_player):
		_player = null
		var players := get_tree().get_nodes_in_group("player")
		if not players.is_empty():
			_player = players[0]
	if _player == null or not (_player is Node3D):
		if not before.is_empty() or not before_edges.is_empty():
			_request_bake()
		return
	var me := _player as Node3D
	var yaw_v = _player.get("_camera_yaw")
	var yaw_now: float = float(yaw_v) if yaw_v != null else 0.0
	var inv := Basis(Vector3.UP, yaw_now).inverse()
	# speed -> zoom: the faster you move the more of the street ahead you see (smooth, never jumps)
	var now_ms: int = Time.get_ticks_msec()
	var xz := Vector2(me.global_position.x, me.global_position.z)
	if _sp_ms > 0 and now_ms > _sp_ms:
		var sp: float = minf(xz.distance_to(_sp_xz) / (float(now_ms - _sp_ms) / 1000.0), 80.0)   # a respawn jump does not count
		_speed = lerpf(_speed, sp, 0.3)
	_sp_xz = xz
	_sp_ms = now_ms
	var tgt: float = radar_px_per_m * clampf(1.0 - (_speed - 6.0) / 40.0 * 0.45, ZOOM_MIN_K, 1.0)
	var zoom_changed: bool = false
	if absf(tgt - _ppm) > 0.02:
		_ppm = move_toward(_ppm, tgt, 0.06)
		_reach = clampf(200.0 / _ppm, 100.0, 260.0)
		zoom_changed = true
	var pose_changed: bool = not _have_pose or (xz - _p_xz).length() > maxf(0.8, 1.2 / _ppm) or absf(angle_difference(yaw_now, _yaw)) > 0.03
	if pose_changed:
		_have_pose = true
		_p_xz = xz
		_yaw = yaw_now
	var seen := {}
	var all: Array = []
	for g in RADAR_GROUPS:
		all.append_array(get_tree().get_nodes_in_group(g))
	all.append_array(get_tree().get_nodes_in_group("player"))
	all.append_array(get_tree().get_nodes_in_group("police_cars"))
	all.append_array(get_tree().get_nodes_in_group("police_heli"))
	var ctr := MAP_RECT.position + MAP_RECT.size * 0.5
	var q := Vector2(0.5, 0.5)
	for n in all:
		if n == _player or seen.has(n) or not (n is Node3D) or not is_instance_valid(n):
			continue
		seen[n] = true
		var h = n.get("health")
		if h is Object and h.get("is_dead") == true:
			continue
		var kind: int = 0
		var wp: Vector3 = (n as Node3D).global_position
		var dir := Vector2.ZERO
		if n.is_in_group("police_heli"):
			if n.get("dead") == true:
				continue
			kind = 5
			var hp = n.get("_pos")
			if hp is Vector3:
				wp = hp
		elif n.is_in_group("police_cars"):
			if n.get("dead") == true:
				continue
			kind = 4 if String(n.get("car_id")) == "police_tiger" else 3
			var hv = n.get("pos")
			if hv is Vector3 and hv != Vector3.ZERO:
				wp = hv
			var hd = n.get("heading")
			if hd != null:
				var rf: Vector3 = inv * Vector3(-sin(float(hd)), 0.0, -cos(float(hd)))
				dir = Vector2(rf.x, rf.z).normalized()
		elif n.is_in_group("swat"):
			kind = 2
		elif n.is_in_group("police"):
			kind = 1
		var rel: Vector3 = inv * (wp - me.global_position)
		var off := Vector2(rel.x, rel.z) * _ppm   # forward (-z) is up on the map
		if _inset_dist(ctr + off) >= _blip_margin(kind):   # inside the real (slanted) map shape, with the dot's own radius as margin
			_blips.append(off.snapped(q))   # snapped to half a pixel: sub-pixel jitter does not re-bake the radar
			_blip_kinds.append(kind)
			_blip_dirs.append(dir.snapped(Vector2(0.05, 0.05)))
		elif kind > 0:   # a police unit outside the radar: an arrow on the edge shows where it comes from
			var flat := Vector2(rel.x, rel.z)
			var dist: float = flat.length()
			if dist < ARROW_MAX_M and dist > 0.1:
				var u: Vector2 = flat / dist
				var e: float = 1.0 / sqrt(pow(u.x / ARROW_RX, 2.0) + pow(u.y / ARROW_RY, 2.0))
				e = _ray_fit(u, ARROW_MARGIN, e)   # the ellipse pokes out of the slanted left cut: pull the arrow back inside
				_edges.append([(u * e).snapped(q), kind, u.snapped(Vector2(0.05, 0.05)), lerpf(1.0, 0.5, clampf((dist - 100.0) / 140.0, 0.0, 1.0)), snappedf(dist, 5.0)])
	if _edges.size() > 1:
		_edges.sort_custom(func(a, b): return float(a[4]) < float(b[4]))
	if _edges.size() > ARROW_MAX_N:
		_edges.resize(ARROW_MAX_N)
	var ph: int = (now_ms / 250) % 2
	var flash_changed: bool = false
	if ph != _flash_ph and (_edges.size() > 0 or _blip_kinds.any(func(k): return int(k) > 0)):
		flash_changed = true
	_flash_ph = ph
	var changed: bool = before != _blips or before_kinds != _blip_kinds or before_dirs != _blip_dirs or before_edges != _edges or pose_changed or zoom_changed or flash_changed
	if changed:
		_idle_ticks = 0
		_request_bake()
	else:
		_idle_ticks += 1   # nothing moved: the radar is exactly the same, no need to rebuild it


## Flashing colour of a police unit: police / police car / helicopter = red <-> blue, special forces / armoured car = dark blue <-> black.
func _flash_color(kind: int) -> Color:
	if kind == 2 or kind == 4:
		return Color(0.04, 0.10, 0.55, 1.0) if _flash_ph == 0 else Color(0.0, 0.0, 0.0, 1.0)
	return Color(0.95, 0.12, 0.10, 1.0) if _flash_ph == 0 else Color(0.15, 0.40, 1.0, 1.0)


func _draw_unit(p: Vector2, kind: int, dir: Vector2) -> void:
	if kind == 0:
		_c.draw_circle(p, 6.5, Color(0, 0, 0, 0.50), true, -1.0, true)
		_c.draw_circle(p, 5.0, blip_color, true, -1.0, true)
		return
	var lit: Color = _flash_color(kind)
	var rim := Color(1, 1, 1, 0.75)
	if kind == 1 or kind == 2:   # on foot: a dot
		_c.draw_circle(p, 10.0, Color(lit.r, lit.g, lit.b, 0.30), true, -1.0, true)   # glow
		_c.draw_circle(p, 7.0, rim, true, -1.0, true)                                  # light rim (so black / dark blue stay visible)
		_c.draw_circle(p, 5.5, lit, true, -1.0, true)
	elif kind == 5:   # helicopter: body + a spinning rotor cross
		_c.draw_circle(p, 12.0, Color(lit.r, lit.g, lit.b, 0.30), true, -1.0, true)
		var a: float = 0.4 + 0.785 * float(_flash_ph)
		var v := Vector2(cos(a), sin(a)) * 10.0
		var w := Vector2(-v.y, v.x)
		_c.draw_line(p - v, p + v, rim, 4.0, true)
		_c.draw_line(p - w, p + w, rim, 4.0, true)
		_c.draw_line(p - v, p + v, lit, 2.0, true)
		_c.draw_line(p - w, p + w, lit, 2.0, true)
		_c.draw_circle(p, 5.0, rim, true, -1.0, true)
		_c.draw_circle(p, 3.6, lit, true, -1.0, true)
	else:   # car (3) / armoured car (4): a little car shape that faces the way it drives
		var f: Vector2 = dir if dir.length() > 0.1 else Vector2(0.0, -1.0)
		var sd := Vector2(-f.y, f.x)
		var ln: float = 7.5 if kind == 4 else 5.5
		var wd: float = 4.6 if kind == 4 else 3.2
		_c.draw_circle(p, ln + 6.0, Color(lit.r, lit.g, lit.b, 0.28), true, -1.0, true)
		var rim_pts := PackedVector2Array([p + f * (ln + 3.4), p + f * (ln + 1.2) + sd * (wd + 1.6), p - f * (ln + 1.2) + sd * (wd + 1.6), p - f * (ln + 1.2) - sd * (wd + 1.6), p + f * (ln + 1.2) - sd * (wd + 1.6)])
		_c.draw_colored_polygon(rim_pts, rim)
		var pts := PackedVector2Array([p + f * (ln + 2.0), p + f * ln + sd * wd, p - f * ln + sd * wd, p - f * ln - sd * wd, p + f * ln - sd * wd])
		_c.draw_colored_polygon(pts, lit)


## An arrow on the edge of the radar: a police unit is out there in that direction (fainter = farther).
func _draw_edge_arrow(e: Array, ctr: Vector2) -> void:
	var p: Vector2 = ctr + (e[0] as Vector2)
	var u: Vector2 = e[2]
	var al: float = float(e[3])
	var lit: Color = _flash_color(int(e[1]))
	var pr := Vector2(-u.y, u.x)
	var rim := PackedVector2Array([p + u * 10.0, p - u * 5.5 + pr * 6.5, p - u * 5.5 - pr * 6.5])
	var fill := PackedVector2Array([p + u * 7.5, p - u * 3.5 + pr * 4.6, p - u * 3.5 - pr * 4.6])
	_c.draw_colored_polygon(rim, Color(1, 1, 1, 0.70 * al))
	_c.draw_colored_polygon(fill, Color(lit.r, lit.g, lit.b, al))


## The band above the health bar: ammo | arrow + vehicle | weapon.
var car_mode := false   # driving: no ammo / arrow / weapon band (the speed is drawn by TouchControls)


## The 3D map is open: only the weapon / map box stays, so the money line is not drawn.
var money_hidden: bool = false

func set_money_hidden(on: bool) -> void:
	money_hidden = on
	_request_bake()


func set_car_mode(on: bool) -> void:
	car_mode = on
	_request_bake()


func _paint() -> void:
	if PERF_LOG:
		var t0: int = Time.get_ticks_usec()
		_draw_map()
		_pf_us += Time.get_ticks_usec() - t0
		_pf_n += 1
		if _pf_n >= 50:
			print("[Minimap PERF] _draw_map avg %.0f us over %d repaints (baked city base: %s)" % [float(_pf_us) / float(_pf_n), _pf_n, str(_use_baked_base())])
			_pf_us = 0
			_pf_n = 0
	else:
		_draw_map()
	if not false and not money_hidden:   # FPS team map: no money system, the balance is hidden
		_draw_money()
	if car_mode:
		return
	var band := BAND_RECT
	# no dark band any more: ammo / arrows / weapon are drawn directly on the map (like the reference)
	var font: Font = UIKit.font(true)
	var cy: float = band.position.y + band.size.y * 0.5
	# ammo: magazine in white, reserve in grey
	var has_ammo: bool = bool(WeaponDB.data(WeaponDB.index_of(weapon_id if weapon_id != "" else WeaponDB.current_id()))["ammo"])
	var mag_text: String = str(ammo_mag) if has_ammo else "-"
	if not has_ammo:
		ammo_reserve = 0
	var mag_w: float = font.get_string_size(mag_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 30).x
	var ol := Color(0, 0, 0, 0.55)
	_c.draw_string_outline(font, Vector2(band.position.x + 44.0, cy + 11.0), mag_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 30, 5, ol)
	_c.draw_string(font, Vector2(band.position.x + 44.0, cy + 11.0), mag_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 30, Color(1, 1, 1, 0.98))
	if has_ammo:
		_c.draw_string_outline(font, Vector2(band.position.x + 44.0 + mag_w + 8.0, cy + 9.0), ("∞" if false else str(ammo_reserve)), HORIZONTAL_ALIGNMENT_LEFT, -1, 26, 4, ol)
		_c.draw_string(font, Vector2(band.position.x + 44.0 + mag_w + 8.0, cy + 9.0), ("∞" if false else str(ammo_reserve)), HORIZONTAL_ALIGNMENT_LEFT, -1, 26, Color(1, 1, 1, 0.62))
	# direction arrow and vehicle
	Icons.draw(_c, "nav", Rect2(band.position.x + 160.0, cy - 15.0, 30.0, 30.0), Color(1, 1, 1, 0.92))
	Icons.draw(_c, "car", Rect2(band.position.x + 196.0, cy - 14.0, 28.0, 28.0), Color(1, 1, 1, 0.95))
	# weapon icon of the equipped weapon, fitted into a 112 x 44 box at the right end of the band
	var wid: String = weapon_id if weapon_id != "" else WeaponDB.current_id()
	var tex: Texture2D = WeaponDB.icon(wid)
	if tex != null:
		var box := Vector2(112.0, 44.0)
		var tsz := tex.get_size()
		var k := minf(box.x / tsz.x, box.y / tsz.y)
		var sz := tsz * k
		var cx: float = band.end.x - 12.0 - box.x * 0.5
		var wp := Vector2(cx - sz.x * 0.5, cy - sz.y * 0.5)
		_c.draw_texture_rect(tex, Rect2(wp + Vector2(1.5, 2.0), sz), false, Color(0, 0, 0, 0.40))   # soft shadow
		_c.draw_texture_rect(tex, Rect2(wp, sz), false, weapon_color)


## Quad between two heights whose left edge follows the slanted cut.
func _cut_poly(y0: float, y1: float) -> PackedVector2Array:
	var w := MAP_RECT.end.x
	var h := MAP_RECT.size.y
	var x0: float = lerpf(CUT_TOP_X, CUT_BOTTOM_X, y0 / h)
	var x1: float = lerpf(CUT_TOP_X, CUT_BOTTOM_X, y1 / h)
	return PackedVector2Array([Vector2(x0, y0), Vector2(w, y0), Vector2(w, y1), Vector2(x1, y1)])


## Radar: map with a soft gradient, a world-anchored street-like grid (moves and turns with you), range rings,
## north marker, your arrow with a view cone, and red dots for people nearby.
func _draw_map() -> void:
	if Engine.is_editor_hint():
		_ppm = radar_px_per_m
	var poly := _cut_poly(0.0, MAP_RECT.end.y)
	var baked: bool = _use_baked_base()   # true: _paint_base (the layer under this one) already painted the gradient + the city picture
	if not baked:
		var c_top := map_color.lightened(0.10)
		var c_bot := map_color.darkened(0.10)
		_c.draw_polygon(poly, PackedColorArray([c_top, c_top, c_bot, c_bot]))
	var ctr := MAP_RECT.position + MAP_RECT.size * 0.5
	if not baked:
		_draw_city_base(ctr, poly)
	_draw_grid(ctr)
	_flush_segments()
	_draw_npc_routes(ctr)
	_flush_segments()
	_draw_car_lanes(ctr)
	_flush_segments()
	for r in [20.0 * _ppm, 50.0 * _ppm]:
		if r < MAP_RECT.size.y * 0.5:
			_c.draw_arc(ctr, r, 0.0, TAU, 56, map_line_color, 1.0, true)
	_draw_places(ctr)
	# view cone + your arrow
	var cone := PackedVector2Array([ctr])
	for i in 13:
		var a := deg_to_rad(-34.0 + 68.0 * float(i) / 12.0)
		cone.append(ctr + Vector2(sin(a), -cos(a)) * 58.0)
	_c.draw_colored_polygon(cone, Color(1, 1, 1, 0.11))
	for bi in _blips.size():
		_draw_unit(ctr + (_blips[bi] as Vector2), int(_blip_kinds[bi]) if bi < _blip_kinds.size() else 0, _blip_dirs[bi] if bi < _blip_dirs.size() else Vector2.ZERO)
	for e in _edges:
		_draw_edge_arrow(e, ctr)
	var arrow := PackedVector2Array([ctr + Vector2(0, -10), ctr + Vector2(7, 8), ctr + Vector2(0, 4), ctr + Vector2(-7, 8)])
	var arrow_sh := PackedVector2Array()
	for q in arrow:
		arrow_sh.append(q + Vector2(0.0, 1.8))
	_c.draw_colored_polygon(arrow_sh, Color(0, 0, 0, 0.45))
	_c.draw_colored_polygon(arrow, Color(1, 1, 1, 0.97))
	# north marker on the map edge (turns as the camera turns)
	var rel_n: Vector3 = Basis(Vector3.UP, _yaw).inverse() * Vector3(0, 0, -1)
	var dn := Vector2(rel_n.x, rel_n.z)
	if dn.length() > 0.01:
		var np: Vector2 = ctr + dn.normalized() * (MAP_RECT.size.y * 0.5 - 13.0)
		var font: Font = UIKit.font(true)
		_c.draw_string_outline(font, np + Vector2(-6.0, 6.0), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, 17, 4, Color(0, 0, 0, 0.5))
		_c.draw_string(font, np + Vector2(-6.0, 6.0), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, 17, Color(1, 1, 1, 0.80))
	# border: dark outline + thin light inner line
	var outline := poly.duplicate()
	outline.append(poly[0])
	_c.draw_polyline(outline, Color(0, 0, 0, 0.30), 2.0, true)


## ---------------------------------------------------------------- places (gas station, police station, hospital ...)
## Round badge (white ring, colour per kind) with a Material vector icon (ui/Icons.gd). Painted into the baked picture with the rest of the radar,
## so it costs nothing per frame. Inside the radar it sits on the place; outside it shrinks and sticks to the edge of the radar (so you always know
## which way the nearest gas station / police station is).
## Per kind: [badge colour, icon colour, ring colour].
const POI_STYLE := {
	"poi_gas": [Color(0.96, 0.56, 0.04), Color(1, 1, 1), Color(1, 1, 1)],
	"poi_police": [Color(0.10, 0.31, 0.86), Color(1, 1, 1), Color(1, 1, 1)],
	"poi_hospital": [Color(1, 1, 1), Color(0.86, 0.10, 0.18), Color(0.86, 0.10, 0.18)],
	"poi_fire": [Color(0.86, 0.13, 0.10), Color(1, 1, 1), Color(1, 1, 1)],
	"poi_school": [Color(0.48, 0.30, 0.80), Color(1, 1, 1), Color(1, 1, 1)],
	"poi_food": [Color(0.05, 0.60, 0.62), Color(1, 1, 1), Color(1, 1, 1)],
	"poi_airport": [Color(0.12, 0.50, 0.92), Color(1, 1, 1), Color(1, 1, 1)],
	"poi_garage": [Color(0.38, 0.42, 0.52), Color(1, 1, 1), Color(1, 1, 1)],
	"poi_harbour": [Color(0.05, 0.45, 0.70), Color(1, 1, 1), Color(1, 1, 1)],
}
const POI_R := 10.0              # badge radius inside the radar (px)
const POI_EDGE_R := 7.5          # badge radius when it is stuck to the edge
const POI_EDGE_MAX_M := 600.0    # farther places get no edge badge
var _poi_list: Array = []        # [icon id, world x, world z]


func _places() -> Array:
	if _poi_list.is_empty():
		_poi_list = _NC.map_places()
		if not Engine.is_editor_hint() and is_inside_tree():
			var st := get_tree().get_first_node_in_group("police_station") as PoliceStation
			if st != null and st.center != Vector3.ZERO:
				for pl in _poi_list:
					if pl[0] == "poi_police":
						pl[1] = st.center.x
						pl[2] = st.center.z
	return _poi_list


func _draw_places(ctr: Vector2) -> void:
	var island: bool = false
	if not _have_pose or not (_NC.active or island):
		return
	for pl in _places():
		var pid: String = String(pl[0])
		if island:
			if pid == "poi_city" or pid == "poi_village":
				continue   # towns are named on the 3D map; the radar keeps to services, airports and the harbour
			var far_m: float = 2500.0 if (pid == "poi_airport" or pid == "poi_harbour") else POI_EDGE_MAX_M
			if absf(float(pl[1]) - _p_xz.x) > far_m or absf(float(pl[2]) - _p_xz.y) > far_m:
				continue
		var m: Vector2 = _w2m(float(pl[1]), float(pl[2]), ctr)
		var r: float = POI_R
		var a: float = 1.0
		if _inset_dist(m) < r + 1.5:   # outside the (slanted) radar shape: an edge badge, or nothing when it is far away
			var flat: Vector2 = (m - ctr) / maxf(_ppm, 0.01)
			var dist: float = flat.length()
			if dist > (2500.0 if (island and (pid == "poi_airport" or pid == "poi_harbour")) else POI_EDGE_MAX_M) or dist < 0.1:
				continue
			var u: Vector2 = flat / dist
			var e: float = 1.0 / sqrt(pow(u.x / ARROW_RX, 2.0) + pow(u.y / ARROW_RY, 2.0))
			e = _ray_fit(u, POI_EDGE_R + 2.5, e)
			m = ctr + (u * e).snapped(Vector2(0.5, 0.5))
			r = POI_EDGE_R
			a = 0.88
		_draw_poi(m, String(pl[0]), r, a)


func _draw_poi(p: Vector2, id: String, r: float, a: float) -> void:
	var st: Array = POI_STYLE.get(id, [Color(0.35, 0.35, 0.38), Color(1, 1, 1), Color(1, 1, 1)])
	var fill: Color = st[0]
	var glyph: Color = st[1]
	var ring: Color = st[2]
	_c.draw_circle(p + Vector2(0.0, 1.6), r + 2.2, Color(0, 0, 0, 0.40 * a), true, -1.0, true)   # soft shadow
	_c.draw_circle(p, r + 1.5, Color(ring.r, ring.g, ring.b, 0.96 * a), true, -1.0, true)         # ring
	_c.draw_circle(p, r, Color(fill.r, fill.g, fill.b, a), true, -1.0, true)                       # badge
	var s: float = r * 1.42
	Icons.draw(_c, id, Rect2(p - Vector2(s, s) * 0.5, Vector2(s, s)), Color(glyph.r, glyph.g, glyph.b, a))


## Screen position on the map of a world point (x, z): rotated by the camera yaw, centred on the player.
func _w2m(wx: float, wz: float, ctr: Vector2) -> Vector2:
	var rel: Vector3 = Basis(Vector3.UP, _yaw).inverse() * Vector3(wx - _p_xz.x, 0.0, wz - _p_xz.y)
	return ctr + Vector2(rel.x, rel.z) * _ppm


## ---------------------------------------------------------------- baked city picture (task 2)
func _use_baked_base() -> bool:
	return _base_layer != null and _base_ready and _NC.active and _have_pose


## Called at the radar tick (10 Hz / 5 Hz): bakes the city picture once the new city exists, frees it when it is gone (other maps).
func _ensure_base() -> void:
	if _base_vp != null:
		if not _NC.active:
			_base_ready = false
			_base_vp.queue_free()
			_base_vp = null
			_request_bake()
		return
	if _base_layer == null or not _NC.active or not _have_pose or _NC._H.is_empty():
		return
	var t0: int = Time.get_ticks_usec()
	var hx: float = 475.0 * _NC.S
	var hz: float = 325.0 * _NC.S
	_base_rect = Rect2(-hx - BASE_MARGIN_M, -hz - BASE_MARGIN_M, 2.0 * (hx + BASE_MARGIN_M), 2.0 * (hz + BASE_MARGIN_M))
	var px := Vector2i((_base_rect.size * BASE_TEXELS_PER_M).ceil())
	var sc := Vector2(px) / _base_rect.size   # texels per metre, exact (the UVs use the rectangle)
	_base_vp = SubViewport.new()
	_base_vp.disable_3d = true
	_base_vp.transparent_bg = true
	_base_vp.size = px
	_base_vp.canvas_transform = Transform2D(0.0, sc, 0.0, -_base_rect.position * sc)
	_base_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	var surface := Control.new()
	surface.mouse_filter = Control.MOUSE_FILTER_IGNORE
	surface.draw.connect(_paint_city_world.bind(surface))
	_base_vp.add_child(surface)
	add_child(_base_vp)
	if PERF_LOG:
		print("[Minimap PERF] city base: %dx%d texels, recorded in %.1f ms (CPU, once)" % [px.x, px.y, float(Time.get_ticks_usec() - t0) / 1000.0])
	var vp: SubViewport = _base_vp
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw   # rendered once; from now on the quad can sample it
	if is_instance_valid(vp) and vp == _base_vp:
		_base_ready = true
		_request_bake()


## The same shapes as _draw_city_base, but in world metres for the WHOLE plan (no clipping, nothing depends on the player): runs once.
func _paint_city_world(s: Control) -> void:
	var cell: float = WATER_CELL
	var i0: int = int(floor(_base_rect.position.x / cell))
	var i1: int = int(ceil(_base_rect.end.x / cell))
	var j0: int = int(floor(_base_rect.position.y / cell))
	var j1: int = int(ceil(_base_rect.end.y / cell))
	for j in range(j0, j1):
		var z0: float = float(j) * cell
		var run_start: int = 0
		var in_run: bool = false
		for i in range(i0, i1 + 1):
			var wet: bool = i < i1 and _is_wet(i, j)
			if wet and not in_run:
				in_run = true
				run_start = i
			elif not wet and in_run:
				in_run = false
				var x0: float = float(run_start) * cell
				s.draw_rect(Rect2(x0, z0, float(i) * cell - x0, cell), CITY_WATER)
	var hx: float = 475.0 * _NC.S
	var hz: float = 325.0 * _NC.S
	for pass_i in 2:   # 0 = sidewalk + kerb band, 1 = asphalt (same order / alpha stacking as the live version)
		var half: float = (15.0 if pass_i == 0 else 7.5) * _NC.S
		var col: Color = CITY_SIDEWALK if pass_i == 0 else CITY_ROAD
		for z in _NC.HZ:
			var zz: float = float(z) * _NC.S
			_bake_band(s, Vector2(-hx, zz), Vector2(hx, zz), half, col)
		for x in _NC.VX:
			var xx: float = float(x) * _NC.S
			_bake_band(s, Vector2(xx, -hz), Vector2(xx, hz), half, col)
		for side in [-1.0, 1.0]:
			var zs: float = floorf(-hz / BANK_STEP) * BANK_STEP
			var prev := Vector2.INF
			while zs <= hz + BANK_STEP:
				var zc: float = clampf(zs, -hz, hz)
				var cur := Vector2((_NC.river_x(zc / _NC.S) + float(side) * 88.0) * _NC.S, zc)
				if prev != Vector2.INF:
					var dir: Vector2 = (cur - prev).normalized()
					_bake_band(s, prev - dir * 1.5, cur + dir * 1.5, half, col)
				prev = cur
				zs += BANK_STEP


func _bake_band(s: Control, a: Vector2, b: Vector2, half: float, col: Color) -> void:
	if a.distance_squared_to(b) < 0.01:
		return
	var n: Vector2 = (b - a).normalized().orthogonal() * half
	var quad := PackedVector2Array([a + n, b + n, b - n, a - n])
	if Geometry2D.is_polygon_clockwise(quad):
		quad.reverse()
	s.draw_colored_polygon(quad, col)


## Layer under the radar: the map gradient + the baked city picture as ONE textured polygon (the slanted map shape). Each corner of the shape gets the
## UV of the world point under it (the inverse of _w2m), so the player offset, the camera yaw and the zoom are all carried by four UVs.
func _paint_base() -> void:
	if not _use_baked_base():
		return
	var poly := _cut_poly(0.0, MAP_RECT.end.y)
	var c_top := map_color.lightened(0.10)
	var c_bot := map_color.darkened(0.10)
	_base_layer.draw_polygon(poly, PackedColorArray([c_top, c_top, c_bot, c_bot]))
	var ctr := MAP_RECT.position + MAP_RECT.size * 0.5
	var basis := Basis(Vector3.UP, _yaw)
	var uvs := PackedVector2Array()
	var cols := PackedColorArray()
	for p in poly:
		var rel: Vector2 = (p - ctr) / maxf(_ppm, 0.1)
		var d: Vector3 = basis * Vector3(rel.x, 0.0, rel.y)
		uvs.append((Vector2(_p_xz.x + d.x, _p_xz.y + d.z) - _base_rect.position) / _base_rect.size)
		cols.append(Color.WHITE)
	_base_layer.draw_polygon(poly, cols, uvs, _base_vp.get_texture())


## Section 6: the new city under the grid: water (sea + river), sidewalk and street bands, drawn from the same plan as the painted ground
## (world/city2/NewCity.gd). Every shape is cut to the map shape, so nothing spills over the panel. Other maps (_NC.active = false) draw nothing.
const CITY_WATER := Color(0.22, 0.40, 0.58, 0.88)
const CITY_SIDEWALK := Color(0.66, 0.66, 0.63, 0.50)
const CITY_ROAD := Color(0.14, 0.15, 0.17, 0.80)
const WATER_CELL: float = 10.0       # metres: the water edge is sampled on this grid (runs along x are one shape)
const BANK_STEP: float = 40.0        # metres between the points of the two curved bank roads


func _draw_city_base(ctr: Vector2, poly: PackedVector2Array) -> void:
	if not _NC.active:
		_wet.clear()
		_poi_list = []
	if not _have_pose or not _NC.active:
		return
	var reach: float = 193.0 / maxf(_ppm, 0.1) + 12.0   # half the diagonal of the map in metres (the map turns with the camera)
	_draw_city_water(ctr, poly, reach)
	for pass_i in 2:   # 0 = sidewalk + kerb band (7.5 .. 15 plan units), 1 = asphalt (7.5)
		var half: float = (15.0 if pass_i == 0 else 7.5) * _NC.S
		var col: Color = CITY_SIDEWALK if pass_i == 0 else CITY_ROAD
		for z in _NC.HZ:
			var zz: float = float(z) * _NC.S
			if absf(zz - _p_xz.y) > reach + half:
				continue
			_city_band(Vector2(maxf(-475.0 * _NC.S, _p_xz.x - reach - 20.0), zz), Vector2(minf(475.0 * _NC.S, _p_xz.x + reach + 20.0), zz), half, col, ctr, poly)
		for x in _NC.VX:
			var xx: float = float(x) * _NC.S
			if absf(xx - _p_xz.x) > reach + half:
				continue
			_city_band(Vector2(xx, maxf(-325.0 * _NC.S, _p_xz.y - reach - 20.0)), Vector2(xx, minf(325.0 * _NC.S, _p_xz.y + reach + 20.0)), half, col, ctr, poly)
		for side in [-1.0, 1.0]:
			var zs: float = maxf(-325.0 * _NC.S, floorf((_p_xz.y - reach - 20.0) / BANK_STEP) * BANK_STEP)
			var ze: float = minf(325.0 * _NC.S, _p_xz.y + reach + 20.0)
			var prev := Vector2.INF
			while zs <= ze + BANK_STEP:
				var zc: float = clampf(zs, -325.0 * _NC.S, 325.0 * _NC.S)
				var cur := Vector2((_NC.river_x(zc / _NC.S) + float(side) * 88.0) * _NC.S, zc)
				if prev != Vector2.INF and absf(cur.x - _p_xz.x) < reach + 40.0:
					var dir: Vector2 = (cur - prev).normalized()
					_city_band(prev - dir * 1.5, cur + dir * 1.5, half, col, ctr, poly)
				prev = cur
				zs += BANK_STEP


## One street piece: the rectangle a -> b, `half` metres to each side, cut to the map shape.
func _city_band(a: Vector2, b: Vector2, half: float, col: Color, ctr: Vector2, poly: PackedVector2Array) -> void:
	if a.distance_squared_to(b) < 0.01:
		return
	var n: Vector2 = (b - a).normalized().orthogonal() * half
	var quad := PackedVector2Array([_w2m(a.x + n.x, a.y + n.y, ctr), _w2m(b.x + n.x, b.y + n.y, ctr),
			_w2m(b.x - n.x, b.y - n.y, ctr), _w2m(a.x - n.x, a.y - n.y, ctr)])
	_draw_clipped(quad, col, poly)


func _draw_clipped(shape: PackedVector2Array, col: Color, poly: PackedVector2Array) -> void:
	for part in Geometry2D.intersect_polygons(shape, poly):
		var pts: PackedVector2Array = _clean_poly(part)
		if pts.size() < 3:
			continue   # a sliver / zero-width piece: the engine could not triangulate it ("Invalid polygon data" error), and nothing would be seen anyway
		if Geometry2D.is_polygon_clockwise(pts):
			pts.reverse()
		_c.draw_colored_polygon(pts, col)


## Removes repeated points and returns an empty array when the shape has (almost) no area, so draw_colored_polygon never gets a shape it cannot triangulate.
func _clean_poly(src: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for q in src:
		if out.is_empty() or out[out.size() - 1].distance_squared_to(q) > 0.0004:
			out.append(q)
	if out.size() > 1 and out[0].distance_squared_to(out[out.size() - 1]) <= 0.0004:
		out.remove_at(out.size() - 1)
	if out.size() < 3:
		return PackedVector2Array()
	var area2: float = 0.0
	for i in out.size():
		var a: Vector2 = out[i]
		var b: Vector2 = out[(i + 1) % out.size()]
		area2 += a.x * b.y - b.x * a.y
	if absf(area2) < 0.5:   # under 0.25 px2
		return PackedVector2Array()
	return out


## The water never changes while the city stands, so every 10 m cell is measured ONCE (it used to be ~2500 terrain look-ups per rebuild of the radar,
## and the radar is rebuilt up to 10 times a second while police / cars move).
var _wet: Dictionary = {}   # cell key -> bool


func _is_wet(i: int, j: int) -> bool:
	var k: int = i * 100003 + j
	var v: Variant = _wet.get(k)
	if v == null:
		v = _NC.mesh_y((float(i) + 0.5) * WATER_CELL, (float(j) + 0.5) * WATER_CELL) < _NC.WATER_Y
		_wet[k] = v
	return bool(v)


## Sea + river: every row of cells whose ground is under the water level, joined along x into one rectangle.
func _draw_city_water(ctr: Vector2, poly: PackedVector2Array, reach: float) -> void:
	var cell: float = WATER_CELL
	var i0: int = int(floor((_p_xz.x - reach) / cell))
	var i1: int = int(ceil((_p_xz.x + reach) / cell))
	var j0: int = int(floor((_p_xz.y - reach) / cell))
	var j1: int = int(ceil((_p_xz.y + reach) / cell))
	for j in range(j0, j1):
		var z0: float = float(j) * cell
		var run_start: int = 0
		var in_run: bool = false
		for i in range(i0, i1 + 1):
			var wet: bool = i < i1 and _is_wet(i, j)
			if wet and not in_run:
				in_run = true
				run_start = i
			elif not wet and in_run:
				in_run = false
				var x0: float = float(run_start) * cell
				var x1: float = float(i) * cell
				var quad := PackedVector2Array([_w2m(x0, z0, ctr), _w2m(x1, z0, ctr), _w2m(x1, z0 + cell, ctr), _w2m(x0, z0 + cell, ctr)])
				_draw_clipped(quad, CITY_WATER, poly)


## World grid: thin lines every 25 m, stronger every 100 m. Each segment is clipped to the (slanted) map shape.
func _draw_grid(ctr: Vector2) -> void:
	if not _have_pose:
		return
	var reach := _reach
	var step := 25.0
	var i0 := int(floor((_p_xz.x - reach) / step))
	var i1 := int(ceil((_p_xz.x + reach) / step))
	for i in range(i0, i1 + 1):
		var major := i % 4 == 0
		_grid_line(_w2m(float(i) * step, _p_xz.y - reach, ctr), _w2m(float(i) * step, _p_xz.y + reach, ctr), major)
	var j0 := int(floor((_p_xz.y - reach) / step))
	var j1 := int(ceil((_p_xz.y + reach) / step))
	for j in range(j0, j1 + 1):
		var major := j % 4 == 0
		_grid_line(_w2m(_p_xz.x - reach, float(j) * step, ctr), _w2m(_p_xz.x + reach, float(j) * step, ctr), major)


func _grid_line(p0: Vector2, p1: Vector2, major: bool) -> void:
	if major:
		_clipped_line(p0, p1, Color(1, 1, 1, 0.20), 2.0)
	else:
		_clipped_line(p0, p1, Color(1, 1, 1, 0.08), 1.0)


## Draws p0 -> p1 clipped to the (slanted) map shape.
var _planes: Array = []
var _seg: Dictionary = {}   # "color|width" -> [Color, float, Array of Vector2]: all segments of one style become ONE draw command


func _clipped_line(p0: Vector2, p1: Vector2, color: Color, width: float) -> void:
	if _planes.is_empty():
		var h0 := MAP_RECT.size.y
		var w0 := MAP_RECT.end.x
		# half-planes f = a*x + b*y + c >= 0: top, bottom, right, slanted left edge
		_planes = [[0.0, 1.0, 0.0], [0.0, -1.0, h0], [-1.0, 0.0, w0], [1.0, (CUT_TOP_X - CUT_BOTTOM_X) / h0, -CUT_TOP_X]]
	var t0 := 0.0
	var t1 := 1.0
	for pl in _planes:
		var f0: float = float(pl[0]) * p0.x + float(pl[1]) * p0.y + float(pl[2])
		var f1: float = float(pl[0]) * p1.x + float(pl[1]) * p1.y + float(pl[2])
		if f0 < 0.0 and f1 < 0.0:
			return
		if f0 < 0.0:
			t0 = maxf(t0, f0 / (f0 - f1))
		elif f1 < 0.0:
			t1 = minf(t1, f0 / (f0 - f1))
	if t0 >= t1:
		return
	var key := "%s|%s" % [color.to_html(true), width]
	if not _seg.has(key):
		_seg[key] = [color, width, []]
	var pts: Array = _seg[key][2]   # plain Array = shared by reference (a Packed array copy here would lose the points)
	pts.append(p0.lerp(p1, t0))
	pts.append(p0.lerp(p1, t1))


## Draws the collected segments (one draw_multiline per colour/width) and clears the buckets.
func _flush_segments() -> void:
	for key in _seg:
		var e: Array = _seg[key]
		var pts: Array = e[2]
		if not pts.is_empty():
			_c.draw_multiline(PackedVector2Array(pts), e[0], float(e[1]), false)
			pts.clear()


## The sidewalk routes of the citizens (world/npc/NpcPathData.gd): a thin blue line, only the part near the player.
const NPC_ROUTE_COLOR := Color(0.30, 0.78, 1.0, 0.60)

func _draw_npc_routes(ctr: Vector2) -> void:
	if not _have_pose or not NpcPathData.show_on_minimap:
		return
	var p_local: Vector2 = _p_xz - NpcPathData.world_offset
	for i in NpcPathData.count():
		if not NpcPathData.bounds(i).grow(_reach).has_point(p_local):
			continue                      # the whole route is out of reach: skip its segments
		var pts: PackedVector2Array = NpcPathData.raw_points(i)
		var n: int = pts.size()
		var segs: int = n if NpcPathData.is_closed(i) else n - 1
		for k in segs:
			var a: Vector2 = NpcPathData.to_world(pts[k])
			var b: Vector2 = NpcPathData.to_world(pts[(k + 1) % n])
			if absf(a.x - _p_xz.x) > _reach and absf(b.x - _p_xz.x) > _reach:
				continue
			if absf(a.y - _p_xz.y) > _reach and absf(b.y - _p_xz.y) > _reach:
				continue
			_clipped_line(_w2m(a.x, a.y, ctr), _w2m(b.x, b.y, ctr), NPC_ROUTE_COLOR, 2.0)


## The car lanes (world/traffic/TrafficLanes.gd): two thin orange lines per street (one per direction) and a dot at each
## junction, only the part near the player.
const CAR_LANE_COLOR := Color(1.0, 0.62, 0.18, 0.60)
const CAR_JUNCTION_COLOR := Color(1.0, 0.80, 0.30, 0.85)

func _draw_car_lanes(ctr: Vector2) -> void:
	if not _have_pose or not TrafficLanes.show_on_minimap:
		return
	for k in TrafficLanes.edge_count():
		var ends: Vector2i = TrafficLanes.edge_ends(k)
		for dir in 2:
			var a: int = ends.x if dir == 0 else ends.y
			var b: int = ends.y if dir == 0 else ends.x
			var lane: PackedVector2Array = TrafficLanes.lane_points(a, b)
			var w0: Vector2 = TrafficLanes.to_world(lane[0])
			var w1: Vector2 = TrafficLanes.to_world(lane[1])
			if absf(w0.x - _p_xz.x) > _reach and absf(w1.x - _p_xz.x) > _reach:
				continue
			if absf(w0.y - _p_xz.y) > _reach and absf(w1.y - _p_xz.y) > _reach:
				continue
			_clipped_line(_w2m(w0.x, w0.y, ctr), _w2m(w1.x, w1.y, ctr), CAR_LANE_COLOR, 2.0)
	for i in TrafficLanes.node_count():
		if not TrafficLanes.is_junction(i):
			continue
		var w: Vector2 = TrafficLanes.to_world(TrafficLanes.node_pos(i))
		if absf(w.x - _p_xz.x) > _reach or absf(w.y - _p_xz.y) > _reach:
			continue
		var m: Vector2 = _w2m(w.x, w.y, ctr)
		if MAP_RECT.grow(-3.0).has_point(m):
			_c.draw_rect(Rect2(m - Vector2(2.0, 2.0), Vector2(4.0, 4.0)), CAR_JUNCTION_COLOR)
