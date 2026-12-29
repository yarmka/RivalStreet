extends RigidBody3D
## Navy boat with real physics. The model faces -Z, its origin is at the bottom of the keel.
##  * buoyancy: 18 hull points, each measured against the same waves that are drawn;
##  * hydrodynamics: low drag ahead, high drag sideways (the hull carves), angular damping, bow lift at speed;
##  * propulsion: an outboard at the stern that steers by swinging the drive. It only pushes while the propeller is IN the water.
## Driving / boarding / animation: BoatSeat.gd. Waves, foam and spray (C++): BoatWake.gd.

const WaterQuery = preload("res://world/WaterQuery.gd")
const SeaWaves = preload("res://world/SeaWaves.gd")
const BoatSeat = preload("res://vehicles/boat/BoatSeat.gd")
const BoatWake = preload("res://vehicles/boat/BoatWake.gd")
const SeaReflection = preload("res://world/SeaReflection.gd")
const MODEL := "res://assets/boats/navy_boat.glb"

const REFL := "res://assets/boats/boat_reflection.png"
const MASS := 2200.0
const COM := Vector3(0.0, 0.45, 0.6)
const WATER_RHO := 1025.0
const GRAV := 9.81
const POINT_AREA := 0.75          # m^2 of water plane carried by each hull point
const POINT_MAX_DEPTH := 1.1
const HEAVE_DAMP := 1100.0        # N per m/s, per point
const THRUST_MAX := 14000.0       # N
const REVERSE_FRAC := 0.4
const STEER_MAX := 0.55           # rad the drive swings
const STEER_RATE := 1.5           # rad/s (hydraulic rams)
const PROP_LOCAL := Vector3(0.0, 0.12, 3.76)

# inputs, written by BoatSeat: throttle -1..1, steer -1..1 (+ = turn right)
var in_throttle := 0.0
var in_steer := 0.0

var throttle := 0.0               # lever position
var steer_angle := 0.0            # drive angle (rad)
var prop_immersion := 0.0         # 0 = dry, 1 = fully under water
var wet := 0.0                    # share of hull points in the water
var rpm := 0.0
var seat: Node
var model: Node3D

# what the water simulation reads (BoatWake.gd): per hull point x, y, z, water height, lift force (N); and the real thrust
var pt_data := PackedFloat32Array()
var thrust_now := 0.0             # N, signed, what the propeller really pushes this tick
var thrust_dir := Vector3.FORWARD

var _points: Array[Vector3] = []
var _refl: Texture2D
var _last_wy := PackedFloat32Array()
var _wheel: Node3D
var _lever: Node3D
var _drive: Node3D
var _prop: Node3D
var _rest: Dictionary = {}
var _spin := 0.0


func _ready() -> void:
	add_to_group("boats")
	mass = MASS
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = COM
	inertia = Vector3(9000.0, 10000.0, 2600.0)
	can_sleep = false
	continuous_cd = true
	linear_damp = 0.02
	angular_damp = 0.05
	var pm := PhysicsMaterial.new()
	pm.friction = 0.35
	physics_material_override = pm
	for z in [-3.0, -1.8, -0.5, 0.8, 2.0, 3.2]:
		for x in [-0.85, 0.0, 0.85]:
			var y := 0.0 if x == 0.0 else 0.2
			if z < -2.5:
				y += 0.3
			elif z < -1.5:
				y += 0.06
			_points.append(Vector3(x, y, z))
	_build_hull_shape()
	var ps := load(MODEL) as PackedScene
	if ps == null:
		push_warning("NavyBoat: model not found: " + MODEL)
		return
	model = ps.instantiate()
	add_child(model)
	_wheel = model.find_child("SteeringWheel", true, false)
	_lever = model.find_child("ThrottleLever", true, false)
	_drive = model.find_child("DriveSteer", true, false)
	_prop = model.find_child("Propeller", true, false)
	for n in [_wheel, _lever, _drive, _prop]:
		if n != null:
			_rest[n] = (n as Node3D).basis
	seat = BoatSeat.new()
	seat.name = "Seat"
	seat.boat = self
	add_child(seat)
	var wake := BoatWake.new()
	wake.name = "Wake"
	wake.boat = self
	add_child(wake)


func _build_hull_shape() -> void:
	var pts := PackedVector3Array()
	for s in [-1.0, 1.0]:
		pts.append(Vector3(s * 1.3, 0.55, 3.6))
		pts.append(Vector3(s * 1.3, 1.1, 3.6))
		pts.append(Vector3(s * 1.3, 0.55, -1.5))
		pts.append(Vector3(s * 1.25, 1.2, -1.5))
		pts.append(Vector3(s * 0.8, 0.12, 3.3))
		pts.append(Vector3(s * 0.7, 0.18, -2.0))
	pts.append_array([Vector3(0, 0.0, 3.2), Vector3(0, 0.02, -2.0), Vector3(0, 0.7, -3.85), Vector3(0, 1.4, -3.7)])
	var shape := ConvexPolygonShape3D.new()
	shape.points = pts
	var cs := CollisionShape3D.new()
	cs.shape = shape
	add_child(cs)


func water_y(at: Vector3) -> float:
	SeaWaves.wake_off = true
	var y := WaterQuery.surface_y(at, false)
	SeaWaves.wake_off = false
	return y


func speed_kmh() -> float:
	return linear_velocity.length() * 3.6


func forward_speed() -> float:
	return linear_velocity.dot(-global_basis.z)


func prop_world() -> Vector3:
	var local := Vector3(0.0, PROP_LOCAL.y, 3.27) + Basis(Vector3.UP, steer_angle) * Vector3(0.0, 0.0, PROP_LOCAL.z - 3.27)
	return global_transform * local


func _physics_process(delta: float) -> void:
	steer_angle = move_toward(steer_angle, clampf(in_steer, -1.0, 1.0) * STEER_MAX, STEER_RATE * delta)
	throttle = move_toward(throttle, clampf(in_throttle, -1.0, 1.0), delta * 1.4)

	var xf := global_transform
	var basis_n := xf.basis.orthonormalized()
	var com := xf * COM
	var in_water := 0
	_last_wy.resize(_points.size())
	pt_data.resize(_points.size() * 5)
	for i in _points.size():
		var p := xf * _points[i]
		var wy := water_y(p)
		pt_data[i * 5] = p.x
		pt_data[i * 5 + 1] = p.y
		pt_data[i * 5 + 2] = p.z
		pt_data[i * 5 + 3] = wy if wy > WaterQuery.NO_WATER * 0.5 else p.y
		pt_data[i * 5 + 4] = 0.0
		if wy <= WaterQuery.NO_WATER * 0.5:
			continue
		var rise := clampf((wy - _last_wy[i]) / delta, -3.0, 3.0) if _last_wy[i] != 0.0 else 0.0
		_last_wy[i] = wy
		var depth := wy - p.y
		if depth <= 0.0:
			continue
		in_water += 1
		var f := WATER_RHO * GRAV * POINT_AREA * minf(depth, POINT_MAX_DEPTH)
		var vy := (linear_velocity + angular_velocity.cross(p - com)).y - rise
		f -= vy * HEAVE_DAMP * clampf(depth / 0.25, 0.0, 1.0)
		pt_data[i * 5 + 4] = maxf(f, 0.0)
		apply_force(Vector3.UP * f, p - xf.origin)
	wet = float(in_water) / float(_points.size())
	var w := clampf(wet * 1.6, 0.0, 1.0)

	# hull drag in boat space
	var v := basis_n.inverse() * linear_velocity
	var drag := Vector3(
		-(2400.0 * v.x + 500.0 * v.x * absf(v.x)),
		-(300.0 * v.y),
		-(70.0 * v.z + 22.0 * v.z * absf(v.z))) * w
	apply_force(basis_n * drag, xf.basis * Vector3(0.0, 0.55, 0.75))

	# rotation damping of the water (boat space)
	var av := basis_n.inverse() * angular_velocity
	apply_torque(basis_n * Vector3(-av.x * 14000.0, -av.y * 17000.0, -av.z * 5200.0) * w)
	# bow rises when planing
	var vf := -v.z
	if vf > 3.0:
		var lift := minf((vf - 3.0) * (vf - 3.0) * 20.0, 6000.0)
		apply_force(basis_n.y * lift * w, xf.basis * Vector3(0.0, 0.3, -0.9))
		for i in _points.size():          # that lift presses the water under the front of the hull
			if _points[i].z < -1.0 and pt_data[i * 5 + 4] > 0.0:
				pt_data[i * 5 + 4] += lift * w / 6.0

	# outboard: push + rudder effect, only with the propeller under water
	var pw := prop_world()
	var pwy := water_y(pw)
	var pd := -1.0 if pwy <= WaterQuery.NO_WATER * 0.5 else pwy - pw.y
	prop_immersion = clampf((pd + 0.1) / 0.3, 0.0, 1.0)
	var rpm_target := absf(throttle) * lerpf(1.25, 1.0, prop_immersion)   # revs up when the prop is out of the water
	rpm = lerpf(rpm, rpm_target, 1.0 - exp(-delta * 4.0))
	thrust_now = 0.0
	if prop_immersion > 0.0:
		var dir := basis_n * (Basis(Vector3.UP, steer_angle) * Vector3.FORWARD)
		var push := throttle * THRUST_MAX * (1.0 if throttle >= 0.0 else REVERSE_FRAC)
		var rudder := basis_n.x * (-vf * sin(steer_angle) * 650.0)
		apply_force((dir * push + rudder) * prop_immersion, pw - xf.origin)
		thrust_now = push * prop_immersion
		thrust_dir = dir

	# never stays upside down
	if basis_n.y.y < 0.25:
		var axis := basis_n.y.cross(Vector3.UP)
		if axis.length() < 0.05:
			axis = basis_n.z
		apply_torque(axis.normalized() * 30000.0 - angular_velocity * 6000.0)


## Hands the baked reflection to the sea materials.
func _feed_reflection() -> void:
	var sc := get_tree().get_first_node_in_group("sea_controller")
	if sc == null:
		return
	var m: ShaderMaterial = sc.get("_mat")
	if m == null:
		return
	if _refl == null and ResourceLoader.exists(REFL):
		_refl = load(REFL)
	m.set_shader_parameter("refl_tex", _refl)
	m.set_shader_parameter("refl_on", _refl != null and not SeaReflection.active)
	m.set_shader_parameter("refl_inv", Projection(get_global_transform_interpolated().affine_inverse()))


func _process(delta: float) -> void:
	_feed_reflection()
	var s := steer_angle / STEER_MAX
	if _wheel != null:
		_wheel.basis = (_rest[_wheel] as Basis) * Basis(Vector3.BACK, -s * 2.4)
	if _lever != null:
		_lever.basis = (_rest[_lever] as Basis) * Basis(Vector3.RIGHT, -throttle * 0.7)
	if _drive != null:
		_drive.basis = (_rest[_drive] as Basis) * Basis(Vector3.UP, steer_angle)
	if _prop != null:
		_spin = fposmod(_spin + signf(throttle) * rpm * 45.0 * delta, TAU)
		_prop.basis = (_rest[_prop] as Basis) * Basis(Vector3.BACK, _spin)


## Grip of the two hands on the wheel (world), they turn with the wheel but never cross over.
func wheel_grip(side: float) -> Vector3:
	if _wheel == null:
		return global_transform * Vector3(side * 0.16, 1.55, 0.76)
	var turn := clampf(-steer_angle / STEER_MAX * 2.4, -0.9, 0.9)
	var parent := (_wheel.get_parent() as Node3D).global_transform
	var rest := Transform3D(_rest[_wheel] as Basis, _wheel.position)
	return parent * rest * (Basis(Vector3.BACK, turn) * Vector3(side * 0.165, 0.0, 0.02))


func lever_grip() -> Vector3:
	if _lever == null:
		return global_transform * Vector3(0.48, 1.52, 0.57)
	return _lever.global_transform * Vector3(0.0, 0.2, 0.0)
