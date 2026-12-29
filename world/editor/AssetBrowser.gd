extends PanelContainer
## The asset list of the city editor (section 2). "تجربة" puts one copy in front of the camera: a check only,
## it is not saved (placing and saving is section 4).

signal picked(id: String)

const Library = preload("res://world/editor/AssetLibrary.gd")

var picking := false     # inside the editor: the row button places the asset
var _world: Node3D
var _category := "lights"
var _cats: HFlowContainer
var _rows: VBoxContainer
var _msg: Label
var _spawned: Array[Node3D] = []


func setup(world: Node3D) -> void:
	_world = world


func _ready() -> void:
	set_anchors_preset(Control.PRESET_RIGHT_WIDE)
	offset_left = -330.0
	offset_right = -8.0
	offset_top = 8.0
	offset_bottom = -8.0
	visible = false
	var box := VBoxContainer.new()
	add_child(box)
	var top := HFlowContainer.new()
	box.add_child(top)
	_button(top, "تحديث", func():
		Library.rescan()
		_refresh())
	_button(top, "إضافة من الجهاز", _add_file)
	if not picking:
		_button(top, "امسح التجارب", _clear)
	_button(top, "×", func(): visible = false)
	_msg = Label.new()
	_msg.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_msg)
	var cat_scroll := ScrollContainer.new()
	cat_scroll.custom_minimum_size.y = 108.0
	cat_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(cat_scroll)
	_cats = HFlowContainer.new()
	_cats.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cat_scroll.add_child(_cats)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	_rows = VBoxContainer.new()
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_rows)


func open() -> void:
	visible = true
	Library.rescan()
	_refresh()


func _button(parent: Node, text: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(44, 34)
	b.pressed.connect(action)
	parent.add_child(b)
	return b


func _drop(parent: Node) -> void:
	for c in parent.get_children():
		parent.remove_child(c)
		c.queue_free()


func _refresh() -> void:
	_drop(_cats)
	for c in Library.categories():
		var count: int = Library.entries(c).size()
		var b := _button(_cats, "%s (%d)" % [Library.title_of(c), count], func():
			_category = c
			_refresh.call_deferred())
		b.disabled = c == _category
	_drop(_rows)
	var list: Array = Library.entries(_category)
	if list.is_empty():
		_msg.text = "فارغ. حط الملفات في city_assets/%s" % _category
		return
	_msg.text = "%s: %d" % [Library.title_of(_category), list.size()]
	var tags := {"city": "المدينة", "res": "المشروع", "user": "الجهاز"}
	for e in list:
		var row := HBoxContainer.new()
		_rows.add_child(row)
		var label := Label.new()
		label.text = "%s  [%s]" % [e["name"], tags[e["source"]]]
		label.clip_text = true
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(label)
		var id: String = e["id"]
		if picking:
			_button(row, "ضع", func(): picked.emit(id))
		else:
			_button(row, "تجربة", func(): _spawn(id))


func _spawn(id: String) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null or _world == null:
		return
	var node := Library.instantiate(id)
	if node == null:
		_msg.text = "ما قدرت أحمّل الملف"
		return
	var size: Vector3 = node.get_meta("size")
	var ahead := -cam.global_basis.z
	ahead.y = 0.0
	ahead = ahead.normalized() if ahead.length_squared() > 0.001 else Vector3.FORWARD
	var at := cam.global_position + ahead * (maxf(size.x, size.z) * 0.6 + 8.0)
	var ray := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 30.0, at + Vector3.DOWN * 500.0)
	var hit := _world.get_world_3d().direct_space_state.intersect_ray(ray)
	_world.add_child(node)
	node.global_position = hit["position"] if not hit.is_empty() else Vector3(at.x, cam.global_position.y - 2.0, at.z)
	_spawned.append(node)
	_msg.text = "%s: %.1f × %.1f × %.1f م" % [Library.find(id)["name"], size.x, size.y, size.z]


func _clear() -> void:
	for n in _spawned:
		if is_instance_valid(n):
			n.queue_free()
	_spawned.clear()
	_msg.text = "انمسحت التجارب"


func _add_file() -> void:
	if not DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		_msg.text = "هذا الجهاز ما يدعم اختيار الملفات"
		return
	var category := _category
	DisplayServer.file_dialog_show("إضافة إلى " + Library.title_of(category), OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS), "", false,
		DisplayServer.FILE_DIALOG_MODE_OPEN_FILE, PackedStringArray(), func(ok: bool, paths: PackedStringArray, _i: int):
			if ok and not paths.is_empty():
				_added.call_deferred(paths[0], category))


func _added(path: String, category: String) -> void:
	var err := Library.add_user_file(path, category)
	_refresh()
	if err != OK:
		_msg.text = "الملف لازم يكون GLB (أو صورة في الخامات)" if err == ERR_FILE_UNRECOGNIZED else "فشل: " + error_string(err)
	else:
		_msg.text = "انضاف"
