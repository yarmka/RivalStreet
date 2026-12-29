@tool
extends EditorScript
## Moves the city's model folders into res://city_assets/_city/ and updates the paths in the code.
## Run it inside the Godot editor (desktop or Android): open this file, then File > Run.
## An exported game cannot do this: its files are read only.
## 1) back up the project  2) close the other script tabs  3) run with DRY_RUN = true and read the Output
## 4) set DRY_RUN = false and run again  5) Project > Reload Current Project
## UNDO = true moves everything back.

const DRY_RUN := true
const UNDO := false
const MOVES := [
	["res://assets/city2", "res://city_assets/_city/city2"],
	["res://assets/map", "res://city_assets/_city/map"],
	["res://assets/airport", "res://city_assets/_city/airport"],
	["res://assets/build/barriers", "res://city_assets/_city/barriers"],
]
const TEXT := ["gd", "tscn", "tres", "gdshader", "gdshaderinc", "cfg", "godot", "json", "import"]


func _run() -> void:
	var moves: Array = []
	for m in MOVES:
		var from: String = m[1] if UNDO else m[0]
		var to: String = m[0] if UNDO else m[1]
		if not DirAccess.dir_exists_absolute(from):
			print("غير موجود، تخطّيته: ", from)
		elif DirAccess.dir_exists_absolute(to):
			printerr("المجلدان موجودان معاً، ما غيّرت أي شي: ", from, " و ", to)
			return
		else:
			moves.append([from, to])
	if moves.is_empty():
		print("ما فيه شي ينتقل")
		return
	var done: Array = []
	for m in moves:
		print("نقل: ", m[0], " -> ", m[1])
		if DRY_RUN:
			continue
		DirAccess.make_dir_recursive_absolute((m[1] as String).get_base_dir())
		var err := DirAccess.rename_absolute(m[0], m[1])
		if err != OK:
			printerr("فشل النقل (", error_string(err), "): ", m[0])
			for d in done:   # put back what already moved
				DirAccess.rename_absolute(d[1], d[0])
			return
		done.append(m)
	var changed := _rewrite("res://", moves)
	if DRY_RUN:
		print("تجربة فقط: ", changed, " ملف سيتعدل. غيّر DRY_RUN إلى false للتنفيذ")
		return
	print("تم. تعدل ", changed, " ملف. الآن: Project > Reload Current Project")
	if Engine.is_editor_hint():
		EditorInterface.get_resource_filesystem().scan()


func _rewrite(dir: String, moves: Array) -> int:
	var count := 0
	for folder in DirAccess.get_directories_at(dir):
		if not folder.begins_with(".") and not (dir == "res://" and folder == "tools"):
			count += _rewrite(dir.path_join(folder), moves)
	for file in DirAccess.get_files_at(dir):
		if not file.get_extension() in TEXT:
			continue
		var path := dir.path_join(file)
		var old := FileAccess.get_file_as_string(path)
		var new := old
		for m in moves:
			new = new.replace(m[0] + "/", m[1] + "/")
		if new == old:
			continue
		count += 1
		print("  ", path)
		if not DRY_RUN:
			var f := FileAccess.open(path, FileAccess.WRITE)
			if f == null:
				printerr("ما قدرت أكتب: ", path)
			else:
				f.store_string(new)
	return count
