extends SceneTree
## Reliable bench (Section 3). Wall-clock per frame via Time.get_ticks_usec (Performance TIME_* monitors freeze).
## run: godot --headless --path . --script res://tools/bench3.gd
## env: BENCH_SCENARIO=calm|chase  BENCH_SETTLE=1500 (frames after game start)  BENCH_MEASURE=1500
##      BENCH_MAP=res://world/Map.tscn  BENCH_CSV=/tmp/b.csv  BENCH_TOGGLE=<NodeName> (disable that Main child's processing while measuring)
var main: Node
var phase: int = 0
var frames: int = 0
var last_us: int = 0
var dts: Array = []          # ms per frame (wall clock), measure window
var all_rows: Array = []     # every frame after game start: [frame, dt_ms, nodes, active3d, pairs, islands]
var scenario: String = "calm"
var settle: int = 1500
var measure: int = 1500
var game_frame: int = 0
var census_marks: Dictionary = {}

func _env_i(k: String, d: int) -> int:
	var v: String = OS.get_environment(k)
	return int(v) if v != "" else d

func _initialize() -> void:
	scenario = OS.get_environment("BENCH_SCENARIO") if OS.get_environment("BENCH_SCENARIO") != "" else "calm"
	settle = _env_i("BENCH_SETTLE", 1500)
	measure = _env_i("BENCH_MEASURE", 1500)
	main = (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	var mp: String = OS.get_environment("BENCH_MAP")
	if mp != "":
		var old: Node = main.get_node_or_null("Map")
		if old != null:
			old.free()
		var m: Node = (load(mp) as PackedScene).instantiate()
		m.name = "Map"
		main.add_child(m)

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

func _census() -> Dictionary:
	var c := {"CharacterBody3D": 0, "RigidBody3D": 0, "VehicleBody3D": 0, "StaticBody3D": 0, "Area3D": 0, "NPC_like": 0}
	var stack: Array = [main]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for ch in n.get_children():
			stack.append(ch)
		for k in ["CharacterBody3D", "RigidBody3D", "VehicleBody3D", "StaticBody3D", "Area3D"]:
			if n.is_class(k):
				c[k] += 1
		var sc: Script = n.get_script()
		if sc != null:
			var gn: String = str(sc.get_global_name())
			if gn in ["NpcActor", "TrafficCar", "PoliceCar", "TrafficDriver"]:
				c[gn] = int(c.get(gn, 0)) + 1
	return c

func _mon() -> Array:
	return [
		Performance.get_monitor(Performance.OBJECT_NODE_COUNT),
		Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS),
		Performance.get_monitor(Performance.PHYSICS_3D_COLLISION_PAIRS),
		Performance.get_monitor(Performance.PHYSICS_3D_ISLAND_COUNT),
	]

func _process(_d: float) -> bool:
	var now: int = Time.get_ticks_usec()
	var dt_ms: float = float(now - last_us) / 1000.0 if last_us > 0 else 0.0
	last_us = now
	frames += 1
	if phase == 0:
		if frames >= 20 and _map_done():
			var menu: Node = main.get_node_or_null("MainMenu")
			if menu != null and menu.has_method("_start_game"):
				menu.call("_start_game")
			phase = 1
			game_frame = 0
			census_marks["before_start"] = _census()
			print("B3 game_started frame=", frames, " census=", JSON.stringify(census_marks["before_start"]))
		return false
	game_frame += 1
	var m := _mon()
	all_rows.append([game_frame, snappedf(dt_ms, 0.01), m[0], m[1], m[2], m[3]])
	if scenario == "chase" and game_frame == settle - 5:
		var w: Node = main.get_node_or_null("WantedSystem")
		if w != null:
			w.call("report", "shoot_cop")
			w.call("report", "shoot_cop")
			print("B3 chase_started stars=", w.get("stars"))
	if scenario == "chase" and game_frame >= settle - 5 and game_frame % 30 == 0:
		var w2: Node = main.get_node_or_null("WantedSystem")
		if w2 != null:
			w2.call("note_seen")
	if game_frame in [1, 200, 600, 1000, 1500, 2500]:
		census_marks[str(game_frame)] = _census()
		print("B3 census@", game_frame, " ", JSON.stringify(census_marks[str(game_frame)]), " mon=", JSON.stringify(m))
	if game_frame >= settle and game_frame < settle + measure:
		dts.append(dt_ms)
	if game_frame >= settle + measure:
		_report()
		return true
	return false

func _stats(a: Array) -> Dictionary:
	var s: Array = a.duplicate()
	s.sort()
	var n: int = s.size()
	var sum := 0.0
	for x in s:
		sum += float(x)
	return {"n": n, "mean": snappedf(sum / n, 0.01), "p50": snappedf(s[n / 2], 0.01), "p95": snappedf(s[int(n * 0.95)], 0.01), "p99": snappedf(s[int(n * 0.99)], 0.01), "max": snappedf(s[n - 1], 0.01)}

func _report() -> void:
	print("B3 RESULT scenario=", scenario, " ", JSON.stringify(_stats(dts)))
	# windows of 100 frames across the whole run, to see the physics wave
	var line := ""
	var i := 0
	while i < all_rows.size():
		var w: Array = []
		var act := 0.0
		for j in range(i, mini(i + 100, all_rows.size())):
			w.append(all_rows[j][1])
			act = float(all_rows[j][3])
		var st := _stats(w)
		print("B3 WIN f=", all_rows[i][0], " mean=", st["mean"], " p95=", st["p95"], " max=", st["max"], " active3d=", act, " nodes=", all_rows[i][2], " pairs=", all_rows[i][4], " islands=", all_rows[i][5])
		i += 100
	var f := FileAccess.open(OS.get_environment("BENCH_CSV") if OS.get_environment("BENCH_CSV") != "" else "/tmp/b3.csv", FileAccess.WRITE)
	for r in all_rows:
		f.store_line(",".join(PackedStringArray(r.map(func(x): return str(x)))))
	f.close()
