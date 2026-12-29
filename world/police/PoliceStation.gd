class_name PoliceStation
extends Node3D
## Police section 9: the police station building (assets/map/indian_bike_driving_3d_police_station.glb) in the city.
## The glb is a Sketchfab export (1/100 size), so it is SCALED BY ITS OWN BOUNDS to fit FIT_W x FIT_D m.
## The model's own parking compound (a ~49 x 49 m floor + 2.4 m fence) is HIDDEN: it was bigger than the block and hung over the sea.
## Instead the station builds its own small YARD (floor + fence + a gate) on the ENTRANCE side (+X of the station), all SOLID.
## The whole thing is kept inside the city slab (MapBuilder.CITY_MIN / CITY_MAX): if it would stick out it is shifted in, and every
## spawn spot (cars, cops) is checked to be on the slab, so nobody is ever spawned in the sea.
## Built by world/city2/NewCity.gd (child of CityRoot). Group "police_station": PoliceDirector asks it for spawn spots.

const MapBuilderRef = preload("res://world/MapBuilder.gd")

const GLB := "res://assets/map/indian_bike_driving_3d_police_station.glb"
const FIT_W: float = 26.0
const FIT_D: float = 14.0
const BODY_NODE := "Police_Station_mesh"
const YARD_LEN: float = 21.0          # m, from the building's entrance side outwards (+X of the station)
const YARD_HALF_W: float = 7.5        # m, half width of the yard (z)
const FENCE_H: float = 2.2
const FENCE_T: float = 0.25
const GATE_W: float = 9.0             # gap in the fence on the -Z side (towards the street)
const FLOOR_T: float = 0.12
const FLOOR_TOP: float = 0.04       # m: height of the yard floor's top surface (was 0.12: a 12 cm lip at the gate)
const SLAB_MARGIN: float = 3.0        # m: everything stays this far from the edge of the city slab

var center := Vector3.ZERO          # global centre of the building footprint (ground level)
var half := Vector2(14.0, 8.5)      # half extents of the footprint (x, z)
var _yard_x0: float = 0.0             # local x where the yard starts


static func build(parent: Node, local_pos: Vector3, yaw_deg: float, with_collision: bool) -> PoliceStation:
	var ps := ResourceTrace.load_res(GLB) as PackedScene
	if ps == null:
		push_warning("PoliceStation: glb not found: " + GLB)
		return null
	var st := PoliceStation.new()
	st.name = "PoliceStation"
	parent.add_child(st)
	st.position = local_pos
	st.rotation.y = deg_to_rad(yaw_deg)
	st.add_to_group("police_station")
	st._setup(ps.instantiate() as Node3D, with_collision)
	return st


func _setup(model: Node3D, with_collision: bool) -> void:
	add_child(model)
	var inner := model.find_child("p_int", true, false)   # the interior props: never seen, 25 meshes saved
	if inner != null:
		inner.queue_free()
	var body: Node = model.find_child(BODY_NODE, true, false)
	var box: AABB = _bounds(model, body if body != null else model)
	if box.size.x < 0.001 or box.size.z < 0.001:
		push_warning("PoliceStation: model has no bounds")
		return
	var s: float = minf(FIT_W / box.size.x, FIT_D / box.size.z)
	model.scale = Vector3.ONE * s
	var c: Vector3 = box.get_center()
	model.position = Vector3(-c.x * s, -box.position.y * s, -c.z * s)
	half = Vector2(box.size.x * s * 0.5, box.size.z * s * 0.5)
	# hide the model's own parking compound (49 x 49 m: it covered the roads and hung over the sea) and its lot marks
	for pat in ["parking", "SM_parkinglot*", "park_mark*"]:
		for n in model.find_children(pat, "Node3D", true, false):
			(n as Node3D).visible = false
	_yard_x0 = half.x + 0.3
	if with_collision:
		var sb := StaticBody3D.new()
		var cs := CollisionShape3D.new()
		var bx := BoxShape3D.new()
		var h: float = box.size.y * s
		bx.size = Vector3(half.x * 2.0, h, half.y * 2.0)
		cs.shape = bx
		sb.add_child(cs)
		sb.position = Vector3(0.0, h * 0.5, 0.0)
		add_child(sb)
	_build_yard(with_collision)
	_shift_into_slab()
	center = global_position


# ---------------------------------------------------------------- yard (floor + fence + gate, all solid)

func _build_yard(solid: bool) -> void:
	var yard := Node3D.new()
	yard.name = "Yard"
	add_child(yard)
	var x0: float = _yard_x0
	var x1: float = x0 + YARD_LEN
	var zw: float = YARD_HALF_W
	var floor_mat := StandardMaterial3D.new()
	floor_mat.albedo_color = Color(0.20, 0.21, 0.23)
	floor_mat.roughness = 0.95
	var fence_mat := StandardMaterial3D.new()
	fence_mat.albedo_color = Color(0.36, 0.38, 0.41)
	fence_mat.roughness = 0.8
	_solid_box(yard, Vector3((x0 + x1) * 0.5, FLOOR_TOP - FLOOR_T * 0.5, 0.0), Vector3(YARD_LEN, FLOOR_T, zw * 2.0), floor_mat, solid)   # top only 4 cm above the street: no kerb at the gate for cars / tanks / feet
	# far wall
	_solid_box(yard, Vector3(x1, FENCE_H * 0.5, 0.0), Vector3(FENCE_T, FENCE_H, zw * 2.0 + FENCE_T), fence_mat, solid)
	# +Z side: full wall
	_solid_box(yard, Vector3((x0 + x1) * 0.5, FENCE_H * 0.5, zw), Vector3(YARD_LEN, FENCE_H, FENCE_T), fence_mat, solid)
	# -Z side (towards the street): wall with the gate in the middle
	var gx: float = (x0 + x1) * 0.5
	var left_len: float = (gx - GATE_W * 0.5) - x0
	var right_len: float = x1 - (gx + GATE_W * 0.5)
	_solid_box(yard, Vector3(x0 + left_len * 0.5, FENCE_H * 0.5, -zw), Vector3(left_len, FENCE_H, FENCE_T), fence_mat, solid)
	_solid_box(yard, Vector3(x1 - right_len * 0.5, FENCE_H * 0.5, -zw), Vector3(right_len, FENCE_H, FENCE_T), fence_mat, solid)


func _solid_box(parent: Node3D, pos: Vector3, size: Vector3, mat: Material, solid: bool) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	bm.material = mat
	mi.mesh = bm
	mi.position = pos
	parent.add_child(mi)
	if not solid:
		return
	var sb := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = size
	cs.shape = sh
	sb.add_child(cs)
	sb.position = pos
	parent.add_child(sb)


# ---------------------------------------------------------------- keep everything on the slab

func _city_root() -> Node3D:
	var n: Node = get_parent()
	while n != null:
		if n.name == &"CityRoot":
			return n as Node3D
		n = n.get_parent()
	return null


## Is the global point on the city slab (with SLAB_MARGIN)? Without a CityRoot nothing can be checked, so it is accepted.
func _on_slab(p: Vector3, margin: float = SLAB_MARGIN) -> bool:
	var cr := _city_root()
	if cr == null:
		return true
	var l: Vector3 = p - cr.global_position
	var lim: Rect2 = _slab(cr)
	return l.x >= lim.position.x + margin and l.x <= lim.end.x - margin \
			and l.z >= lim.position.y + margin and l.z <= lim.end.y - margin


## Usable ground in CityRoot space: the whole island of the new city, else the slab of the old one.
func _slab(cr: Node3D) -> Rect2:
	if cr.has_method("is_new_city"):
		return Rect2(-440.0, -327.0, 880.0, 654.0)
	return Rect2(MapBuilderRef.CITY_MIN, MapBuilderRef.CITY_MAX - MapBuilderRef.CITY_MIN)


## If the building + yard stick out of the slab (sea), move the whole station inwards by the overflow.
func _shift_into_slab() -> void:
	var cr := _city_root()
	if cr == null:
		return
	var mn := Vector2(INF, INF)
	var mx := Vector2(-INF, -INF)
	for cx in [-half.x, _yard_x0 + YARD_LEN]:
		for cz in [-YARD_HALF_W, YARD_HALF_W]:
			var g: Vector3 = to_global(Vector3(cx, 0.0, cz)) - cr.global_position
			mn = Vector2(minf(mn.x, g.x), minf(mn.y, g.z))
			mx = Vector2(maxf(mx.x, g.x), maxf(mx.y, g.z))
	var lim: Rect2 = _slab(cr)
	var d := Vector3.ZERO
	if mn.x < lim.position.x + SLAB_MARGIN:
		d.x = lim.position.x + SLAB_MARGIN - mn.x
	elif mx.x > lim.end.x - SLAB_MARGIN:
		d.x = lim.end.x - SLAB_MARGIN - mx.x
	if mn.y < lim.position.y + SLAB_MARGIN:
		d.z = lim.position.y + SLAB_MARGIN - mn.y
	elif mx.y > lim.end.y - SLAB_MARGIN:
		d.z = lim.end.y - SLAB_MARGIN - mx.y
	if d != Vector3.ZERO:
		global_position += d
		push_warning("PoliceStation: moved %s m to stay on the city slab" % str(d))


## AABB of `root`'s meshes in `model`'s local space (before scaling).
func _bounds(model: Node3D, root: Node) -> AABB:
	var inv: Transform3D = model.global_transform.affine_inverse()
	var out := AABB()
	var first: bool = true
	var list: Array = root.find_children("*", "MeshInstance3D", true, false)
	if root is MeshInstance3D:
		list.append(root)
	for mi in list:
		var m := mi as MeshInstance3D
		if m.mesh == null:
			continue
		var a: AABB = (inv * m.global_transform) * m.get_aabb()
		out = a if first else out.merge(a)
		first = false
	return out


## Car spots: {"pos": Vector3 (global), "heading": float (PoliceVehicle heading, front = -Z)}.
## Three spots inside the yard, in front of the gate, cars facing the gate (the -Z side of the station). Only spots on the slab are returned.
func car_spots() -> Array:
	var out: Array = []
	var gx: float = _yard_x0 + YARD_LEN * 0.5
	var fwd: Vector3 = global_transform.basis * Vector3(0.0, 0.0, -1.0)
	fwd.y = 0.0
	fwd = fwd.normalized()
	var heading: float = atan2(-fwd.x, -fwd.z)
	for dx in [-3.2, 0.0, 3.2]:
		var p: Vector3 = to_global(Vector3(gx + dx, 0.0, 2.5))
		p.y = center.y
		if _on_slab(p):
			out.append({"pos": p, "heading": heading})
	return out


## The way out for a car (world x/z): inside the gate -> outside the gate -> the nearest street.
func exit_path() -> PackedVector2Array:
	var out := PackedVector2Array()
	var gx: float = _yard_x0 + YARD_LEN * 0.5
	for z in [-YARD_HALF_W + 2.0, -YARD_HALF_W - 5.0]:
		var p: Vector3 = to_global(Vector3(gx, 0.0, z))
		out.append(Vector2(p.x, p.z))
	var e: Dictionary = PoliceNav.nearest_edge(out[1])
	if int(e["a"]) >= 0 and (e["point"] as Vector2).distance_to(out[1]) < 40.0:
		out.append(e["point"])
	return out


## Cop exits: on the yard floor right in front of the entrance. Only spots on the slab are returned.
func cop_spots() -> Array[Vector3]:
	var out: Array[Vector3] = []
	for dz in [-2.5, 0.0, 2.5]:
		var p: Vector3 = to_global(Vector3(half.x + 1.5, 0.0, dz))
		p.y = center.y
		if _on_slab(p):
			out.append(p)
	return out
