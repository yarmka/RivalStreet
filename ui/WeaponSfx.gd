extends RefCounted
## Procedural weapon sounds (no audio files needed).
## UI: open = soft click, tick = short click (arrows), equip = metallic clack-clack.
## Weapon: shot (3 random variants, M4 / 5.56 NATO: supersonic crack ~6 kHz + muzzle blast ~250-300 Hz + outdoor tail), dry (empty click),
##         mag_out / mag_in / bolt (reload parts). Streams are built once and cached.
## Use through:  const WeaponSfx = preload("res://ui/WeaponSfx.gd");  WeaponSfx.play(parent_node, "equip")

const GameSfx = preload("res://audio/GameSfx.gd")

const RATE := 44100
const SHOT_RATE := 32000
static var _cache: Dictionary = {}

## Recorded sounds (audio/sfx/weapons, see audio/GameSfx.gd) replace the procedural ones for these kinds. When a file is
## missing the procedural sound listed here is used instead, so the game never goes silent.
##   m4_shot / sniper_shot (+ _mid 30-80 m, _far > 80 m: the distance versions were baked offline), whiz, whiz_close
const FALLBACK := {
	"m4_shot": "shot0", "m4_shot_mid": "shotm0", "m4_shot_far": "shotf0",
	"sniper_shot": "shot1", "sniper_shot_mid": "shotm1", "sniper_shot_far": "shotf1",
	"beretta_shot": "shot2", "beretta_shot_mid": "shotm2", "beretta_shot_far": "shotf2",
}


## pitch: playback speed (1.0 = normal). "shot" picks one of the 3 variants at random.
static func play(host: Node, kind: String, volume_db: float = -5.0, pitch: float = 1.0) -> void:
	if host == null or not host.is_inside_tree():
		return
	if kind == "shot":
		kind = "shot%d" % (randi() % 3)
	var p := AudioStreamPlayer.new()
	p.stream = stream(kind)
	p.volume_db = volume_db
	p.pitch_scale = pitch
	p.bus = "SFX" if AudioServer.get_bus_index("SFX") != -1 else "Master"
	if kind.ends_with("_shot") or kind.ends_with("_layer") or kind.begins_with("shot"):
		p.bus = _verb_bus()   # gunshots go through the room reverb (wetter indoors, almost dry outside)
	host.add_child(p)
	p.finished.connect(p.queue_free)
	p.play()


## Bus that only holds a reverb; its wetness follows how enclosed the player is (set_environment).
static func _verb_bus() -> StringName:
	var i := AudioServer.get_bus_index("ShotVerb")
	if i == -1:
		AudioServer.add_bus()
		i = AudioServer.bus_count - 1
		AudioServer.set_bus_name(i, "ShotVerb")
		AudioServer.set_bus_send(i, "SFX" if AudioServer.get_bus_index("SFX") != -1 else "Master")
		var r := AudioEffectReverb.new()
		r.dry = 1.0
		r.wet = 0.03
		r.room_size = 0.3
		r.damping = 0.6
		AudioServer.add_bus_effect(i, r)
	return &"ShotVerb"


## enclosed: 0 = open field ... 1 = small closed room.
static func set_environment(enclosed: float) -> void:
	var i := AudioServer.get_bus_index("ShotVerb")
	if i == -1:
		_verb_bus()
		i = AudioServer.get_bus_index("ShotVerb")
	var r := AudioServer.get_bus_effect(i, 0) as AudioEffectReverb
	if r != null:
		r.wet = lerpf(0.03, 0.30, enclosed)
		r.room_size = lerpf(0.3, 0.65, enclosed)


## Plays a sound at a place in the world (other players' sounds): quieter and duller with distance.
static func play_at(host: Node, kind: String, pos: Vector3, volume_db: float = -6.0, pitch: float = 1.0) -> void:
	if host == null or not host.is_inside_tree():
		return
	var p := AudioStreamPlayer3D.new()
	p.stream = stream(kind)
	p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	p.unit_size = 4.0
	p.max_distance = 45.0
	p.max_db = 0.0
	p.volume_db = volume_db
	p.pitch_scale = pitch
	p.attenuation_filter_cutoff_hz = 9000.0
	p.bus = "SFX" if AudioServer.get_bus_index("SFX") != -1 else "Master"
	host.add_child(p)
	p.global_position = pos
	p.finished.connect(p.queue_free)
	p.play()


## The sounds of MY actions (reload parts, empty click, equip, scope zoom) are also sent to the other players,
## who hear them from where I stand. Menu sounds never go through here.
static func net(host: Node, kind: String, volume_db: float = -6.0, pitch: float = 1.0) -> void:
	if host == null or not host.is_inside_tree():
		return
	var tree := host.get_tree()
	var lan := tree.get_first_node_in_group("lan_net")
	var pl := tree.get_first_node_in_group("player") as Node3D
	if lan != null and pl != null and lan.has_method("send_sfx"):
		lan.call("send_sfx", kind, pl.global_position + Vector3(0.0, 1.2, 0.0), volume_db, pitch)


## Builds the shot sounds once (call it early so the first shot does not stutter).
## أصوات الأسلحة المسجلة (تتحمل واحد واحد من WarmUp).
const WARM_SOUND_IDS: Array[String] = ["m4_shot", "m4_shot_mid", "m4_shot_far", "sniper_shot", "sniper_shot_mid", "sniper_shot_far",
		"beretta_shot", "beretta_shot_mid", "beretta_shot_far", "whiz", "whiz_close", "impact_car", "impact_metal", "impact_hard"]


## الأنواع اللي تتبنى بالكود (WarmUp يبني نوع واحد في كل خطوة).
static func warm_kinds() -> Array:
	var kinds: Array = ["akm_layer", "uzi_layer", "hit", "hit_head", "dry", "mag_out", "mag_in", "bolt", "rocket_in", "rpg_shot", "boom", "boom_m", "boom_f"]
	if not (GameSfx.has("m4_shot") and GameSfx.has("sniper_shot")):
		# only without the recordings: build the procedural shots (they cost startup time, so they are skipped otherwise)
		kinds.append_array(["shot0", "shot1", "shot2", "shotm0", "shotm1", "shotm2", "shotf0", "shotf1", "shotf2"])
	if not (GameSfx.has("whiz") and GameSfx.has("whiz_close")):
		kinds.append_array(["whiz", "whiz_close"])
	return kinds


static func warm_up() -> void:
	# the recorded weapon sounds are loaded now (the first shot must not stutter)
	# (WarmUp no longer calls this: it does the same work one item per step, with an equal pause between the steps)
	GameSfx.warm_up(PackedStringArray(WARM_SOUND_IDS))
	for k in warm_kinds():
		stream(k)


static func stream(kind: String) -> AudioStream:
	if GameSfx.has(kind):
		var real: AudioStream = GameSfx.stream(kind)   # one of the recorded takes (never the same twice in a row)
		if real != null:
			return real
	var key: String = String(FALLBACK.get(kind, kind))
	if not _cache.has(key):
		_cache[key] = _build(key)
	return _cache[key]


## One metallic click starting at `at` seconds into the buffer.
static func _click(buf: PackedFloat32Array, at: float, gain: float, pitch: float, body: float) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(at * 1000.0) + int(pitch)
	var start := int(at * RATE)
	var clk_n := int(0.075 * RATE)
	var freqs := [1750.0, 2870.0, 4310.0, 6120.0]
	for i in clk_n:
		if start + i >= buf.size():
			break
		var t := float(i) / float(RATE)
		var v := rng.randf_range(-1.0, 1.0) * exp(-t * 900.0) * 0.9          # the "tick" transient
		for k in freqs.size():
			v += sin(TAU * float(freqs[k]) * pitch * t) * exp(-t * (70.0 + 55.0 * k)) * (0.42 / float(k + 1))
		v += sin(TAU * 95.0 * t) * exp(-t * 55.0) * body                      # low thump
		buf[start + i] += v * gain


## ضربة معدن/بلاستيك قصيرة وجافة (بدل الرنين الطويل): نقرة عالية + رنين معدني يخمد خلال ~10 م.ث + جسم منخفض قصير.
static func _impact(buf: PackedFloat32Array, at: float, gain: float, f_body: float, f_ring: float, hard: float, seed_val: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	var start := int(at * RATE)
	var n := int(0.07 * RATE)
	var prev := 0.0
	for i in n:
		if start + i >= buf.size():
			break
		var t := float(i) / float(RATE)
		var w := rng.randf_range(-1.0, 1.0)
		var v := (w - prev) * exp(-t * 420.0) * 0.55 * hard
		prev = w
		v += sin(TAU * f_ring * t) * exp(-t * 360.0) * 0.30
		v += sin(TAU * f_ring * 1.53 * t + 1.0) * exp(-t * 520.0) * 0.18
		v += sin(TAU * f_body * t) * exp(-t * 170.0) * 0.55
		buf[start + i] += v * gain * smoothstep(0.0, 0.0006, t)


## ضربة + انعكاس قصير (~15 م.ث) على الجزء العالي، كما يحصل في الغرف/بين الجدران.
static func _hit(buf: PackedFloat32Array, at: float, gain: float, f_body: float, f_ring: float, hard: float, seed_val: int) -> void:
	_impact(buf, at, gain, f_body, f_ring, hard, seed_val)
	_impact(buf, at + 0.015, gain * 0.20, f_body * 0.5, f_ring, hard * 0.35, seed_val + 100)


static func _to_wav(buf: PackedFloat32Array, rate: int, peak: float = 26000.0) -> AudioStreamWAV:
	var n := buf.size()
	var bytes := PackedByteArray()
	bytes.resize(n * 2)
	for i in n:
		bytes.encode_s16(i * 2, int(clampf(buf[i], -1.0, 1.0) * peak))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = rate
	wav.stereo = false
	wav.data = bytes
	return wav


## Band-limited noise burst (one-pole high-pass/low-pass pair). decay > 0: exponential decay;
## decay <= 0: half-sine envelope with a little rough modulation (friction / scrape).
static func _noise(buf: PackedFloat32Array, at: float, dur: float, f_lo: float, f_hi: float, gain: float, decay: float, seed_val: int, rate: int = RATE) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	var start := int(at * rate)
	var n := int(dur * rate)
	var a1 := exp(-TAU * f_hi / float(rate))
	var a2 := exp(-TAU * f_lo / float(rate))
	var l1 := 0.0
	var l2 := 0.0
	for i in n:
		var idx := start + i
		if idx >= buf.size():
			break
		var t := float(i) / float(rate)
		var w := rng.randf_range(-1.0, 1.0)
		l1 = w * (1.0 - a1) + l1 * a1
		l2 = w * (1.0 - a2) + l2 * a2
		var env := 0.0
		if decay > 0.0:
			env = exp(-t * decay)
		else:
			env = sin(PI * t / dur) * (0.65 + 0.35 * sin(t * 520.0 + float(seed_val)))
		buf[idx] += (l1 - l2) * env * gain * 3.2


## Damped metallic / plastic knock: 4 inharmonic partials (metal = 0 -> mostly the fundamental, 1 -> bell-like ring).
static func _knock(buf: PackedFloat32Array, at: float, freq: float, decay: float, gain: float, metal: float = 0.5, rate: int = RATE) -> void:
	var start := int(at * rate)
	var n := int(minf(0.45, 7.0 / decay) * rate)
	var ratios := [1.0, 2.76, 5.40, 8.93]
	var amps := [1.0, 0.55 * metal, 0.35 * metal, 0.20 * metal]
	for i in n:
		var idx := start + i
		if idx >= buf.size():
			break
		var t := float(i) / float(rate)
		var v := 0.0
		for k in 4:
			v += sin(TAU * freq * float(ratios[k]) * t) * float(amps[k]) * exp(-t * decay * (1.0 + 0.9 * float(k)))
		buf[idx] += v * gain


## M4 / 5.56x45 rifle shot, outdoors. Measured traits: muzzle blast = deep "boom" centred ~250-315 Hz,
## supersonic ballistic crack = sharp N-wave (< 3 ms) centred ~6 kHz, then a long low-passed reverberant tail.
static func _shot_buf(variant: int) -> PackedFloat32Array:
	var n := int(0.95 * RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	var tail := PackedFloat32Array()
	tail.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7000 + variant * 131
	var blast_f := 270.0 + 22.0 * float(variant)
	var v_amp := 1.0 - 0.06 * float(variant)
	# 1) ballistic crack: ~1.5 ms bipolar N-wave around 6 kHz
	for i in int(0.004 * RATE):
		var t := float(i) / float(RATE)
		buf[i] += sin(TAU * 6000.0 * t) * exp(-t * 1500.0) * 1.05
		buf[i] += (rng.randf_range(-1.0, 1.0) - 0.0) * exp(-t * 1100.0) * 0.55
	# 2) sharp "tak" of the muzzle report (1.5-6 kHz)
	_noise(buf, 0.0, 0.05, 1500.0, 6500.0, 0.55 * v_amp, 170.0, 11 + variant, RATE)
	# 3) muzzle blast body: noise 80-900 Hz plus a resonance at ~blast_f
	_noise(buf, 0.0, 0.18, 80.0, 900.0, 1.45 * v_amp, 30.0, 23 + variant, RATE)
	for i in int(0.16 * RATE):
		var t := float(i) / float(RATE)
		buf[i] += sin(TAU * blast_f * t + 0.4 * sin(TAU * 31.0 * t)) * exp(-t * 36.0) * 0.85
	# 4) chest thump: sweep 150 -> 52 Hz
	var ph := 0.0
	for i in int(0.14 * RATE):
		var t := float(i) / float(RATE)
		ph += TAU * lerpf(150.0, 52.0, minf(t * 16.0, 1.0)) / float(RATE)
		buf[i] += sin(ph) * exp(-t * 24.0) * 0.9
	# 5) bolt-carrier / gas-system mechanical clack right after the shot (quiet)
	_knock(buf, 0.058, 1350.0, 190.0, 0.07, 0.8, RATE)
	_noise(buf, 0.056, 0.03, 700.0, 3500.0, 0.10, 220.0, 41 + variant, RATE)
	# 6) outdoor tail: low-passed noise (rises over ~10 ms, then decays), the echoes are copies of it
	var lp := 0.0
	var lp2 := 0.0
	for i in n:
		var t := float(i) / float(RATE)
		var w := rng.randf_range(-1.0, 1.0)
		lp = lerpf(w, lp, 0.90)
		lp2 = lerpf(lp, lp2, 0.80)
		tail[i] = lp2 * minf(t * 120.0, 1.0) * exp(-t * 5.2) * 3.6
	for i in n:
		buf[i] += tail[i] * 0.55
	var d1 := int((0.115 + 0.012 * float(variant)) * RATE)
	var d2 := int((0.290 + 0.020 * float(variant)) * RATE)
	for i in range(n - 1, d2 - 1, -1):
		buf[i] += tail[i - d1] * 0.20 + tail[i - d2] * 0.11
	for i in range(d1, d2):
		buf[i] += tail[i - d1] * 0.20
	for i in n:
		buf[i] = tanh(buf[i] * 0.62) * 0.95
	return buf


## Extra character layers (played on top of the recorded shot) and the hit-marker ticks.
static func _extra(kind: String) -> AudioStreamWAV:
	var n := int(0.3 * RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	match kind:
		"akm_layer":   # 7.62x39: heavier low thump + a wider, rougher blast
			var ph := 0.0
			for i in int(0.2 * RATE):
				var t := float(i) / float(RATE)
				ph += TAU * lerpf(135.0, 42.0, minf(t * 14.0, 1.0)) / float(RATE)
				buf[i] += sin(ph) * exp(-t * 17.0) * 0.9
			_noise(buf, 0.0, 0.14, 60.0, 700.0, 0.9, 26.0, 301, RATE)
			_noise(buf, 0.0, 0.03, 2200.0, 7000.0, 0.35, 220.0, 302, RATE)
		"uzi_layer":   # 9 mm open bolt: sharp snap + a quick mechanical clack, short tail
			_noise(buf, 0.0, 0.035, 2500.0, 9000.0, 0.75, 260.0, 311, RATE)
			_knock(buf, 0.0, 2300.0, 300.0, 0.35, 0.8, RATE)
			_knock(buf, 0.014, 900.0, 130.0, 0.25, 0.7, RATE)
		"hit":         # body hit marker: short dry tick
			_knock(buf, 0.0, 1900.0, 330.0, 0.6, 0.5, RATE)
			_noise(buf, 0.0, 0.02, 2000.0, 6000.0, 0.25, 300.0, 321, RATE)
		"hit_head":    # headshot marker: higher, ringing, with a low thud
			_knock(buf, 0.0, 3100.0, 170.0, 0.65, 0.9, RATE)
			_knock(buf, 0.0, 1500.0, 220.0, 0.35, 0.6, RATE)
			_knock(buf, 0.0, 170.0, 70.0, 0.55, 0.2, RATE)
	for i in n:
		buf[i] = tanh(buf[i] * 0.9)
	return _to_wav(buf, RATE, 24000.0)


## تأثير المسافة: كل ما بعدت الطلقة تفقد الأصوات العالية (كتمة) ويظهر صدى من الجبال/المباني.
## level 1 = متوسطة (30-80 م)، level 2 = بعيدة (أكثر من 80 م).
static func _distance_fx(src: PackedFloat32Array, level: int) -> AudioStreamWAV:
	var fc := 3600.0 if level == 1 else 900.0
	var a := exp(-TAU * fc / float(RATE))
	var x := src.duplicate()
	for _pass in (1 if level == 1 else 3):
		var l := 0.0
		for i in x.size():
			l = x[i] * (1.0 - a) + l * a
			x[i] = l
	var extra := int((0.55 if level == 1 else 1.25) * float(RATE))
	var out := PackedFloat32Array()
	out.resize(x.size() + extra)
	for i in x.size():
		out[i] = x[i]
	var taps: Array = [[0.16, 0.32], [0.37, 0.18]] if level == 1 else [[0.23, 0.55], [0.51, 0.40], [0.84, 0.27], [1.20, 0.15]]
	for tp in taps:
		var d := int(float(tp[0]) * float(RATE))
		var g := float(tp[1])
		for i in x.size():
			if i + d < out.size():
				out[i + d] += x[i] * g
	var gain := 1.6 if level == 1 else 3.4 # الفلتر يسحب طاقة، نعوّضها (الصوت الكلي يتحكم فيه الـ player حسب المسافة)
	for i in out.size():
		out[i] = tanh(out[i] * gain * 0.62) * 0.95
	return _to_wav(out, RATE)


## طلقة لاعب آخر: الصوت يخرج من مكانه (يميل لجهته)، يتأخر حسب المسافة (سرعة الصوت)،
## ويصير أخف ومكتوماً مع صدى كل ما بعد.
static func play_remote_shot(host: Node, from: Vector3, weapon: String = "m4") -> void:
	if host == null or not host.is_inside_tree():
		return
	var cam := host.get_viewport().get_camera_3d()
	if cam == null:
		return
	var d := cam.global_position.distance_to(from)
	if d > 420.0:
		return   # the sniper can be heard up to 400 m (very quietly)
	var base: String = "sniper_shot" if weapon == "sniper" else ("beretta_shot" if weapon == "pistol" else "m4_shot")   # the sniper rifle sounds like itself from far away too
	var kind: String = base
	if d >= 80.0:
		kind = base + "_far"
	elif d >= 30.0:
		kind = base + "_mid"
	var p := AudioStreamPlayer3D.new()
	p.stream = stream(kind)
	p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	p.unit_size = 14.0
	p.max_distance = 300.0
	p.max_db = 2.0
	p.volume_db = -1.0 - clampf(d / 260.0, 0.0, 1.0) * 10.0
	if d >= 260.0:
		# 260-420 m: no distance roll-off any more (it would make the shot inaudible), a fixed very quiet level that still pans to its side
		p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED
		p.max_distance = 0.0
		p.volume_db = lerpf(-15.0, -24.0, clampf((d - 260.0) / 160.0, 0.0, 1.0))
	p.attenuation_filter_cutoff_hz = 20500.0 if d < 30.0 else 6000.0
	p.pitch_scale = randf_range(0.96, 1.04) * (1.0 if d < 80.0 else 0.94) # البعيد يبدو أغلظ
	p.bus = "SFX" if AudioServer.get_bus_index("SFX") != -1 else "Master"
	host.add_child(p)
	p.global_position = from
	p.finished.connect(p.queue_free)
	var delay := minf(d / 343.0, 0.9) # الصوت أبطأ من الضوء: البعيد يوصل متأخر
	if delay > 0.04:
		host.get_tree().create_timer(delay).timeout.connect(func() -> void:
			if is_instance_valid(p):
				p.play())
	else:
		p.play()


## A supersonic bullet passing near the listener: a snapping crack (when very close) + a fast downward "zzzip".
## Plays at the point of closest approach as a 3D sound, so it pans past the head. Nothing for far misses.
static func whiz(host: Node, from: Vector3, to: Vector3) -> void:
	if host == null or not host.is_inside_tree():
		return
	var cam := host.get_viewport().get_camera_3d()
	if cam == null:
		return
	var ab := to - from
	var l2 := ab.length_squared()
	if l2 < 0.01:
		return
	var t := clampf((cam.global_position - from).dot(ab) / l2, 0.0, 1.0)
	if t >= 0.999:
		return # the bullet ended before reaching the listener
	var pt := from + ab * t
	var d := cam.global_position.distance_to(pt)
	if d > 10.0 or d < 0.03:
		return
	var p := AudioStreamPlayer3D.new()
	p.stream = stream("whiz_close" if d < 2.0 else "whiz")
	p.unit_size = 5.0
	p.max_distance = 40.0
	p.volume_db = lerpf(4.0, -12.0, clampf(d / 10.0, 0.0, 1.0))
	p.pitch_scale = randf_range(0.93, 1.1)
	p.bus = "SFX" if AudioServer.get_bus_index("SFX") != -1 else "Master"
	host.add_child(p)
	p.global_position = pt
	p.finished.connect(p.queue_free)
	p.play()


## رصاصة تعدي بجانب الرأس: طقّة حادة (موجة الصدمة N-wave) + "فِيييت" قصير يهبط تردده بسرعة (دوبلر)،
## بدون نغمة ثابتة. القريب جداً فيه ضغطة هواء منخفضة. المدة قصيرة (~0.2 ث) مثل الواقع.
static func _whiz(close: bool) -> AudioStreamWAV:
	var n := int(0.28 * RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 313 if close else 717
	# 1) N-wave: ضغط ثم تخلخل خلال ~1 ms، ثم نرفع الترددات العالية (فرق أول) فتصير طقّة جافة
	var crack := PackedFloat32Array()
	crack.resize(int(0.008 * RATE))
	for i in crack.size():
		var t := float(i) / float(RATE)
		var nw := (1.0 - 2.0 * minf(t / 0.0012, 1.0)) * exp(-t * 650.0)
		crack[i] = nw + rng.randf_range(-1.0, 1.0) * exp(-t * 1200.0) * 0.5
	var amp := 2.4 if close else 1.1
	for i in range(1, crack.size()):
		buf[i] += (crack[i] - crack[i - 1]) * amp
	# 2) الـ "زيب": ضجيج عريض الحزمة؛ الجزء العالي أولاً ثم الأوطى بعده (تردد يهبط)
	var zg := 1.5 if close else 0.9
	_noise(buf, 0.0015, 0.07, 3800.0, 11000.0, zg, 38.0, 801, RATE)
	_noise(buf, 0.018, 0.10, 2000.0, 6000.0, zg * 0.75, 26.0, 802, RATE)
	_noise(buf, 0.045, 0.14, 1200.0, 3200.0, zg * 0.45, 18.0, 803, RATE)
	if close:
		# ضغطة الهواء من الرصاصة وهي تقطع جنب الأذن
		_noise(buf, 0.0, 0.05, 150.0, 900.0, 0.6, 60.0, 804, RATE)
	for i in n:
		buf[i] = tanh(buf[i] * 0.8) * 0.95
	return _to_wav(buf, RATE)



## RPG launch: sharp blast + hiss of the rocket motor (22 kHz is enough: all low / mid content).
static func _rpg_shot() -> AudioStreamWAV:
	var r := 22050
	var n := int(1.5 * r)
	var buf := PackedFloat32Array()
	buf.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 777
	var lp := 0.0
	var lp2 := 0.0
	var ph := 0.0
	for i in n:
		var t := float(i) / float(r)
		var w := rng.randf_range(-1.0, 1.0)
		lp = lerpf(lp, w, 0.45)
		lp2 = lerpf(lp2, lp, 0.6)
		ph += TAU * (60.0 + 90.0 * exp(-t * 14.0)) / float(r)
		var v := sin(ph) * exp(-t * 7.0) * 1.1                 # thump
		v += lp * exp(-t * 11.0) * 1.6                          # blast
		v += w * exp(-t * 90.0) * 0.8                           # crack
		v += (lp - lp2) * 0.9 * smoothstep(0.0, 0.18, t) * exp(-t * 2.6)   # motor hiss
		buf[i] = v
	for i in n:
		buf[i] = tanh(buf[i] * 0.9)
	return _to_wav(buf, r)


## Big explosion: sub-bass thump, heavy low noise body, crack and a long rumbling tail.
static func _boom_buf() -> PackedFloat32Array:
	var r := 22050
	var n := int(3.4 * r)
	var buf := PackedFloat32Array()
	buf.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	var lp := 0.0
	var lp2 := 0.0
	var lp3 := 0.0
	var ph := 0.0
	for i in n:
		var t := float(i) / float(r)
		var w := rng.randf_range(-1.0, 1.0)
		lp = lerpf(lp, w, 0.30)
		lp2 = lerpf(lp2, lp, 0.30)
		lp3 = lerpf(lp3, lp2, 0.18)
		ph += TAU * (27.0 + 60.0 * exp(-t * 4.5)) / float(r)
		var v := sin(ph) * exp(-t * 1.5) * 1.15                      # sub thump
		v += lp2 * exp(-t * 2.0) * 3.0                                # body
		v += w * exp(-t * 70.0) * 0.9                                 # crack
		v += lp3 * 3.2 * smoothstep(0.08, 0.5, t) * exp(-t * 0.95) * (0.65 + 0.35 * sin(t * 15.0))   # rumble tail
		buf[i] = v * smoothstep(0.0, 0.004, t)
	for i in n:
		buf[i] = tanh(buf[i] * 0.85)
	return buf


static func _boom() -> AudioStreamWAV:
	return _to_wav(_boom_buf(), 22050)


## انفجار بعيد. level 1 = متوسط (45-130 م): الأصوات العالية تضعف (الهواء يمتصها) + صدى. level 2 = بعيد (أكثر من 130 م):
## مكتوم جداً، يبقى الدمدمة المنخفضة فقط (~350 هرتز وأقل)، وصدى طويل من التضاريس. (تأخير الصوت حسب المسافة يتم عند التشغيل.)
static func _boom_far(level: int) -> AudioStreamWAV:
	var r := 22050
	var x := _boom_buf()
	var fc := 1500.0 if level == 1 else 350.0
	var a := exp(-TAU * fc / float(r))
	for _pass in (2 if level == 1 else 4):
		var l := 0.0
		for i in x.size():
			l = x[i] * (1.0 - a) + l * a
			x[i] = l
	var extra := int((1.4 if level == 1 else 3.8) * float(r))
	var out := PackedFloat32Array()
	out.resize(x.size() + extra)
	for i in x.size():
		out[i] = x[i]
	var taps: Array = [[0.35, 0.35], [0.80, 0.20]] if level == 1 else [[0.45, 0.55], [0.95, 0.42], [1.55, 0.30], [2.30, 0.20], [3.10, 0.12]]
	for tp in taps:
		var d := int(float(tp[0]) * float(r))
		var g := float(tp[1])
		for i in x.size():
			if i + d < out.size():
				out[i + d] += x[i] * g
	var peak := 0.001
	for i in out.size():
		peak = maxf(peak, absf(out[i]))
	var k := 0.92 / peak   # the filter removed energy: bring it back to a full-scale level (distance volume is set by the player)
	for i in out.size():
		out[i] = tanh(out[i] * k * 1.1) * 0.95
	return _to_wav(out, r)


static func _build(kind: String) -> AudioStreamWAV:
	if kind == "akm_layer" or kind == "uzi_layer" or kind == "hit" or kind == "hit_head":
		return _extra(kind)
	if kind == "rpg_shot":
		return _rpg_shot()
	if kind == "boom":
		return _boom()
	if kind == "boom_m" or kind == "boom_f":
		return _boom_far(1 if kind == "boom_m" else 2)
	if kind == "whiz" or kind == "whiz_close":
		return _whiz(kind == "whiz_close")
	if kind.begins_with("shotm") or kind.begins_with("shotf"):
		# طلقة بعيدة: shotm = متوسطة (مكتومة قليلاً + صدى خفيف)، shotf = بعيدة جداً (مكتومة + صدى طويل)
		return _distance_fx(_shot_buf(int(kind.substr(5))), 1 if kind.begins_with("shotm") else 2)
	if kind.begins_with("shot"):
		return _to_wav(_shot_buf(int(kind.substr(4))), RATE)
	var n := int((0.6 if kind in ["mag_out", "mag_in", "bolt", "rocket_in"] else 0.32) * RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	match kind:
		"open":
			_click(buf, 0.0, 0.55, 0.8, 0.5)
			var rng := RandomNumberGenerator.new()
			rng.seed = 5
			var lp := 0.0
			for i in int(0.14 * RATE):
				var t := float(i) / float(RATE)
				lp = lerpf(rng.randf_range(-1.0, 1.0), lp, 0.86)
				buf[i] += lp * sin(PI * t / 0.14) * 0.16   # faint whoosh
		"tick":
			_click(buf, 0.0, 0.62, 1.15, 0.2)
		"zoom":
			_knock(buf, 0.0, 2600.0, 260.0, 0.55, 0.9)
			_knock(buf, 0.0, 900.0, 200.0, 0.25, 0.4)
		"equip":
			_click(buf, 0.0, 0.8, 0.95, 0.8)
			_click(buf, 0.085, 0.6, 1.3, 0.45)
		"dry":
			# hammer falls on an empty chamber: dry "tk"
			_knock(buf, 0.0, 1500.0, 300.0, 0.50, 0.8)
			_noise(buf, 0.0, 0.03, 1000.0, 5000.0, 0.45, 900.0, 61)
			_knock(buf, 0.0, 140.0, 120.0, 0.28, 0.1)
		"mag_out":
			# الترددات (من مراجع تصميم الصوت): نقرة المعدن ~3 كيلوهرتز، "الثقل" 150-250 هرتز، البلاستيك أكتم (يمتص الأعلى).
			# زر التحرير (معدن) -> المخزن ينزلق (احتكاك 1-4 كيلوهرتز) -> يسقط على الأرض (بلاستيك/فولاذ: جسم 160 هرتز + رنين 1.1 كيلوهرتز)
			_hit(buf, 0.0, 0.55, 220.0, 3000.0, 1.0, 71)
			_noise(buf, 0.03, 0.11, 1000.0, 4000.0, 0.20, 0.0, 72)
			_hit(buf, 0.30, 0.50, 160.0, 1100.0, 0.5, 73)
			_noise(buf, 0.30, 0.05, 150.0, 900.0, 0.28, 70.0, 74)
		"mag_in":
			# انزلاق المخزن -> تثبيت قوي (جسم 200 هرتز + نقرة 3 كيلوهرتز) -> قفل صغير ~4 كيلوهرتز -> شدّة اختبار
			_noise(buf, 0.0, 0.10, 1000.0, 4000.0, 0.20, 0.0, 81)
			_hit(buf, 0.115, 0.95, 200.0, 3000.0, 1.0, 82)
			_hit(buf, 0.140, 0.36, 260.0, 4000.0, 0.8, 83)
			_hit(buf, 0.300, 0.24, 220.0, 2800.0, 0.6, 84)
		"bolt":
			# مانع الترباس ~2.5 كيلوهرتز، انزلاق الغطاء، ارتطام معدني (جسم 200 هرتز + رنين 2 كيلوهرتز)، رجّة النابض
			_hit(buf, 0.0, 0.60, 300.0, 2500.0, 1.0, 91)
			_noise(buf, 0.015, 0.05, 1200.0, 4500.0, 0.18, 0.0, 92)
			_hit(buf, 0.075, 1.0, 200.0, 2000.0, 1.0, 93)
			_hit(buf, 0.110, 0.22, 280.0, 3200.0, 0.7, 94)
		"rocket_in":
			# صاروخ RPG: رأس حربي ثقيل (أصوات ثقيلة = 200-500 هرتز): انزلاق في الأنبوب، ارتطام ثقيل 250 هرتز، قفل معدني أغمق ~1.8 كيلوهرتز
			_noise(buf, 0.0, 0.30, 300.0, 2000.0, 0.25, 0.0, 95)
			_hit(buf, 0.30, 1.0, 250.0, 1200.0, 1.0, 96)
			_hit(buf, 0.36, 0.45, 350.0, 1800.0, 0.9, 97)
		_:
			_click(buf, 0.0, 0.6, 1.0, 0.3)
	for i in n:
		buf[i] = tanh(buf[i] * 0.85)
	return _to_wav(buf, RATE)
