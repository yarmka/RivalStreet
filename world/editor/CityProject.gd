extends RefCounted
## City editor, section 1: ONE project file that holds the whole city.
##   user://city/city.rscity                      the developer's working copy (read first)
##   res://world/maps/rival/city.rscity           the copy adopted into the project (read when there is no working copy)
##   neither                                      the game reads the original plan.json files (as before)
## The file is gzip JSON: every element of every area has a fixed "id", so an edit stays on the same element.
## It is only created by the first save: until then bake tools keep working on the originals.

const USER_DIR := "user://city_s60/"   # new folder: saves of the bigger map have other coordinates
const USER_FILE := USER_DIR + "city.rscity"
const BACKUP_DIR := USER_DIR + "backups/"
const RES_FILE := "res://world/maps/rival/city.rscity"
const SCENE_FILE := "res://world/maps/rival/city_edits.scn"
const VERSION := 1
const MAX_BACKUPS := 10
const BACKUP_EVERY := 60.0   # autosaves closer than this do not push older backups out
const AREAS := ["area1", "area2", "area3", "area4"]
const PLAN_PATH := "res://world/maps/rival/%s/plan.json"
const META_KEYS := ["y", "s", "du", "relief", "spawn", "spawn_y", "poly"]   # plain values, not lists of elements

static var _doc := {}        # empty = no project, the originals are used
static var _loaded := false
static var _last_backup := -1.0e9
static var dirty := false
static var revision := 0      # goes up every time the project is (re)loaded: the editor drops its undo list
static var source := "original"   # "user" / "res" / "original"


# ───────────── load ─────────────
static func ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	revision += 1
	preload("res://world/editor/CityMigrate75.gd").run()   # edits of the bigger map, converted once
	_doc = {}
	dirty = false
	source = "original"
	# in the Godot editor a newer project copy (brought from another machine) wins over the working copy
	if OS.has_feature("editor") and FileAccess.file_exists(USER_FILE) and FileAccess.file_exists(RES_FILE) \
			and FileAccess.get_modified_time(RES_FILE) > FileAccess.get_modified_time(USER_FILE) + 2 \
			and not read_file(RES_FILE).is_empty():
		_backup()
		DirAccess.remove_absolute(USER_FILE)
	if FileAccess.file_exists(USER_FILE):
		_doc = read_file(USER_FILE)
		if _doc.is_empty():   # damaged: keep it aside and take the newest good backup
			push_warning("CityProject: damaged file kept as city.rscity.bad")
			DirAccess.rename_absolute(USER_FILE, USER_FILE + ".bad")
			for b in backups():
				_doc = read_file(BACKUP_DIR + b)
				if not _doc.is_empty():
					break
		if not _doc.is_empty():
			source = "user"
			return
	if FileAccess.file_exists(RES_FILE):
		_doc = read_file(RES_FILE)
		if not _doc.is_empty():
			source = "res"
	elif ResourceLoader.exists(SCENE_FILE):   # only the scene was copied over: it carries the city
		var node: Node = (load(SCENE_FILE) as PackedScene).instantiate()
		_doc = _parse(node.get_meta("rscity", PackedByteArray()))
		node.free()
		if not _doc.is_empty():
			source = "res"


## {} when the file is missing, damaged or made by a newer version.
static func read_file(path: String) -> Dictionary:
	return _parse(FileAccess.get_file_as_bytes(path))


static func _parse(raw: PackedByteArray) -> Dictionary:
	if raw.size() < 18 or raw[0] != 0x1f or raw[1] != 0x8b:
		return {}
	var txt := raw.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP).get_string_from_utf8()
	var d = JSON.parse_string(txt)
	if not (d is Dictionary) or d.get("format", "") != "rscity" or int(d.get("version", 0)) > VERSION:
		return {}
	if not (d.get("areas") is Dictionary and d.get("terrain") is Dictionary):
		return {}
	return d


## The layout of one area, in the same shape as its plan.json (the builders do not care where it came from).
static func plan(path: String) -> Dictionary:
	ensure_loaded()
	var area := path.get_base_dir().get_file()
	if _doc.is_empty() or not _doc["areas"].has(area):
		return JSON.parse_string(FileAccess.get_file_as_string(path))
	_update_layout(area, path)
	var a: Dictionary = _doc["areas"][area]
	var out: Dictionary = (a["meta"] as Dictionary).duplicate(true)
	for cat in a["items"]:
		var list := []
		for e in a["items"][cat]:
			list.append(e["v"])
		out[cat] = list
	return out


## A newer building layout in the game files ("layout" in plan.json) replaces the buildings of a saved project.
static func _update_layout(area: String, path: String) -> void:
	var src: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	var a: Dictionary = _doc["areas"][area]
	if int(src.get("layout", 0)) <= int(a["meta"].get("layout", 0)):
		return
	var list := []
	for v in src["buildings"]:
		list.append({"id": int(_doc["next_id"]), "v": v})
		_doc["next_id"] = int(_doc["next_id"]) + 1
	a["items"]["buildings"] = list
	a["meta"]["layout"] = src["layout"]


# ───────────── elements ─────────────
## Builds the project from the original files (first save only).
static func _ensure_doc() -> void:
	ensure_loaded()
	if not _doc.is_empty():
		return
	var next := 1
	var areas := {}
	for area in AREAS:
		var src: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(PLAN_PATH % area))
		var meta := {}
		var items := {}
		for key in src:
			if key in META_KEYS or not (src[key] is Array):
				meta[key] = src[key]
				continue
			var list := []
			for v in src[key]:
				list.append({"id": next, "v": v})
				next += 1
			items[key] = list
		areas[area] = {"meta": meta, "items": items}
	_doc = {"format": "rscity", "version": VERSION, "next_id": next, "areas": areas,
		"terrain": {}, "paint": {}, "water": {}, "weather": {}, "spawns": {}}


static func items(area: String, cat: String) -> Array:
	_ensure_doc()
	return _doc["areas"][area]["items"].get(cat, [])


static func add_item(area: String, cat: String, value: Variant) -> int:
	_ensure_doc()
	var list: Dictionary = _doc["areas"][area]["items"]
	if not list.has(cat):
		list[cat] = []
	var id := int(_doc["next_id"])
	_doc["next_id"] = id + 1
	list[cat].append({"id": id, "v": value})
	dirty = true
	return id


static func set_item(area: String, cat: String, id: int, value: Variant) -> bool:
	for e in items(area, cat):
		if int(e["id"]) == id:
			e["v"] = value
			dirty = true
			return true
	return false


static func remove_item(area: String, cat: String, id: int) -> bool:
	var list := items(area, cat)
	for i in list.size():
		if int(list[i]["id"]) == id:
			list.remove_at(i)
			dirty = true
			return true
	return false


static func index_of(area: String, cat: String, id: int) -> int:
	var list := items(area, cat)
	for i in list.size():
		if int(list[i]["id"]) == id:
			return i
	return -1


## Puts a removed element back with its own id at its old place (undo).
static func insert_item(area: String, cat: String, id: int, value: Variant, at: int) -> void:
	_ensure_doc()
	var all: Dictionary = _doc["areas"][area]["items"]
	if not all.has(cat):
		all[cat] = []
	var list: Array = all[cat]
	list.insert(clampi(at, 0, list.size()), {"id": id, "v": value})
	dirty = true


## The same as items() without building the project from the originals: [] when there is no project.
static func peek(area: String, cat: String) -> Array:
	ensure_loaded()
	if _doc.is_empty() or not _doc["areas"].has(area):
		return []
	return _doc["areas"][area]["items"].get(cat, [])


# ───────────── templates (groups saved in the project) ─────────────
static func templates() -> Dictionary:
	ensure_loaded()
	return _doc.get("templates", {})


## An empty list removes the template.
static func set_template(name_: String, brush: Array) -> void:
	_ensure_doc()
	if not _doc.has("templates"):
		_doc["templates"] = {}
	if brush.is_empty():
		_doc["templates"].erase(name_)
	else:
		_doc["templates"][name_] = brush
	dirty = true


# ───────────── terrain (only the sculpted tiles are stored, see TerrainDetail) ─────────────
static func terrain_keys() -> Array:
	ensure_loaded()
	return [] if _doc.is_empty() else _doc["terrain"].keys()


static func terrain_value(key: String) -> Dictionary:
	ensure_loaded()
	return {} if _doc.is_empty() else _doc["terrain"].get(key, {})


static func set_terrain(key: String, value: Dictionary) -> void:
	_ensure_doc()
	if value.is_empty():
		_doc["terrain"].erase(key)
	else:
		_doc["terrain"][key] = value
	dirty = true


# ───────────── painting (section 6): "g" ground tiles, "veg" trees and rocks, "meta" ─────────────
static func paint_keys(section: String) -> Array:
	ensure_loaded()
	return [] if _doc.is_empty() else _doc.get("paint", {}).get(section, {}).keys()


static func paint_value(section: String, key: String, fallback: Variant) -> Variant:
	ensure_loaded()
	return fallback if _doc.is_empty() else _doc.get("paint", {}).get(section, {}).get(key, fallback)


## An empty value removes the key.
static func set_paint(section: String, key: String, value: Variant) -> void:
	_ensure_doc()
	if not _doc.has("paint"):
		_doc["paint"] = {}
	if not _doc["paint"].has(section):
		_doc["paint"][section] = {}
	if value.is_empty():
		_doc["paint"][section].erase(key)
	else:
		_doc["paint"][section][key] = value
	dirty = true


# ───────────── save / backups ─────────────
static func save(force_backup := false) -> Error:
	_ensure_doc()
	DirAccess.make_dir_recursive_absolute(BACKUP_DIR)
	var data := JSON.stringify(_doc, "", false, true).to_utf8_buffer().compress(FileAccess.COMPRESSION_GZIP)
	var tmp := USER_FILE + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_buffer(data)
	var werr := f.get_error()
	f.close()
	if werr != OK:
		return werr
	var now := Time.get_ticks_msec() / 1000.0
	if FileAccess.file_exists(USER_FILE) and (force_backup or now - _last_backup >= BACKUP_EVERY):
		_backup()
		_last_backup = now
	var err := DirAccess.rename_absolute(tmp, USER_FILE)
	if err == OK:
		dirty = false
		source = "user"
		if OS.has_feature("editor"):   # every save also goes into the project
			var res := FileAccess.open(RES_FILE, FileAccess.WRITE)
			if res == null:
				return FileAccess.get_open_error()
			res.store_buffer(data)
	return err


static func _backup() -> void:
	DirAccess.make_dir_recursive_absolute(BACKUP_DIR)
	DirAccess.copy_absolute(USER_FILE, BACKUP_DIR + "city_%d.rscity" % int(Time.get_unix_time_from_system() * 1000.0))
	var all := backups()
	for i in range(MAX_BACKUPS, all.size()):
		DirAccess.remove_absolute(BACKUP_DIR + all[i])


## Backup file names, newest first.
static func backups() -> Array:
	var out := []
	if DirAccess.dir_exists_absolute(BACKUP_DIR):
		for n in DirAccess.get_files_at(BACKUP_DIR):
			if n.ends_with(".rscity"):
				out.append(n)
	out.sort()
	out.reverse()
	return out


# ───────────── export / import / adopt ─────────────
static func export_to(path: String) -> Error:
	var err := save()
	if err != OK:
		return err
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_buffer(FileAccess.get_file_as_bytes(USER_FILE))
	return f.get_error()


## Replaces the working copy (also used to restore a backup). The old copy goes to the backups first.
static func import_from(path: String) -> Error:
	if read_file(path).is_empty():
		return ERR_FILE_CORRUPT
	var data := FileAccess.get_file_as_bytes(path)   # read before _backup(): it may delete the oldest backup
	if FileAccess.file_exists(USER_FILE):
		_backup()
	DirAccess.make_dir_recursive_absolute(USER_DIR)
	var f := FileAccess.open(USER_FILE, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_buffer(data)
	f.close()
	_loaded = false
	dirty = false
	return OK


## Back to the adopted / original city. The working copy is kept in the backups.
static func discard_user() -> void:
	if FileAccess.file_exists(USER_FILE):
		_backup()
		DirAccess.remove_absolute(USER_FILE)
	if OS.has_feature("editor"):   # back to the original: the project copies go too (kept in the backups above)
		for p in [RES_FILE, SCENE_FILE]:
			if FileAccess.file_exists(p):
				DirAccess.remove_absolute(p)
	_loaded = false
	dirty = false
	source = "original"


## Writes the city into the project. Only possible when the game runs from the Godot editor (res:// is read only otherwise).
static func adopt() -> Error:
	if not OS.has_feature("editor"):
		return ERR_UNAVAILABLE
	return export_to(ProjectSettings.globalize_path(RES_FILE))
