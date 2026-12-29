extends Node
## BMW M4 (inline-6) engine sound:
##   eng_idle.wav        = your "car idle" recording (plays while the car stands / idles, fades out when the revs climb)
##   eng_s0..eng_s4.wav  = 5 seamless engine loops SYNTHESISED for 1000 / 2000 / 3200 / 4600 / 6400 rpm (6 exhaust pulses per 2 revs, exhaust resonances,
##                         intake noise, light growl). They cross-fade by rpm and are only pitch-shifted a little (rpm / loop rpm), so it stays a car engine.
##   eng_start.wav       = the start-up recording from before
##
## Cars with their own recording (prefix) can also have:
##   eng_<prefix>_rev0.wav = ONE seamless rpm loop (pitch-flattened, ~3000 rpm). If it exists it REPLACES the 5 rpm layers: the loop is pitched by rpm / ACC_REF_RPM and
##                           fades in over the idle while the car speeds up.
##   eng_<prefix>_sc.wav   = supercharger / blower layer (the high part of the recording): plays all the time while the engine runs, louder + higher with revs and pedal, dips on gear changes.
##   eng_<prefix>_rev2.wav = the throttle-stomp (الدعسة) as a seamless LOOP: plays while the pedal is held at standstill / low speed, fades out when released or once the car is rolling.
##
## API (Car.gd):  start()  stop()  update(delta, gas 0..1, speed m/s)  running (true once the engine has caught)  rpm  gearbox
## `speed` should be the speed of the DRIVEN WHEELS (so a burnout / wheelspin makes the engine scream).

const PATH := "res://audio/car/"
const ExtraSfx = preload("res://audio/ExtraSfx.gd")
const BMW_REV := ["challenger"]   # own idle + start recording, but the BMW rpm layers / throttle stomp / high-rpm sound (no rev0 / rev2 / hi / sc files)
const NO_TURBO := ["challenger"]   # prefixes of naturally aspirated cars: no whistle / blow-off
const TURBO_VOL := 0.045
const BOV_VOL := 0.16
const IDLE_RPM := 850.0
const REDLINE := 7200.0
const START_TIME := 1.85
const RUN_AT := 0.80                                      # the start recording catches at ~0.65 s
const LOOP_RPM := [1000.0, 2000.0, 3200.0, 4600.0, 6400.0]
const LOOP_GAIN := [0.9, 0.9, 0.85, 0.8, 0.75]
const IDLE_VOL := 0.85   # idle louder (was 0.55)
const IDLE_MULT := {"challenger": 2.6}   # per-car idle loudness factor (Challenger: twice as loud)
const START_MULT := {"challenger": 2.0}  # per-car loudness factor of the start-up clip (Challenger: twice as loud)
const REV_VOL := 0.26   # gas / rev layers softer (was 0.5)
const BUS_NAME := "CarEngine"
const SLAM_VOL := 0.05       # the "throttle stomp" layer (eng_rev_loop.ogg, ~2400 rpm recording); 0 switches it off
const SLAM_RPM := 2400.0
const EDGE_FROM := 0.78          # share of the gear's top speed where the end-of-gear rise starts
const EDGE_TO := 0.95
const EDGE_PITCH := 0.08         # at the very end of the gear the engine is this much higher (pitch + brighter loop)
const EDGE_LOUD := 0.30          # ... and this much louder
const HISS_CUTOFF := 9500.0   # gentle low-pass: takes a little hiss / noise off the top, the engine body is untouched

var running := false
var muted := false   # no sound at all (a car whose engine sound is not added yet): the engine logic (start-up delay, rpm, gears, running) works exactly the same
var gain := 1.0   # 0..1 distance attenuation (set by Car.gd for cars driven by other players)
var prefix := ""   # own sound set of a car ("nissan" / "challenger"): eng_<prefix>_idle / _s0.._s4 / _start.wav in res://audio/car/. Set it BEFORE add_child. Any file that is missing falls back to the BMW one, so the car never ends up silent / undrivable.
var rpm := 0.0
## The gearbox belongs to the PHYSICS (physics/Gearbox.gd: the car ticks it, so a car whose sound failed to load still shifts). The sound only reads gear / shift state from it.
## A car assigns its own gearbox BEFORE add_child; without one this node makes and ticks its own (stand-alone use).
var gearbox: Gearbox = null
var _own_box := false
var _ok := false
var _active := false
var _stopping := false
var _t := 0.0
var _gain := 0.0
var _edge := 0.0             # 0..1: the end of a gear (revs about to hit the shift point) -> the engine gets louder, higher and sharper
var _gas_s := 0.0
var _idle_p: AudioStreamPlayer
var _slam_p: AudioStreamPlayer
var _layers: Array[AudioStreamPlayer] = []
var _start_p: AudioStreamPlayer
var _want_start := false
var _stomp_p: AudioStreamPlayer              # the throttle-stomp loop (eng_<prefix>_rev2.wav)
var _stomp_v := 0.0
var _sc_p: AudioStreamPlayer                 # supercharger layer (eng_<prefix>_sc.wav); null = car without one
var _hi_start_p: AudioStreamPlayer
var _hi_end_p: AudioStreamPlayer
var _hi_state := 0       # 0 = off, 1 = start clip playing, 2 = loop playing
var _hi_wait := 0.0
var _hi_cd := 0.0
var _hi_p: AudioStreamPlayer                 # the high-rpm loop of a car with its own recording (eng_<prefix>_hi.wav): takes over from rev0 as the speed / revs climb; null = none
var _acc_p: AudioStreamPlayer                # the single rpm loop of a car with its own recording (eng_<prefix>_rev0.wav); null = use the 5 layers



var _turbo_p: AudioStreamPlayer              # synthesized whistle loop (pitch / volume follow the boost)
var _bov_p: AudioStreamPlayer                # blow-off valve one-shot
var _boost := 0.0                            # 0..1 turbo spool
var _prev_gas := 0.0
var _bov_cd := 0.0
var _rev_duck := 1.0                         # the loops step back while a stomp clip plays (the clip already has its own engine body)

const STOMP_VOL := 0.7

## ---- rev_set (BMW M5): 6 recorded rpm levels (eng_<set>_r1..r6.wav, seamless loops) cross-faded by the engine rpm + separate throttle-stomp one-shots (eng_<set>_stomp1..N.wav) ----
const REV_LEVEL_RPM := [1300.0, 2300.0, 3400.0, 4500.0, 5700.0, 6800.0]   # rpm each level sits at (cross-fade centres)
const RL_SETS := {   # per-set overrides: "rpm" = cross-fade centres, "ref" = rpm the recordings were flattened to (pitch = (rpm / ref) ^ pow), "pmin"/"pmax" = pitch clamp
	"challenger": {"rpm": [1200.0, 2200.0, 3300.0, 4500.0, 5700.0, 6800.0], "ref": 2600.0, "pow": 0.45, "pmin": 0.75, "pmax": 1.32, "idle_boost": 1.0, "vol": 3.0, "hold": true, "lift_k": 1.8, "lv_gain": [1.0, 1.0, 1.05, 1.15, 1.3, 1.4], "hi_edge": 0.15, "limiter": false, "free_rev": 2600.0, "no_slam": true, "bmw_hi": 0.3},   # vol = x3 louder rev layers; hold = the rev layers stay on when the pedal is released (no drop to the idle sound); lift_k = how slowly the revs (and so the sound) fall after a release
}
const RL_VOL := 0.55           # master volume of the rpm levels
const BMW_HI_LOOP := "eng_s4.wav"   # the BMW's high-rpm loop (6400 rpm): the sets with "bmw_hi" play it ON TOP of their own high-rpm levels (nothing of either sound is removed or turned down)
const BMW_HI_FROM := 0.50      # it fades in between these two rev levels (0 = idle .. 1 = redline) ...
const BMW_HI_TO := 0.85        # ... and is fully there at the top
const RL_PITCH_POW := 0.55     # pitch = (rpm / level rpm) ^ this (gentle: the loops stay natural)
const M5_STOMP_VOL := 0.7      # volume of one stomp clip
const STOMP_MAX_SPEED := 10.0  # m/s: faster than this a pedal press does not trigger a stomp
const STOMP_COOLDOWN := 0.35   # s between two stomps
const STOMP_ARM := 0.25        # the pedal counts as released below this
const STOMP_PRESS := 0.6       # pedal level that counts as pressed
const STOMP_TAP_MAX := 0.30    # s: pressed + released within this = a TAP -> the whole stomp; held longer then released -> only the END (second half) of a stomp; held = no stomp, the rpm sound just continues
const IDLE_LV_BOOST := 1.25    # idle recording a bit louder on cars with rev_set (the car coasts on the idle sound)
const IDLE_LV_PITCH := 0.12    # idle pitch rise with revs on those cars (normal cars: 0.3)
var _rl_rpm: Array = REV_LEVEL_RPM
var _rl_ref := 0.0   # 0 = old per-level pitch (M5)
var _rl_pow := RL_PITCH_POW
var _rl_pmin := 0.85
var _rl_pmax := 1.25
var _rl_idle_boost := IDLE_LV_BOOST
var _rl_vol := 1.0
var _rl_hold := false
var _rl_lift_k := 0.0
var _rl_gain: Array = []   # per-level loudness factor (the high-rpm recordings of the Challenger are quiet)
var _rl_hi_edge := 0.0     # extra loudness at the end of a gear (high revs)
var _bmw_hi_vol := 0.0     # >0: volume of the BMW high-rpm layer on top of the recorded levels (Challenger)
var _bmw_hi_p: AudioStreamPlayer = null
var _rl_free_rev := 0.0   # >0: how far the revs climb with the pedal while the car is (almost) standing (Challenger: low, no thin whine at the launch)
var _rl_limiter := true    # false = no 11 Hz on/off rev-limiter chatter (Challenger: it buzzed at high rpm)
var rev_set := ""              # set BEFORE add_child (e.g. "m5"); "" = the normal synthesised layers
var _lv: Array[AudioStreamPlayer] = []
var _stomp_clips: Array[AudioStreamPlayer] = []   # whole clips (tap)
var _stomp_ends: Array[AudioStreamPlayer] = []    # second halves (release after a hold)
var _pedal_down := false
var _pedal_t := 0.0
var _stomp_bag: Array[int] = []
var _stomp_last := -1
var _stomp_cur: AudioStreamPlayer = null
var _stomp_fading: Array[AudioStreamPlayer] = []
var _stomp_hold := 0.0
var _stomp_cd := 0.0
const STOMP_DUCK := 0.55
const HI_START_VOL := 0.8     # one-shot with the stomp + the start of the revs (eng_<prefix>_hi_start.wav), plays into the hi loop
const HI_END_VOL := 0.8       # one-shot when the revs fall (eng_<prefix>_hi_end.wav)
const ACC_REF_RPM := 2475.0   # rpm the rev0 loop was flattened to (165 Hz x 15)
const ACC_VOL := 0.8
const ACC_PITCH := {"challenger": Vector2(0.85, 1.6)}   # per-car pitch range of the rev0 loop (default 0.80..1.25): the Challenger recording is a low-rev one, so it needs a wider range to still climb with the revs
const HI_VOL := 0.7          # high-rpm loop (eng_<prefix>_hi.wav) master volume
const HI_FROM := 0.50         # it fades in between these two rev levels (0 = idle .. 1 = redline) ...
const HI_TO := 0.86           # ... and is the whole sound at the top
const HI_PITCH := Vector2(0.96, 1.10)   # pitch over the same range: only a LITTLE higher at speed (a loop pushed far from its rpm sounds thin / broken)
const SC_VOL := 0.34          # supercharger layer (eng_<prefix>_sc.wav) master volume; 0 switches it off
const SC_PITCH_LO := 0.85     # layer pitch at idle revs
const SC_PITCH_HI := 1.75     # layer pitch at the redline


static func _ensure_bus() -> StringName:
	if AudioServer.get_bus_index(BUS_NAME) >= 0:
		return BUS_NAME
	AudioServer.add_bus()
	var i := AudioServer.bus_count - 1
	AudioServer.set_bus_name(i, BUS_NAME)
	AudioServer.set_bus_send(i, &"Master")
	var lp := AudioEffectLowPassFilter.new()
	lp.cutoff_hz = HISS_CUTOFF
	AudioServer.add_bus_effect(i, lp)
	var lim := AudioEffectHardLimiter.new()   # the Challenger rev layers are x3: the limiter catches any peak above -1 dB
	lim.ceiling_db = -1.0
	AudioServer.add_bus_effect(i, lim)
	return BUS_NAME


func _ready() -> void:
	_ensure_bus()
	if gearbox == null:
		gearbox = Gearbox.new()
		_own_box = true
	_idle_p = null
	if prefix != "" and ResourceLoader.exists(PATH + "eng_%s_idle.wav" % prefix):
		_idle_p = _loop(PATH + "eng_%s_idle.wav" % prefix)
	if _idle_p == null:
		_idle_p = _loop(PATH + "eng_idle.ogg")
	if _idle_p == null:
		_idle_p = _loop(PATH + "eng_idle.wav")
	_slam_p = null if (prefix != "" and not BMW_REV.has(prefix)) else _loop(PATH + "eng_rev_loop.ogg", false)   # optional layer (the BMW's raw rev recording: not used by the cars with their own sound)
	var all_ok := true
	if prefix != "" and not BMW_REV.has(prefix) and ResourceLoader.exists(PATH + "eng_%s_rev0.wav" % prefix):
		_acc_p = _loop(PATH + "eng_%s_rev0.wav" % prefix)
	if rev_set != "":
		if RL_SETS.has(rev_set):
			var cfg: Dictionary = RL_SETS[rev_set]
			_rl_rpm = cfg["rpm"]
			_rl_ref = float(cfg["ref"])
			_rl_pow = float(cfg["pow"])
			_rl_pmin = float(cfg["pmin"])
			_rl_pmax = float(cfg["pmax"])
			_rl_idle_boost = float(cfg["idle_boost"])
			_rl_vol = float(cfg.get("vol", 1.0))
			_rl_hold = bool(cfg.get("hold", false))
			_rl_lift_k = float(cfg.get("lift_k", 0.0))
			_rl_gain = cfg.get("lv_gain", [])
			_rl_hi_edge = float(cfg.get("hi_edge", 0.0))
			_rl_limiter = bool(cfg.get("limiter", true))
			_rl_free_rev = float(cfg.get("free_rev", 0.0))
			_bmw_hi_vol = float(cfg.get("bmw_hi", 0.0))
			if bool(cfg.get("no_slam", false)) and _slam_p != null:
				_slam_p.queue_free()   # the BMW raw rev loop pitched up to x1.9 at the launch = the whine
				_slam_p = null
		var all_lv := true
		for i in _rl_rpm.size():
			if not ResourceLoader.exists(PATH + "eng_%s_r%d.wav" % [rev_set, i + 1]):
				all_lv = false
		if all_lv:
			for i in _rl_rpm.size():
				var lvp := _loop(PATH + "eng_%s_r%d.wav" % [rev_set, i + 1])
				if lvp == null:
					all_lv = false
					break
				_lv.append(lvp)
		if not all_lv:
			for q in _lv:
				q.queue_free()
			_lv.clear()   # incomplete set: fall back to the normal layers (never silent)
		if _bmw_hi_vol > 0.0 and not _lv.is_empty():
			_bmw_hi_p = _loop(PATH + BMW_HI_LOOP, false)   # missing file = just no extra layer, the car's own sound is untouched
		for k in range(1, 9):
			var sp := PATH + "eng_%s_stomp%d.wav" % [rev_set, k]
			if not ResourceLoader.exists(sp):
				break
			var sc := _mk(sp, M5_STOMP_VOL)
			if sc != null:
				_stomp_clips.append(sc)
				var ep := PATH + "eng_%s_stomp%d_end.wav" % [rev_set, k]
				if ResourceLoader.exists(ep):
					var ec := _mk(ep, M5_STOMP_VOL)
					if ec != null:
						_stomp_ends.append(ec)
		if not _stomp_clips.is_empty() and _slam_p != null:
			_slam_p.queue_free()   # the stomp clips replace the raw rev layer
			_slam_p = null
	for i in (0 if (_acc_p != null or not _lv.is_empty()) else 5):
		var lp_path := PATH + "eng_s%d.wav" % i
		if prefix != "" and not BMW_REV.has(prefix) and ResourceLoader.exists(PATH + "eng_%s_s%d.wav" % [prefix, i]):
			lp_path = PATH + "eng_%s_s%d.wav" % [prefix, i]
		var p := _loop(lp_path)
		if p == null:
			all_ok = false
		_layers.append(p)
	var start_path := PATH + "eng_start.wav"
	if prefix != "" and ResourceLoader.exists(PATH + "eng_%s_start.wav" % prefix):
		start_path = PATH + "eng_%s_start.wav" % prefix
	_start_p = _mk(start_path, 0.9)
	if prefix != "" and not BMW_REV.has(prefix):
		var rp := PATH + "eng_%s_rev2.wav" % prefix
		if ResourceLoader.exists(rp):
			_stomp_p = _loop(rp)
	if prefix != "" and not BMW_REV.has(prefix) and ResourceLoader.exists(PATH + "eng_%s_hi.wav" % prefix):
		_hi_p = _loop(PATH + "eng_%s_hi.wav" % prefix, false)
		if ResourceLoader.exists(PATH + "eng_%s_hi_start.wav" % prefix):
			_hi_start_p = _mk(PATH + "eng_%s_hi_start.wav" % prefix, HI_START_VOL)
		if ResourceLoader.exists(PATH + "eng_%s_hi_end.wav" % prefix):
			_hi_end_p = _mk(PATH + "eng_%s_hi_end.wav" % prefix, HI_END_VOL)
	if prefix != "" and not BMW_REV.has(prefix) and ResourceLoader.exists(PATH + "eng_%s_sc.wav" % prefix):
		_sc_p = _loop(PATH + "eng_%s_sc.wav" % prefix, false)
	if not NO_TURBO.has(prefix):
		_turbo_p = AudioStreamPlayer.new()
		_turbo_p.stream = ExtraSfx.turbo()
		_turbo_p.volume_linear = 0.0
		_turbo_p.bus = _ensure_bus()
		add_child(_turbo_p)
		_bov_p = AudioStreamPlayer.new()
		_bov_p.stream = ExtraSfx.blowoff()
		_bov_p.bus = _ensure_bus()
		add_child(_bov_p)
	_ok = _idle_p != null and all_ok and _start_p != null
	if _ok and _want_start:
		_begin()


func _loop(path: String, warn: bool = true) -> AudioStreamPlayer:
	if not ResourceLoader.exists(path):
		if warn:
			push_warning("EngineSfx: missing " + path)
		return null
	var s := (ResourceTrace.load_res(path) as AudioStream).duplicate() as AudioStream
	if s is AudioStreamOggVorbis:
		(s as AudioStreamOggVorbis).loop = true
	elif s is AudioStreamWAV:
		var w := s as AudioStreamWAV
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		w.loop_end = int(w.get_length() * float(w.mix_rate))
	var p := AudioStreamPlayer.new()
	p.stream = s
	p.volume_linear = 0.0
	p.bus = _ensure_bus()
	add_child(p)
	return p


func _mk(path: String, vol: float) -> AudioStreamPlayer:
	var s := ResourceTrace.load_res(path) as AudioStream
	if s == null:
		push_warning("EngineSfx: missing " + path)
		return null
	var p := AudioStreamPlayer.new()
	p.stream = s
	p.volume_linear = vol
	p.bus = _ensure_bus()
	add_child(p)
	return p


## false when the sound set could not be loaded (then this node never "runs"; Car.gd drives on a plain timer instead)
func audio_ok() -> bool:
	return _ok


func start() -> void:
	_want_start = true
	_stopping = false
	if _ok:
		_begin()


func stop() -> void:
	_want_start = false
	if _active:
		_stopping = true
	running = false


func _begin() -> void:
	if _active and not _stopping:
		return
	_active = true
	_stopping = false
	_t = 0.0
	_gain = 1.0
	if gearbox != null:
		gearbox.reset()
	rpm = 0.0
	running = false
	_start_p.volume_linear = 0.6 * gain * float(START_MULT.get(prefix, 1.0))
	if not muted:
		_start_p.play()


func update(delta: float, gas: float, speed: float) -> void:
	if not _ok or not _active:
		return
	if _stopping:
		_gain = maxf(_gain - delta * 3.5, 0.0)
		if _gain <= 0.001:
			_active = false
			_stopping = false
			_idle_p.stop()
			if _acc_p != null:
				_acc_p.stop()
			if _hi_p != null:
				_hi_p.stop()
			if _hi_start_p != null:
				_hi_start_p.stop()
			if _hi_end_p != null:
				_hi_end_p.stop()
			_hi_state = 0
			if _slam_p != null:
				_slam_p.stop()
			for lp in _layers:
				lp.stop()
			for lp in _lv:
				lp.stop()
			if _bmw_hi_p != null:
				_bmw_hi_p.stop()
			for sc in _stomp_clips:
				sc.stop()
			for ec in _stomp_ends:
				ec.stop()
			_pedal_down = false
			_stomp_fading.clear()
			_stomp_hold = 0.0
			_start_p.stop()
			if _stomp_p != null:
				_stomp_p.stop()
			if _sc_p != null:
				_sc_p.stop()
			if _turbo_p != null:
				_turbo_p.stop()
			_boost = 0.0
			_stomp_v = 0.0
			return
	_t += delta
	_gas_s = move_toward(_gas_s, gas, delta * 6.0)
	# throttle-stomp LOOP (rev2): plays while the pedal is held and the car is still slow; quick fade in, quick fade out
	var sv := 0.0
	if running and not muted and not _stopping and _t > START_TIME and _stomp_p != null:
		sv = smoothstep(0.1, 0.7, _gas_s) * (1.0 - smoothstep(3.0, 10.0, absf(speed)))   # soft fade-in with the pedal (was: full volume at 62 %)
	if not _stomp_clips.is_empty():
		_stomp_tick(delta, gas, absf(speed))
		if _stomp_hold > 0.0:
			sv = 1.0   # the revs step back while a stomp clip plays (it has its own engine body)
	_stomp_v = lerpf(_stomp_v, sv, 1.0 - exp(-delta * (16.0 if sv > _stomp_v else 7.0)))
	if _stomp_p != null:
		if _stomp_v >= 0.01 and not _stomp_p.playing and not muted:
			_stomp_p.play(0.0)   # from the start of the clip: the stomp keeps its attack (a random offset cut it off)
		_apply(_stomp_p, STOMP_VOL * _stomp_v, lerpf(0.95, 1.2, clampf((rpm - IDLE_RPM) / 2400.0, 0.0, 1.0)))   # the stomp now follows the revs
	_rev_duck = move_toward(_rev_duck, lerpf(1.0, STOMP_DUCK, _stomp_v), delta * 14.0)
	var spd := absf(speed)
	var target := 0.0
	if _stopping:
		target = rpm * 0.6
	elif _t < 0.60:
		target = 0.0                       # cranking
	elif _t < RUN_AT:
		target = 1500.0                    # the engine catches and flares
	else:
		running = true
		if _own_box:
			gearbox.update(delta, spd, _gas_s)
		var gear: int = gearbox.gear
		var geared: float = spd / float(gearbox.gear_top[gear]) * 7000.0
		var free_rev: float = IDLE_RPM + _gas_s * (2400.0 if _acc_p != null else (_rl_free_rev if _rl_free_rev > 0.0 else 4200.0))   # rev0 loop: a standing rev stays low (no thin high whine)
		target = maxf(geared, free_rev) if (gear == 0 and spd < 9.0) else maxf(geared, IDLE_RPM)
		target = clampf(target, IDLE_RPM, REDLINE - 120.0)
		if gearbox.shift_t > 0.0:
			target *= 0.84   # the revs fall while the clutch is in
		# end of the gear: the closer the car gets to the shift point under power, the higher / louder / sharper the engine gets
		var prog: float = spd / float(gearbox.gear_top[gear])
		var edge_t: float = smoothstep(EDGE_FROM, EDGE_TO, prog) * clampf(_gas_s * 1.5, 0.0, 1.0) if gearbox.shift_t <= 0.0 else 0.0
		_edge = move_toward(_edge, edge_t, delta * (3.0 if edge_t > _edge else 9.0))
	var k := (5.0 if (_acc_p != null or _rl_free_rev > 0.0) else 9.0) if (target > rpm and _t >= 0.6) else 5.0   # slower climb with the rev0 loop: no siren sweep
	if _rl_lift_k > 0.0 and target < rpm and _t >= RUN_AT and not _stopping:
		k = _rl_lift_k   # slow fall of the revs after the pedal is released
	rpm = lerpf(rpm, target, 1.0 - exp(-delta * k))
	if _t >= 0.6 and _t < RUN_AT:
		rpm = maxf(rpm, 600.0)
	var ramp := smoothstep(0.65, 1.35, _t) if not _stopping else 1.0
	var limiter := 1.0
	if rpm > 7000.0 and _rl_limiter:
		limiter = 0.4 if int(_t * 22.0) % 2 == 0 else 1.0
	var rn := clampf((rpm - IDLE_RPM) / (REDLINE - IDLE_RPM), 0.0, 1.0)
	var load_g := 0.62 + 0.20 * _gas_s   # pressing the pedal makes it only slightly louder
	load_g *= 1.0 + EDGE_LOUD * _edge
	var duck := _shift_duck() * _rev_duck
	load_g *= duck
	# idle recording: full when standing, fades out as the revs climb
	var idle_fade := smoothstep(0.05, 0.30, rn) if _acc_p != null else smoothstep(0.03, 0.22, rn)
	var gk := smoothstep(0.05, 0.45, _gas_s)   # pedal factor: without gas a rev_set car stays on the idle sound
	if _rl_hold:
		gk = 1.0   # Challenger: after a release the rev layers keep playing (the revs fall slowly) instead of snapping to the idle sound
	if not _lv.is_empty():
		idle_fade *= gk
	var idle_v := IDLE_VOL * (_rl_idle_boost if not _lv.is_empty() else 1.0) * float(IDLE_MULT.get(prefix, 1.0)) * (1.0 - idle_fade) * ramp * _gain * duck
	if rpm < 100.0:
		idle_v = 0.0
	_apply(_idle_p, idle_v, 1.0 + rn * (IDLE_LV_PITCH if not _lv.is_empty() else 0.3))
	# synthesised loops: cross-fade (log rpm) between the two neighbours, pitch = rpm / loop rpm
	var w: Array[float] = [0.0, 0.0, 0.0, 0.0, 0.0]
	var rr := maxf(rpm, 500.0) * (1.0 + EDGE_PITCH * _edge)   # end of the gear: pitch up + cross-fades to the brighter loop
	if rr <= float(LOOP_RPM[0]):
		w[0] = 1.0
	elif rr >= float(LOOP_RPM[4]):
		w[4] = 1.0
	else:
		for i in 4:
			if rr < float(LOOP_RPM[i + 1]):
				var x := (log(rr) - log(float(LOOP_RPM[i]))) / (log(float(LOOP_RPM[i + 1])) - log(float(LOOP_RPM[i])))
				w[i] = 1.0 - x
				w[i + 1] = x
				break
	var body := smoothstep(0.0, 0.10, rn) * load_g   # the synthesised engine takes over from the idle recording
	for i in _layers.size():
		var v := REV_VOL * sqrt(w[i]) * float(LOOP_GAIN[i]) * body * ramp * _gain * limiter
		if rpm < 100.0:
			v = 0.0
		_apply(_layers[i], v, clampf(rr / float(LOOP_RPM[i]), 0.7, 1.55))
	# recorded rpm levels (rev_set): equal-power cross-fade between the two neighbouring levels by log rpm, each pitched gently by rpm
	if not _lv.is_empty():
		var ln := _lv.size()
		var lw: Array[float] = []
		lw.resize(ln)
		lw.fill(0.0)
		if rr <= float(_rl_rpm[0]):
			lw[0] = 1.0
		elif rr >= float(_rl_rpm[ln - 1]):
			lw[ln - 1] = 1.0
		else:
			for i in ln - 1:
				if rr < float(_rl_rpm[i + 1]):
					var lx := (log(rr) - log(float(_rl_rpm[i]))) / (log(float(_rl_rpm[i + 1])) - log(float(_rl_rpm[i])))
					lw[i] = 1.0 - lx
					lw[i + 1] = lx
					break
		for i in ln:
			var lv := RL_VOL * _rl_vol * sqrt(lw[i]) * body * gk * ramp * _gain * limiter
			if i < _rl_gain.size():
				lv *= float(_rl_gain[i]) * (1.0 + _rl_hi_edge * smoothstep(0.5, 0.95, rn))   # high revs: louder layers, not quieter
			if rpm < 100.0:
				lv = 0.0
			_apply(_lv[i], lv, clampf(pow(rr / (_rl_ref if _rl_ref > 0.0 else float(_rl_rpm[i])), _rl_pow), _rl_pmin, _rl_pmax))
	# BMW high-rpm loop ON TOP of the Challenger's own high levels: same gates as the levels (pedal hold, ramp, limiter, gear-change dip), rises with the revs
	if _bmw_hi_p != null:
		var bv := _bmw_hi_vol * smoothstep(BMW_HI_FROM, BMW_HI_TO, rn) * body * gk * ramp * _gain * limiter
		if rpm < 100.0:
			bv = 0.0
		_apply(_bmw_hi_p, bv, clampf(rr / float(LOOP_RPM[4]), 0.7, 1.55))
	# the single rpm loop (eng_<prefix>_rev0.wav): comes in over the idle while the car speeds up, pitch follows the revs
	if _acc_p != null:
		var hw := smoothstep(HI_FROM, HI_TO, rn) if _hi_p != null else 0.0   # 0..1: how far the high-rpm recording has taken over
		var av := ACC_VOL * smoothstep(0.06, 0.30, rn) * (1.0 - 0.5 * hw) * (load_g / 0.72) * ramp * _gain * limiter
		if rpm < 100.0:
			av = 0.0
		if av >= 0.01 and not _acc_p.playing and not muted:
			_acc_p.play(randf() * _acc_p.stream.get_length() * 0.95)   # start anywhere inside the loop: no "different beginning" each time
		var ap: Vector2 = ACC_PITCH.get(prefix, Vector2(0.80, 1.25))
		_apply(_acc_p, av, lerpf(ap.x, ap.y, smoothstep(1200.0, 7000.0, rr)))
		if _hi_p != null:
			var hv := HI_VOL * hw * (0.6 + 0.4 * _gas_s) * (load_g / 0.72) * ramp * _gain * limiter   # follows the pedal a little, dips on a gear change like the rest
			if rpm < 100.0:
				hv = 0.0
			_hi_cd = maxf(_hi_cd - delta, 0.0)
			var want_hi: bool = hw > 0.25 and _gas_s > 0.3 and not muted and not _stopping
			var drop_hi: bool = _gas_s < 0.15 or hw < 0.12 or _stopping
			if _hi_state == 0:
				hv = 0.0
				if want_hi and _hi_cd <= 0.0:
					if _hi_start_p != null:
						_hi_start_p.volume_linear = HI_START_VOL * gain * _gain
						_hi_start_p.play()
						_hi_wait = _hi_start_p.stream.get_length()
						_hi_state = 1
					else:
						_hi_p.play(0.0)
						_hi_state = 2
			elif _hi_state == 1:
				hv = 0.0
				_hi_wait -= delta
				if _hi_wait <= 0.0:
					_hi_p.play(0.0)   # the start clip ends exactly where the loop begins
					_hi_state = 2
				elif drop_hi:
					_hi_start_p.stop()
					_hi_state = 0
					_hi_cd = 0.5
			else:
				if drop_hi:
					_hi_p.stop()
					if _hi_end_p != null and not muted and not _stopping:
						_hi_end_p.volume_linear = HI_END_VOL * gain * _gain
						_hi_end_p.play()
					_hi_state = 0
					_hi_cd = 0.5
					hv = 0.0
			_apply(_hi_p, hv, lerpf(HI_PITCH.x, HI_PITCH.y, hw))   # narrow pitch range: a loop pitched far from its own rpm sounds thin
	# supercharger: always there while the engine runs, a bit louder / higher with revs and pedal; it dips with the rest on a gear change
	if _sc_p != null:
		var scv := SC_VOL * (0.28 + 0.72 * smoothstep(0.0, 0.55, rn)) * (0.45 + 0.55 * _gas_s) * ramp * _gain * duck
		if rpm < 100.0:
			scv = 0.0
		_apply(_sc_p, scv, lerpf(SC_PITCH_LO, SC_PITCH_HI, smoothstep(IDLE_RPM, REDLINE, rpm)))
	# throttle stomp: the pedal is floored while the car is still slow -> the raw rev layer comes in (fades out once it is rolling)
	if _slam_p != null:
		var sw := smoothstep(0.35, 0.9, _gas_s) * (1.0 - smoothstep(6.0, 14.0, spd)) * smoothstep(0.0, 0.1, rn) * ramp * _gain
		_apply(_slam_p, SLAM_VOL * sw, clampf(rr / SLAM_RPM, 0.7, 1.9))
	# turbo: the whistle spools up with throttle + revs and dies when you lift; lifting hard at boost opens the blow-off valve
	if _turbo_p != null:
		_bov_cd = maxf(_bov_cd - delta, 0.0)
		var boost_t := 0.0
		if running and not _stopping:
			boost_t = smoothstep(0.30, 0.95, _gas_s) * smoothstep(0.15, 0.60, rn)
		_boost = move_toward(_boost, boost_t, delta * (1.5 if boost_t > _boost else 3.0))
		_apply(_turbo_p, (0.0 if rev_set != "" else TURBO_VOL) * _boost * ramp * _gain * duck, lerpf(0.55, 1.5, _boost * (0.4 + 0.6 * rn)))
		if _prev_gas > 0.6 and gas < 0.2 and _boost > 0.4 and _bov_cd <= 0.0 and not muted and not _stopping:
			_bov_p.volume_linear = BOV_VOL * _boost * gain
			_bov_p.pitch_scale = randf_range(0.92, 1.08)
			_bov_p.play()
			_bov_cd = 0.9
			_boost *= 0.4
		_prev_gas = gas
	if _t > START_TIME and _start_p.playing:
		_start_p.stop()


## throttle stomps (rev_set), decided when the pedal is RELEASED: tap (< STOMP_TAP_MAX) = the whole stomp, held longer then released = only the END of a stomp,
## still held = nothing (the rpm sound just continues). Clips come from a shuffled bag (never the same one twice in a row); an older clip fades out, never two at once.
func _stomp_tick(delta: float, gas: float, spd: float) -> void:
	_stomp_hold = maxf(_stomp_hold - delta, 0.0)
	_stomp_cd = maxf(_stomp_cd - delta, 0.0)
	for i in range(_stomp_fading.size() - 1, -1, -1):
		var fp := _stomp_fading[i]
		fp.volume_linear = maxf(fp.volume_linear - delta * 8.0 * M5_STOMP_VOL, 0.0)
		if fp.volume_linear <= 0.01:
			fp.stop()
			_stomp_fading.remove_at(i)
	if not _pedal_down:
		if gas >= STOMP_PRESS:
			_pedal_down = true
			_pedal_t = 0.0
		return
	_pedal_t += delta
	if gas >= STOMP_ARM:
		return
	_pedal_down = false   # released
	if muted or _stopping or not running or _t <= START_TIME or spd > STOMP_MAX_SPEED or _stomp_cd > 0.0:
		return
	if _stomp_bag.is_empty():
		for i in _stomp_clips.size():
			_stomp_bag.append(i)
		_stomp_bag.shuffle()
		if _stomp_bag.size() > 1 and _stomp_bag[_stomp_bag.size() - 1] == _stomp_last:
			var t0: int = _stomp_bag[0]
			_stomp_bag[0] = _stomp_bag[_stomp_bag.size() - 1]
			_stomp_bag[_stomp_bag.size() - 1] = t0
	var k: int = _stomp_bag.pop_back()
	_stomp_last = k
	var tap := _pedal_t < STOMP_TAP_MAX
	var cp := _stomp_clips[k]
	var start_at := 0.0
	if not tap:
		if _stomp_ends.size() == _stomp_clips.size():
			cp = _stomp_ends[k]
		else:
			start_at = cp.stream.get_length() * 0.5   # no _end file: play the second half of the whole clip
	if _stomp_cur != null and _stomp_cur != cp and _stomp_cur.playing:
		_stomp_fading.append(_stomp_cur)
	_stomp_fading.erase(cp)
	cp.volume_linear = M5_STOMP_VOL * gain * (1.0 - smoothstep(4.0, STOMP_MAX_SPEED, spd))
	cp.pitch_scale = randf_range(0.97, 1.03)
	cp.play(start_at)
	_stomp_cur = cp
	_stomp_cd = STOMP_COOLDOWN
	_stomp_hold = minf((cp.stream.get_length() - start_at) * 0.7, 0.9)


## gear change: the sound drops quickly, stays low for a moment and then comes back smoothly (1.0 = no dip)
func _shift_duck() -> float:
	if gearbox == null or gearbox.shift_t <= 0.0:
		return 1.0
	var p := 1.0 - clampf(gearbox.shift_t / gearbox.shift_dur, 0.0, 1.0)   # 0 at the start of the shift, 1 at its end
	var dip := smoothstep(0.0, 0.15, p) * (1.0 - smoothstep(0.4, 1.0, p))
	return 1.0 - gearbox.shift_depth * dip


func _apply(p: AudioStreamPlayer, vol: float, pitch: float) -> void:
	if muted:
		if p.playing:
			p.stop()
		return
	if vol < 0.01:
		if p.playing:
			p.stop()
		return
	if not p.playing:
		p.play()
	p.volume_linear = vol * gain
	p.pitch_scale = pitch
