extends Node
## Drift sound = res://audio/car/tyre_squeal.wav: cut from the user's drift recording (صوت_تفحيط.mp3, the 5.05-7.45 s squeal), band-passed, loudness-levelled and baked into a seamless 1.95 s loop.
## It plays only while the black skid marks are being drawn (TyreFx.mark_level); the engine has its own sound (EngineSfx.gd).
## update(delta, mark 0..1, speed m/s)   silence()

const GameSfx = preload("res://audio/GameSfx.gd")
const PATH := "res://audio/car/"
var _slide_on := false
var _spin_on := false
var _p: AudioStreamPlayer
var _v := 0.0
var _road_p: AudioStreamPlayer   # constant tyre-on-road friction (rolling noise): heard whenever the car moves, louder / higher with speed
var _road_v := 0.0
var gain := 1.0
const MARK_ON := 0.12   # same threshold TyreFx uses to start drawing a skid mark


## A seamless 2 s loop of road noise built in code (no audio file needed): white noise through a circular one-pole low-pass
## plus a little hiss, so the loop point has no click. Returns a looping mono 16-bit AudioStreamWAV.
static var _road_cache: AudioStreamWAV


static func _make_road_loop() -> AudioStreamWAV:
	if _road_cache != null:
		return _road_cache
	var rate := 22050
	var n := rate * 2
	var rng := RandomNumberGenerator.new()
	rng.seed = 7731
	var raw := PackedFloat32Array()
	raw.resize(n)
	for i in n:
		raw[i] = rng.randf_range(-1.0, 1.0)
	var out := PackedFloat32Array()
	out.resize(n)
	var lp := 0.0
	var lp2 := 0.0
	for _pass in 2:   # second pass starts from the filter state left by the first, so the end flows into the start
		for i in n:
			lp += (raw[i] - lp) * 0.22
			lp2 += (lp - lp2) * 0.35
			out[i] = lp2 * 0.75 + (raw[i] - lp) * 0.10
	var peak := 0.001
	for i in n:
		peak = maxf(peak, absf(out[i]))
	var bytes := PackedByteArray()
	bytes.resize(n * 2)
	for i in n:
		bytes.encode_s16(i * 2, int(clampf(out[i] / peak, -1.0, 1.0) * 30000.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = rate
	w.stereo = false
	w.data = bytes
	w.loop_mode = AudioStreamWAV.LOOP_FORWARD
	w.loop_begin = 0
	w.loop_end = n
	_road_cache = w
	return w


func _ready() -> void:
	# road-friction loop REMOVED (the constant friction noise while driving)
	var s := ResourceTrace.load_res(PATH + "tyre_squeal.wav") as AudioStreamWAV
	if s == null:
		push_warning("TyreSfx: missing " + PATH + "tyre_squeal.wav")
		return
	s = s.duplicate() as AudioStreamWAV
	s.loop_mode = AudioStreamWAV.LOOP_FORWARD
	s.loop_begin = 0
	s.loop_end = int(s.get_length() * float(s.mix_rate))
	_p = AudioStreamPlayer.new()
	_p.stream = s
	_p.volume_linear = 0.0
	add_child(_p)


func silence() -> void:
	_v = 0.0
	_road_v = 0.0
	if _p != null:
		_p.stop()
	if _road_p != null:
		_road_p.stop()


## The squeal plays ONLY while the tyres are drawing black skid marks on the ground (TyreFx.mark_level > 0): a light turn, a bump or just driving
## makes no sound; a hard drift / burnout / hard braking that leaves a mark does. Louder the harder the tyres slip; it stops the moment the marks stop.
## The loop is started once and only its volume moves (stopping / restarting it made the squeal play a little and never come back).
func update(delta: float, mark: float, speed: float) -> void:
	_update_road(delta, speed)
	if _p == null:
		return
	var t := 0.0
	if mark > MARK_ON and speed > 1.5:
		t = clampf(0.45 + (mark - MARK_ON) * 1.6, 0.45, 1.0)
	_v = lerpf(_v, t, 1.0 - exp(-delta * (18.0 if t > _v else 9.0)))   # quick attack, quick release: it follows the black marks
	if _v < 0.04:
		if _p.playing:
			_p.stop()
		_p.volume_linear = 0.0
		return
	if not _p.playing:
		_p.play()
	_p.volume_linear = minf(_v, 1.0) * 0.9 * gain
	_p.pitch_scale = lerpf(0.95, 1.12, clampf(speed / 30.0, 0.0, 1.0)) * (0.97 + 0.06 * _v)


## Tyre-road friction while the car moves: silent when parked, fades in from walking pace and gets louder / higher with speed.
func _update_road(_delta: float, _speed: float) -> void:
	return   # friction sound removed
