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
		if frames == 300:
			spawn0 = p.global_position
		if frames < 300: return false
		var f := frames - 300
		# scenario script: [frame, label]
		if f == 0: print("QA S1 high fall 60m"); p.global_position = spawn0 + Vector3(0, 60, 0); p.velocity = Vector3.ZERO
		if f == 400: _report(p, "after 60m fall")
		if f == 401: print("QA S2 teleport into lake/bridge water"); p.global_position = Vector3(40, 22, -112)
		if f == 800: _report(p, "after water drop")
		if f == 801: print("QA S3 beyond map edge"); p.global_position = Vector3(1800, 40, 1800)
		if f == 1000: _report(p, "after far edge")
		if f == 1001: print("QA S4 deep underground (inside terrain)"); p.global_position = Vector3(-29, 5, -112)
		if f == 1200: _report(p, "after underground")
		if f == 1201: print("QA S5 respawn spam x20 + kill spam")
		if f >= 1201 and f < 1261:
			var hc = p.get("health") if p.get("health") != null else null
			if f % 3 == 0: p.call("respawn")
			elif f % 3 == 1 and p.has_method("take_damage"): p.call("take_damage", 9999.0, Vector3.FORWARD)
		if f == 1300: _report(p, "after respawn spam")
		if f == 1301: print("QA S6 camera toggle + crouch + jump + sprint spam each frame")
		if f >= 1301 and f < 1700:
			if f % 2 == 0:
				Input.action_press("camera_toggle"); Input.action_press("crouch"); Input.action_press("jump"); Input.action_press("sprint"); Input.action_press("move_forward")
			else:
				Input.action_release("camera_toggle"); Input.action_release("crouch"); Input.action_release("jump"); Input.action_release("sprint")
			if f % 40 == 0:
				var ev := InputEventMouseMotion.new(); ev.relative = Vector2(rng.randf_range(-400,400), rng.randf_range(-200,200)); Input.parse_input_event(ev)
		if f == 1700:
			for a in acts: Input.action_release(a)
			Input.action_release("camera_toggle")
			_report(p, "after input spam")
		if f == 1701: print("QA S7 pause toggle spam"); 
		if f >= 1701 and f < 1801 and f % 5 == 0:
			var ev2 := InputEventAction.new(); ev2.action = "ui_cancel"; ev2.pressed = true; Input.parse_input_event(ev2)
			var ev3 := InputEventKey.new(); ev3.keycode = KEY_ESCAPE; ev3.pressed = true; Input.parse_input_event(ev3)
			var ev4 := InputEventKey.new(); ev4.keycode = KEY_ESCAPE; ev4.pressed = false; Input.parse_input_event(ev4)
		if f == 1850: print("QA paused=", paused); paused = false; _report(p, "after pause spam")
		if f >= 1900:
			print("QA DONE"); return true
	return false

var spawn0 := Vector3.ZERO
func _report(p: Node, label: String) -> void:
	var hp = p.get("health")
	print("QA REPORT %s pos=%s vel=%s fps=%d mem=%dMB nodes=%d orphan=%d" % [label, str(p.global_position.snapped(Vector3(0.1,0.1,0.1))), str((p.velocity as Vector3).snapped(Vector3(0.1,0.1,0.1))), Engine.get_frames_per_second(), OS.get_static_memory_usage()/1048576, Performance.get_monitor(Performance.OBJECT_NODE_COUNT), Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)])
