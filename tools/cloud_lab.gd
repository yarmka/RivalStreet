extends SceneTree
## Dev tool: renders only the cloud decks (CloudField) against a sky colour. godot --path . --rendering-driver vulkan -s res://tools/cloud_lab.gd -- out=/tmp/c.png
var _f: int = 0
var _out: String = "/tmp/clouds.png"
func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var kv: PackedStringArray = String(a).split("=", true, 1)
		if kv.size() == 2 and kv[0] == "out":
			_out = kv[1]
	RenderingServer.global_shader_parameter_set("sky_sun_dir", Vector3(0.4, 0.8, 0.3).normalized())
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.45, 0.65, 0.92)
	we.environment = env
	root.add_child(we)
	var cf = load("res://world/CloudField.gd").new()
	root.add_child(cf)
	var cam := Camera3D.new()
	cam.far = 20000.0
	cam.fov = 75.0
	root.add_child(cam)
	cam.position = Vector3(0, 60, 0)
	cam.rotation_degrees = Vector3(18, 0, 0)
	cam.current = true
func _process(_d: float) -> bool:
	_f += 1
	if _f == 30:
		root.get_texture().get_image().save_png(_out)
		quit()
	return false
