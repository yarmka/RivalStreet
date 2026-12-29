extends RefCounted
## RivalStreet phone settings store (separate from the game settings). Saved to user://phone_settings.cfg.
## Use through:  const PS = preload("res://ui/PhoneSettings.gd")   PS.get_value("wall_dim"),  PS.set_value("clock_24h", true)
## Every change calls PhoneSystem.apply_phone_settings() (group "phone_system") so the phone updates live.

const PATH := "user://phone_settings.cfg"
const WALL_PATH := "user://phone_wallpaper.png"
const MAX_WALL_SIDE := 1600
const WALL_COUNT := 6   # = PhoneIcons.WALLS.size()

const DEFAULTS := {
	"custom_wall": false,    # a wallpaper picked from the device gallery is in use
	"wall_dim": 0.0,         # 0 .. 0.7  darkens the wallpaper
	"wall_blur": false,      # (reserved: soft dim layer behind the icons)
	"brightness": 1.0,       # 0.4 .. 1.0 phone screen brightness
	"clock_24h": false,
	"show_date": true,
	"show_app_names": true,
	"touch_sound": true,
	"haptics": true,
	"accent": 0,             # index in ACCENTS
	"wall_img": -1,          # index in PhoneIcons.WALLS; -1 = not chosen yet (picked randomly once)
}
const ACCENTS: Array[Color] = [
	Color(0.2314, 0.5098, 0.9647), Color(0.1333, 0.6275, 0.4196), Color(0.0549, 0.6471, 0.7176),
	Color(0.8510, 0.6039, 0.1686), Color(0.4863, 0.4235, 0.9412), Color(0.8627, 0.2902, 0.2902),
]
const ACCENT_NAMES: Array[String] = ["أزرق", "أخضر", "سماوي", "ذهبي", "بنفسجي", "أحمر"]

static var _data: Dictionary = {}
static var _loaded := false
static var _wall_tex: Texture2D


static func _load() -> void:
	if _loaded:
		return
	_loaded = true
	_data = DEFAULTS.duplicate()
	var cf := ConfigFile.new()
	if cf.load(PATH) == OK:
		for k in DEFAULTS:
			if cf.has_section_key("phone", k):
				_data[k] = cf.get_value("phone", k)
	if int(_data["wall_img"]) < 0:   # first run only: random wallpaper, saved for good
		_data["wall_img"] = randi() % WALL_COUNT
		_save()


static func get_value(key: String) -> Variant:
	_load()
	return _data.get(key, DEFAULTS.get(key))


static func set_value(key: String, value: Variant, tree: SceneTree = null) -> void:
	_load()
	_data[key] = value
	_save()
	_notify(tree)


static func accent() -> Color:
	return ACCENTS[clampi(int(get_value("accent")), 0, ACCENTS.size() - 1)]


static func _save() -> void:
	var cf := ConfigFile.new()
	for k in _data:
		cf.set_value("phone", k, _data[k])
	cf.save(PATH)


static func _notify(tree: SceneTree) -> void:
	var t: SceneTree = tree if tree != null else (Engine.get_main_loop() as SceneTree)
	if t != null:
		t.call_group("phone_system", "apply_phone_settings")


## The wallpaper the phone shows: the picked image if there is one, else the built-in gradient `wall`.
static func wallpaper(default_tex: Texture2D) -> Texture2D:
	_load()
	if bool(_data["custom_wall"]):
		if _wall_tex == null:
			var img := Image.load_from_file(WALL_PATH)
			if img != null and not img.is_empty():
				_wall_tex = SafeTex.from_image(img)
			else:
				_data["custom_wall"] = false
		if _wall_tex != null:
			return _wall_tex
	return default_tex


## Reads the picked file (works with gallery paths on Android too), shrinks it, stores a private copy. Returns true on success.
static func import_wallpaper(path: String) -> bool:
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.size() < 16:
		return false
	var img := Image.new()
	var err := ERR_FILE_UNRECOGNIZED
	if bytes[0] == 0x89 and bytes[1] == 0x50:
		err = img.load_png_from_buffer(bytes)
	elif bytes[0] == 0xFF and bytes[1] == 0xD8:
		err = img.load_jpg_from_buffer(bytes)
	elif bytes[0] == 0x52 and bytes[1] == 0x49:
		err = img.load_webp_from_buffer(bytes)
	else:
		err = img.load_png_from_buffer(bytes)
	if err != OK or img.is_empty():
		return false
	var m: int = maxi(img.get_width(), img.get_height())
	if m > MAX_WALL_SIDE:
		var k: float = float(MAX_WALL_SIDE) / float(m)
		img.resize(int(img.get_width() * k), int(img.get_height() * k), Image.INTERPOLATE_LANCZOS)
	if img.save_png(WALL_PATH) != OK:
		return false
	_load()
	_wall_tex = SafeTex.from_image(img)
	_data["custom_wall"] = true
	_save()
	_notify(null)
	return true


static func reset_wallpaper() -> void:
	_load()
	_wall_tex = null
	_data["custom_wall"] = false
	if FileAccess.file_exists(WALL_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(WALL_PATH))
	_save()
	_notify(null)


static func reset_all() -> void:
	_load()
	var keep: int = int(_data["wall_img"])
	_data = DEFAULTS.duplicate()
	_data["wall_img"] = keep
	_wall_tex = null
	if FileAccess.file_exists(WALL_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(WALL_PATH))
	_save()
	_notify(null)
