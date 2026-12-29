extends RefCounted
## Contents of the phone apps. PhoneSystem calls  PhoneApps.build(app_id, phone, root)  when an app is opened.
## Right now every app shows the same clean "coming soon" page; the main apps (call, messages, ride, weather)
## get their own screens in the next section: replace the `_placeholder` call for them inside build().
##   root   = empty Control that fills the app page (its background is already painted).
##   phone  = the PhoneSystem node:  phone.d(x) scales a design size (a 360 x 780 screen) to pixels,
##            phone.close_app() goes back to the home screen.

const UI = preload("res://ui/UIKit.gd")
const Icons = preload("res://ui/Icons.gd")
const PhoneIcons = preload("res://ui/PhoneIcons.gd")
const T = preload("res://ui/PhoneTheme.gd")
const Wallet = preload("res://ui/Wallet.gd")
const PhoneSettingsApp = preload("res://ui/PhoneSettingsApp.gd")
const WeaponDB = preload("res://ui/WeaponDB.gd")
const PhoneMessages = preload("res://ui/PhoneMessages.gd")
const PhoneDialer = preload("res://ui/PhoneDialer.gd")
const PhoneRefApps = preload("res://ui/PhoneRefApps.gd")

const BG := Color("#0c0e13")   # .app background of the phone design


## Title bar (back arrow + title) used by the pages in this file.
static func app_bar(_app_id: String, phone: Node, root: Control, title: String) -> void:
	PhoneRefApps._bar(phone, root, title)


static func _placeholder(app_id: String, phone: Node, root: Control) -> void:
	app_bar(app_id, phone, root, PhoneIcons.title(app_id))
	var l := UI.label("قريباً", _d(phone, 18), UI.MUTED)
	l.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(l)


static func background(app_id: String) -> Color:
	return T.MIL_BG if app_id == "military" else BG


static func _d(phone: Node, x: float) -> int:
	return int(phone.call("d", x))


static func build(app_id: String, phone: Node, root: Control) -> void:
	if PhoneRefApps.build(app_id, phone, root):
		return
	if app_id == "settings":
		PhoneSettingsApp.build(phone, root)
		return
	if app_id == "messages":
		PhoneMessages.build(phone, root)
		return
	if app_id == "call":
		PhoneDialer.build(phone, root)
		return
	if app_id == "weather":
		_weather(app_id, phone, root)
		return
	if app_id == "store":
		_store(app_id, phone, root)
		return
	if app_id == "ride":
		_ride(app_id, phone, root)
		return
	if app_id == "military":
		_military(app_id, phone, root)
		return
	_placeholder(app_id, phone, root)


# ------------------------------------------------------------------ weather + time of day
const TIME_PRESETS: Array = [
	["فجر", 5.0], ["شروق", 6.0], ["صباح", 9.0],
	["ظهر", 12.0], ["عصر", 16.0], ["غروب", 18.0],
	["مساء", 20.0], ["ليل", 23.0], ["منتصف الليل", 0.0],
]


## Weather app: shows the in-game time and lets the player change it (presets, +/- buttons, pause, speed).
## Uses buttons only (no sliders) so it works with the touch screen.
static func _weather(app_id: String, phone: Node, root: Control) -> void:
	app_bar(app_id, phone, root, "الطقس والوقت")
	# the page is taller than the phone screen: it lives in a ScrollContainer. PhoneSystem scrolls it with a finger drag
	# (it looks for ScrollContainers inside the open app); the container's own input is off so the two never fight.
	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.offset_top = float(_d(phone, 92))
	scroll.offset_left = float(_d(phone, 16))
	scroll.offset_right = -float(_d(phone, 16))
	scroll.offset_bottom = -float(_d(phone, 8))
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	scroll.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", _d(phone, 10))
	scroll.add_child(box)
	var dn: Node = phone.get_tree().get_first_node_in_group("day_night")
	if dn == null:
		var none := UI.label("نظام الوقت غير متوفر", _d(phone, 18), UI.MUTED)
		none.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		box.add_child(none)
		return

	var time_label := UI.label("", _d(phone, 52), Color.WHITE, true)
	time_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(time_label)
	var phase_label := UI.label("", _d(phone, 19), UI.ACCENT, true)
	phase_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(phase_label)

	# moon phase: its name, and buttons that move the moon through its phases (a few days at a time)
	var moon_label: Label = null
	if dn.has_method("add_moon_days"):
		var moon_row := HBoxContainer.new()
		moon_row.add_theme_constant_override("separation", _d(phone, 8))
		box.add_child(moon_row)
		for md_step in [-3.0, 3.0]:
			var days: float = md_step
			var mb := UI.button("%+d أيام" % int(days), UI.SURFACE_3, _d(phone, 14), _d(phone, 34), _d(phone, 12))
			mb.pressed.connect(func() -> void:
				dn.call("add_moon_days", days))
			moon_row.add_child(mb)
			if md_step < 0.0:
				moon_label = UI.label("", _d(phone, 15), UI.MUTED)
				moon_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				moon_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
				moon_row.add_child(moon_label)

	# weather (clear / normal rain / heavy rain / snow) - only when the WeatherController node exists in the scene
	var wc: Node = phone.get_tree().get_first_node_in_group("weather_controller")
	var weather_buttons: Dictionary = {}
	if wc != null:
		var wgrid := GridContainer.new()
		wgrid.columns = 2
		wgrid.add_theme_constant_override("h_separation", _d(phone, 8))
		wgrid.add_theme_constant_override("v_separation", _d(phone, 6))
		box.add_child(wgrid)
		for c in wc.call("condition_list"):
			var cid: String = String(c["id"])
			var wb := UI.button(String(c["title"]), UI.SURFACE_3, _d(phone, 16), _d(phone, 38), _d(phone, 12))
			wb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			wb.pressed.connect(func() -> void:
				wc.call("set_condition", cid))
			wgrid.add_child(wb)
			weather_buttons[cid] = wb

	var sec1 := UI.label("اختر وقتاً", _d(phone, 15), UI.MUTED)
	box.add_child(sec1)
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", _d(phone, 8))
	grid.add_theme_constant_override("v_separation", _d(phone, 8))
	box.add_child(grid)

	var sec2 := UI.label("تعديل الوقت", _d(phone, 15), UI.MUTED)
	box.add_child(sec2)
	var adjust := HBoxContainer.new()
	adjust.add_theme_constant_override("separation", _d(phone, 8))
	box.add_child(adjust)

	var sec3 := UI.label("مرور الوقت", _d(phone, 15), UI.MUTED)
	box.add_child(sec3)
	var run_button := UI.button("", UI.SURFACE_3, _d(phone, 16), _d(phone, 42), _d(phone, 12))
	box.add_child(run_button)
	var speed_row := HBoxContainer.new()
	speed_row.add_theme_constant_override("separation", _d(phone, 8))
	box.add_child(speed_row)

	var speed_buttons: Array[Button] = []
	var speeds: Array[float] = [1.0, 5.0, 20.0]
	var refresh: Callable = func() -> void:
		if not is_instance_valid(dn):
			return
		time_label.text = String(dn.call("clock_text"))
		var h: float = float(dn.get("hours"))
		var day: float = clampf(sin((h - 6.0) / 12.0 * PI) * 0.5 + 0.5, 0.0, 1.0)
		var temp: int = int(round(12.0 + day * 14.0))
		phase_label.text = "%s  ·  %d°" % [String(dn.call("phase_name")), temp]
		if moon_label != null:
			moon_label.text = "القمر: %s" % String(dn.call("moon_phase_name"))
		var running: bool = bool(dn.get("running"))
		run_button.text = "إيقاف مرور الوقت" if running else "تشغيل مرور الوقت"
		UI.style_button(run_button, UI.SURFACE_3 if running else UI.ACCENT, _d(phone, 12))
		if wc != null and is_instance_valid(wc):
			for wid in weather_buttons:
				UI.style_button(weather_buttons[wid], UI.ACCENT if String(wc.get("condition")) == String(wid) else UI.SURFACE_3, _d(phone, 12))
		var mult: float = float(dn.call("speed_multiplier"))
		for i in range(speed_buttons.size()):
			UI.style_button(speed_buttons[i], UI.ACCENT if absf(mult - speeds[i]) < 0.01 else UI.SURFACE_3, _d(phone, 12))

	for preset in TIME_PRESETS:
		var hour: float = float(preset[1])
		var b := UI.button(String(preset[0]), UI.SURFACE_3, _d(phone, 15), _d(phone, 40), _d(phone, 12))
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(func() -> void:
			dn.call("set_time", hour)
			refresh.call())
		grid.add_child(b)

	var steps: Array = [["-1 س", -60.0], ["-15 د", -15.0], ["+15 د", 15.0], ["+1 س", 60.0]]
	for st in steps:
		var minutes: float = float(st[1])
		var b := UI.button(String(st[0]), UI.SURFACE_3, _d(phone, 15), _d(phone, 40), _d(phone, 12))
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(func() -> void:
			dn.call("add_minutes", minutes)
			refresh.call())
		adjust.add_child(b)

	run_button.pressed.connect(func() -> void:
		dn.call("set_running", not bool(dn.get("running")))
		refresh.call())
	for i in range(speeds.size()):
		var mult: float = speeds[i]
		var b := UI.button("×%d" % int(mult), UI.SURFACE_3, _d(phone, 16), _d(phone, 40), _d(phone, 12))
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(func() -> void:
			dn.call("set_speed", mult)
			refresh.call())
		speed_row.add_child(b)
		speed_buttons.append(b)

	var timer := Timer.new()
	timer.wait_time = 0.25
	timer.autostart = true
	timer.timeout.connect(func() -> void: refresh.call())
	root.add_child(timer)
	refresh.call()


# ------------------------------------------------------------------ ammo store
## Draws the ammo glyph of a product: rifle / pistol / sniper rounds, a shotgun shell or an RPG rocket.
class AmmoIcon extends Control:
	var kind := "rifle"

	func _draw() -> void:
		var w := size.x
		var h := size.y
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.11, 0.125, 0.16), true)
		var brass := Color(0.88, 0.68, 0.28)
		var brass_d := Color(0.60, 0.44, 0.14)
		var cop := Color(0.78, 0.42, 0.22)
		match kind:
			"rifle":
				for i in 3:
					_round(Vector2(w * (0.20 + 0.23 * i), h * 0.16), w * 0.15, h * 0.68, h * 0.26, brass, brass_d, cop)
			"pistol":
				for i in 3:
					_round(Vector2(w * (0.20 + 0.23 * i), h * 0.30), w * 0.15, h * 0.50, h * 0.14, brass, brass_d, brass.lightened(0.15))
			"sniper":
				_round(Vector2(w * 0.38, h * 0.08), w * 0.24, h * 0.84, h * 0.34, brass, brass_d, Color(0.75, 0.77, 0.80))
			"mag":   # Beretta 92 magazine (15 rounds per purchase): steel body leaning back, rounds peeking out, base plate
				var steel := Color(0.46, 0.49, 0.55)
				var steel_d := Color(0.28, 0.30, 0.35)
				for i in 2:
					_round(Vector2(w * (0.36 + 0.17 * i), h * 0.06), w * 0.13, h * 0.30, h * 0.12, brass, brass_d, brass.lightened(0.15))
				draw_colored_polygon(PackedVector2Array([Vector2(w * 0.32, h * 0.30), Vector2(w * 0.68, h * 0.30), Vector2(w * 0.60, h * 0.86), Vector2(w * 0.24, h * 0.86)]), steel)
				draw_colored_polygon(PackedVector2Array([Vector2(w * 0.32, h * 0.30), Vector2(w * 0.38, h * 0.30), Vector2(w * 0.30, h * 0.86), Vector2(w * 0.24, h * 0.86)]), steel_d)
				for i in 4:
					draw_rect(Rect2(w * (0.43 + 0.0 * i), h * (0.42 + 0.10 * i), w * 0.08, h * 0.035), steel_d, true)
				draw_rect(Rect2(w * 0.20, h * 0.86, w * 0.46, h * 0.07), steel_d, true)
			"shell":
				for i in 2:
					var x := w * (0.24 + 0.30 * i)
					draw_rect(Rect2(x, h * 0.20, w * 0.22, h * 0.46), Color(0.78, 0.16, 0.14), true)
					draw_rect(Rect2(x, h * 0.20, w * 0.22, h * 0.07), Color(0.95, 0.35, 0.30), true)
					draw_rect(Rect2(x - w * 0.015, h * 0.66, w * 0.25, h * 0.16), brass, true)
					draw_rect(Rect2(x - w * 0.015, h * 0.78, w * 0.25, h * 0.04), brass_d, true)
			"rocket":
				var cx := w * 0.5
				draw_rect(Rect2(cx - w * 0.10, h * 0.40, w * 0.20, h * 0.40), Color(0.36, 0.42, 0.28), true)
				draw_colored_polygon(PackedVector2Array([Vector2(cx - w * 0.10, h * 0.40), Vector2(cx, h * 0.10), Vector2(cx + w * 0.10, h * 0.40)]), Color(0.80, 0.22, 0.18))
				draw_colored_polygon(PackedVector2Array([Vector2(cx - w * 0.10, h * 0.66), Vector2(cx - w * 0.26, h * 0.88), Vector2(cx - w * 0.10, h * 0.80)]), Color(0.24, 0.28, 0.20))
				draw_colored_polygon(PackedVector2Array([Vector2(cx + w * 0.10, h * 0.66), Vector2(cx + w * 0.26, h * 0.88), Vector2(cx + w * 0.10, h * 0.80)]), Color(0.24, 0.28, 0.20))
				draw_rect(Rect2(cx - w * 0.10, h * 0.50, w * 0.20, h * 0.04), Color(0.9, 0.8, 0.3), true)

	## One round: body + pointed tip + rim at the base.
	func _round(p: Vector2, bw: float, bh: float, tip: float, body: Color, rim: Color, tip_col: Color) -> void:
		draw_rect(Rect2(p.x, p.y + tip, bw, bh - tip), body, true)
		draw_rect(Rect2(p.x - bw * 0.08, p.y + bh - bh * 0.07, bw * 1.16, bh * 0.07), rim, true)
		draw_rect(Rect2(p.x, p.y + tip, bw, bh * 0.025), rim, true)
		draw_colored_polygon(PackedVector2Array([Vector2(p.x, p.y + tip), Vector2(p.x + bw * 0.22, p.y + tip * 0.38), Vector2(p.x + bw * 0.5, p.y), Vector2(p.x + bw * 0.78, p.y + tip * 0.38), Vector2(p.x + bw, p.y + tip)]), tip_col)


## Puts "<price> <riyal logo>" in the middle of a button (the button's own text stays empty). Returns the row so its colours can be changed.
static func _price_on_button(phone: Node, b: Button, price: int, px: int, prefix: String = "", col: Color = Color.WHITE) -> HBoxContainer:
	var old := b.get_node_or_null("PriceRow")
	if old != null:
		old.queue_free()
	var txt := ("%s %d" % [prefix, price]) if prefix != "" else str(price)
	var row := Wallet.price_row(txt, _d(phone, px), col, col)
	row.name = "PriceRow"
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	b.add_child(row)
	return row


static func _store(app_id: String, phone: Node, root: Control) -> void:
	app_bar(app_id, phone, root, "متجر الذخيرة")
	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.offset_top = float(_d(phone, 92))
	scroll.offset_left = float(_d(phone, 16))
	scroll.offset_right = -float(_d(phone, 16))
	scroll.offset_bottom = -float(_d(phone, 8))
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	scroll.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", _d(phone, 10))
	scroll.add_child(box)

	# balance card
	var bal_panel := PanelContainer.new()
	bal_panel.add_theme_stylebox_override("panel", UI.box(Color(0.16, 0.14, 0.07), _d(phone, 18), Color(0.98, 0.78, 0.20, 0.45), 1, _d(phone, 16), _d(phone, 12)))
	box.add_child(bal_panel)
	var bal_row := HBoxContainer.new()
	bal_row.add_theme_constant_override("separation", _d(phone, 12))
	bal_panel.add_child(bal_row)
	var bal_col := VBoxContainer.new()
	bal_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bal_row.add_child(bal_col)
	bal_col.add_child(UI.label("رصيدك", _d(phone, 13), UI.MUTED))
	var bal_line := HBoxContainer.new()
	bal_line.add_theme_constant_override("separation", _d(phone, 8))
	bal_col.add_child(bal_line)
	var bal_label := UI.label("", _d(phone, 28), Wallet.GREEN, true)
	bal_line.add_child(bal_label)
	bal_line.add_child(Wallet.make_icon(float(_d(phone, 26)), Wallet.GREEN))
	var hint_row := HBoxContainer.new()
	hint_row.add_theme_constant_override("separation", _d(phone, 5))
	bal_col.add_child(hint_row)
	hint_row.add_child(UI.label("لاعب +%d (رأس +%d)  ·  NPC +%d (رأس +%d)" % [Wallet.KILL_REWARD, Wallet.HEADSHOT_REWARD, Wallet.NPC_KILL_REWARD, Wallet.NPC_HEADSHOT_REWARD], _d(phone, 12), UI.MUTED))
	hint_row.add_child(Wallet.make_icon(float(_d(phone, 11)), UI.MUTED))
	bal_col.add_child(UI.label("الموت = -%d" % Wallet.DEATH_PENALTY, _d(phone, 12), UI.DANGER))

	var toast := UI.label("", _d(phone, 14), UI.GOOD, true)
	toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	toast.custom_minimum_size = Vector2(0, _d(phone, 20))
	box.add_child(toast)
	box.add_child(UI.label("الذخيرة تصلك فور الشراء", _d(phone, 13), UI.MUTED))

	var refreshers: Array[Callable] = []
	var say := func(text: String, col: Color) -> void:
		toast.text = text
		toast.add_theme_color_override("font_color", col)
		toast.modulate.a = 1.0
		var tw := toast.create_tween()
		tw.tween_interval(1.6)
		tw.tween_property(toast, "modulate:a", 0.0, 0.5)

	for id in WeaponDB.SHOP_ORDER:
		var wid: String = id
		var item: Dictionary = WeaponDB.AMMO_SHOP[wid]
		var wname: String = String(WeaponDB.data(WeaponDB.index_of(wid))["name"])
		var qty: int = int(item["qty"])
		var price: int = int(item["price"])
		var card := PanelContainer.new()
		card.add_theme_stylebox_override("panel", UI.box(UI.SURFACE_2, _d(phone, 18), Color(1, 1, 1, 0.06), 1, _d(phone, 10), _d(phone, 10)))
		box.add_child(card)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", _d(phone, 12))
		card.add_child(row)
		var ic := AmmoIcon.new()
		ic.kind = String(item["kind"])
		ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		ic.custom_minimum_size = Vector2(_d(phone, 62), _d(phone, 62))
		row.add_child(ic)
		var col := VBoxContainer.new()
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		col.add_theme_constant_override("separation", _d(phone, 2))
		row.add_child(col)
		var name_row := HBoxContainer.new()
		name_row.add_theme_constant_override("separation", _d(phone, 8))
		col.add_child(name_row)
		name_row.add_child(UI.label(wname, _d(phone, 18), Color.WHITE, true))
		var chip := UI.label(String(item["cal"]), _d(phone, 11), Color(0.98, 0.78, 0.20), true)
		name_row.add_child(chip)
		col.add_child(UI.label("%d %s" % [qty, String(item["unit"])], _d(phone, 14), UI.TEXT))
		var owned := UI.label("", _d(phone, 12), UI.MUTED)
		col.add_child(owned)
		var buy := UI.button("", UI.ACCENT, _d(phone, 16), _d(phone, 44), _d(phone, 12))
		buy.custom_minimum_size = Vector2(_d(phone, 96), _d(phone, 44))
		buy.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(buy)
		_price_on_button(phone, buy, price, 16)
		buy.pressed.connect(func() -> void:
			if int(WeaponDB.ammo(wid)[1]) >= WeaponDB.MAX_RESERVE:
				say.call("المخزون ممتلئ", UI.DANGER)
				return
			if not Wallet.spend(price):
				say.call("رصيدك غير كافٍ", UI.DANGER)
				return
			WeaponDB.add_reserve(wid, qty)
			var tc: Node = phone.get_tree().get_first_node_in_group("touch_controls")
			var mm = tc.get("_minimap") if tc != null else null
			if mm != null and mm.has_method("set_weapon"):
				mm.call("set_weapon", WeaponDB.current_id())   # re-reads the ammo of the equipped weapon
			say.call("تمت إضافة %d %s  %s" % [qty, String(item["unit"]), wname], UI.GOOD))
		refreshers.append(func() -> void:
			owned.text = "لديك: %d" % int(WeaponDB.ammo(wid)[1])
			var ok: bool = Wallet.balance() >= price
			buy.disabled = not ok
			UI.style_button(buy, UI.ACCENT if ok else Color(0.22, 0.24, 0.28), _d(phone, 12)))

	var refresh := func(_d_: int = 0, _t_: String = "") -> void:
		bal_label.text = Wallet.fmt(Wallet.balance())
		for f in refreshers:
			f.call()
	refresh.call()
	Wallet.listeners.append(refresh)
	root.tree_exiting.connect(func() -> void: Wallet.listeners.erase(refresh))
	box.add_child(UI.spacer(float(_d(phone, 16))))


# ------------------------------------------------------------------ cars app ("ride")
## Fallback picture (drawn) in case the photo file is missing.
class CarIcon extends Control:
	func _draw() -> void:
		var w := size.x
		var h := size.y
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.11, 0.125, 0.16), true)
		var body := Color(0.18, 0.42, 0.86)
		var dark := Color(0.08, 0.10, 0.14)
		draw_colored_polygon(PackedVector2Array([
			Vector2(w * 0.10, h * 0.62), Vector2(w * 0.14, h * 0.50), Vector2(w * 0.34, h * 0.46), Vector2(w * 0.44, h * 0.30),
			Vector2(w * 0.66, h * 0.30), Vector2(w * 0.78, h * 0.46), Vector2(w * 0.90, h * 0.52), Vector2(w * 0.92, h * 0.64)]), body)
		for cx in [0.28, 0.74]:
			draw_circle(Vector2(w * cx, h * 0.66), h * 0.13, dark, true, -1.0, true)


## Fallback picture (drawn) for the helicopter: put a real picture at ui/icons/cars/helicopter.png and it is used instead.
class HeliIcon extends Control:
	func _draw() -> void:
		var w := size.x
		var h := size.y
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.11, 0.125, 0.16), true)
		var body := Color(0.18, 0.42, 0.86)
		var dark := Color(0.08, 0.10, 0.14)
		draw_colored_polygon(PackedVector2Array([
			Vector2(w * 0.30, h * 0.60), Vector2(w * 0.32, h * 0.46), Vector2(w * 0.42, h * 0.38), Vector2(w * 0.58, h * 0.38),
			Vector2(w * 0.66, h * 0.50), Vector2(w * 0.64, h * 0.62), Vector2(w * 0.50, h * 0.66)]), body)
		draw_line(Vector2(w * 0.64, h * 0.50), Vector2(w * 0.90, h * 0.44), body, h * 0.04, true)
		draw_line(Vector2(w * 0.22, h * 0.30), Vector2(w * 0.78, h * 0.30), dark, h * 0.025, true)
		draw_line(Vector2(w * 0.50, h * 0.30), Vector2(w * 0.50, h * 0.38), dark, h * 0.03, true)
		draw_line(Vector2(w * 0.30, h * 0.72), Vector2(w * 0.62, h * 0.72), dark, h * 0.03, true)


## The vehicles you can call (kind: "car" -> CarSystem, "heli" -> HelicopterSystem). Each one is a card with its real picture (ui/icons/cars/*.png, rendered from the game model).
## Add a car by adding an entry here (and its picture). "طلب" brings it to a free spot around the player (vehicles/CarSystem.gd).
const RIDE_CARS: Array = [
	{"kind": "car", "car_id": "bmw", "name": "Luxury Coupe", "info": "كوبيه رياضية", "photo": "res://ui/icons/cars/bmw_m4.png"},
	{"kind": "car", "car_id": "supra", "name": "Sport Coupe GT", "info": "كوبيه رياضية - دفع خلفي", "photo": "res://ui/icons/cars/toyota_gr_supra.png"},
	{"kind": "car", "car_id": "challenger", "name": "Muscle Car", "info": "ماسل كار - دفع خلفي", "photo": "res://ui/icons/cars/dodge_challenger_srt.png"},
	{"kind": "car", "car_id": "nissan", "name": "4x4 Pickup", "info": "بيك أب - دفع رباعي", "photo": "res://ui/icons/cars/nissan_4x4.png"},   # picture: put your own 640x360 PNG at ui/icons/cars/nissan_4x4.png (until it exists the drawn fallback is shown)
	{"kind": "car", "car_id": "audi", "name": "Sport Wagon", "info": "ستيشن رياضية - دفع رباعي", "photo": "res://ui/icons/cars/audi_rs6.png"},
	{"kind": "car", "car_id": "m5", "name": "Super Sedan", "info": "سيدان رياضية - دفع رباعي", "photo": "res://ui/icons/cars/sedan_m5.png"},
	{"kind": "car", "car_id": "landcruiser", "name": "Desert SUV", "info": "دفع رباعي - فل سايز", "photo": "res://ui/icons/cars/land_cruiser.png"},
]   # (the helicopter is NOT here any more: it is only in the military equipment app, with a price)


static func _ride(app_id: String, phone: Node, root: Control) -> void:
	app_bar(app_id, phone, root, "المركبات")
	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.offset_top = float(_d(phone, 92))
	scroll.offset_left = float(_d(phone, 14))
	scroll.offset_right = -float(_d(phone, 14))
	scroll.offset_bottom = -float(_d(phone, 8))
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	scroll.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", _d(phone, 14))
	scroll.add_child(box)

	var toast := UI.label("", _d(phone, 14), UI.GOOD, true)
	toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	toast.custom_minimum_size = Vector2(0, _d(phone, 20))
	box.add_child(toast)
	var say := func(text: String, col: Color) -> void:
		if not is_instance_valid(toast):
			return
		toast.text = text
		toast.add_theme_color_override("font_color", col)
		toast.modulate.a = 1.0
		var tw := toast.create_tween()
		tw.tween_interval(1.8)
		tw.tween_property(toast, "modulate:a", 0.0, 0.5)

	for c in RIDE_CARS:
		var card := PanelContainer.new()
		var csb := UI.box(UI.SURFACE_2, _d(phone, 22), Color(1, 1, 1, 0.08), 1, 0, 0)
		card.add_theme_stylebox_override("panel", csb)
		# (no clip_children here: on phones / the compatibility renderer it paints the whole card as a black square)
		box.add_child(card)
		var col := VBoxContainer.new()
		col.add_theme_constant_override("separation", 0)
		card.add_child(col)
		# the car's picture
		var photo_margin := MarginContainer.new()
		for side in ["margin_left", "margin_right", "margin_top"]:
			photo_margin.add_theme_constant_override(side, _d(phone, 8))
		photo_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
		col.add_child(photo_margin)
		var photo_holder := Control.new()
		photo_holder.custom_minimum_size = Vector2(0, _d(phone, 160))
		photo_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
		photo_margin.add_child(photo_holder)
		var tex: Texture2D = ResourceTrace.load_res(String(c["photo"])) if ResourceLoader.exists(String(c["photo"])) else null
		if tex != null:
			var pic := TextureRect.new()
			pic.texture = tex
			pic.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
			pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
			pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
			pic.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			photo_holder.add_child(pic)
		else:
			var fb: Control = HeliIcon.new() if String(c.get("kind", "car")) == "heli" else CarIcon.new()
			fb.mouse_filter = Control.MOUSE_FILTER_IGNORE
			fb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			photo_holder.add_child(fb)
		# name + "طلب"
		var info_panel := MarginContainer.new()
		info_panel.add_theme_constant_override("margin_left", _d(phone, 14))
		info_panel.add_theme_constant_override("margin_right", _d(phone, 14))
		info_panel.add_theme_constant_override("margin_top", _d(phone, 10))
		info_panel.add_theme_constant_override("margin_bottom", _d(phone, 12))
		col.add_child(info_panel)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", _d(phone, 12))
		info_panel.add_child(row)
		var txt := VBoxContainer.new()
		txt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		txt.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		txt.add_theme_constant_override("separation", _d(phone, 2))
		row.add_child(txt)
		txt.add_child(UI.label(String(c["name"]), _d(phone, 18), Color.WHITE, true))
		txt.add_child(UI.label(String(c["info"]), _d(phone, 13), UI.MUTED))
		var req := UI.button("طلب", UI.ACCENT, _d(phone, 17), _d(phone, 46), _d(phone, 14))
		req.custom_minimum_size = Vector2(_d(phone, 88), _d(phone, 46))
		req.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(req)
		var is_heli := String(c.get("kind", "car")) == "heli"
		var car_id := String(c.get("car_id", "bmw"))
		req.pressed.connect(func() -> void:
			var cs: Node = phone.get_tree().get_first_node_in_group("helicopter_system" if is_heli else "car_system")
			var fn := "request_helicopter" if is_heli else "request_car"
			if cs == null or not cs.has_method(fn):
				say.call("الخدمة غير متاحة الآن", UI.DANGER)
				return
			req.disabled = true
			req.text = "جاري الطلب…"
			say.call("الهليكوبتر في الطريق إليك" if is_heli else "السيارة في الطريق إليك", UI.GOOD)
			# a short wait so it feels like a real request; then the vehicle is brought to a free spot next to the player
			phone.get_tree().create_timer(1.2).timeout.connect(func() -> void:
				if not is_instance_valid(cs):
					return
				if not is_heli:
					cs.set_meta("req_car", car_id)   # which car the CarSystem brings (it reads this in request_car)
				cs.call(fn, func(res: Dictionary) -> void:
					if is_instance_valid(req):
						req.disabled = false
						req.text = "طلب"
					if bool(res.get("ok", false)):
						if is_instance_valid(phone):
							phone.call("close")   # the phone closes so you see the vehicle arrive next to you
					else:
						say.call(String(res.get("msg", "تعذّر إحضار المركبة")), UI.DANGER))))
	box.add_child(UI.spacer(float(_d(phone, 16))))


# ------------------------------------------------------------------ military equipment app ("military")
## Same idea as the cars app (cards + request button) but a different look: dark olive screen, sharp corners, tactical grid
## with corner brackets over the picture, segmented stat bars and a status strip.
const MIL_BG := Color(0.035, 0.05, 0.04)
const MIL_PANEL := Color(0.075, 0.095, 0.075)
const MIL_ACC := Color(0.60, 0.80, 0.30)
const MIL_AMBER := Color(0.96, 0.74, 0.20)
const MIL_LINE := Color(0.60, 0.80, 0.30, 0.30)


## Faint grid + four corner brackets drawn over the picture.
class MilFrame extends Control:
	func _corner(o: Vector2, sx: float, sy: float, l: float, col: Color) -> void:
		draw_line(o, o + Vector2(l * sx, 0.0), col, 2.0, true)
		draw_line(o, o + Vector2(0.0, l * sy), col, 2.0, true)

	func _draw() -> void:
		var w := size.x
		var h := size.y
		var grid := Color(0.60, 0.80, 0.30, 0.07)
		for i in range(1, 8):
			draw_line(Vector2(w * float(i) / 8.0, 0.0), Vector2(w * float(i) / 8.0, h), grid, 1.0)
		for j in range(1, 5):
			draw_line(Vector2(0.0, h * float(j) / 5.0), Vector2(w, h * float(j) / 5.0), grid, 1.0)
		var l := minf(w, h) * 0.13
		var col := Color(0.60, 0.80, 0.30, 0.95)
		_corner(Vector2(4, 4), 1.0, 1.0, l, col)
		_corner(Vector2(w - 4, 4), -1.0, 1.0, l, col)
		_corner(Vector2(4, h - 4), 1.0, -1.0, l, col)
		_corner(Vector2(w - 4, h - 4), -1.0, -1.0, l, col)


## Segmented bar (12 blocks) for the stat rows.
class MilStat extends Control:
	var value: float = 0.5

	func _draw() -> void:
		var n := 12
		var gap := 2.0
		var sw := (size.x - gap * float(n - 1)) / float(n)
		for i in range(n):
			var on: bool = float(i + 1) / float(n) <= value + 0.001
			draw_rect(Rect2(float(i) * (sw + gap), 0.0, sw, size.y), Color(0.60, 0.80, 0.30, 0.95) if on else Color(1, 1, 1, 0.08), true)


## Fallback picture (drawn) for the FPV drone, used when ui/icons/military/drone.png does not exist.
class MilDroneIcon extends Control:
	func _draw() -> void:
		var c := size * 0.5
		var s := minf(size.x, size.y)
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.05, 0.07, 0.05), true)
		var arm := Color(0.20, 0.24, 0.20)
		var green := Color(0.60, 0.80, 0.30)
		for k in [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
			var tip: Vector2 = c + Vector2(k.x, k.y) * s * 0.26
			draw_line(c, tip, arm, s * 0.035, true)
			draw_circle(tip, s * 0.13, Color(0.12, 0.15, 0.12, 0.9), true, -1.0, true)
			draw_arc(tip, s * 0.13, 0.0, TAU, 28, green, 1.5, true)
			draw_circle(tip, s * 0.025, green, true, -1.0, true)
		draw_rect(Rect2(c - Vector2(s * 0.07, s * 0.11), Vector2(s * 0.14, s * 0.22)), Color(0.16, 0.19, 0.16), true)
		draw_rect(Rect2(c - Vector2(s * 0.035, s * 0.14), Vector2(s * 0.07, s * 0.05)), green, true)


## Fallback picture (drawn) for the helicopter, used when ui/icons/military/helicopter.png does not exist.
class MilHeliIcon extends Control:
	func _draw() -> void:
		var w := size.x
		var h := size.y
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.05, 0.07, 0.05), true)
		var body := Color(0.30, 0.38, 0.20)
		var dark := Color(0.12, 0.15, 0.12)
		var green := Color(0.60, 0.80, 0.30)
		draw_colored_polygon(PackedVector2Array([
			Vector2(w * 0.30, h * 0.60), Vector2(w * 0.32, h * 0.46), Vector2(w * 0.42, h * 0.38), Vector2(w * 0.58, h * 0.38),
			Vector2(w * 0.66, h * 0.50), Vector2(w * 0.64, h * 0.62), Vector2(w * 0.50, h * 0.66)]), body)
		draw_line(Vector2(w * 0.64, h * 0.50), Vector2(w * 0.90, h * 0.44), body, h * 0.04, true)
		draw_line(Vector2(w * 0.22, h * 0.30), Vector2(w * 0.78, h * 0.30), green, h * 0.025, true)
		draw_line(Vector2(w * 0.50, h * 0.30), Vector2(w * 0.50, h * 0.38), dark, h * 0.03, true)
		draw_line(Vector2(w * 0.30, h * 0.72), Vector2(w * 0.62, h * 0.72), dark, h * 0.03, true)


## The equipment you can deploy. kind "drone" -> DroneSystem (group "drone_system", request_drone),
## kind "heli" -> HelicopterSystem (group "helicopter_system", request_helicopter). stats: [label, 0..1].
## A real picture at the "photo" path is used when it exists, otherwise the drawn fallback.
## "price" = what one deployment costs (taken from the wallet when you press "نشر"; given back if the deployment fails). Change the numbers here.
const MIL_ITEMS: Array = [
	{"kind": "drone", "tag": "UAV-01", "name": "FPV Strike Drone", "info": "درون FPV هجومية · تحكم مباشر بالكاميرا", "price": 150,
		"photo": "res://ui/icons/military/drone.png", "stats": [["السرعة", 0.95], ["المدى", 0.55], ["القوة", 0.85]]},
	{"kind": "heli", "tag": "HELI-02", "name": "MH-6 Little Bird", "info": "هليكوبتر خفيفة للدعم والإنزال", "price": 400,
		"photo": "res://ui/icons/military/helicopter.png", "stats": [["السرعة", 0.60], ["المدى", 0.70], ["القوة", 0.50]]},
	{"kind": "car", "car_id": "matv", "tag": "ARMOR-03", "name": "Armored Truck", "info": "مدرعة مسلّحة - دفع رباعي · رشاش على السطح", "price": 500,
		"photo": "res://ui/icons/cars/matv_armored.png", "stats": [["السرعة", 0.50], ["المدى", 0.60], ["القوة", 1.00]]},
]


static func _military(app_id: String, phone: Node, root: Control) -> void:
	app_bar(app_id, phone, root, "المعدات العسكرية")
	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.offset_top = float(_d(phone, 92))
	scroll.offset_left = float(_d(phone, 14))
	scroll.offset_right = -float(_d(phone, 14))
	scroll.offset_bottom = -float(_d(phone, 8))
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	scroll.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", _d(phone, 12))
	scroll.add_child(box)

	# status strip + toast (one line: the toast replaces the status for a moment)
	var strip := PanelContainer.new()
	strip.add_theme_stylebox_override("panel", UI.box(Color(0.60, 0.80, 0.30, 0.10), _d(phone, 6), MIL_LINE, 1, _d(phone, 12), _d(phone, 6)))
	box.add_child(strip)
	var status := UI.label("●  قناة آمنة  ·  جاهز للنشر", _d(phone, 13), MIL_ACC, true)
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	strip.add_child(status)
	# the player's money
	var bal_row := HBoxContainer.new()
	bal_row.alignment = BoxContainer.ALIGNMENT_CENTER
	bal_row.add_theme_constant_override("separation", _d(phone, 8))
	box.add_child(bal_row)
	bal_row.add_child(UI.label("رصيدك", _d(phone, 13), UI.MUTED))
	var bal_label := UI.label("", _d(phone, 20), Wallet.GREEN, true)
	bal_row.add_child(bal_label)
	bal_row.add_child(Wallet.make_icon(float(_d(phone, 19)), Wallet.GREEN))
	var refreshers: Array[Callable] = []
	var say := func(text: String, col: Color) -> void:
		if not is_instance_valid(status):
			return
		status.text = text
		status.add_theme_color_override("font_color", col)
		var tw := status.create_tween()
		tw.tween_interval(2.2)
		tw.tween_callback(func() -> void:
			if is_instance_valid(status):
				status.text = "●  قناة آمنة  ·  جاهز للنشر"
				status.add_theme_color_override("font_color", MIL_ACC))

	for c in MIL_ITEMS:
		var kind := String(c.get("kind", "drone"))
		var is_heli := kind == "heli"
		var card := PanelContainer.new()
		card.add_theme_stylebox_override("panel", UI.box(MIL_PANEL, _d(phone, 8), MIL_LINE, 1, 0, 0))
		box.add_child(card)
		var col := VBoxContainer.new()
		col.add_theme_constant_override("separation", 0)
		card.add_child(col)

		# picture with tactical frame + tag
		var photo_margin := MarginContainer.new()
		for side in ["margin_left", "margin_right", "margin_top"]:
			photo_margin.add_theme_constant_override(side, _d(phone, 8))
		photo_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
		col.add_child(photo_margin)
		var photo_holder := Control.new()
		photo_holder.custom_minimum_size = Vector2(0, _d(phone, 150))
		photo_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
		photo_margin.add_child(photo_holder)
		var ppath := String(c.get("photo", ""))
		var tex: Texture2D = ResourceTrace.load_res(ppath) if ResourceLoader.exists(ppath) else null
		if tex != null:
			var back := ColorRect.new()
			back.color = Color(0.05, 0.07, 0.05)
			back.mouse_filter = Control.MOUSE_FILTER_IGNORE
			back.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			photo_holder.add_child(back)
			var pic := TextureRect.new()
			pic.texture = tex
			pic.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
			pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
			pic.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			photo_holder.add_child(pic)
		else:
			var fb: Control = MilHeliIcon.new() if is_heli else MilDroneIcon.new()   # (the armored truck shows the drone drawing only until its picture exists)
			fb.mouse_filter = Control.MOUSE_FILTER_IGNORE
			fb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			photo_holder.add_child(fb)
		var frame := MilFrame.new()
		frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
		frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		photo_holder.add_child(frame)
		var tag := UI.label(String(c.get("tag", "")), _d(phone, 12), MIL_AMBER, true)
		tag.position = Vector2(float(_d(phone, 14)), float(_d(phone, 10)))
		photo_holder.add_child(tag)

		# name, description, stat bars, deploy button
		var info := MarginContainer.new()
		info.add_theme_constant_override("margin_left", _d(phone, 14))
		info.add_theme_constant_override("margin_right", _d(phone, 14))
		info.add_theme_constant_override("margin_top", _d(phone, 10))
		info.add_theme_constant_override("margin_bottom", _d(phone, 14))
		col.add_child(info)
		var v := VBoxContainer.new()
		v.add_theme_constant_override("separation", _d(phone, 6))
		info.add_child(v)
		v.add_child(UI.label(String(c["name"]), _d(phone, 18), Color.WHITE, true))
		v.add_child(UI.label(String(c["info"]), _d(phone, 12), UI.MUTED))
		v.add_child(UI.spacer(float(_d(phone, 2))))
		for st in (c.get("stats", []) as Array):
			var srow := HBoxContainer.new()
			srow.add_theme_constant_override("separation", _d(phone, 10))
			v.add_child(srow)
			var sl := UI.label(String((st as Array)[0]), _d(phone, 12), UI.MUTED)
			sl.custom_minimum_size = Vector2(_d(phone, 48), 0)
			srow.add_child(sl)
			var bar := MilStat.new()
			bar.value = float((st as Array)[1])
			bar.custom_minimum_size = Vector2(0, _d(phone, 8))
			bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
			srow.add_child(bar)
		v.add_child(UI.spacer(float(_d(phone, 4))))
		var price: int = int(c.get("price", 0))
		var dark := Color(0.04, 0.07, 0.03)
		var req := UI.button("", MIL_ACC, _d(phone, 17), _d(phone, 46), _d(phone, 6))
		for cn in ["font_color", "font_hover_color", "font_pressed_color", "font_disabled_color"]:
			req.add_theme_color_override(cn, dark)
		req.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		v.add_child(req)
		var busy := [false]   # true while an order is in progress (the price row shows "جاري النشر…")
		var show_price := func() -> void:
			if is_instance_valid(req):
				_price_on_button(phone, req, price, 17, "نشر", dark)
		show_price.call()
		refreshers.append(func() -> void:
			if not is_instance_valid(req) or bool(busy[0]):
				return
			var ok: bool = Wallet.balance() >= price
			req.disabled = false   # stays pressable: pressing without money explains why
			UI.style_button(req, MIL_ACC if ok else Color(0.30, 0.34, 0.26), _d(phone, 6)))
		req.pressed.connect(func() -> void:
			if bool(busy[0]):
				return
			var is_car := kind == "car"
			var cs: Node = phone.get_tree().get_first_node_in_group("helicopter_system" if is_heli else ("car_system" if is_car else "drone_system"))
			var fn := "request_helicopter" if is_heli else ("request_car" if is_car else "request_drone")
			if cs == null or not cs.has_method(fn):
				say.call("الخدمة غير متاحة الآن", UI.DANGER)
				return
			if not Wallet.spend(price):
				say.call("رصيدك غير كافٍ", UI.DANGER)
				return
			busy[0] = true
			req.disabled = true
			var old_row := req.get_node_or_null("PriceRow")
			if old_row != null:
				old_row.queue_free()
			req.text = "جاري النشر…"
			say.call("الهليكوبتر في الطريق إليك" if is_heli else ("المدرعة في الطريق إليك" if is_car else "الدرون أقلعت إلى موقعك"), MIL_ACC)
			# short delay so it feels like a real order; then the system answers {"ok": bool, "msg": String}
			phone.get_tree().create_timer(1.2).timeout.connect(func() -> void:
				if not is_instance_valid(cs):
					Wallet.add(price, "refund")
					busy[0] = false
					return
				if is_car:
					cs.set_meta("req_car", String(c.get("car_id", "matv")))   # which car the CarSystem brings
				cs.call(fn, func(res: Dictionary) -> void:
					busy[0] = false
					if is_instance_valid(req):
						req.disabled = false
						req.text = ""
						show_price.call()
					if bool(res.get("ok", false)):
						if is_instance_valid(phone):
							phone.call("close")   # the phone closes so you see the equipment arrive
					else:
						Wallet.add(price, "refund")   # it could not be deployed: the money comes back
						say.call(String(res.get("msg", "تعذّر النشر")), UI.DANGER))))
	var refresh := func(_d_: int = 0, _t_: String = "") -> void:
		bal_label.text = Wallet.fmt(Wallet.balance())
		for f in refreshers:
			f.call()
	refresh.call()
	Wallet.listeners.append(refresh)
	root.tree_exiting.connect(func() -> void: Wallet.listeners.erase(refresh))
	box.add_child(UI.spacer(float(_d(phone, 16))))
