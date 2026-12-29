class_name SystemSwitches
extends RefCounted
## Pause-menu switches: 10 game systems that can each be turned OFF completely and ON again (ui/PauseMenu.gd, page "الأنظمة").
## OFF = the system's nodes stop processing, are hidden, lose their collision layers and stop their sounds, as if they were never added.
## ON  = every saved property is put back exactly as it was. Nothing is freed, so nothing is lost. All switches start ON each session.

const SYSTEMS: Array = [
	["physics", "الفيزياء"],
	["npc", "المشاة (NPC)"],
	["traffic", "سيارات المرور"],
	["police", "الشرطة"],
	["weather", "الطقس"],
	["daynight", "الليل والنهار"],
	["sea", "البحر والمياه"],
	["aircraft", "الطائرات والدرون"],
	["fx", "الجزيئات والتأثيرات"],
	["lights", "الأضواء والظلال"],
]

static var _off: Dictionary = {}   # id -> Array of saved entries
static var _watch_connected: bool = false
static var _tree: SceneTree = null


static func is_on(id: String) -> bool:
	return not _off.has(id)


static func reset_all() -> void:
	for s in SYSTEMS:
		if _off.has(String(s[0])):
			set_on(String(s[0]), true)


static func set_on(id: String, on: bool, tree: SceneTree = null) -> void:
	if tree != null:
		_tree = tree
	if _tree == null:
		return
	if on:
		if not _off.has(id):
			return
		_restore(id)
		_off.erase(id)
	else:
		if _off.has(id):
			return
		var saved: Array = []
		_off[id] = saved
		_disable(id, saved)
	_sync_watch()


# ───────────── collect ─────────────

static func _by_group(groups: Array) -> Array[Node]:
	var out: Array[Node] = []
	for g in groups:
		for n in _tree.get_nodes_in_group(String(g)):
			out.append(n)
	return out


static func _by_class(cls: String) -> Array[Node]:
	var out: Array[Node] = []
	for n in _tree.root.find_children("*", cls, true, false):
		out.append(n)
	return out


static func _by_name(names: Array) -> Array[Node]:
	var out: Array[Node] = []
	for nm in names:
		for n in _tree.root.find_children(String(nm), "", true, false):
			out.append(n)
	return out


static func _disable(id: String, saved: Array) -> void:
	var seen: Dictionary = {}
	match id:
		"physics":
			PhysicsServer3D.set_active(false)
			for n in _by_class("RigidBody3D"):
				_hide_tree(n, saved, seen)
		"npc":
			for n in _by_group(["npc_manager", "npc", "npc_corpse"]):
				_hide_tree(n, saved, seen)
		"traffic":
			for n in _by_group(["traffic_manager", "traffic_cars"]):
				_hide_tree(n, saved, seen)
		"police":
			for n in _by_group(["wanted_system", "police", "police_cars", "police_corpse"]):
				_hide_tree(n, saved, seen)
		"weather":
			for n in _by_group(["weather_controller"]):
				_hide_tree(n, saved, seen)
			for g in ["weather_rain", "weather_snow", "weather_wet"]:
				saved.append(["gsp", g, RenderingServer.global_shader_parameter_get(g)])
				RenderingServer.global_shader_parameter_set(g, 0.0)
		"daynight":
			for n in _by_group(["day_night"]):
				_hide_tree(n, saved, seen)
		"sea":
			for n in _by_name(["SeaController", "WaterEffects", "Sea", "Buoys"]):
				_hide_tree(n, saved, seen)
		"aircraft":
			for n in _by_group(["helicopter_system", "drone_system", "helicopters", "heli_puppets"]):
				_hide_tree(n, saved, seen)
		"fx":
			for n in _by_class("CPUParticles3D") + _by_class("GPUParticles3D"):
				_hide_particles(n, saved)
		"lights":
			for n in _by_class("Light3D"):
				_hide_light(n, saved)


static func _hide_particles(n: Node, saved: Array) -> void:
	saved.append(["emit", n, bool(n.get("emitting"))])
	saved.append(["vis", n, (n as Node3D).visible])
	n.set("emitting", false)
	(n as Node3D).visible = false


static func _hide_light(n: Node, saved: Array) -> void:
	if n is DirectionalLight3D:
		saved.append(["shadow", n, (n as Light3D).shadow_enabled])
		(n as Light3D).shadow_enabled = false
	else:
		saved.append(["vis", n, (n as Node3D).visible])
		(n as Node3D).visible = false


## Turns one subtree off: no processing, hidden (the top-most visual hides its children too), no collision, sounds paused, particles stopped.
static func _hide_tree(n: Node, saved: Array, seen: Dictionary, hidden_above: bool = false) -> void:
	var id: int = n.get_instance_id()
	if seen.has(id) or not is_instance_valid(n):
		return
	seen[id] = true
	if not hidden_above or n.process_mode != Node.PROCESS_MODE_INHERIT:
		saved.append(["pm", n, n.process_mode])
		n.process_mode = Node.PROCESS_MODE_DISABLED
	var hide_here: bool = hidden_above
	if not hidden_above and (n is Node3D or n is CanvasItem):
		saved.append(["vis", n, bool(n.get("visible"))])
		n.set("visible", false)
		hide_here = true
	if n is CollisionObject3D:
		var co := n as CollisionObject3D
		saved.append(["col", n, co.collision_layer, co.collision_mask])
		co.collision_layer = 0
		co.collision_mask = 0
	if n is AudioStreamPlayer or n is AudioStreamPlayer3D or n is AudioStreamPlayer2D:
		saved.append(["aud", n, bool(n.get("stream_paused"))])
		n.set("stream_paused", true)
	if n is CPUParticles3D or n is GPUParticles3D:
		saved.append(["emit", n, bool(n.get("emitting"))])
		n.set("emitting", false)
	for c in n.get_children():
		_hide_tree(c, saved, seen, hide_here)


static func _restore(id: String) -> void:
	if id == "physics":
		PhysicsServer3D.set_active(true)
	var saved: Array = _off[id]
	for i in range(saved.size() - 1, -1, -1):
		var e: Array = saved[i]
		var kind: String = String(e[0])
		if kind == "gsp":
			RenderingServer.global_shader_parameter_set(String(e[1]), e[2])
			continue
		if not is_instance_valid(e[1]):
			continue
		var n: Node = e[1] as Node
		match kind:
			"pm":
				n.process_mode = e[2] as Node.ProcessMode
			"vis":
				n.set("visible", bool(e[2]))
			"col":
				(n as CollisionObject3D).collision_layer = int(e[2])
				(n as CollisionObject3D).collision_mask = int(e[3])
			"aud":
				n.set("stream_paused", bool(e[2]))
			"emit":
				n.set("emitting", bool(e[2]))
			"shadow":
				(n as Light3D).shadow_enabled = bool(e[2])


# ───────────── things born while a switch is off (an explosion spark, a new lamp) stay off too ─────────────

static func _sync_watch() -> void:
	var need: bool = _off.has("fx") or _off.has("lights")
	if need and not _watch_connected and _tree != null:
		_tree.node_added.connect(_on_node_added)
		_watch_connected = true
	elif not need and _watch_connected and _tree != null:
		_tree.node_added.disconnect(_on_node_added)
		_watch_connected = false


static func _on_node_added(n: Node) -> void:
	if _off.has("fx") and (n is CPUParticles3D or n is GPUParticles3D):
		(n as Node3D).visible = false
		n.set("emitting", false)
	elif _off.has("lights") and n is Light3D and not (n is DirectionalLight3D):
		(n as Node3D).visible = false
