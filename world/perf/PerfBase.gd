extends Node
## الثوابت والمتغيرات والإشارات المشتركة

signal status_changed(message: String)

const GS = preload("res://ui/GameSettings.gd")
const FG = preload("res://world/FrameGovernor.gd")

## ---- التسجيل (صامت): يسجّل زمن كل إطار من ساعة النظام + عيّنة خفيفة كل ثانية، وما يكتب ملف إلا لما تضغط "حفظ".
const TICK: float = 1.0             # كل كم ثانية عيّنة
const HITCH_MS: float = 40.0        # أي إطار أطول من هذا يُسجَّل كتقطيعة
const MAX_HITCHES: int = 3000
const MAX_EVENTS: int = 500
const MAX_SAMPLES: int = 14400      # ساعة كاملة بعيّنة كل ثانية = 4 ساعات سقف
const MAX_FRAMES: int = 1500000     # سقف أزمنة الإطارات المحفوظة (حوالي 3.5 ساعة على 120 FPS)
const SCOPE_EVERY: float = 30.0     # كل كم ثانية نسحب مؤقتات الدوال (GameMonitor.t1)

## true طول ما التسجيل شغّال: باقي أدوات القياس (الحفظ الحي للسجل، الـcensus) تسكت لحد ما يوقف
static var recording_active: bool = false

var last_status: String = ""

var _recording: bool = false
var _t0_ms: int = 0
var _rec_wall_start: String = ""
var _rec_start_s: float = 0.0         # ticks seconds when the recording began (to pick the matching ErrorLog entries)
var _samples: Array[Dictionary] = []
var _frames: PackedFloat32Array = PackedFloat32Array()   # EVERY frame time (ms), paused / settings-open frames excluded
var _hitches: Array[Vector2] = []     # (الوقت بالثواني، الزمن ms)
var _events: Array[Array] = []        # [الوقت، النص]
const RING_S: float = 3.0             # ثواني مؤقتات الدوال المحفوظة قبل التقطيعة
const BIG_HITCH_MS: float = 100.0
const MAX_DUMPS: int = 20
var _ring: Array[Array] = []          # [الوقت، زمن الإطار، {دالة: us}]
var _causes: Array[Dictionary] = []   # سبب كل تقطيعة (بنفس ترتيب _hitches)
var _dumps: PackedStringArray = PackedStringArray()
var _last_dump: float = -999.0
const Ctx = preload("res://world/perf/PerfContext.gd")
const PATH_S: float = 60.0           # مدة المسار الآلي
var _path_cam: Camera3D = null
var _old_cam: Camera3D = null
var _path_t: float = 0.0
var _auto_path: bool = false
var _res_time: Dictionary = {}       # "دقة / حد FPS" -> ثواني
var _res_last: String = ""
var _pos_last: Vector3 = Vector3.INF
var _t_last: float = 0.0
const Scan = preload("res://world/perf/PerfScan.gd")
var _scan: Scan = null
const Device = preload("res://world/perf/PerfDevice.gd")
var _device: Device = null
const Graph = preload("res://world/perf/PerfGraph.gd")
const SKIP_S: float = 5.0            # أول ثواني التسجيل ما تنحسب
const AUTOSAVE_S: float = 300.0
const AUTOSAVE_PATH := "user://perf_autosave.txt"
var _graph: Graph = null
var _graph_layer: CanvasLayer = null
var _cost_us: int = 0
var _auto_t: float = 0.0
var _autosaving: bool = false
var _pipe_last: int = 0               # عدّاد تجميع الـshaders (pipelines) في الإطار السابق
var _acc_phase: Vector3 = Vector3.ZERO   # مجموع (سكربت، فيزياء، رندر) ms للعيّنة الحالية
var _scopes: PackedStringArray = PackedStringArray()      # snapshots of the GameMonitor scope timers
var _blocked_s: float = 0.0           # seconds skipped (pause / settings open)
var _was_blocked: bool = false

var _acc_time: float = 0.0
var _acc_frames: int = 0
var _acc_sum: float = 0.0
var _acc_max: float = 0.0
var _acc_min: float = 1.0e9
var _acc_list: PackedFloat32Array = PackedFloat32Array()
var _scope_t: float = 0.0
var _pending_name: String = ""
var _pending_text: String = ""


# ------------------------------------------------------------------ report

const COLUMNS: Array[String] = ["t", "fps", "avg_ms", "max_ms", "min_ms", "p99_ms", "script_ms", "phys_ms", "draws", "objects",
	"tris_k", "nodes", "orphans", "objs", "ram_mb", "vram_mb", "tex_mb", "buf_mb", "p3d_active", "p3d_pairs", "p3d_islands",
	"traffic", "police", "bottleneck", "scenario", "weather", "hour", "speed", "npc", "cam_x", "cam_y", "cam_z", "scale3d"]


# ------------------------------------------------------------------ texture audit (are the textures compressed?)

const AUDIT_TEXTURES: Array[String] = [
	"res://assets/terrain/forest_floor_color.jpg", "res://assets/terrain/rock_color.jpg", "res://assets/terrain/path_color.jpg",
	"res://assets/terrain/beach_color.jpg", "res://assets/forest/textures/TreeLeaves_basecolor.webp",
	"res://assets/forest/textures/Oak_basecolor.webp"]


# ------------------------------------------------------------------ full isolation test (اختبار الأداء الشامل)
# يطفي كل ميزة في اللعبة "حرفياً" واحدة واحدة ويقيس كم توفّر من الإطار / GPU / Draw / سكربتات / فيزياء.
# "الإطفاء" = الإخفاء من الرسم (visible + layers) + إيقاف المعالجة (process_mode) + إلغاء كل مجسمات التصادم تحتها
#   (طبقة/قناع = 0 + تعطيل الأشكال) + تجميد الأجسام الفيزيائية + إيقاف الجسيمات والأصوات والـ RayCast والـ SubViewport.
# كل شيء مؤقت: بعد كل اختبار يرجع كل شيء كما كان تماماً، وعند الانتهاء تُحفظ النتائج تلقائياً.
# الميزات تُكتشف تلقائياً من المشهد الشغّال (ما فيه أسماء ثابتة): أي ميزة تنضاف للعبة لاحقاً تدخل الاختبار لحالها.

const ISO_WARMUP: float = 0.8
const ISO_MEASURE: float = 3.0
const REF_EVERY: int = 10   # كل كم اختبار نعيد قياس المرجع (يكشف ارتفاع حرارة الجوال والانحراف)

const AR_NAMES: Dictionary = {
	"WorldEnvironment": "السماء والبيئة", "Sun": "الشمس", "DayNightCycle": "دورة الليل والنهار",
	"PerformanceManager": "مدير الكلنج", "WeatherController": "الطقس", "AdminState": "الإدارة", "BuildSave": "حفظ البناء",
	"CarSystem": "نظام السيارات", "HelicopterSystem": "الهليكوبتر", "DroneSystem": "الدرون", "NpcManager": "الـ NPC",
	"TrafficManager": "سيارات الزحمة", "Player": "اللاعب", "TouchControls": "أزرار اللمس", "DeathScreen": "شاشة الموت",
	"PauseMenu": "قائمة الإيقاف", "ChatSystem": "الشات", "PhoneSystem": "الجوال", "MainMenu": "القائمة الرئيسية",
	"Map": "الخريطة بالكامل", "Ground": "الأرض", "Chunks": "قطع التضاريس", "Water": "الماء", "Vegetation": "الغابة (أشجار/عشب)",
	"MapLimit": "حدود الخريطة", "SpawnPoints": "نقاط الظهور", "ForestAmbience": "أجواء الغابة", "Buildings": "المباني",
	"Mines": "المناجم", "City": "المدينة", "CityRoot": "المدينة", "Collision": "التصادم", "CityDressing": "تزيين المدينة",
	"Restaurant": "المطعم", "BeachTerrain": "الشاطئ", "SeaFloor": "قاع البحر", "BeachBody": "تصادم الشاطئ",
	"SeaLimit": "حد البحر", "Buoys": "العوامات", "Sea": "البحر", "SeaController": "متحكم البحر", "Lake": "البحيرة", "River": "النهر",
}

var _iso_lines: PackedStringArray = PackedStringArray()
var _iso_running: bool = false
var last_test_path: String = ""

var _u: Array = []                  # undo list of the current test: [object, property, old value] or [null, "", Callable]
var _protect: Dictionary = {}       # nodes that must never be touched (this logger, its overlay, FrameGovernor, SettingsScreen)
var _pin_nodes: Array = []          # [node, transform] of every body that could fall while collisions are off
var _pin_pl: Node3D = null
var _pin_pl_t: Transform3D = Transform3D.IDENTITY
var _cls_cache: Dictionary = {}
