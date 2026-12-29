extends RefCounted
## Godot-like transform gizmo, drawn in screen space: move arrows and planes, curved rotation rings, scale handles.

const Pose = preload("res://world/editor/EditorPose.gd")
const Placed = preload("res://world/editor/PlacedAssets.gd")
const AXES := ["x", "y", "z"]
const COLORS := [Color(0.96, 0.26, 0.32), Color(0.53, 0.84, 0.01), Color(0.16, 0.55, 0.96)]
const HOT := Color(1.0, 0.92, 0.2)
const PX := 110.0      # arrow length on screen
const GRAB := 20.0

var ed
var mode := "move"     # select / move / rotate / scale
var local := false
var snap := false
var items: Array = []  # selected elements {area, cat, id, v}
var pivot := Vector3.ZERO
var active := ""       # dragged handle
var hot := ""          # handle under the mouse
var _start: Array = []
var _out: Array = []
var _pivot0 := Vector3.ZERO
var _t0 := 0.0
var _p0 := Vector3.ZERO
var _angle := 0.0
var _last := 0.0


func refresh() -> void:
	if not active.is_empty():
		return
	items = ed._tools._selection()
	var sum := Vector3.ZERO
	for e in items:
		sum += origin(e)
	pivot = sum / maxi(1, items.size())


func origin(e: Dictionary) -> Vector3:
	if e["cat"] == "assets":
		return Vector3(e["v"][1], e["v"][2], e["v"][3])
	var p: Vector2 = Pose.at(e["cat"], e["v"])
	return Vector3(p.x, ed._tools.ground(p), p.y)


func has_assets_only() -> bool:
	return items.all(func(e): return e["cat"] == "assets")


func basis() -> Basis:
	if (local or mode == "scale") and items.size() == 1:
		var e: Dictionary = items[0]
		if e["cat"] == "assets":
			return Pose.rotation(e["v"])
		return Basis(Vector3.UP, -Pose.yaw(e["cat"], e["v"]))
	return Basis.IDENTITY


func _size() -> float:
	var cam: Camera3D = ed._cam
	var depth := maxf((pivot - cam.global_position).dot(-cam.global_basis.z), 1.0)
	return depth * tan(deg_to_rad(cam.fov * 0.5)) * 2.0 * PX / maxf(ed._root.size.y, 100.0)


func _screen(p: Vector3) -> Vector2:
	return ed._cam.unproject_position(p)


func visible() -> bool:
	return mode != "select" and not items.is_empty() and not ed._cam.is_position_behind(pivot)


## Every handle as {id, color, lines: [polyline], head}.
func _handles() -> Array:
	var out: Array = []
	var b := basis()
	var s := _size()
	var full := has_assets_only()
	if mode == "rotate":
		var view: Vector3 = (ed._cam.global_position - pivot).normalized()
		for i in 3:
			if not full and i != 1:
				continue
			var u: Vector3 = b[(i + 1) % 3]
			var w: Vector3 = b[(i + 2) % 3]
			var parts: Array = []
			var run := PackedVector2Array()
			for k in 65:
				var dir := u * cos(TAU * k / 64.0) + w * sin(TAU * k / 64.0)
				if dir.dot(view) > -0.15 and not ed._cam.is_position_behind(pivot + dir * s):
					run.append(_screen(pivot + dir * s))
				else:
					if run.size() > 1:
						parts.append(run)
					run = PackedVector2Array()
			if run.size() > 1:
				parts.append(run)
			out.append({"id": AXES[i], "color": COLORS[i], "lines": parts})
		return out
	var c := _screen(pivot)
	for i in 3:
		if not full and (i == 1 or mode == "scale"):
			continue
		var tip: Vector3 = pivot + b[i] * s
		if ed._cam.is_position_behind(tip):
			continue
		out.append({"id": AXES[i], "color": COLORS[i], "lines": [PackedVector2Array([c.lerp(_screen(tip), 0.18), _screen(tip)])], "head": _screen(tip)})
	if mode == "move":
		for pair in [["yz", 1, 2, 0], ["xz", 0, 2, 1], ["xy", 0, 1, 2]]:
			if not full and pair[0] != "xz":
				continue
			var quad := PackedVector2Array()
			for q in [[0.3, 0.3], [0.55, 0.3], [0.55, 0.55], [0.3, 0.55], [0.3, 0.3]]:
				quad.append(_screen(pivot + b[pair[1]] * s * q[0] + b[pair[2]] * s * q[1]))
			out.append({"id": pair[0], "color": COLORS[pair[3]], "lines": [quad]})
	out.append({"id": "all", "color": Color.WHITE, "lines": [], "head": c})
	return out


func draw(canvas: Control) -> void:
	if not visible():
		return
	for h in _handles():
		var on: bool = h["id"] == (active if not active.is_empty() else hot)
		var col: Color = HOT if on else h["color"]
		for line in h["lines"]:
			canvas.draw_polyline(line, col, 7.0 if on else 4.5, true)
		if not h.has("head"):
			continue
		var head: Vector2 = h["head"]
		if h["id"] == "all":
			canvas.draw_rect(Rect2(head - Vector2(9, 9), Vector2(18, 18)), col)
		elif mode == "scale":
			canvas.draw_rect(Rect2(head - Vector2(8, 8), Vector2(16, 16)), col)
		else:
			var d: Vector2 = (head - _screen(pivot)).normalized()
			canvas.draw_colored_polygon(PackedVector2Array([head + d * 20.0, head + d.orthogonal() * 9.0, head - d.orthogonal() * 9.0]), col)


func pick(at: Vector2) -> String:
	if not visible():
		return ""
	var best := ""
	var near := GRAB
	for h in _handles():
		if h.has("head") and at.distance_to(h["head"]) < near:
			near = at.distance_to(h["head"])
			best = h["id"]
		for line: PackedVector2Array in h["lines"]:
			for i in line.size() - 1:
				var d := at.distance_to(Geometry2D.get_closest_point_to_segment(at, line[i], line[i + 1]))
				if d < near:
					near = d
					best = h["id"]
	return best


func _axis_t(at: Vector2, a: Vector3) -> float:
	var o: Vector3 = ed._cam.project_ray_origin(at)
	var d: Vector3 = ed._cam.project_ray_normal(at)
	var w := _pivot0 - o
	var b := a.dot(d)
	return (b * d.dot(w) - a.dot(w)) / maxf(1.0 - b * b, 0.0005)


func _plane_point(at: Vector2, n: Vector3) -> Vector3:
	var hit = Plane(n, _pivot0).intersects_ray(ed._cam.project_ray_origin(at), ed._cam.project_ray_normal(at))
	return hit if hit != null else _p0


func _normal(handle: String) -> Vector3:
	var b := basis()
	return b.x if handle == "yz" else (b.z if handle == "xy" else b.y)


func begin(at: Vector2) -> bool:
	var h := pick(at)
	if h.is_empty():
		return false
	active = h
	_start = items.duplicate(true)
	_out = []
	_pivot0 = pivot
	_angle = 0.0
	_last = (at - _screen(pivot)).angle()
	if mode == "scale":
		_t0 = at.distance_to(_screen(pivot)) if h == "all" else _axis_t(at, basis()[AXES.find(h)])
	elif h in AXES:
		_t0 = _axis_t(at, basis()[AXES.find(h)])
	else:
		_p0 = _pivot0
		_p0 = _plane_point(at, _normal(h))
	return true


func _step(value: float, step: float) -> float:
	return snappedf(value, step) if snap or Input.is_key_pressed(KEY_CTRL) else value


func drag(at: Vector2) -> void:
	var b := basis() if _out.is_empty() else _drag_basis
	if _out.is_empty():
		_drag_basis = b
	var move := Vector3.ZERO
	var turn := Basis.IDENTITY
	var angle := 0.0
	var k := Vector3.ONE
	var uniform := 1.0
	var i := AXES.find(active)
	var grid: float = ed._tools.grid_step()
	if mode == "move":
		if i >= 0:
			move = b[i] * _step(_axis_t(at, b[i]) - _t0, grid)
		else:
			var d := _plane_point(at, _normal(active)) - _p0
			move = Vector3(_step(d.x, grid), _step(d.y, grid), _step(d.z, grid))
	elif mode == "rotate":
		var now := (at - _screen(_pivot0)).angle()
		var sign_ := -1.0 if b[i].dot(ed._cam.global_position - _pivot0) > 0.0 else 1.0
		_angle += wrapf(now - _last, -PI, PI) * sign_
		_last = now
		angle = _step(_angle, deg_to_rad(15.0))
		turn = Basis(b[i].normalized(), angle)
	elif mode == "scale":
		var now := at.distance_to(_screen(_pivot0)) if active == "all" else _axis_t(at, b[i])
		var f := clampf(_step(now / (_t0 if absf(_t0) > 0.01 else 0.01), 0.1), 0.05, 50.0)
		if active == "all":
			uniform = f
		else:
			k[i] = f
	_out = []
	for e in _start:
		var o := origin(e)
		var p := _pivot0 + turn * (o - _pivot0) * uniform + move
		if mode == "scale" and i >= 0:
			p = o + b[i] * (o - _pivot0).dot(b[i]) * (k[i] - 1.0)
		var v: Array
		if e["cat"] == "assets":
			if mode == "move" and active == "all":   # free move follows the ground
				p.y += ed._tools.ground(Vector2(p.x, p.z)) - ed._tools.ground(Vector2(o.x, o.z))
			v = Pose.full(e["v"])
			v[1] = snappedf(p.x, 0.01)
			v[2] = snappedf(p.y, 0.01)
			v[3] = snappedf(p.z, 0.01)
			if mode == "rotate":
				var r := (turn * Pose.rotation(e["v"])).orthonormalized().get_euler()
				v[4] = rad_to_deg(r.y)
				v[6] = rad_to_deg(r.x)
				v[7] = rad_to_deg(r.z)
			elif mode == "scale":
				v[5] = clampf(float(v[5]) * uniform, 0.05, 50.0)
				for n in 3:
					v[8 + n] = clampf(float(v[8 + n]) * k[n], 0.05, 50.0)
		else:
			v = Pose.changed(e["cat"], e["v"], Vector2(p.x, p.z), -angle if active == "y" else 0.0, uniform, NAN)
		_out.append({"area": e["area"], "cat": e["cat"], "id": e["id"], "v": v})
	pivot = _pivot0 + move
	_preview(_out)
	var info := "تحريك: %.2f ، %.2f ، %.2f" % [move.x, move.y, move.z]
	if mode == "rotate":
		info = "تدوير %s: %.1f°" % [active.to_upper(), rad_to_deg(angle)]
	elif mode == "scale":
		info = "تحجيم: %.2f" % (uniform if active == "all" else k[i])
	ed._say(info)


var _drag_basis := Basis.IDENTITY


func _preview(list: Array) -> void:
	var pts := PackedVector3Array()
	for e in list:
		if e["cat"] == "assets" and ed._tools._placed.node_of(e["id"]) != null:
			Placed.pose(ed._tools._placed.node_of(e["id"]), e["v"])
		ed._index.preview(e["area"], e["cat"], e["v"], pts)
	ed._ghost_lines = pts
	ed._redraw_selection()


func end() -> void:
	if active.is_empty():
		return
	active = ""
	ed._ghost_lines = PackedVector3Array()
	ed._tools._apply(_out)
	_out = []
	ed._redraw_selection()
	refresh()


func cancel() -> void:
	if active.is_empty():
		return
	active = ""
	_preview(_start)
	ed._ghost_lines = PackedVector3Array()
	ed._redraw_selection()
	_out = []
	refresh()
