extends RefCounted
## Call app of the in-game phone (design: Apps.call of RivalStreet_Phone.html): number display + 3 x 4 keypad (ellipse keys like the
## design's border-radius:50%), "مسح" and the green call key.
## Every player has a 4-digit number (shown at the top-left, "رقمي"). Dialing the number of an online player rings him:
## his phone gets a "missed call" message with the notification banner (see PhoneMessages.ring).

const T = preload("res://ui/PhoneTheme.gd")
const PM = preload("res://ui/PhoneMessages.gd")

const MAX_DIGITS: int = 14
const KEYS: Array[String] = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "*", "0", "#"]


## Ellipse key: CSS `border-radius: 50%` on a 98 x 62 button is an ellipse, which a StyleBoxFlat cannot draw.
class EllipseKey extends Control:
	var fill: Color = Color(0.082, 0.098, 0.133)
	var line: Color = Color(1, 1, 1, 0.07)
	var line_w: float = 1.0

	func _draw() -> void:
		var c: Vector2 = size * 0.5
		var rx: float = c.x - line_w * 0.5
		var ry: float = c.y - line_w * 0.5
		var pts := PackedVector2Array()
		var n: int = 56
		for i in n:
			var a: float = TAU * float(i) / float(n)
			pts.append(c + Vector2(cos(a) * rx, sin(a) * ry))
		draw_colored_polygon(pts, fill)
		if line_w > 0.0 and line.a > 0.0:
			var closed: PackedVector2Array = pts.duplicate()
			closed.append(pts[0])
			draw_polyline(closed, line, line_w, true)


static func build(phone: Node, root: Control) -> void:
	T.s = float(phone.get("_s"))
	# back button + title + "my number" pill
	var back_box := T.panel(T.GLASS, 11.0, T.LINE, 1.0)
	root.add_child(back_box)
	T.place(back_box, T.W - 18.0 - 38.0, 30, 38, 38)
	var arrow := T.glyph("back", 18.0, T.INK, 2.2)
	back_box.add_child(arrow)
	T.place(arrow, 10, 10, 18, 18)
	var close_cb := func() -> void: phone.call("close_app")
	var hit: Button = T.tap(root, T.W - 18.0 - 38.0, 30, 38, 38, close_cb, 11.0)
	hit.name = "BackButton"
	var title: Label = T.label("الاتصال", 21, T.INK, true)
	root.add_child(title)
	T.place(title, 18, 30, T.W - 18.0 - 38.0 - 10.0 - 18.0, 38)
	var mine: Label = PM._pill(phone, "رقمي %s" % PM.number_of(PM.my_name()), T.INK, Color(1, 1, 1, 0.12))
	root.add_child(mine)
	T.place(mine, 18, 37, mine.custom_minimum_size.x / maxf(T.s, 0.01), 24)

	var state: Dictionary = {"n": ""}
	var num: Label = T.label(" ", 34, T.INK, false, HORIZONTAL_ALIGNMENT_CENTER)
	root.add_child(num)
	T.place(num, 16, 84, 340, 70)

	var col_w: float = (320.0 - 24.0) / 3.0
	var items: Array = []
	for k in KEYS:
		items.append(k)
	items.append("del")
	items.append("call")
	for i in items.size():
		var key_id: String = String(items[i])
		var row: int = i / 3
		var col_rtl: int = i % 3
		var x: float = 26.0 + float(2 - col_rtl) * (col_w + 12.0)   # right to left like the design
		var y: float = 154.0 + float(row) * 74.0
		var key := EllipseKey.new()
		key.layout_direction = Control.LAYOUT_DIRECTION_LTR
		key.mouse_filter = Control.MOUSE_FILTER_IGNORE
		root.add_child(key)
		T.place(key, x, y, col_w, 62)
		key.pivot_offset = key.size * 0.5
		if key_id == "call":
			key.fill = T.OK
			key.line_w = 0.0
			var ph := T.glyph("phone", 26.0, Color.WHITE, 2.0)
			key.add_child(ph)
			T.place(ph, (col_w - 26.0) * 0.5, 18, 26, 26)
		else:
			var is_del: bool = key_id == "del"
			var l: Label = T.label("مسح" if is_del else key_id, 18 if is_del else 24, T.MUT if is_del else T.INK, false, HORIZONTAL_ALIGNMENT_CENTER)
			key.add_child(l)
			T.place(l, 0, 0, col_w, 62)
		var btn: Button = T.tap(root, x, y, col_w, 62, _on_key.bind(phone, state, num, key_id), 31.0)
		var down := func() -> void:
			key.scale = Vector2(0.92, 0.92)
			if key_id != "call":
				key.fill = T.GLASS2
			key.queue_redraw()
		var up := func() -> void:
			key.scale = Vector2.ONE
			if key_id != "call":
				key.fill = T.GLASS
			key.queue_redraw()
		btn.button_down.connect(down)
		btn.button_up.connect(up)


static func _on_key(phone: Node, state: Dictionary, num: Label, key_id: String) -> void:
	var n: String = String(state["n"])
	if key_id == "del":
		n = n.substr(0, maxi(0, n.length() - 1))
	elif key_id == "call":
		if n.is_empty():
			return
		var target: String = PM.name_of_number(n)
		if target.is_empty():
			phone.call("_toast", "الرقم غير مسجّل")
		elif PM.ring(target):
			phone.call("_toast", "جارٍ الاتصال بـ %s ..." % target)
		else:
			phone.call("_toast", "تعذّر الاتصال")
		return
	elif n.length() < MAX_DIGITS:
		n += key_id
	state["n"] = n
	num.text = n if not n.is_empty() else " "
