extends Node
## City editor, section 7: draw and edit roads (points and curves, cut, join, roundabout), their width, lanes,
## sidewalks, markings, and how they meet the ground: follow it, level it, bridge or tunnel.

const Roads = preload("res://world/editor/RoadBuilder.gd")
const History = preload("res://world/editor/EditorHistory.gd")
const Project = preload("res://world/editor/CityProject.gd")
const MODES := [["follow", "يتبع الأرض"], ["flatten", "يسوّي الأرض"], ["bridge", "جسر"], ["tunnel", "نفق"]]

var on := false
var panel: PanelContainer
var _ed                       # CityEditor
var _t                        # RivalTerrain
var _roads: Roads
var _draft := Roads.defaults()   # settings of the next road
var _drawing := false
var _points: Array = []
var _tool := ""               # "" = select, "cut", "addpt", "delpt", "round"
var _drag_point := -1
var _drag_v := {}
var _drag_screen := Vector2.ZERO
var _buttons := {}


func setup(editor) -> void:
	_ed = editor
	_t = editor._host
	_roads = _t.get_tree().get_first_node_in_group("editor_roads")
	if _roads == null:
		_roads = Roads.new()
		_roads.setup(_t)
		_t.add_child(_roads)


func build_ui() -> void:
	panel = PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_CENTER_RIGHT)
	panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	panel.offset_right = -90.0
	panel.visible = false
	_ed._root.add_child(panel)
	var grid := GridContainer.new()
	grid.columns = 3
	panel.add_child(grid)
	for b in [["draw", _start], ["done", _finish], ["back", _back], ["mode", _cycle_mode], ["curve", func(): _flip("curve")],
			["lines", func(): _flip("lines")], ["w-", func(): _set_num("w", -1.0, 4.0, 40.0)], ["w+", func(): _set_num("w", 1.0, 4.0, 40.0)],
			["lanes", func(): _cycle("lanes", [1, 2, 4, 6])], ["walk", func(): _cycle("walk", [0.0, 2.0, 3.5])],
			["cross", func(): _flip("cross")], ["lights", func(): _flip("lights")],
			["height", func(): _cycle("height", [4.0, 7.0, 12.0, 20.0])], ["slope", func(): _cycle("slope", [4.0, 8.0, 12.0, 18.0])],
			["cut", func(): _pick_tool("cut")], ["join", _join], ["addpt", func(): _pick_tool("addpt")], ["delpt", func(): _pick_tool("delpt")],
			["round", func(): _pick_tool("round")], ["convert", _convert], ["delete", func(): _ed._delete()]]:
		var button := Button.new()
		button.focus_mode = Control.FOCUS_NONE
		button.custom_minimum_size = Vector2(92, 32)
		button.pressed.connect(b[1])
		grid.add_child(button)
		_buttons[b[0]] = button
	sync()


func toggle() -> void:
	on = not on
	panel.visible = on
	_drawing = false
	_points = []
	_tool = ""
	_ed._ghost_lines = PackedVector3Array()
	_ed._redraw_selection()
	sync()
	if on:
		_ed._say("«رسم» لطريق جديد، أو المس طريق لتعديله")


# ───────────── selection and settings ─────────────
func _chosen(cat := "eroads") -> Array:
	var out: Array = []
	for key in _ed._selected:
		var it: Dictionary = _ed._index.by_key.get(key, {})
		if not it.is_empty() and it["cat"] == cat:
			var i := Project.index_of(it["area"], cat, it["id"])
			if i >= 0:
				out.append({"area": it["area"], "cat": cat, "id": it["id"], "v": Project.items(it["area"], cat)[i]["v"]})
	return out


func _settings() -> Dictionary:
	var list := _chosen()
	return list[0]["v"] if list.size() == 1 and not _drawing else _draft


func sync() -> void:
	if _buttons.is_empty():
		return
	var v := _settings()
	var yes := func(k: String) -> String: return " ✓" if v[k] else ""
	var names := {"draw": "رسم" + (" ✓" if _drawing else ""), "done": "إنهاء", "back": "تراجع نقطة",
		"curve": "منحنى" + yes.call("curve"), "lines": "خطوط" + yes.call("lines"), "cross": "ممرات" + yes.call("cross"),
		"lights": "إشارات" + yes.call("lights"), "w-": "عرض −", "w+": "عرض + (%d)" % int(v["w"]), "lanes": "مسارات %d" % int(v["lanes"]),
		"walk": "رصيف %s م" % str(v["walk"]), "height": "جسر %d م" % int(v["height"]), "slope": "ميلان %d%%" % int(v["slope"]),
		"cut": "قص", "join": "دمج", "addpt": "إضافة نقطة", "delpt": "حذف نقطة", "round": "دوار", "convert": "تعديل طريق أصلي", "delete": "حذف الطريق"}
	for m in MODES:
		if m[0] == v["mode"]:
			names["mode"] = m[1]
	for k in _buttons:
		(_buttons[k] as Button).text = names[k] + (" ✓" if k == _tool else "")
	(_buttons["done"] as Button).disabled = _points.size() < 2
	(_buttons["back"] as Button).disabled = _points.is_empty()
	(_buttons["join"] as Button).disabled = _chosen().size() != 2
	(_buttons["delete"] as Button).disabled = _ed._selected.is_empty()


func _change(key: String, value: Variant) -> void:
	var list := _chosen()
	if _drawing or list.is_empty():
		_draft[key] = value
		_preview()
		sync()
		return
	var out: Array = []
	for e in list:
		var v: Dictionary = e["v"].duplicate(true)
		v[key] = value
		e["v"] = v
		out.append(e)
	_commit(out, [], key in ["mode", "w", "walk", "curve", "height", "slope"])


func _flip(key: String) -> void:
	_change(key, not _settings()[key])


func _set_num(key: String, by: float, low: float, high: float) -> void:
	_change(key, clampf(float(_settings()[key]) + by, low, high))


func _cycle(key: String, values: Array) -> void:
	var now := float(_settings()[key])
	var next: Variant = values[0]
	for x in values:
		if float(x) > now + 0.01:
			next = x
			break
	_change(key, next)


func _cycle_mode() -> void:
	var ids := MODES.map(func(m): return m[0])
	_change("mode", ids[(ids.find(_settings()["mode"]) + 1) % ids.size()])


func _pick_tool(tool_: String) -> void:
	_tool = "" if _tool == tool_ else tool_
	_drawing = false
	_points = []
	sync()
	var hints := {"cut": "المس مكان القص", "addpt": "المس مكان النقطة الجديدة", "delpt": "المس النقطة", "round": "المس مركز الدوار"}
	_ed._say(hints.get(_tool, ""))


# ───────────── making changes ─────────────
## One undo step. changed = [{area, cat, id, v}] ({v} = null removes), added = road values.
## reshape = the ground under these roads is worked again.
func _commit(changed: Array, added: Array, reshape := true) -> void:
	var step: Array = []
	for e in changed:
		var i := Project.index_of(e["area"], e["cat"], e["id"])
		if i < 0:
			continue
		var before = Project.items(e["area"], e["cat"])[i]["v"]
		var after = e["v"]
		if after == null:
			Project.remove_item(e["area"], e["cat"], e["id"])
		else:
			if reshape:
				after["ys"] = _roads.profile(after)
				step.append_array(_shape_ground(after))
			Project.set_item(e["area"], e["cat"], e["id"], after)
		step.append({"area": e["area"], "cat": e["cat"], "id": e["id"], "index": i, "before": before, "after": after})
	for v in added:
		v["ys"] = _roads.profile(v)
		step.append_array(_shape_ground(v))
		var id := Project.add_item(Roads.AREA, Roads.CAT, v)
		step.append({"area": Roads.AREA, "cat": Roads.CAT, "id": id, "index": Project.index_of(Roads.AREA, Roads.CAT, id),
			"before": null, "after": v})
	if not step.is_empty():
		History.push(step)
	_ed._changed()
	sync()


## Levels the ground under a flattening road / opens the mouths of a tunnel. Returns the terrain undo entries.
func _shape_ground(v: Dictionary) -> Array:
	if v["mode"] != "flatten" and v["mode"] != "tunnel":
		return []
	var tunnel: bool = v["mode"] == "tunnel"
	var pts := Roads.path(v)
	var half: float = float(v["w"]) * 0.5 + (0.4 if tunnel else float(v["walk"]) + 1.0)
	var blend := 0.0 if tunnel else 10.0
	var reach := half + blend
	var best := {}   # node -> [distance to the road, road height there]
	for i in pts.size() - 1:
		var a := pts[i]
		var b := pts[i + 1]
		var lo: Vector2i = _t.node_of(a.min(b) - Vector2.ONE * reach)
		var hi: Vector2i = _t.node_of(a.max(b) + Vector2.ONE * reach)
		var ya := _roads.height_of(v, pts, i)
		var yb := _roads.height_of(v, pts, i + 1)
		for gz in range(maxi(lo.y, 2), mini(hi.y + 2, _t.node_max().y)):
			for gx in range(maxi(lo.x, 2), mini(hi.x + 2, _t.node_max().x)):
				var p: Vector2 = _t.node_pos(gx, gz)
				var along := b - a
				var f := clampf((p - a).dot(along) / maxf(along.length_squared(), 0.01), 0.0, 1.0)
				var d := p.distance_to(a + along * f)
				var key := Vector2i(gx, gz)
				if d < reach and (not best.has(key) or d < best[key][0]):
					best[key] = [d, lerpf(ya, yb, f)]
	if best.is_empty():
		return []
	_t.sculpt_begin()
	var sculpt = _ed._sculpt
	var full := false
	for key in best:
		var d: float = best[key][0]
		var road: float = best[key][1]
		var h: float = _t.node_height(key.x, key.y)
		var hole := -1
		if tunnel:
			if h < road - 0.3 or h > road + Roads.CLEAR + 0.8:
				continue
			hole = 1
		if not sculpt._touch(Rect2i(key, Vector2i.ZERO)):
			full = true
			break
		var new_h := h
		if not tunnel:
			new_h = lerpf(road, h, smoothstep(half, reach, d))
		_t.detail.set_node(key.x, key.y, new_h - _t.node_base(key.x, key.y), hole)
	_t.detail.upload(sculpt._stroke.keys())
	var out: Array = sculpt.take_step()
	if full:
		_ed._say("وصلت حد المساحة المنحوتة، ما تسوّى الطريق كامل")
	return out


# ───────────── drawing ─────────────
func _start() -> void:
	_drawing = not _drawing
	_points = []
	_tool = ""
	_ed._selected.clear()
	_ed._after_selection()
	_preview()
	sync()
	if _drawing:
		_ed._say("المس نقاط الطريق ثم «إنهاء»")


func _back() -> void:
	_points.pop_back()
	_preview()
	sync()


func _finish() -> void:
	if _points.size() < 2:
		return
	var v := _draft.duplicate(true)
	v["pts"] = _points.duplicate(true)
	_drawing = false
	_points = []
	_preview()
	_commit([], [v])


## Snaps to the ends / points of the other roads so that they connect.
func _snap(p: Vector2) -> Vector2:
	var best := 8.0
	var out := p
	for e in Project.peek(Roads.AREA, Roads.CAT):
		var pts := Roads.path(e["v"])
		for i in pts.size() - 1:
			var c := Geometry2D.get_closest_point_to_segment(p, pts[i], pts[i + 1])
			var d := c.distance_to(p)
			if i == 0 and pts[0].distance_to(p) < 8.0:
				return pts[0]
			if d < best:
				best = d
				out = c
	return out


func _preview() -> void:
	var out := PackedVector3Array()
	var up := func(p: Vector2, lift: float) -> Vector3: return Vector3(p.x, maxf(_t.height_at(p.x, p.y), 0.0) + lift, p.y)
	var list: Array = []
	if _drawing:
		list = [_points]
	else:
		for e in _chosen():
			list.append(e["v"]["pts"] if _drag_point < 0 else _drag_v["pts"])
	for points in list:
		for i in points.size():
			var p := Vector2(points[i][0], points[i][1])
			out.append_array([up.call(p, 0.3), up.call(p, 5.0), up.call(p + Vector2(-2, 0), 5.0), up.call(p + Vector2(2, 0), 5.0),
				up.call(p + Vector2(0, -2), 5.0), up.call(p + Vector2(0, 2), 5.0)])
		if _drawing or _drag_point >= 0:
			var v := _draft.duplicate()
			v["pts"] = points
			v["curve"] = _draft["curve"] if _drawing else _drag_v["curve"]
			var pts := Roads.path(v)
			for i in pts.size() - 1:
				out.append_array([up.call(pts[i], 1.0), up.call(pts[i + 1], 1.0)])
	_ed._ghost_lines = out
	_ed._redraw_selection()


## Called after the editor's selection changed.
func refresh() -> void:
	if on:
		_preview()
	sync()


# ───────────── input ─────────────
func tap(screen: Vector2) -> bool:
	if not on:
		return false
	var spot = _ed._tools._screen_point(screen, false)
	var key: String = _ed._index.pick(_ed._cam.project_ray_origin(screen), _ed._cam.project_ray_normal(screen))
	if _drawing:
		if spot != null:
			var p := _snap(spot)
			_points.append([snappedf(p.x, 0.01), snappedf(p.y, 0.01)])
			_preview()
			sync()
		return true
	if _tool != "" and spot != null:
		_use_tool(spot)
		return true
	var it: Dictionary = _ed._index.by_key.get(key, {})
	if not _ed._multi:
		_ed._selected.clear()
	if not it.is_empty() and it["cat"] in ["eroads", "roads", "highway"] and not History.deleted_keys().has(key):
		_ed._selected[key] = true
	_ed._after_selection()
	return true


func _use_tool(p: Vector2) -> void:
	if _tool == "round":
		var v := _draft.duplicate(true)
		for k in 17:
			var q := p + Vector2.from_angle(TAU * (k % 16) / 16.0) * 18.0
			v["pts"].append([snappedf(q.x, 0.01), snappedf(q.y, 0.01)])
		v["curve"] = true
		v["walk"] = 0.0
		_tool = ""
		_commit([], [v])
		return
	var list := _chosen()
	if list.size() != 1:
		_ed._say("حدد طريق واحد أولاً")
		return
	var e: Dictionary = list[0]
	var v: Dictionary = e["v"].duplicate(true)
	var pts: Array = v["pts"]
	var seg := 0      # nearest control segment
	var near := 1e9
	var foot := p
	for i in pts.size() - 1:
		var c := Geometry2D.get_closest_point_to_segment(p, Vector2(pts[i][0], pts[i][1]), Vector2(pts[i + 1][0], pts[i + 1][1]))
		if c.distance_to(p) < near:
			near = c.distance_to(p)
			seg = i
			foot = c
	if _tool == "addpt":
		pts.insert(seg + 1, [p.x, p.y])
	elif _tool == "delpt":
		var i := seg if Vector2(pts[seg][0], pts[seg][1]).distance_to(p) < Vector2(pts[seg + 1][0], pts[seg + 1][1]).distance_to(p) else seg + 1
		if pts.size() <= 2:
			return
		pts.remove_at(i)
	elif _tool == "cut":
		var second := v.duplicate(true)
		var a: Array = pts.slice(0, seg + 1)
		var b: Array = pts.slice(seg + 1)
		var gap := (Vector2(pts[seg + 1][0], pts[seg + 1][1]) - Vector2(pts[seg][0], pts[seg][1])).normalized() * (float(v["w"]) * 0.7)
		a.append([foot.x - gap.x, foot.y - gap.y])
		b.push_front([foot.x + gap.x, foot.y + gap.y])
		v["pts"] = a
		second["pts"] = b
		e["v"] = v
		_tool = ""
		_commit([e], [second])
		return
	e["v"] = v
	_commit([e], [])


func _join() -> void:
	var list := _chosen()
	if list.size() != 2:
		return
	var v: Dictionary = list[0]["v"].duplicate(true)
	var a: Array = v["pts"].duplicate(true)
	var b: Array = list[1]["v"]["pts"].duplicate(true)
	var dist := func(p: Array, q: Array) -> float: return Vector2(p[0], p[1]).distance_to(Vector2(q[0], q[1]))
	var ends := [dist.call(a[-1], b[0]), dist.call(a[-1], b[-1]), dist.call(a[0], b[0]), dist.call(a[0], b[-1])]
	var best := ends.find(ends.min())
	if best >= 2:
		a.reverse()
	if best % 2 == 1:
		b.reverse()
	if ends[best] < 0.5:
		b.pop_front()
	v["pts"] = a + b
	list[0]["v"] = v
	list[1]["v"] = null
	_ed._selected.clear()
	_commit(list, [])


## An original city road becomes an editable one (the original is removed; it disappears when the map is entered again).
func _convert() -> void:
	var list := _chosen("roads") + _chosen("highway")
	if list.is_empty():
		_ed._say("حدد طريق أصلي أولاً")
		return
	list = list.filter(func(e): return _ed._index._relief.get(e["area"], false))
	if list.is_empty():
		_ed._say("طرق المناطق المستوية (فوق الرصيف) ما تتحول، ارسم فوقها طريق جديد")
		return
	var added: Array = []
	for e in list:
		var old: Array = e["v"]
		var v := Roads.defaults()
		v["w"] = float(old[0])
		v["curve"] = false
		for p in old[1]:
			v["pts"].append([p[0], p[1]])
		added.append(v)
		e["v"] = null
	_ed._selected.clear()
	_commit(list, added)


## A drag that starts on a point of the selected road moves that point.
func drag_begin(screen: Vector2) -> bool:
	if not on or _drawing or _tool != "":
		return false
	var list := _chosen()
	if list.size() != 1:
		return false
	var pts: Array = list[0]["v"]["pts"]
	for i in pts.size():
		var p := Vector2(pts[i][0], pts[i][1])
		var world := Vector3(p.x, maxf(_t.height_at(p.x, p.y), 0.0) + 5.0, p.y)
		if not _ed._cam.is_position_behind(world) and _ed._cam.unproject_position(world).distance_to(screen) < 36.0:
			_drag_point = i
			_drag_screen = screen
			_drag_v = list[0]["v"].duplicate(true)
			return true
	return false


## The point moves as far as the finger moved on the ground (its handle stands above it).
func drag_to(screen: Vector2) -> void:
	if _drag_point < 0 or screen.distance_to(_drag_screen) < 8.0:
		return
	var from = _ed._tools._screen_point(_drag_screen, false)
	var to = _ed._tools._screen_point(screen, false)
	var list := _chosen()
	if from == null or to == null or list.size() != 1:
		return
	var old: Array = list[0]["v"]["pts"][_drag_point]
	var p: Vector2 = Vector2(old[0], old[1]) + (to - from)
	_drag_v["pts"][_drag_point] = [snappedf(p.x, 0.01), snappedf(p.y, 0.01)]
	_preview()


func drag_end(screen: Vector2) -> void:
	drag_to(screen)
	var list := _chosen()
	_drag_point = -1
	if list.size() == 1 and list[0]["v"]["pts"] != _drag_v["pts"]:
		list[0]["v"] = _drag_v
		_commit(list, [])
	else:
		_preview()
