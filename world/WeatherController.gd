extends Node
class_name WeatherController
## Weather system.
##
## Conditions: clear, normal rain, HEAVY rain, snow  (set_condition("clear" | "rain" | "heavy_rain" | "snow")).
##
##  * Sky / light: the sky fades to grey, the sun dims, haze appears (through DayNightCycle.set_weather_look).
##  * Rain: streaks follow the camera (one GPU particle system), splash rings appear where drops hit the ground, a rain
##    sound (two layers: light rain / heavy downpour). Under a roof the rain is sparse and quiet.
##  * Wind: ALWAYS on, even in clear weather. The strength changes all the time (slow noise + gusts). It drives the pitch and
##    volume of a generated wind sound (filtered noise whose brightness follows the wind) and the slant of
##    the rain. Read it with wind_strength().
##  * Wet ground (rain): the ground darkens and WATER PUDDLES appear on flat surfaces. The puddles are smooth, so the sky is
##    mirrored in them (fake reflection: the sky radiance map, no screen-space reflections = cheap) and rain ripples run over
##    them. Shader: world/surface_weather.gdshader.
##  * Snow: flakes drift down around the camera; a white layer slowly grows on every up-facing surface of the map (ground,
##    crates, platforms, tree branches) and melts / dries again when the weather changes. While the ground is covered,
##    walking leaves FOOTPRINTS that slowly fill up again.
##
## How the ground effects work: while the ground is wet or snowy, every MeshInstance3D under the "Map" node gets the same
## ShaderMaterial as `material_overlay`; it is removed again when the ground is dry. The amounts are global shader
## uniforms (project.godot [shader_globals]): weather_wet, weather_snow, weather_rain.
##
## API:  set_condition(id),  set_intensity(0..1),  set_wind(0..1) (-1 = automatic),  condition_list(),  wind_strength().

signal changed

const GS = preload("res://ui/GameSettings.gd")
const SURFACE_SHADER: Shader = preload("res://world/surface_weather.gdshader")
const SnowMaskS = preload("res://world/SnowMask.gd")     # where snow may lie (not on asphalt / grass)
const SnowTracksS = preload("res://world/SnowTracks.gd") # tyre tracks of the cars in the snow
const PuddleMapS = preload("res://world/PuddleMap.gd")   # the basin map: where the water collects

## id, Arabic title, sky grey (0..1), haze, rain, snow, base wind, "dark" (black clouds), "clouds" (cloud cover), "bolts" (lightning / minute).
const CONDITIONS: Array[Dictionary] = [
	{"id": "clear", "title": "صافٍ", "gray": 0.0, "fog": 0.0, "mist": 0.0, "storm": 0.0, "rain": 0.0, "snow": 0.0, "wind": 0.15, "dark": 0.0, "clouds": 0.42, "bolts": 0.0},
	{"id": "cloudy", "title": "غيوم كثيفة ١", "gray": 0.58, "fog": 0.0, "mist": 0.04, "storm": 0.2, "rain": 0.0, "snow": 0.0, "wind": 0.25, "dark": 0.12, "clouds": 0.95, "bolts": 0.0, "dense": 0.0},
	{"id": "cloudy2", "title": "غيوم كثيفة ٢", "gray": 0.70, "fog": 0.0, "mist": 0.04, "storm": 0.2, "rain": 0.0, "snow": 0.0, "wind": 0.25, "dark": 0.24, "clouds": 0.95, "bolts": 0.0, "dense": 0.5},
	{"id": "cloudy3", "title": "غيوم كثيفة ٣", "gray": 0.84, "fog": 0.0, "mist": 0.04, "storm": 0.2, "rain": 0.0, "snow": 0.0, "wind": 0.25, "dark": 0.40, "clouds": 0.95, "bolts": 0.0, "dense": 1.0},
	{"id": "dark", "title": "غيوم سوداء", "gray": 0.78, "fog": 0.0, "mist": 0.12, "storm": 0.75, "rain": 0.0, "snow": 0.0, "wind": 0.45, "dark": 0.60, "clouds": 0.95, "bolts": 2.0},
	{"id": "rain", "title": "مطر عادي", "gray": 0.60, "fog": 0.009, "mist": 0.30, "storm": 0.85, "rain": 0.5, "snow": 0.0, "wind": 0.30, "dark": 0.32, "clouds": 0.95, "bolts": 0.8},
	{"id": "heavy_rain", "title": "مطر قوي", "gray": 0.82, "fog": 0.016, "mist": 0.42, "storm": 1.0, "rain": 1.0, "snow": 0.0, "wind": 0.68, "dark": 0.55, "clouds": 0.95, "bolts": 3.0},
	{"id": "thunder", "title": "عاصفة رعدية", "gray": 0.92, "fog": 0.013, "mist": 0.32, "storm": 1.0, "rain": 1.0, "snow": 0.0, "wind": 0.80, "dark": 0.85, "clouds": 0.98, "bolts": 9.0},
	{"id": "snow", "title": "ثلج", "gray": 0.45, "fog": 0.013, "mist": 0.38, "storm": 0.70, "rain": 0.0, "snow": 1.0, "wind": 0.22, "dark": 0.10, "clouds": 0.90, "bolts": 0.0},
	{"id": "fog", "title": "ضباب كثيف", "gray": 0.22, "fog": 0.045, "mist": 1.0, "storm": 0.0, "rain": 0.0, "snow": 0.0, "wind": 0.08, "dark": 0.0, "clouds": 0.30, "bolts": 0.0},   # dense fog: it is forced ON even when "fog" is off in the settings (see _update_look)
]

## ---- automatic weather ----
## Share of the time for each family (per cent). Every spell has the same length range, so over time the shares come out as written.
const AUTO_SHARES: Dictionary = {"clear": 40, "thick": 30, "rain": 20, "snow": 5, "fog": 5}
## Inside a family: which weather, and how often.
const AUTO_FAMILY: Dictionary = {
	"clear": {"clear": 1},
	"thick": {"cloudy": 35, "cloudy2": 30, "cloudy3": 20, "dark": 15},
	"rain": {"rain": 55, "heavy_rain": 25, "thunder": 20},
	"snow": {"snow": 1},
	"fog": {"fog": 1},
}
const AUTO_SPELL_H: Vector2 = Vector2(1.0, 2.0)   # game hours (1 game hour = 2 real minutes)
const AUTO_RAMP_RAIN: float = 90.0      # seconds the weather needs to fade in / out (real time): slow, so nothing arrives all at once
const AUTO_RAMP_FOG: float = 120.0
const MANUAL_RAMP: float = 20.0         # a weather picked by hand (phone / admin) also fades in slowly (was 5 s)
## Before rain starts there is a 20 s preparation phase: the sky greys over and the fog thickens gradually, and only then do the
## first drops fall. pre_rain_progress() (0..1) tells other systems (3D clouds ...) how far the preparation is.
const PRE_RAIN: float = 20.0
const FOG_DENSITY_MAX: float = 0.045    # exponential fog density at mist = 1 (dense fog)
const PREWARM_H: float = 0.35           # game hours before the start: rain nodes / sounds / shader are prepared, one piece per frame

const RAIN_AREA: float = 16.0        # half-size (m) of the square around the camera where rain is drawn
const RAIN_HEIGHT: float = 11.0      # drops start this high above the camera
const DROP_SPEED: float = 15.5       # steady fall speed (m/s)
const SNOW_HEIGHT: float = 9.0
const SNOW_AREA: float = 13.0
const SPLASH_POOL: int = 40
const SPLASH_LIFE: float = 0.42
const FOOT_POOL: int = 56

var condition: String = "clear"
var auto_enabled: bool = true         # the daily plan. A weather chosen by hand pauses it until the next day
var _ramp: float = MANUAL_RAMP        # seconds for the current change
var _auto_last_h: float = -1.0
var _auto_left: float = 0.0           # game hours left in this spell
var _auto_next: String = ""           # the weather that comes after it (chosen early, so its effects are prepared ahead)
var _auto_warm: bool = false
var _dark: float = 0.0                # 0..1 how black the clouds are
var _clouds_k: float = 0.42           # cloud cover
var _dense: float = 0.0              # 0..1 level of the thick cloud cover
var _bolts: float = 0.0               # lightning strikes per minute
var _bolt_wait: float = 4.0
var _flash_t: float = -1.0            # seconds since the last strike (< 0 = none)
var _flash_amp: float = 0.0
var _flash: float = 0.0
var _thunder_queue: Array = []        # [seconds left, distance m]
var _thunder_streams: Array[AudioStreamWAV] = []
var _thunder_players: Array[AudioStreamPlayer] = []
var _thunder_next: int = 0
var _auto_pause: bool = false
var _in_auto: bool = false
var _building_rain: bool = false
var _building_snow: bool = false
var intensity: float = 1.0
## Effective wind right now (0..1, gusts included). Read-only for other scripts: use wind_strength().
var wind: float = 0.15

var _target: Dictionary = CONDITIONS[0]
var _wind_override: float = -1.0
var _time: float = 0.0
var _rain: float = 0.0               # current rain amount (0..1), fades toward the condition's value
var _snow: float = 0.0               # current snowfall amount
var _gray: float = 0.0
var _fog: float = 0.0
var _storm: float = 0.0              # 0..1 storm clouds gathering (the 3D storm cloud layer), grows during the 20 s before rain
var _mist: float = 0.0               # 0..1 real fog amount (sky haze + ground fog), fades toward the condition's value
var _pre_left: float = 0.0           # seconds left of the 20 s preparation before rain
var _wind_base: float = 0.15
var _gust: float = 0.0
var _gust_noise: FastNoiseLite
var _wet: float = 0.0                # 0..1 how wet the ground is
var _snow_ground: float = 0.0        # 0..1 how deep the snow cover is
var _wet_sent: float = -1.0
var _snow_sent: float = -1.0
var _rain_sent: float = -1.0

var _covered: float = 0.0            # 0..1 smoothed "standing under a roof"
var _covered_target: float = 0.0
var _cover_timer: float = 0.0
var _slow_timer: float = 0.0
var _light_level: float = 1.0
var _env: Environment
var _fog_forced: bool = false
var _player: Node3D
var _map: Node

var _drops: GPUParticles3D
var _drop_mat: StandardMaterial3D
var _flakes: GPUParticles3D
var _flake_mat: StandardMaterial3D

var _rain_audio: AudioStreamPlayer
var _wind_audio: AudioStreamPlayer
var _wind_filter: AudioEffectLowPassFilter

var _splashes: Array[MeshInstance3D] = []
var _splash_mats: Array[StandardMaterial3D] = []
var _splash_age: PackedFloat32Array = PackedFloat32Array()
var _splash_next: int = 0
var _splash_budget: float = 0.0

var _surface_mat: ShaderMaterial
var _overlay_on: bool = false
var _overlay_timer: float = 0.0

var _foot_meshes: Array[MeshInstance3D] = []
var _foot_mats: Array[StandardMaterial3D] = []
var _foot_age: PackedFloat32Array = PackedFloat32Array()
var _foot_next: int = 0
var _step_dist: float = 0.0
var _foot_side: float = 1.0
var _tracks: Node = null


func _ready() -> void:
	add_to_group("weather_controller")
	_declare_global(&"weather_wet")
	_declare_global(&"weather_snow")
	_declare_global(&"weather_rain")
	_gust_noise = FastNoiseLite.new()
	_gust_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_gust_noise.frequency = 0.10
	_gust_noise.fractal_octaves = 2
	_gust_noise.seed = randi()
	_time = randf() * 100.0
	_build_wind()
	_find_world()


## Step marker for the crash log (boot/ErrorLog.gd keeps the last one): if the game dies, the log says which weather step was running.
func _crumb(text: String) -> void:
	push_warning("BREADCRUMB weather: " + text)


# ------------------------------------------------------------------ public API
func set_condition(id: String) -> void:
	for c in CONDITIONS:
		if c["id"] == id:
			if not _in_auto:
				_ramp = MANUAL_RAMP
				intensity = 1.0
				if id != condition:
					_auto_pause = true   # somebody chose the weather: the plan waits for the next day
			if float(c["rain"]) > 0.0 and _rain < 0.05 and _snow < 0.05 and not false and float(_target["rain"]) <= 0.0:
				_pre_left = PRE_RAIN   # fog and grey sky first, rain only after 20 s
			elif float(c["rain"]) <= 0.0:
				_pre_left = 0.0
			condition = id
			_target = c
			_crumb("set_condition " + id)
			_find_world()
			if float(c["rain"]) > 0.0:
				_build_rain()
				_start_basin_bake()
			if float(c["snow"]) > 0.0:
				_build_snow()
			changed.emit()
			if is_inside_tree():
				get_tree().call_group("lan_net", "world_changed") # أونلاين: الطقس يتغيّر عند كل اللاعبين
			return


# ------------------------------------------------------------------ automatic daily weather
## Only the host / a single-player game rolls the weather (guests receive it through the network sync).
## A weather chosen by hand pauses the random weather until the next game day.
func _auto_tick() -> void:
	if not auto_enabled:
		return
	if multiplayer.has_multiplayer_peer() and not multiplayer.is_server():
		return
	var dn: Node = get_tree().get_first_node_in_group("day_night")
	if dn == null or dn.get("hours") == null:
		return
	var h: float = float(dn.get("hours"))
	if _auto_last_h < 0.0:
		_auto_last_h = h
		_auto_set(_auto_pick(AUTO_FAMILY[_auto_pick(AUTO_SHARES)]))
		_auto_plan_next()
		return
	var passed: float = fposmod(h - _auto_last_h, 24.0)
	if h < _auto_last_h - 6.0:   # a new day
		_auto_pause = false
	_auto_last_h = h
	if _auto_pause or passed > 3.0:   # the clock was set by hand: not time that passed
		return
	_auto_left -= passed
	if not _auto_warm and _auto_left < PREWARM_H:
		_auto_warm = true
		_prewarm(_auto_next)
	if _auto_left <= 0.0:
		_auto_set(_auto_next)
		_auto_plan_next()


func _auto_plan_next() -> void:
	_auto_left = randf_range(AUTO_SPELL_H.x, AUTO_SPELL_H.y)
	_auto_warm = false
	_auto_next = _auto_pick(AUTO_FAMILY[_auto_pick(AUTO_SHARES)])


## A key of `table`, chosen by its weight.
func _auto_pick(table: Dictionary) -> String:
	var total: float = 0.0
	for k in table:
		total += float(table[k])
	var roll: float = randf() * total
	for k in table:
		roll -= float(table[k])
		if roll < 0.0:
			return k
	return String(table.keys()[0])


func _auto_set(id: String) -> void:
	_in_auto = true
	_ramp = AUTO_RAMP_FOG if id == "fog" else AUTO_RAMP_RAIN
	intensity = randf_range(0.35, 1.0)   # no two spells look the same
	set_condition(id)
	_in_auto = false


## Builds what a weather needs, early and in small pieces (see _build_rain), so the first drops do not freeze the game.
func _prewarm(id: String) -> void:
	for c in CONDITIONS:
		if c["id"] == id:
			if float(c["rain"]) > 0.0:
				_build_rain()
				_start_basin_bake()
			if float(c["snow"]) > 0.0:
				_build_snow()
			if (float(c["rain"]) > 0.0 or float(c["snow"]) > 0.0) and TestSwitches.is_on("puddles"):
				_ensure_surface_mat()


func set_intensity(v: float) -> void:
	intensity = clampf(v, 0.0, 1.0)
	changed.emit()
	if is_inside_tree():
		get_tree().call_group("lan_net", "world_changed")


## 0..1 sets the base wind by hand; a negative value gives control back to the weather (each condition has its own wind).
func set_wind(v: float) -> void:
	_wind_override = clampf(v, 0.0, 1.0) if v >= 0.0 else -1.0
	changed.emit()
	if is_inside_tree():
		get_tree().call_group("lan_net", "world_changed")


## Current wind strength 0..1 including gusts (for trees, particles, sounds ...).
func wind_strength() -> float:
	return wind


func condition_info() -> Dictionary:
	return _target


func condition_list() -> Array:
	return CONDITIONS.duplicate()


## 0..1 progress of the 20 s preparation before rain (0 = none / over, 1 = rain is about to start). For clouds, sounds ...
func pre_rain_progress() -> float:
	return clampf(1.0 - _pre_left / PRE_RAIN, 0.0, 1.0) if _pre_left > 0.0 else 0.0


func is_preparing_rain() -> bool:
	return _pre_left > 0.0


## 0..1 how far the storm clouds have gathered (rises during the 20 s before rain, stays up while it rains).
func storm_amount() -> float:
	return _storm


## Current real-fog amount 0..1.
func mist_amount() -> float:
	return _mist


func is_raining() -> bool:
	return _rain > 0.04


func is_snowing() -> bool:
	return _snow > 0.04


func wetness() -> float:
	return _wet


func snow_cover() -> float:
	return _snow_ground


# ------------------------------------------------------------------ world lookups
func _declare_global(global_name: StringName) -> void:
	# RenderingServer.global_shader_parameter_get() is editor-only: look the declaration up in the project settings instead
	if not ProjectSettings.has_setting("shader_globals/" + String(global_name)):
		RenderingServer.global_shader_parameter_add(global_name, RenderingServer.GLOBAL_VAR_TYPE_FLOAT, 0.0)


var _find_world_at := 0   # throttle: retry the lookups every 0.5s while something is still missing

func _find_world() -> void:
	if _env != null and _player != null and is_instance_valid(_player) and _map != null and is_instance_valid(_map):
		return
	var now: int = Time.get_ticks_msec()
	if now < _find_world_at:
		return
	_find_world_at = now + 500
	if _env == null:
		var we := GS.find_first(get_tree(), "WorldEnvironment") as WorldEnvironment
		if we != null:
			_env = we.environment
	if _player == null or not is_instance_valid(_player):
		var p: Array[Node] = get_tree().get_nodes_in_group("player")
		_player = p[0] as Node3D if not p.is_empty() else null
	if _map == null or not is_instance_valid(_map):
		var root: Node = get_parent()
		_map = root.get_node_or_null("Map") if root != null else null


func _camera() -> Camera3D:
	return get_viewport().get_camera_3d()


func _quality() -> int:
	return clampi(int(GS.get_value("mesh_detail")), 0, 3)


# ------------------------------------------------------------------ build: rain
func _build_rain() -> void:
	if _building_rain or (_drops != null and not _splashes.is_empty()):
		_try_rain_audio()
		return
	_crumb("build rain: start")
	_building_rain = true   # one piece per frame: the particles, then the splash rings, then the sound, then the shader
	if _drops == null:
		_drops = GPUParticles3D.new()
		_drops.name = "RainDrops"
		_drops.local_coords = false
		_drops.lifetime = (RAIN_HEIGHT + 2.5) / DROP_SPEED
		_drops.preprocess = _drops.lifetime
		_drops.visibility_aabb = AABB(Vector3(-RAIN_AREA - 6.0, -RAIN_HEIGHT - 12.0, -RAIN_AREA - 6.0), Vector3((RAIN_AREA + 6.0) * 2.0, RAIN_HEIGHT + 18.0, (RAIN_AREA + 6.0) * 2.0))
		_drops.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_drops.draw_pass_1 = _make_drop_mesh()
		_drops.process_material = _make_drop_material()
		_drops.amount = ([2000, 2700, 3400, 4200] if GS.is_weak_gpu() else [3600, 5000, 6800, 9000])[_quality()]   # denser rain (was 900..4000, then 1300..6200)
		_drops.amount_ratio = 0.0
		_drops.visible = false
		_drops.emitting = true
		add_child(_drops)
	_crumb("build rain: particles ready")
	await get_tree().process_frame
	if _splashes.is_empty():
		_build_splashes()
	_crumb("build rain: splashes ready")
	await get_tree().process_frame
	_try_rain_audio()   # the recorded rain loop (assets/sfx/rain_loop.ogg)
	await get_tree().process_frame
	if TestSwitches.is_on("puddles"):   # puddles off (the default on weak GPUs): the heavy puddle shader is not compiled when rain starts
		_crumb("build rain: compiling surface shader")
		await _warm_surface_shader()
	_crumb("build rain: done")
	_building_rain = false


## Compiles the puddle / snow shader before the first wet mesh needs it (a tiny quad in front of the camera for two frames).
func _warm_surface_shader() -> void:
	_ensure_surface_mat()
	var cam: Camera3D = _camera()
	if _surface_mat == null or cam == null:
		return
	var q := MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(0.02, 0.02)
	q.mesh = qm
	q.material_override = _surface_mat
	q.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	cam.add_child(q)
	q.position = Vector3(0.0, 0.0, -1.0)
	await get_tree().process_frame
	await get_tree().process_frame
	if is_instance_valid(q):
		q.queue_free()


func _ensure_surface_mat() -> void:
	if _surface_mat != null:
		return
	var shader := Shader.new()
	shader.code = SURFACE_SHADER.code # built from source after the global uniforms are declared
	_surface_mat = ShaderMaterial.new()
	_surface_mat.shader = shader
	_surface_mat.render_priority = -10
	_apply_basin()
	_apply_snow_mask()


## Builds the basin map (world/PuddleMap.gd) once, in small pieces, as soon as rain is coming; then gives it to the ground material.
func _start_basin_bake() -> void:
	if not TestSwitches.is_on("puddles") or false:
		return
	if PuddleMapS.ready and PuddleMapS.is_stale(get_tree()):
		PuddleMapS.reset()   # another map was loaded: the old basins do not fit
	while PuddleMapS.baking:   # مدير الخبز شغال عليها: ننتظره ثم نطبّق
		await get_tree().process_frame
	if PuddleMapS.ready or PuddleMapS.failed:
		_apply_basin()
		return
	_crumb("basin map: start")
	await PuddleMapS.bake(get_tree())
	_crumb("basin map: done (ready = " + str(PuddleMapS.ready) + ")")
	_apply_basin()


## Builds the snow mask (world/SnowMask.gd) once, in small pieces, as soon as snow is coming; then gives it to the ground material.
func _start_snow_mask_bake() -> void:
	if not TestSwitches.is_on("puddles") or false:
		return
	if SnowMaskS.ready and SnowMaskS.is_stale(get_tree()):
		SnowMaskS.reset()   # another map was loaded: the old mask does not fit
	while SnowMaskS.baking:   # مدير الخبز شغال عليها: ننتظره ثم نطبّق
		await get_tree().process_frame
	if SnowMaskS.ready or SnowMaskS.failed:
		_apply_snow_mask()
		return
	_crumb("snow mask: start")
	await SnowMaskS.bake(get_tree())
	_crumb("snow mask: done (ready = " + str(SnowMaskS.ready) + ")")
	_apply_snow_mask()


func _apply_snow_mask() -> void:
	if _surface_mat == null or not SnowMaskS.ready or SnowMaskS.tex == null:
		return
	_surface_mat.set_shader_parameter("snow_tex", SnowMaskS.tex)
	_surface_mat.set_shader_parameter("snow_tex_n", SnowMaskS.tex)
	_surface_mat.set_shader_parameter("snow_rect", Vector4(SnowMaskS.rx0, SnowMaskS.rz0, 1.0 / SnowMaskS.cell, 0.0))
	_surface_mat.set_shader_parameter("snow_size", Vector2(float(SnowMaskS.gw), float(SnowMaskS.gh)))
	_surface_mat.set_shader_parameter("snow_on", 1.0)


## Splash rings in the puddles (wheels / feet that enter water): `rings` = x, z, age (s), power per ring (see world/WaterEffects.gd). Drawn by the ground shader.
func set_puddle_rings(rings: PackedVector4Array, n: int) -> void:
	if _surface_mat == null:
		return
	_surface_mat.set_shader_parameter("pd_a", rings)
	_surface_mat.set_shader_parameter("pd_count", n)


func _apply_basin() -> void:
	if _surface_mat == null or not PuddleMapS.ready or PuddleMapS.tex == null:
		return
	_surface_mat.set_shader_parameter("basin_tex", PuddleMapS.tex)
	_surface_mat.set_shader_parameter("basin_tex_n", PuddleMapS.tex)
	_surface_mat.set_shader_parameter("basin_rect", Vector4(PuddleMapS.rx0, PuddleMapS.rz0, 1.0 / PuddleMapS.cell, 0.0))
	_surface_mat.set_shader_parameter("basin_size", Vector2(float(PuddleMapS.gw), float(PuddleMapS.gh)))
	_surface_mat.set_shader_parameter("basin_on", 1.0)


## The rain sound is the recorded loop assets/sfx/rain_loop.ogg (97 s, cross-faded so it loops without a click). One player: the
## volume follows the rain amount (light rain quiet, downpour loud). The player starts playing silently (-80 dB) as soon as it exists,
## so turning the sound on later only changes the volume.
const RAIN_LOOP_PATH := "res://assets/sfx/rain_loop.ogg"

func _try_rain_audio() -> void:
	if _rain_audio != null:
		return
	var st := load(RAIN_LOOP_PATH) as AudioStream
	if st == null:
		push_warning("WeatherController: cannot load " + RAIN_LOOP_PATH)
		return
	if "loop" in st:
		st.set("loop", true)
	_crumb("rain audio: creating player")
	_rain_audio = _make_player("RainSound", st)
	_rain_audio.play()
	_crumb("rain audio: player playing (silent)")


func _make_player(player_name: String, stream: AudioStream) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.name = player_name
	p.stream = stream
	p.volume_db = -80.0
	p.bus = "SFX" if AudioServer.get_bus_index("SFX") != -1 else "Master"
	add_child(p)
	return p


func _make_drop_mesh() -> Mesh:
	# A thin streak that fades at both ends. Two crossed quads (so it is visible from every side); the particle system turns
	# the mesh's Y axis along the drop's velocity (particle_flag_align_y), so slanted rain is drawn slanted.
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.35, 0.8, 1.0])
	grad.colors = PackedColorArray([Color(1, 1, 1, 0.0), Color(1, 1, 1, 0.85), Color(1, 1, 1, 0.55), Color(1, 1, 1, 0.0)])
	var tex := GradientTexture2D.new()
	tex.gradient = grad
	tex.fill = GradientTexture2D.FILL_LINEAR
	tex.fill_from = Vector2(0.5, 0.0)
	tex.fill_to = Vector2(0.5, 1.0)
	tex.width = 8
	tex.height = 64
	_drop_mat = StandardMaterial3D.new()
	_drop_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_drop_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_drop_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_drop_mat.albedo_texture = tex
	_drop_mat.albedo_color = Color(0.62, 0.68, 0.76, 0.30)
	var half_w: float = 0.009   # slightly thicker streaks
	var half_h: float = 0.36
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_material(_drop_mat)
	for quad in range(2):
		var corners: Array[Vector3] = []
		if quad == 0:
			corners = [Vector3(-half_w, half_h, 0.0), Vector3(half_w, half_h, 0.0), Vector3(half_w, -half_h, 0.0), Vector3(-half_w, -half_h, 0.0)]
		else:
			corners = [Vector3(0.0, half_h, -half_w), Vector3(0.0, half_h, half_w), Vector3(0.0, -half_h, half_w), Vector3(0.0, -half_h, -half_w)]
		var uvs: Array[Vector2] = [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]
		for idx in [0, 1, 2, 0, 2, 3]:
			st.set_normal(Vector3.BACK)
			st.set_uv(uvs[idx])
			st.add_vertex(corners[idx])
	return st.commit()


func _make_drop_material() -> ParticleProcessMaterial:
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(RAIN_AREA, 0.4, RAIN_AREA)
	pm.direction = Vector3(0.2, -1.0, 0.06).normalized()
	pm.spread = 9.0 # every drop leaves at a slightly different angle: the rain is not a curtain of parallel lines
	pm.particle_flag_align_y = true
	pm.initial_velocity_min = DROP_SPEED * 0.82
	pm.initial_velocity_max = DROP_SPEED * 1.15
	pm.gravity = Vector3.ZERO # drops fall at a steady speed (terminal velocity), they do not accelerate
	pm.scale_min = 0.8
	pm.scale_max = 1.2
	pm.collision_mode = ParticleProcessMaterial.COLLISION_HIDE_ON_CONTACT   # drops vanish on a car's roof / body (see _update_car_shield): none inside the cabin
	return pm


func _build_splashes() -> void:
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.55, 0.8, 1.0])
	grad.colors = PackedColorArray([Color(1, 1, 1, 0.0), Color(1, 1, 1, 0.0), Color(1, 1, 1, 0.9), Color(1, 1, 1, 0.0)])
	var tex := GradientTexture2D.new()
	tex.gradient = grad
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	tex.width = 64
	tex.height = 64
	var plane := PlaneMesh.new() # faces up
	plane.size = Vector2(1.0, 1.0)
	for i in range(SPLASH_POOL):
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		m.albedo_texture = tex
		m.albedo_color = Color(0.86, 0.92, 1.0, 0.0)
		m.render_priority = 12 # always drawn after the wet-ground overlay
		var mi := MeshInstance3D.new()
		mi.mesh = plane
		mi.material_override = m
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visible = false
		mi.top_level = true
		add_child(mi)
		_splashes.append(mi)
		_splash_mats.append(m)
		_splash_age.append(SPLASH_LIFE)


# ------------------------------------------------------------------ build: snow
func _build_snow() -> void:
	if _flakes == null:
		_flakes = GPUParticles3D.new()
		_flakes.name = "SnowFlakes"
		_flakes.local_coords = false
		_flakes.lifetime = 5.0   # flakes fall ~2.8 m/s: 5 s is enough to cross the whole column, none lingers
		_flakes.preprocess = _flakes.lifetime
		_flakes.visibility_aabb = AABB(Vector3(-SNOW_AREA - 4.0, -14.0, -SNOW_AREA - 4.0), Vector3((SNOW_AREA + 4.0) * 2.0, SNOW_HEIGHT + 20.0, (SNOW_AREA + 4.0) * 2.0))
		_flakes.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_flakes.draw_pass_1 = _make_flake_mesh()
		_flakes.process_material = _make_flake_material()
		_flakes.amount = [500, 800, 1200, 1600][_quality()]
		_flakes.amount_ratio = 0.0
		_flakes.emitting = true
		add_child(_flakes)
	if _foot_meshes.is_empty():
		_build_footprints()
	if _tracks == null:
		_tracks = SnowTracksS.new()
		_tracks.name = "SnowTracks"
		_tracks.set("wc", self)
		add_child(_tracks)
	_start_snow_mask_bake()


func _make_flake_mesh() -> Mesh:
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
	grad.colors = PackedColorArray([Color(1, 1, 1, 1.0), Color(1, 1, 1, 0.8), Color(1, 1, 1, 0.0)])
	grad.interpolation_color_space = Gradient.GRADIENT_COLOR_SPACE_SRGB
	var tex := GradientTexture2D.new()
	tex.gradient = grad
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	tex.width = 32
	tex.height = 32
	_flake_mat = StandardMaterial3D.new()
	_flake_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_flake_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_flake_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_flake_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	_flake_mat.billboard_keep_scale = true
	_flake_mat.vertex_color_use_as_albedo = true
	_flake_mat.disable_receive_shadows = true
	_flake_mat.fixed_size = false
	_flake_mat.albedo_texture = tex
	_flake_mat.albedo_color = Color(1, 1, 1, 0.95)
	var q := QuadMesh.new()
	q.size = Vector2(0.12, 0.12)
	q.material = _flake_mat
	return q


func _make_flake_material() -> ParticleProcessMaterial:
	var pm := ParticleProcessMaterial.new()
	# flakes are born all over the column around the camera (not only at the top), so snowfall is there from the first seconds
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(SNOW_AREA, (SNOW_HEIGHT + 2.0) * 0.5, SNOW_AREA)
	pm.direction = Vector3(0.05, -1.0, 0.0)
	pm.spread = 14.0
	pm.initial_velocity_min = 2.3
	pm.initial_velocity_max = 3.3   # clearly FALLING (was 0.8-1.7 + strong swirl = flakes hung in the air)
	pm.gravity = Vector3.ZERO
	pm.scale_min = 0.45
	pm.scale_max = 1.7
	# the swirl: flakes drift left / right / back and forth instead of falling in straight lines
	pm.turbulence_enabled = false   # very heavy on phone GPUs
	pm.turbulence_noise_strength = 1.0
	pm.turbulence_noise_scale = 2.0
	pm.turbulence_noise_speed = Vector3(0.0, 0.25, 0.0)
	pm.turbulence_influence_min = 0.02
	pm.turbulence_influence_max = 0.05
	# fade in at birth and out at the end of life: flakes never pop in or out of the air
	var fade := Gradient.new()
	fade.offsets = PackedFloat32Array([0.0, 0.08, 0.85, 1.0])
	fade.colors = PackedColorArray([Color(1, 1, 1, 0.0), Color(1, 1, 1, 1.0), Color(1, 1, 1, 1.0), Color(1, 1, 1, 0.0)])
	var fade_tex := GradientTexture1D.new()
	fade_tex.gradient = fade
	pm.color_ramp = fade_tex
	return pm


# ------------------------------------------------------------------ build: footprints
func _build_footprints() -> void:
	var tex: ImageTexture = _make_footprint_texture()
	var plane := PlaneMesh.new()
	plane.size = Vector2(0.15, 0.32)
	for i in range(FOOT_POOL):
		var m := StandardMaterial3D.new()
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		m.albedo_texture = tex
		m.albedo_color = Color(1, 1, 1, 0.0)
		m.roughness = 1.0
		m.render_priority = 10 # after the snow overlay (-10), so the print is never hidden by the snow layer
		var mi := MeshInstance3D.new()
		mi.mesh = plane
		mi.material_override = m
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visible = false
		mi.top_level = true
		add_child(mi)
		_foot_meshes.append(mi)
		_foot_mats.append(m)
		_foot_age.append(1.0e6)


## A shoe sole (toe at the top of the image, heel at the bottom): ball + toes, a narrow arch, a heel.
func _make_footprint_texture() -> ImageTexture:
	var w: int = 32
	var h: int = 64
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in range(h):
		for x in range(w):
			var p := Vector2((float(x) + 0.5) / float(w), (float(y) + 0.5) / float(h))
			var d1: float = ((p - Vector2(0.50, 0.27)) / Vector2(0.40, 0.25)).length()
			var d2: float = ((p - Vector2(0.50, 0.55)) / Vector2(0.20, 0.15)).length()
			var d3: float = ((p - Vector2(0.50, 0.82)) / Vector2(0.28, 0.15)).length()
			var d: float = minf(d1, minf(d2, d3))
			var a: float = 1.0 - smoothstep(0.78, 1.0, d)
			# a few tread lines
			var tread: float = 0.86 + 0.14 * sin(float(y) * 0.9)
			img.set_pixel(x, y, Color(0.50, 0.58, 0.72, a * 0.9 * tread))
	return SafeTex.from_image(img)


# ------------------------------------------------------------------ build: sounds
func _build_wind() -> void:
	# Real wind = noise whose brightness AND volume rise together with the wind speed. A dedicated bus with a low-pass filter
	# gives that: its cutoff follows the wind (dull rumble in a breeze, rushing hiss in a gust). No pitch shifting.
	var bus_index: int = AudioServer.get_bus_index("Weather")
	if bus_index == -1:
		AudioServer.add_bus()
		bus_index = AudioServer.bus_count - 1
		AudioServer.set_bus_name(bus_index, "Weather")
		if AudioServer.get_bus_index("SFX") != -1:
			AudioServer.set_bus_send(bus_index, "SFX")
		_wind_filter = AudioEffectLowPassFilter.new()
		_wind_filter.cutoff_hz = 400.0
		AudioServer.add_bus_effect(bus_index, _wind_filter)
	else:
		for i in range(AudioServer.get_bus_effect_count(bus_index)):
			var fx := AudioServer.get_bus_effect(bus_index, i) as AudioEffectLowPassFilter
			if fx != null:
				_wind_filter = fx
	_wind_audio = _make_player("WindSound", _make_wind_loop())
	_wind_audio.bus = "Weather"
	_wind_audio.play()


## 3 s of soft, slightly pink noise (two low-pass stages mixed with a little white), looped without a click.
func _make_wind_loop() -> AudioStreamWAV:
	var rate: int = 16000
	var n: int = rate * 3
	var fade: int = 2400
	var rng := RandomNumberGenerator.new()
	rng.seed = 31
	var raw := PackedFloat32Array()
	raw.resize(n + fade)
	var l1: float = 0.0
	var l2: float = 0.0
	var peak: float = 0.0001
	for i in range(n + fade):
		var white: float = rng.randf_range(-1.0, 1.0)
		l1 = lerpf(l1, white, 0.35)
		l2 = lerpf(l2, white, 0.04)
		var v: float = l1 * 0.55 + l2 * 2.2 + white * 0.12
		raw[i] = v
		peak = maxf(peak, absf(v))
	var gain: float = 0.9 / peak
	var bytes := PackedByteArray()
	bytes.resize(n * 2)
	for i in range(n):
		var v: float = raw[i]
		if i < fade:
			var t: float = float(i) / float(fade)
			v = raw[i] * sin(t * PI * 0.5) + raw[i + n] * cos(t * PI * 0.5)
		bytes.encode_s16(i * 2, int(clampf(v * gain, -1.0, 1.0) * 26000.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = rate
	wav.stereo = false
	wav.data = bytes
	wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
	wav.loop_begin = 0
	wav.loop_end = n
	return wav


# ------------------------------------------------------------------ per frame
var _look_timer: float = 0.0
var _audio_timer: float = 0.0


func _process(delta: float) -> void:
	# FPS team map only: the weather is always clear (the phone / LAN sync cannot change it there)
	if false and condition != "clear":
		set_condition("clear")
	_time += delta
	_find_world()
	var cam: Camera3D = _camera()

	# ---- everything fades toward the current condition (about 5 s)
	var step: float = delta / maxf(_ramp, 1.0)
	var k_int: float = 0.5 + 0.5 * intensity
	_pre_left = maxf(_pre_left - delta, 0.0)
	var pre: bool = _pre_left > 0.0
	var rain_t: float = float(_target["rain"]) * k_int if float(_target["rain"]) > 0.0 and not pre else 0.0
	var snow_t: float = float(_target["snow"]) * k_int if float(_target["snow"]) > 0.0 else 0.0
	_rain = move_toward(_rain, rain_t, step)
	_snow = move_toward(_snow, snow_t, step)
	var look_step: float = delta / (PRE_RAIN if pre else maxf(_ramp, 1.0))   # during the preparation the look (grey sky, fog) changes in 20 s
	_gray = move_toward(_gray, float(_target["gray"]), look_step)
	_mist = move_toward(_mist, float(_target["mist"]), look_step)
	_storm = move_toward(_storm, float(_target["storm"]), look_step)
	_fog = lerpf(0.0, FOG_DENSITY_MAX, pow(_mist, 1.15))   # fog density follows the mist amount (a thin haze first, dense later)
	var base_wind: float = _wind_override if _wind_override >= 0.0 else float(_target["wind"])
	_wind_base = move_toward(_wind_base, base_wind, delta / 4.0)

	_dark = move_toward(_dark, float(_target["dark"]), look_step)
	var clouds_t: float = float(_target["clouds"])
	if condition == "clear":
		clouds_t = lerpf(0.15, clouds_t, intensity)
	_clouds_k = move_toward(_clouds_k, clouds_t, look_step)
	_dense = move_toward(_dense, float(_target.get("dense", 0.0)), look_step)
	_bolts = move_toward(_bolts, float(_target["bolts"]) if not pre else 0.0, look_step * 9.0)

	_update_wind(delta)
	_update_lightning(delta)
	_update_ground(delta)
	_look_timer -= delta
	if _look_timer <= 0.0:
		_look_timer = 0.05 # the weather fades over ~5 s: 20 updates a second are invisible steps
		_update_look()

	_slow_timer -= delta
	if _slow_timer <= 0.0:
		_slow_timer = 0.25
		_update_slow()
		_auto_tick()
	_update_cover(delta)
	_update_car_shield(delta)

	if _drops != null:
		if cam != null:
			_drops.global_position = cam.global_position + Vector3(0.0, RAIN_HEIGHT, 0.0)
		var open: float = 1.0 - 0.9 * _covered
		var drops_on: bool = TestSwitches.is_on("rain_drops")
		_drops.amount_ratio = clampf(_rain * open, 0.0, 1.0) if drops_on else 0.0
		_drops.visible = _rain > 0.01 and drops_on
	if _flakes != null:
		if cam != null:
			_flakes.global_position = cam.global_position + Vector3(0.0, (SNOW_HEIGHT - 2.0) * 0.5, 0.0) # the column spans 2 m below the camera to SNOW_HEIGHT above
		_flakes.amount_ratio = clampf(_snow * (1.0 - 0.9 * _covered), 0.0, 1.0)
		_flakes.visible = _snow > 0.01

	_audio_timer -= delta
	if _audio_timer <= 0.0:
		_audio_timer = 0.05
		_update_audio()
	_update_splashes(delta)
	_update_footprints(delta)


## Wind = slowly changing base + gusts (smooth noise; the strong gusts are rarer and sharper).
func _update_wind(delta: float) -> void:
	var n: float = _gust_noise.get_noise_1d(_time)               # about -0.7 .. 0.7
	var g: float = smoothstep(-0.45, 0.60, n)
	_gust = lerpf(_gust, g, 1.0 - exp(-3.0 * delta))
	wind = clampf(_wind_base + _gust * 0.38 + pow(_gust, 3.0) * 0.24, 0.0, 1.0)


## Wet ground and snow cover: they build up slowly while it rains / snows and fade slowly afterwards.
func _update_ground(delta: float) -> void:
	if _rain > 0.04:
		var wet_target: float = clampf(0.45 + _rain * 0.55, 0.0, 1.0)
		_wet = move_toward(_wet, wet_target, delta / lerpf(40.0, 14.0, _rain))
	else:
		_wet = move_toward(_wet, 0.0, delta / (12.0 if _snow > 0.04 else 480.0)) # puddles stay for minutes (about 8) and shrink slowly; snow covers them fast
	if _snow > 0.12:
		_snow_ground = move_toward(_snow_ground, clampf(0.35 + _snow * 0.65, 0.0, 1.0), delta / 45.0) # builds up slowly while flakes are really falling
	else:
		_snow_ground = move_toward(_snow_ground, 0.0, delta / (18.0 if _rain > 0.04 else 120.0)) # melts; faster under rain

	if absf(_wet - _wet_sent) > 0.002:
		_wet_sent = _wet
		RenderingServer.global_shader_parameter_set(&"weather_wet", _wet)
	if absf(_snow_ground - _snow_sent) > 0.002:
		_snow_sent = _snow_ground
		RenderingServer.global_shader_parameter_set(&"weather_snow", _snow_ground)
	if absf(_rain - _rain_sent) > 0.002:
		_rain_sent = _rain
		RenderingServer.global_shader_parameter_set(&"weather_rain", _rain)

	var need: bool = _wet > 0.01 or _snow_ground > 0.01
	if need:
		_overlay_on = true
		_overlay_timer -= delta
		if _overlay_timer <= 0.0:
			var done: bool = _set_overlays(true)
			_overlay_timer = 0.5 if done else 0.04   # follows the camera; a pass runs in slices, 25 times a second
	elif _overlay_on:
		_overlay_timer -= delta
		if _overlay_timer <= 0.0:
			var done_off: bool = _set_overlays(false)
			_overlay_timer = 0.04
			if done_off:
				_overlay_on = false
				var dn: Node = get_tree().get_first_node_in_group("day_night")
				if dn != null and dn.has_method("set_puddle_skyline"):
					dn.call("set_puddle_skyline", false)


## Weather overlay on the meshes NEAR the camera only (it is a second draw pass per mesh: on the whole map it overloads a phone GPU).
## Runs in slices; returns true when a whole pass is finished.
const OVERLAY_SLICE: int = 60
const OVERLAY_NEAR: float = 60.0
const OVERLAY_FAR: float = 75.0
## Weak phone GPUs (Mali-G5x / G6x): the overlay is a SECOND draw pass with a heavy shader, so it is kept small: only meshes close to the
## camera, a hard cap on how many carry it at once, small slices, and nothing before the rain has really started (the first seconds of a
## rain already compile the rain, splash and puddle shaders and switch the haze on: all at once that froze / killed the game).
const OVERLAY_NEAR_WEAK: float = 45.0
const OVERLAY_FAR_WEAK: float = 62.0
const OVERLAY_SLICE_WEAK: int = 25
const OVERLAY_CAP_WEAK: int = 320
const OVERLAY_START_RAIN_WEAK: float = 0.18
var _ovl_count: int = 0
var _ovl_list: Array = []
var _ovl_index: int = 0
var _ovl_mode: bool = false

func _set_overlays(on: bool) -> bool:
	if on and not TestSwitches.is_on("puddles"):
		on = false   # switched off in the pause menu (weak GPUs start with it off): take the overlay away again
		if _ovl_count == 0 and _ovl_list.is_empty():
			return true
	_find_world()
	if _map == null or not is_instance_valid(_map):
		return true
	var weak: bool = GS.is_weak_gpu()
	if on:
		_ensure_surface_mat()
	if _surface_mat == null:
		return true
	if _ovl_list.is_empty() or _ovl_mode != on:
		_ovl_mode = on
		_ovl_index = 0
		_ovl_list = _map.find_children("*", "MeshInstance3D", true, false)
		_ovl_list.append_array(_map.find_children("*", "MultiMeshInstance3D", true, false))
		for extra in get_tree().get_nodes_in_group("snow_receiver"):
			if extra is GeometryInstance3D:
				_ovl_list.append(extra)
	var cam: Camera3D = _camera()
	var near_d: float = OVERLAY_NEAR_WEAK if weak else OVERLAY_NEAR
	var far_d: float = OVERLAY_FAR_WEAK if weak else OVERLAY_FAR
	var last: int = mini(_ovl_index + (OVERLAY_SLICE_WEAK if weak else OVERLAY_SLICE), _ovl_list.size())
	while _ovl_index < last:
		var node: Variant = _ovl_list[_ovl_index] # untyped: it may have been freed since the pass began
		_ovl_index += 1
		if not is_instance_valid(node):
			continue
		var gi := node as GeometryInstance3D
		if gi == null or gi.has_meta("no_weather_overlay"): # the sea is not ground
			continue
		if gi is MeshInstance3D and (gi as MeshInstance3D).mesh == null:
			continue
		var has: bool = gi.material_overlay == _surface_mat
		if not on:
			if has:
				gi.material_overlay = null
				_ovl_count = maxi(_ovl_count - 1, 0)
			continue
		var box: AABB = gi.global_transform * gi.get_aabb()
		if cam == null or box.grow(near_d).has_point(cam.global_position):
			if gi.material_overlay == null:
				if weak and (_ovl_count >= OVERLAY_CAP_WEAK or maxf(box.size.x, box.size.z) > 220.0):
					continue   # weak GPU: no more than the cap, and never the huge merged meshes (a whole city block of triangles drawn twice)
				gi.material_overlay = _surface_mat
				_ovl_count += 1
		elif has and not box.grow(far_d).has_point(cam.global_position):
			gi.material_overlay = null
			_ovl_count = maxi(_ovl_count - 1, 0)
	if _ovl_index < _ovl_list.size():
		return false
	_ovl_list.clear()
	if not on:
		_ovl_count = 0
	return true


func _update_look() -> void:
	var dn: Node = get_tree().get_first_node_in_group("day_night")
	if dn != null and dn.has_method("set_weather_look"):
		dn.call("set_cloud_density", _dense)
		dn.call("set_weather_look", _gray, _flash, _fog, _mist, _storm, _dark, _clouds_k)
	# the haze only shows when fog is on: bad weather turns it on by itself and gives control back to the settings afterwards
	if _env != null:
		if _fog > 0.001 and TestSwitches.is_on("rain_fog"):   # weak GPU: starts off, switching the environment fog on rebuilds every shader at once
			if not _env.fog_enabled:
				_crumb("fog forced on")
			_env.fog_enabled = true
			_fog_forced = true
		elif _fog_forced:
			_env.fog_enabled = bool(GS.get_value("fog"))
			_fog_forced = false


# ------------------------------------------------------------------ lightning and thunder
func _update_lightning(delta: float) -> void:
	if _bolts > 0.05:
		if _thunder_streams.size() < 3:   # sounds are generated once, one per frame (no long freeze)
			_build_thunder()
		_bolt_wait -= delta * _bolts / 60.0 * 8.0
		if _bolt_wait <= 0.0:
			_bolt_wait = randf_range(3.0, 13.0)
			_strike()
	if _flash_t >= 0.0:
		_flash_t += delta
		var k: float = 0.0
		for pulse in [[0.0, 1.0], [0.11, 0.55], [0.26, 0.85]]:   # a real strike flickers
			if _flash_t >= pulse[0]:
				k = maxf(k, pulse[1] * exp(-(_flash_t - pulse[0]) / 0.055))
		_flash = k * _flash_amp
		if _flash_t > 0.6:
			_flash_t = -1.0
			_flash = 0.0
		var dn: Node = get_tree().get_first_node_in_group("day_night")
		if dn != null:
			dn.call("lightning_glow", _flash)
		_update_look()   # every frame while it flashes
	for i in range(_thunder_queue.size() - 1, -1, -1):
		var q: Array = _thunder_queue[i]
		q[0] -= delta
		if q[0] <= 0.0:
			_play_thunder(q[1])
			_thunder_queue.remove_at(i)


func _strike() -> void:
	var cam: Camera3D = _camera()
	if cam == null:
		return
	var dist: float = lerpf(350.0, 3800.0, pow(randf(), 0.8))
	var ang: float = randf() * TAU
	if randf() < 0.6:   # more often where the player is looking
		var f: Vector3 = -cam.global_transform.basis.z
		ang = atan2(f.z, f.x) + randf_range(-0.7, 0.7)
	var foot: Vector3 = Vector3(cam.global_position.x + cos(ang) * dist, 0.0, cam.global_position.z + sin(ang) * dist)
	_flash_amp = lerpf(1.3, 0.45, clampf(dist / 3800.0, 0.0, 1.0))
	_flash_t = 0.0
	_thunder_queue.append([dist / 343.0, dist])   # light first, the sound later
	var dn: Node = get_tree().get_first_node_in_group("day_night")
	if dn != null:
		dn.call("lightning_at", foot + Vector3(0.0, 1000.0, 0.0))


## Thunder is generated: a sharp crack (near strikes) followed by a long uneven rumble of low noise.
func _build_thunder() -> void:
	var rate: int = 11025
	var n: int = rate * 6
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 101 + _thunder_streams.size() * 57
	var crack: float = [1.0, 0.35, 0.0][_thunder_streams.size()]   # near, middle, far
	var data: PackedByteArray = PackedByteArray()
	data.resize(n * 2)
	var low: float = 0.0
	var lower: float = 0.0
	var roll: float = 1.0
	var roll_to: float = 1.0
	for i in n:
		var t: float = float(i) / rate
		var white: float = rng.randf_range(-1.0, 1.0)
		low += (white - low) * 0.09
		lower += (low - lower) * 0.05
		if i % 1800 == 0:
			roll_to = rng.randf_range(0.25, 1.4)
		roll += (roll_to - roll) * 0.002
		var env: float = minf(t / (0.02 + (1.0 - crack) * 0.5), 1.0) * exp(-t / 1.9) * (1.0 - t / 6.0)
		var v: float = lower * 5.5 * roll * env + white * crack * 0.8 * exp(-t / 0.12) + low * crack * 1.6 * exp(-t / 0.5)
		data.encode_s16(i * 2, int(clampf(v, -1.0, 1.0) * 30000.0))
	var wav: AudioStreamWAV = AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = rate
	wav.data = data
	_thunder_streams.append(wav)


func _play_thunder(dist: float) -> void:
	if _thunder_streams.is_empty():
		return
	if _thunder_players.size() < 3:
		var np: AudioStreamPlayer = AudioStreamPlayer.new()
		np.bus = "SFX" if AudioServer.get_bus_index("SFX") != -1 else "Master"
		add_child(np)
		_thunder_players.append(np)
	var p: AudioStreamPlayer = _thunder_players[_thunder_next % _thunder_players.size()]
	_thunder_next += 1
	var i: int = 0 if dist < 900.0 else (1 if dist < 2200.0 else 2)
	p.stream = _thunder_streams[mini(i, _thunder_streams.size() - 1)]
	p.pitch_scale = randf_range(0.85, 1.12)
	p.volume_db = linear_to_db(lerpf(1.4, 0.45, clampf(dist / 3800.0, 0.0, 1.0)) * (1.0 - 0.5 * _covered))
	p.play()


## 4 times a second: things that do not need to be exact every frame.
func _update_slow() -> void:
	var dn: Node = get_tree().get_first_node_in_group("day_night")
	_light_level = 1.0
	if dn != null and dn.has_method("sun_direction"):
		var sy: float = (dn.call("sun_direction") as Vector3).y
		_light_level = lerpf(0.30, 1.0, smoothstep(-0.12, 0.30, sy))
	if _drops != null and _rain_audio == null:
		_try_rain_audio()
	if _drops != null:
		var pm := _drops.process_material as ParticleProcessMaterial
		if pm != null:
			# the wind (gusts included) slants the rain; a downpour has longer, thicker streaks
			var sway: float = _gust_noise.get_noise_1d(_time * 0.6 + 40.0) # slow change of the angle
			pm.direction = Vector3(0.16 + wind * 0.50 + sway * 0.14, -1.0, 0.05 + wind * 0.16 + sway * 0.08).normalized()
			pm.spread = lerpf(7.0, 12.0, wind)
			pm.scale_min = lerpf(0.8, 1.05, _rain)
			pm.scale_max = lerpf(1.2, 1.55, _rain)
		_drop_mat.albedo_color = Color(0.60 * _light_level, 0.66 * _light_level, 0.74 * _light_level, lerpf(0.26, 0.44, _rain))
	if _flakes != null:
		var fm := _flakes.process_material as ParticleProcessMaterial
		if fm != null:
			fm.direction = Vector3(0.05 + wind * 0.55, -1.0, wind * 0.2).normalized()
		_flake_mat.albedo_color = Color(_light_level, _light_level, minf(_light_level * 1.04, 1.0), 0.95)


var _splash_q: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.new()


## Is something solid above the player's head? (a roof, a tower, a tree trunk ...)
func _update_cover(delta: float) -> void:
	_cover_timer -= delta
	if _cover_timer <= 0.0 and _player != null and is_instance_valid(_player):
		_cover_timer = 0.25
		var from: Vector3 = _player.global_position + Vector3(0.0, 1.7, 0.0)
		var q := PhysicsRayQueryParameters3D.create(from, from + Vector3(0.0, 9.0, 0.0))
		if _player is CollisionObject3D:
			q.exclude = [(_player as CollisionObject3D).get_rid()]
		var hit: Dictionary = _player.get_world_3d().direct_space_state.intersect_ray(q)
		_covered_target = 1.0 if not hit.is_empty() else 0.0
	_covered = lerpf(_covered, _covered_target, 1.0 - exp(-4.0 * delta))


## Rain never enters a car: every nearby car gets an invisible particle-collision box (the drops that touch it disappear), and the
## splash rings are not drawn on a car or inside its cabin (_on_or_in_car).
const SHIELD_DIST: float = 32.0
const SHIELD_MAX: int = 8
var _shield_t: float = 0.0
var _shield: Dictionary = {}     # car instance id -> {"car": Node3D, "box": GPUParticlesCollisionBox3D, "aabb": AABB (car space)}


func _update_car_shield(delta: float) -> void:
	_shield_t -= delta
	if _shield_t > 0.0:
		return
	_shield_t = 0.4
	var cam: Camera3D = _camera()
	if _drops == null or cam == null or _rain < 0.02:
		return
	var cp: Vector3 = cam.global_position
	var near: Array = []
	for c in get_tree().get_nodes_in_group("cars"):
		var n := c as Node3D
		if n == null or not n.is_inside_tree():
			continue
		var d: float = n.global_position.distance_to(cp)
		if d <= SHIELD_DIST:
			near.append([d, n])
	near.sort_custom(func(a, b): return float(a[0]) < float(b[0]))
	var keep: Dictionary = {}
	for k in mini(near.size(), SHIELD_MAX):
		var n: Node3D = near[k][1]
		var id: int = n.get_instance_id()
		keep[id] = true
		if _shield.has(id):
			continue
		var mdl = n.get("_model")
		if not (mdl is Node3D) or not n.has_method("_aabb_of"):
			continue
		var bb: AABB = n.call("_aabb_of", mdl)
		if bb.size.x < 0.5 or bb.size.z < 0.5:
			continue
		bb = bb.grow(0.08)
		var box := GPUParticlesCollisionBox3D.new()
		box.size = bb.size
		box.position = bb.get_center()
		n.add_child(box)
		_shield[id] = {"car": n, "box": box, "aabb": bb}
	for id in _shield.keys():
		var e: Dictionary = _shield[id]
		if not keep.has(id) or not is_instance_valid(e["car"]):
			if is_instance_valid(e["box"]):
				(e["box"] as Node).queue_free()
			_shield.erase(id)


## True if the ray hit belongs to a car (body / roof / floor) or the point lies inside a car's box.
func _on_or_in_car(hit: Dictionary) -> bool:
	var col = hit.get("collider")
	if col is Node:
		var nd: Node = col as Node
		if nd.is_in_group("cars") or nd.is_in_group("traffic_cars") or nd.is_in_group("police_cars"):
			return true
		var par: Node = nd.get_parent()
		if par != null and (par.is_in_group("cars") or par.is_in_group("traffic_cars") or par.is_in_group("police_cars")):
			return true
	var pos: Vector3 = hit["position"]
	for id in _shield.keys():
		var e: Dictionary = _shield[id]
		var car = e["car"]
		if not is_instance_valid(car):
			continue
		var lp: Vector3 = (car as Node3D).global_transform.affine_inverse() * pos
		if (e["aabb"] as AABB).grow(0.25).has_point(lp):
			return true
	return false


func _update_audio() -> void:
	var gate: float = 1.0 - 0.6 * _covered
	# ---- rain: light rain layer + downpour layer, cross-faded by the rain amount
	var rain_lvl: float = clampf(_rain * 2.4, 0.0, 1.0) * lerpf(0.70, 1.0, _rain) * 1.45   # louder rain (can go above 1.0 = up to about +4 dB; a downpour is really loud)
	var snd: float = 1.0 if TestSwitches.is_on("rain_sound") else 0.0
	_set_volume(_rain_audio, rain_lvl * gate * snd)
	# ---- wind: always there. Louder AND brighter the stronger it blows (low-pass cutoff on the "Weather" bus).
	var wgate: float = 1.0 - 0.45 * _covered
	var w: float = wind
	_set_volume(_wind_audio, (0.010 + 0.17 * w * w + 0.025 * _gust) * 0.55 * wgate)
	if _wind_filter != null:
		_wind_filter.cutoff_hz = lerpf(220.0, 1300.0, clampf(w * 1.1, 0.0, 1.0) * (1.0 - 0.5 * _covered))


func _set_volume(p: AudioStreamPlayer, level: float) -> void:
	if p == null:
		return
	if level < 0.002:
		p.volume_db = -80.0
		return
	if p.volume_db <= -79.0:
		_crumb("rain audio: volume up (" + String(p.name) + ")")
	p.volume_db = linear_to_db(clampf(level, 0.002, 2.0))
	if not p.playing:
		p.play()


func _update_splashes(delta: float) -> void:
	if _splashes.is_empty():
		return
	if not TestSwitches.is_on("rain_splash"):
		for mi0 in _splashes:
			(mi0 as MeshInstance3D).visible = false
		return
	# age and fade the rings that are alive
	for i in range(SPLASH_POOL):
		if _splash_age[i] >= SPLASH_LIFE:
			continue
		_splash_age[i] += delta
		var t: float = clampf(_splash_age[i] / SPLASH_LIFE, 0.0, 1.0)
		var mi: MeshInstance3D = _splashes[i]
		if t >= 1.0:
			mi.visible = false
			continue
		var size: float = lerpf(0.10, 0.46, sqrt(t))
		mi.scale = Vector3(size, 1.0, size)
		_splash_mats[i].albedo_color.a = (1.0 - t) * 0.5 * _light_level
	if _rain < 0.04 or _player == null or not is_instance_valid(_player):
		return
	# new rings: random spots on the ground around the player, found with a ray
	_splash_budget += delta * (16.0 + 110.0 * _rain) * (1.0 - 0.85 * _covered)   # more splash rings: the ground is hammered by the rain
	var space: PhysicsDirectSpaceState3D = _player.get_world_3d().direct_space_state
	var excluded: Array[RID] = []
	if _player is CollisionObject3D:
		excluded.append((_player as CollisionObject3D).get_rid())
	var guard: int = 0
	while _splash_budget >= 1.0 and guard < 8:
		_splash_budget -= 1.0
		guard += 1
		var a: float = randf() * TAU
		var r: float = sqrt(randf()) * 11.0
		var base: Vector3 = _player.global_position + Vector3(cos(a) * r, 0.0, sin(a) * r)
		var q := _splash_q   # PERF: one query object for the whole splash loop (up to 8 rays per frame)
		q.from = base + Vector3(0.0, 4.0, 0.0)
		q.to = base + Vector3(0.0, -7.0, 0.0)
		q.exclude = excluded
		var hit: Dictionary = space.intersect_ray(q)
		if hit.is_empty():
			continue
		var normal: Vector3 = hit["normal"]
		if normal.y < 0.6:
			continue # only roughly flat surfaces get rings
		if _on_or_in_car(hit):
			continue # no rings on a car or inside its cabin
		var idx: int = _splash_next
		_splash_next = (_splash_next + 1) % SPLASH_POOL
		var mi: MeshInstance3D = _splashes[idx]
		mi.global_position = (hit["position"] as Vector3) + Vector3(0.0, 0.02, 0.0)
		mi.scale = Vector3(0.1, 1.0, 0.1)
		mi.visible = true
		_splash_age[idx] = 0.0


## Footprints in the snow: one print every stride while the player walks on snow-covered ground. They fade as new snow
## falls / the snow melts. Placed on whatever surface is under the foot (ground, crate, platform), tilted to its slope.
func _update_footprints(delta: float) -> void:
	if _foot_meshes.is_empty():
		return
	# age / fade the existing prints
	var fade_time: float = 150.0 if _snow < 0.04 else 70.0 # heavy snowfall fills them up faster
	var snow_k: float = smoothstep(0.08, 0.35, _snow_ground)
	for i in range(FOOT_POOL):
		var mi: MeshInstance3D = _foot_meshes[i]
		if not mi.visible:
			continue
		_foot_age[i] += delta
		var t: float = _foot_age[i] / fade_time
		if t >= 1.0 or snow_k <= 0.01:
			mi.visible = false
			continue
		_foot_mats[i].albedo_color.a = (1.0 - t * t) * snow_k
	# new prints
	var body := _player as CharacterBody3D
	if body == null or _snow_ground < 0.2 or not body.is_on_floor():
		_step_dist = 0.0
		return
	var speed: float = Vector2(body.velocity.x, body.velocity.z).length()
	if speed < 0.4:
		return
	_step_dist += speed * delta
	var stride: float = clampf(speed * 0.28, 0.5, 1.5)
	if _step_dist < stride:
		return
	_step_dist = 0.0
	_foot_side = -_foot_side
	var dir: Vector3 = Vector3(body.velocity.x, 0.0, body.velocity.z).normalized()
	var right: Vector3 = dir.cross(Vector3.UP).normalized()
	var from: Vector3 = body.global_position + right * (_foot_side * 0.11) + Vector3(0.0, 0.6, 0.0)
	var q := PhysicsRayQueryParameters3D.create(from, from + Vector3(0.0, -1.4, 0.0))
	q.exclude = [body.get_rid()]
	var hit: Dictionary = body.get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return
	var normal: Vector3 = hit["normal"]
	if normal.y < 0.7:
		return
	var hpos: Vector3 = hit["position"]
	if SnowMaskS.allowed_at_y(hpos.x, hpos.y, hpos.z) < 0.5:
		return   # asphalt / grass / a place without snow: no footprint
	var idx: int = _foot_next
	_foot_next = (_foot_next + 1) % FOOT_POOL
	var mi: MeshInstance3D = _foot_meshes[idx]
	var up_push: float = 0.012 + 0.035 * _snow_ground # just above the snow layer (see surface_weather.gdshader)
	var pos: Vector3 = (hit["position"] as Vector3) + normal * up_push
	var foot_basis: Basis = Basis.looking_at(dir, normal) * Basis.from_scale(Vector3(_foot_side, 1.0, 1.0)) # the right foot is the mirror image
	mi.global_transform = Transform3D(foot_basis, pos)
	mi.visible = true
	_foot_age[idx] = 0.0
	_foot_mats[idx].albedo_color = Color(_light_level, _light_level, _light_level, 0.0)
