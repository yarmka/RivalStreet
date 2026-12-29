# RivalStreet perf — المهام 2 و3 و4 و5 و6 (تراكمي) — قراءة فقط، لم تُجرَّب بالتشغيل
2: ui/Minimap.gd (خبز الشوارع/الماء في texture؛ PERF_LOG=true للقياس)
3: boot/ErrorLog.gd, boot/CrashGuard.gd (قطع التكرار، flush بمؤقت، flush عند الإيقاف/الخروج)
4: world/traffic/TrafficManager.gd, world/WaterEffects.gd, ui/SunFlare.gd, world/police/PoliceCop.gd,
   world/police/PoliceVehicle.gd, vehicles/drone/DroneFlight.gd, world/WeatherController.gd,
   world/maps/FpsBotCombat.gd, project.godot (حذف fsr_sharpness و driver.windows)
5: export_presets.cfg (shader_baker/enabled=true في preset الأندرويد؛ يقلل وقت أول تشغيل فقط، WarmUp.gd كما هو)
6: android/rivalstreet_updater_src/RivalStreetUpdater.java (get_thermal_status / get_thermal_headroom), boot/CrashGuard.gd (ربط الحرارة بسلّم الضغط) — يحتاج بناء APK على جهاز حقيقي
لم يتغير: export_filter, boot/GlitchGuard.gd

7 (سرعة الدخول للعالم): boot/LoadConfig.gd (pace_io: خطوات قراءة الملفات/الأصوات تتشارك ميزانية فريم 7ms بدل انتظار مؤقت+فريم كامل لكل ملف)،
   boot/WarmUp.gd (الأصوات/الأيقونات/sfx/أيقونات الأسلحة/أصوات الأسلحة تستخدم pace_io؛ أصوات الخطوات تنبني عدة قطع بالفريم ضمن الميزانية؛ LIST_LOOKAHEAD 6→12).
   القياس (Godot 4.8 headless، المدينة): الدخول للعالم 24.2s → 13.2s، مرحلة warm-up 16.1s → ~7s. نفس الأصول ونفس الجودة ولا شيء ينقص.
   مجرَّب بتشغيل المحرر headless (بدون GPU): لم يُقِس FPS الرسم الفعلي.

8: boot/Boot.gd — الجوال القوي (tier 2 ورام فاضي > 2.5GB) يجهّز أصول المدينة بالخلفية وهو بالقائمة، فزر "لعب" ما ينتظرها (انتظار الأصول كان ~3.2s في القياس). الضعيف/المتوسط بدون تغيير.
9: world/DayNightCycle.gd — تحديث مادة السماء (يعيد بناء radiance map على الـGPU) كل 1.5s بدل 0.6s مع الطقس الثابت؛ أثناء تغيّر الطقس/البرق يبقى 0.6s. (اليوم 48 دقيقة: التغيير بين تحديثين أقل من أن يُرى.)
- 10: boot/Prefetch.gd — أثناء اللعب (شاشة التحميل مقفلة) وFPS تحت 28، التحميل بالخلفية يبدأ ملف كل 1.5s بدل كل 20ms، عشان انتهاء ملف كبير ما ينزل على فريم بطيء. وقت التحميل تحت الشاشة ما تغيّر.
- 11: boot/Prefetch.gd + Boot.gd + ui/main_menu/MenuGame.gd — Prefetch.sub_threads() (تحميل بخيوط فرعية) مجهّز لكنه مطفي افتراضياً؛ غيّر return إلى tier() >= 2 وجرّبه على جوال متعدد الأنوية.
- 12: دمج RivalStreet_changes.zip (المرور: TrafficManager/TrafficDriver/TrafficCar/TrafficCarLights، والمدينة: CityDressing/CityBuildings) كما وصلت بدون تعديل.
- 13 (لاق القائمة/الكراج أول مرة): Boot.gd+Prefetch.gd — التحميل بالخلفية يبدأ بعد 7s من ظهور القائمة (بدل فوراً)؛ ProfileCore.warm_render + MenuPages._prebuild_profile — رسمة واحدة مخفية للكراج وأنت بالصفحة الرئيسية عشان تجميع الشيدرات يصير قبل ما تضغط كراج.
