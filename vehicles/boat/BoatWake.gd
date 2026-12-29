extends Node3D
## The water the boat moves. All of it is simulated in C++ (addons/rivalstreet_water, class RSWakeSim) from the boat's real
## physics: hull lift forces -> waves (true Kelvin wake), propeller thrust -> jet, boil and rooster tail, plus foam, air
## bubbles and flying water. This node only feeds the boat's state in (on a worker thread) and hands the result to the
## sea shader, the spray and the swimmers (SeaWaves.wake_sample).

const SeaWaves = preload("res://world/SeaWaves.gd")
const WaterQuery = preload("res://world/WaterQuery.gd")
const SeaReflection = preload("res://world/SeaReflection.gd")
const GS = preload("res://ui/GameSettings.gd")

const STEP := 1.0 / 30.0
const SIZES: Array[int] = [128, 128, 256]              # grid, by graphics quality (low / medium / high)
const CELLS: Array[float] = [0.75, 0.75, 0.5]          # m per cell -> 96 / 96 / 128 m of simulated sea
const DROPS: Array[int] = [700, 1600, 3000]            # most drops in the air
const FAR_OFF := 320.0                                 # camera further than this: don't simulate

var boat

var _sim                                               # RSWakeSim
var _quality := -1
var _n := 0
var _cell := 0.75
var _img: Image
var _tex: ImageTexture
var _spray: MultiMeshInstance3D
var _task := -1
var _accum := 0.0
var _calm := 0.0
var _q_timer := 0.0
var _shown := false
var _mat_set: ShaderMaterial


func _ready() -> void:
	if not ClassDB.class_exists("RSWakeSim"):
		push_warning("BoatWake: library addons/rivalstreet_water is not loaded - no boat waves / spray")
		set_process(false)
		return
	_sim = ClassDB.instantiate("RSWakeSim")
	_spray = MultiMeshInstance3D.new()
	var mat := ShaderMaterial.new()
	mat.shader = load("res://vehicles/boat/spray.gdshader")
	mat.render_priority = 4
	_spray.material_override = mat
	_spray.top_level = true
	_spray.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_spray.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_spray.layers = SeaReflection.WATER_LAYER
	_spray.custom_aabb = AABB(Vector3(-40000, -50, -40000), Vector3(80000, 200, 80000))
	add_child(_spray)
	_spray.global_transform = Transform3D.IDENTITY
	_build()


## Same preset mapping as SeaController: 0 low, 1 medium, 2 high.
static func _quality_now() -> int:
	var p: int = int(GS.get_value("preset"))
	if p <= 1:
		return 0
	return 2 if p == 3 or p == 4 else 1


func _build() -> void:
	_quality = _quality_now()
	_n = SIZES[_quality]
	_cell = CELLS[_quality]
	var cap: int = DROPS[_quality]
	if int(_sim.setup(_n, _cell, cap)) != 1:
		push_error("BoatWake: the water simulation could not start")
		set_process(false)
		return
	_img = Image.create_empty(_n, _n, false, Image.FORMAT_RGBAH)
	_tex = ImageTexture.create_from_image(_img)
	_mat_set = null
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	var quad := QuadMesh.new()
	quad.size = Vector2(1.0, 1.0)
	mm.mesh = quad
	mm.instance_count = cap
	mm.visible_instance_count = 0
	_spray.multimesh = mm
	SeaWaves.wake_sample = Callable(self, "_height")


func _height(x: float, z: float) -> float:
	return float(_sim.height(x, z)) if _shown else 0.0


func _process(delta: float) -> void:
	_accum = minf(_accum + delta, STEP * 2.5)
	if _task >= 0:
		if not WorkerThreadPool.is_task_completed(_task):
			return
		_finish_task()
		_publish()
	_q_timer -= delta
	if _q_timer <= 0.0:
		_q_timer = 1.0
		if _quality_now() != _quality:
			_hide()
			_build()
	if _accum < STEP:
		return
	var steps := mini(int(_accum / STEP), 2)
	_accum = minf(_accum - STEP * steps, STEP)
	var sea := get_tree().get_first_node_in_group("sea_controller")
	var cam := get_viewport().get_camera_3d()
	if sea == null or (cam != null and cam.global_position.distance_to(boat.global_position) > FAR_OFF):
		_hide()
		return
	# a boat left alone: let the water settle, then stop working
	var busy: bool = boat.linear_velocity.length() > 0.4 or absf(boat.thrust_now) > 50.0 or int(_sim.spray_count()) > 0
	_calm = 0.0 if busy else _calm + STEP * steps
	if _calm > 10.0 or boat.pt_data.is_empty():
		return
	_task = WorkerThreadPool.add_task(Callable(_sim, "step").bind(_state(steps)), false, "boat water")


## Layout must match enum Input in addons/rivalstreet_water/src/rs_water_sim.h.
func _state(steps: int) -> PackedFloat32Array:
	var xf: Transform3D = boat.global_transform
	var b := xf.basis.orthonormalized()
	var org := xf.origin
	var vel: Vector3 = boat.linear_velocity
	var ang: Vector3 = boat.angular_velocity
	var com: Vector3 = xf * (boat.center_of_mass as Vector3)
	var prop: Vector3 = boat.prop_world()
	var dir: Vector3 = boat.thrust_dir
	var sea_y := WaterQuery.flat_y(org)
	if sea_y <= WaterQuery.NO_WATER * 0.5:
		sea_y = 0.0
	var depth := 12.0
	var map: Node = boat.get_parent()
	if map != null and map.has_method("height_at"):
		depth = maxf(sea_y - float(map.call("height_at", org.x, org.z)), 0.8)
	var wind: Vector2 = SeaWaves.wind_dir * (1.5 + 7.0 * SeaWaves.swell)
	var head := PackedFloat32Array([STEP, steps,
		org.x, org.y, org.z, b.x.x, b.x.y, b.x.z, b.y.x, b.y.y, b.y.z, b.z.x, b.z.y, b.z.z,
		vel.x, vel.y, vel.z, ang.x, ang.y, ang.z, com.x, com.y, com.z,
		boat.thrust_now, boat.prop_immersion, prop.x, prop.y, prop.z, dir.x, dir.y, dir.z,
		boat.wet, sea_y, depth, wind.x, wind.y, boat.pt_data.size() / 5])
	head.append_array(boat.pt_data)
	return head


func _finish_task() -> void:
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1


func _publish() -> void:
	_sim.publish()
	var data: PackedByteArray = _sim.field()
	_img.set_data(_n, _n, false, Image.FORMAT_RGBAH, data)
	_tex.update(_img)
	_shown = true
	_spray.visible = true
	_spray.multimesh.buffer = _sim.spray()
	_spray.multimesh.visible_instance_count = int(_sim.spray_count())
	var mat := _sea_material()
	if mat == null:
		return
	if mat != _mat_set:
		_mat_set = mat
		mat.set_shader_parameter("wk_field", _tex)
	mat.set_shader_parameter("wk_rect", Vector4(float(_sim.origin_x()) - _cell * 0.5, float(_sim.origin_z()) - _cell * 0.5, _n * _cell, 1.0))


func _sea_material() -> ShaderMaterial:
	var sc := get_tree().get_first_node_in_group("sea_controller")
	return sc.get("_mat") as ShaderMaterial if sc != null else null


func _hide() -> void:
	if not _shown:
		return
	_shown = false
	_spray.visible = false
	var mat := _sea_material()
	if mat != null:
		mat.set_shader_parameter("wk_rect", Vector4.ZERO)


func _exit_tree() -> void:
	if _task >= 0:          # the worker must be done with the simulation before it is freed
		_finish_task()
	if _spray != null:
		_hide()
	SeaWaves.wake_sample = Callable()
