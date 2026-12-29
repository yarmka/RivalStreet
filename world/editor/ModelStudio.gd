extends PanelContainer
## Model studio: build a model out of parts, preview it, save it into the asset library and place it.
## Buttons and LineEdits only: the editor handles touch itself (emulate_mouse_from_touch is off).

const Library = preload("res://world/editor/AssetLibrary.gd")
const EditorTheme = preload("res://world/editor/EditorTheme.gd")

const SHAPES := {"box": "صندوق", "cyl": "أسطوانة", "sphere": "كرة", "cone": "مخروط", "wedge": "سقف مثلث",
	"ramp": "منحدر", "torus": "حلقة", "capsule": "كبسولة"}
const COLORS := ["#e8e4da", "#b9b4aa", "#6e6a66", "#2b2b2e", "#c9986a", "#8a5a36", "#b5482f", "#d9a441",
	"#4f7a3a", "#2f6f8f", "#27466e", "#7db7d9"]
const FINISH := ["مطفي", "لامع", "معدن", "زجاج", "مضيء"]
const CATS := ["buildings", "props", "fences", "signs", "lights"]
const STEPS := [0.1, 0.25, 0.5, 1.0, 5.0]

var ed
var _parts: Array = []      # {t, p, s, r, c, f}
var _sel := -1
var _undo: Array = []
var _step := 2
var _cat := 0
var _view: SubViewport
var _cam: Camera3D
var _holder: Node3D
var _yaw := 0.7
var _pitch := -0.45
var _dist := 14.0
var _name: LineEdit
var _list: VBoxContainer
var _values := {}
var _saved_rows: VBoxContainer
var _msg: Label
var _step_btn: Button
var _cat_btn: Button


func setup(editor) -> void:
	ed = editor
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	visible = false
	var main := VBoxContainer.new()
	add_child(main)
	var head := HFlowContainer.new()
	main.add_child(head)
	_label(head, "استوديو المجسمات")
	_name = LineEdit.new()
	_name.placeholder_text = "اسم المجسم"
	_name.custom_minimum_size.x = 180.0
	head.add_child(_name)
	_cat_btn = _button(head, "", func():
		_cat = (_cat + 1) % CATS.size()
		_refresh())
	_button(head, "حفظ المجسم", func(): save_model(false))
	_button(head, "حفظ ووضعه", func(): save_model(true))
	_button(head, "جديد", func():
		_remember()
		_parts.clear()
		_sel = -1
		_name.text = ""
		_refresh())
	_button(head, "تراجع", _back)
	_button(head, "إغلاق ×", func(): visible = false)

	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.layout_direction = Control.LAYOUT_DIRECTION_LTR
	main.add_child(body)

	var left := _column(body, 190.0)
	_label(left, "أضف قطعة")
	var grid := GridContainer.new()
	grid.columns = 2
	left.add_child(grid)
	for t in SHAPES:
		var b := _button(grid, SHAPES[t], add_part.bind(t))
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_label(left, "القطع")
	_list = VBoxContainer.new()
	left.add_child(_list)
	_label(left, "مجسماتي (للتعديل)")
	_saved_rows = VBoxContainer.new()
	left.add_child(_saved_rows)

	var mid := VBoxContainer.new()
	mid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(mid)
	var box := SubViewportContainer.new()
	box.stretch = true
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	mid.add_child(box)
	_view = SubViewport.new()
	_view.own_world_3d = true
	_view.msaa_3d = Viewport.MSAA_2X
	box.add_child(_view)
	_build_stage()
	var nav := HFlowContainer.new()
	mid.add_child(nav)
	for n in [["◄", -0.3, 0.0, 1.0], ["►", 0.3, 0.0, 1.0], ["▲", 0.0, -0.2, 1.0], ["▼", 0.0, 0.2, 1.0], ["قرّب", 0.0, 0.0, 0.8], ["بعّد", 0.0, 0.0, 1.25]]:
		_button(nav, n[0], func():
			_yaw += float(n[1])
			_pitch = clampf(_pitch + float(n[2]), -1.45, 0.2)
			_dist = clampf(_dist * float(n[3]), 2.0, 150.0)
			_aim())
	_msg = _label(mid, "اسحب على المعاينة للتدوير")

	var right := _column(body, 250.0)
	_step_btn = _button(right, "", func():
		_step = (_step + 1) % STEPS.size()
		_refresh())
	for row in [["p", "الموضع"], ["s", "المقاس"], ["r", "الدوران"]]:
		_label(right, row[1])
		for i in 3:
			var line := HBoxContainer.new()
			line.layout_direction = Control.LAYOUT_DIRECTION_LTR
			right.add_child(line)
			_label(line, "XYZ"[i])
			var key: String = row[0]
			_button(line, "−", _nudge.bind(key, i, -1.0))
			var f := LineEdit.new()
			f.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			f.text_submitted.connect(_typed.bind(key, i))
			f.focus_exited.connect(func(): _typed(f.text, key, i))
			line.add_child(f)
			_values[key + str(i)] = f
			_button(line, "+", _nudge.bind(key, i, 1.0))
	_label(right, "اللون")
	var cg := GridContainer.new()
	cg.columns = 6
	right.add_child(cg)
	for c in COLORS:
		var b := _button(cg, "", _set_value.bind("c", c))
		b.custom_minimum_size = Vector2(34, 30)
		for state in ["normal", "hover", "pressed"]:
			b.add_theme_stylebox_override(state, EditorTheme.box(Color(c), 4.0))
	var hex := LineEdit.new()
	hex.placeholder_text = "#RRGGBB"
	hex.text_submitted.connect(func(t):
		if Color.html_is_valid(t):
			_set_value("c", t))
	right.add_child(hex)
	var fg := HFlowContainer.new()
	right.add_child(fg)
	for i in FINISH.size():
		_button(fg, FINISH[i], _set_value.bind("f", i))
	var ops := HFlowContainer.new()
	right.add_child(ops)
	_button(ops, "تكرار", _copy_part.bind(false))
	_button(ops, "مرآة X", _copy_part.bind(true))
	_button(ops, "على الأرض", _ground)
	_button(ops, "حذف القطعة", _erase)
	_refresh()


func _column(parent: Node, width: float) -> VBoxContainer:
	var sc := ScrollContainer.new()
	sc.custom_minimum_size.x = width
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	parent.add_child(sc)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(v)
	return v


func _label(parent: Node, text: String) -> Label:
	var l := Label.new()
	l.text = text
	parent.add_child(l)
	return l


func _button(parent: Node, text: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(34, 32)
	b.pressed.connect(action)
	parent.add_child(b)
	return b


func _build_stage() -> void:
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color("#222833")
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.55, 0.58, 0.65)
	_view.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(-0.9, 0.6, 0.0)
	_view.add_child(sun)
	var im := ImmediateMesh.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0.4, 0.45, 0.55)
	im.surface_begin(Mesh.PRIMITIVE_LINES, mat)
	for i in range(-10, 11):
		for v in [Vector3(i, 0, -10), Vector3(i, 0, 10), Vector3(-10, 0, i), Vector3(10, 0, i)]:
			im.surface_add_vertex(v)
	im.surface_end()
	var floor_lines := MeshInstance3D.new()
	floor_lines.mesh = im
	_view.add_child(floor_lines)
	_holder = Node3D.new()
	_view.add_child(_holder)
	_cam = Camera3D.new()
	_view.add_child(_cam)
	_aim()


func _aim() -> void:
	var basis_ := Basis.from_euler(Vector3(_pitch, _yaw, 0))
	_cam.transform = Transform3D(basis_, Vector3(0, 2, 0) + basis_.z * _dist)


func orbit(rel: Vector2) -> void:
	_yaw -= rel.x * 0.008
	_pitch = clampf(_pitch - rel.y * 0.006, -1.45, 0.2)
	_aim()


func open() -> void:
	visible = true
	_list_saved()
	_refresh()


# ───────────── parts ─────────────
func _remember() -> void:
	_undo.append([_parts.duplicate(true), _sel])
	if _undo.size() > 50:
		_undo.pop_front()


func _back() -> void:
	if _undo.is_empty():
		return
	var last: Array = _undo.pop_back()
	_parts = last[0]
	_sel = last[1]
	_refresh()


func add_part(t: String) -> void:
	_remember()
	_parts.append({"t": t, "p": [0.0, 1.0, 0.0], "s": [2.0, 2.0, 2.0], "r": [0.0, 0.0, 0.0], "c": COLORS[0], "f": 0})
	_sel = _parts.size() - 1
	_refresh()


func _nudge(key: String, i: int, way: float) -> void:
	if _sel < 0:
		return
	var by: float = 15.0 if key == "r" else STEPS[_step]
	_change(key, i, float(_parts[_sel][key][i]) + by * way)


func _typed(text: String, key: String, i: int) -> void:
	if _sel >= 0 and text.is_valid_float() and text != str(snappedf(_parts[_sel][key][i], 0.001)):
		_change(key, i, text.to_float())


func _change(key: String, i: int, x: float) -> void:
	_remember()
	_parts[_sel][key][i] = clampf(x, 0.05, 200.0) if key == "s" else x
	_refresh()


func _set_value(key: String, value: Variant) -> void:
	if _sel < 0:
		return
	_remember()
	_parts[_sel][key] = value
	_refresh()


func _copy_part(mirror: bool) -> void:
	if _sel < 0:
		return
	_remember()
	var p: Dictionary = _parts[_sel].duplicate(true)
	if mirror:
		p["p"][0] = -float(p["p"][0])
		p["r"][1] = -float(p["r"][1])
		p["r"][2] = -float(p["r"][2])
	else:
		p["p"][0] = float(p["p"][0]) + float(p["s"][0])
	_parts.append(p)
	_sel = _parts.size() - 1
	_refresh()


func _ground() -> void:
	if _sel >= 0:
		_change("p", 1, float(_parts[_sel]["s"][1]) * 0.5)


func _erase() -> void:
	if _sel < 0:
		return
	_remember()
	_parts.remove_at(_sel)
	_sel = mini(_sel, _parts.size() - 1)
	_refresh()


func _drop(parent: Node) -> void:
	for c in parent.get_children():
		parent.remove_child(c)
		c.queue_free()


func _refresh() -> void:
	_cat_btn.text = "التصنيف: " + Library.title_of(CATS[_cat])
	_step_btn.text = "خطوة التحريك: %s م" % str(STEPS[_step])
	_drop(_list)
	for i in _parts.size():
		var b := _button(_list, "%d. %s" % [i + 1, SHAPES[_parts[i]["t"]]], func():
			_sel = i
			_refresh.call_deferred())
		EditorTheme.mark(b, i == _sel)
	for id in _values:
		var f: LineEdit = _values[id]
		f.editable = _sel >= 0
		if not f.has_focus():
			f.text = "" if _sel < 0 else str(snappedf(_parts[_sel][id[0]][int(id[1])], 0.001))
	_drop(_holder)
	for i in _parts.size():
		var mi := MeshInstance3D.new()
		mi.mesh = _bake([_parts[i]])
		_holder.add_child(mi)
		if i == _sel:
			var glow := StandardMaterial3D.new()
			glow.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			glow.albedo_color = Color(1.0, 0.8, 0.1, 0.3)
			mi.material_overlay = glow


# ───────────── mesh ─────────────
static func _primitive(t: String) -> PrimitiveMesh:
	match t:
		"cyl", "cone":
			var c := CylinderMesh.new()
			c.top_radius = 0.0 if t == "cone" else 0.5
			c.bottom_radius = 0.5
			c.height = 1.0
			c.radial_segments = 24
			return c
		"sphere":
			var s := SphereMesh.new()
			s.radius = 0.5
			s.height = 1.0
			s.radial_segments = 24
			s.rings = 12
			return s
		"wedge", "ramp":
			var w := PrismMesh.new()
			w.left_to_right = 0.0 if t == "ramp" else 0.5
			return w
		"torus":
			var o := TorusMesh.new()
			o.inner_radius = 0.3
			o.outer_radius = 0.5
			return o
		"capsule":
			var k := CapsuleMesh.new()
			k.radius = 0.25
			k.height = 1.0
			return k
	return BoxMesh.new()


static func _material(color: String, finish: int) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(color)
	m.roughness = [0.9, 0.25, 0.35, 0.08, 0.6][finish]
	m.metallic = 0.85 if finish == 2 else 0.0
	if finish == 3:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.albedo_color.a = 0.4
	elif finish == 4:
		m.emission_enabled = true
		m.emission = Color(color)
		m.emission_energy_multiplier = 2.0
	return m


## One mesh, one surface per colour + finish (few draw calls however many parts).
static func _bake(parts: Array) -> ArrayMesh:
	var groups := {}
	for q in parts:
		var key := "%s|%d" % [q["c"], int(q["f"])]
		if not groups.has(key):
			groups[key] = [PackedVector3Array(), PackedVector3Array(), PackedVector2Array(), PackedInt32Array(), q]
		var g: Array = groups[key]
		var a := _primitive(q["t"]).get_mesh_arrays()
		var rot := Basis.from_euler(Vector3(deg_to_rad(q["r"][0]), deg_to_rad(q["r"][1]), deg_to_rad(q["r"][2])))
		var b := rot * Basis.from_scale(Vector3(q["s"][0], q["s"][1], q["s"][2]))
		var nb := b.inverse().transposed()
		var at := Vector3(q["p"][0], q["p"][1], q["p"][2])
		var base: int = g[0].size()
		for v in a[Mesh.ARRAY_VERTEX]:
			g[0].append(b * v + at)
		for n in a[Mesh.ARRAY_NORMAL]:
			g[1].append((nb * n).normalized())
		g[2].append_array(a[Mesh.ARRAY_TEX_UV])
		for i in a[Mesh.ARRAY_INDEX]:
			g[3].append(base + i)
	var mesh := ArrayMesh.new()
	for g in groups.values():
		var arr: Array = []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = g[0]
		arr[Mesh.ARRAY_NORMAL] = g[1]
		arr[Mesh.ARRAY_TEX_UV] = g[2]
		arr[Mesh.ARRAY_INDEX] = g[3]
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		mesh.surface_set_material(mesh.get_surface_count() - 1, _material(g[4]["c"], int(g[4]["f"])))
	return mesh


# ───────────── save / load ─────────────
## From the Godot editor: a .tscn inside the project. On an exported build: a .glb on the device.
func save_model(then_place: bool) -> void:
	var title := _name.text.strip_edges()
	if _parts.is_empty() or title.is_empty():
		_msg.text = "اكتب اسم المجسم وأضف قطعة على الأقل"
		return
	var in_project := OS.has_feature("editor")
	var file := title.validate_filename()
	var cat: String = CATS[_cat]
	var root_dir := Library.RES_ROOT if in_project else Library.USER_ROOT
	var base := root_dir + cat + "/" + file
	DirAccess.make_dir_recursive_absolute(base.get_base_dir())
	var root := Node3D.new()
	root.name = "Model"
	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	mi.mesh = _bake(_parts)
	root.add_child(mi)
	mi.owner = root
	var path := base + (".tscn" if in_project else ".glb")
	var err := OK
	if in_project:
		var ps := PackedScene.new()
		err = ps.pack(root)
		if err == OK:
			err = ResourceSaver.save(ps, path)
	else:
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		err = doc.append_from_scene(root, state)
		if err == OK:
			err = doc.write_to_filesystem(state, path)
	root.free()
	if err != OK:
		_msg.text = "فشل الحفظ: " + error_string(err)
		return
	_write(base + ".json", {"name": title, "collision": "mesh"})
	_write(base + ".model", {"parts": _parts})
	if in_project:
		ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REPLACE)
	Library.rescan()
	var id := ("res:" if in_project else "user:") + path.trim_prefix(root_dir)
	ed._tools._placed.forget(id)
	_list_saved()
	_msg.text = "انحفظ: " + path
	if then_place:
		visible = false
		ed._tools._pick_asset(id)


func _write(path: String, data: Dictionary) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(data))


func _list_saved() -> void:
	_drop(_saved_rows)
	for root_dir in [Library.RES_ROOT, Library.USER_ROOT]:
		for cat in CATS:
			var dir: String = root_dir + cat + "/"
			if not DirAccess.dir_exists_absolute(dir):
				continue
			for file in DirAccess.get_files_at(dir):
				if file.ends_with(".model"):
					_button(_saved_rows, file.get_basename(), _load_model.bind(dir + file, cat))


func _load_model(path: String, cat: String) -> void:
	var d = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not d is Dictionary or not d.get("parts") is Array:
		_msg.text = "ملف المجسم تالف"
		return
	_remember()
	_parts = d["parts"]
	_sel = 0 if not _parts.is_empty() else -1
	_name.text = path.get_file().get_basename()
	_cat = CATS.find(cat)
	_refresh.call_deferred()
