@tool
extends Node3D
## Continuous LOD (CDLOD quadtree) for the island: ONE 8x8 grid drawn many times. Near: 33 m patches (4 m vertices), every
## ring farther the patches double in size. Vertices slide onto the coarser grid before the switch (no popping, no cracks).
## Heights come from a texture in the vertex shader, so nothing is rebuilt on the CPU. 8 MultiMeshes (one per compass sector)
## = 8 draw calls, and the sectors behind the camera are culled.
const GRID := 8
const LEVELS := 10        # root = 19.9 m * 2^10 = the whole map
const RANGE_K := 3.0      # a node splits when closer than size * RANGE_K (must stay above 2.83)
const SECTORS := 8
const MAX_PER := 512

var size_x := 20400.0
var size_z := 19200.0
var material: ShaderMaterial
var height_fn: Callable
var _mm: Array[MultiMeshInstance3D] = []
var _lists: Array = []
var _cam := Vector3.ZERO
var _last := Vector3(1e9, 0, 1e9)


func _ready() -> void:
	var verts := PackedVector3Array()
	var idx := PackedInt32Array()
	var n := GRID + 1
	for j in n:
		for i in n:
			verts.append(Vector3(float(i) / GRID, 0.0, float(j) / GRID))
	for j in GRID:
		for i in GRID:
			var a := j * n + i
			idx.append_array([a, a + 1, a + n, a + 1, a + n + 1, a + n])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	for s in SECTORS:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = mesh
		mm.instance_count = MAX_PER
		mm.visible_instance_count = 0
		var mi := MultiMeshInstance3D.new()
		mi.multimesh = mm
		mi.material_override = material
		add_child(mi)
		_mm.append(mi)


func _camera() -> Camera3D:
	if Engine.is_editor_hint():
		return Engine.get_singleton("EditorInterface").get_editor_viewport_3d(0).get_camera_3d()
	return get_viewport().get_camera_3d()


func _process(_delta: float) -> void:
	var cam := _camera()
	if cam == null:
		return
	var p := cam.global_position
	var alt := maxf(p.y - maxf(float(height_fn.call(p.x, p.z)), 0.0), 0.0)
	var c := Vector3(p.x, alt, p.z)
	if c.distance_to(_last) < 4.0:
		return
	_last = c
	_cam = c
	# the shader morphs with the SAME point the patches were chosen with
	material.set_shader_parameter("lod_cam", c)
	_lists = []
	for s in SECTORS:
		_lists.append([])
	_select(-size_x * 0.5, -size_z * 0.5, size_x, LEVELS)
	for s in SECTORS:
		var list: Array = _lists[s]
		var mm: MultiMesh = _mm[s].multimesh
		var count := mini(list.size(), MAX_PER)
		var box := AABB()
		for i in count:
			var q: Vector3 = list[i]   # x, z, size
			mm.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3(q.z, 1.0, q.z)), Vector3(q.x, 0.0, q.y)))
			var b := AABB(Vector3(q.x, -300.0, q.y), Vector3(q.z, 3900.0, q.z))
			box = b if i == 0 else box.merge(b)
		mm.visible_instance_count = count
		_mm[s].custom_aabb = box


func _select(x: float, z: float, s: float, level: int) -> void:
	if z >= size_z * 0.5:
		return
	var dx := maxf(maxf(x - _cam.x, _cam.x - x - s), 0.0)
	var dz := maxf(maxf(z - _cam.z, _cam.z - z - s), 0.0)
	if level > 0 and Vector3(dx, _cam.y, dz).length() < s * RANGE_K:
		var h := s * 0.5
		_select(x, z, h, level - 1)
		_select(x + h, z, h, level - 1)
		_select(x, z + h, h, level - 1)
		_select(x + h, z + h, h, level - 1)
		return
	var a := atan2(z + s * 0.5 - _cam.z, x + s * 0.5 - _cam.x)
	_lists[posmod(int(floor(a / TAU * SECTORS)), SECTORS)].append(Vector3(x, z, s))
