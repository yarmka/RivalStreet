extends RefCounted
## إعدادات سرعة التحميل (هدف: شاشة التحميل <= 20 ثانية). غيّر FAST_LOAD إلى false ترجع السلوك القديم كامل.
## الفكرة: شاشة التحميل تجهّز فقط اللي تحتاجه أول ثانية في اللعب. الباقي ينبني بالخلفية بعد فتح الماب (واحد كل مرة، وبس لما الفريمات مرتاحة).

const FAST_LOAD := false   # false = كل شي يتحمل بشاشة التحميل، ولا شي بالخلفية


## تشغيل من المحرر = يبني كل شي كامل. على الجهاز: كل بنك ناقص ينحسب وينحفظ في user://baked/ (القسم 5)، والتسريع يأجّل بس اللي ما يحتاجه أول ثانية.
static func fast() -> bool:
	if MeshBank.editor_run():
		return false
	return FAST_LOAD or (FAST_ON_WEAK and _weak_device())


## Weak / mid phones (the same rule as Prefetch.tier() <= 1: RAM under 5.5 GB or a weak GPU) take the fast loading path:
## the loading screen builds only what the first second of play needs and the rest is built in the background.
## (the field log of a Mali-G57 phone: the loading screen took 258 s with the full path.) Strong phones keep the old full path.
const FAST_ON_WEAK := true   # true = الجوالات الضعيفة تاخذ المسار السريع (يرجع لـ false لو صار شي ناقص). تشغيل المحرر دايماً كامل (يخبز) حتى لو الجوال ضعيف
const GSet = preload("res://ui/GameSettings.gd")
const MeshBank = preload("res://boot/MeshBank.gd")
static var _weak_cache := -1


static func _weak_device() -> bool:
	if _weak_cache >= 0:
		return _weak_cache == 1
	var ram_mb := 4096
	var phys: int = int(OS.get_memory_info().get("physical", -1))
	if phys > 0:
		ram_mb = phys / 1048576
	_weak_cache = 1 if (ram_mb < 5500 or GSet.is_weak_gpu()) else 0
	return _weak_cache == 1

const LOADING_COPS := 4            # كل شرطة الدورية تنبني تحت شاشة التحميل (SWAT يكمل بالخلفية)
const LOADING_POLICE_CAR_TYPES := 99   # كل أنواع سيارات الشرطة تنبني تحت شاشة التحميل وتنحفظ في المخزن
const LOADING_CARS := 1            # سيارات اللاعب اللي تنبني تحت شاشة التحميل (الباقي بالخلفية / عند الطلب من الجوال)
const IDLE_CAR_GAP_S := 4.0        # بين كل سيارة وسيارة بالخلفية
const IDLE_MIN_FPS := 24.0         # ما نبني شي بالخلفية لو الفريمات أقل من كذا
const WARM_VEHICLE_MODELS := true # رسم موديلات السيارات/الدرون بالـ viewport المخفي (كان 4 ثواني)
const WARM_GLASS_AND_WRECK := true   # تجهيز الزجاج المكسور + حريق السيارة (كان 5-10 ثواني). أول كسر/انفجار يصير أبطأ شوي
const SOUNDS_IN_BACKGROUND := true    # الأصوات والأيقونات تتحمل بالخيوط ولا ننتظرها
const TRAFFIC_LOADING_COUNT := 6      # سيارات المرور اللي تنبني تحت شاشة التحميل (الباقي _idle_fill)

# ── تحميل واحد في كل مرة، بفواصل متساوية ──
## كل خطوة تحميل/تجهيز (ملف، مؤثر، سيارة، شرطي...) تشتغل لحالها، وبعدها وقفة ثابتة المدة قبل الخطوة التالية.
## ما فيه خطوتين مع بعض ولا دفعة كاملة بفريم واحد. غيّر الرقمين تحت لو تبي أسرع (رقم أقل) أو أريح للجوال (رقم أكثر).
const LOAD_GAP_MS := 4         # الوقفة بعد كل خطوة خفيفة (صوت، أيقونة، تأثير، شيدر)
const LOAD_GAP_FRAMES := 1          # أقل عدد إطارات بعد كل خطوة خفيفة
const LOAD_GAP_HEAVY_FRAMES := 1    # أقل عدد إطارات بعد كل خطوة ثقيلة. ارفعه = توزيع أكثر وتحميل أطول
const LOAD_GAP_HEAVY_MS := 20   # الوقفة بعد كل خطوة ثقيلة (موديل glb، سيارة، شرطي)


## استعملها هكذا:  await LoadConfig.pace(host)  أو  await LoadConfig.pace(host, true)  بعد الخطوة الثقيلة.
static func pace(host: Node, heavy: bool = false) -> void:
	if host == null or not is_instance_valid(host) or not host.is_inside_tree():
		return
	var ms: int = LOAD_GAP_HEAVY_MS if heavy else LOAD_GAP_MS
	var tree: SceneTree = host.get_tree()
	var first_frame: int = Engine.get_process_frames()
	await tree.create_timer(float(ms) / 1000.0, true, false, true).timeout
	# on a slow phone the whole gap can pass in one long frame: also wait for a real number of frames
	var frames: int = LOAD_GAP_HEAVY_FRAMES if heavy else LOAD_GAP_FRAMES
	while Engine.get_process_frames() - first_frame < frames:
		await tree.process_frame


## PERF (loading speed): the same idea as pace(), but for steps that only READ a file / build a sound (no drawing, nothing that needs a frame to
## pass). Light steps share one frame budget (IO_BUDGET_US): while the frame still has time left the next step runs at once, when the budget is
## used up the loading screen gets a frame (bar + animation keep moving, no long frame). Before, EVERY file waited for a timer + a full frame
## (>= 16 ms at 60 fps) even when it was already cached, which made hundreds of sound / icon files cost seconds of pure waiting.
const IO_BUDGET_US := 7000
static var _io_t0: int = 0


static func pace_io(host: Node) -> void:
	if host == null or not is_instance_valid(host) or not host.is_inside_tree():
		return
	var now: int = Time.get_ticks_usec()
	if _io_t0 != 0 and now - _io_t0 < IO_BUDGET_US:
		return
	await host.get_tree().process_frame
	_io_t0 = Time.get_ticks_usec()

