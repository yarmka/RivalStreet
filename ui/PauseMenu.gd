extends CanvasLayer
class_name PauseMenu
## Pause menu, built in code. Opened by the top-left button of TouchControls (id "exit"), by Esc, or by the Android back key.
##  - Left column: Resume / Settings / Respawn / Exit (with a confirmation).
##  - "Settings" opens the full-screen ui/SettingsScreen.gd (found through the group "settings_screen").
##  - Right side: the players list (signal, name, role, Mute, Kick) or the exit confirmation.
##  - Pausing: the whole game freezes (get_tree().paused) UNLESS another player is in with you. Then the world keeps
##    running and only your own controls are locked while the menu is open.
## Fill the list with set_players() / add_player() / remove_player() from your networking code and listen to
## mute_toggled / kick_requested. A real multiplayer peer (multiplayer.get_peers()) also counts as "another player".

signal opened
signal closed
signal mute_toggled(player_id: int, muted: bool)
signal kick_requested(player_id: int)
signal exit_requested

const GS = preload("res://ui/GameSettings.gd")
const PP = preload("res://ui/PlayerProfile.gd")
const UiFx = preload("res://ui/UiFx.gd")

const COL_PANEL := Color(0.07, 0.08, 0.10, 0.94)
const COL_ROW := Color(1.0, 1.0, 1.0, 0.06)
const COL_ACCENT := Color(0.20, 0.62, 0.95)
const COL_BTN := Color(0.16, 0.18, 0.22)
const COL_BTN_HOVER := Color(0.22, 0.25, 0.31)
const COL_DANGER := Color(0.80, 0.18, 0.20)
const COL_TEXT := Color(0.95, 0.96, 0.98)
const COL_MUTED := Color(0.62, 0.66, 0.72)

## True when this device hosts the game: only the host sees the Kick buttons.
var is_host: bool = true

var _open: bool = false
var _froze_tree: bool = false
var _locked_player: Node
var _touch: Node
var _font: SystemFont
var _players: Array = [] # [{id, name, ping, role, local, muted}]
var _root: Control
var _panel: PanelContainer
var _list_box: VBoxContainer
var _list_page: Control
var _confirm_page: Control
var _systems_page: Control
var _tests_page: Control
var _systems_scroll: ScrollContainer
var _tests_scroll: ScrollContainer
var _scroll_touch: int = -1       # finger that is dragging a list (the ScrollContainer does not get touch drags by itself here)
var _last_drag_ms: int = 0        # a drag must not press the button under the finger when it ends
var _sys_buttons: Dictionary = {}   # system id -> Button
var _title: Label


func _ready() -> void:
	layer = 128
	process_mode = Node.PROCESS_MODE_ALWAYS # keeps working while the tree is paused
	add_to_group("pause_menu")
	add_to_group("profile_listeners")
	PP.load_profile()
	_font = SystemFont.new()
	_font.font_names = PackedStringArray(["Noto Sans Arabic UI", "Noto Sans Arabic", "Noto Naskh Arabic", "Roboto", "Arial", "sans-serif"])
	_font.font_weight = 600
	_build_ui()
	_root.visible = false
	SystemSwitches.reset_all()
	TestSwitches.reset_all()
	set_players([{"id": 1, "name": PP.player_name, "ping": 0, "role": "", "local": true}])


## اسم اللاعب تغيّر من البروفايل: نحدّث سطره في قائمة اللاعبين فوراً.
func _on_profile_changed() -> void:
	for d in _players:
		if bool(d.get("local", false)):
			d["name"] = PP.player_name
	_refresh_list()


func _exit_tree() -> void:
	if _froze_tree:
		get_tree().paused = false


var _find_at := 0   # throttle: group lookups every 0.5s instead of every frame

func _spike_pausemenu_process(_delta: float) -> void:
	if (_touch == null or not is_instance_valid(_touch)) and Time.get_ticks_msec() >= _find_at:
		_find_at = Time.get_ticks_msec() + 500
		var found: Array[Node] = get_tree().get_nodes_in_group("touch_controls")
		if not found.is_empty():
			_touch = found[0]
			if not _touch.button_pressed.is_connected(_on_hud_button):
				_touch.button_pressed.connect(_on_hud_button)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		if _back_already_handled():
			return
		toggle()
		get_viewport().set_input_as_handled()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		if _back_already_handled():
			return
		toggle()


func _on_hud_button(id: String) -> void:
	if id == "exit":
		toggle()   # the top-left button is always PAUSE (in the car too); getting out of the car is the separate "c_exit" button


## True when another screen (settings, chat, phone) used this very back press, or one of them is still open.
func _back_already_handled() -> bool:
	if GS.back_frame == Engine.get_process_frames():
		return true
	return not _open and _other_ui_open()


func _other_ui_open() -> bool:
	for group in ["settings_screen", "chat_system", "phone_system", "team_select"]:
		var n: Node = get_tree().get_first_node_in_group(group)
		if n != null and n.has_method("is_open") and bool(n.call("is_open")):
			return true
	return false


# ------------------------------------------------------------------ public API
func toggle() -> void:
	if _open:
		close()
	else:
		open()


func open() -> void:
	if _open or _other_ui_open():
		return
	_open = true
	_show_page("list")
	_refresh_list()
	_root.visible = true
	UiFx.attach_buttons(_root)
	UiFx.pop_in(_panel, 0.0, 0.32)
	UiFx.stagger(_list_box, 0.05)
	if _touch != null and is_instance_valid(_touch):
		_touch.call("set_input_blocked", true)
	if _has_other_players():
		# Someone else is playing: the world must keep running. Only this player's controls are locked.
		_froze_tree = false
		var players: Array[Node] = get_tree().get_nodes_in_group("player")
		if not players.is_empty():
			_locked_player = players[0]
			_locked_player.call("set_lock", &"pause", true)
	else:
		_froze_tree = true
		get_tree().paused = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	opened.emit()


func close() -> void:
	if not _open:
		return
	_open = false
	_root.visible = false
	if _froze_tree:
		get_tree().paused = false
		_froze_tree = false
	if _locked_player != null and is_instance_valid(_locked_player):
		_locked_player.call("set_lock", &"pause", false)
	_locked_player = null
	if _touch != null and is_instance_valid(_touch):
		_touch.call("set_input_blocked", false)
	if not DisplayServer.is_touchscreen_available() and not OS.has_feature("web"):
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	closed.emit()


func is_open() -> bool:
	return _open


## Replace the whole list. Entry keys: id (int), name (String), ping (ms), role (String), local (bool), muted (bool).
func set_players(list: Array) -> void:
	_players = []
	for entry in list:
		var d: Dictionary = (entry as Dictionary).duplicate()
		if not d.has("muted"):
			d["muted"] = false
		_players.append(d)
	_refresh_list()


func add_player(id: int, player_name: String, ping: int = 0, role: String = "", local: bool = false) -> void:
	remove_player(id)
	_players.append({"id": id, "name": player_name, "ping": ping, "role": role, "local": local, "muted": false})
	_refresh_list()


func set_player_pic(id: int, tex: Texture2D) -> void:
	for d in _players:
		if int(d["id"]) == id:
			d["pic"] = tex
	_refresh_list()


func remove_player(id: int) -> void:
	for i in range(_players.size() - 1, -1, -1):
		if int(_players[i]["id"]) == id:
			_players.remove_at(i)
	_refresh_list()


func update_ping(id: int, ping: int) -> void:
	for d in _players:
		if int(d["id"]) == id:
			d["ping"] = ping
	_refresh_list()


## True when somebody other than the local player is in the game.
func _has_other_players() -> bool:
	for d in _players:
		if not bool(d.get("local", false)):
			return true
	return multiplayer.has_multiplayer_peer() and multiplayer.get_peers().size() > 0


# ------------------------------------------------------------------ UI construction
func _style(color: Color, radius: int = 12, border: Color = Color(0, 0, 0, 0), border_w: int = 0) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.set_corner_radius_all(radius)
	sb.border_color = border
	sb.set_border_width_all(border_w)
	sb.content_margin_left = 16
	sb.content_margin_right = 16
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	sb.anti_aliasing = true
	return sb


func _make_button(text: String, color: Color = COL_BTN, font_size: int = 20) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 48)
	b.add_theme_font_override("font", _font)
	b.add_theme_font_size_override("font_size", font_size)
	b.add_theme_color_override("font_color", COL_TEXT)
	b.add_theme_color_override("font_hover_color", Color.WHITE)
	b.add_theme_color_override("font_pressed_color", Color.WHITE)
	b.add_theme_stylebox_override("normal", _style(color))
	b.add_theme_stylebox_override("hover", _style(color.lightened(0.12)))
	b.add_theme_stylebox_override("pressed", _style(color.darkened(0.15)))
	return b


func _make_label(text: String, size: int, color: Color = COL_TEXT) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", _font)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l


func _build_ui() -> void:
	_root = Control.new()
	_root.name = "PauseRoot"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP # nothing behind the menu receives clicks
	add_child(_root)

	var dim := ColorRect.new()
	dim.color = Color(0.0, 0.0, 0.0, 0.55)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(dim)

	_panel = PanelContainer.new()
	_panel.anchor_left = 0.15
	_panel.anchor_right = 0.85
	_panel.anchor_top = 0.13
	_panel.anchor_bottom = 0.87
	_panel.add_theme_stylebox_override("panel", _style(COL_PANEL, 22, Color(1, 1, 1, 0.08), 2))
	_root.add_child(_panel)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 22)
	_panel.add_child(row)

	# ---- left column: actions
	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(230, 0)
	left.add_theme_constant_override("separation", 8)
	row.add_child(left)
	left.add_child(_make_label("إيقاف مؤقت", 22, COL_MUTED))
	var resume := _make_button("استئناف", COL_ACCENT)
	resume.pressed.connect(close)
	left.add_child(resume)
	var settings := _make_button("الإعدادات")
	settings.pressed.connect(_open_settings)
	left.add_child(settings)
	var systems_btn := _make_button("الأنظمة")
	systems_btn.pressed.connect(_show_systems)
	left.add_child(systems_btn)
	var tests_btn := _make_button("اختبار الأحمال (برك / ضباب / نوافذ)")
	tests_btn.pressed.connect(_show_tests)
	left.add_child(tests_btn)
	var respawn := _make_button("إعادة الظهور")
	respawn.pressed.connect(_on_respawn)
	left.add_child(respawn)
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left.add_child(spacer)
	var exit_btn := _make_button("خروج", COL_DANGER)
	exit_btn.pressed.connect(_show_page.bind("confirm"))
	left.add_child(exit_btn)

	# ---- right side: pages
	var right := PanelContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_stylebox_override("panel", _style(Color(0, 0, 0, 0.28), 16))
	row.add_child(right)

	_list_page = VBoxContainer.new()
	_list_page.add_theme_constant_override("separation", 10)
	right.add_child(_list_page)
	_title = _make_label("اللاعبون", 28)
	_list_page.add_child(_title)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_list_page.add_child(scroll)
	_list_box = VBoxContainer.new()
	_list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_box.add_theme_constant_override("separation", 8)
	scroll.add_child(_list_box)

	_confirm_page = _build_confirm_page()
	right.add_child(_confirm_page)
	_systems_page = _build_systems_page()
	right.add_child(_systems_page)
	_tests_page = _build_systems_page(true)
	right.add_child(_tests_page)


func _build_confirm_page() -> Control:
	var page := VBoxContainer.new()
	page.alignment = BoxContainer.ALIGNMENT_CENTER
	page.add_theme_constant_override("separation", 18)
	var msg := _make_label("هل تريد الرجوع إلى القائمة الرئيسية؟", 32)
	msg.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	msg.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	page.add_child(msg)
	var yes := _make_button("نعم، القائمة الرئيسية", COL_DANGER)
	yes.pressed.connect(_on_exit_confirmed)
	page.add_child(yes)
	var no := _make_button("إلغاء")
	no.pressed.connect(_show_page.bind("list"))
	page.add_child(no)
	return page


func _show_page(page: String) -> void:
	_list_page.visible = page == "list"
	_confirm_page.visible = page == "confirm"
	_systems_page.visible = page == "systems"
	_tests_page.visible = page == "tests"


# ------------------------------------------------------------------ systems switches (ui/SystemSwitches.gd)
func _build_systems_page(tests: bool = false) -> Control:
	var page := VBoxContainer.new()
	page.add_theme_constant_override("separation", 10)
	page.add_child(_make_label("اختبار الأحمال: شغّل / أطفئ كل ميزة لحالها" if tests else "أنظمة اللعبة", 28))
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.scroll_deadzone = 8
	page.add_child(scroll)
	if tests:
		_tests_scroll = scroll
	else:
		_systems_scroll = scroll
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 8)
	scroll.add_child(box)
	for s in ([] if tests else SystemSwitches.SYSTEMS):
		var id: String = String(s[0])
		var card := PanelContainer.new()
		card.add_theme_stylebox_override("panel", _style(COL_ROW, 12))
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", 14)
		card.add_child(h)
		var lbl := _make_label(String(s[1]), 26)
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(lbl)
		var b := _make_button("", COL_ACCENT, 22)
		b.custom_minimum_size = Vector2(130, 52)
		b.pressed.connect(_on_system_pressed.bind(id))
		h.add_child(b)
		_sys_buttons[id] = b
		box.add_child(card)
	for t in (TestSwitches.ITEMS if tests else []):
		var tid: String = "t_" + String(t[0])
		var tcard := PanelContainer.new()
		tcard.add_theme_stylebox_override("panel", _style(COL_ROW, 12))
		var th := HBoxContainer.new()
		th.add_theme_constant_override("separation", 14)
		tcard.add_child(th)
		var tl := _make_label(String(t[1]), 26)
		tl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		th.add_child(tl)
		var tb := _make_button("", COL_ACCENT, 22)
		tb.custom_minimum_size = Vector2(130, 52)
		tb.pressed.connect(_on_system_pressed.bind(tid))
		th.add_child(tb)
		_sys_buttons[tid] = tb
		box.add_child(tcard)
	var back := _make_button("رجوع")
	back.pressed.connect(_show_page.bind("list"))
	page.add_child(back)
	return page


func _show_tests() -> void:
	_refresh_systems()
	_show_page("tests")


func _show_systems() -> void:
	_refresh_systems()
	_show_page("systems")


func _refresh_systems() -> void:
	for id in _sys_buttons.keys():
		var b: Button = _sys_buttons[id]
		var on: bool = TestSwitches.is_on(String(id).substr(2)) if String(id).begins_with("t_") else SystemSwitches.is_on(String(id))
		b.text = "مفتوح" if on else "مقفل"
		b.add_theme_stylebox_override("normal", _style(COL_ACCENT if on else COL_DANGER, 12))
		b.add_theme_stylebox_override("hover", _style(COL_ACCENT.lightened(0.12) if on else COL_DANGER.lightened(0.12), 12))
		b.add_theme_stylebox_override("pressed", _style(COL_ACCENT.darkened(0.12) if on else COL_DANGER.darkened(0.12), 12))


## Drag-to-scroll for the systems / tests lists (touch drag + mouse wheel), like the main menu's map list.
func _input(event: InputEvent) -> void:
	if _root == null or not _root.visible:
		return
	var sc: ScrollContainer = null
	if _systems_page != null and _systems_page.visible:
		sc = _systems_scroll
	elif _tests_page != null and _tests_page.visible:
		sc = _tests_scroll
	if sc == null or not is_instance_valid(sc):
		return
	var rect: Rect2 = sc.get_global_rect()
	if event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		if st.pressed:
			if rect.has_point(st.position):
				_scroll_touch = st.index
		elif st.index == _scroll_touch:
			_scroll_touch = -1
	elif event is InputEventScreenDrag:
		var sd := event as InputEventScreenDrag
		if sd.index == _scroll_touch:
			sc.scroll_vertical -= int(round(sd.relative.y))
			if absf(sd.relative.y) > 0.5:
				_last_drag_ms = Time.get_ticks_msec()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and rect.has_point(mb.position):
			if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				sc.scroll_vertical += 90
			elif mb.button_index == MOUSE_BUTTON_WHEEL_UP:
				sc.scroll_vertical -= 90


func _on_system_pressed(id: String) -> void:
	if Time.get_ticks_msec() - _last_drag_ms < 250:
		return   # the finger was dragging the list: that is not a button press
	if id.begins_with("t_"):
		TestSwitches.set_on(id.substr(2), not TestSwitches.is_on(id.substr(2)))
	else:
		SystemSwitches.set_on(id, not SystemSwitches.is_on(id), get_tree())
	_refresh_systems()


# ------------------------------------------------------------------ players list
func _refresh_list() -> void:
	if _list_box == null:
		return
	for child in _list_box.get_children():
		child.queue_free()
	_title.text = "اللاعبون (%d)" % _players.size()
	for d in _players:
		_list_box.add_child(_make_player_row(d))
	if _root != null:
		UiFx.attach_buttons(_list_box)


func _make_player_row(d: Dictionary) -> Control:
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", _style(COL_ROW, 12))
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 14)
	card.add_child(h)

	# صورة الملف الشخصي
	var pic := TextureRect.new()
	pic.custom_minimum_size = Vector2(52, 52)
	pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	pic.texture = PP.avatar if bool(d.get("local", false)) else d.get("pic", null)
	h.add_child(pic)

	var bars := Control.new()
	bars.custom_minimum_size = Vector2(38, 30)
	var ping: int = int(d.get("ping", 0))
	bars.draw.connect(_draw_signal.bind(bars, ping))
	h.add_child(bars)

	var is_local: bool = bool(d.get("local", false))
	var name_label := _make_label(String(d.get("name", "Player")) + ("  (أنت)" if is_local else ""), 26, Color(1.0, 0.82, 0.25) if is_local else COL_TEXT)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(name_label)

	var role := String(d.get("role", ""))
	if not role.is_empty():
		var tag := _make_label(role, 20, COL_MUTED)
		h.add_child(tag)

	if not is_local:
		var pid: int = int(d["id"])
		var mute := _make_button("إلغاء الكتم" if bool(d.get("muted", false)) else "كتم", Color(0.10, 0.45, 0.55), 20)
		mute.custom_minimum_size = Vector2(110, 48)
		mute.pressed.connect(_on_mute_pressed.bind(pid))
		h.add_child(mute)
		if is_host:
			var kick := _make_button("طرد", COL_DANGER, 20)
			kick.custom_minimum_size = Vector2(90, 48)
			kick.pressed.connect(func() -> void: kick_requested.emit(pid))
			h.add_child(kick)
	return card


## Signal strength icon: four bars, green = good ping, yellow = ok, red = bad.
func _draw_signal(c: Control, ping: int) -> void:
	var strength: int = 4 if ping < 60 else (3 if ping < 120 else (2 if ping < 200 else 1))
	var col := Color(0.30, 0.85, 0.40) if strength >= 3 else (Color(0.95, 0.80, 0.25) if strength == 2 else Color(0.90, 0.25, 0.25))
	for i in range(4):
		var bar_h: float = 8.0 + 6.0 * float(i)
		var rect := Rect2(Vector2(3.0 + 8.0 * float(i), 28.0 - bar_h), Vector2(6.0, bar_h))
		c.draw_rect(rect, col if i < strength else Color(1, 1, 1, 0.18))


func _on_mute_pressed(pid: int) -> void:
	for d in _players:
		if int(d["id"]) == pid:
			d["muted"] = not bool(d["muted"])
			mute_toggled.emit(pid, bool(d["muted"]))
	_refresh_list()


# ------------------------------------------------------------------ actions
func _on_respawn() -> void:
	var players: Array[Node] = get_tree().get_nodes_in_group("player")
	close()
	if players.is_empty():
		return
	var health = players[0].get("health")
	if health != null and not health.is_dead:
		health.kill(Vector3.ZERO) # die, then DeathScreen respawns after its timer


## "خروج" يرجع اللاعب إلى القائمة الرئيسية (لا يغلق اللعبة). إن لم توجد قائمة رئيسية يُغلق التطبيق كما كان.
func _on_exit_confirmed() -> void:
	SystemSwitches.reset_all()   # every system back ON before leaving the game
	TestSwitches.reset_all()
	exit_requested.emit()
	close() # يفك التجميد ويرجّع التحكم ويخفي القائمة
	var menu: Node = get_tree().get_first_node_in_group("main_menu")
	if menu != null and menu.has_method("return_to_menu"):
		menu.call("return_to_menu")
	else:
		get_tree().quit()


# ------------------------------------------------------------------ settings
func _open_settings() -> void:
	var screen: Node = get_tree().get_first_node_in_group("settings_screen")
	if screen != null and screen.has_method("open"):
		screen.call("open")

func _process(_delta: float) -> void:
	var _sp: int = GameMonitor.t0()
	_spike_pausemenu_process(_delta)
	GameMonitor.t1("PauseMenu._process", _sp)
