extends RefCounted
## RivalStreet phone settings store (separate from the game settings). Saved to user://phone_settings.cfg.
## Use through:  const PS = preload("res://ui/PhoneSettings.gd")   PS.get_value("wall_dim"),  PS.set_value("clock_24h", true)
## Every change calls PhoneSystem.apply_phone_settings() (group "phone_system") so the phone updates live.

const PATH := "user://phone_settings.cfg"
const WALL_PATH := "user://phone_wallpaper.png"
const MAX_WALL_SIDE := 1600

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
}
const ACCENTS: Array[Color] = [
	Color(0.26, 0.60, 0.98), Color(0.30, 0.80, 0.45), Color(0.96, 0.45, 0.65),
	Color(0.98, 0.70, 0.22), Color(0.62, 0.45, 0.98), Color(0.95, 0.32, 0.30),
]
const ACCENT_NAMES: Array[String] = ["أزرق", "أخضر", "وردي", "ذهبي", "بنفسجي", "أحمر"]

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


## The wallpaper the phone shows: the picked image if there is one, else the built-in gradient.
static func wallpaper(default_tex: Texture2D) -> Texture2D:
	_load()
	if bool(_data["custom_wall"]):
		if _wall_tex == null:
			var img := Image.load_from_file(WALL_PATH)
			if img != null and not img.is_empty():
				_wall_tex = ImageTexture.create_from_image(img)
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
	_wall_tex = ImageTexture.create_from_image(img)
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
	var keep: bool = false
	_data = DEFAULTS.duplicate()
	_wall_tex = null
	if FileAccess.file_exists(WALL_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(WALL_PATH))
	_save()
	_notify(null)
