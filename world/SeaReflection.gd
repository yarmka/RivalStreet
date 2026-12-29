extends Node
## Live reflection of the sea (created by world/SeaController.gd): a second camera, mirrored under the water, draws the city,
## the boat, people and the sky into a small HDR picture; world/maps/island/island_water.gdshader bends it with the waves.
## Cost = one extra small render, so: off on low graphics, off away from water / under water, smaller when the FPS drops.

const WaterQuery = preload("res://world/WaterQuery.gd")

const WATER_LAYER := 1 << 17            # render layer 18: the sea and its spray (the mirror camera must not see them)
const SCREEN_LAYER := 1 << 19           # car mirror screens (vehicles/cabin/CarMirrorCams.gd)
const SCALES: Array[float] = [0.0, 0.34, 0.5]     # part of the screen size, by graphics quality
const FARS: Array[float] = [0.0, 600.0, 1200.0]

static var active := false              # NavyBoat drops its baked reflection while the live one runs

var _mat: ShaderMaterial
var _vp: SubViewport
var _cam: Camera3D
var _quality := 1
var _near_water := false
var _check := 0.0
var _env_timer := 0.0
var _fps := 0.0
var _low_time := 0.0
var _high_time := 0.0
var _level := 2                          # 2 full, 1 reduced, 0 off (FPS guard)


func setup(mat: ShaderMaterial) -> void:
	# only a sea shader that can show the mirror pays for it
	_mat = mat if mat.shader != null and mat.shader.code.contains("plane_refl") else null


func set_quality(q: int) -> void:
	_quality = clampi(q, 0, 2)


func _ready() -> void:
	process_priority = 1000              # after every camera has moved this frame
	_vp = SubViewport.new()
	_vp.name = "MirrorView"
	_vp.use_hdr_2d = true                # linear light: the sea shader adds it before the screen's own tonemap
	_vp.msaa_3d = Viewport.MSAA_DISABLED
	_vp.positional_shadow_atlas_size = 0
	_vp.mesh_lod_threshold = 6.0         # coarse models are fine in wavy water
	_vp.size = Vector2i(16, 16)
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_vp)
	_cam = Camera3D.new()
	_cam.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_vp.add_child(_cam)
	_cam.current = true


func _exit_tree() -> void:
	_stop()


func _stop() -> void:
	if _vp != null and _vp.render_target_update_mode != SubViewport.UPDATE_DISABLED:
		_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	if active and _mat != null:
		_mat.set_shader_parameter("plane_k", 0.0)
	active = false


func _sea_y() -> float:
	var v: Variant = _mat.get_shader_parameter("sea_y")
	return float(v) if v != null else WaterQuery.sea_y


## Is there any water around the camera? (no mirror render in the middle of the land)
func _water_around(p: Vector3) -> bool:
	if not WaterQuery.lake_mode():
		return true
	if WaterQuery.flat_y(p) > WaterQuery.NO_WATER * 0.5:
		return true
	for r in [25.0, 70.0, 150.0]:
		for k in 8:
			var a := TAU * float(k) / 8.0
			if WaterQuery.flat_y(p + Vector3(cos(a) * r, 0.0, sin(a) * r)) > WaterQuery.NO_WATER * 0.5:
				return true
	return false


func _guard_fps(delta: float) -> void:
	var fps := Engine.get_frames_per_second()
	_fps = fps if _fps <= 0.0 else lerpf(_fps, fps, 1.0 - exp(-delta))
	var target: float = float(Engine.max_fps) if Engine.max_fps > 0 else 60.0
	_low_time = _low_time + delta if _fps < target * 0.62 else 0.0
	_high_time = _high_time + delta if _fps > target * 0.85 else 0.0
	if _low_time > 4.0 and _level > 0:
		_level -= 1
		_low_time = 0.0
	elif _high_time > 12.0 and _level < 2:
		_level += 1
		_high_time = 0.0


func _process(delta: float) -> void:
	var main: Viewport = get_viewport()
	var cam: Camera3D = main.get_camera_3d() if main != null else null
	if _mat == null or cam == null or SCALES[_quality] <= 0.0:
		_stop()
		return
	_guard_fps(delta)
	_check -= delta
	if _check <= 0.0:
		_check = 0.4
		_near_water = _water_around(cam.global_position)
	var sea := _sea_y()
	var t := cam.get_camera_transform()
	var height := t.origin.y - sea
	if _level == 0 or not _near_water or height < 0.05 or height > 160.0:
		_stop()
		return

	var scale: float = SCALES[_quality] * (1.0 if _level == 2 else 0.7)
	var screen := Vector2(get_tree().root.size)
	var want := Vector2i(maxi(int(screen.x * scale), 64), maxi(int(screen.y * scale), 64))
	if _vp.size != want:
		_vp.size = want

	# mirror across the water; the up axis is negated as well so the basis stays a rotation (the shader flips v)
	var b := t.basis
	var mirrored := Basis(Vector3(b.x.x, -b.x.y, b.x.z), Vector3(-b.y.x, b.y.y, -b.y.z), Vector3(b.z.x, -b.z.y, b.z.z))
	_cam.global_transform = Transform3D(mirrored, Vector3(t.origin.x, 2.0 * sea - t.origin.y, t.origin.z))
	_cam.projection = cam.projection
	_cam.fov = cam.fov
	_cam.size = cam.size
	_cam.keep_aspect = cam.keep_aspect
	_cam.near = cam.near
	_cam.far = minf(cam.far, FARS[_quality])
	_cam.cull_mask = cam.cull_mask & ~(WATER_LAYER | SCREEN_LAYER)

	_env_timer -= delta
	if _env_timer <= 0.0:
		_env_timer = 0.5
		var src: Environment = cam.environment
		if src == null:
			var world := main.find_world_3d()
			src = world.environment if world != null else null
		if src != null:
			var env := src.duplicate() as Environment
			env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
			env.tonemap_exposure = 1.0
			env.glow_enabled = false
			env.adjustment_enabled = false
			_cam.environment = env

	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_mat.set_shader_parameter("plane_refl", _vp.get_texture())
	_mat.set_shader_parameter("plane_k", 1.0)
	active = true
