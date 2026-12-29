extends "res://world/perf/PerfReport.gd"


func _texture_audit() -> PackedStringArray:
	var o: PackedStringArray = PackedStringArray()
	o.append("---- فحص ضغط التكستر (RGBA8/RGB8 = غير مضغوط، ASTC/ETC2/DXT = مضغوط) ----")
	var names: PackedStringArray = ClassDB.class_get_enum_constants("Image", "Format")
	for path in AUDIT_TEXTURES:
		if not ResourceLoader.exists(path):
			o.append("%s : غير موجود/غير مستورد" % path.get_file())
			continue
		var t: Resource = ResourceTrace.load_res(path)
		if t is Texture2D:
			var img: Image = (t as Texture2D).get_image()
			var f: int = img.get_format() if img != null else -1
			var fname: String = names[f] if f >= 0 and f < names.size() else str(f)
			o.append("%s : %s | %s | %dx%d | mipmaps=%s" % [path.get_file(), t.get_class(), fname, (t as Texture2D).get_width(), (t as Texture2D).get_height(), str(img.has_mipmaps()) if img != null else "?"])
	return o


func is_testing() -> bool:
	return _iso_running


# ---- undo helpers

func _put(o: Object, prop: String, v: Variant) -> void:
	if o == null or not is_instance_valid(o):
		return
	_u.append([o, prop, o.get(prop)])
	o.set(prop, v)


func _on_undo(c: Callable) -> void:
	_u.append([null, "", c])


func _undo_all() -> void:
	for i in range(_u.size() - 1, -1, -1):
		var e: Array = _u[i]
		if e[0] == null:
			(e[2] as Callable).call()
		elif is_instance_valid(e[0]):
			(e[0] as Object).set(String(e[1]), e[2])
	_u.clear()


func _is_protected(n: Node) -> bool:
	var p: Node = n
	while p != null:
		if p == self or _protect.has(p):
			return true
		p = p.get_parent()
	return false


func _all(cls: String) -> Array[Node]:
	var out: Array[Node] = []
	for n in get_tree().root.find_children("*", cls, true, false):
		if not _is_protected(n):
			out.append(n)
	return out


func _ar(n: Node) -> String:
	var a: String = String(AR_NAMES.get(String(n.name), ""))
	return "%s (%s)" % [String(n.name), a] if a != "" else String(n.name)


func _force_uncapped() -> void:
	# بدون سقف FPS وبدون vsync: وإلا الإطار يثبت على السقف ويختفي الفرق
	Engine.max_fps = 0
	# Android/Vulkan (Mali) has no V-Sync "Disabled": every request made the driver rebuild the swap chain and warn (191x per scan, one per
	# test); GameSettings already asks for MAILBOX there, which does not snap the frame time. So: never on Android, and only on a real change.
	if OS.get_name() != "Android" and DisplayServer.window_get_vsync_mode() != DisplayServer.VSYNC_DISABLED:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)


# ---- the "literal vanish": hides, stops processing and removes every collision shape under a node

## Returns {"n": nodes touched, "coll": collision objects removed}.
func _vanish(n: Node) -> Dictionary:
	# the test list is built once and runs for minutes: a node (a spawn point, a destroyed crate, a car part...) can be freed in the
	# meantime. The lambda then passes null: skip that test (it is reported as "no elements") instead of crashing.
	if n == null or not is_instance_valid(n) or not n.is_inside_tree():
		return {"n": 0, "coll": 0}
	var all: Array[Node] = n.find_children("*", "", true, false)
	all.push_front(n)
	var covered: Dictionary = {}
	var cnt: int = 0
	var coll: int = 0
	for x in all:
		cnt += 1
		if x == n or x.process_mode != Node.PROCESS_MODE_INHERIT:
			_put(x, "process_mode", Node.PROCESS_MODE_DISABLED)
		var p: Node = x.get_parent()
		if p != null and covered.has(p):
			covered[x] = true
		elif "visible" in x:
			_put(x, "visible", false)
			covered[x] = true
		if x is VisualInstance3D:
			_put(x, "layers", 0)   # the culler (PerformanceManager) re-shows meshes by `visible`: layers=0 keeps them gone
		if x is CollisionObject3D:
			coll += 1
			_put(x, "collision_layer", 0)
			_put(x, "collision_mask", 0)
		elif x is CollisionShape3D or x is CollisionPolygon3D:
			_put(x, "disabled", true)
		if x is RigidBody3D:
			_put(x, "freeze", true)
		elif x is GPUParticles3D or x is CPUParticles3D:
			_put(x, "emitting", false)
		elif x is RayCast3D or x is ShapeCast3D:
			_put(x, "enabled", false)
		elif x is AudioStreamPlayer or x is AudioStreamPlayer2D or x is AudioStreamPlayer3D:
			_put(x, "stream_paused", true)
		elif x is SubViewport:
			_put(x, "render_target_update_mode", SubViewport.UPDATE_DISABLED)
		elif x is WorldEnvironment:
			_put(x, "environment", null)
			_put(x, "camera_attributes", null)
	return {"n": cnt, "coll": coll}


# ---- collisions off => bodies would fall into the void: freeze them (and put them back afterwards)

func _pin_begin() -> void:
	_pin_nodes.clear()
	for cls in ["CharacterBody3D", "RigidBody3D"]:
		for b in _all(cls):
			if b is RigidBody3D:
				_put(b, "freeze", true)
			_pin_nodes.append([b, (b as Node3D).global_transform])
	_pin_pl = get_tree().get_first_node_in_group("player") as Node3D
	if _pin_pl != null:
		_pin_pl_t = _pin_pl.global_transform


func _pin_step() -> void:
	if _pin_pl != null and is_instance_valid(_pin_pl):
		_pin_pl.global_transform = _pin_pl_t
		if "velocity" in _pin_pl:
			_pin_pl.set("velocity", Vector3.ZERO)


func _pin_end() -> void:
	for e in _pin_nodes:
		if is_instance_valid(e[0]):
			var nd: Node3D = e[0] as Node3D
			nd.global_transform = e[1]
			if "velocity" in nd:
				nd.set("velocity", Vector3.ZERO)
			if "linear_velocity" in nd:
				nd.set("linear_velocity", Vector3.ZERO)
				nd.set("angular_velocity", Vector3.ZERO)
	_pin_nodes.clear()
	_pin_pl = null


# ---- by-type tests

func _t_hide(classes: Array, also_layers: bool = true) -> Dictionary:
	var cnt: int = 0
	for cls in classes:
		for x in _all(String(cls)):
			_put(x, "visible", false)
			if also_layers and x is VisualInstance3D:
				_put(x, "layers", 0)
			cnt += 1
	return {"n": cnt, "coll": 0}


## Hides every forest MultiMesh whose "veg_kind" tag starts with `prefix` (tags are set in ForestScatter._spawn_multimesh). Only for this test.
func _t_hide_veg(prefix: String) -> Dictionary:
	var cnt: int = 0
	for x in _all("MultiMeshInstance3D"):
		if x.has_meta("veg_kind") and String(x.get_meta("veg_kind")).begins_with(prefix):
			_put(x, "visible", false)
			if x is VisualInstance3D:
				_put(x, "layers", 0)
			cnt += 1
	return {"n": cnt, "coll": 0}


func _t_props(classes: Array, props: Dictionary) -> Dictionary:
	var cnt: int = 0
	for cls in classes:
		for x in _all(String(cls)):
			var touched: bool = false
			for k in props.keys():
				if String(k) in x:
					_put(x, String(k), props[k])
					touched = true
			if touched:
				cnt += 1
	return {"n": cnt, "coll": 0}


func _t_all_collision() -> Dictionary:
	var cnt: int = 0
	for x in _all("CollisionObject3D"):
		_put(x, "collision_layer", 0)
		_put(x, "collision_mask", 0)
		cnt += 1
	for x in _all("CollisionShape3D"):
		_put(x, "disabled", true)
	for x in _all("CollisionPolygon3D"):
		_put(x, "disabled", true)
	return {"n": cnt, "coll": cnt}


func _t_physics_off() -> Dictionary:
	PhysicsServer3D.set_active(false)
	_on_undo(func() -> void: PhysicsServer3D.set_active(true))
	return {"n": 1, "coll": 0}


func _t_physics_hz(hz: int) -> Dictionary:
	var old: int = Engine.physics_ticks_per_second
	Engine.physics_ticks_per_second = hz
	_on_undo(func() -> void: Engine.physics_ticks_per_second = old)
	return {"n": 1, "coll": 0}


func _t_canvas_layers() -> Dictionary:
	var cnt: int = 0
	for x in _all("CanvasLayer"):
		if bool(x.get("visible")):
			_put(x, "visible", false)
			cnt += 1
	return {"n": cnt, "coll": 0}


func _t_simple_materials() -> Dictionary:
	var simple: StandardMaterial3D = StandardMaterial3D.new()
	simple.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	simple.albedo_color = Color(0.5, 0.5, 0.5)
	var cnt: int = 0
	for g in _all("GeometryInstance3D"):
		if (g as GeometryInstance3D).is_visible_in_tree():
			_put(g, "material_override", simple)
			cnt += 1
	return {"n": cnt, "coll": 0}


func _t_no_cast_shadow() -> Dictionary:
	var cnt: int = 0
	for g in _all("GeometryInstance3D"):
		if int(g.get("cast_shadow")) != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			_put(g, "cast_shadow", GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
			cnt += 1
	return {"n": cnt, "coll": 0}


func _mat_kind(m: Material) -> int:   # 0 opaque, 1 cutout (scissor/hash/discard), 2 blended (real transparency)
	if m is BaseMaterial3D:
		var t: int = int((m as BaseMaterial3D).transparency)
		if t == BaseMaterial3D.TRANSPARENCY_ALPHA or t == BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS:
			return 2
		if t == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR or t == BaseMaterial3D.TRANSPARENCY_ALPHA_HASH:
			return 1
		return 0
	if m is ShaderMaterial:
		var sh: Shader = (m as ShaderMaterial).shader
		if sh != null:
			var code: String = sh.code
			if code.contains("blend_mix") or code.contains("blend_add") or code.contains("blend_mul") or code.contains("blend_sub") or code.contains("blend_premul_alpha"):
				return 2
			if code.contains("ALPHA_SCISSOR_THRESHOLD") or code.contains("ALPHA_HASH_SCALE"):
				return 1
			if code.contains("ALPHA =") or code.contains("ALPHA="):
				return 2
			if code.contains("discard"):
				return 1
	return 0


func _mats_of(g: GeometryInstance3D) -> Array[Material]:
	var out: Array[Material] = []
	if g.material_override != null:
		out.append(g.material_override)
		return out
	if g is MeshInstance3D:
		var mi: MeshInstance3D = g as MeshInstance3D
		if mi.mesh != null:
			for i in range(mi.mesh.get_surface_count()):
				var m: Material = mi.get_active_material(i)
				if m != null:
					out.append(m)
	elif g is MultiMeshInstance3D:
		var mm: MultiMesh = (g as MultiMeshInstance3D).multimesh
		if mm != null and mm.mesh != null:
			for i in range(mm.mesh.get_surface_count()):
				var m2: Material = mm.mesh.surface_get_material(i)
				if m2 != null:
					out.append(m2)
	return out


func _t_by_material_kind(kind: int) -> Dictionary:
	if _cls_cache.is_empty():
		var blend: Array = []
		var cutout: Array = []
		for g in _all("GeometryInstance3D"):
			var k: int = 0
			for m in _mats_of(g as GeometryInstance3D):
				k = maxi(k, _mat_kind(m))
			if k == 2:
				blend.append(g)
			elif k == 1:
				cutout.append(g)
		_cls_cache = {2: blend, 1: cutout}
	var cnt: int = 0
	for g in (_cls_cache[kind] as Array):
		if is_instance_valid(g):
			_put(g, "visible", false)
			_put(g, "layers", 0)
			cnt += 1
	return {"n": cnt, "coll": 0}


# ---- environment / viewport / renderer tests

func _t_env(props: Dictionary) -> Dictionary:
	var envs: Array[Environment] = []
	for w in _all("WorldEnvironment"):
		var e: Environment = (w as WorldEnvironment).environment
		if e != null and not envs.has(e):
			envs.append(e)
	for e in envs:
		for k in props.keys():
			if String(k) in e:
				_put(e, String(k), props[k])
	return {"n": envs.size(), "coll": 0}


func _t_vp(props: Dictionary) -> Dictionary:
	var vp: Viewport = get_viewport()
	var cnt: int = 0
	for k in props.keys():
		if String(k) in vp:
			_put(vp, String(k), props[k])
			cnt += 1
	return {"n": cnt, "coll": 0}


func _t_shadow_atlas(sz: int) -> Dictionary:
	RenderingServer.directional_shadow_atlas_set_size(sz, true)
	_on_undo(func() -> void: GS.apply_graphics(get_tree()))
	return {"n": 1, "coll": 0}


func _t_hard_shadows() -> Dictionary:
	RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_HARD)
	RenderingServer.positional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_HARD)
	_on_undo(func() -> void: GS.apply_graphics(get_tree()))
	return {"n": 1, "coll": 0}


func _t_nothing() -> Dictionary:
	return {"n": -1, "coll": 0}
