extends RefCounted
## يقيس كم أخذ كل جزء من التحميل ويطبع في اللوق ترتيب الأبطأ حتى تعرف مين السبب مباشرة.
## الاستخدام:  var t := Time.get_ticks_msec();  ...شغل...;  LoadProfiler.rec("اسم الجزء", t)          ← مرحلة كبيرة (STAGE)
##             LoadProfiler.rec("اسم الجزء", t, true)                                              ← خطوة صغيرة داخل مرحلة (STEP)
## آخر التحميل (MenuGame) يستدعي report() فتطلع في اللوق أسطر:
##   [SLOWEST-STAGE #1] ...   أبطأ المراحل
##   [SLOWEST-STEP #1] ...    أبطأ الخطوات الصغيرة (مثل: car supra: collision)
## ملاحظة: الخطوات داخل المراحل (يعني مجموعها متداخل مع المرحلة)، فلا تجمعهم.

const TOP_N := 12

static var _stage: Dictionary = {}   # الاسم -> [مجموع ms, عدد المرات]
static var _step: Dictionary = {}


static func rec(name: String, t0_ms: int, is_step: bool = false) -> void:
	record(name, Time.get_ticks_msec() - t0_ms, is_step)


static func record(name: String, ms: int, is_step: bool = false) -> void:
	var d: Dictionary = _step if is_step else _stage
	var e: Array = d.get(name, [0, 0])
	e[0] = int(e[0]) + ms
	e[1] = int(e[1]) + 1
	d[name] = e


static func _lines(d: Dictionary, tag: String) -> void:
	var names: Array = d.keys()
	names.sort_custom(func(a, b) -> bool: return int((d[a] as Array)[0]) > int((d[b] as Array)[0]))
	var total := 0
	for n in names:
		total += int((d[n] as Array)[0])
	var k := 0
	for n in names:
		if k >= TOP_N:
			break
		k += 1
		var e: Array = d[n]
		var pct := int(round(100.0 * float(e[0]) / float(maxi(total, 1))))
		push_warning("[%s #%d] %s: %d ms%s (%d%%)" % [tag, k, String(n), int(e[0]), (" x%d" % int(e[1])) if int(e[1]) > 1 else "", pct])


## يطبع الترتيب في اللوق (push_warning = يظهر في ملف اللوق مع الباقي). آمن لو انستدعى أكثر من مرة.
static func report() -> void:
	if _stage.is_empty() and _step.is_empty():
		return
	_lines(_stage, "SLOWEST-STAGE")
	_lines(_step, "SLOWEST-STEP")
	_stage.clear()
	_step.clear()
