extends Node
## City editor, section 6: the paint brush. Ground materials, automatic colouring by slope / height, and vegetation
## (trees, grass, rocks, eraser). One stroke = one undo step.

const History = preload("res://world/editor/EditorHistory.gd")
const Library = preload("res://world/editor/AssetLibrary.gd")
const EditorTheme = preload("res://world/editor/EditorTheme.gd")
const VegPaint = preload("res://world/maps/rival/VegPaint.gd")
const GROUND := [["m1", "عشب"], ["m2", "رمل"], ["m3", "صخر"], ["m4", "تراب"], ["m5", "أسفلت"], ["m6", "رصيف"],
	["custom", "خامتي"], ["auto", "تلقائي"], ["clear", "مسح الدهان"]]
const PLANTS := [["trees", "شجر"], ["grass", "عشب"], ["rocks", "صخور"], ["erase", "ممحاة"], ["natural", "الطبيعي"]]
const SPECIES := [[-1, "مشكل"], [0, "نخيل"], [1, "بلوط"], [2, "بتولا"], [3, "قيقب"], [4, "تنوب"]]
const SIZES := [2.0, 4.0, 8.0, 15.0, 25.0, 40.0, 60.0, 100.0]
const DAB_EVERY := 0.09

var on := false
var camera_only := false
var panel: PanelContainer
var _ed
var _t
var _tool := "m1"
var _veg_tab := false
var _size := 3
var _strength := 0.6
var _soft := 0.5
var _square := false
var _species := 0
var _tree_size := 1.0
var _vary := 0.3
var _rock_deg := 32.0      # auto: steeper than this is rock
var _sand_h := 3.0         # auto: lower than this is sand
var _custom := 0
var _custom_mat := -1
var _rng := RandomNumberGenerator.new()
var _buttons := {}
var _tabs: Array = []
var _ring: MeshInstance3D
var _at = null
var _painting := false
var _wait := 0.0
var _grass_wait := 0.0
var _tiles := {}           # tile -> snapshot before the stroke
var _cells := {}           # vegetation cell -> list before the stroke
var _area := Rect2()       # where vegetation changed in this stroke


func setup(editor) -> void:
	_ed = editor
	_t = editor._host
	_rng.randomize()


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
	_tabs = _ed._terrain_tabs(box)
	var top := _grid(box)
	_button(top, "cam", "", func():
		camera_only = not camera_only
		_sync())
	for list in [GROUND, PLANTS]:
		var grid := _grid(box)
		_buttons["grid%d" % int(list == PLANTS)] = grid
		for t in list:
			var id: String = t[0]
			_button(grid, id, t[1], func():
				if id == "custom":
					_next_custom()
				else:
					_tool = id
				_sync())
	var row := _grid(box)
	_button(row, "size-", "حجم −", func(): _step("_size", -1))
	_button(row, "size+", "حجم +", func(): _step("_size", 1))
	_button(row, "shape", "", func():
		_square = not _square
		_sync())
	_button(row, "str-", "قوة −", func(): _step("_strength", -0.1))
	_button(row, "str+", "قوة +", func(): _step("_strength", 0.1))
	_button(row, "species", "", func():
		_species = (_species + 1) % SPECIES.size()
		_sync())
	_button(row, "a-", "", func(): _option(0, -1))
	_button(row, "a+", "", func(): _option(0, 1))
	_button(row, "soft", "", func():
		_soft = fmod(_soft + 0.25, 1.25)
		_sync())
	_button(row, "b-", "", func(): _option(1, -1))
	_button(row, "b+", "", func(): _option(1, 1))
	_buttons["info"] = Label.new()
	box.add_child(_buttons["info"])
	_ring = MeshInstance3D.new()
	_ring.mesh = ImmediateMesh.new()
	_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1.0, 0.5, 0.9)
	mat.no_depth_test = true
	_ring.material_override = mat
	_t.add_child(_ring)
	_sync()


func _grid(box: Node) -> GridContainer:
	var g := GridContainer.new()
	g.columns = 3
	box.add_child(g)
	return g


func _button(parent: Node, id: String, text: String, action: Callable) -> void:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(74, 28)
	b.pressed.connect(action)
	parent.add_child(b)
	_buttons[id] = b


func _set_tab(veg: bool) -> void:
	_veg_tab = veg
	_tool = "trees" if veg else "m1"
	_sync()


func _step(what: String, by: float) -> void:
	if what == "_size":
		_size = clampi(_size + int(by), 0, SIZES.size() - 1)
	else:
		_strength = clampf(_strength + by, 0.1, 1.0)
	_sync()


## The two extra settings: tree size and variation, or the limits of the automatic colouring.
func _option(which: int, dir: int) -> void:
	if _veg_tab:
		if which == 0:
			_tree_size = clampf(_tree_size + dir * 0.15, 0.4, 2.2)
		else:
			_vary = clampf(_vary + dir * 0.1, 0.0, 0.6)
	elif which == 0:
		_rock_deg = clampf(_rock_deg + dir * 3.0, 10.0, 60.0)
	else:
		_sand_h = clampf(_sand_h + dir * 1.0, 0.0, 30.0)
	_sync()


func _next_custom() -> void:
	var list := Library.entries("textures")
	if list.is_empty():
		_ed._say("ضع صورة في city_assets/textures أولاً")
		return
	if _tool == "custom":
		_custom = (_custom + 1) % list.size()
	_custom %= list.size()
	_custom_mat = _t.paint.custom_id(list[_custom]["id"])
	if _custom_mat < 0:
		_ed._say("تعذر استخدام هذه الخامة (الحد 8 خامات)")
	else:
		_ed._say("الخامة: %s" % list[_custom]["name"])
	_tool = "custom"


func _sync() -> void:
	_ed._mark_tabs(_tabs, 1 if _veg_tab else 2)
	for t in GROUND + PLANTS:
		EditorTheme.mark(_buttons[t[0]], _tool == t[0])
	_buttons["grid0"].visible = not _veg_tab
	_buttons["grid1"].visible = _veg_tab
	for t in GROUND + PLANTS:
		(_buttons[t[0]] as Button).text = t[1]
	_buttons["shape"].text = "مربع" if _square else "دائرة"
	_buttons["cam"].text = "كاميرا ✓" if camera_only else "كاميرا"
	_buttons["species"].text = SPECIES[_species][1]
	_buttons["species"].visible = _veg_tab
	_buttons["soft"].text = "حواف %d%%" % roundi(_soft * 100)
	var names := ["شجرة", "تفاوت"] if _veg_tab else ["ميل الصخر", "حد الرمل"]
	for i in 2:
		var key: String = ["a", "b"][i]
		_buttons[key + "-"].text = names[i] + " −"
		_buttons[key + "+"].text = names[i] + " +"
	var extra := "الشجرة %d%% ± %d%%" % [roundi(_tree_size * 100), roundi(_vary * 100)] if _veg_tab \
			else "صخر فوق %d° | رمل تحت %d م" % [int(_rock_deg), int(_sand_h)]
	_buttons["info"].text = "الحجم %d م | القوة %d%%\n%s" % [int(SIZES[_size]), roundi(_strength * 100), extra]
	panel.reset_size()
	_draw_ring()


func toggle() -> void:
	end()
	on = not on
	panel.visible = on
	_at = null
	_draw_ring()
	if on:
		_ed._say("اسحب على الأرض. «كاميرا» للتنقل بدون دهان")


func close() -> void:
	end()
	_ring.queue_free()


# ───────────── stroke ─────────────
func begin(screen: Vector2) -> void:
	move(screen)
	if _at == null or (_tool == "custom" and _custom_mat < 0):
		return
	_painting = true
	_wait = 0.0
	_grass_wait = 0.0
	_area = Rect2()


func move(screen: Vector2) -> void:
	_at = _ed._tools._screen_point(screen, false)
	_draw_ring()


func end() -> void:
	if not _painting:
		return
	_painting = false
	var step := flush()
	if not step.is_empty():
		History.push(step)
	_ed._sync_buttons()


## Closes the changes made so far and returns their undo entries.
func flush() -> Array:
	var step: Array = []
	for key in _tiles:
		var after: Dictionary = _t.paint.snapshot(key)
		if after != _tiles[key]:
			_t.paint.store(key)
			step.append({"paint": key, "before": _tiles[key], "after": after})
	for key in _cells:
		var after: Array = _t.veg.cells.get(key, [])
		if after != _cells[key]:
			step.append({"veg": key, "before": _cells[key], "after": after})
	_tiles.clear()
	_cells.clear()
	if _area.has_area():
		_t.refresh_vegetation(_area, false)
	_area = Rect2()
	return step


## Sculpting clears the plants under the brush (restore = the natural vegetation comes back).
func clear_dab(c: Vector2, r: float, restore: bool) -> void:
	var lo: Vector2i = _t.node_of(c - Vector2.ONE * r).clamp(Vector2i.ONE * 2, _t.node_max())
	var hi: Vector2i = (_t.node_of(c + Vector2.ONE * r) + Vector2i.ONE).clamp(Vector2i.ONE * 2, _t.node_max())
	var keys: Array = []
	for tz in range(floori((lo.y - 1) / 80.0), floori(hi.y / 80.0) + 1):
		for tx in range(floori((lo.x - 1) / 80.0), floori(hi.x / 80.0) + 1):
			keys.append(Vector2i(tx, tz))
	var map = _t.paint
	if not map.room_for(keys):
		_ed._say("وصلت حد المساحة المدهونة: ما قدرت أشيل النبات")
		return
	for k in keys:
		if not _tiles.has(k):
			_tiles[k] = map.snapshot(k)
		map.ensure(k)
	for gz in range(lo.y, hi.y + 1):
		for gx in range(lo.x, hi.x + 1):
			if _t.node_pos(gx, gz).distance_to(c) < r:
				var v: Vector3i = map.get_node_value(gx, gz)
				v.z = 0 if restore else 1
				map.set_node_value(gx, gz, v)
	map.upload(keys)
	map.publish(keys)
	var rect := Rect2(c - Vector2.ONE * r, Vector2.ONE * r * 2.0)
	_area = rect if not _area.has_area() else _area.merge(rect)
	if restore or _t.veg == null:
		return
	var a := VegPaint.cell_of(c.x - r, c.y - r)
	var b := VegPaint.cell_of(c.x + r, c.y + r)
	for cz in range(a.y, b.y + 1):
		for cx in range(a.x, b.x + 1):
			var key := Vector2i(cx, cz)
			if not _t.veg.cells.has(key):
				continue
			var list := _cell_list(key)
			var kept := list.filter(func(e): return Vector2(e[1], e[2]).distance_to(c) > r)
			if kept.size() != list.size():
				_t.veg.set_cell(key, kept)


func _process(delta: float) -> void:
	if not _painting or _at == null:
		return
	_wait -= delta
	_grass_wait -= delta
	if _wait > 0.0:
		return
	_wait = DAB_EVERY
	match _tool:
		"trees": _plant(_at, false)
		"rocks": _plant(_at, true)
		"erase":
			_remove(_at)
			_dab(_at)
		_: _dab(_at)
	if _tool == "grass" and _grass_wait <= 0.0:   # show the grass while painting
		_grass_wait = 0.5
		_t.refresh_vegetation(_area, true)
	_draw_ring()


func _weight(p: Vector2, centre: Vector2, r: float) -> float:
	var d := maxf(absf(p.x - centre.x), absf(p.y - centre.y)) if _square else p.distance_to(centre)
	if d >= r:
		return 0.0
	return 1.0 - smoothstep(1.0 - maxf(_soft, 0.02), 1.0, d / r)


## Ground materials and the vegetation byte, on the fine grid.
func _dab(c: Vector2) -> void:
	var r: float = SIZES[_size]
	var lo: Vector2i = _t.node_of(c - Vector2.ONE * r).clamp(Vector2i.ONE * 2, _t.node_max())
	var hi: Vector2i = (_t.node_of(c + Vector2.ONE * r) + Vector2i.ONE).clamp(Vector2i.ONE * 2, _t.node_max())
	var keys: Array = []
	for tz in range(floori((lo.y - 1) / 80.0), floori(hi.y / 80.0) + 1):
		for tx in range(floori((lo.x - 1) / 80.0), floori(hi.x / 80.0) + 1):
			keys.append(Vector2i(tx, tz))
	var p_map = _t.paint
	if not p_map.room_for(keys):
		_ed._say("وصلت حد المساحة المدهونة")
		return
	for k in keys:
		if not _tiles.has(k):
			_tiles[k] = p_map.snapshot(k)
		p_map.ensure(k)
	var step: float = (_t.node_pos(1, 0) - _t.node_pos(0, 0)).x
	for gz in range(lo.y, hi.y + 1):
		for gx in range(lo.x, hi.x + 1):
			var p: Vector2 = _t.node_pos(gx, gz)
			var f := _weight(p, c, r)
			if f <= 0.0:
				continue
			var v: Vector3i = p_map.get_node_value(gx, gz)
			var amount := f * _strength
			var mat := 0
			match _tool:
				"erase":
					if f > 0.2:
						v.z = 1
				"natural":
					if f > 0.2:
						v.z = 0
				"grass":
					if amount > 0.08:
						v.z = maxi(v.z if v.z >= 2 else 2, 2 + int(amount * 253.0))
				"clear":
					v.y = maxi(0, v.y - int(ceil(amount * 140.0)))
					if v.y == 0:
						v.x = 0
				"auto":
					var dx: float = _t.node_height(gx + 1, gz) - _t.node_height(gx - 1, gz)
					var dz: float = _t.node_height(gx, gz + 1) - _t.node_height(gx, gz - 1)
					var deg := rad_to_deg(atan(Vector2(dx, dz).length() / (2.0 * step)))
					var h: float = _t.node_height(gx, gz)
					mat = 3 if deg > _rock_deg else (2 if h < _sand_h else 1)
				"custom":
					mat = _custom_mat
				_:
					mat = int(_tool.substr(1))
			# another material only takes over a painted cell where the brush is strong enough
			if mat > 0 and (v.x == mat or v.y == 0 or f > 0.35):
				v.x = mat
				v.y = mini(255, v.y + int(ceil(amount * 140.0)))
			if mat in [5, 6] and f > 0.35:
				v.z = 1
			p_map.set_node_value(gx, gz, v)
	p_map.upload(keys)
	if _tool in ["erase", "natural", "grass", "m5", "m6"]:
		p_map.publish(keys)
		var rect := Rect2(c - Vector2.ONE * r, Vector2.ONE * r * 2.0)
		_area = rect if not _area.has_area() else _area.merge(rect)


func _cell_list(key: Vector2i) -> Array:
	if not _cells.has(key):
		_cells[key] = (_t.veg.cells.get(key, []) as Array).duplicate()
	return (_t.veg.cells.get(key, []) as Array).duplicate()


func _free_spot(p: Vector2, gap: float, rock: bool) -> bool:
	var c := VegPaint.cell_of(p.x, p.y)
	for dz in [-1, 0, 1]:
		for dx in [-1, 0, 1]:
			for e in _t.veg.cells.get(c + Vector2i(dx, dz), []):
				if (int(e[0]) == VegPaint.ROCK) == rock and p.distance_squared_to(Vector2(e[1], e[2])) < gap * gap:
					return false
	return true


func _plant(c: Vector2, rock: bool) -> void:
	var r: float = SIZES[_size]
	var gap := lerpf(9.0, 1.5, _strength) if rock else lerpf(14.0, 4.0, _strength)
	var tries := clampi(int(PI * r * r / (gap * gap) * 0.35), 1, 60)
	var changed := {}
	var added := 0
	for i in tries:
		var off := Vector2.from_angle(_rng.randf() * TAU) * sqrt(_rng.randf()) * r
		if _square:
			off = Vector2(_rng.randf_range(-r, r), _rng.randf_range(-r, r))
		var p := c + off
		if _t.veg.total + added >= VegPaint.MAX_ITEMS:
			_ed._say("وصلت حد الشجر والصخور")
			break
		if _t.height_at(p.x, p.y) < (-0.5 if rock else 0.6) or not _free_spot(p, gap, rock):
			continue
		var kind := VegPaint.ROCK
		var s := 1.0
		if rock:
			s = lerpf(0.3, 2.2, pow(_rng.randf(), 2.0)) * _tree_size
		else:
			var want: int = SPECIES[_species][0]
			kind = want if want >= 0 else _rng.randi_range(1, 4)
			s = _tree_size * _rng.randf_range(1.0 - _vary, 1.0 + _vary)
		var key := VegPaint.cell_of(p.x, p.y)
		var list := _cell_list(key)
		list.append([kind, snappedf(p.x, 0.1), snappedf(p.y, 0.1), snappedf(s, 0.01), snappedf(_rng.randf() * TAU, 0.01)])
		_t.veg.set_cell(key, list)
		added += 1


func _remove(c: Vector2) -> void:
	var r: float = SIZES[_size]
	var a := VegPaint.cell_of(c.x - r, c.y - r)
	var b := VegPaint.cell_of(c.x + r, c.y + r)
	for cz in range(a.y, b.y + 1):
		for cx in range(a.x, b.x + 1):
			var key := Vector2i(cx, cz)
			if not _t.veg.cells.has(key):
				continue
			var list := _cell_list(key)
			var kept := list.filter(func(e): return _weight(Vector2(e[1], e[2]), c, r) <= 0.2)
			if kept.size() != list.size():
				_t.veg.set_cell(key, kept)


func _draw_ring() -> void:
	if _ring == null:
		return
	var mesh := _ring.mesh as ImmediateMesh
	mesh.clear_surfaces()
	if not on or camera_only or _at == null:
		return
	var r: float = SIZES[_size]
	mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
	for i in 65:
		var dir := Vector2.from_angle(TAU * i / 64.0)
		if _square:
			dir /= maxf(absf(dir.x), absf(dir.y))
		var p: Vector2 = _at + dir * r
		mesh.surface_add_vertex(Vector3(p.x, maxf(_t.height_at(p.x, p.y), 0.0) + 0.5, p.y))
	mesh.surface_end()
