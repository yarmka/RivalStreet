class_name MotoSound
extends Node3D
## صوت المكينة: تشغيل، سلانسيه، بنزين مضغوط/مفكوك (الطبقة والحدة تتبع RPM)، انطلاقة، تبديل قير، دعسة.
## يقرأ RPM من العداد، فيشتغل أثناء أنميشن التشغيل والقيادة والنزول.

const GameSfx = preload("res://audio/GameSfx.gd")
const DIR := "res://audio/moto/"
# دوران المحرك اللي تسجل عليه كل لوب
const RPM_IDLE_REC := 2110.0
const RPM_OFF_REC := 2460.0
const RPM_ON_REC := 2760.0
const PITCH_CURVE := 0.8       # أقل = الصوت ما يحدّ مرة بالدوران العالي
const FIRE_AT := 1.15          # ثانية داخل moto_start يشتغل فيها المحرك
const KICK_FIRE := 0.45        # هوندا: ثانية من التشغيل لين يدخل السلانسيه بعد صوت الدعسة

var bike: MotoBike
var rig: MotoRig
var volume := 1.0

var _idle: AudioStreamPlayer3D
var _off: AudioStreamPlayer3D
var _on: AudioStreamPlayer3D
var _start: AudioStreamPlayer3D
var _accel: AudioStreamPlayer3D
var _shift: AudioStreamPlayer3D
var _rev: AudioStreamPlayer3D
var _power := false
var _since := 0.0              # من لحظة التشغيل
var _gain := 0.0               # 0 مطفي .. 1 شغال
var _load := 0.0               # 0 البنزين مفكوك .. 1 مضغوط
var _rpm := MotoBike.IDLE_RPM
var _gear := 0
var _throttle_was := false
var _wheelie_was := false
var _kicks: Array[AudioStreamPlayer3D] = []   # دعسة 1 (ما يشتغل)، دعسة 2 (يمسك)
var _kick_t := 10.0            # من آخر دعسة


func setup(moto: MotoBike, moto_rig: MotoRig) -> void:
	bike = moto
	rig = moto_rig
	position = Vector3(0.0, 0.5, -0.2)
	_idle = _player("moto_loop_idle", true)
	_off = _player("moto_loop_off", true)
	_on = _player("moto_loop_on", true)
	_start = _player("moto_start", false)
	_accel = _player("moto_accel", false)
	_shift = _player("moto_shift", false)
	_rev = _player("moto_rev", false)
	_kicks = [_player("honda_kick1", false), _player("honda_kick2", false)]


func _player(file: String, looped: bool) -> AudioStreamPlayer3D:
	var p := AudioStreamPlayer3D.new()
	var s := load(DIR + file + ".wav") as AudioStreamWAV
	if s != null and looped:
		s = s.duplicate() as AudioStreamWAV
		s.loop_mode = AudioStreamWAV.LOOP_FORWARD
		s.loop_begin = 0
		s.loop_end = int(s.get_length() * float(s.mix_rate))
	p.stream = s
	p.bus = GameSfx.bus_name()
	p.unit_size = 8.0
	p.max_distance = 70.0
	add_child(p)
	return p


## دعسة الكيك رقم i (0 أو 1) — يناديها تسلسل الركوب، عندي وعند اللاعبين الثانيين.
func kick(i: int) -> void:
	if _power or i < 0 or i >= _kicks.size():
		return
	if i > 0:
		_kicks[0].stop()
	_kick_t = 0.0
	_kicks[i].volume_db = linear_to_db(volume)
	_kicks[i].play()


func _process(delta: float) -> void:
	if rig == null or not is_instance_valid(rig) or bike == null:
		return
	var dash: Node = rig.model.get_node_or_null("Dashboard")
	var power := dash != null and bool(dash.get("is_on")) and bike.engine_ok
	if power and not _power:
		_since = 0.0
		_rpm = MotoBike.IDLE_RPM
		if _kick_t < 1.0:   # شغّلها بالكيك: بدون صوت السلف
			_since = FIRE_AT - KICK_FIRE
		else:
			_start.volume_db = linear_to_db(volume)
			_start.play()
	elif not power and _power:
		_start.stop()
		_accel.stop()
		_rev.stop()
	_power = power
	_since += delta
	_kick_t += delta

	var want_gain := 1.0 if power and _since >= FIRE_AT else 0.0
	_gain = move_toward(_gain, want_gain, delta * (2.0 if want_gain > 0.0 else 1.7))
	if _gain <= 0.001:
		for p in [_idle, _off, _on]:
			(p as AudioStreamPlayer3D).stop()
		return

	var gear := 0
	var target := MotoBike.IDLE_RPM
	if power:
		target = maxf(MotoBike.IDLE_RPM, float(dash.get("rpm")))
		gear = int(dash.get("gear"))
	var rising := target > _rpm + 150.0
	_rpm = lerpf(_rpm, target, 1.0 - exp(-10.0 * delta))
	var throttle := power and bike.throttle > 0.0 and not bike.crashed
	_load = move_toward(_load, 1.0 if throttle or rising else 0.0, delta * 6.0)

	# لقطات فوق اللوبات
	if throttle and not _throttle_was and absf(bike.forward_speed) < 1.5 and not _accel.playing:
		_accel.volume_db = linear_to_db(volume * 0.8)
		_accel.play()
	_throttle_was = throttle
	if gear > _gear and _gear > 0:
		_shift.volume_db = linear_to_db(volume * 0.35)
		_shift.play()
	_gear = gear
	var up := bike.wheelie > 0.05
	if up and not _wheelie_was:
		_rev.volume_db = linear_to_db(volume * 0.8)
		_rev.play()
	_wheelie_was = up

	var duck := 0.55 if _accel.playing or _rev.playing else 1.0
	var idle := 1.0 - smoothstep(1500.0, 3000.0, _rpm)
	var moving := 1.0 - idle
	# الطفي: الحدة تنزل مع الصوت
	var sink := lerpf(0.6, 1.0, _gain)
	_loop(_idle, idle, RPM_IDLE_REC, sink, duck)
	_loop(_on, moving * _load, RPM_ON_REC, sink, duck)
	_loop(_off, moving * (1.0 - _load), RPM_OFF_REC, sink, duck)


func _loop(p: AudioStreamPlayer3D, weight: float, rec_rpm: float, sink: float, duck: float) -> void:
	if p.stream == null:
		return
	if not p.playing:
		p.play()
	p.pitch_scale = clampf(pow(_rpm / rec_rpm, PITCH_CURVE) * sink, 0.3, 3.0)
	p.volume_db = linear_to_db(maxf(sqrt(weight) * _gain * duck * volume, 0.0001))
