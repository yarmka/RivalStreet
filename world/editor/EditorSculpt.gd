extends Node
## City editor, section 5: sculpting brush (raise, lower, smooth, flatten, ramp, noise, erosion, water, fill the sea,
## holes, restore). One stroke = one undo step. Heights are changed on the fine grid of TerrainDetail.

const EditorTheme = preload("res://world/editor/EditorTheme.gd")
const History = preload("res://world/editor/EditorHistory.gd")
const TOOLS := [["raise", "رفع"], ["lower", "خفض"], ["smooth", "تنعيم"], ["flat", "تسوية"], ["ramp", "منحدر"], ["noise", "جبال"],
	["erode", "تعرية"], ["water", "حفر ماء"], ["land", "ردم البحر"], ["hole", "فتحة"], ["unhole", "سد الفتحة"], ["reset", "الأصلي"]]
const SIZES := [4.0, 8.0, 15.0, 25.0, 40.0, 60.0, 100.0]
const DAB_EVERY := 0.09

var on := false
var clear_plants := true
var camera_only := false     # touches move / look instead of painting
var panel: PanelContainer
var _ed                      # CityEditor
var _t                       # RivalTerrain
var _tool := "raise"
var _size := 3
var _strength := 0.5
var _soft := 0.7
var _square := false
var _noise := FastNoiseLite.new()
var _buttons := {}
var _ring: MeshInstance3D
var _at = null               # Vector2 under the finger, null = none
var _stroke := {}            # tile -> snapshot before the stroke
var _painting := false
var _wait := 0.0
var _level := 0.0            # flatten: the height where the stroke began
var _ramp_from = null


func setup(editor) -> void:
	_ed = editor
	_t = editor._host
	_noise.frequency = 0.025
	_noise.fractal_octaves = 4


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
	_ed._mark_tabs(_ed._terrain_tabs(box), 0)
	var grid := GridContainer.new()
	grid.columns = 3
	box.add_child(grid)
	for t in TOOLS:
		var id: String = t[0]
		_button(grid, id, t[1], func():
			_tool = id
			_ramp_from = null
			_sync())
	var row := GridContainer.new()
	row.columns = 3
	box.add_child(row)
	_button(row, "size-", "حجم −", func(): _step(-1, 0.0, 0.0))
	_button(row, "size+", "حجم +", func(): _step(1, 0.0, 0.0))
	_button(row, "shape", "", func():
		_square = not _square
		_sync())
	_button(row, "str-", "قوة −", func(): _step(0, -0.1, 0.0))
	_button(row, "str+", "قوة +", func(): _step(0, 0.1, 0.0))
	_button(row, "cam", "", func():
		camera_only = not camera_only
		_sync())
	_button(row, "soft-", "نعومة −", func(): _step(0, 0.0, -0.15))
	_button(row, "soft+", "نعومة +", func(): _step(0, 0.0, 0.15))
	_button(box, "plants", "", func():
		clear_plants = not clear_plants
		_sync())
	var hint := Label.new()
	hint.text = "يسار: نحت | Shift: تنعيم | Ctrl: عكس\nيمين مستمر: كاميرا | [ ] الحجم"
	box.add_child(hint)
	_buttons["info"] = Label.new()
	box.add_child(_buttons["info"])
	_ring = MeshInstance3D.new()
	_ring.mesh = ImmediateMesh.new()
	_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0.2, 0.9, 1.0)
	mat.no_depth_test = true
	_ring.material_override = mat
	_t.add_child(_ring)
	_sync()


func _button(parent: Node, id: String, text: String, action: Callable) -> void:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(70, 28)
	b.pressed.connect(action)
	parent.add_child(b)
	_buttons[id] = b


func _step(size: int, strength: float, soft: float) -> void:
	_size = clampi(_size + size, 0, SIZES.size() - 1)
	_strength = clampf(_strength + strength, 0.1, 1.0)
	_soft = clampf(_soft + soft, 0.0, 1.0)
	_sync()


func _sync() -> void:
	for t in TOOLS:
		(_buttons[t[0]] as Button).text = t[1]
		EditorTheme.mark(_buttons[t[0]], _tool == t[0])
	_buttons["plants"].text = "النحت يشيل الشجر: %s" % ("نعم" if clear_plants else "لا")
	_buttons["shape"].text = "مربع" if _square else "دائرة"
	_buttons["cam"].text = "كاميرا ✓" if camera_only else "كاميرا"
	_buttons["info"].text = "الحجم %d م | القوة %d%% | النعومة %d%%" % [int(SIZES[_size]), roundi(_strength * 100), roundi(_soft * 100)]
	_draw_ring()


func toggle() -> void:
	end()
	on = not on
	panel.visible = on
	_at = null
	_ramp_from = null
	_draw_ring()
	if on:
		_ed._say("اسحب على الأرض. «كاميرا» للتنقل بدون نحت")


func close() -> void:
	end()
	_ring.queue_free()


# ───────────── stroke ─────────────
func begin(screen: Vector2) -> void:
	move(screen)
	if _at == null:
		return
	if _tool == "ramp":
		if _ramp_from == null:
			_ramp_from = _at
			_ed._say("المس نهاية المنحدر")
		else:
			_t.sculpt_begin()
			_ramp(_ramp_from, _at)
			if clear_plants:
				var far: float = _ramp_from.distance_to(_at)
				for n in int(far / SIZES[_size]) + 2:
					_ed._paint.clear_dab(_ramp_from.move_toward(_at, n * SIZES[_size]), SIZES[_size], false)
			_ramp_from = null
			_commit()
		return
	_t.sculpt_begin()
	_painting = true
	_level = _t.height_at(_at.x, _at.y)
	_wait = 0.0


func move(screen: Vector2) -> void:
	_at = _ed._tools._screen_point(screen, false)
	_draw_ring()


func end() -> void:
	if _painting:
		_painting = false
		_commit()


func _process(delta: float) -> void:
	if not _painting or _at == null:
		return
	_wait -= delta
	if _wait <= 0.0:
		_wait = DAB_EVERY
		_dab(_at)
		_draw_ring()


func _commit() -> void:
	var step := take_step()
	step.append_array(_ed._paint.flush())
	if not step.is_empty():
		History.push(step)
	_ed._sync_buttons()


## Ends a stroke and returns its undo entries (also used by the road editor).
func take_step() -> Array:
	var step: Array = []
	var d = _t.detail
	for key in _stroke:
		var after: Dictionary = d.snapshot(key)
		if after == _stroke[key]:
			continue
		d.restore(key, after)   # writes it into the project
		_t.terrain_changed([key])
		step.append({"tile": key, "before": _stroke[key], "after": after})
	_stroke.clear()
	_t.sculpt_end()
	return step


func _weight(p: Vector2, centre: Vector2, r: float) -> float:
	var d := maxf(absf(p.x - centre.x), absf(p.y - centre.y)) if _square else p.distance_to(centre)
	if d >= r:
		return 0.0
	return 1.0 - smoothstep(1.0 - maxf(_soft, 0.02), 1.0, d / r)


## Allocates the tiles under a world rectangle and remembers how they were. False = no room left.
func _touch(rect: Rect2i) -> bool:
	var d = _t.detail
	var keys: Array = []
	for tz in range(floori((rect.position.y - 1) / 80.0), floori(rect.end.y / 80.0) + 1):
		for tx in range(floori((rect.position.x - 1) / 80.0), floori(rect.end.x / 80.0) + 1):
			keys.append(Vector2i(tx, tz))
	if not d.room_for(keys):
		_ed._say("وصلت حد المساحة المنحوتة")
		return false
	for k in keys:
		if not _stroke.has(k):
			_stroke[k] = d.snapshot(k)
		d.ensure(k)
	return true


func _nodes(a: Vector2, b: Vector2) -> Rect2i:
	var lo: Vector2i = _t.node_of(a)
	var hi: Vector2i = _t.node_of(b) + Vector2i.ONE
	lo = lo.clamp(Vector2i.ONE * 2, _t.node_max())
	hi = hi.clamp(Vector2i.ONE * 2, _t.node_max())
	return Rect2i(lo, hi - lo)


func _dab(c: Vector2) -> void:
	var r: float = SIZES[_size]
	var rect := _nodes(c - Vector2.ONE * r, c + Vector2.ONE * r)
	if rect.size.x <= 0 or rect.size.y <= 0 or not _touch(rect):
		return
	var w := rect.size.x + 3
	var now := PackedFloat32Array()   # current heights with a 1-node border
	now.resize(w * (rect.size.y + 3))
	for j in rect.size.y + 3:
		for i in w:
			now[j * w + i] = _t.node_height(rect.position.x + i - 1, rect.position.y + j - 1)
	var k := _strength
	var tool := _tool
	if Input.is_key_pressed(KEY_SHIFT):
		tool = "smooth"
	elif Input.is_key_pressed(KEY_CTRL):
		tool = {"raise": "lower", "lower": "raise", "water": "land", "land": "water", "hole": "unhole", "unhole": "hole"}.get(tool, tool)
	if clear_plants:
		_ed._paint.clear_dab(c, r, tool == "reset")
	for j in rect.size.y + 1:
		for i in w - 2:
			var gx := rect.position.x + i
			var gz := rect.position.y + j
			var p: Vector2 = _t.node_pos(gx, gz)
			var f := _weight(p, c, r)
			if f <= 0.0:
				continue
			var at := (j + 1) * w + i + 1
			var h := now[at]
			var base: float = _t.node_base(gx, gz)
			var hole := -1
			var around := (now[at - 1] + now[at + 1] + now[at - w] + now[at + w]) * 0.25
			match tool:
				"raise": h += f * k * r * 0.06
				"lower": h -= f * k * r * 0.06
				"smooth": h = lerpf(h, around, f * minf(1.0, k + 0.3))
				"flat": h = lerpf(h, _level, f * k * 0.5)
				"noise": h += f * k * r * 0.05 * (_noise.get_noise_2d(p.x, p.y) + 0.2)
				"erode":   # steep ground slides down, small channels form along the noise
					var low := minf(minf(now[at - 1], now[at + 1]), minf(now[at - w], now[at + w]))
					h -= f * k * (maxf(h - low - 0.9, 0.0) * 0.5 + maxf(_noise.get_noise_2d(p.x * 3.0, p.y * 3.0), 0.0) * 0.35)
					h = lerpf(h, around, f * k * 0.15)
				"water": h = lerpf(h, minf(h, -3.0), f * k * 0.6)
				"land": h = lerpf(h, maxf(h, 2.5), f * k * 0.6)
				"reset": h = lerpf(h, base, f * k)
				"hole": hole = 1
				"unhole": hole = 0
			_t.detail.set_node(gx, gz, h - base, hole)
	var changed: Array = []
	for tz in range(floori((rect.position.y - 1) / 80.0), floori(rect.end.y / 80.0) + 1):
		for tx in range(floori((rect.position.x - 1) / 80.0), floori(rect.end.x / 80.0) + 1):
			changed.append(Vector2i(tx, tz))
	_t.detail.upload(changed)


func _ramp(a: Vector2, b: Vector2) -> void:
	var r: float = SIZES[_size]
	var along := b - a
	var length := along.length()
	if length < 1.0:
		return
	var rect := _nodes(a.min(b) - Vector2.ONE * r, a.max(b) + Vector2.ONE * r)
	if rect.size.x * rect.size.y > 400000 or not _touch(rect):
		_ed._say("المنحدر طويل جداً، قسمه")
		return
	var ha: float = _t.height_at(a.x, a.y)
	var hb: float = _t.height_at(b.x, b.y)
	for gz in range(rect.position.y, rect.end.y + 1):
		for gx in range(rect.position.x, rect.end.x + 1):
			var p: Vector2 = _t.node_pos(gx, gz)
			var s := clampf((p - a).dot(along) / (length * length), 0.0, 1.0)
			var d := p.distance_to(a + along * s)
			if d >= r:
				continue
			var f := 1.0 - smoothstep(1.0 - maxf(_soft, 0.02), 1.0, d / r)
			var h: float = lerpf(_t.node_height(gx, gz), lerpf(ha, hb, s), f)
			_t.detail.set_node(gx, gz, h - _t.node_base(gx, gz), -1)
	_t.detail.upload(_stroke.keys())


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
