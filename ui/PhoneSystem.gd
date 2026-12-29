extends CanvasLayer
class_name PhoneSystem
## The in-game phone (Android 15 look). Opened by the phone button of the HUD (bottom-right corner) or by the P key.
##  - Home screen: wallpaper, clock + date, app grid, dock, search pill, gesture bar. No status bar, no notification shade.
##  - Tap an app: it grows out of its icon. Back = Android back key / Esc / the arrow in the app / swipe up (or tap)
##    on the gesture bar at the bottom. Back on the home screen closes the phone.
##  - Tap outside the phone to close it. The game keeps running while the phone is open; only the player's controls are locked.
##  - The settings app opens the full-screen settings (ui/SettingsScreen.gd).
## Contents of the apps live in ui/PhoneApps.gd, icons + wallpaper in ui/PhoneIcons.gd.

signal opened
signal closed
signal app_opened(app_id: String)
signal app_closed(app_id: String)

const GS = preload("res://ui/GameSettings.gd")
const UI = preload("res://ui/UIKit.gd")
const Icons = preload("res://ui/Icons.gd")
const PhoneIcons = preload("res://ui/PhoneIcons.gd")
const T = preload("res://ui/PhoneTheme.gd")
const PhoneApps = preload("res://ui/PhoneApps.gd")
const PS = preload("res://ui/PhoneSettings.gd")
const UiSfx = preload("res://ui/UiSfx.gd")
const PM = preload("res://ui/PhoneMessages.gd")

## Apps in the grid (row by row) and in the dock.
const GRID_APPS: Array[String] = PhoneIcons.GRID   # the "world" app is only shown to the owner (admin)
const DOCK_APPS: Array[String] = PhoneIcons.DOCK

const WEEKDAYS: Array[String] = ["الأحد", "الاثنين", "الثلاثاء", "الأربعاء", "الخميس", "الجمعة", "السبت"]
const MONTHS: Array[String] = ["يناير", "فبراير", "مارس", "أبريل", "مايو", "يونيو", "يوليو", "أغسطس", "سبتمبر", "أكتوبر", "نوفمبر", "ديسمبر"]

var _open: bool = false
var _view: Vector2 = Vector2(1152.0, 648.0)
var _s: float = 1.0
var _touch: Node
var _locked_player: Node
var _root: Control
var _phone: Control
var _screen: Control
var _home: Control
var _app: Control
var _app_id: String = ""
var _clock_label: Label      # big digits of the home widget
var _clock_small: Label      # ص / م next to the digits
var _date_label: Label
var _igt_label: Label        # in-game time chip
var _status_time: Label      # status bar time
var _widget_h: float = 168.0
var _clock_timer: float = 0.0
var _anim: Tween
var _g_start: Vector2 = Vector2.ZERO
var _opened_msec: int = 0
var _g_index: int = -2 # -2 = no gesture running, -1 = mouse, >= 0 touch finger
var _sc_index: int = -1 # finger that is on a scrollable page of the open app (-1 = none)
var _sc_start: Vector2 = Vector2.ZERO
var _sc_from: int = 0
var _sc_scroll: ScrollContainer
var _sc_button: BaseButton
var _sc_dragging: bool = false
var _sc_fling: float = 0.0
var _sc_fling_scroll: ScrollContainer
var _admin: Node # world/AdminState.gd (server-synced admin switches), found lazily
var _toast_label: Label
var _wall_rect: TextureRect
var _names_shown: bool = true
var _wall_dim: ColorRect
var _toast_tween: Tween
# The phone (~210 nodes) is built once and kept (hidden) between openings: building + freeing it on every open / close was a
# 100+ ms hitch on the phone. It is rebuilt only when the screen size changes.
var _phone_rest: Vector2 = Vector2.ZERO   # resting position of the phone (the open animation slides it up from below)
var _built_view: Vector2 = Vector2.ZERO   # screen size the cached phone was built for
var _built_owner: bool = false           # was the owner app shown when the home screen was built
var _app_tw: Tween                        # open / close animation of the current app
var _banner: Panel                        # notification banner of an incoming message (works while the phone is closed)
var _banner_tw: Tween
var _banner_from: String = ""
# PERF: pages of apps whose content is static are kept (detached) after they are closed and re-attached on the next open, so a
# repeat open costs ~0 ms instead of the 240..580 ms build. Only apps whose layout never depends on live state qualify:
# their numbers (wallet, bag) are refreshed by PhoneRefApps._watch() when the page enters the tree again.
# NOT cached: camera (SubViewport renders every frame), clock / weather (timers + live nodes), files (directory listing),
# messages / call / world (live data), settings (switch states), browser (typed text).
const CACHED_APPS: Array[String] = ["ride", "military", "store"]
var _app_cache: Dictionary = {}           # app_id -> built "Content" control, detached from the tree
var _app_cache_accent: int = -1           # accent the cached pages were built with (it is painted into the buttons)


func _ready() -> void:
	layer = 22
	add_to_group("phone_system")
	add_to_group("phone_messages")   # LanNet delivers private messages to receive_dm()
	_root = Control.new()
	_root.name = "PhoneRoot"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.gui_input.connect(_on_backdrop_input)
	add_child(_root)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.5)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(dim)
	_root.visible = false
	_prewarm()


## Draw the icons one per frame at start-up so opening the phone for the first time does not stutter.
func _prewarm() -> void:
	for id in PhoneIcons.all_ids():
		PhoneIcons.icon(id)
		await get_tree().process_frame
	PhoneIcons.wallpaper(int(PS.get_value("wall_img")))


var _find_at := 0   # throttle: group lookups every 0.5s instead of every frame

func _spike_phonesystem_process(delta: float) -> void:
	_scroll_fling(delta)
	if (_touch == null or not is_instance_valid(_touch)) and Time.get_ticks_msec() >= _find_at:
		_find_at = Time.get_ticks_msec() + 500
		var found: Array[Node] = get_tree().get_nodes_in_group("touch_controls")
		if not found.is_empty():
			_touch = found[0]
			if not _touch.button_pressed.is_connected(_on_hud_button):
				_touch.button_pressed.connect(_on_hud_button)
	if _admin == null or not is_instance_valid(_admin):
		_bind_admin()
	if _open:
		_clock_timer -= delta
		if _clock_timer <= 0.0:
			_clock_timer = 0.5
			_update_clock()
		if _player_dead() or false:   # walked into a cave with the phone open: it closes
			close()


# ------------------------------------------------------------------ public API
func is_open() -> bool:
	return _open


## Scales a design size (the phone screen is designed as 360 x 780) to pixels.
func d(x: float) -> int:
	return int(round(x * _s))


func toggle() -> void:
	if _open:
		close()
	else:
		open()


func open() -> void:
	if false or false:   # the FPS team map and the mining caves: no phone, no apps
		return
	if _open or _player_dead() or _other_ui_open():
		return
	_open = true
	_opened_msec = Time.get_ticks_msec()
	_view = get_viewport().get_visible_rect().size
	if _phone != null and is_instance_valid(_phone) and _built_view == _view:
		_reuse_phone()
	else:
		_build_phone()
	_root.visible = true
	if _touch != null and is_instance_valid(_touch):
		_touch.call("set_input_blocked", true)
	var players: Array[Node] = get_tree().get_nodes_in_group("player")
	if not players.is_empty():
		_locked_player = players[0]
		_locked_player.call("set_lock", &"phone", true)
	_kill_anim()
	_phone.modulate.a = 0.0
	_phone.position = _phone_rest + Vector2(0.0, float(d(70)))
	_anim = create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_anim.tween_property(_phone, "modulate:a", 1.0, 0.2)
	_anim.tween_property(_phone, "position:y", _phone_rest.y, 0.26)
	opened.emit()


## Opens the cached phone again: only the cheap per-open state is refreshed (no node is created).
func _reuse_phone() -> void:
	_kill_app_tween()
	_remove_apps()
	_app = null
	_app_id = ""
	if _home != null and is_instance_valid(_home):
		_home.modulate.a = 1.0
		_home.scale = Vector2.ONE
		if _is_owner() != _built_owner:   # an admin switched something while the phone was closed
			_rebuild_home()
	apply_phone_settings()   # wallpaper, dim, brightness, date, app names (rebuilds the home only if the names setting changed)
	_clock_timer = 1.0


## Frees every app page of the cached phone (open, or still fading out).
func _remove_apps() -> void:
	if _screen == null or not is_instance_valid(_screen):
		return
	for child in _screen.get_children():
		if String(child.name).begins_with("App_"):
			_stash_app(child)
			_screen.remove_child(child)
			child.queue_free()


func _kill_app_tween() -> void:
	if _app_tw != null and _app_tw.is_valid():
		_app_tw.kill()
	_app_tw = null


## Keeps the fully built page of a static app (see CACHED_APPS) for the next open. The wrapper (background + corner animation)
## is freed as before; only the "Content" node, which holds the ~50-160 built nodes, is detached and kept.
func _stash_app(app: Node) -> void:
	var id: String = String(app.name).trim_prefix("App_")
	if not CACHED_APPS.has(id) or _app_cache.has(id):
		return
	var content: Node = app.get_node_or_null("Content")
	if content == null or not bool(content.get_meta("built", false)):
		return   # closed before the build ran: nothing to keep
	app.remove_child(content)   # leaves the tree: PhoneRefApps._watch() detaches its wallet / bag listeners here
	_app_cache[id] = content


## Drops every kept page. Called when the pages would be stale: new phone scale / screen size, or another accent colour.
func _clear_app_cache() -> void:
	for id in _app_cache:
		var n: Variant = _app_cache[id]
		if is_instance_valid(n):
			(n as Node).queue_free()
	_app_cache.clear()


## A kept page is shown again: back to the top, and any "on the way" button (its answer never came) is usable again.
func _reset_cached_page(content: Node) -> void:
	for sc in content.find_children("*", "ScrollContainer", true, false):
		(sc as ScrollContainer).scroll_vertical = 0
	for b in content.find_children("*", "Button", true, false):
		var btn := b as Button
		if btn.disabled and btn.has_meta("restore_text"):
			btn.disabled = false
			btn.text = String(btn.get_meta("restore_text"))


func close() -> void:
	if not _open:
		return
	_open = false
	_g_index = -2
	_kill_anim()
	_kill_app_tween()
	_root.visible = false
	# the phone stays built (hidden) for the next opening; only the open app and the transient state are dropped
	_remove_apps()
	_app = null
	_app_id = ""
	if _home != null and is_instance_valid(_home):
		_home.modulate.a = 1.0
		_home.scale = Vector2.ONE
	if _toast_tween != null and _toast_tween.is_valid():
		_toast_tween.kill()
	if _toast_label != null and is_instance_valid(_toast_label):
		_toast_label.modulate.a = 0.0
	_sc_index = -1
	_sc_scroll = null
	_sc_button = null
	_sc_dragging = false
	_sc_fling = 0.0
	_sc_fling_scroll = null
	if _locked_player != null and is_instance_valid(_locked_player):
		_locked_player.call("set_lock", &"phone", false)
	_locked_player = null
	if _touch != null and is_instance_valid(_touch) and not _other_ui_open():
		_touch.call("set_input_blocked", false)
	closed.emit()


func open_app(app_id: String, origin: Vector2 = Vector2(-1, -1)) -> void:
	if not _open or _app != null or not PhoneIcons.DEFS.has(app_id):
		return
	feedback()
	var accent_now: int = int(PS.get_value("accent"))
	if accent_now != _app_cache_accent:   # the accent colour is painted into the buttons of the kept pages
		_clear_app_cache()
		_app_cache_accent = accent_now
	_kill_app_tween()
	_remove_apps()   # an app that is still fading out would otherwise stay forever (its fade tween is killed)
	_app_id = app_id
	_app = Control.new()
	_app.name = "App_" + app_id
	_app.layout_direction = Control.LAYOUT_DIRECTION_LTR
	_app.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := Panel.new()
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg_box: StyleBoxFlat = UI.box(PhoneApps.background(app_id), d(44), Color(0, 0, 0, 0), 0, 0, 0)
	bg.add_theme_stylebox_override("panel", bg_box)
	_app.add_child(bg)
	var kept: Variant = _app_cache.get(app_id, null)
	var reuse: bool = kept != null and is_instance_valid(kept)
	_app_cache.erase(app_id)   # a page lives either in this dictionary or in the tree, never both
	var content: Control
	if reuse:
		content = kept as Control
		_reset_cached_page(content)
	else:
		content = Control.new()
		content.name = "Content"
		content.layout_direction = Control.LAYOUT_DIRECTION_LTR
		content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		content.offset_top = float(d(26))      # app bars are drawn at y = 30 of this area (= 56 of the screen, under the status bar)
		content.offset_bottom = -float(d(26)) # keep the gesture bar free
	_app.add_child(content)
	var app_ref: Control = _app
	_screen.add_child(_app)
	_screen.move_child(_app, _home.get_index() + 1)   # below the status bar, island and gesture bar
	# PERF: the app page is built one frame AFTER the open animation starts (it is still invisible: scale 0.2, alpha 0), so the tap
	# answers at once and the 54..163-node build (240..580 ms) no longer blocks the tap frame
	if origin.x < 0.0:
		origin = _screen.global_position + _screen.size * 0.5
	_app.pivot_offset = origin - _screen.global_position
	_app.scale = Vector2(0.2, 0.2)
	_app.modulate.a = 0.0
	_home.pivot_offset = _home.size * 0.5
	var tw := create_tween().set_parallel(true).set_trans(Tween.TRANS_QUINT).set_ease(Tween.EASE_OUT)
	_app_tw = tw
	tw.tween_property(_app, "scale", Vector2.ONE, 0.42)
	tw.tween_property(_app, "modulate:a", 1.0, 0.25)
	tw.tween_method(func(v: float) -> void: bg_box.set_corner_radius_all(int(v)), float(d(44)), 0.0, 0.42)
	tw.tween_property(_home, "modulate:a", 0.0, 0.35)
	tw.tween_property(_home, "scale", Vector2(0.92, 0.92), 0.45)
	app_opened.emit(app_id)
	if reuse:
		return   # the kept page is already built: nothing to do
	await get_tree().process_frame
	if _app != app_ref or not is_instance_valid(content) or _app_id != app_id:
		return   # closed / replaced during that frame
	PhoneApps.build(app_id, self, content)
	content.set_meta("built", true)   # only a finished page may be kept by _stash_app()


## Tap sound + vibration, each controlled by the phone settings (Sound & touch).
func feedback() -> void:
	if bool(PS.get_value("touch_sound")):
		UiSfx.play(get_tree())
	if bool(PS.get_value("haptics")) and OS.has_feature("mobile"):
		Input.vibrate_handheld(15, 0.3)


func close_app() -> void:
	if _app == null:
		return
	var old: Control = _app
	var id: String = _app_id
	_app = null
	_app_id = ""
	old.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_kill_app_tween()
	var tw := create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	_app_tw = tw
	tw.tween_property(old, "scale", Vector2(0.2, 0.2), 0.3)
	tw.tween_property(old, "modulate:a", 0.0, 0.22)
	if _home != null:
		tw.tween_property(_home, "modulate:a", 1.0, 0.3)
		tw.tween_property(_home, "scale", Vector2.ONE, 0.3)
	tw.chain().tween_callback(func() -> void:
		if is_instance_valid(old):
			_stash_app(old)
			old.queue_free())
	app_closed.emit(id)


## Back: leaves the open app, or closes the phone from the home screen.
func go_back() -> void:
	if _app != null:
		if _app_id == "messages" and PM.back_cb.is_valid() and not PM.viewing_name.is_empty():
			PM.back_cb.call()
			return
		close_app()
	else:
		close()


# ------------------------------------------------------------------ incoming private messages
## A player sent me a private message (LanNet._dm_show). It is stored in PhoneMessages; a banner slides in from the top
## (even when the phone is closed). Tapping the banner opens the phone on that conversation.
func receive_dm(from_id: int, from_name: String, text: String) -> void:
	text = text.strip_edges()
	if text.is_empty():
		return
	var chat: Node = get_tree().get_first_node_in_group("chat_system")
	var muted: Variant = chat.get("_muted_ids") if chat != null else null
	if muted is Dictionary and (muted as Dictionary).has(from_id):
		return
	var viewing: bool = _open and _app_id == "messages" and PM.viewing_name == from_name
	PM.add_incoming(from_name, text, viewing)
	UiSfx.play(get_tree())
	if bool(PS.get_value("haptics")) and OS.has_feature("mobile"):
		Input.vibrate_handheld(40, 0.5)
	if not viewing:
		_show_banner(from_name, text)


func _show_banner(who: String, text: String) -> void:
	_banner_from = who
	var vp: Vector2 = get_viewport().get_visible_rect().size
	var sc: float = clampf(vp.y / 700.0, 0.8, 1.5)
	var w: float = minf(vp.x * 0.92, 360.0 * sc)
	var h: float = 60.0 * sc
	if _banner == null or not is_instance_valid(_banner):
		_banner = Panel.new()
		_banner.z_index = 100
		_banner.mouse_filter = Control.MOUSE_FILTER_STOP
		_banner.layout_direction = Control.LAYOUT_DIRECTION_LTR
		_banner.gui_input.connect(_on_banner_input)
		add_child(_banner)
	for c in _banner.get_children():
		_banner.remove_child(c)
		c.queue_free()
	_banner.add_theme_stylebox_override("panel", UI.box(Color(20.0 / 255.0, 24.0 / 255.0, 36.0 / 255.0, 0.95), int(18.0 * sc), Color(1, 1, 1, 0.10), 1, 0, 0))
	_banner.size = Vector2(w, h)
	var col: Color = PM.color_of(who)
	var av := Panel.new()
	av.mouse_filter = Control.MOUSE_FILTER_IGNORE
	av.add_theme_stylebox_override("panel", UI.box(Color(col.r, col.g, col.b, 0.22), int(20.0 * sc), Color(0, 0, 0, 0), 0, 0, 0))
	av.position = Vector2(w - 12.0 * sc - 40.0 * sc, (h - 40.0 * sc) * 0.5)
	av.size = Vector2(40.0 * sc, 40.0 * sc)
	_banner.add_child(av)
	var letter: Label = UI.label(who.substr(0, 1), int(16.0 * sc), col, true)
	letter.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	letter.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	letter.size = av.size
	av.add_child(letter)
	var tx_w: float = w - 12.0 * sc * 2.0 - 40.0 * sc - 10.0 * sc
	var name_l: Label = UI.label(who, int(14.0 * sc), T.INK, true)
	var body_l: Label = UI.label(text, int(12.5 * sc), T.MUT)
	for l in [name_l, body_l]:
		(l as Label).layout_direction = Control.LAYOUT_DIRECTION_LTR
		(l as Label).horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		(l as Label).vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		(l as Label).clip_text = true
		(l as Label).text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		(l as Label).size = Vector2(tx_w, 22.0 * sc)
		_banner.add_child(l)
	name_l.position = Vector2(12.0 * sc, 9.0 * sc)
	body_l.position = Vector2(12.0 * sc, 31.0 * sc)
	var rest_y: float = 8.0 * sc
	_banner.visible = true
	_banner.position = Vector2((vp.x - w) * 0.5, -h - 4.0)
	if _banner_tw != null and _banner_tw.is_valid():
		_banner_tw.kill()
	_banner_tw = create_tween()
	_banner_tw.tween_property(_banner, "position:y", rest_y, 0.35).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_banner_tw.tween_interval(3.6)
	_banner_tw.tween_property(_banner, "position:y", -h - 4.0, 0.3).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	_banner_tw.tween_callback(func() -> void:
		if is_instance_valid(_banner):
			_banner.visible = false)


func _on_banner_input(event: InputEvent) -> void:
	var tapped: bool = false
	if event is InputEventScreenTouch and (event as InputEventScreenTouch).pressed:
		tapped = true
	elif event is InputEventMouseButton and (event as InputEventMouseButton).pressed and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		tapped = true
	if tapped:
		_open_thread_from_banner()


func _open_thread_from_banner() -> void:
	var who: String = _banner_from
	if who.is_empty():
		return
	_banner_from = ""
	if _banner_tw != null and _banner_tw.is_valid():
		_banner_tw.kill()
	if _banner != null and is_instance_valid(_banner):
		_banner.visible = false
	PM.pending_thread = who
	if not _open:
		open()
		if not _open:
			PM.pending_thread = ""
			return
	if _app != null:
		if _app_id == "messages" and PM.open_thread_cb.is_valid():
			PM.pending_thread = ""
			PM.open_thread_cb.call(who)
			return
		close_app()
		await get_tree().create_timer(0.35).timeout
	open_app("messages")


# ------------------------------------------------------------------ admin switches (world/AdminState.gd)
## The home grid. The "world settings" app exists only for the owner / admins: for everybody else it is not drawn at all.
func _grid_apps() -> Array[String]:
	var out: Array[String] = []
	for id in GRID_APPS:
		if id == "world" and not _is_owner():
			continue
		out.append(id)
	return out


## True for the owner (single player, host / server) and for admins: they get the world settings app.
func is_owner() -> bool:
	return _is_owner()


func _is_owner() -> bool:
	return _admin != null and is_instance_valid(_admin) and _admin.has_method("is_admin") and bool(_admin.call("is_admin"))


func _bind_admin() -> void:
	var found: Node = get_tree().get_first_node_in_group("admin_state")
	if found == null:
		return
	_admin = found
	if found.has_signal("admin_changed") and not found.is_connected("admin_changed", _on_admin_changed):
		found.connect("admin_changed", _on_admin_changed)


func _on_admin_changed(_admin_now: bool) -> void:
	if _open and _app_id == "world" and not _is_owner():
		close_app()
	if _open:
		_rebuild_home()


func _rebuild_home() -> void:
	if _home == null or not is_instance_valid(_home):
		return
	for child in _home.get_children():
		_home.remove_child(child)
		child.queue_free()
	_build_home()
	_update_clock()


## Toast of the design: a pill 128px above the bottom of the screen, slides up 30px while it fades in, stays ~2.2s.
func _toast(text: String) -> void:
	if _screen == null or not is_instance_valid(_screen):
		return
	if _toast_tween != null and _toast_tween.is_valid():
		_toast_tween.kill()
	if _toast_label == null or not is_instance_valid(_toast_label) or _toast_label.get_parent() != _screen:
		_toast_label = T.label(text, 13.5, T.INK, true, HORIZONTAL_ALIGNMENT_CENTER)
		_toast_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_toast_label.add_theme_stylebox_override("normal", T.box(Color(20.0 / 255.0, 24.0 / 255.0, 36.0 / 255.0, 0.88), 18.0, T.LINE, 1.0))
		_screen.add_child(_toast_label)
		_toast_label.z_index = 60
	_toast_label.text = text
	var tw_w: float = minf(_text_w(text, 13.5, true) + 36.0 + 4.0, T.W * 0.9)
	T.place(_toast_label, (T.W - tw_w) * 0.5, T.H - 128.0 - 41.0, tw_w, 41)
	_toast_label.modulate.a = 0.0
	var y_rest: float = _toast_label.position.y
	_toast_label.position.y = y_rest + T.pf(30.0)
	_toast_tween = create_tween()
	_toast_tween.set_parallel(true)
	_toast_tween.tween_property(_toast_label, "modulate:a", 1.0, 0.35)
	_toast_tween.tween_property(_toast_label, "position:y", y_rest, 0.35).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_toast_tween.chain().tween_interval(2.2)
	_toast_tween.chain().tween_property(_toast_label, "modulate:a", 0.0, 0.35)


# ------------------------------------------------------------------ input
func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and (event as InputEventKey).physical_keycode == KEY_P:
		if _open:
			close()
		else:
			open()
		if _open or not _other_ui_open():
			get_viewport().set_input_as_handled()
		return
	if _open and event.is_action_pressed("ui_cancel"):
		GS.back_frame = Engine.get_process_frames()
		go_back()
		get_viewport().set_input_as_handled()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST and _open:
		GS.back_frame = Engine.get_process_frames()
		go_back()


func _on_hud_button(id: String) -> void:
	if id == "phone":
		toggle()


## Taps on the dark area around the phone close it.
func _on_backdrop_input(event: InputEvent) -> void:
	# The same touch that pressed the HUD phone button also reaches this backdrop right after open(): ignore it,
	# otherwise the phone closes in the very frame it opened.
	if Time.get_ticks_msec() - _opened_msec < 450:
		return
	var pressed: bool = false
	if event is InputEventMouseButton:
		pressed = (event as InputEventMouseButton).pressed
	elif event is InputEventScreenTouch:
		pressed = (event as InputEventScreenTouch).pressed
	if pressed:
		close()


## Gesture bar at the bottom of the phone: swipe up or tap = home. Watches every touch / click without consuming it.
func _input(event: InputEvent) -> void:
	if not _open or _screen == null:
		return
	_scroll_input(event)
	var pos: Vector2 = Vector2.ZERO
	var index: int = -1
	var is_down: bool = false
	if event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		pos = (event as InputEventMouseButton).position
		is_down = (event as InputEventMouseButton).pressed
	elif event is InputEventScreenTouch:
		pos = (event as InputEventScreenTouch).position
		index = (event as InputEventScreenTouch).index
		is_down = (event as InputEventScreenTouch).pressed
	else:
		return
	if is_down:
		var rect: Rect2 = _screen.get_global_rect()
		var zone := Rect2(rect.position.x, rect.end.y - float(d(34)), rect.size.x, float(d(34)))
		if _g_index == -2 and zone.has_point(pos):
			_g_index = index
			_g_start = pos
	elif index == _g_index:
		_g_index = -2
		var moved: Vector2 = pos - _g_start
		var swipe_up: bool = moved.y < -float(d(36))
		var tap: bool = moved.length() < float(d(12))
		if (swipe_up or tap) and _app != null:
			close_app()


## Finger-drag scrolling for pages of the open app. The first ScrollContainer under the finger moves with it; a press that
## turns into a drag does not count as a button press (the button under the finger is disabled until the finger lifts).
func _scroll_input(event: InputEvent) -> void:
	if _app == null:
		return
	if event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		if st.pressed:
			if _sc_index != -1:
				return
			var hit: Dictionary = {"scroll": null, "button": null}
			_find_scroll(_app, st.position, hit)
			if hit["scroll"] == null:
				return
			_sc_fling = 0.0
			_sc_index = st.index
			_sc_start = st.position
			_sc_scroll = hit["scroll"]
			_sc_button = hit["button"]
			_sc_from = _sc_scroll.scroll_vertical
			_sc_dragging = false
		elif st.index == _sc_index:
			var was_dragging: bool = _sc_dragging
			var btn: BaseButton = _sc_button
			_sc_index = -1
			_sc_button = null
			_sc_dragging = false
			if btn != null and is_instance_valid(btn):
				btn.set_deferred("disabled", false)
			if was_dragging:
				_sc_fling_scroll = _sc_scroll
	elif event is InputEventScreenDrag:
		var sd := event as InputEventScreenDrag
		if sd.index != _sc_index or _sc_scroll == null or not is_instance_valid(_sc_scroll):
			return
		var delta: Vector2 = sd.position - _sc_start
		if not _sc_dragging:
			if absf(delta.y) < float(d(10)):
				return
			_sc_dragging = true
			if _sc_button != null and is_instance_valid(_sc_button):
				_sc_button.disabled = true # cancels the press: no button fires after a scroll
		_sc_scroll.scroll_vertical = _sc_from - int(delta.y)
		_sc_fling = lerpf(_sc_fling, -sd.relative.y / maxf(get_process_delta_time(), 0.001), 0.4)


func _find_scroll(node: Node, pos: Vector2, hit: Dictionary) -> void:
	if node is CanvasItem and not (node as CanvasItem).visible:
		return
	if node is ScrollContainer:
		if not (node as ScrollContainer).get_global_rect().has_point(pos):
			return
		hit["scroll"] = node
	elif node is BaseButton:
		var b := node as BaseButton
		if not b.disabled and b.get_global_rect().has_point(pos):
			hit["button"] = b
	for child in node.get_children():
		_find_scroll(child, pos, hit)


func _scroll_fling(delta: float) -> void:
	# momentum after a swipe
	if _sc_fling_scroll != null:
		if not is_instance_valid(_sc_fling_scroll) or _sc_index != -1 or absf(_sc_fling) < 30.0:
			_sc_fling_scroll = null
			_sc_fling = 0.0
			return
		_sc_fling_scroll.scroll_vertical += int(_sc_fling * delta)
		_sc_fling = move_toward(_sc_fling, 0.0, absf(_sc_fling) * 3.5 * delta + 20.0 * delta)


func _other_ui_open() -> bool:
	for group in ["pause_menu", "settings_screen", "chat_system"]:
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


func _kill_anim() -> void:
	if _anim != null and _anim.is_valid():
		_anim.kill()
	_anim = null


# ------------------------------------------------------------------ building the phone (layout of RivalStreet_Phone.html, 392 x 840 device)
func _build_phone() -> void:
	_clear_app_cache()   # the kept pages were laid out for the old phone scale
	if _phone != null and is_instance_valid(_phone):
		_kill_app_tween()
		_root.remove_child(_phone)
		_phone.queue_free()
	_phone = null
	_home = null
	_app = null
	_app_id = ""
	_built_view = _view
	var ph: float = clampf(_view.y * 0.99, 300.0, 860.0)   # almost the full screen height: the phone is as big as it can be on a landscape screen
	var pw: float = minf(ph * 392.0 / 840.0, _view.x * 0.9)
	ph = pw * 840.0 / 392.0   # keep the proportions of the design when the screen is narrow
	_s = ph / 840.0
	T.s = _s
	var bezel: int = maxi(3, d(7))
	_phone = Panel.new()
	_phone.name = "Phone"
	_phone.layout_direction = Control.LAYOUT_DIRECTION_LTR # positions are placed by hand
	_root.add_child(_phone)   # in the tree BEFORE position / size are set (offsets of a control that is not in the tree yet get mirrored on an Arabic device)
	_phone.size = Vector2(pw, ph)
	# close to the right edge (under the right thumb) instead of the middle of a wide screen; keeps clear of the notch / system bar
	var safe_r: float = 0.0
	var sa := DisplayServer.get_display_safe_area()
	var scr := DisplayServer.screen_get_size()
	if scr.x > 0 and sa.size.x > 0:
		safe_r = clampf(float(scr.x - sa.end.x) / float(scr.x) * _view.x, 0.0, _view.x * 0.12)
	var phone_x: float = clampf(_view.x - pw - maxf(56.0, safe_r + 40.0), 0.0, maxf(_view.x - pw, 0.0))
	_phone.position = Vector2(phone_x, (_view.y - ph) * 0.5).round()
	_phone_rest = _phone.position
	# .device: #1b1e25, radius 56, ring 1px black outside, inset ring rgba(255,255,255,.06), shadow 0 30px 70px rgba(0,0,0,.55)
	var frame := StyleBoxFlat.new()
	frame.bg_color = Color("#1b1e25")
	frame.set_corner_radius_all(d(56))
	frame.border_color = Color(1, 1, 1, 0.06)
	frame.set_border_width_all(maxi(1, d(1)))
	frame.shadow_color = Color(0, 0, 0, 0.55)
	frame.shadow_size = d(34)
	frame.shadow_offset = Vector2(0, d(14))
	frame.anti_aliasing = true
	_phone.add_theme_stylebox_override("panel", frame)
	var ring := Panel.new()   # the 1px black outline around the device
	ring.layout_direction = Control.LAYOUT_DIRECTION_LTR
	ring.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var rsb := StyleBoxFlat.new()
	rsb.bg_color = Color(0, 0, 0, 0)
	rsb.set_corner_radius_all(d(56) + 1)
	rsb.border_color = Color.BLACK
	rsb.set_border_width_all(1)
	rsb.anti_aliasing = true
	ring.add_theme_stylebox_override("panel", rsb)
	_phone.add_child(ring)
	ring.position = Vector2(-1, -1)
	ring.size = _phone.size + Vector2(2, 2)

	_screen = Panel.new()
	_screen.name = "Screen"
	_screen.layout_direction = Control.LAYOUT_DIRECTION_LTR
	_phone.add_child(_screen)
	_screen.position = Vector2(bezel, bezel)
	_screen.size = _phone.size - Vector2(bezel, bezel) * 2.0
	_screen.clip_children = CanvasItem.CLIP_CHILDREN_AND_DRAW
	var glass := StyleBoxFlat.new()
	glass.bg_color = Color.BLACK
	glass.set_corner_radius_all(d(46))
	glass.anti_aliasing = true
	_screen.add_theme_stylebox_override("panel", glass)

	var wall := TextureRect.new()
	wall.texture = PS.wallpaper(PhoneIcons.wallpaper(int(PS.get_value("wall_img"))))
	_wall_rect = wall
	wall.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	wall.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED   # fills the screen without distortion
	wall.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	wall.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	wall.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_screen.add_child(wall)
	_wall_dim = ColorRect.new()
	_wall_dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_wall_dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_screen.add_child(_wall_dim)
	apply_phone_settings()

	_home = Control.new()
	_home.name = "Home"
	_home.layout_direction = Control.LAYOUT_DIRECTION_LTR
	_home.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_home.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_screen.add_child(_home)
	_build_home()
	_home.resized.connect(func() -> void: _home.pivot_offset = _home.size * 0.5)

	# everything below is drawn ABOVE the apps (apps are inserted right after the home layer)
	# status bar: time on the right, signal / wifi / battery on the left
	var status := Control.new()
	status.name = "Status"
	status.layout_direction = Control.LAYOUT_DIRECTION_LTR
	status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_screen.add_child(status)
	T.place(status, 0, 0, T.W, 50)
	_status_time = T.label("", 14, T.INK, true)
	status.add_child(_status_time)
	T.place(_status_time, 196, 22, 150, 20)
	T.status_icons(status, 26.0, 26.0, T.INK)

	# island: 92 x 27 at the top, camera dot on its right
	var island := T.panel(Color.BLACK, 20.0)
	_screen.add_child(island)
	T.place(island, (T.W - 92.0) * 0.5, 11, 92, 27)
	var cam := T.panel(Color("#10141f"), 5.0, Color("#1b2230"), 2.0)
	island.add_child(cam)
	T.place(cam, 92.0 - 14.0 - 9.0, 9, 9, 9)

	# home bar (gesture bar): 120 x 4, white 55%
	var bar := T.panel(Color(1, 1, 1, 0.55), 4.0)
	_screen.add_child(bar)
	T.place(bar, (T.W - 120.0) * 0.5, T.H - 8.0 - 4.0, 120, 4)
	_update_clock()
	_clock_timer = 1.0


## Home screen: widget (clock, date, chips), app grid (4 columns, first app on the right), dock.
func _build_home() -> void:
	_built_owner = _is_owner()
	_names_shown = bool(PS.get_value("show_app_names"))

	# widget: 336 x 168 at (18, 60)
	var widget := T.panel(Color(20.0 / 255.0, 24.0 / 255.0, 32.0 / 255.0, 0.82), 22.0, Color(1, 1, 1, 0.08), 1.0)
	_home.add_child(widget)
	T.place(widget, 18, 60, 336, _widget_h)
	_clock_label = T.label("--:--", 56, T.INK, false, HORIZONTAL_ALIGNMENT_LEFT)
	widget.add_child(_clock_label)
	T.place(_clock_label, 21, 19, 200, 56)
	_clock_small = T.label("", 20, Color(T.INK.r, T.INK.g, T.INK.b, 0.8), false, HORIZONTAL_ALIGNMENT_LEFT)
	widget.add_child(_clock_small)
	_date_label = T.label("", 15, T.MUT)
	_date_label.visible = bool(PS.get_value("show_date"))
	widget.add_child(_date_label)
	T.place(_date_label, 21, 83, 294, 21)
	# chips (right to left): in-game time, connection
	var chip_y: float = 118.0
	var igt_w: float = _text_w("00:00", 12.5, true) + _text_w(" داخل اللعبة", 12.5, false)
	var chip1_w: float = 12.0 + 14.0 + 6.0 + igt_w + 12.0
	var chip1 := T.panel(Color(1, 1, 1, 0.07), 10.0)
	widget.add_child(chip1)
	T.place(chip1, 21.0 + 294.0 - chip1_w, chip_y, chip1_w, 31)
	var ic1 := T.glyph("clock", 14.0, T.INK, 2.0)
	chip1.add_child(ic1)
	T.place(ic1, chip1_w - 12.0 - 14.0, 8.5, 14, 14)
	_igt_label = T.label("", 12.5, T.INK, true, HORIZONTAL_ALIGNMENT_RIGHT)
	chip1.add_child(_igt_label)
	T.place(_igt_label, chip1_w - 12.0 - 14.0 - 6.0 - _text_w("00:00", 12.5, true), 5.5, _text_w("00:00", 12.5, true), 20)
	var igt_txt := T.label(" داخل اللعبة", 12.5, T.INK, true, HORIZONTAL_ALIGNMENT_RIGHT)
	chip1.add_child(igt_txt)
	T.place(igt_txt, 12.0, 5.5, _text_w(" داخل اللعبة", 12.5, true) + 2.0, 20)
	var con_w: float = 12.0 + 14.0 + 6.0 + _text_w("متصل", 12.5, true) + 12.0
	var chip2 := T.panel(Color(1, 1, 1, 0.07), 10.0)
	widget.add_child(chip2)
	T.place(chip2, 21.0 + 294.0 - chip1_w - 8.0 - con_w, chip_y, con_w, 31)
	var ic2 := T.glyph("wifi", 14.0, T.INK, 2.0)
	chip2.add_child(ic2)
	T.place(ic2, con_w - 12.0 - 14.0, 8.5, 14, 14)
	var con_txt := T.label("متصل", 12.5, T.INK, true, HORIZONTAL_ALIGNMENT_RIGHT)
	chip2.add_child(con_txt)
	T.place(con_txt, 12.0, 5.5, con_w - 12.0 - 14.0 - 6.0 - 12.0 + 2.0, 20)

	# app grid: 4 columns of 84, first app on the right, rows every 101 (cell 81 + gap 20), starting at y = 250
	var ids: Array[String] = _grid_apps()
	var cell_h: float = 95.0 if _names_shown else 70.0
	for i in range(ids.size()):
		var col: int = i % 4
		var row: int = i / 4
		var x: float = 18.0 + float(3 - col) * 84.0
		var y: float = 250.0 + float(row) * (cell_h + 14.0)
		_make_app_cell(ids[i], x, y, 84.0, _names_shown)

	# dock: 344 x 84 at (14, 710), four icons spread evenly (space-around), first on the right
	var dock := T.panel(Color(20.0 / 255.0, 24.0 / 255.0, 32.0 / 255.0, 0.88), 26.0, Color(1, 1, 1, 0.08), 1.0)
	_home.add_child(dock)
	T.place(dock, 14, 710, 344, 84)
	var around: float = (342.0 - 4.0 * 70.0) / 4.0
	for k in range(DOCK_APPS.size()):
		var right_edge: float = 14.0 + 344.0 - 1.0 - around * 0.5 - float(k) * (70.0 + around)
		_make_app_cell(DOCK_APPS[k], right_edge - 70.0 - 3.0, 717.0, 76.0, false)


## Width in design px of a text at a design font size.
func _text_w(text: String, size: float, bold: bool) -> float:
	var f: Font = UI.font(bold)
	return f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, d(size)).x / maxf(_s, 0.01)


## One app: icon (58 design px, soft shadow), optional name below. The whole cell is a flat button.
## (x, y) is the top-left of the cell, `width` its width; the icon is centred in it.
func _make_app_cell(id: String, x: float, y: float, width: float, with_label: bool) -> void:
	var cell_h: float = 95.0 if with_label else 70.0
	var holder := Control.new()
	holder.layout_direction = Control.LAYOUT_DIRECTION_LTR
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_home.add_child(holder)
	var top: float = 0.0
	T.place(holder, x, y, width, cell_h)
	holder.pivot_offset = Vector2(T.pf(width) * 0.5, T.pf(35.0))

	var shadow := Panel.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0)
	sb.shadow_color = Color(0, 0, 0, 0.45)
	sb.shadow_size = d(5)
	sb.shadow_offset = Vector2(0, d(2))
	sb.set_corner_radius_all(d(17.5))
	shadow.add_theme_stylebox_override("panel", sb)
	shadow.layout_direction = Control.LAYOUT_DIRECTION_LTR
	shadow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(shadow)
	T.place(shadow, (width - 70.0) * 0.5, top, 70, 70)

	var pic := TextureRect.new()
	pic.texture = PhoneIcons.icon(id)
	pic.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	pic.stretch_mode = TextureRect.STRETCH_SCALE
	pic.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	shadow.add_child(pic)

	if with_label:
		var label: Label = T.label(PhoneIcons.title(id), 11.5, Color.WHITE, false, HORIZONTAL_ALIGNMENT_CENTER)
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.5))
		label.add_theme_constant_override("shadow_offset_y", maxi(1, d(1)))
		label.add_theme_constant_override("shadow_outline_size", maxi(1, d(2)))
		holder.add_child(label)
		T.place(label, (width - 82.0) * 0.5, 75.0, 82.0, 20.0)

	var btn := Button.new()
	btn.focus_mode = Control.FOCUS_NONE
	for state in ["normal", "hover", "pressed", "focus", "disabled"]:
		btn.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	btn.layout_direction = Control.LAYOUT_DIRECTION_LTR
	btn.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	btn.button_down.connect(_press_cell.bind(holder, true))
	btn.button_up.connect(_press_cell.bind(holder, false))
	btn.pressed.connect(func() -> void:
		var origin: Vector2 = holder.get_global_rect().position + Vector2(holder.size.x * 0.5, T.pf(35.0))
		open_app(id, origin))
	holder.add_child(btn)


func _press_cell(holder: Control, down: bool) -> void:
	if holder == null or not is_instance_valid(holder):
		return
	var tw := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(holder, "scale", Vector2(0.88, 0.88) if down else Vector2.ONE, 0.15)


## Called by ui/PhoneSettings.gd after every change: wallpaper, dim, brightness, date, app names, clock format, accent.
func apply_phone_settings() -> void:
	if _screen == null or not is_instance_valid(_screen):
		return
	if _wall_rect != null and is_instance_valid(_wall_rect):
		_wall_rect.texture = PS.wallpaper(PhoneIcons.wallpaper(int(PS.get_value("wall_img"))))
	if _wall_dim != null and is_instance_valid(_wall_dim):
		_wall_dim.color = Color(0, 0, 0, float(PS.get_value("wall_dim")))
	var b: float = float(PS.get_value("brightness"))
	_screen.self_modulate = Color(1, 1, 1, 1)
	_screen.modulate = Color(b, b, b, 1.0)
	if _date_label != null and is_instance_valid(_date_label):
		_date_label.visible = bool(PS.get_value("show_date"))
	var names_now: bool = bool(PS.get_value("show_app_names"))
	if names_now != _names_shown and _home != null and is_instance_valid(_home):
		_rebuild_home()
	_update_clock()


func _update_clock() -> void:
	if _clock_label == null or not is_instance_valid(_clock_label):
		return
	var digits: String = ""
	var suffix: String = ""
	var dn: Node = get_tree().get_first_node_in_group("day_night")
	var t24: Dictionary = Time.get_time_dict_from_system()
	if bool(PS.get_value("clock_24h")):
		# 24-hour clock: the in-game time when the day / night cycle exists, else the device clock
		if dn != null and dn.get("hours") != null:
			var total: int = int(float(dn.get("hours")) * 60.0) % 1440
			digits = "%02d:%02d" % [total / 60, total % 60]
		else:
			digits = "%02d:%02d" % [int(t24["hour"]), int(t24["minute"])]
	elif dn != null and dn.has_method("clock_text"):
		var parts: PackedStringArray = String(dn.call("clock_text")).split(" ")   # "2:30 م"
		digits = parts[0]
		suffix = parts[1] if parts.size() > 1 else ""
	else:
		var h24: int = int(t24["hour"])
		var h12: int = h24 % 12
		if h12 == 0:
			h12 = 12
		digits = "%d:%02d" % [h12, int(t24["minute"])]
		suffix = "ص" if h24 < 12 else "م"
	_clock_label.text = digits
	# the small ص / م sits right after the digits (6px gap)
	var dw: float = UI.font(false).get_string_size(digits, HORIZONTAL_ALIGNMENT_LEFT, -1, d(56)).x / maxf(_s, 0.01)
	if _clock_small != null and is_instance_valid(_clock_small):
		_clock_small.text = suffix
		T.place(_clock_small, 21.0 + dw + 6.0, 19.0 + 22.0, 40, 28)
	if _status_time != null and is_instance_valid(_status_time):
		_status_time.text = digits
	if _igt_label != null and is_instance_valid(_igt_label):
		if dn != null and dn.get("hours") != null:
			var tt: int = int(float(dn.get("hours")) * 60.0) % 1440
			_igt_label.text = "%02d:%02d" % [tt / 60, tt % 60]
		else:
			_igt_label.text = "%02d:%02d" % [int(t24["hour"]), int(t24["minute"])]
	if _date_label != null and is_instance_valid(_date_label):
		var dt: Dictionary = Time.get_date_dict_from_system()
		_date_label.text = "%s، %d %s" % [WEEKDAYS[int(dt["weekday"]) % 7], int(dt["day"]), MONTHS[clampi(int(dt["month"]) - 1, 0, 11)]]

func _process(delta: float) -> void:
	var _sp: int = GameMonitor.t0()
	_spike_phonesystem_process(delta)
	GameMonitor.t1("PhoneSystem._process", _sp)
