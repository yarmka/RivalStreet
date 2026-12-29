class_name CarDashboard
extends RefCounted
## SECTION 2 (install): the new instrument cluster (vehicles/dashboard/car_dash.glb, "self-illuminating meter") is a REAL 3D part of every player
## car: it sits behind the steering wheel, faces the driver, moves / shakes / breaks with the car, and the old cluster meshes of the car's own glb
## are removed. SECTION 3: CarDashGauges.gd (child "DashGauges") moves the needles with the car's speed / rpm. SECTION 4: the same script lights the cluster with the car's lights (own copy of the emissive materials per car).
## Positions are in CAR metres (the car node, the same space as the profile "wheel"), measured from each glb's own geometry (see PLACE).
## "hide" = old cluster meshes of that glb (found by node name; a car whose cluster is only a texture on the dash mesh has none: the new
## cluster simply sits in front of it).

const DASH_SCENE := "res://vehicles/dashboard/car_dash.glb"
const GaugesScript := preload("res://vehicles/cabin/CarDashGauges.gd")

# measured on the glb: the dash model's housing is 4.614 wide; its dial faces lie in the plane z = 0.575 and are centred on (12.776, 2.85)
const DASH_W := 4.614
const DASH_CENTER := Vector3(12.776, 2.85, 0.575)

# pos = centre of the dial faces (car metres), w = cluster width (m), hide = old cluster nodes to remove, pitch = tilt (deg, + = face turns up)
const PLACE := {
	"bmw": {"pos": Vector3(0.441, 1.027, 0.722), "w": 0.388, "hide": ["Dashboard_Material #775_0", "Dashboard_Material #1548_0"]},
	"challenger": {"pos": Vector3(0.422, 1.074, 0.744), "w": 0.387, "hide": ["Dashboard_b7ea16", "Dashboard_b66490"]},
	"supra": {"pos": Vector3(0.419, 0.912, 0.170), "w": 0.367, "hide": []},
	"nissan": {"pos": Vector3(0.403, 1.216, 0.989), "w": 0.335, "hide": []},
	"audi": {"pos": Vector3(0.426, 1.016, 0.735), "w": 0.351, "hide": []},
	"m5": {"pos": Vector3(0.442, 1.036, 0.566), "w": 0.403, "pitch": 28.0, "hide": ["Old_Cluster"]},
	"landcruiser": {"pos": Vector3(0.482, 1.445, 0.672), "w": 0.320, "hide": ["polySurface458_Screens_0", "polySurface943_Screens_0", "polySurface944_Screens_0"]},
	"matv": {"pos": Vector3(0.560, 1.520, 1.227), "w": 0.351, "hide": []},
}


## Builds the cluster under `car` and removes the old one from `model`. Returns the cluster root ("Dashboard"), or null when this car has no entry
## or the glb is missing (the car then keeps its old cluster, nothing else changes).
static func attach(car: Node3D, model: Node3D, car_id: String) -> Node3D:
	if car == null or not PLACE.has(car_id):
		return null
	var scene := ResourceTrace.load_res(DASH_SCENE) as PackedScene
	if scene == null:
		push_warning("CarDashboard: model not found: " + DASH_SCENE)
		return null
	var cfg: Dictionary = PLACE[car_id]
	if model != null:
		for nm in (cfg["hide"] as Array):
			var old := model.find_child(String(nm), true, false)
			if old == null:
				print_verbose("CarDashboard: old cluster node not found: ", nm)
				continue
			if old.get_parent() != null:
				old.get_parent().remove_child(old)
			old.queue_free()
	var root := Node3D.new()
	root.name = "Dashboard"
	var k := float(cfg["w"]) / DASH_W
	var pitch := deg_to_rad(float(cfg.get("pitch", 0.0)))
	# the dial faces look to +Z in the glb; the driver is at -Z of the cluster, so turn it half a circle about Y
	var b := Basis(Vector3.UP, PI) * Basis(Vector3.RIGHT, -pitch)
	root.transform = Transform3D(b.scaled(Vector3(k, k, k)), cfg["pos"] as Vector3)
	var inner := scene.instantiate() as Node3D
	inner.name = "DashModel"
	inner.position = -DASH_CENTER   # the middle of the dial faces becomes the origin of the cluster
	root.add_child(inner)
	car.add_child(root)
	for mi in inner.find_children("*", "MeshInstance3D", true, false):
		(mi as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var gauges := GaugesScript.new()
	gauges.name = "DashGauges"
	root.add_child(gauges)
	gauges.setup(car, inner)   # SECTION 3: the needles follow the car
	return root
