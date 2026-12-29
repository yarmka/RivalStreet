extends RefCounted
class_name BakeCache
## بصمة الخبز: كل ما ينخبز (user://baked/) مربوط ببصمة واحدة تتحسب عند بداية اللعبة من:
##   رقم نسخة الخبز + نسخة اللعبة + رقم نسخة الأندرويد (versionCode) + نسخة المحرك + حجم/MD5 كل ملفات الماب والمدينة والغيوم والخبز.
## إذا تغيّر أي شي منها (تحديث من الجوال، تعديل بالماب، ملف انبدّل) المجلد كله ينمسح وينخبز من أول جديد، وإذا ما تغيّر شي يدخل بسرعة بدون إعادة خبز.
## على الجوال ملفات res:// داخل الـPCK: نقرأها عن طريق .remap إذا كان السكربت مترجم (gdc).

const FILE := "user://baked/fingerprint.json"
const ROOT := "user://baked/"
const VERSION := 1
const PLUGIN := "RivalStreetUpdater"
const DIRS: Array = [
	"res://world/city2", "res://world/maps/rival", "res://world/maps", "res://world/npc", "res://world/traffic",
	"res://boot", "res://world",
]
const EXTS: Array = ["gd", "gdc", "gdshader", "json", "tscn", "scn", "bin", "remap", "gdshaderinc"]
const SKIP: Array = ["ErrorLog.gd", "CrashGuard.gd", "GameMonitor.gd", "DeepTrace.gd", "ResourceTrace.gd", "CleanFps.gd"]   # ما تأثر على الخبز

static var _fp: String = ""
static var stale: bool = false      # true = البصمة تغيّرت (أو أول تشغيل): الخبز لازم ينعاد
static var first_install: bool = false
static var checked: bool = false


## يستدعى مرة عند بداية اللعبة (Boot). يمسح الخبز القديم لو تغيّرت البصمة.
static func check() -> bool:
	if checked:
		return not stale
	checked = true
	var fp: String = fingerprint()
	var saved: String = ""
	if FileAccess.file_exists(FILE):
		var f := FileAccess.open(FILE, FileAccess.READ)
		if f != null:
			var d: Variant = JSON.parse_string(f.get_as_text())
			f.close()
			if d is Dictionary and bool(d.get("complete", false)):
				saved = String(d.get("fp", ""))
	else:
		first_install = true
	stale = saved != fp
	if stale:
		print("[BAKE] fingerprint changed (or first run): wiping baked data")
		_wipe(ROOT)
		DirAccess.make_dir_recursive_absolute(ROOT)
		_write(fp, false)
	return not stale


## الخبز كله خلص بنجاح: نعلّم البصمة كاملة (التشغيل الجاي يدخل بدون خبز).
static func mark_done() -> void:
	if not checked:
		return
	_write(fingerprint(), true)
	stale = false


static func fingerprint() -> String:
	if _fp != "":
		return _fp
	var parts := PackedStringArray()
	parts.append("v%d" % VERSION)
	parts.append(str(ProjectSettings.get_setting("application/config/version", "")))
	parts.append(Engine.get_version_info().get("string", "") as String)
	if OS.get_name() == "Android" and Engine.has_singleton(PLUGIN):
		var p: Object = Engine.get_singleton(PLUGIN)
		parts.append("code%d" % int(p.call("get_version_code")))
	for dir in DIRS:
		parts.append_array(_scan(dir))
	_fp = "|".join(parts).md5_text()
	return _fp


static func _scan(dir: String) -> PackedStringArray:
	var out := PackedStringArray()
	var da := DirAccess.open(dir)
	if da == null:
		return out
	var names: PackedStringArray = da.get_files()
	names.sort()
	for n in names:
		var base: String = n.get_basename() if n.get_extension() == "remap" else n
		if SKIP.has(base) or not EXTS.has(n.get_extension()):
			continue
		var path: String = dir.path_join(n)
		out.append(n + ":" + _file_sig(path))
	return out


static func _file_sig(path: String) -> String:
	var target: String = path
	if path.ends_with(".remap"):
		var t: String = _remap_target(path)
		if t != "":
			target = t
	if not FileAccess.file_exists(target):
		return "x"
	return FileAccess.get_md5(target)


static func _remap_target(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var txt: String = f.get_as_text()
	f.close()
	var i: int = txt.find("path=\"")
	if i < 0:
		return ""
	var j: int = txt.find("\"", i + 6)
	return txt.substr(i + 6, j - i - 6) if j > i else ""


static func _write(fp: String, complete: bool) -> void:
	DirAccess.make_dir_recursive_absolute(ROOT)
	var f := FileAccess.open(FILE, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"fp": fp, "complete": complete, "time": Time.get_unix_time_from_system()}))
		f.close()


static func _wipe(dir: String) -> void:
	var da := DirAccess.open(dir)
	if da == null:
		return
	for sub in da.get_directories():
		_wipe(dir.path_join(sub))
		DirAccess.remove_absolute(dir.path_join(sub))
	for fl in da.get_files():
		DirAccess.remove_absolute(dir.path_join(fl))
