extends PanelContainer
## List of the placed objects (search, tap = select and fly to it) and tools for the selection.

const Project = preload("res://world/editor/CityProject.gd")
const Placed = preload("res://world/editor/PlacedAssets.gd")
const Library = preload("res://world/editor/AssetLibrary.gd")
const Pose = preload("res://world/editor/EditorPose.gd")
const History = preload("res://world/editor/EditorHistory.gd")
const MAX_ROWS := 100

var ed
var _search: LineEdit
var _count: LineEdit
var _gap: LineEdit
var _rows: VBoxContainer
var _title: Label


func setup(editor) -> void:
	ed = editor
	visible = false
	var box := VBoxContainer.new()
	box.custom_minimum_size.x = 300.0
	add_child(box)
	var head := HBoxContainer.new()
	box.add_child(head)
	_title = Label.new()
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(_title)
	_button(head, "×", func(): visible = false)
	_search = LineEdit.new()
	_search.placeholder_text = "بحث بالاسم"
	_search.text_changed.connect(func(_t): refresh())
	box.add_child(_search)
	var sc := ScrollContainer.new()
	sc.custom_minimum_size.y = 210.0
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(sc)
	_rows = VBoxContainer.new()
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(_rows)
	var nums := HBoxContainer.new()
	box.add_child(nums)
	_count = _field(nums, "العدد", "5")
	_gap = _field(nums, "المسافة/نصف القطر", "10")
	var tools := HFlowContainer.new()
	box.add_child(tools)
	_button(tools, "صف مكرر", _array.bind(false))
	_button(tools, "دائرة", _array.bind(true))
	_button(tools, "دوران وحجم عشوائي", _randomize)
	_button(tools, "ساوِ الارتفاع", _level)


func _field(parent: Node, text: String, value: String) -> LineEdit:
	var l := Label.new()
	l.text = text
	parent.add_child(l)
	var f := LineEdit.new()
	f.text = value
	f.custom_minimum_size.x = 56.0
	parent.add_child(f)
	return f


func _button(parent: Node, text: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(34, 32)
	b.pressed.connect(action)
	parent.add_child(b)
	return b


func refresh() -> void:
	for c in _rows.get_children():
		_rows.remove_child(c)
		c.queue_free()
	var all := Project.peek(Placed.AREA, Placed.CAT)
	_title.text = "العناصر الموضوعة (%d)" % all.size()
	var want := _search.text.strip_edges().to_lower()
	var shown := 0
	for i in range(all.size() - 1, -1, -1):   # newest first
		var id := int(all[i]["id"])
		var v: Array = all[i]["v"]
		var label := String(Library.find(String(v[0])).get("name", String(v[0]).get_file()))
		if not want.is_empty() and not want in label.to_lower():
			continue
		_button(_rows, "%s  #%d" % [label, id], _pick.bind(id))
		shown += 1
		if shown >= MAX_ROWS:
			break


func _pick(id: int) -> void:
	ed._selected.clear()
	ed._selected["%s/%s/%d" % [Placed.AREA, Placed.CAT, id]] = true
	ed._after_selection()
	ed._focus()


func _assets() -> Array:
	return ed._tools._selection().filter(func(e): return e["cat"] == "assets")


func _array(circle: bool) -> void:
	var list := _assets()
	if list.is_empty():
		ed._say("حدد عنصر أول")
		return
	var n := clampi(_count.text.to_int(), 1, 60)
	var gap := clampf(_gap.text.to_float(), 0.5, 1000.0)
	var side: Vector3 = ed._cam.global_basis.x
	var dir := Vector2(side.x, side.z).normalized()
	var centre: Vector2 = ed._tools._centre(list)
	var values: Array = []
	for k in n:
		for e in list:
			if values.size() >= ed._tools.MAX_PLACE:
				break
			var from := Pose.at("assets", e["v"])
			var turn := TAU * k / n if circle else 0.0
			var to := centre + (from - centre) + Vector2.from_angle(turn) * gap if circle else from + dir * gap * (k + 1)
			var y: float = float(e["v"][2]) + ed._tools.ground(to) - ed._tools.ground(from)
			values.append({"area": e["area"], "cat": "assets", "v": Pose.changed("assets", e["v"], to, turn, 1.0, y)})
	ed._tools._add(values)


func _randomize() -> void:
	var out: Array = []
	for e in _assets():
		var v: Array = e["v"].duplicate(true)
		v[4] = snappedf(randf() * 360.0, 0.1)
		v[5] = clampf(float(v[5]) * randf_range(0.85, 1.15), 0.05, 50.0)
		out.append({"area": e["area"], "cat": "assets", "id": e["id"], "v": v})
	ed._tools._apply(out)


func _level() -> void:
	var list := _assets()
	var out: Array = []
	for e in list:
		var v: Array = e["v"].duplicate(true)
		v[2] = list[0]["v"][2]
		out.append({"area": e["area"], "cat": "assets", "id": e["id"], "v": v})
	ed._tools._apply(out)
