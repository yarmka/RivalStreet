extends RefCounted
## Messages app of the in-game phone (design: Apps.messages of RivalStreet_Phone.html).
##  - The list shows the players who are online with you (and old conversations of players who left).
##  - Tap a player: private conversation. A message goes to the server, which forwards it ONLY to that player
##    (LanNet.send_dm -> _dm_up -> _dm_down), so the other phone gets the message even when it is closed:
##    PhoneSystem.receive_dm stores it here and shows a notification banner at the top of the screen.
##  - Conversations live in memory for the whole session (static vars), unread counters per player.
## Use through:  PhoneMessages.build(phone, root)  (called by PhoneApps.build)

const UI = preload("res://ui/UIKit.gd")
const T = preload("res://ui/PhoneTheme.gd")
const PP = preload("res://ui/PlayerProfile.gd")

const COLORS: Array[String] = ["#f472b6", "#60a5fa", "#fbbf24", "#34d399", "#a78bfa", "#fb923c"]
const MAX_PER_THREAD: int = 80
const MIN_SEND_GAP_MS: int = 400

## player name -> Array of {"me": bool, "text": String}
static var threads: Dictionary = {}
static var unread: Dictionary = {}           # player name -> unread count
static var pending_thread: String = ""       # a notification was tapped: open this conversation when the app opens
static var viewing_name: String = ""         # conversation that is on screen right now ("" = the list)
static var on_change: Callable = Callable()  # the open page refreshes itself through this
static var back_cb: Callable = Callable()    # Android back key while a conversation is open
static var open_thread_cb: Callable = Callable()
static var _last_send_ms: int = 0


# ------------------------------------------------------------------ data
static func color_of(pname: String) -> Color:
	return Color(COLORS[absi(pname.hash()) % COLORS.size()])


## The "phone number" of a player (4 digits made from his name, the same on every device).
static func number_of(pname: String) -> String:
	return str(1000 + absi(pname.hash()) % 9000)


static func _lan() -> Node:
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	if tree == null:
		return null
	return tree.get_first_node_in_group("lan_net")


static func my_name() -> String:
	var lan: Node = _lan()
	if lan != null and lan.has_method("phone_my_name"):
		return String(lan.call("phone_my_name"))
	return String(PP.player_name)


## Players who are online with me (not me): [{"id": peer id, "name": name}], sorted by name.
static func players() -> Array:
	var lan: Node = _lan()
	if lan == null or not lan.has_method("phone_players"):
		return []
	var list: Array = lan.call("phone_players")
	list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return String(a["name"]).naturalnocasecmp_to(String(b["name"])) < 0)
	return list


static func id_of(pname: String) -> int:
	for p in players():
		if String((p as Dictionary)["name"]) == pname:
			return int((p as Dictionary)["id"])
	return 0


static func name_of_number(num: String) -> String:
	for p in players():
		var n: String = String((p as Dictionary)["name"])
		if number_of(n) == num:
			return n
	return ""


static func total_unread() -> int:
	var n: int = 0
	for k in unread:
		n += int(unread[k])
	return n


static func add_incoming(pname: String, text: String, read: bool) -> void:
	_push(pname, false, text)
	if not read:
		unread[pname] = int(unread.get(pname, 0)) + 1
	_notify()


static func mark_read(pname: String) -> void:
	unread.erase(pname)


static func _push(pname: String, me: bool, text: String) -> void:
	var list: Array = threads.get(pname, [])
	list.append({"me": me, "text": text})
	while list.size() > MAX_PER_THREAD:
		list.pop_front()
	threads[pname] = list


static func _notify() -> void:
	if on_change.is_valid():
		on_change.call()


## Sends a private message. 0 = sent, 1 = the player is not online, 2 = empty text, 3 = sending too fast.
static func send(pname: String, text: String) -> int:
	text = text.strip_edges().substr(0, 200)
	if text.is_empty():
		return 2
	var id: int = id_of(pname)
	var lan: Node = _lan()
	if id == 0 or lan == null:
		return 1
	var now: int = Time.get_ticks_msec()
	if now - _last_send_ms < MIN_SEND_GAP_MS:
		return 3
	_last_send_ms = now
	if not bool(lan.call("send_dm", id, text)):
		return 1
	_push(pname, true, text)
	_notify()
	return 0


## The dialer calls a player: his phone gets a "missed call" message.
static func ring(pname: String) -> bool:
	return send(pname, "📞 اتصال فائت") == 0


static func _roster_sig() -> String:
	var s: String = ""
	for p in players():
		s += String((p as Dictionary)["name"]) + ","
	return s + "|" + str(total_unread()) + "|" + str(threads.size())


# ------------------------------------------------------------------ small widgets
static func _clear(root: Control) -> void:
	for child in root.get_children():
		root.remove_child(child)
		child.queue_free()


static func _pill(phone: Node, text: String, col: Color, bg: Color, size_pt: float = 11.0) -> Label:
	var l: Label = T.label(text, size_pt, col, true, HORIZONTAL_ALIGNMENT_CENTER)
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(T.px(12.0))
	sb.anti_aliasing = true
	l.add_theme_stylebox_override("normal", sb)
	var w: float = float(phone.call("_text_w", text, size_pt, true)) + 18.0
	l.custom_minimum_size = Vector2(T.pf(w), T.pf(24.0))
	return l


## .appbar of the design: back button on the right, title next to it, optional pill on the left.
static func _bar(phone: Node, root: Control, title_text: String, back: Callable, extra: Label = null) -> void:
	var back_box := T.panel(T.GLASS, 11.0, T.LINE, 1.0)
	root.add_child(back_box)
	T.place(back_box, T.W - 18.0 - 38.0, 30, 38, 38)
	var arrow := T.glyph("back", 18.0, T.INK, 2.2)
	back_box.add_child(arrow)
	T.place(arrow, 10, 10, 18, 18)
	var hit: Button = T.tap(root, T.W - 18.0 - 38.0, 30, 38, 38, back, 11.0)
	hit.name = "BackButton"
	var title_w: float = T.W - 18.0 - 38.0 - 10.0 - 18.0
	if extra != null:
		var ew: float = extra.custom_minimum_size.x / maxf(T.s, 0.01)
		title_w -= ew + 8.0
		root.add_child(extra)
		T.place(extra, 18, 37, ew, 24)
	var title: Label = T.label(title_text, 21, T.INK, true)
	title.clip_text = true
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	root.add_child(title)
	T.place(title, T.W - 18.0 - 38.0 - 10.0 - title_w, 30, title_w, 38)


static func _scroll_area(root: Control, x: float, y: float, w: float, h: float) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	scroll.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scroll.clip_contents = true
	root.add_child(scroll)
	T.place(scroll, x, y, w, h)
	var box := VBoxContainer.new()
	box.layout_direction = Control.LAYOUT_DIRECTION_LTR
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", T.px(12.0))
	scroll.add_child(box)
	return box


static func _sec(text: String) -> Label:
	var l: Label = T.label(text, 12, T.FAINT, true)
	var sb := StyleBoxEmpty.new()
	sb.content_margin_right = float(T.px(6.0))
	l.add_theme_stylebox_override("normal", sb)
	l.custom_minimum_size = Vector2(0, T.pf(18.0))
	return l


# ------------------------------------------------------------------ the app
static func build(phone: Node, root: Control) -> void:
	T.s = float(phone.get("_s"))
	var top0: float = root.offset_top
	var bot0: float = root.offset_bottom
	root.tree_exiting.connect(func() -> void:
		viewing_name = ""
		on_change = Callable()
		back_cb = Callable()
		open_thread_cb = Callable())
	var show_thread := func(pname: String) -> void:
		_show_thread(phone, root, pname, top0, bot0)
	open_thread_cb = show_thread
	var start: String = pending_thread
	pending_thread = ""
	if not start.is_empty():
		_show_thread(phone, root, start, top0, bot0)
	else:
		_show_list(phone, root, top0, bot0)


# ---------------- list of players
static func _show_list(phone: Node, root: Control, top0: float, bot0: float) -> void:
	_clear(root)
	root.offset_top = top0
	root.offset_bottom = bot0
	viewing_name = ""
	back_cb = Callable()
	var close_cb := func() -> void: phone.call("close_app")
	_bar(phone, root, "الرسائل", close_cb)
	var box: VBoxContainer = _scroll_area(root, 16, 84, 340, 676)
	_fill_list(phone, root, box, top0, bot0)
	var refresh := func() -> void:
		if is_instance_valid(box) and viewing_name.is_empty():
			_fill_list(phone, root, box, top0, bot0)
	on_change = refresh
	# players joining / leaving: the list follows (checked once a second)
	var sig: Array = [_roster_sig()]
	var timer := Timer.new()
	timer.wait_time = 1.0
	timer.autostart = true
	root.add_child(timer)
	timer.timeout.connect(func() -> void:
		if not viewing_name.is_empty() or not is_instance_valid(box):
			return
		var now_sig: String = _roster_sig()
		if now_sig != String(sig[0]):
			sig[0] = now_sig
			_fill_list(phone, root, box, top0, bot0))


static func _fill_list(phone: Node, root: Control, box: VBoxContainer, top0: float, bot0: float) -> void:
	for child in box.get_children():
		box.remove_child(child)
		child.queue_free()
	var online: Array = players()
	var online_names: Dictionary = {}
	for p in online:
		online_names[String((p as Dictionary)["name"])] = true
	var offline: Array = []
	for k in threads:
		if not online_names.has(String(k)):
			offline.append(String(k))
	if online.is_empty() and offline.is_empty():
		var holder := Control.new()
		holder.custom_minimum_size = Vector2(T.pf(340.0), T.pf(220.0))
		holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(holder)
		var t1: Label = T.label("لا يوجد لاعبون متصلون", 15.5, T.MUT, true, HORIZONTAL_ALIGNMENT_CENTER)
		holder.add_child(t1)
		T.place(t1, 0, 78, 340, 24)
		var t2: Label = T.label("ادخل غرفة أونلاين لتراسل اللاعبين", 12.5, T.FAINT, false, HORIZONTAL_ALIGNMENT_CENTER)
		holder.add_child(t2)
		T.place(t2, 0, 106, 340, 22)
		return
	if not online.is_empty():
		box.add_child(_sec("المتصلون الآن · %d" % online.size()))
		for p in online:
			box.add_child(_card(phone, root, String((p as Dictionary)["name"]), top0, bot0))
	if not offline.is_empty():
		box.add_child(_sec("محادثات سابقة"))
		for n in offline:
			box.add_child(_card(phone, root, String(n), top0, bot0))


static func _card(phone: Node, root: Control, pname: String, top0: float, bot0: float) -> Control:
	var card := Control.new()
	card.custom_minimum_size = Vector2(T.pf(340.0), T.pf(74.0))
	card.layout_direction = Control.LAYOUT_DIRECTION_LTR
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bg := T.panel(T.GLASS, 16.0, T.LINE, 1.0)
	card.add_child(bg)
	T.place(bg, 0, 0, 340, 74)
	var col: Color = color_of(pname)
	var av := T.panel(Color(col.r, col.g, col.b, 0.19), 23.0)
	card.add_child(av)
	T.place(av, 340.0 - 16.0 - 46.0, 14, 46, 46)
	var letter: Label = T.label(pname.substr(0, 1), 17, col, true, HORIZONTAL_ALIGNMENT_CENTER)
	av.add_child(letter)
	T.place(letter, 0, 0, 46, 46)
	var list: Array = threads.get(pname, [])
	var sub_text: String = "اضغط لبدء محادثة"
	if not list.is_empty():
		var last: Dictionary = list[list.size() - 1]
		sub_text = ("أنت: " if bool(last["me"]) else "") + String(last["text"])
	var name_l: Label = T.label(pname, 15.5, T.INK, true)
	name_l.clip_text = true
	name_l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	card.add_child(name_l)
	var sub_l: Label = T.label(sub_text, 12.5, T.MUT)
	sub_l.clip_text = true
	sub_l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	card.add_child(sub_l)
	var n_unread: int = int(unread.get(pname, 0))
	var text_w: float = 340.0 - 16.0 - 46.0 - 12.0 - 16.0
	if n_unread > 0:
		var badge: Label = _pill(phone, str(n_unread), Color.WHITE, T.acc(), 12.0)
		card.add_child(badge)
		var bw: float = maxf(badge.custom_minimum_size.x / maxf(T.s, 0.01), 24.0)
		T.place(badge, 16, 25, bw, 24)
		text_w -= bw + 8.0
	T.place(name_l, 340.0 - 16.0 - 46.0 - 12.0 - text_w, 14, text_w, 22)
	T.place(sub_l, 340.0 - 16.0 - 46.0 - 12.0 - text_w, 38, text_w, 20)
	var nm: String = pname
	var open_cb := func() -> void: _show_thread(phone, root, nm, top0, bot0)
	T.tap(card, 0, 0, 340, 74, open_cb, 16.0)
	return card


# ---------------- a conversation
static func _show_thread(phone: Node, root: Control, pname: String, top0: float, bot0: float) -> void:
	_clear(root)
	root.offset_top = top0
	root.offset_bottom = bot0
	viewing_name = pname
	mark_read(pname)
	var to_list := func() -> void: _show_list(phone, root, top0, bot0)
	back_cb = to_list
	var is_online: bool = id_of(pname) != 0
	var pill: Label = _pill(phone, "متصل" if is_online else "غير متصل", T.OK if is_online else T.FAINT, Color(0.204, 0.827, 0.6, 0.16) if is_online else Color(1, 1, 1, 0.08))
	_bar(phone, root, pname, to_list, pill)

	var scroll_box: VBoxContainer = _scroll_area(root, 16, 88, 340, 624)
	var scroll: ScrollContainer = scroll_box.get_parent() as ScrollContainer
	var fill := func() -> void:
		if not is_instance_valid(scroll_box):
			return
		_fill_bubbles(phone, scroll, scroll_box, pname)
	fill.call()
	on_change = func() -> void:
		if viewing_name == pname:
			mark_read(pname)
			fill.call()

	# input row of the design: field on the right, send button on the left
	var field := LineEdit.new()
	field.layout_direction = Control.LAYOUT_DIRECTION_LTR
	field.placeholder_text = "اكتب رسالة..."
	field.max_length = 200
	field.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	field.context_menu_enabled = false
	field.add_theme_font_override("font", UI.font(false))
	field.add_theme_font_size_override("font_size", T.px(14.0))
	field.add_theme_color_override("font_color", T.INK)
	field.add_theme_color_override("font_placeholder_color", T.FAINT)
	field.add_theme_color_override("caret_color", T.acc())
	for st in ["normal", "focus", "read_only"]:
		var fb: StyleBoxFlat = T.box(T.GLASS, 18.0, T.LINE, 1.0)
		fb.content_margin_left = float(T.px(16.0))
		fb.content_margin_right = float(T.px(16.0))
		fb.content_margin_top = float(T.px(8.0))
		fb.content_margin_bottom = float(T.px(8.0))
		field.add_theme_stylebox_override(st, fb)
	root.add_child(field)
	T.place(field, 96, 720, 262, 46)

	var send_btn := T.panel(T.acc(), 11.0)
	root.add_child(send_btn)
	T.place(send_btn, 14, 720, 74, 46)
	var send_l: Label = T.label("إرسال", 14, Color.WHITE, true, HORIZONTAL_ALIGNMENT_CENTER)
	send_btn.add_child(send_l)
	T.place(send_l, 0, 0, 74, 46)

	var do_send := func() -> void:
		var t: String = field.text.strip_edges()
		if t.is_empty():
			return
		var res: int = send(pname, t)
		if res == 1:
			phone.call("_toast", "اللاعب غير متصل")
			return
		if res == 3:
			return
		field.text = ""
		field.call_deferred("grab_focus")
	T.tap(root, 14, 720, 74, 46, do_send, 11.0)
	field.text_submitted.connect(func(_t: String) -> void: do_send.call())

	# the on-screen keyboard of a phone covers the bottom: the page slides up while the field has the focus
	var lift := Timer.new()
	lift.wait_time = 0.05
	lift.autostart = true
	root.add_child(lift)
	lift.timeout.connect(func() -> void:
		if not is_instance_valid(field):
			return
		var kb: int = DisplayServer.virtual_keyboard_get_height()
		var shift: float = 0.0
		if kb > 0 and field.has_focus():
			var vp_h: float = field.get_viewport().get_visible_rect().size.y
			var win_h: float = maxf(float(DisplayServer.window_get_size().y), 1.0)
			var kb_top: float = vp_h * (1.0 - float(kb) / win_h)
			var cur_shift: float = top0 - root.offset_top
			var field_bottom: float = field.get_global_rect().end.y + cur_shift
			shift = maxf(0.0, field_bottom + T.pf(8.0) - kb_top)
		var cur: float = top0 - root.offset_top
		var nxt: float = lerpf(cur, shift, 0.35)
		if absf(nxt - shift) < 0.5:
			nxt = shift
		root.offset_top = top0 - nxt
		root.offset_bottom = bot0 - nxt)


static func _fill_bubbles(phone: Node, scroll: ScrollContainer, box: VBoxContainer, pname: String) -> void:
	for child in box.get_children():
		box.remove_child(child)
		child.queue_free()
	var list: Array = threads.get(pname, [])
	if list.is_empty():
		var hint: Label = T.label("ابدأ المحادثة مع %s" % pname, 13.5, T.MUT, false, HORIZONTAL_ALIGNMENT_CENTER)
		hint.custom_minimum_size = Vector2(T.pf(340.0), T.pf(120.0))
		box.add_child(hint)
	for m in list:
		box.add_child(_bubble(phone, String((m as Dictionary)["text"]), bool((m as Dictionary)["me"])))
	# jump to the newest message once the layout is ready
	var tree: SceneTree = scroll.get_tree()
	if tree == null:
		return
	await tree.process_frame
	await tree.process_frame
	if is_instance_valid(scroll):
		scroll.scroll_vertical = int(scroll.get_v_scroll_bar().max_value)


## .bub of the design: max 78% wide, radius 20 (6 on the tail corner), accent for me, glass for them.
static func _bubble(phone: Node, text: String, me: bool) -> Control:
	var row := HBoxContainer.new()
	row.layout_direction = Control.LAYOUT_DIRECTION_LTR
	row.alignment = BoxContainer.ALIGNMENT_END if me else BoxContainer.ALIGNMENT_BEGIN
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = T.acc() if me else T.GLASS2
	var r: int = T.px(20.0)
	sb.corner_radius_top_left = r
	sb.corner_radius_top_right = r
	sb.corner_radius_bottom_left = T.px(6.0) if not me else r
	sb.corner_radius_bottom_right = T.px(6.0) if me else r
	sb.content_margin_left = float(T.px(14.0))
	sb.content_margin_right = float(T.px(14.0))
	sb.content_margin_top = float(T.px(10.0))
	sb.content_margin_bottom = float(T.px(10.0))
	sb.anti_aliasing = true
	panel.add_theme_stylebox_override("panel", sb)
	var lab: Label = T.label(text, 14, Color.WHITE if me else T.INK)
	lab.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lab.add_theme_constant_override("line_spacing", T.px(5.0))
	var max_inner: float = 340.0 * 0.78 - 28.0
	var tw: float = float(phone.call("_text_w", text, 14.0, false))
	lab.custom_minimum_size = Vector2(T.pf(minf(tw + 6.0, max_inner)), 0.0)
	panel.add_child(lab)
	row.add_child(panel)
	return row
