extends SceneTree
## QA fuzz: loads main + map, starts game, then simulates random player inputs and logs state.
var main: Node
var frames := 0
var phase := 0
var rng := RandomNumberGenerator.new()
var acts := ["move_forward","move_back","move_left","move_right","jump","sprint","run","crouch"]
var held := {}
var log_rows := []
var last_pos := Vector3.ZERO
var min_y := 1e9
var max_speed := 0.0
var t_start := 0

func _initialize() -> void:
	rng.seed = 12345
	main = (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	t_start = Time.get_ticks_msec()

func _map_done() -> bool:
	var m: Node = main.get_node_or_null("Map")
	if m == null: return true
	if m.has_signal("map_ready") and not bool(m.get("map_is_ready")): return false
	var v: Node = m.get_node_or_null("Vegetation")
	if v != null and v.has_signal("built") and not bool(v.get("is_built")): return false
	return true

func _player() -> Node:
	var p := get_nodes_in_group("player")
	return p[0] if p.size() > 0 else null

func _process(_d: float) -> bool:
	frames += 1
	var menu: Node = main.get_node_or_null("MainMenu")
	if phase == 0 and frames == 30:
		menu.set("_selected_map", "res://world/maps/Rival_Terrain.tscn")
		menu.call("_start_selected_map")
		phase = 1; frames = 0
		print("QA starting real map flow")
	elif phase == 1:
		if bool(menu.get("_started")):
			phase = 2; frames = 0
			print("QA game started after ms=", Time.get_ticks_msec() - t_start)
		elif frames > 6000:
			print("QA TIMEOUT game never started"); return true
	elif phase == 2:
		var p: Node = main.get_node_or_null("Player")
		if p == null:
			print("QA NO PLAYER"); return true
		if frames < 400:
			return false   # intro cinematic / settle
		if frames % 20 == 0:
			var a: String = acts[rng.randi() % acts.size()]
			if held.has(a):
				Input.action_release(a); held.erase(a)
			else:
				Input.action_press(a); held[a] = true
		if frames % 30 == 0:
			var ev := InputEventMouseMotion.new()
			ev.relative = Vector2(rng.randf_range(-80,80), rng.randf_range(-30,30))
			Input.parse_input_event(ev)
		var pos: Vector3 = p.global_position
		min_y = min(min_y, pos.y)
		if frames % 60 == 0:
			print("QA f=%d pos=%s fps=%d mem=%dMB nodes=%d held=%s" % [frames, str(pos.snapped(Vector3(0.1,0.1,0.1))), Engine.get_frames_per_second(), OS.get_static_memory_usage()/1048576, Performance.get_monitor(Performance.OBJECT_NODE_COUNT), str(held.keys())])
		if not is_finite(pos.x) or not is_finite(pos.y) or pos.y < -50.0:
			print("QA GLITCH fell/NaN pos=", pos)
		if frames >= 2400:
			print("QA DONE min_y=", min_y)
			return true
	return false
