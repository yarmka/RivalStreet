extends CanvasLayer
class_name ChatSystem
## In-game chat.
##  - Opened by the "chat" button of the HUD (top row, after "more"), by Enter or T on keyboard.
##  - Messages appear on the LEFT side of the screen as small cards (avatar + name + time + text).
##  - Every message disappears MESSAGE_LIFETIME (= 2) seconds after it appears (it stays in the history that opens with the chat).
##  - While the chat is open: input bar + quick-reply chips on top, scrollable history under them. Tapping outside closes it.
##  - Commands: /help  /clear  /me <action>  /time        - spam guard, length limit, per-player mute.
## Networking hooks:  signal message_sent(text)  (you send it),  receive_message(sender, text, sender_id)  (you call it),
## set_muted(sender_id, muted)  (the pause menu's Mute button calls it automatically).

signal message_sent(text: String)
signal message_received(sender: String, text: String)
signal opened
signal closed

const GS = preload("res://ui/GameSettings.gd")
const UI = preload("res://ui/UIKit.gd")
const Icons = preload("res://ui/Icons.gd")

## How long a message stays on screen (seconds), then it fades out.
const MESSAGE_LIFETIME: float = 2.0
const FADE_OUT_TIME: float = 0.25
const ENTER_TIME: float = 0.28          # message slide-in + fade-in
const EXIT_COLLAPSE_TIME: float = 0.18  # the gap closes after the message leaves
const SLIDE_DIST: float = 60.0
const MAX_VISIBLE: int = 6
const MAX_LENGTH: int = 120
const MIN_SEND_INTERVAL: float = 0.8
const HISTORY_LIMIT: int = 60
const QUICK_REPLIES: Array[String] = ["مرحباً", "شكراً", "تمام", "ساعدني", "انتبه!"]
const NAME_COLORS: Array[Color] = [
	Color(0.42, 0.78, 1.0), Color(0.55, 0.92, 0.55), Color(1.0, 0.70, 0.40), Color(0.85, 0.62, 1.0),
	Color(1.0, 0.55, 0.65), Color(0.45, 0.92, 0.85), Color(0.98, 0.88, 0.40),
]
const LOCAL_COLOR := Color(1.0, 0.82, 0.25)

const PP = preload("res://ui/PlayerProfile.gd")
const WeaponDB = preload("res://ui/WeaponDB.gd")
const SkullIcon = preload("res://ui/SkullIcon.gd")

## اسم اللاعب المحلي: يأتي من البروفايل ويتحدّث لحظياً عند تغييره.
var local_name: String = "Player"

var _open: bool = false
var _view: Vector2 = Vector2(1152.0, 648.0)
var _safe_left: float = 0.0
var _safe_top: float = 0.0
var _history: Array[Dictionary] = []
var _muted_ids: Dictionary = {}
var _last_send: float = -10.0
var _last_text: String = ""
var _touch: Node
var _pause: Node
var _locked_player: Node

var _feed: VBoxContainer
var _catcher: Control
var _panel: Control            # input bar + chips + history (visible while open)
var _input: LineEdit
var _history_scroll: ScrollContainer
var _history_box: VBoxContainer
var _history_panel: PanelContainer


func _ready() -> void:
	layer = 20
	add_to_group("chat_system")
	add_to_group("profile_listeners")
	PP.load_profile()
	local_name = PP.player_name
	_build_ui()
	get_viewport().size_changed.connect(_layout)
	_layout()
	_panel.visible = false
	_catcher.visible = false
	system_message("مرحباً بك! اضغط زر الدردشة لكتابة رسالة (/help للأوامر).")
	# أونلاين: كل رسالة ترسلها تصل لبقية اللاعبين عبر LanNet
	message_sent.connect(func(t: String) -> void:
		get_tree().call_group("lan_net", "send_chat", t))


func _on_profile_changed() -> void:
	local_name = PP.player_name


func _exit_tree() -> void:
	if get_viewport().size_changed.is_connected(_layout):
		get_viewport().size_changed.disconnect(_layout)


var _find_at := 0
var _find_pause_at := 0   # throttle: group lookups every 0.5s instead of every frame

func _process(_delta: float) -> void:
	if (_touch == null or not is_instance_valid(_touch)) and Time.get_ticks_msec() >= _find_at:
		_find_at = Time.get_ticks_msec() + 500
		var found: Array[Node] = get_tree().get_nodes_in_group("touch_controls")
		if not found.is_empty():
			_touch = found[0]
			if not _touch.button_pressed.is_connected(_on_hud_button):
				_touch.button_pressed.connect(_on_hud_button)
	if (_pause == null or not is_instance_valid(_pause)) and Time.get_ticks_msec() >= _find_pause_at:
		_find_pause_at = Time.get_ticks_msec() + 500
		var p: Array[Node] = get_tree().get_nodes_in_group("pause_menu")
		if not p.is_empty():
			_pause = p[0]
			if _pause.has_signal("mute_toggled") and not _pause.is_connected("mute_toggled", set_muted):
				_pause.connect("mute_toggled", set_muted)
	_feed.modulate.a = float(GS.get_value("chat_opacity"))
	if _open and _player_dead():
		close()


# ------------------------------------------------------------------ public API
func is_open() -> bool:
	return _open


func toggle() -> void:
	if _open:
		close()
	else:
		open()


func open() -> void:
	if _open or not bool(GS.get_value("chat_enabled")) or _player_dead() or _other_ui_open():
		return
	_open = true
	_layout()
	_feed.visible = false
	_panel.visible = true
	_catcher.visible = true
	_rebuild_history()
	if _touch != null and is_instance_valid(_touch):
		_touch.call("set_input_blocked", true)
	var players: Array[Node] = get_tree().get_nodes_in_group("player")
	if not players.is_empty():
		_locked_player = players[0]
		_locked_player.call("set_lock", &"chat", true)
	_input.text = ""
	_input.grab_focus()
	opened.emit()


func close() -> void:
	if not _open:
		return
	_open = false
	_input.release_focus()
	DisplayServer.virtual_keyboard_hide()
	_panel.visible = false
	_catcher.visible = false
	_feed.visible = true
	if _locked_player != null and is_instance_valid(_locked_player):
		_locked_player.call("set_lock", &"chat", false)
	_locked_player = null
	if _touch != null and is_instance_valid(_touch) and not _other_ui_open():
		_touch.call("set_input_blocked", false)
	closed.emit()


## Message from another player (or from your network code).
func receive_message(sender: String, text: String, sender_id: int = 0) -> void:
	if sender_id != 0 and _muted_ids.has(sender_id):
		return
	_add_message({"name": sender, "text": text, "kind": "chat", "local": false, "id": sender_id})
	message_received.emit(sender, text)


## /me من لاعب آخر.
func receive_action(sender: String, text: String, sender_id: int = 0) -> void:
	if sender_id != 0 and _muted_ids.has(sender_id):
		return
	_add_message({"name": sender, "text": text, "kind": "action", "local": false, "id": sender_id})


## إعلان دخول / خروج لاعب: بطاقة ملوّنة في الشات (أخضر للدخول، أحمر للخروج) مع اسمه وعدد اللاعبين.
func announce_player(player_name: String, joined: bool, count: int) -> void:
	_add_message({"name": player_name, "text": "", "kind": "join" if joined else "leave", "local": false, "id": 0, "count": count})


## Kill notice: killer  [weapon icon]  [headshot icon]  victim  [skull]. killer_name is empty for a death with no killer.
func kill_feed(killer_name: String, victim_name: String, weapon: String, head: bool, killer_is_me: bool, victim_is_me: bool) -> void:
	_add_message({"name": killer_name, "victim": victim_name, "weapon": weapon, "head": head, "text": "", "kind": "kill",
		"local": killer_is_me, "victim_me": victim_is_me, "id": 0})


## Small drawn icons for the kill notice.
class KillIcon extends Control:
	var kind := "skull"   # "skull" | "head" (headshot: the skull broken by a bullet, red)

	func _draw() -> void:
		SkullIcon.draw(self, size * 0.5, minf(size.x, size.y) * 0.5, kind == "head")


func system_message(text: String) -> void:
	_add_message({"name": "", "text": text, "kind": "system", "local": false, "id": 0})


func set_muted(sender_id: int, muted: bool) -> void:
	if muted:
		_muted_ids[sender_id] = true
	else:
		_muted_ids.erase(sender_id)


func send_text(raw: String) -> void:
	var text := raw.strip_edges()
	while text.contains("  "):
		text = text.replace("  ", " ")
	if text.is_empty():
		return
	text = text.substr(0, MAX_LENGTH)
	if text.begins_with("/"):
		_run_command(text)
		return
	var now := Time.get_ticks_msec() / 1000.0
	if now - _last_send < MIN_SEND_INTERVAL:
		system_message("أنت ترسل بسرعة كبيرة، انتظر قليلاً.")
		return
	if text == _last_text and now - _last_send < 4.0:
		system_message("لا تكرر نفس الرسالة.")
		return
	_last_send = now
	_last_text = text
	_add_message({"name": local_name, "text": text, "kind": "chat", "local": true, "id": 1})
	message_sent.emit(text)


# ------------------------------------------------------------------ input
func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var k := event as InputEventKey
		if not _open and (k.physical_keycode == KEY_ENTER or k.physical_keycode == KEY_KP_ENTER or k.physical_keycode == KEY_T):
			open()
			if _open:
				get_viewport().set_input_as_handled()
			return
	if _open and event.is_action_pressed("ui_cancel"):
		GS.back_frame = Engine.get_process_frames()
		close()
		get_viewport().set_input_as_handled()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST and _open:
		GS.back_frame = Engine.get_process_frames()
		close()


func _on_hud_button(id: String) -> void:
	if id == "chat":
		toggle()


func _on_submitted(text: String) -> void:
	send_text(text)
	_input.text = ""
	if _open:
		close() # one message per opening keeps the screen clear; open the chat again for the next one


func _on_send_pressed() -> void:
	_on_submitted(_input.text)


func _other_ui_open() -> bool:
	for group in ["pause_menu", "settings_screen", "phone_system"]:
		var n: Node = get_tree().get_first_node_in_group(group)
		if n != null and n.has_method("is_open") and bool(n.call("is_open")):
			return true
	return false


func _player_dead() -> bool:
	var players: Array[Node] = get_tree().get_nodes_in_group("player")
	if players.is_empty():
		return false
	var health: Variant = players[0].get("health")
	return health != null and bool(health.is_dead)


# ------------------------------------------------------------------ commands
func _run_command(text: String) -> void:
	var parts := text.substr(1).split(" ", false, 1)
	var cmd: String = parts[0].to_lower() if parts.size() > 0 else ""
	var arg: String = parts[1] if parts.size() > 1 else ""
	match cmd:
		"help":
			system_message("الأوامر: /help  /clear  /me <فعل>  /time")
		"clear":
			_history.clear()
			for c in _feed.get_children():
				c.queue_free()
			_rebuild_history()
		"time":
			var t := Time.get_time_dict_from_system()
			system_message("الوقت الآن %02d:%02d" % [t["hour"], t["minute"]])
		"me":
			if arg.is_empty():
				system_message("استخدم: /me <فعل>")
			else:
				_add_message({"name": local_name, "text": arg, "kind": "action", "local": true, "id": 1})
				message_sent.emit("/me " + arg)
		_:
			system_message("أمر غير معروف: /" + cmd)


# ------------------------------------------------------------------ messages
func _color_for(name: String, local: bool) -> Color:
	if local:
		return LOCAL_COLOR
	return NAME_COLORS[absi(name.hash()) % NAME_COLORS.size()]


func _add_message(entry: Dictionary) -> void:
	var t := Time.get_time_dict_from_system()
	entry["time"] = "%02d:%02d" % [t["hour"], t["minute"]]
	_history.append(entry)
	while _history.size() > HISTORY_LIMIT:
		_history.pop_front()
	if _open:
		var hrow := _make_row(entry, 540.0)
		_history_box.add_child(hrow)
		hrow.modulate.a = 0.0
		create_tween().tween_property(hrow, "modulate:a", 1.0, 0.18)
		await get_tree().process_frame
		_history_scroll.scroll_vertical = int(_history_scroll.get_v_scroll_bar().max_value)
		return
	if not bool(GS.get_value("chat_enabled")):
		return
	var row := _make_row(entry, _feed.custom_minimum_size.x)
	var kind_now: String = String(entry["kind"])
	var life: float = MESSAGE_LIFETIME * 2.5 if (kind_now == "join" or kind_now == "leave") else (MESSAGE_LIFETIME * 1.5 if kind_now == "kill" else MESSAGE_LIFETIME)
	var slot := _wrap_row(row)
	_feed.add_child(slot)
	while _visible_slots() > MAX_VISIBLE:
		for c in _feed.get_children():   # oldest one leaves with the exit animation
			if not c.has_meta("leaving"):
				_dismiss_slot(c)
				break
	_play_enter(slot, row)
	get_tree().create_timer(ENTER_TIME + life).timeout.connect(_dismiss_slot.bind(slot))


func _visible_slots() -> int:
	var n := 0
	for c in _feed.get_children():
		if not c.has_meta("leaving"):
			n += 1
	return n


## Each feed row lives in a "slot" (a Control that the VBox lays out). The slot's height is animated, the row inside slides + fades.
func _wrap_row(row: Control) -> Control:
	var slot := Control.new()
	slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	slot.clip_contents = true
	slot.custom_minimum_size = Vector2(_feed.custom_minimum_size.x, 0.0)
	slot.set_meta("row", row)
	slot.add_child(row)
	row.set_anchors_preset(Control.PRESET_TOP_LEFT)
	row.position = Vector2(-SLIDE_DIST, 0.0)
	row.modulate.a = 0.0
	return slot


func _play_enter(slot: Control, row: Control) -> void:
	await get_tree().process_frame   # let the row lay out so its real height is known
	if not is_instance_valid(slot) or not is_instance_valid(row):
		return
	row.size = Vector2(slot.custom_minimum_size.x, 0.0)
	var h := row.get_combined_minimum_size().y
	slot.set_meta("h", h)
	var tw: Tween = slot.create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(slot, "custom_minimum_size:y", h, ENTER_TIME)
	tw.tween_property(row, "position:x", 0.0, ENTER_TIME)
	tw.tween_property(row, "modulate:a", 1.0, ENTER_TIME * 0.8)
	slot.set_meta("tw", tw)


func _dismiss_slot(slot: Variant) -> void:
	if slot == null or not is_instance_valid(slot) or slot.has_meta("leaving"):
		return
	slot.set_meta("leaving", true)
	var row: Control = slot.get_meta("row", null) as Control
	if row == null or not is_instance_valid(row):
		slot.queue_free()
		return
	var old_tw: Tween = slot.get_meta("tw", null)
	if old_tw != null and old_tw.is_valid():
		old_tw.kill()
	var tw: Tween = slot.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	tw.set_parallel(true)
	tw.tween_property(row, "position:x", -SLIDE_DIST, FADE_OUT_TIME)
	tw.tween_property(row, "modulate:a", 0.0, FADE_OUT_TIME)
	tw.chain().tween_property(slot, "custom_minimum_size:y", 0.0, EXIT_COLLAPSE_TIME)   # the rows below glide up
	tw.chain().tween_callback(slot.queue_free)


func _avatar(name: String, color: Color) -> Control:
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(38, 38)
	p.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	p.add_theme_stylebox_override("panel", UI.box(color.darkened(0.25), 19, color, 2, 0, 0))
	var l := UI.label(name.substr(0, 1).to_upper() if not name.is_empty() else "؟", 20, Color.WHITE, true)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	p.add_child(l)
	return p


func _make_row(entry: Dictionary, width: float) -> Control:
	var kind: String = String(entry["kind"])
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if kind == "system":
		panel.add_theme_stylebox_override("panel", UI.box(Color(0.12, 0.14, 0.18, 0.78), 12, Color(1, 1, 1, 0.05), 1, 12, 7))
		var sl := UI.label(String(entry["text"]), 18, Color(0.72, 0.78, 0.86))
		sl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		sl.custom_minimum_size = Vector2(width - 40.0, 0)
		panel.add_child(sl)
		return panel
	if kind == "kill":
		var kn: String = String(entry["name"])
		var vn: String = String(entry["victim"])
		var mine: bool = bool(entry["local"])
		var died_me: bool = bool(entry.get("victim_me", false))
		var edge := Color(1.0, 0.82, 0.25) if mine else (Color(1.0, 0.35, 0.35) if died_me else Color(1, 1, 1, 0.14))
		panel.add_theme_stylebox_override("panel", UI.box(Color(0.05, 0.05, 0.07, 0.86), 16, edge, 2 if (mine or died_me) else 1, 12, 7))
		var kh := HBoxContainer.new()
		kh.add_theme_constant_override("separation", 10)
		kh.mouse_filter = Control.MOUSE_FILTER_IGNORE
		kh.alignment = BoxContainer.ALIGNMENT_CENTER
		panel.add_child(kh)
		if not kn.is_empty():
			kh.add_child(UI.label(kn + ("  (أنت)" if mine else ""), 20, _color_for(kn, mine), true))
			var tex: Texture2D = WeaponDB.icon(String(entry["weapon"])) if not String(entry["weapon"]).is_empty() else null
			if tex != null:
				var wi := TextureRect.new()
				wi.texture = tex
				wi.custom_minimum_size = Vector2(64, 26)
				wi.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
				wi.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
				wi.mouse_filter = Control.MOUSE_FILTER_IGNORE
				kh.add_child(wi)
		var vl := UI.label(vn + ("  (أنت)" if died_me else ""), 20, Color(1.0, 0.55, 0.55) if died_me else _color_for(vn, false), true)
		kh.add_child(vl)
		if kn.is_empty():
			kh.add_child(UI.label("مات", 17, UI.MUTED))
		var sk := KillIcon.new()
		var is_head: bool = bool(entry.get("head", false)) and not kn.is_empty()
		sk.kind = "head" if is_head else "skull"
		sk.custom_minimum_size = Vector2(34, 34) if is_head else Vector2(26, 26)
		sk.mouse_filter = Control.MOUSE_FILTER_IGNORE
		kh.add_child(sk)
		return panel
	if kind == "join" or kind == "leave":
		var joined := kind == "join"
		var accent := Color(0.30, 0.86, 0.56) if joined else Color(1.0, 0.46, 0.46)
		var jn: String = String(entry["name"])
		panel.add_theme_stylebox_override("panel", UI.box(Color(accent.r * 0.16, accent.g * 0.16, accent.b * 0.16, 0.9), 20, accent, 2, 12, 8))
		var jh := HBoxContainer.new()
		jh.add_theme_constant_override("separation", 12)
		jh.mouse_filter = Control.MOUSE_FILTER_IGNORE
		panel.add_child(jh)
		jh.add_child(_avatar(jn, accent))
		var jv := VBoxContainer.new()
		jv.add_theme_constant_override("separation", 0)
		jv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		jv.mouse_filter = Control.MOUSE_FILTER_IGNORE
		jh.add_child(jv)
		jv.add_child(UI.label(jn, 21, accent.lightened(0.4), true))
		var tail := "انضم إلى اللعبة" if joined else "غادر اللعبة"
		jv.add_child(UI.label("%s   ·   اللاعبون: %d" % [tail, int(entry.get("count", 1))], 16, Color(0.84, 0.9, 0.95)))
		return panel
	var name: String = String(entry["name"])
	var col: Color = _color_for(name, bool(entry["local"]))
	panel.add_theme_stylebox_override("panel", UI.box(Color(0.04, 0.05, 0.07, 0.78), 16, col.darkened(0.2), 1, 10, 7))
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 10)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(h)
	h.add_child(_avatar(name, col))
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 0)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(v)
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 8)
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var nl := UI.label(name + ("  (أنت)" if bool(entry["local"]) else ""), 19, col, true)
	top.add_child(nl)
	top.add_child(UI.label(String(entry["time"]), 14, UI.MUTED))
	v.add_child(top)
	var text: String = String(entry["text"])
	var ml := UI.label(("* " + text + " *") if kind == "action" else text, 21, UI.TEXT)
	ml.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	ml.custom_minimum_size = Vector2(width - 110.0, 0)
	v.add_child(ml)
	return panel


func _rebuild_history() -> void:
	for c in _history_box.get_children():
		c.queue_free()
	for e in _history:
		_history_box.add_child(_make_row(e, 540.0))
	await get_tree().process_frame
	_history_scroll.scroll_vertical = int(_history_scroll.get_v_scroll_bar().max_value)


# ------------------------------------------------------------------ layout
func _layout() -> void:
	_view = get_viewport().get_visible_rect().size
	var screen := DisplayServer.screen_get_size()
	var sa := DisplayServer.get_display_safe_area()
	_safe_left = 0.0
	_safe_top = 0.0
	if screen.x > 0 and sa.size.x > 0:
		_safe_left = float(sa.position.x) / float(screen.x) * _view.x
		_safe_top = float(sa.position.y) / float(screen.y) * _view.y
	var feed_w: float = minf(_view.x * 0.38, 560.0)
	_feed.custom_minimum_size = Vector2(feed_w, 0)
	_feed.size = Vector2(feed_w, 10)
	_feed.position = Vector2(_safe_left + 16.0, _view.y * 0.22)
	var panel_w: float = minf(_view.x * 0.56, 640.0)
	_panel.position = Vector2(_safe_left + 84.0, _safe_top + 10.0)
	_panel.size = Vector2(panel_w, _view.y * 0.7)
	_history_panel.custom_minimum_size = Vector2(0, maxf(120.0, _view.y * 0.7 - 130.0))


func _build_ui() -> void:
	_catcher = Control.new()
	_catcher.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_catcher.mouse_filter = Control.MOUSE_FILTER_STOP
	_catcher.gui_input.connect(func(e: InputEvent) -> void:
		if (e is InputEventMouseButton and e.pressed) or (e is InputEventScreenTouch and e.pressed):
			close())
	add_child(_catcher)

	_feed = VBoxContainer.new()
	_feed.add_theme_constant_override("separation", 6)
	_feed.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_feed)

	_panel = VBoxContainer.new()
	(_panel as VBoxContainer).add_theme_constant_override("separation", 8)
	add_child(_panel)

	# input bar
	var bar := PanelContainer.new()
	bar.add_theme_stylebox_override("panel", UI.box(Color(0.07, 0.08, 0.11, 0.96), 20, Color(1, 1, 1, 0.12), 1, 8, 6))
	_panel.add_child(bar)
	var bh := HBoxContainer.new()
	bh.add_theme_constant_override("separation", 8)
	bar.add_child(bh)
	_input = LineEdit.new()
	_input.placeholder_text = "اكتب رسالة..."
	_input.max_length = MAX_LENGTH
	_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_input.custom_minimum_size = Vector2(0, 52)
	_input.add_theme_font_override("font", UI.font())
	_input.add_theme_font_size_override("font_size", 23)
	_input.add_theme_color_override("font_color", UI.TEXT)
	_input.add_theme_color_override("font_placeholder_color", UI.MUTED)
	_input.add_theme_color_override("caret_color", UI.ACCENT)
	var empty := StyleBoxEmpty.new()
	empty.content_margin_left = 12
	empty.content_margin_right = 12
	_input.add_theme_stylebox_override("normal", empty)
	_input.add_theme_stylebox_override("focus", empty)
	_input.text_submitted.connect(_on_submitted)
	bh.add_child(_input)
	var send := Button.new()
	send.focus_mode = Control.FOCUS_NONE
	send.custom_minimum_size = Vector2(56, 52)
	UI.style_button(send, UI.ACCENT, 16)
	send.pressed.connect(_on_send_pressed)
	var sic := Icons.make("send", Vector2(26, 26), Color.WHITE)
	sic.position = Vector2(15, 13)
	send.add_child(sic)
	bh.add_child(send)
	var x := Button.new()
	x.focus_mode = Control.FOCUS_NONE
	x.custom_minimum_size = Vector2(52, 52)
	UI.style_button(x, UI.SURFACE_3, 16)
	x.pressed.connect(close)
	var xic := Icons.make("close", Vector2(24, 24), UI.TEXT)
	xic.position = Vector2(14, 14)
	x.add_child(xic)
	bh.add_child(x)

	# quick replies
	var chips := HBoxContainer.new()
	chips.add_theme_constant_override("separation", 6)
	for q in QUICK_REPLIES:
		var cb := UI.button(q, Color(0.16, 0.18, 0.24, 0.96), 18, 42, 21)
		cb.pressed.connect(func() -> void:
			send_text(q)
			close())
		chips.add_child(cb)
	_panel.add_child(chips)

	# history
	_history_panel = PanelContainer.new()
	_history_panel.add_theme_stylebox_override("panel", UI.box(Color(0.05, 0.06, 0.08, 0.88), 18, Color(1, 1, 1, 0.08), 1, 8, 8))
	_panel.add_child(_history_panel)
	_history_scroll = ScrollContainer.new()
	_history_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_history_panel.add_child(_history_scroll)
	_history_box = VBoxContainer.new()
	_history_box.add_theme_constant_override("separation", 6)
	_history_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_history_scroll.add_child(_history_box)
