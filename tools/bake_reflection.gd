extends Node
## Renders the boat's side and stern views into assets/boats/boat_reflection.png (run this scene once after changing the model):
## godot res://tools/bake_reflection.tscn

func _ready() -> void:
	var atlas := Image.create_empty(1024, 1024, false, Image.FORMAT_RGBA8)
	for i in 2:
		var vp := SubViewport.new()
		vp.size = Vector2i(1024, 512)
		vp.transparent_bg = true
		vp.own_world_3d = true
		add_child(vp)
		var env := Environment.new()
		env.background_mode = Environment.BG_COLOR
		env.background_color = Color(0, 0, 0, 0)
		env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		env.ambient_light_color = Color(0.75, 0.8, 0.9)
		var we := WorldEnvironment.new()
		we.environment = env
		vp.add_child(we)
		var sun := DirectionalLight3D.new()
		sun.rotation_degrees = Vector3(-40, 60 if i == 0 else 25, 0)
		vp.add_child(sun)
		vp.add_child((load("res://assets/boats/navy_boat.glb") as PackedScene).instantiate())
		var cam := Camera3D.new()
		cam.projection = Camera3D.PROJECTION_ORTHOGONAL
		cam.keep_aspect = Camera3D.KEEP_WIDTH
		cam.size = 8.4
		cam.position = Vector3(20, 1.9, 0) if i == 0 else Vector3(0, 1.9, 20)
		cam.rotation_degrees = Vector3(0, 90 if i == 0 else 0, 0)
		vp.add_child(cam)
		vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		for f in 4:
			await RenderingServer.frame_post_draw
		var img := vp.get_texture().get_image()
		img.convert(Image.FORMAT_RGBA8)
		atlas.blit_rect(img, Rect2i(0, 0, 1024, 512), Vector2i(0, i * 512))
	atlas.resize(512, 512, Image.INTERPOLATE_LANCZOS)
	atlas.save_png("res://assets/boats/boat_reflection.png")
	print("baked reflection")
	get_tree().quit()
