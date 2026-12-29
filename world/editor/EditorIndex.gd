extends RefCounted
## City editor, section 3: every element of the city project as a pickable shape (world metres).
## Box = {key, area, cat, id, c: Vector3 centre, half: Vector3, yaw}. Line = the same without half / yaw, with pts and width.
## Painted ground shapes (lawns, paving, beaches ...) are not elements to pick.

const Project = preload("res://world/editor/CityProject.gd")

const NAMES := {"buildings": "مبنى", "models": "مجموعة مباني", "lots": "أرض", "kit": "منشأة مطار", "planes": "طائرة", "cars": "موقف سيارات",
	"trees": "شجرة", "av_trees": "شجرة شارع", "palms": "نخلة", "lamps": "عمود إنارة", "signals": "إشارة", "parked": "سيارة واقفة",
	"containers": "حاويات", "stacks": "رصة حاويات", "gantries": "رافعة ساحة", "ships": "سفينة", "cranes": "رافعة", "tanks": "خزان",
	"special": "مجسم خاص", "roads": "طريق", "taxi": "ممر طائرات", "runways": "مدرج", "decks": "جسر", "highway": "طريق سريع", "assets": "أصل", "eroads": "طريق مرسوم"}
const AREA_NAMES := {"area1": "المطار", "area2": "المدينة", "area3": "الميناء", "area4": "الضواحي"}
const Pose = preload("res://world/editor/EditorPose.gd")
const LINES := ["eroads", "roads", "taxi", "runways", "decks", "highway"]
const KIT_SIZE := {"terminal": Vector3(260, 16, 60), "tower": Vector3(20, 80, 20), "hangars": Vector3(70, 25, 70),
	"tanks": Vector3(40, 20, 40), "firestation": Vector3(50, 15, 40)}

var boxes: Array = []
var lines: Array = []
var by_key := {}

var _host: Node
var _flat := {}   # area -> plan height (areas without relief are level)
var _relief := {}


func build(host: Node) -> void:
	_host = host
	boxes = []
	lines = []
	by_key = {}
	for area in Project.AREAS:
		var plan := Project.plan(Project.PLAN_PATH % area)
		_flat[area] = float(plan.get("y", 14.4))
		_relief[area] = bool(plan.get("relief", false))
		for cat in NAMES:
			for el in Project.items(area, cat):
				_add(area, cat, int(el["id"]), el["v"], float(plan.get("du", 0.0)))


func ground(area: String, x: float, z: float) -> float:
	if _relief.get(area, false) and _host != null:
		return _host.height_at(x, z)
	return _flat.get(area, 14.4)


func _add(area: String, cat: String, id: int, v: Variant, du: float) -> void:
	var item := {"key": "%s/%s/%d" % [area, cat, id], "area": area, "cat": cat, "id": id}
	if cat in LINES:
		_add_line(item, area, cat, v)
		return
	var x := 0.0
	var z := 0.0
	var size := Vector3(2, 2, 2)
	var yaw := 0.0       # radians, the long side's direction in the (x, z) plane
	var base := -1.0e9   # -1e9 = stands on the ground
	match cat:
		"assets":
			var asset_size := Vector3(2, 2, 2)
			var placed = _host.get_tree().get_first_node_in_group("placed_assets") if _host != null else null
			if placed != null:
				asset_size = placed.size_of(String(v[0]))
			var turn := Pose.rotation(v)
			size = asset_size * Pose.scale_of(v)
			item["basis"] = turn
			item["c"] = Vector3(v[1], v[2], v[3]) + turn.y * size.y * 0.5
			item["half"] = size * 0.5
			item["yaw"] = -deg_to_rad(v[4])
			boxes.append(item)
			by_key[item["key"]] = item
			return
		"buildings":
			x = v[0]; z = v[1]; size = Vector3(v[2], v[4], v[3]); yaw = deg_to_rad(v[7])
		"models":
			x = v[0]; z = v[1]; size = Vector3(v[2], 22, v[3]); yaw = deg_to_rad(v[4])
		"lots":
			x = v[0]; z = v[1]; size = Vector3(v[2], 1.0, v[3]); yaw = deg_to_rad(v[4])
		"kit":
			x = v[1][0]; z = v[1][1]; size = KIT_SIZE.get(v[0], Vector3(30, 20, 30)) * float(v[3]); yaw = deg_to_rad(v[2])
		"planes":
			x = v[0][0]; z = v[0][1]; size = Vector3(56, 14, 50); yaw = deg_to_rad(v[1])
		"cars":
			x = v[0][0]; z = v[0][1]; size = Vector3(v[1], 1.8, v[2]); yaw = deg_to_rad(du)
		"trees", "av_trees":
			x = v[0]; z = v[1]; size = Vector3(5, 8, 5)
		"palms":
			x = v[0]; z = v[1]; size = Vector3(4, 11, 4)
		"lamps":
			x = v[0]; z = v[1]; size = Vector3(1.4, 8, 1.4); yaw = v[2]
		"signals":
			x = v[0]; z = v[1]; size = Vector3(1.6, 9.5, 1.6); yaw = v[2]
		"parked":
			x = v[0]; z = v[1]; size = Vector3(4.6, 1.6, 2.0); yaw = v[2]
		"containers":
			x = v[0]; z = v[1]; size = Vector3(12, 2.6 * float(v[2]), 2.6); yaw = deg_to_rad(-12)
		"stacks":
			x = v[0]; z = v[1]; size = Vector3(12.2, 2.62 * float(v[3]), 10.6); yaw = deg_to_rad(v[2])
		"gantries":
			x = v[0]; z = v[1]; size = Vector3(float(v[3]) + 3.0, 22, 12); yaw = deg_to_rad(v[2])
		"ships":
			x = v[0]; z = v[1]; size = Vector3(v[3], 14, maxf(5.0, float(v[3]) * 0.18)); yaw = deg_to_rad(v[2]); base = -2.0
		"cranes":
			x = v[0]; z = v[1]; size = Vector3(30, 38, 16); yaw = deg_to_rad(v[2])
		"tanks":
			x = v[0]; z = v[1]; size = Vector3(30, 20, 90); yaw = deg_to_rad(v[2])
		"special":
			x = v[1]; z = v[2]; size = Vector3(float(v[5]) * 1.8, 16, float(v[5]) * 1.4); yaw = deg_to_rad(v[3])
		_:
			return
	if base < -1.0e8:
		base = ground(area, x, z)
	item["c"] = Vector3(x, base + size.y * 0.5, z)
	item["half"] = size * 0.5
	item["yaw"] = yaw
	boxes.append(item)
	by_key[item["key"]] = item


func _add_line(item: Dictionary, area: String, cat: String, v: Variant) -> void:
	var width := 10.0
	var raw: Array = []
	var heights: Array = []
	if cat == "eroads":
		width = float(v["w"]) + 2.0 * float(v["walk"])
		var dense: PackedVector2Array = preload("res://world/editor/RoadBuilder.gd").path(v)
		var ys: Array = v["ys"]
		for i in dense.size():
			var y: float = float(ys[i]) if ys.size() == dense.size() else maxf(_host.height_at(dense[i].x, dense[i].y), 0.0)
			heights.append(y)
			raw.append([dense[i].x, dense[i].y])
	elif cat == "runways":
		raw = [v[0], v[1]]
		width = v[2]
	else:
		width = v[0]
		raw = v[1]
	var pts := PackedVector3Array()
	for i in raw.size():
		var p: Array = raw[i]
		var y: float = float(p[2]) + _flat[area] if cat == "decks" else (float(heights[i]) if cat == "eroads" else ground(area, p[0], p[1]))
		pts.append(Vector3(p[0], y + 0.6, p[1]))
	if pts.size() < 2:
		return
	item["pts"] = pts
	item["width"] = width
	item["c"] = pts[pts.size() >> 1]
	lines.append(item)
	by_key[item["key"]] = item


## Wire shape of a value that is not in the project (yet), for previews.
func preview(area: String, cat: String, v: Variant, out: PackedVector3Array) -> void:
	_add(area, cat, -1, v, 0.0)
	var key := "%s/%s/-1" % [area, cat]
	if by_key.has(key):
		wire(by_key[key], out)
		by_key.erase(key)
		boxes.pop_back()


## The key of the first element the ray meets ("" = none). Boxes win over lines (roads run under everything).
func pick(from: Vector3, dir: Vector3, reach := 6000.0) -> String:
	var best := ""
	var best_t := reach
	for b in boxes:
		var rel: Vector3 = b["c"] - from
		var along := rel.dot(dir)
		var half: Vector3 = b["half"]
		var radius := half.length()
		if along < -radius or along - radius > best_t or rel.length_squared() - along * along > radius * radius:
			continue
		var t := _ray_box(from, dir, b)
		if t >= 0.0 and t < best_t:
			best_t = t
			best = b["key"]
	if not best.is_empty():
		return best
	var near := reach
	for l in lines:
		var pts: PackedVector3Array = l["pts"]
		var half_w: float = float(l["width"]) * 0.5
		for i in pts.size() - 1:
			var close := Geometry3D.get_closest_points_between_segments(from, from + dir * reach, pts[i], pts[i + 1])
			var t := from.distance_to(close[0])
			if close[0].distance_to(close[1]) <= half_w and t < near:
				near = t
				best = l["key"]
	return best


## Distance along the ray to a box turned by yaw around the vertical, -1 = miss.
func _ray_box(from: Vector3, dir: Vector3, b: Dictionary) -> float:
	var turn: Basis = b.get("basis", Basis(Vector3.UP, -float(b["yaw"])))
	var inv := turn.inverse()
	var o: Vector3 = inv * (from - b["c"])
	var d: Vector3 = inv * dir
	var half: Vector3 = b["half"]
	var box := AABB(-half, half * 2.0)
	if box.has_point(o):
		return -1.0   # the camera is inside it: do not grab it
	var hit = box.intersects_ray(o, d)
	return o.distance_to(hit) if hit != null else -1.0


## Keys whose centre is inside a screen rectangle (nearer than reach).
func in_rect(cam: Camera3D, rect: Rect2, reach := 3000.0) -> Array:
	var out: Array = []
	var eye := cam.global_position
	var r2 := reach * reach
	for list in [boxes, lines]:
		for b in list:
			var c: Vector3 = b["c"]
			if eye.distance_squared_to(c) > r2 or cam.is_position_behind(c):
				continue
			if rect.has_point(cam.unproject_position(c)):
				out.append(b["key"])
	return out


## Wire shape of one element, as line pairs.
func wire(item: Dictionary, out: PackedVector3Array) -> void:
	if item.has("pts"):
		var pts: PackedVector3Array = item["pts"]
		var half_w: float = float(item["width"]) * 0.5
		for i in pts.size() - 1:
			var side := (pts[i + 1] - pts[i]).cross(Vector3.UP).normalized() * half_w
			for s in [-1.0, 1.0]:
				out.append(pts[i] + side * s)
				out.append(pts[i + 1] + side * s)
		return
	var turn: Basis = item.get("basis", Basis(Vector3.UP, -float(item["yaw"])))
	var half: Vector3 = item["half"]
	var c: Vector3 = item["c"]
	var p: Array = []
	for y in [-1.0, 1.0]:
		for q in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
			p.append(c + turn * Vector3(half.x * q.x, half.y * y, half.z * q.y))
	for i in 4:
		for pair in [[i, (i + 1) % 4], [i + 4, (i + 1) % 4 + 4], [i, i + 4]]:
			out.append(p[pair[0]])
			out.append(p[pair[1]])
