extends Node
## Crash sounds: light / medium / hard impact (res://audio/car/crash_l / _m / _h.wav) + the new heavy crash (audio/sfx/car/crash_xl.ogg,
## the top tier, only for really violent hits) + a scrape loop (audio/sfx/car/scrape_loop.ogg) while the body slides along something.
## play_hit(strength 0..1)   scrape(delta, touching, speed m/s)

const GameSfx = preload("res://audio/GameSfx.gd")
const PATH := "res://audio/car/"
const XL_FROM := 0.8          # strength from which the heavy crash is used
var _s: Array[AudioStream] = []
var _p: Array[AudioStreamPlayer] = []
var _next := 0
var gain := 1.0
var _extra: Array = [[], [], []]   # optional second takes per tier (audio/sfx/car/crash_l2.ogg, crash_h2.ogg): picked ~half of the time, missing = ignored
var _scrape_p: AudioStreamPlayer
var _scrape_v := 0.0


func _ready() -> void:
	for n in ["crash_l", "crash_m", "crash_h"]:
		var st := ResourceTrace.load_res(PATH + n + ".wav") as AudioStream
		if st == null:
			push_warning("CrashSfx: missing " + PATH + n + ".wav")
		_s.append(st)
	for e in [[0, "res://audio/sfx/car/crash_l2.ogg"], [2, "res://audio/sfx/car/crash_h2.ogg"]]:
		if ResourceLoader.exists(String(e[1])):
			_extra[int(e[0])].append(ResourceTrace.load_res(String(e[1])) as AudioStream)
	for i in 3:   # a few players so quick hits can overlap
		var p := AudioStreamPlayer.new()
		add_child(p)
		_p.append(p)
	# scrape (body-friction) loop REMOVED


func play_hit(strength: float) -> void:
	if strength >= XL_FROM and GameSfx.has("car_crash_xl"):
		GameSfx.play(self, "car_crash_xl", linear_to_db(maxf(gain, 0.001)))
	var idx := 0 if strength < 0.25 else (1 if strength < 0.6 else 2)
	var st: AudioStream = _s[idx]
	if not (_extra[idx] as Array).is_empty() and randf() < 0.5:
		st = (_extra[idx] as Array)[0]
	if st == null:
		return
	var p := _p[_next]
	_next = (_next + 1) % _p.size()
	p.stream = st
	p.volume_linear = clampf(0.55 + strength * 0.6, 0.0, 1.0) * gain
	p.pitch_scale = randf_range(0.93, 1.07)
	p.play()


## The car just flipped onto its roof / side while moving: one long tumbling-crash recording (audio/sfx/car/rollover.ogg).
func play_roll() -> void:
	if GameSfx.has("car_rollover"):
		GameSfx.play(self, "car_rollover", linear_to_db(maxf(gain, 0.001)))


## Called every physics frame by the car. The loop runs only while the body touches something AND moves; louder and higher with speed.
func scrape(_delta: float, _touching: bool, _speed: float) -> void:
	return   # scrape sound removed
