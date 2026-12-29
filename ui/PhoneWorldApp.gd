extends RefCounted
## "World settings" (owner / admins only), laid out exactly like RivalStreet_Phone.html: header card, live preview of the city with its
## chips, one card per system (npc / traffic / police) with the "what disappears" list, lock-all / open-all, the note and the log.
## A lock goes through world/AdminState.gd, so it is decided by the server, saved there and applied to every player.
## A locked system does not exist any more: nothing of it is built, simulated, drawn or sent (see NpcManager / TrafficManager / WantedSystem).

const T = preload("res://ui/PhoneTheme.gd")
const UI = preload("res://ui/UIKit.gd")

const W: float = 340.0
const LOG_PATH := "user://world_log.cfg"
const KEYS: Array[String] = ["npc", "traffic", "police"]
const SYS := {
	"npc": ["المشاة (NPC)", "سكان المدينة الذين يمشون في الشوارع", "users", "#60a5fa",
		["لا يُنشأ أي مشاة", "حذف الموجودين من الذاكرة", "لا حوارات ولا ردود فعل", "لا نقاط على الخريطة", "لا مكافآت قتل", "لا نقاط توليد (POI)", "لا مزامنة عبر الشبكة"]],
	"traffic": ["سيارات المشاة (المرور)", "سيارات المدينة التي تسير بين الشوارع", "car", "#fbbf24",
		["لا سيارات مرور", "لا أصوات محركات", "لا حطام ولا بقع", "لا إشارات ومسارات للسيارات", "لا نقاط على الخريطة", "لا مزامنة عبر الشبكة"]],
	"police": ["الشرطة", "الدوريات ورجال الشرطة ونظام المطلوب", "shield", "#f87171",
		["لا دوريات ولا رجال شرطة", "لا نجوم مطلوب", "لا مخالفات ولا مطاردات", "لا صفارات ولا أضواء", "لا مركز شرطة على الخريطة", "لا مزامنة عبر الشبكة"]],
}
const DOTS: Array = ["#8b5cf6", "#f472b6", "#60a5fa", "#34d399"]
const CAR_COLORS: Array = ["#e5e7eb", "#60a5fa", "#f59e0b", "#a78bfa", "#34d399", "#f472b6", "#94a3b8"]


## Live top view: the real road lanes of the city and every walker / car / officer at its real position (about 20 frames a second).
class LiveMap extends Control:
	var tree: SceneTree
	var admin: Node
	var counts := [0, 0, 0]   # walkers, traffic cars, police cars
	var _roads: Array = []    # world-space [Vector2, Vector2]
	var _bounds := Rect2(-80, -55, 160, 110)
	var _t: float = 0.0
	var _frame_t: float = 0.0

	func _ready() -> void:
		clip_contents = true
		for k in range(TrafficLanes.edge_count()):
			var n: Vector2i = TrafficLanes.edge_ends(k)
			var lane: PackedVector2Array = TrafficLanes.lane_points(n.x, n.y)
			if lane.size() < 2:
				continue
			var a: Vector2 = TrafficLanes.to_world(lane[0])
			var b: Vector2 = TrafficLanes.to_world(lane[lane.size() - 1])
			if _roads.is_empty():
				_bounds = Rect2(a, Vector2.ZERO)
			_bounds = _bounds.expand(a).expand(b)
			_roads.append([a, b])
		_bounds = _bounds.grow(8.0)

	func _process(delta: float) -> void:
		_t += delta
		_frame_t += delta
		if _frame_t >= 0.05 and is_visible_in_tree():
			_frame_t = 0.0
			queue_redraw()

	func _at(p: Vector2) -> Vector2:
		var k: float = minf(size.x / _bounds.size.x, size.y / _bounds.size.y)
		return (p - _bounds.get_center()) * k + size * 0.5

	func _node_ok(n: Variant) -> Node3D:
		var n3 := n as Node3D
		if n3 == null or not is_instance_valid(n3) or not n3.is_inside_tree() or not n3.visible or n3.global_position.y < -100.0:
			return null
		return n3

	## A car seen from above: body + dark windscreen at the front. `ang` = screen direction of travel.
	func _car(at: Vector2, ang: float, u: float, col: Color) -> void:
		draw_set_transform(at, ang, Vector2.ONE)
		draw_rect(Rect2(Vector2(-4.6, -2.4) * u, Vector2(9.2, 4.8) * u), col, true)
		draw_rect(Rect2(Vector2(0.4, -1.8) * u, Vector2(2.2, 3.6) * u), Color(0, 0, 0, 0.45), true)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	func _draw() -> void:
		var u: float = size.x / 340.0 * 1.15
		draw_style_box(T.box(Color("#0a101d"), 22.0), Rect2(Vector2.ZERO, size))
		for r in _roads:
			draw_line(_at(r[0]), _at(r[1]), Color("#1d2740"), 9.0 * u, true)
		for r in _roads:
			draw_dashed_line(_at(r[0]), _at(r[1]), Color("#33405f"), maxf(0.7, 0.6 * u), 3.0 * u, true, false)
		counts = [0, 0, 0]
		# the police station (a locked police system has no station on the map at all)
		if not admin.is_locked("police"):
			var st: Node3D = _node_ok(tree.get_first_node_in_group("police_station"))
			if st != null:
				var sp: Vector2 = _at(Vector2(st.global_position.x, st.global_position.z))
				draw_rect(Rect2(sp - Vector2(5, 5) * u, Vector2(10, 10) * u), Color("#60a5fa", 0.9), true)
				draw_string(UI.font(false), sp + Vector2(-30.0 * u, 15.0 * u), "مركز شرطة", HORIZONTAL_ALIGNMENT_CENTER, 60.0 * u, maxi(6, int(5.5 * u)), Color.WHITE)
		# citizens
		var npc: Node = tree.get_first_node_in_group("npc_manager")
		if npc != null and not admin.is_locked("npc"):
			for a in npc.call("actors"):
				var n3: Node3D = _node_ok(a)
				if n3 != null:
					draw_circle(_at(Vector2(n3.global_position.x, n3.global_position.z)), 2.0 * u, Color("#e2e8f0"), true, -1.0, true)
					counts[0] += 1
		# traffic
		var tm: Node = tree.get_first_node_in_group("traffic_manager")
		if tm != null and not admin.is_locked("traffic"):
			var cars: Array = []
			for d in tm.get("drivers"):
				cars.append(d.car)
			var puppets: Dictionary = tm.get("_pup")
			for k in puppets:
				cars.append(puppets[k][0])
			for c in cars:
				if is_instance_valid(c):
					var p: Vector3 = c.pos
					if p.y > -100.0:
						var h: float = float(c.heading)
						var fwd := Vector2(-sin(h), -cos(h))
						var col := Color(String(CAR_COLORS[int(c.get_instance_id()) % CAR_COLORS.size()]))
						_car(_at(Vector2(p.x, p.z)), fwd.angle(), u, col)
						counts[1] += 1
		# police: cars flash red / blue, officers on foot are blue dots
		if not admin.is_locked("police"):
			var flash: bool = sin(_t * 14.0) > 0.0
			var pcol: Color = Color("#ff3b4d") if flash else Color("#3b82f6")
			for c in tree.get_nodes_in_group("police_cars"):
				var n3: Node3D = _node_ok(c)
				if n3 != null:
					var at: Vector2 = _at(Vector2(n3.global_position.x, n3.global_position.z))
					var f3: Vector3 = -n3.global_transform.basis.z
					draw_circle(at, 7.0 * u, Color(pcol, 0.22), true, -1.0, true)
					_car(at, Vector2(f3.x, f3.z).angle(), u, Color("#f8fafc"))
					draw_rect(Rect2(at - Vector2(1.6, 2.6) * u, Vector2(3.2, 5.2) * u), pcol, true)
					counts[2] += 1
			for c in tree.get_nodes_in_group("police"):
				var n3: Node3D = _node_ok(c)
				if n3 != null:
					draw_circle(_at(Vector2(n3.global_position.x, n3.global_position.z)), 2.4 * u, Color("#3b82f6"), true, -1.0, true)
		# you
		var me := tree.get_first_node_in_group("player") as Node3D
		if me != null:
			var at2: Vector2 = _at(Vector2(me.global_position.x, me.global_position.z))
			var pulse: float = (sin(_t * 3.0) + 1.0) * 0.5
			draw_circle(at2, (5.0 + pulse * 7.0) * u, Color(T.acc(), 0.3 - 0.2 * pulse), true, -1.0, true)
			draw_circle(at2, 3.2 * u, Color.WHITE, true, -1.0, true)
			draw_circle(at2, 2.1 * u, T.acc(), true, -1.0, true)


## The ring that spins on the step that is running (the design's border-top spinner).
class Spinner extends Control:
	var _a: float = 0.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _process(delta: float) -> void:
		_a += delta * TAU / 0.7
		queue_redraw()

	func _draw() -> void:
		draw_arc(size * 0.5, size.x * 0.5 - 1.5 * T.s, _a, _a + TAU * 0.75, 28, T.acc(), maxf(1.0, 2.0 * T.s), true)


static func _players(tree: SceneTree) -> int:
	var lan: Node = tree.get_first_node_in_group("lan_net")
	var n: int = 1
	if lan != null and bool(lan.get("in_room")):
		n += (lan.call("remote_positions") as Array).size()
	return n


static func build(phone: Node, root: Control) -> void:
	T.s = float(phone.get("_s"))
	var tree: SceneTree = phone.get_tree()
	var admin: Node = tree.get_first_node_in_group("admin_state")
	_header(phone, root)
	var sc := ScrollContainer.new()
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	root.add_child(sc)
	T.place(sc, 16, 84, W, 684)
	var box := VBoxContainer.new()
	box.layout_direction = Control.LAYOUT_DIRECTION_LTR
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", T.px(12))
	sc.add_child(box)
	if admin == null or not admin.has_method("set_lock") or not bool(admin.call("is_admin")):
		_text(_slot(box, 60), "هذا التطبيق للأونر فقط", 0, 18, W, 14, T.MUT, false, HORIZONTAL_ALIGNMENT_CENTER)
		return

	# header card
	var head: Control = _card(box, 110)
	_text(head, "عالمك", 150, 12, W - 166.0, 12.5, T.MUT)
	_text(head, "عالم ريفال ستريت", 150, 32, W - 166.0, 19, T.INK, true)
	var players: int = _players(tree)
	for i in range(mini(players, DOTS.size())):
		var dot: Panel = T.panel(Color(String(DOTS[i])), 13.0, Color("#14122a"), 2.0)
		head.add_child(dot)
		T.place(dot, 16.0 + i * 18.0, 22, 26, 26)
		_text(dot, "أ" if i == 0 else str(i + 1), 0, 3, 26, 11, Color.WHITE, true, HORIZONTAL_ALIGNMENT_CENTER)
	var status: Label = _pill(head, W - 126.0, 72, 110)
	var count_pill: Label = _pill(head, W - 236.0, 72, 104)
	var saved: Label = _pill(head, W - 340.0 + 6.0, 72, 92)
	saved.text = "محفوظ بالخادم"
	_paint_pill(saved, T.WARN)

	# live preview + chips
	_sec(box, "معاينة مباشرة")
	var map_slot: Control = _slot(box, 180)
	var map := LiveMap.new()
	map.tree = tree
	map.admin = admin
	map.mouse_filter = Control.MOUSE_FILTER_IGNORE
	map_slot.add_child(map)
	T.place(map, 0, 0, W, 180)
	var hud := Control.new()
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	map_slot.add_child(hud)
	T.place(hud, 10, 10, W - 20.0, 26)
	var hud_state := {"key": "-"}

	# systems
	_sec(box, "الأنظمة")
	var ui := {"busy": false}
	var cards: Dictionary = {}
	for key_v in KEYS:
		var key: String = key_v
		var info: Array = SYS[key]
		var gone: Array = info[4]
		var c: Control = _slot(box, 108)
		var bg: Panel = T.panel(T.GLASS, 16.0, T.LINE, 1.0)
		c.add_child(bg)
		var sq: Panel = T.panel(Color(Color(String(info[3])), 0.14), 11.0)
		c.add_child(sq)
		T.place(sq, W - 58.0, 16, 42, 42)
		var on_icon: TextureRect = T.glyph(String(info[2]), 22.0, Color(String(info[3])))
		var off_icon: TextureRect = T.glyph("eyeoff", 22.0, T.FAINT)
		for g in [on_icon, off_icon]:
			sq.add_child(g)
			T.place(g, 10, 10, 22, 22)
		_text(c, String(info[0]), 96, 12, W - 164.0, 14, T.INK, true)
		var desc: Label = _text(c, "", 96, 36, W - 164.0, 11.5, T.MUT)
		desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		desc.add_theme_constant_override("line_spacing", 0)
		T.place(desc, 96, 36, W - 164.0, 40)
		var lock: Button = _button(c, "", 14, 18, 78, 36, func() -> void: _confirm(phone, root, admin, [key], not admin.is_locked(key), ui))
		var lock_lbl: Label = _text(lock, "", 6, 6, 44, 13, T.INK, true, HORIZONTAL_ALIGNMENT_CENTER)
		var g_lock: TextureRect = T.glyph("lock", 15.0, Color.WHITE, 2.2)
		var g_unlock: TextureRect = T.glyph("unlock", 15.0, Color.WHITE, 2.2)
		for g in [g_lock, g_unlock]:
			lock.add_child(g)
			T.place(g, 55, 10, 15, 15)
		var more: Button = _button(c, "", 110, 76, W - 126.0, 24, Callable())
		for st in ["normal", "hover", "pressed", "focus"]:
			more.add_theme_stylebox_override(st, StyleBoxEmpty.new())
		more.alignment = HORIZONTAL_ALIGNMENT_RIGHT
		for n in ["font_color", "font_hover_color", "font_pressed_color"]:
			more.add_theme_color_override(n, T.acc())
		# the "what disappears" chips wrap like the design: from the right, a new row when the line is full
		var tags: Array = []
		var f: Font = UI.font(false)
		var cx: float = W - 28.0
		var ry: float = 0.0
		for i in range(gone.size()):
			var tw: float = f.get_string_size(String(gone[i]), HORIZONTAL_ALIGNMENT_LEFT, -1, T.px(11.5)).x / maxf(T.s, 0.01) + 30.0
			if cx - tw < 0.0 and cx < W - 28.0:
				cx = W - 28.0
				ry += 32.0
			var tag: Panel = T.panel(Color(1, 1, 1, 0.07), 10.0)
			c.add_child(tag)
			T.place(tag, 14.0 + cx - tw, 108.0 + ry, tw, 26)
			var dotp: Panel = T.panel(T.BAD, 2.5)
			tag.add_child(dotp)
			T.place(dotp, tw - 14.0, 10.5, 5, 5)
			_text(tag, String(gone[i]), 6, 3, tw - 22.0, 11.5, T.MUT)
			tag.visible = false
			tags.append(tag)
			cx -= tw + 6.0
		cards[key] = {"c": c, "bg": bg, "sq": sq, "on": on_icon, "off": off_icon, "desc": desc, "lock": lock, "lock_lbl": lock_lbl,
			"g_lock": g_lock, "g_unlock": g_unlock, "more": more, "tags": tags, "tags_h": ry + 32.0, "open": false}

	var both: Control = _slot(box, 44)
	var half: float = (W - 10.0) * 0.5
	var lock_all: Button = _button(both, "قفل الكل", half + 10.0, 0, half, 44, func() -> void:
		_confirm(phone, root, admin, KEYS.filter(func(k: String) -> bool: return not admin.is_locked(k)), true, ui))
	var open_all: Button = _button(both, "فتح الكل", 0, 0, half, 44, func() -> void:
		_confirm(phone, root, admin, KEYS.filter(func(k: String) -> bool: return admin.is_locked(k)), false, ui))

	var note: Control = _card(box, 112)
	var ni: TextureRect = T.glyph("info", 20.0, T.acc())
	note.add_child(ni)
	T.place(ni, W - 36.0, 12, 20, 20)
	var nl: Label = _text(note, "القفل يسري على كل اللاعبين داخل الشبكة ومن ينضم لاحقًا. المشاة والسيارات والشرطة لا تُنشأ أصلًا: لا تظهر في العالم ولا الخريطة ولا الأصوات ولا الشبكة، وكأنها لم توجد.", 14, 10, W - 60.0, 11.5, T.MUT)
	nl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	T.place(nl, 14, 10, W - 60.0, 96)

	_sec(box, "آخر العمليات")
	var log_box := VBoxContainer.new()
	box.add_child(log_box)
	var seen := {"log": "-"}

	var refresh := func() -> void:
		if not is_instance_valid(admin):
			return
		var locked_n: int = 0
		for key in KEYS:
			var cd: Dictionary = cards[key]
			var off: bool = admin.is_locked(key)
			locked_n += 1 if off else 0
			var h: float = 108.0 + (float(cd["tags_h"]) + 6.0 if cd["open"] else 0.0)
			(cd["c"] as Control).custom_minimum_size = Vector2(T.pf(W), T.pf(h))
			T.place(cd["bg"], 0, 0, W, h)
			(cd["bg"] as Panel).add_theme_stylebox_override("panel", T.box(Color("#10131a") if off else T.GLASS, 16.0, Color(T.BAD, 0.3) if off else T.LINE, 1.0))
			var info2: Array = SYS[key]
			(cd["sq"] as Panel).add_theme_stylebox_override("panel", T.box(Color(1, 1, 1, 0.06) if off else Color(Color(String(info2[3])), 0.14), 11.0))
			(cd["on"] as CanvasItem).visible = not off
			(cd["off"] as CanvasItem).visible = off
			(cd["desc"] as Label).text = "مقفل نهائيًا · مخفي بالكامل عن الجميع" if off else String(info2[1])
			var lb: Button = cd["lock"]
			(cd["lock_lbl"] as Label).text = "فتح" if off else "قفل"
			(cd["g_lock"] as CanvasItem).visible = not off
			(cd["g_unlock"] as CanvasItem).visible = off
			var fg: Color = T.INK if off else Color("#ff8794")
			(cd["lock_lbl"] as Label).add_theme_color_override("font_color", fg)
			(cd["g_lock"] as CanvasItem).modulate = fg
			(cd["g_unlock"] as CanvasItem).modulate = fg
			_paint(lb, Color(1, 1, 1, 0.1) if off else Color(T.BAD, 0.15), fg, 10.0, T.LINE if off else Color(T.BAD, 0.3))
			(cd["more"] as Button).text = "إخفاء التفاصيل" if cd["open"] else "ماذا يُمحى عند القفل؟"
			for tag in cd["tags"]:
				(tag as CanvasItem).visible = cd["open"]
		var np: int = _players(tree)
		status.text = "%d أنظمة مقفلة" % locked_n if locked_n > 0 else "كل الأنظمة تعمل"
		_paint_pill(status, T.BAD if locked_n > 0 else T.OK)
		count_pill.text = "%d لاعبين متصلين" % np
		_paint_pill(count_pill, T.INK)
		lock_all.disabled = locked_n == KEYS.size()
		open_all.disabled = locked_n == 0
		_paint(lock_all, Color(T.BAD, 0.16), Color("#ff9aa5"), 10.0, Color(T.BAD, 0.3))
		_paint(open_all, T.GLASS2, T.INK)
		_hud_chips(hud, hud_state, admin, map.counts)
		var entries: Array = _log_read()
		if str(entries) != String(seen["log"]):
			seen["log"] = str(entries)
			for child in log_box.get_children():
				log_box.remove_child(child)
				child.queue_free()
			var holder: Control = _card(log_box, 44 if entries.is_empty() else 36 * entries.size() + 8)
			if entries.is_empty():
				_text(holder, "لا توجد عمليات بعد", 0, 12, W, 12.5, T.MUT, false, HORIZONTAL_ALIGNMENT_CENTER)
			for i in range(entries.size()):
				var e: Array = entries[i]
				_text(holder, String(e[1]), 64, 12 + i * 36, W - 76.0, 12.5, T.MUT)
				_text(holder, String(e[0]), 12, 12 + i * 36, 48, 12.5, T.FAINT, false, HORIZONTAL_ALIGNMENT_LEFT)
				if i < entries.size() - 1:
					var sep: Panel = T.panel(T.LINE, 0.0)
					holder.add_child(sep)
					T.place(sep, 12, 12 + i * 36 + 28, W - 24.0, 1)

	for key_v in KEYS:
		var key: String = key_v
		(cards[key]["more"] as Button).pressed.connect(func() -> void:
			cards[key]["open"] = not cards[key]["open"]
			refresh.call())
	var timer := Timer.new()
	timer.wait_time = 0.3
	timer.autostart = true
	timer.timeout.connect(refresh)
	root.add_child(timer)
	refresh.call()


## The chips on top of the preview: walkers / cars / patrols with a live count, or "a completely quiet city". They pop in when they change.
static func _hud_chips(hud: Control, state: Dictionary, admin: Node, counts: Array) -> void:
	var all_off: bool = admin.is_locked("npc") and admin.is_locked("traffic") and admin.is_locked("police")
	var key: String = ",".join(PackedStringArray([
		"-" if admin.is_locked("npc") else str(counts[0]),
		"-" if admin.is_locked("traffic") else str(counts[1]),
		"-" if admin.is_locked("police") else str(counts[2])]))
	if key == String(state["key"]):
		return
	var prev: PackedStringArray = String(state["key"]).split(",")
	state["key"] = key
	for ch in hud.get_children():
		hud.remove_child(ch)
		ch.queue_free()
	var items: Array = []
	if not admin.is_locked("npc"):
		items.append(["users", str(counts[0]), 58.0, "npc"])
	if not admin.is_locked("traffic"):
		items.append(["car", str(counts[1]), 58.0, "traffic"])
	if not admin.is_locked("police"):
		items.append(["", "★★  %d دوريات" % int(counts[2]), 104.0, "police"])
	if all_off:
		items.append(["", "مدينة هادئة بالكامل", 132.0, "quiet"])
	var x: float = W - 20.0
	for it in items:
		var w: float = it[2]
		x -= w
		var chip: Panel = T.panel(Color(7.0 / 255.0, 10.0 / 255.0, 18.0 / 255.0, 0.72), 11.0)
		hud.add_child(chip)
		T.place(chip, x, 0, w, 24)
		if String(it[0]) != "":
			var g: TextureRect = T.glyph(String(it[0]), 13.0, T.INK, 2.0)
			chip.add_child(g)
			T.place(g, w - 22.0, 5.5, 13, 13)
			_text(chip, String(it[1]), 6, 3, w - 32.0, 11.5, T.INK, true)
		else:
			var l: Label = _text(chip, String(it[1]), 6, 3, w - 12.0, 11.5, T.INK, true, HORIZONTAL_ALIGNMENT_CENTER)
			if String(it[3]) == "police":
				l.add_theme_color_override("font_color", T.INK)
		x -= 6.0
		if prev.size() != 3 or String(state["key"]) == "":
			continue
		chip.pivot_offset = chip.size * 0.5
		chip.scale = Vector2(0.6, 0.6)
		chip.modulate.a = 0.0
		var tw: Tween = chip.create_tween().set_parallel(true)
		tw.tween_property(chip, "scale", Vector2.ONE, 0.3).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		tw.tween_property(chip, "modulate:a", 1.0, 0.25)


# ------------------------------------------------------------------ confirm sheet + progress
static func _toast(phone: Node, text: String) -> void:
	if is_instance_valid(phone) and phone.has_method("_toast"):
		phone.call("_toast", text)


static func _rich(p: Control, bb: String, x: float, y: float, w: float, h: float, size: float, col: Color) -> RichTextLabel:
	var r := RichTextLabel.new()
	r.bbcode_enabled = true
	r.scroll_active = false
	r.fit_content = false
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.add_theme_font_override("normal_font", UI.font(false))
	r.add_theme_font_override("bold_font", UI.font(true))
	r.add_theme_font_size_override("normal_font_size", T.px(size))
	r.add_theme_font_size_override("bold_font_size", T.px(size))
	r.add_theme_color_override("default_color", col)
	r.text = "[right]" + bb + "[/right]"
	p.add_child(r)
	T.place(r, x, y, w, h)
	return r


static func _confirm(phone: Node, root: Control, admin: Node, keys: Array, lock: bool, ui: Dictionary) -> void:
	if keys.is_empty() or bool(ui["busy"]):
		return
	var names: Array = []
	for k in keys:
		names.append(SYS[k][0])
	var who: String = " · ".join(PackedStringArray(names))
	var layer := Control.new()
	layer.layout_direction = Control.LAYOUT_DIRECTION_LTR
	root.add_child(layer)
	T.place(layer, 0, -26, T.W, T.H)
	var scrim := ColorRect.new()
	scrim.color = Color(0, 0, 0, 0.55)
	scrim.modulate.a = 0.0
	layer.add_child(scrim)
	T.place(scrim, 0, 0, T.W, T.H)
	var sheet: Panel = T.panel(T.SHEET_BG, 24.0, T.LINE, 1.0)
	sheet.mouse_filter = Control.MOUSE_FILTER_STOP
	layer.add_child(sheet)
	T.place(sheet, 0, T.H - 350.0, T.W, 374)
	var rest: Vector2 = sheet.position
	sheet.position = rest + Vector2(0, T.pf(380))
	var grab: Panel = T.panel(Color(1, 1, 1, 0.2), 3.0)
	sheet.add_child(grab)
	T.place(grab, (T.W - 42.0) * 0.5, 12, 42, 5)
	var title: Label = _text(sheet, ("قفل نهائي لـ " if lock else "فتح ") + (String(names[0]) if names.size() == 1 else ("الأنظمة المحددة" if lock else "كل الأنظمة")), 22, 34, T.W - 44.0, 20, T.INK, true)
	var msg_bb: String = ("سيختفي [b][color=#f4f6fb]%s[/color][/b] من العالم بالكامل عند [b][color=#f4f6fb]كل اللاعبين[/color][/b] ولن يترك أي أثر. يمكنك فتحه لاحقًا من هنا فقط." if lock
		else "سيعود [b][color=#f4f6fb]%s[/color][/b] للعالم عند كل اللاعبين تدريجيًا.") % who
	var msg: RichTextLabel = _rich(sheet, msg_bb, 22, 74, T.W - 44.0, 84, 13.5, T.MUT)
	var close := func() -> void:
		var tw: Tween = layer.create_tween().set_parallel(true)
		tw.tween_property(sheet, "position:y", rest.y + T.pf(380), 0.3).set_ease(Tween.EASE_IN)
		tw.tween_property(scrim, "modulate:a", 0.0, 0.25)
		tw.chain().tween_callback(layer.queue_free)
	scrim.gui_input.connect(func(ev: InputEvent) -> void:
		if ev.is_pressed() and not bool(ui["busy"]):
			close.call())   # a tap outside the sheet closes it (not while it is working)
	var open_tw: Tween = layer.create_tween().set_parallel(true)
	open_tw.tween_property(scrim, "modulate:a", 1.0, 0.25)
	open_tw.tween_property(sheet, "position:y", rest.y, 0.45).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	var st := {"down": false, "tween": null}
	var apply := func() -> void:
		ui["busy"] = true
		_progress(phone, layer, sheet, title, msg, admin, keys, lock, ui, close)
	var go: Button
	if lock:
		go = _button(sheet, "", 22, 176, T.W - 44.0, 56, Callable(), 15.0)
		_paint(go, Color(T.BAD, 0.16), Color("#ffb3bb"), 13.0, Color(T.BAD, 0.4))
		go.clip_contents = true
		var fill: Panel = T.panel(Color("#dc4a4a"), 13.0)
		go.add_child(fill)
		T.place(fill, 0, 0, T.W - 44.0, 56)
		fill.pivot_offset = Vector2(fill.size.x, 0)   # grows from the right, like the design
		fill.scale.x = 0.0
		_text(go, "اضغط مطولًا للتأكيد", 0, 16, T.W - 44.0, 15, Color.WHITE, true, HORIZONTAL_ALIGNMENT_CENTER)
		go.button_down.connect(func() -> void:
			st["down"] = true
			var tw: Tween = fill.create_tween()
			st["tween"] = tw
			tw.tween_property(fill, "scale:x", 1.0, 1.0)
			tw.tween_callback(func() -> void:
				if bool(st["down"]) and not bool(ui["busy"]):
					apply.call()))
		go.button_up.connect(func() -> void:
			st["down"] = false
			if st["tween"] != null and (st["tween"] as Tween).is_valid():
				(st["tween"] as Tween).kill()
			if is_instance_valid(fill) and not bool(ui["busy"]):
				fill.scale.x = 0.0)
	else:
		go = _button(sheet, "فتح الآن", 22, 176, T.W - 44.0, 52, apply, 15.0)
		_paint(go, T.acc(), Color.WHITE, 11.0)
	var cancel: Button = _button(sheet, "إلغاء", 22, 246, T.W - 44.0, 48, func() -> void:
		if not bool(ui["busy"]):
			close.call(), 14.0)
	_paint(cancel, T.GLASS2, T.INK, 11.0)


## The same steps as the design: a ring that spins on the running step, a green tick on a finished one, then the players one by one.
static func _progress(phone: Node, layer: Control, sheet: Panel, title: Label, msg: Control, admin: Node, keys: Array, lock: bool, ui: Dictionary, close: Callable) -> void:
	for c in sheet.get_children():
		if c != title and c.get_index() > 0:   # keep the grab handle and the title
			c.visible = false
	msg.visible = false
	title.text = "جارٍ القفل النهائي" if lock else "جارٍ الفتح"
	var names: Array = []
	for k in keys:
		names.append(SYS[k][0])
	var who: String = " · ".join(PackedStringArray(names))
	var steps: Array = []
	if lock:
		steps = ["إيقاف إنشاء " + who, "حذف الموجود من العالم والذاكرة", "إخفاء الأصوات والخريطة والنقاط", "إبلاغ اللاعبين", "حفظ القرار في الخادم"]
	else:
		steps = ["حفظ القرار في الخادم", "إبلاغ اللاعبين", "إعادة تفعيل " + who]
	var rings: Array = []
	var ticks: Array = []
	var labels: Array = []
	for i in range(steps.size()):
		var y: float = 80.0 + i * 36.0
		var ring: Panel = T.panel(Color(0, 0, 0, 0), 12.0, Color(1, 1, 1, 0.18), 2.0)
		sheet.add_child(ring)
		T.place(ring, T.W - 46.0, y, 24, 24)
		var tick: Label = T.label("✓", 13, Color("#04130c"), true, HORIZONTAL_ALIGNMENT_CENTER)
		tick.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tick.visible = false
		sheet.add_child(tick)
		T.place(tick, T.W - 46.0, y, 24, 24)
		rings.append(ring)
		ticks.append(tick)
		labels.append(_text(sheet, String(steps[i]), 22, y + 2.0, T.W - 80.0, 14, T.FAINT))
	var py: float = 80.0 + steps.size() * 36.0 + 8.0
	_text(sheet, "اللاعبون", 22, py, T.W - 44.0, 12.5, T.MUT)
	var chips: Array = []
	var n_players: int = _players(sheet.get_tree())
	var px: float = T.W - 22.0
	for i in range(n_players):
		var pname: String = "أنت" if i == 0 else "لاعب %d" % (i + 1)
		var cw: float = 24.0 + pname.length() * 7.0 + 8.0
		px -= cw
		var chip: Panel = T.panel(Color(1, 1, 1, 0.07), 11.0)
		sheet.add_child(chip)
		T.place(chip, px, py + 28.0, cw, 26)
		var dot: Panel = T.panel(Color(String(DOTS[i % DOTS.size()])), 4.0)
		chip.add_child(dot)
		T.place(dot, cw - 16.0, 9, 8, 8)
		var l: Label = _text(chip, pname, 6, 3, cw - 24.0, 12, T.FAINT)
		chips.append(l)
		px -= 8.0
	var tw: Tween = sheet.create_tween()
	var apply_at: int = 1 if lock else 2
	for i in range(steps.size()):
		tw.tween_callback(func() -> void:
			(labels[i] as Label).add_theme_color_override("font_color", T.INK)
			var sp := Spinner.new()
			sheet.add_child(sp)
			sp.position = (rings[i] as Panel).position
			sp.size = (rings[i] as Panel).size
			(rings[i] as Panel).set_meta("spin", sp)
			if i == apply_at and is_instance_valid(admin):
				for k in keys:
					admin.call("set_lock", k, lock)          # the world starts dissolving right here
			if String(steps[i]) == "إبلاغ اللاعبين":
				for j in range(chips.size()):
					sheet.create_tween().tween_interval(0.12 + j * 0.26).finished.connect(func() -> void:
						if is_instance_valid(chips[j]):
							(chips[j] as Label).add_theme_color_override("font_color", T.OK)))
		tw.tween_interval(1.0 if String(steps[i]) == "إبلاغ اللاعبين" or i == 4 else 0.62)
		tw.tween_callback(func() -> void:
			var sp: Variant = (rings[i] as Panel).get_meta("spin", null)
			if sp is Node and is_instance_valid(sp):
				(sp as Node).queue_free()
			(rings[i] as Panel).add_theme_stylebox_override("panel", T.box(T.OK, 12.0, T.OK, 2.0))
			(ticks[i] as CanvasItem).visible = true)
	tw.tween_interval(0.5)
	tw.tween_callback(func() -> void:
		var ok: bool = is_instance_valid(admin) and keys.all(func(k: String) -> bool: return admin.is_locked(k) == lock)
		ui["busy"] = false
		close.call()
		if ok:
			for k in keys:
				_log_add(("قفل نهائي: " if lock else "فتح: ") + String(SYS[k][0]))
			_toast(phone, ("تم القفل · لا أثر لـ " + who) if lock else "تمت إعادة التفعيل")
		else:
			_toast(phone, "لم يصل رد من الخادم"))


# ------------------------------------------------------------------ log (this device)
static func _log_read() -> Array:
	var cf := ConfigFile.new()
	if cf.load(LOG_PATH) != OK:
		return []
	var v: Variant = cf.get_value("log", "items", [])
	return v if v is Array else []


static func _log_add(text: String) -> void:
	var items: Array = _log_read()
	var t: Dictionary = Time.get_time_dict_from_system()
	items.push_front(["%02d:%02d" % [int(t["hour"]), int(t["minute"])], text])
	var cf := ConfigFile.new()
	cf.set_value("log", "items", items.slice(0, 8))
	cf.save(LOG_PATH)


# ------------------------------------------------------------------ kit
static func _header(phone: Node, root: Control) -> void:
	var bg: Panel = T.panel(T.GLASS, 11.0, T.LINE, 1.0)
	root.add_child(bg)
	T.place(bg, T.W - 56.0, 30, 38, 38)
	var arrow: TextureRect = T.glyph("back", 18.0, T.INK, 2.2)
	bg.add_child(arrow)
	T.place(arrow, 10, 10, 18, 18)
	T.tap(root, T.W - 56.0, 30, 38, 38, func() -> void: phone.call("close_app"), 11.0)
	_text(root, "إعدادات العالم", 92, 32, T.W - 158.0, 21, T.INK, true)
	var badge: Panel = T.panel(Color(T.WARN, 0.13), 14.0, Color(T.WARN, 0.3), 1.0)
	root.add_child(badge)
	T.place(badge, 18, 35, 66, 28)
	_text(badge, "♛ الأونر", 0, 5, 66, 11.5, Color("#fde68a"), true, HORIZONTAL_ALIGNMENT_CENTER)


static func _slot(box: Control, h: float) -> Control:
	var c := Control.new()
	c.layout_direction = Control.LAYOUT_DIRECTION_LTR
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.custom_minimum_size = Vector2(T.pf(W), T.pf(h))
	box.add_child(c)
	return c


static func _card(box: Control, h: float) -> Control:
	var c: Control = _slot(box, h)
	var bg: Panel = T.panel(T.GLASS, 16.0, T.LINE, 1.0)
	c.add_child(bg)
	T.place(bg, 0, 0, W, h)
	return c


static func _sec(box: Control, s: String) -> void:
	_text(_slot(box, 20), s, 6, 0, W - 12.0, 12, T.FAINT, true)


static func _text(p: Control, s: String, x: float, y: float, w: float, size: float, col: Color = T.INK, bold: bool = false, align: int = HORIZONTAL_ALIGNMENT_RIGHT) -> Label:
	var l: Label = T.label(s, size, col, bold, align)
	l.clip_text = true
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(l)
	T.place(l, x, y, w, size * 1.6)
	return l


static func _pill(p: Control, x: float, y: float, w: float) -> Label:
	var l: Label = _text(p, "", x, y, w, 11, T.INK, true, HORIZONTAL_ALIGNMENT_CENTER)
	T.place(l, x, y, w, 24)
	_paint_pill(l, T.INK)
	return l


static func _paint_pill(l: Label, col: Color) -> void:
	l.add_theme_color_override("font_color", col)
	l.add_theme_stylebox_override("normal", T.box(Color(col, 0.14), 12.0))


static func _button(p: Control, s: String, x: float, y: float, w: float, h: float, cb: Callable, size: float = 13.0) -> Button:
	var b := Button.new()
	b.text = s
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_override("font", UI.font(true))
	b.add_theme_font_size_override("font_size", T.px(size))
	p.add_child(b)
	T.place(b, x, y, w, h)
	if cb.is_valid():
		b.pressed.connect(cb)
	return b


static func _paint(b: Button, fill: Color, fg: Color, radius: float = 10.0, border: Color = Color(0, 0, 0, 0)) -> void:
	var bw: float = 1.0 if border.a > 0.0 else 0.0
	for n in ["normal", "hover", "focus", "pressed"]:
		b.add_theme_stylebox_override(n, T.box(fill, radius, border, bw))
	b.add_theme_stylebox_override("disabled", T.box(Color(fill, fill.a * 0.4), radius, Color(border, border.a * 0.4), bw))
	for n in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		b.add_theme_color_override(n, fg)
