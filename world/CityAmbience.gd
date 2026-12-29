extends Node
const TreeFind = preload("res://world/TreeFind.gd")
## Nature ambience of the city map: two short seamless OGG loops (assets/ambience/, about 90 KB in all).
##   birds.ogg     daytime only (dawn 5-7 fades in, dusk 18-20 fades out); quieter in rain / snow / strong wind
##   crickets.ogg  night only; none in rain / snow
## No city / traffic sound. Silent in the menu (no player yet), in the FPS team map and in the Mountain Forest (it has its own ForestAmbience).
## A missing file is skipped with a warning (nothing crashes).

const DIR: String = "res://assets/ambience/"
const BIRDS_DB: float = -14.0
const CRICKETS_DB: float = -16.0

var _birds: AudioStreamPlayer
var _crickets: AudioStreamPlayer
var _day: Node
var _wc: Node
var _active: bool = false
var _scan_t: float = 0.0
var _forest_t: float = 0.0
var _forest_c: bool = false
var _tick: float = 0.0
var _birds_k: float = 0.0
var _crickets_k: float = 0.0


func _ready() -> void:
	_birds = _make_loop("Birds", "birds")
	_crickets = _make_loop("Crickets", "crickets")


func _make_loop(node_name: String, file: String) -> AudioStreamPlayer:
	var path: String = DIR + file + ".ogg"
	if not ResourceLoader.exists(path):
		push_warning("CityAmbience: missing " + path)
		return null
	var s := ResourceTrace.load_res(path) as AudioStreamOggVorbis
	if s == null:
		push_warning("CityAmbience: cannot load " + path)
		return null
	s.loop = true
	var p := AudioStreamPlayer.new()
	p.name = node_name
	p.stream = s
	p.volume_db = -80.0
	p.bus = "SFX" if AudioServer.get_bus_index("SFX") != -1 else "Master"
	add_child(p)
	return p


func _process(delta: float) -> void:
	_scan_t -= delta
	if _scan_t <= 0.0:
		_scan_t = 1.0
		_rescan()
	_tick -= delta
	if _tick > 0.0:
		return
	var dt: float = 0.1 - _tick   # the timer overshoots a little
	_tick = 0.1
	_update(dt)


## A place where this ambience belongs: a player in the world, not the FPS map, not the forest.
func _rescan() -> void:
	if _day == null or not is_instance_valid(_day):
		_day = TreeFind.find(get_tree(), "DayNightCycle")
	if _wc == null or not is_instance_valid(_wc):
		_wc = TreeFind.find(get_tree(), "WeatherController")
	var has_player: bool = not get_tree().get_nodes_in_group("player").is_empty()
	_forest_t -= 1.0
	if _forest_t <= 0.0:
		_forest_t = 5.0
		_forest_c = TreeFind.find(get_tree(), "ForestAmbience", 20000) != null
	var forest: bool = _forest_c
	_active = has_player and not forest and not false


func _update(dt: float) -> void:
	var h: float = 12.0
	if _day != null and is_instance_valid(_day):
		h = float(_day.get("hours"))
	var day_k: float = smoothstep(5.0, 7.0, h) * (1.0 - smoothstep(18.0, 20.0, h))   # 1 = daylight, 0 = night
	var wet: float = 0.0
	var wind: float = 0.0
	if _wc != null and is_instance_valid(_wc):
		wet = 1.0 if (bool(_wc.call("is_raining")) or bool(_wc.call("is_snowing"))) else 0.0
		wind = clampf(float(_wc.call("wind_strength")), 0.0, 1.0)
	var on: float = 1.0 if _active else 0.0
	_birds_k = move_toward(_birds_k, on * day_k * (1.0 - 0.85 * wet) * (1.0 - 0.5 * wind), dt * 0.25)
	_crickets_k = move_toward(_crickets_k, on * (1.0 - day_k) * (1.0 - wet) * (1.0 - 0.6 * wind), dt * 0.2)
	_set_vol(_birds, BIRDS_DB, _birds_k)
	_set_vol(_crickets, CRICKETS_DB, _crickets_k)


func _set_vol(p: AudioStreamPlayer, db: float, k: float) -> void:
	if p == null:
		return
	if k < 0.01:
		if p.playing:
			p.stop()
		p.volume_db = -80.0
		return
	p.volume_db = db + linear_to_db(clampf(k, 0.01, 1.0))
	if not p.playing:
		p.play()
