class_name PoliceVehicle
extends AnimatableBody3D
## Police section 5: the police car body, fully independent of the civilian traffic (no TrafficCar / TrafficManager / TrafficCarCatalog).
## Loads its own model (police_suv / police_gt500), drives with a simple kinematic bicycle model (steer_input -1 right .. +1 left,
## target_speed), stops at buildings (test motion) and carries 3 collision boxes, so the player's car and bullets treat it as a solid car.
## heading: 0 = facing -Z, + = turning left (same convention as the rest of the game). Front of the model = -Z.

const SM := preload("res://vehicles/cars/CarUnits.gd").SIZE_MULT
const DATA := {
	"police_suv": {
		"model": "res://vehicles/traffic/models/police_suv.glb",
		"mass": 2300.0,
		"tune": [58.0, 8.5, 13.0],   # max speed m/s, accel, brake (raised: the player cars now have real top speeds up to 260 km/h)
		"wheelbase": 2.877, "wheel_r": 0.382,
		"boxes": [[Vector3(0.000, 0.734, -1.645), Vector3(1.982, 1.068, 1.500)], [Vector3(0.000, 0.946, -0.095), Vector3(1.982, 1.491, 1.600)], [Vector3(0.000, 0.819, 1.655), Vector3(1.982, 1.237, 1.900)]],
	},
	"police_gt500": {
		"model": "res://vehicles/traffic/models/police_gt500.glb",
		"mass": 1750.0,
		"tune": [76.0, 13.0, 17.0],   # ~230 km/h, a fast interceptor
		"wheelbase": 2.614, "wheel_r": 0.337,
		"boxes": [[Vector3(0.000, 0.648, -1.639), Vector3(1.761, 0.897, 1.434)], [Vector3(0.000, 0.831, -0.157), Vector3(1.761, 1.262, 1.530)], [Vector3(0.000, 0.722, 1.516), Vector3(1.761, 1.043, 1.816)]],
	},
	"police_tiger": {   # section 8: the Tiger armoured truck (M-ATV glb: front +Z, so the model is turned 180 deg; scaled like the player's car)
		"model": "res://vehicles/matv_armored/matv_armored.glb",
		"yaw": PI, "scale": SM,
		"mass": 12500.0,
		"tune": [38.0, 4.0, 7.0],   # = the player M-ATV (105 km/h), heavy
		"wheelbase": 3.804 * SM, "wheel_r": 0.60 * SM,
		"boxes": [[Vector3(0.0, 1.35 * SM, 0.0), Vector3(2.5 * SM, 2.1 * SM, 6.0 * SM)]],
	},
}
const WHEEL_GLB := "res://vehicles/wheels/police_wheel.glb"   # axle along X, outer face +X
const WHEEL_NAMES: Array[String] = ["Pivot_FL", "Pivot_FR", "Pivot_RL", "Pivot_RR"]
const MAX_STEER: float = 0.6
const STEER_RATE: float = 2.6
const LAT_ACC_MAX: float = 9.0
const JERK: float = 18.0
const DRAG: float = 0.03
const GROUND_UP: float = 1.5
const GROUND_DOWN: float = 3.0

var car_id: String = ""
var model: Node3D = null
var body_node: Node3D = null
var wheels: Dictionary = {}
var lod: int = 0                  # 0 full | 1 no wheel animation | 2 hidden (set by the police director / performance section)
var max_speed: float = 30.0
var max_accel: float = 5.0
var max_brake: float = 9.0
var wheelbase: float = 2.8
var target_speed: float = 0.0
var steer_input: float = 0.0
var speed: float = 0.0
var steer_angle: float = 0.0
var heading: float = 0.0
var pos: Vector3 = Vector3.ZERO
var long_accel: float = 0.0
var hit_wall: bool = false        # true for one step when it stopped at a building

var _wheel_r: float = 0.35
var _spin: float = 0.0
var _wall_t: float = 0.0
var reverse_t: float = 0.0        # s left of backing off (PoliceCar sets it when blocked)
var _pv := Vector3.ZERO           # slide velocity after a hit (world, m/s); fades out with the road friction
var _yaw_v: float = 0.0           # spin after an off-centre hit (rad/s about +Y)
var _pushed_t: float = 0.0        # > 0: sliding after a hit (the driver cannot steer / accelerate)
var _box_defs: Array = []         # [[local centre, size], ...] of the collision boxes (CrashPhysics footprint)
var _mass: float = 2000.0
var _toss_t: float = -1.0         # >= 0: the explosion is throwing the car up (visual hop + tumble on the model), -1 = not
var _toss_roll: float = 0.0
var _toss_pitch: float = 0.0
var _hit_n := Vector3.ZERO        # the last wall the car stopped at: normal (out of the wall) and contact point
var _hit_p := Vector3.ZERO
var _touch_prev: Dictionary = {}
var _deform: CarDeform = null     # real body dents (CarDeform.gd), same system as the player's / traffic cars
var _dent_cd: float = 0.0         # s until the next dent may be made (one hit = one dent, no spam)
var _dent_n: int = 0              # dents made so far (capped: every dent re-meshes the body on a worker thread)
const MAX_DENTS := 14
var seat_driver: SeatedDriver = null   # the visible cop at the wheel (static meshes, vehicles/SeatedDriver.gd); shooting him stops the car
var driver_killed: bool = false
const ExplosionFx = preload("res://weapons/ExplosionFx.gd")
const HP_BY_ID := {"police_suv": 700.0, "police_gt500": 700.0, "police_tiger": 6000.0}   # police cars 700 HP (the Tiger keeps 6000)   # the SAME health as the player's cars (CarDamage.CAR_HP) and his M-ATV (MATV_HP)
const HP_BULLET := 5.0            # HP per bullet, whatever the weapon (as CarDamage.HP_BULLET): about 120 bullets for a car
const HP_PER_MS := 2.5            # HP per m/s of closing speed in a hit (as CarDamage.HP_PER_MS)
const WreckFx = preload("res://world/police/PoliceWreckFx.gd")
const TOSS_TIME := 0.9            # s the explosion keeps the car in the air
const TOSS_H := 2.2               # m the car is thrown up
const BLAST_R := 8.0              # m: a blast hurts a police car this close (900 at the centre, 150 at the edge)
signal destroyed
var hp: float = 500.0
var max_hp: float = 500.0
var dead: bool = false            # exploded: a burnt wreck that stands there (PoliceCar removes it after a while)
const WaterQ = preload("res://world/WaterQuery.gd")
const SLIDE_FRICTION := 6.0       # m/s^2 a car sliding after a hit slows down by
const MAX_YAW_V := 4.5


## Old API (a plain shove): the car slides with `vel`. The player's hits now go through CrashPhysics (crash_apply).
func shove(vel: Vector3) -> void:
	_pv = Vector3(vel.x, 0.0, vel.z)
	speed = 0.0
	long_accel = 0.0
	_pushed_t = 0.6


func push_active() -> bool:
	return _pushed_t > 0.0 or _pv.length_squared() > 0.04 or absf(_yaw_v) > 0.05


# ───────────── CrashPhysics interface (planar world space) ─────────────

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
	var zmin: float = INF
	var zmax: float = -INF
	var xmax: float = 0.0
	var cz: float = 0.0
	for d in _box_defs:
		var p: Vector3 = d[0]
		var sz: Vector3 = d[1]
		zmin = minf(zmin, p.z - sz.z * 0.5)
		zmax = maxf(zmax, p.z + sz.z * 0.5)
		xmax = maxf(xmax, sz.x)
	if _box_defs.is_empty():
		zmin = -2.3
		zmax = 2.3
		xmax = 2.0
	var c3: Vector3 = Basis(Vector3.UP, heading) * Vector3(0.0, 0.0, (zmin + zmax) * 0.5)
	var mv: Vector3 = forward() * speed + _pv
	return CrashPhysics.make_state(Vector2(pos.x + c3.x, pos.z + c3.z), _mass, CrashPhysics.inertia(_mass, zmax - zmin, xmax), Vector2(mv.x, mv.z), _yaw_v)


func crash_apply(v_new: Vector2, w_new: float, _dv: Vector2, _hit_h: float) -> void:
	speed = 0.0
	long_accel = 0.0
	target_speed = 0.0
	_pv = Vector3(v_new.x, 0.0, v_new.y)
	_yaw_v = clampf(w_new, -MAX_YAW_V, MAX_YAW_V)
	_pushed_t = maxf(_pushed_t, 0.6)


func crash_react(p: Vector3, n: Vector3, closing: float) -> void:
	if closing >= 1.5:
		crash_sound(clampf(closing / 14.0, 0.3, 1.0))
	crash_dent(p, n, closing)


## A real dent in the body mesh at the contact point. `n` = the direction the obstacle pushed this car (into it); closing = m/s of the hit.
## Harder hits make a deeper, wider, more crumpled dent; very hard ones also leave a second crease next to the first.
func crash_dent(p: Vector3, n: Vector3, closing: float) -> void:
	if dead or lod >= 2 or closing < 2.0 or _dent_cd > 0.0 or _dent_n >= MAX_DENTS or model == null or not is_inside_tree():
		return
	var root: Node3D = body_node if body_node != null else model
	if _deform == null:
		_deform = CarDeform.new()
		_deform.name = "CarDeform"
		add_child(_deform)
		_deform.setup(root)
	var dir := Vector3(n.x, 0.0, n.z)
	if dir.length_squared() < 0.0001:
		return
	dir = dir.normalized()
	var strength: float = clampf((closing - 1.5) * 60.0 / 1400.0 * 2.0, 0.0, 1.0)
	var at := Vector3(p.x, global_position.y + clampf(p.y - global_position.y, 0.45, 0.95), p.z)   # a car-to-car hit lands on the body, not on the road
	_deform.dent(at, dir, strength)
	if strength > 0.55:   # a big hit: the metal folds in a second place beside the first one
		var side := Vector3(-dir.z, 0.0, dir.x)
		_deform.dent(at + side * 0.35 + Vector3.UP * 0.05, dir, strength * 0.6)
	_dent_n += 1
	_dent_cd = 0.25


static func create(id: String, ground: float = 0.0) -> PoliceVehicle:
	if not DATA.has(id):
		push_warning("PoliceVehicle: unknown id " + id)
		return null
	var d: Dictionary = DATA[id]
	var scene := ResourceTrace.load_res(String(d["model"])) as PackedScene
	if scene == null:
		push_warning("PoliceVehicle: cannot load " + String(d["model"]))
		return null
	var c := PoliceVehicle.new()
	c.name = "PoliceVehicle_" + id
	c.car_id = id
	c.pos = Vector3(0.0, ground, 0.0)
	c.wheelbase = float(d["wheelbase"])
	c._wheel_r = float(d["wheel_r"])
	var t: Array = d["tune"]
	c.max_speed = float(t[0])
	c.max_accel = float(t[1])
	c.max_brake = float(t[2])
	c.collision_layer = 1
	c.collision_mask = 1
	c.max_hp = float(HP_BY_ID.get(id, 500.0))
	c.hp = c.max_hp
	c.sync_to_physics = true
	c.model = scene.instantiate() as Node3D   # authored at real size (1:1)
	c.model.rotation.y = float(d.get("yaw", 0.0))
	c.model.scale = Vector3.ONE * float(d.get("scale", 1.0))
	c.add_child(c.model)
	if d.has("boxes") and not d.has("scale") and (d["boxes"] as Array).size() >= 2:   # SUV / GT500 (not the Tiger): the cop sits behind the wheel
		var cab: Array = (d["boxes"] as Array)[1]
		var cc: Vector3 = cab[0]
		var cs: Vector3 = cab[1]
		c.seat_driver = SeatedDriver.attach(c.model, Vector3(-0.42, cc.y - cs.y * 0.5 + 0.30, cc.z - 0.15), Color(0.08, 0.12, 0.25), true)
	c.body_node = c.model.find_child("Body", true, false) as Node3D
	for n in WHEEL_NAMES:
		var w := c.model.find_child(n, true, false) as Node3D
		if w != null:
			c.wheels[n] = w
	if id != "police_tiger":
		c._swap_wheels()
	c._mass = float(d.get("mass", 2000.0))
	for b in d["boxes"]:
		var cs := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = b[1]
		cs.shape = bs
		cs.position = b[0]
		c.add_child(cs)
		c._box_defs.append([b[0], b[1]])
	c.add_to_group("police_cars")
	return c


## Replaces the bent wheels of the car model with the new wheel. The old pivots stay (they are what spins and steers).
func _swap_wheels() -> void:
	var scene := ResourceTrace.load_res(WHEEL_GLB) as PackedScene
	if scene == null:
		return   # keep the old wheels
	for n in wheels:
		var pivot := wheels[n] as Node3D
		var wheel := scene.instantiate() as Node3D
		var found: Array[Node] = wheel.find_children("*", "MeshInstance3D", true, false)
		if found.is_empty():
			wheel.free()
			return
		var box := AABB()
		for i in found.size():
			var mi := found[i] as MeshInstance3D
			var xf := mi.transform
			var up := mi.get_parent()
			while up != wheel:
				xf = (up as Node3D).transform * xf
				up = up.get_parent()
			box = xf * mi.get_aabb() if i == 0 else box.merge(xf * mi.get_aabb())
		for old in pivot.find_children("*", "MeshInstance3D", true, false):
			(old as MeshInstance3D).mesh = null
		if pivot is MeshInstance3D:
			(pivot as MeshInstance3D).mesh = null
		pivot.basis = Basis()
		var d: float = 2.0 * _wheel_r   # exactly round, 30 cm wide
		var k := Vector3(0.30 / box.size.x, d / box.size.y, d / box.size.z)
		var side := Basis(Vector3.UP, PI) if String(n).ends_with("L") else Basis()   # the spokes face outwards
		var b: Basis = side * Basis.from_scale(k)
		wheel.name = "PoliceWheel"
		wheel.transform = Transform3D(b, -(b * box.get_center()))
		pivot.add_child(wheel)


## Kinematic bodies are never pushed out by the engine: push out of traffic cars here (same boxes as CrashPhysics).
func _separate_traffic() -> void:
	if dead or lod >= 2:
		return
	for o in get_tree().get_nodes_in_group("traffic_cars"):
		var t := o as TrafficCar
		if t == null or t.lod >= 2 or pos.distance_squared_to(t.pos) > 100.0 or absf(pos.y - t.global_position.y) > 2.0:
			continue
		var ct: Dictionary = CrashPhysics.boxes_contact(crash_boxes(), t.crash_boxes(), 0.05)
		if ct.is_empty():
			continue
		var n: Vector2 = ct["n"]   # from this car to the other
		var out := Vector3(-n.x, 0.0, -n.y)
		pos += _limit_motion(out * float(ct["depth"]))
		if out.dot(forward()) < 0.0:   # it is in front: stop, do not drive through it
			if speed > 4.0:
				crash_react(Vector3((ct["p"] as Vector2).x, pos.y + 0.7, (ct["p"] as Vector2).y), out, speed)
			speed = 0.0
			long_accel = 0.0


## Deepest overlap (m) with traffic cars / other police cars if this car stood at p with heading h (0 = free).
func _car_depth(p: Vector3, h: float) -> float:
	var keep_p := pos
	var keep_h := heading
	pos = p
	heading = h
	var mine: Array = crash_boxes()
	pos = keep_p
	heading = keep_h
	var worst := 0.0
	for group in ["traffic_cars", "police_cars"]:
		for o in get_tree().get_nodes_in_group(group):
			if o == self or o.lod >= 2 or p.distance_squared_to(o.pos) > 100.0 or absf(p.y - o.global_position.y) > 2.0:
				continue
			var ct: Dictionary = CrashPhysics.boxes_contact(mine, o.crash_boxes())
			if not ct.is_empty():
				worst = maxf(worst, float(ct["depth"]))
	return worst


## How far the body is inside walls / player buildings at p with heading h (0 = free).
func _wall_depth(p: Vector3, h: float) -> float:
	var prm := PhysicsTestMotionParameters3D.new()
	prm.from = Transform3D(Basis(Vector3.UP, h), p + Vector3.UP * 0.3)
	prm.margin = 0.001
	prm.max_collisions = 4
	prm.recovery_as_collision = true
	var res := PhysicsTestMotionResult3D.new()
	var excl: Array[RID] = []
	for i in 4:
		prm.exclude_bodies = excl
		if not PhysicsServer3D.body_test_motion(get_rid(), prm, res):
			return 0.0
		var added := false
		for c in res.get_collision_count():
			var col: Object = res.get_collider(c)
			if col is RigidBody3D or col is CharacterBody3D or col is AnimatableBody3D:
				excl.append(res.get_collider_rid(c))
				added = true
		if not added:
			break
	return Vector2(res.get_travel().x, res.get_travel().z).length()


## The solid rule: a move / turn that would take the car INTO something (or deeper into it) does not happen at all.
func _block_entry(old_pos: Vector3, old_heading: float) -> void:
	if dead or lod >= 2 or not is_inside_tree() or (pos.is_equal_approx(old_pos) and is_equal_approx(heading, old_heading)):
		return
	var car_d: float = _car_depth(pos, heading)
	var blocked: bool = car_d > 0.01 and car_d > _car_depth(old_pos, old_heading) + 0.005
	if not blocked:
		var wall_d: float = _wall_depth(pos, heading)
		blocked = wall_d > 0.01 and wall_d > _wall_depth(old_pos, old_heading) + 0.005
	if not blocked:
		return
	if speed > 4.0:
		crash_sound(clampf(speed / 14.0, 0.3, 1.0))
	pos = old_pos
	heading = old_heading
	speed = 0.0
	long_accel = 0.0
	_pv *= 0.3
	_yaw_v = 0.0


## Turning (or a teleport) can leave a corner inside a wall / a player's building: move back out, a little per step.
func _depenetrate() -> void:
	if not is_inside_tree() or lod >= 2:
		return
	var prm := PhysicsTestMotionParameters3D.new()
	prm.from = Transform3D(Basis(Vector3.UP, heading), pos + Vector3.UP * 0.3)
	prm.motion = Vector3.ZERO
	prm.margin = 0.04
	prm.max_collisions = 4
	prm.recovery_as_collision = true
	var res := PhysicsTestMotionResult3D.new()
	var excl: Array[RID] = []
	for i in 4:
		prm.exclude_bodies = excl
		if not PhysicsServer3D.body_test_motion(get_rid(), prm, res):
			return
		var added := false
		for c in res.get_collision_count():
			var col: Object = res.get_collider(c)
			if col is RigidBody3D or col is CharacterBody3D or col is AnimatableBody3D:
				excl.append(res.get_collider_rid(c))
				added = true
		if not added:
			break
	var push: Vector3 = res.get_travel()
	push.y = 0.0
	pos += push.limit_length(0.25)


func place(at: Vector3, new_heading: float, start_speed: float = 0.0) -> void:
	driver_killed = false
	if seat_driver != null:
		seat_driver.revive()
	heading = new_heading
	speed = start_speed
	target_speed = start_speed
	steer_angle = 0.0
	steer_input = 0.0
	long_accel = 0.0
	_wall_t = 0.0
	_pv = Vector3.ZERO
	_yaw_v = 0.0
	_pushed_t = 0.0
	_touch_prev.clear()
	pos = at
	global_transform = Transform3D(Basis(Vector3.UP, heading), pos)
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_ON   # smooth on 90/120 Hz screens and when fps drops
	reset_physics_interpolation()   # teleport: no streak from the old position


func set_lod(level: int) -> void:
	if level == lod:
		return
	lod = level
	visible = level < 2


## A car that is parked under the map and comes back (PoliceCar parks / takes it): full health, no dents, nothing left of the last drive.
## Only a car that did NOT explode is ever reused.
func recycle_reset() -> void:
	hp = max_hp
	dead = false
	hit_wall = false
	reverse_t = 0.0
	_toss_t = -1.0
	_toss_roll = 0.0
	_toss_pitch = 0.0
	_dent_cd = 0.0
	_snap_acc = 0.0
	if _dent_n > 0 and is_instance_valid(_deform):   # a car that was never dented has nothing to repair (the repair waits for the worker threads)
		_deform.reset()
	_dent_n = 0


## Sea / lake at this point: off the city slab, or the ground there is below the water level.
func is_wet(p: Vector3) -> bool:
	if WaterQ.lake_mode():
		var ly: float = WaterQ.flat_y(p)
		if ly <= WaterQ.NO_WATER * 0.5:
			return false
		var lq := PhysicsRayQueryParameters3D.create(p + Vector3.UP * 3.0, Vector3(p.x, ly + 0.1, p.z), 1)
		return get_world_3d().direct_space_state.intersect_ray(lq).is_empty()
	if not WaterQ.has_rect:
		return false
	if WaterQ.slab_distance(p) > 0.0:
		return true
	var q := PhysicsRayQueryParameters3D.create(p + Vector3.UP * 3.0, Vector3(p.x, WaterQ.sea_y + 0.15, p.z), 1)
	return get_world_3d().direct_space_state.intersect_ray(q).is_empty()


## Police cars are kinematic: the engine never pushes them apart. Two circles per car (front / rear) do it here.
func _separate() -> void:
	if dead or lod >= 2:
		return
	for o in get_tree().get_nodes_in_group("police_cars"):
		var b := o as PoliceVehicle
		if b == null or b == self or b.lod >= 2 or pos.distance_squared_to(b.pos) > 64.0 or absf(pos.y - b.pos.y) > 2.0:
			continue
		var push := Vector3.ZERO
		for i in [-1.3, 1.3]:
			for j in [-1.3, 1.3]:
				var d: Vector3 = (pos + forward() * i) - (b.pos + b.forward() * j)
				d.y = 0.0
				var l: float = d.length()
				if l < 2.0 and l > 0.01 and (2.0 - l) > push.length():
					push = d / l * (2.0 - l)
		if push == Vector3.ZERO:
			continue
		pos += _limit_motion(push * (1.0 if b.dead else 0.5))
		if push.dot(forward()) < 0.0:
			speed = minf(speed, 3.0)


func forward() -> Vector3:
	return Vector3(-sin(heading), 0.0, -cos(heading))


var _gate: AiRate.Gate = AiRate.Gate.new()   # AI rate (see AiRate)


func _physics_process(delta: float) -> void:
	delta = _gate.step(delta)
	if delta <= 0.0:
		return
	var _tm: int = GameMonitor.t0()
	_physics_process_timed(delta)
	GameMonitor.t1("PoliceVehicle._physics_process", _tm)


func _physics_process_timed(delta: float) -> void:
	step(delta)
	if _toss_t >= 0.0:
		_toss_tick(delta)


func step(dt: float) -> void:
	hit_wall = false
	_dent_cd = maxf(_dent_cd - dt, 0.0)
	if dead:
		target_speed = 0.0
		steer_input = 0.0
	if _pushed_t > 0.0 or _pv.length_squared() > 0.01 or absf(_yaw_v) > 0.01:
		_step_slide(dt)
		return
	if _wall_t > 0.0:
		_wall_t -= dt
		target_speed = 0.0
	var old_pos: Vector3 = pos
	var old_heading: float = heading
	var tgt: float = clampf(target_speed, 0.0, max_speed)
	var err: float = tgt - speed
	var a: float
	if err >= 0.0:
		a = minf(err * 2.0, max_accel * (1.0 - pow(clampf(speed / max_speed, 0.0, 1.0), 2.0)))
	else:
		a = maxf(err * 3.0, -max_brake)
	a -= DRAG * speed
	long_accel = move_toward(long_accel, a, JERK * dt)
	speed = maxf(speed + long_accel * dt, 0.0)
	if tgt == 0.0 and speed < 0.05:
		speed = 0.0
		long_accel = 0.0
	var cap: float = MAX_STEER
	if speed > 1.0:
		cap = minf(MAX_STEER, atan(LAT_ACC_MAX * wheelbase / (speed * speed)))
	steer_angle = move_toward(steer_angle, clampf(steer_input, -1.0, 1.0) * cap, STEER_RATE * dt)
	var tan_d: float = tan(steer_angle)
	var beta: float = atan(0.5 * tan_d)
	var yaw_rate: float = speed * cos(beta) * tan_d / wheelbase
	var move_dir: float = heading + beta
	heading = wrapf(heading + yaw_rate * dt, -PI, PI)
	var mv := Vector3(-sin(move_dir), 0.0, -cos(move_dir)) * speed * dt
	if reverse_t > 0.0:
		pass
	elif speed > 0.01:
		var lim: Vector3 = _limit_motion(mv)
		if hit_wall:
			crash_dent(_hit_p, _hit_n, speed)   # it ran into a building / barrier: the nose is crumpled (the wall pushes the car along its normal, out of the wall)
			pos += lim
			speed = 0.0
			long_accel = 0.0
			_wall_t = 0.8
		else:
			pos += mv
	else:
		pos += mv
	if reverse_t > 0.0:
		reverse_t -= dt
		speed = 0.0
		long_accel = 0.0
		pos += _limit_motion(-forward() * 3.5 * dt)
		heading = wrapf(heading - steer_input * 0.7 * dt, -PI, PI)
	_separate()
	_separate_traffic()
	_depenetrate()
	_block_entry(old_pos, old_heading)
	if is_wet(pos + forward() * 2.0) and not is_wet(old_pos + forward() * 2.0):   # last line of defence
		pos = old_pos
		speed = 0.0
		reverse_t = 1.0
	_snap_ground(dt)
	global_transform = Transform3D(Basis(Vector3.UP, heading), pos)
	if lod == 0:
		_spin = fposmod(_spin - speed * dt / _wheel_r, TAU)
		var spin_b := Basis(Vector3.RIGHT, _spin)
		var steer_b := Basis(Vector3.UP, steer_angle)
		for n in wheels:
			(wheels[n] as Node3D).basis = (steer_b * spin_b) if String(n).begins_with("Pivot_F") else spin_b


## Sliding after a hit (CrashPhysics): road friction slows it, a wall turns the slide along itself (glancing) or stops it (head-on).
func _step_slide(dt: float) -> void:
	speed = 0.0
	long_accel = 0.0
	target_speed = 0.0
	_pushed_t = maxf(_pushed_t - dt, 0.0)
	_pv = _pv.move_toward(Vector3.ZERO, SLIDE_FRICTION * dt)
	_yaw_v = move_toward(_yaw_v, 0.0, 1.5 * dt)
	var old_pos: Vector3 = pos
	var old_heading: float = heading
	var lm: Vector3 = _limit_motion(_pv * dt)
	if hit_wall:
		var st: Dictionary = crash_state()
		st["v"] = Vector2(_pv.x, _pv.z)
		st["w"] = _yaw_v
		var closing: float = CrashPhysics.wall_hit(st, Vector2(_hit_p.x, _hit_p.z), Vector2(_hit_n.x, _hit_n.z))
		if closing > 0.0:
			var vn: Vector2 = st["v"]
			_pv = Vector3(vn.x, 0.0, vn.y)
			_yaw_v = clampf(float(st["w"]), -MAX_YAW_V, MAX_YAW_V)
			if closing >= 4.0:
				crash_sound(clampf(closing / 14.0, 0.3, 1.0))
				crash_dent(_hit_p, _hit_n, closing)
	pos += lm
	heading = wrapf(heading + _yaw_v * dt, -PI, PI)
	_separate_traffic()
	_depenetrate()
	_block_entry(old_pos, old_heading)
	_snap_ground(dt)
	global_transform = Transform3D(Basis(Vector3.UP, heading), pos)


## Follows the road surface (so it can also leave the flat streets); a ray from above, world only.
## The bodies of ALL police cars, built once per physics frame and shared (it used to be one get_nodes_in_group + a new array per car per frame).
static var _grp_frame: int = -1
static var _grp_rids: Array[RID] = []
var _snap_acc: float = 0.0
var _ground_q: PhysicsRayQueryParameters3D = null


func _snap_ground(dt: float) -> void:
	if not is_inside_tree():
		return
	var use_dt: float = dt
	if lod >= 1:   # far / hidden cars: the ground ray runs every 3rd physics frame (staggered per car) with the time of the skipped frames
		_snap_acc += dt
		if (Engine.get_physics_frames() + int(get_instance_id() % 3)) % 3 != 0:
			return
		use_dt = _snap_acc
		_snap_acc = 0.0
	else:
		_snap_acc = 0.0
	if _ground_q == null:   # PERF: one query object per car, reused every tick
		_ground_q = PhysicsRayQueryParameters3D.create(Vector3.ZERO, Vector3.ZERO, 1)
	var q: PhysicsRayQueryParameters3D = _ground_q
	q.from = pos + Vector3.UP * GROUND_UP
	q.to = pos + Vector3.DOWN * GROUND_DOWN
	var pf: int = Engine.get_physics_frames()
	if _grp_frame != pf:
		_grp_frame = pf
		_grp_rids = []
		for o in get_tree().get_nodes_in_group("police_cars"):   # FIX: the ray used to land on the ROOF of another police car = every car climbed onto the one below (a tower of cars rising 12 m/s)
			if o is CollisionObject3D:
				_grp_rids.append((o as CollisionObject3D).get_rid())
	q.exclude = _grp_rids   # includes this car's own body
	var hit: Dictionary = get_world_3d().direct_space_state.intersect_ray(q)
	if not hit.is_empty():
		var gy: float = (hit["position"] as Vector3).y
		if gy - pos.y > 1.5:
			return   # a roof / another car / a bridge more than 1.5 m above the wheels is never the road: no climbing onto it
		pos.y = move_toward(pos.y, gy, 12.0 * use_dt)


## Stops at buildings / barriers (the same test-motion idea the traffic cars use, written here on its own).
func _limit_motion(m: Vector3) -> Vector3:
	m.y = 0.0
	if m.length_squared() < 1e-9 or not is_inside_tree():
		return m
	var prm := PhysicsTestMotionParameters3D.new()
	prm.from = Transform3D(Basis(Vector3.UP, heading), Vector3(pos.x, pos.y + 0.3, pos.z))   # lifted: the road / flat kerbs are not walls
	prm.motion = m
	prm.margin = 0.04
	prm.max_collisions = 4
	var excl: Array[RID] = []
	var res := PhysicsTestMotionResult3D.new()
	for i in 5:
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
			if absf(res.get_collision_normal(k).y) < 0.6 and wall < 0:
				wall = k
		if added:
			continue
		if wall < 0:
			return m
		var n: Vector3 = res.get_collision_normal(wall)
		n.y = 0.0
		n = n.normalized() if n.length_squared() > 0.0001 else -m.normalized()
		if m.dot(n) >= 0.0:
			return m
		hit_wall = true
		_hit_n = n
		_hit_p = res.get_collision_point(wall)
		return m * res.get_collision_safe_fraction()
	return m


## Damage from the player's bullets (WeaponShooting calls take_damage on what it hits), rams (PoliceDirector) and blasts: at 0 hp the car explodes.
func take_damage(amount: float) -> void:   # a bullet (the weapon does not matter, like the player's car)
	if dead or amount <= 0.0:
		return
	_lose(HP_BULLET)


## A bullet that went through the driver's seat kills the cop at the wheel: the car stops for good (PoliceCar), his head lies on the wheel.
func shoot_driver(world_pos: Vector3, dir: Vector3) -> void:
	if dead or driver_killed or seat_driver == null or not seat_driver.test_shot(world_pos, dir):
		return
	driver_killed = true
	seat_driver.kill()
	target_speed = 0.0
	DeathFlash.at(self, seat_driver.global_position)


## A cannon round (helicopter / armoured turret): about 10 rounds destroy a patrol car.
func heavy_hit() -> void:
	if not dead:
		_lose(100.0)


## A hit by the player's car (PoliceDirector): HP by the closing speed, like CarDamage.
func crash_damage(closing: float) -> void:
	if dead or closing <= 0.0:
		return
	_lose(closing * HP_PER_MS)


func _lose(amount: float) -> void:
	hp -= amount
	if hp <= 0.0:
		_explode()


func blast_hit(blast: Vector3, _shooter: int = 0) -> void:
	if dead:
		return
	var d: float = global_position.distance_to(blast)
	if d > BLAST_R:
		return
	_lose(lerpf(900.0, 150.0, clampf(d / BLAST_R, 0.0, 1.0)))   # a close rocket destroys a car at once; the Tiger (6000) takes many


## The car blows up like the player's car (CarDamage._explode): charred before the blast, fire ball + shock wave (people / cars near it are hurt, the
## player too, the blast is sent to the other players), the car is thrown up and tumbles, burns with flames + smoke, and stays as a wreck.
func _explode() -> void:
	if dead:
		return
	dead = true
	hp = 0.0
	speed = 0.0
	_pv = Vector3.ZERO
	if is_instance_valid(_deform):
		_deform.queue_free()
		_deform = null
	if car_id != "police_tiger" and lod < 2:
		PoliceParts.explode(self, model, _box_defs, global_position + Vector3.DOWN * 0.3)   # hood / doors / bumpers... fly off
	_burn_black()
	var root := get_tree().current_scene
	var at: Vector3 = global_position + Vector3.UP * 0.7
	ExplosionFx.explode(root, at, Vector3.UP, true, multiplayer.get_unique_id() if multiplayer.multiplayer_peer != null else 1, false)   # no shock wave
	var lan = root.get_node_or_null("MainMenu/LanNet") if root != null else null
	if lan != null and lan.has_method("send_blast"):
		lan.call("send_blast", at, Vector3.UP, true)
	var top: float = 1.4
	var front: float = -1.8
	for b in _box_defs:
		top = maxf(top, float(b[0].y) + float(b[1].y) * 0.5)
		front = minf(front, float(b[0].z) - float(b[1].z) * 0.5)
	WreckFx.start(self, top, front)
	_toss_t = 0.0
	_toss_roll = randf_range(-0.28, 0.28)
	_toss_pitch = randf_range(-0.16, 0.16)
	_pv = forward() * randf_range(2.0, 4.0)   # it slides on a little (the road friction stops it)
	_yaw_v = randf_range(-1.2, 1.2)
	destroyed.emit()


## The whole car turns sooty black (flat dark paint; the glass and the lights go dark too).
func _burn_black() -> void:
	PoliceParts.char_car(self, model)   # sooty patches + black inside (CarWreck.set_burnt look)


## The blast throws the model up (parabola) and it comes down tilted (roll / pitch stay: a wreck on its springs).
func _toss_tick(dt: float) -> void:
	if model == null:
		_toss_t = -1.0
		return
	_toss_t += dt
	var k: float = clampf(_toss_t / TOSS_TIME, 0.0, 1.0)
	model.position.y = 4.0 * TOSS_H * k * (1.0 - k)
	var tilt: float = 1.0 - pow(1.0 - k, 2.0)
	model.rotation.z = _toss_roll * tilt
	model.rotation.x = _toss_pitch * tilt
	if k >= 1.0:
		model.position.y = 0.0
		_toss_t = -1.0


func crash_sound(strength: float) -> void:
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
