extends Node
## Boeing 747 - SECTION 4a: boarding (round "get in" button or F), exit (HUD button or F, on the ground and slow), 3 cameras, engine / wind sound.
## One of these lives under every AirplaneVehicle ("Seat"); the plane sets `plane`. The touch HUD is AirplaneHud.gd (created while somebody sits in).

const Hud = preload("res://vehicles/airplane/AirplaneHud.gd")
const Sfx = preload("res://vehicles/airplane/AirplaneSfx.gd")

const ENTER_X := 14.0            # boarding zone (plane space): beside / under the plane ...
const ENTER_Z0 := -32.0
const ENTER_Z1 := 22.0
const SEAT_UP := Vector3(0.0, 6.9, -24.5)     # cockpit eye point (plane space)
const LEAVE_KMH := 30.0
const CAMS := [
	{"name": "القمرة", "arm": 0.0, "pitch": 0.0, "fov": 82.0, "fp": true, "up": 0.0, "shoulder": 0.0},
	{"name": "خلف الطائرة", "arm": 62.0, "pitch": -0.16, "fov": 66.0, "fp": false, "up": 10.0, "shoulder": 0.0},
	{"name": "بعيد", "arm": 120.0, "pitch": -0.20, "fov": 62.0, "fp": false, "up": 14.0, "shoulder": 0.0},
]
const RATE := 22050

var plane                          # AirplaneVehicle
var _pilot: CharacterPlayer
var _tc_node: TouchControls
var _hud
var _sfx
var _cam_idx := 0
var _cam_reset := false
var _f_prev := false
var _prompt_on := false
var _bodies: Array = []
var _snd: AudioStreamPlayer3D
var _pb: AudioStreamGeneratorPlayback
var _lp := 0.0
var _lp2 := 0.0
var _wd := 0.0
var _ph1 := 0.0
var _ph2 := 0.0
var _ph3 := 0.0
var _vol := 0.0


func _ready() -> void:
	_make_sound.call_deferred()


func _make_sound() -> void:
	if plane == null or plane.chassis == null:
		return
	var g := AudioStreamGenerator.new()
	g.mix_rate = RATE
	g.buffer_length = 0.25
	_snd = AudioStreamPlayer3D.new()
	_snd.name = "EngineSound"
	_snd.stream = g
	_snd.unit_size = 90.0
	_snd.max_distance = 5000.0
	_snd.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	_snd.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_PHYSICS_STEP
	_snd.position = Vector3(0.0, 3.0, -4.0)
	plane.chassis.add_child(_snd)
	_sfx = Sfx.new()
	_sfx.plane = plane
	_sfx.seat = self
	add_child(_sfx)


func _player() -> CharacterPlayer:
	var p := get_tree().get_first_node_in_group("player") as CharacterPlayer
	return p if p != null and not p.is_puppet else null


func _tc() -> TouchControls:
	if _tc_node == null or not is_instance_valid(_tc_node):
		_tc_node = get_tree().get_first_node_in_group("touch_controls") as TouchControls
		if _tc_node != null and not _tc_node.button_pressed.is_connected(_on_hud_button):
			_tc_node.button_pressed.connect(_on_hud_button)
	return _tc_node


func _on_hud_button(id: String) -> void:
	var p := _player()
	if p == null:
		return
	if id == "c_enter" and _pilot == null and _can_board(p):
		_enter(p)
	elif id == "video" and _pilot != null:
		cycle_camera()


func _can_board(p: CharacterPlayer) -> bool:
	if _pilot != null or plane.wrecked or not plane.visible or p == null or p.is_dead() or p.is_down() or p.car_busy:
		return false
	if plane.chassis.linear_velocity.length() > 3.0 or plane.chassis.global_position.y < -100.0:
		return false
	var l: Vector3 = plane.chassis.global_transform.affine_inverse() * p.global_position
	return absf(l.x) < ENTER_X and l.z > ENTER_Z0 and l.z < ENTER_Z1 and l.y > -2.0 and l.y < 6.0


func _can_leave() -> bool:
	return plane.wrecked or (plane.on_ground() and plane.speed_kmh() < LEAVE_KMH)


func _set_prompt(on: bool) -> void:
	var t := _tc()
	if on:
		if t != null:
			t.set_car_prompt(true, true)
		_prompt_on = true
	elif _prompt_on:
		_prompt_on = false
		if t != null:
			t.set_car_prompt(false)


func cycle_camera() -> void:
	_cam_idx = (_cam_idx + 1) % CAMS.size()
	_cam_reset = false
	if _pilot != null:
		_pilot.call("_show_camera_mode_name", String(CAMS[_cam_idx]["name"]))


func request_exit() -> void:
	var p := _player()
	if _pilot != null and p != null and _can_leave():
		_exit(p, false)


func is_seated() -> bool:
	return _pilot != null


func _process(delta: float) -> void:
	if plane == null or plane.chassis == null or not is_instance_valid(plane.chassis):
		return
	_sound(delta)
	var f := Input.is_physical_key_pressed(KEY_F) and not Input.is_physical_key_pressed(KEY_SHIFT)
	var f_edge := f and not _f_prev
	_f_prev = f
	var p := _player()
	if p == null:
		return
	if _pilot == null:
		var can := _can_board(p)
		_set_prompt(can)
		if can and f_edge:
			_enter(p)
		return
	if not is_instance_valid(_pilot) or p.is_dead():
		_exit(p, true)
		return
	# the F key is the flaps key in flight: getting out with the keyboard is E on the ground (and the HUD button)
	if Input.is_physical_key_pressed(KEY_X) and _can_leave():
		_exit(p, false)
		return
	var ch: RigidBody3D = plane.chassis
	_pilot.global_position = ch.global_position + Vector3.UP * 3.0      # the frozen body travels with the plane (streaming, triggers)
	_camera(p, delta)


func _camera(p: CharacterPlayer, delta: float) -> void:
	var ch: RigidBody3D = plane.chassis
	var xf := ch.global_transform
	var b := xf.basis.orthonormalized()
	var cp: Dictionary = CAMS[_cam_idx]
	var heading := atan2(b.z.x, b.z.z)
	var pitch_a := asin(clampf(-b.z.y, -1.0, 1.0))
	var bank := atan2(-b.x.y, b.y.y)
	var speed := ch.linear_velocity.length()
	var fp := bool(cp["fp"])
	var anchor: Vector3 = xf * SEAT_UP if fp else xf.origin + Vector3.UP * float(cp["up"])
	var cfg := {
		"anchor": anchor, "heading": heading, "vel_yaw": heading, "speed": speed, "slide": 0.0,
		"arm": float(cp["arm"]), "pitch": float(cp["pitch"]) + (0.0 if fp else pitch_a * 0.55), "fov": float(cp["fov"]), "fp": fp,
		"roll": 0.0 if fp else clampf(-bank * 0.35, -0.5, 0.5),
		"rumble": clampf(plane.n1, 0.0, 1.0) * 0.12 + clampf(speed / 300.0, 0.0, 1.0) * 0.1,
		"lines": smoothstep(70.0, 200.0, speed), "preset": _cam_idx, "exclude": ch.get_rid(),
		"reset": _cam_reset, "free": false, "shoulder": 0.0}
	if fp:
		cfg["basis"] = b * Basis(Vector3.UP, PI)     # cockpit: bolted to the plane (yaw / pitch / roll), the player may look around
	p.drive_camera_rig(cfg, delta)
	_cam_reset = false


# ───────────────────────────────────────────── get in / out ─────────────────────────────────────────────

func _enter(p: CharacterPlayer) -> void:
	if p == null or p.is_dead() or p.is_down() or p.car_busy or plane.piloted or plane.wrecked or not plane.chassis.global_position.is_finite():
		return
	_set_prompt(false)
	p.car_begin()
	p.visual_root.visible = false
	var t := _tc()
	if t != null:
		t.set_car_mode(true, false)
	_pilot = p
	_bodies.clear()
	for n in p.find_children("*", "CollisionObject3D", true, false):
		if n is PhysicsBody3D:
			_bodies.append(n)
			plane.chassis.add_collision_exception_with(n)
			(n as PhysicsBody3D).add_collision_exception_with(plane.chassis)
	plane.chassis.add_collision_exception_with(p)
	if p._ragdoll != null:
		p._ragdoll.set_vehicle_mode(true)
	p.collision_shape.set_deferred("disabled", true)
	plane.set_piloted(true)
	_cam_idx = 0
	_cam_reset = true
	_hud = Hud.new()
	_hud.plane = plane
	_hud.seat = self
	add_child(_hud)
	if _sfx != null:
		_sfx.play_door()


func _exit(p: CharacterPlayer, dead: bool) -> void:
	var t := _tc()
	if t != null:
		t.set_car_mode(false, false)
	if _hud != null and is_instance_valid(_hud):
		_hud.queue_free()
	_hud = null
	plane.set_piloted(false)
	_pilot = null
	plane.chassis.remove_collision_exception_with(p)
	for b in _bodies:
		if is_instance_valid(b):
			plane.chassis.remove_collision_exception_with(b)
			b.remove_collision_exception_with(plane.chassis)
	_bodies.clear()
	if p._ragdoll != null:
		p._ragdoll.set_vehicle_mode(false)
	if not dead:
		p.collision_shape.disabled = false
	if dead:
		p.car_end(plane.chassis.global_position + Vector3.UP * 0.5, 0.0)
		p.visual_root.visible = true
		return
	var spot := _exit_spot()
	var yaw := atan2(spot.x - plane.chassis.global_position.x, spot.z - plane.chassis.global_position.z)
	p.car_end(spot, yaw)
	p.visual_root.visible = true


## Ground beside the plane (left of the cockpit door first), clear of wings and engines.
func _exit_spot() -> Vector3:
	var space := get_viewport().world_3d.direct_space_state
	var xf: Transform3D = plane.chassis.global_transform
	for off in [Vector3(-6.5, 0, -14.0), Vector3(6.5, 0, -14.0), Vector3(-6.5, 0, -27.0), Vector3(6.5, 0, -27.0), Vector3(0, 0, 33.0)]:
		var w: Vector3 = xf * off
		var q := PhysicsRayQueryParameters3D.create(w + Vector3.UP * 6.0, w + Vector3.DOWN * 10.0, 1)
		q.exclude = [plane.chassis.get_rid()]
		var h := space.intersect_ray(q)
		if h.is_empty():
			continue
		var gp: Vector3 = h["position"]
		if absf(gp.y - xf.origin.y) < 3.0 and float((h["normal"] as Vector3).y) > 0.7:
			return gp + Vector3.UP * 0.1
	return xf * Vector3(-7.0, 0.0, -14.0)


# ───────────────────────────────────────────── sound ─────────────────────────────────────────────
# Synthesised jet: filtered noise roar + turbine whine + low rumble (all follow the engine speed), plus wind noise from the air speed.

func _sound(delta: float) -> void:
	if _snd == null or not is_instance_valid(_snd):
		return
	var n1: float = plane.n1
	var air: float = plane.airspeed()
	if n1 < 0.01 and air < 4.0:
		if _snd.playing:
			_snd.stop()
			_pb = null
		return
	if not _snd.playing:
		_snd.play()
		_pb = _snd.get_stream_playback() as AudioStreamGeneratorPlayback
	if _pb == null:
		_pb = _snd.get_stream_playback() as AudioStreamGeneratorPlayback
		if _pb == null:
			return
	var n := mini(_pb.get_frames_available(), 2048)
	if n <= 0:
		return
	var vol_t := smoothstep(0.0, 0.12, n1) * (0.3 + 0.7 * n1)
	var wind_a := clampf(air / 140.0, 0.0, 1.0) * 0.35
	var a := 0.03 + 0.22 * n1
	var f1 := 220.0 + n1 * 1300.0
	var f2 := 38.0 + n1 * 70.0
	var f3 := 110.0 + n1 * 520.0
	var buf := PackedVector2Array()
	buf.resize(n)
	var dv := (vol_t - _vol) / float(n)
	for i in n:
		var x := randf() * 2.0 - 1.0
		_lp += (x - _lp) * a
		_lp2 += (_lp - _lp2) * 0.35
		_wd += (x - _wd) * 0.12
		_ph1 = fposmod(_ph1 + f1 / RATE, 1.0)
		_ph2 = fposmod(_ph2 + f2 / RATE, 1.0)
		_ph3 = fposmod(_ph3 + f3 / RATE, 1.0)
		_vol += dv
		var s := (_lp2 * 3.2 + sin(_ph1 * TAU) * 0.10 * n1 + sin(_ph2 * TAU) * 0.28 + sin(_ph3 * TAU) * 0.07) * _vol + _wd * wind_a
		s = clampf(s, -1.0, 1.0)
		buf[i] = Vector2(s, s)
	_pb.push_buffer(buf)
