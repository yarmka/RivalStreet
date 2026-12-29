extends Node
## Section 2 of the island map: the sea, and with it every river.
##
## The HTML has no separate river meshes: the 4 rivers are trenches carved into the ground below sea level, and the one big sea plane
## fills them. Here it is the same: IslandShape makes the trenches, this node fills everything below y = 0 with water.
##
## Two layers share world/maps/island/island_water.gdshader:
##   * the wave mesh of world/SeaController.gd, a polar grid that follows the camera (real waves, the same ones the swimmer feels,
##     weather, foam, spray, underwater look, ripples of bodies in the water);
##   * one huge flat plane for the far field, so a river or the sea 10 km away is water too (it melts into the horizon colour).
## The depth of the water under every pixel comes from the screen depth texture, so the green shallows, the foam line and the
## river banks follow the real ground.

const SeaControllerScript = preload("res://world/SeaController.gd")
const SeaReflection = preload("res://world/SeaReflection.gd")
const SHADER = preload("res://world/maps/island/island_water.gdshader")

const FAR_SIZE: float = 46000.0     # covers the whole world and a bit more
const CUT_DIST: float = 2150.0      # the far plane starts where the wave mesh (SeaController.FAR = 2300 m) is already fully melted

var _mat: ShaderMaterial
var _far_mat: ShaderMaterial
var _sea: MeshInstance3D
var _far: MeshInstance3D
var _ctrl: Node
var _timer: float = 0.0


func build() -> void:
	_mat = ShaderMaterial.new()
	_mat.shader = SHADER
	_mat.set_shader_parameter("sea_y", 0.0)

	_sea = MeshInstance3D.new()
	_sea.name = "Sea"
	_sea.material_override = _mat          # before setup(): WaterQuery.register_sea() looks for the material here
	_sea.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_sea)

	_ctrl = SeaControllerScript.new()
	_ctrl.name = "SeaController"
	add_child(_ctrl)
	_ctrl.call("setup", _sea, _mat)

	_far_mat = _mat.duplicate() as ShaderMaterial
	_far_mat.set_shader_parameter("use_displacement", false)
	_far_mat.set_shader_parameter("cut_dist", CUT_DIST)
	_far_mat.set_shader_parameter("quality", 0)
	_far_mat.render_priority = -1
	var plane := PlaneMesh.new()
	plane.size = Vector2(FAR_SIZE, FAR_SIZE)
	plane.subdivide_width = 0
	plane.subdivide_depth = 0
	_far = MeshInstance3D.new()
	_far.name = "SeaFar"
	_far.mesh = plane
	_far.material_override = _far_mat
	_far.layers = SeaReflection.WATER_LAYER
	_far.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_far.extra_cull_margin = 16384.0
	add_child(_far)
	_update_sky()


func _process(delta: float) -> void:
	_timer -= delta
	if _timer <= 0.0:
		_timer = 0.5
		_update_sky()
	var cam: Camera3D = get_viewport().get_camera_3d()
	if cam != null and _far != null:
		var c: Vector3 = cam.global_position
		for k in ["wave_time", "wave_amp", "dyn_center", "dyn_size", "dyn_foam", "ocean_disp", "ocean_slope"]:
			_far_mat.set_shader_parameter(k, _mat.get_shader_parameter(k))
		_far.global_position = Vector3(c.x, 0.0, c.z)   # follows the camera: one flat plane, nothing to see


## The far water takes the colour of the sky at the horizon (same source as the forest lake: the fog colour of the world environment).
func _update_sky() -> void:
	if _mat == null:
		return
	var hor := Color(0.5, 0.66, 0.88)
	var env_node: WorldEnvironment = get_tree().root.find_child("WorldEnvironment", true, false) as WorldEnvironment
	if env_node != null and env_node.environment != null:
		hor = env_node.environment.fog_light_color
	_mat.set_shader_parameter("horizon_color", hor)
	_far_mat.set_shader_parameter("horizon_color", hor)
