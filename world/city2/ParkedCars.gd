extends Node3D
## Parked cars along the kerbs: decoration only (no AI, no driver, no per-car node), so the streets stop looking empty.
##  - spots come from the lanes of the traffic (TrafficLanes): the kerb side of every lane, away from crossings, bridges and the river banks;
##  - the models are the traffic car models (TrafficCarCatalog), merged into ONE mesh per type (one surface per material);
##  - they are drawn in MultiMeshes per type and 120 m cell, hidden beyond VIS m: only the cars near the player cost anything;
##  - collision: one narrow box per car in ONE static body (narrower than the car so the traffic lane stays free);
##  - the placement is deterministic (fixed seed): every player has the same cars in the same places.
## Created / removed by NpcManager once the city is ready. The models are built one per frame (no hitch).

const _NC = preload("res://world/city2/NewCity.gd")
const GS = preload("res://ui/GameSettings.gd")
const SEED: int = 20261215
const SLOT: float = 6.4          # m of kerb per parked car
const FILL: float = 0.34         # share of the slots that hold a car
const KERB_GAP: float = 0.85     # m between the car's middle and the edge of the asphalt
const START_CUT: float = 7.0     # m after a crossing without cars
const END_CUT: float = 12.0      # m before the stop line (crosswalk) without cars
const RIVER_CLEAR: float = 100.0 # plan units: no cars on the bridges / bank roads
const MAX_SLOPE: float = 0.09
const MAX_NORMAL: int = 130
const MAX_WEAK: int = 60
const CELL: float = 120.0
const VIS_NORMAL: float = 180.0
const VIS_WEAK: float = 110.0
const BOX_W: float = 1.55        # collision width (the lane of the traffic must stay free)

var ground_y: float = 0.02       # CityRoot height + 0.02 (same as TrafficManager), set by NpcManager
var _types: Array = []           # [id, ArrayMesh]
var _next: int = 0


func configure(gy: float) -> void:
	ground_y = gy


func _ready() -> void:
	name = "ParkedCars"
	top_level = true
	global_transform = Transform3D.IDENTITY


func _process(_delta: float) -> void:
	if _next < TrafficCarCatalog.IDS.size():
		var id: String = TrafficCarCatalog.IDS[_next]
		_next += 1
		var m: ArrayMesh = _build_mesh(id)
		if m != null:
			_types.append([id, m])
		return
	set_process(false)
	if not _types.is_empty():
		_place()


func _rel(n: Node, root: Node) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var cur: Node = n
	while cur != null and cur != root:
		if cur is Node3D:
			xf = (cur as Node3D).transform * xf
		cur = cur.get_parent()
	return xf


## One mesh for the whole car (body, glass, wheels in their rest pose), merged by material. Origin = ground centre of the wheelbase, front = -Z.
func _build_mesh(id: String) -> ArrayMesh:
	var info: Dictionary = TrafficCarCatalog.get_info(id)
	if info.is_empty():
		return null
	var ps := load(String(info["model"])) as PackedScene
	if ps == null:
		return null
	var scene := ps.instantiate() as Node3D
	var k: float = TrafficCarModel.scale_of(id)
	var by_mat: Dictionary = {}
	for c in scene.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		if mi.mesh == null:
			continue
		var xf: Transform3D = Transform3D(Basis.from_scale(Vector3.ONE * k), Vector3.ZERO) * _rel(mi, scene)
		for i in mi.mesh.get_surface_count():
			var mat: Material = mi.mesh.surface_get_material(i)
			var mk: Variant = mat if mat != null else "none"
			if not by_mat.has(mk):
				var st := SurfaceTool.new()
				st.begin(Mesh.PRIMITIVE_TRIANGLES)
				st.set_material(mat)
				by_mat[mk] = st
			(by_mat[mk] as SurfaceTool).append_from(mi.mesh, i, xf)
	scene.free()
	if by_mat.is_empty():
		return null
	var out := ArrayMesh.new()
	for mk in by_mat:
		(by_mat[mk] as SurfaceTool).commit(out)
	return out


func _place() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var cap: int = MAX_WEAK if GS.is_weak_gpu() else MAX_NORMAL
	var vis: float = VIS_WEAK if GS.is_weak_gpu() else VIS_NORMAL
	var by_cell: Dictionary = {}
	var body := StaticBody3D.new()
	body.name = "ParkedCarBody"
	add_child(body)
	var count: int = 0
	for ek in TrafficLanes.edge_count():
		var ends: Vector2i = TrafficLanes.edge_ends(ek)
		var w: float = TrafficLanes.edge_width(ends.x, ends.y)
		if w < 9.0:
			continue
		var pa: Vector2 = TrafficLanes.node_pos(ends.x)
		var pb: Vector2 = TrafficLanes.node_pos(ends.y)
		var mid: Vector2 = (pa + pb) * 0.5
		if absf(mid.x / 0.75 - _NC.river_x(mid.y / 0.75)) < RIVER_CLEAR:
			continue
		for side in 2:
			var a: int = ends.x if side == 0 else ends.y
			var b: int = ends.y if side == 0 else ends.x
			var lane: PackedVector2Array = TrafficLanes.lane_points(a, b)
			var s: Vector2 = lane[0]
			var len_m: float = s.distance_to(lane[1])
			if len_m < START_CUT + END_CUT + SLOT:
				continue
			var d: Vector2 = (lane[1] - s) / len_m
			var n := Vector2(-d.y, d.x)                      # right of the driving direction = the kerb side
			var off: float = w * 0.5 - KERB_GAP - w * 0.25   # from the lane line to the middle of the parked car
			for i in int((len_m - START_CUT - END_CUT) / SLOT):
				var r_fill: float = rng.randf()                # every random value is drawn for every slot: same cars on every device
				var r_type: float = rng.randf()
				var r_a: float = rng.randf()
				var r_l: float = rng.randf()
				var r_y: float = rng.randf()
				if count >= cap or r_fill > FILL:
					continue
				var along: float = START_CUT + (float(i) + 0.5) * SLOT + (r_a * 2.0 - 1.0) * 0.4
				var p: Vector2 = s + d * along + n * (off + (r_l * 2.0 - 1.0) * 0.2)
				var yf: float = _NC.road_y(p.x + d.x * 2.0, p.y + d.y * 2.0)
				var yb: float = _NC.road_y(p.x - d.x * 2.0, p.y - d.y * 2.0)
				var slope: float = (yf - yb) / 4.0
				if absf(slope) > MAX_SLOPE:
					continue
				var ti: int = mini(int(r_type * float(_types.size())), _types.size() - 1)
				var yaw: float = atan2(-d.x, -d.y) + (r_y * 2.0 - 1.0) * 0.035
				var wp: Vector2 = NpcPathData.to_world(p)
				var xf := Transform3D(Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, atan(slope)), Vector3(wp.x, ground_y + (yf + yb) * 0.5, wp.y))
				var key := Vector3i(ti, int(floor(wp.x / CELL)), int(floor(wp.y / CELL)))
				if not by_cell.has(key):
					by_cell[key] = []
				(by_cell[key] as Array).append(xf)
				_add_box(body, String(_types[ti][0]), xf)
				count += 1
	for key in by_cell:
		var list: Array = by_cell[key]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _types[key.x][1]
		mm.instance_count = list.size()
		for i in list.size():
			mm.set_instance_transform(i, list[i])
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.visibility_range_end = vis
		mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		if GS.is_weak_gpu():
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mmi)


func _add_box(body: StaticBody3D, id: String, xf: Transform3D) -> void:
	var info: Dictionary = TrafficCarCatalog.get_info(id)
	var k: float = TrafficCarModel.scale_of(id)
	var size: Vector3 = (info["size"] as Vector3) * k
	var shape := BoxShape3D.new()
	shape.size = Vector3(minf(BOX_W, size.x), size.y, size.z)
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.transform = xf * Transform3D(Basis.IDENTITY, (info["box_center"] as Vector3) * k)
	body.add_child(cs)
