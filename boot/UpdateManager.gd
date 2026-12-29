extends Node
## نظام التحديثات (أندرويد فقط).
## 1) يقرأ version.json من آخر Release في ريبو التحديثات.
## 2) يقارن versionCode المثبّت مع السيرفر، ويختار APK حسب معمارية الجهاز (arm64 / arm32).
## 3) يعرض شاشة التحديث. التحميل عبر خدمة أندرويد أمامية (RivalStreetDownloadService، بدون DownloadManager): أول ما يضغط اللاعب
##    "تحديث" تُقفل الشاشة وتكمل اللعبة والتحميل يمشي حتى لو صغّر اللعبة أو قفل الجهاز، مع إشعار فيه شريط التقدم وزر إلغاء.
##    التحديث الإجباري يبقى على الشاشة الكاملة لين يخلص التحميل.
##    الاستكمال: لو انقطع التحميل أو انقفل التطبيق يبقى الملف الناقص ويكمل من نفس المكان (HTTP Range)، وما يتسمّى APK
##    إلا بعد ما يطابق sha256. وقبل التثبيت نفحصه مرة ثانية، فالملف التالف ما يُثبّت أبداً.
## 4) يتحقق من sha256 ثم يفتح مثبّت أندرويد.
## الفحص التلقائي مرة وحدة فقط عند بداية اللعبة (run). الفحص اليدوي من الإعدادات > اللعبة (check_manual).
## الاتصال: أي شبكة (واي فاي / بيانات / إيثرنت / VPN، IPv4 / IPv6 / ثنائي) لفحص السيرفر عبر HTTPRequest، والتحميل عبر خدمة أندرويد،
## مع إعادة محاولة ورابط بديل (GitHub API) إذا فشل الرابط الأساسي.
## يُنشأ من Boot.gd ويبقى تحت root عشان يكمل مراقبة التحميل بعد دخول اللعبة.
## على غير أندرويد (أو بدون بلقن RivalStreetUpdater) لا يسوي شي.

const REPO := "yarmka/rivalstreet-updates"
const MANIFEST_URL := "https://github.com/" + REPO + "/releases/latest/download/version.json"
const PLUGIN := "RivalStreetUpdater"
const APK_NAME := "rivalstreet_update.apk"
const STATE_PATH := "user://update_state.json"
const API_URL := "https://api.github.com/repos/" + REPO + "/releases/latest"   # بديل إذا فشل الرابط الأساسي
const CHECK_TIMEOUT := 6.0   # مهلة كل محاولة فحص عند بداية اللعبة (إذا ما في نت نكمل اللعبة عادي)
const CHECK_TIMEOUT_MANUAL := 12.0   # مهلة الفحص اليدوي (اللاعب ينتظر الرد)
const AUTO_RETRIES := 2      # إعادة تلقائية لو فشل التحميل (قبل ما نعرض خطأ)
const BG_WINDOW := 60.0       # الفحص بالخلفية يستمر هالمدة (ثانية) حتى لو اللاعب دخل القائمة/الماب، بدون مرحلة خاصة تعطّل الدخول
const BG_RETRY_GAP := 4.0
const POLL := 0.25           # كل كم ثانية نحدّث التقدم

const UpdateScreenScript = preload("res://ui/UpdateScreen.gd")

signal status_changed(text: String, kind: String)   # kind: info / ok / error (للإعدادات)

var _p: Object = null
var _screen: CanvasLayer = null
var _act := ""
var busy := false            # فحص أو عرض تحديث شغّال الحين
var _bg_mode := false        # الفحص التلقائي يشتغل بالخلفية (مهلات أطول لأن ما أحد ينتظره)
var _check_done := false     # وصلنا للسيرفر (أو في تحديث من جلسة سابقة): ما نعيد الفحص
var _bg := false             # تحميل شغّال بالخلفية
var _last_error := ""          # آخر سبب فشل من الخدمة: network (المحمّل محفوظ) / corrupt (انحذف) / http
var _hud: CanvasLayer = null    # مؤشر التحميل الصغير أثناء اللعب
var _hud_fill: ColorRect = null
var _hud_label: Label = null
var last_status := ""


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_to_group("update_manager")
	if OS.get_name() == "Android" and Engine.has_singleton(PLUGIN):
		_p = Engine.get_singleton(PLUGIN)
	elif OS.get_name() == "Android":
		print_verbose("UpdateManager: RivalStreetUpdater plugin not in this build (updates disabled).")


## الفحص التلقائي عند بداية اللعبة. يرجع عندما تكمل اللعبة (لا يرجع أبداً في التحديث الإجباري قبل ما يثبّت اللاعب).
func run() -> void:
	await _flow(false)


## الفحص التلقائي بالخلفية: ما يوقف الدخول للعبة. يعيد المحاولة حتى BG_WINDOW ثانية (النت الضعيف)، وإذا لقى تحديث تطلع شاشة التحديث فوق اللعبة.
## ينادى بدون await من Boot.gd؛ المدير يبقى تحت root فيكمل شغله والقائمة/الماب شغّالة.
func run_background() -> void:
	if _p == null:
		return
	_bg_mode = true
	var t0: int = Time.get_ticks_msec()
	while float(Time.get_ticks_msec() - t0) / 1000.0 < BG_WINDOW:
		await _flow(false)
		if _check_done:
			break
		await get_tree().create_timer(BG_RETRY_GAP, true).timeout
	_bg_mode = false


## الفحص اليدوي (الإعدادات > اللعبة). النتيجة تظهر عبر status_changed.
func check_manual() -> void:
	if busy:
		return
	await _flow(true)


func is_supported() -> bool:
	return _p != null


func is_screen_open() -> bool:
	return _screen != null and is_instance_valid(_screen)


func installed_code() -> int:
	return int(_p.call("get_version_code")) if _p != null else 0


func _say(text: String, kind: String = "info") -> void:
	last_status = text
	status_changed.emit(text, kind)


func _flow(manual: bool) -> void:
	if _p == null:
		if manual:
			_say("التحديثات تشتغل على أندرويد فقط", "error")
		return
	if busy:
		return
	if _bg:
		if manual:
			_say("التحديث ينحمّل بالخلفية، تابع التقدم من الإشعار", "info")
		return
	busy = true
	await _flow_inner(manual)
	busy = false


func _flow_inner(manual: bool) -> void:
	var installed := int(_p.call("get_version_code"))

	# 1) تحميل من جلسة سابقة: الخدمة ممكن تكون لسا شغّالة أو خلّصت والتطبيق كان بالخلفية
	var st := _load_state()
	if not st.is_empty():
		_check_done = true
		if int(st.get("code", 0)) <= installed:
			_cleanup(st)   # تثبّتت النسخة: نحذف الـ APK القديم
		else:
			var qs := int((_p.call("query_download") as Dictionary).get("status", 0))
			var have_file := FileAccess.file_exists(str(_p.call("get_file_path", APK_NAME)))
			if qs == 1:
				await _drive(st, "watch")
				return
			elif qs == 2 or (have_file and qs != 4):
				await _drive(st, "verify")
				return
			# غير كذا: التحميل الناقص (.part) يبقى محفوظ، والخدمة تكمل منه إذا نفس التحديث

	# 2) فحص السيرفر
	if manual:
		_say("جاري البحث عن تحديث...", "info")
	var man := await _fetch_manifest(manual)
	if not man.is_empty():
		_check_done = true
	if man.is_empty():
		if manual:
			_say("تعذر الاتصال بالسيرفر، تأكد من الإنترنت وأعد المحاولة", "error")
		return
	var info := _pick(man, installed)
	if info.is_empty():
		if manual:
			if int(man.get("version_code", 0)) > installed:
				_say("يوجد تحديث لكن ما فيه ملف مناسب لجهازك", "error")
			else:
				_say("أنت على آخر إصدار ✓", "ok")
		return
	info["resume_bytes"] = int(_p.call("get_partial_size", APK_NAME))
	if manual:
		_say("يوجد تحديث جديد: " + str(info.get("name", "")), "ok")
	await _drive(info, "offer")
	if manual:
		_say("", "info")


# ───────────────────────────── السيرفر ─────────────────────────────

## يجرب الرابط الأساسي ثم البديل (GitHub API). أي شبكة تنفع (IPv4 / IPv6 / بيانات / واي فاي).
func _fetch_manifest(manual: bool = false) -> Dictionary:
	var timeout := CHECK_TIMEOUT_MANUAL if (manual or _bg_mode) else CHECK_TIMEOUT
	var rounds := 2 if (manual or _bg_mode) else 1
	for r in rounds:
		var d := await _get_json(MANIFEST_URL, timeout)
		if d.has("version_code"):
			return d
		# بديل: نقرأ رابط version.json من بيانات آخر Release عبر api.github.com
		var rel := await _get_json(API_URL, timeout)
		var assets: Variant = rel.get("assets", [])
		if assets is Array:
			for a in assets:
				if a is Dictionary and str(a.get("name", "")) == "version.json":
					var u := str(a.get("browser_download_url", ""))
					if u.begins_with("https://"):
						var d2 := await _get_json(u, timeout)
						if d2.has("version_code"):
							return d2
		if r < rounds - 1:
			await get_tree().create_timer(1.0, true).timeout
	return {}


func _get_json(url: String, timeout: float) -> Dictionary:
	var http := HTTPRequest.new()
	http.timeout = timeout
	http.use_threads = true      # DNS/اتصال بخيط منفصل: ما يعلّق اللعبة على الشبكات البطيئة (IPv4/IPv6)
	http.max_redirects = 8
	http.accept_gzip = true
	add_child(http)
	var err := http.request(url, PackedStringArray(["Cache-Control: no-cache", "Accept: application/json", "User-Agent: RivalStreetGame"]))
	if err != OK:
		http.queue_free()
		return {}
	var res: Array = await http.request_completed
	http.queue_free()
	if int(res[0]) != HTTPRequest.RESULT_SUCCESS or int(res[1]) != 200:
		return {}
	var parsed: Variant = JSON.parse_string((res[3] as PackedByteArray).get_string_from_utf8())
	if parsed is Dictionary:
		return parsed
	return {}


## يرجع {} إذا ما في تحديث مناسب لهذا الجهاز.
func _pick(d: Dictionary, installed: int) -> Dictionary:
	var code := int(d.get("version_code", 0))
	if code <= installed:
		return {}
	var apks: Variant = d.get("apk", {})
	if not (apks is Dictionary):
		return {}
	# معماريات الجهاز مرتبة من الأفضل (arm64-v8a ثم armeabi-v7a ...)
	var abis := String(_p.call("get_abis")).split(",", false)
	var entry: Dictionary = {}
	var chosen_abi := ""
	for abi in abis:
		var e: Variant = (apks as Dictionary).get(abi)
		if e is Dictionary and str((e as Dictionary).get("url", "")).begins_with("https://"):
			entry = e
			chosen_abi = abi
			break
	if entry.is_empty():
		push_warning("UpdateManager: لا يوجد APK لمعمارية الجهاز: " + str(abis))
		return {}
	var notes: Variant = d.get("notes", "")
	var notes_text := "\n".join(PackedStringArray(notes)) if notes is Array else str(notes)
	var changes: Array = []
	var raw_changes: Variant = d.get("changes", [])
	if raw_changes is Array:
		changes = raw_changes
	var force := bool(d.get("force", false)) or installed < int(d.get("min_version_code", 0))
	return {
		"code": code,
		"name": str(d.get("version_name", str(code))),
		"notes": notes_text,
		"changes": changes,
		"force": force,
		"abi": chosen_abi,
		"url": str(entry.get("url")),
		"size": int(entry.get("size", 0)),
		"sha": str(entry.get("sha256", "")),
	}


# ───────────────────────────── المسار الرئيسي ─────────────────────────────

func _drive(info: Dictionary, start_phase: String) -> void:
	var force := bool(info.get("force", false))
	_ensure_screen()
	var phase := start_phase
	var err := _fail_message(info) if start_phase == "error" else ""
	while true:
		if phase == "offer":
			_screen.show_available(info, force)
			var a: String = await _wait_action()
			if a != "update":
				_close_screen()
				return
			phase = "start"

		elif phase == "start":
			OS.request_permission("android.permission.POST_NOTIFICATIONS")
			if not _start_download(info):
				err = "تعذر بدء التحميل"
				phase = "error"
				continue
			info["stage"] = "downloading"
			_save_state(info)
			if not force:
				# اللاعب ضغط تحديث: نقفل الشاشة وتكمل اللعبة والتحميل يمشي بالخلفية
				_close_screen()
				_background_continue(info)
				return
			phase = "watch"

		elif phase == "watch":
			var r: String = await _watch(info, force, false)
			if r == "done":
				phase = "verify"
			elif r == "bg":
				_close_screen()
				_background_continue(info)
				return
			elif r == "cancel":
				_cleanup(info)
				phase = "offer"
			else:
				var tries := int(info.get("tries", 0))
				if _last_error == "network" and tries < AUTO_RETRIES:
					# إعادة تلقائية (انقطاع شبكة مؤقت): الخدمة تكمل من نفس المكان
					info["tries"] = tries + 1
					await get_tree().create_timer(1.5, true).timeout
					phase = "start"
					continue
				err = _fail_message(info)
				phase = "error"

		elif phase == "verify":
			_ensure_screen()
			_screen.show_verifying()
			var ok: bool = await _verify(info)
			if ok:
				info["stage"] = "done"
				_save_state(info)
				phase = "ready"
			else:
				_cleanup(info)
				err = "الملف غير مكتمل أو تالف وتم حذفه، أعد التحميل من جديد"
				phase = "error"

		elif phase == "ready":
			_p.call("dismiss_notification")
			_screen.show_ready(force)
			var a2: String = await _wait_action()
			if a2 == "install":
				phase = "install"
			else:
				_close_screen()
				return

		elif phase == "install":
			if not bool(_p.call("can_install")):
				phase = "perm"
				continue
			# فحص أخير قبل التثبيت: الملف ممكن يكون تلف من يوم نزل (تخزين / نسخ)، ما نثبّت إلا ملف سليم
			_ensure_screen()
			_screen.show_verifying()
			if not await _verify(info):
				_cleanup(info)
				err = "ملف التحديث تالف وتم حذفه، أعد التحميل من جديد"
				phase = "error"
				continue
			var msg := str(_p.call("install_file", APK_NAME))
			if msg != "":
				_cleanup(info)
				err = "تعذر فتح المثبّت (%s)، أعد التحميل" % msg
				phase = "error"
				continue
			phase = "ready"   # لو رجع اللاعب من شاشة التثبيت بدون ما يكمل يقدر يضغط تثبيت مرة ثانية

		elif phase == "perm":
			_screen.show_permission(force)
			_act = ""
			var granted := false
			while true:
				if bool(_p.call("can_install")):
					granted = true
					break
				if _act == "allow":
					_act = ""
					_p.call("open_install_settings")
				elif _act == "later":
					break
				await get_tree().create_timer(0.4, true).timeout
			if granted:
				phase = "install"
			else:
				_close_screen()
				return

		else:   # error
			_screen.show_error(err, force)
			var a3: String = await _wait_action()
			if a3 == "retry":
				info["tries"] = 0
				phase = "start"
			else:
				_close_screen()
				return


## يبدأ التحميل عبر الخدمة الأمامية (إشعار + يكمل بالخلفية). الملف يُكتب بمجلد التطبيق باسم APK_NAME.
func _start_download(info: Dictionary) -> bool:
	var path := str(_p.call("get_file_path", APK_NAME))
	if path == "":
		return false
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	var err := str(_p.call("start_download", str(info.get("url", "")), "RivalStreet " + str(info.get("name", "")) + " - تحديث اللعبة", APK_NAME, int(info.get("size", 0)), str(info.get("sha", ""))))
	return err == ""


func _stop_download() -> void:
	if _p != null:
		_p.call("cancel_download")
	_hud_close()


## يراقب التحميل. يرجع: done / bg / cancel / failed
func _watch(info: Dictionary, force: bool, silent: bool) -> String:
	var size_hint := float(info.get("size", 0))
	if not silent:
		_ensure_screen()
		_screen.show_downloading(not force)
	_act = ""
	while true:
		var q: Dictionary = _p.call("query_download")
		var status := int(q.get("status", 0))
		if status == 2:
			_hud_close()
			return "done"
		if status == 4:
			_hud_close()
			return "cancel"
		if status == 3 or status == 0:
			_last_error = str(q.get("error", "")) if status == 3 else "network"
			_hud_close()
			return "failed"
		var got := float(q.get("downloaded", 0.0))
		var total := float(q.get("total", 0.0))
		if total <= 0.0:
			total = size_hint
		var speed := float(q.get("speed", 0.0))
		var frac := got / total if total > 0.0 else 0.0
		if silent:
			_hud_update(frac)
		else:
			var txt := "جاري البدء..." if got <= 0.0 else "%s / %s ميجا  •  %s ميجا/ث" % [_mb(got), _mb(total), _mb(speed)]
			if float(q.get("resumed", 0.0)) > 0.0 and got > 0.0:
				txt = "استكمال  •  " + txt
			if bool(q.get("verifying", false)):
				txt = "جاري التحقق من سلامة الملف..."
			if _screen != null:
				_screen.update_progress(frac, txt)
			if _act == "background":
				_act = ""
				return "bg"
			if _act == "cancel":
				_act = ""
				return "cancel"
		await get_tree().create_timer(POLL, true).timeout
	return "failed"


## التحميل يكمل والعبة شغّالة: مؤشر صغير بالزاوية (وإشعار النظام)، وإذا خلص نعرض شاشة التثبيت.
func _background_continue(info: Dictionary) -> void:
	_bg = true
	_hud_make()
	var r := ""
	var tries := 0
	while true:
		r = await _watch(info, false, true)
		if r == "failed" and _last_error == "network" and tries < AUTO_RETRIES:
			tries += 1
			await get_tree().create_timer(2.0, true).timeout
			if _start_download(info):
				continue
		break
	_bg = false
	_hud_close()
	busy = true
	if r == "done":
		await _drive(info, "verify")
	elif r == "cancel":
		_cleanup(info)   # اللاعب ألغى من الإشعار
	else:
		if _last_error == "corrupt":
			_cleanup(info)
		info["tries"] = 0
		await _drive(info, "error")
	busy = false


## رسالة الفشل حسب السبب. "network": المحمّل محفوظ ويكمل من نفس المكان.
func _fail_message(info: Dictionary) -> String:
	if _last_error == "corrupt":
		_cleanup(info)
		return "الملف وصل تالف وتم حذفه، أعد التحميل من جديد"
	if _last_error == "http":
		return "تعذر الوصول لملف التحديث على السيرفر، حاول لاحقاً"
	return "انقطع التحميل. اللي نزل محفوظ، وإعادة المحاولة تكمل من نفس المكان"


# ───────────────────────────── مؤشر التحميل (أثناء اللعب) ─────────────────────────────

func _hud_make() -> void:
	_hud_close()
	_hud = CanvasLayer.new()
	_hud.layer = 300
	_hud.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_hud)
	var k := clampf(get_viewport().get_visible_rect().size.y / 720.0, 0.5, 2.0)
	var box := Control.new()
	box.position = Vector2(16, 12) * k
	box.size = Vector2(190, 30) * k
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud.add_child(box)
	var bg := ColorRect.new()
	bg.color = Color(0.09, 0.10, 0.13, 0.82)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(bg)
	_hud_fill = ColorRect.new()
	_hud_fill.color = Color(0.878, 0.871, 0.961, 0.35)
	_hud_fill.anchor_bottom = 1.0
	_hud_fill.anchor_right = 0.0
	_hud_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_hud_fill)
	_hud_label = Label.new()
	_hud_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_hud_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hud_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_hud_label.add_theme_font_size_override("font_size", maxi(10, int(15 * k)))
	_hud_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_hud_label)


func _hud_update(frac: float) -> void:
	if _hud_fill == null or not is_instance_valid(_hud_fill):
		return
	_hud_fill.anchor_right = clampf(frac, 0.0, 1.0)
	_hud_label.text = "جاري تحميل التحديث  %d%%" % int(frac * 100.0)


func _hud_close() -> void:
	if _hud != null and is_instance_valid(_hud):
		_hud.queue_free()
	_hud = null
	_hud_fill = null
	_hud_label = null


func _verify(info: Dictionary) -> bool:
	var path := str(_p.call("get_file_path", APK_NAME))
	if path == "" or not FileAccess.file_exists(path):
		return false
	var want_size := int(info.get("size", 0))
	if want_size > 0:
		var f := FileAccess.open(path, FileAccess.READ)
		if f == null:
			return false
		var flen := f.get_length()
		f.close()
		if flen != want_size:
			return false
	var sha := str(info.get("sha", "")).to_lower()
	# بدون hash صالح (64 خانة hex) نرفض التحديث ولا نثبّته: ما نعتمد على توقيع أندرويد وحده.
	if sha.length() != 64 or not sha.is_valid_hex_number(false):
		push_error("UpdateManager: sha256 مفقود أو غير صالح في version.json، رُفض التحديث.")
		return false
	var res := [""]
	var th := Thread.new()
	th.start(func(): res[0] = FileAccess.get_sha256(path))
	while th.is_alive():
		await get_tree().process_frame
	th.wait_to_finish()
	return String(res[0]).to_lower() == sha


# ───────────────────────────── أدوات ─────────────────────────────

func _ensure_screen() -> void:
	if _screen != null and is_instance_valid(_screen):
		return
	_screen = UpdateScreenScript.new()
	add_child(_screen)
	_screen.action.connect(_on_action)


func _close_screen() -> void:
	if _screen != null and is_instance_valid(_screen):
		_screen.queue_free()
	_screen = null


func _on_action(n: String) -> void:
	_act = n


func _wait_action() -> String:
	_act = ""
	while _act == "":
		await get_tree().process_frame
	return _act


func _mb(b: float) -> String:
	return "%.1f" % (b / 1048576.0)


func _save_state(info: Dictionary) -> void:
	var f := FileAccess.open(STATE_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(info))
		f.close()


func _load_state() -> Dictionary:
	if not FileAccess.file_exists(STATE_PATH):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(STATE_PATH))
	if parsed is Dictionary:
		return parsed
	return {}


func _clear_state() -> void:
	if FileAccess.file_exists(STATE_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(STATE_PATH))


## يوقف التحميل ويحذف ملف الـ APK + الملف الناقص + الحالة المحفوظة (للإلغاء أو الملف التالف).
func _cleanup(_info: Dictionary) -> void:
	_stop_download()
	if _p != null:
		_p.call("delete_partial", APK_NAME)
	_clear_state()
