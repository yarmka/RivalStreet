extends Node
## City editor, section 8: buildings. A change in the panel goes to the selected buildings (the city's own ones too),
## or to the settings of the next new building when nothing is selected. Also: flatten the ground under them, fill a
## block, and turn a street of the city into a road of the road editor.
## Value: [x, z, width, depth, height, kind, roof, angle, shape, seed, {"style", "wall", "top"}]

const Project = preload("res://world/editor/CityProject.gd")
const History = preload("res://world/editor/EditorHistory.gd")
const RoadBuilder = preload("res://world/editor/RoadBuilder.gd")
const FLOOR := 3.6
const STYLES := [[0, "تلقائي"], [1, "زجاج شريطي"], [2, "شبابيك"], [3, "معدن"], [4, "سادة"], [5, "برج زجاجي"], [6, "شقق ببلكونات"]]
const WALLS := [["", "تلقائي"], ["#d1d1cc", "أبيض"], ["#c2ad8a", "رملي"], ["#85392a", "طوبي"], ["#6b8fad", "أزرق"],
	["#8a8f96", "رمادي"], ["#2f3238", "غامق"], ["#4f7a5b", "أخضر"]]
const ROOFS := [["w", "سطح فاتح"], ["g", "سطح رمادي"], ["d", "سطح غامق"]]
const SHAPES := [["box", "مستطيل"], ["L", "حرف L"], ["U", "حرف U"], ["court", "بفناء"], ["step", "متدرج"], ["cyl", "دائري"], ["house", "بيت"]]
const TOPS := [["", "مسطح"], ["gable", "جملون"], ["pyramid", "هرمي"]]
const DENSITY := [["قليلة", 14.0], ["متوسطة", 8.0], ["عالية", 3.0]]   # gap between buildings, m

var on := false
var panel: PanelContainer
var _ed
var _now := {"w": 18.0, "d": 14.0, "floors": 4, "style": 0, "wall": "", "roof": "g", "shape": "box", "top": ""}
var _density := 1
var _low := 2
var _high := 8
var _mode := ""        # "" / "new" / "fill"
var _first = null
var _buttons := {}


func setup(editor) -> void:
	_ed = editor


func build_ui() -> void:
	panel = PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_CENTER_RIGHT)
	panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	panel.offset_right = -90.0
	panel.visible = false
	_ed._root.add_child(panel)
	var box := VBoxContainer.new()
	panel.add_child(box)
	_buttons["info"] = Label.new()
	box.add_child(_buttons["info"])
	var g := GridContainer.new()
	g.columns = 4
	box.add_child(g)
	for p in [["floors", "طابق", 1.0], ["w", "عرض", 2.0], ["d", "عمق", 2.0]]:
		var key: String = p[0]
		var by: float = p[2]
		_button(g, key + "-", p[1] + " −", func(): _nudge(key, -by))
		_button(g, key + "+", p[1] + " +", func(): _nudge(key, by))
	_button(g, "style", "", func(): _cycle("style", STYLES))
	_button(g, "wall", "", func(): _cycle("wall", WALLS))
	_button(g, "roof", "", func(): _cycle("roof", ROOFS))
	_button(g, "shape", "", func(): _cycle("shape", SHAPES))
	_button(g, "top", "", func(): _cycle("top", TOPS))
	_button(g, "flat", "سوِّ الأرض", _flatten_selected)
	_button(g, "new", "مبنى جديد", func(): _start("new"))
	_button(g, "fill", "تعبئة حي", func(): _start("fill"))
	_button(g, "density", "", func():
		_density = (_density + 1) % DENSITY.size()
		_sync())
	_button(g, "low", "", func():
		_low = _low % 12 + 1
		_high = maxi(_high, _low)
		_sync())
	_button(g, "high", "", func():
		_high = _high + 3 if _high < 40 else _low
		_sync())
	_button(g, "road", "تعديل الطريق", _convert_road)
	_button(g, "live", "", func():
		_ed._live = not _ed._live
		_sync())
	_button(g, "rebuild", "حدّث المدينة", func(): _ed._rebuild(true))
	_sync()


func _button(parent: Node, id: String, text: String, action: Callable) -> void:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(72, 32)
	b.pressed.connect(action)
	parent.add_child(b)
	_buttons[id] = b


func toggle() -> void:
	on = not on
	panel.visible = on
	_mode = ""
	_first = null
	if on:
		refresh()
		_ed._say("حدد مبنى لتعديله، أو «مبنى جديد» / «تعبئة حي»")


func _start(mode: String) -> void:
	_mode = "" if _mode == mode else mode
	_first = null
	_ed._selected.clear()
	_ed._after_selection()
	_sync()
	if _mode == "new":
		_ed._say("المس مكان المبنى")
	elif _mode == "fill":
		_ed._say("المس الركن الأول للحي")


func _name(list: Array, value: Variant) -> String:
	for e in list:
		if e[0] == value:
			return e[1]
	return str(value)


func _sync() -> void:
	_buttons["style"].text = _name(STYLES, _now["style"])
	_buttons["wall"].text = "لون: " + _name(WALLS, _now["wall"])
	_buttons["roof"].text = _name(ROOFS, _now["roof"])
	_buttons["shape"].text = _name(SHAPES, _now["shape"])
	_buttons["top"].text = "سقف " + _name(TOPS, _now["top"])
	_buttons["new"].text = "مبنى جديد" + (" ✓" if _mode == "new" else "")
	_buttons["fill"].text = "تعبئة حي" + (" ✓" if _mode == "fill" else "")
	_buttons["density"].text = "كثافة " + DENSITY[_density][0]
	_buttons["low"].text = "من %d ط" % _low
	_buttons["high"].text = "إلى %d ط" % _high
	_buttons["live"].text = "تحديث تلقائي" + (" ✓" if _ed._live else "")
	_buttons["info"].text = "%s: %d طابق | %d × %d م" % ["المحدد" if not _selected().is_empty() else "الجديد",
			_now["floors"], roundi(_now["w"]), roundi(_now["d"])]
	panel.reset_size()


## Selected items of one category: [{area, cat, id, v}]
func _selected(cat := "buildings") -> Array:
	var out: Array = []
	for key in _ed._selected:
		var it: Dictionary = _ed._index.by_key.get(key, {})
		if it.is_empty() or it["cat"] != cat:
			continue
		var at := Project.index_of(it["area"], cat, it["id"])
		if at >= 0:
			out.append({"area": it["area"], "cat": cat, "id": it["id"], "at": at, "v": Project.items(it["area"], cat)[at]["v"]})
	return out


## The panel shows the first selected building.
func refresh() -> void:
	if not on:
		return
	var list := _selected()
	if not list.is_empty():
		var v: Array = list[0]["v"]
		var opt: Dictionary = v[10] if v.size() > 10 else {}
		_now = {"w": float(v[2]), "d": float(v[3]), "floors": maxi(1, roundi(float(v[4]) / FLOOR)), "style": int(opt.get("style", 0)),
			"wall": String(opt.get("wall", "")), "roof": String(v[6]), "shape": String(v[8]) if v.size() > 8 else "box",
			"top": String(opt.get("top", ""))}
	_sync()


static func _with(v: Array, key: String, value: Variant) -> Array:
	var o: Array = v.duplicate(true)
	while o.size() < 11:
		o.append("box" if o.size() == 8 else (0 if o.size() == 9 else {}))
	match key:
		"w": o[2] = value
		"d": o[3] = value
		"floors": o[4] = snappedf(value * FLOOR, 0.1)
		"roof": o[6] = value
		"shape": o[8] = value
		_: o[10][key] = value
	return o


func _cycle(key: String, list: Array) -> void:
	var at := 0
	for i in list.size():
		if list[i][0] == _now[key]:
			at = i
	_change(key, list[(at + 1) % list.size()][0])


func _nudge(key: String, by: float) -> void:
	if key == "floors":
		_change(key, clampi(_now[key] + int(by), 1, 80))
	else:
		_change(key, clampf(_now[key] + by, 4.0, 250.0))


func _change(key: String, value: Variant) -> void:
	_now[key] = value
	var step: Array = []
	for e in _selected():
		var after := _with(e["v"], key, value)
		Project.set_item(e["area"], e["cat"], e["id"], after)
		step.append({"area": e["area"], "cat": e["cat"], "id": e["id"], "index": e["at"], "before": e["v"], "after": after})
	if not step.is_empty():
		History.push(step)
		_ed._changed()
	_sync()


func _value(p: Vector2, w: float, d: float, floors: int, angle: float) -> Array:
	var v := [snappedf(p.x, 0.1), snappedf(p.y, 0.1), w, d, snappedf(floors * FLOOR, 0.1), "flat" if floors > 3 else "brick",
		_now["roof"], snappedf(angle, 0.1), _now["shape"], randi() % 1000, {"style": _now["style"], "wall": _now["wall"], "top": _now["top"]}]
	return v


## The area of the nearest building owns a new one.
func _area_at(p: Vector2) -> String:
	var best := 1.0e12
	var area := "area2"
	for b in _ed._index.boxes:
		if b["cat"] != "buildings":
			continue
		var d: float = Vector2(b["c"].x, b["c"].z).distance_squared_to(p)
		if d < best:
			best = d
			area = b["area"]
	return area


func _add(values: Array) -> void:
	var step: Array = []
	for e in values:
		var id := Project.add_item(e[0], "buildings", e[1])
		step.append({"area": e[0], "cat": "buildings", "id": id, "index": Project.index_of(e[0], "buildings", id), "before": null, "after": e[1]})
	if step.is_empty():
		_ed._say("ما فيه مكان فاضي هنا")
		return
	History.push(step)
	_ed._changed()
	_ed._say("انضاف %d مبنى" % step.size())


func tap(screen: Vector2) -> bool:
	if not on or _mode.is_empty():
		return false
	var p = _ed._tools._screen_point(screen, false)
	if p == null:
		return true
	if _mode == "new":
		_add([[_area_at(p), _value(p, _now["w"], _now["d"], _now["floors"], 0.0)]])
	elif _first == null:
		_first = p
		_ed._say("المس الركن المقابل")
	else:
		_fill(_first, p)
		_first = null
	return true


## Nearest street direction (radians), 0 when there is none close by.
func _street_angle(p: Vector2) -> float:
	var best := 200.0
	var angle := 0.0
	for l in _ed._index.lines:
		var pts: PackedVector3Array = l["pts"]
		for i in pts.size() - 1:
			var a := Vector2(pts[i].x, pts[i].z)
			var b := Vector2(pts[i + 1].x, pts[i + 1].z)
			var d := p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b))
			if d < best:
				best = d
				angle = (b - a).angle()
	return wrapf(angle, -PI * 0.25, PI * 0.25)


## A free plot: dry, off the roads and clear of the buildings already there.
func _free(p: Vector2, r: float) -> bool:
	if _ed._host.height_at(p.x, p.y) < 1.0:
		return false
	for l in _ed._index.lines:
		var pts: PackedVector3Array = l["pts"]
		for i in pts.size() - 1:
			var c := Geometry2D.get_closest_point_to_segment(p, Vector2(pts[i].x, pts[i].z), Vector2(pts[i + 1].x, pts[i + 1].z))
			if p.distance_to(c) < float(l["width"]) * 0.5 + r:
				return false
	for b in _ed._index.boxes:
		if b["cat"] in ["buildings", "models", "lots", "kit", "assets"]:
			var other := Vector2(b["half"].x, b["half"].z)
			if p.distance_to(Vector2(b["c"].x, b["c"].z)) < minf(other.x, other.y) + r:
				return false
	return true


func _fill(a: Vector2, b: Vector2) -> void:
	var angle := _street_angle((a + b) * 0.5)
	var la := a.rotated(-angle)
	var lb := b.rotated(-angle)
	var lo := la.min(lb)
	var size := (lb - la).abs()
	var gap: float = DENSITY[_density][1]
	var cell := Vector2(float(_now["w"]) + gap, float(_now["d"]) + gap)
	var area := _area_at((a + b) * 0.5)
	var values: Array = []
	for j in int(size.y / cell.y):
		for i in int(size.x / cell.x):
			var p := (lo + Vector2(i + 0.5, j + 0.5) * cell).rotated(angle)
			var w: float = snappedf(float(_now["w"]) * randf_range(0.8, 1.0), 0.5)
			var d: float = snappedf(float(_now["d"]) * randf_range(0.8, 1.0), 0.5)
			if values.size() < 300 and _free(p, minf(w, d) * 0.5):
				values.append([area, _value(p, w, d, randi_range(_low, _high), rad_to_deg(angle))])
	_add(values)


func _flatten_selected() -> void:
	var list := _selected()
	if list.is_empty():
		_ed._say("حدد المباني أولاً")
		return
	var t = _ed._host
	var sculpt = _ed._sculpt
	t.sculpt_begin()
	for e in list:
		var v: Array = e["v"]
		var c := Vector2(v[0], v[1])
		var half := Vector2(v[2], v[3]) * 0.5
		var turn := deg_to_rad(v[7])
		var reach := half.length() + 8.0
		var rect: Rect2i = sculpt._nodes(c - Vector2.ONE * reach, c + Vector2.ONE * reach)
		if rect.size.x <= 0 or rect.size.y <= 0 or not sculpt._touch(rect):
			continue
		var level: float = maxf(t.height_at(c.x, c.y), 0.8)
		for gz in range(rect.position.y, rect.end.y + 1):
			for gx in range(rect.position.x, rect.end.x + 1):
				var q: Vector2 = (t.node_pos(gx, gz) - c).rotated(-turn)
				var out := (q.abs() - half - Vector2.ONE).max(Vector2.ZERO).length()
				if out >= 6.0:
					continue
				var h: float = lerpf(level, t.node_height(gx, gz), smoothstep(0.0, 6.0, out))
				t.detail.set_node(gx, gz, h - t.node_base(gx, gz), -1)
		t.detail.upload(sculpt._stroke.keys())
	var step: Array = sculpt.take_step()
	if not step.is_empty():
		History.push(step)
	_ed._sync_buttons()
	_ed._rebuild(true)
	_ed._say("تسوّت الأرض")


## A street of the original plan becomes a road of the road editor (width, lanes, bridge, tunnel ...).
func _convert_road() -> void:
	var list := _selected("roads")
	if list.is_empty():
		_ed._say("حدد طريقاً من طرق المدينة أولاً")
		return
	var step: Array = []
	for e in list:
		var v: Array = e["v"]
		var road := RoadBuilder.defaults()
		road["pts"] = (v[1] as Array).duplicate(true)
		road["w"] = v[0]
		road["curve"] = false
		var at := Project.index_of(e["area"], "roads", e["id"])
		Project.remove_item(e["area"], "roads", e["id"])
		step.append({"area": e["area"], "cat": "roads", "id": e["id"], "index": at, "before": v, "after": null})
		var id := Project.add_item(RoadBuilder.AREA, RoadBuilder.CAT, road)
		step.append({"area": RoadBuilder.AREA, "cat": RoadBuilder.CAT, "id": id,
				"index": Project.index_of(RoadBuilder.AREA, RoadBuilder.CAT, id), "before": null, "after": road})
	History.push(step)
	_ed._selected.clear()
	_ed._changed()
	_ed._say("صار طريقاً قابلاً للتعديل من «طرق»")
