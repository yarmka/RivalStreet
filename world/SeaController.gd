extends Node
## Drives the sea: the wave mesh, the weather -> sea link, the shared wave clock, the live reflection, the effects (spray, foam trail, sounds, underwater look).
##
## MapBuilder creates one of these when the baked "Sea" node exists (not in the small menu preview). It
##   * swaps the flat 4400 m plane for a POLAR GRID that follows the camera: dense around you, coarse far away (2 - 11 thousand vertices
##     depending on the graphics preset), so the sea can have real waves (vertex shader) at a cost a phone can carry;
##   * feeds sea_water.gdshader and SeaWaves with the weather: wind (-> size, speed, direction of the waves), grey sky (-> grey water),
##     rain / gusts (-> more foam). Changes fade in over about half a minute, they never jump;
##   * registers WaterQuery.wave_func, so the swimmer (player/SwimController.gd) feels exactly the waves that are drawn;
##   * offers splash() / trail() for the swimmer, plays the surf loop near the shore, and tints the screen under water.
##
## NOT TESTED IN THE ENGINE (written by reading the code): all the numbers (volumes, particle sizes) may need a look in the game.

const SeaWaves = preload("res://world/SeaWaves.gd")
const WaterQuery = preload("res://world/WaterQuery.gd")
const GS = preload("res://ui/GameSettings.gd")
const FoamField = preload("res://world/FoamField.gd")
const WaterEffects = preload("res://world/WaterEffects.gd")   # section 2: bodies in the water -> the sea shader
const SeaReflection = preload("res://world/SeaReflection.gd")

static var instance: Node = null

const FAR: float = 2300.0            # radius of the wave mesh (m); the shader melts the sea into the horizon before this
const SURF_RATE: int = 16000
const SURF_SECONDS: float = 12.0
const SURF_HEAR_DIST: float = 70.0     # metres from the shore where the surf sound fades to silence (was 240)

var _sea: MeshInstance3D
var _mat: ShaderMaterial
var _quality: int = -1
var _q_timer: float = 0.0
var _w_timer: float = 0.0
var _first: bool = true
var _wc: Node
var _wet: float = 0.1
var _gray: float = 0.0
var _normal_tex: NoiseTexture2D
var _foam_tex: NoiseTexture2D
var _tex_size: int = 0
var _foam: Node
var _mirror: Node
var _detail: float = 1.0       # adaptive detail of the fine ripples / foam (1 = full), lowered by itself when the FPS drops
var _fps_ema: float = 0.0

var _under: float = 0.0
var _overlay: ColorRect
var _overlay_mat: ShaderMaterial
var _lp: AudioEffectLowPassFilter
var _lp_idx: int = -1
var _lp_on: bool = false

var _surf: AudioStreamPlayer
var _surf_data: PackedByteArray = PackedByteArray()
var _surf_ready: bool = false
var _surf_started: bool = false
var _surf_task: int = -1
var _surf_vol: float = 0.0

var _spray: Array[CPUParticles3D] = []
var _spray_i: int = 0
var _trail: CPUParticles3D
var _trail_life: float = 1.6
var _splash_players: Array[AudioStreamPlayer3D] = []
var _splash_i: int = 0


func setup(sea: MeshInstance3D, mat: ShaderMaterial) -> void:
	_sea = sea
	_mat = mat
	WaterQuery.register_sea(sea)     # slab footprint + sea level, while the baked plane (and its material) is still there
	WaterQuery.wave_func = func(x: float, z: float) -> float:
		return SeaWaves.surface_height(x, z)
	sea.material_override = mat
	instance = self
	add_to_group("sea_controller")
	SeaWaves.update_wind()
	_load_ocean()
	_foam = FoamField.new()
	_foam.name = "FoamField"
	add_child(_foam)
	sea.layers = SeaReflection.WATER_LAYER     # the mirror camera must not draw the sea into itself
	_mirror = SeaReflection.new()
	_mirror.name = "SeaReflection"
	_mirror.setup(mat)
	add_child(_mirror)
	_apply_quality(true)
	_build_overlay()
	_build_fx()
	_setup_filter()
	_surf_task = WorkerThreadPool.add_task(_gen_surf)
	var wfx: Node = WaterEffects.ensure(self)   # section 2
	wfx.bind_material(mat)
	set_process(true)


func _exit_tree() -> void:
	if _surf_task >= 0:   # the sound thread must finish before this node is freed (a native crash otherwise)
		WorkerThreadPool.wait_for_task_completion(_surf_task)
		_surf_task = -1
	if instance == self:
		instance = null
	if _lp_idx >= 0 and _lp != null:
		var n: int = AudioServer.get_bus_effect_count(0)
		for i in range(n):
			if AudioServer.get_bus_effect(0, i) == _lp:
				AudioServer.remove_bus_effect(0, i)
				break
	if WaterQuery.wave_func.is_valid():
		WaterQuery.wave_func = Callable()


# ------------------------------------------------------------------ mesh / quality
## 0 low, 1 medium, 2 high (graphics preset: 0 = low, 1 and custom = medium, 2 / 3 = high / ultra).
static func _quality_from_preset() -> int:
	var p: int = int(GS.get_value("preset"))
	if p <= 1:
		return 0   # very low / low
	if p == 3 or p == 4:
		return 2   # high / ultra
	return 1


func _apply_quality(force: bool) -> void:
	var q: int = _quality_from_preset()
	if q == _quality and not force:
		return
	_quality = q
	var mesh: ArrayMesh = _build_mesh(q)
	mesh.surface_set_material(0, _mat)
	_sea.mesh = mesh
	_mat.set_shader_parameter("quality", q)
	_mirror.set_quality(q)
	_mat.set_shader_parameter("use_displacement", true)
	_build_textures(256 if q == 0 else 512)


## The baked ocean (tools/bake_ocean.py) as texture arrays; the same bytes SeaWaves.gd reads for the physics.
static var _arrays: Array = []


static func _array(path: String, size: int, layers: int, fmt: int, bpp: int) -> Texture2DArray:
	var raw := FileAccess.get_file_as_bytes(path)
	var imgs: Array[Image] = []
	var n := size * size * bpp
	if raw.size() != n * layers:
		push_error("SeaController: missing " + path)
		raw.resize(n * layers)
		raw.fill(128)
	for i in layers:
		var img := Image.create_from_data(size, size, false, fmt, raw.slice(i * n, (i + 1) * n))
		img.generate_mipmaps()
		imgs.append(img)
	var t := Texture2DArray.new()
	t.create_from_images(imgs)
	return t


func _load_ocean() -> void:
	if _arrays.is_empty():
		_arrays = [_array(SeaWaves.DISP_PATH, 128, 64, Image.FORMAT_RGBA8, 4),
			_array("res://assets/sea/ocean_slope.bin", 128, 64, Image.FORMAT_RG8, 2)]
	_mat.set_shader_parameter("ocean_disp", _arrays[0])
	_mat.set_shader_parameter("ocean_slope", _arrays[1])


## Seamless noise textures for the ripples (as a normal map) and the foam: made once by the engine (FastNoiseLite), no asset files.
func _build_textures(size: int) -> void:
	if size == _tex_size:
		return
	_tex_size = size
	var n := FastNoiseLite.new()
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	n.fractal_octaves = 4
	n.frequency = 0.018
	n.seed = 1207
	_normal_tex = NoiseTexture2D.new()
	_normal_tex.width = size
	_normal_tex.height = size
	_normal_tex.seamless = true
	_normal_tex.as_normal_map = true
	_normal_tex.bump_strength = 5.0
	_normal_tex.noise = n
	var f := FastNoiseLite.new()
	f.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	f.fractal_type = FastNoiseLite.FRACTAL_FBM
	f.fractal_octaves = 3
	f.frequency = 0.03
	f.seed = 4409
	_foam_tex = NoiseTexture2D.new()
	_foam_tex.width = size
	_foam_tex.height = size
	_foam_tex.seamless = true
	_foam_tex.noise = f
	_mat.set_shader_parameter("normal_tex", _normal_tex)
	_mat.set_shader_parameter("foam_tex", _foam_tex)


## Keeps the FPS: if the game runs below ~80 % of its target the fine detail (ripples, foam) fades out closer to the camera, and it comes back
## slowly when the FPS recovers. The sea mesh is not rebuilt, so there is no hitch.
func _update_adaptive(dt: float) -> void:
	var fps: float = Engine.get_frames_per_second()
	_fps_ema = fps if _fps_ema <= 0.0 else lerpf(_fps_ema, fps, 1.0 - exp(-dt * 0.7))
	var target: float = float(Engine.max_fps) if Engine.max_fps > 0 else 60.0
	var want: float = _detail
	if _fps_ema < target * 0.8:
		want = 0.4
	elif _fps_ema > target * 0.93:
		want = 1.0
	_detail = move_toward(_detail, want, dt * 0.15)
	_mat.set_shader_parameter("detail_scale", _detail)


## Polar grid: rings whose radius grows by a fixed factor, so the cells are small near the camera and large far away.
func _build_mesh(q: int) -> ArrayMesh:
	var segs: int = int([48, 112, 144][q])
	var r0: float = float([3.0, 2.0, 1.6][q])
	var growth: float = float([1.16, 1.08, 1.065][q])   # finer near the boat: its waves are real geometry
	var rings: int = int(ceil(log(FAR / r0) / log(growth)))
	var verts := PackedVector3Array()
	var idx := PackedInt32Array()
	verts.append(Vector3.ZERO)
	for j in range(rings + 1):
		var r: float = r0 * pow(growth, float(j))
		for s in range(segs):
			var a: float = TAU * float(s) / float(segs)
			verts.append(Vector3(cos(a) * r, 0.0, sin(a) * r))
	for s in range(segs):
		idx.append(0)
		idx.append(1 + s)
		idx.append(1 + (s + 1) % segs)
	for j in range(rings):
		var a0: int = 1 + j * segs
		var b0: int = 1 + (j + 1) * segs
		for s in range(segs):
			var s1: int = (s + 1) % segs
			idx.append(a0 + s)
			idx.append(b0 + s)
			idx.append(a0 + s1)
			idx.append(a0 + s1)
			idx.append(b0 + s)
			idx.append(b0 + s1)
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.custom_aabb = AABB(Vector3(-FAR, -40.0, -FAR), Vector3(FAR * 2.0, 80.0, FAR * 2.0))   # the shader moves the vertices: never cull by the flat box
	return mesh


# ------------------------------------------------------------------ per frame
func _process(delta: float) -> void:
	if _sea == null or not is_instance_valid(_sea) or _mat == null:
		set_process(false)
		return
	var cam: Camera3D = get_viewport().get_camera_3d()
	if cam != null:
		var c: Vector3 = cam.global_position
		_sea.global_position = Vector3(c.x, _sea.global_position.y, c.z)
	_mat.set_shader_parameter("wave_time", SeaWaves.time())
	_mat.set_shader_parameter("dyn_center", _foam.center)

	_q_timer -= delta
	if _q_timer <= 0.0:
		_q_timer = 1.0
		_apply_quality(false)
	_w_timer -= delta
	if _w_timer <= 0.0:
		_w_timer = 0.1
		_update_weather(0.1)
		_push_params()
		_update_adaptive(0.1)
	_update_underwater(delta, cam)
	_update_audio(delta, cam)


func _num(node: Node, prop: String, fallback: float) -> float:
	if node == null:
		return fallback
	var v: Variant = node.get(prop)
	if v == null:
		return fallback
	return float(v)


## Weather -> sea. wind (0..1) sets the size of the waves, a grey sky greys the water, rain / gusts add foam.
func _update_weather(dt: float) -> void:
	if _wc == null or not is_instance_valid(_wc):
		_wc = get_tree().get_first_node_in_group("weather_controller")
	var wind: float = _num(_wc, "_wind_base", 0.15)
	var rain: float = _num(_wc, "_rain", 0.0)
	_gray = move_toward(_gray, clampf(_num(_wc, "_gray", 0.0), 0.0, 1.0), dt * 0.05)
	var target: float = clampf(0.42 + wind * 0.9 + rain * 0.08, 0.0, 1.0)   # never a mirror: the sea always has a swell
	if _first:
		_first = false
		SeaWaves.swell = target
	else:
		SeaWaves.swell = move_toward(SeaWaves.swell, target, dt * 0.04)    # 25 s from calm to storm
	SeaWaves.update_wind()
	# the high-water mark on the beach: follows the biggest recent wave, then drains away slowly
	var c: Vector3 = WaterQuery.slab_centre() if WaterQuery.has_rect else Vector3.ZERO
	var m: float = SeaWaves.amplitude() * SeaWaves.envelope(c.x, c.z, SeaWaves.time()) * 0.85
	_wet = maxf(m, _wet - 0.05 * dt)
	var life: float = lerpf(1.6, 1.0, SeaWaves.swell)
	if _trail != null and absf(life - _trail_life) > 0.15:
		_trail_life = life
		_trail.lifetime = life


func _push_params() -> void:
	var sw: float = SeaWaves.swell
	_mat.set_shader_parameter("wave_amp", SeaWaves.amplitude())
	_mat.set_shader_parameter("dyn_foam", _foam.texture())
	_mat.set_shader_parameter("dyn_size", FoamField.SIZE)
	_mat.set_shader_parameter("group_depth", SeaWaves.group_depth())
	_mat.set_shader_parameter("wind_dir", SeaWaves.wind_dir)
	_mat.set_shader_parameter("chop", 0.25 + 0.75 * sw)
	_mat.set_shader_parameter("weather_gray", _gray)
	_mat.set_shader_parameter("foam_boost", pow(sw, 1.5))
	_mat.set_shader_parameter("wet_mark", maxf(_wet, 0.06))


# ------------------------------------------------------------------ underwater look + muffled sound
func _build_overlay() -> void:
	var layer := CanvasLayer.new()
	layer.layer = -1                       # above the 3D picture, below the HUD
	add_child(layer)
	_overlay = ColorRect.new()
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.visible = false
	layer.add_child(_overlay)
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var sh := Shader.new()
	sh.code = """shader_type canvas_item;
uniform vec4 tint : source_color = vec4(0.05, 0.3, 0.36, 1.0);
uniform float amount = 0.0;
void fragment() {
	float v = smoothstep(0.15, 0.85, length(UV - vec2(0.5)) * 1.5);
	float a = amount * (0.50 + 0.22 * v + 0.12 * UV.y);
	COLOR = vec4(tint.rgb * (1.0 - 0.35 * v), a);
}
"""
	_overlay_mat = ShaderMaterial.new()
	_overlay_mat.shader = sh
	_overlay.material = _overlay_mat


func _setup_filter() -> void:
	_lp = AudioEffectLowPassFilter.new()
	_lp.cutoff_hz = 900.0
	AudioServer.add_bus_effect(0, _lp)
	_lp_idx = AudioServer.get_bus_effect_count(0) - 1
	AudioServer.set_bus_effect_enabled(0, _lp_idx, false)


func _update_underwater(delta: float, cam: Camera3D) -> void:
	var target: float = 0.0
	if cam != null and WaterQuery.has_rect:
		var p: Vector3 = cam.global_position
		if WaterQuery.slab_distance(p) > 1.0:
			target = smoothstep(0.06, 0.30, WaterQuery.surface_y(p) - p.y)
	_under = lerpf(_under, target, 1.0 - exp(-14.0 * delta))
	var on: bool = _under > 0.01 and get_tree().get_node_count_in_group("underwater_lens") == 0   # the camera lens node (world/UnderwaterLens.gd) draws the look now
	if _overlay.visible != on:
		_overlay.visible = on
	if on:
		var bright: float = 1.0
		var dn: Node = get_tree().get_first_node_in_group("day_night")
		var sd: Variant = dn.call("sun_direction") if (dn != null and dn.has_method("sun_direction")) else null
		if sd is Vector3:
			bright = clampf((sd as Vector3).y * 1.6 + 0.35, 0.18, 1.0)
		var c: Color = Color(0.05, 0.30, 0.36).lerp(Color(0.10, 0.17, 0.19), _gray * 0.8) * bright
		_overlay_mat.set_shader_parameter("tint", Color(c.r, c.g, c.b, 1.0))
		_overlay_mat.set_shader_parameter("amount", _under)
	var lp_on: bool = _under > 0.5
	if lp_on != _lp_on and _lp_idx >= 0:
		_lp_on = lp_on
		AudioServer.set_bus_effect_enabled(0, _lp_idx, lp_on)


# ------------------------------------------------------------------ sounds
static func _bus_name() -> StringName:
	return &"SFX" if AudioServer.get_bus_index(&"SFX") >= 0 else &"Master"


## 12 s of surf, built once in a worker thread (low-passed noise whose loudness swells and fades like sets of waves); the end is
## cross-faded into the start so the loop has no click.
func _gen_surf() -> void:
	var n: int = int(SURF_RATE * SURF_SECONDS)
	var fade: int = 4000
	var rng := RandomNumberGenerator.new()
	rng.seed = 7731
	var raw := PackedFloat32Array()
	raw.resize(n + fade)
	var lp1: float = 0.0
	var lp2: float = 0.0
	for i in range(n + fade):
		var w: float = rng.randf() * 2.0 - 1.0
		lp1 += (w - lp1) * 0.10
		lp2 += (w - lp2) * 0.45
		var tt: float = float(i) / float(SURF_RATE)
		var swell_env: float = 0.5 + 0.5 * sin(TAU * tt / SURF_SECONDS + 0.4)
		var set_env: float = 0.5 + 0.5 * sin(TAU * 3.0 * tt / SURF_SECONDS + 1.3)
		var env: float = 0.25 + 0.75 * pow(clampf(0.6 * swell_env + 0.4 * set_env, 0.0, 1.0), 1.7)
		raw[i] = (lp1 * 1.7 + (lp2 - lp1) * 0.55) * env
	var bytes := PackedByteArray()
	bytes.resize(n * 2)
	var peak: float = 0.0001
	for i in range(n):
		var v: float = raw[i]
		if i < fade:
			var k: float = float(i) / float(fade)
			v = lerpf(raw[n + i], raw[i], k)
		raw[i] = v
		peak = maxf(peak, absf(v))
	for i in range(n):
		bytes.encode_s16(i * 2, int(clampf(raw[i] / peak, -1.0, 1.0) * 26000.0))
	_surf_data = bytes
	_surf_ready = true


func _start_surf() -> void:
	var st := AudioStreamWAV.new()
	st.format = AudioStreamWAV.FORMAT_16_BITS
	st.mix_rate = SURF_RATE
	st.stereo = false
	st.loop_mode = AudioStreamWAV.LOOP_FORWARD
	st.loop_begin = 0
	st.loop_end = _surf_data.size() / 2
	st.data = _surf_data
	_surf.stream = st
	_surf.volume_db = -80.0
	_surf.play()
	_surf_started = true


func _shore_distance(pos: Vector3) -> float:
	if not WaterQuery.has_rect:
		return 9999.0
	var sd: float = WaterQuery.slab_distance(pos)
	if sd > 0.0:
		return maxf(sd - 20.0, 0.0)
	var lo: Vector2 = WaterQuery.rect_min
	var hi: Vector2 = WaterQuery.rect_max
	return minf(minf(pos.x - lo.x, hi.x - pos.x), minf(pos.z - lo.y, hi.y - pos.z)) + 8.0


func _update_audio(delta: float, cam: Camera3D) -> void:
	if _surf_ready and not _surf_started and _surf != null:
		_start_surf()
	if not _surf_started or cam == null:
		return
	# The surf is heard on the beach only: it fades out within SURF_HEAR_DIST metres of the shore (it used to reach 240 m, mid-city).
	var near: float = 1.0 - clampf(_shore_distance(cam.global_position) / SURF_HEAR_DIST, 0.0, 1.0)
	var vol: float = near * near * near * (0.30 + 0.70 * SeaWaves.swell)
	if _under > 0.5:
		vol = maxf(vol, 0.25) * 0.8
	_surf_vol = lerpf(_surf_vol, vol, 1.0 - exp(-2.0 * delta))
	_surf.volume_db = -80.0 if _surf_vol < 0.003 else linear_to_db(_surf_vol) - 7.0


# ------------------------------------------------------------------ effects (called by SwimController)
static func _make_splash_sound() -> AudioStreamWAV:
	var rate: int = 16000
	var n: int = 9600
	var rng := RandomNumberGenerator.new()
	rng.seed = 4141
	var data := PackedByteArray()
	data.resize(n * 2)
	var lp: float = 0.0
	for i in range(n):
		var t: float = float(i) / float(rate)
		var a: float = 0.5 - 0.4 * clampf(t / 0.35, 0.0, 1.0)
		lp += ((rng.randf() * 2.0 - 1.0) - lp) * a
		var env: float = (1.0 - exp(-t * 22.0)) * exp(-t * 5.0)
		data.encode_s16(i * 2, int(clampf(lp * env * 1.6, -1.0, 1.0) * 24000.0))
	var st := AudioStreamWAV.new()
	st.format = AudioStreamWAV.FORMAT_16_BITS
	st.mix_rate = rate
	st.stereo = false
	st.data = data
	return st


static func _puff_material(billboard: bool) -> StandardMaterial3D:
	var g := Gradient.new()
	g.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0)])
	g.offsets = PackedFloat32Array([0.0, 1.0])
	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	tex.width = 64
	tex.height = 64
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.vertex_color_use_as_albedo = true
	m.albedo_texture = tex
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	if billboard:
		m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		m.billboard_keep_scale = true
	return m


func _build_fx() -> void:
	_surf = AudioStreamPlayer.new()
	_surf.bus = _bus_name()
	add_child(_surf)

	var splash_stream: AudioStreamWAV = _make_splash_sound()
	for i in range(3):
		var sp := AudioStreamPlayer3D.new()
		sp.stream = splash_stream
		sp.bus = _bus_name()
		sp.unit_size = 8.0
		sp.max_distance = 70.0
		add_child(sp)
		_splash_players.append(sp)

	var spray_mat: StandardMaterial3D = _puff_material(true)
	var spray_ramp := Gradient.new()
	spray_ramp.offsets = PackedFloat32Array([0.0, 0.2, 1.0])
	spray_ramp.colors = PackedColorArray([Color(0.85, 0.95, 1, 0.0), Color(0.85, 0.95, 1, 0.55), Color(0.85, 0.95, 1, 0.0)])
	for i in range(3):
		var p := CPUParticles3D.new()
		p.one_shot = true
		p.emitting = false
		p.amount = 14
		p.lifetime = 0.6
		p.explosiveness = 0.95
		p.local_coords = false
		p.direction = Vector3.UP
		p.spread = 40.0
		p.gravity = Vector3(0.0, -12.0, 0.0)
		p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
		p.emission_sphere_radius = 0.2
		p.initial_velocity_min = 1.0
		p.initial_velocity_max = 2.5
		p.scale_amount_min = 0.25
		p.scale_amount_max = 0.55
		p.color_ramp = spray_ramp
		var q := QuadMesh.new()
		q.size = Vector2(0.14, 0.14)
		p.mesh = q
		p.material_override = spray_mat
		p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(p)
		_spray.append(p)

	_trail = CPUParticles3D.new()
	_trail.emitting = false
	_trail.amount = 24
	_trail.lifetime = _trail_life
	_trail.local_coords = false
	_trail.spread = 180.0
	_trail.gravity = Vector3.ZERO
	_trail.initial_velocity_min = 0.03
	_trail.initial_velocity_max = 0.15
	_trail.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	_trail.emission_sphere_radius = 0.3
	_trail.scale_amount_min = 0.6
	_trail.scale_amount_max = 1.0
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, 0.5))
	curve.add_point(Vector2(1.0, 1.2))
	_trail.scale_amount_curve = curve
	var trail_ramp := Gradient.new()
	trail_ramp.offsets = PackedFloat32Array([0.0, 0.12, 1.0])
	trail_ramp.colors = PackedColorArray([Color(1, 1, 1, 0.0), Color(1, 1, 1, 0.22), Color(1, 1, 1, 0.0)])
	_trail.color_ramp = trail_ramp
	var flat := QuadMesh.new()
	flat.size = Vector2(0.35, 0.35)
	flat.orientation = PlaneMesh.FACE_Y
	_trail.mesh = flat
	_trail.material_override = _puff_material(false)
	_trail.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_trail)


## Spray + splash sound at `pos` (on the water). strength 0.2 = a stroke, 1 = jumping in, 1.4 = a big fall.
func splash(pos: Vector3, strength: float = 1.0, sound: bool = true) -> void:
	strength = clampf(strength, 0.1, 1.5)
	if not _spray.is_empty():
		var p: CPUParticles3D = _spray[_spray_i]
		_spray_i = (_spray_i + 1) % _spray.size()
		p.global_position = pos
		p.initial_velocity_min = 0.8 + 1.4 * strength
		p.initial_velocity_max = 1.6 + 2.6 * strength
		p.restart()
		p.emitting = true
	if sound and not _splash_players.is_empty():
		var sp: AudioStreamPlayer3D = _splash_players[_splash_i]
		_splash_i = (_splash_i + 1) % _splash_players.size()
		sp.global_position = pos
		sp.volume_db = linear_to_db(clampf(strength, 0.05, 1.5)) - 9.0
		sp.pitch_scale = randf_range(0.85, 1.2)
		sp.play()


## Foam trail behind a swimmer: call every frame while swimming; speed <= 0.35 stops it.
func trail(pos: Vector3, speed: float) -> void:
	if _trail == null:
		return
	_trail.emitting = speed > 0.35
	if speed > 0.0:
		_trail.global_position = pos
