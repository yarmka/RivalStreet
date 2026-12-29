extends CanvasLayer
class_name MapView3D
## خريطة ثلاثية الأبعاد (تفتحها الضغطة على النصف الأيسر من مربع الخريطة/الأسلحة).
## - كاميرا الخريطة تطلع من كاميرا اللاعب بسلاسة (بدون قفزة) وترجع له بنفس الطريقة.
## - تفاصيل أقل وإضاءة مختلفة (إضاءة مسطحة + ضباب يخفي حواف العالم)، وكل ما تقرّب تزيد التفاصيل (LOD + ظلال + ألوان).
## - الحركة: سحب = تحريك، قرصة / عجلة الماوس = تقريب وتبعيد، بحدود (ما تطلع برا العالم ولا تدور الكاميرا).
## - علامات الأماكن واللاعبين لها حدود مسافة (تختفي تدريجياً إذا بعدت عن الكاميرا) وتصغر/تكبر مع التقريب.
## يغلقها: زر ✕ أو ضغطة على النصف الأيسر من المربع مرة ثانية. يرمي signal closed بعد ما ترجع الكاميرا للاعب.

signal closed

const UI = preload("res://ui/UIKit.gd")
const Icons = preload("res://ui/Icons.gd")
const _NC = preload("res://world/city2/NewCity.gd")

const WORLD_X: float = 450.0      # نصف عرض الأرض (م): 200 خلية × 4.5
const WORLD_Z: float = 337.5      # نصف عمق الأرض (م): 150 خلية × 4.5
const DIST_MIN: float = 24.0      # أقرب تقريب (م من نقطة التركيز)
const DIST_MAX: float = 260.0     # أبعد تبعيد
const DIST_MAX_ISLAND: float = 20000.0   # the whole island (about 18 x 16 km) fits on the screen
const DIST_DETAIL_NEAR: float = 70.0    # أقرب من كذا = تفاصيل كاملة
const DIST_DETAIL_FAR: float = 190.0    # أبعد من كذا = أقل تفاصيل
const PITCH_NEAR: float = 68.0    # زاوية النظر للأسفل عند التقريب (درجة): تظهر المجسمات ثلاثية الأبعاد
const PITCH_FAR: float = 88.0     # وعند التبعيد شبه عمودية
const OPEN_TIME: float = 1.15
const CLOSE_TIME: float = 0.95
const FAR_MESH_LOD: float = 10.0  # mesh_lod_threshold عند التبعيد (أعلى = تفاصيل أقل)
const TAP_MS: int = 320
const TAP_SLOP: float = 14.0

## نوع العلامة: [المجموعة, اللون, الحجم (px), أقصى مسافة من الكاميرا (م), أقل مسافة تختفي بعدها قريب = لا]
const KINDS: Array = [
	{"group": "remote_player", "col": Color(0.25, 0.85, 1.0), "px": 18.0, "max": 330.0},
	{"group": "police_cars", "col": Color(1.0, 0.25, 0.25), "px": 14.0, "max": 200.0},
	{"group": "police_heli", "col": Color(1.0, 0.45, 0.2), "px": 16.0, "max": 360.0},
	{"group": "helicopters", "col": Color(1.0, 0.85, 0.25), "px": 16.0, "max": 360.0},
	{"group": "radar_target", "col": Color(0.85, 0.85, 0.9), "px": 11.0, "max": 130.0},
]
const POI_NAMES: Dictionary = {
	"poi_police": "الشرطة", "poi_gas": "محطة وقود", "poi_hospital": "مستشفى",
	"poi_school": "مدرسة", "poi_fire": "الإطفاء", "poi_food": "مطعم",
	"poi_airport": "مطار", "poi_garage": "موقف سيارات", "poi_harbour": "ميناء", "poi_city": "مدينة", "poi_village": "قرية",
}
const POI_COLORS: Dictionary = {
	"poi_police": Color(0.3, 0.5, 1.0), "poi_gas": Color(1.0, 0.7, 0.2), "poi_hospital": Color(1.0, 0.3, 0.35),
	"poi_school": Color(0.4, 0.85, 0.5), "poi_fire": Color(1.0, 0.45, 0.2), "poi_food": Color(0.95, 0.8, 0.35),
	"poi_airport": Color(0.2, 0.55, 0.95), "poi_garage": Color(0.45, 0.5, 0.62), "poi_harbour": Color(0.1, 0.55, 0.78),
	"poi_city": Color(0.32, 0.34, 0.44), "poi_village": Color(0.42, 0.6, 0.34),
}
const POI_MAX_DIST: float = 520.0
const HAZE := Color(0.36, 0.56, 0.92)   # blue haze: the whole world turns blue while the map is open
const DIST_MAX_QUARTER: float = 6750.0  # farthest zoom on the island: about a quarter of the map on screen
## Screen flash + radial motion blur while the camera rises into the map (and drops back). No tint, no ring.
const FX_SHADER: String = """
shader_type canvas_item;
uniform sampler2D screen_tex : hint_screen_texture, filter_linear;
uniform float blur = 0.0;
uniform float flash = 0.0;
void fragment() {
	vec2 dir = (vec2(0.5) - SCREEN_UV) * blur * 0.16;
	vec3 c = vec3(0.0);
	for (int i = 0; i < 10; i++) {
		c += texture(screen_tex, SCREEN_UV + dir * (float(i) / 9.0)).rgb;
	}
	c /= 10.0;
	c = mix(c, vec3(0.75, 0.92, 1.0), clamp(flash * 0.5, 0.0, 1.0));
	COLOR = vec4(c, 1.0);
}
"""
const DEEP_BLUE_NEAR: float = 300.0   # at the closest zoom the blue is gone completely
const DEEP_BLUE_FAR: float = 680.0    # from here up it is fully dark blue; below it the ground colour comes back
const ISLAND_DIST_MIN: float = 300.0  # island: the camera never gets closer than 300 m to the ground under it (also on mountains)
const LIVING_GROUPS: Array = ["npc", "police", "swat", "remote_player", "crowd_field"]   # creatures: hidden while the map is open

var _player: Node3D
var _pcam: Camera3D
var _cam: Camera3D
var _env: Environment
var _wenv: WorldEnvironment
var _sun: DirectionalLight3D
var _vp: Viewport
var _island: Node = null   # the island map (group "island_map"): its own size and ground height, NOT the old city box

var _state: int = 0          # 0 = تفتح، 1 = مفتوحة، 2 = تقفل
var _t: float = 0.0          # تقدّم الانتقال 0..1 (مع easing عند الاستعمال)
var _from_xf: Transform3D
var _from_fov: float = 70.0
var _focus: Vector3 = Vector3.ZERO
var _focus_goal: Vector3 = Vector3.ZERO
var _dist: float = 120.0
var _dist_goal: float = 120.0
var _panel_rect: Rect2 = Rect2()   # النصف الأيسر من المربع بإحداثيات الشاشة (ضغطة عليه تقفل)
var _u: float = 1.0

# حفظ الأصل لنرجعه
var _lod0: float = 1.0
var _sun0_energy: float = 1.0
var _sun0_shadow: bool = true
var _fog0_on: bool = false
var _fog0_col: Color = Color.WHITE
var _amb0: float = 1.0
var _adj0_on: bool = false

var _touches: Dictionary = {}     # index -> Vector2
var _down_at: Dictionary = {}     # index -> [msec, start pos]
var _moved: Dictionary = {}       # index -> true إذا تحرك أكثر من TAP_SLOP
var _pinch_prev: float = 0.0
var _mouse_drag: bool = false

var _root: Control
var _close_btn: Button
var _markers: Node3D
var _me: Sprite3D
var _arrow: Sprite3D            # the player as a flat arrow on the ground (points where he faces)
var _tex_arrow: ImageTexture
var _fx: ColorRect              # flash + motion blur on open / close
var _fx_mat: ShaderMaterial
var _dist_min: float = DIST_MIN      # closest zoom (the island: ISLAND_DIST_MIN above the ground)
var _hidden: Array = []              # creatures hidden while the map is open
var _hide_t: float = 0.0
var _hiding: bool = false
var _terrain: Node = null       # Rival Terrain: gets the dark blue through its own shader (not a screen overlay)
var _blue: float = 0.0
var _pool: Dictionary = {}        # group -> Array[Sprite3D]
var _poi_nodes: Array = []        # [Sprite3D, Label3D, Vector3]
var _tex_disc: ImageTexture
var _tex_ring: ImageTexture
var _icon_vps: Dictionary = {}   # icon id -> SubViewport (the icon painted once, used as a Sprite3D texture)
var _poi_max: float = POI_MAX_DIST   # markers fade out farther than this from the camera (the island is much bigger than the old city)
var _dist_max: float = DIST_MAX      # farthest zoom (the island: the whole island)
var _name_max: float = 175.0         # names show only when the camera is closer than this


## panel_left = المساحة (شاشة) للنصف الأيسر من المربع. يرجع false إذا ما قدر يفتح.
func open(player: Node3D, panel_left: Rect2) -> bool:
	_player = player
	_panel_rect = panel_left
	_vp = get_viewport()
	_island = get_tree().get_first_node_in_group("island_map")
	if _island == null:
		_island = get_tree().get_first_node_in_group("rival_terrain")   # the real map now: Rival Terrain 20.4 x 19.2 km
	_terrain = get_tree().get_first_node_in_group("rival_terrain")
	_pcam = player.get("camera") as Camera3D
	if _island != null:
		_dist_min = ISLAND_DIST_MIN
		_dist_max = DIST_MAX_QUARTER   # zoom out until about a quarter of the island is visible
		_poi_max = 40000.0             # icons must not fade out by distance at this zoom
	if _pcam == null:
		return false
	layer = 11
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_to_group("map_view_3d")
	_u = clampf(minf(_vp.get_visible_rect().size.y / 720.0, _vp.get_visible_rect().size.x / 1100.0), 0.5, 2.0)

	_cam = Camera3D.new()
	_cam.name = "MapCamera"
	_cam.top_level = true
	_cam.near = 0.2
	_cam.far = maxf(_pcam.far, 600.0)
	_cam.fov = _pcam.fov
	_from_fov = _pcam.fov
	_from_xf = _pcam.global_transform
	add_child(_cam)
	_cam.global_transform = _from_xf   # يبدأ بالضبط من كاميرا اللعبة: بدون قفزة

	_setup_env()
	_lod0 = _vp.mesh_lod_threshold
	_sun = get_tree().root.find_child("Sun", true, false) as DirectionalLight3D
	if _sun != null:
		_sun0_energy = _sun.light_energy
		_sun0_shadow = _sun.shadow_enabled

	var p: Vector3 = _player.global_position
	_focus = Vector3(p.x, p.y, p.z)
	_focus = _clamp_focus(_focus, _dist_min + 30.0)
	_focus_goal = _focus
	_dist = clampf(_pcam.global_position.distance_to(p) + 30.0, _dist_min + 10.0, maxf(110.0, _dist_min + 10.0))
	_dist_goal = maxf(120.0, _dist_min)   # يطلع لارتفاع افتراضي متوسط

	_build_ui()
	_build_markers()
	_cam.make_current()
	_state = 0
	_t = 0.0
	return true


func is_open() -> bool:
	return _state != 2


func close() -> void:
	if _state == 2:
		return
	_state = 2
	_t = 1.0
	_touches.clear()
	_down_at.clear()
	_moved.clear()
	if _close_btn != null:
		_close_btn.disabled = true


func _setup_env() -> void:
	_wenv = get_tree().root.find_child("WorldEnvironment", true, false) as WorldEnvironment
	if _wenv != null and _wenv.environment != null:
		_env = _wenv.environment.duplicate() as Environment   # نسخة: نفس شكل اللعبة بالضبط وقت الفتح
	else:
		_env = Environment.new()
	_fog0_on = _env.fog_enabled
	_fog0_col = _env.fog_light_color
	_amb0 = _env.ambient_light_energy
	_adj0_on = _env.adjustment_enabled
	_env.fog_mode = Environment.FOG_MODE_DEPTH
	_env.fog_depth_curve = 1.0
	_env.fog_depth_begin = 4000.0
	_env.fog_depth_end = 8000.0
	_cam.environment = _env   # يبدّل بيئة هذي الكاميرا فقط، بيئة اللعبة ما تتغير


func _build_ui() -> void:
	_root = Control.new()
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)
	var size: Vector2 = _vp.get_visible_rect().size
	var sh := Shader.new()
	sh.code = FX_SHADER
	_fx_mat = ShaderMaterial.new()
	_fx_mat.shader = sh
	_fx = ColorRect.new()
	_fx.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_fx.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fx.material = _fx_mat
	_fx.visible = false
	_root.add_child(_fx)
	var bs: Vector2 = Vector2(58.0, 58.0) * _u
	_close_btn = Button.new()
	_close_btn.text = "✕"
	_close_btn.focus_mode = Control.FOCUS_NONE
	_close_btn.size = bs
	_close_btn.position = Vector2(size.x - bs.x - 22.0 * _u, 22.0 * _u)
	_close_btn.add_theme_font_size_override("font_size", int(26.0 * _u))
	_close_btn.add_theme_color_override("font_color", Color.WHITE)
	var sb: StyleBoxFlat = UI.box(Color(0.03, 0.035, 0.06, 0.62), int(29.0 * _u), Color(1, 1, 1, 0.22), 2, 6, 2)
	_close_btn.add_theme_stylebox_override("normal", sb)
	_close_btn.add_theme_stylebox_override("hover", sb)
	_close_btn.add_theme_stylebox_override("pressed", UI.box(Color(0.15, 0.17, 0.24, 0.8), int(29.0 * _u), Color(1, 1, 1, 0.4), 2, 6, 2))
	_close_btn.pressed.connect(close)
	_close_btn.modulate.a = 0.0
	_root.add_child(_close_btn)


func _make_tex(ring: bool) -> ImageTexture:
	var n: int = 64
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	var c: float = (n - 1) * 0.5
	for y in n:
		for x in n:
			var d: float = Vector2(x - c, y - c).length() / c
			var a: float = 0.0
			if ring:
				a = clampf((1.0 - absf(d - 0.72) / 0.22) * 1.6, 0.0, 1.0)
			else:
				a = clampf((1.0 - d) * 6.0, 0.0, 1.0)
			img.set_pixel(x, y, Color(1, 1, 1, a))
	return ImageTexture.create_from_image(img)


## White arrow with a dark outline and a blue glow, drawn once (the tip points to the top of the image).
func _make_arrow_tex() -> ImageTexture:
	var n: int = 96
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	var tip := Vector2(48.0, 8.0)
	var bl := Vector2(22.0, 84.0)
	var bn := Vector2(48.0, 66.0)
	var br := Vector2(74.0, 84.0)
	for y in n:
		for x in n:
			var p := Vector2(x + 0.5, y + 0.5)
			var d: float = _tri_dist(p, tip, bl, bn, br)   # < 0 inside
			var a: float = 0.0
			var col := Color(1, 1, 1, 0)
			if d < 0.0:
				col = Color(1, 1, 1, 1)
				a = 1.0
			elif d < 5.0:
				col = Color(0.02, 0.06, 0.16, 1)
				a = 1.0
			elif d < 14.0:
				col = Color(0.2, 0.55, 1.0, 1)
				a = (1.0 - (d - 5.0) / 9.0) * 0.55
			col.a = a
			img.set_pixel(x, y, col)
	return ImageTexture.create_from_image(img)


## Signed-ish distance to the arrow shape (two triangles: tip-bl-bn and tip-bn-br).
func _tri_dist(p: Vector2, a: Vector2, b: Vector2, c: Vector2, d: Vector2) -> float:
	var d1: float = _tri_sd(p, a, b, c)
	var d2: float = _tri_sd(p, a, c, d)
	return minf(d1, d2)


func _tri_sd(p: Vector2, a: Vector2, b: Vector2, c: Vector2) -> float:
	var e0: Vector2 = b - a
	var e1: Vector2 = c - b
	var e2: Vector2 = a - c
	var v0: Vector2 = p - a
	var v1: Vector2 = p - b
	var v2: Vector2 = p - c
	var pq0: Vector2 = v0 - e0 * clampf(v0.dot(e0) / e0.dot(e0), 0.0, 1.0)
	var pq1: Vector2 = v1 - e1 * clampf(v1.dot(e1) / e1.dot(e1), 0.0, 1.0)
	var pq2: Vector2 = v2 - e2 * clampf(v2.dot(e2) / e2.dot(e2), 0.0, 1.0)
	var s: float = signf(e0.x * e2.y - e0.y * e2.x)
	var dx: float = minf(minf(pq0.dot(pq0), pq1.dot(pq1)), pq2.dot(pq2))
	var dy: float = minf(minf(s * (v0.x * e0.y - v0.y * e0.x), s * (v1.x * e1.y - v1.y * e1.x)), s * (v2.x * e2.y - v2.y * e2.x))
	return -sqrt(dx) * signf(dy)


func _sprite(col: Color, ring: bool) -> Sprite3D:
	var s := Sprite3D.new()
	s.texture = _tex_ring if ring else _tex_disc
	s.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	s.fixed_size = true
	s.no_depth_test = true
	s.render_priority = 10
	s.shaded = false
	s.modulate = col
	s.double_sided = true
	s.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return s


func _build_markers() -> void:
	_tex_disc = _make_tex(false)
	_tex_ring = _make_tex(true)
	_markers = Node3D.new()
	_markers.name = "MapMarkers"
	_markers.top_level = true
	add_child(_markers)
	_me = _sprite(Color(1, 1, 1), false)
	_markers.add_child(_me)
	_me.visible = false   # replaced by the arrow
	_tex_arrow = _make_arrow_tex()
	_arrow = Sprite3D.new()
	_arrow.texture = _tex_arrow
	_arrow.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	_arrow.fixed_size = true
	_arrow.no_depth_test = true
	_arrow.render_priority = 14
	_arrow.shaded = false
	_arrow.double_sided = true
	_arrow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_markers.add_child(_arrow)
	var places: Array = _NC.map_places()
	if _island != null and not _island.has_method("ground_y"):
		places = []   # these icons belong to the old city, not to Rival Terrain
	var st: Node = get_tree().get_first_node_in_group("police_station")
	for pl in places:
		var id: String = String(pl[0])
		var pos := Vector3(float(pl[1]), 0.0, float(pl[2]))
		if _island == null and id == "poi_police" and st != null and st.get("center") != null and st.get("center") != Vector3.ZERO:
			pos = Vector3(st.get("center").x, 0.0, st.get("center").z)
		if _island != null:
			pos.y = maxf(float(_island.call("ground_y", pos.x, pos.z)), 0.0)
		else:
			pos.y = _NC.mesh_y(pos.x, pos.z) if _NC.active else 0.0
		var col: Color = POI_COLORS.get(id, Color.WHITE)
		var sp := _sprite(col, false)
		_markers.add_child(sp)
		var rg := _sprite(Color(1, 1, 1, 0.95), true)
		sp.add_child(rg)
		var ic := _sprite(Color(1, 1, 1, 1), false)   # the icon itself (gas pump, plane, cross ...) on top of the coloured disc
		ic.texture = _icon_tex(id)
		ic.render_priority = 12
		sp.add_child(ic)
		var lb := Label3D.new()
		lb.text = String(pl[3]) if pl.size() > 3 and String(pl[3]) != "" else String(POI_NAMES.get(id, ""))
		lb.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		lb.fixed_size = true
		lb.no_depth_test = true
		lb.shaded = false
		lb.pixel_size = 0.0011
		lb.font_size = 40
		lb.outline_size = 10
		lb.modulate = Color(1, 1, 1)
		lb.outline_modulate = Color(0.04, 0.05, 0.08, 0.9)
		_markers.add_child(lb)
		_poi_nodes.append([sp, lb, pos, id])


func _pool_get(group: String, idx: int, col: Color) -> Sprite3D:
	if not _pool.has(group):
		_pool[group] = []
	var arr: Array = _pool[group]
	while arr.size() <= idx:
		var s := _sprite(col, false)
		_markers.add_child(s)
		arr.append(s)
	return arr[idx]


# ---------------------------------------------------------------- كاميرا الخريطة

func _pitch_for(d: float) -> float:
	return deg_to_rad(lerpf(PITCH_NEAR, PITCH_FAR, smoothstep(DIST_MIN, DIST_DETAIL_FAR + 40.0, d)))


func _map_xf(focus: Vector3, d: float) -> Transform3D:
	var p: float = _pitch_for(d)
	var pos: Vector3 = focus + Vector3(0.0, sin(p), cos(p)) * d
	return Transform3D(Basis.IDENTITY, pos).looking_at(focus, Vector3.UP)


## يحصر نقطة التركيز بحيث ما تبان حواف العالم: الحد يضيق كل ما بعدت الكاميرا.
func _clamp_focus(f: Vector3, d: float) -> Vector3:
	var aspect: float = _vp.get_visible_rect().size.x / maxf(_vp.get_visible_rect().size.y, 1.0)
	var half_h: float = tan(deg_to_rad(_from_fov if _cam == null else _cam.fov) * 0.5)
	var foot_x: float = d * half_h * aspect * 0.8
	var foot_z: float = d * half_h * 0.9
	var wx: float = WORLD_X
	var wz: float = WORLD_Z
	if _island != null:   # the clamp used to be the old 900 x 675 m city: on the island it threw the camera kilometres away (the whole island streamed in under it = hard stutter)
		wx = 20000.0
		wz = 16000.0
		if _island.has_method("height_at") and not _island.has_method("ground_y"):
			wx = 10200.0   # Rival Terrain: 20.4 x 19.2 km
			wz = 9600.0
	var lx: float = maxf(wx - foot_x, 0.0)
	var lz: float = maxf(wz - foot_z, 0.0)
	return Vector3(clampf(f.x, -lx, lx), f.y, clampf(f.z, -lz, lz))


## The icon painted once into a small SubViewport (transparent) and used as a Sprite3D texture.
func _icon_tex(id: String) -> Texture2D:
	if _icon_vps.has(id):
		return (_icon_vps[id] as SubViewport).get_texture()
	var vp := SubViewport.new()
	vp.size = Vector2i(64, 64)
	vp.transparent_bg = true
	vp.disable_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	var c := Control.new()
	c.size = Vector2(64, 64)
	c.draw.connect(func() -> void: Icons.draw(c, id, Rect2(14.0, 14.0, 36.0, 36.0), Color.WHITE))
	vp.add_child(c)
	add_child(vp)
	_icon_vps[id] = vp
	return vp.get_texture()


## Island: up to which zoom distance an icon / its name still shows (cities, airports and the harbour always; services only when you are close).
func _poi_icon_dist(id: String) -> float:
	match id:
		"poi_city", "poi_airport", "poi_harbour":
			return 1.0e9
		"poi_village":
			return 9000.0
	return 1800.0


func _poi_name_dist(id: String) -> float:
	match id:
		"poi_city":
			return 1.0e9
		"poi_airport":
			return 12000.0
		"poi_harbour":
			return 6000.0
		"poi_village":
			return 4000.0
	return 450.0


func _ground_y(x: float, z: float) -> float:
	if _island != null and is_instance_valid(_island) and not _island.has_method("ground_y") and _island.has_method("height_at"):
		return maxf(float(_island.call("height_at", x, z)), 0.0)
	if _island != null and is_instance_valid(_island) and _island.has_method("ground_y"):
		return maxf(float(_island.call("ground_y", x, z)), 0.0)
	if _NC.active:
		return _NC.mesh_y(clampf(x, -WORLD_X, WORLD_X), clampf(z, -WORLD_Z, WORLD_Z))
	return _focus.y


func _process(delta: float) -> void:
	if _cam == null or not is_instance_valid(_pcam) or _player == null or not is_instance_valid(_player):
		_finish()
		return
	# الانتقال
	match _state:
		0:
			_t = minf(_t + delta / OPEN_TIME, 1.0)
			if _t >= 1.0:
				_state = 1
		2:
			_t = maxf(_t - delta / CLOSE_TIME, 0.0)
	var e: float = _ease(_t)
	# حركة سلسة للتركيز والبعد
	if _state != 2:
		var k: float = 1.0 - exp(-9.0 * delta)
		_dist = maxf(lerpf(_dist, _dist_goal, k), _dist_min)
		var g: Vector3 = _clamp_focus(_focus_goal, _dist)
		_focus_goal = g
		_focus = _focus.lerp(g, k)
	_focus.y = lerpf(_focus.y, _ground_y(_focus.x, _focus.z), 1.0 - exp(-6.0 * delta))
	var target: Transform3D = _map_xf(_focus, _dist)
	var from: Transform3D = _from_xf if _state == 0 else _pcam.global_transform   # الرجوع يكون لكاميرا اللاعب الحية (اللاعب ممكن يتحرك)
	var q: Quaternion = Quaternion(from.basis.orthonormalized()).slerp(Quaternion(target.basis.orthonormalized()), e)
	_cam.global_transform = Transform3D(Basis(q), from.origin.lerp(target.origin, e))
	_cam.fov = lerpf(_from_fov if _state != 2 else _pcam.fov, 55.0, e)
	_apply_look(e)
	_update_fx(e)
	_update_creatures(e, delta)
	_update_markers(e)
	if _close_btn != null:
		_close_btn.modulate.a = clampf((e - 0.55) / 0.45, 0.0, 1.0)
	if _state == 2 and _t <= 0.0:
		_finish()


## Dark blue on the terrain itself: full when the camera is far, fades out as it gets close to the ground and returns when it goes up.
func _update_fx(e: float) -> void:
	_blue = e * smoothstep(DEEP_BLUE_NEAR, DEEP_BLUE_FAR, _dist)
	_set_terrain_blue(_blue)
	if _fx == null:
		return
	var blur: float = 4.0 * e * (1.0 - e)
	var flash: float = smoothstep(0.0, 0.1, _t) * (1.0 - smoothstep(0.1, 0.35, _t))
	_fx.visible = blur > 0.01 or flash > 0.01
	if _fx.visible:
		_fx_mat.set_shader_parameter("blur", blur)
		_fx_mat.set_shader_parameter("flash", flash)


## Creatures (people, police, remote players, the far crowd) are hidden while the map is up; only inanimate things stay.
func _update_creatures(e: float, delta: float) -> void:
	var want: bool = e > 0.35
	if want:
		_hide_t -= delta
		if not _hiding or _hide_t <= 0.0:
			_hide_t = 0.25   # new ones spawn / get shown again by their own code: hide again
			_hiding = true
			for g in LIVING_GROUPS:
				for n in get_tree().get_nodes_in_group(g):
					var n3 := n as Node3D
					if n3 != null and n3.visible:
						n3.visible = false
						_hidden.append(n3)
	elif _hiding:
		_show_creatures()


func _show_creatures() -> void:
	for n in _hidden:
		if is_instance_valid(n):
			(n as Node3D).visible = true
	_hidden.clear()
	_hiding = false


func _set_terrain_blue(v: float) -> void:
	if _terrain != null and is_instance_valid(_terrain) and _terrain.has_method("set_map_blue"):
		_terrain.call("set_map_blue", v)


func _ease(x: float) -> float:
	return x * x * (3.0 - 2.0 * x)


## تفاصيل الخريطة: m = كم هي "خريطة" (0 = لعبة عادية، 1 = خريطة كاملة)، c = كم نقلل التفاصيل حسب التبعيد (0 قريب .. 1 بعيد).
func _apply_look(m: float) -> void:
	var c: float = smoothstep(DIST_DETAIL_NEAR, DIST_DETAIL_FAR, _dist)
	var far_amount: float = m * c
	_cam.far = maxf(_pcam.far, _dist * 4.0 + 300.0)
	_cam.near = lerpf(0.2, clampf(_dist * 0.02, 0.2, 200.0), m)   # a far camera needs a farther near plane (depth precision)
	# ضباب يخفي حواف العالم والأفق
	var fb: float = lerpf(6000.0, _dist * 1.7, m)
	var fe: float = lerpf(12000.0, _dist * 3.6, m)
	_env.fog_enabled = true
	_env.fog_depth_begin = fb
	_env.fog_depth_end = fe
	_env.fog_light_color = _fog0_col.lerp(HAZE, m * _blue)
	_env.fog_sky_affect = 1.0
	_env.ambient_light_energy = lerpf(_amb0, 1.25, m)   # إضاءة مسطحة أكثر (ظلال أقل حدّة)
	_env.adjustment_enabled = true
	_env.adjustment_saturation = lerpf(1.0, lerpf(1.05, 0.72, c), m)
	_env.adjustment_contrast = lerpf(1.0, lerpf(1.0, 0.9, c), m)
	_env.adjustment_brightness = lerpf(1.0, 1.08, m)
	# تفاصيل المجسمات: كل ما بعدت تصير أبسط، وكل ما قرّبت ترجع التفاصيل
	_vp.mesh_lod_threshold = lerpf(_lod0, maxf(_lod0, FAR_MESH_LOD), far_amount)
	if _sun != null and is_instance_valid(_sun):
		_sun.light_energy = lerpf(_sun0_energy, _sun0_energy * 0.8, m)
		_sun.shadow_enabled = _sun0_shadow and (m < 0.2 or c < 0.5)   # ظلال فقط وقت التقريب


func _restore_look() -> void:
	if _vp != null:
		_vp.mesh_lod_threshold = _lod0
	if _sun != null and is_instance_valid(_sun):
		_sun.light_energy = _sun0_energy
		_sun.shadow_enabled = _sun0_shadow


func _update_markers(m: float) -> void:
	if _markers == null:
		return
	var cp: Vector3 = _cam.global_position
	var vis: bool = m > 0.55
	var fade_in: float = clampf((m - 0.55) / 0.45, 0.0, 1.0)
	# أنا
	_me.visible = false
	_arrow.visible = vis
	if vis:
		var pp: Vector3 = _player.global_position + Vector3(0, 2.0, 0)
		var vr = _player.get("visual_root")   # the body model faces its local +Z
		var h: Vector3 = (vr as Node3D).global_transform.basis.z if vr is Node3D else -_player.global_transform.basis.z
		h.y = 0.0
		if h.length() < 0.001:
			h = Vector3(0, 0, -1)
		h = h.normalized()
		var yaw: float = atan2(-h.x, -h.z)
		_arrow.global_transform = Transform3D(Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, -PI * 0.5), pp)
		var beat: float = 1.0 + 0.07 * sin(Time.get_ticks_msec() * 0.006)
		_arrow.pixel_size = _px_size(44.0 * _u * beat) * 1.5
		_arrow.modulate = Color(1, 1, 1, fade_in)
	# الأماكن (محطة، مستشفى ...) لها حد مسافة وتختفي بسلاسة
	for entry in _poi_nodes:
		var sp: Sprite3D = entry[0]
		var lb: Label3D = entry[1]
		var wp: Vector3 = entry[2] + Vector3(0, 3.0, 0)
		var d: float = cp.distance_to(wp)
		if not vis or d > _poi_max:   # far away: nothing is touched (the island has ~100 icons)
			sp.visible = false
			lb.visible = false
			continue
		var a: float = fade_in * (1.0 - smoothstep(_poi_max * 0.7, _poi_max, d))
		sp.visible = a > 0.02
		var pid: String = String(entry[3])
		sp.visible = sp.visible and (_island == null or _dist < _poi_icon_dist(pid))
		lb.visible = sp.visible and _dist < (_name_max if _island == null else _poi_name_dist(pid))   # الأسماء تظهر وقت التقريب
		if sp.visible:
			sp.global_position = wp
			sp.modulate.a = a
			sp.pixel_size = _px_size(22.0 * _u)
			var ring: Sprite3D = sp.get_child(0) as Sprite3D
			ring.pixel_size = sp.pixel_size * 1.35
			ring.modulate.a = a
			if sp.get_child_count() > 1:
				var icon: Sprite3D = sp.get_child(1) as Sprite3D
				icon.pixel_size = sp.pixel_size
				icon.modulate.a = a
		if lb.visible:
			lb.global_position = wp
			lb.modulate.a = a
			lb.outline_modulate.a = a * 0.9
			lb.offset = Vector2(0.0, -34.0 * _u)
	# باقي الأنواع (مجموعات)
	for kind in KINDS:
		var g: String = kind["group"]
		var col: Color = kind["col"]
		var idx: int = 0
		if vis:
			for n in get_tree().get_nodes_in_group(g):
				if n == _player or not (n is Node3D) or not is_instance_valid(n):
					continue
				var np: Vector3 = (n as Node3D).global_position
				var d: float = cp.distance_to(np)
				if d > float(kind["max"]):
					continue
				var h = n.get("health")
				if h is Object and h.get("is_dead") == true:
					continue
				var sp := _pool_get(g, idx, col)
				idx += 1
				sp.visible = true
				sp.global_position = np + Vector3(0, 2.0, 0)
				_marker_style(sp, d, float(kind["px"]), float(kind["max"]), fade_in)
				sp.modulate = Color(col.r, col.g, col.b, sp.modulate.a)
		if _pool.has(g):
			var arr: Array = _pool[g]
			for i in range(idx, arr.size()):
				(arr[i] as Sprite3D).visible = false


## Sprite3D بحجم ثابت على الشاشة (fixed_size): نسبة حجمه من ارتفاع الشاشة = حجم الصورة × pixel_size / (2 × tan(fov/2)).
func _px_size(px: float) -> float:
	var h: float = maxf(_vp.get_visible_rect().size.y, 1.0)
	return px * 2.0 * tan(deg_to_rad(_cam.fov) * 0.5) / (64.0 * h)


func _marker_style(sp: Sprite3D, d: float, px: float, max_d: float, fade_in: float) -> void:
	var a: float = fade_in * (1.0 - smoothstep(max_d * 0.7, max_d, d))
	sp.modulate.a = a
	sp.pixel_size = _px_size(px * _u * lerpf(1.15, 0.8, smoothstep(DIST_MIN, minf(_dist_max, 1200.0), _dist)))


func _finish() -> void:
	_show_creatures()
	_set_terrain_blue(0.0)
	_restore_look()
	if _pcam != null and is_instance_valid(_pcam):
		_pcam.make_current()
	if _cam != null and is_instance_valid(_cam):
		_cam.environment = null
	closed.emit()
	queue_free()


func _exit_tree() -> void:
	_show_creatures()
	_set_terrain_blue(0.0)
	_restore_look()
	if _pcam != null and is_instance_valid(_pcam) and _cam != null and _cam.current:
		_pcam.make_current()


# ---------------------------------------------------------------- اللمس / الماوس

func _input(event: InputEvent) -> void:
	if _state == 2 or _cam == null:
		return
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		if t.pressed:
			if _close_btn != null and _close_btn.get_global_rect().has_point(t.position):
				return   # الزر يتولاها
			_touches[t.index] = t.position
			_down_at[t.index] = [Time.get_ticks_msec(), t.position]
			_moved[t.index] = false
			_pinch_prev = _pinch_dist()
		else:
			var was_tap: bool = _down_at.has(t.index) and not bool(_moved.get(t.index, true)) \
				and Time.get_ticks_msec() - int(_down_at[t.index][0]) <= TAP_MS and not t.canceled
			if was_tap and _panel_rect.has_point(t.position):
				close()
			_touches.erase(t.index)
			_down_at.erase(t.index)
			_moved.erase(t.index)
			_pinch_prev = _pinch_dist()
		get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag:
		var d := event as InputEventScreenDrag
		if not _touches.has(d.index):
			return
		_touches[d.index] = d.position
		if _down_at.has(d.index) and d.position.distance_to(_down_at[d.index][1]) > TAP_SLOP * _u:
			_moved[d.index] = true
		if _touches.size() >= 2:
			var pd: float = _pinch_dist()
			if _pinch_prev > 8.0 and pd > 8.0:
				_zoom_by(_pinch_prev / pd)
			_pinch_prev = pd
		elif bool(_moved.get(d.index, false)):
			_pan_by(d.relative)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_zoom_by(0.86)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_zoom_by(1.16)
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed and _close_btn != null and _close_btn.get_global_rect().has_point(mb.position):
				return
			_mouse_drag = mb.pressed
			if not mb.pressed and _down_at.has(-1):
				pass
	elif event is InputEventMouseMotion and _mouse_drag:
		_pan_by((event as InputEventMouseMotion).relative)


func _pinch_dist() -> float:
	if _touches.size() < 2:
		return 0.0
	var keys: Array = _touches.keys()
	return (_touches[keys[0]] as Vector2).distance_to(_touches[keys[1]])


func _zoom_by(factor: float) -> void:
	_dist_goal = clampf(_dist_goal * factor, _dist_min, _dist_max)


## السحب بالإصبع يحرك الأرض مع الإصبع: المسافة بالمتر لكل بكسل تعتمد على بعد الكاميرا.
func _pan_by(rel: Vector2) -> void:
	var size: Vector2 = _vp.get_visible_rect().size
	var m_per_px: float = 2.0 * _dist_goal * tan(deg_to_rad(_cam.fov) * 0.5) / maxf(size.y, 1.0)
	var sinp: float = sin(_pitch_for(_dist_goal))
	_focus_goal.x -= rel.x * m_per_px
	_focus_goal.z -= rel.y * m_per_px / maxf(sinp, 0.4)
	_focus_goal = _clamp_focus(_focus_goal, _dist_goal)
