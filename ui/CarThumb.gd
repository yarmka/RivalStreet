extends TextureRect
## Real picture of a car for the phone cards. Uses ui/icons/cars/<name>.png when it exists; otherwise renders the game's
## own model once in a small SubViewport (one car at a time, loaded in a thread) and keeps the picture for next time.

const CARS := {   # car_id -> [picture name, model]
	"bmw": ["bmw_m4", "res://vehicles/bmw_m4/2021_bmw_m4_competition.glb"],
	"supra": ["toyota_gr_supra", "res://vehicles/toyota_gr_supra/toyota_gr_supra_small.glb"],
	"challenger": ["dodge_challenger_srt", "res://vehicles/dodge_challenger/dodge_challenger_srt.glb"],
	"nissan": ["nissan_4x4", "res://vehicles/nissan_4x4/nissan_4x4.glb"],
	"audi": ["audi_rs6", "res://vehicles/audi_rs6/audi_rs6.glb"],
	"m5": ["sedan_m5", "res://vehicles/sedan_m5/sedan_m5.glb"],
	"landcruiser": ["land_cruiser", "res://vehicles/land_cruiser/land_cruiser.glb"],
}
const SIZE := Vector2i(288, 192)

static var _cache: Dictionary = {}
static var _busy_id: int = 0   # instance id of the thumb that is rendering (a freed one releases the turn by itself)

var car_id: String = ""


func _ready() -> void:
	expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if not CARS.has(car_id):
		return
	if _cache.has(car_id):
		texture = _cache[car_id]
		return
	var png: String = "res://ui/icons/cars/%s.png" % CARS[car_id][0]
	if ResourceLoader.exists(png):
		texture = load(png)
		_cache[car_id] = texture
		return
	var path: String = CARS[car_id][1]
	if DisplayServer.get_name() == "headless" or not ResourceLoader.exists(path):
		return
	while _busy_id != 0 and is_instance_id_valid(_busy_id):
		await get_tree().process_frame
	_busy_id = get_instance_id()
	await _render(path)
	_busy_id = 0


func _render(path: String) -> void:
	ResourceLoader.load_threaded_request(path)
	while ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		await get_tree().process_frame
	var scene := ResourceLoader.load_threaded_get(path) as PackedScene
	if scene == null:
		return
	var vp := SubViewport.new()
	vp.size = SIZE
	vp.own_world_3d = true
	vp.transparent_bg = true
	vp.msaa_3d = Viewport.MSAA_2X
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(vp)
	var model: Node = scene.instantiate()
	vp.add_child(model)
	var box := AABB()
	var first := true
	for n in model.find_children("*", "MeshInstance3D", true, false):
		var m := n as MeshInstance3D
		if not m.is_visible_in_tree():
			continue
		var b: AABB = m.global_transform * m.get_aabb()
		box = b if first else box.merge(b)
		first = false
	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.WHITE
	env.ambient_light_energy = 0.7
	var we := WorldEnvironment.new()
	we.environment = env
	vp.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40.0, 30.0, 0.0)
	vp.add_child(sun)
	var cam := Camera3D.new()
	cam.fov = 28.0
	vp.add_child(cam)
	var center: Vector3 = box.get_center()
	var dist: float = maxf(box.size.length() * 1.55, 1.0)
	cam.look_at_from_position(center + Vector3(0.75, 0.35, 0.65).normalized() * dist, center, Vector3.UP)
	cam.current = true
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img: Image = vp.get_texture().get_image()
	if img != null and not img.is_empty():
		texture = ImageTexture.create_from_image(img)
		_cache[car_id] = texture
	vp.queue_free()
