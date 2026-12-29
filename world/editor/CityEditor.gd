extends CanvasLayer
## City editor, section 3: its own camera (fly / top view), a map to jump anywhere, selection (tap or rectangle), delete, undo / redo.
## Touch: drag on the left half = move, drag on the right half = look, tap = select; top view: drag = pan, two fingers = zoom.
## Computer: WASD + Q / E, right button drag = look, left click = select, wheel = speed, Ctrl+Z / Ctrl+Y, Delete.

signal closed

const Index = preload("res://world/editor/EditorIndex.gd")
const History = preload("res://world/editor/EditorHistory.gd")
const EditorMap = preload("res://world/editor/EditorMap.gd")
const Tools = preload("res://world/editor/EditorTools.gd")
const Sculpt = preload("res://world/editor/EditorSculpt.gd")
const Paint = preload("res://world/editor/EditorPaint.gd")
const Buildings = preload("res://world/editor/EditorBuildings.gd")
const RoadTools = preload("res://world/editor/EditorRoads.gd")
const Gizmo = preload("res://world/editor/EditorGizmo.gd")
const Inspector = preload("res://world/editor/EditorInspector.gd")
const EditorTheme = preload("res://world/editor/EditorTheme.gd")
const Studio = preload("res://world/editor/ModelStudio.gd")
const Outliner = preload("res://world/editor/EditorOutliner.gd")
const Baker = preload("res://world/editor/SceneBaker.gd")
const Project = preload("res://world/editor/CityProject.gd")
## Toolbar groups, in the order they are shown.
const GROUPS := [["exit", "savescene", "undo", "redo"], ["select", "tmove", "rotate", "scale", "local", "snap"],
	["items", "terrain", "roads", "buildings", "studio", "outliner"], ["top", "map", "speed", "hide"],
	["add", "dup", "copy", "paste", "delete", "ok", "cancel"], ["box", "multi", "none"],
	["nums", "grid", "road", "line", "area", "random", "save", "templates"]]
const SPEEDS := [15.0, 60.0, 250.0, 900.0]
const TAP_SLOP := 14.0
const LOOK_K := 0.0042
const MAX_SHOWN := 600

var _gizmo := Gizmo.new()
var _inspector := Inspector.new()
var _studio := Studio.new()
var _outliner := Outliner.new()
var _groups: Array = []
var _clean := false
var _fly := false          # right button held: look and fly, like Godot
var _orbit := false        # middle button held
var _fly_from := Vector2.ZERO
var _press = null          # left press on the world: click or box select
var _tools := Tools.new()
var _sculpt := Sculpt.new()
var _paint := Paint.new()
var _bld := Buildings.new()
var _live := true          # the city is rebuilt a moment after an edit
var _rebuild_in := -1.0
var _roads := RoadTools.new()
var _ghost_lines := PackedVector3Array()
var _mouse_drag := false
var _ghost_mat: StandardMaterial3D
var _host: Node3D
var _index := Index.new()
var _cam: Camera3D
var _old_cam: Camera3D
var _player: Node
var _player_mode := Node.PROCESS_MODE_INHERIT
var _hud   # ui/touch/TouchControls (untyped: its own members are used)
var _hud_visible := true
var _mouse := Input.MOUSE_MODE_VISIBLE

var _yaw := 0.0
var _pitch := -0.5
var _top := false
var _speed := 1
var _box_mode := false
var _multi := false
var _selected := {}   # key -> true

var _root: Control
var _bar: HFlowContainer
var _info: Label
var _up: Button
var _down: Button
var _map_panel: PanelContainer
var _map: EditorMap
var _overlay: Control
var _buttons := {}
var _lines_node: MeshInstance3D
var _sel_mat: StandardMaterial3D
var _gone_mat: StandardMaterial3D

var _touches := {}   # index -> {role, from, at, moved, button, start}
var _move := Vector2.ZERO
var _rect := Rect2()
var _pinch := 0.0


func setup(host: Node3D) -> void:
	_host = host


func _ready() -> void:
	layer = 121
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_to_group("touch_blockers")
	History.sync()
	add_child(_tools)
	_tools.setup(self)
	add_child(_sculpt)
	_sculpt.setup(self)
	History.terrain = _host
	add_child(_paint)
	_paint.setup(self)
	add_child(_bld)
	_bld.setup(self)
	add_child(_roads)
	_roads.setup(self)
	_index.build(_host)
	_enter_world()
	_gizmo.ed = self
	_build_ui()
	_button("select", "تحديد Q", func(): _set_mode("select"))
	_button("tmove", "تحريك W", func(): _set_mode("move"))
	_button("rotate", "تدوير E", func(): _set_mode("rotate"))
	_button("scale", "تحجيم R", func(): _set_mode("scale"))
	_button("local", "محلي T", func():
		_gizmo.local = not _gizmo.local
		_sync_buttons())
	_button("snap", "التقاط Y", func():
		_gizmo.snap = not _gizmo.snap
		_sync_buttons())
	_button("items", "عناصر", func(): _section(""))
	_button("terrain", "تضاريس", func(): _terrain(0))
	_button("roads", "طرق", func(): _section("roads"))
	_button("buildings", "مباني", func(): _section("buildings"))
	_button("studio", "◆ صانع المجسمات", func():
		_tools.cancel()
		_studio.open())
	_button("outliner", "قائمة العناصر", func():
		_outliner.visible = not _outliner.visible
		if _outliner.visible:
			_outliner.refresh())
	_sculpt.build_ui()
	_bld.build_ui()
	_paint.build_ui()
	_roads.build_ui()
	_tools.build_ui()
	_inspector.setup(self)
	_root.add_child(_inspector)
	_root.add_child(_outliner)
	_outliner.setup(self)
	_root.add_child(_studio)
	_studio.setup(self)
	_sync_buttons()
	_redraw_selection()
	_say("العناصر: %d" % (_index.boxes.size() + _index.lines.size()))


# ───────────── sections ─────────────
func _section(which: String) -> void:
	_gizmo.cancel()
	_tools.cancel()
	if _sculpt.on:
		_sculpt.toggle()
	if _paint.on:
		_paint.toggle()
	if _roads.on != (which == "roads"):
		_roads.toggle()
	if _bld.on != (which == "buildings"):
		_bld.toggle()
	if which != "buildings":
		_selected.clear()
	_after_selection()


func _terrain(tab: int) -> void:
	_section("")
	if tab == 0:
		_sculpt.toggle()
	else:
		_paint.toggle()
		_paint._set_tab(tab == 1)
	_sync_buttons()


func _terrain_tabs(box: Node) -> Array:
	var row := HBoxContainer.new()
	box.add_child(row)
	var out: Array = []
	for i in 3:
		var b := Button.new()
		b.text = ["نحت", "نبات", "خامات"][i]
		b.focus_mode = Control.FOCUS_NONE
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(func(): _terrain.call_deferred(i))
		row.add_child(b)
		out.append(b)
	return out


func _mark_tabs(tabs: Array, current: int) -> void:
	for i in tabs.size():
		EditorTheme.mark(tabs[i], i == current)


func _set_mode(mode: String) -> void:
	_gizmo.cancel()
	if _brush() != null or _roads.on:
		_section("")
	_gizmo.mode = mode
	_sync_buttons()


func owns_touch(_at: Vector2) -> bool:
	return true


# ───────────── enter / leave ─────────────
func _enter_world() -> void:
	_old_cam = get_viewport().get_camera_3d()
	_cam = Camera3D.new()
	_cam.near = 0.5
	_cam.far = 40000.0
	_cam.fov = 70.0
	_host.add_child(_cam)
	if _old_cam != null:
		var f := -_old_cam.global_basis.z
		_yaw = atan2(-f.x, -f.z)
		_cam.global_position = _old_cam.global_position + Vector3(0, 25, 0)
	var world_env := get_tree().root.find_child("WorldEnvironment", true, false) as WorldEnvironment
	if world_env != null and world_env.environment != null:
		var env := world_env.environment.duplicate() as Environment
		env.fog_enabled = false   # this camera only
		_cam.environment = env
	_cam.current = true
	_player = get_tree().get_first_node_in_group("player")
	if _player != null:
		_player_mode = _player.process_mode
		_player.process_mode = Node.PROCESS_MODE_DISABLED
	_hud = get_tree().get_first_node_in_group("touch_controls")
	if _hud != null:
		_hud.set_input_blocked(true)
		_hud_visible = _hud.visible
		_hud.visible = false
	_mouse = Input.mouse_mode
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_sel_mat = _wire_mat(Color(1.0, 0.85, 0.1))
	_gone_mat = _wire_mat(Color(1.0, 0.15, 0.1))
	_ghost_mat = _wire_mat(Color(0.2, 1.0, 0.45))
	_lines_node = MeshInstance3D.new()
	_lines_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_host.add_child(_lines_node)


func _wire_mat(col: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = col
	m.no_depth_test = true
	return m


func _save_scene() -> void:
	var err := Project.save(true)
	if err == OK:
		err = Baker.bake()
	if err == ERR_UNAVAILABLE:
		_say("انحفظ على الجهاز. الحفظ داخل المشروع يحتاج تشغيل من محرر Godot")
	else:
		_say("انحفظ داخل المشروع: " + Project.SCENE_FILE if err == OK else "فشل الحفظ: " + error_string(err))


func _toggle_hud() -> void:
	_clean = not _clean   # only the view group stays, so touch can bring the rest back
	_info.visible = not _clean


func close() -> void:
	Project.ensure_loaded()
	if OS.has_feature("editor") and (Project.dirty or Project.source != "original"):
		_save_scene()
	_end_fly()
	_gizmo.cancel()
	_tools.cancel()
	_sculpt.close()
	_paint.close()
	_host.rebuild_coarse()
	_host.refresh_city()
	_roads._roads.sync(true)   # the ground may have changed under them
	if _player != null and is_instance_valid(_player):
		_player.process_mode = _player_mode
	if _hud != null and is_instance_valid(_hud):
		_hud.visible = _hud_visible
		_hud.set_input_blocked(false)
	if _old_cam != null and is_instance_valid(_old_cam):
		_old_cam.current = true
	_cam.queue_free()
	_lines_node.queue_free()
	Input.mouse_mode = _mouse
	closed.emit()
	queue_free()


# ───────────── UI ─────────────
func _build_ui() -> void:
	_root = Control.new()
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.theme = EditorTheme.make()
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)
	_overlay = Control.new()
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.draw.connect(_draw_overlay)
	_root.add_child(_overlay)
	_bar = HFlowContainer.new()
	_bar.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_bar.offset_left = 8.0
	_bar.offset_right = -8.0
	_bar.offset_top = 8.0
	_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_bar)
	var small: Theme = EditorTheme.make()   # compact toolbar
	small.default_font_size = 10
	for state in ["normal", "hover", "pressed", "disabled"]:
		var style := (small.get_stylebox(state, "Button") as StyleBoxFlat).duplicate() as StyleBoxFlat
		style.set_content_margin_all(3.0)
		small.set_stylebox(state, "Button", style)
	_bar.theme = small
	_bar.add_theme_constant_override("h_separation", 3)
	_bar.add_theme_constant_override("v_separation", 3)
	for g in GROUPS:
		var panel := PanelContainer.new()
		panel.add_theme_stylebox_override("panel", EditorTheme.box(Color(0.08, 0.10, 0.13, 0.92), 0.0))
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 2)
		panel.add_child(row)
		_bar.add_child(panel)
		_groups.append(row)
	_button("exit", "✕ خروج", close)
	_button("savescene", "حفظ بالمشروع", _save_scene)
	_button("hide", "إخفاء الواجهة F1", _toggle_hud)
	_button("top", "منظور علوي", _toggle_top)
	_button("map", "الخريطة", _toggle_map)
	_button("speed", "", func():
		_speed = (_speed + 1) % SPEEDS.size()
		_sync_buttons())
	_button("box", "مربع", func():
		_box_mode = not _box_mode
		_sync_buttons())
	_button("multi", "متعدد", func():
		_multi = not _multi
		_sync_buttons())
	_button("none", "إلغاء التحديد", func():
		_tools.cancel()
		_selected.clear()
		_after_selection())
	_button("delete", "حذف", _delete)
	_button("undo", "تراجع", _undo)
	_button("redo", "إعادة", _redo)
	_info = Label.new()
	_info.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	_info.offset_top = -34.0
	_info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_info.add_theme_color_override("font_outline_color", Color.BLACK)
	_info.add_theme_constant_override("outline_size", 6)
	_root.add_child(_info)
	_up = _side_button("▲", -170.0)
	_down = _side_button("▼", -100.0)
	_build_map()
	_sync_buttons()


func _button(id: String, text: String, action: Callable) -> void:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(30, 26)
	b.pressed.connect(action)
	var group: Node = _bar
	for i in GROUPS.size():
		if id in GROUPS[i]:
			group = _groups[i]
	group.add_child(b)
	_buttons[id] = b


func _side_button(text: String, top: float) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	b.offset_left = -78.0
	b.offset_right = -14.0
	b.offset_top = top
	b.offset_bottom = top + 60.0
	_root.add_child(b)
	return b


func _build_map() -> void:
	_map_panel = PanelContainer.new()
	_map_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	_map_panel.offset_left = 30.0
	_map_panel.offset_right = -30.0
	_map_panel.offset_top = 100.0
	_map_panel.offset_bottom = -40.0
	_map_panel.visible = false
	_root.add_child(_map_panel)
	var box := VBoxContainer.new()
	_map_panel.add_child(box)
	var row := HFlowContainer.new()
	box.add_child(row)
	var places := [["المدينة", false], ["كل الخريطة", true]]
	for p in places:
		var whole: bool = p[1]
		var b := Button.new()
		b.text = p[0]
		b.focus_mode = Control.FOCUS_NONE
		b.pressed.connect(func(): _map.show_whole(whole))
		row.add_child(b)
	for area in Index.AREA_NAMES:
		var plan := Index.Project.plan(Index.Project.PLAN_PATH % area)
		if not plan.has("spawn"):
			continue
		var at := Vector2(plan["spawn"][0], plan["spawn"][1])
		var b := Button.new()
		b.text = Index.AREA_NAMES[area]
		b.focus_mode = Control.FOCUS_NONE
		b.pressed.connect(func(): _go(at))
		row.add_child(b)
	_map = EditorMap.new()
	_map.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(_map)
	_map.setup(_host, _index.lines)


func _sync_buttons() -> void:
	var free: bool = _brush() == null and not _roads.on
	var lit := {"select": free and _gizmo.mode == "select", "tmove": free and _gizmo.mode == "move",
		"rotate": free and _gizmo.mode == "rotate", "scale": free and _gizmo.mode == "scale", "local": _gizmo.local,
		"snap": _gizmo.snap, "roads": _roads.on, "buildings": _bld.on, "terrain": _brush() != null,
		"items": free and not _bld.on}
	for id in lit:
		if _buttons.has(id):
			EditorTheme.mark(_buttons[id], lit[id])
	(_buttons["speed"] as Button).text = "السرعة %d" % int(SPEEDS[_speed])
	(_buttons["top"] as Button).text = "منظور حر" if _top else "منظور علوي"
	(_buttons["box"] as Button).text = "مربع ✓" if _box_mode else "مربع"
	(_buttons["multi"] as Button).text = "متعدد ✓" if _multi else "متعدد"
	(_buttons["delete"] as Button).disabled = _selected.is_empty()
	(_buttons["none"] as Button).disabled = _selected.is_empty()
	(_buttons["undo"] as Button).disabled = not History.can_undo()
	(_buttons["redo"] as Button).disabled = not History.can_redo()
	_tools.sync()
	if _inspector.ed != null:
		_gizmo.refresh()
		_inspector.refresh()


func _say(text: String) -> void:
	_info.text = text


# ───────────── camera ─────────────
func _ground_y(at: Vector3) -> float:
	return maxf(_host.height_at(at.x, at.z), 0.0)


func _toggle_top() -> void:
	_top = not _top
	var p := _cam.global_position
	if _top:
		p.y = _ground_y(p) + 350.0
	else:
		p.y = _ground_y(p) + 60.0
		p.z += 70.0
		_yaw = 0.0
		_pitch = -0.6
	_cam.global_position = p
	_sync_buttons()


func _toggle_map() -> void:
	_map_panel.visible = not _map_panel.visible
	_touches.clear()
	_move = Vector2.ZERO
	if _map_panel.visible:
		_map.here = Vector2(_cam.global_position.x, _cam.global_position.z)
		(func(): _map.show_whole(false)).call_deferred()   # after the panel has its size


func _go(at: Vector2) -> void:
	var y := _ground_y(Vector3(at.x, 0, at.y))
	_cam.global_position = Vector3(at.x, y + (350.0 if _top else 60.0), at.y + (0.0 if _top else 70.0))
	_yaw = 0.0
	_pitch = -0.6
	_map_panel.visible = false
	_say("انتقلت إلى %d ، %d" % [int(at.x), int(at.y)])


## Side panels start under the toolbar, however many rows it wraps to.
func _layout() -> void:
	for row in _groups:   # a group with nothing to show takes no room
		row.get_parent().visible = row.get_children().any(func(b): return b.visible) and (not _clean or _buttons["hide"].get_parent() == row)
	var top := _bar.offset_top + _bar.size.y + 6.0
	_tools._browser.offset_top = top
	for p: Control in [_sculpt.panel, _paint.panel, _inspector, _outliner]:
		if p == null or not p.visible or (p != _inspector and p.offset_top == top and p.anchor_top == 0.0):
			continue
		p.set_anchors_preset(Control.PRESET_TOP_RIGHT)
		p.grow_horizontal = Control.GROW_DIRECTION_BEGIN
		p.grow_vertical = Control.GROW_DIRECTION_END
		var right := -90.0 - (_outliner.size.x + 6.0 if p == _inspector and _outliner.visible else 0.0)
		p.offset_left = right
		p.offset_right = right
		p.offset_top = top
		p.offset_bottom = top
		p.reset_size()


func _process(delta: float) -> void:
	_layout()
	if _rebuild_in > 0.0:
		_rebuild_in -= delta
		if _rebuild_in <= 0.0:
			_rebuild(false)
	if not _cam.current:
		_cam.current = true   # a vehicle camera may claim the screen back
	var move := _move
	var rise := 0.0
	var typing := not _fly or get_viewport().gui_get_focus_owner() is LineEdit
	if _fly and not Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		_end_fly()
	if not typing and Input.is_physical_key_pressed(KEY_W): move.y -= 1.0
	if not typing and Input.is_physical_key_pressed(KEY_S): move.y += 1.0
	if not typing and Input.is_physical_key_pressed(KEY_A): move.x -= 1.0
	if not typing and Input.is_physical_key_pressed(KEY_D): move.x += 1.0
	if not typing and Input.is_physical_key_pressed(KEY_E): rise += 1.0
	if not typing and Input.is_physical_key_pressed(KEY_Q): rise -= 1.0
	if _up.button_pressed: rise += 1.0   # held with the mouse
	if _down.button_pressed: rise -= 1.0
	for t in _touches.values():
		if t["button"] == _up: rise += 1.0
		if t["button"] == _down: rise -= 1.0
	move = move.limit_length(1.0)
	var speed: float = SPEEDS[_speed]
	_cam.global_rotation = Vector3(-PI * 0.5, 0, 0) if _top else Vector3(_pitch, _yaw, 0)
	var dir := Vector3(move.x, 0, move.y)
	if not _top:
		dir = Basis.from_euler(Vector3(_pitch, _yaw, 0)) * dir   # flies where it looks
	var p := _cam.global_position + (dir + Vector3.UP * rise) * speed * delta
	p.y = clampf(p.y, _ground_y(p) + 2.0, 20000.0)
	_cam.global_position = p
	_overlay.queue_redraw()   # the gizmo follows the camera


# ───────────── input ─────────────
## Panels (assets, numbers, templates) lie over the toolbar: only their own controls count there.
## The project has emulate_mouse_from_touch off, so touches on them are handled here.
func _control_at(at: Vector2, type: String) -> Control:
	var panel: Control = _tools.panel_at(at)
	for n in (panel if panel != null else _root).find_children("*", type, true, false):
		var c := n as Control
		if not c.is_visible_in_tree() or not c.get_global_rect().has_point(at):
			continue
		var p := c.get_parent()
		while p != null and not (p is ScrollContainer and not (p as Control).get_global_rect().has_point(at)):
			p = p.get_parent()
		if p == null:   # not scrolled out of sight
			return c
	return null


func _button_at(at: Vector2) -> Button:
	return _control_at(at, "Button") as Button


func _input(event: InputEvent) -> void:
	if get_tree().paused:
		return   # the pause menu gets its touches
	if event is InputEventScreenTouch:
		_on_touch(event as InputEventScreenTouch)
		get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag:
		_on_drag(event as InputEventScreenDrag)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton:
		_on_mouse(event as InputEventMouseButton)
	elif event is InputEventMouseMotion:
		var m := event as InputEventMouseMotion
		if m.device == InputEvent.DEVICE_ID_EMULATION:
			return
		if _studio.visible:
			if m.button_mask & MOUSE_BUTTON_MASK_LEFT and _button_at(m.position) == null:
				_studio.orbit(m.relative)
		elif _fly:
			_look(m.relative)
		elif m.button_mask & MOUSE_BUTTON_MASK_RIGHT and _top:
			_pan(m.relative)
		elif _orbit:
			if Input.is_key_pressed(KEY_SHIFT) or _top:
				_pan(m.relative)
			else:
				_orbit_by(m.relative)
		elif not _gizmo.active.is_empty():
			_gizmo.drag(m.position)
		elif _brush() != null:
			if _tools.panel_at(m.position) == null:
				_brush().move(m.position)
		elif _mouse_drag and _roads.on:
			_roads.drag_to(m.position)
		elif _mouse_drag:
			_tools.drag_to(m.position)
		elif _press != null:
			if m.position.distance_to(_press) > TAP_SLOP:
				_rect = Rect2(_press, m.position - _press).abs()
		elif _button_at(m.position) == null and _tools.panel_at(m.position) == null:
			_gizmo.hot = _gizmo.pick(m.position)
			_tools.hover(m.position)
	elif event is InputEventKey and event.pressed and not get_viewport().gui_get_focus_owner() is LineEdit:
		if _key(event as InputEventKey):
			get_viewport().set_input_as_handled()


func _key(k: InputEventKey) -> bool:
	if _studio.visible:
		return false
	if k.physical_keycode == KEY_F1 and not k.echo:
		_toggle_hud()
		return true
	var code := k.physical_keycode if k.physical_keycode != 0 else k.keycode
	var arrows := {KEY_LEFT: Vector3.LEFT, KEY_RIGHT: Vector3.RIGHT, KEY_UP: Vector3.FORWARD, KEY_DOWN: Vector3.BACK,
		KEY_PAGEUP: Vector3.UP}
	if _fly:
		return true   # WASD / Q / E fly
	if arrows.has(code) and not _selected.is_empty():
		var dir: Vector3 = arrows[code]
		if dir.y == 0.0:   # relative to where the camera looks, on the nearest axis
			dir = Basis(Vector3.UP, snappedf(_yaw, PI * 0.5)) * dir
		_tools.nudge(dir * (0.1 if k.shift_pressed else _tools.grid_step()))
		return true
	if code in [KEY_BRACKETLEFT, KEY_BRACKETRIGHT] and _brush() != null:
		var by := 1 if code == KEY_BRACKETRIGHT else -1
		if _sculpt.on:
			_sculpt._step(by, 0.0, 0.0)
		else:
			_paint._step("_size", by)
		return true
	if k.echo:
		return false
	if k.ctrl_pressed:
		match code:
			KEY_Z:
				if k.shift_pressed:
					_redo()
				else:
					_undo()
			KEY_Y: _redo()
			KEY_D: _tools.duplicate_selection()
			KEY_C: _tools._copy()
			KEY_V: _tools._paste()
			_: return false
		return true
	match code:
		KEY_Q: _set_mode("select")
		KEY_W: _set_mode("move")
		KEY_E: _set_mode("rotate")
		KEY_R: _set_mode("scale")
		KEY_T: (_buttons["local"] as Button).pressed.emit()
		KEY_Y: (_buttons["snap"] as Button).pressed.emit()
		KEY_F: _focus()
		KEY_DELETE: _delete()
		KEY_PAGEDOWN: _tools.drop_to_ground()
		KEY_ENTER: _tools.place()
		KEY_ESCAPE:
			if not _gizmo.active.is_empty():
				_gizmo.cancel()
			else:
				_tools.cancel()
				_selected.clear()
				_after_selection()
		_: return false
	return true


func _end_fly() -> void:
	if not _fly:
		return
	_fly = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	Input.warp_mouse(_fly_from)


func _pan(rel: Vector2) -> void:
	var height := maxf(_cam.global_position.y - _ground_y(_cam.global_position), 10.0)
	var per_px := 2.0 * height * tan(deg_to_rad(_cam.fov * 0.5)) / _root.size.y
	var b := _cam.global_basis
	_cam.global_position += (-b.x * rel.x + b.y * rel.y) * per_px


func _focus_point() -> Vector3:
	if not _gizmo.items.is_empty():
		return _gizmo.pivot
	var p = _tools._screen_point(_root.size * 0.5)
	if p == null:
		return _cam.global_position - _cam.global_basis.z * 50.0
	return Vector3(p.x, _tools.ground(p), p.y)


func _orbit_by(rel: Vector2) -> void:
	var at := _focus_point()
	var far := _cam.global_position.distance_to(at)
	_look(rel)
	_cam.global_position = at + Basis.from_euler(Vector3(_pitch, _yaw, 0)).z * far


func _focus() -> void:
	if _gizmo.items.is_empty():
		return
	var far := 25.0
	for key in _selected:
		if _index.by_key.has(key) and _index.by_key[key].has("half"):
			far = maxf(far, (_index.by_key[key]["half"] as Vector3).length() * 3.0)
	if _top:
		_cam.global_position = _gizmo.pivot + Vector3.UP * far * 2.0
	else:
		_cam.global_position = _gizmo.pivot + Basis.from_euler(Vector3(_pitch, _yaw, 0)).z * far


func _on_mouse(e: InputEventMouseButton) -> void:
	if e.device == InputEvent.DEVICE_ID_EMULATION:
		return   # already handled as a touch
	if e.button_index == MOUSE_BUTTON_RIGHT:
		if not e.pressed:
			_end_fly()
		elif not _gizmo.active.is_empty():
			_gizmo.cancel()
		elif not _top and not _map_panel.visible and _tools.panel_at(e.position) == null:
			get_viewport().gui_release_focus()
			_sculpt.end()
			_paint.end()
			_fly = true
			_fly_from = e.position
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		return
	if e.button_index == MOUSE_BUTTON_MIDDLE:
		_orbit = e.pressed and _tools.panel_at(e.position) == null
		return
	if not e.pressed:
		if e.button_index != MOUSE_BUTTON_LEFT:
			return
		_sculpt.end()
		_paint.end()
		if not _gizmo.active.is_empty():
			_gizmo.end()
		elif _mouse_drag:
			_mouse_drag = false
			if _roads.on:
				_roads.drag_end(e.position)
			else:
				_tools.drag_end(e.position)
		elif _press != null:
			if _rect.has_area():
				_select_rect(_rect)
				_rect = Rect2()
			else:
				_tap(e.position)
				if _tools.mode == "place":
					_tools.place()
		_press = null
		return
	if _tools.panel_at(e.position) != null:
		return
	if e.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		var way := 1 if e.button_index == MOUSE_BUTTON_WHEEL_UP else -1
		if _fly:
			_speed = clampi(_speed + way, 0, SPEEDS.size() - 1)
			_sync_buttons()
		else:
			var height := maxf(_cam.global_position.y - _ground_y(_cam.global_position), 15.0)
			var dir := _cam.project_ray_normal(e.position)
			var p := _cam.global_position + dir * height * 0.15 * way
			p.y = maxf(p.y, _ground_y(p) + 2.0)
			_cam.global_position = p
	elif e.button_index == MOUSE_BUTTON_LEFT and not _fly and _button_at(e.position) == null:
		get_viewport().gui_release_focus()
		if _map_panel.visible:
			if _map.get_global_rect().has_point(e.position):
				_go(_map.to_world(e.position))
		elif _brush() != null:
			_brush().begin(e.position)
		elif _gizmo.begin(e.position):
			pass
		elif _roads.drag_begin(e.position) or _tools.drag_begin(e.position):
			_mouse_drag = true
		elif _roads.on or _tools.mode != "":
			_tap(e.position)
			if _tools.mode == "place":
				_tools.place()
		else:
			_press = e.position


## The brush that takes the drags: sculpting or painting, null = none.
func _brush() -> Node:
	if _sculpt.on:
		return _sculpt
	return _paint if _paint.on else null


func _look(rel: Vector2) -> void:
	_yaw -= rel.x * LOOK_K
	_pitch = clampf(_pitch - rel.y * LOOK_K, -1.5, 1.5)


func _on_touch(e: InputEventScreenTouch) -> void:
	if e.pressed:
		var under := _button_at(e.position)
		var role := "button"
		var scroll: ScrollContainer = null
		if _tools.panel_at(e.position) != null:
			role = "panel"
			scroll = _control_at(e.position, "ScrollContainer") as ScrollContainer
			var field := _control_at(e.position, "LineEdit") as LineEdit
			if field != null:
				field.grab_focus()
				DisplayServer.virtual_keyboard_show(field.text, field.get_global_rect())
		elif under == null:
			if _map_panel.visible:
				role = "map"
			elif _brush() != null and not _brush().camera_only and (_top or e.position.x >= _root.size.x * 0.4):
				role = "sculpt"   # any brush: sculpting or painting
				_brush().begin(e.position)
			elif _brush() == null and _gizmo.begin(e.position):
				role = "gizmo"
			elif _roads.drag_begin(e.position):
				role = "rpoint"
			elif _tools.drag_begin(e.position):
				role = "drag"
			elif _box_mode:
				role = "rect"
			elif _top:
				role = "pan"
			else:
				role = "move" if e.position.x < _root.size.x * 0.4 else "look"
		_touches[e.index] = {"role": role, "from": e.position, "at": e.position, "moved": false, "button": under, "scroll": scroll}
		_pinch = 0.0
		return
	if not _touches.has(e.index):
		return
	var t: Dictionary = _touches[e.index]
	_touches.erase(e.index)
	if t["role"] == "move":
		_move = Vector2.ZERO
	if e.canceled:
		_gizmo.cancel()
		_sculpt.end()
		_paint.end()
		_rect = Rect2()
		_overlay.queue_redraw()
		return
	var button: Button = t["button"]
	if t["role"] == "panel" and t["moved"]:
		return   # it was a scroll
	if t["role"] == "gizmo":
		_gizmo.end()
		return
	if t["role"] == "sculpt":
		_sculpt.end()
		_paint.end()
		return
	if t["role"] == "rpoint":
		_roads.drag_end(e.position if t["moved"] else t["from"])
		return
	if t["role"] == "drag":
		if t["moved"]:
			_tools.drag_end(e.position)
		_overlay.queue_redraw()
		return
	if button != null:
		if not button.disabled and button.get_global_rect().has_point(e.position):
			button.pressed.emit()
	elif t["role"] == "rect" and t["moved"]:
		_select_rect(_rect)
		_rect = Rect2()
	elif not t["moved"]:
		if t["role"] == "map":
			if _map.get_global_rect().has_point(e.position):
				_go(_map.to_world(e.position))
		else:
			_tap(e.position)
	_overlay.queue_redraw()


func _on_drag(e: InputEventScreenDrag) -> void:
	if not _touches.has(e.index):
		return
	var t: Dictionary = _touches[e.index]
	t["at"] = e.position
	var from: Vector2 = t["from"]
	if e.position.distance_to(from) > TAP_SLOP:
		t["moved"] = true
	if t["role"] == "sculpt":
		if _brush() != null:
			_brush().move(e.position)
		return
	if t["role"] == "gizmo":
		_gizmo.drag(e.position)
		return
	if not t["moved"]:
		return
	match t["role"]:
		"panel":
			if t["scroll"] != null:
				(t["scroll"] as ScrollContainer).scroll_vertical -= int(e.relative.y)
			elif _studio.visible:
				_studio.orbit(e.relative)
		"drag":
			_tools.drag_to(e.position)
		"rpoint":
			_roads.drag_to(e.position)
		"move":
			_move = ((e.position - from) / 70.0).limit_length(1.0)
		"look":
			_look(e.relative)
		"rect":
			_rect = Rect2(from, e.position - from).abs()
		"pan":
			var pans := _touches.values().filter(func(o): return o["role"] == "pan")
			if pans.size() >= 2:
				var d: float = (pans[0]["at"] as Vector2).distance_to(pans[1]["at"])
				if _pinch > 0.0 and d > 1.0:
					var p := _cam.global_position
					var ground := _ground_y(p)
					p.y = ground + clampf((p.y - ground) * _pinch / d, 30.0, 15000.0)
					_cam.global_position = p
				_pinch = d
				for o in pans:
					o["moved"] = true
			else:
				var height := _cam.global_position.y - _ground_y(_cam.global_position)
				var per_px := 2.0 * height * tan(deg_to_rad(_cam.fov * 0.5)) / _root.size.y
				_cam.global_position += Vector3(-e.relative.x, 0, -e.relative.y) * per_px
	_overlay.queue_redraw()


func _draw_overlay() -> void:
	if _brush() == null and not _roads.on and not _map_panel.visible:
		_gizmo.draw(_overlay)
	if _rect.has_area():
		_overlay.draw_rect(_rect, Color(1.0, 0.85, 0.1, 0.15))
		_overlay.draw_rect(_rect, Color(1.0, 0.85, 0.1), false, 2.0)
	for t in _touches.values():
		if t["role"] == "move" and t["moved"]:
			_overlay.draw_arc(t["from"], 70.0, 0.0, TAU, 32, Color(1, 1, 1, 0.5), 2.0)
			_overlay.draw_circle((t["from"] as Vector2) + _move * 70.0, 22.0, Color(1, 1, 1, 0.45))


# ───────────── selection ─────────────
func _tap(at: Vector2) -> void:
	if _roads.tap(at):
		return
	if _tools.tap(at):
		return
	if _bld.tap(at):
		return
	var key := _index.pick(_cam.project_ray_origin(at), _cam.project_ray_normal(at))
	var many := _multi or Input.is_key_pressed(KEY_SHIFT)
	if not many:
		_selected.clear()
	if not key.is_empty() and not History.deleted_keys().has(key):
		if _selected.has(key):
			_selected.erase(key)
		else:
			_selected[key] = true
	_after_selection()


func _select_rect(rect: Rect2) -> void:
	if not _multi and not Input.is_key_pressed(KEY_SHIFT):
		_selected.clear()
	var gone := History.deleted_keys()
	for key in _index.in_rect(_cam, rect):
		if not gone.has(key):
			_selected[key] = true
	_after_selection()


func _after_selection() -> void:
	_roads.refresh()
	_bld.refresh()
	_redraw_selection()
	_sync_buttons()
	if _selected.is_empty():
		_say("ما فيه شيء محدد")
	elif _selected.size() == 1:
		var item: Dictionary = _index.by_key[_selected.keys()[0]]
		var c: Vector3 = item["c"]
		_say("%s #%d (%s)  |  %d ، %d" % [Index.NAMES[item["cat"]], item["id"], Index.AREA_NAMES[item["area"]], int(c.x), int(c.z)])
	else:
		_say("محدد: %d" % _selected.size())


func _redraw_selection() -> void:
	var mesh := ArrayMesh.new()
	var groups := [[_selected.keys(), _sel_mat], [History.deleted_keys(), _gone_mat]]
	if not _ghost_lines.is_empty():
		groups.append([[], _ghost_mat])
	for g in groups:
		var pts := _ghost_lines.duplicate() if g[1] == _ghost_mat else PackedVector3Array()
		var keys: Array = g[0]
		for i in mini(keys.size(), MAX_SHOWN):
			if _index.by_key.has(keys[i]):
				_index.wire(_index.by_key[keys[i]], pts)
		if pts.is_empty():
			continue
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = pts
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
		mesh.surface_set_material(mesh.get_surface_count() - 1, g[1])
	_lines_node.mesh = mesh


# ───────────── delete / undo / redo ─────────────
func _delete() -> void:
	if _selected.is_empty():
		return
	var list: Array = []
	for key in _selected:
		list.append(_index.by_key[key])
	var n := History.delete(list)
	_selected.clear()
	_changed()
	_say("انحذف %d" % n)


func _undo() -> void:
	var n := History.undo()
	_changed()
	if n > 0:
		_say("تراجع: %d" % n)


func _redo() -> void:
	var n := History.redo()
	_changed()
	if n > 0:
		_say("إعادة: %d" % n)


## After any edit: the placed assets, the pickable shapes and the buttons follow the project.
func _changed() -> void:
	_tools._placed.sync()
	_roads._roads.sync()
	var old := _index.by_key
	_index.build(_host)
	for key in History.deleted_keys():   # keep their red outline
		if old.has(key) and not _index.by_key.has(key) and not old[key]["cat"] in ["assets", "eroads"]:
			_index.by_key[key] = old[key]
	for key in _selected.keys():
		if not _index.by_key.has(key):
			_selected.erase(key)
	_redraw_selection()
	_sync_buttons()
	_roads.refresh()
	_bld.refresh()
	if _live:
		_rebuild_in = 1.2   # several quick edits make one rebuild


## The districts that changed are built again (force: also re-seat the ones on the terrain).
func _rebuild(force: bool) -> void:
	_rebuild_in = -1.0
	_host.refresh_city(force)
	_index.build(_host)
	_redraw_selection()
	_bld.refresh()
