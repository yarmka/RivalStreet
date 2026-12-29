extends CanvasLayer
## Autosave of the city project + a small panel for the developer (debug builds or the developer name; F9 on a computer).
## The project turns emulate_mouse_from_touch off, so the panel handles touch itself (tap = press, drag = scroll).

const Project = preload("res://world/editor/CityProject.gd")
const AssetBrowser = preload("res://world/editor/AssetBrowser.gd")
const CityEditor = preload("res://world/editor/CityEditor.gd")
const PP = preload("res://ui/PlayerProfile.gd")
const SAVE_EVERY := 5.0
const TAP_SLOP := 14.0

var _timer := 0.0
var _box: VBoxContainer
var _msg: Label
var _list: VBoxContainer
var _mouse := Input.MOUSE_MODE_VISIBLE
var _open_button: Button
var _assets: AssetBrowser
var _touch := -1
var _touch_from := Vector2.ZERO
var _dragged := false
var _scroll: ScrollContainer
var _editing := false   # the editor is open: this panel stays out of the way


func _ready() -> void:
	layer = 120
	process_mode = Node.PROCESS_MODE_ALWAYS
	if not (OS.is_debug_build() or PP.is_dev()):
		return
	var root := VBoxContainer.new()
	root.set_anchors_preset(Control.PRESET_CENTER_TOP)
	root.grow_horizontal = Control.GROW_DIRECTION_BOTH
	root.offset_top = 8.0
	add_child(root)
	_open_button = _button(root, "مشروع المدينة", _toggle)
	_assets = AssetBrowser.new()
	_assets.setup(get_parent() as Node3D)
	add_child(_assets)
	add_to_group("touch_blockers")   # ui/touch/TouchInput.gd leaves these touches to the panel
	_box = VBoxContainer.new()
	_box.visible = false
	root.add_child(_box)
	_msg = Label.new()
	_msg.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_msg.add_theme_color_override("font_outline_color", Color.BLACK)
	_msg.add_theme_constant_override("outline_size", 6)
	_box.add_child(_msg)
	_button(_box, "دخول المحرر", _open_editor)
	_button(_box, "الأصول", func(): _assets.open())
	_button(_box, "حفظ الآن", func(): _report(Project.save(true), "تم الحفظ"))
	_button(_box, "تصدير", _export)
	_button(_box, "استيراد", _import)
	_button(_box, "النسخ الاحتياطية", _show_backups)
	if OS.has_feature("editor"):
		_button(_box, "اعتماد داخل المشروع", func(): _report(Project.adopt(), "انكتب في res://"))
	_button(_box, "الرجوع للأصل", func():
		Project.discard_user()
		_say("رجع للأصل. اخرج من الماب وادخله"))
	_list = VBoxContainer.new()
	_box.add_child(_list)


func _button(parent: Node, text: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(230, 40)
	b.pressed.connect(action)
	parent.add_child(b)
	return b


func _toggle() -> void:
	_box.visible = not _box.visible
	if _box.visible:
		_mouse = Input.mouse_mode
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		Project.ensure_loaded()
		var names := {"user": "نسختك المحفوظة", "res": "نسخة المشروع", "original": "الملفات الأصلية"}
		_say("المصدر: " + names[Project.source])
	else:
		Input.mouse_mode = _mouse
		_assets.visible = false


# ───────────── touch ─────────────
func owns_touch(at: Vector2) -> bool:
	if _box == null or _editing:
		return false
	for c in [_open_button, _box, _assets]:
		if c.is_visible_in_tree() and c.get_global_rect().has_point(at):
			return true
	return false


func _input(event: InputEvent) -> void:
	if _editing:
		return
	if event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		if st.pressed and _touch == -1 and owns_touch(st.position):
			_touch = st.index
			_touch_from = st.position
			_dragged = false
			_scroll = null
			for sc in find_children("*", "ScrollContainer", true, false):
				if sc.is_visible_in_tree() and sc.get_global_rect().has_point(st.position):
					_scroll = sc
			get_viewport().set_input_as_handled()
		elif not st.pressed and st.index == _touch:
			_touch = -1
			if not _dragged and not st.canceled:
				_tap(st.position)
			get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag:
		var d := event as InputEventScreenDrag
		if d.index == _touch:
			if d.position.distance_to(_touch_from) > TAP_SLOP:
				_dragged = true
			if _dragged and is_instance_valid(_scroll):
				_scroll.scroll_vertical -= int(d.relative.y)
			get_viewport().set_input_as_handled()


func _tap(at: Vector2) -> void:
	for b in find_children("*", "Button", true, false):
		var button := b as Button
		if button.disabled or not button.is_visible_in_tree() or not button.get_global_rect().has_point(at):
			continue
		var p := button.get_parent()
		while p != null and not (p is ScrollContainer):
			p = p.get_parent()
		if p != null and not (p as ScrollContainer).get_global_rect().has_point(at):
			continue   # scrolled out of sight
		button.pressed.emit()
		return


func _say(text: String) -> void:
	_msg.text = text


func _report(err: Error, ok: String) -> void:
	_say(ok if err == OK else "فشل: " + error_string(err))


func _native_dialog() -> bool:
	return DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE)


func _export() -> void:
	var name_ := "city_%s.rscity" % Time.get_datetime_string_from_system().replace(":", "").replace("-", "")
	var dir := OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS)
	if _native_dialog():
		DisplayServer.file_dialog_show("تصدير المدينة", dir, name_, false, DisplayServer.FILE_DIALOG_MODE_SAVE_FILE,
			PackedStringArray(), func(ok: bool, paths: PackedStringArray, _i: int):
				if ok and not paths.is_empty():
					_report.call_deferred(Project.export_to(paths[0]), "تم التصدير"))
	else:
		var path := dir.path_join(name_)
		_report(Project.export_to(path), "تم التصدير: " + path)


func _import() -> void:
	if not _native_dialog():
		_say("هذا الجهاز ما يدعم اختيار الملفات")
		return
	DisplayServer.file_dialog_show("استيراد المدينة", OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS), "", false,
		DisplayServer.FILE_DIALOG_MODE_OPEN_FILE, PackedStringArray(), func(ok: bool, paths: PackedStringArray, _i: int):
			if ok and not paths.is_empty():
				_report.call_deferred(Project.import_from(paths[0]), "تم الاستيراد. اخرج من الماب وادخله"))


func _show_backups() -> void:
	for c in _list.get_children():
		c.queue_free()
	var all := Project.backups()
	if all.is_empty():
		_say("ما فيه نسخ احتياطية بعد")
	for n in all:
		var t := int(n.trim_prefix("city_").get_basename().to_int() / 1000)
		t += int(Time.get_time_zone_from_system()["bias"]) * 60
		_button(_list, "استرجاع " + Time.get_datetime_string_from_unix_time(t, true), func():
			_report(Project.import_from(Project.BACKUP_DIR + n), "رجعت النسخة. اخرج من الماب وادخله")
			for c in _list.get_children():
				c.queue_free())


func _open_editor() -> void:
	_toggle()
	_editing = true
	_open_button.visible = false
	var editor := CityEditor.new()
	editor.setup(get_parent() as Node3D)
	editor.closed.connect(func():
		_editing = false
		_open_button.visible = true)
	add_child(editor)


func _unhandled_key_input(event: InputEvent) -> void:
	if _box != null and not _editing and event.is_pressed() and not event.is_echo() and (event as InputEventKey).keycode == KEY_F9:
		_toggle()


func _process(delta: float) -> void:
	_timer -= delta
	if _timer <= 0.0:
		_timer = SAVE_EVERY
		_flush()


func _notification(what: int) -> void:
	if what in [NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_CLOSE_REQUEST, NOTIFICATION_EXIT_TREE]:
		_flush()


func _flush() -> void:
	if Project.dirty:
		var err := Project.save()
		if err != OK:
			push_warning("CityProject: save failed, " + error_string(err))
