extends RefCounted
## تحميل مسبق بالخيوط (Threaded) للأصول الثقيلة، حتى لا تتجمد شاشة التحميل.
## السبب: كل load() متزامن داخل _ready (سيارات، شخصية، أنميشن، مباني المدينة...) كان يوقف الشاشة.
## تُحمَّل ملف واحد فقط في كل مرة (حسب قوة الجهاز: 1 إلى 4، انظر tier()) بدون خيوط فرعية = أثبت على الجوال.
## الموارد تبقى محفوظة في _hold حتى لا تُحذف من الكاش قبل استعمالها.

const PlayerProfile = preload("res://ui/PlayerProfile.gd")
const GSet = preload("res://ui/GameSettings.gd")

const ANIM_DIR := "res://assets/animations/"

static var _hold: Dictionary = {}     # path -> Resource
static var _asked: Dictionary = {}    # path -> true
static var _failed: Dictionary = {}   # path -> true


## ضروري لبناء main.tscn (اللاعب، السيارات، الهليكوبتر، الدرون).
static func essential() -> Array:
	## شاشة الإقلاع تنتظر فقط: الشخصية + الأنميشن (لو ما فيه مكتبة مخبوزة).
	## السيارات والأسلحة والهليكوبتر والدرون صارت في late(): تتحمّل بالخلفية وانت في القائمة، وزر "لعب" يكمّلها لو ما خلصت.
	var a: Array = [
		selected_skin_glb(),
	]
	if not AnimationCatalog.has_bake():   # المكتبة مخبوزة = ما نحتاج ملفات FBX أبداً
		a.append_array(_anim_files())
	return a


## ما تحتاجه القائمة ولا main.tscn: الهليكوبتر والدرون تُطلب وقت اللعب فقط (HelicopterSystem / DroneBase).
## كانت في essential() فشاشة التحميل توقف 20+ ثانية على Helicopter.tscn. الحين تتحمّل بالخلفية بعد الأساسي بدون ما توقف الشاشة.
## موديلات سيارات الجوال (CarSystem يبني كل سيارة لما يخلص ملفها، واحدة في كل فريم، وانت في القائمة)
const CAR_MODELS := {
	"bmw": "res://vehicles/bmw_m4/2021_bmw_m4_competition.glb",
	"supra": "res://vehicles/toyota_gr_supra/toyota_gr_supra_small.glb",
	"challenger": "res://vehicles/dodge_challenger/dodge_challenger_srt.glb",
	"nissan": "res://vehicles/nissan_4x4/nissan_4x4.glb",
	"audi": "res://vehicles/audi_rs6/audi_rs6.glb",
	"m5": "res://vehicles/sedan_m5/sedan_m5.glb",
	"landcruiser": "res://vehicles/land_cruiser/land_cruiser.glb",
	"matv": "res://vehicles/matv_armored/matv_armored.glb",
}


static func late() -> Array:
	return [   # car models are not loaded: cars are off (CarSystem.CARS_ON)
		"res://assets/weapons/beretta.glb",
		"res://assets/weapons/benelli_m4.glb",
		"res://assets/weapons/uzi.glb",
		"res://assets/weapons/akm.glb",
		"res://vehicles/helicopter/Helicopter.tscn",
		"res://vehicles/drone/fpv_drone.glb",
		"res://assets/animations/Enter_Helicopter.tres",
		"res://assets/animations/Entering_Car.fbx",   # ركوب/نزول السيارة: كان يتحمّل من القرص لحظة الضغط = لاق ثواني قبل فتح الباب
		"res://assets/animations/Exiting_Car.fbx",
	]


const CITY_MAP := ""   # no city map any more (the only map is Rival_Terrain)
const LoadConfig = preload("res://boot/LoadConfig.gd")


## أقل شي يحتاجه اللاعب أول ما يفتح الماب: أسلحته + أول سيارة (اللي تنبني تحت شاشة التحميل).
static func essentials() -> Array:
	var a: Array = [
		"res://assets/weapons/beretta.glb",
		"res://assets/weapons/benelli_m4.glb",
		"res://assets/weapons/uzi.glb",
		"res://assets/weapons/akm.glb",
		"res://assets/animations/Entering_Car.fbx",   # small clips used by direct load() calls: kept out of the background list
		"res://assets/animations/Exiting_Car.fbx",
		"res://assets/animations/Enter_Helicopter.tres",
	]
	return a


## بعد فتح الماب: باقي الملفات الثقيلة تتحمل بالخلفية (Prefetch يشغّل ملف واحد كل مرة).
static func background_rest() -> void:
	# low free RAM (cheap phones): wait and retry every 5 s instead of loading the heavy late assets (cars / helicopter / drone) into a nearly full memory
	var free_mb: float = float(OS.get_memory_info().get("available", -1)) / 1048576.0
	if free_mb > 0.0 and free_mb < 1200.0 and _rest_retries < 12:
		_rest_retries += 1
		var tree := Engine.get_main_loop() as SceneTree
		if tree != null:
			tree.create_timer(5.0).timeout.connect(background_rest)
			return
	request(late())

static var _rest_retries: int = 0

## مسار glb الشخصية التي اختارها اللاعب فقط.
static func selected_skin_glb() -> String:
	var id: StringName = CharacterSkin.normalize_id(PlayerProfile.skin_id)
	return String(CharacterSkin.SKINS[id].get("orig_glb", "res://assets/characters/swat/swat_orig.glb"))


## هل هذا الماب هو المدينة؟ (المسار الفارغ = نعتبره المدينة لتوافق الكود القديم)
static func is_city(map_path: String) -> bool:
	return map_path == "" or map_path == CITY_MAP


## أصول المدينة فقط (مباني، مواطنين، سيارات مرور).
static func city_assets() -> Array:
	var a: Array = [
		"res://assets/map/new_york_buildings.glb",
		"res://assets/map/street_light_pack.glb",
		"res://assets/map/palm_trees.glb",
		"res://assets/map/hungry_jacks_restaurant_low_poly.glb",
		"res://assets/map/asphalt/asphalt_col.jpg",
		"res://assets/map/asphalt/road_marks.png",
		"res://assets/map/asphalt/road_mask.png",
		"res://assets/character/Y Bot.fbx",
		"res://assets/npc/npc_01.glb",
		"res://assets/npc/npc_02.glb",
		"res://assets/npc/npc_03.glb",
		"res://assets/npc/npc_04.glb",
	]
	for n in ["compact", "coupe", "hatchback", "minivan", "offroad", "pickup", "sedan", "sport", "suv", "wagon"]:
		a.append("res://vehicles/traffic/models/%s.glb" % n)
	return a


## يلزم عند الضغط على لعب: أصول الماب المختار فقط.
## غير المدينة (مثل الغابة) = لا مباني ولا مواطنين ولا سيارات مرور، فلا يُحمّل شيء منها.
static func world(map_path: String = "") -> Array:
	var a: Array
	if LoadConfig.fast():
		a = essentials()   # LOAD: شاشة التحميل تنتظر بس الأسلحة + السيارة الأولى. باقي السيارات/الهليكوبتر/الدرون تتحمل بالخلفية بعد فتح الماب (background_rest)
	else:
		a = late().duplicate()   # سيارات / أسلحة / هليكوبتر: لو ما خلصت بالخلفية في القائمة، تكمل هنا
	if is_city(map_path):
		a.append_array(city_assets())
	return a


## عند دخول ماب غير المدينة: نحرر أصول المدينة من الذاكرة (لو كانت محمّلة من قبل).
static func release_city() -> void:
	for path in city_assets():
		_hold.erase(path)


static func _anim_files() -> Array:
	var out: Array = []
	var dir := DirAccess.open(ANIM_DIR)
	if dir != null:
		for f in dir.get_files():
			var n: String = f.trim_suffix(".remap").trim_suffix(".import")
			if n.ends_with(".fbx") and not out.has(ANIM_DIR + n):
				out.append(ANIM_DIR + n)
	return out


## مستوى الجهاز: 0 = ضعيف (رام أقل من 3 جيجا)، 1 = متوسط (كرت ضعيف أو رام أقل من 5.5 جيجا)، 2 = قوي.
## الحين ملف واحد فقط في كل مرة على كل الأجهزة، وبينه وبين اللي بعده وقفة ثابتة (LoadConfig.LOAD_GAP_HEAVY_MS).
static var _tier := -1
const MAX_ACTIVE_BY_TIER := [2, 2, 3]   # ملف واحد بس في كل مرة على كل الأجهزة (كان 1/2/4)
const FRAME_BUDGET_BY_TIER := [12, 24, 32]   # ملّي ثانية شغل تحميل لكل فريم (WarmUp)


static func tier() -> int:
	if _tier >= 0:
		return _tier
	var ram_mb := 4096
	var phys: int = int(OS.get_memory_info().get("physical", -1))
	if phys > 0:
		ram_mb = phys / 1048576
	if ram_mb < 3000:
		_tier = 0
	elif ram_mb < 5500 or GSet.is_weak_gpu():
		_tier = 1
	else:
		_tier = 2
	return _tier


## PERF: sub-threads let the engine parse a file's dependencies (textures, meshes inside a glb / scene) on several worker threads at once.
## OFF by default (see the return line below).
## RIVALSTREET_SUBTHREADS=1/0 forces it for testing.
static func sub_threads() -> bool:
	var e: String = OS.get_environment("RIVALSTREET_SUBTHREADS")
	if e != "":
		return e == "1"
	return false   # off until tested on a real multi-core phone (my 1-core test box got slower, 14.5 s vs 13.1 s). Try: return tier() >= 2


static func max_active() -> int:
	return int(MAX_ACTIVE_BY_TIER[tier()])


static func frame_budget_ms() -> int:
	return int(FRAME_BUDGET_BY_TIER[tier()])
const ITEM_TIMEOUT := 40.0   # ثواني بدون أي تقدم لنفس الملف: نتجاوزه (يتحمّل لاحقاً عند الحاجة)
const STATE_PATH := "user://boot_state.cfg"   # بيانات التطبيق (مو الكاش): ما تنحذف

static var _queue: Array = []          # مسارات بانتظار دورها
static var _started: Dictionary = {}   # path -> آخر وقت تقدم (ms)
static var _last_p: Dictionary = {}    # path -> آخر نسبة تقدم
static var _driver: Node = null
static var _next_start_ms: int = 0     # ما نبدأ ملف جديد قبل هذا الوقت (وقفة متساوية بين كل ملف وملف)


# ───────────── حالة "التحميل الأول" محفوظة في بيانات التطبيق ─────────────

static func _stamp() -> String:
	return "%s|%d" % [str(ProjectSettings.get_setting("application/config/version", "0")), hash(str(_stamp_list()) + str(world()))]


## نفس القائمة دائماً (مع ملفات FBX)، حتى وجود الملف المخبوز ما يغيّر علامة "أول تشغيل".
static func _stamp_list() -> Array:
	var a: Array = essential()
	for f in _anim_files():
		if not a.has(f):
			a.append(f)
	return a


## true = أول تشغيل (أو تغيّرت قائمة الأصول/نسخة اللعبة): نحمّل كل شيء مرة وحدة.
static func is_first_run() -> bool:
	if BakeCache.stale:   # البصمة تغيّرت (تحديث/تعديل ماب): نحمّل ونخبز كل شيء من جديد
		return true
	var cf := ConfigFile.new()
	if cf.load(STATE_PATH) != OK:
		return true
	return String(cf.get_value("boot", "stamp", "")) != _stamp()


static func mark_first_run_done() -> void:
	var cf := ConfigFile.new()
	cf.set_value("boot", "stamp", _stamp())
	cf.save(STATE_PATH)


# ───────────── الطلب والتحميل (واحد واحد) ─────────────

static func request(paths: Array, front: bool = false) -> void:
	var fresh: Array = []
	for p in paths:
		var path := String(p)
		if _hold.has(path) or _asked.has(path) or _failed.has(path) or _queue.has(path) or fresh.has(path):
			continue
		if not ResourceLoader.exists(path):
			_failed[path] = true
			continue
		fresh.append(path)
	if front:
		_queue = fresh + _queue   # يتقدم على اللي بالطابور (الترتيب بينها محفوظ)
	else:
		_queue.append_array(fresh)
	_pump()


## يجمع الجاهز ويبدأ التالي (واحد فقط). يرجع true إذا بقي شغل.
static func _pump() -> bool:
	var now := Time.get_ticks_msec()
	var prog: Array = []
	var finished_one := false
	for path in _asked.keys():
		var st := ResourceLoader.load_threaded_get_status(path, prog)
		if st == ResourceLoader.THREAD_LOAD_LOADED:
			_hold[path] = ResourceTrace.threaded_get(path)
			_asked.erase(path)
			finished_one = true
		elif st != ResourceLoader.THREAD_LOAD_IN_PROGRESS and ResourceLoader.has_cached(path):
			_hold[path] = ResourceLoader.load(path)   # كود ثاني أخذه من الطلب (ResourceTrace.load_res): موجود بالكاش، نحتفظ فيه
			_asked.erase(path)
			finished_one = true
		elif st != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			push_warning("Prefetch: فشل تحميل " + String(path))
			_failed[path] = true
			_asked.erase(path)
			finished_one = true
		else:
			var pr: float = float(prog[0]) if prog.size() > 0 else 0.0
			if pr > float(_last_p.get(path, -1.0)):
				_last_p[path] = pr
				_started[path] = now
			elif (now - int(_started.get(path, now))) / 1000.0 > ITEM_TIMEOUT:
				push_warning("Prefetch: تجاوزنا ملفاً عالقاً: " + String(path))
				_failed[path] = true   # يُحمّل بشكل عادي لاحقاً بدل ما يوقف الشاشة
				_asked.erase(path)
				finished_one = true
	if finished_one:
		_next_start_ms = now + LoadConfig.LOAD_GAP_HEAVY_MS   # الوقفة تبدأ من لحظة ما خلص الملف السابق
	# PERF (no stutter after entering): while the game is being PLAYED (no loading screen up) and frames are already slow, a background file
	# is started only once every 1.5 s instead of every 20 ms, so finishing a big file never lands on top of a slow frame in a burst.
	if not _queue.is_empty() and now >= _next_start_ms and Engine.get_frames_per_second() < 28 and not _loading_ui_up():
		_next_start_ms = now + 1500
		return true
	while _asked.size() < max_active() and not _queue.is_empty() and now >= _next_start_ms:
		var nxt: String = _queue.pop_front()
		if ResourceTrace.threaded_request(nxt, "", sub_threads()) == OK:
			_asked[nxt] = true
			_started[nxt] = Time.get_ticks_msec()
			_last_p[nxt] = -1.0
		else:
			_failed[nxt] = true
	return not _asked.is_empty() or not _queue.is_empty()


static func _loading_ui_up() -> bool:
	# true = NOT in play (menu / loading): never throttle there. In play = a map has started (MainMenu._started) and no loading screen is up.
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.current_scene == null:
		return true
	var menu: Node = tree.current_scene.get_node_or_null("MainMenu")
	if menu == null or not bool(menu.get("_started")) or bool(menu.get("_loading_map")):
		return true
	var ls: Node = tree.get_first_node_in_group("loading_screen")
	return ls != null and ls.is_inside_tree() and bool(ls.get("active"))


## 0..1 متوسط تقدم المسارات.
static func progress(paths: Array) -> float:
	if paths.is_empty():
		return 1.0
	_pump()
	var sum := 0.0
	for p in paths:
		var path := String(p)
		if _hold.has(path) or _failed.has(path):
			sum += 1.0
		elif _asked.has(path):
			sum += maxf(0.0, float(_last_p.get(path, 0.0))) * 0.9
		elif not _queue.has(path):
			request([path])   # ضاع من القائمة: نعيد طلبه
	return sum / float(paths.size())


## المسارات التي لم تكتمل بعد (للتشخيص عند التعليق).
static func pending(paths: Array) -> Array:
	var out: Array = []
	for p in paths:
		var path := String(p)
		if not _hold.has(path) and not _failed.has(path):
			out.append(path)
	return out


static func done(paths: Array) -> bool:
	return progress(paths) >= 0.9999


## تحميل بالخلفية بعد ظهور القائمة (ملف واحد في كل إطار كحد أقصى، بدون تجميد).
## quiet_s > 0: the background queue only starts after that many seconds. Used right after the menu appears, so the menu's own first-seconds work
## (intro, music, garage build + first render) is not hit by file loading at the same moment (the "lag when I first enter the menu").
static func start_background(tree: SceneTree, paths: Array, quiet_s: float = 0.0) -> void:
	if quiet_s > 0.0:
		tree.create_timer(quiet_s, true).timeout.connect(func() -> void: start_background(tree, paths, 0.0))
		return
	request(paths)
	if _driver != null and is_instance_valid(_driver):
		return
	var d := Driver.new()
	d.process_mode = Node.PROCESS_MODE_ALWAYS
	d.tick = _pump
	tree.root.add_child(d)
	_driver = d


class Driver extends Node:
	var tick: Callable

	func _process(_delta: float) -> void:
		if not tick.is_valid() or not bool(tick.call()):
			queue_free()
