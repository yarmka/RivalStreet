extends RefCounted
## Writes the editor's work into one scene of the project: the placed objects as real nodes (meshes bundled),
## and the whole city data (terrain, paint, roads, buildings) as metadata "rscity" on the root.

const Library = preload("res://world/editor/AssetLibrary.gd")
const Placed = preload("res://world/editor/PlacedAssets.gd")
const Project = preload("res://world/editor/CityProject.gd")


static func bake() -> Error:
	if not OS.has_feature("editor"):
		return ERR_UNAVAILABLE   # res:// is read only in an exported game
	var root := Node3D.new()
	root.name = "CityEdits"
	root.set_meta("rscity", FileAccess.get_file_as_bytes(Project.RES_FILE))
	for e in Project.peek(Placed.AREA, Placed.CAT):
		var v: Array = e["v"]
		var node := Library.instantiate(String(v[0]))
		if node == null:
			continue
		node.name = "%s_%d" % [node.name, int(e["id"])]
		Placed.pose(node, v)
		root.add_child(node)
		_own(node, root)
	var ps := PackedScene.new()
	var err := ps.pack(root)
	if err == OK:
		err = ResourceSaver.save(ps, Project.SCENE_FILE, ResourceSaver.FLAG_BUNDLE_RESOURCES | ResourceSaver.FLAG_COMPRESS)
	root.free()
	return err


static func _own(node: Node, root: Node) -> void:
	node.scene_file_path = ""
	node.owner = root
	for c in node.get_children():
		_own(c, root)
