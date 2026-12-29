extends Node
## نقطة دخول اللعبة (run/main_scene).
## 1) تظهر شاشة التحميل فوراً (بدل سبلاش Godot).
## 2) يُحمَّل main.tscn فعلياً في خيط منفصل والشريط يتبع التقدم الحقيقي.
## 3) خانة كتابة الاسم.
## 4) تُفتح اللعبة مباشرة على صفحة البروفايل.

const MAIN_PATH := "res://main.tscn"
const BOOT_TIMEOUT := 300.0   # حد أقصى لكل الأصول (كل ملف له مهلته داخل Prefetch)
const MAIN_TIMEOUT := 60.0    # مهلة المشهد الرئيسي

## true  = تُسأل عن الاسم كل مرة تفتح اللعبة (الخانة تكون مكتوب فيها اسمك المحفوظ).
## false = تُسأل فقط أول مرة (إذا ما فيه اسم محفوظ)، وبعدها تدخل القائمة الرئيسية مباشرة.
const ASK_NAME_EVERY_LAUNCH := false

const PP = preload("res://ui/PlayerProfile.gd")
const LoadingScreenScript = preload("res://ui/LoadingScreen.gd")
const Prefetch = preload("res://boot/Prefetch.gd")
const UpdateManager = preload("res://boot/UpdateManager.gd")
const MenuMusicScript = preload("res://ui/main_menu/MenuMusic.gd")


func _ready() -> void:
	ErrorLog.install()   # catches every error / warning of the game (Settings > الأخطاء)
	ErrorLog.auto_save_previous()   # after a crash: the previous session's log is saved by itself (Downloads / Documents)
	CrashGuard.boot_check()   # how did the last session end? a crash after a settings raise puts the old settings back (before anything heavy is built)
	CrashGuard.install(get_tree().root)   # crash protection: memory / slowness watcher, step-by-step settings raise (boot/CrashGuard.gd)
	for secs in [6.0, 20.0]:   # the storage permission answer comes later: try again
		get_tree().create_timer(secs).timeout.connect(ErrorLog.auto_save_previous)
	process_mode = Node.PROCESS_MODE_ALWAYS
	# the whole UI is laid out left-to-right, even when the device language is Arabic (buttons / panels keep the English layout; Arabic text itself still reads right-to-left)
	# Godot 4.7+: Window.layout_direction is a typed enum, so a direct assignment errors. set() converts the int safely (2 = LTR).
	get_tree().root.set("layout_direction", 2)
	# physics interpolation is opt-in: only nodes that ask for it (traffic / police cars) are smoothed; everything else keeps its own motion code
	get_tree().root.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_run()


func _run() -> void:
	BakeCache.check()   # بصمة الخبز: لو تغيّر شي (تحديث/ماب/ملف) ينمسح الخبز القديم وينخبز من جديد، وإلا الدخول سريع
	PP.load_profile()
	var loading: Node = LoadingScreenScript.new()
	add_child(loading)
	await get_tree().process_frame
	loading.open("جاري تحميل اللعبة", 0.0)
	MenuMusicScript.ensure(get_tree()).fade_in()   # الأغنية من أول شاشة تحميل لفتح اللعبة
	await get_tree().process_frame

	# الأصول تبدأ تتحمل فوراً بالخلفية أثناء فحص التحديثات (الفحص ممكن ياخذ لين 13 ثانية لو النت ضعيف)
	var first: bool = Prefetch.is_first_run()
	var boot_list: Array = Prefetch.essential().duplicate()   # أصول المدينة ما تُحمّل هنا: تُحمّل فقط إذا اللاعب اختار المدينة
	Prefetch.start_background(get_tree(), boot_list)
	# late() (سيارات/أسلحة/هليكوبتر...) ما تنطلب هنا: لو انطلبت الحين، تحمّل المشهد الرئيسي (main.tscn) ينزل معها بنفس الوقت = شيئين مع بعض.
	# تنطلب بعد ما تجهز القائمة (تحت)، وتتحمّل بالخلفية ملف واحد كل مرة.

	# 0) التحديثات (أندرويد فقط). المدير يبقى تحت root ليكمل مراقبة التحميل بالخلفية.
	# فحص التحديثات يشتغل بالخلفية (ما ننتظره): اللعبة تدخل وهو شغّال، وإذا لقى تحديث تطلع شاشته فوق اللعبة.
	var updater: Node = UpdateManager.new()
	updater.name = "UpdateManager"
	get_tree().root.add_child(updater)
	updater.run_background()
	loading.set_progress(0.0, "جاري تحميل اللعبة")
	if BakeCache.stale:   # أول تشغيل (أو بعد تحديث): خبز الغيوم هنا مرة وحدة
		loading.set_progress(0.0, "تجهيز اللعبة (مرة وحدة فقط)")
		await get_tree().process_frame
		CloudBake.ensure()

	# 1) تحميل ملف واحد فقط في كل مرة (بدون خيوط فرعية = ثابت).
	#    أول تشغيل: نحمّل كل شيء مرة وحدة (والعلامة تنحفظ في بيانات التطبيق).
	#    التشغيلات التالية: نحمّل الأساسي فقط، والباقي بالخلفية بعد ظهور القائمة.
	if first:
		loading.set_progress(0.0, "تجهيز اللعبة (مرة وحدة فقط)")
	var t0 := Time.get_ticks_msec()
	var last_report := t0
	while true:
		var waited := (Time.get_ticks_msec() - t0) / 1000.0
		if waited > BOOT_TIMEOUT:
			push_error("Boot: انتهت مهلة التحميل. عالق: %s" % str(Prefetch.pending(boot_list)))
			_fallback(loading)
			return
		if Time.get_ticks_msec() - last_report > 5000:
			last_report = Time.get_ticks_msec()
			print("Boot: ما زال يحمّل... عالق: ", Prefetch.pending(boot_list))
		var bp: float = Prefetch.progress(boot_list)
		if bp >= 0.9999:
			break
		loading.set_progress(bp * 0.85)
		await get_tree().process_frame

	# المشهد الرئيسي لحاله بعد الأصول (أصوله صارت جاهزة، فيخلص بسرعة)
	if ResourceTrace.threaded_request(MAIN_PATH, "", Prefetch.sub_threads()) != OK:
		_fallback(loading)
		return
	var prog: Array = []
	var t1 := Time.get_ticks_msec()
	while true:
		var st := ResourceLoader.load_threaded_get_status(MAIN_PATH, prog)
		if st == ResourceLoader.THREAD_LOAD_LOADED:
			break
		if st != ResourceLoader.THREAD_LOAD_IN_PROGRESS or (Time.get_ticks_msec() - t1) / 1000.0 > MAIN_TIMEOUT:
			_fallback(loading)
			return
		var main_p: float = float(prog[0]) if prog.size() > 0 else 0.0
		loading.set_progress(0.85 + main_p * 0.12)
		await get_tree().process_frame
	var packed := ResourceTrace.threaded_get(MAIN_PATH) as PackedScene
	if packed == null:
		_fallback(loading)
		return
	if first:
		Prefetch.mark_first_run_done()   # يتحفظ في user:// (بيانات التطبيق، مو الكاش)
	loading.set_progress(1.0, "اكتمل التحميل")
	await loading.wait_full()

	# 2) الاسم ثم البروفايل
	var ask := ASK_NAME_EVERY_LAUNCH or PP.player_name == PP.DEFAULT_NAME
	if ask:
		var prefill := "" if PP.player_name == PP.DEFAULT_NAME else PP.player_name
		var chosen: String = await loading.ask_name(prefill)
		PP.commit(chosen, PP.color_index)
		Engine.set_meta("boot_open_profile", true) # MainMenu يقرأها ويفتح البروفايل
	loading.set_progress(1.0, "جاري تجهيز اللعبة")
	await get_tree().process_frame
	await get_tree().process_frame

	# 3) بناء اللعبة (الشاشة تبقى ظاهرة فوقها حتى تجهز القائمة)
	GameMonitor.install(get_tree().root)   # health monitor + live save of the error log to Downloads (boot/GameMonitor.gd)
	GlitchGuard.install(get_tree().root)   # glitch protection layer (boot/GlitchGuard.gd)
	var main: Node = packed.instantiate()
	get_tree().root.add_child(main)
	get_tree().current_scene = main
	SafeTex.sanitize_tree(main)   # أي تكستر فارغ في المشهد يتبدّل بتكستر بسيط (على فريمات)
	var menu := main.get_node_or_null("MainMenu")
	var guard := 0
	while guard < 240:
		guard += 1
		await get_tree().process_frame
		if guard > 2 and (menu == null or not menu.has_method("boot_ready") or bool(menu.call("boot_ready"))):
			break
	await loading.finish()
	loading.queue_free()
	var bg_list: Array = Prefetch.late().duplicate()   # آخر الطابور: بالخلفية بعد ما ظهرت القائمة، ملف واحد كل مرة
	# PERF (سرعة الدخول): الجوال القوي وفيه رام فاضي كافي يجهّز أصول المدينة (22MB على القرص) وهو بالقائمة، فزر "لعب" ما ينتظرها.
	# الجوالات الضعيفة/المتوسطة ما تتغير (تحمّلها عند الضغط). لو اللاعب اختار الغابة تتحرر (Prefetch.release_city).
	var free_mb: float = float(OS.get_memory_info().get("available", -1)) / 1048576.0
	if Prefetch.tier() >= 2 and free_mb > 2500.0:
		bg_list.append_array(Prefetch.city_assets())
	Prefetch.start_background(get_tree(), bg_list, 7.0)   # PERF: not in the menu's first seconds (garage build / first render happen then)
	queue_free()


## إذا تعذر التحميل بالخيط: نرجع للطريقة العادية حتى لا تتوقف اللعبة.
func _fallback(loading: Node) -> void:
	loading.close_now()
	get_tree().change_scene_to_file(MAIN_PATH)
