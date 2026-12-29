class_name TrafficCarModel
extends Node3D
## Visual model of one NPC traffic car (task 1). No AI/physics here - just the model, its 4 wheel pivots and a roll/steer API.
## Use: var car := TrafficCarModel.create("sedan"); add_child(car); car.roll(distance_m); car.set_steer(angle_rad)

## NPC cars are drawn and collided 15% bigger than the catalog dimensions, times SIZE_TWEAK per car (visual, collision boxes, wheelbase and wheel radius all follow).
const NPC_CAR_SCALE: float = 1.15

## Extra per-car size tweak on top of NPC_CAR_SCALE: small cars +5%, large cars -5%, mid-size unchanged.
const SIZE_TWEAK: Dictionary = {
	"compact": 1.05, "hatchback": 1.05, "sport": 1.05, "offroad": 1.05,
	"coupe": 1.0, "sedan": 1.0, "wagon": 1.0,
	"minivan": 0.95, "suv": 0.95, "pickup": 0.95,
}

static func scale_of(id: String) -> float:
	return NPC_CAR_SCALE * float(SIZE_TWEAK.get(id, 1.0))

const WHEEL_NAMES: Array[String] = ["Pivot_FL", "Pivot_FR", "Pivot_RL", "Pivot_RR"]

var car_id: String = ""
var info: Dictionary = {}
var wheel_nodes: Dictionary = {}   # "Pivot_FL" -> Node3D
var body_node: Node3D                # the "Body" node (tilted for suspension feel; wheels stay on the ground)
var total_roll: float = 0.0          # sum of all roll() distances / radius (rad), for tests and debug
var _spin: float = 0.0
var _steer: float = 0.0
var _radius: float = 0.3


static func create(id: String) -> TrafficCarModel:
	var inf: Dictionary = TrafficCarCatalog.get_info(id)
	if inf.is_empty():
		push_warning("TrafficCarModel: unknown car id '%s'" % id)
		return null
	inf = _scaled_info(inf, scale_of(id))
	var scene := ResourceTrace.load_res(inf["model"]) as PackedScene
	if scene == null:
		push_warning("TrafficCarModel: cannot load " + String(inf["model"]))
		return null
	var m := TrafficCarModel.new()
	m.name = "TrafficCar_" + id
	m.car_id = id
	m.info = inf
	m._radius = float(inf["wheel_radius"])
	var visual := scene.instantiate() as Node3D
	m.add_child(visual)
	m.scale = Vector3.ONE * scale_of(id)   # origin = ground centre of the wheelbase, so the wheels stay on the road
	m.body_node = visual.find_child("Body", true, false) as Node3D
	for n in WHEEL_NAMES:
		var w := visual.find_child(n, true, false) as Node3D
		if w != null:
			m.wheel_nodes[n] = w
	return m


## Copy of the catalog entry with every length multiplied by NPC_CAR_SCALE (the catalog itself stays untouched).
static func _scaled_info(src: Dictionary, k: float) -> Dictionary:
	var d: Dictionary = src.duplicate(true)
	for key in ["size", "box_center"]:
		if d.has(key):
			d[key] = (d[key] as Vector3) * k
	for key in ["wheelbase", "track", "wheel_radius", "wheel_width"]:
		if d.has(key):
			d[key] = float(d[key]) * k
	if d.has("boxes"):
		var nb: Array = []
		for b in d["boxes"]:
			nb.append([(b[0] as Vector3) * k, (b[1] as Vector3) * k])
		d["boxes"] = nb
	if d.has("wheels"):
		var w: Dictionary = d["wheels"]
		for key in w:
			w[key] = (w[key] as Vector3) * k
	return d


## Rolls all wheels by the travelled distance in metres (negative = reverse).
func roll(distance: float) -> void:
	total_roll += distance / _radius
	_spin = fposmod(_spin - distance / _radius, TAU)
	_apply()


## Front-wheel steering angle in radians (+ = left turn when moving forward -Z).
func set_steer(angle: float) -> void:
	if is_equal_approx(angle, _steer):
		return
	_steer = angle
	_apply()


func _apply() -> void:
	var spin_b := Basis(Vector3.RIGHT, _spin)
	var steer_b := Basis(Vector3.UP, _steer)
	for n in wheel_nodes:
		var w: Node3D = wheel_nodes[n]
		w.basis = (steer_b * spin_b) if n.begins_with("Pivot_F") else spin_b


## Simple box collision matching the body (used by the physics body in task 2).
func make_box_shape() -> BoxShape3D:
	var b := BoxShape3D.new()
	b.size = info["size"]
	return b


## The collision shapes: 3 tight boxes following the car outline. Returns [{"shape": BoxShape3D, "pos": Vector3}, ...].
func make_collision_boxes() -> Array:
	var out: Array = []
	for b in info.get("boxes", []):
		var bs := BoxShape3D.new()
		bs.size = b[1]
		out.append({"shape": bs, "pos": b[0]})
	if out.is_empty():
		out.append({"shape": make_box_shape(), "pos": box_center()})
	return out


func box_center() -> Vector3:
	return info["box_center"]


const TILT_PIVOT := Vector3(0.0, 0.35, 0.0)

## Body pitch (+ = nose up) and roll (+ = right side up) in radians. Only the body moves; the wheels stay planted.
func set_body_tilt(pitch: float, roll_angle: float) -> void:
	if body_node == null:
		return
	var b := Basis.from_euler(Vector3(pitch, 0.0, roll_angle))
	body_node.transform = Transform3D(b, TILT_PIVOT - b * TILT_PIVOT)
