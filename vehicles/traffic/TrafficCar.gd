class_name TrafficCar
extends RigidBody3D
## NPC traffic car (task 2): cheap "arcade-physical" driving, NOT a RigidBody/VehicleBody (those are far too slow for many cars).
##  - Longitudinal: speed follows `target_speed` with limited acceleration / braking / jerk (+ light drag).
##  - Lateral: kinematic bicycle model. Steering is rate-limited and capped by a lateral-g limit, so it can't turn on the spot or
##    flip at speed. Turn radius = wheelbase / tan(steer angle), measured from the catalog, so every car type turns differently.
##  - Visual suspension: pitch (squat/dive) and roll in corners from a damped spring on the BODY only; wheels spin by the distance
##    travelled and the front wheels steer.
##  - SMART PHYSICS (3 modes): KIN = frozen kinematic (far, as cheap as AnimatableBody3D) | LIVE = real dynamic body driven by the AI
##    (near a player) | FREE = crashed: full rigid body physics (any hit: player car, traffic, police, wall, blast).
##  - Collision: RigidBody3D with 3 tight boxes (hood/cabin/rear), layer 1 (same world layer as the BMW: the player and bullets hit it, it pushes the player).
## The AI (task 4) only writes `target_speed` and `steer_input`. A manager can call step(dt) itself (auto_step = false) to batch/rate-limit.
## Axes: front = -Z. steer_input: -1 right .. +1 left.

const SurfaceLookup = preload("res://world/SurfaceLookup.gd")
const MAX_STEER := 0.6              # rad (~34 deg) at standstill
const STEER_RATE := 2.4             # rad/s
const WaterFx = preload("res://world/WaterEffects.gd")   # section 4: slowdown in the water
const LAT_ACC_MAX := 7.0            # m/s^2 the steering may demand at speed (about 0.7 g)
const JERK := 14.0                  # m/s^3 limit on acceleration changes (smooth throttle/brake)
const DRAG := 0.03                  # 1/s, rolling/air drag
const PITCH_PER_ACC := 0.0045       # rad per m/s^2 of longitudinal acceleration
const ROLL_PER_ACC := 0.0045        # rad per m/s^2 of lateral acceleration
const TILT_MAX := 0.06              # rad
const TILT_FREQ := 9.0              # rad/s spring frequency
const TILT_DAMP := 0.45             # damping ratio (under 1 = a little bounce, like a real suspension)

## id -> [max_speed m/s, max_accel m/s^2, max_brake m/s^2]
const TUNING := {
	"compact": [20.0, 2.6, 7.5], "hatchback": [22.0, 3.0, 8.0], "sedan": [24.0, 3.2, 8.0], "wagon": [23.0, 2.9, 7.8],
	"suv": [23.0, 2.8, 7.8], "offroad": [22.0, 2.7, 7.5], "minivan": [21.0, 2.4, 7.2], "pickup": [22.0, 2.6, 7.5],
	"coupe": [28.0, 4.2, 9.0], "sport": [32.0, 5.0, 10.0],
}

enum { KIN, LIVE, FREE }
const LIVE_DIST := 20.0             # m: closer than this (plus 0.8 s of the closing speed) the car gets real physics
const LIVE_EXIT := 8.0              # m: hysteresis
const HIT_DV := 0.6                 # m/s: a LIVE car whose velocity was changed by this much was hit
var mode: int = KIN
var _drive_v := Vector3.ZERO
var _drive_w: float = 0.0
var _set_v := Vector3.ZERO
var _set_valid: bool = false
var _synced := Vector3.ZERO         # pos as last read from the body (a script correction = the difference)
var _free_t: float = 0.0
var _calm_t: float = 0.0
var _mode_t: float = 0.0
var _floor: CollisionShape3D        # wheel-level box, only while FREE (the car rests on it, not on its belly)
static var _threats: Array = []     # [[pos, velocity], ...] of player cars / players, rebuilt once per physics frame
static var _threat_frame: int = -1

var car_id: String = ""
var model: TrafficCarModel
var ground_y: float = 0.0
var auto_step: bool = true          # false = a manager calls step(dt) itself

# --- inputs (written by the AI)
var target_speed: float = 0.0       # m/s, >= 0 (no reverse for traffic)
var steer_input: float = 0.0        # -1 right .. +1 left
var turn_signal: int = 0            # -1 right .. +1 left: the driver's indicator (flashes the lamps on that side; TrafficCarLights)
var lights: TrafficCarLights = null
var panic_t: float = 0.0            # > 0: scared (shot at / a car blew up next to it): the driver floors it and honks (TrafficDriver)

# --- state (read-only for others)
var speed: float = 0.0
var steer_angle: float = 0.0
var yaw_rate: float = 0.0
var long_accel: float = 0.0
var lat_accel: float = 0.0
var heading: float = 0.0            # rad about +Y (0 = facing -Z, + = turning left)
var pos: Vector3 = Vector3.ZERO     # authoritative position (the node transform is only written, never read back: with
									# sync_to_physics the transform getter can lag one physics tick)

var max_speed: float = 22.0
var max_accel: float = 2.8
var max_brake: float = 7.5
var wheelbase: float = 2.6
# ---- section 4: a car that stands in the way can be shoved by the player's car, and a hard side hit can roll it over
const PUSH_MIN := 0.0               # m/s: 0 = any contact movement of the player's car shoves it (no minimum speed)
const PUSH_EPS := 0.005             # m/s: only to ignore numeric noise of a car that is really standing still
const SPARK_MIN_SPEED := 6.0        # m/s (~22 km/h): sparks only for a strong hit
const CRASH_SND_MIN := 1.5          # m/s: a soft nudge makes no crash sound
var _hit_world: bool = false        # set by _limit_motion: it stopped at a building / barrier
var _hit_n := Vector3.ZERO
var _hit_p := Vector3.ZERO
var _wall_t: float = 0.0            # > 0: the car just hit a wall and stands still for a moment
const PUSH_FRICTION := 6.0          # m/s^2 a shoved car slows down by (its driver brakes)
const RESTITUTION := 0.2            # a hit by the player's car: 0 = both cars stick together, 1 = perfect bounce
## kg of every traffic car type (the momentum exchange with the player's car uses the real mass of the player's car)
const CAR_MASS := {"compact": 1100.0, "hatchback": 1200.0, "sedan": 1450.0, "wagon": 1500.0, "suv": 1900.0, "offroad": 2000.0,
	"minivan": 1900.0, "pickup": 2100.0, "coupe": 1450.0, "sport": 1500.0}
const WRECK_FRICTION := 2.5
const FLIP_SCORE := 8.0             # lateral speed + 0.35 * longitudinal speed (m/s) from which a hit may tip the car over
var pushed_t: float = 0.0           # > 0 while something pushes it / it is still sliding from a push (the driver waits)
var wrecked: bool = false           # rolled over: it stays where it lies (the traffic manager removes it later)
const BLAST_RADIUS := 7.5           # RPG: a car whose body centre is closer than this is thrown / flipped, its driver dies
const BLAST_FRICTION := 4.5         # m/s^2 a car thrown by a blast slides back to rest with (a short slide: ~7 m)
var driver_dead: bool = false       # the NPC driver was killed (by a blast); paid once
const CAR_HP := 400.0               # health of a traffic car: bullets 5 HP, crashes 2.5 HP per m/s, a close RPG kills it; at 0 it explodes and stays as a burnt wreck
const WreckFx = preload("res://world/police/PoliceWreckFx.gd")
const ExplosionFx = preload("res://weapons/ExplosionFx.gd")
var hp: float = CAR_HP
var max_hp: float = CAR_HP
var dead: bool = false              # exploded: a burnt wreck (place() makes it a new car again)
var seat_driver: SeatedDriver = null   # the NPC sitting in the car (static meshes, only his head moves; vehicles/SeatedDriver.gd)
var driver_killed: bool = false     # a bullet hit him: the car stops for good, his head lies on the wheel
var horn_stuck: bool = false        # 30 % of the killed drivers: the head presses the horn and it stays on
var _blasted: bool = false
var _flip_pitch: float = 0.0        # end-over-end tumble (hit from the front / back); + = nose up
var _flip_pitch_goal: float = 0.0
var _flip_pitch_v: float = 0.0
var _nflip_pitch: float = 0.0
var _hop_y: float = 0.0             # visual lift while thrown by a blast
var _hop_v: float = 0.0
const NpcReward = preload("res://world/NpcReward.gd")
var _pv := Vector3.ZERO
var _yaw_v: float = 0.0
var _bump: Area3D
var _bump_shapes: Array[CollisionShape3D] = []
var _contact_prev: bool = false
var _box_defs: Array = []           # [[local centre Vector3, size Vector3], ...]: the 3 collision boxes (CrashPhysics footprint)
var _touch_prev: Dictionary = {}    # instance id -> true: who touched this car in the last physics frame (a hit is "fresh" the first frame)
const MAX_YAW_V := 4.5              # rad/s: the fastest a hit may spin the car
const WALL_HOLD := 0.5              # s: after a wall hit the driver brakes
var _flip_roll: float = 0.0
var _flip_goal: float = 0.0
var _flip_v: float = 0.0
var _model_xf0: Transform3D = Transform3D.IDENTITY
var reversing: bool = false         # section 3: driving backwards (speed stays the positive magnitude; only a driver at a standstill switches it)
var _horn: AudioStreamPlayer3D
var _honk_left: float = 0.0
const HONK_TOTAL := 0.75
static var _horn_stream: AudioStreamWAV = null
const _NC = preload("res://world/city2/NewCity.gd")
var _slope: float = 0.0              # road pitch under the car on the new city hills (radians, + = nose up)
var _lift: float = 0.0               # road surface lift under the car (TrafficLanes.road_lift), eased so the car does not jump
var lod: int = 0                    # 0 full | 1 no wheel/tilt animation | 2 hidden + collision off (still simulated)

var _pitch: float = 0.0
var _pitch_v: float = 0.0
var _roll: float = 0.0
var _roll_v: float = 0.0

# ---- RivalStreet S6: shared world. The host simulates every traffic car; on the other games it is a puppet that follows the host's snapshots.
var net_id: int = 0
var puppet: bool = false
var _ni := NetInterp.new()           # timestamped host snapshots (drawn ~0.12 s in the past)
var _nspd: float = 0.0
var _snap_pos := Vector3.ZERO
var _snap_ts: float = -1.0
var _net_has: bool = false
var _nflip: float = 0.0
var _shapes: Array[CollisionShape3D] = []
var _glass: CarGlass                 # windows: only the pane that is hit cracks / shatters (vehicles/CarGlass.gd; the cut is made at the first hit)
var _deform: CarDeform = null           # real body dents (vehicles/CarDeform.gd)
var _brk: TrafficCarBreak            # section 4: bumpers / hood / doors break off (bullets, crashes, blasts; vehicles/traffic/TrafficCarBreak.gd)
const BREAK_MIN_SPEED := 2.5         # m/s: a push slower than this never breaks a part


# Seated driver fit (measured on the baked citizen pose, SeatedDriver._pose_seated): sole-to-head 1.27 m, hip 0.54 m above the sole, hands 0.43 m ahead of the hips.
const DRIVER_H := 1.27
const DRIVER_SOLE := 0.54
const SEAT_LIFT_Y := 0.12      # = SeatedDriver.SEAT_LIFT (the baked body sits this far above the seat point)
const DRIVER_REACH := 0.43
# z of the windshield base per car (glb units, front = -Z), measured from each model's glass mesh.
const DASH_Z: Dictionary = {"compact": -1.075, "coupe": -0.763, "hatchback": -1.080, "minivan": -1.293, "offroad": -0.428,
	"pickup": -1.242, "sedan": -0.993, "sport": -1.155, "suv": -1.010, "wagon": -0.994}


static func create(id: String, ground: float = 0.0) -> TrafficCar:
	var m := TrafficCarModel.create(id)
	if m == null:
		return null
	var c := TrafficCar.new()
	c.name = "Traffic_" + id
	c.car_id = id
	c.model = m
	var seat_sz: Vector3 = m.info["size"]
	var seat_ctr: Vector3 = m.box_center()
	if seat_sz.x > 1.2 and seat_sz.x < 2.6:   # normal cars only (not a bus / truck): a driver on the left seat
		var kk: float = TrafficCarModel.scale_of(id)   # the model node is scaled by kk, so the driver (its child) is placed in /kk units and scaled by s/kk
		var floor_w: float = seat_ctr.y - seat_sz.y * 0.5 + 0.12                       # cabin floor (world units)
		var roof_w: float = seat_ctr.y + seat_sz.y * 0.5 - 0.09 - 0.04                  # inner roof minus head clearance
		var s: float = clampf((roof_w - floor_w) / DRIVER_H, 0.74, 1.0)                 # person scale: low cars get a smaller driver so the head stays inside
		var hand_z: float = float(DASH_Z.get(id, -1.0)) * kk + 0.30                     # the wheel: 0.30 m behind the windshield base
		var hip := Vector3(seat_ctr.x - seat_sz.x * 0.22, floor_w + (DRIVER_SOLE - SEAT_LIFT_Y) * s, hand_z + DRIVER_REACH * s)
		c.seat_driver = SeatedDriver.attach(m, hip / kk)
		c.seat_driver.scale = Vector3.ONE * (s / kk)
	c.ground_y = ground
	c.wheelbase = float(m.info["wheelbase"])
	var t: Array = TUNING.get(id, [22.0, 2.8, 7.5])
	c.max_speed = t[0]
	c.max_accel = t[1]
	c.max_brake = t[2]
	c.collision_layer = 1
	c.collision_mask = 1   # lets body_test_motion see the world (buildings, barriers); no effect on kinematic-vs-static
	c.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	c.freeze = true
	c.mass = float(CAR_MASS.get(id, 1500.0))
	c.continuous_cd = true
	c.contact_monitor = false
	var pm := PhysicsMaterial.new()
	pm.friction = 0.6
	pm.bounce = 0.05
	c.physics_material_override = pm
	c.add_child(m)
	c.lights = TrafficCarLights.attach(m, id)   # lamps from the model's own optics mesh (baked emission, flashers, brake lights)
	for e in m.make_collision_boxes():   # 3 tight boxes per car instead of one big AABB
		var cs := CollisionShape3D.new()
		cs.shape = e["shape"]
		cs.position = e["pos"]
		c.add_child(cs)
		c._shapes.append(cs)
		c._box_defs.append([e["pos"], (e["shape"] as BoxShape3D).size])
	c._model_xf0 = m.transform
	var bc: Vector3 = m.box_center()
	var sz: Vector3 = m.info["size"]
	var low: float = INF
	for d in c._box_defs:
		low = minf(low, (d[0] as Vector3).y - (d[1] as Vector3).y * 0.5)
	if low > 0.08 and low < 1.0:
		var fs := BoxShape3D.new()
		fs.size = Vector3(sz.x * 0.9, low, sz.z * 0.7)
		c._floor = CollisionShape3D.new()
		c._floor.shape = fs
		c._floor.position = Vector3(bc.x, low * 0.5 + 0.01, bc.z)
		c._floor.disabled = true
		c.add_child(c._floor)
	c.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	c.center_of_mass = Vector3(bc.x, sz.y * 0.34, bc.z)
	c._bump = Area3D.new()
	c._bump.collision_layer = 0
	c._bump.collision_mask = 1
	c._bump.monitorable = false
	for e in m.make_collision_boxes():   # push sensor = the same 3 boxes, only 12 cm bigger in total (it used to be +50 cm on a single big box)
		var bs: BoxShape3D = e["shape"].duplicate()
		bs.size += Vector3(0.12, 0.0, 0.12)
		var bsh := CollisionShape3D.new()
		bsh.shape = bs
		bsh.position = e["pos"]
		c._bump.add_child(bsh)
		c._bump_shapes.append(bsh)
	c.add_child(c._bump)
	c.add_to_group("traffic_cars")
	c._glass = CarGlass.attach(c, m, c)   # sets the "car_glass" meta on the car: WeaponController / Bullet find it there
	c._brk = TrafficCarBreak.attach(c)    # section 4: sets the "car_damage" meta once its parts exist (setup() in _ready)
	VehicleImpact.attach(c)   # section 2: the host's traffic cars hit citizens
	return c


## The loose body parts (bumpers, hood, doors) are cut out of the body mesh once the car is in the scene (the cut needs global transforms).
## The first car of a type does the cut, the others reuse its meshes (TrafficCarParts keeps a cache).
func _ready() -> void:
	if model != null and model.body_node != null:
		TrafficCarParts.prepare(model.body_node, car_id)
		if _brk != null:
			_brk.setup(model.body_node)


## Puts the car on the road: position in world metres, heading in radians (0 = facing -Z), all motion state zeroed.
func place(at: Vector3, new_heading: float, start_speed: float = 0.0) -> void:
	_set_mode(KIN)
	if _glass != null:
		_glass.repair()   # a recycled car gets new windows
	if _brk != null:
		_brk.reset()      # ... and all its bumpers / hood / doors back
	reversing = false
	if _deform != null:
		_deform.reset()   # a recycled car gets a smooth body again
	_honk_left = 0.0
	_wall_t = 0.0
	pushed_t = 0.0
	wrecked = false
	_pv = Vector3.ZERO
	_yaw_v = 0.0
	_contact_prev = false
	_touch_prev.clear()
	_flip_roll = 0.0
	_flip_goal = 0.0
	_flip_v = 0.0
	_flip_pitch = 0.0
	_flip_pitch_goal = 0.0
	_flip_pitch_v = 0.0
	_nflip_pitch = 0.0
	_hop_y = 0.0
	_hop_v = 0.0
	_blasted = false
	driver_dead = false
	driver_killed = false
	horn_stuck = false
	if seat_driver != null:
		seat_driver.revive()
	_renew_after_wreck()
	if model != null:
		model.transform = _model_xf0
	heading = new_heading
	speed = start_speed
	target_speed = start_speed
	steer_angle = 0.0
	steer_input = 0.0
	yaw_rate = 0.0
	long_accel = 0.0
	lat_accel = 0.0
	_pitch = 0.0
	_pitch_v = 0.0
	_roll = 0.0
	_roll_v = 0.0
	_lift = _surface_lift(Vector2(at.x, at.z))
	pos = Vector3(at.x, ground_y + _lift, at.z)
	global_transform = Transform3D(Basis(Vector3.UP, heading), pos)
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_ON   # smooth on 90/120 Hz screens and when fps drops
	reset_physics_interpolation()   # teleport: no streak from the old position
	model.set_steer(0.0)
	model.set_body_tilt(0.0, 0.0)


func _update_lift(dt: float) -> void:
	if _NC.active:   # new city: the street follows the terrain / bridge deck, so the car follows it directly (hills are steep)
		var p2 := Vector2(pos.x, pos.z)
		_lift = _surface_lift(p2)
		var f2 := Vector2(-sin(heading), -cos(heading)) * 2.0
		_slope = lerpf(_slope, clampf(atan((_surface_lift(p2 + f2) - _surface_lift(p2 - f2)) / 4.0), -0.3, 0.3), minf(dt * 8.0, 1.0))
		return
	_lift = move_toward(_lift, _surface_lift(Vector2(pos.x, pos.z)), 1.6 * dt)


## Height of what is under the car above the glb street: the east streets, or the kerb when any corner is on the sidewalk.
func _surface_lift(p: Vector2) -> float:
	if _NC.active:
		var l0: Vector2 = p - NpcPathData.world_offset
		return _NC.road_y(l0.x, l0.y)
	var east: float = TrafficLanes.road_lift(p)
	if east > 0.0:
		return east
	# الفرع القديم (شبكة SurfaceLookup._grid / Data) انحذف مع SurfaceMapData؛ المدينة الجديدة تُعالَج أعلاه عبر _NC.road_y
	return 0.0


func set_lod(level: int) -> void:
	if level == lod:
		return
	lod = level
	if level >= 2 and mode != KIN:
		_set_mode(KIN)
		if not wrecked:
			pushed_t = 0.0
			_pv = Vector3.ZERO
			global_transform = Transform3D(Basis(Vector3.UP, heading), pos)
	visible = level < 2
	for s in _shapes:
		s.set_deferred("disabled", level >= 2)
	for s in _bump_shapes:
		s.set_deferred("disabled", level >= 2)
	if level >= 1:
		model.set_body_tilt(0.0, 0.0)
		_pitch = 0.0
		_pitch_v = 0.0
		_roll = 0.0
		_roll_v = 0.0


## Two short beeps (a blocked driver). Only audible work is done while the car is visible.
func honk() -> void:
	if lod >= 2 or _honk_left > 0.0:
		return
	if _horn == null:
		if _horn_stream == null:
			var hs := ResourceTrace.load_res("res://audio/car/horn.wav") as AudioStreamWAV
			if hs == null:
				return
			hs = hs.duplicate() as AudioStreamWAV
			hs.loop_mode = AudioStreamWAV.LOOP_FORWARD
			hs.loop_begin = 0
			hs.loop_end = int(hs.get_length() * float(hs.mix_rate))
			_horn_stream = hs
		_horn = AudioStreamPlayer3D.new()
		_horn.stream = _horn_stream
		_horn.volume_db = 3.0
		_horn.unit_size = 14.0
		_horn.max_distance = 140.0
		add_child(_horn)
	_honk_left = HONK_TOTAL


func _update_honk(dt: float) -> void:
	if horn_stuck and not dead:   # the dead driver's head lies on the horn: it never stops
		if lod >= 2:
			if _horn != null and _horn.playing:
				_horn.stop()
			return
		if _horn == null:
			honk()
			_honk_left = 0.0
		if _horn != null and not _horn.playing:
			_horn.play()
		return
	if _horn == null:
		return
	if _honk_left <= 0.0:
		if _horn.playing:
			_horn.stop()
		return
	_honk_left -= dt
	var el: float = HONK_TOTAL - _honk_left
	var on: bool = el < 0.3 or (el >= 0.45 and el < 0.75)
	if on and not _horn.playing:
		_horn.play()
	elif not on and _horn.playing:
		_horn.stop()


func forward() -> Vector3:
	return Vector3(-sin(heading), 0.0, -cos(heading))


## Hard stop request for the AI (obstacle very close): brakes at full strength.
func emergency_stop() -> void:
	target_speed = 0.0
	steer_input = 0.0


var _gate: AiRate.Gate = AiRate.Gate.new()   # AI rate (see AiRate)


func _physics_process(delta: float) -> void:
	delta = _gate.step(delta)
	if delta <= 0.0:
		return
	var _tm: int = GameMonitor.t0()
	_physics_process_timed(delta)
	GameMonitor.t1("TrafficCar._physics_process (كل سيارة مرور)", _tm)


func _physics_process_timed(delta: float) -> void:
	if auto_step:
		step(delta)


func push_active() -> bool:
	return mode == FREE and not freeze or pushed_t > 0.0 or _pv.length_squared() > 0.04 or absf(_yaw_v) > 0.05


func _play_crash(strength: float) -> void:
	var st := ResourceTrace.load_res("res://audio/car/" + ("crash_h" if strength > 0.6 else "crash_m") + ".wav") as AudioStream
	if st == null or lod >= 2:
		return
	var pl := AudioStreamPlayer3D.new()
	pl.stream = st
	pl.volume_db = lerpf(-4.0, 5.0, strength)
	pl.unit_size = 14.0
	pl.max_distance = 150.0
	add_child(pl)
	pl.finished.connect(pl.queue_free)
	pl.play()


## Real crash physics (CrashPhysics). Everything that touches this car's push sensor is resolved here, once per physics frame:
##  - a player car (RigidBody3D, local or a remote one's frozen body): contact point + normal from the two footprints, impulse exchange with
##    both masses / yaw inertias (an off-centre hit spins both cars, a high side hit can roll the player's car), restitution + friction;
##  - another kinematic car (traffic / police) when one of the two is already being shoved: a shoved car now hits the cars around it.
## The rollover is decided by physics (_tip), never by a dice roll.
var _push_t: float = 0.0


func _check_push(dt: float) -> void:
	var now: Dictionary = {}
	for b in _bump.get_overlapping_bodies():
		var id: int = b.get_instance_id()
		var fresh: bool = not _touch_prev.has(id)
		var hit: Dictionary = {}
		var other: Node3D = null
		if b is RigidBody3D and not (b is TrafficCar):
			hit = CrashPhysics.rb_vs_body(b as RigidBody3D, self, fresh)
		elif b is TrafficCar or b is PoliceVehicle:
			other = b as Node3D
			if other == self or (other is TrafficCar and (other as TrafficCar).puppet):
				continue
			if other is TrafficCar and mode != KIN and (other as TrafficCar).mode != KIN:   # two real bodies: the engine solves them
				continue
			var other_active: bool = other.call("push_active") if other.has_method("push_active") else false
			if not (push_active() or other_active):
				continue   # two cars that just drive: the traffic AI keeps them apart, nothing to resolve
			if id < get_instance_id():
				now[id] = true   # the other car (lower id) resolves this pair
				continue
			hit = CrashPhysics.body_vs_body(self, other, fresh)
		if hit.is_empty():
			if b is RigidBody3D or other != null:
				if _touch_prev.has(id):
					now[id] = true   # still touching, only separating
			continue
		now[id] = true
		pushed_t = 0.6
		if other != null and other is TrafficCar:
			(other as TrafficCar).pushed_t = 0.6
		if fresh:
			_hit_fx(hit["p"], hit["n"], float(hit["closing"]))
			if other != null and other.has_method("crash_react"):
				other.call("crash_react", hit["p"], -(hit["n"] as Vector3), float(hit["closing"]))
	_touch_prev = now
	_contact_prev = not now.is_empty()


## Sound, sparks and broken parts of a fresh hit (closing = speed of approach at the contact point, n = from the other car to this one).
func _hit_fx(p: Vector3, n: Vector3, closing: float) -> void:
	if wrecked or lod >= 2:
		return
	if closing >= CRASH_SND_MIN:
		_play_crash(clampf(closing / 18.0, 0.2, 1.0))
	if closing >= SPARK_MIN_SPEED:
		CollisionSparks.burst(get_tree().current_scene, Vector3(p.x, ground_y + _lift + 0.5, p.z), n, clampf(closing / 18.0, 0.3, 1.0))
	if _brk != null and closing >= BREAK_MIN_SPEED:
		_brk.crash(Vector3(p.x, ground_y + _lift + 0.5, p.z), n, closing)
	CrashDebris.burst(get_tree().current_scene as Node3D, Vector3(p.x, ground_y + _lift + 0.6, p.z), n, closing)
	if closing >= 2.5 and model != null and model.body_node != null:
		if _deform == null:
			_deform = CarDeform.new()
			add_child(_deform)
			_deform.setup(model.body_node)
			_deform.mass_kg = crash_mass()
		var v_car: float = 0.55 * closing   # the speed this car loses (the other car takes the rest)
		_deform.crush(Vector3(p.x, ground_y + _lift + 0.55, p.z), n, 0.4 * _deform.mass_kg * v_car * v_car, 0.0)   # real crush of the body mesh (energy based)


## For the other car of a car-to-car hit (it gets the same effects; the normal points from this car to the other one).
func crash_react(p: Vector3, n: Vector3, closing: float) -> void:
	_hit_fx(p, n, closing)


# ───────────── CrashPhysics interface (planar world space) ─────────────

func crash_mass() -> float:
	return float(CAR_MASS.get(car_id, 1500.0))


func crash_boxes() -> Array:
	var bs := Basis(Vector3.UP, heading)
	var u := Vector2(bs.x.x, bs.x.z)
	var v := Vector2(bs.z.x, bs.z.z)
	var out: Array = []
	for d in _box_defs:
		var lp: Vector3 = bs * (d[0] as Vector3)
		var sz: Vector3 = d[1]
		out.append(CrashPhysics.make_box(Vector2(pos.x + lp.x, pos.z + lp.z), u, v, sz.x * 0.5, sz.z * 0.5))
	return out


func crash_state() -> Dictionary:
	var sz: Vector3 = model.info["size"] if model != null else Vector3(1.9, 1.5, 4.6)
	var bc: Vector3 = model.box_center() if model != null else Vector3.ZERO
	var c3: Vector3 = Basis(Vector3.UP, heading) * bc
	var mv: Vector3 = motion_velocity()
	var m: float = crash_mass()
	return CrashPhysics.make_state(Vector2(pos.x + c3.x, pos.z + c3.z), m, CrashPhysics.inertia(m, sz.z, sz.x), Vector2(mv.x, mv.z), angular_velocity.y if mode == FREE and not freeze else _yaw_v)


## Takes the result of a hit: the new planar velocity + yaw rate of the whole car, dv = the velocity change of its centre of mass.
func crash_apply(v_new: Vector2, w_new: float, dv: Vector2, hit_h: float) -> void:
	if puppet or lod >= 2:
		return
	_go_free()
	speed = 0.0
	long_accel = 0.0
	target_speed = 0.0
	steer_input = 0.0
	linear_velocity = Vector3(v_new.x, linear_velocity.y, v_new.y)
	angular_velocity.y = clampf(w_new, -MAX_YAW_V, MAX_YAW_V)
	pushed_t = maxf(pushed_t, 0.6)
	_tip(dv, hit_h)


## Rocking on the suspension + rollover: a hit hard enough gives the REAL body a roll velocity, the engine does the rest.
func _tip(dv: Vector2, hit_h: float) -> void:
	var left3 := Vector3(-cos(heading), 0.0, sin(heading))
	var fwd3 := Vector3(-sin(heading), 0.0, -cos(heading))
	var dvl: float = dv.x * left3.x + dv.y * left3.z
	var dvf: float = dv.x * fwd3.x + dv.y * fwd3.z
	_roll_v += clampf(-dvl * 0.35, -3.0, 3.0)
	_pitch_v += clampf(dvf * 0.30, -2.5, 2.5)
	if mode != FREE or model == null:
		return
	var sz: Vector3 = model.info["size"]
	var rl: float = CrashPhysics.tip_ratio(absf(dvl), hit_h, sz.y * 0.36, sz.x * 0.43, (sz.x * sz.x + sz.y * sz.y) / 12.0)
	if rl < 1.0:
		return
	var axis: Vector3 = Vector3.UP.cross(Vector3(dv.x, 0.0, dv.y)).normalized()
	angular_velocity += axis * clampf(rl * 3.2, 2.5, 6.0)
	linear_velocity.y += clampf(rl * 1.8, 1.5, 4.0)


# ───────────── smart physics modes ─────────────

func _set_mode(m: int) -> void:
	if m == mode and (m == KIN) == freeze:
		return
	mode = m
	_mode_t = 0.0
	_set_valid = false
	_free_t = 0.0
	_calm_t = 0.0
	if _floor != null:
		_floor.set_deferred("disabled", m != FREE)
	if m == KIN:
		freeze = true
		return
	freeze = false
	sleeping = false
	gravity_scale = 0.0 if m == LIVE else 1.0
	_synced = pos
	PhysicsServer3D.body_set_state(get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, global_transform)
	linear_velocity = motion_velocity() if m == LIVE else linear_velocity
	if m == LIVE:
		_drive_v = linear_velocity
		_drive_w = yaw_rate
		angular_velocity = Vector3(0.0, yaw_rate, 0.0)


## Any hit: from here the car is a free rigid body with its current velocity.
func _go_free() -> void:
	if mode == FREE and not freeze:
		_calm_t = 0.0
		return
	var v: Vector3 = motion_velocity()
	_set_mode(FREE)
	linear_velocity = v
	_pv = Vector3.ZERO
	_yaw_v = 0.0
	speed = 0.0
	target_speed = 0.0
	_flip_roll = 0.0
	_flip_pitch = 0.0
	if model != null:
		model.transform = _model_xf0


func _scan_threats() -> void:
	var f: int = Engine.get_physics_frames()
	if f == _threat_frame or not is_inside_tree():
		return
	_threat_frame = f
	_threats.clear()
	for g in ["cars", "player", "remote_player"]:
		for n in get_tree().get_nodes_in_group(g):
			var o: Node3D = n as Node3D
			if o == null:
				continue
			var ch: Variant = o.get("chassis")
			if ch is Node3D:
				o = ch
			var v := Vector3.ZERO
			if o is RigidBody3D:
				v = (o as RigidBody3D).linear_velocity
			elif o is CharacterBody3D:
				v = (o as CharacterBody3D).velocity
			_threats.append([o.global_position, v])


## KIN <-> LIVE by the distance (and closing speed) of the nearest player / player car.
func _update_mode() -> void:
	if mode == FREE:
		return
	if lod != 0 or wrecked:
		_leave_live()
		return
	_scan_threats()
	var near: bool = false
	for t in _threats:
		var rel: Vector3 = pos - (t[0] as Vector3)
		var d: float = Vector2(rel.x, rel.z).length()
		var closing: float = maxf(((t[1] as Vector3) - motion_velocity()).dot(rel / maxf(d, 0.1)), 0.0)
		if d < LIVE_DIST + closing * 0.8 + (LIVE_EXIT if mode == LIVE else 0.0):
			near = true
			break
	if near and mode == KIN:
		_set_mode(LIVE)
	elif not near:
		_leave_live()


func _leave_live() -> void:
	if mode != LIVE:
		return
	_set_mode(KIN)
	global_transform = Transform3D(Basis(Vector3.UP, heading), pos)


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if mode == KIN or puppet:
		return
	var xf: Transform3D = state.transform
	if pos.distance_squared_to(_synced) > 1e-6:   # a script position correction (CrashPhysics push-out)
		xf.origin += pos - _synced
		state.transform = xf
	pos = xf.origin
	_synced = pos
	var e: Vector3 = xf.basis.orthonormalized().get_euler()
	var up: Vector3 = xf.basis.y.normalized()
	if up.y > 0.5:
		heading = atan2(xf.basis.z.x, xf.basis.z.z)
	_mode_t += state.step
	if mode == FREE:
		_flip_pitch = e.x   # for the network snapshot
		_flip_roll = e.z
		return
	var v: Vector3 = state.linear_velocity
	if _set_valid and Vector2(v.x - _set_v.x, v.z - _set_v.z).length() > HIT_DV:
		_hit_free.call_deferred(Vector3(_set_v.x - v.x, 0.0, _set_v.z - v.z))
		mode = FREE   # keep the velocity the solver just produced
		state.linear_velocity = v
		return
	var vy: float = clampf((ground_y + _lift - xf.origin.y) * 10.0, -3.0, 3.0)
	_set_v = Vector3(_drive_v.x, vy, _drive_v.z)
	_set_valid = true
	state.linear_velocity = _set_v
	state.angular_velocity = up.cross(Vector3.UP) * 8.0 + Vector3(0.0, _drive_w, 0.0)


## A LIVE car was hit by something the engine solved (wall, crate, another car).
func _hit_free(lost: Vector3) -> void:
	if lod >= 2:
		return
	_free_t = 0.0
	_calm_t = 0.0
	if _floor != null:
		_floor.disabled = false
	gravity_scale = 1.0
	pushed_t = maxf(pushed_t, 0.8)
	_roll_v += clampf(lost.dot(global_transform.basis.x) * 0.3, -2.5, 2.5)
	var k: float = lost.length()
	if k >= CRASH_SND_MIN:
		var n: Vector3 = -lost / k
		_hit_fx(pos - n * 1.8, n, k)


func _step_free(dt: float) -> void:
	speed = 0.0
	long_accel = 0.0
	target_speed = 0.0
	steer_input = 0.0
	pushed_t = maxf(pushed_t - dt, 0.0)
	_free_t += dt
	_update_lift(dt)
	if lod == 0 and not wrecked:
		_tilt_step(dt, 0.0, 0.0)
	var up: float = global_transform.basis.y.y
	if up < 0.35:
		wrecked = true
	var wb: Rect2 = TrafficLanes.world_bounds(30.0)
	if not wb.has_point(Vector2(pos.x, pos.z)):
		pos.x = clampf(pos.x, wb.position.x, wb.end.x)
		pos.z = clampf(pos.z, wb.position.y, wb.end.y)
		linear_velocity = Vector3.ZERO
	_calm_t = _calm_t + dt if linear_velocity.length() < 0.35 and angular_velocity.length() < 0.4 else 0.0
	if wrecked:
		if _calm_t > 2.0 or _free_t > 12.0:
			freeze = true   # the wreck lies still: no more cost (a new hit frees it again)
	elif (_calm_t > 0.6 and up > 0.85) or _free_t > 8.0:
		_set_mode(KIN)    # back on its wheels: the driver carries on
		pushed_t = 0.0
		global_transform = Transform3D(Basis(Vector3.UP, heading), Vector3(pos.x, ground_y + _lift, pos.z))
		pos.y = ground_y + _lift


## Body pitch / roll spring (visual suspension). pt / rt = the target the accelerations ask for; shoved cars rock around 0.
func _tilt_step(dt: float, pt: float, rt: float) -> void:
	var w2 := TILT_FREQ * TILT_FREQ
	var c2 := 2.0 * TILT_DAMP * TILT_FREQ
	_pitch_v += (w2 * (pt - _pitch) - c2 * _pitch_v) * dt
	_pitch += _pitch_v * dt
	_roll_v += (w2 * (rt - _roll) - c2 * _roll_v) * dt
	_roll += _roll_v * dt
	model.set_body_tilt(_pitch + _slope, _roll)


## Sweeps the 3 collision boxes along the move and stops at the first solid world obstacle (building, barrier, wall, pole).
## Bodies of the player, other players and other cars are ignored (the push logic handles them); the road itself is ignored too
## (contacts that face up). Sets _hit_world / _hit_n / _hit_p when it stopped at a wall. Returns the allowed move.
static var _TM_PRM: PhysicsTestMotionParameters3D = PhysicsTestMotionParameters3D.new()   # shared: filled again on every call
static var _TM_RES: PhysicsTestMotionResult3D = PhysicsTestMotionResult3D.new()
var _tm_t: float = 0.0   # countdown to the next wall test
var _tm_v: Vector2 = Vector2.ZERO


func _limit_motion(m: Vector3) -> Vector3:
	_hit_world = false
	m.y = 0.0
	if m.length_squared() < 1e-9 or not is_inside_tree():
		return m
	var prm: PhysicsTestMotionParameters3D = _TM_PRM
	prm.from = Transform3D(Basis(Vector3.UP, heading), Vector3(pos.x, ground_y + _lift + 0.3, pos.z))   # lifted so the road / flat kerbs are not "walls"
	prm.motion = m
	prm.margin = 0.04
	prm.max_collisions = 4
	var excl: Array[RID] = []
	var res: PhysicsTestMotionResult3D = _TM_RES
	for i in 3:
		prm.exclude_bodies = excl
		if not PhysicsServer3D.body_test_motion(get_rid(), prm, res):
			return m
		var wall: int = -1
		var added: bool = false
		for k in res.get_collision_count():
			var col: Object = res.get_collider(k)
			if col == null or col is RigidBody3D or col is CharacterBody3D or col is AnimatableBody3D:
				excl.append(res.get_collider_rid(k))
				added = true
				continue
			var cn: Vector3 = res.get_collision_normal(k)
			if absf(cn.y) < 0.6 and wall < 0:
				wall = k
		if added:
			continue   # test again without the dynamic bodies
		if wall < 0:
			return m   # only the ground
		var n: Vector3 = res.get_collision_normal(wall)
		n.y = 0.0
		n = n.normalized() if n.length_squared() > 0.0001 else -m.normalized()
		if m.dot(n) >= 0.0:
			return m   # moving away from / along the obstacle: never trap the car inside it
		_hit_world = true
		_hit_n = n
		_hit_p = res.get_collision_point(wall)
		return m * res.get_collision_safe_fraction()
	return m


## The car (moving with planar velocity v) hit a wall at _hit_p / _hit_n: impulse against the wall (CrashPhysics.wall_hit). A head-on hit
## kills the normal speed, a glancing one keeps the speed along the wall and turns the car along it. Becomes a slide (_pv / _yaw_v).
func _wall_response(v: Vector2) -> void:
	var st: Dictionary = crash_state()
	st["v"] = v
	st["w"] = _yaw_v
	var closing: float = CrashPhysics.wall_hit(st, Vector2(_hit_p.x, _hit_p.z), Vector2(_hit_n.x, _hit_n.z))
	if closing <= 0.0:
		return
	var vn: Vector2 = st["v"]
	_wall_crash(closing)
	_pv = Vector3(vn.x, 0.0, vn.y)
	_yaw_v = clampf(float(st["w"]), -MAX_YAW_V, MAX_YAW_V)
	_tip(vn - v, CrashPhysics.HIT_HEIGHT)
	pushed_t = maxf(pushed_t, WALL_HOLD)


## Effects + reaction of a car that ran into a building / barrier at `impact` m/s.
func _wall_crash(impact: float) -> void:
	if impact < SPARK_MIN_SPEED or lod >= 2:
		return
	var s: float = clampf(impact / 18.0, 0.3, 1.0)
	_play_crash(s)
	var p: Vector3 = _hit_p
	p.y = maxf(p.y, ground_y + _lift + 0.4)
	CollisionSparks.burst(get_tree().current_scene, p, _hit_n, s)
	if _brk != null:   # section 4: the parts nearest to the wall take the hit
		_brk.crash(p, -_hit_n, impact)


func _step_pushed(dt: float) -> void:
	speed = 0.0
	long_accel = 0.0
	target_speed = 0.0
	steer_input = 0.0
	var fr: float = BLAST_FRICTION if _blasted else (WRECK_FRICTION if wrecked else PUSH_FRICTION)
	_pv = _pv.move_toward(Vector3.ZERO, fr * dt)
	_yaw_v = move_toward(_yaw_v, 0.0, 1.5 * dt)
	pushed_t = maxf(pushed_t - dt, 0.0)
	var old_pos := pos
	var old_heading := heading
	var lm: Vector3 = _limit_motion(_pv * dt)
	if _hit_world:
		_wall_response(Vector2(_pv.x, _pv.z))
	pos += lm
	_update_lift(dt)
	pos.y = ground_y + _lift
	var wb: Rect2 = TrafficLanes.world_bounds(30.0)   # a shoved / thrown car cannot leave the map: it stops at the edge
	if not wb.has_point(Vector2(pos.x, pos.z)):
		pos.x = clampf(pos.x, wb.position.x, wb.end.x)
		pos.z = clampf(pos.z, wb.position.y, wb.end.y)
		_pv = Vector3.ZERO
	heading = wrapf(heading + _yaw_v * dt, -PI, PI)
	if _enters_police(old_pos, old_heading):
		pos = old_pos
		heading = old_heading
		_pv *= 0.3
		_yaw_v = 0.0
	_tick_hop(dt)
	global_transform = Transform3D(Basis(Vector3.UP, heading), pos + Vector3.UP * _hop_y)
	if lod == 0 and not wrecked and model != null:
		_tilt_step(dt, 0.0, 0.0)   # a shoved car rocks on its springs
	if wrecked and model != null:
		var kk: float = 24.0 if _blasted else 40.0   # a blast tumble is softer (a little bounce), a bump flips fast
		var cc: float = 5.0 if _blasted else 7.0
		_flip_v += ((_flip_goal - _flip_roll) * kk - _flip_v * cc) * dt
		_flip_roll += _flip_v * dt
		_flip_pitch_v += ((_flip_pitch_goal - _flip_pitch) * kk - _flip_pitch_v * cc) * dt
		_flip_pitch += _flip_pitch_v * dt
		_apply_flip()


## Lift of a car thrown by a blast (visual only: the node is raised, `pos` stays on the ground).
func _tick_hop(dt: float) -> void:
	if _hop_y <= 0.0 and _hop_v <= 0.0:
		return
	_hop_v -= 14.0 * dt
	_hop_y += _hop_v * dt
	if _hop_y <= 0.0:
		_hop_y = 0.0
		_hop_v = -_hop_v * 0.3 if _hop_v < -2.0 else 0.0


## Body rotation about its own centre: roll (side hit) and pitch (front / back hit).
func _apply_flip() -> void:
	var c: Vector3 = model.box_center()
	var b := Basis(Vector3(1, 0, 0), _flip_pitch) * Basis(Vector3(0, 0, 1), _flip_roll)
	# FIX: turning about the box centre pushed the low side THROUGH the road (the car sank, then came back): lift by the lowest rotated corner
	var hx: Vector3 = (model.info["size"] as Vector3) * 0.5
	var low: float = INF
	for sx in [-1.0, 1.0]:
		for sy in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				low = minf(low, c.y + (b * Vector3(sx * hx.x, sy * hx.y, sz * hx.z)).y)
	var lift: float = clampf(-low, 0.0, 1.5) if is_finite(low) else 0.0
	model.transform = Transform3D(b, c - b * c + Vector3.UP * lift) * _model_xf0


## RPG blast (ExplosionFx._vehicles, runs on every device). HOST / offline only: a puppet follows the snapshots (wrecked + flip).
## The car is thrown away from the blast a little, flips by the side that was hit (side hit: rolls away from it, front / back hit:
## tips end over end) and its NPC driver dies at once. `shooter` = peer that fired: gets NPC_KILL_REWARD for the driver.
func blast_hit(blast: Vector3, shooter: int = 0) -> void:
	if puppet or model == null or lod >= 2 or dead:
		return
	var c: Vector3 = global_transform * model.box_center()
	var d: float = c.distance_to(blast)
	if d > BLAST_RADIUS:
		return
	var k: float = clampf(1.0 - d / BLAST_RADIUS, 0.2, 1.0)
	if _glass != null:
		_glass.blast(blast, k)   # close windows are blown out, far ones crack
	if _brk != null:
		_brk.blast(blast, k)    # section 4: the parts near the blast fly off
	var away := Vector3(c.x - blast.x, 0.0, c.z - blast.z)
	if away.length() < 0.3:
		away = Vector3(randf_range(-1.0, 1.0), 0.0, randf_range(-1.0, 1.0)) + Vector3(0.01, 0.0, 0.0)
	away = away.normalized()
	_go_free()
	wrecked = true
	speed = 0.0
	target_speed = 0.0
	steer_input = 0.0
	linear_velocity = away * lerpf(4.0, 9.0, k) + Vector3.UP * lerpf(3.0, 6.5, k)
	angular_velocity = Vector3.UP.cross(away) * lerpf(2.0, 5.5, k) + Vector3.UP * randf_range(-1.5, 1.5)
	pushed_t = 3.0
	_play_crash(1.0)
	CollisionSparks.burst(get_tree().current_scene, Vector3(c.x, ground_y + _lift + 0.6, c.z), -away, 1.0)
	if not driver_dead:                                 # the NPC driver dies with the car (nobody is seen inside: he is only counted)
		driver_dead = true
		NpcReward.pay(self, shooter)
	take_hp(hp + 1.0, shooter)   # any RPG that reaches the car (inside BLAST_RADIUS) blows it up at once


# ───────────── the driver ─────────────

## A bullet that went through the driver's seat kills him (host / offline decides): the car brakes to a stop for good (TrafficDriver.think),
## his head falls on the wheel, 30 % of them keep pressing the horn. Called by WeaponShooting for the car that was hit.
func shoot_driver(world_pos: Vector3, dir: Vector3) -> void:
	if puppet or dead or driver_killed or seat_driver == null or not seat_driver.test_shot(world_pos, dir):
		return
	driver_killed = true
	seat_driver.kill()
	horn_stuck = randf() < 0.30
	target_speed = 0.0
	DeathFlash.at(self, seat_driver.global_position)
	if not driver_dead:
		driver_dead = true
		NpcReward.pay(self, multiplayer.get_unique_id() if multiplayer.multiplayer_peer != null else 1)


# ───────────── health / explosion / burnt wreck ─────────────

## HP lost (bullet, crash, blast). Only the host / offline device decides: a puppet follows the snapshots. At 0 the car explodes.
func take_hp(amount: float, shooter: int = -1) -> void:
	if puppet or dead or amount <= 0.0 or model == null:
		return
	hp -= amount
	panic_t = 6.0
	if hp <= 0.0:
		var who: int = shooter
		if who < 0:
			who = multiplayer.get_unique_id() if multiplayer.multiplayer_peer != null else 1
		_explode(who)


## The car blows up: fire ball WITHOUT a shock wave, its parts and windows fly off, it is thrown up and lands as a charred wreck
## (black paint, black inside) with flames + smoke. The blast is sent to the other players (also without the shock wave).
func _explode(shooter: int) -> void:
	for o in get_tree().get_nodes_in_group("traffic_cars"):   # the neighbours panic
		if o != self and o is TrafficCar and (o as TrafficCar).global_position.distance_to(global_position) < 30.0:
			(o as TrafficCar).panic_t = 5.0
	if dead:
		return
	dead = true
	hp = 0.0
	horn_stuck = false
	if seat_driver != null:
		seat_driver.kill()
	PoliceParts.char_car(self, model)   # charred BEFORE the blast: the flying parts are charred too
	var at: Vector3 = global_position + Vector3.UP * 0.7
	if _brk != null:
		_brk.blast(at, 1.0)             # hood / doors / bumpers fly off
	if _glass != null:
		_glass.blast(at, 1.0)
	_go_free()
	wrecked = true
	speed = 0.0
	target_speed = 0.0
	steer_input = 0.0
	linear_velocity = Vector3(randf_range(-1.5, 1.5), randf_range(5.0, 7.0), randf_range(-1.5, 1.5))
	angular_velocity = Vector3(randf_range(-1.2, 1.2), randf_range(-1.5, 1.5), randf_range(-1.2, 1.2))
	pushed_t = 3.0
	if not driver_dead:
		driver_dead = true
		NpcReward.pay(self, shooter)
	var root := get_tree().current_scene
	ExplosionFx.explode(root, at, Vector3.UP, true, shooter, false)   # no shock wave
	var lan = root.get_node_or_null("MainMenu/LanNet") if root != null else null
	if lan != null and lan.has_method("send_blast"):
		lan.call("send_blast", at, Vector3.UP, true)
	var sz: Vector3 = model.info["size"]
	var ctr: Vector3 = model.box_center()
	WreckFx.start(self, ctr.y + sz.y * 0.5, ctr.z - sz.z * 0.5)


## place(): a recycled car is a new, healthy, clean car (no soot, no fire).
func _renew_after_wreck() -> void:
	hp = max_hp
	if not dead:
		return
	dead = false
	var wf := get_node_or_null("WreckFire")
	if wf != null:
		wf.queue_free()
	for n in find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi != null and not mi.get_meta("debris", false):
			mi.material_overlay = null


## Section 4: the point of this car's collision boxes nearest to `other` (world space): where a push lands on the body.
func _contact_point(other: Node3D) -> Vector3:
	var c: Vector3 = model.box_center()
	var h: Vector3 = (model.info["size"] as Vector3) * 0.5
	var lp: Vector3 = global_transform.affine_inverse() * other.global_position
	return global_transform * lp.clamp(c - h, c + h)


## Section 4: the car's own velocity in world space (a part that breaks off keeps it).
func motion_velocity() -> Vector3:
	if puppet:
		return forward() * _nspd
	if mode == FREE and not freeze:
		return linear_velocity
	return forward() * speed * (-1.0 if reversing else 1.0) + _pv


## [net id, x, z, heading, speed, steer, wrecked, flip roll, flip pitch]
func net_pack() -> Array:
	return [float(net_id), pos.x, pos.z, heading, speed, steer_angle, 1.0 if wrecked or (mode == FREE and global_transform.basis.y.y < 0.95) else 0.0, _flip_roll, _flip_pitch]


func net_snap(ts: float, x: float, z: float, h: float, spd: float, steer: float, wreck: bool, flip: float, flip_pitch: float = 0.0) -> void:
	if not (is_finite(ts) and is_finite(x) and is_finite(z) and is_finite(h) and is_finite(spd) and is_finite(steer) and is_finite(flip) and is_finite(flip_pitch)):
		return
	var np := Vector3(x, ground_y + _surface_lift(Vector2(x, z)), z)
	var v := Vector3.ZERO
	if _net_has and _snap_ts >= 0.0 and ts > _snap_ts + 0.001:
		v = ((np - _snap_pos) / (ts - _snap_ts)).limit_length(60.0)
	_snap_pos = np
	_snap_ts = ts
	_ni.min_delay = 0.11
	_ni.push(ts, Transform3D(Basis(Vector3.UP, h), np), v)
	_nspd = spd
	steer_angle = steer
	if wreck and not wrecked and _net_has:
		_play_crash(0.7)
		_hop_v = 4.0   # the guest sees it hop as it flips
	wrecked = wreck
	_nflip = flip
	_nflip_pitch = flip_pitch
	if not _net_has:
		_net_has = true
		pos = np
		heading = h
		global_transform = Transform3D(Basis(Vector3.UP, heading), pos)
		physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_ON
		reset_physics_interpolation()


func _puppet_step(dt: float) -> void:
	if not _net_has:
		return
	if _ni.has_data():
		var xf: Transform3D = _ni.sample()
		_update_lift(dt)
		pos = Vector3(xf.origin.x, ground_y + _lift, xf.origin.z)
		heading = atan2(xf.basis.z.x, xf.basis.z.z)
	speed = _nspd
	_tick_hop(dt)
	global_transform = Transform3D(Basis(Vector3.UP, heading), pos + Vector3.UP * _hop_y)
	if wrecked and model != null:
		_flip_roll = lerpf(_flip_roll, _nflip, 1.0 - exp(-dt * 8.0))
		_flip_pitch = lerpf(_flip_pitch, _nflip_pitch, 1.0 - exp(-dt * 8.0))
		_apply_flip()
	elif lod == 0:
		model.roll(speed * dt)
		model.set_steer(steer_angle)


func step(dt: float) -> void:
	if puppet:
		_puppet_step(dt)
		return
	if lod < 2 and _bump != null:
		_push_t -= dt
		if _push_t <= 0.0 or pushed_t > 0.0 or _contact_prev:
			_push_t = 0.08
			_check_push(maxf(dt, 0.016))
	_update_mode()
	if mode == FREE:
		if not freeze:
			_step_free(dt)
		return
	if pushed_t > 0.0 or wrecked or _pv.length_squared() > 0.01 or absf(_yaw_v) > 0.01:
		_leave_live()
		_step_pushed(dt)
		return
	if _wall_t > 0.0:
		_wall_t -= dt
		target_speed = 0.0
	# ---- longitudinal
	var tgt := clampf(target_speed, 0.0, max_speed)
	var err := tgt - speed
	var a: float
	if err >= 0.0:
		var avail := max_accel * (1.0 - pow(clampf(speed / max_speed, 0.0, 1.0), 2.0))   # engine runs out of breath near top speed
		a = minf(err * 2.0, avail)
	else:
		a = maxf(err * 3.0, -max_brake)
	a -= DRAG * speed
	long_accel = move_toward(long_accel, a, JERK * dt)
	speed = maxf(speed + long_accel * dt, 0.0)
	var wsf: float = WaterFx.speed_factor(self)   # section 4: in the water the car slows down (never below 1.5 m/s)
	if wsf < 1.0:
		speed = minf(speed, maxf(max_speed * wsf, 1.5))
	if tgt == 0.0 and speed < 0.05:
		speed = 0.0
		long_accel = 0.0

	# ---- steering (rate limited, lateral-g capped)
	var cap := MAX_STEER
	if speed > 1.0:
		cap = minf(MAX_STEER, atan(LAT_ACC_MAX * wheelbase / (speed * speed)))
	steer_angle = move_toward(steer_angle, clampf(steer_input, -1.0, 1.0) * cap, STEER_RATE * dt)
	var tan_d := tan(steer_angle)
	var beta := atan(0.5 * tan_d)                       # slip angle at the centre of the wheelbase
	var sgn: float = -1.0 if reversing else 1.0
	yaw_rate = sgn * speed * cos(beta) * tan_d / wheelbase
	lat_accel = speed * yaw_rate
	var move_dir := heading + beta
	heading = wrapf(heading + yaw_rate * dt, -PI, PI)

	if mode == LIVE:
		_drive_v = Vector3(-sin(move_dir), 0.0, -cos(move_dir)) * speed * sgn
		_drive_w = yaw_rate
		_update_lift(dt)
		_finish_step(dt, sgn)
		return

	# ---- move (a driving car also stops at buildings / barriers now)
	var old_pos := pos
	var old_heading := heading - yaw_rate * dt
	var mv := Vector3(-sin(move_dir), 0.0, -cos(move_dir)) * speed * dt * sgn
	if lod < 2 and speed > 0.3:
		# wall test ~20x/s (near) / 10x/s (mid) instead of every physics step: it looks AHEAD by one interval, so nothing is skipped
		_tm_t -= dt
		var lim: Vector3 = mv
		_hit_world = false
		if _tm_t <= 0.0:
			var iv: float = 0.05 if lod == 0 else 0.1
			_tm_t = iv
			var k: float = 1.0 + iv / maxf(dt, 0.001)
			var ahead: Vector3 = mv * k
			var lm_ahead: Vector3 = _limit_motion(ahead)
			if _hit_world:
				lim = lm_ahead / k if lm_ahead.length_squared() < ahead.length_squared() else mv
				_tm_v = Vector2(mv.x, mv.z) / maxf(dt, 0.0001)
		if _hit_world:
			var v_hit: Vector2 = _tm_v
			pos += lim
			speed = 0.0
			long_accel = 0.0
			yaw_rate = 0.0
			target_speed = 0.0
			_wall_t = 0.8
			_pv = Vector3.ZERO
			_yaw_v = 0.0
			_wall_response(v_hit)   # glancing hit: it keeps sliding along the wall (and the driver brakes), head-on: it stops
		else:
			pos += mv
	else:
		pos += mv
	if _enters_police(old_pos, old_heading):
		pos = old_pos
		heading = old_heading
		speed = 0.0
		long_accel = 0.0
	_update_lift(dt)
	pos.y = ground_y + _lift
	global_transform = Transform3D(Basis(Vector3.UP, heading), pos)
	_finish_step(dt, sgn)


## Traffic cars cannot drive / slide into a police car either (both are kinematic, the engine does not stop them).
func _enters_police(old_pos: Vector3, old_heading: float) -> bool:
	if lod >= 2 or not is_inside_tree():
		return false
	for o in get_tree().get_nodes_in_group("police_cars"):
		var p := o as PoliceVehicle
		if p == null or p.lod >= 2 or pos.distance_squared_to(p.pos) > 100.0 or absf(pos.y - p.pos.y) > 2.0:
			continue
		var now: Dictionary = CrashPhysics.boxes_contact(crash_boxes(), p.crash_boxes())
		if now.is_empty() or float(now["depth"]) <= 0.01:
			continue
		var new_pos := pos
		var new_heading := heading
		pos = old_pos
		heading = old_heading
		var before: Dictionary = CrashPhysics.boxes_contact(crash_boxes(), p.crash_boxes())
		pos = new_pos
		heading = new_heading
		if before.is_empty() or float(now["depth"]) > float(before["depth"]) + 0.005:
			return true
	return false


func _finish_step(dt: float, sgn: float) -> void:
	_update_honk(dt)
	if lights != null and lod < 2:
		lights.tick(self, dt)

	# ---- visuals (only when close enough to be seen)
	if lod == 0:
		model.roll(speed * dt * sgn)
		model.set_steer(steer_angle)
		var pt := clampf(long_accel * PITCH_PER_ACC, -TILT_MAX, TILT_MAX)
		var rt := clampf(-lat_accel * ROLL_PER_ACC, -TILT_MAX, TILT_MAX)
		_tilt_step(dt, pt, rt)
