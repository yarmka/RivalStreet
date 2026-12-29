extends SceneTree
## Steady-state script cost per system (ms/frame). Waits for background loading to finish, baseline before+after.
var main: Node
var frames := 0
var phase := 0
var targets: Array = []
var ti := -1
var acc := 0.0
var n := 0
var base_a := 0.0
var res: Array = []
var saved := {}
const WARM := 15
const MEAS := 90
func _initialize() -> void:
	main = (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(main); current_scene = main
func _cost() -> float:
	return (Performance.get_monitor(Performance.TIME_PROCESS) + Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)) * 1000.0
func _set_sub(nd: Node, on: bool) -> void:
	var st := [nd]
	while not st.is_empty():
		var x: Node = st.pop_back()
		if on:
			if saved.has(x.get_instance_id()):
				var s: Array = saved[x.get_instance_id()]
				x.set_process(s[0]); x.set_physics_process(s[1])
		else:
			saved[x.get_instance_id()] = [x.is_processing(), x.is_physics_processing()]
			x.set_process(false); x.set_physics_process(false)
		for c in x.get_children(): st.append(c)
func _process(_d: float) -> bool:
	frames += 1
	var menu: Node = main.get_node_or_null("MainMenu")
	if phase == 0 and frames == 30:
		menu.set("_selected_map", "res://world/maps/Rival_Terrain.tscn"); menu.call("_start_selected_map"); phase = 1; frames = 0
	elif phase == 1 and bool(menu.get("_started")):
		phase = 2; frames = 0
	elif phase == 2 and frames == 3000:   # background cars etc. finished
		for c in main.get_children():
			if c.name != "MainMenu": targets.append(c)
		var map: Node = main.get_node_or_null("Map")
		if map != null:
			for c in map.get_children():
				if c.get_script() != null: targets.append(c)
		phase = 3; frames = 0; ti = -2; acc = 0; n = 0
		print("COST targets=", targets.size())
	elif phase == 3:
		if frames > WARM:
			acc += _cost(); n += 1
		if n >= MEAS:
			var avg := acc / n
			if ti == -2:
				base_a = avg; print("COST baseline_before ms=%.3f" % avg)
			elif ti >= 0:
				res.append([base_a - avg, targets[ti].name, str(targets[ti].get_script().resource_path) if targets[ti].get_script() else "-"])
				_set_sub(targets[ti], true)
			elif ti == -3:
				print("COST baseline_after ms=%.3f" % avg); _dump(); return true
			ti += 1
			if ti >= targets.size(): ti = -3
			elif ti >= 0:
				while ti < targets.size() and not is_instance_valid(targets[ti]): ti += 1
				if ti < targets.size(): _set_sub(targets[ti], false)
				else: ti = -3
			frames = 0; acc = 0; n = 0
	return false
func _dump() -> void:
	res.sort_custom(func(a, b): return a[0] > b[0])
	for r in res: print("COST %.3f ms  %s  %s" % [r[0], r[1], r[2]])
