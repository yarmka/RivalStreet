extends RefCounted
## Undo / redo of the city editor. One step = a list of changes:
## {area, cat, id, index, before, after}   (before / after = the element's value, null = it does not exist)
## Kept while the game runs (also after leaving the editor); cleared when the project is loaded again.

const Project = preload("res://world/editor/CityProject.gd")
const LIMIT := 200

static var _undo: Array = []
static var _redo: Array = []
static var _revision := -1
static var terrain: Node = null   # RivalTerrain while the editor is open


static func sync() -> void:
	Project.ensure_loaded()
	if _revision != Project.revision:
		_undo.clear()
		_redo.clear()
		_revision = Project.revision


## Deletes elements ([{area, cat, id}]) as one step. Returns how many went.
static func delete(list: Array) -> int:
	sync()
	var step: Array = []
	for e in list:
		var at := Project.index_of(e["area"], e["cat"], e["id"])
		if at < 0:
			continue
		var value = Project.items(e["area"], e["cat"])[at]["v"]
		step.append({"area": e["area"], "cat": e["cat"], "id": e["id"], "index": at, "before": value, "after": null})
		Project.remove_item(e["area"], e["cat"], e["id"])
	if not step.is_empty():
		push(step)
	return step.size()


## Records a step that has already been applied.
static func push(step: Array) -> void:
	sync()
	_undo.append(step)
	if _undo.size() > LIMIT:
		_undo.pop_front()
	_redo.clear()


static func can_undo() -> bool:
	return not _undo.is_empty()


static func can_redo() -> bool:
	return not _redo.is_empty()


static func undo() -> int:
	sync()
	if _undo.is_empty():
		return 0
	var step: Array = _undo.pop_back()
	for i in range(step.size() - 1, -1, -1):   # backwards: every index is right again
		_apply_change(step[i], step[i]["before"])
	_redo.append(step)
	return step.size()


static func redo() -> int:
	sync()
	if _redo.is_empty():
		return 0
	var step: Array = _redo.pop_back()
	for c in step:
		_apply_change(c, c["after"])
	_undo.append(step)
	return step.size()


static func _apply_change(c: Dictionary, value: Variant) -> void:
	if c.has("paint"):   # a painted ground tile
		var t: Vector2i = c["paint"]
		terrain.paint.restore(t, value)
		terrain.paint.upload([t, t - Vector2i(1, 0), t - Vector2i(0, 1), t - Vector2i.ONE])
		terrain.refresh_vegetation(Rect2(terrain.node_pos(t.x * 80, t.y * 80), Vector2.ONE * 80.0 * (terrain.node_pos(1, 0).x - terrain.node_pos(0, 0).x)), false)
		return
	if c.has("veg"):   # painted trees / rocks of one cell
		terrain.veg.set_cell(c["veg"], (value as Array).duplicate())
		return
	if c.has("tile"):   # a sculpted terrain tile
		var key: Vector2i = c["tile"]
		terrain.detail.restore(key, value)
		var around := [key, key - Vector2i(1, 0), key - Vector2i(0, 1), key - Vector2i.ONE]
		terrain.detail.upload(around.filter(func(k): return terrain.detail.heights.has(k) or k == key))
		terrain.terrain_changed([key])
		return
	if value == null:
		Project.remove_item(c["area"], c["cat"], c["id"])
	elif not Project.set_item(c["area"], c["cat"], c["id"], value):
		Project.insert_item(c["area"], c["cat"], c["id"], value, c["index"])


## Keys ("area/cat/id") of elements deleted and not restored: the city still draws them until the map is entered again.
static func deleted_keys() -> Array:
	sync()
	var gone := {}
	for step in _undo:
		for c in step:
			if not c.has("area"):
				continue
			var key := "%s/%s/%d" % [c["area"], c["cat"], c["id"]]
			if c["after"] == null:
				gone[key] = true
			else:
				gone.erase(key)
	return gone.keys()
