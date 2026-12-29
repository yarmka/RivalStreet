extends RefCounted
## Procedural footsteps (no audio files): one sound per SURFACE x GAIT x VARIANT, built once and cached.
##
## Every footstep is two contacts, like a real step: a HEEL strike and, a moment later, the TOE / forefoot coming down.
## The delay between them and the hardness of the contact change with the gait (sneak: slow and soft, run: fast and hard,
## land: both feet at once with a body thump). The surface decides what each contact sounds like:
##   concrete  hard sole click + short dull thump + a little grit
##   asphalt   darker click, coarse grit crackle (small stones in the tar)
##   tile      bright sharp tick, hollow ring, a short room reflection
##   sand      no click at all: a soft crunchy swish of grains
##   wet_sand  heavy squelchy press with a small suction pop
##   water     shallow wading: slap, splash noise, bubbles and droplets
##   metal     click + ringing inharmonic plate resonance
##   wood      hollow knock (low modes) + tick, a rare creak
##   grass     soft swish and rustle, almost no impact
##   gravel    dense crunching grains
##   mud       deep suction and bubbling
## Use through FootstepSfx.stream(surface, gait, variant) and FootstepSfx.db_for(surface, gait).

const RATE := 22050

const SURFACES: PackedStringArray = ["concrete", "asphalt", "tile", "sand", "wet_sand", "water", "metal", "wood", "grass", "gravel", "mud"]
const GAITS: PackedStringArray = ["sneak", "walk", "run", "land", "jump"]
const VARIANTS := 3

## Loudness of each surface (dB, added on top of the gait volume): sand and grass swallow the sound, metal and tile ring.
const SURFACE_DB := {
	"concrete": 0.0, "asphalt": 0.0, "tile": 0.0, "sand": 0.0, "wet_sand": -2.0, "water": 0.0,
	"metal": 0.0, "wood": 0.0, "grass": -4.0, "gravel": 0.0, "mud": 0.0,
}

## REAL RECORDINGS (audio/steps/<group>_<gait>_<1..3>.ogg / .wav). Groups: asphalt, concrete, wet_sand, grass, sand, tile, metal, wood, gravel, water, mud (tile/metal/wood/gravel: sound-library clips cut into steps). Originally only 5 groups were recorded (sand + grass: cleaned recordings, same sound); every other surface uses the asphalt recording. A surface not listed here falls back to the old
## procedural sound.
const REAL_GROUP := {
	"concrete": "concrete", "asphalt": "asphalt", "wet_sand": "wet_sand", "grass": "grass",
	"tile": "tile", "metal": "metal", "wood": "wood", "sand": "sand", "water": "water", "gravel": "gravel", "mud": "mud",
}
## Base volume of each gait (dB).
const GAIT_DB := {"sneak": -22.0, "walk": -12.0, "run": -5.5, "land": -2.0, "jump": -14.0}

## heel / toe = strength of the two contacts, delay = seconds from heel to toe, soft = 0 hard attack .. 1 soft attack.
const GAIT := {
	"sneak": {"heel": 0.55, "toe": 0.42, "delay": 0.125, "soft": 0.85, "gear": 0.02},
	"walk": {"heel": 0.80, "toe": 0.55, "delay": 0.082, "soft": 0.45, "gear": 0.05},
	"run": {"heel": 0.70, "toe": 0.95, "delay": 0.042, "soft": 0.10, "gear": 0.09},
	"land": {"heel": 1.00, "toe": 1.00, "delay": 0.012, "soft": 0.20, "gear": 0.14},
	"jump": {"heel": 0.00, "toe": 0.70, "delay": 0.000, "soft": 0.35, "gear": 0.06},
}

static var _cache: Dictionary = {}
static var _warm_queue: Array = []
static var _warm_built: bool = false


static func has_surface(surface: String) -> bool:
	return SURFACES.has(surface)


static func db_for(surface: String, gait: String) -> float:
	return float(SURFACE_DB.get(surface, 0.0)) + float(GAIT_DB.get(gait, -10.0))


static func stream(surface: String, gait: String, variant: int) -> AudioStream:
	if not SURFACES.has(surface):
		surface = "concrete"
	var key := "%s|%s|%d" % [surface, gait, variant % VARIANTS]
	if not _cache.has(key):
		# real recordings: .ogg (asphalt + grass, cut from the walking recordings and compressed) or .wav (concrete, wet sand)
		var base := "res://audio/steps/%s_%s_%d" % [String(REAL_GROUP.get(surface, "")), gait, (variant % VARIANTS) + 1]
		var res: AudioStream = null
		if REAL_GROUP.has(surface):
			for ext in [".ogg", ".wav"]:
				if ResourceLoader.exists(base + ext):
					res = ResourceTrace.load_res(base + ext) as AudioStream
					break
		_cache[key] = res if res != null else _build(surface, gait, variant % VARIANTS)
	return _cache[key]


## Builds ONE not-yet-built stream per call (the controller calls it once a frame after loading, so nothing hitches).
## Returns true while there is still something left to build.
static func warm_next() -> bool:
	if not _warm_built:
		_warm_built = true
		# the surfaces of this map first, the rest afterwards
		var order: Array = ["concrete", "asphalt", "sand", "wet_sand", "water", "tile", "wood", "metal", "grass", "gravel", "mud"]
		for gait in ["walk", "run", "land", "sneak", "jump"]:
			for s in order:
				for v in VARIANTS:
					_warm_queue.append([s, gait, v])
	if _warm_queue.is_empty():
		return false
	var item: Array = _warm_queue.pop_front()
	stream(String(item[0]), String(item[1]), int(item[2]))
	return not _warm_queue.is_empty()


# ------------------------------------------------------------------------------------------------ the step

static func _build(surface: String, gait: String, variant: int) -> AudioStreamWAV:
	var gp: Dictionary = GAIT.get(gait, GAIT["walk"])
	var rng := RandomNumberGenerator.new()
	rng.seed = 7919 * (SURFACES.find(surface) + 1) + 131 * (GAITS.find(gait) + 1) + 17 * (variant + 1)
	var long_tail: bool = surface in ["sand", "wet_sand", "water", "mud", "grass", "gravel", "metal"]
	var dur: float = 0.62 if long_tail else 0.46
	var buf := PackedFloat32Array()
	buf.resize(int(dur * RATE))

	var soft: float = float(gp["soft"])
	var heel: float = float(gp["heel"])
	var toe: float = float(gp["toe"])
	if heel > 0.0:
		_hit(buf, surface, 0.0, heel * rng.randf_range(0.9, 1.1), soft, 1.0, 1.0, rng)
	if toe > 0.0:
		var at: float = float(gp["delay"]) + rng.randf_range(-0.006, 0.006)
		_hit(buf, surface, maxf(at, 0.0), toe * rng.randf_range(0.9, 1.1), soft * 0.8, 1.18, 0.75, rng)

	# foley layer 3: the sole scuffing / dragging a little as it lands and lifts (hard surfaces)
	if gait != "jump" and surface in ["concrete", "asphalt", "tile", "wood", "metal"]:
		var sc_at: float = float(gp["delay"]) * 0.6
		_noise(buf, sc_at, 0.10, 500.0, 3200.0, 0.20 * heel, 0.012, 26.0, rng)
		_grains(buf, sc_at, 0.08, 6, 1800.0, 5000.0, 0.05, 30.0, rng)
	if gait == "land":
		# a landing is the whole body weight: a deep thump and a puff of clothing / gear
		_thump(buf, 0.0, 58.0, 0.75, 20.0, 0.30)
		_noise(buf, 0.0, 0.30, 120.0, 900.0, 0.12, 0.012, 11.0, rng)
	var gear: float = float(gp["gear"])
	if gear > 0.0:
		# soft rustle of clothing and equipment that goes with every step
		_noise(buf, 0.012, 0.22, 180.0, 1200.0, gear, 0.03, 14.0, rng)

	# foley layer 4: the space around the step (short early reflections)
	_room(buf, 0.20 if surface in ["concrete", "asphalt", "tile", "metal", "wood"] else 0.06)
	return _finish(buf)


## Three quiet, dull reflections (12 / 23 / 41 ms): the 'air' that stops a step sounding like a dry sample.
static func _room(buf: PackedFloat32Array, wet: float) -> void:
	var src := buf.duplicate()
	var taps: Array = [[0.012, 0.55], [0.023, 0.40], [0.041, 0.28]]
	for tp in taps:
		var off := int(float(tp[0]) * RATE)
		var g: float = wet * float(tp[1])
		var lp := 0.0
		for i in range(src.size() - off):
			lp = src[i] * 0.35 + lp * 0.65
			buf[i + off] += lp * g


## Normalises (the gait volume is set at playback), fades the tail out and wraps the samples in a stream.
static func _finish(buf: PackedFloat32Array) -> AudioStreamWAV:
	var peak: float = 0.0001
	for i in buf.size():
		peak = maxf(peak, absf(buf[i]))
	var scale: float = 0.9 / peak
	var n := buf.size()
	var fade := int(0.03 * RATE)
	var bytes := PackedByteArray()
	bytes.resize(n * 2)
	for i in n:
		var v: float = buf[i] * scale
		if i > n - fade:
			v *= float(n - i) / float(fade)
		bytes.encode_s16(i * 2, int(clampf(v, -1.0, 1.0) * 30000.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = RATE
	wav.stereo = false
	wav.data = bytes
	return wav


# ------------------------------------------------------------------------------------------------ one contact

## One foot contact on `surface` at `at` seconds. s = strength, k = softness (0..1), fm = frequency multiplier
## (the toe rings higher than the heel), dm = duration multiplier (the toe is shorter).
static func _hit(buf: PackedFloat32Array, surface: String, at: float, s: float, k: float, fm: float, dm: float, rng: RandomNumberGenerator) -> void:
	var atk: float = 0.0004 + 0.006 * k
	match surface:
		"concrete":
			_noise(buf, at, 0.035 * dm, 900.0 * fm, 4200.0, 0.55 * s, atk, 110.0, rng)
			_noise(buf, at, 0.12 * dm, 180.0 * fm, 1500.0, 0.55 * s, atk, 38.0, rng)
			_thump(buf, at, 100.0 * fm, 0.60 * s, 38.0, 0.12)
			_grains(buf, at + 0.01, 0.10, 14, 2500.0, 6500.0, 0.06 * s, 28.0, rng)
		"asphalt":
			_noise(buf, at, 0.05 * dm, 700.0 * fm, 3600.0, 0.62 * s, atk, 70.0, rng)
			_noise(buf, at, 0.13 * dm, 200.0 * fm, 1100.0, 0.38 * s, atk, 32.0, rng)
			_thump(buf, at, 95.0 * fm, 0.60 * s, 36.0, 0.13)
			_grains(buf, at, 0.12, 14, 2500.0, 7500.0, 0.07 * s, 22.0, rng)
		"tile":
			_noise(buf, at, 0.035 * dm, 1800.0 * fm, 7000.0, 1.00 * s, atk, 130.0, rng)
			_modal(buf, at, [420.0 * fm, 840.0 * fm, 2400.0 * fm], [90.0, 130.0, 220.0], [0.10, 0.05, 0.04], 0.12, s, rng)
			_thump(buf, at, 130.0 * fm, 0.35 * s, 50.0, 0.10)
			_noise(buf, at + 0.011, 0.03 * dm, 1800.0, 6000.0, 0.25 * s, atk, 120.0, rng)   # reflection off the nearest wall
		"sand":
			_noise(buf, at, 0.28 * dm, 500.0 * fm, 3200.0, 0.50 * s, 0.012 + 0.01 * k, 11.0, rng)
			_grains(buf, at, 0.26 * dm, 28, 1200.0, 5200.0, 0.12 * s, 9.0, rng)
			_thump(buf, at, 70.0 * fm, 0.22 * s, 28.0, 0.14)
		"wet_sand":
			_noise(buf, at, 0.30 * dm, 250.0 * fm, 1600.0, 0.50 * s, 0.010 + 0.01 * k, 10.0, rng)
			_noise(buf, at, 0.03, 900.0 * fm, 3000.0, 0.35 * s, atk, 100.0, rng)
			_thump(buf, at, 85.0 * fm, 0.55 * s, 30.0, 0.14)
			_bubble(buf, at + 0.09, 220.0 * fm, 0.18 * s, 22.0, rng)                       # the little suction pop
			_grains(buf, at, 0.25, 10, 800.0, 2500.0, 0.07 * s, 12.0, rng)
		"water":
			_noise(buf, at, 0.35 * dm, 700.0 * fm, 7000.0, 0.55 * s, 0.004 + 0.01 * k, 9.0, rng)   # splash
			_noise(buf, at, 0.08, 300.0 * fm, 1500.0, 0.50 * s, atk, 45.0, rng)                    # slap of the foot
			for _b in 3:
				_bubble(buf, at + rng.randf_range(0.01, 0.20), rng.randf_range(500.0, 1400.0), rng.randf_range(0.10, 0.20) * s, 35.0, rng)
			_grains(buf, at, 0.35 * dm, 16, 2500.0, 8000.0, 0.08 * s, 8.0, rng)                    # droplets
			_thump(buf, at, 70.0 * fm, 0.25 * s, 26.0, 0.14)
		"metal":
			_noise(buf, at, 0.03 * dm, 1500.0 * fm, 7500.0, 0.80 * s, atk, 140.0, rng)
			_modal(buf, at, [430.0 * fm, 1130.0 * fm, 2210.0 * fm, 3470.0 * fm, 5200.0 * fm], [45.0, 60.0, 80.0, 100.0, 130.0], [0.10, 0.08, 0.06, 0.04, 0.03], 0.2 * dm, s, rng)
			_thump(buf, at, 150.0 * fm, 0.50 * s, 55.0, 0.10)
		"wood":
			_modal(buf, at, [150.0 * fm, 260.0 * fm, 430.0 * fm], [55.0, 70.0, 95.0], [0.30, 0.16, 0.08], 0.15 * dm, s, rng)
			_noise(buf, at, 0.04 * dm, 900.0 * fm, 3500.0, 0.55 * s, atk, 90.0, rng)
			_thump(buf, at, 100.0 * fm, 0.45 * s, 40.0, 0.12)
			if fm < 1.1 and rng.randf() < 0.12:
				_creak(buf, at + 0.03, 0.22, 0.07 * s, rng)                                     # an old board giving way
		"grass":
			_noise(buf, at, 0.26 * dm, 900.0 * fm, 5500.0, 0.38 * s, 0.014 + 0.01 * k, 12.0, rng)
			_grains(buf, at, 0.24 * dm, 18, 2000.0, 7000.0, 0.06 * s, 9.0, rng)
			_thump(buf, at, 62.0 * fm, 0.25 * s, 26.0, 0.14)
		"gravel":
			_grains(buf, at, 0.30 * dm, int(60.0 * (0.6 + 0.4 * s)), 1500.0, 7500.0, 0.16 * s, 10.0, rng)
			_noise(buf, at, 0.22 * dm, 800.0 * fm, 4500.0, 0.26 * s, atk + 0.002, 14.0, rng)
			_thump(buf, at, 90.0 * fm, 0.35 * s, 34.0, 0.12)
		"mud":
			_noise(buf, at, 0.40 * dm, 150.0 * fm, 900.0, 0.60 * s, 0.015, 7.0, rng)
			_bubble(buf, at + 0.05, rng.randf_range(150.0, 320.0), 0.25 * s, 14.0, rng)
			_bubble(buf, at + 0.16, rng.randf_range(150.0, 320.0), 0.18 * s, 14.0, rng)
			_thump(buf, at, 60.0 * fm, 0.50 * s, 20.0, 0.18)
			_noise(buf, at + 0.20, 0.15, 200.0, 1200.0, 0.30 * s, 0.05, 12.0, rng)             # the foot pulling out
		_:
			_noise(buf, at, 0.05, 1000.0, 5000.0, 0.8 * s, atk, 90.0, rng)
			_thump(buf, at, 110.0 * fm, 0.5 * s, 40.0, 0.12)


# ------------------------------------------------------------------------------------------------ building blocks

## Band-limited noise burst: attack (s, 0 = instant), exponential decay (1/s).
static func _noise(buf: PackedFloat32Array, at: float, dur: float, f_lo: float, f_hi: float, gain: float, attack: float, decay: float, rng: RandomNumberGenerator) -> void:
	var start := int(at * RATE)
	var n := int(dur * RATE)
	var a1 := exp(-TAU * minf(f_hi, RATE * 0.45) / float(RATE))
	var a2 := exp(-TAU * f_lo / float(RATE))
	var l1 := 0.0
	var l2 := 0.0
	for i in n:
		var idx := start + i
		if idx >= buf.size():
			break
		var t := float(i) / float(RATE)
		var w := rng.randf_range(-1.0, 1.0)
		l1 = w * (1.0 - a1) + l1 * a1
		l2 = w * (1.0 - a2) + l2 * a2
		var env := exp(-t * decay)
		if attack > 0.0 and t < attack:
			env *= t / attack
		buf[idx] += (l1 - l2) * env * gain * 3.2


## Low thump: a sine that drops in pitch right after the hit (the body of the footfall).
static func _thump(buf: PackedFloat32Array, at: float, freq: float, gain: float, decay: float, dur: float) -> void:
	var start := int(at * RATE)
	var n := int(dur * RATE)
	var ph := 0.0
	for i in n:
		var idx := start + i
		if idx >= buf.size():
			break
		var t := float(i) / float(RATE)
		ph += TAU * freq * (1.0 + 0.6 * exp(-t * 60.0)) / float(RATE)
		buf[idx] += sin(ph) * exp(-t * decay) * gain


## A handful of damped sine modes (the ring of a plate, a board, a tile). Slightly detuned per call so no two steps ring alike.
static func _modal(buf: PackedFloat32Array, at: float, freqs: Array, decays: Array, gains: Array, dur: float, strength: float, rng: RandomNumberGenerator) -> void:
	var start := int(at * RATE)
	var n := int(dur * RATE)
	for m in freqs.size():
		var f: float = float(freqs[m]) * rng.randf_range(0.985, 1.015)
		var d: float = float(decays[m])
		var g: float = float(gains[m]) * strength
		for i in n:
			var idx := start + i
			if idx >= buf.size():
				break
			var t := float(i) / float(RATE)
			buf[idx] += sin(TAU * f * t) * exp(-t * d) * g


## Many tiny random clicks (grains of sand, stones, droplets, blades of grass). `decay` thins them out over `dur`.
static func _grains(buf: PackedFloat32Array, at: float, dur: float, count: int, f_lo: float, f_hi: float, gain: float, decay: float, rng: RandomNumberGenerator) -> void:
	var span: float = 1.0 - exp(-decay * dur)
	for c in count:
		var t0: float = -log(1.0 - rng.randf() * span) / decay        # more grains early, fewer late
		var f: float = rng.randf_range(f_lo, f_hi)
		var amp: float = rng.randf_range(0.35, 1.0) * gain
		var start := int((at + t0) * RATE)
		var n := int(0.0035 * RATE)
		# a grain is a tiny burst of FILTERED NOISE (not a sine: sines sound like bells / piano keys)
		var a1: float = exp(-TAU * minf(f, RATE * 0.45) / float(RATE))
		var lp := 0.0
		for i in n:
			var idx := start + i
			if idx >= buf.size():
				break
			var t := float(i) / float(RATE)
			lp = rng.randf_range(-1.0, 1.0) * (1.0 - a1) + lp * a1
			buf[idx] += lp * exp(-t * 1400.0) * amp * 5.0


## A water / mud bubble: a sine that climbs in pitch while it fades.
static func _bubble(buf: PackedFloat32Array, at: float, f0: float, gain: float, decay: float, _rng: RandomNumberGenerator) -> void:
	var start := int(at * RATE)
	var n := int(0.09 * RATE)
	var ph := 0.0
	for i in n:
		var idx := start + i
		if idx >= buf.size():
			break
		var t := float(i) / float(RATE)
		ph += TAU * f0 * (1.0 + 4.0 * t) / float(RATE)
		buf[idx] += sin(ph) * exp(-t * decay) * minf(t / 0.004, 1.0) * gain


## Wooden creak: a falling, buzzy tone.
static func _creak(buf: PackedFloat32Array, at: float, dur: float, gain: float, rng: RandomNumberGenerator) -> void:
	var start := int(at * RATE)
	var n := int(dur * RATE)
	var ph := 0.0
	var f0: float = rng.randf_range(300.0, 460.0)
	for i in n:
		var idx := start + i
		if idx >= buf.size():
			break
		var t := float(i) / float(RATE)
		ph += TAU * f0 * (1.0 - 0.35 * t / dur) / float(RATE)
		var buzz: float = sin(ph) + 0.5 * sin(2.0 * ph + 0.7) + 0.3 * sin(3.0 * ph) * (0.6 + 0.4 * sin(t * 140.0))
		buf[idx] += buzz * sin(PI * t / dur) * gain
