extends PanelContainer
## Godot-like inspector: position / rotation / scale as numbers for the selection.

const Pose = preload("res://world/editor/EditorPose.gd")
const COLORS := [Color(0.96, 0.4, 0.45), Color(0.6, 0.88, 0.15), Color(0.35, 0.65, 1.0)]

var ed
var uniform := true
var _fields := {}
var _title: Label
var _lock: Button


func setup(editor) -> void:
	ed = editor
	set_anchors_preset(Control.PRESET_TOP_RIGHT)
	grow_horizontal = Control.GROW_DIRECTION_BEGIN
	offset_right = -8.0
	offset_top = 108.0
	visible = false
	var box := VBoxContainer.new()
	add_child(box)
	_title = Label.new()
	box.add_child(_title)
	for row in [["p", "الموضع (م)"], ["r", "الدوران (°)"], ["s", "الحجم"]]:
		var l := Label.new()
		l.text = row[1]
		box.add_child(l)
		var line := HBoxContainer.new()
		line.layout_direction = Control.LAYOUT_DIRECTION_LTR
		box.add_child(line)
		for i in 3:
			var axis := Label.new()
			axis.text = "XYZ"[i]
			axis.add_theme_color_override("font_color", COLORS[i])
			line.add_child(axis)
			var f := LineEdit.new()
			f.custom_minimum_size.x = 82.0
			f.select_all_on_focus = true
			var id: String = row[0] + str(i)
			f.text_submitted.connect(func(_t):
				_apply(id)
				f.release_focus())
			f.focus_exited.connect(func(): _apply(id))
			line.add_child(f)
			_fields[id] = f
	_lock = _button(box, "", func():
		uniform = not uniform
		refresh())
	var row2 := HBoxContainer.new()
	box.add_child(row2)
	_button(row2, "على الأرض", ed._tools.drop_to_ground)
	_button(row2, "صفّر الدوران", func(): ed._tools.reset_pose(true))
	_button(row2, "حجم 1", func(): ed._tools.reset_pose(false))


func _button(parent: Node, text: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(action)
	parent.add_child(b)
	return b


func _values(e: Dictionary) -> Dictionary:
	var p: Vector3 = ed._gizmo.origin(e)
	var r := Vector3(0, rad_to_deg(-Pose.yaw(e["cat"], e["v"])), 0)
	var s := Vector3.ONE
	if e["cat"] == "assets":
		var v := Pose.full(e["v"])
		r = Vector3(v[6], v[4], v[7])
		s = Vector3(v[8], v[9], v[10]) * float(v[5])
	return {"p": p, "r": r, "s": s}


func refresh() -> void:
	var list: Array = ed._gizmo.items
	visible = not list.is_empty() and ed._brush() == null
	if not visible:
		return
	var one := list.size() == 1
	_title.text = String(list[0]["v"][0]).get_file().get_basename() if one and list[0]["cat"] == "assets" else "محدد: %d" % list.size()
	_lock.text = "حجم متناسق: %s" % ("نعم" if uniform else "لا")
	var now: Dictionary = _values(list[0]) if one else {"p": ed._gizmo.pivot, "r": Vector3.ZERO, "s": Vector3.ONE}
	for id in _fields:
		var f: LineEdit = _fields[id]
		f.editable = one or id[0] == "p"
		if not f.has_focus():
			f.text = str(snappedf(now[id[0]][int(id[1])], 0.001))
			f.set_meta("shown", f.text)
	reset_size()


func _apply(id: String) -> void:
	var f: LineEdit = _fields[id]
	var list: Array = ed._gizmo.items
	var text := f.text.strip_edges()
	if list.is_empty() or text == f.get_meta("shown", "") or not text.is_valid_float():
		return
	f.set_meta("shown", text)
	var i := int(id[1])
	var x := text.to_float()
	var out: Array = []
	for e in list:
		var v: Array = e["v"].duplicate(true)
		var p: Vector3 = ed._gizmo.origin(e)
		if id[0] == "p":
			p[i] += x - (p[i] if list.size() == 1 else ed._gizmo.pivot[i])
		if e["cat"] == "assets":
			v = Pose.full(v)
			v[1] = p.x
			v[2] = p.y
			v[3] = p.z
			if id[0] == "r":
				v[[6, 4, 7][i]] = x
			elif id[0] == "s":
				x = clampf(x, 0.05, 50.0)
				if uniform:
					var k: float = x / (float(v[5]) * float(v[8 + i]))
					v[5] = clampf(float(v[5]) * k, 0.05, 50.0)
				else:
					v[8 + i] = x / float(v[5])
		else:
			var turn := deg_to_rad(float(_values(e)["r"].y) - x) if id == "r1" else 0.0
			v = Pose.changed(e["cat"], v, Vector2(p.x, p.z), turn, maxf(x, 0.05) if id[0] == "s" else 1.0, NAN)
		out.append({"area": e["area"], "cat": e["cat"], "id": e["id"], "v": v})
	ed._tools._apply(out)
