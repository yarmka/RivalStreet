extends Node3D
## City editor, section 4: the assets placed by the editor. Item value = [asset id, x, y, z, yaw degrees, scale].

const Library = preload("res://world/editor/AssetLibrary.gd")
const Pose = preload("res://world/editor/EditorPose.gd")
const DistrictMask = preload("res://world/maps/rival/area1/DistrictMask.gd")
const Project = preload("res://world/editor/CityProject.gd")
const AREA := "area2"      # every placed asset is stored here, wherever it stands
const CAT := "assets"

var _live := {}            # item id -> {node, v}
var _protos := {}          # asset id -> Node3D kept out of the tree


func _ready() -> void:
	add_to_group("placed_assets")
	sync()


## The asset file changed: drop the cached model and the copies made from it.
func forget(asset: String) -> void:
	if _protos.get(asset) != null:
		(_protos[asset] as Node).free()
	_protos.erase(asset)
	for id in _live.keys():
		for e in Project.peek(AREA, CAT):
			if int(e["id"]) == id and String(e["v"][0]) == asset:
				(_live[id]["node"] as Node).queue_free()
				_live.erase(id)
	sync()


## A fresh copy of an asset, null when the file is gone.
func make(asset: String) -> Node3D:
	if not _protos.has(asset):
		_protos[asset] = Library.instantiate(asset)
	var proto: Node3D = _protos[asset]
	return proto.duplicate() as Node3D if proto != null else null


func size_of(asset: String) -> Vector3:
	if not _protos.has(asset):
		var n := make(asset)
		if n != null:
			n.free()
	var proto: Node3D = _protos.get(asset)
	return proto.get_meta("size") if proto != null else Vector3(2, 2, 2)


static func pose(node: Node3D, v: Array) -> void:
	node.position = Vector3(v[1], v[2], v[3])
	node.basis = Pose.rotation(v) * Basis.from_scale(Pose.scale_of(v))


## Makes the scene match the project (after add / move / delete / undo).
func sync() -> void:
	var seen := {}
	for e in Project.peek(AREA, CAT):
		var id := int(e["id"])
		var v: Array = e["v"]
		seen[id] = true
		if not _live.has(id):
			var node := make(String(v[0]))
			if node == null:
				continue
			add_child(node)
			_live[id] = {"node": node, "v": []}
		if _live[id]["v"] != v:
			pose(_live[id]["node"], v)
			_live[id]["v"] = v.duplicate()
	for id in _live.keys():
		if not seen.has(id):
			(_live[id]["node"] as Node).queue_free()
			_live.erase(id)
	_clear_plants()


## No wild grass, bushes or trees inside placed buildings (they were drawn hidden and cost frames).
func _clear_plants() -> void:
	var cells := {}
	for e in Project.peek(AREA, CAT):
		var v: Array = e["v"]
		if "tree" in String(v[0]).to_lower():
			continue
		var s := size_of(String(v[0])) * Pose.scale_of(v)
		if minf(s.x, s.z) < 3.0:
			continue
		var turn := Pose.rotation(v)
		for ix in int(s.x / 3.0) + 2:
			for iz in int(s.z / 3.0) + 2:
				var p := turn * Vector3(-s.x * 0.5 + ix * s.x / (int(s.x / 3.0) + 1), 0, -s.z * 0.5 + iz * s.z / (int(s.z / 3.0) + 1))
				cells[Vector2i(floori((v[1] + p.x) / 4.0), floori((v[3] + p.z) / 4.0))] = true
	if cells == DistrictMask.solid:
		return
	var changed := Rect2()
	for pair in [[cells, DistrictMask.solid], [DistrictMask.solid, cells]]:
		for c in pair[0]:
			if not pair[1].has(c):
				var r := Rect2(Vector2(c) * 4.0, Vector2(4, 4))
				changed = r if not changed.has_area() else changed.merge(r)
	DistrictMask.solid = cells   # a new dictionary: the vegetation threads read it
	if get_parent() != null and get_parent().has_method("refresh_vegetation"):
		get_parent().refresh_vegetation.call_deferred(changed, false)


func node_of(id: int) -> Node3D:
	return _live[id]["node"] if _live.has(id) else null


## Physics bodies of the placed assets (ground rays go through them).
func bodies() -> Array[RID]:
	var out: Array[RID] = []
	for e in _live.values():
		for b in (e["node"] as Node).find_children("*", "CollisionObject3D", true, false):
			out.append((b as CollisionObject3D).get_rid())
	return out


func _exit_tree() -> void:
	for p in _protos.values():
		if p != null:
			(p as Node).free()
	_protos.clear()
