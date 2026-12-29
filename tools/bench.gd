extends SceneTree
## Headless-ish benchmark: loads main.tscn + the forest map the way MenuGame does, then samples render stats.
## run: godot --path . --script res://tools/bench.gd   (needs a renderer; software Vulkan is fine for counts)
var main: Node
var t0: int
var phase: int = 0
var frames: int = 0
var samples: Array = []

func _initialize() -> void:
	t0 = Time.get_ticks_msec()
	var packed: PackedScene = load("res://main.tscn")
	main = packed.instantiate()
	root.add_child(main)
	current_scene = main
	print("BENCH main loaded ms=", Time.get_ticks_msec() - t0)

func _process(_d: float) -> bool:
	frames += 1
	if phase == 0 and frames == 5:
		var t1 := Time.get_ticks_msec()
		var old: Node = main.get_node_or_null("Map")
		if old != null:
			old.free()
		var m: Node = (load(OS.get_environment("BENCH_MAP") if OS.get_environment("BENCH_MAP") != "" else "res://world/maps/Rival_Terrain.tscn") as PackedScene).instantiate()
		m.name = "Map"
		main.add_child(m)
		print("BENCH map instantiate ms=", Time.get_ticks_msec() - t1, " nodes=", Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
		phase = 1
		frames = 0
	elif phase == 1 and frames >= 20 and not _map_done():
		return false   # the map builds itself over many frames now: wait for it
	elif phase == 1 and frames >= 20:
		var menu: Node = main.get_node_or_null("MainMenu")
		if menu != null and menu.has_method("_start_game"):
			menu.call("_start_game")
		phase = 2
		frames = 0
	elif phase == 2 and frames in [60, 70, 80]:
		samples.append(_snap())
	elif phase == 2 and frames == 90:
		_report()
		_ablate_begin()
		phase = 3
		frames = 0
	elif phase == 3:
		return _ablate_step()
	return false

# ---- ablation: script cost per system (process + physics_process of the node switched off, one at a time)
var _targets: Array = []
var _ti: int = -1
var _acc: float = 0.0
var _n: int = 0
var _base: float = 0.0
var _results: Array = []
var _saved: Dictionary = {}
const WARM := 10
const MEAS := 60
var _buf: Array = []
var _first: bool = true

func _ablate_begin() -> void:
	for c in main.get_children():
		if not (c is CanvasLayer):
			_targets.append(c)
	var map: Node = main.get_node_or_null("Map")
	if map != null:
		for c in map.get_children():
			if c.get_script() != null:
				_targets.append(c)

func _cost() -> float:
	return (Performance.get_monitor(Performance.TIME_PROCESS) + Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)) * 1000.0

func _set_sub(n: Node, on: bool) -> void:
	var stack: Array = [n]
	while not stack.is_empty():
		var x: Node = stack.pop_back()
		if on:
			if _saved.has(x.get_instance_id()):
				var st: Array = _saved[x.get_instance_id()]
				x.set_process(st[0])
				x.set_physics_process(st[1])
		else:
			_saved[x.get_instance_id()] = [x.is_processing(), x.is_physics_processing()]
			x.set_process(false)
			x.set_physics_process(false)
		for c in x.get_children():
			stack.append(c)

func _ablate_step() -> bool:
	if _first and frames < 250:
		return false   # let the one-time build work finish
	_first = false
	if frames <= WARM and _ti >= 0:
		return false
	_buf.append(_cost())
	if _buf.size() < MEAS:
		return false
	_buf.sort()
	var avg: float = float(_buf[_buf.size() / 2])   # median: immune to one-off spikes
	_buf.clear()
	if _ti == -1:
		_base = avg
		print("BENCH ABL baseline_ms=", snappedf(_base, 0.01))
	else:
		var t: Node = _targets[_ti]
		if is_instance_valid(t):
			_results.append([_base - avg, str(t.name) + " (" + str(t.get_script().resource_path if t.get_script() != null else "-") + ")"])
			_set_sub(t, true)
	_ti += 1
	frames = 0
	if _ti >= _targets.size():
		_results.sort_custom(func(a, b): return a[0] > b[0])
		for r in _results.slice(0, 25):
			print("BENCH ABL ", snappedf(r[0], 0.01), " ms  ", r[1])
		return true
	while _ti < _targets.size() and not is_instance_valid(_targets[_ti]):
		_ti += 1
	if _ti >= _targets.size():
		return true
	_set_sub(_targets[_ti], false)
	return false

func _map_done() -> bool:
	var m: Node = main.get_node_or_null("Map")
	if m == null:
		return true
	if m.has_signal("map_ready") and not bool(m.get("map_is_ready")):
		return false
	var v: Node = m.get_node_or_null("Vegetation")
	if v != null and v.has_signal("built") and not bool(v.get("is_built")):
		return false
	return true


func _snap() -> Dictionary:
	return {
		"draw": Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		"tri": Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME),
		"objs": Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME),
		"script_ms": Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
		"phys_ms": Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0,
		"nodes": Performance.get_monitor(Performance.OBJECT_NODE_COUNT),
		"vram_mb": Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0,
		"fps": Performance.get_monitor(Performance.TIME_FPS),
	}

func _report() -> void:
	var avg := {}
	for k in samples[0].keys():
		var s := 0.0
		for d in samples:
			s += float(d[k])
		avg[k] = snappedf(s / samples.size(), 0.1)
	print("BENCH RESULT ", JSON.stringify(avg))
	# census of what is in the map
	var cnt := {"MeshInstance3D": 0, "MultiMeshInstance3D": 0, "mm_instances": 0, "Light": 0, "shadow_casters": 0, "Label3D": 0, "GPUParticles3D": 0, "CPUParticles3D": 0, "ReflectionProbe": 0, "Decal": 0, "SubViewport": 0, "StaticBody3D": 0, "Area3D": 0, "RigidBody3D": 0, "CharacterBody3D": 0, "Timer": 0, "AnimationPlayer": 0}
	var by_script := {}
	var stack: Array = [main]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		for k in ["MeshInstance3D", "MultiMeshInstance3D", "Label3D", "GPUParticles3D", "CPUParticles3D", "ReflectionProbe", "Decal", "SubViewport", "StaticBody3D", "Area3D", "RigidBody3D", "CharacterBody3D", "Timer", "AnimationPlayer"]:
			if n.is_class(k):
				cnt[k] += 1
		if n is MultiMeshInstance3D and (n as MultiMeshInstance3D).multimesh != null:
			cnt["mm_instances"] += (n as MultiMeshInstance3D).multimesh.instance_count
		if n is Light3D:
			cnt["Light"] += 1
		if n is GeometryInstance3D and (n as GeometryInstance3D).cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			cnt["shadow_casters"] += 1
		if n.get_script() != null and n.process_mode != Node.PROCESS_MODE_DISABLED and (n.is_processing() or n.is_physics_processing()):
			var p: String = str(n.get_script().resource_path)
			by_script[p] = int(by_script.get(p, 0)) + 1
	print("BENCH CENSUS ", JSON.stringify(cnt))
	var keys: Array = by_script.keys()
	keys.sort_custom(func(a, b): return by_script[a] > by_script[b])
	for i in mini(15, keys.size()):
		print("BENCH PROC ", by_script[keys[i]], " x ", keys[i])
