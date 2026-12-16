@tool
extends EditorPlugin
## يشتغل لوحده كل ما تفتح المشروع في المحرر (لا تحتاج تشغّل شيء يدوياً).
## يضبط استيراد تكسترات الـ 3D: ضغط VRAM (ETC2/ASTC) + mipmaps + normal maps بصيغة RG.
## يعدّل فقط الملفات التي إعداداتها مختلفة (بعد أول مرة ما يلمس شيء) ويعيد استيرادها وحدها.
## المجلدات المشمولة فقط (الواجهة 2D والملصقات خارجها لأن ضغط VRAM يخرّب 2D).
## ملاحظة: تكسترات الأرض تُصلح نفسها وقت التشغيل أيضاً (MountainForest._with_mipmaps) حتى لو ما اشتغل هذا.

const INCLUDE_DIRS: Array[String] = [
	"res://assets/terrain/", "res://assets/forest/", "res://assets/map/", "res://assets/characters/",
	"res://assets/weapons/", "res://vehicles/", "res://garage/",
	# added: 3D textures that were never patched (they stayed on Godot's default import = bigger in VRAM)
	"res://assets/build/", "res://assets/mine/", "res://assets/npc/", "res://assets/character/",
]
## Largest side (px) of the textures in these folders. The characters' maps are 2048x2048 (5.6 MB of VRAM each with ASTC 4x4, 3-7 maps per
## skin) but a character is only a few hundred pixels tall on a phone screen: 1024 keeps the look and uses a quarter of the memory / bandwidth.
## Set a value to 0 to go back to the original size (the plugin then resets the import option). Sets Godot's "process/size_limit" (the .png / .jpg files are not touched).
const SIZE_LIMIT_DIRS: Dictionary = {"res://assets/characters/": 1024, "res://vehicles/": 1024}
const EXTS: Array[String] = ["png", "jpg", "jpeg", "webp"]
## ASTC 4x4 (أعلى جودة) للأرض والغابة والشخصيات، والباقي ETC2 (ذاكرة أقل)
const HIGH_QUALITY_DIRS: Array[String] = ["res://assets/terrain/", "res://assets/characters/", "res://assets/forest/"]


func _enter_tree() -> void:
	_run.call_deferred()


func _run() -> void:
	var fs: EditorFileSystem = EditorInterface.get_resource_filesystem()
	while fs.is_scanning():
		await get_tree().process_frame
	var files: PackedStringArray = PackedStringArray()
	for d in INCLUDE_DIRS:
		_scan(d, files)
	var changed: PackedStringArray = PackedStringArray()
	for f in files:
		if _patch(f + ".import", f):
			changed.append(f)
	if changed.size() > 0:
		print("RivalStreet Auto Import: ", changed.size(), " texture(s) set to VRAM compressed + mipmaps, reimporting...")
		fs.reimport_files(changed)


func _scan(dir_path: String, out: PackedStringArray) -> void:
	var d := DirAccess.open(dir_path)
	if d == null:
		return
	d.list_dir_begin()
	var n: String = d.get_next()
	while n != "":
		if not n.begins_with("."):
			var full: String = dir_path.path_join(n)
			if d.current_is_dir():
				_scan(full + "/", out)
			elif n.get_extension().to_lower() in EXTS:
				out.append(full)
		n = d.get_next()


func _is_normal(path: String) -> bool:
	var b: String = path.get_file().get_basename().to_lower()
	return b.contains("normal") or b.ends_with("_nrm") or b.ends_with("_n") or b.contains("_nor")


func _patch(import_path: String, img: String) -> bool:
	if not FileAccess.file_exists(import_path):
		return false
	var cfg := ConfigFile.new()
	if cfg.load(import_path) != OK:
		return false
	var hq: bool = false
	for p in HIGH_QUALITY_DIRS:
		if img.begins_with(p):
			hq = true
	# the terrain normal maps are read by a shader without the normal hint: keep them as normal colour images (no RG packing)
	var is_nrm: bool = _is_normal(img) and not img.begins_with("res://assets/terrain/")
	var want: Dictionary = {
		"compress/mode": 2,
		"compress/high_quality": hq,
		"mipmaps/generate": true,
		"compress/normal_map": 1 if is_nrm else 0,
	}
	for d in SIZE_LIMIT_DIRS.keys():
		if img.begins_with(String(d)):
			want["process/size_limit"] = int(SIZE_LIMIT_DIRS[d])
	var changed: bool = false
	for k in want.keys():
		if not cfg.has_section_key("params", k) or cfg.get_value("params", k) != want[k]:
			cfg.set_value("params", k, want[k])
			changed = true
	if changed:
		cfg.save(import_path)
	return changed
