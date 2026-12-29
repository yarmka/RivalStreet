extends RefCounted
## قاعدة بيانات الملصقات (المصدر الوحيد): قائمة الملصقات + حدود التحكم + قيم الوضع الافتراضية.
## تقرأ منها لوحة الكراج (التبويب)، ونظام الـ Decal على السيارة، وحفظ الملصقات لكل سيارة.
## الاستخدام:  const StickerDB = preload("res://ui/StickerDB.gd")
##   StickerDB.thumb(id)             -> أيقونة مصغّرة لمربعات التبويب
##   StickerDB.texture(id)           -> الصورة الكاملة للـ Decal
##   StickerDB.ids_in("خطوط")        -> معرّفات تصنيف معيّن
##   StickerDB.default_placement(id) -> Dictionary بكل قيم التحكم (حجم، زاوية، شفافية ...)
##   StickerDB.sanitize(dict)        -> يصحّح أي وضع محفوظ (قيم ناقصة/خارج الحدود) أو يرجع {} لو الملصق غير موجود
## لإضافة ملصق: ضع الصورة في assets/stickers/ والمصغّرة في ui/icons/stickers/ (نفس الاسم) وأضف سطراً في LIST.

const FULL_DIR := "res://assets/stickers/%s.png"
const THUMB_DIR := "res://ui/icons/stickers/%s.png"

## ترتيب التصنيفات في التبويب
## "مخصص" = صور المستخدم من معرض الجوال (تُحفظ في user://my_stickers/)
const CUSTOM_CAT := "مخصص"
const CUSTOM_PREFIX := "my_"
const CUSTOM_DIR := "user://my_stickers/"
const CUSTOM_INDEX := "user://my_stickers/index.json"
const CUSTOM_MAX_SIDE := 1024       # الصورة تُصغَّر لهذا الحد (الضلع الأطول)
const CUSTOM_THUMB_SIDE := 192
const CUSTOM_MAX_COUNT := 60
const CATEGORIES: Array[String] = ["سباق", "خطوط", "لهب", "أنمي", "شعارات", "نقوش", "مخصص"]

## الطول الافتراضي للضلع الأطول بالمتر + السطح المقترح عند أول إضافة (المستخدم يقدر يغيّرهما بعدها)
const CAT_DEFAULTS: Dictionary = {
	"سباق": {"len": 0.70, "surface": "left"},
	"خطوط": {"len": 1.20, "surface": "left"},
	"لهب": {"len": 0.80, "surface": "left"},
	"أنمي": {"len": 0.45, "surface": "left"},
	"شعارات": {"len": 0.35, "surface": "hood"},
	"نقوش": {"len": 0.50, "surface": "roof"},
	"مخصص": {"len": 0.50, "surface": "left"},
}
const FALLBACK_DEFAULT: Dictionary = {"len": 0.60, "surface": "left"}

## أسطح السيارة التي يُسقَط عليها الملصق (اتجاه الإسقاط الفعلي يُحدَّد في نظام الـ Decal)
const SURFACES: Array = [
	{"id": "left", "name": "الجانب الأيسر"},
	{"id": "right", "name": "الجانب الأيمن"},
	{"id": "hood", "name": "الكبوت"},
	{"id": "roof", "name": "السقف"},
	{"id": "trunk", "name": "الشنطة"},
]

## ---- حدود قيم التحكم (نفس الحدود تستخدمها المنزلقات وsanitize) ----
const MAX_PER_CAR: int = 100000      ## عملياً بلا حد (الملصقات تُدمج بصورة واحدة لكل سطح)
const UV_MIN: float = -1.0            ## موضع الملصق على السطح، -1..1 من مركز السطح
const UV_MAX: float = 1.0
const SCALE_MIN: float = 0.05
const SCALE_MAX: float = 4.0
const STRETCH_MIN: float = 0.2        ## تمطيط العرض/الطول كل على حدة (فوق الحجم العام)
const STRETCH_MAX: float = 3.0
const ROT_MIN: float = -180.0         ## الزاوية بالدرجات
const ROT_MAX: float = 180.0
const OPACITY_MIN: float = 0.0
const OPACITY_MAX: float = 1.0
const TINT_MIN: float = 0.0           ## مقدار مزج اللون المختار مع لون الملصق الأصلي
const TINT_MAX: float = 1.0
const GLOW_MIN: float = 0.0           ## توهّج (Emission) الملصق، 0 = بدون
const GLOW_MAX: float = 4.0
const DEPTH_MIN: float = 0.05         ## عمق الإسقاط بالمتر (يتحكم بكم ينزل الملصق على الانحناءات)
const DEPTH_MAX: float = 1.0
const LAYER_MAX: int = 99             ## ترتيب الطبقات: الأكبر فوق

## id, name (عربي), cat, w, h (أبعاد الصورة بالبكسل)
const LIST: Array = [
	{"id": "gt_performance", "name": "GT Performance", "cat": "سباق", "w": 704, "h": 212},
	{"id": "hex_stripe", "name": "خط سداسيات", "cat": "سباق", "w": 373, "h": 263},
	{"id": "lightning_black", "name": "برق", "cat": "سباق", "w": 491, "h": 960},
	{"id": "wing_blue", "name": "جناح أزرق", "cat": "سباق", "w": 588, "h": 588},
	{"id": "blades_red_01", "name": "شفرة 1", "cat": "خطوط", "w": 620, "h": 282},
	{"id": "blades_red_02", "name": "شفرة 2", "cat": "خطوط", "w": 536, "h": 289},
	{"id": "blades_red_03", "name": "شفرة 3", "cat": "خطوط", "w": 620, "h": 283},
	{"id": "blades_red_04", "name": "شفرة 4", "cat": "خطوط", "w": 535, "h": 289},
	{"id": "claws_red_01", "name": "مخالب 1", "cat": "خطوط", "w": 159, "h": 531},
	{"id": "claws_red_02", "name": "مخالب 2", "cat": "خطوط", "w": 159, "h": 531},
	{"id": "stripe_orange_01", "name": "خط برتقالي 1", "cat": "خطوط", "w": 544, "h": 74},
	{"id": "stripe_orange_02", "name": "خط برتقالي 2", "cat": "خطوط", "w": 528, "h": 101},
	{"id": "stripe_orange_03", "name": "خط برتقالي 3", "cat": "خطوط", "w": 470, "h": 75},
	{"id": "stripe_orange_04", "name": "خط برتقالي 4", "cat": "خطوط", "w": 524, "h": 131},
	{"id": "stripe_orange_05", "name": "خط برتقالي 5", "cat": "خطوط", "w": 530, "h": 202},
	{"id": "stripe_pink_01", "name": "خط وردي 1", "cat": "خطوط", "w": 703, "h": 129},
	{"id": "stripe_pink_02", "name": "خط وردي 2", "cat": "خطوط", "w": 301, "h": 88},
	{"id": "stripe_pink_03", "name": "خط وردي 3", "cat": "خطوط", "w": 685, "h": 205},
	{"id": "stripe_pink_04", "name": "خط وردي 4", "cat": "خطوط", "w": 634, "h": 191},
	{"id": "stripe_pink_05", "name": "خط وردي 5", "cat": "خطوط", "w": 696, "h": 170},
	{"id": "stripe_pink_06", "name": "خط وردي 6", "cat": "خطوط", "w": 266, "h": 27},
	{"id": "stripe_purple_01", "name": "خط بنفسجي 1", "cat": "خطوط", "w": 666, "h": 96},
	{"id": "stripe_purple_02", "name": "خط بنفسجي 2", "cat": "خطوط", "w": 566, "h": 174},
	{"id": "stripe_purple_03", "name": "خط بنفسجي 3", "cat": "خطوط", "w": 602, "h": 128},
	{"id": "stripe_purple_04", "name": "خط بنفسجي 4", "cat": "خطوط", "w": 522, "h": 155},
	{"id": "stripe_purple_05", "name": "خط بنفسجي 5", "cat": "خطوط", "w": 565, "h": 178},
	{"id": "stripe_thin_01", "name": "خط رفيع 1", "cat": "خطوط", "w": 74, "h": 1011},
	{"id": "stripe_thin_02", "name": "خط رفيع 2", "cat": "خطوط", "w": 74, "h": 1012},
	{"id": "stripe_tribal_01", "name": "خط تريبل 1", "cat": "خطوط", "w": 508, "h": 100},
	{"id": "stripe_tribal_02", "name": "خط تريبل 2", "cat": "خطوط", "w": 508, "h": 86},
	{"id": "stripe_tribal_03", "name": "خط تريبل 3", "cat": "خطوط", "w": 508, "h": 85},
	{"id": "stripe_tribal_04", "name": "خط تريبل 4", "cat": "خطوط", "w": 508, "h": 100},
	{"id": "flame_flag", "name": "لهب وعلم سباق", "cat": "لهب", "w": 747, "h": 287},
	{"id": "flame_purple", "name": "لهب بنفسجي", "cat": "لهب", "w": 564, "h": 625},
	{"id": "flames_black", "name": "ألسنة لهب", "cat": "لهب", "w": 492, "h": 1024},
	{"id": "anime_klee", "name": "كلي", "cat": "أنمي", "w": 492, "h": 502},
	{"id": "anime_peek", "name": "عين تتلصص", "cat": "أنمي", "w": 624, "h": 163},
	{"id": "anime_zerotwo", "name": "زيرو تو", "cat": "أنمي", "w": 707, "h": 600},
	{"id": "manga_girl", "name": "فتاة مانغا", "cat": "أنمي", "w": 597, "h": 1024},
	{"id": "saudi_emblem", "name": "شعار السعودية", "cat": "شعارات", "w": 303, "h": 320},
	{"id": "saudi_fingerprint", "name": "بصمة السعودية", "cat": "شعارات", "w": 482, "h": 607},
	{"id": "shards_black", "name": "شظايا", "cat": "نقوش", "w": 516, "h": 1024},
	{"id": "tile_halftone_01", "name": "نقش 1", "cat": "نقوش", "w": 155, "h": 207},
	{"id": "tile_halftone_02", "name": "نقش 2", "cat": "نقوش", "w": 146, "h": 207},
	{"id": "tile_halftone_03", "name": "نقش 3", "cat": "نقوش", "w": 138, "h": 197},
	{"id": "tile_halftone_04", "name": "نقش 4", "cat": "نقوش", "w": 106, "h": 211},
	{"id": "tile_halftone_05", "name": "نقش 5", "cat": "نقوش", "w": 119, "h": 193},
	{"id": "tile_halftone_06", "name": "نقش 6", "cat": "نقوش", "w": 130, "h": 210},
	{"id": "tile_halftone_07", "name": "نقش 7", "cat": "نقوش", "w": 126, "h": 199},
	{"id": "tile_halftone_08", "name": "نقش 8", "cat": "نقوش", "w": 153, "h": 212},
	{"id": "tile_halftone_09", "name": "نقش 9", "cat": "نقوش", "w": 118, "h": 224},
	{"id": "tile_halftone_10", "name": "نقش 10", "cat": "نقوش", "w": 139, "h": 188},
	{"id": "tile_halftone_11", "name": "نقش 11", "cat": "نقوش", "w": 154, "h": 198},
	{"id": "tile_halftone_12", "name": "نقش 12", "cat": "نقوش", "w": 152, "h": 198},
]

static var _index: Dictionary = {}    # id -> رقمه في LIST (يُبنى عند أول استخدام)
static var _tex: Dictionary = {}
static var _thumb: Dictionary = {}


static func _ensure_index() -> void:
	if not _index.is_empty():
		return
	for i in LIST.size():
		_index[String(LIST[i]["id"])] = i


static func count() -> int:
	return LIST.size()


static func has(id: String) -> bool:
	_ensure_index()
	return _index.has(id) or not _custom_info(id).is_empty()


static func index_of(id: String) -> int:
	_ensure_index()
	return int(_index.get(id, -1))


## بيانات ملصق واحد ({} لو غير موجود)
static func info_of(id: String) -> Dictionary:
	var i := index_of(id)
	if i >= 0:
		return LIST[i]
	return _custom_info(id)


static func name_of(id: String) -> String:
	return String(info_of(id).get("name", id))


static func ids_in(cat: String) -> Array[String]:
	var out: Array[String] = []
	for d in LIST:
		if String(d["cat"]) == cat:
			out.append(String(d["id"]))
	if cat == CUSTOM_CAT:
		_load_custom()
		for e in _custom:
			out.append(String(e["id"]))
	return out


static func all_ids() -> Array[String]:
	var out: Array[String] = []
	for d in LIST:
		out.append(String(d["id"]))
	_load_custom()
	for e in _custom:
		out.append(String(e["id"]))
	return out


# ───────────────────────────── ملصقاتي من معرض الجوال ─────────────────────────────

static var _custom: Array = []          # [{id, name, cat, w, h}]
static var _custom_loaded := false


static func is_custom(id: String) -> bool:
	return id.begins_with(CUSTOM_PREFIX)


static func custom_full_path(id: String) -> String:
	return CUSTOM_DIR + id + ".png"


static func custom_thumb_path(id: String) -> String:
	return CUSTOM_DIR + id + "_t.png"


static func _load_custom() -> void:
	if _custom_loaded:
		return
	_custom_loaded = true
	_custom.clear()
	if not FileAccess.file_exists(CUSTOM_INDEX):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(CUSTOM_INDEX))
	if not (parsed is Array):
		return
	for e in parsed:
		if not (e is Dictionary):
			continue
		var id := String((e as Dictionary).get("id", ""))
		if not is_custom(id) or not FileAccess.file_exists(custom_full_path(id)):
			continue
		_custom.append({"id": id, "name": String(e.get("name", "صورتي")), "cat": CUSTOM_CAT,
			"w": maxi(1, int(e.get("w", 256))), "h": maxi(1, int(e.get("h", 256)))})


static func _custom_info(id: String) -> Dictionary:
	if not is_custom(id):
		return {}
	_load_custom()
	for e in _custom:
		if String(e["id"]) == id:
			return e
	return {}


static func _save_custom_index() -> void:
	var f := FileAccess.open(CUSTOM_INDEX, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_custom))


## يستورد صورة اختارها المستخدم من معرض الجوال (المسار أو content:// الراجع من نافذة الاختيار) ويحفظ نسخة خاصة صغيرة منها.
## يرجّع معرّف الملصق الجديد، أو "" لو فشل (ملف غير صالح / وصلت الحد الأقصى).
static func import_custom(path: String) -> String:
	_load_custom()
	if _custom.size() >= CUSTOM_MAX_COUNT:
		return ""
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.size() < 16:
		return ""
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
		return ""
	img.convert(Image.FORMAT_RGBA8)
	var m := maxi(img.get_width(), img.get_height())
	if m > CUSTOM_MAX_SIDE:
		var k := float(CUSTOM_MAX_SIDE) / float(m)
		img.resize(maxi(1, int(img.get_width() * k)), maxi(1, int(img.get_height() * k)), Image.INTERPOLATE_LANCZOS)
	DirAccess.make_dir_recursive_absolute(CUSTOM_DIR)
	var id := "%s%d_%04d" % [CUSTOM_PREFIX, int(Time.get_unix_time_from_system()), randi() % 10000]
	if img.save_png(custom_full_path(id)) != OK:
		return ""
	var th := img.duplicate() as Image
	var tm := maxi(th.get_width(), th.get_height())
	if tm > CUSTOM_THUMB_SIDE:
		var tk := float(CUSTOM_THUMB_SIDE) / float(tm)
		th.resize(maxi(1, int(th.get_width() * tk)), maxi(1, int(th.get_height() * tk)), Image.INTERPOLATE_LANCZOS)
	th.save_png(custom_thumb_path(id))
	_custom.append({"id": id, "name": "صورتي %d" % (_custom.size() + 1), "cat": CUSTOM_CAT, "w": img.get_width(), "h": img.get_height()})
	_save_custom_index()
	return id


## تحميل صورة: الطريقة العادية (المستوردة)، ولو الصورة غير مستوردة (ما انعمل لها .import بالمحرر) نقرأها مباشرة من الملف
static func _load_tex(path: String, mips: bool) -> Texture2D:
	if ResourceLoader.exists(path):
		var r: Resource = ResourceTrace.load_res(path)
		if r is Texture2D:
			return r
	if FileAccess.file_exists(path):
		var img := Image.load_from_file(path)
		if img != null and not img.is_empty():
			img.convert(Image.FORMAT_RGBA8)
			if mips:
				img.generate_mipmaps()
			return SafeTex.from_image(img)
	return null


static func texture(id: String) -> Texture2D:
	if not _tex.has(id):
		var t := _load_tex(custom_full_path(id) if is_custom(id) else FULL_DIR % id, true)
		if t == null:
			return null   # ما نخزّن الفشل، نعيد المحاولة لاحقاً
		_tex[id] = t
	return _tex[id]


static func thumb(id: String) -> Texture2D:
	if not _thumb.has(id):
		var t := _load_tex(custom_thumb_path(id) if is_custom(id) else THUMB_DIR % id, false)
		if t == null:
			return null
		_thumb[id] = t
	return _thumb[id]


static func name_of_surface(sid: String) -> String:
	var i := surface_index(sid)
	return String(SURFACES[i]["name"]) if i >= 0 else sid


static func surface_index(sid: String) -> int:
	for i in SURFACES.size():
		if String(SURFACES[i]["id"]) == sid:
			return i
	return -1


## السطح المقابل (للنسخ المتناظر): يمين <-> يسار، وغيرهما يبقى كما هو
static func mirror_surface(sid: String) -> String:
	if sid == "left":
		return "right"
	if sid == "right":
		return "left"
	return sid


static func _cat_defaults(id: String) -> Dictionary:
	return CAT_DEFAULTS.get(String(info_of(id).get("cat", "")), FALLBACK_DEFAULT)


## الحجم الأساسي بالمتر (يحفظ نسبة الصورة، الضلع الأطول = الطول الافتراضي للتصنيف)
static func base_size(id: String) -> Vector2:
	var info := info_of(id)
	if info.is_empty():
		return Vector2(FALLBACK_DEFAULT["len"], FALLBACK_DEFAULT["len"])
	var long_side: float = float(_cat_defaults(id)["len"])
	var w := float(info["w"])
	var h := float(info["h"])
	if w >= h:
		return Vector2(long_side, long_side * h / w)
	return Vector2(long_side * w / h, long_side)


## الحجم النهائي بالمتر = الحجم الأساسي × scale × stretch
static func final_size(p: Dictionary) -> Vector2:
	var b := base_size(String(p.get("id", "")))
	var sc := float(p.get("scale", 1.0))
	return Vector2(b.x * sc * float(p.get("stretch_x", 1.0)), b.y * sc * float(p.get("stretch_y", 1.0)))


## وضع جديد بكل قيم التحكم الافتراضية
static func default_placement(id: String) -> Dictionary:
	return {
		"id": id,
		"surface": String(_cat_defaults(id)["surface"]),
		"u": 0.0, "v": 0.0,              # الموضع على السطح
		"scale": 1.0,                    # الحجم العام
		"stretch_x": 1.0, "stretch_y": 1.0,
		"rotation": 0.0,                 # الزاوية بالدرجات
		"opacity": 1.0,                  # الشفافية (1 = معتم)
		"flip_x": false, "flip_y": false,
		"tint": Color.WHITE, "tint_amount": 0.0,
		"glow": 0.0,
		"depth": 0.25,
		"mirror": false,                 # نسخة متناظرة على الجانب المقابل
		"layer": 0,
		"visible": true,
		"locked": false,
	}


## يصحّح وضعاً محفوظاً: يكمّل الناقص ويقصّ القيم على الحدود. يرجع {} لو الملصق غير موجود.
static func sanitize(p: Dictionary) -> Dictionary:
	var id := String(p.get("id", ""))
	if not has(id):
		return {}
	var d := default_placement(id)
	var o := d.duplicate()
	var sf := String(p.get("surface", d["surface"]))
	o["surface"] = sf if surface_index(sf) >= 0 else d["surface"]
	o["u"] = clampf(float(p.get("u", d["u"])), UV_MIN, UV_MAX)
	o["v"] = clampf(float(p.get("v", d["v"])), UV_MIN, UV_MAX)
	o["scale"] = clampf(float(p.get("scale", d["scale"])), SCALE_MIN, SCALE_MAX)
	o["stretch_x"] = clampf(float(p.get("stretch_x", d["stretch_x"])), STRETCH_MIN, STRETCH_MAX)
	o["stretch_y"] = clampf(float(p.get("stretch_y", d["stretch_y"])), STRETCH_MIN, STRETCH_MAX)
	o["rotation"] = clampf(float(p.get("rotation", d["rotation"])), ROT_MIN, ROT_MAX)
	o["opacity"] = clampf(float(p.get("opacity", d["opacity"])), OPACITY_MIN, OPACITY_MAX)
	o["flip_x"] = bool(p.get("flip_x", false))
	o["flip_y"] = bool(p.get("flip_y", false))
	var t = p.get("tint", d["tint"])
	o["tint"] = t if t is Color else d["tint"]
	o["tint_amount"] = clampf(float(p.get("tint_amount", d["tint_amount"])), TINT_MIN, TINT_MAX)
	o["glow"] = clampf(float(p.get("glow", d["glow"])), GLOW_MIN, GLOW_MAX)
	o["depth"] = clampf(float(p.get("depth", d["depth"])), DEPTH_MIN, DEPTH_MAX)
	o["mirror"] = bool(p.get("mirror", false))
	o["layer"] = clampi(int(p.get("layer", 0)), 0, LAYER_MAX)
	o["visible"] = bool(p.get("visible", true))
	o["locked"] = bool(p.get("locked", false))
	return o
