@tool
extends EditorScript
## Phone-friendly version of instrument_scripts.py. Open it in the script editor and press File > Run.
## 1st run: adds the timers. 2nd run: removes them.

const MARK := "# @rt"


func _run() -> void:
	var files: Array[String] = []
	_walk("res://", files)
	var undo_mode := false
	for f in files:
		if FileAccess.get_file_as_string(f).contains(MARK + "-end\n"):
			undo_mode = true
			break
	var count := 0
	for f in files:
		var src := FileAccess.get_file_as_string(f)
		var out := undo(src) if undo_mode else instrument(src, f.trim_prefix("res://"))
		if out != src:
			var w := FileAccess.open(f, FileAccess.WRITE)
			w.store_string(out)
			w.close()
			count += 1
	print("REMOVED timers from " if undo_mode else "ADDED timers to ", count, " scripts")
	EditorInterface.get_resource_filesystem().scan()


static func _walk(dir: String, out: Array[String]) -> void:
	for d in DirAccess.get_directories_at(dir):
		if not (d in ["addons", "tools", ".git", ".godot"]):
			_walk(dir.path_join(d), out)
	for n in DirAccess.get_files_at(dir):
		var p := dir.path_join(n)
		if n.ends_with(".gd") and p != "res://boot/ResourceTrace.gd":
			out.append(p)


static func instrument(src: String, rel: String) -> String:
	if src.contains(MARK) or src.begins_with("@tool"):
		return src
	var head := RegEx.create_from_string("^func (_process|_physics_process)\\((.*?)\\)\\s*(->\\s*void)?\\s*:\\s*(#.*)?$")
	var bare := RegEx.create_from_string("(?<![\\w.])super\\(")
	var lines := src.split("\n")
	var key := rel.md5_text().substr(0, 6)
	var out := PackedStringArray()
	var i := 0
	while i < lines.size():
		var m := head.search(lines[i])
		if m == null:
			out.append(lines[i])
			i += 1
			continue
		var j := i + 1
		var has_super := false
		while j < lines.size() and (lines[j] == "" or lines[j][0] in [" ", "\t", "#"]):
			has_super = has_super or bare.search(lines[j]) != null
			j += 1
		if has_super:
			out.append_array(lines.slice(i, j))
			i = j
			continue
		var fn := m.get_string(1)
		var args := PackedStringArray()
		for part in m.get_string(2).split(",", false):
			args.append(part.get_slice(":", 0).get_slice("=", 0).strip_edges())
		var inner := "__rt_%s_%s" % [fn.substr(1), key]
		var call_line := "%s(%s)" % [inner, ", ".join(args)]
		out.append_array(PackedStringArray([
			"func %s(%s) -> void:   # @rt" % [fn, m.get_string(2)],
			"\tif not ResourceTrace.pm_on:",
			"\t\t" + call_line,
			"\t\treturn",
			"\tvar __t: int = Time.get_ticks_usec()",
			"\t" + call_line,
			"\tResourceTrace.pt1(&\"%s %s\", __t)   # @rt-end" % [rel, fn],
			""]))
		out.append(lines[i].replace("func %s(" % fn, "func %s(" % inner))
		out.append_array(lines.slice(i + 1, j))
		i = j
	return "\n".join(out)


static func undo(src: String) -> String:
	var wrap := RegEx.create_from_string("func (_process|_physics_process)\\([^\\n]*# @rt\\n(?:[^\\n]*\\n)*?[^\\n]*# @rt-end\\n\\nfunc __rt_(?:process|physics_process)_[0-9a-f]{6}\\(")
	return wrap.sub(src, "func $1(", true)
