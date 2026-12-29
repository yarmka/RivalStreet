@tool
extends RefCounted
## Per-script timing for the performance recording, run INSIDE the Godot editor (no Python): the same job as tools/instrument_scripts.py.
## Wraps every top-level `func _process(...)` / `func _physics_process(...)` with a timer that reports to ResourceTrace.pt1()
## (section [7] of the performance recording). The timers count only while the recording runs (ResourceTrace.pm_on).
## Use: open tools/instrument_on.gd in the script editor -> File -> Run (Ctrl+Shift+X). Record. Then run tools/instrument_off.gd.
## Skips: addons/, tools/, @tool scripts, boot/ResourceTrace.gd, inner classes, and any function that calls a bare super(...).
## Safe to run twice. The first time a file is changed, its original is copied to res://.rt_backup/ (a dot folder: Godot ignores it).

const SKIP_DIRS: Array = ["addons", "tools", ".git", ".godot", ".rt_backup"]
const BACKUP_DIR: String = "res://.rt_backup/"

static var _func_re: RegEx
static var _super_re: RegEx
static var _wrap_re: RegEx
static var _name_re: RegEx


static func _init_regex() -> void:
	if _func_re != null:
		return
	_func_re = RegEx.create_from_string(r"^func (_process|_physics_process)\((.*?)\)\s*(->\s*void)?\s*:\s*(#.*)?$")
	_super_re = RegEx.create_from_string(r"(?<![\w.])super\(")
	_wrap_re = RegEx.create_from_string(r"func (_process|_physics_process)\([^\n]*# @rt\n(?:[^\n]*\n)*?[^\n]*# @rt-end\n\nfunc __rt_(?:process|physics_process)_[0-9a-f]{6}\(")
	_name_re = RegEx.create_from_string(r"^\s*([A-Za-z_]\w*)")


## Names of the parameters of a function header ("delta: float, x := 1" -> "delta, x").
static func _names(params: String) -> String:
	var out := PackedStringArray()
	for part in params.split(","):
		var m: RegExMatch = _name_re.search(part)
		if m != null:
			out.append(m.get_string(1))
	return ", ".join(out)


## Returns [new text, number of wrapped functions].
static func instrument(src: String, rel: String) -> Array:
	if src.contains("# @rt"):
		return [src, 0]
	var lines: PackedStringArray = src.split("\n")
	var key: String = rel.md5_text().substr(0, 6)
	var out := PackedStringArray()
	var i: int = 0
	var n: int = 0
	while i < lines.size():
		var m: RegExMatch = _func_re.search(lines[i])
		if m == null:
			out.append(lines[i])
			i += 1
			continue
		var j: int = i + 1   # the body: until the next line that starts at column 0 (not a comment / blank)
		while j < lines.size() and (lines[j] == "" or lines[j][0] in " \t#"):
			j += 1
		var bare: bool = false
		for k in range(i + 1, j):
			if _super_re.search(lines[k]) != null:
				bare = true
				break
		if bare:
			print("   skipped (bare super): %s %s" % [rel, m.get_string(1)])
			for k in range(i, j):
				out.append(lines[k])
			i = j
			continue
		var fn: String = m.get_string(1)
		var params: String = m.get_string(2)
		var inner: String = "__rt_%s_%s" % [fn.substr(1), key]
		var call_txt: String = "%s(%s)" % [inner, _names(params)]
		out.append("func %s(%s) -> void:   # @rt" % [fn, params])
		out.append("\tif not ResourceTrace.pm_on:")
		out.append("\t\t" + call_txt)
		out.append("\t\treturn")
		out.append("\tvar __t: int = Time.get_ticks_usec()")
		out.append("\t" + call_txt)
		out.append("\tResourceTrace.pt1(&\"%s %s\", __t)   # @rt-end" % [rel, fn])
		out.append("")
		out.append("func " + inner + lines[i].substr(5 + fn.length()))   # the original function, renamed
		for k in range(i + 1, j):
			out.append(lines[k])
		i = j
		n += 1
	return ["\n".join(out), n]


## Returns [new text, number of restored functions].
static func undo(src: String) -> Array:
	var n: int = _wrap_re.search_all(src).size()
	if n == 0:
		return [src, 0]
	return [_wrap_re.sub(src, "func $1(", true), n]


static func run(undo_mode: bool, root: String = "res://") -> Dictionary:
	_init_regex()
	var stats := {"files": 0, "funcs": 0, "errors": 0}
	_walk(root, root, undo_mode, stats)
	print("[instrument] %s %d functions in %d files (%d errors)" % ["restored" if undo_mode else "wrapped", stats["funcs"], stats["files"], stats["errors"]])
	if undo_mode:
		var left: int = _count_left(root)
		if left > 0:
			print("[instrument] WARNING: %d files still contain '# @rt'. Restore them from res://.rt_backup/" % left)
	if Engine.is_editor_hint():
		EditorInterface.get_resource_filesystem().scan()
		print("[instrument] if the editor asks about files changed on disk: choose Reload.")
	return stats


static func _walk(dir_path: String, root: String, undo_mode: bool, stats: Dictionary) -> void:
	var d := DirAccess.open(dir_path)
	if d == null:
		return
	d.list_dir_begin()
	var name: String = d.get_next()
	var dirs: Array = []
	var files: Array = []
	while name != "":
		if d.current_is_dir():
			if not SKIP_DIRS.has(name) and not name.begins_with("."):
				dirs.append(name)
		elif name.ends_with(".gd") and name != "ResourceTrace.gd":
			files.append(name)
		name = d.get_next()
	d.list_dir_end()
	for f in files:
		_file(dir_path.path_join(f), root, undo_mode, stats)
	for sub in dirs:
		_walk(dir_path.path_join(sub), root, undo_mode, stats)


static func _file(path: String, root: String, undo_mode: bool, stats: Dictionary) -> void:
	var raw: String = FileAccess.get_file_as_string(path)
	if raw == "":
		return
	var src: String = raw.replace("\r\n", "\n")
	if src.strip_edges(true, false).begins_with("@tool") or src.substr(0, 200).contains("\n@tool"):
		return
	var rel: String = path.trim_prefix(root)
	var res: Array = undo(src) if undo_mode else instrument(src, rel)
	if int(res[1]) == 0:
		return
	if not undo_mode:
		var bak: String = BACKUP_DIR + rel
		if not FileAccess.file_exists(bak):
			DirAccess.make_dir_recursive_absolute(bak.get_base_dir())
			var bf := FileAccess.open(bak, FileAccess.WRITE)
			if bf != null:
				bf.store_string(raw)
				bf.close()
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		print("[instrument] cannot write %s" % path)
		stats["errors"] = int(stats["errors"]) + 1
		return
	f.store_string(String(res[0]))
	f.close()
	stats["files"] = int(stats["files"]) + 1
	stats["funcs"] = int(stats["funcs"]) + int(res[1])


static func _count_left(root: String) -> int:
	var c: int = 0
	var stack: Array = [root]
	while not stack.is_empty():
		var p: String = stack.pop_back()
		var d := DirAccess.open(p)
		if d == null:
			continue
		d.list_dir_begin()
		var name: String = d.get_next()
		while name != "":
			if d.current_is_dir():
				if not SKIP_DIRS.has(name) and not name.begins_with("."):
					stack.append(p.path_join(name))
			elif name.ends_with(".gd") and name != "ResourceTrace.gd":
				if FileAccess.get_file_as_string(p.path_join(name)).contains("# @rt"):
					c += 1
			name = d.get_next()
		d.list_dir_end()
	return c
