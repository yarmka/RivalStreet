extends Node
class_name DayNightCycle
const TreeFind = preload("res://world/TreeFind.gd")
## 24-hour day / night cycle with a real sun and moon.
##  - 1 game minute = `seconds_per_game_minute` real seconds (default 2), so a full day lasts 48 real minutes.
##  - Starts at 06:00 (sunrise). Fog is off by default (the fog option in the settings screen controls it).
##  - Drives: the "Sun" DirectionalLight3D (direction, colour, energy), a dim blue moon light, the sky (gradient, sun,
##    moon, stars, clouds - world/sky_day_night.gdshader), fog colour / density and ambient light, and the lens flare
##    (ui/SunFlare.gd).
##  - Sky and sun colours follow the sun's height through realistic stops (night, blue hour, sunrise, golden hour,
##    morning, noon). The clock is shown in the 12-hour system (ص / م): see clock_text().
## The phone's weather app changes the time through set_time() / add_minutes() / set_speed() / set_running().

signal hour_changed(hours: float)

const SKY_SHADER: Shader = preload("res://world/sky_day_night.gdshader")
const GS = preload("res://ui/GameSettings.gd")
const FireFx = preload("res://weapons/FireFx.gd")
const FLARE = preload("res://ui/SunFlare.gd")
const NewCityScript = preload("res://world/city2/NewCity.gd")
const CityMeshScript = preload("res://world/city2/CityMesh.gd")
const CityLayout = preload("res://world/CityLayout.gd")   # building positions / sizes: the baked skyline reflection is made from them
const SKYLINE_N: int = 256            # azimuth columns of the skyline picture (one column = 1.4 degrees)
const SKYLINE_GY: float = 0.16        # ground level of the city (CityDressing.GY)
const SKYLINE_STATION_REMOVE: Array[int] = [74, 75, 76]   # same towers CityDressing skips
const HORIZON_HAZE = preload("res://world/HorizonHaze.gd")
const CityGlobals = preload("res://world/city2/CityGlobals.gd")
const CLOUD_FIELD = preload("res://world/CloudField.gd")   # volumetric cloud decks + cloud shadows (world/cloud_deck.gdshader)

## [sun height (sin of elevation), sky top colour, sky horizon colour] (sRGB). Real twilight sequence: night, astronomical /
## nautical / civil twilight, sunrise, golden hour, day. The warm sunrise / sunset colours are NOT painted over the whole
## horizon here: the shader puts them only on the sun's side (GLOW_STOPS).
const SKY_STOPS: Array = [
	[-0.30, Color(0.004, 0.008, 0.022), Color(0.012, 0.020, 0.045)],
	[-0.14, Color(0.015, 0.030, 0.085), Color(0.065, 0.085, 0.165)],
	[-0.06, Color(0.050, 0.105, 0.265), Color(0.290, 0.250, 0.340)],
	[0.00, Color(0.085, 0.170, 0.400), Color(0.600, 0.440, 0.450)],
	[0.10, Color(0.130, 0.260, 0.500), Color(0.560, 0.640, 0.760)],
	[0.30, Color(0.170, 0.330, 0.580), Color(0.650, 0.740, 0.850)],
	[0.80, Color(0.170, 0.330, 0.580), Color(0.690, 0.770, 0.870)],
]
## [sun height, colour of the sunrise / sunset band near the horizon on the sun's side]
const GLOW_STOPS: Array = [
	[-0.16, Color(0.20, 0.17, 0.40)],
	[-0.09, Color(0.45, 0.22, 0.42)],
	[-0.03, Color(0.86, 0.30, 0.22)],
	[0.02, Color(1.00, 0.42, 0.16)],
	[0.09, Color(1.00, 0.62, 0.32)],
	[0.22, Color(1.00, 0.80, 0.58)],
]
## [sun height, sun light colour]
const SUN_STOPS: Array = [
	[-0.05, Color(1.00, 0.38, 0.18)],
	[0.00, Color(1.00, 0.48, 0.24)],
	[0.08, Color(1.00, 0.64, 0.38)],
	[0.20, Color(1.00, 0.80, 0.62)],
	[0.40, Color(1.00, 0.92, 0.82)],
	[0.85, Color(1.00, 0.97, 0.93)],
]

@export_range(0.0, 24.0) var start_hour: float = 9.5
## Real seconds per game minute.
@export_range(0.05, 60.0) var seconds_per_game_minute: float = 2.0
@export var running: bool = true
## How far the sun's path leans away from straight overhead (degrees). Noon elevation = 90 - tilt.
@export_range(0.0, 60.0) var sun_tilt_degrees: float = 28.0
@export_range(0.0, 1.0) var cloud_cover: float = 0.40
## Moon: age in days since the new moon (0 = new, ~7.4 first quarter, ~14.8 full, ~22 last quarter). It advances with the game
## days, so the phases change from night to night. `moon_cycle_days` = game days for a full cycle (real moon: 29.53; lower = faster).
@export_range(0.0, 60.0) var start_moon_age: float = 11.0
@export_range(2.0, 60.0) var moon_cycle_days: float = 29.53

var hours: float = 9.5
var moon_age: float = 11.0

var _sun: DirectionalLight3D
var _moon: DirectionalLight3D
var _env: Environment
var _sky_mat: ShaderMaterial
var _sky_timer: float = 0.0
var _lights_timer: float = 0.0
const LIGHTS_STEP: float = 0.04
var _cloud_time: float = 0.0
var _last_minute: int = -1
var _sun_col: Color = Color(1.0, 0.95, 0.85)
# weather look pushed by world/WeatherController.gd (set_weather_look): 0..1 overcast, lightning flash, extra fog
var _overcast: float = 0.0
var _flash: float = 0.0
var _weather_fog: float = 0.0
var _dark_k: float = 0.0   # 0..1 how black the clouds are (WeatherController)
var _weather_clouds: float = 0.0   # cloud cover asked for by the weather
var _storm: float = 0.0   # 0..1 storm clouds gathering (WeatherController): drives the 3D storm cloud layer
var _sky_fast_t: float = 0.0   # >0 while the weather is fading: the sky refreshes at 0.6 s instead of 1.5 s
var _mist: float = 0.0   # 0..1 real fog (WeatherController): the sky itself turns into haze, the sun fades, the light goes flat
var _globals_ready: bool = false
var _skyline_img: Image
var _skyline_tex: ImageTexture
var _skyline_from: Vector2 = Vector2(1.0e9, 1.0e9)   # where the skyline picture was last built from (x, z)
var _skyline_timer: float = 0.0
var _skyline_puddles: bool = false   # WeatherController: the puddles also read the skyline picture (even when sky_fx is 0)
var _city_root: Node3D
var _haze: Node3D
var _clouds: CloudField   # the 3D cloud field (null until the sky is built)
var _fx: int = -1   # graphics setting "sky_fx" (0 low .. 2 high); weak GPUs are held at 1
const FPS_HOUR: float = 12.0   # the FPS team map keeps this time of day (full daylight)
var _fps_locked: bool = false
var _fps_prev_running: bool = true


func _ready() -> void:
	add_to_group("day_night")
	hours = start_hour
	moon_age = fposmod(start_moon_age, moon_cycle_days)
	var root: Node = get_parent()
	_sun = root.get_node_or_null("Sun") as DirectionalLight3D
	if _sun == null:
		var lights: Array[Node] = get_tree().root.find_children("*", "DirectionalLight3D", true, false)
		_sun = lights[0] as DirectionalLight3D if not lights.is_empty() else null
	var we := root.get_node_or_null("WorldEnvironment") as WorldEnvironment
	if we == null:
		var envs: Array[Node] = get_tree().root.find_children("*", "WorldEnvironment", true, false)
		we = envs[0] as WorldEnvironment if not envs.is_empty() else null
	if we != null:
		_env = we.environment
	if _sun != null:
		_sun.light_angular_distance = 0.53
	_moon = DirectionalLight3D.new()
	_moon.name = "Moon"
	_moon.light_color = Color(0.62, 0.72, 1.0)
	_moon.shadow_enabled = false
	add_child(_moon)
	_ensure_shader_globals()
	_build_sky()
	if _sky_mat != null:
		_clouds = CLOUD_FIELD.new()
		_clouds.name = "CloudField"
		add_child(_clouds)
	_haze = HORIZON_HAZE.new()
	add_child(_haze)
	_update_sky()
	_update_lights()
	add_child(FLARE.new())


## The sun / moon direction and the cloud time change every frame, so they are global shader uniforms (declared in
## project.godot [shader_globals]; added here only when missing from the project settings).
## NOTE: RenderingServer.global_shader_parameter_get() is editor-only (it logs "should never be used outside the editor"
## and hurts performance), so it is never called here: the declaration is looked up in ProjectSettings instead.
func _ensure_shader_globals() -> void:
	CityGlobals.ensure()   # city_night / fx_mist / lamp light: exist before any map shader is compiled
	_declare_global(&"sky_sun_dir", RenderingServer.GLOBAL_VAR_TYPE_VEC3, Vector3(0.0, 1.0, 0.0))
	_declare_global(&"sky_moon_dir", RenderingServer.GLOBAL_VAR_TYPE_VEC3, Vector3(0.0, -1.0, 0.0))
	_declare_global(&"sky_cloud_time", RenderingServer.GLOBAL_VAR_TYPE_FLOAT, 0.0)
	_globals_ready = true


func _declare_global(global_name: StringName, type: RenderingServer.GlobalShaderParameterType, value: Variant) -> void:
	if ProjectSettings.has_setting("shader_globals/" + String(global_name)):
		return # declared in project.godot
	RenderingServer.global_shader_parameter_add(global_name, type, value)


func _build_sky() -> void:
	if _env == null:
		return
	_sky_mat = ShaderMaterial.new()
	# a fresh Shader built from the source: compiled after the globals above exist
	var shader := Shader.new()
	shader.code = SKY_SHADER.code
	_sky_mat.shader = shader
	# one seamless fractal-noise texture drives all the clouds (cheap on phones)
	var cn := FastNoiseLite.new()
	cn.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	cn.fractal_type = FastNoiseLite.FRACTAL_FBM
	cn.fractal_octaves = 5
	cn.frequency = 0.012
	cn.seed = 7
	# built RIGHT NOW (not by NoiseTexture2D, which fills itself in a background thread: for the first frames the sky read an empty
	# texture = green / wrong colours when entering the map). in_3d_space = seamless from 3D noise (no seams / bright lines in the clouds).
	var ct_img: Image = cn.get_seamless_image(512, 512, false, true, 0.1, true)
	ct_img.generate_mipmaps()
	var ct: ImageTexture = SafeTex.from_image(ct_img)
	_sky_mat.set_shader_parameter("cloud_tex", ct)
	# a second, cellular noise: its cells become the round billows (puffs) of the cumulus clouds
	var pn := FastNoiseLite.new()
	pn.noise_type = FastNoiseLite.TYPE_CELLULAR
	pn.cellular_distance_function = FastNoiseLite.DISTANCE_EUCLIDEAN
	pn.cellular_return_type = FastNoiseLite.RETURN_DISTANCE
	pn.fractal_type = FastNoiseLite.FRACTAL_NONE
	pn.frequency = 0.016
	pn.seed = 11
	var pt_img: Image = pn.get_seamless_image(512, 512, false, true, 0.1, true)
	pt_img.generate_mipmaps()
	var pt: ImageTexture = SafeTex.from_image(pt_img)
	_sky_mat.set_shader_parameter("puff_tex", pt)
	# Weak GPUs use one cloud layer even when the player raises view distance.
	# Mali-G57 was measured with view_distance=500, which bypassed the old <=150 test
	# and forced the expensive two-layer sky on a GPU that needs the lighter path.
	var weak_gpu: bool = GS.is_weak_gpu()
	var short_view: bool = float(GS.get_value("view_distance")) <= 150.0
	_sky_mat.set_shader_parameter("cloud_lite", 1.0 if weak_gpu or short_view else 0.0)
	# baked city skyline (reflected by the car paint / glass through the sky's radiance map): a 256 x 1 picture of the roofline
	_skyline_img = Image.create(SKYLINE_N, 1, false, Image.FORMAT_RGBA8)
	_skyline_tex = SafeTex.from_image(_skyline_img)
	_sky_mat.set_shader_parameter("skyline_tex", _skyline_tex)
	_sky_mat.set_shader_parameter("skyline_on", 0.0)
	_sky_mat.set_shader_parameter("cloud3d", 1.0)   # the 3D clouds are always on
	var sky := Sky.new()
	sky.sky_material = _sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_256   # realtime skies force 256 anyway (it only logged a warning)
	# INCREMENTAL: the radiance map (ambient light) is refreshed over several frames instead of in one expensive step
	# the first 2 seconds REALTIME (the whole radiance map is ready at once: no green / coloured ambient light while it fills in), then INCREMENTAL
	sky.process_mode = Sky.PROCESS_MODE_REALTIME
	if is_inside_tree():
		get_tree().create_timer(2.0).timeout.connect(func() -> void:
			if is_instance_valid(sky):
				sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
				if GS.is_weak_gpu():
					sky.radiance_size = Sky.RADIANCE_SIZE_64)   # the ambient map is rebuilt every palette refresh: 64 is plenty for ambient light on a weak GPU
	else:
		sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	_env.sky = sky
	_env.background_mode = Environment.BG_SKY
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	_env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	_env.fog_sky_affect = 0.0 # the haze belongs to the ground; with fog on, the sky must not turn into a white wall
	# far things take the colour of the sky behind them (a soft depth haze). Aerial perspective reads the sky map for every pixel the fog
	# touches; weak GPUs use the plain coloured fog instead (the fog colour already follows the horizon colour, so the look is close).
	_env.fog_aerial_perspective = 0.0 if GS.is_weak_gpu() else 0.35


# ------------------------------------------------------------------ public API
## Sets the time of day (0..24).
func set_time(h: float) -> void:
	hours = fposmod(h, 24.0)
	_after_time_jump()
	if is_inside_tree():
		get_tree().call_group("lan_net", "world_changed") # أونلاين: الوقت الجديد يصل لكل اللاعبين


## Moon age in days since the new moon (wraps around the cycle).
func set_moon_age(days: float) -> void:
	moon_age = fposmod(days, moon_cycle_days)
	_after_time_jump()
	if is_inside_tree():
		get_tree().call_group("lan_net", "world_changed")


func add_moon_days(days: float) -> void:
	set_moon_age(moon_age + days)


## Lit fraction of the moon, 0 (new) .. 1 (full).
func moon_illumination() -> float:
	return 0.5 * (1.0 - cos(_moon_elongation()))


## Name of the current moon phase in Arabic.
func moon_phase_name() -> String:
	var f: float = fposmod(moon_age / moon_cycle_days, 1.0)
	if f < 0.03 or f >= 0.97:
		return "محاق"
	if f < 0.22:
		return "هلال متزايد"
	if f < 0.28:
		return "تربيع أول"
	if f < 0.47:
		return "أحدب متزايد"
	if f < 0.53:
		return "بدر"
	if f < 0.72:
		return "أحدب متناقص"
	if f < 0.78:
		return "تربيع أخير"
	return "هلال متناقص"


func add_minutes(minutes: float) -> void:
	set_time(hours + minutes / 60.0)


func set_running(on: bool) -> void:
	running = on
	if is_inside_tree():
		get_tree().call_group("lan_net", "world_changed")


## 1 = normal (2 real seconds per game minute), 5 = five times faster ...
func set_speed(multiplier: float) -> void:
	seconds_per_game_minute = 2.0 / maxf(multiplier, 0.01)
	if is_inside_tree():
		get_tree().call_group("lan_net", "world_changed")


func speed_multiplier() -> float:
	return 2.0 / maxf(seconds_per_game_minute, 0.001)


func is_night() -> bool:
	return _sun_dir().y < -0.05


## 0..1 how overcast the weather look is (the lens flare fades with it).
func overcast_amount() -> float:
	return maxf(_overcast, _mist * 0.9)   # dense fog also hides the sun flare


## Direction TOWARD the sun (unit vector, world space).
func sun_direction() -> Vector3:
	return _sun_dir()


func sun_color() -> Color:
	return _sun_col


## "10:30 م" - the 12-hour clock with the Arabic period marker.
func clock_text() -> String:
	var total: int = int(hours * 60.0) % 1440
	var h24: int = floori(total / 60.0)
	var m: int = total % 60
	var h12: int = h24 % 12
	if h12 == 0:
		h12 = 12
	return "%d:%02d %s" % [h12, m, "ص" if h24 < 12 else "م"]


## Part of the day in Arabic.
func phase_name() -> String:
	if hours < 4.0:
		return "ليل"
	if hours < 6.0:
		return "فجر"
	if hours < 11.0:
		return "صباح"
	if hours < 14.0:
		return "ظهر"
	if hours < 17.0:
		return "عصر"
	if hours < 19.0:
		return "غروب"
	if hours < 21.0:
		return "مساء"
	return "ليل"


func set_cloud_density(k: float) -> void:
	if _clouds != null:
		_clouds.set_density(k)


func lightning_glow(k: float) -> void:
	if _clouds != null:
		_clouds.set_strike(k)


func lightning_at(at: Vector3) -> void:
	if _clouds != null:
		_clouds.set_strike_pos(at)


## Weather look from world/WeatherController.gd: gray 0..1 (overcast), flash 0..1 (lightning), fog density.
func set_weather_look(gray: float, flash: float, fog_density: float, mist: float = 0.0, storm: float = 0.0, dark: float = 0.0, clouds_k: float = 0.0) -> void:
	var new_dark: float = clampf(dark, 0.0, 1.0)
	var new_clouds: float = clampf(clouds_k, 0.0, 1.0)
	if absf(new_dark - _dark_k) > 0.004 or absf(new_clouds - _weather_clouds) > 0.004:
		_dark_k = new_dark
		_weather_clouds = new_clouds
		_sky_fast_t = 3.0
		_sky_timer = minf(_sky_timer, 0.6)
	var new_storm: float = clampf(storm, 0.0, 1.0)
	if absf(new_storm - _storm) > 0.003 or (new_storm == 0.0 and _storm != 0.0):
		_storm = new_storm
		if _clouds != null:
			_clouds.set_storm(_storm)
	var new_overcast: float = clampf(gray, 0.0, 1.0)
	var new_mist: float = clampf(mist, 0.0, 1.0)
	if absf(new_mist - _mist) > 0.004:
		_sky_fast_t = 3.0
		_sky_timer = minf(_sky_timer, 0.6)
	_mist = new_mist
	if absf(new_overcast - _overcast) > 0.004:
		_sky_fast_t = 3.0
		_sky_timer = minf(_sky_timer, 0.6) # the weather is fading in / out: refresh the sky more often so it changes smoothly
	_overcast = new_overcast
	_flash = clampf(flash, 0.0, 1.5)
	_weather_fog = maxf(fog_density, 0.0)
	if _flash > 0.02:
		_sky_timer = minf(_sky_timer, 0.08) # lightning lights the sky up quickly


# ------------------------------------------------------------------ update
func _after_time_jump() -> void:
	_update_lights()
	_update_sky()
	_sky_timer = 0.5
	_last_minute = int(hours * 60.0)
	hour_changed.emit(hours)


func _process(delta: float) -> void:
	# FPS team map only: time stops at noon (a phone / LAN message cannot move it, the loop below puts it back)
	if false:
		if not _fps_locked:
			_fps_locked = true
			_fps_prev_running = running
		if running or absf(hours - FPS_HOUR) > 0.001:
			running = false
			hours = FPS_HOUR
			_after_time_jump()
	elif _fps_locked:
		_fps_locked = false
		running = _fps_prev_running
	if running:
		var dh: float = delta / (seconds_per_game_minute * 60.0) # game hours that passed this frame
		hours = fposmod(hours + dh, 24.0)
		moon_age = fposmod(moon_age + dh / 24.0, moon_cycle_days)
	_cloud_time += delta
	_skyline_timer -= delta
	if _skyline_timer <= 0.0:
		_skyline_timer = 1.5
		_poll_fx()
		_update_skyline()
	# The sun and moon move extremely slowly: 25 updates a second look identical to 120. Lightning (_flash) still updates every frame.
	_lights_timer -= delta
	if _lights_timer <= 0.0 or _flash > 0.01:
		_lights_timer = LIGHTS_STEP
		_update_lights()
	elif _globals_ready:
		RenderingServer.global_shader_parameter_set(&"sky_cloud_time", _cloud_time)
	_sky_timer -= delta
	_sky_fast_t = maxf(_sky_fast_t - delta, 0.0)
	if _sky_timer <= 0.0:
		# PERF: every sky refresh changes the sky material, which makes the GPU rebuild the 256 radiance map (ambient / reflections).
		# With steady weather the palette moves ~0.01 h per refresh (a day is 48 min), so 1.5 s looks identical; a weather fade / lightning keeps 0.6 s.
		_sky_timer = 0.6 if (_sky_fast_t > 0.0 or _flash > 0.01) else 1.5
		_update_sky()
	var minute: int = int(hours * 60.0)
	if minute != _last_minute:
		_last_minute = minute
		hour_changed.emit(hours)


func _sun_dir() -> Vector3:
	# Hour angle 0 = noon. The path is tilted so the sun never passes straight overhead.
	var a: float = (hours - 12.0) / 24.0 * TAU
	var tilt: float = deg_to_rad(sun_tilt_degrees)
	return Vector3(sin(a), cos(a) * cos(tilt), -cos(a) * sin(tilt)).normalized()


## Angle between the moon and the sun along the sky (0 = new moon, PI = full moon).
func _moon_elongation() -> float:
	return moon_age / moon_cycle_days * TAU


## The moon follows the same kind of path as the sun but is `elongation` behind it, so it rises later every day, and it
## is lit from the sun's side: new moon = next to the sun, full moon = opposite it.
func _moon_dir(_sun_dir: Vector3) -> Vector3:
	var a: float = (hours - 12.0) / 24.0 * TAU - _moon_elongation()
	var tilt: float = deg_to_rad(sun_tilt_degrees + 5.0) # the real moon's orbit is tilted about 5 degrees to the sun's path
	return Vector3(sin(a), cos(a) * cos(tilt), -cos(a) * sin(tilt)).normalized()


func _aim(light: DirectionalLight3D, toward_light: Vector3) -> void:
	var up: Vector3 = Vector3.UP if absf(toward_light.y) < 0.98 else Vector3.FORWARD
	light.global_transform = Transform3D(Basis.looking_at(-toward_light, up), Vector3.ZERO)


## Piecewise smooth interpolation through stops [[x, colour...], ...] (index 1 or 2 picks the colour column).
func _ramp(x: float, stops: Array, column: int) -> Color:
	if x <= float(stops[0][0]):
		return stops[0][column]
	for i in range(1, stops.size()):
		var x1: float = float(stops[i][0])
		if x <= x1:
			var x0: float = float(stops[i - 1][0])
			var t: float = smoothstep(0.0, 1.0, (x - x0) / maxf(x1 - x0, 0.0001))
			return (stops[i - 1][column] as Color).lerp(stops[i][column], t)
	return stops[stops.size() - 1][column]


## A direction that is finite and has length 1; anything else (NaN / inf / zero) gives `fallback`.
static func _finite_dir(v: Vector3, fallback: Vector3) -> Vector3:
	if not v.is_finite() or v.length_squared() < 0.000001:
		return fallback
	return v.normalized()


func _update_lights() -> void:
	var sd: Vector3 = _finite_dir(_sun_dir(), Vector3.UP)   # a NaN direction would reach the sky shader and every map's ambient light
	var sy: float = sd.y
	var md: Vector3 = _finite_dir(_moon_dir(sd), Vector3.DOWN)
	var night_k: float = 1.0 - smoothstep(-0.18, 0.02, sy)
	_sun_col = _ramp(sy, SUN_STOPS, 1)
	FireFx.set_night(1.0 - smoothstep(-0.08, 0.25, sy) * (1.0 - 0.35 * maxf(_overcast, _mist)))   # fire: pale by day, bright at night

	# night switch of the whole city (windows, street lamps, car lamp halos). It was only set by the old city map, so on the island it stayed 0.
	TrafficCarLights.cycle_night = 1.0 - smoothstep(-0.10, 0.08, sy)
	RenderingServer.global_shader_parameter_set(&"city_night", TrafficCarLights.cycle_night)
	RenderingServer.global_shader_parameter_set(&"fx_mist", clampf(maxf(_mist, _weather_fog * 25.0), 0.0, 1.0))
	var day_l: float = smoothstep(-0.05, 0.25, sy)
	var sun_l := Color(_sun_col.r, _sun_col.g, _sun_col.b) * (day_l * (1.0 - _overcast * 0.65) * (1.0 - _mist * 0.4))
	sun_l += Color(0.05, 0.07, 0.12) * night_k
	FireFx.set_sun(sd if sy > -0.05 else md, sun_l)   # lit smoke
	if _globals_ready:
		RenderingServer.global_shader_parameter_set(&"sky_sun_dir", sd)
		RenderingServer.global_shader_parameter_set(&"sky_moon_dir", md)
		RenderingServer.global_shader_parameter_set(&"sky_cloud_time", _cloud_time)

	if _sun != null:
		_aim(_sun, sd)
		var k: float = smoothstep(-0.04, 0.22, sy)
		_sun.light_color = _sun_col
		_sun.light_energy = (1.45 * (1.0 - _overcast * 0.68) * (1.0 - _mist * 0.40) + _flash * 2.0) * k * (1.0 - 0.0)   # fog scatters the sun: soft, flat light
		_sun.visible = k > 0.005 or _flash > 0.05
	if _moon != null:
		_aim(_moon, md)
		_moon.shadow_enabled = false
		var mk: float = smoothstep(0.02, 0.25, md.y) * night_k
		_moon.light_energy = 0.18 * mk * lerpf(0.08, 1.0, moon_illumination()) * (1.0 - 0.0)
		_moon.visible = mk > 0.005
		if _clouds != null:
			_clouds.set_moon(mk * lerpf(0.08, 1.0, moon_illumination()) * (1.0 - _overcast * 0.4))   # the clouds catch the moonlight too

	if _env != null:
		var day_k: float = smoothstep(-0.10, 0.20, sy)
		_env.ambient_light_energy = (lerpf(1.1, 0.6, day_k) * (1.0 - _overcast * 0.2) + _flash * 0.8) * lerpf(1.0, 0.1, 0.0)
		# moonlit ambient: without it the streets and trees are pure black at night (free: one constant colour mixed with the sky light)
		_env.ambient_light_color = Color(0.20, 0.27, 0.46)
		_env.ambient_light_sky_contribution = lerpf(0.45, 1.0, day_k)


func _update_sky() -> void:
	var sd: Vector3 = _finite_dir(_sun_dir(), Vector3.UP)   # a NaN direction would reach the sky shader and every map's ambient light
	var sy: float = sd.y
	var md: Vector3 = _finite_dir(_moon_dir(sd), Vector3.DOWN)
	var day_k: float = smoothstep(-0.10, 0.20, sy)
	var dusk_k: float = exp(-pow((sy + 0.02) / 0.15, 2.0))
	var night_k: float = 1.0 - smoothstep(-0.18, 0.02, sy)

	var top: Color = _ramp(sy, SKY_STOPS, 1)
	var hor: Color = _ramp(sy, SKY_STOPS, 2)
	var glow: Color = _ramp(sy, GLOW_STOPS, 1)
	var cl_light: Color = Color(0.10, 0.12, 0.19).lerp(Color(0.93, 0.94, 0.96), day_k).lerp(Color(1.0, 0.72, 0.56), dusk_k * 0.45)
	var cover: float = cloud_cover * lerpf(0.30, 1.0, day_k) # few clouds at night

	cover = lerpf(cover, _weather_clouds, smoothstep(0.42, 0.95, _weather_clouds))   # cloudy weather fills the sky
	cl_light = cl_light.darkened(_dark_k * 0.55)   # black storm clouds
	# overcast weather: the whole sky goes to a flat grey, the clouds become a thick grey ceiling
	if _overcast > 0.001:
		var grey_level: float = lerpf(0.05, 0.50, day_k)
		var grey: Color = Color(grey_level * 0.90, grey_level * 0.97, grey_level * 1.06)
		top = top.lerp(grey * 0.85, _overcast)
		hor = hor.lerp(grey * 1.12, _overcast)
		cl_light = cl_light.lerp(Color(0.70, 0.72, 0.75) * (0.25 + 0.75 * day_k), _overcast * 0.8)
		cover = lerpf(cover, 0.93, _overcast)
	if _flash > 0.01:
		top = top.lerp(Color(0.80, 0.84, 1.0), minf(_flash * 0.5, 0.7))
		hor = hor.lerp(Color(0.90, 0.92, 1.0), minf(_flash * 0.6, 0.8))
	# real fog: one luminous grey-white haze colour for the sky, the far ground and the clouds (day bright, dusk faintly warm, night dark)
	var mist_col: Color = Color(0.72, 0.77, 0.82) * lerpf(0.09, 1.0, day_k)   # a slightly bluish, brighter haze (not flat grey)
	mist_col = mist_col.lerp(Color(0.74, 0.62, 0.55) * 0.85, dusk_k * 0.30 * (1.0 - night_k))
	if _mist > 0.001:
		cl_light = cl_light.lerp(mist_col, _mist * 0.70)   # the clouds melt into the haze

	if _sky_mat != null:
		_sky_mat.set_shader_parameter("top_color", top)
		_sky_mat.set_shader_parameter("horizon_color", hor)
		_sky_mat.set_shader_parameter("ground_color", hor.darkened(0.55))
		_sky_mat.set_shader_parameter("glow_color", glow)
		_sky_mat.set_shader_parameter("sun_color", _sun_col)
		_sky_mat.set_shader_parameter("sun_strength", smoothstep(-0.06, 0.1, sy))
		_sky_mat.set_shader_parameter("night_k", night_k)
		_sky_mat.set_shader_parameter("dusk_k", dusk_k)
		_sky_mat.set_shader_parameter("cloud_cover", cover * lerpf(0.85, 1.0, _overcast) * (_clouds.sky_factor() if _clouds != null else 1.0))   # the dome's clouds fade out above the deck (planes)
		_sky_mat.set_shader_parameter("overcast", _overcast)
		_sky_mat.set_shader_parameter("mist", _mist)
		_sky_mat.set_shader_parameter("mist_color", mist_col)
		_sky_mat.set_shader_parameter("moon_illum", moon_illumination())
		_sky_mat.set_shader_parameter("cloud_light", cl_light)
		_sky_mat.set_shader_parameter("cloud_dark", cl_light * Color(0.50, 0.55, 0.66))
	if _clouds != null:
		_clouds.set_look(cl_light, cl_light * Color(0.66, 0.74, 0.86), _sun_col, glow, hor, dusk_k, night_k, _overcast, cover, _flash)
		_clouds.set_sun_dir(sd)
	if _haze != null:
		_haze.set_color(hor.lerp(mist_col, _mist * 0.92))
	if _env != null:
		_env.fog_light_color = hor.lerp(mist_col, _mist * 0.92)   # far things fade into the SAME colour the sky has at the horizon: no seam
		_env.fog_density = maxf(lerpf(0.0010, 0.0007, day_k) + 0.0006 * dusk_k, _weather_fog)   # a light haze: ~25% at 400 m by day
		# long draw distance: thin the clear-weather haze, or it would hide everything past ~3 km (rain / mist keep theirs)
		var far_v: float = float(GS.eff("view_distance"))
		_env.fog_density = maxf(_env.fog_density if far_v <= 2000.0 else minf(_env.fog_density, 3.0 / far_v), _weather_fog)
		_env.fog_sun_scatter = (0.25 * day_k + 0.30 * dusk_k) * (1.0 - _overcast) * (1.0 - _mist)   # the haze glows warm on the sun's side, most of all at sunrise / sunset
		# aerial perspective: distant things take the colour of the REAL sky in that direction (orange toward a sunset, blue away from it, grey
		# under cloud) instead of one flat fog colour. A small cost (one soft sky read), the biggest depth cue there is.
		_env.fog_aerial_perspective = 0.60 * (1.0 - 0.5 * _overcast) * (1.0 - 0.5 * _mist)
		# the eye adapts: a touch brighter at night and in the golden light, a touch flatter and darker under heavy cloud
		_env.tonemap_exposure = 1.0 + 0.10 * night_k + 0.05 * dusk_k - 0.06 * _overcast
		_env.adjustment_contrast = float(GS.get_value("contrast")) * (1.0 + 0.05 * day_k * (1.0 - _overcast) - 0.03 * _overcast - 0.03 * _mist)   # flat grey light in the rain, crisp contrast in clear sun
		# Realism that costs nothing: the colour-grading pass is always on (GameSettings), so changing its saturation is free for the GPU.
		# Rain / overcast washes the colours out and the night sees less colour, like the eye does. The player's own saturation is the base.
		var base_sat: float = float(GS.get_value("saturation"))
		_env.adjustment_saturation = base_sat * (1.0 - 0.05 * _overcast - 0.20 * night_k - 0.04 * _mist)   # rain / fog keep the colours (was 0.16 / 0.12: everything went grey)
		# morning mist: a low layer of haze hugging the ground around dawn / early morning (gone by late morning), thicker after rain-ish overcast
		var morning: float = 1.0 if hours < 12.0 else 0.0
		var mist_k: float = morning * smoothstep(-0.14, -0.02, sy) * (1.0 - smoothstep(0.06, 0.38, sy))
		mist_k = clampf(mist_k + 0.25 * _overcast * day_k, 0.0, 1.0) * (0.0 if _fx < 1 else (0.6 if _fx == 1 else 1.0))
		_env.fog_height = 5.0
		_env.fog_height_density = 0.055 * mist_k + 0.05 * _mist   # real fog adds a ground-hugging layer on top. (needs the fog option of the settings screen to be on)


## Baked skyline for the reflections: for every direction around the camera, how high the city's roofline stands (from the layout data, the same
## buildings as in the game). It is not a real reflection: the sky's radiance map is drawn with these silhouettes, so the car body and glass
## show buildings wherever the car is, even where no building is near. Rebuilt only when the camera has moved 25 m. Only on maps with a city.
func _update_skyline() -> void:
	if _sky_mat == null or _skyline_img == null:
		return
	var sky_uses: bool = _fx >= 1
	if not sky_uses and not _skyline_puddles:
		_sky_mat.set_shader_parameter("skyline_on", 0.0)
		return
	if _city_root == null or not is_instance_valid(_city_root):
		_city_root = TreeFind.find(get_tree(), "CityRoot", 10000) as Node3D
	if _city_root == null or not _city_root.is_inside_tree():
		_sky_mat.set_shader_parameter("skyline_on", 0.0)
		_skyline_from = Vector2(1.0e9, 1.0e9)
		return
	var cam: Camera3D = get_viewport().get_camera_3d()
	if cam == null:
		return
	var cp: Vector3 = cam.global_position
	if not cp.is_finite():
		return
	var from2 := Vector2(cp.x, cp.z)
	if from2.distance_to(_skyline_from) < 25.0:
		return
	_skyline_from = from2
	var off: Vector3 = _city_root.global_position
	var top := PackedFloat32Array()
	var near := PackedFloat32Array()
	top.resize(SKYLINE_N)
	near.resize(SKYLINE_N)
	if NewCityScript.active:   # section 6: the new city lists its own buildings (CityMesh.skyline: x, z, radius, top y)
		var rec: PackedFloat32Array = CityMeshScript.skyline
		for i in range(0, rec.size(), 4):
			var rel2 := Vector2(rec[i] + off.x - cp.x, rec[i + 1] + off.z - cp.z)
			var dist2: float = rel2.length()
			if dist2 < 2.0 or dist2 > 700.0:
				continue
			var elev2: float = atan2(maxf(rec[i + 3] + off.y - cp.y, 0.0), dist2)
			if elev2 < 0.01:
				continue
			_skyline_mark(top, near, rel2, dist2, rec[i + 2], elev2)
	var data: Array = CityLayout.BUILDINGS
	var types: Array = CityLayout.TYPES
	for i in range(0, data.size(), 5):
		if (i / 5) in SKYLINE_STATION_REMOVE:
			continue
		var t: int = int(data[i])
		if t < 0 or t >= types.size():
			continue
		var td: Array = types[t]
		var k: float = float(data[i + 4])
		var rel := Vector2(float(data[i + 1]) + off.x - cp.x, float(data[i + 2]) + off.z - cp.z)
		var dist: float = rel.length()
		if dist < 2.0 or dist > 700.0:
			continue
		var rad: float = (float(td[4]) + float(td[5])) * 0.5 * k * 0.5 * 1.05
		var bh: float = float(td[6]) * k
		var elev: float = atan2(maxf(bh - 1.5, 0.0), dist)
		if elev < 0.01:
			continue
		var centre: float = atan2(rel.y, rel.x)   # same as atan(dir.z, dir.x) in the sky shader
		var half: float = PI * 0.5 if dist <= rad else asin(clampf(rad / dist, 0.0, 1.0))
		var b0: int = int(floor((centre - half) / TAU * SKYLINE_N + SKYLINE_N * 0.5))
		var b1: int = int(ceil((centre + half) / TAU * SKYLINE_N + SKYLINE_N * 0.5))
		for b in range(b0, b1 + 1):
			var bi: int = posmod(b, SKYLINE_N)
			if elev > top[bi]:
				top[bi] = elev
				near[bi] = clampf(1.0 - dist / 450.0, 0.0, 1.0)
	for x in SKYLINE_N:
		_skyline_img.set_pixel(x, 0, Color(clampf(top[x] / 1.2, 0.0, 1.0), near[x], 0.0, 1.0))
	_skyline_tex.update(_skyline_img)
	_sky_mat.set_shader_parameter("skyline_on", 1.0 if sky_uses else 0.0)


## Writes one building into the skyline columns: the highest angle above the horizon per azimuth column (+ how near it is).
func _skyline_mark(top: PackedFloat32Array, near: PackedFloat32Array, rel: Vector2, dist: float, rad: float, elev: float) -> void:
	var centre: float = atan2(rel.y, rel.x)   # same as atan(dir.z, dir.x) in the sky shader
	var half: float = PI * 0.5 if dist <= rad else asin(clampf(rad / dist, 0.0, 1.0))
	var b0: int = int(floor((centre - half) / TAU * SKYLINE_N + SKYLINE_N * 0.5))
	var b1: int = int(ceil((centre + half) / TAU * SKYLINE_N + SKYLINE_N * 0.5))
	for b in range(b0, b1 + 1):
		var bi: int = posmod(b, SKYLINE_N)
		if elev > top[bi]:
			top[bi] = elev
			near[bi] = clampf(1.0 - dist / 450.0, 0.0, 1.0)


## The baked skyline picture, shared with the wet-ground shader (puddles mirror the same buildings as the car paint).
func skyline_texture() -> Texture2D:
	return _skyline_tex


func skyline_ready() -> bool:
	return _skyline_from.x < 1.0e8


## WeatherController: true while the ground is wet, so the picture is built even when the sky effects are off.
func set_puddle_skyline(on: bool) -> void:
	if on == _skyline_puddles:
		return
	_skyline_puddles = on
	_skyline_from = Vector2(1.0e9, 1.0e9)   # rebuild now
	_skyline_timer = 0.0


## The graphics setting "sky_fx" (settings > graphics): 0 = off, 1 = medium, 2 = high. Read every 1.5 s, so changing it in the settings screen shows at once.
func fx_quality() -> int:
	return maxi(_fx, 0)


func _poll_fx() -> void:
	var q: int = clampi(int(GS.get_value("sky_fx")), 0, 2)
	if GS.is_weak_gpu():
		q = mini(q, 1)
	if q == _fx:
		return
	_fx = q
	if _sky_mat != null:
		_sky_mat.set_shader_parameter("fx_quality", float(q))
	_skyline_from = Vector2(1.0e9, 1.0e9)   # rebuild the skyline picture
	_sky_timer = 0.0                        # refresh the mist / sky now
