extends Node
const TreeFind = preload("res://world/TreeFind.gd")
## Sound under a roof: when the player has something solid over his head (WeatherController's "covered" test: a roof, a tower, a car cabin ...)
## the SFX bus gets a gentle low-pass (dull) and a small-room reverb (the shots and steps echo off the walls). It fades in / out smoothly
## and the effects are switched off completely in the open (no cost). Silent in the FPS map and in the forest (open air).

const OPEN_CUTOFF: float = 20500.0
const COVERED_CUTOFF: float = 5500.0
const WET_MAX: float = 0.17

var _wc: Node
var _lp: AudioEffectLowPassFilter
var _rv: AudioEffectReverb
var _bus: int = -1
var _lp_i: int = -1
var _rv_i: int = -1
var _k: float = 0.0
var _scan_t: float = 0.0
var _forest_t: float = 0.0
var _forest: bool = false


func _ready() -> void:
	_bus = AudioServer.get_bus_index("SFX")
	if _bus == -1:
		set_process(false)
		return
	_lp = AudioEffectLowPassFilter.new()
	_lp.cutoff_hz = OPEN_CUTOFF
	AudioServer.add_bus_effect(_bus, _lp)
	_lp_i = AudioServer.get_bus_effect_count(_bus) - 1
	_rv = AudioEffectReverb.new()
	_rv.room_size = 0.30
	_rv.damping = 0.65
	_rv.dry = 1.0
	_rv.wet = 0.0
	_rv.spread = 0.8
	AudioServer.add_bus_effect(_bus, _rv)
	_rv_i = AudioServer.get_bus_effect_count(_bus) - 1
	_enable(false)


func _enable(on: bool) -> void:
	AudioServer.set_bus_effect_enabled(_bus, _lp_i, on)
	AudioServer.set_bus_effect_enabled(_bus, _rv_i, on)


func _process(delta: float) -> void:
	_scan_t -= delta
	if _scan_t <= 0.0:
		_scan_t = 1.0
		if _wc == null or not is_instance_valid(_wc):
			_wc = TreeFind.find(get_tree(), "WeatherController")
		_forest_t -= 1.0
		if _forest_t <= 0.0:
			_forest_t = 5.0
			_forest = TreeFind.find(get_tree(), "ForestAmbience", 20000) != null
	var target: float = 0.0
	if _wc != null and is_instance_valid(_wc) and not false:
		target = clampf(float(_wc.get("_covered")), 0.0, 1.0)
		if _forest:
			target = 0.0
	_k = lerpf(_k, target, 1.0 - exp(-3.0 * delta))
	if _k < 0.02:
		if AudioServer.is_bus_effect_enabled(_bus, _lp_i):
			_enable(false)
		return
	if not AudioServer.is_bus_effect_enabled(_bus, _lp_i):
		_enable(true)
	_lp.cutoff_hz = lerpf(OPEN_CUTOFF, COVERED_CUTOFF, _k)
	_rv.wet = WET_MAX * _k
