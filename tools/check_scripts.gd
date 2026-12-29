## فحص كل سكربتات المشروع قبل التسليم (يطبع أي Parse Error / Compile Error):
##   godot --headless --path . --script res://tools/check_scripts.gd
## يحتاج الأصول (ريبو rivalstreet-assets) فوق المشروع، وإلا تظهر أخطاء preload للملفات الناقصة.
extends SceneTree
func _init() -> void:
	var files: PackedStringArray = []
	_walk("res://", files)
	var bad := 0
	for f in files:
		var s = ResourceLoader.load(f, "", ResourceLoader.CACHE_MODE_IGNORE)
		if s == null:
			print("LOADFAIL ", f)
			bad += 1
		elif s is GDScript and not (s as GDScript).can_instantiate() and (s as GDScript).get_instance_base_type() == &"":
			print("NOINST ", f)
	print("SCAN DONE files=", files.size(), " bad=", bad)
	quit()
func _walk(d: String, out: PackedStringArray) -> void:
	for n in DirAccess.get_directories_at(d):
		if n.begins_with(".") or n == "addons":
			continue
		_walk(d + n + "/", out)
	for f in DirAccess.get_files_at(d):
		if f.ends_with(".gd"):
			out.append(d + f)
