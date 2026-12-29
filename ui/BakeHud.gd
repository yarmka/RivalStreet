extends CanvasLayer
## شريط الخبز أعلى الشاشة: للمطور (اللاعب yarm) فقط. اضغط الشريط للتفاصيل، واضغط × للإخفاء.

const PP = preload("res://ui/PlayerProfile.gd")
const BakeStatus = preload("res://boot/BakeStatus.gd")
const MARKS := {"wait": "⏳", "run": "🔄", "done": "✅", "live": "⚠️", "fail": "❌", "skip": "➖"}

var _box: PanelContainer
var _head: Label
var _close: Label
var _bar: ProgressBar
var _list: Label
var _t := 0.0


static func ensure(tree: SceneTree) -> void:
	if not PP.is_dev():
		return
	var old: Node = tree.root.get_node_or_null("BakeHud")
	if old != null:
		old.visible = true
		return
	var hud: CanvasLayer = load("res://ui/BakeHud.gd").new()
	hud.name = "BakeHud"
	tree.root.add_child(hud)


func _ready() -> void:
	layer = 128
	process_mode = Node.PROCESS_MODE_ALWAYS
	_box = PanelContainer.new()
	_box.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_box.offset_top = 4.0
	_box.custom_minimum_size.x = 360.0
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_box)
	var v := VBoxContainer.new()
	_box.add_child(v)
	var row := HBoxContainer.new()
	v.add_child(row)
	_head = Label.new()
	_head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_head.add_theme_font_size_override("font_size", 13)
	row.add_child(_head)
	_close = Label.new()
	_close.text = "  ×  "
	row.add_child(_close)
	_bar = ProgressBar.new()
	_bar.show_percentage = false
	_bar.custom_minimum_size.y = 6.0
	v.add_child(_bar)
	_list = Label.new()
	_list.add_theme_font_size_override("font_size", 12)
	_list.visible = false
	v.add_child(_list)
	_refresh()


func _process(delta: float) -> void:
	_t += delta
	if _t >= 0.3:
		_t = 0.0
		_refresh()


func _refresh() -> void:
	var total := 0
	var finished := 0
	var fails := 0
	var lines := PackedStringArray()
	for it in BakeStatus.ITEMS:
		var id: String = it[0]
		var st: String = BakeStatus.state(id)
		var note: String = BakeStatus.note(id)
		if st != "skip":
			total += 1
			if st == "done" or st == "live" or st == "fail":
				finished += 1
		if st == "fail":
			fails += 1
		lines.append("%s %s%s" % [MARKS.get(st, "⏳"), it[1], "" if note == "" else " — " + note])
	_head.text = "الخبز %d/%d%s" % [finished, total, "" if fails == 0 else "  |  فشل %d" % fails]
	_head.modulate = Color(1.0, 0.45, 0.45) if fails > 0 else Color.WHITE
	_bar.max_value = maxi(total, 1)
	_bar.value = finished
	_list.text = "\n".join(lines)
	_box.reset_size()


# emulate_mouse_from_touch مطفي: نقرأ اللمس مباشرة
func _input(event: InputEvent) -> void:
	if not visible:
		return
	var pressed: bool = (event is InputEventScreenTouch or event is InputEventMouseButton) and event.pressed
	if not pressed or not _box.get_global_rect().has_point(event.position):
		return
	if _close.get_global_rect().has_point(event.position):
		visible = false
	else:
		_list.visible = not _list.visible
		_refresh()
	get_viewport().set_input_as_handled()
