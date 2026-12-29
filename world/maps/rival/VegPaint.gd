extends Node3D
## City editor, section 6: the painted trees and rocks (also drawn in the game). Stored per 64 m cell in the project:
## "cx,cz" -> [[kind, x, z, size, yaw], ...]; kind 0..4 = tree species of TreeSystem, 10 = rock.
## The height comes from the terrain when the cell is built, so they follow sculpting.

const Project = preload("res://world/editor/CityProject.gd")
const TreeSystem = preload("res://world/maps/rival/TreeSystem.gd")
const CELL := 64.0
const ROCK := 10
const MAX_ITEMS := 40000

var cells := {}            # Vector2i -> Array
var total := 0
var _trees                 # TreeSystem
var _scatter               # ScatterSystem
var _height: Callable
var _nodes := {}           # Vector2i -> {"node": Node3D, "near": Array}
var _todo := {}            # cells to build again
var _timer := 0.0


func setup(height_fn: Callable, trees: Node, scatter: Node) -> void:
	_height = height_fn
	_trees = trees
	_scatter = scatter


func _ready() -> void:
	for key in Project.paint_keys("veg"):
		var k: PackedStringArray = String(key).split(",")
		var cell := Vector2i(int(k[0]), int(k[1]))
		cells[cell] = Project.paint_value("veg", key, [])
		total += cells[cell].size()
		_todo[cell] = true


static func cell_of(x: float, z: float) -> Vector2i:
	return Vector2i(floori(x / CELL), floori(z / CELL))


## Replaces one cell ([] removes it). The list must be a new array (the old one may be an undo snapshot).
func set_cell(key: Vector2i, list: Array) -> void:
	total += list.size() - (cells.get(key, []) as Array).size()
	if list.is_empty():
		cells.erase(key)
	else:
		cells[key] = list
	Project.set_paint("veg", "%d,%d" % [key.x, key.y], list)
	_todo[key] = true


func ground_changed(rect: Rect2) -> void:
	for key in cells:
		if rect.intersects(Rect2(Vector2(key) * CELL, Vector2.ONE * CELL)):
			_todo[key] = true


func _multi(mesh: Mesh, list: Array, mat: Material, box: AABB) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = mat != null
	mm.mesh = mesh
	mm.instance_count = list.size()
	for i in list.size():
		mm.set_instance_transform(i, list[i][0])
		if mat != null:
			mm.set_instance_custom_data(i, Color(list[i][1], 0, 0, 0))
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.custom_aabb = box
	mi.material_override = mat
	if mat != null:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


func _build(key: Vector2i) -> void:
	if _nodes.has(key):
		(_nodes[key]["node"] as Node).queue_free()
		_nodes.erase(key)
	if not cells.has(key):
		return
	var by_variant := {}
	var cards: Array = []
	var rocks: Array = []
	var lo := 1e9
	var hi := -1e9
	for e in cells[key]:
		var kind := int(e[0])
		var x: float = e[1]
		var z: float = e[2]
		var y: float = _height.call(x, z)
		lo = minf(lo, y)
		hi = maxf(hi, y)
		var yaw: float = e[4]
		if kind == ROCK:
			var b := Basis(Vector3.UP, yaw).scaled(Vector3.ONE * float(e[3]))
			rocks.append([Transform3D(b, Vector3(x, y + 0.05 * float(e[3]), z)), 0])
			continue
		if not _trees._by_type.has(kind):
			continue
		var list: Array = _trees._by_type[kind]
		var id: int = list[posmod(hash(Vector2(x, z)), list.size())]
		var v: Dictionary = _trees._vars[id]
		var s: float = v["k"] * float(e[3])
		if not by_variant.has(id):
			by_variant[id] = []
		by_variant[id].append([Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3.ONE * s), Vector3(x, y - 0.25, z)), 0])
		var w: float = v["w"] * s
		cards.append([Transform3D(Basis.from_scale(Vector3(w, v["h"] * s, w)), Vector3(x, y - 0.25, z)), id])
	var box := AABB(Vector3(key.x * CELL - 20.0, lo - 2.0, key.y * CELL - 20.0), Vector3(CELL + 40.0, hi - lo + 60.0, CELL + 40.0))
	var node := Node3D.new()
	var near: Array = []
	for id in by_variant:
		var mi := _multi(_trees._vars[id]["mesh"], by_variant[id], null, box)
		node.add_child(mi)
		near.append(mi)
	if not cards.is_empty():
		for mat in _trees._card_mats:
			node.add_child(_multi(_trees._card_mesh, cards, mat, box))
	if not rocks.is_empty() and _scatter != null:
		var mi := _multi(_scatter._meshes[0], rocks, null, box)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visibility_range_end = 450.0
		mi.visibility_range_end_margin = CELL
		node.add_child(mi)
	add_child(node)
	_nodes[key] = {"node": node, "near": near}
	_timer = 0.0


func _process(delta: float) -> void:
	if _trees == null or not _trees._ready_ok:
		return
	for i in 4:
		if _todo.is_empty():
			break
		var key: Vector2i = _todo.keys()[0]
		_todo.erase(key)
		_build(key)
	_timer -= delta
	if _timer > 0.0:
		return
	_timer = 0.25
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var p := Vector2(cam.global_position.x, cam.global_position.z)
	var zoom := clampf(tan(deg_to_rad(37.5)) / tan(deg_to_rad(cam.fov * 0.5)), 1.0, 6.0)
	var reach: float = TreeSystem.NEAR_M * zoom + CELL   # full meshes only close by, the cards do the rest
	for key in _nodes:
		var shown: bool = p.distance_to((Vector2(key) + Vector2(0.5, 0.5)) * CELL) < reach
		for mi in _nodes[key]["near"]:
			(mi as Node3D).visible = shown
