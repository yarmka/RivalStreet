extends RefCounted
## Phone apps drawn like RivalStreet_Phone.html. Design pixels (screen 372 x 820), right to left.
## Use through: const PRA = preload("res://ui/PhoneRefApps.gd")   PRA.build(app_id, phone, root) -> bool

const UI = preload("res://ui/UIKit.gd")
const T = preload("res://ui/PhoneTheme.gd")
const PS = preload("res://ui/PhoneSettings.gd")
const Art = preload("res://ui/PhoneArt.gd")
const PhoneIcons = preload("res://ui/PhoneIcons.gd")
const Wallet = preload("res://ui/Wallet.gd")
const WeaponDB = preload("res://ui/WeaponDB.gd")
const PhoneWorldApp = preload("res://ui/PhoneWorldApp.gd")

const BODY_W: float = 340.0
const SHOT_DIR := "user://screenshots"
const CarThumb = preload("res://ui/CarThumb.gd")
const ORES: Array[String] = ["gold", "iron", "coal"]
const GOLD := Color("#fbbf24")

const CARS: Array = [
	["bmw", "Luxury Coupe", "كوبيه رياضية"],
	["supra", "Sport Coupe GT", "كوبيه رياضية · دفع خلفي"],
	["challenger", "Muscle Car", "ماسل كار · دفع خلفي"],
	["nissan", "4x4 Pickup", "بيك أب · دفع رباعي"],
	["audi", "Sport Wagon", "ستيشن رياضية · دفع رباعي"],
	["m5", "Super Sedan", "سيدان رياضية · دفع رباعي"],
	["landcruiser", "Desert SUV", "دفع رباعي · فل سايز"],
]
# kind, car_id, tag, name, info, price, stats, glyph
const MIL: Array = [
	["drone", "", "UAV-01", "FPV Strike Drone", "درون FPV هجومية · تحكم مباشر بالكاميرا", 150, [0.95, 0.55, 0.85], "drone"],
	["heli", "", "HELI-02", "MH-6 Little Bird", "هليكوبتر خفيفة للدعم والإنزال", 400, [0.60, 0.70, 0.50], "cloud"],
	["car", "matv", "ARMOR-03", "Armored Truck", "مدرعة مسلّحة · رشاش على السطح", 500, [0.50, 0.60, 1.00], "car"],
]
const PRESETS: Array = [["فجر", 5.0], ["شروق", 6.0], ["صباح", 9.0], ["ظهر", 12.0], ["عصر", 16.0], ["غروب", 18.0], ["مساء", 20.0], ["ليل", 23.0], ["منتصف الليل", 0.0]]
const SKY: Array = [[0.0, "#050818", "#0e1a3a"], [5.0, "#1b2350", "#d86a5a"], [7.0, "#4a8fe0", "#bfe0ff"], [12.0, "#2f86e8", "#9fd3ff"], [17.0, "#4a74c9", "#ffb36b"], [19.0, "#241a4d", "#d9546e"], [21.0, "#070b22", "#16224a"], [24.0, "#050818", "#0e1a3a"]]


## Rounded rectangle with a vertical two-colour gradient.
class Grad extends Control:
	var top := Color.BLACK
	var bottom := Color.BLACK
	var radius := 16.0
	var border := Color(1, 1, 1, 0.07)

	func _draw() -> void:
		var r: float = minf(radius, minf(size.x, size.y) * 0.5)
		var pts := PackedVector2Array()
		var corners: Array = [[Vector2(size.x - r, r), -PI * 0.5], [Vector2(size.x - r, size.y - r), 0.0], [Vector2(r, size.y - r), PI * 0.5], [Vector2(r, r), PI]]
		for c in corners:
			for i in range(9):
				pts.append((c[0] as Vector2) + Vector2.from_angle(float(c[1]) + PI * 0.5 * i / 8.0) * r)
		var cols := PackedColorArray()
		for p in pts:
			cols.append(top.lerp(bottom, clampf(p.y / maxf(size.y, 1.0), 0.0, 1.0)))
		draw_polygon(pts, cols)
		pts.append(pts[0])
		draw_polyline(pts, border, 1.0, true)


class SkyView extends Control:
	var hour := 12.0

	func _draw() -> void:
		var k: float = clampf((hour - 5.0) / 14.0, 0.0, 1.0)
		var u: float = size.x / 340.0
		var p := Vector2((0.10 + k * 0.78) * size.x + 23.0 * u, (150.0 - sin(k * PI) * 120.0 + 23.0) * u)
		var night: bool = hour < 5.5 or hour >= 19.0
		for i in range(5):
			var glow: Color = Color(0.7, 0.8, 1.0) if night else Color(1.0, 0.76, 0.24)
			draw_circle(p, (23.0 + 4.0 * (i + 1)) * u, Color(glow, 0.05), true, -1.0, true)
		draw_circle(p, 23.0 * u, Color("#c9d4ff") if night else Color("#ffc23c"), true, -1.0, true)
		draw_circle(p, 14.0 * u, Color.WHITE if night else Color("#fff6c9"), true, -1.0, true)
		draw_polygon(PackedVector2Array([Vector2(0, size.y - 46.0 * u), Vector2(size.x, size.y - 46.0 * u), Vector2(size.x, size.y - 16.0 * u), Vector2(0, size.y - 16.0 * u)]),
			PackedColorArray([Color(0, 0, 0, 0), Color(0, 0, 0, 0), Color(0, 0, 0, 0.45), Color(0, 0, 0, 0.45)]))


class Dial extends Control:
	func _process(_delta: float) -> void:
		queue_redraw()

	func _draw() -> void:
		var c: Vector2 = size * 0.5
		var u: float = size.x / 200.0
		draw_circle(c, 96.0 * u, Color(1, 1, 1, 0.05), true, -1.0, true)
		draw_arc(c, 96.0 * u, 0.0, TAU, 96, Color(1, 1, 1, 0.14), 1.5 * u, true)
		for i in range(12):
			var dir := Vector2.from_angle(TAU * i / 12.0 - PI * 0.5)
			var big: bool = i % 3 == 0
			draw_line(c + dir * (76.0 if big else 80.0) * u, c + dir * 86.0 * u, Color(1, 1, 1, 0.8 if big else 0.35), (2.5 if big else 1.5) * u, true)
		var t: Dictionary = Time.get_time_dict_from_system()
		var s: float = float(t["second"])
		var m: float = float(t["minute"]) + s / 60.0
		var h: float = float(int(t["hour"]) % 12) + m / 60.0
		var hands: Array = [[h / 12.0, 48.0, 5.0, Color.WHITE], [m / 60.0, 70.0, 3.5, Color.WHITE], [s / 60.0, 76.0, 2.0, PS.accent()]]
		for hd in hands:
			var dir := Vector2.from_angle(TAU * float(hd[0]) - PI * 0.5)
			draw_line(c, c + dir * float(hd[1]) * u, hd[3], float(hd[2]) * u, true)
		draw_circle(c, 5.0 * u, PS.accent(), true, -1.0, true)


## صورة مرسومة للدراجة والقارب (ما لهم صورة مصغرة).
class RideIcon extends Control:
	var kind := "moto"

	func _draw() -> void:
		var k := size / Vector2(92.0, 60.0)
		draw_set_transform(Vector2.ZERO, 0.0, k)
		var col := Color(0.85, 0.89, 0.95)
		if kind == "moto":
			for x in [22.0, 70.0]:
				draw_arc(Vector2(x, 41), 11.0, 0.0, TAU, 24, col, 3.0, true)
			draw_polyline(PackedVector2Array([Vector2(22, 41), Vector2(36, 27), Vector2(56, 27), Vector2(48, 41), Vector2(22, 41)]), col, 3.0, true)
			draw_polyline(PackedVector2Array([Vector2(70, 41), Vector2(59, 18), Vector2(51, 17)]), col, 3.0, true)
		else:
			draw_colored_polygon(PackedVector2Array([Vector2(12, 32), Vector2(84, 28), Vector2(68, 44), Vector2(18, 44)]), col)
			draw_polyline(PackedVector2Array([Vector2(34, 31), Vector2(42, 18), Vector2(56, 19), Vector2(62, 29)]), col, 3.0, true)
			draw_polyline(PackedVector2Array([Vector2(8, 51), Vector2(24, 48), Vector2(40, 51), Vector2(56, 48), Vector2(72, 51), Vector2(86, 48)]), Color(0.3, 0.65, 0.95), 2.5, true)


static func build(app_id: String, phone: Node, root: Control) -> bool:
	T.s = float(phone.get("_s"))
	match app_id:
		"ride": _ride(phone, root)
		"military": _military(phone, root)
		"store": _store(phone, root)
		"weather": _weather(phone, root)
		"clock": _clock(phone, root)
		"files": _files(phone, root)
		"browser": _browser(phone, root)
		"camera": _camera(phone, root)
		"settings": _settings(phone, root)
		"world": PhoneWorldApp.build(phone, root)
		_: return false
	return true


# ------------------------------------------------------------------ kit
static func _bar(phone: Node, root: Control, title: String, back: Callable = Callable()) -> void:
	var bg: Panel = T.panel(T.GLASS, 11.0, T.LINE, 1.0)
	root.add_child(bg)
	T.place(bg, T.W - 56.0, 30, 38, 38)
	var arrow: TextureRect = T.glyph("back", 18.0, T.INK, 2.2)
	bg.add_child(arrow)
	T.place(arrow, 10, 10, 18, 18)
	var cb: Callable = back if back.is_valid() else func() -> void: phone.call("close_app")
	T.tap(root, T.W - 56.0, 30, 38, 38, cb, 11.0)
	var l: Label = T.label(title, 21, T.INK, true)
	root.add_child(l)
	T.place(l, 18, 30, T.W - 84.0, 38)


static func _body(root: Control, top: float = 84.0, bottom: float = 0.0, gap: float = 12.0) -> VBoxContainer:
	var sc := ScrollContainer.new()
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	sc.mouse_filter = Control.MOUSE_FILTER_PASS
	root.add_child(sc)
	T.place(sc, 16, top, BODY_W, 768.0 - top - bottom)
	var box := VBoxContainer.new()
	box.layout_direction = Control.LAYOUT_DIRECTION_LTR
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", T.px(gap))
	sc.add_child(box)
	return box


static func _clear(n: Node) -> void:
	for c in n.get_children():
		n.remove_child(c)
		c.queue_free()


static func _slot(box: Control, h: float) -> Control:
	var c := Control.new()
	c.layout_direction = Control.LAYOUT_DIRECTION_LTR
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.custom_minimum_size = Vector2(T.pf(BODY_W), T.pf(h))
	box.add_child(c)
	return c


static func _card(box: Control, h: float, fill: Color = T.GLASS, border: Color = T.LINE) -> Control:
	var c: Control = _slot(box, h)
	var bg: Panel = T.panel(fill, 16.0, border, 1.0)
	c.add_child(bg)
	T.place(bg, 0, 0, BODY_W, h)
	return c


static func _text(p: Control, s: String, x: float, y: float, w: float, size: float, col: Color = T.INK, bold: bool = false, align: int = HORIZONTAL_ALIGNMENT_RIGHT) -> Label:
	var l: Label = T.label(s, size, col, bold, align)
	l.clip_text = true
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(l)
	T.place(l, x, y, w, size * 1.6)
	return l


static func _square(p: Control, x: float, y: float, glyph: String, col: Color) -> void:
	var sq: Panel = T.panel(Color(col, 0.15), 11.0)
	p.add_child(sq)
	T.place(sq, x, y, 42, 42)
	var g: TextureRect = T.glyph(glyph, 22.0, col, 1.9)
	sq.add_child(g)
	T.place(g, 10, 10, 22, 22)


static func _button(p: Control, s: String, x: float, y: float, w: float, h: float, fill: Color, fg: Color, cb: Callable, size: float = 13.0) -> Button:
	var b := Button.new()
	b.text = s
	b.focus_mode = Control.FOCUS_NONE
	b.clip_text = true
	b.add_theme_font_override("font", UI.font(true))
	b.add_theme_font_size_override("font_size", T.px(size))
	for n in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_disabled_color"]:
		b.add_theme_color_override(n, fg)
	_paint(b, fill)
	p.add_child(b)
	T.place(b, x, y, w, h)
	if cb.is_valid():
		b.pressed.connect(cb)
	return b


static func _paint(b: Button, fill: Color) -> void:
	for n in ["normal", "hover", "focus"]:
		b.add_theme_stylebox_override(n, T.box(fill, 10.0))
	b.add_theme_stylebox_override("pressed", T.box(fill.darkened(0.15), 10.0))
	b.add_theme_stylebox_override("disabled", T.box(Color(fill, fill.a * 0.4), 10.0))


static func _sec(box: Control, s: String) -> void:
	var c: Control = _slot(box, 20)
	_text(c, s, 6, 0, BODY_W - 12.0, 12, T.FAINT, true)


static func _toast(phone: Node, s: String) -> void:
	if is_instance_valid(phone):
		phone.call("_toast", s)


static func _timer(root: Control, every: float, cb: Callable) -> void:
	var t := Timer.new()
	t.wait_time = every
	t.autostart = true
	t.timeout.connect(cb)
	root.add_child(t)


static func _chips(box: Control, items: Array, on_pick: Callable, per_row: int) -> Array:
	var out: Array = []
	var rows: int = int(ceil(items.size() / float(per_row)))
	var c: Control = _slot(box, rows * 38.0 + (rows - 1) * 8.0)
	var w: float = (BODY_W - 8.0 * (per_row - 1)) / per_row
	for i in range(items.size()):
		var x: float = BODY_W - w - (i % per_row) * (w + 8.0)
		var idx: int = i
		out.append(_button(c, String(items[i]), x, (i / per_row) * 46.0, w, 38, T.GLASS, T.INK, func() -> void: on_pick.call(idx)))
	return out


# ------------------------------------------------------------------ ride
static func _ride(phone: Node, root: Control) -> void:
	_bar(phone, root, "طلب مركبة")
	var box: VBoxContainer = _body(root)
	for car in CARS:
		var c: Control = _card(box, 92)
		var pic: Panel = T.panel(Color("#0e1118"), 11.0)
		c.add_child(pic)
		T.place(pic, BODY_W - 110.0, 14, 96, 64)
		var tr: TextureRect = CarThumb.new()
		tr.set("car_id", String(car[0]))
		pic.add_child(tr)
		T.place(tr, 2, 2, 92, 60)
		_text(c, String(car[1]), 94, 22, 122, 15.5, T.INK, true)
		_text(c, String(car[2]), 90, 48, 126, 11.5, T.MUT)
		var id: String = car[0]
		var b: Button = _button(c, "استدعاء", 14, 28, 72, 36, PS.accent(), Color.WHITE, Callable())
		b.pressed.connect(func() -> void: _call_vehicle(phone, b, "car", id, 0))
	for extra in [["moto", "دراجة نارية", "دوكاتي - قير أوتوماتيك ويدوي"], ["moto_honda", "دراجة هوندا", "شادو - تشغيل بالكيك"], ["boat", "قارب بحري", "خريطة Rival - في أقرب ماء"]]:
		var c: Control = _card(box, 92)
		var pic: Panel = T.panel(Color("#0e1118"), 11.0)
		c.add_child(pic)
		T.place(pic, BODY_W - 110.0, 14, 96, 64)
		var icon := RideIcon.new()
		icon.kind = String(extra[0]).replace("_honda", "")
		pic.add_child(icon)
		T.place(icon, 2, 2, 92, 60)
		_text(c, String(extra[1]), 94, 22, 122, 15.5, T.INK, true)
		_text(c, String(extra[2]), 90, 48, 126, 11.5, T.MUT)
		var kind: String = extra[0]
		var b: Button = _button(c, "استدعاء", 14, 28, 72, 36, PS.accent(), Color.WHITE, Callable())
		b.pressed.connect(func() -> void: _call_vehicle(phone, b, kind, "", 0))


## Asks the vehicle system for a car / helicopter / drone. `price` > 0 is charged first and refunded on failure.
static func _call_vehicle(phone: Node, b: Button, kind: String, car_id: String, price: int) -> void:
	var group: String = "car_system"
	var fn: String = "request_car"
	match kind:
		"heli":
			group = "helicopter_system"
			fn = "request_helicopter"
		"drone":
			group = "drone_system"
			fn = "request_drone"
		"moto":
			group = "moto_system"
			fn = "request_bike"
		"moto_honda":
			group = "moto_system"
			fn = "request_honda"
		"boat":
			group = "boat_system"
			fn = "request_boat"
	var sys: Node = phone.get_tree().get_first_node_in_group(group)
	if sys == null or not sys.has_method(fn):
		_toast(phone, "القارب في خريطة Rival فقط" if kind == "boat" else "الخدمة غير متاحة الآن")
		return
	if price > 0 and not Wallet.spend(price):
		_toast(phone, "رصيدك غير كافٍ")
		return
	var old: String = b.text
	b.set_meta("restore_text", old)   # PhoneSystem re-enables the button if a kept page is shown while the answer is still missing
	b.text = "في الطريق"
	b.disabled = true
	_toast(phone, "مركبتك في الطريق" if kind != "drone" else "الدرون أقلعت إلى موقعك")
	var restore := {"button": b, "text": old}
	phone.get_tree().create_timer(1.2).timeout.connect(func() -> void:
		if not is_instance_valid(sys):
			if price > 0:
				Wallet.add(price, "refund")
			return
		if kind == "car":
			sys.set_meta("req_car", car_id)
		sys.call(fn, func(res: Dictionary) -> void:
			var btn: Variant = restore["button"]
			if is_instance_valid(btn):
				(btn as Button).disabled = false
				(btn as Button).text = String(restore["text"])
			if bool(res.get("ok", false)):
				if is_instance_valid(phone):
					phone.call("close")
			else:
				if price > 0:
					Wallet.add(price, "refund")
				_toast(phone, String(res.get("msg", "تعذّر إحضار المركبة")))))


# ------------------------------------------------------------------ military
static func _military(phone: Node, root: Control) -> void:
	_bar(phone, root, "المعدات العسكرية")
	var box: VBoxContainer = _body(root)
	var names: Array[String] = ["السرعة", "المدى", "القوة"]
	for it in MIL:
		var c: Control = _card(box, 206, Color(0.47, 0.63, 0.235, 0.07), Color(T.MIL_ACC, 0.28))
		_square(c, BODY_W - 58.0, 14, String(it[7]), Color("#b7e06a"))
		var tag: Panel = T.panel(Color(GOLD, 0.16), 10.0)
		c.add_child(tag)
		T.place(tag, BODY_W - 140.0, 13, 70, 19)
		_text(tag, String(it[2]), 0, 1, 70, 11, GOLD, true, HORIZONTAL_ALIGNMENT_CENTER)
		_text(c, String(it[3]), 14, 34, BODY_W - 84.0, 15.5, T.INK, true)
		_text(c, String(it[4]), 14, 62, BODY_W - 28.0, 12.5, T.MUT)
		for i in range(3):
			var y: float = 90.0 + i * 21.0
			_text(c, names[i], BODY_W - 64.0, y, 50, 12.5, T.MUT)
			var track: Panel = T.panel(Color(1, 1, 1, 0.1), 6.0)
			c.add_child(track)
			T.place(track, 14, y + 7.0, 250, 6)
			var v: float = float((it[6] as Array)[i])
			var fill: Panel = T.panel(T.MIL_ACC, 6.0)
			c.add_child(fill)
			T.place(fill, 14.0 + 250.0 * (1.0 - v), y + 7.0, 250.0 * v, 6)
		var price: int = int(it[5])
		_text(c, "%s ﷼" % Wallet.fmt(price), 120, 164, BODY_W - 134.0, 15.5, T.INK, true)
		var kind: String = it[0]
		var car_id: String = it[1]
		var b: Button = _button(c, "شراء", 14, 158, 66, 36, T.MIL_ACC, Color("#0a1005"), Callable())
		b.pressed.connect(func() -> void: _call_vehicle(phone, b, kind, car_id, price))


# ------------------------------------------------------------------ store / sell
static func _balance_card(box: Control) -> Array:
	var c: Control = _slot(box, 82)
	var g := Grad.new()
	g.top = Color(GOLD, 0.18)
	g.bottom = Color(GOLD, 0.05)
	g.border = Color(GOLD, 0.35)
	g.radius = T.pf(16.0)
	g.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.add_child(g)
	T.place(g, 0, 0, BODY_W, 82)
	_text(c, "رصيدك", 120, 13, BODY_W - 136.0, 12.5, T.MUT)
	var money: Label = _text(c, "", 110, 32, BODY_W - 126.0, 26, T.INK, true)
	return [c, money]


## Runs `refresh` now and on every wallet / bag change until the page is closed.
## The page may be kept by PhoneSystem and shown again (ride / military / store / sell): the listeners follow the page in and out
## of the tree, and the numbers are refreshed every time it comes back.
static func _watch(root: Control, refresh: Callable, with_bag: bool) -> void:
	var attach := func() -> void:
		if not Wallet.listeners.has(refresh):
			Wallet.listeners.append(refresh)
		refresh.call()
	attach.call()
	root.tree_entered.connect(attach)   # does not fire for the first build (the page is already in the tree)
	root.tree_exiting.connect(func() -> void:
		Wallet.listeners.erase(refresh))


static func _store(phone: Node, root: Control) -> void:
	_bar(phone, root, "متجر الذخيرة")
	var box: VBoxContainer = _body(root)
	var money: Label = _balance_card(box)[1]
	for wid_v in WeaponDB.SHOP_ORDER:
		var wid: String = wid_v
		var item: Dictionary = WeaponDB.AMMO_SHOP[wid]
		var wname: String = String(WeaponDB.data(WeaponDB.index_of(wid))["name"])
		var qty: int = int(item["qty"])
		var price: int = int(item["price"])
		var c: Control = _card(box, 72)
		_square(c, BODY_W - 58.0, 15, "rocket" if String(item["kind"]) == "rocket" else "bullet", PS.accent())
		_text(c, wname, 100, 12, BODY_W - 170.0, 15.5, T.INK, true)
		_text(c, "%d %s · %s" % [qty, String(item["unit"]), String(item["cal"])], 100, 39, BODY_W - 170.0, 12.5, T.MUT)
		_button(c, "%d ﷼" % price, 14, 18, 76, 36, PS.accent(), Color.WHITE, func() -> void:
			if int(WeaponDB.ammo(wid)[1]) >= WeaponDB.MAX_RESERVE:
				_toast(phone, "المخزون ممتلئ")
				return
			if not Wallet.spend(price):
				_toast(phone, "رصيدك غير كافٍ")
				return
			WeaponDB.add_reserve(wid, qty)
			var tc: Node = phone.get_tree().get_first_node_in_group("touch_controls")
			var mm: Variant = tc.get("_minimap") if tc != null else null
			if mm != null and mm.has_method("set_weapon"):
				mm.call("set_weapon", WeaponDB.current_id())
			_toast(phone, "تم شراء %s · لديك %d" % [wname, int(WeaponDB.ammo(wid)[1])]))
	_watch(root, func(_a: Variant = null, _b: Variant = null) -> void:
		money.text = "%s ﷼" % Wallet.fmt(Wallet.balance()), false)


# ------------------------------------------------------------------ weather
static func _sky_colors(h: float) -> Array:
	for i in range(SKY.size() - 1):
		var a: Array = SKY[i]
		var b: Array = SKY[i + 1]
		if h >= float(a[0]) and h <= float(b[0]):
			var k: float = (h - float(a[0])) / (float(b[0]) - float(a[0]))
			return [Color(String(a[1])).lerp(Color(String(b[1])), k), Color(String(a[2])).lerp(Color(String(b[2])), k)]
	return [Color(String(SKY[0][1])), Color(String(SKY[0][2]))]


static func _weather(phone: Node, root: Control) -> void:
	_bar(phone, root, "الطقس")
	var box: VBoxContainer = _body(root)
	var dn: Node = phone.get_tree().get_first_node_in_group("day_night")
	if dn == null:
		_text(_slot(box, 80), "نظام الوقت غير متوفر في هذا الماب", 0, 20, BODY_W, 14, T.MUT, false, HORIZONTAL_ALIGNMENT_CENTER)
		return
	var sc: Control = _slot(box, 210)
	var grad := Grad.new()
	grad.radius = T.pf(16.0)
	sc.add_child(grad)
	T.place(grad, 0, 0, BODY_W, 210)
	var sky := SkyView.new()
	sky.clip_contents = true
	sc.add_child(sky)
	T.place(sky, 0, 0, BODY_W, 210)
	var big: Label = _text(sc, "", 18, 138, 200, 44, T.INK, false, HORIZONTAL_ALIGNMENT_LEFT)

	var tc: Control = _card(box, 92)
	_text(tc, "الوقت داخل اللعبة", 100, 14, BODY_W - 116.0, 15.5, T.INK, true)
	var pill: Panel = T.panel(Color(1, 1, 1, 0.12), 11.0)
	tc.add_child(pill)
	T.place(pill, 16, 15, 58, 22)
	var small: Label = _text(pill, "", 0, 2, 58, 11, T.INK, true, HORIZONTAL_ALIGNMENT_CENTER)
	var slider: HSlider = _slider(tc, 16, 50, BODY_W - 32.0, 0.0, 23.75, 0.25, float(dn.get("hours")))
	slider.value_changed.connect(func(v: float) -> void: dn.call("set_time", v))

	var rc: Control = _card(box, 76)
	_text(rc, "سير الوقت", 100, 13, BODY_W - 116.0, 15.5, T.INK, true)
	_text(rc, "إيقاف الوقت أو تسريعه", 100, 41, BODY_W - 116.0, 12.5, T.MUT)
	var pause: Button = _button(rc, "", 16, 20, 80, 36, T.GLASS2, T.INK, func() -> void:
		dn.call("set_running", not bool(dn.get("running"))))
	var speeds: Array = [1.0, 5.0, 20.0]
	var speed_btns: Array = _chips(box, ["×1", "×5", "×20"], func(i: int) -> void:
		dn.call("set_speed", speeds[i])
		dn.call("set_running", true), 3)

	var wc: Node = phone.get_tree().get_first_node_in_group("weather_controller")
	var cond_ids: Array = []
	var cond_btns: Array = []
	if wc != null:
		var titles: Array = []
		for cnd in wc.call("condition_list"):
			cond_ids.append(String(cnd["id"]))
			titles.append(String(cnd["title"]))
		_sec(box, "حالة الجو")
		cond_btns = _chips(box, titles, func(i: int) -> void: wc.call("set_condition", cond_ids[i]), 2)

	_sec(box, "أوقات جاهزة")
	var pnames: Array = []
	for p in PRESETS:
		pnames.append(p[0])
	var preset_btns: Array = _chips(box, pnames, func(i: int) -> void: dn.call("set_time", float(PRESETS[i][1])), 4)

	var refresh := func() -> void:
		if not is_instance_valid(dn):
			return
		var h: float = float(dn.get("hours"))
		var total: int = int(h * 60.0) % 1440
		var txt: String = "%02d:%02d" % [total / 60, total % 60]
		big.text = txt
		small.text = txt
		slider.set_value_no_signal(h)
		var cs: Array = _sky_colors(h)
		grad.top = cs[0]
		grad.bottom = cs[1]
		grad.queue_redraw()
		sky.hour = h
		sky.queue_redraw()
		pause.text = "إيقاف" if bool(dn.get("running")) else "استئناف"
		var mult: float = float(dn.call("speed_multiplier"))
		for i in range(speed_btns.size()):
			_paint(speed_btns[i], PS.accent() if absf(mult - float(speeds[i])) < 0.01 else T.GLASS)
		for i in range(cond_btns.size()):
			_paint(cond_btns[i], PS.accent() if is_instance_valid(wc) and String(wc.get("condition")) == String(cond_ids[i]) else T.GLASS)
		for i in range(preset_btns.size()):
			_paint(preset_btns[i], PS.accent() if absf(float(PRESETS[i][1]) - h) < 0.3 else T.GLASS)
	_timer(root, 0.25, refresh)
	refresh.call()


static func _slider(p: Control, x: float, y: float, w: float, lo: float, hi: float, step: float, value: float) -> HSlider:
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = value
	s.focus_mode = Control.FOCUS_NONE
	var track: StyleBoxFlat = T.box(Color(1, 1, 1, 0.14), 6.0)
	track.content_margin_top = T.pf(3.0)
	track.content_margin_bottom = T.pf(3.0)
	s.add_theme_stylebox_override("slider", track)
	s.add_theme_stylebox_override("grabber_area", StyleBoxEmpty.new())
	s.add_theme_stylebox_override("grabber_area_highlight", StyleBoxEmpty.new())
	var knob: Texture2D = T.svg_texture("<circle cx='12' cy='12' r='12'/>", 24.0, 24.0, T.pf(24.0), 0.0, true)
	for n in ["grabber", "grabber_highlight", "grabber_disabled"]:
		s.add_theme_icon_override(n, knob)
	p.add_child(s)
	T.place(s, x, y, w, 30)
	return s


# ------------------------------------------------------------------ clock
static func _clock(phone: Node, root: Control) -> void:
	_bar(phone, root, "الساعة")
	var box: VBoxContainer = _body(root)
	var dc: Control = _slot(box, 260)
	var dial := Dial.new()
	dial.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dc.add_child(dial)
	T.place(dial, 50, 10, 240, 240)
	var c: Control = _card(box, 88)
	_text(c, "ساعة إيقاف", 100, 12, BODY_W - 116.0, 15.5, T.INK, true)
	var out: Label = _text(c, "00:00.0", 100, 38, BODY_W - 116.0, 26, T.INK)
	var st := {"run": false, "t0": 0, "acc": 0}
	var b: Button = _button(c, "ابدأ", 16, 24, 76, 40, PS.accent(), Color.WHITE, Callable(), 14)
	b.pressed.connect(func() -> void:
		if not bool(st["run"]):
			st["run"] = true
			st["t0"] = Time.get_ticks_msec()
			b.text = "إيقاف"
		else:
			st["run"] = false
			st["acc"] = int(st["acc"]) + Time.get_ticks_msec() - int(st["t0"])
			b.text = "متابعة")
	_timer(root, 0.06, func() -> void:
		if bool(st["run"]):
			var sec: float = (int(st["acc"]) + Time.get_ticks_msec() - int(st["t0"])) / 1000.0
			out.text = "%02d:%04.1f" % [int(sec / 60.0), fmod(sec, 60.0)])


# ------------------------------------------------------------------ files
static func _list_files(dir: String, ext: Array) -> Array:
	var out: Array = []
	var d := DirAccess.open(dir)
	if d != null:
		for f in d.get_files():
			if ext.has(f.get_extension().to_lower()):
				out.append(f)
	out.sort()
	out.reverse()
	return out


static func _files(phone: Node, root: Control) -> void:
	var page := Control.new()
	page.layout_direction = Control.LAYOUT_DIRECTION_LTR
	page.mouse_filter = Control.MOUSE_FILTER_IGNORE
	page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(page)
	_files_main(phone, page)


static func _files_main(phone: Node, page: Control) -> void:
	_clear(page)
	_bar(phone, page, "الملفات")
	var box: VBoxContainer = _body(page)
	var shots: Array = _list_files(SHOT_DIR, ["png"])
	var saves: Array = _list_files("user://", ["json", "cfg", "dat", "save"])
	var logs: Array = _list_files("user://logs", ["log", "txt"])
	var folders: Array = [
		["اللقطات", "%d عناصر" % shots.size(), Color("#ff6b85"), shots, SHOT_DIR],
		["الحفظ", "%d ملفات" % saves.size(), Color("#38c7db"), saves, ""],
		["السجلات", "%d ملف" % logs.size(), Color("#94a3bd"), logs, ""],
	]
	for f in folders:
		var c: Control = _card(box, 72)
		_square(c, BODY_W - 58.0, 15, "folder", f[2])
		_text(c, String(f[0]), 16, 12, BODY_W - 86.0, 15.5, T.INK, true)
		_text(c, String(f[1]), 16, 39, BODY_W - 86.0, 12.5, T.MUT)
		var folder: Array = f
		T.tap(c, 0, 0, BODY_W, 72, func() -> void: _files_folder(phone, page, folder), 16.0)


static func _files_folder(phone: Node, page: Control, f: Array) -> void:
	_clear(page)
	_bar(phone, page, String(f[0]), func() -> void: _files_main(phone, page))
	var box: VBoxContainer = _body(page)
	var items: Array = f[3]
	if items.is_empty():
		_text(_slot(box, 80), "المجلد فارغ", 0, 28, BODY_W, 14, T.MUT, false, HORIZONTAL_ALIGNMENT_CENTER)
	for name_v in items:
		var fname: String = name_v
		var c: Control = _card(box, 52)
		_text(c, fname, 16, 14, BODY_W - 32.0, 14, T.INK)
		if String(f[4]) == SHOT_DIR:
			T.tap(c, 0, 0, BODY_W, 52, func() -> void: _show_shot(phone, page, f, fname), 16.0)


static func _show_shot(phone: Node, page: Control, f: Array, fname: String) -> void:
	var img := Image.load_from_file(SHOT_DIR + "/" + fname)
	if img == null or img.is_empty():
		_toast(phone, "تعذر فتح الصورة")
		return
	_clear(page)
	_bar(phone, page, "اللقطة", func() -> void: _files_folder(phone, page, f))
	var tr := TextureRect.new()
	tr.texture = ImageTexture.create_from_image(img)
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	page.add_child(tr)
	T.place(tr, 14, 84, 344, 600)
	_button(page, "حذف", 16, 700, BODY_W, 48, T.GLASS2, T.BAD, func() -> void:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SHOT_DIR + "/" + fname))
		_files_main(phone, page), 14)


# ------------------------------------------------------------------ browser
static func _browser(phone: Node, root: Control) -> void:
	_bar(phone, root, "المتصفح")
	var box: VBoxContainer = _body(root)
	var sc: Control = _slot(box, 46)
	var input := LineEdit.new()
	input.placeholder_text = "ابحث أو اكتب عنوانًا"
	input.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	input.add_theme_font_override("font", UI.font(false))
	input.add_theme_font_size_override("font_size", T.px(14))
	for n in ["normal", "focus"]:
		var sb: StyleBoxFlat = T.box(T.GLASS, 18.0, T.LINE, 1.0)
		sb.content_margin_left = T.pf(16.0)
		sb.content_margin_right = T.pf(16.0)
		input.add_theme_stylebox_override(n, sb)
	sc.add_child(input)
	T.place(input, 82, 0, BODY_W - 82.0, 46)
	var page := {"title": null, "text": null}
	var show := func(title: String, text: String) -> void:
		(page["title"] as Label).text = title
		(page["text"] as Label).text = text
	var go := func(_t: String = "") -> void:
		var q: String = input.text.strip_edges()
		if q.is_empty():
			return
		for id in phone.call("_grid_apps"):
			if PhoneIcons.title(id).contains(q):
				_open_other(phone, id)
				return
		show.call("لا توجد نتائج", "لم يتم العثور على \"%s\" داخل عالم ريفال ستريت." % q)
	_button(sc, "اذهب", 0, 0, 72, 46, PS.accent(), Color.WHITE, func() -> void: go.call(), 14)
	input.text_submitted.connect(go)
	_sec(box, "المفضلة")
	var fc: Control = _slot(box, 86)
	var favs: Array = [["ريفال ستريت", Color("#4d8fff")], ["الأخبار", Color("#f472b6")], ["الطقس", Color("#33c799")], ["المتجر", Color("#fab833")]]
	var actions: Array = [
		func() -> void: show.call("مرحبًا في عالم ريفال ستريت", "استكشف المدينة من هاتفك."),
		func() -> void: show.call("أخبار ريفال ستريت", "رصيدك الآن %s ﷼." % Wallet.fmt(Wallet.balance())),
		func() -> void: _open_other(phone, "weather"),
		func() -> void: _open_other(phone, "store"),
	]
	for i in range(favs.size()):
		var x: float = BODY_W - 76.0 - i * 88.0
		var col: Color = favs[i][1]
		var tile: Panel = T.panel(Color(col, 0.19), 19.0)
		fc.add_child(tile)
		T.place(tile, x + 9.0, 0, 58, 58)
		_text(tile, String(favs[i][0]).substr(0, 1), 0, 13, 58, 20, col, true, HORIZONTAL_ALIGNMENT_CENTER)
		_text(fc, String(favs[i][0]), x, 64, 76, 12.5, T.MUT, false, HORIZONTAL_ALIGNMENT_CENTER)
		T.tap(fc, x, 0, 76, 86, actions[i], 16.0)
	var card: Control = _card(box, 100)
	page["title"] = _text(card, "", 16, 12, BODY_W - 32.0, 15.5, T.INK, true)
	var body: Label = _text(card, "", 16, 40, BODY_W - 32.0, 12.5, T.MUT)
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	T.place(body, 16, 40, BODY_W - 32.0, 52)
	page["text"] = body
	show.call("مرحبًا في عالم ريفال ستريت", "اقرأ آخر الأخبار وتحديثات اللعبة من هنا.")


static func _open_other(phone: Node, id: String) -> void:
	phone.call("close_app")
	phone.call("open_app", id)


# ------------------------------------------------------------------ camera
static func _camera(phone: Node, root: Control) -> void:
	var black := ColorRect.new()
	black.color = Color.BLACK
	black.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(black)
	T.place(black, 0, -26, T.W, T.H)
	_bar(phone, root, "الكاميرا")
	var view := SubViewportContainer.new()
	view.stretch = true
	view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(view)
	T.place(view, 14, 80, 344, 560)
	var sv := SubViewport.new()
	sv.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	view.add_child(sv)
	var cam := Camera3D.new()
	sv.add_child(cam)
	var follow := func() -> void:
		var src: Camera3D = phone.get_viewport().get_camera_3d()
		if src != null and is_instance_valid(cam):
			cam.global_transform = src.global_transform
			cam.fov = src.fov
	_timer(root, 0.016, follow)
	follow.call()
	for i in [1, 2]:
		var v: ColorRect = ColorRect.new()
		v.color = Color(1, 1, 1, 0.28)
		v.mouse_filter = Control.MOUSE_FILTER_IGNORE
		root.add_child(v)
		T.place(v, 14.0 + 344.0 * i / 3.0, 80, 1, 560)
		var h: ColorRect = v.duplicate()
		root.add_child(h)
		T.place(h, 14, 80.0 + 560.0 * i / 3.0, 344, 1)
	var flash := ColorRect.new()
	flash.color = Color.WHITE
	flash.modulate.a = 0.0
	flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ring: Panel = T.panel(Color(0, 0, 0, 0), 38.0, Color.WHITE, 4.0)
	root.add_child(ring)
	T.place(ring, 148, 660, 76, 76)
	var dot: Panel = T.panel(Color.WHITE, 29.0)
	ring.add_child(dot)
	T.place(dot, 9, 9, 58, 58)
	T.tap(root, 148, 660, 76, 76, func() -> void:
		var img: Image = sv.get_texture().get_image()
		if img == null or img.is_empty():
			_toast(phone, "تعذر التقاط الصورة")
			return
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SHOT_DIR))
		var path: String = "%s/shot_%d.png" % [SHOT_DIR, int(Time.get_unix_time_from_system() * 1000.0)]
		if img.save_png(path) != OK:
			_toast(phone, "تعذر حفظ الصورة")
			return
		flash.modulate.a = 0.9
		flash.create_tween().tween_property(flash, "modulate:a", 0.0, 0.4)
		_toast(phone, "تم حفظ الصورة"), 38.0)
	root.add_child(flash)
	T.place(flash, 0, -26, T.W, T.H)


# ------------------------------------------------------------------ settings
static func _settings(phone: Node, root: Control) -> void:
	var page := Control.new()
	page.layout_direction = Control.LAYOUT_DIRECTION_LTR
	page.mouse_filter = Control.MOUSE_FILTER_IGNORE
	page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(page)
	_settings_page(phone, page, "main")


static func _row(box: Control, glyph: String, col: Color, title: String, sub: String) -> Control:
	var c: Control = _card(box, 72)
	_square(c, BODY_W - 58.0, 15, glyph, col)
	_text(c, title, 60, 12 if not sub.is_empty() else 23, BODY_W - 130.0, 15.5, T.INK, true)
	if not sub.is_empty():
		_text(c, sub, 60, 39, BODY_W - 130.0, 12.5, T.MUT)
	return c


static func _switch(box: Control, title: String, glyph: String, col: Color, key: String) -> void:
	var c: Control = _row(box, glyph, col, title, "")
	var track: Panel = T.panel(Color.WHITE, 15.0)
	c.add_child(track)
	T.place(track, 16, 21, 50, 30)
	var knob: Panel = T.panel(Color.WHITE, 12.0)
	c.add_child(knob)
	var paint := func() -> void:
		var on: bool = bool(PS.get_value(key))
		track.add_theme_stylebox_override("panel", T.box(T.OK if on else Color(1, 1, 1, 0.18), 15.0))
		T.place(knob, 19.0 if on else 39.0, 24, 24, 24)
	paint.call()
	T.tap(c, 0, 0, BODY_W, 72, func() -> void:
		PS.set_value(key, not bool(PS.get_value(key)))
		paint.call(), 16.0)


static func _settings_page(phone: Node, page: Control, id: String) -> void:
	_clear(page)
	var titles := {"main": "الإعدادات", "display": "الشاشة والخلفية", "home": "الشاشة الرئيسية", "sound": "الصوت واللمس", "about": "حول الهاتف"}
	var back := Callable()
	if id != "main":
		back = func() -> void: _settings_page(phone, page, "main")
	_bar(phone, page, titles[id], back)
	var box: VBoxContainer = _body(page)
	var go := func(to: String) -> void: _settings_page(phone, page, to)
	match id:
		"main":
			var navs: Array = [
				["display", "الشاشة والخلفية", "اللون والخلفية والسطوع", "image", Color("#38c7db")],
				["home", "الشاشة الرئيسية", "الساعة وأسماء التطبيقات", "gear", Color("#94a3bd")],
				["sound", "الصوت واللمس", "الأصوات والاهتزاز", "music", Color("#ff6b85")],
				["about", "حول الهاتف", "معلومات وإعادة الضبط", "info", Color("#60a5fa")],
				["game", "إعدادات اللعبة", "الرسوميات والصوت والتحكم", "world", Color("#8b5cf6")],
			]
			for n in navs:
				var c: Control = _row(box, n[3], n[4], n[1], n[2])
				var chev: TextureRect = T.glyph("back", 18.0, T.FAINT, 2.0)
				chev.flip_h = true
				c.add_child(chev)
				T.place(chev, 16, 27, 18, 18)
				var to: String = n[0]
				T.tap(c, 0, 0, BODY_W, 72, func() -> void:
					if to == "game":
						var s: Node = phone.get_tree().get_first_node_in_group("settings_screen")
						if s != null and s.has_method("open"):
							phone.call("close")
							s.call("open")
					else:
						go.call(to), 16.0)
		"display":
			var ac: Control = _card(box, 100)
			_text(ac, "لون التمييز", 16, 12, BODY_W - 32.0, 15.5, T.INK, true)
			for i in range(PS.ACCENTS.size()):
				var x: float = BODY_W - 54.0 - i * 50.0
				var sel: bool = int(PS.get_value("accent")) == i
				var dot: Panel = T.panel(PS.ACCENTS[i], 19.0, Color.WHITE, 3.0 if sel else 0.0)
				ac.add_child(dot)
				T.place(dot, x, 46, 38, 38)
				var idx: int = i
				T.tap(ac, x, 46, 38, 38, func() -> void:
					PS.set_value("accent", idx)
					go.call("display"), 19.0)
			var wc: Control = _card(box, 350)
			_text(wc, "الخلفية", 16, 12, BODY_W - 32.0, 15.5, T.INK, true)
			for i in range(PhoneIcons.WALLS.size()):
				var x: float = BODY_W - 112.0 - (i % 3) * 104.0
				var y: float = 46.0 + (i / 3) * 128.0
				var pic := TextureRect.new()
				pic.texture = PhoneIcons.wallpaper(i)
				pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
				pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
				pic.clip_contents = true
				pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
				wc.add_child(pic)
				T.place(pic, x, y, 96, 120)
				var sel: bool = int(PS.get_value("wall_img")) == i and not bool(PS.get_value("custom_wall"))
				var frame: Panel = T.panel(Color(0, 0, 0, 0), 4.0, Color.WHITE if sel else T.LINE, 3.0 if sel else 1.0)
				wc.add_child(frame)
				T.place(frame, x, y, 96, 120)
				var idx: int = i
				T.tap(wc, x, y, 96, 120, func() -> void:
					PS.reset_wallpaper()
					PS.set_value("wall_img", idx)
					go.call("display"), 4.0)
			_button(wc, "اختيار صورة من الجهاز", 16, 304, BODY_W - 32.0, 34, T.GLASS2, T.INK, func() -> void: _pick_wallpaper(phone))
			var sl: Control = _card(box, 92)
			var defs: Array = [["تعتيم", "wall_dim", 0.0, 0.7], ["السطوع", "brightness", 0.4, 1.0]]
			for i in range(defs.size()):
				var d: Array = defs[i]
				_text(sl, d[0], BODY_W - 86.0, 12 + i * 38, 70, 12.5, T.MUT)
				var key: String = d[1]
				var s: HSlider = _slider(sl, 16, 10 + i * 38, BODY_W - 110.0, d[2], d[3], 0.05, float(PS.get_value(key)))
				s.value_changed.connect(func(v: float) -> void: PS.set_value(key, v))
		"home":
			_switch(box, "نظام ٢٤ ساعة", "clock", Color("#94a3bd"), "clock_24h")
			_switch(box, "إظهار التاريخ", "calendar", Color("#60a5fa"), "show_date")
			_switch(box, "إظهار أسماء التطبيقات", "gear", Color("#38c7db"), "show_app_names")
		"sound":
			_switch(box, "أصوات اللمس", "music", Color("#ff6b85"), "touch_sound")
			_switch(box, "الاهتزاز", "phone", Color("#47d675"), "haptics")
		"about":
			var c: Control = _card(box, 190)
			var ic := TextureRect.new()
			ic.texture = PhoneIcons.icon("settings")
			ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			c.add_child(ic)
			T.place(ic, 124, 24, 92, 92)
			_text(c, "هاتف ريفال ستريت", 0, 128, BODY_W, 19, T.INK, true, HORIZONTAL_ALIGNMENT_CENTER)
			_text(c, "الإصدار 2.0", 0, 156, BODY_W, 12.5, T.MUT, false, HORIZONTAL_ALIGNMENT_CENTER)
			_button(_slot(box, 48), "إعادة ضبط إعدادات الهاتف", 0, 0, BODY_W, 48, T.GLASS2, T.INK, func() -> void:
				PS.reset_all()
				_toast(phone, "تمت إعادة الضبط")
				go.call("main"), 14)


static func _pick_wallpaper(phone: Node) -> void:
	var dlg := FileDialog.new()
	dlg.use_native_dialog = true
	dlg.access = FileDialog.ACCESS_FILESYSTEM
	dlg.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	dlg.filters = PackedStringArray(["*.png, *.jpg, *.jpeg, *.webp ; الصور"])
	dlg.file_selected.connect(func(path: String) -> void:
		var ok: bool = PS.import_wallpaper(path)
		_toast(phone, "تم تعيين الخلفية" if ok else "تعذر قراءة الصورة")
		dlg.queue_free())
	dlg.canceled.connect(dlg.queue_free)
	phone.add_child(dlg)
	dlg.popup_centered_ratio(0.8)
