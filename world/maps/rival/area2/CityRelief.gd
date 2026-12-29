extends RefCounted
## Hills of the city (area 2). Added to the terrain heights at run time, so drawing, collision, height_at and everything
## built from them (streets, sidewalks, buildings, trees, lamps, parked cars) follow. Pure math: the same on every device,
## nothing to sync online and nothing to ship.
## The hills fade to nothing at the city outline: the quays, the airport and the land around keep their old height.
const PLAN := "res://world/maps/rival/area2/plan.json"
const CityProject = preload("res://world/editor/CityProject.gd")
const VERSION := 1          # change it with the shape: the normal map cache is named after it
const EDGE_FLAT := 40.0     # metres inside the outline that stay level
const EDGE_RAMP := 520.0    # ... and the distance over which the hills grow to full height
## [x, z, height, radius (sigma)] in world metres. Slopes stay drivable: most streets are under 11 %, the steepest stretch about 21 %.
const HILLS := [
	[2550.0, -3650.0, 66.0, 330.0],
	[3100.0, -2250.0, 54.0, 320.0],
	[2450.0, -2750.0, 24.0, 300.0],
	[3900.0, -3100.0, 39.0, 280.0],
	[4600.0, -2300.0, 60.0, 350.0],
	[4050.0, -1850.0, 33.0, 280.0],
	[5450.0, -1900.0, 27.0, 280.0],
]


## Extra height at x, z. edges = the outline segments [a, b, a, b, ...].
static func add_at(x: float, z: float, edges: PackedVector2Array) -> float:
	var h := 0.0
	for k: Array in HILLS:
		var dx: float = x - k[0]
		var dz: float = z - k[1]
		var s: float = k[3]
		h += float(k[2]) * exp(-(dx * dx + dz * dz) / (2.0 * s * s))
	h += 1.6 * (sin(x * 0.016 + 1.3) * sin(z * 0.018 + 0.4) + 1.0)   # gentle swell between the hills
	var p := Vector2(x, z)
	var best := 1.0e18
	for i in range(0, edges.size(), 2):
		var a := edges[i]
		var ab := edges[i + 1] - a
		var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 0.001), 0.0, 1.0)
		best = minf(best, p.distance_squared_to(a + ab * t))
	var m := clampf((sqrt(best) - EDGE_FLAT) / EDGE_RAMP, 0.0, 1.0)
	return h * m * m * (3.0 - 2.0 * m)


static func apply(t: Node3D) -> void:
	var plan: Dictionary = CityProject.plan(PLAN)
	if not plan.get("relief", false):
		return
	var px: float = t.PXM
	var x0: float = t._x0
	var z0: float = t._z0
	var w: int = t.TW
	for poly: Array in plan["lands"]:
		var outline := PackedVector2Array()
		var edges := PackedVector2Array()
		var box := Rect2(Vector2(poly[0][0], poly[0][1]), Vector2.ZERO)
		for i in poly.size():
			var a := Vector2(poly[i][0], poly[i][1])
			outline.append(a)
			box = box.expand(a)
			edges.append(a)
			edges.append(Vector2(poly[(i + 1) % poly.size()][0], poly[(i + 1) % poly.size()][1]))
		var i0 := int((box.position.x - x0) / px)
		var i1 := int((box.end.x - x0) / px) + 2
		var j0 := int((box.position.y - z0) / px)
		var j1 := int((box.end.y - z0) / px) + 2
		var rows := []
		rows.resize(j1 - j0)
		var task := WorkerThreadPool.add_group_task(func(r: int) -> void:
			var row := PackedFloat32Array()
			row.resize(i1 - i0)
			var z := z0 + (j0 + r) * px
			for i in i1 - i0:
				var x := x0 + (i0 + i) * px
				if Geometry2D.is_point_in_polygon(Vector2(x, z), outline):
					row[i] = add_at(x, z, edges)
			rows[r] = row, j1 - j0)
		WorkerThreadPool.wait_for_group_task_completion(task)
		var h: PackedFloat32Array = t._h
		for r in j1 - j0:
			var row: PackedFloat32Array = rows[r]
			var at := (j0 + r) * w + i0
			for i in row.size():
				h[at + i] += row[i]
		t._h = h
