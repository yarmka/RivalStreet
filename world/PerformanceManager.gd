extends Node
class_name PerformanceManager
## Smart culling that does not change how the game looks.
##  1. Hides map objects that cannot matter for the picture: not in the camera's view AND their shadow does not fall into
##     the view either (the sun's shadow is projected along the sun direction). Hidden objects cost nothing: no draw call,
##     no shadow-map pass. Anything close to the camera is never hidden (it may shadow the player), and the view test
##     has a safety margin so nothing pops in at the edge of the screen when the camera turns.
##  2. Blocks get box occluders (world/Block.gd) so objects (and their draw calls) hidden behind a wall are not drawn -
##     needs rendering/occlusion_culling/use_occlusion_culling (enabled in project.godot).
## Collision is never touched: only the `visible` flag of the mesh.

@export var enabled: bool = true
## Seconds between two checks.
@export_range(0.03, 0.5) var tick_time: float = 0.08
## Extra metres around every object for the view test (hides pop-in when turning fast).
@export_range(0.0, 30.0) var view_margin: float = 8.0
## Objects closer than this to the camera (metres, from their surface) are never hidden.
@export_range(0.0, 60.0) var always_visible_radius: float = 14.0
## Longest shadow that is followed (metres).
@export_range(5.0, 150.0) var max_shadow_length: float = 60.0

var _frame_ms: float = 16.7        # smoothed frame time, read by the car traffic (traffic_scale)
var _items: Array[MeshInstance3D] = []
var _hidden: Dictionary = {}
var _timer: float = 0.0
var _rescan_timer: float = 0.0
var _map_children: int = -1
var _full_rescan_t: float = 0.0
var _slice: int = 0
var _day_night: Node
var _sun: DirectionalLight3D


func _ready() -> void:
	process_priority = 10
	_rescan()


func _rescan() -> void:
	_items.clear()
	var root: Node = get_parent()
	if root == null:
		return
	var map: Node = root.get_node_or_null("Map")
	if map == null:
		return
	for child in map.get_children():
		# A map part with the meta "no_perf_culling" (the 1300-mesh city in world/Map.tscn) is left to the engine's own
		# culling: checking every one of its meshes here every 80 ms would cost more than it saves.
		if child.has_meta("no_perf_culling"):
			continue
		var found: Array[Node] = child.find_children("*", "MeshInstance3D", true, false)
		if child is MeshInstance3D:
			found.append(child)
		for node in found:
			var mi := node as MeshInstance3D
			if mi == null or mi.mesh == null:
				continue
			if mi.get_aabb().size.length() > 40.0:
				continue # the ground and other huge meshes are always in view
			_items.append(mi)


func set_enabled(on: bool) -> void:
	enabled = on
	if not on:
		_show_all()


func _show_all() -> void:
	for id in _hidden.keys():
		var obj: Object = instance_from_id(int(id))
		if obj != null and obj is MeshInstance3D:
			(obj as MeshInstance3D).visible = true
	_hidden.clear()


## 1.0 while the game runs well (frames under 20 ms), falling to 0.35 at 40 ms: TrafficManager scales its max active cars by it.
func traffic_scale() -> float:
	return clampf(remap(_frame_ms, 20.0, 40.0, 1.0, 0.35), 0.35, 1.0)


func _process(delta: float) -> void:
	_frame_ms = lerpf(_frame_ms, minf(delta, 0.25) * 1000.0, 0.05)
	if not enabled:
		return
	_timer -= delta
	_rescan_timer -= delta
	if _rescan_timer <= 0.0:
		_rescan_timer = 5.0 # crates get destroyed, blocks added: keep the list fresh
		_full_rescan_t += 5.0
		var map_node: Node = get_parent().get_node_or_null("Map") if get_parent() != null else null
		var cc: int = map_node.get_child_count() if map_node != null else 0
		# the full scan (find_children over the whole map) is a visible hitch: only when something changed, or every 30 s
		if cc != _map_children or _full_rescan_t >= 30.0:
			_map_children = cc
			_full_rescan_t = 0.0
			_rescan()
	if _timer > 0.0:
		return
	_timer = tick_time / 3.0   # every tick checks one third of the objects: same cadence per object, a third of the cost
	_tick()


var _sun_retry_at: int = 0


func _tick() -> void:
	var cam: Camera3D = get_viewport().get_camera_3d()
	if cam == null or _items.is_empty():
		return
	var planes: Array = cam.get_frustum()
	if planes.size() < 6:
		return
	# Which way do the frustum planes face? A point in front of the camera is inside: its distance is <= 0 for planes that
	# face outwards. Measured, not assumed.
	var probe: Vector3 = cam.global_position - cam.global_basis.z * 3.0
	var sign_out: float = 1.0
	var above: int = 0
	for plane in planes:
		var pl: Plane = plane
		if pl.distance_to(probe) > 0.001:
			above += 1
	if above > 3:
		sign_out = -1.0 # inward-facing planes

	var sun_dir: Vector3 = Vector3.ZERO
	var shadows_on: bool = false
	if _day_night == null or not is_instance_valid(_day_night):
		_day_night = get_tree().get_first_node_in_group("day_night")
	if _day_night != null and _day_night.has_method("sun_direction"):
		sun_dir = _day_night.call("sun_direction")
	if (_sun == null or not is_instance_valid(_sun)) and Time.get_ticks_msec() >= _sun_retry_at:
		_sun_retry_at = Time.get_ticks_msec() + 5000   # PERF: a map without a node called "Sun" walked the WHOLE tree at every tick; now at most every 5 s
		var lights: Array[Node] = get_tree().root.find_children("Sun", "DirectionalLight3D", true, false)
		_sun = lights[0] as DirectionalLight3D if not lights.is_empty() else null
	if _sun != null and _sun.visible and _sun.shadow_enabled and sun_dir.y > 0.02:
		shadows_on = true

	var cam_pos: Vector3 = cam.global_position
	_slice = (_slice + 1) % 3
	for idx in range(_slice, _items.size(), 3):
		var mi: MeshInstance3D = _items[idx]
		if not is_instance_valid(mi):
			continue
		var id: int = mi.get_instance_id()
		var was_hidden: bool = _hidden.has(id)
		if not was_hidden and not mi.is_visible_in_tree():
			continue # hidden by something else: not ours to manage
		var box: AABB = mi.global_transform * mi.get_aabb()
		var center: Vector3 = box.get_center()
		var radius: float = box.size.length() * 0.5
		var keep: bool = center.distance_to(cam_pos) < radius + always_visible_radius
		if not keep:
			keep = _sphere_in_view(planes, sign_out, center, radius + view_margin)
		if not keep and shadows_on:
			keep = _shadow_in_view(planes, sign_out, box, center, radius, sun_dir)
		if keep and was_hidden:
			mi.visible = true
			_hidden.erase(id)
		elif not keep and not was_hidden:
			mi.visible = false
			_hidden[id] = true


func _sphere_in_view(planes: Array, sign_out: float, center: Vector3, radius: float) -> bool:
	for plane in planes:
		var pl: Plane = plane
		if pl.distance_to(center) * sign_out > radius:
			return false
	return true


## Does the shadow of this object (cast along the sun's light direction onto the ground) reach the camera's view?
func _shadow_in_view(planes: Array, sign_out: float, box: AABB, center: Vector3, radius: float, sun_dir: Vector3) -> bool:
	var horizontal := Vector3(-sun_dir.x, 0.0, -sun_dir.z)
	var h_len: float = horizontal.length()
	var top: float = maxf(box.end.y, 0.0)
	var length: float = minf(top * h_len / maxf(sun_dir.y, 0.08), max_shadow_length)
	if h_len < 0.001 or length < 0.5:
		return false # the shadow lies under the object itself, which is not in view
	horizontal /= h_len
	var base := Vector3(center.x, center.y * 0.5, center.z)
	for f in [0.25, 0.5, 0.75, 1.0]:
		if _sphere_in_view(planes, sign_out, base + horizontal * (length * float(f)), radius + view_margin):
			return true
	return false


func _exit_tree() -> void:
	_show_all()
