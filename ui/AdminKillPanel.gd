extends CanvasLayer
## Admin only: a small button that opens a list of ON/OFF switches. OFF = really off (not drawn AND its scripts do
## not run), not just invisible. Nothing is saved: leaving the match / closing the option restores everything.

const GS = preload("res://ui/GameSettings.gd")

## Systems that burden the CPU (scripts / physics / extra render passes). [key, label, scripts]: every node whose script (or a base script of it)
## has one of these file names is stopped (process mode disabled) when the switch goes OFF. Entries with no node in the running scene are not listed.
const HEAVY: Array = [
	["h:mirrors", "مرايا السيارة (كاميرات إضافية)", ["CarMirrorCams", "CarMirrorScreens"]],
	["h:traffic", "سيارات التراففيك (الذكاء والحركة)", ["TrafficManager"]],
	["h:npc", "المشاة NPC (إدارة + سلوك)", ["NpcManager", "NpcBehavior"]],
	["h:police", "الشرطة والمطلوبية", ["PoliceDirector", "WantedSystem", "PoliceCar", "PoliceCop", "PoliceHeli", "PoliceVehicle", "PoliceFine"]],
	["h:damage", "تحطيم وتشوه السيارات", ["CarDamage", "CarDeform", "VehicleImpact", "TrafficCarBreak"]],
	["h:tyrefx", "دخان وآثار الإطارات والعادم", ["TyreFx", "ExhaustFx"]],
	["h:dash", "عدادات التابلوه", ["CarDashGauges"]],
	["h:weather", "الطقس (مطر / ثلج / رطوبة)", ["WeatherController"]],
	["h:water", "الماء والبحر وعدسة الغوص", ["WaterEffects", "SeaController", "UnderwaterLens"]],
	["h:foot", "أصوات المشي والتنفس", ["FootstepController"]],
	["h:amb", "أصوات المدينة والداخل والغابة", ["CityAmbience", "IndoorAudio", "ForestAmbience"]],
	["h:lamps", "كسر أعمدة الإنارة", ["LampBreak"]],
	["h:flare", "وهج الشمس", ["SunFlare"]],
	["h:dress", "زينة المدينة (إشارات / ليل / إضاءات)", ["CityDressing"]],
	["h:daynight", "دورة الليل والنهار", ["DayNightCycle"]],
	["h:weapon", "نظام الأسلحة", ["WeaponProcess"]],
	["h:minimap", "الخريطة المصغّرة", ["Minimap"]],
	["h:blood", "الدم ومؤشر الإصابة", ["BloodStains", "DamageIndicator"]],
	["h:air", "الدرون والهليكوبتر", ["DroneSystem", "DroneView", "HelicopterSystem", "HeliPhysics"]],
	["h:voice", "الدردشة الصوتية", ["VoiceChat"]],
	["h:cine", "الفلتر السينمائي", ["CinematicFilter"]],
	["h:build", "نظام البناء", ["BuildManager", "BuildPlacer", "BuildMenu"]],
]
## Switches by node TYPE: [key, label, classes, property, value when OFF].
const HEAVY_TYPES: Array = [
	["p:anim", "كل الأنيميشن (AnimationPlayer / AnimationTree)", ["AnimationTree", "AnimationPlayer"], "active", false],
	["p:rays", "كل RayCast3D", ["RayCast3D"], "enabled", false],
]

var _open_btn: Button
var _panel: PanelContainer
var _list: VBoxContainer
var _off: Dictionary = {}     # key -> Callable that turns the thing back on
var _keep: Dictionary = {}    # key -> Callable that re-applies "off" (the game may switch it back on)
var _tick: float = 0.0
var _scroll: ScrollContainer
var _finger: int = -1
var _start: Vector2 = Vector2.ZERO
var _scroll_from: int = 0
var _dragging: bool = false
var _held: Dictionary = {}    # node id -> [how many switches hold it off, undo]
var _held_s: Dictionary = {}  # node id -> [how many switches stopped its scripts, undo]
var _cost: Dictionary = {}    # heavy key -> measured CPU ms (frame time with it ON minus OFF)
var _index: Dictionary = {}   # script file name -> Array of nodes (own script or a base script)
var _index_t: float = -99.0
var _chain_cache: Dictionary = {}   # Script -> its file-name chain (own + base scripts), computed once
const INDEX_MAX_AGE: float = 8.0   # seconds a scene index stays valid
var _measuring: bool = false
var _status: Label


func _ready() -> void:
	layer = 150
	process_mode = Node.PROCESS_MODE_ALWAYS
	_open_btn = Button.new()
	_open_btn.text = "إطفاء"
	_open_btn.focus_mode = Control.FOCUS_NONE
	_open_btn.position = Vector2(8, 130)
	_open_btn.custom_minimum_size = Vector2(90, 56)
	_open_btn.pressed.connect(_toggle_panel)
	add_child(_open_btn)
	_panel = PanelContainer.new()
	_panel.position = Vector2(110, 20)
	_panel.visible = false
	add_child(_panel)
	var scroll := ScrollContainer.new()
	_scroll = scroll
	scroll.custom_minimum_size = Vector2(520, 600)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_panel.add_child(scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_list)
	visible = false


## The game does not turn touches into mouse events, so the list is scrolled and tapped here:
## swipe = scroll, tap without moving = press the switch under the finger.
func _input(event: InputEvent) -> void:
	if not visible or not _panel.visible or Input.is_emulating_mouse_from_touch():
		return
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		if t.pressed and _finger == -1 and _panel.get_global_rect().has_point(t.position):
			_finger = t.index
			_start = t.position
			_scroll_from = _scroll.scroll_vertical
			_dragging = false
			get_viewport().set_input_as_handled()
		elif not t.pressed and t.index == _finger:
			_finger = -1
			if not _dragging and not t.canceled:
				_tap(t.position)
			get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag:
		var d := event as InputEventScreenDrag
		if d.index != _finger:
			return
		if (d.position - _start).length() > 14.0:
			_dragging = true
		if _dragging:
			_scroll.scroll_vertical = _scroll_from - int(d.position.y - _start.y)
		get_viewport().set_input_as_handled()


func _tap(pos: Vector2) -> void:
	for c in _list.get_children():
		var b := c as BaseButton
		if b != null and not b.is_queued_for_deletion() and b.get_global_rect().has_point(pos):
			if b.toggle_mode:
				b.button_pressed = not b.button_pressed
			else:
				b.pressed.emit()
			return


func _exit_tree() -> void:
	restore_all()


func _process(delta: float) -> void:
	_tick -= delta
	if _tick > 0.0:
		return
	_tick = 0.5
	var adm: Node = get_tree().get_first_node_in_group("admin_state")
	var allowed: bool = adm != null and bool(adm.call("is_admin")) and bool(GS.get_value("admin_kill_button"))
	if not allowed:
		if visible:
			restore_all()
			_panel.visible = false
			visible = false
		return
	visible = true
	if _has_heavy_off() and float(Time.get_ticks_msec()) / 1000.0 - _index_t > INDEX_MAX_AGE:
		_reindex(true)   # new cars / NPCs that spawned meanwhile are stopped too
	for key in _keep:
		(_keep[key] as Callable).call()


func restore_all() -> void:
	for key in _off.keys():
		(_off[key] as Callable).call()
	_off.clear()
	_keep.clear()


# ------------------------------------------------------------------ list
func _toggle_panel() -> void:
	_panel.visible = not _panel.visible
	if _panel.visible:
		_rebuild()


func _rebuild() -> void:
	_list.visible = false   # no layout pass for every added row (this was most of the hitch)
	for c in _list.get_children():
		_list.remove_child(c)
		c.queue_free()
	_rebuild_rows()
	_list.visible = true


func _rebuild_rows() -> void:
	var all := Button.new()
	all.text = "تشغيل الكل"
	all.focus_mode = Control.FOCUS_NONE
	all.pressed.connect(func() -> void:
		restore_all()
		_rebuild())
	_list.add_child(all)

	_title("عام")
	_row("g:3d", "الرسم ثلاثي الأبعاد كامل", _off_3d)
	_row("g:ui", "الواجهة كاملة (عدا عداد الأداء)", _off_all_ui)
	_row("g:shadows", "كل الظلال", func() -> void: _off_lights("g:shadows", true))
	_row("g:lights", "الأضواء الموضعية", func() -> void: _off_lights("g:lights", false))
	_row("g:phys", "محرك الفيزياء (كل شيء يتجمد)", _off_physics)
	_row("g:audio", "الصوت", _off_audio)

	_build_heavy_section()

	_title("عناصر الواجهة")
	for layer_node in _ui_layers(true):
		var l: CanvasLayer = layer_node
		_node_row(l, _label_of(l))
	var touch: Node = get_tree().get_first_node_in_group("touch_controls")
	if touch != null and touch.get_node_or_null("Minimap") != null:
		_node_row(touch.get_node("Minimap"), "الخريطة المصغّرة")

	var main: Node = _main()
	if main == null:
		return
	_title("أجزاء اللعبة")
	for c in main.get_children():
		if _can_kill(c):
			_node_row(c, String(c.name))
	var map: Node = main.get_node_or_null("Map")
	if map != null:
		_title("أجزاء الماب")
		for c in map.get_children():
			if _can_kill(c):
				_node_row(c, String(c.name))


func _title(text: String) -> void:
	var l := Label.new()
	l.text = "— %s —" % text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_list.add_child(l)


## One switch. ON = the thing works.
func _row(key: String, text: String, turn_off: Callable) -> void:
	var c := CheckButton.new()
	c.text = text
	c.focus_mode = Control.FOCUS_NONE
	c.custom_minimum_size = Vector2(0, 52)
	c.button_pressed = not _off.has(key)
	c.toggled.connect(func(on: bool) -> void:
		if on:
			_turn_on(key)
		elif not _off.has(key):
			turn_off.call())
	_list.add_child(c)


func _turn_on(key: String) -> void:
	if not _off.has(key):
		return
	(_off[key] as Callable).call()
	_off.erase(key)
	_keep.erase(key)


# ------------------------------------------------------------------ global switches
func _off_3d() -> void:
	var vp: Viewport = get_tree().root
	var was: bool = vp.disable_3d
	_keep["g:3d"] = func() -> void: vp.disable_3d = true
	_off["g:3d"] = func() -> void: vp.disable_3d = was
	vp.disable_3d = true


func _off_physics() -> void:
	PhysicsServer3D.set_active(false)
	_off["g:phys"] = func() -> void: PhysicsServer3D.set_active(true)


func _off_audio() -> void:
	var was: bool = AudioServer.is_bus_mute(0)
	AudioServer.set_bus_mute(0, true)
	_off["g:audio"] = func() -> void: AudioServer.set_bus_mute(0, was)


func _off_lights(key: String, shadows: bool) -> void:
	var changed: Array = []
	var apply := func() -> void:
		for n in get_tree().root.find_children("*", "Light3D", true, false):
			var light: Light3D = n
			if shadows and light.shadow_enabled:
				light.shadow_enabled = false
				changed.append(light)
			elif not shadows and not (light is DirectionalLight3D) and light.visible:
				light.visible = false
				changed.append(light)
	apply.call()
	_keep[key] = apply
	_off[key] = func() -> void:
		for light in changed:
			if is_instance_valid(light):
				if shadows:
					light.shadow_enabled = true
				else:
					light.visible = true


func _off_all_ui() -> void:
	var killed: Dictionary = {}   # node -> undo
	var apply := func() -> void:
		for l in _ui_layers(false):
			if not killed.has(l):
				killed[l] = _kill(l)
	apply.call()
	_keep["g:ui"] = apply
	_off["g:ui"] = func() -> void:
		for n in killed:
			(killed[n] as Callable).call()


# ------------------------------------------------------------------ one node
func _node_row(node: Node, text: String) -> void:
	var key: String = "n:%d" % node.get_instance_id()
	_row(key, text, func() -> void:
		if is_instance_valid(node):
			_off[key] = _kill(node))


## Turns a node off; two switches may hold the same node ("all UI" + its own), it comes back when both let go.
func _kill(node: Node) -> Callable:
	var id: int = node.get_instance_id()
	if _held.has(id):
		_held[id][0] += 1
	else:
		_held[id] = [1, _switch_off(node)]
	return func() -> void:
		if not _held.has(id):
			return
		_held[id][0] -= 1
		if _held[id][0] <= 0:
			(_held[id][1] as Callable).call()
			_held.erase(id)


## Hides the node AND stops its scripts. Returns the undo.
func _switch_off(node: Node) -> Callable:
	var mode: Node.ProcessMode = node.process_mode
	var had_visible: bool = "visible" in node
	var was_visible: bool = had_visible and bool(node.get("visible"))
	# the ground and walls stay solid, otherwise players fall out of the world
	var bodies: Array = node.find_children("*", "StaticBody3D", true, false)
	if node is StaticBody3D:
		bodies.append(node)
	var body_modes: Array = []
	for b in bodies:
		body_modes.append(b.disable_mode)
		b.disable_mode = CollisionObject3D.DISABLE_MODE_KEEP_ACTIVE
	node.process_mode = Node.PROCESS_MODE_DISABLED
	if had_visible:
		node.set("visible", false)
	var id: int = node.get_instance_id()
	return func() -> void:
		var n: Object = instance_from_id(id)
		if n == null:
			return
		n.set("process_mode", mode)
		if had_visible:
			n.set("visible", was_visible)
		for i in bodies.size():
			if is_instance_valid(bodies[i]):
				bodies[i].disable_mode = body_modes[i]


# ------------------------------------------------------------------ discovery
## Every on-screen layer except this one and the menus needed to get back (settings / pause).
func _ui_layers(include_meter: bool) -> Array:
	var out: Array = []
	var settings: Node = get_parent()
	var meter: Node = settings.get("_fps_layer") if settings != null else null
	for n in get_tree().root.find_children("*", "CanvasLayer", true, false):
		if n == self or n == settings or (n == meter and not include_meter):
			continue
		var path: String = _script_path(n)
		if path.contains("PauseMenu") or path.contains("Settings") or path.contains("Loading"):
			continue
		out.append(n)
	return out


func _script_path(n: Node) -> String:
	var s: Script = n.get_script()
	return s.resource_path if s != null else ""


func _label_of(n: CanvasLayer) -> String:
	var settings: Node = get_parent()
	if settings != null:
		if n == settings.get("_fps_layer"):
			return "عداد الأداء"
		if n == settings.get("_vignette_layer"):
			return "ظل أطراف الشاشة"
	if n.is_in_group("touch_controls"):
		return "أزرار اللمس"
	if n.is_in_group("cinematic_filter"):
		return "الفلتر السينمائي"
	var path: String = _script_path(n)
	return path.get_file().get_basename() if path != "" else String(n.name)


func _main() -> Node:
	var map: Node = get_tree().root.find_child("Map", true, false)
	return map.get_parent() if map != null else get_tree().current_scene


## Never offer the things that would break the room or this panel.
func _can_kill(n: Node) -> bool:
	if n == self or n.is_ancestor_of(self) or n is CanvasLayer:
		return false
	var path: String = _script_path(n)
	if path.contains("/net/") or path.contains("AdminState") or path.contains("FrameGovernor") or path.contains("Settings") or path.contains("PauseMenu"):
		return false
	return String(n.name) != "Map"


# ------------------------------------------------------------------ CPU-heavy systems (switch off one by one or all, with a measured cost)
func _build_heavy_section() -> void:
	_title("أنظمة تثقّل الـ CPU")
	_reindex()
	var measure := Button.new()
	measure.text = "قياس تكلفة كل نظام (CPU)"
	measure.focus_mode = Control.FOCUS_NONE
	measure.custom_minimum_size = Vector2(0, 52)
	measure.pressed.connect(func() -> void: _measure_all())
	_list.add_child(measure)
	var all_off := Button.new()
	all_off.text = "إطفاء كل الأنظمة الثقيلة"
	all_off.focus_mode = Control.FOCUS_NONE
	all_off.custom_minimum_size = Vector2(0, 52)
	all_off.pressed.connect(func() -> void:
		for it in _heavy_present():
			if not _off.has(String(it[0])):
				_off_heavy(String(it[0]), it[2] as Array)
		for t in HEAVY_TYPES:
			if not _off.has(String(t[0])):
				_off_props(String(t[0]), t[2] as Array, String(t[3]), t[4])
		_rebuild())
	_list.add_child(all_off)
	_status = Label.new()
	_status.text = "التكلفة = زمن الفريم (سكربتات + فيزياء + رسم CPU) وهي شغالة ناقص وهي مطفية"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.custom_minimum_size = Vector2(480, 0)
	_list.add_child(_status)
	var rows: Array = _heavy_present()
	for t in HEAVY_TYPES:
		rows.append([t[0], t[1], t[2], 0, t])
	rows.sort_custom(func(x: Array, y: Array) -> bool:
		return float(_cost.get(String(x[0]), -1.0)) > float(_cost.get(String(y[0]), -1.0)))
	for it in rows:
		var key: String = String(it[0])
		var text: String = String(it[1])
		var cnt: int = int(it[3])
		if cnt > 1:
			text += "  ×%d" % cnt
		if _cost.has(key):
			var ms: float = float(_cost[key])
			text += "   —   " + ("≈ %.1f ms" % ms if ms >= 0.25 else "≈ 0")
		if key.begins_with("p:"):
			var t: Array = it[4]
			_row(key, text, func() -> void: _off_props(key, t[2] as Array, String(t[3]), t[4]))
		else:
			var scripts: Array = it[2]
			_row(key, text, func() -> void: _off_heavy(key, scripts))


func _has_heavy_off() -> bool:
	for k in _off.keys():
		if String(k).begins_with("h:"):
			return true
	return false


## One walk over the whole scene: script file name -> nodes. Base scripts count too (a node of class Car answers to "CarBoarding").
func _reindex(force: bool = false) -> void:
	if not force and float(Time.get_ticks_msec()) / 1000.0 - _index_t < INDEX_MAX_AGE:
		return   # a fresh index is reused (opening the panel / toggling a row no longer walks the whole scene every time)
	_index.clear()
	for n in get_tree().root.find_children("*", "", true, false):
		var sc: Script = n.get_script() as Script
		if sc == null:
			continue
		var names: Array = _chain_cache.get(sc, [])
		if not _chain_cache.has(sc):
			var cur: Script = sc
			var guard: int = 0
			while cur != null and guard < 14:
				guard += 1
				var base: String = cur.resource_path.get_file().get_basename()
				if base != "":
					names.append(base)
				cur = cur.get_base_script()
			_chain_cache[sc] = names
		for base in names:
			if not _index.has(base):
				_index[base] = []
			(_index[base] as Array).append(n)
	_index_t = float(Time.get_ticks_msec()) / 1000.0


## [key, label, scripts, how many nodes] of the HEAVY entries that exist in the running scene.
func _heavy_present() -> Array:
	var out: Array = []
	for h in HEAVY:
		var n: int = _heavy_nodes(h[2] as Array).size()
		if n > 0:
			out.append([h[0], h[1], h[2], n])
	return out


func _heavy_nodes(scripts: Array) -> Array:
	var out: Array = []
	var seen: Dictionary = {}
	var player: Node = get_tree().get_first_node_in_group("player")
	for sname in scripts:
		for n in (_index.get(String(sname), []) as Array):
			if seen.has(n) or not is_instance_valid(n):
				continue
			seen[n] = true
			if _can_stop(n as Node, player):
				out.append(n)
	return out


## Never stop this panel, the network, the admin state, the frame governor, the menus, or anything that holds the player / this panel.
func _can_stop(n: Node, player: Node) -> bool:
	if n == self or n.is_ancestor_of(self) or not n.is_inside_tree():
		return false
	if player != null and (n == player or n.is_ancestor_of(player)):
		return false
	var path: String = _script_path(n)
	if path.contains("/net/") or path.contains("AdminState") or path.contains("FrameGovernor") or path.contains("Settings") or path.contains("PauseMenu"):
		return false
	return true


func _off_heavy(key: String, scripts: Array) -> void:
	var stopped: Dictionary = {}   # node -> undo
	var apply := func() -> void:
		for n in _heavy_nodes(scripts):
			if not stopped.has(n):
				stopped[n] = _stop(n)
	apply.call()
	_keep[key] = apply
	_off[key] = func() -> void:
		for n in stopped:
			(stopped[n] as Callable).call()


func _off_props(key: String, classes: Array, prop: String, off_value: Variant) -> void:
	var saved: Dictionary = {}   # node -> old value
	var apply := func() -> void:
		for cls in classes:
			for n in get_tree().root.find_children("*", String(cls), true, false):
				if n == self or n.is_ancestor_of(self) or saved.has(n) or not (prop in n):
					continue
				saved[n] = n.get(prop)
				n.set(prop, off_value)
	apply.call()
	_keep[key] = apply
	_off[key] = func() -> void:
		for n in saved:
			if is_instance_valid(n):
				n.set(prop, saved[n])


## Stops the scripts of a node (and its children) without hiding it. Two switches may hold the same node: it runs again when both let go.
func _stop(node: Node) -> Callable:
	var id: int = node.get_instance_id()
	if _held_s.has(id):
		_held_s[id][0] += 1
	else:
		_held_s[id] = [1, _stop_now(node)]
	return func() -> void:
		if not _held_s.has(id):
			return
		_held_s[id][0] -= 1
		if _held_s[id][0] <= 0:
			(_held_s[id][1] as Callable).call()
			_held_s.erase(id)


func _stop_now(node: Node) -> Callable:
	var id: int = node.get_instance_id()
	var mode: Node.ProcessMode = node.process_mode
	node.process_mode = Node.PROCESS_MODE_DISABLED
	var vps: Array = []   # an extra camera (mirrors) must not keep rendering either
	for v in node.find_children("*", "SubViewport", true, false):
		vps.append([v, (v as SubViewport).render_target_update_mode])
		(v as SubViewport).render_target_update_mode = SubViewport.UPDATE_DISABLED
	return func() -> void:
		var n: Object = instance_from_id(id)
		if n == null:
			return
		n.set("process_mode", mode)
		for e in vps:
			if is_instance_valid(e[0]):
				(e[0] as SubViewport).render_target_update_mode = e[1]


# ------------------------------------------------------------------ measuring
func _set_status(text: String) -> void:
	if _status != null and is_instance_valid(_status):
		_status.text = text


## Average CPU time of a frame in ms: scripts + physics every frame, render CPU every 6th frame (reading it every frame stalls the renderer).
func _sample(frames: int) -> float:
	var rid: RID = get_tree().root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	var work: float = 0.0
	var rsum: float = 0.0
	var rn: int = 0
	for f in frames:
		await get_tree().process_frame
		work += (Performance.get_monitor(Performance.TIME_PROCESS) + Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)) * 1000.0
		if f % 6 == 0:
			rsum += RenderingServer.viewport_get_measured_render_time_cpu(rid)
			rn += 1
	return work / float(maxi(frames, 1)) + rsum / float(maxi(rn, 1))


func _wait_frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


## Turns every system off for ~2 s, one after the other, and records how much CPU time the frame loses. Stand still, or drive, the way you want it measured.
func _measure_all() -> void:
	if _measuring:
		return
	_measuring = true
	_reindex(true)
	var items: Array = _heavy_present()
	for t in HEAVY_TYPES:
		items.append([t[0], t[1], t[2], 0, t])
	_set_status("قياس: الوضع الحالي…")
	var base: float = await _sample(90)
	var i: int = 0
	for it in items:
		if not visible or not _panel.visible:
			break
		i += 1
		var key: String = String(it[0])
		if _off.has(key):
			continue
		_set_status("قياس %d/%d: %s" % [i, items.size(), String(it[1])])
		if key.begins_with("p:"):
			var t: Array = it[4]
			_off_props(key, t[2] as Array, String(t[3]), t[4])
		else:
			_off_heavy(key, it[2] as Array)
		await _wait_frames(20)
		var off_ms: float = await _sample(90)
		_turn_on(key)
		await _wait_frames(15)
		_cost[key] = maxf(base - off_ms, 0.0)
		if i % 5 == 0:
			base = await _sample(60)   # follow slow drift of the baseline
	_measuring = false
	if visible and _panel.visible:
		_rebuild()
		_set_status("تم القياس: مرتّبة من الأثقل. الأرقام تقريبية (±0.5 ms)")
