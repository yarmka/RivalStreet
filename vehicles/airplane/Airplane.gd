extends Node3D
class_name AirplaneVehicle
## Boeing 747 - SECTION 3: taxi, take-off, flight, landing. REAL physics (RigidBody3D + forces computed every physics step), no scripted speed.
##
## * Wing / stabiliser / fin are aerodynamic SURFACES: each one has its own air velocity (body speed + rotation x arm), angle of attack, lift + drag
##   with stall (CL curve -> flat plate), so the plane has real stability, roll / pitch / yaw damping, stall, spins, sideslip, flaps raise lift + drag.
## * 4 engines push at their real positions (thrust lapses with speed and air density, spool up slowly), reverse thrust on the ground.
## * Gear: 5 spring / damper ray wheels (nose + 2 body + 2 wing legs), tyre side grip, rolling resistance, brakes, nose-wheel steering. After take-off the
##   gear retracts and the leg nodes are hidden when fully up. Landing with the gear up = belly slide on the fuselage / engine boxes.
## * Everything moves: ailerons, flaps, slats, elevators, rudder, nose wheel steering, wheels spin, gear retracts (nodes named in AIRPLANE_CHANGES.md).
## * Fly-by-wire assist (assist = true): pitch-rate hold (auto trim) + wings levelling when the stick is released, so a thumb on a phone can fly it.
##   assist = false = raw surfaces.
##
## API (same style as HelicopterVehicle): chassis, piloted, set_piloted(), set_controls(pitch, roll, yaw, throttle_axis, brake), set_throttle(),
## toggle_gear(), set_gear(), set_flaps(), teleport(), force_release(), speed_kmh(), airspeed(), altitude(), height_above_ground(), on_ground().
## Stick: pitch + = nose DOWN (stick forward, like the helicopter), roll + = right wing down, yaw + = nose right.
## Keyboard when piloted: W/S pitch, A/D roll, Q/E rudder, Shift / Ctrl throttle up / down, Space or B brake, G gear, F flaps (cycles), R toggles assist, X get out (on the ground).

signal crashed

# ───────────── mass / inertia (model space: nose = -Z, wheels touch y = 0) ─────────────
const MASS := 190000.0
const COM := Vector3(0.0, 3.5, -3.53)
const INERTIA := Vector3(3.4e7, 4.6e7, 1.05e7)    # pitch (x), yaw (y), roll (z)

# ───────────── engines ─────────────
const ENGINES: Array = [Vector3(-17.1, 3.0, -0.63), Vector3(-9.65, 2.2, -8.45), Vector3(9.65, 2.2, -8.45), Vector3(17.1, 3.0, -0.63)]
const THRUST_MAX := 170000.0      # N per engine
const THRUST_LAPSE := 0.0017      # 1/(m/s): thrust lost with speed
const REVERSE_FRAC := 0.5
const BOOST_SPEED := 16.67          # 60 km/h: above this the forward thrust is boosted
const BOOST_GAIN := 2.0             # +200 % (thrust x3), blended in over BOOST_BLEND m/s so there is no jerk at 60 km/h
const BOOST_BLEND := 4.0
const SPOOL_UP := 0.45            # 1/s engine response (slow, jet engines lag)
const SPOOL_DOWN := 0.8
const THROTTLE_RATE := 0.35       # 1/s lever speed when the throttle axis is held

# ───────────── aerodynamics ─────────────
const RHO0 := 1.225
const ALPHA_STALL := 0.30         # rad (17 deg); slats add SLAT_STALL
const SLAT_STALL := 0.05
const CL_FLAP: Array = [0.0, 0.22, 0.55, 0.85]
const CD_FLAP: Array = [0.0, 0.010, 0.040, 0.090]
const FLAP_ANGLE: Array = [0.0, 0.09, 0.35, 0.52]   # drawn deflection (rad)
const CD0_WING := 0.022
const GEAR_DRAG := 0.012          # added to the wings' CD0 while the gear is down
const BODY_CDA := Vector3(70.0, 140.0, 7.0)         # drag area (m^2) of the fuselage along local x (side), y (belly / top), z (front)
const DIHEDRAL := 0.06            # rad: sideslip rolls the plane back to level
const AIL_MAX := 0.26             # rad
const ELEV_MAX := 0.40
const RUD_MAX := 0.42
const AIL_TAU := 0.45             # change of the effective angle of attack per rad of deflection
const ELEV_TAU := 0.65
const RUD_TAU := 0.6
const DRAW_ELEV := 0.30           # max drawn deflections (rad), smaller than the physics ones so the cut pieces stay attached
const DRAW_AIL := 0.30
const DRAW_RUD := 0.34
const SURF_RATE := 0.9            # rad/s: how fast a control surface moves

# surfaces: [position (local), area m^2, lift slope per rad, normal (local), kind]  kind: 0 wing inner, 1 wing outer, 2 stabiliser, 3 fin
const SURFS: Array = [
	[Vector3(-7.0, 4.0, -4.5), 80.0, 4.6, Vector3(0.06, 0.998, 0.0), 0],
	[Vector3(7.0, 4.0, -4.5), 80.0, 4.6, Vector3(-0.06, 0.998, 0.0), 0],
	[Vector3(-16.0, 4.8, -0.7), 80.0, 4.4, Vector3(0.06, 0.998, 0.0), 1],
	[Vector3(16.0, 4.8, -0.7), 80.0, 4.4, Vector3(-0.06, 0.998, 0.0), 1],
	[Vector3(-4.5, 6.2, 22.5), 40.0, 3.6, Vector3(0.0, 1.0, 0.0), 2],
	[Vector3(4.5, 6.2, 22.5), 40.0, 3.6, Vector3(0.0, 1.0, 0.0), 2],
	[Vector3(0.0, 9.5, 22.5), 45.0, 3.0, Vector3(1.0, 0.0, 0.0), 3],
]
const STAB_INCIDENCE := -0.06     # rad of the fixed stabiliser setting (trim at cruise speed)
const WING_INCIDENCE := 0.04

# ───────────── landing gear ─────────────
# [node name, strut top (local), load share of the weight, steering, braked]
const GEARS: Array = [
	["Gear_Nose", Vector3(0.0, 3.0, -22.48), 0.09, true, false],
	["Gear_Body_L", Vector3(-1.5, 3.0, -0.15), 0.215, false, true],
	["Gear_Body_R", Vector3(1.5, 3.0, -0.15), 0.215, false, true],
	["Gear_Wing_L", Vector3(-4.4, 3.0, -3.0), 0.24, false, true],
	["Gear_Wing_R", Vector3(4.4, 3.0, -3.0), 0.24, false, true],
]
const GEAR_REST := 3.0            # m: strut top -> ground with the plane resting
const GEAR_TRAVEL := 0.4          # m of extra extension (airborne) / static compression
const GEAR_ZETA := 0.45           # damping ratio of the oil strut
const MU_SIDE := 1.0
const MU_BRAKE := 0.5
const ROLL_RES := 0.02
const WHEEL_R := 0.52
const NOSE_STEER_MAX := 0.75      # rad
const GEAR_TIME := 7.0            # s to retract / extend
const GEAR_LIFT := 3.0            # m the legs move up when retracted
const GEAR_NODES: Array = ["Gear_Nose", "Gear_Body_L", "Gear_Body_R", "Gear_Wing_L", "Gear_Wing_R"]

const CRASH_SPEED := 28.0         # m/s lost in one step by a hard hit = wreck

var chassis: RigidBody3D
var piloted := false
var assist := true
var wrecked := false
var engine_on := false
var throttle := 0.0               # lever 0..1 (-REVERSE on the ground via set_controls throttle < 0)
var n1 := 0.0                     # engine speed 0..1 (follows the throttle slowly)
var gear_pos := 0.0               # 0 = down, 1 = up
var gear_target := 0.0
var flaps_level := 0
var flaps_auto := true
var gear_auto := true
var brake := 0.0
var lights := false
# autopilot: altitude hold / heading hold / auto-throttle (speed hold). Targets are set from the HUD.
var ap_alt := false
var ap_hdg := false
var ap_spd := false
var ap_alt_t := 0.0
var ap_hdg_t := 0.0               # rad, heading as atan2(-fwd.x, -fwd.z)
var ap_spd_t := 80.0              # m/s
var _light_node: SpotLight3D

var _ext := {"pitch": 0.0, "roll": 0.0, "yaw": 0.0, "thr": 0.0, "brake": 0.0, "set": false}
var _model: Node3D
var _nodes := {}
var _rest := {}                   # node name -> rest position
var _wheels: Array = []           # wheel nodes
var _wheel_ang := 0.0
var _el := 0.0                    # smoothed deflections (rad): elevator (+ = trailing edge down), aileron (+ = left down / right up), rudder
var _ail := 0.0
var _rud := 0.0
var _flap_ang := 0.0
var _slat := 0.0
var _trim := 0.0
var _steer := 0.0
var _gear_contact: Array = [false, false, false, false, false]
var _on_ground := true
var _agl := 0.0
var _prev_v := Vector3.ZERO
var _grace := 1.0
var _parked_t := 0.0
var _boxes_added := false


## Builds the physics body around an instance of Boeing747.glb (the model is moved under the body).
func setup(model: Node3D) -> void:
	_model = model
	chassis = RigidBody3D.new()
	chassis.name = "Chassis"
	chassis.top_level = true
	chassis.mass = MASS
	chassis.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	chassis.center_of_mass = COM
	chassis.inertia = INERTIA
	chassis.angular_damp = 0.05
	chassis.linear_damp = 0.0
	chassis.collision_layer = 1
	chassis.collision_mask = 1
	chassis.continuous_cd = true
	chassis.contact_monitor = true
	chassis.max_contacts_reported = 4
	chassis.can_sleep = false
	chassis.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	chassis.freeze = true
	chassis.set_meta("airplane", true)
	add_child(chassis)
	if model.get_parent() != null:
		model.get_parent().remove_child(model)
	chassis.add_child(model)
	model.transform = Transform3D.IDENTITY
	_collect(model)
	_store_surface_rest()
	_add_boxes()
	_light_node = SpotLight3D.new()
	_light_node.position = Vector3(0.0, 2.2, -24.0)
	_light_node.rotation = Vector3(-0.08, 0.0, 0.0)
	_light_node.spot_range = 220.0
	_light_node.spot_angle = 28.0
	_light_node.light_energy = 6.0
	_light_node.visible = false
	chassis.add_child(_light_node)
	var seat := preload("res://vehicles/airplane/AirplaneSeat.gd").new()
	seat.name = "Seat"
	seat.set("plane", self)
	add_child(seat)
	chassis.global_transform = global_transform


func _store_surface_rest() -> void:
	_rest_xf.clear()
	for nm in SURF_NODES:
		var n: Node3D = _nodes.get(nm)
		if n != null:
			_rest_xf[nm] = n.transform


func _ready() -> void:
	if chassis != null:
		chassis.global_transform = global_transform
	set_physics_process(true)


func _collect(root: Node) -> void:
	for n in root.find_children("*", "Node3D", true, false):
		var nm := String(n.name)
		_nodes[nm] = n
		_rest[nm] = (n as Node3D).position
		if nm.contains("_Wheel_"):
			_wheels.append(n)


## Simple boxes: fuselage, wings, tail, fin, 4 engines (the same as a parked plane); the wheels work through the ray springs.
func _add_boxes() -> void:
	if _boxes_added:
		return
	_boxes_added = true
	for b in [[Vector3(6.8, 6.4, 52.0), Vector3(0, 4.7, 0.0)], [Vector3(49.0, 0.9, 15.0), Vector3(0, 3.6, 3.0)], [Vector3(17.0, 0.6, 8.0), Vector3(0, 6.2, 24.5)],
			[Vector3(1.2, 9.0, 13.0), Vector3(0, 11.5, 22.0)], [Vector3(2.6, 2.4, 3.8), Vector3(9.65, 2.2, -8.45)], [Vector3(2.6, 2.4, 3.8), Vector3(-9.65, 2.2, -8.45)],
			[Vector3(2.6, 2.4, 3.8), Vector3(17.1, 2.2, -0.65)], [Vector3(2.6, 2.4, 3.8), Vector3(-17.1, 2.2, -0.65)]]:
		var cs := CollisionShape3D.new()
		var sh := BoxShape3D.new()
		sh.size = b[0]
		cs.shape = sh
		cs.position = b[1]
		chassis.add_child(cs)


# ───────────────────────────────────────────── public API ─────────────────────────────────────────────

func set_piloted(on: bool) -> void:
	piloted = on
	if on:
		chassis.freeze = false
		_grace = 2.0
		_parked_t = 0.0
		_prev_v = chassis.linear_velocity
		engine_on = true
	else:
		_ext = {"pitch": 0.0, "roll": 0.0, "yaw": 0.0, "thr": 0.0, "brake": 0.0, "set": false}
		gear_target = 0.0
		gear_auto = true
		flaps_auto = true
		ap_alt = false
		ap_hdg = false
		ap_spd = false
		lights = false


## pitch + = nose down, roll + = right wing down, yaw + = nose right (all -1..1); thr_axis = lever speed (-1..1, held); brake 0..1.
func set_controls(pitch: float, roll: float, yaw: float, thr_axis: float, brake_in: float) -> void:
	_ext = {"pitch": clampf(pitch, -1.0, 1.0), "roll": clampf(roll, -1.0, 1.0), "yaw": clampf(yaw, -1.0, 1.0),
			"thr": clampf(thr_axis, -1.0, 1.0), "brake": clampf(brake_in, 0.0, 1.0), "set": true}


## Autopilot from the HUD: the targets start at the current altitude / heading / speed.
func toggle_ap(which: String) -> void:
	var b := chassis.global_transform.basis
	match which:
		"alt":
			ap_alt = not ap_alt
			ap_alt_t = chassis.global_position.y
		"hdg":
			ap_hdg = not ap_hdg
			ap_hdg_t = atan2(b.z.x, b.z.z)
		"spd":
			ap_spd = not ap_spd
			ap_spd_t = maxf(chassis.linear_velocity.length(), 60.0)


func heading_deg() -> float:
	var b := chassis.global_transform.basis
	return fposmod(-rad_to_deg(atan2(b.z.x, b.z.z)), 360.0)   # compass: 0 = -Z (north), clockwise


func set_throttle(v: float) -> void:
	throttle = clampf(v, 0.0, 1.0)


func set_gear(down: bool) -> void:
	gear_auto = false
	gear_target = 0.0 if down else 1.0


func toggle_gear() -> void:
	gear_auto = false
	gear_target = 0.0 if gear_target > 0.5 else 1.0


## 0..3 (0 = up, 3 = landing). Switches the automatic flaps off.
func set_flaps(level: int) -> void:
	flaps_level = clampi(level, 0, 3)
	flaps_auto = false


func teleport(xf: Transform3D) -> void:
	_grace = 1.5
	chassis.linear_velocity = Vector3.ZERO
	chassis.angular_velocity = Vector3.ZERO
	chassis.global_transform = xf
	global_transform = xf
	throttle = 0.0
	n1 = 0.0


func force_release() -> void:
	set_piloted(false)


func speed_kmh() -> float:
	return chassis.linear_velocity.length() * 3.6 if chassis != null else 0.0


func airspeed() -> float:
	return chassis.linear_velocity.length() if chassis != null else 0.0


func altitude() -> float:
	return chassis.global_position.y if chassis != null else 0.0


func height_above_ground() -> float:
	return _agl


func on_ground() -> bool:
	return _on_ground


func gear_is_down() -> bool:
	return gear_pos < 0.05


# ───────────────────────────────────────────── physics ─────────────────────────────────────────────

func _physics_process(dt: float) -> void:
	if chassis == null:
		return
	if chassis.freeze:
		_animate(dt, Vector3.ZERO, Vector3.ZERO)
		return
	_grace = maxf(_grace - dt, 0.0)
	var b: Basis = chassis.global_transform.basis
	var bt: Basis = b.transposed()
	var v_l: Vector3 = bt * chassis.linear_velocity
	var w_l: Vector3 = bt * chassis.angular_velocity
	var rho := RHO0 * exp(-chassis.global_position.y / 8500.0)

	_read_input(dt, b, w_l)
	_update_flaps(v_l.length())
	_update_gear(dt)
	_aero(b, v_l, w_l, rho)
	_engines(b, v_l, rho, dt)
	_wheels_step(b, dt)
	_ground_height()
	_crash_check(dt)
	_animate(dt, v_l, w_l)
	_prev_v = chassis.linear_velocity
	# parked and slow: freeze so it never creeps on the apron
	if not piloted and _on_ground and chassis.linear_velocity.length() < 0.4 and chassis.angular_velocity.length() < 0.05:
		_parked_t += dt
		if _parked_t > 1.5:
			chassis.freeze = true
	else:
		_parked_t = 0.0


var _pitch_in := 0.0
var _roll_in := 0.0
var _yaw_in := 0.0
var _key_gear := false
var _key_flap := false
var _key_assist := false


func _read_input(dt: float, b: Basis, w_l: Vector3) -> void:
	var p := 0.0
	var r := 0.0
	var y := 0.0
	var thr_ax := 0.0
	var brk := 0.0
	if piloted and not wrecked:
		if bool(_ext["set"]):
			p = float(_ext["pitch"])
			r = float(_ext["roll"])
			y = float(_ext["yaw"])
			thr_ax = float(_ext["thr"])
			brk = float(_ext["brake"])
		if absf(p) < 0.01:
			p = (1.0 if _key(KEY_W) else 0.0) - (1.0 if _key(KEY_S) else 0.0)
		if absf(r) < 0.01:
			r = (1.0 if _key(KEY_D) else 0.0) - (1.0 if _key(KEY_A) else 0.0)
		if absf(y) < 0.01:
			y = (1.0 if _key(KEY_E) else 0.0) - (1.0 if _key(KEY_Q) else 0.0)
		if absf(thr_ax) < 0.01:
			thr_ax = (1.0 if _key(KEY_SHIFT) else 0.0) - (1.0 if _key(KEY_CTRL) else 0.0)
		if brk < 0.01 and (_key(KEY_SPACE) or _key(KEY_B)):
			brk = 1.0
		var g := _key(KEY_G)
		if g and not _key_gear:
			toggle_gear()
		_key_gear = g
		var f := _key(KEY_F)
		if f and not _key_flap:
			set_flaps((flaps_level + 1) % 4)
		_key_flap = f
		var a := _key(KEY_R)
		if a and not _key_assist:
			assist = not assist
		_key_assist = a
	elif not wrecked:
		brk = 1.0                     # parked: parking brake
	# throttle lever: -1 .. 1 axis moves it; below 0 on the ground = reverse thrust
	if piloted and not wrecked:
		throttle = clampf(throttle + thr_ax * THROTTLE_RATE * dt, 0.0, 1.0)
	else:
		throttle = 0.0
	brake = move_toward(brake, brk, 4.0 * dt)
	_reverse = piloted and thr_ax < -0.5 and throttle < 0.02 and _on_ground
	# smooth stick
	_pitch_in = move_toward(_pitch_in, p, 3.0 * dt)
	_roll_in = move_toward(_roll_in, r, 3.0 * dt)
	_yaw_in = move_toward(_yaw_in, y, 3.0 * dt)
	# --- autopilot (the stick overrides an axis while it is moved) ---
	var air := chassis.linear_velocity.length()
	var elev_cmd := _pitch_in
	var roll_cmd := _roll_in
	if piloted and not wrecked and not _on_ground:
		if ap_alt and absf(_pitch_in) < 0.1:
			var vs_des := clampf((ap_alt_t - chassis.global_position.y) * 0.12, -9.0, 9.0)
			elev_cmd = clampf((chassis.linear_velocity.y - vs_des) * 0.06, -0.5, 0.5)    # + = nose down
		if ap_hdg and absf(_roll_in) < 0.1:
			var hdg := atan2(-(-b.z).x, -(-b.z).z)
			var err := wrapf(ap_hdg_t - hdg, -PI, PI)                                       # err > 0: target is to the left
			var bank_des := clampf(-err * 1.3, -0.5, 0.5)                                    # + = right wing down
			var bank_now := atan2(-b.x.y, b.y.y)
			roll_cmd = clampf((bank_des - bank_now) * 2.0, -1.0, 1.0)
		if ap_spd:
			throttle = clampf(throttle + clampf((ap_spd_t - air) * 0.012, -0.25, 0.25) * dt, 0.0, 1.0)
	if _light_node != null:
		_light_node.visible = lights and not wrecked
	if assist and air > 35.0 and not _on_ground and not wrecked:
		if absf(_pitch_in) < 0.05:
			_trim = clampf(_trim + w_l.x * 0.8 * dt, -0.28, 0.28)
		if absf(_roll_in) < 0.05:
			var bank := atan2(-b.x.y, b.y.y)          # + = right wing down
			if absf(bank) < 1.1:
				roll_cmd = clampf(-bank * 0.9, -0.8, 0.8)    # bank > 0 (right wing down) needs a left roll command
	_elev_target = elev_cmd * ELEV_MAX + _trim
	_ail_target = roll_cmd * AIL_MAX
	_rud_target = -_yaw_in * RUD_MAX
	# nose wheel steering: full at walking speed, fades with speed (the rudder takes over)
	var gs := chassis.linear_velocity.length()
	_steer = move_toward(_steer, _yaw_in * NOSE_STEER_MAX * clampf(1.0 - gs / 45.0, 0.12, 1.0), 2.5 * dt)


var _elev_target := 0.0
var _ail_target := 0.0
var _rud_target := 0.0
var _reverse := false


func _update_flaps(speed: float) -> void:
	if wrecked:
		return
	if flaps_auto:
		if speed < 88.0:
			flaps_level = 2
		elif speed < 115.0:
			flaps_level = 1
		else:
			flaps_level = 0


func _update_gear(dt: float) -> void:
	gear_pos = move_toward(gear_pos, gear_target, dt / GEAR_TIME)
	# automatic: gear goes up after take-off (positive climb, 8 m up) and comes down again on a low slow approach (only if not manually set)
	if piloted and not wrecked and gear_auto:
		if gear_target < 0.5 and not _on_ground and _agl > 12.0 and chassis.linear_velocity.y > 2.0 and chassis.linear_velocity.length() > 80.0:
			gear_target = 1.0
		elif gear_target > 0.5 and _agl < 250.0 and chassis.linear_velocity.length() < 90.0 and chassis.linear_velocity.y < -1.0:
			gear_target = 0.0


## One aerodynamic surface after the other: force at its own position from its own air velocity.
func _aero(b: Basis, v_l: Vector3, w_l: Vector3, rho: float) -> void:
	var flap := float(CL_FLAP[flaps_level])
	var flap_d := float(CD_FLAP[flaps_level])
	var stall := ALPHA_STALL + (SLAT_STALL if flaps_level > 0 else 0.0)
	var gear_cd := GEAR_DRAG * (1.0 - gear_pos)
	for s in SURFS:
		var pos: Vector3 = s[0]
		var area: float = s[1]
		var slope: float = s[2]
		var n: Vector3 = (s[3] as Vector3).normalized()
		var kind: int = s[4]
		var r: Vector3 = pos - COM
		var vs: Vector3 = v_l + w_l.cross(r)
		# chord direction f = -Z (the leading edge is at -Z); for the fin the normal is x
		var vf := -vs.z
		var vn := vs.dot(n)
		var cl0 := 0.0
		var cd0 := CD0_WING if kind <= 1 else 0.012
		var defl := 0.0
		match kind:
			0:
				cl0 = WING_INCIDENCE * slope + flap
				cd0 += flap_d + gear_cd
			1:
				cl0 = WING_INCIDENCE * slope + flap * 0.35
				cd0 += flap_d * 0.4
				defl = _ail * (-1.0 if pos.x > 0.0 else 1.0) * AIL_TAU    # left: + down = more lift; right the opposite
			2:
				cl0 = STAB_INCIDENCE * slope
				defl = _el * ELEV_TAU
			3:
				defl = _rud * RUD_TAU
		var vv := sqrt(vf * vf + vn * vn)
		if vv < 0.5:
			continue
		var alpha := atan2(-vn, vf) + defl
		var sm := smoothstep(stall, stall + 0.14, absf(alpha))
		var lin := clampf(slope * alpha + cl0, -1.6 - flap * 0.6, 1.6 + flap * 0.6)
		var plate := 1.1 * sin(2.0 * alpha)
		var cl := lin * (1.0 - sm) + plate * sm
		var ar := 7.0 if kind <= 1 else 4.0
		var cd := cd0 + cl * cl / (PI * 0.8 * ar) + sm * 1.2 * sin(alpha) * sin(alpha)
		var q := 0.5 * rho * vv * vv * area
		# airflow frame: w_hat = movement direction in the (f, n) plane; lift is perpendicular to it
		var w_hat := (vf * Vector3(0, 0, -1) + vn * n) / vv
		# lift is perpendicular to the real airflow (the airflow angle, without the control deflection)
		var flow := atan2(-vn, vf)
		var lift_dir := Vector3(0, 0, -1) * sin(flow) + n * cos(flow)
		var f_l: Vector3 = lift_dir * (q * cl) - w_hat * (q * cd)
		chassis.apply_force(b * f_l, b * pos)
	# fuselage / body drag (per axis)
	var sq := 0.5 * rho
	var bd := Vector3(-sq * BODY_CDA.x * absf(v_l.x) * v_l.x, -sq * BODY_CDA.y * absf(v_l.y) * v_l.y, -sq * BODY_CDA.z * absf(v_l.z) * v_l.z)
	chassis.apply_force(b * bd, b * (Vector3(0, 4.7, 0) - Vector3.ZERO))


func _engines(b: Basis, v_l: Vector3, rho: float, dt: float) -> void:
	var want := throttle
	if _reverse:
		want = 0.8
	if wrecked:
		want = 0.0
	n1 = move_toward(n1, want, (SPOOL_UP if want > n1 else SPOOL_DOWN) * dt)
	var air := maxf(-v_l.z, 0.0)
	var lapse := clampf(1.0 - THRUST_LAPSE * air, 0.15, 1.0)
	var dens := pow(rho / RHO0, 0.7)
	var t := THRUST_MAX * n1 * lapse * dens
	t *= 1.0 + BOOST_GAIN * clampf((air - BOOST_SPEED) / BOOST_BLEND, 0.0, 1.0)
	if _reverse:
		t = -THRUST_MAX * REVERSE_FRAC * n1 * dens * clampf(1.0 - air / 70.0, 0.0, 1.0)
	for e in ENGINES:
		chassis.apply_force(b * Vector3(0.0, 0.0, -t), b * (e as Vector3))


func _wheels_step(b: Basis, dt: float) -> void:
	var space := get_world_3d().direct_space_state
	var xf: Transform3D = chassis.global_transform
	var any := false
	var up := b.y
	var lin_v := chassis.linear_velocity
	var ang_v := chassis.angular_velocity
	var com_w: Vector3 = xf * COM
	var gear_ok := gear_pos < 0.2 and not wrecked
	for i in GEARS.size():
		var g: Array = GEARS[i]
		_gear_contact[i] = false
		if not gear_ok:
			continue
		var top: Vector3 = xf * (g[1] as Vector3)
		var q := PhysicsRayQueryParameters3D.create(top, top - up * (GEAR_REST + GEAR_TRAVEL), 1, [chassis.get_rid()])
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			continue
		var p: Vector3 = hit["position"]
		var n: Vector3 = hit["normal"]
		var d := top.distance_to(p)
		var comp := (GEAR_REST + GEAR_TRAVEL) - d              # 0 at full extension; GEAR_TRAVEL at rest
		_gear_contact[i] = true
		any = true
		var share: float = g[2]
		var load_n := MASS * 9.81 * share
		var k := load_n / GEAR_TRAVEL
		var m_eff := MASS * share
		var c := 2.0 * GEAR_ZETA * sqrt(k * m_eff)
		var rel := p - com_w
		var vp: Vector3 = lin_v + ang_v.cross(rel)
		var f_s := maxf(k * comp - c * vp.dot(up), 0.0)
		var fn := minf(f_s, load_n * 6.0)
		var force: Vector3 = n * fn
		# tyre: forward / side axes on the ground plane
		var fwd: Vector3 = -b.z
		if bool(g[3]):
			fwd = fwd.rotated(up, -_steer)
		fwd = (fwd - n * fwd.dot(n)).normalized()
		var side: Vector3 = n.cross(fwd).normalized()
		var vf := vp.dot(fwd)
		var vs := vp.dot(side)
		var f_side := clampf(-vs * m_eff / dt * 0.5, -MU_SIDE * fn, MU_SIDE * fn)
		var f_roll := -clampf(vf * 0.5, -1.0, 1.0) * ROLL_RES * fn
		var f_brk := 0.0
		if bool(g[4]) and brake > 0.01:
			f_brk = clampf(-vf * m_eff / dt * 0.5, -MU_BRAKE * brake * fn, MU_BRAKE * brake * fn)
		force += side * f_side + fwd * (f_roll + f_brk)
		chassis.apply_force(force, p - chassis.global_position)
	_on_ground = any


func _ground_height() -> void:
	var space := get_world_3d().direct_space_state
	var o: Vector3 = chassis.global_position + Vector3.UP * 2.0
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(o, o + Vector3.DOWN * 1500.0, 1, [chassis.get_rid()]))
	_agl = (o.y - float(hit["position"].y) - 2.0) if not hit.is_empty() else 1500.0


func _crash_check(dt: float) -> void:
	if wrecked or _grace > 0.0:
		return
	var dv := (chassis.linear_velocity - _prev_v).length()
	if dv > CRASH_SPEED and chassis.get_contact_count() > 0:
		wrecked = true
		throttle = 0.0
		crashed.emit()


# ───────────────────────────────────────────── animation ─────────────────────────────────────────────

func _animate(dt: float, v_l: Vector3, w_l: Vector3) -> void:
	_el = move_toward(_el, clampf(_elev_target, -0.5, 0.5), SURF_RATE * dt)
	_ail = move_toward(_ail, _ail_target, SURF_RATE * dt)
	_rud = move_toward(_rud, _rud_target, SURF_RATE * dt)
	_flap_ang = move_toward(_flap_ang, float(FLAP_ANGLE[flaps_level]), 0.12 * dt * 3.0)
	_slat = move_toward(_slat, 1.0 if flaps_level > 0 else 0.0, 0.6 * dt)
	# trailing edge down = + rotation about each piece's hinge line (local X of its node in Boeing747.glb v2)
	# drawn angles are limited so the cut pieces never open big gaps next to the wing / stabiliser
	var el_d := clampf(_el, -DRAW_ELEV, DRAW_ELEV)
	var ail_d := clampf(_ail, -DRAW_AIL, DRAW_AIL)
	_rot("Elevator_L", el_d, 0)
	_rot("Elevator_R", el_d, 0)
	_rot("Aileron_L", ail_d, 0)      # left: + = down
	_rot("Aileron_R", -ail_d, 0)     # right: the opposite
	_rot("Flap_Inner_L", _flap_ang, 0)
	_rot("Flap_Inner_R", _flap_ang, 0)
	_rot("Flap_Outer_L", _flap_ang, 0)
	_rot("Flap_Outer_R", _flap_ang, 0)
	_rot("Slat_L", -0.32 * _slat, 0)  # leading edge piece (hinge at its rear): negative = nose of the slat down
	_rot("Slat_R", -0.32 * _slat, 0)
	_rot("Rudder", clampf(_rud, -DRAW_RUD, DRAW_RUD), 1)
	# nose wheel steering
	_rot("Gear_Nose", -_steer, 1)
	# wheels: spin from the ground speed (slowly dying out in the air)
	var fwd_speed := -v_l.z
	if not _on_ground:
		fwd_speed = fwd_speed * 0.0
		_wheel_spin = move_toward(_wheel_spin, 0.0, 6.0 * dt)
	else:
		_wheel_spin = fwd_speed / WHEEL_R
	_wheel_ang = fposmod(_wheel_ang - _wheel_spin * dt, TAU)
	for w in _wheels:
		(w as Node3D).rotation.x = _wheel_ang
	# retracting gear: the legs move up into the body, hidden when fully up
	var lift := gear_pos * GEAR_LIFT
	for nm in GEAR_NODES:
		var n: Node3D = _nodes.get(nm)
		if n == null:
			continue
		var rest: Vector3 = _rest[nm]
		var inward := 0.0
		if nm != "Gear_Nose":
			inward = -signf(rest.x) * 0.6 * gear_pos
		n.position = rest + Vector3(inward, lift, 0.0)
		n.visible = gear_pos < 0.97


var _wheel_spin := 0.0


const SURF_NODES: Array = ["Elevator_L", "Elevator_R", "Aileron_L", "Aileron_R", "Flap_Inner_L", "Flap_Inner_R", "Flap_Outer_L", "Flap_Outer_R", "Slat_L", "Slat_R", "Rudder"]
var _rest_xf := {}   # control surface name -> rest transform (origin ON the hinge line, local +X = hinge axis; Boeing747.glb v2)


## Control surfaces: in Boeing747.glb every surface node has its origin on its real hinge line and local +X along the hinge,
## so a rotation about local X is the deflection (+ = trailing edge down; rudder: + = trailing edge to +x).
func _rot(nm: String, ang: float, axis: int) -> void:
	var n: Node3D = _nodes.get(nm)
	if n == null:
		return
	if _rest_xf.has(nm):
		var rest_xf: Transform3D = _rest_xf[nm]
		n.transform = Transform3D(rest_xf.basis * Basis(Vector3.RIGHT, ang), rest_xf.origin)
		return
	if axis == 0:
		n.rotation.x = ang
	elif axis == 1:
		n.rotation.y = ang
	else:
		n.rotation.z = ang


func _key(k: Key) -> bool:
	return Input.is_physical_key_pressed(k)
