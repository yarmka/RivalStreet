extends RefCounted
## المصدر الوحيد لبيانات اللاعب (الاسم + لون المجسم). كل أجزاء اللعبة تقرأ منه:
##   const PP = preload("res://ui/PlayerProfile.gd")
##   PP.player_name        -> الاسم الحالي (يُحمَّل من الملف تلقائياً)
##   PP.get_color()        -> لون المجسم الحالي
##   PP.commit(name, idx)  -> يحفظ الملف ويُبلغ كل من يسمع
## أي Node يريد أن يتحدّث لحظياً عند التغيير يضيف نفسه لمجموعة "profile_listeners" ويعرّف الدالة _on_profile_changed().
## يُحفظ الملف في user://player_profile.cfg (نفس الملف والمفاتيح القديمة، فلا يضيع شيء من بيانات اللاعب).

const PATH: String = "user://player_profile.cfg"
const DEFAULT_NAME: String = "Player"
const MAX_NAME: int = 16

## ألوان المجسم (أزرق، أحمر، أخضر، برتقالي، بنفسجي، وردي، أبيض)
const COLORS: Array[Color] = [
	Color(0.30, 0.72, 0.95), Color(0.92, 0.22, 0.27), Color(0.18, 0.72, 0.28),
	Color(0.95, 0.58, 0.15), Color(0.58, 0.30, 0.95), Color(0.95, 0.38, 0.70),
	Color(0.93, 0.94, 0.96),
]

static var player_name: String = DEFAULT_NAME
## The only player name that gets the developer tools (settings > الأخطاء, the performance tests) and unlimited money.
const DEV_NAME: String = "yarm"


## true when the current player name is "yarm" (not case sensitive). Used by Wallet and the settings screen.
static func is_dev() -> bool:
	load_profile()
	return player_name.strip_edges().to_lower() == DEV_NAME
static var color_index: int = 0
## السكن المختار: ybot / swat (معرّفات CharacterSkin.SKINS)
static var skin_id: StringName = &"ybot"
static var _loaded: bool = false
const AVATAR_PATH: String = "user://avatar.jpg"
const AVATAR_SIZE: int = 128
## صورة الملف الشخصي (مربعة 128px تُحفظ jpg) وبياناتها الجاهزة للإرسال للاعبين الآخرين.
static var avatar: Texture2D = null
static var avatar_bytes: PackedByteArray = PackedByteArray()


static func load_profile() -> void:
	if _loaded:
		return
	_loaded = true
	if FileAccess.file_exists(AVATAR_PATH):
		avatar_bytes = FileAccess.get_file_as_bytes(AVATAR_PATH)
		avatar = texture_from_bytes(avatar_bytes)
	var cfg := ConfigFile.new()
	if cfg.load(PATH) == OK:
		player_name = _clean(str(cfg.get_value("profile", "name", DEFAULT_NAME)))
		color_index = clampi(int(cfg.get_value("profile", "appearance", 0)), 0, COLORS.size() - 1)
		skin_id = CharacterSkin.normalize_id(StringName(str(cfg.get_value("profile", "skin", "ybot"))))


static func get_color() -> Color:
	load_profile()
	return COLORS[clampi(color_index, 0, COLORS.size() - 1)]


## يحفظ الاسم واللون ويُبلغ اللعبة كلها. لا يفعل شيئاً إذا لم يتغير شيء.
static func commit(new_name: String, new_color_index: int) -> void:
	load_profile()
	var n: String = _clean(new_name)
	var c: int = clampi(new_color_index, 0, COLORS.size() - 1)
	if n == player_name and c == color_index:
		return
	player_name = n
	color_index = c
	_save()
	_notify()


static func texture_from_bytes(b: PackedByteArray) -> Texture2D:
	if b.is_empty() or b.size() > 80000:
		return null
	var img := Image.new()
	if img.load_jpg_from_buffer(b) != OK or img.is_empty():
		return null
	return SafeTex.from_image(img)


## يحمّل صورة من الجهاز، يقصّها مربعة ويصغّرها ويحفظها، ثم يُبلغ اللعبة. يرجع true إذا نجح.
static func set_avatar_from_path(path: String) -> bool:
	load_profile()
	var img := Image.new()
	var err := img.load(path)
	if err != OK:
		var raw := FileAccess.get_file_as_bytes(path)
		if raw.is_empty():
			return false
		err = img.load_png_from_buffer(raw)
		if err != OK:
			err = img.load_jpg_from_buffer(raw)
		if err != OK:
			err = img.load_webp_from_buffer(raw)
		if err != OK:
			return false
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGB8)
	var side := mini(img.get_width(), img.get_height())
	img = img.get_region(Rect2i((img.get_width() - side) / 2, (img.get_height() - side) / 2, side, side))
	img.resize(AVATAR_SIZE, AVATAR_SIZE, Image.INTERPOLATE_LANCZOS)
	if img.save_jpg(AVATAR_PATH, 0.85) != OK:
		return false
	avatar_bytes = FileAccess.get_file_as_bytes(AVATAR_PATH)
	avatar = SafeTex.from_image(img)
	_notify()
	return true


## يحفظ السكن المختار ويُبلغ اللعبة كلها (اللاعب المحلي يبدّل مجسمه فوراً).
static func set_skin(id: StringName) -> void:
	load_profile()
	id = CharacterSkin.normalize_id(id)
	if id == skin_id:
		return
	skin_id = id
	_save()
	_notify()


static func _clean(raw: String) -> String:
	var n: String = raw.strip_edges()
	if n.length() > MAX_NAME:
		n = n.substr(0, MAX_NAME).strip_edges()
	if n.is_empty():
		return DEFAULT_NAME
	return n


static func _save() -> void:
	var cfg := ConfigFile.new()
	cfg.load(PATH) # نحتفظ بأي مفاتيح أخرى موجودة في الملف
	cfg.set_value("profile", "name", player_name)
	cfg.set_value("profile", "appearance", color_index)
	cfg.set_value("profile", "skin", String(skin_id))
	cfg.save(PATH)


static func _notify() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null:
		tree.call_group("profile_listeners", "_on_profile_changed")


# ───────────────────────── مظهر المجسم ─────────────────────────

## يضبط خامة واحدة بلون المجسم: مطفية تقريباً بدون معدن ولا لمعة قوية (لا انعكاسات مزعجة).
## المفاصل (Alpha_Joints) أغمق قليلاً من الجسم ليبقى شكل المجسم مقروءاً.
static func style_material(mat: StandardMaterial3D, color: Color, is_joint: bool = false) -> void:
	mat.albedo_texture = null
	mat.albedo_color = color.darkened(0.35) if is_joint else color
	mat.metallic = 0.0
	mat.metallic_specular = 0.08
	mat.roughness = 0.92
	mat.rim_enabled = false
	mat.clearcoat_enabled = false
	mat.emission_enabled = false


static func is_joint_material(mat: Material) -> bool:
	return mat != null and mat.resource_name.to_lower().contains("joint")


## يلوّن مجسماً كاملاً بخامات جديدة (يُستعمل في معاينة البروفايل).
static func apply_skin_to_model(node: Node, color: Color) -> void:
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		var mi := node as MeshInstance3D
		for surface in range(mi.mesh.get_surface_count()):
			var original: Material = mi.mesh.surface_get_material(surface)
			var fresh := StandardMaterial3D.new()
			style_material(fresh, color, is_joint_material(original))
			fresh.specular_mode = BaseMaterial3D.SPECULAR_DISABLED # المعاينة بدون أي لمعان
			fresh.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
			mi.set_surface_override_material(surface, fresh)
	for child in node.get_children():
		apply_skin_to_model(child, color)
