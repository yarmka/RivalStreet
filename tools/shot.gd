extends SceneTree
## Dev tool: renders the island map from a camera and saves a PNG.
## godot --path . --rendering-driver vulkan -s res://tools/shot.gd -- x=-4800 z=7100 h=60 pitch=-35 yaw=0 wait=400 out=/tmp/a.png
var _args: Dictionary = {}
var _map: Node
var _cam: Camera3D
var _frames: int = 0
var _ready_at: int = -1
var _shots: Array = []

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var kv: PackedStringArray = String(a).split("=", true, 1)
		if kv.size() == 2:
			_args[kv[0]] = kv[1]
	var ps: PackedScene = load("res://world/maps/Rival_Terrain.tscn")
	if _args.has("only"):
		load("res://world/maps/island/IslandPlan.gd").only_place = int(_args["only"])
	if _args.has("nature"):
		load("res://world/maps/island/IslandPlan.gd").debug_nature = true
	_map = ps.instantiate()
	root.add_child(_map)
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.62, 0.74, 0.9)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.75, 0.78, 0.85)
	env.ambient_light_energy = 0.7
	we.environment = env
	root.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-52.0, 35.0, 0.0)
	sun.light_energy = 1.1
	root.add_child(sun)
	_cam = Camera3D.new()
	_cam.far = 20000.0
	_cam.fov = float(_args.get("fov", "70"))
	root.add_child(_cam)
	_cam.current = true
	var sx: float = float(_args.get("x", "0"))
	var sz: float = float(_args.get("z", "0"))
	var gy: float = _map._shape.height_at(sx, sz)
	_cam.global_position = Vector3(sx, gy + float(_args.get("h", "60")), sz)
	_cam.rotation_degrees = Vector3(float(_args.get("pitch", "-35")), float(_args.get("yaw", "0")), 0.0)
	_map._focus = _cam.global_position

func _process(_delta: float) -> bool:
	_frames += 1
	if _map != null and _map.get("map_is_ready") == true and _ready_at < 0:
		_ready_at = _frames
	if _ready_at >= 0 and _frames == _ready_at + int(_args.get("wait", "60")):
		var img: Image = root.get_texture().get_image()
		img.save_png(String(_args.get("out", "/tmp/shot.png")))
		print("SHOT saved ", _args.get("out", "/tmp/shot.png"), " ", img.get_size())
		quit()
	return false
