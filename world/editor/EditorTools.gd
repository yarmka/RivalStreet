extends Node
## City editor, section 4: place (with a see-through preview), move / turn / scale, copy / paste, snapping,
## repeat along a line or over an area, and templates.
## A "brush" is a group of {area, cat, v}; adding one asset, pasting and templates all place a brush.

const Pose = preload("res://world/editor/EditorPose.gd")
const Placed = preload("res://world/editor/PlacedAssets.gd")
const History = preload("res://world/editor/EditorHistory.gd")
const Project = preload("res://world/editor/CityProject.gd")
const AssetBrowser = preload("res://world/editor/AssetBrowser.gd")
const GRIDS := [0.0, 1.0, 2.0, 5.0, 10.0]
const ROAD_CATS := ["eroads", "roads", "highway", "taxi"]
const MAX_PLACE := 400

var _ed                    # CityEditor (untyped: its own members are used)
var _placed: Placed
var mode := ""             # "" = select, "place", "move", "line", "area"
var _brush: Array = []
var _ghost: Node3D
var _at := Vector2.ZERO
var _follow := true        # the preview follows the middle of the screen until a tap
var _turn := 0.0
var _scale := 1.0
var _lift := 0.0
var _grid := 0
var _road := false
var _random := false
var _spacing := 8.0
var _first = null          # first tap of a line / area
var _clip: Array = []
var _drag_from := Vector2.ZERO
var _drag: Array = []      # elements being dragged: {e, p, v}
var _shown := {}           # button id -> Button
var _browser: PanelContainer
var _numbers: PanelContainer
var _fields := {}
var _templates: PanelContainer


func setup(editor) -> void:
	_ed = editor
	_placed = editor._host.get_tree().get_first_node_in_group("placed_assets")
	if _placed == null:
		_placed = Placed.new()
		editor._host.add_child(_placed)


func build_ui() -> void:
	for b in [["add", "+ إضافة", _open_browser], ["dup", "تكرار (Ctrl+D)", duplicate_selection], ["copy", "نسخ", _copy], ["paste", "لصق", _paste],
			["ok", "ثبّت", place], ["cancel", "إلغاء الوضع", cancel],
			["nums", "أرقام", _toggle_numbers], ["grid", "", _cycle_grid], ["road", "", _toggle_road],
			["line", "توزيع خط", func(): _start_spread("line")], ["area", "توزيع مساحة", func(): _start_spread("area")],
			["random", "", _toggle_random], ["save", "حفظ قالب", _save_template], ["templates", "القوالب", _open_templates]]:
		_ed._button(b[0], b[1], b[2])
		_shown[b[0]] = _ed._buttons[b[0]]
	_browser = AssetBrowser.new()
	_browser.picking = true
	_browser.setup(_ed._host)
	_browser.picked.connect(_pick_asset)
	_ed._root.add_child(_browser)
	_browser.offset_top = 100.0
	_build_numbers()
	_templates = PanelContainer.new()
	_templates.set_anchors_preset(Control.PRESET_CENTER)
	_templates.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_templates.grow_vertical = Control.GROW_DIRECTION_BOTH
	_templates.custom_minimum_size.x = 320.0
	_templates.visible = false
	_ed._root.add_child(_templates)
	sync()


## The panel under the point.
func panel_at(at: Vector2) -> Control:
	for p in [_ed._studio, _ed._outliner, _ed._inspector, _browser, _numbers, _templates, _ed._sculpt.panel, _ed._paint.panel, _ed._bld.panel, _ed._roads.panel]:
		if p != null and p.visible and p.get_global_rect().has_point(at):
			return p
	return null


func sync() -> void:
	if _shown.is_empty():
		return
	var sel: bool = not _ed._selected.is_empty()
	var placing := mode in ["place", "line", "area"]
	for id in ["ok", "cancel"]:
		_shown[id].visible = placing or (id == "cancel" and mode == "move")
	_shown["ok"].visible = mode == "place"
	_shown["nums"].visible = placing
	for id in ["dup", "copy", "save"]:
		_shown[id].visible = sel and not placing
	for id in ["line", "area"]:
		_shown[id].visible = placing
	_shown["random"].visible = placing
	_shown["paste"].visible = not _clip.is_empty() and not placing
	_shown["grid"].text = "الشبكة: %s" % ("بدون" if _grid == 0 else "%d م" % int(GRIDS[_grid]))
	_shown["road"].text = "التصاق بالطريق ✓" if _road else "التصاق بالطريق"
	_shown["random"].text = "عشوائي ✓" if _random else "عشوائي"


# ───────────── ground and snapping ─────────────
func _ray(from: Vector3, to: Vector3) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.exclude = _placed.bodies()
	return _ed._host.get_world_3d().direct_space_state.intersect_ray(q)


## Ground under p: the terrain, or a road / deck lying just above it.
func ground(p: Vector2) -> float:
	var h: float = maxf(_ed._host.height_at(p.x, p.y), 0.0)
	var hit := _ray(Vector3(p.x, h + 4.0, p.y), Vector3(p.x, h - 1.0, p.y))
	return maxf(h, hit["position"].y) if not hit.is_empty() else h


## The ground point under a screen point, null when looking at the sky.
func _screen_point(screen: Vector2, on_objects := true):
	var from: Vector3 = _ed._cam.project_ray_origin(screen)
	var dir: Vector3 = _ed._cam.project_ray_normal(screen)
	var t := 0.0
	var step := 1.0
	while t < 8000.0:
		var p := from + dir * (t + step)
		if p.y <= maxf(_ed._host.height_at(p.x, p.z), 0.0):
			var lo := t
			var hi := t + step
			for i in 16:
				var m := (lo + hi) * 0.5
				var q := from + dir * m
				if q.y <= maxf(_ed._host.height_at(q.x, q.z), 0.0):
					hi = m
				else:
					lo = m
			var hit := _ray(from, from + dir * hi) if on_objects else {}   # something above the terrain (road, deck, roof)
			var end: Vector3 = hit["position"] if not hit.is_empty() else from + dir * hi
			return Vector2(end.x, end.z)
		t += step
		step = minf(step * 1.03, 20.0)
	return null


## p after grid / road snapping; second value = extra turn that lines it up with the road.
func _snap(p: Vector2, angle: float, depth: float) -> Array:
	if GRIDS[_grid] > 0.0:
		p = p.snapped(Vector2.ONE * GRIDS[_grid])
	if not _road:
		return [p, 0.0]
	var best := 30.0
	var out := [p, 0.0]
	for l in _ed._index.lines:
		if not l["cat"] in ROAD_CATS:
			continue
		var pts: PackedVector3Array = l["pts"]
		for i in pts.size() - 1:
			var a := Vector2(pts[i].x, pts[i].z)
			var b := Vector2(pts[i + 1].x, pts[i + 1].z)
			var c := Geometry2D.get_closest_point_to_segment(p, a, b)
			var edge: float = float(l["width"]) * 0.5 + depth * 0.5
			var d := absf(p.distance_to(c) - edge)
			if d < best:
				best = d
				var side := (p - c).normalized() if p.distance_to(c) > 0.01 else (b - a).orthogonal().normalized()
				var turn := wrapf((b - a).angle() - angle, -PI * 0.5, PI * 0.5)
				out = [c + side * edge, turn]
	return out


# ───────────── brush and preview ─────────────
func _element(key: String) -> Dictionary:
	var it: Dictionary = _ed._index.by_key.get(key, {})
	if it.is_empty() or not it["cat"] in Pose.MOVABLE:
		return {}
	var at := Project.index_of(it["area"], it["cat"], it["id"])
	if at < 0:
		return {}
	return {"area": it["area"], "cat": it["cat"], "id": it["id"], "key": key, "v": Project.items(it["area"], it["cat"])[at]["v"]}


func _selection() -> Array:
	var out: Array = []
	for key in _ed._selected:
		var e := _element(key)
		if not e.is_empty():
			out.append(e)
	return out


func _centre(list: Array) -> Vector2:
	var sum := Vector2.ZERO
	for e in list:
		sum += Pose.at(e["cat"], e["v"])
	return sum / maxi(1, list.size())


## Selected elements as a brush: assets keep their height above the ground.
func _capture(list: Array) -> Array:
	var c := _centre(list)
	var out: Array = []
	for e in list:
		var p := Pose.at(e["cat"], e["v"])
		var dy := float(e["v"][2]) - ground(p) if e["cat"] == "assets" else 0.0
		out.append({"area": e["area"], "cat": e["cat"], "v": (e["v"] as Array).duplicate(true), "off": [p.x - c.x, p.y - c.y], "dy": dy})
	return out


## The values of the brush when put at p.
func _stamp(p: Vector2, turn: float) -> Array:
	var out: Array = []
	for b in _brush:
		var q: Vector2 = p + Vector2(b["off"][0], b["off"][1]).rotated(turn) * _scale
		var y := ground(q) + float(b["dy"]) * _scale + _lift if b["cat"] == "assets" else NAN
		out.append({"area": b["area"], "cat": b["cat"], "v": Pose.changed(b["cat"], b["v"], q, turn, _scale, y)})
	return out


func _start(brush: Array) -> void:
	cancel()
	if brush.is_empty():
		_ed._say("ما فيه شيء ينوضع")
		return
	_brush = brush
	mode = "place"
	_ed._selected.clear()
	_ed._after_selection()
	_ghost = Node3D.new()
	_ed._host.add_child(_ghost)
	for b in _brush:
		if b["cat"] == "assets":
			var n := _placed.make(String(b["v"][0]))
			if n != null:
				for c in n.find_children("*", "CollisionObject3D", true, false) + n.find_children("*", "Light3D", true, false):
					c.free()
				for g in n.find_children("*", "GeometryInstance3D", true, false):
					g.transparency = 0.55
				_ghost.add_child(n)
			else:
				_ghost.add_child(Node3D.new())
	_follow = true
	sync()
	_ed._say("المس المكان ثم «ثبّت»")


func cancel() -> void:
	mode = ""
	_brush = []
	_first = null
	_drag = []
	_turn = 0.0
	_scale = 1.0
	_lift = 0.0
	if _ghost != null:
		_ghost.queue_free()
		_ghost = null
	if not _ed._ghost_lines.is_empty():
		_ed._ghost_lines = PackedVector3Array()
		_ed._redraw_selection()
	if not _shown.is_empty():
		sync()


func _process(_delta: float) -> void:
	if not mode in ["place", "line", "area"]:
		return
	if _follow:
		var p = _screen_point(_ed._root.size * 0.5)
		if p != null:
			_at = p
	var depth := 2.0
	if _brush.size() == 1 and _brush[0]["cat"] == "assets":
		depth = _placed.size_of(String(_brush[0]["v"][0])).z * float(_brush[0]["v"][5]) * _scale
	var snap := _snap(_at, Pose.yaw(_brush[0]["cat"], _brush[0]["v"]) + _turn, depth)
	var values := _stamp(snap[0], _turn + float(snap[1]))
	var i := 0
	var pts := PackedVector3Array()
	for e in values:
		if e["cat"] == "assets":
			Placed.pose(_ghost.get_child(i), e["v"])
			i += 1
		_ed._index.preview(e["area"], e["cat"], e["v"], pts)
	if _first != null:
		var a := Vector3(_first.x, ground(_first) + 1.0, _first.y)
		pts.append(a)
		pts.append(a + Vector3.UP * 12.0)
	_ed._ghost_lines = pts
	_ed._redraw_selection()


func place() -> void:
	if mode != "place":
		return
	var snap := _snap(_at, Pose.yaw(_brush[0]["cat"], _brush[0]["v"]) + _turn, 2.0 if _brush.size() > 1 or _brush[0]["cat"] != "assets" else _placed.size_of(String(_brush[0]["v"][0])).z * float(_brush[0]["v"][5]) * _scale)
	_add(_stamp(snap[0], _turn + float(snap[1])))


func _add(values: Array) -> void:
	var step: Array = []
	for e in values:
		var id := Project.add_item(e["area"], e["cat"], e["v"])
		step.append({"area": e["area"], "cat": e["cat"], "id": id, "index": Project.index_of(e["area"], e["cat"], id), "before": null, "after": e["v"]})
	if step.is_empty():
		return
	History.push(step)
	_ed._changed()
	var later := values.any(func(e): return e["cat"] != "assets")
	_ed._say("انضاف %d%s" % [step.size(), "  (تتحدث المدينة بعد لحظة)" if later else ""])


## Applies new values to existing elements as one undo step. list = {area, cat, id, v}
func _apply(list: Array) -> void:
	var step: Array = []
	for e in list:
		var at := Project.index_of(e["area"], e["cat"], e["id"])
		if at < 0:
			continue
		var before = Project.items(e["area"], e["cat"])[at]["v"]
		if before == e["v"]:
			continue
		Project.set_item(e["area"], e["cat"], e["id"], e["v"])
		step.append({"area": e["area"], "cat": e["cat"], "id": e["id"], "index": at, "before": before, "after": e["v"]})
	if step.is_empty():
		return
	History.push(step)
	_ed._changed()
	if list.any(func(e): return e["cat"] != "assets"):
		_ed._say("انحفظ")


## Turn / resize / shift the whole selection around its centre.
func _transform(turn: float, k: float, shift: Vector2, rise: float) -> void:
	var list := _selection()
	var c := _centre(list)
	var out: Array = []
	for e in list:
		var p := Pose.at(e["cat"], e["v"])
		var q: Vector2 = c + (p - c).rotated(turn) * k + shift
		var y := NAN
		if e["cat"] == "assets":
			y = float(e["v"][2]) + rise
			if q.distance_to(p) > 0.001:
				y += ground(q) - ground(p)
		out.append({"area": e["area"], "cat": e["cat"], "id": e["id"], "v": Pose.changed(e["cat"], e["v"], q, turn, k, y)})
	_apply(out)


func _rotate(a: float) -> void:
	if mode in ["place", "line", "area"]:
		_turn += a
	else:
		_transform(a, 1.0, Vector2.ZERO, 0.0)


func _resize(k: float) -> void:
	if mode in ["place", "line", "area"]:
		_scale = clampf(_scale * k, 0.05, 50.0)
	else:
		_transform(0.0, k, Vector2.ZERO, 0.0)


func _raise(m: float) -> void:
	if mode in ["place", "line", "area"]:
		_lift += m
	else:
		_transform(0.0, 1.0, Vector2.ZERO, m)


# ───────────── input from the editor ─────────────
## A tap / click on the world. True = used here.
func tap(screen: Vector2) -> bool:
	if not mode in ["place", "line", "area"]:
		return false
	var p = _screen_point(screen)
	if p == null:
		return true
	_follow = false
	_at = p
	if mode == "line" or mode == "area":
		if _first == null:
			_first = p
			_ed._say("المس النقطة الثانية")
		else:
			_spread(_first, p)
	return true


func hover(screen: Vector2) -> void:
	if mode in ["place", "line", "area"]:
		var p = _screen_point(screen)
		if p != null:
			_follow = false
			_at = p


## Move mode: a drag that starts on a selected element takes the selection with it.
func drag_begin(screen: Vector2) -> bool:
	if mode != "move":
		return false
	var key: String = _ed._index.pick(_ed._cam.project_ray_origin(screen), _ed._cam.project_ray_normal(screen))
	var p = _screen_point(screen)
	if p == null or not _ed._selected.has(key):
		return false
	_drag_from = p
	_drag = _selection()
	return true


func _dragged(screen: Vector2) -> Array:
	var p = _screen_point(screen)
	if p == null:
		return []
	var c := _centre(_drag)
	var shift: Vector2 = p - _drag_from
	if GRIDS[_grid] > 0.0:
		shift = (c + shift).snapped(Vector2.ONE * GRIDS[_grid]) - c
	var turn := 0.0
	if _road and _drag.size() == 1:
		var snap := _snap(c + shift, Pose.yaw(_drag[0]["cat"], _drag[0]["v"]), 2.0)
		shift = snap[0] - c
		turn = snap[1]
	var out: Array = []
	for e in _drag:
		var from := Pose.at(e["cat"], e["v"])
		var y := float(e["v"][2]) + ground(from + shift) - ground(from) if e["cat"] == "assets" else NAN
		out.append({"area": e["area"], "cat": e["cat"], "id": e["id"], "v": Pose.changed(e["cat"], e["v"], from + shift, turn, 1.0, y)})
	return out


func drag_to(screen: Vector2) -> void:
	var pts := PackedVector3Array()
	for e in _dragged(screen):
		_ed._index.preview(e["area"], e["cat"], e["v"], pts)
		if e["cat"] == "assets" and _placed.node_of(e["id"]) != null:
			Placed.pose(_placed.node_of(e["id"]), e["v"])
	_ed._ghost_lines = pts
	_ed._redraw_selection()


func drag_end(screen: Vector2) -> void:
	var out := _dragged(screen)
	_drag = []
	_ed._ghost_lines = PackedVector3Array()
	_apply(out)
	_ed._redraw_selection()


# ───────────── buttons ─────────────
func _open_browser() -> void:
	_templates.visible = false
	_browser.open()


func _pick_asset(id: String) -> void:
	_browser.visible = false
	_start([{"area": Placed.AREA, "cat": "assets", "v": [id, 0.0, 0.0, 0.0, 0.0, 1.0], "off": [0.0, 0.0], "dy": 0.0}])


func _toggle_move() -> void:
	mode = "" if mode == "move" else "move"
	sync()
	if mode == "move":
		_ed._say("اسحب العنصر المحدد")


func _copy() -> void:
	_clip = _capture(_selection())
	sync()
	_ed._say("انتسخ %d" % _clip.size())


func _paste() -> void:
	_start(_clip.duplicate(true))


func _cycle_grid() -> void:
	_grid = (_grid + 1) % GRIDS.size()
	sync()


func _toggle_road() -> void:
	_road = not _road
	sync()


func _toggle_random() -> void:
	_random = not _random
	sync()


func _start_spread(kind: String) -> void:
	mode = "place" if mode == kind else kind
	_first = null
	sync()
	if mode == kind:
		_ed._say("المس النقطة الأولى  (التباعد %.1f م، يتغير من «أرقام»)" % _spacing)


func _spread(a: Vector2, b: Vector2) -> void:
	var spots: Array = []   # [position, turn]
	if mode == "line":
		var along := (b - a).angle() - Pose.yaw(_brush[0]["cat"], _brush[0]["v"])
		for i in mini(int(a.distance_to(b) / _spacing) + 1, MAX_PLACE):
			spots.append([a + (b - a).normalized() * i * _spacing, along + _turn])
	else:
		var r := Rect2(a, b - a).abs()
		for j in int(r.size.y / _spacing) + 1:
			for i in int(r.size.x / _spacing) + 1:
				if spots.size() < MAX_PLACE:
					var jitter := Vector2(randf_range(-0.3, 0.3), randf_range(-0.3, 0.3)) * _spacing if _random else Vector2.ZERO
					spots.append([r.position + Vector2(i, j) * _spacing + jitter, _turn])
	var values: Array = []
	for s in spots:
		if values.size() >= MAX_PLACE:
			break
		values.append_array(_stamp(s[0], float(s[1]) + (randf() * TAU if _random else 0.0)))
	_first = null
	_add(values)


# ───────────── numbers ─────────────
func _build_numbers() -> void:
	_numbers = PanelContainer.new()
	_numbers.set_anchors_preset(Control.PRESET_CENTER_LEFT)
	_numbers.offset_left = 8.0
	_numbers.grow_vertical = Control.GROW_DIRECTION_BOTH
	_numbers.visible = false
	_ed._root.add_child(_numbers)
	var grid := GridContainer.new()
	grid.columns = 2
	_numbers.add_child(grid)
	for f in [["x", "X"], ["z", "Z"], ["h", "الارتفاع عن الأرض"], ["a", "الدوران °"], ["s", "الحجم ×"], ["d", "التباعد م"]]:
		var l := Label.new()
		l.text = f[1]
		grid.add_child(l)
		var e := LineEdit.new()
		e.custom_minimum_size.x = 110.0
		e.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_DEFAULT
		grid.add_child(e)
		_fields[f[0]] = e
	var ok := Button.new()
	ok.text = "طبّق"
	ok.pressed.connect(_apply_numbers)
	grid.add_child(ok)
	var x := Button.new()
	x.text = "إغلاق"
	x.pressed.connect(func(): _numbers.visible = false)
	grid.add_child(x)


func _now() -> Dictionary:
	if mode in ["place", "line", "area"]:
		return {"x": _at.x, "z": _at.y, "h": _lift, "a": rad_to_deg(_turn), "s": _scale, "d": _spacing}
	var list := _selection()
	var c := _centre(list)
	var out := {"x": c.x, "z": c.y, "h": 0.0, "a": 0.0, "s": 1.0, "d": _spacing}
	if list.size() == 1:
		var e: Dictionary = list[0]
		out["a"] = rad_to_deg(Pose.yaw(e["cat"], e["v"]))
		if e["cat"] == "assets":
			out["h"] = float(e["v"][2]) - ground(c)
			out["s"] = float(e["v"][5])
	return out


func _toggle_numbers() -> void:
	_numbers.visible = not _numbers.visible
	if _numbers.visible:
		var now := _now()
		for k in _fields:
			(_fields[k] as LineEdit).text = str(snappedf(now[k], 0.01))


func _apply_numbers() -> void:
	var now := _now()
	var new := {}
	for k in _fields:
		var t: String = (_fields[k] as LineEdit).text.strip_edges()
		new[k] = t.to_float() if t.is_valid_float() else float(now[k])
		if absf(new[k] - float(now[k])) <= 0.006:
			new[k] = float(now[k])   # not typed: the field shows a rounded value
	_spacing = maxf(new["d"], 0.5)
	if mode in ["place", "line", "area"]:
		_follow = false
		_at = Vector2(new["x"], new["z"])
		_lift = new["h"]
		_turn = deg_to_rad(new["a"])
		_scale = clampf(new["s"], 0.05, 50.0)
	else:
		_transform(deg_to_rad(new["a"] - float(now["a"])), maxf(new["s"], 0.05) / float(now["s"]),
				Vector2(new["x"] - float(now["x"]), new["z"] - float(now["z"])), new["h"] - float(now["h"]))


# ───────────── templates ─────────────
func _save_template() -> void:
	var brush := _capture(_selection())
	if brush.is_empty():
		return
	var all := Project.templates()
	var n := 1
	while all.has("قالب %d" % n):
		n += 1
	Project.set_template("قالب %d" % n, brush)
	_ed._say("انحفظ «قالب %d» (%d قطعة)" % [n, brush.size()])


func _open_templates() -> void:
	if _templates.visible:
		_templates.visible = false
		return
	for c in _templates.get_children():
		_templates.remove_child(c)
		c.queue_free()
	var box := VBoxContainer.new()
	_templates.add_child(box)
	var all := Project.templates()
	var label := Label.new()
	label.text = "القوالب" if not all.is_empty() else "ما فيه قوالب. حدد قطع ثم «حفظ قالب»"
	box.add_child(label)
	for name_ in all:
		var row := HBoxContainer.new()
		box.add_child(row)
		var use := Button.new()
		use.text = "%s (%d)" % [name_, (all[name_] as Array).size()]
		use.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		use.pressed.connect(func():
			_templates.visible = false
			_start((all[name_] as Array).duplicate(true)))
		row.add_child(use)
		var del := Button.new()
		del.text = "حذف"
		del.pressed.connect(func():
			Project.set_template(name_, [])
			_templates.visible = false)
		row.add_child(del)
	var x := Button.new()
	x.text = "إغلاق"
	x.pressed.connect(func(): _templates.visible = false)
	box.add_child(x)
	_templates.visible = true


func grid_step() -> float:
	return GRIDS[_grid] if GRIDS[_grid] > 0.0 else 1.0


func duplicate_selection() -> void:
	var step: Array = []
	var keys: Array = []
	for e in _selection():
		var v: Array = e["v"].duplicate(true)
		var id := Project.add_item(e["area"], e["cat"], v)
		step.append({"area": e["area"], "cat": e["cat"], "id": id, "index": Project.index_of(e["area"], e["cat"], id), "before": null, "after": v})
		keys.append("%s/%s/%d" % [e["area"], e["cat"], id])
	if step.is_empty():
		return
	History.push(step)
	_ed._selected.clear()
	_ed._changed()
	for k in keys:
		_ed._selected[k] = true
	_ed._after_selection()
	_ed._say("تكرر %d — اسحبه بالأسهم" % step.size())


func drop_to_ground() -> void:
	var out: Array = []
	for e in _selection():
		if e["cat"] == "assets":
			var v: Array = e["v"].duplicate(true)
			v[2] = snappedf(ground(Vector2(v[1], v[3])), 0.01)
			out.append({"area": e["area"], "cat": e["cat"], "id": e["id"], "v": v})
	_apply(out)


func reset_pose(turning: bool) -> void:
	var out: Array = []
	for e in _selection():
		var v: Array = e["v"].duplicate(true)
		if e["cat"] == "assets":
			v = Pose.full(v)
			for i in ([4, 6, 7] if turning else [5, 8, 9, 10]):
				v[i] = 0.0 if turning else 1.0
		elif turning:
			v = Pose.changed(e["cat"], v, Pose.at(e["cat"], v), -Pose.yaw(e["cat"], v))
		out.append({"area": e["area"], "cat": e["cat"], "id": e["id"], "v": v})
	_apply(out)


func nudge(by: Vector3) -> void:
	var out: Array = []
	for e in _selection():
		var p := Pose.at(e["cat"], e["v"]) + Vector2(by.x, by.z)
		var y := float(e["v"][2]) + by.y if e["cat"] == "assets" else NAN
		out.append({"area": e["area"], "cat": e["cat"], "id": e["id"], "v": Pose.changed(e["cat"], e["v"], p, 0.0, 1.0, y)})
	_apply(out)
