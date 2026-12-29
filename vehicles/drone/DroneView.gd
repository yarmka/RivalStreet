class_name DroneView
extends Node
## Section 4: the cinematic switch from the player's camera to the FPV drone camera (and back), the green HUD and the pilot input.
## DroneSystem.gd creates this node and calls  enter(drone)  when the eye button is pressed.
##   enter():  the player is frozen (controls_locked, weapon away), letterbox bars slide in, a temporary camera starts at the
##             player's view and swoops along a curve to the drone's nose camera (position, rotation, FOV and a little roll,
##             with a motion blur peak in the middle). At the end the drone's own camera becomes current, the HUD starts with
##             a short static burst and the touch HUD switches to the two-stick layout.
##   leave():  the same swoop backwards, then the player's camera is current again and the normal buttons come back.
##             Section 7 calls leave() after the jamming effect.
## Section 7: on_drone_exploded() = the video link dies: the picture freezes on the last frame of the drone camera under snow / tearing / distortion
##   + a noise sound, then the camera flies back to the player and the normal buttons return.
##   If the pilot DIES inside the drone (_begin_crash): the drone loses control (Drone.lose_control), the feed tumbles under growing static +
##   "SIGNAL LOST", the chat says so, the drone falls and explodes, then the same jam + the camera returns to where the player died.
##   If the player respawns before it is over, everything stops at once.
## Only ONE camera exists on the drone (the front one): the swoop camera is temporary and is freed at the end.

signal entered
signal left

enum Phase { IDLE, ENTERING, ACTIVE, LEAVING, CRASH, JAMMING }

const ENTER_TIME := 2.0
const LEAVE_TIME := 1.4
const BAR_FRAC := 0.11        # height of each letterbox bar (fraction of the screen)
const BLUR_SHADER := "res://ui/camera_transition_blur.gdshader"
const JAM_SHADER := "res://ui/drone_jam.gdshader"
const GameSfx = preload("res://audio/GameSfx.gd")
const JAM_HOLD := 1.6         # s of total signal loss after the blast before the camera flies back
const JAM_HOLD_DEAD := 1.0    # same when the pilot is dead (the respawn timer is already running)
const JAM_FADE := 0.8         # s the snow takes to clear while the camera flies back
const CRASH_JAM_MAX := 0.55   # static level while the drone falls out of control

var phase: int = Phase.IDLE
var drone: FpvDrone
var _player: CharacterPlayer
var _tc: TouchControls
var _hud: DroneHud
var _tcam: Camera3D
var _t := 0.0
var _dur := ENTER_TIME
var _from_xf := Transform3D.IDENTITY
var _from_fov := 75.0
var _to_fov := 75.0
var _lift := 6.0
var _tc_was_visible := true
var _drone_lost := false      # the drone exploded: only the player is needed to finish
var _death_mode := false      # the pilot died inside the drone
var _dead_seen := false       # the player was dead during this session: if he is alive again, he respawned -> stop at once
var _last_xf := Transform3D.IDENTITY   # last picture of the drone camera
var _last_fov := 100.0
var _jam := 0.0
const LITE_JAM_AT_SPEED := 0.0   # 0 = no video noise when flying fast (was 0.14)
var _lite_jam := 0.0   # 0..0.14: light video noise at speed (ACTIVE phase only)
var _flash := 0.0
var _hold_t := 0.0
var _crash_t := 0.0
var _jam_rect: ColorRect
var _jam_mat: ShaderMaterial
var _jam_snd: AudioStreamPlayer
static var _jam_wav: AudioStreamWAV
var _vision: DroneVision
var _beep: AudioStreamPlayer
var _beep_t := 0.0
var _lock_announced := false
var _was_tracking := false
var _key_f := false
var _key_v := false
var _key_r := false
var _st_rol := 0.0   # last stick values (the flip button flips in the stick direction)
var _st_thr := 0.0
static var _beep_lock: AudioStreamWAV
static var _beep_tick: AudioStreamWAV
static var _beep_fail: AudioStreamWAV
## Gyroscope (phone tilt = pitch / roll). Only read while the drone view is active; nothing else in the game uses the sensor.
const LOOK_SENS := 0.0042          # rad per pixel of finger drag
const GYRO_MAX_DEG := 24.0       # tilt from the neutral angle that gives a full stick
const GYRO_DEAD_DEG := 2.5       # small tilts are ignored
const GYRO_PITCH_SIGN := -1.0     # flip to -1.0 if tilting the top edge away makes the drone go backwards
const GYRO_ROLL_SIGN := 1.0      # flip to -1.0 if tilting the right edge down makes the drone roll left
var _gyro_on := false
var _g_sign := 1.0   # +1: the sensor reports the real gravity (y < 0 when the phone stands upright), -1: it reports the opposite (Android style)
var _g := Vector3.ZERO
var _pitch0 := 0.0
var _roll0 := 0.0
var _fx_layer: CanvasLayer
var _bar_top: ColorRect
var _bar_bot: ColorRect
var _blur_rect: ColorRect
var _blur_mat: ShaderMaterial


func _ready() -> void:
	name = "DroneView"
	_hud = DroneHud.new()
	_hud.name = "DroneHud"
	add_child(_hud)
	_vision = DroneVision.new()
	add_child(_vision)
	_hud.vision = _vision
	set_process(false)   # runs only while a session is on (enter ... restore)


func is_active() -> bool:
	return phase != Phase.IDLE


func is_piloting() -> bool:
	return phase == Phase.ACTIVE


# ---------------------------------------------------------------- enter
func enter(d: FpvDrone) -> void:
	if phase != Phase.IDLE or d == null or not is_instance_valid(d) or not d.is_hovering():
		return
	var p := get_tree().get_first_node_in_group("player") as CharacterPlayer
	if p == null or p.is_dead() or p.is_down() or p.car_busy or p.camera == null:
		return
	drone = d
	_player = p
	_vision.shutdown()
	_lock_announced = false
	_was_tracking = false
	_drone_lost = false
	_death_mode = false
	_dead_seen = false
	_jam = 0.0
	_tc = get_tree().get_first_node_in_group("touch_controls") as TouchControls
	# the player stands still and unarmed while the drone flies
	p.set_lock(&"drone", true)
	var wc: Node = p.get_node_or_null("Weapons")
	if wc != null and bool(wc.get("equipped")):
		wc.call("unequip")
	_hide_touch()
	_ensure_fx()
	_lift = clampf(p.camera.global_position.distance_to(d.cam.global_position) * 0.3, 3.0, 12.0)
	_begin_swoop(p.camera.global_transform, p.camera.fov, FpvDrone.CAM_FOV, ENTER_TIME)
	phase = Phase.ENTERING
	set_process(true)


func _hide_touch() -> void:
	if _tc != null and is_instance_valid(_tc):
		_tc_was_visible = _tc.visible
		_tc.release_all()
		_tc.visible = false
		if not _tc.is_connected("button_pressed", _on_button):
			_tc.connect("button_pressed", _on_button)


func _show_touch(drone_layout: bool) -> void:
	if _tc == null or not is_instance_valid(_tc):
		return
	_tc.set_drone_mode(drone_layout, _gyro_on)
	_tc.visible = _tc_was_visible
	_tc.release_all()


func _begin_swoop(from_xf: Transform3D, from_fov: float, to_fov: float, dur: float) -> void:
	_from_xf = from_xf
	_from_fov = from_fov
	_to_fov = to_fov
	_dur = dur
	_t = 0.0
	if _tcam == null or not is_instance_valid(_tcam):
		_tcam = Camera3D.new()
		_tcam.name = "DroneSwoopCamera"
		_tcam.near = 0.08
		_tcam.far = 20000.0
		add_child(_tcam)
	_tcam.global_transform = from_xf
	_tcam.fov = from_fov
	_tcam.make_current()
	_set_fx(0.0, 0.0)


# ---------------------------------------------------------------- the swoop (per rendered frame)
func _process(delta: float) -> void:
	_ensure_camera()
	if phase != Phase.ACTIVE and _lite_jam > 0.0 and phase != Phase.JAMMING and not (phase == Phase.LEAVING and _jam > 0.0):
		_lite_jam = 0.0   # the fast-flight signal noise ends with the flight
		_set_jam(0.0)
	match phase:
		Phase.ENTERING, Phase.LEAVING:
			_tick_swoop(delta)
		Phase.ACTIVE:
			_tick_active()
		Phase.CRASH:
			_tick_crash(delta)
		Phase.JAMMING:
			_tick_jam(delta)


func _tick_swoop(delta: float) -> void:
	if not _valid_session():
		_abort()
		return
	_t += delta
	var k := clampf(_t / _dur, 0.0, 1.0)
	var e := k * k * k * (k * (k * 6.0 - 15.0) + 10.0)       # smootherstep: slow start, fast middle, soft landing
	var er := smoothstep(0.0, 0.85, k)                        # the view direction leads the movement a little
	var target: Transform3D
	var to_fov := _to_fov
	if phase == Phase.ENTERING:
		target = drone.cam.global_transform
	else:
		target = _player.camera.global_transform
		to_fov = _player.camera.fov
	# position: quadratic curve that rises in the middle (a crane-like move), not a straight line
	var a := _from_xf.origin
	var b := target.origin
	var ctrl := a.lerp(b, 0.45) + Vector3.UP * _lift
	var pos := a.lerp(ctrl, e).lerp(ctrl.lerp(b, e), e)
	var qa := _from_xf.basis.get_rotation_quaternion()
	var qb := target.basis.get_rotation_quaternion()
	var bas := Basis(qa.slerp(qb, er))
	var roll := sin(k * PI) * 0.16 * (1.0 if phase == Phase.ENTERING else -1.0)
	bas = bas.rotated(bas.z, roll)
	_tcam.global_transform = Transform3D(bas.orthonormalized(), pos)
	_tcam.fov = lerpf(_from_fov, to_fov, e) + sin(k * PI) * 9.0   # slight lens "push" in the middle
	var bar := smoothstep(0.0, 0.18, k) * (1.0 - smoothstep(0.84, 1.0, k))
	var blur := clampf(sin(k * PI) * 1.5, 0.0, 1.0) * 0.85
	_set_fx(bar, blur)
	if phase == Phase.LEAVING and _jam > 0.0:   # section 7: the snow clears while the camera flies back
		_jam = maxf(0.0, _jam - delta / JAM_FADE)
		_flash = 0.0
		_set_jam(_jam)
	if k >= 1.0:
		if phase == Phase.ENTERING:
			_finish_enter()
		else:
			_finish_leave()


func _finish_enter() -> void:
	drone.cam.make_current()
	_free_tcam()
	_set_fx(0.0, 0.0)
	drone.enter_pilot()
	_hud.begin(drone)
	_gyro_on = false   # no phone-tilt control any more: the right stick aims (look up / down, sidestep)
	_show_touch(true)
	_sync_buttons()
	phase = Phase.ACTIVE
	entered.emit()


# ---------------------------------------------------------------- leave
## Back to the player. instant = no swoop (used when the session breaks: player died, drone destroyed ...).
func leave(instant: bool = false) -> void:
	if phase != Phase.ACTIVE and phase != Phase.ENTERING:
		return
	if instant or not _valid_session():
		_abort()
		return
	_vision.shutdown()
	_hud.end()
	if _tc != null and is_instance_valid(_tc):
		_tc.release_all()
		_tc.visible = false
		_tc.set_drone_mode(false)
	var from_xf := drone.cam.global_transform if phase == Phase.ACTIVE else _tcam.global_transform
	var from_fov := drone.cam.fov if phase == Phase.ACTIVE else _tcam.fov
	drone.exit_pilot()
	_begin_swoop(from_xf, from_fov, _player.camera.fov, LEAVE_TIME)
	phase = Phase.LEAVING


func _finish_leave() -> void:
	_restore_player()
	left.emit()


## Hard stop, no animation: restores the player's camera and controls at once.
func _abort() -> void:
	if drone != null and is_instance_valid(drone) and not drone.is_lost():   # a drone that fell out of control keeps falling and explodes by itself
		drone.exit_pilot()
	_hud.end()
	if _tc != null and is_instance_valid(_tc):
		_tc.set_drone_mode(false)
	_restore_player()
	left.emit()


func _restore_player() -> void:
	if _vision != null:
		_vision.shutdown()
	_free_tcam()
	_set_fx(0.0, 0.0)
	_flash = 0.0
	_jam = 0.0
	_set_jam(0.0)
	_drone_lost = false
	_death_mode = false
	_dead_seen = false
	if _jam_snd != null and is_instance_valid(_jam_snd):
		_jam_snd.queue_free()
	_jam_snd = null
	_hud.end()
	if _player != null and is_instance_valid(_player):
		if _player.camera != null:
			_player.camera.make_current()
		_player.set_lock(&"drone", false)
	if _tc != null and is_instance_valid(_tc):
		_tc.set_drone_mode(false)
		_tc.visible = _tc_was_visible
		_tc.release_all()
	phase = Phase.IDLE
	drone = null
	set_process(false)


func _free_tcam() -> void:
	if _tcam != null and is_instance_valid(_tcam):
		_tcam.queue_free()
	_tcam = null


## false when the player died / is in a car, or the drone is gone: the view must stop.
func _valid_session() -> bool:
	if _player == null or not is_instance_valid(_player) or _player.car_busy:
		return false
	if _player.is_dead():
		if not (_death_mode or _drone_lost):   # died in the blast / inside the drone: the sequence goes on; any other death stops it
			return false
		_dead_seen = true
	elif _dead_seen:
		return false   # respawned: stop at once, the camera goes back to the player
	if _drone_lost:
		return true
	return drone != null and is_instance_valid(drone) and drone.cam != null


# ---------------------------------------------------------------- piloting
func _tick_active() -> void:
	# the pilot was killed inside the drone: the drone loses control instead of the view just closing
	if not _death_mode and _player != null and is_instance_valid(_player) and _player.is_dead() \
			and drone != null and is_instance_valid(drone) and drone.is_piloted():
		_begin_crash()
		return
	if not _valid_session() or not drone.is_piloted():
		_abort()
		return
	_last_xf = drone.cam.global_transform
	_last_fov = drone.cam.fov
	# a light bit of video-link noise when flying close to full speed (not during the attack run, which has its own look)
	var fast := smoothstep(0.72, 1.0, drone.vel.length() / FpvDrone.MAX_SPEED) if not drone.strike_active else 0.0
	_lite_jam = 0.0   # the speed noise is OFF: at 250 km/h it looked like a glitch. Set LITE_JAM_AT_SPEED > 0 to bring it back
	fast = 0.0
	if _lite_jam > 0.005 or fast > 0.0:
		_set_jam(_lite_jam)
	var yaw := 0.0
	var thr := 0.0
	var pit := 0.0
	var rol := 0.0
	if _tc != null and is_instance_valid(_tc):
		rol = _tc.move_vector.x    # the one stick only MOVES the drone: forward / back, sidestep
		thr = -_tc.move_vector.y
		var ld: Vector2 = _tc.consume_look()   # dragging the rest of the screen aims like a normal camera
		if drone.strike_active:
			ld = Vector2.ZERO
		if ld != Vector2.ZERO:
			drone.add_look(-ld.x * LOOK_SENS, -ld.y * LOOK_SENS)
	if _gyro_on:
		_g = _g.lerp(_gravity(), 1.0 - exp(-18.0 * get_process_delta_time()))
		var a := _gyro_angles(_g)
		pit = _gyro_axis(angle_difference(_pitch0, a.x) * GYRO_PITCH_SIGN)
		rol = _gyro_axis(angle_difference(_roll0, a.y) * GYRO_ROLL_SIGN)
	# keyboard (editor / desktop tests): W/S pitch, A/D roll, Space/C throttle, Q/E yaw
	pit += float(Input.is_physical_key_pressed(KEY_W)) - float(Input.is_physical_key_pressed(KEY_S))
	rol += float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A))
	thr += float(Input.is_physical_key_pressed(KEY_SPACE)) - float(Input.is_physical_key_pressed(KEY_C))
	yaw += float(Input.is_physical_key_pressed(KEY_E)) - float(Input.is_physical_key_pressed(KEY_Q))
	var kf := Input.is_physical_key_pressed(KEY_F)   # F = strike, V = vision (editor / desktop tests)
	var kv := Input.is_physical_key_pressed(KEY_V)
	var kr := Input.is_physical_key_pressed(KEY_R)   # R = flip (desktop)
	_st_rol = rol
	_st_thr = thr
	if kr and not _key_r:
		_on_button("d_flip")
	_key_r = kr
	if kf and not _key_f:
		_on_button("d_strike")
	if kv and not _key_v:
		_on_button("d_vision")
	_key_f = kf
	_key_v = kv
	drone.look_rate_mode = not _gyro_on
	# thermal auto-track: a short tone + message when a heat source captures / releases the designator
	if drone.track_active != _was_tracking:
		if drone.track_active:
			_hud.notify("TRACKING  " + drone.track_name, 1.4)
			_play_beep(_beep_tick_stream(), -5.0, 1.5)
		elif not drone.strike_active:
			_hud.notify("TRACK LOST", 1.2, true)
			_play_beep(_beep_fail_stream(), -9.0, 1.2)
		_was_tracking = drone.track_active
	if drone.strike_active:
		drone.set_controls(0.0, 0.0, 0.0, 0.0)   # the attack run flies by itself
		_tick_strike_beep(get_process_delta_time())
	else:
		drone.set_controls(pit, rol, yaw, thr)
	_sync_buttons()


func _on_button(id: String) -> void:
	if id == "d_back" and phase == Phase.ACTIVE:
		leave()
	elif id == "d_flip" and phase == Phase.ACTIVE and drone != null and is_instance_valid(drone):
		if drone.start_flip(_st_rol, _st_thr):
			_play_beep(_beep_tick_stream(), -9.0, 0.8)
	elif id == "d_calib" and phase == Phase.ACTIVE:
		_calibrate()
	elif id == "d_vision" and phase == Phase.ACTIVE:
		_vision.cycle()
		_hud.notify(_vision.label(), 1.2)
		_play_beep(_beep_tick_stream(), -8.0)
		_sync_buttons()
	elif id == "d_strike" and phase == Phase.ACTIVE and drone != null and is_instance_valid(drone):
		if drone.strike_active:
			return
		if drone.designate_target():
			_lock_announced = true
			_beep_t = 0.0
			_hud.on_locked()
			_play_beep(_beep_lock_stream(), -2.0)
		else:
			_hud.notify("NO TARGET", 1.4, true)
			_play_beep(_beep_fail_stream(), -4.0)
		_sync_buttons()


## Phone angles from the gravity vector (landscape, device axes: x right, y up the screen, z out of the screen):
## x = forward tilt (top edge away from you), y = roll (right edge down), radians.
func _gyro_angles(g: Vector3) -> Vector2:
	g *= _g_sign
	return Vector2(atan2(-g.z, -g.y), atan2(g.x, sqrt(g.y * g.y + g.z * g.z)))


## Gravity from the phone: the gravity sensor, or the accelerometer when the phone has no separate gravity sensor.
func _gravity() -> Vector3:
	var g := Input.get_gravity()
	if g.length() < 0.5:
		g = Input.get_accelerometer()
	return g


## The way the phone is held now becomes "neutral" (also the re-centre button).
func _calibrate() -> void:
	var d := _g.y if absf(_g.y) >= absf(_g.z) else _g.z   # the axis that carries most of the gravity: the real gravity is negative on it
	_g_sign = -1.0 if d > 0.0 else 1.0
	var a := _gyro_angles(_g)
	_pitch0 = a.x
	_roll0 = a.y


func _gyro_axis(rad: float) -> float:
	var d := rad_to_deg(rad)
	if absf(d) < GYRO_DEAD_DEG:
		return 0.0
	return clampf(signf(d) * (absf(d) - GYRO_DEAD_DEG) / (GYRO_MAX_DEG - GYRO_DEAD_DEG), -1.0, 1.0)


# ---------------------------------------------------------------- strike button / vision button state, beeps
## The touch HUD draws the strike button red while the attack run is on and the vision button with the current mode.
func _sync_buttons() -> void:
	if _tc == null or not is_instance_valid(_tc) or drone == null or not is_instance_valid(drone):
		return
	if _tc.has_method("set_drone_extras"):
		_tc.call("set_drone_extras", drone.strike_active, _vision.mode if _vision != null else 0, drone.aim_hit or drone.track_active, drone.track_active)


## While the attack run is on: a tone that gets faster the closer the target is (like a real missile warning).
func _tick_strike_beep(delta: float) -> void:
	_beep_t -= delta
	if _beep_t > 0.0:
		return
	_beep_t = clampf(drone.strike_dist / 90.0, 0.07, 0.65)
	_play_beep(_beep_tick_stream(), -9.0, lerpf(1.35, 0.85, clampf(drone.strike_dist / 120.0, 0.0, 1.0)))


func _play_beep(st: AudioStream, db: float, pitch: float = 1.0) -> void:
	if st == null:
		return
	if _beep == null or not is_instance_valid(_beep):
		_beep = AudioStreamPlayer.new()
		_beep.bus = GameSfx.bus_name()
		add_child(_beep)
	_beep.stream = st
	_beep.volume_db = db
	_beep.pitch_scale = pitch
	_beep.play()


static func _tone(freqs: Array, secs: float, vol: float) -> AudioStreamWAV:
	var rate := 22050
	var n := int(rate * secs)
	var data := PackedByteArray()
	data.resize(n * 2)
	var per := float(n) / float(freqs.size())
	for i in n:
		var f: float = freqs[mini(int(float(i) / per), freqs.size() - 1)]
		var t := float(i) / float(rate)
		var env := minf(1.0, float(i) / 120.0) * (1.0 - float(i) / float(n)) # click-free attack, fading tail
		var v := (sin(TAU * f * t) + 0.25 * sin(TAU * f * 2.0 * t)) * env * vol
		data.encode_s16(i * 2, int(clampf(v, -1.0, 1.0) * 30000.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = rate
	w.stereo = false
	w.data = data
	return w


static func _beep_lock_stream() -> AudioStreamWAV:
	if _beep_lock == null:
		_beep_lock = _tone([1100.0, 1100.0, 1650.0, 1650.0], 0.30, 0.55)   # two-step "target locked" tone
	return _beep_lock


static func _beep_tick_stream() -> AudioStreamWAV:
	if _beep_tick == null:
		_beep_tick = _tone([1400.0], 0.06, 0.5)
	return _beep_tick


static func _beep_fail_stream() -> AudioStreamWAV:
	if _beep_fail == null:
		_beep_fail = _tone([420.0, 300.0], 0.26, 0.5)
	return _beep_fail


# ---------------------------------------------------------------- letterbox bars + blur overlay (under the touch HUD)
func _ensure_fx() -> void:
	if _fx_layer != null and is_instance_valid(_fx_layer):
		return
	_fx_layer = CanvasLayer.new()
	_fx_layer.name = "DroneViewFx"
	_fx_layer.layer = 8
	add_child(_fx_layer)
	var shader := ResourceTrace.load_res(BLUR_SHADER) as Shader
	_blur_rect = ColorRect.new()
	_blur_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_blur_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_blur_rect.color = Color.WHITE
	if shader != null:
		_blur_mat = ShaderMaterial.new()
		_blur_mat.shader = shader
		_blur_mat.set_shader_parameter("blur_amount", 0.0)
		_blur_rect.material = _blur_mat
	_blur_rect.visible = false
	_fx_layer.add_child(_blur_rect)
	var jam_shader := ResourceTrace.load_res(JAM_SHADER) as Shader
	_jam_rect = ColorRect.new()
	_jam_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_jam_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_jam_rect.color = Color.WHITE
	if jam_shader != null:
		_jam_mat = ShaderMaterial.new()
		_jam_mat.shader = jam_shader
		_jam_mat.set_shader_parameter("amount", 0.0)
		_jam_mat.set_shader_parameter("flash", 0.0)
		_jam_rect.material = _jam_mat
	_jam_rect.visible = false
	_fx_layer.add_child(_jam_rect)
	_bar_top = _make_bar(true)
	_bar_bot = _make_bar(false)


func _make_bar(top: bool) -> ColorRect:
	var r := ColorRect.new()
	r.color = Color.BLACK
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.anchor_left = 0.0
	r.anchor_right = 1.0
	r.anchor_top = 0.0 if top else 1.0
	r.anchor_bottom = 0.0 if top else 1.0
	r.offset_left = 0.0
	r.offset_right = 0.0
	r.visible = false
	_fx_layer.add_child(r)
	return r


func _set_fx(bar: float, blur: float) -> void:
	if _fx_layer == null or not is_instance_valid(_fx_layer):
		return
	var h := get_viewport().get_visible_rect().size.y * BAR_FRAC * bar
	_bar_top.visible = h > 0.5
	_bar_bot.visible = h > 0.5
	_bar_top.offset_top = 0.0
	_bar_top.offset_bottom = h
	_bar_bot.offset_top = -h
	_bar_bot.offset_bottom = 0.0
	_blur_rect.visible = blur > 0.01 and _blur_mat != null
	if _blur_mat != null:
		_blur_mat.set_shader_parameter("blur_amount", clampf(blur, 0.0, 1.0))


# ---------------------------------------------------------------- section 7: the pilot died inside the drone
## The player was killed while looking through the drone: the link is cut, the drone has no control any more (it tumbles and falls,
## then DroneSystem explodes it on the first contact), the feed gets worse and worse, and the chat says it.
func _begin_crash() -> void:
	_death_mode = true
	_dead_seen = true
	_crash_t = 0.0
	phase = Phase.CRASH
	if _tc != null and is_instance_valid(_tc):
		_tc.release_all()
		_tc.visible = false
		_tc.set_drone_mode(false)
	_hud.set_lost(true)
	_vision.shutdown()
	drone.lose_control()
	var chat := get_tree().get_first_node_in_group("chat_system")
	if chat != null and chat.has_method("system_message"):
		chat.call("system_message", "أنت مت! الدرون فقدت السيطرة")


func _tick_crash(delta: float) -> void:
	if not _valid_session() or drone == null or not is_instance_valid(drone):
		_abort()
		return
	_crash_t += delta
	if drone.cam != null:
		_last_xf = drone.cam.global_transform
		_last_fov = drone.cam.fov
	var flicker := 0.8 + 0.2 * sin(_crash_t * 37.0)
	_jam = clampf(0.10 + 0.14 * _crash_t, 0.0, CRASH_JAM_MAX) * flicker
	_set_jam(_jam)


# ---------------------------------------------------------------- section 7: jamming after the explosion, then back to the player
## DroneSystem calls this right after the blast (RPG-like explosion + drone destroyed): the picture freezes on the last frame of the drone camera
## and the link dies (noise, tearing, distortion, white flash, noise sound). _tick_jam then flies the camera back to the player.
func on_drone_exploded() -> void:
	if phase != Phase.ACTIVE and phase != Phase.CRASH:
		return
	if drone != null and is_instance_valid(drone) and drone.cam != null:
		_last_xf = drone.cam.global_transform
		_last_fov = drone.cam.fov
	_drone_lost = true
	_vision.shutdown()
	_hud.end()
	if _tc != null and is_instance_valid(_tc):
		_tc.release_all()
		_tc.visible = false
		_tc.set_drone_mode(false)
	_begin_swoop(_last_xf, _last_fov, _last_fov, 1.0)   # temporary camera held on the last picture of the drone (the drone itself is gone)
	_jam = 1.0
	_flash = 1.0
	_hold_t = JAM_HOLD_DEAD if _death_mode else JAM_HOLD
	phase = Phase.JAMMING
	_set_jam(_jam)


func _tick_jam(delta: float) -> void:
	if not _valid_session():
		_abort()
		return
	_hold_t -= delta
	_flash = maxf(0.0, _flash - delta * 3.0)
	_set_jam(1.0)
	if _hold_t > 0.0:
		return
	# short pause over: the camera flies back to the player (where he is / where he died); the snow clears on the way
	_lift = clampf(_last_xf.origin.distance_to(_player.camera.global_position) * 0.3, 3.0, 12.0)
	_begin_swoop(_last_xf, _last_fov, _player.camera.fov, LEAVE_TIME)
	phase = Phase.LEAVING


## Snow / tearing overlay (ui/drone_jam.gdshader) + its noise sound. a = 0 turns both off.
func _set_jam(a: float) -> void:
	var on := a > 0.01
	if _jam_rect != null and is_instance_valid(_jam_rect):
		_jam_rect.visible = on and _jam_mat != null
		if _jam_mat != null:
			_jam_mat.set_shader_parameter("amount", clampf(a, 0.0, 1.0))
			_jam_mat.set_shader_parameter("flash", clampf(_flash, 0.0, 1.0))
	if on:
		if _jam_snd == null or not is_instance_valid(_jam_snd):
			_jam_snd = AudioStreamPlayer.new()
			_jam_snd.stream = _jam_stream()
			_jam_snd.bus = GameSfx.bus_name()
			add_child(_jam_snd)
		_jam_snd.volume_db = lerpf(-36.0, -3.0, clampf(a, 0.0, 1.0))
		if not _jam_snd.playing:
			_jam_snd.play()
	elif _jam_snd != null and is_instance_valid(_jam_snd) and _jam_snd.playing:
		_jam_snd.stop()


## One second of looping radio noise made in code (no sound file needed): low-passed static, a 120 Hz hum and random crackles.
static func _jam_stream() -> AudioStreamWAV:
	if _jam_wav == null:
		var rate := 22050
		var n := rate
		var data := PackedByteArray()
		data.resize(n * 2)
		var rng := RandomNumberGenerator.new()
		rng.seed = 77
		var lp := 0.0
		for i in n:
			lp = lerpf(lp, rng.randf_range(-1.0, 1.0), 0.55)
			var v := lp * 0.5 + sin(TAU * 120.0 * float(i) / float(rate)) * 0.10
			if rng.randf() < 0.0015:
				v += rng.randf_range(-0.9, 0.9)   # crackle
			data.encode_s16(i * 2, int(clampf(v, -1.0, 1.0) * 30000.0))
		var w := AudioStreamWAV.new()
		w.format = AudioStreamWAV.FORMAT_16_BITS
		w.mix_rate = rate
		w.stereo = false
		w.data = data
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		w.loop_end = n
		_jam_wav = w
	return _jam_wav


## Edge case "camera change": if anything else (the player's own camera switch, a cinematic, the death camera ...) takes the current camera
## while a drone session is on, the right camera is made current again at once.
func _ensure_camera() -> void:
	var want: Camera3D = null
	match phase:
		Phase.ACTIVE, Phase.CRASH:
			if drone != null and is_instance_valid(drone):
				want = drone.cam
		Phase.ENTERING, Phase.LEAVING, Phase.JAMMING:
			want = _tcam
	if want != null and is_instance_valid(want) and want.is_inside_tree() and not want.current:
		want.make_current()
