class_name PoliceCar
extends Node
## Police section 4 + 5: a police car = a PoliceVehicle (its own body, NOT a civilian traffic car) with id police_suv / police_gt500 + flashing red/blue lights + a siren.
## Section 5 = the driver brain. It follows the player (on foot or in a car) over the STREETS (PoliceNav: route over the TrafficLanes graph,
## pure pursuit, slows before corners), never in a straight line through buildings. Roles set by PoliceDirector:
##   &"chase"     : follows the player; stops near him (on foot / standing car) and the cop gets out (exit-car animation)
##   &"intercept" : drives to a point AHEAD of the player's car and blocks the street there (encirclement / roadblock)
##   &"ram"       : drives into the player's car (impulse on his chassis, with a cooldown)
## The police cars are completely separate from the civilian traffic system (no TrafficManager / TrafficCar / TrafficLanes cars). leave(): the car drives away and is removed.

signal cop_out(cop: PoliceCop)

var swat_cops: bool = false          # section 8: the cops that get out are SWAT (the Tiger)
var had_gunner: bool = false         # a gunner was mounted once (a dead / dismounted one is not replaced)
var gunner: PoliceCop = null         # the passenger: leans out of the window and shoots (PoliceDirector mounts / aims / fires him)

const IDS: Array[String] = ["police_suv", "police_gt500"]
const STOP_DIST: float = 11.0
const SIREN_RANGE: float = 32.0
const LIGHTS := {   # model space (front = -Z): roof/dash bar x,y,z and grille pair x,y,z
	"police_suv": {"bx": 0.34, "by": 1.72, "bz": -0.15, "fx": 0.55, "fy": 0.62, "fz": -2.38,
			"bar_mesh": "Body_Body_3", "bar_min": Vector3(-0.72, 1.48, 0.0), "bar_max": Vector3(0.72, 1.75, 0.5)},   # the roof light bar of the glb itself
	"police_tiger": {"root": true, "bx": 0.45, "by": 3.0, "bz": -0.8, "fx": 0.9, "fy": 1.5, "fz": -3.0},   # on the car node itself (the model is turned / scaled); estimated, check in game
	"police_gt500": {"bx": 0.30, "by": 1.28, "bz": -0.55, "fx": 0.50, "fy": 0.62, "fz": -2.30,
			"bar_mesh": "Body_Body_2", "bar_min": Vector3(-0.60, 1.38, 0.2), "bar_max": Vector3(0.60, 1.50, 0.6)},   # the CopLights bar of the glb itself
}
const RED := Color(1.0, 0.05, 0.05)
const BLUE := Color(0.1, 0.25, 1.0)
const REPLAN_S: float = 0.45
const RAM_COOLDOWN: float = 1.0
const RAM_REACH: float = 3.5
const RAM_IMPULSE_PER_MS: float = 1400.0   # N*s per m/s of closing speed (about 0.55 of the player's car mass)
const RAM_IMPULSE_MAX: float = 12500.0
const BLOCK_STOP_DIST: float = 6.0
const PIT_IMPULSE_BASE: float = 1800.0  # role pit: sideways kick on the TAIL of the player's car (N*s) ...
const PIT_IMPULSE_PER_MS: float = 160.0   # ... plus this per m/s of his speed: his rear swings out and the car spins
const PIT_IMPULSE_MAX: float = 7500.0
const SQUEEZE_AHEAD: float = 9.0         # role squeeze: metres in front of the player's car it drives, slowing down
const FLANK_OFFSET: float = 4.2          # role flank: metres beside the player's car (centre to centre) it drives alongside
const GUNNER_SEAT := {   # car space (front = -Z, +X = right): where the window gunner stands (x is mirrored for the left window); tune in game
	"police_suv": Vector3(0.80, -0.32, -0.20),     # feet BELOW the floor inside the car: only the upper body is out of the window
	"police_gt500": Vector3(0.70, -0.58, -0.15),
}
static var _siren_stream: AudioStream = null
const SIREN_FILE: String = "res://audio/police_siren.mp3"

var car: PoliceVehicle
var role: StringName = &"chase"
var born_ms: int = Time.get_ticks_msec()   # when the car was created (the director does not teleport a fresh car)
var patrol: bool = false               # cruising like traffic until a crime is reported
var _lane: PackedVector2Array = PackedVector2Array()
var _from: int = -1
var _to: int = -1
var siren_on: bool = false              # PoliceDirector lets only the nearest car sound its siren (section 4 leftover)
var goal: Vector3 = Vector3.ZERO        # the player's feet (set by PoliceDirector every frame)
var goal_vel: Vector3 = Vector3.ZERO
var goal_car: RigidBody3D = null        # the player's car body while he drives (null = on foot)
var blocked_done: bool = false          # intercept: the car stands in its blocking spot
var _w: WantedSystem
var cop_factory: Callable           # PoliceDirector: gives a pooled cop (or null when the cap is reached)
var exit_path: PackedVector2Array = PackedVector2Array()   # waypoints out of the station yard (gate -> street)
var _releasing: bool = false
var side_angle: float = 0.0         # the side of the player this car closes in from (PoliceDirector)
var _feel_t: float = 0.0
var _dodge: float = 0.0             # steering correction away from an obstacle
var _brake: float = 1.0             # speed factor when something is ahead
var _state: StringName = &"drive"
var _cops_left: int = 1
var _t: float = 0.0
var _drive_t: float = 0.0
var _leave_t: float = 0.0
var _route: PackedVector2Array = PackedVector2Array()
var _route_idx: int = 0
var _replan_t: float = 0.0
var _route_goal := Vector2(INF, INF)
var _ram_cd: float = 0.0
var _flank_side: float = 1.0        # role flank: +1 = drives on the player's left, -1 = on his right (it keeps the side it is already on)
var _stuck_t: float = 0.0
const BAR_SHADER = preload("res://world/police/police_bar.gdshader")
static var _bar_mats: Dictionary = {}   # car_id -> the shared overlay material of that model's light bar
var _bar_mi: MeshInstance3D = null      # the mesh of the model that carries the light bar (SUV / GT500); null = Tiger (built boxes)
var _bar_on: bool = false
var _mats: Array[StandardMaterial3D] = []   # [roofL, roofR, frontL, frontR]
var _siren: AudioStreamPlayer3D


## Cars that are not needed any more wait UNDER the map (hidden, no collision, no processing) and come back from there: no police car is
## built again (the model, the boxes, the light bar) and none is deleted just because the stars went away. Only a car that exploded is gone.
const PARK_POS := Vector3(0.0, -720.0, 0.0)
const PARK_MAX: int = 8
static var _parked: Array = []   # PoliceVehicle


static func _take_parked(id: String) -> PoliceVehicle:
	for i in range(_parked.size() - 1, -1, -1):
		var v = _parked[i]
		if not is_instance_valid(v) or not (v as Node).is_inside_tree():
			_parked.remove_at(i)
			continue
		if (v as PoliceVehicle).car_id == id:
			_parked.remove_at(i)
			return v as PoliceVehicle
	return null


## Parks a vehicle under the map. false = it cannot be reused (exploded / pool full): the caller frees it.
static func park_vehicle(c: PoliceVehicle) -> bool:
	if c == null or not is_instance_valid(c) or c.dead or c.hp <= 0.0 or not c.is_inside_tree() or _parked.size() >= PARK_MAX:
		return false
	c.recycle_reset()
	c.remove_from_group("police_cars")   # a parked car is not an obstacle / a unit of anybody
	c.set_lod(2)
	c.speed = 0.0
	c.target_speed = 0.0
	c.pos = PARK_POS
	c.global_position = PARK_POS
	c.reset_physics_interpolation()
	c.process_mode = Node.PROCESS_MODE_DISABLED
	_parked.append(c)
	return true


## Instance side of the parking: the siren and the lights stop, then the body goes under the map (the controller itself is freed by the caller).
func retire_to_pool() -> bool:
	if _siren != null and is_instance_valid(_siren) and _siren.playing:
		_siren.stop()
	for m in _mats:
		m.emission_energy_multiplier = 0.0
	_bar_set(false)
	return PoliceCar.park_vehicle(car)


static func spawn(scene: Node, id: String, at: Vector3, heading: float, w: WantedSystem, cops: int = 1, swat_cops: bool = false) -> PoliceCar:
	var c: PoliceVehicle = _take_parked(id)
	var reused: bool = c != null
	if not reused:
		c = PoliceVehicle.create(id, at.y)
		if c == null:
			return null
	var pc := PoliceCar.new()
	pc.car = c
	pc._w = w
	pc._cops_left = cops
	pc.swat_cops = swat_cops
	if reused:
		if c.get_parent() != scene:
			c.reparent(scene, false)
		c.process_mode = Node.PROCESS_MODE_INHERIT
		c.set_physics_process(true)   # the warm-up switched it off
		c.set_lod(0)
	else:
		scene.add_child(c)
	scene.add_child(pc)
	c.add_to_group("police_cars")
	c.place(at, heading, 8.0)
	pc._build_lights()
	return pc


func leave() -> void:
	if _state != &"leave":
		_state = &"leave"
		_leave_t = 9.0
		dismount_gunner()


## The car exploded (PoliceVehicle.dead): nobody inside survives, the siren stops, the burnt wreck stays 45 s and then goes away.
func _wreck_tick(delta: float) -> void:
	if _state != &"wreck":
		_state = &"wreck"
		_leave_t = 45.0   # the wreck burns for 40 s (PoliceWreckFx), then it goes away
		_cops_left = 0
		blocked_done = false
		var g: PoliceCop = gunner
		gunner = null
		if g != null and is_instance_valid(g) and g.alive:
			g.kill(Vector3.UP)
		if _siren != null and _siren.playing:
			_siren.stop()
		for m in _mats:
			m.emission_energy_multiplier = 0.0
		_bar_set(false)
	_leave_t -= delta
	if _leave_t <= 0.0:
		car.queue_free()
		queue_free()


func is_driving() -> bool:
	return _state == &"drive"


func cops_left() -> int:
	return _cops_left


func has_gunner() -> bool:
	return gunner != null and is_instance_valid(gunner) and gunner.alive and gunner.mount_car != null


## The window gunner rides in this car (the cop comes from PoliceDirector). He stands on the window facing `toward` (world xz point).
func mount_gunner(c: PoliceCop, toward: Vector3) -> void:
	if c == null or car == null:
		return
	gunner = c
	had_gunner = true
	var right: Vector3 = car.global_transform.basis.x
	var side: float = 1.0 if (toward - car.global_position).dot(right) >= 0.0 else -1.0
	c.mount(car, side, GUNNER_SEAT.get(car.car_id, Vector3(0.9, -0.1, -0.3)))


## The gunner climbs out (the car stops / leaves): he stands beside the car and joins the foot police (cop_out). emit_out = false: the caller takes him over.
func dismount_gunner(emit_out: bool = true) -> void:
	var g: PoliceCop = gunner
	gunner = null
	if g == null or not is_instance_valid(g) or not g.alive:
		return
	g.unmount()
	if emit_out and car != null and is_instance_valid(car):
		g.exit_car(car)
		cop_out.emit(g)


func xz() -> Vector2:
	return Vector2(car.pos.x, car.pos.z) if car != null else Vector2.ZERO


func _player() -> Node3D:
	var p: Variant = _w.get("_player") if _w != null else null
	return p as Node3D if p != null and is_instance_valid(p) else null


func _build_lights() -> void:
	if car.has_meta("pl_mats") and car.has_meta("pl_siren") and is_instance_valid(car.get_meta("pl_siren")):   # a reused car keeps its light bar and siren
		_mats.assign(car.get_meta("pl_mats"))
		_bar_mi = car.get_meta("pl_bar") as MeshInstance3D if car.has_meta("pl_bar") else null
		_siren = car.get_meta("pl_siren") as AudioStreamPlayer3D
		return
	var body: Node3D = car.body_node if car.body_node != null else car.model
	var cfg: Dictionary = LIGHTS[car.car_id]
	if bool(cfg.get("root", false)):
		body = car
	if cfg.has("bar_mesh"):
		_bar_mi = _find_bar(car.model if car.model != null else body, String(cfg["bar_mesh"]))
	if _bar_mi != null:
		var bmat: ShaderMaterial = _bar_mats.get(car.car_id)
		if bmat == null:
			bmat = ShaderMaterial.new()
			bmat.shader = BAR_SHADER
			bmat.set_shader_parameter("box_min", cfg["bar_min"])
			bmat.set_shader_parameter("box_max", cfg["bar_max"])
			_bar_mats[car.car_id] = bmat
		_bar_mi.material_overlay = bmat
		_bar_mi.set_meta("no_dent", true)
	for pair in ([] if _bar_mi != null else [["bx", "by", "bz", Vector3(0.5, 0.09, 0.2)], ["fx", "fy", "fz", Vector3(0.28, 0.07, 0.1)]]):
		for side in [-1, 1]:
			var col: Color = RED if side < 0 else BLUE
			var mi := MeshInstance3D.new()
			var bm := BoxMesh.new()
			bm.size = pair[3]
			mi.mesh = bm
			var m := StandardMaterial3D.new()
			m.albedo_color = col.darkened(0.7)
			m.emission_enabled = true
			m.emission = col
			m.emission_energy_multiplier = 0.0
			mi.material_override = m
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mi.set_meta("no_dent", true)   # the light bar is not body metal (CarDeform skips it)
			mi.position = Vector3(side * float(cfg[pair[0]]), float(cfg[pair[1]]), float(cfg[pair[2]]))
			body.add_child(mi)
			_mats.append(m)
	_siren = AudioStreamPlayer3D.new()
	_siren.stream = _make_siren()
	_siren.unit_size = 3.5       # only heard when the car is close: the sound fades fast ...
	_siren.max_distance = SIREN_RANGE   # ... and is silent beyond this
	_siren.volume_db = -3.0
	_siren.max_db = 0.0
	car.add_child(_siren)
	car.set_meta("pl_mats", _mats.duplicate())
	if _bar_mi != null:
		car.set_meta("pl_bar", _bar_mi)
	car.set_meta("pl_siren", _siren)


func _find_bar(root: Node, suffix: String) -> MeshInstance3D:
	for n in root.find_children("*", "MeshInstance3D", true, false):
		if String(n.name).ends_with(suffix):
			return n as MeshInstance3D
	return null


func _bar_set(on: bool) -> void:
	if _bar_mi != null and is_instance_valid(_bar_mi) and on != _bar_on:
		_bar_on = on
		_bar_mi.set_instance_shader_parameter("lights_on", 1.0 if on else 0.0)


## Procedural wail (no audio asset): 4 s loop, 650..1450 Hz sweep.
static func _make_siren() -> AudioStream:
	if _siren_stream != null:
		return _siren_stream
	if ResourceLoader.exists(SIREN_FILE):
		var file := load(SIREN_FILE) as AudioStreamMP3
		if file != null:
			file.loop = true
			_siren_stream = file
			return file
	var rate := 22050
	var n := rate * 4
	var data := PackedByteArray()
	data.resize(n * 2)
	var ph := 0.0
	for i in n:
		var t := float(i) / rate
		var f := 1050.0 + 400.0 * sin(TAU * t / 4.0 * 2.0 - PI / 2.0)
		ph += TAU * f / rate
		data.encode_s16(i * 2, int(sin(ph) * 0.55 * 32767.0))
	var s := AudioStreamWAV.new()
	s.format = AudioStreamWAV.FORMAT_16_BITS
	s.mix_rate = rate
	s.stereo = false
	s.data = data
	s.loop_mode = AudioStreamWAV.LOOP_FORWARD
	s.loop_begin = 0
	s.loop_end = n - 1   # the last valid sample (n is one past the buffer)
	_siren_stream = s
	return s


var _lit_key: int = -1   # last light phase written to the materials (-1 = never)


func _process(delta: float) -> void:
	var _tm: int = GameMonitor.t0()
	_process_timed(delta)
	GameMonitor.t1("PoliceCar._process (أضواء/صفارة)", _tm)


func _process_timed(delta: float) -> void:
	if car == null or not is_instance_valid(car):
		queue_free()
		return
	_t += delta
	var on: bool = not patrol and _state != &"gone" and _state != &"wreck" and car.lod < 2
	if _bar_mi != null:
		_bar_set(on)   # the model's own bar flashes by itself (shader + TIME): the script only switches it when the state changes
	var ph: int = int(_t * 9.0) % 8
	var l_on: bool = on and (ph == 0 or ph == 1 or ph == 2)
	var r_on: bool = on and (ph == 4 or ph == 5 or ph == 6)
	# only when the flash phase changes (9 times a second), not every frame: every write is a material update sent to the renderer
	var phase_key: int = (1 if l_on else 0) | (2 if r_on else 0)
	if phase_key != _lit_key:
		_lit_key = phase_key
		for k in _mats.size():
			var lit: bool = l_on if k % 2 == 0 else r_on
			_mats[k].emission_energy_multiplier = 7.0 if lit else 0.0
	if _siren != null:
		var want: bool = siren_on and _state != &"leave" and _state != &"wreck" and _w != null and _w.stars > 0 and _player() != null and xz().distance_to(Vector2(_player().global_position.x, _player().global_position.z)) < SIREN_RANGE
		if want and not _siren.playing:
			push_warning("BREADCRUMB police: siren start")
			_siren.play()
		elif not want and _siren.playing:
			_siren.stop()


var _gate: AiRate.Gate = AiRate.Gate.new()   # AI rate (see AiRate)


func _physics_process(delta: float) -> void:
	delta = _gate.step(delta)
	if delta <= 0.0:
		return
	var _tm: int = GameMonitor.t0()
	_physics_process_timed(delta)
	GameMonitor.t1("PoliceCar._physics_process (قيادة سيارة شرطة)", _tm)


func _physics_process_timed(delta: float) -> void:
	if car == null or not is_instance_valid(car):
		return
	if car.dead:
		_wreck_tick(delta)
		return
	if car.driver_killed:   # the cop at the wheel was shot: nobody drives any more (the gunner / passengers go on)
		car.target_speed = 0.0
		car.steer_input = 0.0
		_cops_left = 0
		return
	if _state == &"leave":
		car.target_speed = 14.0
		car.steer_input = 0.0
		_leave_t -= delta
		if _leave_t <= 0.0:
			if not retire_to_pool():
				car.queue_free()
			queue_free()
		return
	if patrol:
		_cruise(delta)
		return
	var pl := _player()
	if pl == null:
		return
	_ram_cd = maxf(0.0, _ram_cd - delta)
	if not exit_path.is_empty():
		_drive_out(delta)
		return
	var me: Vector2 = xz()
	var g := Vector2(goal.x, goal.z)
	var dist: float = me.distance_to(g)
	var pv := Vector2(goal_vel.x, goal_vel.z)
	var pspeed: float = pv.length()
	var in_car: bool = goal_car != null and is_instance_valid(goal_car)
	if _state == &"out":
		car.target_speed = 0.0
		car.steer_input = 0.0
		if in_car and pspeed > 6.0 and dist > 25.0:   # he drives off: the car takes up the chase again (the cop stays on foot)
			_state = &"drive"
			_drive_t = 0.0
		return
	_drive_t += delta
	var still: bool = pspeed < (2.0 if in_car else 3.5)
	if role != &"ram" and _cops_left > 0 and still and dist < STOP_DIST + 4.0 and car.speed < 1.5:
		_state = &"out"
		_release_cops()
		return
	if _cops_left > 0 and _drive_t > 25.0 and dist < 40.0 and car.speed < 1.0:
		_state = &"out"
		_release_cops()
		return
	_drive(delta, me, g, dist, pv, pspeed, in_car)


## Starts cruising on the lane a -> b.
func start_patrol(a: int, b: int) -> void:
	patrol = true
	_from = a
	_to = b
	_lane = TrafficLanes.lane_points(a, b).duplicate()


func _cruise(delta: float) -> void:
	var me: Vector2 = xz()
	while not _lane.is_empty() and me.distance_to(TrafficLanes.to_world(_lane[0])) < 5.0:
		_lane.remove_at(0)
	if _lane.is_empty():
		var opts: Array = TrafficLanes.next_nodes(_from, _to)
		var nxt: int = int(opts.pick_random()) if not opts.is_empty() else _from
		_from = _to
		_to = nxt
		_lane = TrafficLanes.lane_points(_from, _to).duplicate()
		return
	var to: Vector2 = TrafficLanes.to_world(_lane[0]) - me
	var err: float = wrapf(atan2(-to.x, -to.y) - car.heading, -PI, PI)
	_feel_t -= delta
	if _feel_t <= 0.0:
		_feel_t = 0.2
		_whiskers()
	car.steer_input = clampf(err * 2.2 + _dodge, -1.0, 1.0)
	car.target_speed = (4.0 if absf(err) > 0.5 else 8.0) * _brake
	_stuck_t = _stuck_t + delta if car.speed < 0.5 else 0.0
	if _stuck_t > 5.0:
		_stuck_t = 0.0
		car.reverse_t = 1.2


## Leaving the station: through the gate to the street, then the normal chase starts.
func _drive_out(delta: float) -> void:
	var to: Vector2 = exit_path[0] - xz()
	_stuck_t += delta
	if to.length() < 3.0 or _stuck_t > 6.0:
		exit_path.remove_at(0)
		_stuck_t = 0.0
		return
	var err: float = wrapf(atan2(-to.x, -to.y) - car.heading, -PI, PI)
	car.steer_input = clampf(err * 2.2, -1.0, 1.0)
	car.target_speed = 4.0 if absf(err) > 0.6 else 9.0


func _drive(delta: float, me: Vector2, g: Vector2, dist: float, pv: Vector2, pspeed: float, in_car: bool) -> void:
	var fwd := Vector2(-sin(car.heading), -cos(car.heading))
	var left := Vector2(-cos(car.heading), sin(car.heading))
	var aim: Vector2 = _aim_point(g, pv, pspeed, in_car, delta)
	var adist: float = me.distance_to(aim)
	# --- speed wish ---
	var spd: float = car.max_speed
	if in_car:
		if role == &"ram":
			spd = minf(car.max_speed, pspeed + 9.0)
		elif (role == &"chase" and dist < 16.0) or (role == &"flank" and dist < 30.0):
			spd = minf(car.max_speed, pspeed + 2.0 + maxf(dist - 7.0, 0.0) * 0.6)
		elif role == &"pit":
			spd = minf(car.max_speed, pspeed + (7.0 if dist > 9.0 else 3.5))   # catches up fast, then matches him
		elif role == &"squeeze":
			var in_front: bool = (xz() - g).dot(pv.normalized()) > 3.0
			spd = maxf(pspeed * 0.72, 3.0) if in_front else minf(car.max_speed, pspeed + 10.0)   # gets in front, then brakes: he must slow or crash
	else:
		spd = minf(car.max_speed, 22.0 if dist > 45.0 else clampf(dist * 0.55, 0.0, 22.0))
	# --- which way: straight when the line is clear and near, otherwise over the streets ---
	var steer_to: Vector2 = aim
	_line_t -= delta
	if _line_t <= 0.0:
		_line_t = 0.15 + randf() * 0.05
		_line_ok = adist < 42.0 and _clear_line(aim)
	var direct: bool = _line_ok and adist < 42.0
	if not direct:
		_replan_t -= delta
		if (_replan_t <= 0.0 or _route.size() < 2 or aim.distance_to(_route_goal) > 22.0) and PoliceNav.allow():
			_replan_t = REPLAN_S + randf() * 0.2
			_route = PoliceNav.route(me, aim)
			_route_idx = 0
			_route_goal = aim
		if _route.size() >= 2:
			var f: Dictionary = PoliceNav.follow(_route, me, clampf(6.0 + car.speed * 0.55, 7.0, 20.0), _route_idx)
			_route_idx = int(f["idx"])
			steer_to = f["target"]
			var turn: float = PoliceNav.turn_ahead(_route, _route_idx, me, 8.0 + car.speed * 1.2)
			spd = minf(spd, lerpf(car.max_speed, 7.0, clampf(turn / 1.3, 0.0, 1.0)))
	else:
		_route.resize(0)
	var to: Vector2 = steer_to - me
	var want_h: float = atan2(-to.x, -to.y)
	var err: float = wrapf(want_h - car.heading, -PI, PI)
	var steer: float = clampf(err * 1.8, -1.0, 1.0)
	if absf(err) > 0.9:
		spd = minf(spd, 6.0)
	# --- roles ---
	if role == &"intercept":
		if adist < BLOCK_STOP_DIST + car.speed * 0.5:
			spd = 0.0
			blocked_done = car.speed < 2.0
			if blocked_done:
				_turn_across(delta)   # parks sideways across the street: both lanes blocked
		else:
			blocked_done = false
	elif role == &"box" and in_car:
		spd = minf(spd, clampf((adist - 1.5) * 1.4, 0.0, 16.0))
	elif role == &"chase" and not in_car and dist < STOP_DIST:
		spd = 0.0
	if role == &"ram":
		_try_ram()
	elif role == &"pit":
		_try_pit()
	_feel_t -= delta
	if _feel_t <= 0.0:
		_feel_t = 0.12
		_whiskers()
	steer = clampf(steer + _dodge, -1.0, 1.0)
	if role != &"ram":
		spd *= _brake
	var look: float = 5.0 + car.speed * car.speed / (2.0 * car.max_brake)
	if car.is_wet(car.pos + car.forward() * look) or car.is_wet(car.pos + car.forward() * look * 0.5):
		var lw: bool = car.is_wet(car.pos + car.forward().rotated(Vector3.UP, 0.7) * look)
		steer = -1.0 if lw else 1.0
		spd = minf(spd, 4.0)
	car.target_speed = maxf(spd, 0.0)
	car.steer_input = steer
	if _stuck_t > 1.6 and car.reverse_t <= 0.0 and fmod(_stuck_t, 3.5) < 1.7:   # blocked: back off while turning, then try again
		car.reverse_t = 1.3
		car.steer_input = -signf(steer if absf(steer) > 0.1 else 1.0)
		_replan_t = 0.0
	if car.reverse_t > 0.0:
		car.steer_input = -signf(steer if absf(steer) > 0.1 else 1.0)
	# --- stuck (a wall, a wreck): re-route, then put it back on the street ---
	if car.target_speed > 2.0 and car.speed < 0.6:
		_stuck_t += delta
	else:
		_stuck_t = 0.0
	if _stuck_t > 3.5:
		_replan_t = 0.0
	if _stuck_t > 9.0 and (not _on_screen(car.global_position) or _stuck_t > 16.0):
		_unstick(me, g)


## Three feelers from the front bumper (centre and both sides): steer to the freer side and slow down before touching anything.
func _whiskers() -> void:
	if car.lod > 0:
		_dodge = 0.0
		_brake = 1.0
		return
	if (Engine.get_physics_frames() + int(get_instance_id() % 2)) % 2 != 0:
		return   # the feelers are cast every 2nd physics frame (staggered per car); the last result stays valid
	_dodge = 0.0
	_brake = 1.0
	var space := car.get_world_3d().direct_space_state
	var fwd: Vector3 = car.forward()
	var right: Vector3 = fwd.cross(Vector3.UP)
	var reach: float = 3.5 + car.speed * 0.7
	var free: Array[float] = [1.0, 1.0, 1.0]   # left, centre, right (1 = nothing in reach)
	var ex: Array[RID] = PoliceGun.skip.duplicate()   # one copy for the 3 feelers
	ex.append(car.get_rid())
	for i in 3:
		var s: float = float(i - 1)
		var from: Vector3 = car.global_position + Vector3.UP * 0.75 + fwd * 2.2 + right * s * 0.95
		var q := PoliceGun.ray(from, from + (fwd + right * s * 0.35).normalized() * reach)
		q.exclude = ex
		var hit := space.intersect_ray(q)
		if not hit.is_empty() and absf((hit["normal"] as Vector3).y) < 0.7:
			free[i] = from.distance_to(hit["position"]) / reach
	var worst: float = minf(free[0], minf(free[1], free[2]))
	if worst >= 1.0:
		return
	var dir: float = 1.0 if free[0] >= free[2] else -1.0   # +1 = left
	_dodge = dir * (1.0 - worst) * 1.2
	_brake = clampf(minf(free[1] * 1.2, 0.4 + worst), 0.25, 1.0)


## Where the car is heading for: the player (+ lead when he drives); intercept = a street point AHEAD of his car.
var _aim_cache := Vector2.ZERO
var _aim_t: float = 0.0
func _aim_point(g: Vector2, pv: Vector2, pspeed: float, in_car: bool, delta: float) -> Vector2:
	if role == &"intercept" and in_car and pspeed > 4.0:
		_aim_t -= delta
		if _aim_t <= 0.0:
			_aim_t = REPLAN_S
			var ahead: Vector2 = g + pv.normalized().rotated(cut_angle) * clampf(pspeed * 2.6, 18.0, 55.0) * ahead_k
			var e: Dictionary = PoliceNav.nearest_edge(ahead)
			_aim_cache = e["point"] if int(e["a"]) >= 0 else ahead
		return _aim_cache
	if role == &"box" and in_car:
		var f3: Vector3 = goal_car.global_transform.basis.z
		var bf := Vector2(f3.x, f3.z).normalized()
		var bs := Vector2(-bf.y, bf.x)
		var spot_b: Vector2 = g + [bf * 7.0, -bf * 7.0, bs * 5.0, -bs * 5.0][box_slot % 4]
		return spot_b
	if role == &"pit" and in_car and pspeed > 4.0:   # the tail of his car, on the side it is already on
		var dirp: Vector2 = pv.normalized()
		var perpp := Vector2(-dirp.y, dirp.x)
		var relp: float = (xz() - g).dot(perpp)
		if absf(relp) > 1.0:
			_flank_side = signf(relp)
		return g - dirp * 1.6 + perpp * 1.3 * _flank_side
	if role == &"squeeze" and in_car and pspeed > 4.0:   # in front of him; first passes beside him, then cuts in
		var dirs: Vector2 = pv.normalized()
		var perps := Vector2(-dirs.y, dirs.x)
		var along: float = (xz() - g).dot(dirs)
		if along < 3.0:
			if absf((xz() - g).dot(perps)) > 2.0:
				_flank_side = signf((xz() - g).dot(perps))
			return g + dirs * (SQUEEZE_AHEAD + 6.0) + perps * 3.4 * _flank_side
		return g + dirs * SQUEEZE_AHEAD
	if role == &"flank" and in_car and pspeed > 4.0:   # drives ALONGSIDE the player's car (the window gunner shoots across)
		var perp := Vector2(-pv.y, pv.x).normalized()
		var rel: float = (xz() - g).dot(perp)
		if absf(rel) > 2.0:
			_flank_side = signf(rel)
		return g + pv * 0.5 + perp * FLANK_OFFSET * _flank_side
	if in_car:
		return g + pv * 0.45
	if xz().distance_to(g) < 40.0:   # on foot: every car stops on its own side = a ring of cars
		var spot: Vector2 = g + Vector2(cos(side_angle), sin(side_angle)) * 9.0
		if _clear_line(spot):
			return spot
	return g


var _line_t: float = 0.0
var _line_ok: bool = false
var box_slot: int = 0
var cut_angle: float = 0.0
var ahead_k: float = 1.0   # intercept: 1.0 near, ~1.7 farther ahead (a second car blocks later)


func _clear_line(to2: Vector2) -> bool:
	var space := car.get_world_3d().direct_space_state
	var from3: Vector3 = car.global_position + Vector3.UP * 0.8
	var to3 := Vector3(to2.x, from3.y, to2.y)
	var dir: Vector3 = to3 - from3
	dir.y = 0.0
	if dir.length() < 0.5:
		return true
	var side: Vector3 = Vector3.UP.cross(dir.normalized()) * 1.1
	for off in [Vector3.ZERO, side, -side]:
		var q := PoliceGun.ray(from3 + off, to3 + off)
		if not space.intersect_ray(q).is_empty():
			return false
	return true


func _try_ram() -> void:
	if _ram_cd > 0.0 or goal_car == null or not is_instance_valid(goal_car) or goal_car.freeze or car.speed < 4.0:
		return
	var d3: Vector3 = goal_car.global_position - car.pos
	d3.y = 0.0
	if d3.length() > RAM_REACH or d3.length() < 0.1:
		return
	var n: Vector3 = d3.normalized()
	var rel_speed: float = maxf(car.speed - goal_vel.dot(n), 0.0)
	if rel_speed < 3.0:
		return
	goal_car.apply_central_impulse(n * clampf(rel_speed * RAM_IMPULSE_PER_MS, 0.0, RAM_IMPULSE_MAX))
	car.speed *= 0.45
	car.crash_sound(clampf(rel_speed / 12.0, 0.3, 1.0))
	_ram_cd = RAM_COOLDOWN


## PIT manoeuvre: when this car is at the rear quarter of the player's car and both are moving, a sideways kick on his TAIL spins him (a rear-end ram
## would only push him forward). Needs his speed (>= 6 m/s); a cooldown keeps it from repeating at once.
func _try_pit() -> void:
	if _ram_cd > 0.0 or goal_car == null or not is_instance_valid(goal_car) or goal_car.freeze or car.speed < 6.0:
		return
	var v := Vector3(goal_vel.x, 0.0, goal_vel.z)
	if v.length() < 6.0:
		return
	var dir: Vector3 = v.normalized()
	var perp := Vector3(-dir.z, 0.0, dir.x)
	var rel: Vector3 = car.pos - goal_car.global_position
	rel.y = 0.0
	var along: float = rel.dot(dir)
	var lat: float = rel.dot(perp)
	if along > 0.5 or along < -3.8 or absf(lat) < 0.8 or absf(lat) > 3.0:
		return   # not at his rear quarter
	var away: Vector3 = perp * -signf(lat)   # the tail is pushed away from us
	var kick: float = clampf(PIT_IMPULSE_BASE + v.length() * PIT_IMPULSE_PER_MS, 0.0, PIT_IMPULSE_MAX)
	goal_car.apply_impulse(away * kick, -dir * 2.0)
	car.speed *= 0.6
	car.crash_sound(clampf(v.length() / 14.0, 0.4, 1.0))
	_ram_cd = RAM_COOLDOWN * 2.2


## Blocker: turns (slowly) until it stands across the street it is on, so it closes both lanes.
func _turn_across(delta: float) -> void:
	var e: Dictionary = PoliceNav.nearest_edge(xz())
	if int(e["a"]) < 0 or xz().distance_to(e["point"]) > 7.0:
		return
	var dir: Vector2 = (PoliceNav.node_w(int(e["b"])) - PoliceNav.node_w(int(e["a"]))).normalized()
	var w1: float = atan2(-dir.x, -dir.y) + PI * 0.5
	var w2: float = w1 - PI
	var cur: float = car.heading
	var best: float = w1 if absf(wrapf(w1 - cur, -PI, PI)) < absf(wrapf(w2 - cur, -PI, PI)) else w2
	car.heading = wrapf(lerp_angle(cur, best, 1.0 - exp(-1.6 * delta)), -PI, PI)


func _on_screen(p: Vector3) -> bool:
	var cam: Camera3D = get_viewport().get_camera_3d()
	return cam != null and cam.is_position_in_frustum(p)


## Stuck for a long time: back onto the nearest street point, facing along the street towards the player.
func _unstick(me: Vector2, g: Vector2) -> void:
	var e: Dictionary = PoliceNav.nearest_edge(me)
	if int(e["a"]) < 0:
		return
	var pa: Vector2 = PoliceNav.node_w(int(e["a"]))
	var pb: Vector2 = PoliceNav.node_w(int(e["b"]))
	var dir: Vector2 = (pb - pa).normalized()
	var p: Vector2 = e["point"]
	if dir.dot(g - p) < 0.0:
		dir = -dir
	car.place(Vector3(p.x, car.pos.y, p.y), atan2(-dir.x, -dir.y), 3.0)
	_stuck_t = 0.0
	_replan_t = 0.0
	_route.resize(0)


## One cop per call gets out of the car with the real exit-car animation (PoliceCop.exit_car), 0.9 s apart.
func _release_cops() -> void:
	if _releasing:
		return
	_releasing = true
	dismount_gunner()   # the passenger gets out first: the squad closes in on foot together
	while _cops_left > 0:
		await get_tree().create_timer(0.7).timeout
		if car == null or not is_instance_valid(car) or _state == &"leave":
			break
		var cop: PoliceCop = null
		if cop_factory.is_valid():
			cop = cop_factory.call(car.global_position, car.heading, swat_cops)
		if cop == null:
			continue   # the spawn gate said "not now": try again
		_cops_left -= 1
		if cop != null:
			push_warning("BREADCRUMB police: exit car start")
			cop.exit_car(car)
			push_warning("BREADCRUMB police: exit car started")
			cop_out.emit(cop)
	_releasing = false
