class_name ErrorLog
extends Logger
## Catches EVERY error and warning of the game (script errors, engine errors, shader errors, push_error, push_warning) from the moment
## the game starts (Boot calls ErrorLog.install() first thing). Shown in Settings > "الأخطاء"; the button there saves the whole log to
## Downloads as "logs rivalstreet.txt".
##   * EVERY occurrence is written, literally and in order, to user://rivalstreet_errors.log at once (flushed, with its backtrace): nothing is
##     merged or dropped in the saved file. Only the on-screen list / the summary merge identical entries (count);
##   * after a crash the log is not lost: the next launch keeps it as user://rivalstreet_errors_prev.log and the saved report adds it
##     whole as "الجلسة السابقة";
##   * thread safe (the engine can report an error from any thread).

const CUR_PATH := "user://rivalstreet_errors.log"
const PREV_PATH := "user://rivalstreet_errors_prev.log"
const OUT_NAME := "logs rivalstreet.txt"
const MAX_ENTRIES: int = 3000
const MAX_FILE_BYTES: int = 200 * 1024 * 1024   # only a safety stop for the disk (an error every frame for hours)
# PERF: the same kind|where|msg is written in full only DUP_FREE times; after that one "[REPEAT]" summary line per DUP_INTERVAL_S (with the
# count) instead of formatting + writing + flushing every occurrence. Plain warnings/errors are flushed by the watchdog every FLUSH_INTERVAL_S;
# SCRIPT / SHADER errors, STALL and BREADCRUMB are flushed at once (a native crash right after them must not lose them).
const DUP_FREE: int = 20
const DUP_INTERVAL_S: float = 1.0
const FLUSH_INTERVAL_S: float = 0.5
const MAX_DUP_KEYS: int = 4000

static var instance: ErrorLog = null
static var had_prev: bool = false          # a log of a previous session exists (the game was closed / crashed)
static var _auto_done: bool = false
const CRASH_NAME := "logs rivalstreet crash.txt"
const LIVE_NAME := "logs rivalstreet live.txt"
const LIVE_TAIL_BYTES: int = 400 * 1024   # the live file = header + the last 400 KB of the session (small, written often)
static var _live_seq: int = -1
static var _live_perm: bool = false
const HB_PATH := "user://rivalstreet_hb.log"
const HB_PREV := "user://rivalstreet_hb_prev.log"
var _wd: Thread = null
var _wd_stop: bool = false

var _mutex := Mutex.new()
var _dup: Dictionary = {}            # key -> [total, last_write_t, pending, kind, where, msg]  (repeat throttle)
var _pending_n: int = 0              # keys with pending (suppressed) repeats not yet summarised in the file
var _dirty: bool = false             # written but not flushed yet
var _last_flush_t: float = 0.0
var _entries: Array[Dictionary] = []
var _index: Dictionary = {}          # key -> position in _entries
var _errors: int = 0                 # occurrences (not merged)
var _warnings: int = 0
var _dropped: int = 0
var _file: FileAccess = null
var _bytes: int = 0
var _seq: int = 0
var _busy: bool = false
var _started: String = ""
var _crumb: String = ""              # last BREADCRUMB text (push_warning("BREADCRUMB ...") from the game code) + its time
var _crumb_t: float = 0.0

## needle (in the message / place) -> the likely cause, in Arabic. First match wins.
const HINTS: Array = [
	["p_image.is_null() || p_image->is_empty()", "رُفعت صورة فاضية لتكستشر: غالباً حرف/نص ما انرسم في أطلس الخطوط (Label/Label3D)، أو صورة Decal/Viewport رجعت فاضية قبل ما تجهز."],
	["'meta' values with the key", "الكود قرأ ميتا (set_meta) ما انحطّت على هذي العقدة: الترتيب غلط أو العقدة انحذفت. الحل: فحص has_meta قبل get_meta."],
	["nothing to carve", "قص جزء السيارة ما لقى أي مثلثات داخل الصندوق: اسم ميش الجسم ما طابق النمط، أو أبعاد الصندوق ما تناسب الموديل."],
	["missing sound", "ملف الصوت مو موجود بالمسار المكتوب: الملف ما انرفع، أو المسار غلط."],
	["Invalid access to property or key", "الكود يقرأ متغير/مفتاح غير موجود في الكائن (اسم غلط أو قاموس ناقص)."],
	["on a null instance", "الكود ينادي دالة على كائن فاضي (null): العقدة انحذفت أو ما انبنت بعد."],
	["Nonexistent function", "استدعاء دالة غير موجودة في هذا الكائن: اسم الدالة غلط أو النوع مو اللي متوقعه الكود."],
	["out of size", "رقم عنصر خارج حجم المصفوفة (Index out of bounds)."],
	["out of bounds", "رقم عنصر خارج الحدود."],
	["Division by zero", "قسمة على صفر."],
	["Cannot open file", "الملف ما انفتح: مسار غلط أو الملف مو موجود أو ما فيه صلاحية."],
	["No loader found", "المحرك ما عرف يحمّل هذا الملف (صيغة غير مدعومة أو ما انعمله import)."],
	["Failed loading resource", "فشل تحميل مورد: الملف ناقص أو تالف أو ما انرفع للمشروع."],
	["out of memory", "خلصت الذاكرة. على الجوال هذا غالباً يسبب إغلاق اللعبة بدون رسالة."],
	["Out of memory", "خلصت الذاكرة. على الجوال هذا غالباً يسبب إغلاق اللعبة بدون رسالة."],
	["Cannot allocate", "المحرك ما قدر يحجز ذاكرة (ذاكرة الجهاز ممتلئة)."],
	["FSR1 3D scaling", "FSR يشتغل فقط مع Forward+؛ الجهاز يستخدم Mobile renderer فالمحرك يتجاهله."],
	["V-Sync mode", "الجهاز ما يدعم إيقاف V-Sync فرجّع المحرك للوضع المفعّل (ما فيه ضرر)."],
	["Realtime Skies", "السماء الحية تستخدم 256 دائماً (تنبيه فقط)."],
	["Parameter \"", "المحرك استلم قيمة فاضية (null) في دالة داخلية: غالباً مورد/عقدة انحذفت أو ما انحمّلت."],
]


static func install() -> void:
	if instance != null:
		return
	if FileAccess.file_exists(CUR_PATH):
		DirAccess.remove_absolute(PREV_PATH)
		DirAccess.rename_absolute(CUR_PATH, PREV_PATH)
		had_prev = true
		if FileAccess.file_exists(HB_PATH):
			DirAccess.remove_absolute(HB_PREV)
			DirAccess.rename_absolute(HB_PATH, HB_PREV)
	var l := ErrorLog.new()
	l._started = Time.get_datetime_string_from_system()
	l._file = FileAccess.open(CUR_PATH, FileAccess.WRITE)
	instance = l
	OS.add_logger(l)
	l._wd = Thread.new()
	l._wd.start(l._watchdog)


## Background thread: once a second it overwrites a tiny file with the state of the game (fps, memory, last step). If the main thread stops
## drawing frames for 2 s+ (a freeze: Android kills a frozen app after ~5 s, with no error at all) it writes a [STALL] line to the log.
## So after a silent close the report tells: froze (STALL + the step) / memory (the last numbers) / neither (a native crash).
func _watchdog() -> void:
	var last_frame: int = Engine.get_frames_drawn()
	var same: int = 0
	var stall_logged: bool = false
	while not _wd_stop:
		OS.delay_msec(500)
		var f: int = Engine.get_frames_drawn()
		if f == last_frame:
			same += 1
		else:
			same = 0
			stall_logged = false
		last_frame = f
		var now: float = float(Time.get_ticks_msec()) / 1000.0
		_flush_tick(now)
		var line: String = "t=%.1fs frames=%d stalled=%.1fs fps=%d ram=%dMB vram=%dMB objects=%d nodes=%d | last step: %s (%.1fs ago)" % [now, f, same * 0.5, int(Engine.get_frames_per_second()), int(OS.get_static_memory_usage() / 1048576), int(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0), int(Performance.get_monitor(Performance.OBJECT_COUNT)), int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)), _crumb, now - _crumb_t]
		var hb := FileAccess.open(HB_PATH, FileAccess.WRITE)
		if hb != null:
			hb.store_string(line + "\n")
			hb.close()
		if same >= 4 and not stall_logged:   # 2 s without a frame
			stall_logged = true
			_mutex.lock()
			_seq += 1
			_persist("#%d [STALL] the game stopped drawing frames | %s\n\n" % [_seq, line], true)
			_mutex.unlock()


# ───────────── the Logger callbacks ─────────────

func _log_error(function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, script_backtraces: Array[ScriptBacktrace]) -> void:
	if _busy:
		return
	_busy = true
	_mutex.lock()
	var kind: String = "ERROR"
	match error_type:
		Logger.ERROR_TYPE_WARNING:
			kind = "WARNING"
		Logger.ERROR_TYPE_SCRIPT:
			kind = "SCRIPT ERROR"
		Logger.ERROR_TYPE_SHADER:
			kind = "SHADER ERROR"
	var msg: String = rationale if rationale != "" else code
	if rationale != "" and code != "" and code != rationale:
		msg = code + " | " + rationale
	var where: String = "%s (%s:%d)" % [function, file, line]
	var now: float = float(Time.get_ticks_msec()) / 1000.0
	if kind == "WARNING" and msg.begins_with("BREADCRUMB"):   # a step marker from the game code, not a problem: written but not counted
		_crumb = msg
		_crumb_t = now
		_seq += 1
		_persist("#%d [BREADCRUMB] %s (+%.1fs) | %s\n\n" % [_seq, Time.get_datetime_string_from_system(), now, msg], true)
		_mutex.unlock()
		_busy = false
		return
	var key: String = kind + "|" + where + "|" + msg
	if kind == "WARNING":
		_warnings += 1
	else:
		_errors += 1
	var date: String = Time.get_datetime_string_from_system()
	# the on-screen list / summary still merges and counts EVERY occurrence (cheap); only the file write is throttled
	if _index.has(key):
		var e: Dictionary = _entries[int(_index[key])]
		e["n"] = int(e["n"]) + 1
		e["last"] = now
	elif _entries.size() >= MAX_ENTRIES:
		_dropped += 1
	else:
		_index[key] = _entries.size()
		_entries.append({"kind": kind, "msg": msg, "where": where, "n": 1, "first": now, "last": now, "date": date, "hint": _hint(kind, msg, where)})
	# PERF: repeat throttle. After DUP_FREE occurrences of the same key nothing is formatted or written here (no backtrace / hint / context
	# string): _flush_tick writes one summary line per second with the count.
	if _dup.has(key):
		var d: Array = _dup[key]
		d[0] = int(d[0]) + 1
		if int(d[0]) > DUP_FREE:
			if int(d[2]) == 0:
				_pending_n += 1
			d[2] = int(d[2]) + 1
			_mutex.unlock()
			_busy = false
			return
	elif _dup.size() < MAX_DUP_KEYS:
		_dup[key] = [1, now, 0, kind, where, msg]
	else:
		_dup.clear()   # safety: a flood of different messages must not grow this forever (pending counts of old keys are dropped)
		_pending_n = 0
	if _dup.has(key):
		(_dup[key] as Array)[1] = now
	var bt: String = ""
	for b in script_backtraces:
		if b != null and not b.is_empty():
			bt += b.format() + "\n"
	_seq += 1
	var hint: String = _hint(kind, msg, where)
	var urgent: bool = kind == "SCRIPT ERROR" or kind == "SHADER ERROR"
	_persist(_format_occurrence(_seq, kind, date, now, where, msg, bt.strip_edges(), hint, _context(now)), urgent)   # the first DUP_FREE occurrences go to the file in full
	_mutex.unlock()
	_busy = false


func _log_message(_message: String, _error: bool) -> void:
	pass


## Called with _mutex held. force_flush = flush now (SCRIPT/SHADER error, STALL, BREADCRUMB); else the watchdog flushes within FLUSH_INTERVAL_S.
func _persist(text: String, force_flush: bool = false) -> void:
	if _file == null or _bytes > MAX_FILE_BYTES:
		return
	_file.store_string(text)
	_bytes += text.length()
	if force_flush:
		_file.flush()
		_dirty = false
	else:
		_dirty = true


## Called with _mutex held: one "[REPEAT]" line for every key whose repeats were suppressed (at most once per DUP_INTERVAL_S per key).
func _write_repeats(now: float, force: bool) -> void:
	if _pending_n <= 0:
		return
	for k in _dup:
		var d: Array = _dup[k]
		if int(d[2]) <= 0 or (not force and now - float(d[1]) < DUP_INTERVAL_S):
			continue
		_seq += 1
		_persist("#%d [REPEAT] %s (+%.1fs) | %s\n    %s\n    تكرار: %d مرة بالمجموع (+%d منذ آخر كتابة)\n\n" % [_seq, d[3], now, d[4], String(d[5]).replace("\n", "\n    "), int(d[0]), int(d[2])])
		d[1] = now
		d[2] = 0
		_pending_n -= 1


## Watchdog thread, every 500 ms: repeat summaries + the delayed flush.
func _flush_tick(now: float) -> void:
	_mutex.lock()
	_write_repeats(now, false)
	if _dirty and _file != null:
		_file.flush()
		_dirty = false
	_mutex.unlock()


## Writes every pending repeat summary and flushes. Called when the app goes to the background / closes (CrashGuard), so the tail of the log is never lost.
static func flush_now() -> void:
	var l: ErrorLog = instance
	if l == null:
		return
	l._mutex.lock()
	l._write_repeats(float(Time.get_ticks_msec()) / 1000.0, true)
	if l._file != null:
		l._file.flush()
	l._dirty = false
	l._mutex.unlock()


static func _fmt_time(t: float) -> String:
	return "%d:%02d" % [int(t) / 60, int(t) % 60]


static func _format_occurrence(n: int, kind: String, date: String, t: float, where: String, msg: String, bt: String, hint: String = "", ctx: String = "") -> String:
	var s: String = "#%d [%s] %s (+%.1fs) | %s\n    %s\n" % [n, kind, date, t, where, msg.replace("\n", "\n    ")]
	s += "    السبب المحتمل: " + hint + "\n"
	if bt != "":
		var first: String = bt.split("\n")[0].strip_edges()
		s += "    أول سطر من كودك (مكان المشكلة): " + first + "\n"
	if ctx != "":
		s += "    الحالة وقتها: " + ctx + "\n"
	if bt != "":
		s += "    --- backtrace ---\n    " + bt.replace("\n", "\n    ") + "\n"
	return s + "\n"


## The likely cause of an error, in Arabic: a known pattern first, else a general explanation by kind / by who reported it.
static func _hint(kind: String, msg: String, where: String) -> String:
	for h in HINTS:
		if msg.contains(String(h[0])) or where.contains(String(h[0])):
			return String(h[1])
	if kind == "SHADER ERROR":
		return "الشيدر ما انترجم: خطأ في كود الشيدر أو ميزة غير مدعومة في كرت الجوال."
	if kind == "SCRIPT ERROR":
		return "خطأ في سكربت اللعبة (GDScript) وقت التشغيل: شوف سطر الكود في الـ backtrace."
	if where.contains("push_warning") or where.contains("push_error"):
		return "رسالة كتبها كود اللعبة نفسه (push_warning/push_error): نص الرسالة هو السبب، والـ backtrace يوضح مين استدعاه."
	if where.contains(".cpp"):
		return "المحرك نفسه رفض عملية (فحص داخلي فشل). اللي استدعاه سطر الـ backtrace إن وُجد؛ وإن ما وُجد فالسبب في المحرك أو في مورد (صورة/ميش/صوت) غير صالح."
	return "ما فيه تفسير جاهز لهذا الخطأ: اقرأ نص الرسالة والـ backtrace."


## A snapshot of the game at the moment of the error (cheap): frame rate, memory, objects, scene, and the last step marker.
static func _context(now: float) -> String:
	var parts: PackedStringArray = PackedStringArray()
	parts.append("FPS=%d" % int(Engine.get_frames_per_second()))
	parts.append("ذاكرة=%dMB" % int(OS.get_static_memory_usage() / 1048576))
	parts.append("فيديو=%dMB" % _vram_mb(now))
	parts.append("كائنات=%d" % int(Performance.get_monitor(Performance.OBJECT_COUNT)))
	parts.append("عقد=%d" % int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)))
	if OS.get_thread_caller_id() == OS.get_main_thread_id():
		var tree := Engine.get_main_loop() as SceneTree
		if tree != null and tree.current_scene != null:
			parts.append("المشهد=" + String(tree.current_scene.name))
	else:
		parts.append("من ثريد خلفي")
	var l: ErrorLog = instance
	if l != null and l._crumb != "":
		parts.append("آخر خطوة: %s (قبلها %.1f ثانية)" % [l._crumb, now - l._crumb_t])
	return " | ".join(parts)


# ───────────── use from the settings screen ─────────────

static func counts() -> Dictionary:
	var l: ErrorLog = instance
	if l == null:
		return {"errors": 0, "warnings": 0, "unique": 0}
	l._mutex.lock()
	var d := {"errors": l._errors, "warnings": l._warnings, "unique": l._entries.size()}
	l._mutex.unlock()
	return d


## Performance warnings ([PERF] / [FPS SWING] / [CLEAN FPS]) logged since `since_s` (ticks seconds), as text lines. Used by the performance recording.
static func perf_entries(since_s: float) -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	var l: ErrorLog = instance
	if l == null:
		return out
	l._mutex.lock()
	for e in l._entries:
		var m: String = String(e["msg"])
		if not (m.begins_with("[PERF") or m.begins_with("[FPS SWING") or m.begins_with("[TRACE") or m.begins_with("[CLEAN FPS")):
			continue
		if float(e["last"]) < since_s:
			continue
		out.append("+%.1fs x%d | %s" % [float(e["first"]) - since_s, int(e["n"]), m.replace("\n", " ")])
	l._mutex.unlock()
	return out


## The last `n` distinct entries as short text (for the list on screen).
static func recent_text(n: int = 15) -> String:
	var l: ErrorLog = instance
	if l == null:
		return "سجل الأخطاء غير مفعّل"
	l._mutex.lock()
	var out: PackedStringArray = PackedStringArray()
	var from: int = maxi(0, l._entries.size() - n)
	for i in range(l._entries.size() - 1, from - 1, -1):
		var e: Dictionary = l._entries[i]
		var tag: String = "⚠ " if String(e["kind"]) == "WARNING" else "✖ "
		out.append("%s%s  x%d\n%s\nالسبب المحتمل: %s" % [tag, String(e["where"]), int(e["n"]), String(e["msg"]).left(220), String(e.get("hint", ""))])
	l._mutex.unlock()
	if out.is_empty():
		return "لا توجد أخطاء ولا تحذيرات حتى الآن ✔"
	return "\n\n".join(out)


static func clear() -> void:
	var l: ErrorLog = instance
	if l == null:
		return
	l._mutex.lock()
	l._entries.clear()
	l._index.clear()
	l._errors = 0
	l._warnings = 0
	l._dropped = 0
	l._bytes = 0
	l._seq = 0
	l._dup.clear()
	l._pending_n = 0
	l._dirty = false
	l._file = FileAccess.open(CUR_PATH, FileAccess.WRITE)
	l._mutex.unlock()


## Header + a merged summary (short). The full literal log is appended by save_report() straight from the files.
static func build_header() -> String:
	var l: ErrorLog = instance
	var o: PackedStringArray = PackedStringArray()
	o.append("logs rivalstreet - سجل أخطاء وتحذيرات لعبة RivalStreet (كل شيء حرفياً بالترتيب الزمني)")
	o.append("وقت الحفظ: " + Time.get_datetime_string_from_system())
	o.append("%s | %s | Godot %s | %s" % [OS.get_name(), OS.get_model_name(), Engine.get_version_info().get("string", "?"), _adapter()])
	o.append("مدة تشغيل اللعبة: " + _fmt_time(float(Time.get_ticks_msec()) / 1000.0))
	if l == null:
		o.append("سجل الأخطاء غير مفعّل")
		return "\n".join(o) + "\n"
	l._mutex.lock()
	o.append("بداية الجلسة: " + l._started)
	o.append(GlitchGuard.report())   # what the glitch protection had to repair this session
	o.append("الأخطاء: %d مرة (%d نوع مختلف) | التحذيرات: %d مرة (%d نوع مختلف)" % [l._errors, _count_kind(l, false), l._warnings, _count_kind(l, true)])
	if l._bytes > MAX_FILE_BYTES:
		o.append("تنبيه: وصل حجم السجل للحد الأقصى وتوقف التسجيل بعد السطر #%d" % l._seq)
	o.append("")
	o.append("================ ملخص (المتشابه مدموج مع عدد تكراره) ================")
	if l._entries.is_empty():
		o.append("لا توجد أخطاء ولا تحذيرات")
	for e in l._entries:
		o.append("%dx [%s] %s | %s" % [int(e["n"]), String(e["kind"]), String(e["where"]), String(e["msg"]).left(200).replace("\n", " ")])
		o.append("      السبب المحتمل: " + String(e.get("hint", "")))
	l._mutex.unlock()
	o.append("")
	return "\n".join(o) + "\n"


static func _count_kind(l: ErrorLog, warn: bool) -> int:
	var n: int = 0
	for e in l._entries:
		if (String(e["kind"]) == "WARNING") == warn:
			n += 1
	return n


## Copies a whole log file (any size) into `out`, in chunks.
static func _append_file(out: FileAccess, path: String) -> void:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		out.store_string("(غير موجود)\n")
		return
	while not f.eof_reached():
		var buf: PackedByteArray = f.get_buffer(65536)
		if buf.is_empty():
			break
		out.store_buffer(buf)
	f.close()


static func _write_full(path: String) -> bool:
	var out := FileAccess.open(path, FileAccess.WRITE)
	if out == null:
		return false
	out.store_string(build_header())
	out.store_string("================ كل السجلات حرفياً (الأخطاء والتحذيرات بالترتيب الزمني) ================\n")
	var l: ErrorLog = instance
	if l != null:
		l._mutex.lock()
		if l._file != null:
			l._file.flush()
		l._mutex.unlock()
	_append_file(out, CUR_PATH)
	if FileAccess.file_exists(PREV_PATH):
		out.store_string("\n" + _prev_summary() + "\n")
		out.store_string("\n================ الجلسة السابقة كاملة (إذا اللعبة كرشت، سبب الكراش غالباً في آخرها) ================\n")
		_append_file(out, PREV_PATH)
	out.close()
	return FileAccess.file_exists(path)


## What the previous session was doing when it ended: its last step marker and its last entry (if the game crashed, this is where).
static func _prev_summary() -> String:
	var f := FileAccess.open(PREV_PATH, FileAccess.READ)
	if f == null:
		return ""
	var text: String = f.get_as_text()
	f.close()
	var blocks: PackedStringArray = text.split("\n\n", false)
	var last_crumb: String = ""
	var last_entry: String = ""
	for b in blocks:
		if b.contains("[BREADCRUMB]"):
			last_crumb = b.strip_edges()
		last_entry = b.strip_edges()
	var o: String = "================ ملخص آخر لحظات الجلسة السابقة ================\n"
	o += "آخر خطوة مسجلة: " + (last_crumb if last_crumb != "" else "لا توجد") + "\n"
	o += "آخر سجل قبل ما تنتهي الجلسة:\n" + last_entry + "\n"
	if FileAccess.file_exists(HB_PREV):
		var hf := FileAccess.open(HB_PREV, FileAccess.READ)
		if hf != null:
			o += "آخر نبضة قبل ما تنتهي الجلسة (حالة اللعبة كل نص ثانية): " + hf.get_as_text().strip_edges() + "\n"
			hf.close()
	var stall_n: int = text.count("[STALL]")
	o += "عدد مرات تجمّد اللعبة (STALL): %d\n" % stall_n
	o += "ملاحظة: لو اللعبة قفلت فجأة بدون رسالة، فالسبب غالباً بعد آخر سجل هنا (كراش من المحرك/الذاكرة ما يكتب شي)."
	return o


## No button needed: at the next launch the previous session's log (where a crash shows) is written by itself to Downloads / Documents
## as "logs rivalstreet crash.txt" (and to the game's own folder). Boot calls it at start and again a few seconds later (the Android storage
## permission is answered asynchronously). Returns true once it was written to a place the person can reach.
static func auto_save_previous() -> bool:
	if _auto_done or not had_prev or not FileAccess.file_exists(PREV_PATH):
		return _auto_done
	if OS.get_name() == "Android":
		OS.request_permissions()
	var ok: bool = false
	for dir_type in [OS.SYSTEM_DIR_DOWNLOADS, OS.SYSTEM_DIR_DOCUMENTS]:
		var d: String = OS.get_system_dir(dir_type)
		if d.is_empty():
			continue
		if _write_prev(d.path_join(CRASH_NAME)):
			ok = true
			break
	_write_prev("user://" + CRASH_NAME)
	if ok:
		_auto_done = true
	return ok


static func _write_prev(path: String) -> bool:
	var out := FileAccess.open(path, FileAccess.WRITE)
	if out == null:
		return false
	out.store_string("logs rivalstreet crash - الجلسة السابقة (إذا اللعبة كرشت، السبب غالباً في آخرها)\n")
	out.store_string("المحفوظ: " + Time.get_datetime_string_from_system() + "\n")
	out.store_string("%s | %s | Godot %s | %s\n\n" % [OS.get_name(), OS.get_model_name(), Engine.get_version_info().get("string", "?"), _adapter()])
	out.store_string(_prev_summary() + "\n\n")
	out.store_string("================ الجلسة السابقة كاملة ================\n")
	_append_file(out, PREV_PATH)
	out.close()
	return FileAccess.file_exists(path)


## Live save: called every ~20 s by GameMonitor. Writes "logs rivalstreet live.txt" to Downloads (else Documents) ONLY when something new was logged
## since the last live save: the file is always current, so even a crash / kill leaves an up-to-date report. Header + last 400 KB of the session.
static func save_live() -> bool:
	var l: ErrorLog = instance
	if l == null or l._seq == _live_seq:
		return false
	_live_seq = l._seq
	if OS.get_name() == "Android" and not _live_perm:
		_live_perm = true
		OS.request_permissions()
	l._mutex.lock()
	if l._file != null:
		l._file.flush()
	l._mutex.unlock()
	var targets: Array[String] = []
	for dir_type in [OS.SYSTEM_DIR_DOWNLOADS, OS.SYSTEM_DIR_DOCUMENTS]:
		var d: String = OS.get_system_dir(dir_type)
		if not d.is_empty():
			targets.append(d.path_join(LIVE_NAME))
			break
	targets.append("user://" + LIVE_NAME)
	var wrote: bool = false
	var head: String = build_header()
	for path in targets:
		var out := FileAccess.open(path, FileAccess.WRITE)
		if out == null:
			continue
		out.store_string(head)
		out.store_string("================ آخر السجلات حرفياً (آخر %d كيلوبايت من الجلسة) ================\n" % (LIVE_TAIL_BYTES / 1024))
		var src := FileAccess.open(CUR_PATH, FileAccess.READ)
		if src != null:
			var flen: int = src.get_length()
			if flen > LIVE_TAIL_BYTES:
				src.seek(flen - LIVE_TAIL_BYTES)
			out.store_buffer(src.get_buffer(mini(flen, LIVE_TAIL_BYTES)))
			src.close()
		out.close()
		wrote = true
	return wrote


## Saves "logs rivalstreet.txt" in Downloads (else Documents), always a copy in the game's own folder. Returns a status text.
static func save_report() -> String:
	var saved: PackedStringArray = PackedStringArray()
	if OS.get_name() == "Android":
		OS.request_permissions()
	for dir_type in [OS.SYSTEM_DIR_DOWNLOADS, OS.SYSTEM_DIR_DOCUMENTS]:
		var d: String = OS.get_system_dir(dir_type)
		if d.is_empty():
			continue
		var p: String = d.path_join(OUT_NAME)
		if _write_full(p):
			saved.append(p)
			break
	var pu: String = "user://" + OUT_NAME
	if _write_full(pu):
		saved.append(ProjectSettings.globalize_path(pu))
	if saved.is_empty():
		return "ما قدرت أحفظ الملف."
	var sz: int = 0
	var fs := FileAccess.open(pu, FileAccess.READ)
	if fs != null:
		sz = fs.get_length()
		fs.close()
	return "تم حفظ كل السجلات (%d كيلوبايت): " % (sz / 1024) + "\n".join(saved)


## The GPU name never changes: ask the RenderingServer once (every call synchronises the render thread, and save_live runs every few seconds).
static var _adapter_cache: String = ""
static func _adapter() -> String:
	if _adapter_cache == "":
		_adapter_cache = RenderingServer.get_video_adapter_name()
	return _adapter_cache


## RENDER_* monitors make the main thread wait for the render thread (a full sync). A burst of errors used to do that once per error:
## the value is now read at most once every 2 seconds.
static var _vram_t: float = -100.0
static var _vram_v: int = 0
static func _vram_mb(now: float) -> int:
	if now - _vram_t >= 2.0:
		_vram_t = now
		_vram_v = int(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0)
	return _vram_v
