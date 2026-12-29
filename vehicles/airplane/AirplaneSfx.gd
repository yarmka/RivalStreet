extends Node
## Boeing 747 - SECTION 4c: all the other sounds (no audio files: every sound is synthesised once at start into an AudioStreamWAV).
## Cockpit (only the pilot hears, 2D): stall horn, gear warning, sink-rate beeps, autopilot chimes, "rotate" call, minimums chime, door chime, flaps / gear motor.
## Outside (3D on the plane, everybody near hears): gear thump, touchdown thump + tyre screech, take-off whoosh, tyre roll rumble, brake squeal, crash.
## Created by AirplaneSeat (plane and seat are set before it enters the tree).

const RATE := 22050

var plane
var seat

var _w := {}                       # name -> AudioStreamWAV
var _p2 := {}                      # name -> AudioStreamPlayer (cockpit)
var _p3 := {}                      # name -> AudioStreamPlayer3D (outside)
var _was_ground := true
var _prev_vy := 0.0
var _prev_gear := 0.0
var _gear_moving := false
var _prev_flaps := 0
var _motor_t := 0.0
var _prev_ap := [false, false, false]
var _rot_done := false
var _min_done := false
var _t_stall := 0.0
var _t_gear := 0.0
var _t_sink := 0.0
var _t_overspd := 0.0


func _ready() -> void:
	_build()
	if plane != null:
		if plane.has_signal("crashed"):
			plane.crashed.connect(_on_crash)
		_prev_ap = [plane.ap_alt, plane.ap_hdg, plane.ap_spd]


# ───────────────────────────────────────────── synthesis ─────────────────────────────────────────────

func _wav(s: PackedFloat32Array, loop: bool = false) -> AudioStreamWAV:
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.stereo = false
	var d := PackedByteArray()
	d.resize(s.size() * 2)
	for i in s.size():
		d.encode_s16(i * 2, int(clampf(s[i], -1.0, 1.0) * 32767.0))
	w.data = d
	if loop:
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		w.loop_end = s.size()
	return w


func _tone(freq: float, dur: float, vol: float, attack: float = 0.01, decay: float = 6.0, harm: float = 0.0) -> PackedFloat32Array:
	var n := int(dur * RATE)
	var o := PackedFloat32Array()
	o.resize(n)
	for i in n:
		var t := float(i) / RATE
		var env := minf(t / attack, 1.0) * exp(-decay * t)
		var ph := TAU * freq * t
		o[i] = (sin(ph) + harm * sin(ph * 2.0) + harm * 0.5 * sin(ph * 3.0)) * env * vol
	return o


func _cat(parts: Array) -> PackedFloat32Array:
	var o := PackedFloat32Array()
	for p in parts:
		o.append_array(p as PackedFloat32Array)
	return o


func _gap(dur: float) -> PackedFloat32Array:
	var o := PackedFloat32Array()
	o.resize(int(dur * RATE))
	return o


## filtered noise: a = low-pass coefficient (0..1), env_decay > 0 = fades out, swell = fades in and out
func _noise(dur: float, a: float, vol: float, env_decay: float = 0.0, swell: bool = false, loop: bool = false) -> PackedFloat32Array:
	var n := int(dur * RATE)
	var o := PackedFloat32Array()
	o.resize(n)
	var lp := 0.0
	for i in n:
		var t := float(i) / RATE
		lp += (randf() * 2.0 - 1.0 - lp) * a
		var env := 1.0
		if env_decay > 0.0:
			env = exp(-env_decay * t)
		elif swell:
			env = sin(PI * t / dur)
		o[i] = lp * env * vol
	if loop:       # fade the ends into each other so the loop does not click
		var f := int(0.03 * RATE)
		for i in f:
			var k := float(i) / f
			o[i] = o[i] * k + o[n - f + i] * (1.0 - k) * 0.0
			o[n - f + i] *= (1.0 - k)
	return o


func _mix(a: PackedFloat32Array, b: PackedFloat32Array) -> PackedFloat32Array:
	var n := maxi(a.size(), b.size())
	var o := PackedFloat32Array()
	o.resize(n)
	for i in n:
		o[i] = (a[i] if i < a.size() else 0.0) + (b[i] if i < b.size() else 0.0)
	return o


func _build() -> void:
	# --- cockpit ---
	_w["stall"] = _wav(_cat([_tone(1150.0, 0.14, 0.55, 0.004, 1.0, 0.35), _gap(0.06), _tone(1150.0, 0.14, 0.55, 0.004, 1.0, 0.35), _gap(0.06)]))
	_w["gear_warn"] = _wav(_cat([_tone(440.0, 0.55, 0.6, 0.005, 3.5, 0.25), _gap(0.1)]))
	_w["sink"] = _wav(_cat([_tone(880.0, 0.12, 0.5, 0.004, 2.0, 0.3), _gap(0.05), _tone(880.0, 0.12, 0.5, 0.004, 2.0, 0.3), _gap(0.05), _tone(880.0, 0.12, 0.5, 0.004, 2.0, 0.3), _gap(0.1)]))
	_w["ap_on"] = _wav(_cat([_tone(660.0, 0.12, 0.45, 0.005, 5.0), _tone(990.0, 0.22, 0.45, 0.005, 5.0)]))
	_w["ap_off"] = _wav(_cat([_tone(990.0, 0.12, 0.45, 0.005, 5.0), _tone(520.0, 0.3, 0.5, 0.005, 4.0)]))
	_w["rotate"] = _wav(_cat([_tone(700.0, 0.1, 0.5, 0.005, 4.0), _gap(0.06), _tone(900.0, 0.1, 0.5, 0.005, 4.0), _gap(0.06), _tone(1100.0, 0.25, 0.5, 0.005, 3.0)]))
	_w["minimums"] = _wav(_cat([_tone(1320.0, 0.18, 0.5, 0.004, 4.0, 0.2), _gap(0.05), _tone(990.0, 0.3, 0.5, 0.004, 3.0, 0.2)]))
	_w["ding"] = _wav(_mix(_tone(1568.0, 0.8, 0.4, 0.003, 4.0), _tone(2093.0, 0.8, 0.25, 0.003, 5.0)))
	_w["overspeed"] = _wav(_cat([_tone(600.0, 0.15, 0.5, 0.004, 1.0, 0.5), _tone(800.0, 0.15, 0.5, 0.004, 1.0, 0.5)]))
	# gear / flaps motor: a whine with a slow wobble (looped)
	var mo := PackedFloat32Array()
	mo.resize(RATE)
	for i in RATE:
		var t := float(i) / RATE
		mo[i] = (sin(TAU * (210.0 * t + 6.0 * sin(TAU * t) / TAU)) * 0.25 + sin(TAU * 420.0 * t) * 0.08) * 0.8
	_w["motor"] = _wav(mo, true)
	# --- outside ---
	_w["thump"] = _wav(_mix(_tone(55.0, 0.5, 0.9, 0.002, 7.0), _noise(0.4, 0.08, 0.8, 9.0)))
	_w["touch"] = _wav(_mix(_tone(48.0, 0.7, 1.0, 0.002, 5.0), _noise(0.6, 0.06, 1.0, 6.0)))
	_w["screech"] = _wav(_mix(_noise(1.1, 0.55, 0.45, 2.5), _tone(1500.0, 1.1, 0.05, 0.01, 2.5, 0.5)))
	_w["whoosh"] = _wav(_noise(2.2, 0.12, 0.6, 0.0, true))
	_w["crash"] = _wav(_mix(_noise(2.6, 0.12, 1.2, 1.6), _tone(38.0, 2.0, 0.9, 0.002, 2.0)))
	_w["roll"] = _wav(_noise(1.0, 0.06, 1.6, 0.0, false, true), true)
	_w["squeal"] = _wav(_mix(_noise(1.0, 0.5, 0.18, 0.0, false, true), _tone(1750.0, 1.0, 0.08, 0.01, 0.0, 0.4)), true)
	for k in ["stall", "gear_warn", "sink", "ap_on", "ap_off", "rotate", "minimums", "ding", "overspeed", "motor"]:
		var p := AudioStreamPlayer.new()
		p.stream = _w[k]
		p.volume_db = -4.0
		add_child(p)
		_p2[k] = p
	if plane == null or plane.chassis == null:
		return
	for k in ["thump", "touch", "screech", "whoosh", "crash", "roll", "squeal"]:
		var p3 := AudioStreamPlayer3D.new()
		p3.stream = _w[k]
		p3.unit_size = 60.0
		p3.max_distance = 3500.0
		p3.position = Vector3(0.0, 1.0, 0.0)
		plane.chassis.add_child(p3)
		_p3[k] = p3


func _on_crash() -> void:
	var p: AudioStreamPlayer3D = _p3.get("crash")
	if p != null:
		p.volume_db = 8.0
		p.play()


func _once(k: String) -> void:
	var p: AudioStreamPlayer = _p2.get(k)
	if p != null:
		p.play()


# ───────────────────────────────────────────── events ─────────────────────────────────────────────

func play_door() -> void:
	_once("ding")


func _process(delta: float) -> void:
	if plane == null or plane.chassis == null or not is_instance_valid(plane.chassis) or plane.chassis.freeze:
		return
	var seated: bool = seat != null and seat.is_seated()
	var ch: RigidBody3D = plane.chassis
	var v := ch.linear_velocity
	var air := v.length()
	var ground: bool = plane.on_ground()
	# touch-down and lift-off
	if ground and not _was_ground:
		var sink := maxf(-_prev_vy, 0.0)
		var t3: AudioStreamPlayer3D = _p3["touch"]
		t3.volume_db = clampf(-14.0 + sink * 3.0, -14.0, 6.0)
		t3.play()
		if air > 40.0:
			var s3: AudioStreamPlayer3D = _p3["screech"]
			s3.volume_db = clampf(-12.0 + air * 0.12, -12.0, 0.0)
			s3.play()
	elif _was_ground and not ground and air > 50.0:
		var w3: AudioStreamPlayer3D = _p3["whoosh"]
		w3.volume_db = -6.0
		w3.play()
	_was_ground = ground
	_prev_vy = v.y
	# gear motor + thump when it arrives
	var gp: float = plane.gear_pos
	var moving := absf(gp - _prev_gear) > 0.0001
	if moving and not _gear_moving and seated:
		_p2["motor"].play()
	if _gear_moving and not moving:
		var g3: AudioStreamPlayer3D = _p3["thump"]
		g3.volume_db = -4.0
		g3.play()
		if _motor_t <= 0.0:
			_p2["motor"].stop()
	_gear_moving = moving
	_prev_gear = gp
	# flaps: the motor runs for a second after each change
	if plane.flaps_level != _prev_flaps:
		_prev_flaps = plane.flaps_level
		_motor_t = 1.6
		if seated and not _p2["motor"].playing:
			_p2["motor"].play()
	if _motor_t > 0.0:
		_motor_t -= delta
		if _motor_t <= 0.0 and not _gear_moving:
			_p2["motor"].stop()
	# tyres on the asphalt
	var roll: AudioStreamPlayer3D = _p3["roll"]
	if ground and air > 2.0:
		if not roll.playing:
			roll.play()
		roll.volume_db = clampf(-30.0 + air * 0.3, -30.0, -2.0)
		roll.pitch_scale = clampf(0.5 + air / 110.0, 0.5, 1.6)
	elif roll.playing:
		roll.stop()
	var sq: AudioStreamPlayer3D = _p3["squeal"]
	if ground and plane.brake > 0.6 and air > 18.0:
		if not sq.playing:
			sq.play()
		sq.volume_db = clampf(-26.0 + air * 0.2, -26.0, -8.0)
	elif sq.playing:
		sq.stop()
	if not seated:
		_rot_done = false
		return
	# autopilot chimes
	var ap := [plane.ap_alt, plane.ap_hdg, plane.ap_spd]
	for i in 3:
		if ap[i] != _prev_ap[i]:
			_once("ap_on" if ap[i] else "ap_off")
	_prev_ap = ap
	# "rotate" at 72 m/s on the take-off roll (once), re-armed when slow again
	if ground and plane.throttle > 0.5 and air > 72.0 and not _rot_done:
		_rot_done = true
		_once("rotate")
	if air < 30.0:
		_rot_done = false
	# warnings
	var b: Basis = ch.global_transform.basis
	var vl: Vector3 = b.transposed() * v
	var aoa := atan2(-vl.y, -vl.z) if air > 10.0 else 0.0
	var agl: float = plane.height_above_ground()
	_t_stall = maxf(_t_stall - delta, 0.0)
	_t_gear = maxf(_t_gear - delta, 0.0)
	_t_sink = maxf(_t_sink - delta, 0.0)
	_t_overspd = maxf(_t_overspd - delta, 0.0)
	if not ground and air > 25.0 and aoa > plane.ALPHA_STALL + 0.04 and _t_stall <= 0.0:
		_once("stall")
		_t_stall = 0.4
	elif not ground and plane.gear_pos > 0.5 and agl < 120.0 and air < 100.0 and _t_gear <= 0.0:
		_once("gear_warn")
		_t_gear = 1.3
	elif not ground and agl < 150.0 and v.y < -9.0 and _t_sink <= 0.0:
		_once("sink")
		_t_sink = 0.9
	if air > 270.0 and _t_overspd <= 0.0:
		_once("overspeed")
		_t_overspd = 0.35
	# minimums: crossing 30 m on the way down
	if not ground and agl < 30.0 and v.y < -0.5 and not _min_done:
		_min_done = true
		_once("minimums")
	if agl > 60.0 or ground:
		_min_done = false
