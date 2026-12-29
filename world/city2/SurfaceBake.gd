extends RefCounted
## القسم 3: خبز خريطة السطوح للمدينة الجديدة (أسفلت / رصيف / خرسانة / رمل / حصى / عشب). بديل world/SurfaceMapData.gd المحذوف.
## ما فيه أداة ولا ملف مولَّد: الشبكة تنحسب على الجهاز أول تشغيل من خطة المدينة نفسها (NewCity.surface_at: الشوارع والنهر والجسور
## والتلال ومواقف المباني)، تنخبز على دفعات بدون تجميد، وتنحفظ مضغوطة في user://baked/surface/ مع توقيع.
## التشغيل الثاني: تنقرأ جاهزة. لو تغيّر التخطيط (ثوابت الشوارع، ارتفاعات الأرض، صورة المواقف lot_img، رقم النسخة) يتغيّر التوقيع وتنعاد.
## الخلية 1 م، مركزها هو العينة. القراءة: world/SurfaceLookup.gd (لو الشبكة مو جاهزة أو النقطة برا الشبكة يرجع للحساب الحي: ما ينكسر شي).
## على الكمبيوتر: RIVALSTREET_BAKE_CITY=1 يجبر إعادة الخبز.

const _NewCity = preload("res://world/city2/NewCity.gd")
const BakeStatus = preload("res://boot/BakeStatus.gd")

const VERSION := 1
const FILE := "user://baked/surface/city_surface.bin"
const CELL: float = 1.0
const X0: float = -450.0     # نفس زاوية شبكة الأرض (NewCity._build_terrain)
const Z0: float = -337.5
const GW: int = 900
const GH: int = 675
const SLICE_USEC := 10000    # أقصى زمن خبز بالإطار الواحد (شاشة التحميل تبقى تتحرك)

const C_GRASS := 0
const C_ASPHALT := 1
const C_PAVING := 2          # رصيف (المسموح للمواطنين) — الصوت خرسانة
const C_CONCRETE := 3        # خرسانة عادية (ساحات المباني، ضفاف النهر)
const C_SAND := 4
const C_GRAVEL := 5
const NAMES: Array = ["grass", "asphalt", "concrete", "concrete", "sand", "gravel"]

static var grid := PackedByteArray()
static var ready: bool = false
static var baking: bool = false
static var failed: bool = false
static var _sig: String = ""


static func reset() -> void:
	grid = PackedByteArray()
	ready = false
	failed = false
	_sig = ""


## رقم السطح عند نقطة (إحداثيات CityRoot بالمتر)، أو -1 لو ما فيه جواب (الشبكة مو جاهزة / برا الأرض).
static func code_at(wx: float, wz: float) -> int:
	if not ready:
		return -1
	var gx: int = int(floor((wx - X0) / CELL))
	var gz: int = int(floor((wz - Z0) / CELL))
	if gx < 0 or gz < 0 or gx >= GW or gz >= GH:
		return -1
	var c: int = grid[gz * GW + gx]
	return c if c < NAMES.size() else -1


## اسم السطح ("asphalt" / "concrete" / "sand" / "gravel" / "grass") أو "" لو ما فيه جواب.
static func name_at(wx: float, wz: float) -> String:
	var c: int = code_at(wx, wz)
	return "" if c < 0 else String(NAMES[c])


static func run(tree: SceneTree, progress: Callable = Callable()) -> void:
	if not _NewCity.active or _NewCity._H.is_empty():
		BakeStatus.put("surface", "skip", "للمدينة فقط")
		return
	while baking:
		await tree.process_frame
	if not _NewCity.active or _NewCity._H.is_empty():
		return
	BakeStatus.put("surface", "run")
	var sig: String = _signature()
	if ready and sig == _sig:
		BakeStatus.put("surface", "done", "جاهز في الذاكرة")
		return
	reset()
	if not _force() and _load(sig):
		BakeStatus.put("surface", "done", "من المحفوظ")
		return
	baking = true
	var ok: bool = await _bake(tree, progress)
	baking = false
	if not ok:
		failed = true
		BakeStatus.put("surface", "fail", "ما انبنت الشبكة (حساب حي)")
		return
	_sig = sig
	ready = true
	if _save(sig):
		BakeStatus.put("surface", "done", "انخبز وانحفظ")
	else:
		BakeStatus.put("surface", "fail", "انخبز لكن ما انحفظ")


static func _force() -> bool:
	return OS.get_environment("RIVALSTREET_BAKE_CITY") == "1"


static func _signature() -> String:
	var parts := PackedStringArray([str(VERSION), str(BakeStatus.VERSION), str(_NewCity.TERRAIN_BAKE_VERSION), str(GW), str(GH), str(CELL),
			str(X0), str(Z0), str(_NewCity.S), str(_NewCity.HZ), str(_NewCity.VX), str(_NewCity.CITY_X), str(_NewCity.CITY_Z),
			str(_NewCity.BANK_ROAD_OFF), str(_NewCity.WATER_Y)])
	if _NewCity.lot_img != null:
		var hc := HashingContext.new()
		hc.start(HashingContext.HASH_MD5)
		hc.update(_NewCity.lot_img.get_data())
		parts.append(hc.finish().hex_encode())
	else:
		parts.append("nolot")
	# 16×16 عينة من ارتفاع الأرض: تكشف تغيّر التلال/الشاطئ (الرمل والحصى والعشب تتحدد بالارتفاع)
	for k in 256:
		var x: float = X0 + (float(k & 15) + 0.5) * (float(GW) / 16.0) * CELL
		var z: float = Z0 + (float(k >> 4) + 0.5) * (float(GH) / 16.0) * CELL
		parts.append(str(roundi(_NewCity.mesh_y(x, z) * 10.0)))
	return "|".join(parts).md5_text()


static func _classify(x: float, z: float) -> int:
	var s: String = _NewCity.surface_at(x, z)
	match s:
		"asphalt":
			return C_ASPHALT
		"concrete":
			return C_PAVING if _NewCity.is_paving(x, z) else C_CONCRETE
		"sand":
			return C_SAND
		"gravel":
			return C_GRAVEL
	return C_GRASS


## يخبز الشبكة صفاً صفاً: كل إطار حتى SLICE_USEC ثم ينتظر الإطار التالي. يرجع false لو انحذفت المدينة أثناء الخبز.
static func _bake(tree: SceneTree, progress: Callable) -> bool:
	var data := PackedByteArray()
	data.resize(GW * GH)
	var t0: int = Time.get_ticks_usec()
	var j: int = 0
	while j < GH:
		var z: float = Z0 + (float(j) + 0.5) * CELL
		var row: int = j * GW
		for i in GW:
			data[row + i] = _classify(X0 + (float(i) + 0.5) * CELL, z)
		j += 1
		if Time.get_ticks_usec() - t0 >= SLICE_USEC:
			if progress.is_valid():
				progress.call(float(j) / float(GH))
			await tree.process_frame
			if not _NewCity.active or _NewCity._H.is_empty():
				return false
			t0 = Time.get_ticks_usec()
	grid = data
	if progress.is_valid():
		progress.call(1.0)
	return true


static func _save(sig: String) -> bool:
	DirAccess.make_dir_recursive_absolute(FILE.get_base_dir())
	var tmp: String = FILE + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return false
	f.store_var({"sig": sig, "w": GW, "h": GH, "data": grid.compress(FileAccess.COMPRESSION_ZSTD)})
	f.close()
	if FileAccess.file_exists(FILE):
		DirAccess.remove_absolute(FILE)
	return DirAccess.rename_absolute(tmp, FILE) == OK


static func _load(sig: String) -> bool:
	if not FileAccess.file_exists(FILE):
		return false
	var f := FileAccess.open(FILE, FileAccess.READ)
	if f == null:
		return false
	var v: Variant = f.get_var()
	f.close()
	if not (v is Dictionary):
		return false
	var d: Dictionary = v
	if String(d.get("sig", "")) != sig or int(d.get("w", 0)) != GW or int(d.get("h", 0)) != GH:
		return false
	var comp: Variant = d.get("data")
	if not (comp is PackedByteArray):
		return false
	var raw: PackedByteArray = (comp as PackedByteArray).decompress(GW * GH, FileAccess.COMPRESSION_ZSTD)
	if raw.size() != GW * GH:
		return false
	grid = raw
	_sig = sig
	ready = true
	return true
