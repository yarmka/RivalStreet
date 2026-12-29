extends Node3D
## City dressing, a child of CityRoot in world/Map.tscn. Positions come from world/CityLayout.gd (generated from the
## real ground of the city, so nothing overlaps the existing buildings / roads):
##  * new buildings (assets/map/new_york_buildings.glb): low-rise in the west, mixed in the middle, towers + landmarks in the east
##  * Hungry Jack's copies on free lots, entrance facing the nearest street
##  * new east streets, street lamps (assets/map/street_light_pack.glb) with ground light pools + a few real lights
##  * windows: lit only at night (new buildings: random windows by shader; old city: emission scaled by night)
##  * traffic lights: fixed cycle, green 11 s / yellow 2.5 s / red; the cross street gets green 15 s later (1.5 s all-red).
##    Works on the new signals AND on the signals already inside the city model.
##  * (city update 1) about 3x more street lamps (Layout.EXTRA_LAMPS, baked from the real sidewalks) and only a few traffic lights are kept
##    (KEEP_OLD_SIGNALS / KEEP_NEW_SIGNALS below); the other signals are hidden.

const Layout = preload("res://world/CityLayout.gd")
const MeshBank = preload("res://boot/MeshBank.gd")
const LampFx = preload("res://world/LampFx.gd")
const _NewCity = preload("res://world/city2/NewCity.gd")
const CityGlobals = preload("res://world/city2/CityGlobals.gd")
const GS = preload("res://ui/GameSettings.gd")
const GY: float = 0.16
const STATION_POS := Vector3(113.0, 0.16, -14.0)   # police station (section 9): the block between the roads z -23..-5, x 77..137
const STATION_YAW: float = 180.0   # the entrance + yard face WEST (inland); at 0 they faced the sea
const STATION_REMOVE: Array[int] = [73, 74, 75, 76]  # the 4 towers that stood on that spot (indices into Layout.BUILDINGS, stride 5). 73 (x 85.7, z -14, ~15 m wide) stood INSIDE the yard + gate: cars/cops/tanks/walkers spawned in its collision and never got out
const LAMP_K: float = 1.5
const LAMP_COL_RADIUS: float = 0.25   # solid street-lamp pole (players and cars cannot walk through it)
const LAMP_COL_HEIGHT: float = 8.2   # the whole pole is solid (was 5.0: the upper part had no collision)
const PALM_COL_RADIUS: float = 0.32   # solid palm trunk
const PALM_COL_HEIGHT: float = 4.5
const PLANTER_SIZE: float = 1.7       # green square under every palm: it looks planted in a small bed, not stuck in the paving
const PLANTER_H: float = 0.09
const PALM_CHUNK: float = 80.0        # palms are grouped in 80 m squares so far ones are skipped by the GPU
const PALM_VIEW: float = 170.0
const PalmLayout = preload("res://world/PalmLayout.gd")
const REST_Y: float = 0.305
const REST_SCALE: float = 0.8          # the Hungry Jack's model scale (also in world/Map.tscn, node Restaurant/Model)
const REST_COL_MIN_Y: float = 0.45     # m: triangles that stay lower than this get no collision (kerbs, lines, floor plates)
const CYCLE: float = 30.0
const GREEN_T: float = 11.0
const YELLOW_T: float = 2.5
const SPOTS: int = 4          # real lights: was 12 (they were the main night cost). The ground light of every lamp is now BAKED (LampFx).
const SPOT_RANGE: float = 34.0   # was 40: light spread -15%
const SPOT_ANGLE: float = 68.0   # was 80: -15%
const SPOT_ENERGY: float = 8.0   # was 11: the baked ground light carries most of the look now
const SPOT_NEAR: float = 45.0    # only lamps closer than this to the camera can get a real light
## Traffic lights are too many: only these stay. Old city model: names of the StopLights groups (all on the main street z = -57):
## StopLights1 = x -229, StopLights3 = x -57. StopLights4 + StopLights5 together are the x -180 crossing, StopLights = x -114,
## StopLights2 = x 0, StopLights6 = x -301 (all of those are hidden). New east street: indices into Layout.NEW_INTERSECTIONS (0..5, north to south).
const KEEP_OLD_SIGNALS: Array = ["StopLights1", "StopLights3"]
const KEEP_NEW_SIGNALS: Array = [1, 4]
const POOL_SIZE: float = 22.1   # ground light pool under every lamp (was 26: more lamps now, so a bit smaller = same cost)
const LAMP_COL := Color(1.0, 0.72, 0.28)   # warm yellow street light (was cold white LED)
const GLOW_BOOST: float = 2.2   # tower / building lights at night (they were too dim)
const GLOW_NAMES: Array = ["Paramount1GLOW", "FillerBuildings1GLOW", "elise", "LMProjects1GLOW", "FishFactory1GLOW",
		"Pawnshop1GLOW", "CityProps1GLOW", "WhiteGlow", "WhiteGlow1"]
const LENS_COL: Array = [Color(1.0, 0.08, 0.05), Color(1.0, 0.68, 0.05), Color(0.1, 1.0, 0.25)]  # red, amber, green

const WINDOW_SHADER := """
shader_type spatial;
render_mode blend_add, unshaded, depth_draw_never;
global uniform float city_night;
varying vec3 wp; varying vec3 wn; varying vec3 sd;
float h21(vec2 p){ return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
void vertex(){
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	sd = MODEL_MATRIX[3].xyz;
}
void fragment(){
	if (city_night < 0.01 || abs(wn.y) > 0.35 || wp.y < 3.5) { discard; }
	float u = abs(wn.x) > abs(wn.z) ? wp.z : wp.x;
	vec2 g = vec2(u / 3.4, wp.y / 3.8);
	vec2 id = floor(g); vec2 f = fract(g);
	vec2 seed = floor(sd.xz * 0.37);
	float dens = h21(sd.xz);
	// offices light up in groups (same floor, neighbouring rooms), not as even random dots
	float room = h21(vec2(floor(id.x / 3.0), id.y) + seed);
	float one = h21(id + seed);
	float on = step(mix(one, room, 0.55), 0.22 + 0.34 * dens);
	// ONE BY ONE: every window has its own switch-on time on the way to full night (dusk: a few lights, later more), no sudden flash
	float thr = h21(id + seed + 13.7);
	float ramp = smoothstep(thr * 0.82, thr * 0.82 + 0.10, city_night);
	// the evening goes on: every ~2 min a part of the lit windows goes dark (people go to sleep) and others come on, one window at a time
	float epoch = floor(TIME / 120.0 + h21(id + seed) * 40.0);
	float awake = step(0.22, h21(id + seed + epoch * 1.713));
	on *= awake;
	// soft frame edges (no shimmering squares far away)
	vec2 aa = fwidth(g) * 0.75 + vec2(0.01);
	float m = smoothstep(0.16 - aa.x, 0.16 + aa.x, f.x) * (1.0 - smoothstep(0.84 - aa.x, 0.84 + aa.x, f.x))
			* smoothstep(0.24 - aa.y, 0.24 + aa.y, f.y) * (1.0 - smoothstep(0.80 - aa.y, 0.80 + aa.y, f.y));
	float k = h21(id + 7.3);
	// warm tungsten, softer white, a few cold fluorescent / TV rooms
	vec3 col = k < 0.50 ? vec3(1.0, 0.66, 0.34) : (k < 0.80 ? vec3(1.0, 0.84, 0.60) : (k < 0.92 ? vec3(0.80, 0.90, 1.0) : vec3(0.45, 0.62, 1.0)));
	// inside the room: bright ceiling lamp falling off to the floor, a darker corner, curtains / blinds in some, a middle mullion
	float ny = clamp((f.y - 0.24) / 0.56, 0.0, 1.0);
	float shade = mix(0.40, 1.0, pow(ny, 0.8));
	shade *= mix(0.72, 1.0, 1.0 - abs(f.x - 0.5) * 1.2);
	float blind = step(0.60, h21(id + 2.1)) * step(1.0 - h21(id + 4.7) * 0.7, ny);
	shade *= 1.0 - 0.7 * blind;
	float curtain = step(0.78, h21(id + 5.9));   // curtain on one side: half of the window is dark
	shade *= 1.0 - 0.75 * curtain * step(f.x, 0.2 + 0.4 * h21(id + 6.3));
	float slats = 0.8 + 0.2 * sin(f.y * 70.0) * step(0.8, h21(id + 8.8));   // venetian blinds
	shade *= slats;
	shade *= 1.0 - 0.35 * (1.0 - smoothstep(0.012, 0.03, abs(f.x - 0.5)));
	float tv = step(0.92, k) * (0.78 + 0.22 * sin(TIME * (5.0 + 9.0 * h21(id)) + h21(id + 3.0) * 30.0) * sin(TIME * 2.3 + h21(id) * 50.0));   // flickering TV light
	float power = mix(0.45, 1.5, h21(id + 11.9)) * mix(1.0, tv, step(0.92, k));
	// far away the detail would shimmer: the lit windows average out to a soft glow
	float far = smoothstep(80.0, 260.0, length(wp - CAMERA_POSITION_WORLD));
	shade = mix(shade, 0.7, far);
	ALBEDO = col * shade * power * on * ramp * m * 1.6;
}
"""
const POOL_SHADER := """
shader_type spatial;
render_mode blend_add, unshaded, depth_draw_never, cull_disabled;
global uniform float city_night;
void fragment(){
	float d = length(UV - vec2(0.5)) * 2.0;
	float a = pow(clamp(1.0 - d, 0.0, 1.0), 2.0);
	ALBEDO = vec3(1.0, 0.7, 0.25) * a * 0.12 * city_night;   // faint warm tint only (0.9 looked like a glowing sheet over the asphalt)
}
"""
## The city's own streets (the "RoadsGround" material): the new asphalt photo + the street markings, drawn only where the baked street grid
## (assets/map/asphalt/road_mask.png) says "street"; sidewalks / plazas keep their old look.
const CITY_ROAD_SHADER := """
shader_type spatial;
uniform sampler2D orig_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D asphalt : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D road_mask : filter_linear, repeat_disable;
uniform sampler2D marks : filter_linear_mipmap_anisotropic, repeat_disable;
uniform mat4 world_to_city;
global uniform float city_night;
global uniform sampler2D lamp_light;
global uniform vec4 lamp_rect;
uniform vec2 origin = vec2(-308.8, -179.6);
uniform vec2 extent = vec2(446.5, 187.5);
uniform float tile = 3.0;
varying vec3 wpos;
void vertex(){ wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment(){
	vec3 cl = (world_to_city * vec4(wpos, 1.0)).xyz;
	vec2 uv = (cl.xz - origin) / extent;
	float m = smoothstep(0.35, 0.65, texture(road_mask, uv).r);
	vec3 base = texture(orig_tex, UV).rgb;
	vec3 road = texture(asphalt, cl.xz / tile).rgb;
	vec4 mk = texture(marks, uv);
	road = mix(road, vec3(0.88, 0.88, 0.84), clamp(mk.r, 0.0, 1.0) * 0.92);
	road = mix(road, vec3(0.96, 0.74, 0.12), clamp(mk.g, 0.0, 1.0) * 0.95);
	ALBEDO = mix(base, road, m);
	// baked street-lamp light on the ground (world/LampFx.gd): no real light needed
	float lp = texture(lamp_light, (wpos.xz - lamp_rect.xy) * lamp_rect.zw).r;
	EMISSION = ALBEDO * vec3(1.0, 0.72, 0.30) * lp * city_night * 2.4;
	ROUGHNESS = 0.95;
	SPECULAR = 0.15;
	METALLIC = 0.0;
}
"""
const ASPHALT_DIR := "res://assets/map/asphalt/"
const LENS_SHADER := """
shader_type spatial;
render_mode unshaded;
void fragment(){ ALBEDO = COLOR.rgb * (0.07 + COLOR.a * 2.2); }
"""
const ROAD_SHADER := """
shader_type spatial;
uniform vec2 size = vec2(10.0, 11.0);
uniform int kind = 1;
uniform sampler2D asphalt : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float tile = 3.0;
global uniform float city_night;
global uniform sampler2D lamp_light;
global uniform vec4 lamp_rect;
varying vec3 wpos;
void vertex(){ wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment(){
	vec2 p = UV * size;
	vec3 c = texture(asphalt, p / tile).rgb;
	if (kind != 0) {
		float cl = abs(p.y - size.y * 0.5);
		if (cl > 0.12 && cl < 0.32) { c = vec3(0.85, 0.65, 0.1); }
		float lane = abs(abs(p.y - size.y * 0.5) - size.y * 0.25);
		if (lane < 0.07 && fract(p.x / 6.0) < 0.5) { c = vec3(0.8); }
		if (p.y < 0.2 || p.y > size.y - 0.2) { c = vec3(0.75); }
	}
	ALBEDO = c; ROUGHNESS = 1.0; SPECULAR = 0.0; METALLIC = 0.0;
	float lp = texture(lamp_light, (wpos.xz - lamp_rect.xy) * lamp_rect.zw).r;
	EMISSION = c * vec3(1.0, 0.72, 0.30) * lp * city_night * 2.4;
}
"""

static var _global_added: bool = false
var _preview: bool = false
var _night: float = 0.0
var _dn: Node
var _t_night: float = 0.0
var _t_sig: float = 0.0
var _t_spot: float = 0.0
var _glow: Array = []        # [StandardMaterial3D, base energy]
var _lamp_mats: Array = []
var _heads: Array = []       # lamp head positions (local)
var _spots: Array = []
var _spot_head: Array = []   # head index each real light shows now (-1 = none)
var _spot_next: Array = []   # head it must move to (-2 = no change). It fades out, jumps, fades in: no popping
var _spot_k: Array = []      # 0..1 fade of each light
var _new_lens: MultiMeshInstance3D
var _new_heads: Array = []   # [first lens index, axis, offset, last state]
var _old_sigs: Array = []    # [3 lens MeshInstance3D, axis, offset, last state]
var _lens_mats: Array = []   # per colour [off, on]
var _win_mat: ShaderMaterial
var _bld_shapes: Dictionary = {}   # building type -> shared collision
var _rest_shape: ConcavePolygonShape3D   # shared collision of all Hungry Jack's copies (see _restaurant_shape)

## The dressing is built over many frames (same idea as ForestBase._fslice): MapBuilder waits for dressing_ready and then raises map_ready,
## the loading screen keeps animating meanwhile. The result (nodes, meshes, chunks, collisions) is the same as the old one-frame build.
signal dressing_ready
var is_built: bool = false
## دمج مجسمات المدينة يبدأ بعد dressing_ready، فكان يكمل داخل اللعب بدون ما يظهر تقدمه ولا ينحفظ لو طلعت قبل ما ينتهي.
## الآن BakeManager (شاشة التحميل) ينتظر merge_finished ويعرض النسبة.
static var current: Node = null
var merge_finished: bool = false
var merge_progress: float = 0.0
var _merge_note_pct: int = -1
const FSLICE_US: int = 16000   # the loading screen waits for dressing_ready (MapBuilder), so a big slice per frame is safe
var _fs_t0: int = 0


## Gives the frame back once the current slice used FSLICE_US microseconds.
## One line per build stage: nodes / objects / video memory, so the source of the object count can be read from the log.
## Ground height under a street thing. The new city has hills, so nothing stands on the old flat GY any more.
func _gy(x: float, z: float) -> float:
	if not _NewCity.active:
		return GY
	var m: float = _NewCity.mesh_y(x, z)
	var r: float = _NewCity.road_y(x, z)
	if absf(r - m) > 0.001:   # on a bridge deck: the lamp stands on the raised sidewalk (0.15 m)
		return r + 0.15
	return m + 0.02


## Section 5: the new city only needs its street furniture (lamps with baked light + breakable poles, palms, traffic lights).
## Buildings, streets, restaurants and the police station are built by world/city2/NewCity.gd itself.
func _build_new_city_dressing() -> void:   # coroutine
	var lamp := ResourceTrace.load_res("res://assets/map/street_light_pack.glb") as PackedScene
	if lamp != null:
		_build_lamps(lamp)
	_stat("lamps")
	await _fslice()
	var palm := ResourceTrace.load_res("res://assets/map/palm_trees.glb") as PackedScene
	if palm != null:
		_build_palms(palm)
	_stat("palms")
	await _fslice()
	_build_new_signals()
	if not is_inside_tree():
		return
	await get_tree().process_frame
	_update_night()
	is_built = true
	dressing_ready.emit()


func _stat(stage: String) -> void:
	print("[CityStats] %-10s nodes=%d objects=%d vram=%dMB" % [stage, int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		int(Performance.get_monitor(Performance.OBJECT_COUNT)), int(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0)])


func _fslice() -> void:
	if Time.get_ticks_usec() - _fs_t0 > FSLICE_US:
		if not is_inside_tree():
			return
		await get_tree().process_frame
		_fs_t0 = Time.get_ticks_usec()


func _exit_tree() -> void:
	if current == self:
		current = null


func _ready() -> void:
	_preview = get_viewport() is SubViewport
	current = self
	CityGlobals.ensure()   # city_night + lamp_light / lamp_rect: before the first road shader is compiled (section 5: shared with NewCity)
	_win_mat = _shader_mat(WINDOW_SHADER)
	for c in LENS_COL:
		var pair: Array = []
		for on in [false, true]:
			var m := StandardMaterial3D.new()
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			m.albedo_color = c if on else c * 0.12
			m.emission_enabled = on
			m.emission = c
			m.emission_energy_multiplier = 2.5
			pair.append(m)
		_lens_mats.append(pair)
	_fs_t0 = Time.get_ticks_usec()
	_stat("start")
	if _NewCity.active:
		await _build_new_city_dressing()
		return
	_build_roads()
	_stat("roads")
	await _fslice()
	var ny := ResourceTrace.load_res("res://assets/map/new_york_buildings.glb") as PackedScene
	if ny != null:
		await _build_buildings(ny)
	_stat("buildings")
	await _fslice()
	var rest := ResourceTrace.load_res("res://assets/map/hungry_jacks_restaurant_low_poly.glb") as PackedScene
	if rest != null:
		_build_restaurants(rest)
	_stat("restaurants")
	await _fslice()
	var lamp := ResourceTrace.load_res("res://assets/map/street_light_pack.glb") as PackedScene
	if lamp != null:
		_build_lamps(lamp)
	_stat("lamps")
	await _fslice()
	var palm := ResourceTrace.load_res("res://assets/map/palm_trees.glb") as PackedScene
	if palm != null:
		_build_palms(palm)
	await _fslice()
	if not _preview:
		PoliceStation.build(self, STATION_POS, STATION_YAW, true)
	await _fslice()
	_build_new_signals()
	if not is_inside_tree():
		return
	await get_tree().process_frame   # (was call_deferred: the city nodes are in the tree and have their transforms)
	_fs_t0 = Time.get_ticks_usec()
	await _scan_city()
	_stat("merged")
	_update_night()
	is_built = true
	dressing_ready.emit()


func _shader_mat(code: String) -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = code
	var m := ShaderMaterial.new()
	m.shader = sh
	return m


# ---------------------------------------------------------------- roads
## Loads an imported texture again as an ImageTexture WITH mipmaps (the import has none: thin lines / asphalt grain would shimmer far away).
static var _mip_cache: Dictionary = {}   # path -> Texture2D: asphalt_col.jpg was decoded + mip-mapped twice (roads + city asphalt) = two copies in VRAM


func _mip_tex(path: String) -> Texture2D:
	if _mip_cache.has(path) and is_instance_valid(_mip_cache[path]):
		return _mip_cache[path]
	var made: Texture2D = _mip_tex_build(path)
	if made != null:
		_mip_cache[path] = made
	return made


func _mip_tex_build(path: String) -> Texture2D:
	var t := ResourceTrace.load_res(path) as Texture2D
	if t == null:
		push_warning("CityDressing: missing " + path)
		return null
	var img: Image = t.get_image()
	if img == null or img.is_empty():
		return t            # no CPU copy of the texture (VRAM-compressed import): use it as it is
	if img.is_compressed():
		img.decompress()
	img.generate_mipmaps()
	return SafeTex.from_image(img)


## Swaps the old "RoadsGround" material of the city model for the asphalt + markings shader above.
func _apply_city_asphalt(city: Node) -> void:
	var asp := _mip_tex(ASPHALT_DIR + "asphalt_col.jpg")
	var marks := _mip_tex(ASPHALT_DIR + "road_marks.png")
	var mask := ResourceTrace.load_res(ASPHALT_DIR + "road_mask.png") as Texture2D
	if asp == null or marks == null or mask == null:
		return   # a file is missing: the old streets stay as they were
	var sh := Shader.new()
	sh.code = CITY_ROAD_SHADER
	var to_city := Projection(Transform3D.IDENTITY)
	var par := get_parent() as Node3D
	if par != null and par.is_inside_tree():
		to_city = Projection(par.global_transform.affine_inverse())
	var made: Dictionary = {}
	for node in city.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.mesh == null:
			continue
		for s in mi.mesh.get_surface_count():
			var mat := mi.mesh.surface_get_material(s) as StandardMaterial3D
			if mat == null or not mat.resource_name.contains("Roads"):
				continue
			if not made.has(mat):
				var sm := ShaderMaterial.new()
				sm.shader = sh
				sm.set_shader_parameter("orig_tex", mat.albedo_texture)
				sm.set_shader_parameter("asphalt", asp)
				sm.set_shader_parameter("road_mask", mask)
				sm.set_shader_parameter("marks", marks)
				sm.set_shader_parameter("world_to_city", to_city)
				made[mat] = sm
			mi.set_surface_override_material(s, made[mat])


func _build_roads() -> void:
	var rd: Array = Layout.ROADS
	var sh := Shader.new()
	sh.code = ROAD_SHADER
	var asp_tex := _mip_tex(ASPHALT_DIR + "asphalt_col.jpg")
	for i in range(0, rd.size(), 5):
		var x0: float = rd[i]; var z0: float = rd[i + 1]; var x1: float = rd[i + 2]; var z1: float = rd[i + 3]
		var kind: int = int(rd[i + 4])
		var vertical: bool = kind == 2
		var pm := PlaneMesh.new()
		pm.size = Vector2(z1 - z0, x1 - x0) if vertical else Vector2(x1 - x0, z1 - z0)
		var mat := ShaderMaterial.new()
		mat.shader = sh
		mat.set_shader_parameter("size", pm.size)
		mat.set_shader_parameter("kind", kind)
		if asp_tex != null:
			mat.set_shader_parameter("asphalt", asp_tex)
		var mi := MeshInstance3D.new()
		mi.mesh = pm
		mi.material_override = mat
		mi.position = Vector3((x0 + x1) * 0.5, GY + 0.04, (z0 + z1) * 0.5)
		if vertical:
			mi.rotation.y = PI * 0.5
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)


# ---------------------------------------------------------------- buildings
func _type_nodes(root: Node) -> Array:
	var best: Node = null
	for n in root.find_children("*", "Node3D", true, false):
		if best == null or n.get_child_count() > best.get_child_count():
			best = n
	return best.get_children() if best != null else []


## Can this building type be copied by _fast_copy? Only plain Node3D / MeshInstance3D nodes (anything else uses duplicate()). Checked once per type.
var _fast_ok_cache: Dictionary = {}


func _fast_ok(t: int, src: Node) -> bool:
	if _fast_ok_cache.has(t):
		return bool(_fast_ok_cache[t])
	var ok: bool = _fast_check(src)
	_fast_ok_cache[t] = ok
	return ok


func _fast_check(n: Node) -> bool:
	var cn: String = n.get_class()
	if cn != "Node3D" and cn != "MeshInstance3D":
		return false
	if n.get_script() != null:
		return false
	for c in n.get_children():
		if not _fast_check(c):
			return false
	return true


## The same copy as duplicate() for a Node3D / MeshInstance3D tree, but with direct property reads: no get_property_list() (which makes the
## RenderingServer synchronise with the render thread once per MeshInstance3D). Mesh + materials stay shared, exactly as with duplicate().
func _fast_copy(src: Node3D) -> Node3D:
	var out: Node3D
	var sm := src as MeshInstance3D
	if sm != null:
		var mi := MeshInstance3D.new()
		mi.mesh = sm.mesh
		if sm.mesh != null:
			for i in sm.mesh.get_surface_count():
				var om: Material = sm.get_surface_override_material(i)
				if om != null:
					mi.set_surface_override_material(i, om)
		mi.material_override = sm.material_override
		mi.cast_shadow = sm.cast_shadow
		mi.layers = sm.layers
		mi.gi_mode = sm.gi_mode
		mi.lod_bias = sm.lod_bias
		mi.extra_cull_margin = sm.extra_cull_margin
		mi.visibility_range_begin = sm.visibility_range_begin
		mi.visibility_range_end = sm.visibility_range_end
		mi.visibility_range_begin_margin = sm.visibility_range_begin_margin
		mi.visibility_range_end_margin = sm.visibility_range_end_margin
		mi.visibility_range_fade_mode = sm.visibility_range_fade_mode
		out = mi
	else:
		out = Node3D.new()
	out.name = src.name
	out.transform = src.transform
	out.visible = src.visible
	for c in src.get_children():
		out.add_child(_fast_copy(c as Node3D))
	return out


func _build_buildings(scene: PackedScene) -> void:   # coroutine (sliced over frames)
	var tpl := scene.instantiate()
	var src: Array = _type_nodes(tpl)
	var types: Array = Layout.TYPES
	var data: Array = Layout.BUILDINGS
	var holder := Node3D.new()
	holder.name = "NewBuildings"
	add_child(holder)
	for i in range(0, data.size(), 5):
		if (i / 5) in STATION_REMOVE:
			continue
		var t: int = int(data[i])
		if t >= src.size():
			continue
		var td: Array = types[t]
		var x: float = data[i + 1]; var z: float = data[i + 2]; var k: float = data[i + 4]
		var yaw: float = deg_to_rad(data[i + 3])
		var s := src[t] as Node3D
		var b := Node3D.new()
		b.position = Vector3(x, GY, z)
		b.rotation.y = yaw
		b.scale = Vector3.ONE * k
		var n: Node3D = _fast_copy(s) if _fast_ok(t, s) else (s.duplicate() as Node3D)   # PERF: duplicate() of a model with MeshInstance3D children asks every one for its property list = a RenderingServer sync (render thread stall) per mesh: 1 FPS while the city is built
		n.transform = Transform3D(s.transform.basis, s.transform.origin - Vector3(td[1], td[3], td[2]))
		b.add_child(n)
		for mi in n.find_children("*", "MeshInstance3D", true, false):
			(mi as MeshInstance3D).material_overlay = _win_mat
		holder.add_child(b)
		if not _preview:
			var body := StaticBody3D.new()
			var cs := CollisionShape3D.new()
			if not _bld_shapes.has(t):
				_bld_shapes[t] = _mesh_shape(n)
			if _bld_shapes[t] != null:
				cs.shape = _bld_shapes[t]
				cs.scale = Vector3.ONE * k   # one shared shape per building type
				body.position = Vector3(x, GY, z)
			else:
				var bx := BoxShape3D.new()
				bx.size = Vector3(td[4] * k, td[6] * k, td[5] * k)
				cs.shape = bx
				body.position = Vector3(x, GY + td[6] * k * 0.5, z)
			body.add_child(cs)
			body.rotation.y = yaw
			holder.add_child(body)
		await _fslice()
	tpl.free()


## Solid shape from the model's own triangles, in the space of the model's parent (unscaled).
func _mesh_shape(root: Node3D) -> ConcavePolygonShape3D:
	var faces := PackedVector3Array()
	var list: Array = root.find_children("*", "MeshInstance3D", true, false)
	if root is MeshInstance3D:
		list.append(root)
	for mi in list:
		if (mi as MeshInstance3D).mesh == null:
			continue
		var xf := Transform3D.IDENTITY
		var p: Node = mi
		while p != null:
			xf = (p as Node3D).transform * xf if p is Node3D else xf
			if p == root:
				break
			p = p.get_parent()
		faces.append_array(xf * MeshBank.faces((mi as MeshInstance3D).mesh))   # baked: no GPU sync after the first run
	if faces.is_empty():
		return null
	var sh := ConcavePolygonShape3D.new()
	sh.backface_collision = true
	sh.set_faces(faces)
	return sh


## Radius of a pole at its foot, measured from the mesh.
func _foot_radius(mesh: Mesh, k: float) -> float:
	var low: float = mesh.get_aabb().position.y + 0.15
	var r: float = 0.0
	for v in mesh.get_faces():
		if v.y <= low:
			r = maxf(r, Vector2(v.x, v.z).length())
	return clampf(r * k, 0.1, 0.25) if r > 0.0 else 0.18


func _build_restaurants(scene: PackedScene) -> void:
	var r: Array = Layout.RESTAURANTS
	var shape: Shape3D = null if _preview else _restaurant_shape(scene)
	for i in range(0, r.size(), 3):
		var root := Node3D.new()
		root.name = "Restaurant%d" % (i / 3 + 2)
		root.position = Vector3(r[i], REST_Y, r[i + 1])
		root.rotation.y = deg_to_rad(r[i + 2])
		var model := scene.instantiate() as Node3D
		model.scale = Vector3.ONE * REST_SCALE
		root.add_child(model)
		if shape != null:
			var body := StaticBody3D.new()
			body.name = "Collision"
			body.set_meta("surface", "tile")
			var cs := CollisionShape3D.new()
			cs.shape = shape
			body.add_child(cs)
			root.add_child(body)
		add_child(root)
	# the first restaurant (a plain node of world/Map.tscn, a sibling of CityRoot) has an EMPTY "Collision" body: give it the same shape
	if shape != null:
		var main_col := get_node_or_null("../../Restaurant/Collision")
		if main_col != null and main_col.get_child_count() == 0:
			var mcs := CollisionShape3D.new()
			mcs.shape = shape
			main_col.add_child(mcs)


## ONE solid shape for the Hungry Jack's building, shared by every copy: the model's own triangles (walls, roof, pillars, sign pole), already scaled
## by REST_SCALE, so the collision is exactly what you see and a door / opening stays open. Triangles lower than REST_COL_MIN_Y (floor plates,
## parking lines, kerbs) are left out: the city slab is the floor, and the cars' tyre rays must not bump over painted lines.
func _restaurant_shape(scene: PackedScene) -> ConcavePolygonShape3D:
	if _rest_shape != null:
		return _rest_shape
	var inst := scene.instantiate() as Node3D
	if inst == null:
		return null
	inst.scale = Vector3.ONE * REST_SCALE
	var faces := PackedVector3Array()
	for n in inst.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var xf := Transform3D.IDENTITY   # the mesh's pose inside the model (the model's own scale included)
		var p: Node = mi
		while p != null:
			if p is Node3D:
				xf = (p as Node3D).transform * xf
			p = p.get_parent()
		var f: PackedVector3Array = mi.mesh.get_faces()
		for k in range(0, f.size() - 2, 3):
			var a: Vector3 = xf * f[k]
			var b: Vector3 = xf * f[k + 1]
			var c: Vector3 = xf * f[k + 2]
			if maxf(a.y, maxf(b.y, c.y)) < REST_COL_MIN_Y:
				continue
			faces.append(a)
			faces.append(b)
			faces.append(c)
	inst.free()
	if faces.is_empty():
		return null
	var sh := ConcavePolygonShape3D.new()
	sh.backface_collision = true   # solid from both sides (a fast player / car cannot slip in through a wall)
	sh.set_faces(faces)
	_rest_shape = sh
	return sh


# ---------------------------------------------------------------- collision for poles / trunks + palm trees
## One static body with a thin cylinder per pole (feet = ground positions). Skipped in the menu preview.
func _add_pole_bodies(feet: Array, radius: float, height: float, body_name: String) -> Array:
	var shapes: Array = []   # one CollisionShape3D per foot, same order (LampBreak switches a pole's shape off when it breaks)
	if _preview or feet.is_empty():
		return shapes
	var body := StaticBody3D.new()
	body.name = body_name
	var shape := CylinderShape3D.new()
	shape.radius = radius
	shape.height = height
	for f in feet:
		var cs := CollisionShape3D.new()
		cs.shape = shape
		cs.position = Vector3(f.x, f.y + height * 0.5, f.z)
		body.add_child(cs)
		shapes.append(cs)
	add_child(body)
	return shapes


func _build_palms(scene: PackedScene) -> void:
	var inst := scene.instantiate()
	var meshes: Array = []
	for n in ["palm_a", "palm_b"]:
		var mi := inst.find_child(n, true, false) as MeshInstance3D
		meshes.append(mi.mesh if mi != null else null)
	inst.free()
	var data: Array = PalmLayout.PALMS
	var buckets: Dictionary = {}   # Vector3i(type, chunk x, chunk z) -> transforms
	var plant_buckets: Dictionary = {}   # Vector2i(chunk x, chunk z) -> planter transforms
	var feet: Array = []
	var weak: bool = _NewCity.active and GS.is_weak_gpu()   # section 7: weak phones get every second palm
	for i in range(0, data.size(), 5):
		var t: int = int(data[i])
		if t >= meshes.size() or meshes[t] == null:
			continue
		if weak and (i / 5) % 2 == 1:
			continue
		var x: float = data[i + 1]
		var z: float = data[i + 2]
		var basis := Basis(Vector3.UP, deg_to_rad(float(data[i + 3]))) * Basis.from_scale(Vector3.ONE * float(data[i + 4]))
		var key := Vector3i(t, int(floor(x / PALM_CHUNK)), int(floor(z / PALM_CHUNK)))
		if not buckets.has(key):
			buckets[key] = []
		buckets[key].append(Transform3D(basis, Vector3(x, _gy(x, z) - 0.02, z)))
		var pk := Vector2i(key.y, key.z)
		if not plant_buckets.has(pk):
			plant_buckets[pk] = []
		plant_buckets[pk].append(Transform3D(Basis(), Vector3(x, _gy(x, z) + PLANTER_H * 0.5 - 0.01, z)))
		feet.append(Vector3(x, _gy(x, z), z))
	for key in buckets:
		var mmi := _make_mm(meshes[key.x] as Mesh, buckets[key])
		mmi.name = "Palms_%d_%d_%d" % [key.x, key.y, key.z]
		mmi.visibility_range_end = PALM_VIEW
	# small green bed under every palm (visual only: the trunk collision stays as it was)
	var bed_mesh := BoxMesh.new()
	bed_mesh.size = Vector3(PLANTER_SIZE, PLANTER_H, PLANTER_SIZE)
	var bed_mat := StandardMaterial3D.new()
	bed_mat.albedo_color = Color(0.17, 0.40, 0.13)
	bed_mat.roughness = 1.0
	for pk in plant_buckets:
		var bmi := _make_mm(bed_mesh, plant_buckets[pk])
		bmi.name = "PalmBeds_%d_%d" % [pk.x, pk.y]
		bmi.material_override = bed_mat
		bmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		bmi.visibility_range_end = PALM_VIEW
	_add_pole_bodies(feet, PALM_COL_RADIUS, PALM_COL_HEIGHT, "PalmCollision")


# ---------------------------------------------------------------- street lamps
func _make_mm(mesh: Mesh, xfs: Array, colors: bool = false) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = colors
	mm.mesh = mesh
	mm.instance_count = xfs.size()
	for i in xfs.size():
		mm.set_instance_transform(i, xfs[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	add_child(mmi)
	return mmi


func _build_lamps(scene: PackedScene) -> void:
	var inst := scene.instantiate()
	var meshes: Array = inst.find_children("*", "MeshInstance3D", true, false)
	if meshes.size() < 4:
		inst.free()
		return
	var ld: Array = Layout.LAMPS + Layout.EXTRA_LAMPS
	var xf: Array = [[], []]
	var pools: Array = []
	var lamp_feet: Array = []   # pole bases: they get a solid collision
	var infos: Array = []       # per lamp: data for LampBreak (breakable lamps)
	var mm_pole: Array = [null, null]
	var mm_head: Array = [null, null]
	var pole_mesh: Array = [null, null]
	var head_mesh: Array = [null, null]
	var pool_mmi: MultiMeshInstance3D = null
	for i in range(0, ld.size(), 4):
		var t: int = int(ld[i])
		var p := Vector3(ld[i + 1], _gy(ld[i + 1], ld[i + 2]), ld[i + 2])
		var yaw: float = deg_to_rad(ld[i + 3]) if t == 0 else deg_to_rad(ld[i + 3] - 90.0)
		var rot := Basis(Vector3.UP, yaw)
		var lxf := Transform3D(rot * Basis.from_scale(Vector3.ONE * LAMP_K), p)
		var info := {"t": t, "idx": xf[t].size(), "xf": lxf, "foot": p, "head0": _heads.size(), "pool0": pools.size(), "shape": null, "broken": false}
		xf[t].append(lxf)
		lamp_feet.append(p)
		var offs: Array = [Vector3(0, 5.3 * LAMP_K, 1.75 * LAMP_K)]
		if t == 1:
			offs = [Vector3(-1.6 * LAMP_K, 5.5 * LAMP_K, 0), Vector3(1.6 * LAMP_K, 5.5 * LAMP_K, 0)]
		for o in offs:
			var hp: Vector3 = p + rot * o
			_heads.append(hp)
			pools.append(Transform3D(Basis(), Vector3(hp.x, p.y + 0.06, hp.z)))
		info["head_n"] = _heads.size() - int(info["head0"])
		info["pool_n"] = pools.size() - int(info["pool0"])
		info["head_pos"] = _heads.slice(int(info["head0"]))
		info["pool_xf"] = pools.slice(int(info["pool0"]))
		infos.append(info)
	for t in 2:
		if xf[t].is_empty():
			continue
		var pole := meshes[t * 2] as MeshInstance3D
		var head := meshes[t * 2 + 1] as MeshInstance3D
		mm_pole[t] = _make_mm(pole.mesh, xf[t])
		mm_head[t] = _make_mm(head.mesh, xf[t])
		pole_mesh[t] = pole.mesh
		head_mesh[t] = head.mesh
		for si in head.mesh.get_surface_count():
			var mat := head.mesh.surface_get_material(si)
			if mat is StandardMaterial3D and not _lamp_mats.has(mat):
				var sm := mat as StandardMaterial3D
				sm.emission_enabled = true
				sm.emission = LAMP_COL
				sm.albedo_color = LAMP_COL
				_lamp_mats.append(mat)
	if not pools.is_empty():
		var pm := PlaneMesh.new()
		pm.size = Vector2(POOL_SIZE, POOL_SIZE)
		var pmi := _make_mm(pm, pools)
		pool_mmi = pmi
		pmi.visible = false   # the see-through light sheet over the asphalt: it glared and flickered
		pmi.material_override = _shader_mat(POOL_SHADER)
		pmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	inst.free()
	var lamp_shapes: Array = _add_pole_bodies(lamp_feet, _foot_radius(pole_mesh[0] if pole_mesh[0] != null else pole_mesh[1], LAMP_K), LAMP_COL_HEIGHT, "LampCollision")
	var fx: Node3D = null
	if not _preview:
		fx = Node3D.new()   # baked ground light + beams + glare of every lamp (same local space as _heads)
		fx.set_script(LampFx)
		fx.name = "LampFx"
		add_child(fx)
		fx.call("setup", _heads)
	if not _preview and lamp_shapes.size() == infos.size():
		for i in infos.size():
			(infos[i] as Dictionary)["shape"] = lamp_shapes[i]
		var lb := Node3D.new()
		lb.set_script(ResourceTrace.load_res("res://world/LampBreak.gd"))
		lb.name = "LampBreak"
		lb.set("fx", fx)
		add_child(lb)
		lb.call("setup", infos, mm_pole, mm_head, pole_mesh, head_mesh, pool_mmi, _heads)
	if not _preview:
		for i in (2 if (_NewCity.active and GS.is_weak_gpu()) else SPOTS):
			var s := SpotLight3D.new()
			s.spot_range = SPOT_RANGE
			s.spot_angle = SPOT_ANGLE
			s.spot_attenuation = 0.6
			s.light_color = LAMP_COL
			s.rotation_degrees = Vector3(-90, 0, 0)
			s.shadow_enabled = false
			s.visible = false
			add_child(s)
			_spots.append(s)
			_spot_head.append(-1)
			_spot_next.append(-2)
			_spot_k.append(0.0)


# ---------------------------------------------------------------- traffic lights
func _state(axis: int, t: float, off: float) -> int:
	var p: float = fposmod(t + off + (CYCLE * 0.5 if axis == 1 else 0.0), CYCLE)
	if p < GREEN_T:
		return 0
	if p < GREEN_T + YELLOW_T:
		return 1
	return 2


func _build_new_signals() -> void:
	if _NewCity.active:
		_build_model_signals()
		return
	var it: Array = Layout.NEW_INTERSECTIONS
	var poles: Array = []
	var heads: Array = []
	var lens: Array = []
	var corners: Array = [Vector2(1, 1), Vector2(1, -1), Vector2(-1, 1), Vector2(-1, -1)]
	var k: int = 0
	for i in range(0, it.size(), 2):
		if not _NewCity.active and not KEEP_NEW_SIGNALS.has(i >> 1):
			continue   # this crossing has no traffic light any more
		var c := Vector2(it[i], it[i + 1])
		for cn in corners:
			var p := Vector3(c.x + cn.x * 6.9, _gy(c.x + cn.x * 6.9, c.y + cn.y * 6.9), c.y + cn.y * 6.9)
			poles.append(Transform3D(Basis(), p + Vector3(0, 2.6, 0)))
			for ax in 2:
				var f := Vector3(cn.x, 0, 0) if ax == 0 else Vector3(0, 0, cn.y)
				var b := Basis(Vector3.UP, atan2(f.x, f.z))
				var hp: Vector3 = p + Vector3(0, 4.7, 0) + f * 0.35
				heads.append(Transform3D(b, hp))
				_new_heads.append([lens.size(), ax, float(k) * 3.7, -1])
				for l in 3:
					lens.append(Transform3D(b, hp + b * Vector3(0, 0.42 - 0.42 * l, 0.22)))
		k += 1
	if poles.is_empty():
		return
	var pole_feet: Array = []
	for pt in poles:
		pole_feet.append((pt as Transform3D).origin - Vector3(0, 2.6, 0))
	var sig_shapes: Array = _add_pole_bodies(pole_feet, 0.14, 5.2, "SignalCollision")
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.12, 0.13, 0.14)
	var cm := CylinderMesh.new()
	cm.top_radius = 0.12; cm.bottom_radius = 0.14; cm.height = 5.2; cm.radial_segments = 8
	_make_mm(cm, poles).material_override = dark
	var bm := BoxMesh.new()
	bm.size = Vector3(0.45, 1.3, 0.4)
	_make_mm(bm, heads).material_override = dark
	var sm := SphereMesh.new()
	sm.radius = 0.15; sm.height = 0.3; sm.radial_segments = 10; sm.rings = 5
	_new_lens = _make_mm(sm, lens, true)
	_new_lens.material_override = _shader_mat(LENS_SHADER)
	_new_lens.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var lb := get_node_or_null("LampBreak")
	if lb == null or sig_shapes.size() != poles.size():
		return
	var mms: Array = []
	for c in get_children().slice(-3):
		mms.append((c as MultiMeshInstance3D).multimesh)
	var items: Array = []
	for i in poles.size():
		var foot: Vector3 = pole_feet[i]
		var down := Transform3D(Basis(), -foot)
		var parts: Array = [[mms[0], i, poles[i], cm, dark]]
		for h in 2:
			parts.append([mms[1], i * 2 + h, heads[i * 2 + h], bm, dark])
			for n in 3:
				var li: int = i * 6 + h * 3 + n
				parts.append([mms[2], li, lens[li], sm, dark])
		var vis: Array = []
		for pt in parts:
			vis.append([pt[3], down * (pt[2] as Transform3D), pt[4]])
		items.append({"foot": foot, "shape": sig_shapes[i], "broken": false, "mm": parts, "vis": vis, "height": 5.4})
	lb.call("add_signals", items)


func _update_signals() -> void:
	var t: float = Time.get_ticks_msec() / 1000.0
	_update_model_signals(t)
	for h in _new_heads:
		var s: int = _state(h[1], t, h[2])
		if s == h[3]:
			continue
		h[3] = s
		var mm: MultiMesh = _new_lens.multimesh
		for l in 3:
			var on: bool = (l == 0 and s == 2) or (l == 1 and s == 1) or (l == 2 and s == 0)
			var c: Color = LENS_COL[l]
			mm.set_instance_color(int(h[0]) + l, Color(c.r, c.g, c.b, 1.0 if on else 0.0))
	for o in _old_sigs:
		var s2: int = _state(o[1], t, o[2])
		if s2 == o[3]:
			continue
		o[3] = s2
		for l in 3:
			var on2: bool = (l == 0 and s2 == 2) or (l == 1 and s2 == 1) or (l == 2 and s2 == 0)
			(o[0][l] as MeshInstance3D).material_override = _lens_mats[l][1 if on2 else 0]


# ---------------------------------------------------------------- new city: the player's signal models
const SIG_DIR := "res://assets/city2/traffic/"
const SIG_VIEW: float = 170.0
const SIG_POLE_X: float = 3.1     # the pole inside traffic_signal_mast_mid.glb (its arm reaches -X, lamps face +Z)
const SIG_HEADS := [Vector3(-3.25, 5.83, 0.35), Vector3(3.1, 3.18, 0.23)]   # the heads drawn on that model
const SIG_COLORS := ["green", "yellow", "red"]   # same order as _state()
var _model_sigs: Array = []       # [axis, offset, last state, [per colour: [[multimesh, index, transform]]], pole shape]


## [[mesh, transform inside the model]] of every mesh of a GLB. Flat quads (the lit lens) are made unshaded.
func _glb_parts(path: String) -> Array:
	var ps := load(path) as PackedScene
	if ps == null:
		push_warning("CityDressing: cannot load " + path)
		return []
	var inst := ps.instantiate() as Node3D
	var out: Array = []
	for n in inst.find_children("*", "MeshInstance3D", true, false):
		var xf: Transform3D = (n as Node3D).transform
		var p: Node = n.get_parent()
		while p != null and p != inst:
			xf = (p as Node3D).transform * xf
			p = p.get_parent()
		var mesh: Mesh = (n as MeshInstance3D).mesh
		if path.contains("signal_head_") and mesh.get_aabb().size[mesh.get_aabb().size.min_axis_index()] < 0.001:
			mesh = mesh.duplicate() as Mesh
			var m := mesh.surface_get_material(0) as BaseMaterial3D
			if m != null:
				var lit := m.duplicate() as BaseMaterial3D
				lit.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
				mesh.surface_set_material(0, lit)
		if path.contains("traffic_signal_mast"):
			mesh = _without_far_post(mesh)
		out.append([mesh, xf])
	inst.free()
	return out


## traffic_signal_mast_*.glb has a second, separate signal post at the far end of the arm (x < -3, below the arm). Placed with the main
## pole on the sidewalk, that post stood in the middle of the street. Its triangles are dropped here (the arm and its head stay).
func _without_far_post(mesh: Mesh) -> Mesh:
	var out := ArrayMesh.new()
	for si in mesh.get_surface_count():
		var arrays: Array = mesh.surface_get_arrays(si)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var idx: PackedInt32Array = PackedInt32Array()
		if arrays[Mesh.ARRAY_INDEX] != null:
			idx = arrays[Mesh.ARRAY_INDEX]
		else:
			for k in verts.size():
				idx.append(k)
		var keep := PackedInt32Array()
		for t in range(0, idx.size() - 2, 3):
			var far := true
			for k in 3:
				var v: Vector3 = verts[idx[t + k]]
				if v.x > -2.9 or v.y > 5.5:
					far = false
					break
			if not far:
				keep.append(idx[t])
				keep.append(idx[t + 1])
				keep.append(idx[t + 2])
		if keep.is_empty():
			continue
		arrays[Mesh.ARRAY_INDEX] = keep
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		out.surface_set_material(out.get_surface_count() - 1, mesh.surface_get_material(si))
	return out


func _build_model_signals() -> void:
	var mast: Array = _glb_parts(SIG_DIR + "traffic_signal_mast_mid.glb")
	var heads: Array = []
	for c in SIG_COLORS:
		heads.append(_glb_parts(SIG_DIR + "signal_head_%s.glb" % c))
	if mast.is_empty():
		return
	var it: Array = Layout.NEW_INTERSECTIONS
	var lb := get_node_or_null("LampBreak")
	var items: Array = []
	for i in range(0, it.size(), 2):
		var c := Vector3(it[i], 0.0, it[i + 1])
		var bases: Array = []
		var feet: Array = []
		var axes: Array = []
		for f in [Vector3(0, 0, 1), Vector3(0, 0, -1), Vector3(1, 0, 0), Vector3(-1, 0, 0)]:   # one mast per approach
			var b := Basis(Vector3.UP, atan2(f.x, f.z))
			var foot: Vector3 = c + f * 6.9 + b.x * 6.9
			foot.y = _gy(foot.x, foot.z)
			feet.append(foot)
			bases.append(Transform3D(b, foot - b.x * SIG_POLE_X))
			axes.append(0 if absf(f.x) > 0.5 else 1)
		var shapes: Array = _add_pole_bodies(feet, 0.16, 6.0, "SignalCollision%d" % (i / 2))
		var masts: Array = []
		for part in mast:
			var xfs: Array = []
			for b in bases:
				xfs.append((b as Transform3D) * (part[1] as Transform3D))
			var mmi := _make_mm(part[0], xfs)
			mmi.visibility_range_end = SIG_VIEW
			masts.append([mmi.multimesh, xfs, part[0]])
		var lamps: Array = []   # per colour: [multimesh, transforms (4 masts x 2 heads), mesh]
		for col in 3:
			var list: Array = []
			for part in heads[col]:
				var xfs: Array = []
				for b in bases:
					for hp in SIG_HEADS:
						xfs.append((b as Transform3D) * Transform3D(Basis.from_scale(Vector3.ONE * 1.02), hp) * (part[1] as Transform3D))
				var mmi := _make_mm(part[0], xfs)
				mmi.visibility_range_end = SIG_VIEW
				list.append([mmi.multimesh, xfs, part[0]])
			lamps.append(list)
		for k in 4:
			var per_colour: Array = []
			var mm_parts: Array = []
			var vis: Array = []
			var down := Transform3D(Basis(), -(feet[k] as Vector3))
			for e in masts:
				mm_parts.append([e[0], k, e[1][k], e[2], null])
				vis.append([e[2], down * (e[1][k] as Transform3D), null])
			for col in 3:
				var own: Array = []
				for e in lamps[col]:
					for h in 2:
						var idx: int = k * 2 + h
						own.append([e[0], idx, e[1][idx]])
						mm_parts.append([e[0], idx, e[1][idx], e[2], null])
				per_colour.append(own)
			var shape: CollisionShape3D = shapes[k] if k < shapes.size() else null
			_model_sigs.append([axes[k], float(i / 2) * 3.7, -1, per_colour, shape])
			if shape != null:
				items.append({"foot": feet[k], "shape": shape, "broken": false, "mm": mm_parts, "vis": vis, "height": 9.7})
	if lb != null and not items.is_empty():
		lb.call("add_signals", items)


func _update_model_signals(t: float) -> void:
	for sig in _model_sigs:
		var s: int = _state(sig[0], t, sig[1])
		if s == sig[2] or (sig[4] != null and (sig[4] as CollisionShape3D).disabled):   # disabled = knocked down
			continue
		sig[2] = s
		for col in 3:
			for e in sig[3][col]:
				var xf: Transform3D = e[2]
				(e[0] as MultiMesh).set_instance_transform(e[1], xf if col == s else Transform3D(Basis.from_scale(Vector3.ZERO), xf.origin))


# ---------------------------------------------------------------- the city model that was already there
func _scan_city() -> void:   # coroutine (sliced over frames)
	var city := get_parent().get_node_or_null("City")
	if city == null:
		return
	var seen: Dictionary = {}
	for node in city.find_children("*", "MeshInstance3D", true, false):
		await _fslice()
		var m := node as MeshInstance3D
		if m.mesh == null:
			continue
		for s in m.mesh.get_surface_count():
			var mat := m.mesh.surface_get_material(s) as StandardMaterial3D
			if mat == null or seen.has(mat):
				continue
			seen[mat] = true
			if mat.resource_name.contains("Roads"):
				mat.roughness = 1.0
				mat.metallic = 0.0
				mat.metallic_specular = 0.0
				mat.roughness_texture = null
			if GLOW_NAMES.has(mat.resource_name):
				var base: float = mat.emission_energy_multiplier
				if mat.resource_name.begins_with("WhiteGlow"):
					mat.emission_enabled = true
					mat.emission = LAMP_COL
					mat.albedo_color = LAMP_COL
					base = 2.0
				_glow.append([mat, base])
	_apply_city_asphalt(city)
	await _optimise_city(city)
	if not _preview:
		_setup_old_poles(city)
	var k: int = 0
	for grp in city.find_children("StopLights*", "Node3D", true, false):
		await _fslice()
		if not KEEP_OLD_SIGNALS.has(String(grp.name)):
			(grp as Node3D).visible = false   # hidden: no lights, no poles
			continue
		for sl in grp.get_children():
			if not String(sl.name).begins_with("StopLight") or not (sl is Node3D):
				continue
			var fwd: Vector3 = -(sl as Node3D).global_transform.basis.z
			var axis: int = 0 if absf(fwd.x) > absf(fwd.z) else 1
			var buckets: Dictionary = {}
			for lm in sl.find_children("polySurface739_*", "MeshInstance3D", true, false):
				var g: Node = lm.get_parent().get_parent()
				if not buckets.has(g):
					buckets[g] = []
				buckets[g].append(lm)
			for g in buckets:
				var arr: Array = buckets[g]
				if arr.size() < 3:
					continue
				arr.sort_custom(func(a, b): return a.global_position.y > b.global_position.y)
				_old_sigs.append([arr.slice(0, 3), axis, float(k) * 3.7, -1])
		k += 1
	await _merge_city_meshes(city)
	merge_progress = 1.0
	merge_finished = true   # حتى لو ما اندمج شي أو صار خطأ: BakeManager ما ينتظر للأبد
	if BakeStatus.state("merge") == "run" or BakeStatus.state("merge") == "wait":
		BakeStatus.put("merge", "fail", "انتهى بدون نتيجة (راجع اللوق)")
	_update_night()
	_update_signals()


## The old signals are part of the baked city collision: cut their triangles out of it and give each visible one
## its own thin, breakable cylinder (hidden groups simply lose their invisible collision).
func _setup_old_poles(city: Node) -> void:
	var col := get_node_or_null("../Collision/Shape") as CollisionShape3D
	if col == null or not (col.shape is ConcavePolygonShape3D):
		return
	var inv: Transform3D = global_transform.affine_inverse()
	var feet: Array = []
	var items: Array = []
	var cuts: Array = []   # footprint box of every old pole (pole + arm)
	var poles_found: Array = []   # [node, keep it]
	for grp in city.find_children("StopLights*", "Node3D", true, false):
		for sl in grp.get_children():
			if String(sl.name).begins_with("StopLight") and sl is Node3D:
				poles_found.append([sl, KEEP_OLD_SIGNALS.has(String(grp.name))])
	for lamp in city.find_children("StreetLamp*", "Node3D", true, false):
		poles_found.append([lamp, true])
	for found in poles_found:
			var sl: Node = found[0]
			var parts: Array = []
			var pts := PackedVector3Array()
			for mi in sl.find_children("*", "MeshInstance3D", true, false):
				var m := mi as MeshInstance3D
				if m.mesh == null:
					continue
				var xf: Transform3D = inv * m.global_transform
				parts.append([m.mesh, xf, null])
				pts.append_array(xf * m.mesh.get_faces())
			if pts.is_empty():
				continue
			var low: float = INF
			var high: float = -INF
			for v in pts:
				low = minf(low, v.y)
				high = maxf(high, v.y)
			var box := AABB()
			var first := true
			for v in pts:
				if v.y < low + 0.5:
					box = AABB(v, Vector3.ZERO) if first else box.expand(v)
					first = false
			if maxf(box.size.x, box.size.z) > 2.0:
				continue
			var foot := Vector3(box.get_center().x, low, box.get_center().z)
			feet.append(foot)
			var whole := AABB(pts[0], Vector3.ZERO)
			for v in pts:
				whole = whole.expand(v)
			cuts.append(whole.grow(0.25))
			if bool(found[1]):
				for pt in parts:
					pt[1] = Transform3D(Basis(), -foot) * (pt[1] as Transform3D)
				items.append({"foot": foot, "node": sl, "vis": parts, "height": high - low, "broken": false})
	if feet.is_empty():
		return
	var to_col: Transform3D = col.global_transform.affine_inverse() * global_transform
	var boxes: Array = []
	for i in cuts.size():
		boxes.append([to_col * (cuts[i] as AABB), (to_col * (feet[i] as Vector3)).y + 0.4])
	var src: PackedVector3Array = (col.shape as ConcavePolygonShape3D).get_faces()
	var out := PackedVector3Array()
	for i in range(0, src.size() - 2, 3):
		var cut := false
		for bx in boxes:
			var area: AABB = bx[0]
			if area.has_point(src[i]) and area.has_point(src[i + 1]) and area.has_point(src[i + 2]) and maxf(src[i].y, maxf(src[i + 1].y, src[i + 2].y)) > float(bx[1]):
				cut = true
				break
		if not cut:
			out.append_array(src.slice(i, i + 3))
	var sh := ConcavePolygonShape3D.new()
	sh.backface_collision = (col.shape as ConcavePolygonShape3D).backface_collision
	sh.set_faces(out)
	col.shape = sh
	var lb := get_node_or_null("LampBreak")
	if lb == null or items.is_empty():
		return
	var kept: Array = []
	for it in items:
		kept.append(it["foot"])
	var shapes: Array = _add_pole_bodies(kept, 0.16, 5.0, "OldSignalCollision")
	for i in mini(shapes.size(), items.size()):
		items[i]["shape"] = shapes[i]
	lb.call("add_signals", items)


# ---------------------------------------------------------------- day / night
func _update_night() -> void:
	if _dn == null or not is_instance_valid(_dn):
		_dn = get_tree().get_first_node_in_group("day_night")
	var sy: float = 1.0
	if _dn != null and _dn.has_method("sun_direction"):
		sy = (_dn.sun_direction() as Vector3).y
	_night = 1.0 - smoothstep(-0.18, 0.02, sy)
	TrafficCarLights.cycle_night = _night
	RenderingServer.global_shader_parameter_set(&"city_night", _night)
	for e in _glow:
		(e[0] as StandardMaterial3D).emission_energy_multiplier = float(e[1]) * _night * GLOW_BOOST
	for m in _lamp_mats:
		(m as StandardMaterial3D).emission_energy_multiplier = 3.0 * _night


func _update_spots() -> void:
	if _spots.is_empty():
		return
	var cam := get_viewport().get_camera_3d()
	var want: Array = []
	if cam != null and _night >= 0.05 and not _heads.is_empty():
		var cp: Vector3 = to_local(cam.global_position)
		var taken: Dictionary = {}
		for n in _spots.size():   # the SPOTS nearest lamp heads (plain passes, no sort / no callable: this runs every 0.4 s)
			var best: int = -1
			var bd: float = SPOT_NEAR * SPOT_NEAR
			for j in _heads.size():
				if taken.has(j):
					continue
				var hp: Vector3 = _heads[j]
				if hp.y < -9000.0:
					continue   # broken lamp
				var d: float = hp.distance_squared_to(cp)
				if d < bd:
					bd = d
					best = j
			if best < 0:
				break
			taken[best] = true
			want.append(best)
	var free: Array = []
	for i in _spots.size():
		var h: int = int(_spot_head[i])
		if h >= 0 and want.has(h):
			want.erase(h)   # already shown: keep it
			_spot_next[i] = -2
		else:
			free.append(i)
	for i in free:
		_spot_next[i] = int(want.pop_front()) if not want.is_empty() else -1


func _fade_spots(delta: float) -> void:
	for i in _spots.size():
		var s := _spots[i] as SpotLight3D
		var nx: int = int(_spot_next[i])
		var k: float = float(_spot_k[i])
		if nx != -2 and nx != int(_spot_head[i]):
			k = maxf(k - delta * 5.0, 0.0)   # fade out, then move
			if k <= 0.01:
				_spot_head[i] = nx
				_spot_next[i] = -2
				if nx >= 0:
					s.position = (_heads[nx] as Vector3) - Vector3(0, 0.3, 0)
		elif int(_spot_head[i]) >= 0:
			k = minf(k + delta * 5.0, 1.0)
		else:
			k = 0.0
		_spot_k[i] = k
		s.visible = k > 0.01
		if s.visible:
			s.light_energy = SPOT_ENERGY * _night * k


func _process(delta: float) -> void:
	if not is_built:
		return   # still being built (see _ready)
	_t_night -= delta
	if _t_night <= 0.0:
		_t_night = 0.5
		_update_night()
	_t_sig -= delta
	if _t_sig <= 0.0:
		_t_sig = 0.2
		_update_signals()
	_t_spot -= delta
	if _t_spot <= 0.0:
		_t_spot = 0.4
		_update_spots()
	_fade_spots(delta)


# ---------------------------------------------------------------- performance (same look, fewer pixels / draw calls)
## Back-face culling for solid city materials (the glb files were exported double-sided, so the far side of every wall was
## drawn too) + box occluders on the biggest buildings: everything hidden behind a building is not drawn.
const BACKFACE_CULL := true
const OCCLUDERS := true
const MAX_OCCLUDERS := 140
const OCCLUDER_INSET := 0.82   # the occluder is a bit smaller than the building: nothing visible can ever be hidden by mistake


func _optimise_city(city: Node) -> void:   # coroutine (sliced over frames)
	var seen: Dictionary = {}
	var cands: Array = []
	for root in [city, self]:
		if root == null:
			continue
		for node in root.find_children("*", "MeshInstance3D", true, false):
			await _fslice()
			var mi := node as MeshInstance3D
			if mi == null or mi.mesh == null:
				continue
			if BACKFACE_CULL:
				for s in mi.mesh.get_surface_count():
					var mat := mi.mesh.surface_get_material(s) as StandardMaterial3D
					if mat == null or seen.has(mat):
						continue
					seen[mat] = true
					if mat.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED and mat.cull_mode == BaseMaterial3D.CULL_DISABLED:
						mat.cull_mode = BaseMaterial3D.CULL_BACK
			if OCCLUDERS and mi.is_inside_tree():
				var a: AABB = mi.get_aabb()
				var sc: Vector3 = mi.global_transform.basis.get_scale()
				var size: Vector3 = Vector3(a.size.x * absf(sc.x), a.size.y * absf(sc.y), a.size.z * absf(sc.z))
				if size.y >= 10.0 and size.x >= 7.0 and size.z >= 7.0 and size.x < 120.0 and size.z < 120.0 and size.y < 250.0:
					cands.append([size.x * size.y * size.z, mi, a, size])
	if not OCCLUDERS:
		return
	cands.sort_custom(func(x, y): return x[0] > y[0])
	for i in mini(cands.size(), MAX_OCCLUDERS):
		var mi: MeshInstance3D = cands[i][1]
		var a: AABB = cands[i][2]
		var oc := OccluderInstance3D.new()
		var box := BoxOccluder3D.new()
		box.size = cands[i][3] * OCCLUDER_INSET
		oc.occluder = box
		add_child(oc)
		oc.global_transform = mi.global_transform * Transform3D(Basis(), a.get_center())
		# keep the box un-scaled (size already includes the scale)
		oc.global_transform = Transform3D(mi.global_transform.basis.orthonormalized(), oc.global_transform.origin)


# ---------------------------------------------------------------- draw calls: merge the static city meshes
## The city glb holds ~1350 separate meshes (31k triangles in all): the GPU spends its time on 1350 draw calls and state changes,
## not on triangles. Static opaque meshes are merged per (60 m cell, material) into a few chunk meshes: the same triangles, the same
## materials, the same look, far fewer draw calls. Cells keep the camera / shadow culling working. Not merged (kept as they are):
## traffic-light groups (animated), hidden meshes, transparent / overridden materials, shadow-less or ranged meshes, huge meshes.
const MERGE_CITY := true
const MERGE_CELL := 60.0
const MERGE_MAX_SIZE := 80.0
const MERGE_MIN_COUNT := 1        # every eligible surface is merged (a half-merged mesh would be drawn twice)


## Surface arrays read ONCE per unique mesh surface and kept across map reloads (static): every surface_get_arrays call syncs with the
## render thread. The entry keeps a reference to the mesh so its instance id can never be reused by another mesh.
static var _arr_cache: Dictionary = {}   # "mesh id:surface" -> entry (see _cache_surface)
const ARR_CACHE_MAX := 800


static func _cache_surface(mesh: Mesh, si: int) -> Dictionary:
	var a: Array = mesh.surface_get_arrays(si)
	var e: Dictionary = {"mesh": mesh, "ok": false}
	if a.size() <= Mesh.ARRAY_INDEX or a[Mesh.ARRAY_VERTEX] == null:
		return e
	var pv: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
	var n: int = pv.size()
	if n == 0:
		return e
	e["ok"] = true
	e["n"] = n
	e["v"] = pv
	if a[Mesh.ARRAY_NORMAL] != null and (a[Mesh.ARRAY_NORMAL] as PackedVector3Array).size() > 0:
		var pn: PackedVector3Array = (a[Mesh.ARRAY_NORMAL] as PackedVector3Array).duplicate()
		var old: int = pn.size()
		pn.resize(n)
		for i in range(old, n):
			pn[i] = Vector3.UP
		e["nr"] = pn
	if a[Mesh.ARRAY_TANGENT] != null and (a[Mesh.ARRAY_TANGENT] as PackedFloat32Array).size() > 0:
		var pt: PackedFloat32Array = a[Mesh.ARRAY_TANGENT]
		var tv := PackedVector3Array()
		var tw := PackedFloat32Array()
		tv.resize(n)
		tw.resize(n)
		for i in n:
			if i * 4 + 3 < pt.size():
				tv[i] = Vector3(pt[i * 4], pt[i * 4 + 1], pt[i * 4 + 2])
				tw[i] = pt[i * 4 + 3]
			else:
				tv[i] = Vector3.RIGHT
				tw[i] = 1.0
		e["tv"] = tv
		e["tw"] = tw
	if a[Mesh.ARRAY_COLOR] != null and (a[Mesh.ARRAY_COLOR] as PackedColorArray).size() > 0:
		var pc: PackedColorArray = (a[Mesh.ARRAY_COLOR] as PackedColorArray).duplicate()
		var oc: int = pc.size()
		pc.resize(n)
		for i in range(oc, n):
			pc[i] = Color.WHITE
		e["c"] = pc
	if a[Mesh.ARRAY_TEX_UV] != null and (a[Mesh.ARRAY_TEX_UV] as PackedVector2Array).size() > 0:
		var pu: PackedVector2Array = (a[Mesh.ARRAY_TEX_UV] as PackedVector2Array).duplicate()
		pu.resize(n)
		e["u"] = pu
	if a[Mesh.ARRAY_TEX_UV2] != null and (a[Mesh.ARRAY_TEX_UV2] as PackedVector2Array).size() > 0:
		var pu2: PackedVector2Array = (a[Mesh.ARRAY_TEX_UV2] as PackedVector2Array).duplicate()
		pu2.resize(n)
		e["u2"] = pu2
	var pi: PackedInt32Array = a[Mesh.ARRAY_INDEX] if a[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
	if pi.is_empty():
		pi = PackedInt32Array()
		pi.resize(n)
		for i in n:
			pi[i] = i
	var m3: int = pi.size() - pi.size() % 3
	if m3 != pi.size():
		pi.resize(m3)
	e["i"] = pi
	return e


## a Basis that only rotates / scales uniformly keeps unit vectors unit after a rotation: returns the pure rotation, else an empty Basis
## flag through `ok[0]`; used to transform whole arrays in one call instead of one vector per loop step.
static func _rot_of(b: Basis) -> Array:
	var lx: float = b.x.length()
	if lx < 1e-6:
		return [false, Basis.IDENTITY]
	var tol: float = 1e-4 * lx
	if absf(b.y.length() - lx) > tol or absf(b.z.length() - lx) > tol:
		return [false, Basis.IDENTITY]
	var t2: float = 1e-4 * lx * lx
	if absf(b.x.dot(b.y)) > t2 or absf(b.x.dot(b.z)) > t2 or absf(b.y.dot(b.z)) > t2:
		return [false, Basis.IDENTITY]
	return [true, Basis(b.x / lx, b.y / lx, b.z / lx)]


const BakeStatus = preload("res://boot/BakeStatus.gd")
const BAKED_MERGE_PATH := "user://baked/city/city_merge.scn"   # section 5: baked on the device at the first run (see _save_baked_merge); absent/mismatch = live merge, then saved


## Same inputs => same signature. Anything that changes which surfaces are merged, where, or from which mesh invalidates the baked file.
func _merge_signature(city: Node, buckets: Dictionary) -> String:
	var parts := PackedStringArray()
	for key in buckets:
		parts.append("K" + String(key))
		var per_mat: Dictionary = buckets[key]
		for m in per_mat:
			parts.append("M" + (m as Material).resource_path + "|" + str((m as Material).get_class()))
			for it in per_mat[m]:
				var mi: MeshInstance3D = it[0]
				var xf: Transform3D = it[2]
				parts.append("%s:%d:%s:%s:%s" % [str(city.get_path_to(mi)), int(it[1]), mi.mesh.resource_path, str(xf.origin.snappedf(0.001)), str(xf.basis.x.snappedf(0.001)) + str(xf.basis.y.snappedf(0.001)) + str(xf.basis.z.snappedf(0.001))])
	return "\n".join(parts).sha256_text()


## Loads the pre-merged chunks (no surface_get_arrays => no render-thread sync, no per-frame wait). Returns false when there is no
## matching baked file; the caller then merges live exactly as before.
func _try_load_baked_merge(city: Node, buckets: Dictionary, sig: String, t0: int, before: int) -> bool:
	if not FileAccess.file_exists(BAKED_MERGE_PATH):
		return false
	var ps := ResourceLoader.load(BAKED_MERGE_PATH, "", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	if ps == null:
		return false
	var inst: Node = ps.instantiate()
	if str(inst.get_meta("sig", "")) != sig:
		push_warning("[CityMerge] baked file does not match this city (signature) -> live merge")
		inst.free()
		return false
	var mat_by_src: Dictionary = {}   # "relpath:surface" -> Material
	var mi_by_rel: Dictionary = {}
	for key in buckets:
		var per_mat: Dictionary = buckets[key]
		for m in per_mat:
			for it in per_mat[m]:
				var rel: String = str(city.get_path_to(it[0] as Node))
				mat_by_src["%s:%d" % [rel, int(it[1])]] = m
				mi_by_rel[rel] = it[0]
	var merged_nodes: Dictionary = {}
	var chunks: int = 0
	for ch in inst.get_children():
		await _fslice()
		var mi_c := ch as MeshInstance3D
		if mi_c == null or mi_c.mesh == null:
			continue
		var srcs: Array = mi_c.get_meta("mat_src", [])
		var bad: bool = srcs.size() != mi_c.mesh.get_surface_count()
		for si in srcs.size():
			if not mat_by_src.has(String(srcs[si])):
				bad = true
		if bad:
			push_warning("[CityMerge] baked chunk inconsistent -> live merge")
			inst.free()
			for c2 in get_children():
				if String(c2.name).begins_with("CityChunk_"):
					c2.queue_free()
			return false
		for si in srcs.size():
			mi_c.mesh.surface_set_material(si, mat_by_src[String(srcs[si])] as Material)
		for u in mi_c.get_meta("used", []):
			var rel2: String = String(u).rsplit(":", true, 1)[0]
			merged_nodes[rel2] = int(merged_nodes.get(rel2, 0)) + 1
		inst.remove_child(mi_c)
		mi_c.owner = null
		add_child(mi_c)
		chunks += 1
	inst.free()
	var removed: int = 0
	var partial: int = 0
	for rel3 in merged_nodes:
		await _fslice()
		var mi2: MeshInstance3D = mi_by_rel.get(rel3)
		if mi2 == null or not is_instance_valid(mi2):
			continue
		if int(merged_nodes[rel3]) >= mi2.mesh.get_surface_count():
			_drop_merged(mi2, city)
			removed += 1
		else:
			partial += 1
	print("[CityMerge] BAKED: %d visible meshes -> %d chunks (%d meshes merged, %d partial kept), %d ms, 0 surface_get_arrays" % [
		before, chunks, removed, partial, int((Time.get_ticks_usec() - t0) / 1000)])
	return true


## Runs at the first start on the device (and again only when the city signature changed): writes the live merge result to user://
## so later starts load it ready. Written to a temp file then renamed, so an interrupted save never leaves a broken file.
func _save_baked_merge(sig: String, baked: Array) -> bool:
	var root := Node3D.new()
	root.name = "CityMergeBake"
	root.set_meta("sig", sig)
	for b in baked:
		var am := ArrayMesh.new()
		for arrays in b["surfaces"]:
			am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var mi := MeshInstance3D.new()
		mi.name = b["name"]
		mi.mesh = am
		mi.set_meta("mat_src", b["mat_src"])
		mi.set_meta("used", b["used"])
		root.add_child(mi)
		mi.owner = root
	var ps := PackedScene.new()
	ps.pack(root)
	DirAccess.make_dir_recursive_absolute(BAKED_MERGE_PATH.get_base_dir())
	var tmp: String = BAKED_MERGE_PATH.get_base_dir() + "/tmp_city_merge.scn"
	var err: int = ResourceSaver.save(ps, tmp)
	if err == OK:
		if FileAccess.file_exists(BAKED_MERGE_PATH):
			DirAccess.remove_absolute(BAKED_MERGE_PATH)
		err = DirAccess.rename_absolute(tmp, BAKED_MERGE_PATH)
	print("[CityMerge] bake saved err=", err, " chunks=", baked.size(), " sig=", sig.substr(0, 12))
	root.free()
	return err == OK


## Frees a fully merged mesh, then the plain holder Node3D parents it leaves empty (no script, no group).
func _drop_merged(mi: MeshInstance3D, city: Node) -> void:
	mi.visible = false
	if mi.get_child_count() > 0:   # something hangs under it (a collision body...): only free the mesh node
		mi.queue_free()
		return
	var p: Node = mi.get_parent()
	p.remove_child(mi)
	mi.queue_free()
	while p != city and p.get_class() == "Node3D" and p.get_child_count() == 0 and p.get_script() == null and p.get_groups().is_empty():
		var up: Node = p.get_parent()
		up.remove_child(p)
		p.queue_free()
		p = up


func _merge_city_meshes(city: Node) -> void:   # coroutine (sliced over frames)
	if not MERGE_CITY or _preview or city == null:
		BakeStatus.put("merge", "skip", "مطفي / معاينة")
		return
	var t0: int = Time.get_ticks_usec()
	var to_local: Transform3D = global_transform.affine_inverse()
	var buckets: Dictionary = {}   # "cx,cz" -> { material -> [ [mi, surface, xf] ] }
	var before: int = 0
	for node in city.find_children("*", "MeshInstance3D", true, false):
		await _fslice()
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null or not mi.is_visible_in_tree():
			continue
		before += 1
		if mi.material_override != null or mi.material_overlay != null or mi.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_ON:
			continue
		if mi.visibility_range_end > 0.0 or mi.visibility_range_begin > 0.0 or mi.layers != 1 or mi.custom_aabb.size != Vector3.ZERO:
			continue
		if mi.skin != null or (mi.skeleton != NodePath("") and mi.skeleton != NodePath("..")):
			continue
		var in_signals: bool = false
		var anc: Node = mi.get_parent()
		while anc != null and anc != city:
			if String(anc.name).begins_with("StopLights") or String(anc.name).begins_with("StreetLamp"):
				in_signals = true
				break
			anc = anc.get_parent()
		if in_signals:
			continue
		var xf: Transform3D = to_local * mi.global_transform
		var box: AABB = xf * mi.get_aabb()
		if maxf(box.size.x, maxf(box.size.y, box.size.z)) > MERGE_MAX_SIZE:
			continue
		var ok: bool = true
		var mats: Array = []
		for si in mi.mesh.get_surface_count():
			var mat: Material = mi.get_active_material(si)
			if mat == null or MeshSafe.prim(mi.mesh, si) != Mesh.PRIMITIVE_TRIANGLES:
				ok = false
				break
			if mat is BaseMaterial3D:
				var bm := mat as BaseMaterial3D
				if bm.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED or bm.next_pass != null or bm.billboard_mode != BaseMaterial3D.BILLBOARD_DISABLED:
					ok = false
					break
			elif mat is ShaderMaterial:
				if (mat as ShaderMaterial).next_pass != null:
					ok = false
					break
			else:
				ok = false
				break
			mats.append(mat)
		if not ok:
			continue
		var c: Vector3 = box.get_center()
		var key: String = "%d,%d" % [int(floor(c.x / MERGE_CELL)), int(floor(c.z / MERGE_CELL))]
		if not buckets.has(key):
			buckets[key] = {}
		var per_mat: Dictionary = buckets[key]
		for si in mats.size():
			var m: Material = mats[si]
			if not per_mat.has(m):
				per_mat[m] = []
			(per_mat[m] as Array).append([mi, si, xf])
	var sig: String = _merge_signature(city, buckets)
	var bake_mode: bool = true   # القسم 5: لو ما فيه ملف مخبوز مطابق ينخبز وينحفظ على الجهاز (أول تشغيل)
	BakeStatus.put("merge", "run")
	if await _try_load_baked_merge(city, buckets, sig, t0, before):
		BakeStatus.put("merge", "done", "من المحفوظ")
		return
	var baked: Array = []
	var merged_nodes: Dictionary = {}   # mesh instances that were fully merged (all surfaces) -> removed at the end
	var chunks: int = 0
	var tris_in: int = 0
	var tris_out: int = 0
	if _arr_cache.size() > ARR_CACHE_MAX:
		_arr_cache.clear()
	var bucket_i: int = 0
	for key in buckets:
		merge_progress = float(bucket_i) / float(maxi(1, buckets.size()))
		bucket_i += 1
		var pct: int = int(merge_progress * 20.0) * 5   # تحديث الملاحظة كل 5% فقط (put يكتب ملف)
		if pct != _merge_note_pct:
			_merge_note_pct = pct
			BakeStatus.put("merge", "run", "دمج حي %d%%" % pct)
		var per_mat: Dictionary = buckets[key]
		var arr_mesh := ArrayMesh.new()
		var used: Array = []
		var bk_surfaces: Array = []
		var bk_mat_src: Array = []
		var bk_used: Array = []
		for m in per_mat:
			var items: Array = per_mat[m]
			if items.size() < MERGE_MIN_COUNT:
				continue
			var verts := PackedVector3Array()
			var norms := PackedVector3Array()
			var tans := PackedFloat32Array()
			var cols := PackedColorArray()
			var uvs := PackedVector2Array()
			var uv2s := PackedVector2Array()
			var idx := PackedInt32Array()
			var has_n: bool = false
			var has_t: bool = false
			var has_c: bool = false
			var has_u: bool = false
			var has_u2: bool = false
			var srcs: Array = []
			for it in items:
				await _fslice()
				# one read per unique mesh surface: every surface_get_arrays call syncs with the render thread (log: 720x mesh_get_surface at 12 FPS),
				# and the city repeats the same few meshes hundreds of times
				var src_mesh: Mesh = (it[0] as MeshInstance3D).mesh
				var ck: String = "%d:%d" % [src_mesh.get_instance_id(), int(it[1])]
				if not _arr_cache.has(ck):
					_arr_cache[ck] = _cache_surface(src_mesh, int(it[1]))
					# every uncached read waits for the render thread: never more than ONE per frame, so the loading screen keeps animating
					# and the wait is not stacked with the next read (log: STALL fps=1-3 while this loop ran)
					if is_inside_tree():
						await get_tree().process_frame
					_fs_t0 = Time.get_ticks_usec()
				var e: Dictionary = _arr_cache[ck]
				if not bool(e["ok"]):
					continue
				srcs.append([e, it[2]])
				has_n = has_n or e.has("nr")
				has_t = has_t or e.has("tv")
				has_c = has_c or e.has("c")
				has_u = has_u or e.has("u")
				has_u2 = has_u2 or e.has("u2")
			if srcs.size() < MERGE_MIN_COUNT:
				continue
			for sr in srcs:
				await _fslice()
				var e2: Dictionary = sr[0]
				var xf2: Transform3D = sr[1]
				var n: int = int(e2["n"])
				var base: int = verts.size()
				var flip: bool = xf2.basis.determinant() < 0.0
				verts.append_array(xf2 * (e2["v"] as PackedVector3Array))   # one call for the whole array
				if has_n:
					if e2.has("nr"):
						var pn: PackedVector3Array = e2["nr"]
						var nb: Basis = xf2.basis.inverse().transposed()
						var rn: Array = _rot_of(nb)
						if bool(rn[0]):
							norms.append_array(Transform3D(rn[1] as Basis, Vector3.ZERO) * pn)   # rotation only: stays unit length
						else:
							var o_n: int = norms.size()
							norms.resize(o_n + n)
							for i in n:
								norms[o_n + i] = (nb * pn[i]).normalized()
					else:
						var o_u: int = norms.size()
						norms.resize(o_u + n)
						for i in n:
							norms[o_u + i] = Vector3.UP
				if has_t:
					var o_t: int = tans.size()
					tans.resize(o_t + n * 4)
					if e2.has("tv"):
						var tw: PackedFloat32Array = e2["tw"]
						var rt: Array = _rot_of(xf2.basis)
						var td: PackedVector3Array
						if bool(rt[0]):
							td = Transform3D(rt[1] as Basis, Vector3.ZERO) * (e2["tv"] as PackedVector3Array)
						else:
							td = PackedVector3Array()
							td.resize(n)
							var tsrc: PackedVector3Array = e2["tv"]
							for i in n:
								td[i] = (xf2.basis * tsrc[i]).normalized()
						var j: int = o_t
						for i in n:
							var tv: Vector3 = td[i]
							tans[j] = tv.x
							tans[j + 1] = tv.y
							tans[j + 2] = tv.z
							tans[j + 3] = -tw[i] if flip else tw[i]
							j += 4
					else:
						var j2: int = o_t
						for i in n:
							tans[j2] = 1.0
							tans[j2 + 1] = 0.0
							tans[j2 + 2] = 0.0
							tans[j2 + 3] = 1.0
							j2 += 4
				if has_c:
					if e2.has("c"):
						cols.append_array(e2["c"] as PackedColorArray)
					else:
						var o_c: int = cols.size()
						cols.resize(o_c + n)
						for i in n:
							cols[o_c + i] = Color.WHITE
				if has_u:
					if e2.has("u"):
						uvs.append_array(e2["u"] as PackedVector2Array)
					else:
						uvs.resize(uvs.size() + n)   # resize zero-fills = Vector2.ZERO
				if has_u2:
					if e2.has("u2"):
						uv2s.append_array(e2["u2"] as PackedVector2Array)
					else:
						uv2s.resize(uv2s.size() + n)
				var pi: PackedInt32Array = e2["i"]
				var ilen: int = pi.size()
				var o_i: int = idx.size()
				idx.resize(o_i + ilen)
				if flip:
					var k2: int = 0
					while k2 < ilen:
						idx[o_i + k2] = base + pi[k2]
						idx[o_i + k2 + 1] = base + pi[k2 + 2]
						idx[o_i + k2 + 2] = base + pi[k2 + 1]
						k2 += 3
				else:
					for k in ilen:
						idx[o_i + k] = base + pi[k]
				tris_in += ilen / 3
			var arrays: Array = []
			arrays.resize(Mesh.ARRAY_MAX)
			arrays[Mesh.ARRAY_VERTEX] = verts
			if has_n:
				arrays[Mesh.ARRAY_NORMAL] = norms
			if has_t:
				arrays[Mesh.ARRAY_TANGENT] = tans
			if has_c:
				arrays[Mesh.ARRAY_COLOR] = cols
			if has_u:
				arrays[Mesh.ARRAY_TEX_UV] = uvs
			if has_u2:
				arrays[Mesh.ARRAY_TEX_UV2] = uv2s
			arrays[Mesh.ARRAY_INDEX] = idx
			arr_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			arr_mesh.surface_set_material(arr_mesh.get_surface_count() - 1, m as Material)
			tris_out += idx.size() / 3
			if bake_mode:
				bk_surfaces.append(arrays)
				bk_mat_src.append("%s:%d" % [str(city.get_path_to(items[0][0] as Node)), int(items[0][1])])
				for sr_item in items:
					bk_used.append("%s:%d" % [str(city.get_path_to(sr_item[0] as Node)), int(sr_item[1])])
			for sr_item in items:
				used.append(sr_item)
		if arr_mesh.get_surface_count() == 0:
			continue
		var chunk := MeshInstance3D.new()
		chunk.name = "CityChunk_" + String(key).replace(",", "_").replace("-", "m")
		chunk.mesh = arr_mesh
		add_child(chunk)
		chunks += 1
		if bake_mode:
			baked.append({"name": chunk.name, "surfaces": bk_surfaces, "mat_src": bk_mat_src, "used": bk_used})
		for u in used:
			var src_mi: MeshInstance3D = u[0]
			if not merged_nodes.has(src_mi):
				merged_nodes[src_mi] = 0
			merged_nodes[src_mi] = int(merged_nodes[src_mi]) + 1
	# a mesh instance is removed only when ALL of its surfaces went into a chunk; otherwise it stays (and so does its geometry)
	var removed: int = 0
	var partial: int = 0
	for src_mi in merged_nodes:
		await _fslice()
		var mi2: MeshInstance3D = src_mi
		if not is_instance_valid(mi2):
			continue
		if int(merged_nodes[src_mi]) >= mi2.mesh.get_surface_count():
			_drop_merged(mi2, city)
			removed += 1
		else:
			partial += 1
	if baked.is_empty():
		BakeStatus.put("merge", "skip", "ما فيه شي يندمج")
	elif _save_baked_merge(sig, baked):
		BakeStatus.put("merge", "done", "انخبز وانحفظ")
	else:
		BakeStatus.put("merge", "fail", "انخبز لكن ما انحفظ")
	print("[CityMerge] %d visible meshes -> %d chunks (%d meshes merged, %d partial kept, %d tris merged -> %d), %d ms" % [
		before, chunks, removed, partial, tris_in, tris_out, int((Time.get_ticks_usec() - t0) / 1000)])
