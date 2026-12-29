# الدراجات (2026-12-26)
- هوندا شادو صارت تُطلب (تطبيق المركبات أو N)، ومقاساتها ودركسونها ومساعداتها وأضواؤها تشتغل مثل الدوكاتي.
- الركوب أسرع بالضعف ومن مكانك مباشرة. الرفرف مع الكفر. منظور شخص أول (زر الكاميرا أو V).
- أونلاين: MotoPuppet.gd + NetVehicles (الطلب، الركوب، القيادة، النزول، الرفع). طعج وكسر القطع لا يتزامن.
- أصوات: res://audio/moto/*.wav (ترفع في مستودع الأصول).

---
## محرر المدينة – القسم 8: المباني وتعديل المدن الموجودة
- EditorBuildings.gd: طوابق وأبعاد وواجهة ولون وشكل وسقف، تسوية الأرض، تعبئة حي، تحويل طريق المدينة إلى طريق قابل للتعديل.
- المدينة المتغيرة تُبنى من جديد أثناء التحرير. ألوان المباني صارت ثابتة لكل مبنى (تختلف عن السابق).
- فحص ترجمة فقط، لم يُجرَّب تشغيلاً.

## محرر المدينة – القسم 6: دهان الأرض والنبات
- PaintMap.gd و VegPaint.gd و EditorPaint.gd: خامات (عشب/رمل/صخر/تراب/أسفلت/رصيف/خاصة)، تلقائي حسب الميلان والارتفاع، فرش شجر وعشب وصخور وممحاة، تراجع وحفظ.
- فحص ترجمة GDScript بـGodot 4.8: لا أخطاء جديدة. لم يُجرَّب تشغيلاً (ولا الشيدر).

## محرر المدينة – القسم 7: الطرق
- RoadBuilder.gd و EditorRoads.gd: رسم وقص ودمج، عرض ومسارات وأرصفة، يتبع/يسوّي/جسر/نفق، تقاطعات ودوار.

## محرر المدينة – القسم 5: نحت التضاريس
- TerrainDetail.gd و EditorSculpt.gd: فرشاة نحت، تراجع، فتحات، دقة 1.8 م في المناطق المعدلة.

## محرر المدينة – القسم 4: وضع العناصر وتعديلها
- إضافة مع معاينة، سحب وتدوير وتكبير وأرقام، نسخ/لصق، التصاق بالأرض/الشبكة/الطرق، توزيع خط/مساحة، قوالب.
- ملفات جديدة: EditorTools.gd و EditorPose.gd و PlacedAssets.gd.

# RivalStreet – تفاصيل صور المنظور (2026-12-24)
- ألوان مبانٍ وأسطح فاتحة، شجر أكثر، جسور مزدوجة شمالاً ومرتفعة غرباً، أبراج معلمية، رافعات وحاويات ومواقف سيارات.

---
# RivalStreet – المدينة أعيد توليدها من صور المرجع (2026-12-24)
- tools/city_ref_bake.py + tools/ref: الشوارع والأسطح مقروءة من بكسلات الصور؛ أرض المدينة مسطحة؛ أبراج على الواجهة الجنوبية؛ أرصفة وحدائق حسب الصورة.
- يبدّل area2/plan.json وheight_d16.bin وpave.png.bin. يشتغل قبل area4_bake.py على الملفات الأصلية.

---
# RivalStreet – ماب رايفل: محيط المدينة حسب المرجع (2026-12-24)
- world/maps/rival/area4 + tools/area4_bake.py: الساحل الغربي وتلاله وبيوته، الشاطئ، الطرق والتقاطعات الغربية، الضاحية الشرقية وتلالها، النهر، المستودعات، الملاعب، ممرات وبرك الحدائق، كاسر الأمواج والمارينا.
- تعدلت: height_d16.bin وsplat.png.bin وarea1/mask.png.bin وarea1/plan.json (أزيلت مباني مكان الملاعب).
- CityDistrict.gd: patches / walks / breakwaters. RivalTerrain.gd: تحميل area4.

---
# RivalStreet – ماب رايفل فقط (2026-12-21)
- حُذفت كل المابات الثانية: Motegi وFPS TDM وMountain Forest والجزيرة وFree-Roam (world/Map.tscn)، مع بوتات FPS وشاشة اختيار الفريق والمشاهد، والمناجم (عروق/معول/حقيبة/تطبيق بيع الخامات في الجوال)، وكود الجزيرة (ما عدا IslandWater اللي يستخدمه رايفل)، ومكتبة Rust الخاصة بالجزيرة.
- الماب الافتراضي والوحيد في القائمة: res://world/maps/Rival_Terrain.tscn.
- باقي: السيارات والهليكوبتر والدرون والمباني (city2) والأشجار والطيارة والمطار، ونظام الغرف/الفرق في الشبكة (FpsTeams/NetTeams/NetMatch) بقي بدون ماب يشغّله لأنه مربوط بالشبكة.
- فُحصت كل السكربتات بـGodot 4.8 (check_scripts.gd): صفر أخطاء جديدة مقارنة بالأصل، وماب رايفل يتحمل ويبني بدون أخطاء (headless).

---
# RivalStreet – NPC والسيارات وجلوس السائق (2026-12-18)
- vehicles/SeatedDriver.gd: السائق كان يطلع واقف بوضع T-pose (ذراعين مفتوحة وأرجل مفرودة) لأن bake_mesh_from_current_skeleton_pose يقرأ وضع الراحة قبل ما الرندر يستلم الوضع الجديد. صار التسليخ (skinning) على المعالج داخل _cpu_bake: جلوس حقيقي، ركبتين مثنية، يدين على الدركسون. (تأكدت بالصور.)
- world/npc/CrowdField.gd + CrowdPromoter.gd: ما عاد في مواطنين مربعات مبسطين أبداً. اللي يشوفه اللاعب (داخل مجال الكاميرا، لين 70 م، 45 م على الجوال الضعيف) يتحول لمواطن حقيقي (هيكل + أنميشن + عقل + فيزياء). اللي وراء اللاعب أو خارج الشاشة: النظيف يرجع بيانات مجمدة، والمصاب/الهارب ينام بالكامل (مخفي، بدون عقل ولا فيزياء ولا مناطق إصابة) ويصحى لما اللاعب يلتفت له، ويكمل من مكانه بالضبط. الحد الأقصى 28 مواطن حقيقي (12 للضعيف).
- world/npc/NpcWounds.gd (جديد) + NpcDamage/NpcSync: بقع دم تبقى على جسم المواطن مكان الإصابة (ملتصقة بالعظمة، تتبع الأنميشن والراغدول)، أقصى 6 على الجسم.
- NpcMotion/NpcFlee/NpcBase: المصاب ما عاد يتجمد في مكانه؛ يتعثر ويكمل بسرعة مخفضة (STUN_MOVE) ثم يهرب.
- world/traffic/TrafficDriver.gd: سواق السيارات يسمع الطلقات والانفجارات القريبة (نفس أحداث المواطنين) فيخاف ويسرّع ويزمّر.
- ذكاء المواطنين (جزء 2): يقفزون جانباً من سيارة سريعة (> 5 م/ث) تمر على بعد أقل من ~2 م خلال 1.3 ثانية (NpcReactions._scan_cars، سرعة السيارات من NpcManager → NpcWorld.car_vel)، بدون المرور من جدار، ثم يرجعون لمسارهم. ومن ينشاف مدهوساً بسيارة يخلي اللي حوله يهربون من المكان (NpcDeath).
- لم تُجرَّب اللعبة كاملة بالتشغيل (فحص الصياغة + صور جلوس السائق فقط).

---
# RivalStreet – ماب الجزيرة: القسم 1 — مدن أكبر بتضاريس (2026-12-18)
- أقطار المدن التسع ×1.6 (المساحة ×2.56): IslandPlaces.gd ("r" للمدن فقط) وIslandFlats.gd (أول 9 منصات، نصف القطر الخارجي = نصف القطر + 6 وحدات). القرى بدون تغيير.
- الأرض: بدل منصة مسطحة كبيرة (كانت تقطع الجبال بجروف) صارت 3 مناطق (IslandShape._city_flat وتوأمها Rust Terrain::city_flat):
  داخل المنصة القديمة (نصف القطر / 1.6) الأرض الأساسية بارتفاع المنصة؛ من هناك لنهاية المدينة الأرض الحقيقية لكن محصورة بمخروط ميله 5% (CITY_G) حول ارتفاع المنصة، فما فيه جروف في الشوارع؛
  وبعدها تتدرج للأرض الأصلية. قرب البحر (ارتفاع أساسي < 0.14–0.5 وحدة) ما تتدخل، فالمنصة ما تردم البحر.
- تضاريس المدينة (_city_relief / city_relief): تلال ناعمة (±4 م على 420 م + ±1.4 م على 170 م) من كل المدينة إلا الساحة الوسطى (داخل 0.15 من نصف القطر، نقطة الظهور)؛ صفر قرب مستوى البحر.
  طبقة التفاصيل القديمة (قناع الـbin، ±14 م) تنلغي داخل المدن لأنها كانت تعطي ميل 30%+ على الشوارع.
- الأشجار والصخور البرية: كانت تبتعد عن الدائرة الخارجية؛ للمدن صارت تبتعد 2 وحدة (185 م) عن نصف القطر الجديد فقط (in_pad).
- IslandTowns: عتبة العاصمة 4.5×1.6، وفرق الارتفاع المسموح تحت المبنى 1.6 → 2.6 م. الشوارع (IslandRoads) والمباني تقرأ "r" فكبرت لحالها.
- Rust: ثوابت CITY_PADS/CITY_K/CITY_G/CITY_RELIEF لازم تبقى مثل IslandFlats.gd. دالة جديدة city_relief_v1 في IslandTerrainRs: مكتبة Rust القديمة (بدونها) ما تُستخدم، تشتغل نسخة GDScript (أبطأ لكن نفس الأرقام) لين تعيد بناء المكتبة.
- اختبارات Rust: 10 تمر (cargo test على نسخة مؤقتة من island.rs، مترجم قديم 1.75). قيم المرجع تحدّثت (3 قيم height_html تحققت بنسخة python مستقلة 12 رقم؛ قيمتا height_at من الكود نفسه). اختبار جديد city_ground_is_gentle_inside_the_bigger_cities (95% من الأرض تحت ميل 20% داخل المدن).
- محاكاة ميل الشوارع (numpy، أرض أساسية + مخروط + تلال): الوسيط 2–3%، المئين 95: 7–10% لمعظم المدن و15% للعاصمة الخضراء (جبال حولها).
- لم يُجرَّب بجودو (GDScript بالقراءة فقط). الطرق السريعة بين المدن لسه تدخل المركز (القسم 2).

---
# RivalStreet – ماب الجزيرة: قواعد الأشجار والصخور حسب التضاريس (2026-12-18، بعد التعرية)
- ring_at (Rust: island.rs، توأمه GDScript: IslandShape._ring_at): متوسط وأعلى وأقل ارتفاع على بعد 160 م في 4 اتجاهات؛ يعرف الوديان/المنخفضات والحيود وأسفل الجروف وضفاف الأنهار.
- الأشجار (Terrain::trees / trees_in_cell): كثافة أعلى في الوديان (×0.75–1.35)، أقل على الحيود (حتى -40%)، + كثافة إضافية على ضفاف الأنهار (ارتفاع < 14 م وفيه ماء بجنبه)،
  وخط الأشجار يرتفع في الوديان المحمية (حتى +140 م من 380 م) وينزل على الحيود المكشوفة (حتى -90 م). باقي الشروط (الميل، الرمل، الصخر، الثلج، المنصات) بدون تغيير.
- الصخور (Terrain::rocks / rocks_in_cell): ركام (scree) في المنخفضات أسفل الجروف والسفوح الشديدة فوق ~100 م: احتمال أعلى للصخور الصغيرة (+0.35) والكبيرة (+0.12).
- نفس الهاشات والمواقع الأساسية: الغابات ثابتة لكل لاعب. مكتبة Rust لازم تنبني من جديد عشان الجوال ياخذ القواعد (بدونها الجوال يشتغل على النسخة القديمة من القواعد؛ GDScript على الكمبيوتر يستخدم الجديدة).
- لم يُجرَّب (ما عندي Rust ولا جودو): تغيير بسيط، مراجعة قراءة فقط. اختبارات trees_are_fixed... وrocks_are_fixed... ما تعتمد على أرقام ثابتة فيجب تمر.
- باقي القائمة: ثلج على السفوح الشمالية، تربة رطبة قرب الماء، عشب وشجيرات قرب الكاميرا (يحتاج شيدر الأرض)، ثم الجو والضباب.

---
# RivalStreet – ماب الجزيرة: تعرية الجبال (2026-12-18)
- الجبال كانت كتل نويز بدون نظام تصريف. أداة جديدة tools/island_erosion_bin.py (تشغّل مرة وحدة، حوالي 15 ثانية، numpy+scipy) تحاكي التعرية على island_height.bin:
  (1) تصريف المياه downhill (priority-flood D8 على الجبال فوق 40 م) + قانون stream power (dh = -K*sqrt(A)*S، حل ضمني) = أودية متدرجة تنزل للسهل
      حيث تبدأ الأنهار الأربعة؛ الحيود بين الأودية تبقى عالية. (2) انزلاق التربة (talus) للميل الأشد من ~46 درجة: ينعّم الجدران ويتجمع الركام (scree) عند أسفل السفوح.
  (3) الناتج يدخل بوزن: 0 في البحر والأنهار والسهل (< 40 م)، 0 تحت الطرق ومنصات المدن (قناع التفاصيل المخزّن في نفس الـbin)، 1 في الجبال الحرة.
- النتيجة: 28.5% من الشبكة تغيّرت، أعمق قطع ~200 م في الوديان الرئيسية، أعلى ردم ~27 م، أعلى قمة 1991 → 1978 م، أشد ميل 2.27 → 2.05.
  القناع والارتفاعات على بعد ~90 م من أي طريق أو منصة مدينة، وكل الأرض تحت 40 م (السهل والأنهار والبحر)، بدون أي تغيير (فحص على الأرقام: فرق 0.0000 م)؛ التأثير يبدأ يتدرج بعد ~90 م ويكتمل عند ~170 م (الـB-spline يوصل خليتين = 92 م حول كل نقطة طريق).
- ما تغيّر على الجوال والكمبيوتر: فقط ملف island_height.bin (الأرقام). ما فيه كود تشغيل جديد ولا تكلفة وقت لعب. مكتبة Rust ما تحتاج إعادة بناء؛ فقط اختبار heights_match_the_html_and_the_gdscript_twin
  تحدّثت قيمه المرجعية (8 أرقام، بنسخة python حرفية من IslandShape.gd تعطي نفس الأرقام القديمة بالضبط على الـbin القديم).
- tools/island_erosion_bin.stamp: بصمة الـbin بعد التعرية؛ الأداة ترفض تشغيل ثاني على نفس الملف.
- أشياء ما تغيّرت: مواقع الأشجار والصخور تتبع ارتفاع الأرض فتتحرك مع الوديان الجديدة، لكن قواعد توزيعها لسه كما هي (الخطوة التالية).
- لم يُجرَّب بتشغيل اللعبة ولا بـcargo test (ما عندي Rust/Godot هنا): الأرقام تحققت بنسخة python فقط. الشكل راجعته بصورة ظلال (hillshade) قبل/بعد.

---
# RivalStreet – ماب الجزيرة: تفاصيل الأرض، خطوط الجبال، الأبراج، الطرق (2026-12-18)
- تفاصيل الأرض: الشبكة المخزنة نقطة كل 46 م فكانت الأرض ناعمة تحت ~100 م (0.04% من التغيّر في أحجام 90-200 م). أضفنا طبقة تفاصيل وقت التشغيل فوق الارتفاعات
  (IslandShape.gd `_detail` + twin في rust/src/island.rs `detail`): تموّج وتلال صغيرة (knolls) في الأرض المنخفضة، وحيود وأخاديد في الجبال (ridged noise 380/110/38 م).
  الصفر عند الشاطئ والأنهار (y < 2 م)، وتحت الطرق ومنصات المدن والقرى (قناع). النسختان تعطيان نفس الأرقام (تم التحقق بنسخة python حرفية من GDScript، 9 خانات).
- island_height.bin: تنعيم خفيف للجبال فوق ~110 م (sigma 60 م، يزيل شقوق سقف الميل) + قناع التفاصيل (689x689 بايت) ملصوق بعد الارتفاعات. الأداة: tools/island_detail_bin.py
  (تشغّل مرة وحدة على الـbin الأصلي). بدون القناع (أو مع مكتبة Rust قديمة) يشتغل كل شي مثل قبل بدون تفاصيل.
  لازم تعيد بناء مكتبة Rust (rivalstreet_native) عشان تظهر التفاصيل على الجوال؛ بدونها الجوال يبقى بدون تفاصيل.
- خطوط الجبال: (1) نسيج الصخر والجرف كان يُسقط من فوق فيتمدد عمودياً على الجدران = خطوط. island_ground.gdshader: triplanar للصخر والجرف على المنحدرات
  وتخفيف النورمال ماب عليها. (2) تلوين الصخر القديم (strata) كان sin(ارتفاع) = أحزمة أفقية كل ~100 م؛ صار بقع بدون ارتفاع (IslandShape.gd + island.rs).
- الأبراج: IslandTowns._tower و_landmark_tower كانا يمدّدان كل برج بمقياس مختلف لكل محور (x 0.4-3، y 0.2-8)؛ صار مقياس موحد مثل CityBuildings._model،
  وضوء التحذير على السقف الحقيقي. لو الأرض ما تكفي لبرج بارتفاع معقول يجرب موديل ثاني ثم يترك الخانة لمحل.
- الطرق والأسفلت: ترتيب مثلثات IslandRoads._chunk كان عكس اتجاه الواجهة في جودو (الواجهة = عقارب الساعة من فوق) فالـculling كان يخفي سطح الطريق. انعكس الترتيب.
  الجسور (مادة الخرسانة) cull_disabled. island_road.gdshader يرفع الطريق قليلاً مع المسافة (حتى +1.2 م) عشان ما تدفنه بلاطات الأرض البعيدة.
- تحديث اختبارات Rust (قيم المرجع كانت قديمة من قبل ريمابينغ 12-17).
- لم يُجرّب بتشغيل اللعبة (ما عندي جودو هنا): الشيدر وGDScript بدون تشغيل. Rust: cargo test على island.rs فقط (9 اختبارات تمر).

---
# RivalStreet – التنظيف والتحقق (القسم 8 من خطة الخبز، 2026-12-16)
- فحص كامل للمشروع: ما بقي أي أداة خبز (tools/bake، glbopt.py، bake_lanes/graph، BakeWorld.gd)، ولا ملف .tres/.scn مخبوز، ولا مرجع لها في الكود. كل الخبز صار على الجهاز في user://baked/ ويمر من boot/BakeManager.gd (المجسمات من MeshBank، تضاريس المدينة من CityBake، دمج المدينة من CityDressing).
- لازم تحذف يدوياً من المشروع: world/SurfaceMapData.gd وworld/SurfaceMapData.gd.uid (فاضي، وما أحد يقرأه، وهو موجود في الـzip اللي رفعته).
- تعليقات محدّثة لما كانت تشير لثوابت MapBuilder المحذوفة (WaterQuery، SurfaceLookup، SeaWaves، SeaController).
- فحص المسارات: كل res:// لملفات gd/tscn/gdshader موجود (ما عدا assets/ لأن الـzip بدون أصول). export_presets: shader_baker مفعّل (المحرك يخبزه وقت التصدير).
- تركتها: GripFitData.gd وbuilding_boxes.json (تنتظر قرارك: على الجهاز أو تبقى)، وRIVALSTREET_BAKE_CITY (متغير للكمبيوتر فقط، ما يضر).
- لم يُجرّب بتشغيل اللعبة.

---
# RivalStreet – ربط الباقي بالمدير الموحّد (القسم 7 من خطة الخبز، 2026-12-16)
- حركات الشخصيات (NPC) صارت تنخبز على شاشة التحميل من BakeManager (خطوة جديدة 70–100% من الشريط، بند "npc" في شريط المطور): NpcAnimBank.bake_all يخبز كل المواطنين شخصية وحدة كل إطار (بدون تجميد) ويبقيها في الذاكرة طول الجلسة. قبل كذا كان كل مواطن يخبز وقت ظهوره أثناء اللعب. لو المواطنين مقفلين من الأدمن تتخطى الخطوة.
- حوض الطقس (البرك) وقناع الثلج: كانا أصلاً يمران من المدير (نسبة الشريط صارت 45–60% و60–70%). WeatherController ينتظر المدير لو شغال ثم يطبّق الناتج.
- صور الواجهة (الخريطة المصغرة، تمويه القائمة، TouchDraw، الفلتر السينمائي، فينييت الإعدادات): صور صغيرة تنبني على الجهاز لما تنفتح الواجهة، بدون أدوات ولا ملفات مخبوزة، فتركتها كما هي.
- لم يُجرّب بتشغيل اللعبة (قراءة وتحليل فقط). زمن خبز الشخصيات على الجوال غير مقاس.

---
# RivalStreet – خبز الشاطئ والبحر والتصادم (القسم 6 من خطة الخبز، 2026-12-16)
- الفحص: الشاطئ والبحر والتصادم في المدينة الجديدة تنبني وقت التشغيل أصلاً داخل world/city2/NewCity.gd (أرض + شاطئ ميش واحد منخبوز على الجهاز في user://baked/city/terrain.res، تصادم HeightMapShape3D من نفس الشبكة، ماء، قاع البحر وتصادمه، جدران SeaLimit). ما فيه أي ملف مخبوز بالأدوات للشاطئ.
- world/MapBuilder.gd: انحذف كل كود الشاطئ والبحر والعوامات والجدار القديم (كان ميت، يرجع بدري لأن المدينة الجديدة) وفرع عقدة "Sea" المخبوزة وإشارات tools/BakeWorld.gd وassets/map/*.tres. بقي: CITY_MIN/CITY_MAX (يقرأها PoliceStation) وإشارة map_ready.
- تعليقات محدّثة في NewCity.gd وWaterQuery.gd.
- لم يُجرّب بتشغيل اللعبة (قراءة وتحليل فقط).
# RivalStreet – خبز الشوارع والأسفلت والأرصفة على الجهاز (القسم 3 من خطة الخبز، 2026-12-16)
- ملف جديد world/city2/SurfaceBake.gd: شبكة السطوح (أسفلت / رصيف / خرسانة / رمل / حصى / عشب) تنخبز أول تشغيل على الجهاز من خطة المدينة الجديدة نفسها
  (NewCity.surface_at: الشوارع، النهر، التلال، مواقف المباني) بدون أي أداة. خلية 1 م (900×675)، تنخبز على دفعات (10 ms بالإطار) وشاشة التحميل تكمل تتحرك،
  وتنحفظ مضغوطة (zstd) في user://baked/surface/city_surface.bin مع توقيع (ثوابت الشوارع، عينات الارتفاع، صورة المواقف، رقم النسخة). تغيّر التوقيع = إعادة خبز تلقائية.
- boot/BakeManager.gd يشغّله أول شي (0–40% من شريط الخبز) وboot/BakeStatus.gd فيه بند جديد "surface" (للمدينة فقط) يظهر في شريط المطور.
- world/SurfaceLookup.gd يقرأ الشبكة (resolve + is_sidewalk للمواطنين)، ولو ما هي جاهزة أو النقطة برا الأرض يرجع للحساب الحي: ما ينكسر شي. الصوت والرصاص بدون تغيير.
- محذوف: world/SurfaceMapData.gd (+ .uid): كان فاضي أصلاً (W=0، H=0) وما عاد أحد يقرأه.
- على الكمبيوتر RIVALSTREET_BAKE_CITY=1 يجبر إعادة الخبز.
- لم يُجرّب بتشغيل اللعبة (قراءة وتحليل فقط). زمن الخبز الأول على الجوال غير مقاس: الشبكة ~607 ألف خلية، كل خلية تنادي NewCity.surface_at.

---
# RivalStreet – المدينة الجديدة: الأقسام 5 و6 و7 (2026-12-13)
- القسم 5 (الإنارة والزينة): أعمدة الإنارة والنخيل وإشارات المرور تتولّد من خطة الشوارع نفسها (world/city2/CityNet.gd) فتقع دائماً على الأرصفة:
  العمود على جهة الشارع من الرصيف (8.4 وحدة من محور الشارع)، النخلة على الجهة الخارجية (12.8)، وما يقعون على الأسفلت ولا قرب التقاطعات ولا على الجسور.
  234 عمود (متبادلين على جهتي الشارع، الذراع تتجه للشارع)، 280 نخلة، 12 تقاطع بإشارات. كلها تتبع ارتفاع الأرض الحقيقي (التلال) بدل الارتفاع المسطح القديم.
  CityDressing يشتغل داخل المدينة الجديدة بالأعمدة والنخيل والإشارات بس (المباني والمطاعم والمركز تبنيها NewCity). الأعمدة تبقى قابلة للكسر (LampBreak).
  ضوء الأعمدة المخبوز يظهر على الأرض ليلاً (city_ground.gdshader يقرأ lamp_light) بدون أضواء حقيقية.
- القسم 6 (الأصوات والخريطة المصغرة): صوت الخطوات حسب السطح: أسفلت (الشارع)، خرسانة (الرصيف والحافة وضفاف النهر)، رمل (الشاطئ، ورمل مبلول وماء عند الخط المائي الحقيقي -0.2)،
  عشب، حصى (الصخر)، ومعدن فوق الجسور (NewCity.BRIDGE_FOOT؛ سطح الجسر يبقى "asphalt" للإطارات والرصاص). SurfaceLookup.resolve صار فيه عامل foot للخطوات.
  المواطنون يعرفون الرصيف الحقيقي (SurfaceLookup.is_sidewalk).
  الخريطة المصغرة ترسم ماء البحر والنهر وأشرطة الأرصفة والشوارع بنفس خطة الأرض، مقصوصة على شكل الخريطة (ui/Minimap.gd).
  انعكاس الأفق (للسيارات وبقع المطر) يُبنى من مباني المدينة الجديدة (CityMesh.skyline) بدل القائمة القديمة الفاضية.
- القسم 7 (الجوال الضعيف): النخيل تنقص للنصف وأضواء الأعمدة الحقيقية 2 بدل 4 على GPU الضعيف؛ المجسمات الصغيرة البعيدة (حاويات، رافعات، سفينة، مظلات الشاطئ) لا تُرسم بعد مسافة (60% منها على الجوال الضعيف).
  دمج المجسمات موجود أصلاً: المباني مجمّعة في قطع 150 م (CityMesh) وMultiMesh لكل نوع (CityModels).
- ملفات جديدة: world/city2/CityGlobals.gd (متغيرات الشيدر العامة city_night / lamp_light تُنشأ قبل تحميل شيدر الأرض).
- لم يُجرّب بتشغيل اللعبة (فحص صياغة GDScript + محاكاة مواقع الأعمدة بالحساب فقط).

---
# RivalStreet – الطقس التلقائي والضباب وانعكاس البقع (2026-12-13)
- طقس يومي تلقائي (WeatherController): كل يوم لعبة 30% مطر (ربعه مطر قوي) و20% فترة ضباب كثيف (حالة جديدة "fog" تطلع بقائمة الطقس بالجوال). الضباب يشتغل حتى لو مقفل من الإعدادات. اختيار طقس يدوي يوقف الخطة لباقي اليوم.
- الطقس يجي بالتدريج: 90 ثانية للمطر، 120 للضباب (و20 ثانية لو اخترته يدوي بدل 5).
- تحضير مسبق قبل بداية المطر بـ ~20 دقيقة لعبة: عقدة المطر ثم رذاذ الأرض ثم الصوت ثم تجميع شيدر البقع، قطعة كل إطار، بدل ما كلها تنبني لحظة أول قطرة.
- طبقة الرطوبة على الخريطة تنحط على دفعات (160 مجسم لكل استدعاء) بدل مسح كل المجسمات في إطار واحد.
- بقع الماء تعكس نفس صورة الأفق المخبوزة للمدينة اللي على السيارات (DayNightCycle.skyline_texture) حتى لو sky_fx مقفل.

---
# RivalStreet – كسور الزجاج داخل الزجاج فقط (2026-12-13)
- صورة الكسر تنقص هندسياً على مثلثات الزجاج الفعلية للنافذة (CarGlass._clipped_crack_mesh): ما تقدر تطلع برا الإطار أبداً، حتى عند الحواف أو في الزجاج المائل/المنحني.
- الكسر قرب الحافة ما عاد يصغر؛ يُقص عند الحافة.

---
# RivalStreet – شرار الرصاص حسب السطح (2026-12-13)
- الشرار + الضوء فقط على الحديد والسيارات. الخشب والأسفلت: بدون شرار (دخان/غبار/شظايا فقط).
- الحجر والخرسانة والبلاط والحصى: 30% من الطلقات تطلع شرار + ضوء، والدخان دائماً (BulletFx.STONE_SPARK_CHANCE).
- طلقات الهيلي ما عادت تضيف شرار فوق السطح؛ تتبع نفس القاعدة.

---
# RivalStreet – إضاءة الشوارع الليلية (2026-12-13)
- ضوء الأرض تحت الأعمدة صار «مخبوز» في تكستر واحد صغير (world/LampFx.gd) وتقرأه شيدرات الشوارع: بدون أضواء حقيقية.
- الأضواء الحقيقية نزلت من 12 إلى 4، وتتبدل بتلاشي ناعم بدون وميض، وبحث الأقرب بدون sort.
- انتشار الضوء أقل 15% (المدى 40→34، الزاوية 80→68، بقعة الأرض 26→22.1).
- شعاع مخروطي واقعي من كل لمبة + توهج نجمي (6 أشعة وخط أفقي) يكبر لما تنظر للمبة مباشرة.
- العمود المكسور يطفي ضوءه وشعاعه وتوهجه، ويرجع مع الإصلاح.

---
# RivalStreet – الطقس والتصويب والشرار (2026-12-13)
- الطقس أخف على الجوال: جزيئات أقل، طبقة البلل/الثلج قريبة من الكاميرا فقط، تحديث السماء أبطأ وقت الانتقال.
- اللاعب ما ينحني وقت التصويب (الوقوف والمشي).
- شرار الرصاص: خطوط متوهجة تتطاير وترتد وتبرد، مع ضوء برتقالي.

---
# RivalStreet – المرور والسماء (2026-12-13)
- سيارات المرور تظهر أقرب وتلف حول اللاعب.
- ترتفع فوق الرصيف بدل ما تغرس فيه.
- النجوم ثابتة عند تحريك الكاميرا.
- أخفيت طبقة ضوء الأعمدة الشفافة فوق الأسفلت.

---
# RivalStreet – المؤثرات (2026-12-13)
- الدم: رذاذ + قطرات تتطاير من جهة الدخول والخروج + بقع على الأرض (أقصى 30، تختفي بعد ~25 ثانية).
- انفجار سيارات الشرطة واللاعب: تشققات وتكسرات محروقة، ثقوب سوداء، معدن محروق وجمر خافت (CarBase.SOOT_SHADER).
- الشرار: أكثر وأطول، يرتد حسب زاوية الرصاصة، جمرات متساقطة ووميض عند نقطة الاصطدام (CollisionSparks.gd).
- خط الرصاصة الأبيض: 2.5 متر.
- بقع الدم: لا تنرسم في الهواء، وتظهر فوق الأسفلت المرسوم، وعلى السيارة كملصق (Decal) على المجسم الظاهر.
- لم يُجرّب بتشغيل اللعبة.

---
# RivalStreet – حماية من الكراشات (2026-12-12)
- boot/CrashGuard.gd (جديد) + boot/GuardCaps.gd (جديد): كل 0.5 ثانية يقرأ ذاكرة الجوال الفاضية (/proc/meminfo) وذاكرة اللعبة وزمن الإطار الحقيقي.
  * الجوال ثقل / الذاكرة قلّت / تطبيق ثاني أخذ ذاكرة بسرعة: يخفف الجرافيك تلقائياً على 3 مستويات (دقة 3D، MSAA، الظلال، مسافة الرؤية، الغابة، فيزياء 30) بدون ما يغيّر إعداداتك المحفوظة، ويرجّعها تدريجياً لما يهدأ الجوال.
  * رفع الإعدادات فجأة (بريست ألترا، MSAA 8x، ظلال، دقة 100%): ما تنطبق كلها بإطار واحد؛ تنرفع خطوة خطوة كل 0.5 ثانية، وكل خطوة تتأكد أن الجوال عنده ذاكرة لها وما هو ثقيل أصلاً.
  * سجل في user://crash_guard.cfg: لو اللعبة سكّرت وأنت رافع الإعدادات ترجع آخر إعدادات ثابتة تلقائياً. سكّرت مرتين ورا بعض = وضع حذر؛ 3 مرات = جرافيك منخفض.
  * لو الجوال سكّر اللعبة وهي بالخلفية (تطبيق ثاني ضغط): ينعرف أنه مو كراش، وتبدأ المرة الجاية بجرافيك أخف شوي. عند الرجوع للعبة: عدّاد الإطارات يتصفّر وتنقرأ الذاكرة فوراً.
  * رسالة صغيرة فوق الشاشة تقول وش صار. زر التشغيل/الإيقاف: الإعدادات > الأداء > «حماية من الكراشات».
- ui/GameSettings.gd: مفتاح crash_guard، ودالة GS.eff(key) (القيمة المطبّقة فعلاً بعد حدود الحماية)، وapply_viewport/apply_graphics تستعملها، وخطّافان قبل/بعد التطبيق.
- ui/settings/SettingsCore.gd (الدقة الديناميكية) + world/maps/ForestScatter.gd (مسافة الرؤية والغابة): يقرأون GS.eff. ui/settings/SettingsGraphics.gd: زر الحماية. ui/LoadingScreen.gd: مجموعة loading_screen (بطء التحميل ما يُحسب ثقل). boot/Boot.gd: تشغيلها.
- حدود: ما تقدر تمنع كل قتل من نظام أندرويد (لو الذاكرة خلصت فجأة)، لكنها تصغّر اللعبة قبل لا توصل لهذا الحد. ما جُرّب بالتشغيل (قراءة وتحليل فقط).

---

# RivalStreet – الجسم ينحني للأمام وقت المشي مصوّب (2026-12-11)
- player/AimStance.gd: تخفيف العمود الفقري/الحوض صار باتجاه وضعية أنميشن التصويب الواقف (Rifle_Aiming_Idle، أو الجلوس للكليبات المنحنية) بدل متوسط الكليب نفسه، لأن كليب المشي/الجري متكئ للأمام في متوسطه. ما جُرّب بالتشغيل.

---

# RivalStreet – انحناء الجسم وتلخبط اليدين وقت المشي مصوّب (2026-12-11)
- player/parts/PlayerParkour.gd: ميلان الجسم (أمام/جنب) يقل إلى 15% وأنت تمشي مصوّب (_aim_calm).
- player/AimStance.gd: الحوض (Hips) كمان يُخفَّف (HIPS_KEEP) لأنه يلوي الجذع كله لما العمود الفقري انخفف.
- weapons/controller/WeaponProcess.gd: هزّة السلاح مع الخطوة وأنت مصوّب صارت 30%. ما جُرّب بالتشغيل.

---

# RivalStreet – الجزء العلوي ثابت تقريباً وقت المشي مصوّب (2026-12-11)
- player/AimStance.gd: كليبات المشي/الجري/الاستريف أثناء التصويب يُخفَّف فيها حركة العمود الفقري والرقبة والرأس (تبقى 25%، UPPER_KEEP) فتتحرك الأرجل والجزء العلوي هادي. ما جُرّب بالتشغيل.

---

# RivalStreet – أنميشن التصويب يبقى وأنت تمشي (2026-12-11)
- player/parts/PlayerAnimUpdate.gd: لما AimStance شغّال، حالات المشي/الاستريف/الدوران في الـAnimationTree ما عادت تسترجع الأنميشن (كانت تفعّل الشجرة من جديد أول ما تتحرك فيرجع المشي العادي). ما جُرّب بالتشغيل.

---

# RivalStreet – بدون أنميشن توقف وقت التصويب + السلاح يبتعد مع السرعة (2026-12-11)
- weapons/controller/WeaponAnimation.gd + player/movement/MoveTransitions.gd: أنميشن التوقف بعد الجري (Rifle_Run_To_Stop و run_stop*) ما يشتغل وأنت في وضع التصويب.
- weapons/controller/WeaponProcess.gd: وأنت تجري مصوّب السلاح يتقدم عن الجسم حتى 9 سم حسب السرعة (AIM_RUN_PUSH_MAX / AIM_RUN_PUSH_SPEED). ما جُرّب بالتشغيل.

---

# RivalStreet – السلاح مع الانزلاق/الدحرجة/التسلق + السلاح وقت الجلوس (2026-12-11)
- weapons/controller/WeaponProcess.gd: أثناء الانزلاق (زر الجلوس وانت تجري) أو الدحرجة أو التسلق السلاح يُخفى مؤقتاً (الـIK يطفي) ويرجع بعدها بنعومة؛ قبل كذا الذراعين تنمد للسلاح وهو فوق والجسم ملقى على الأرض. وAimStance ما عاد يغطي أنميشن الانزلاق.
- weapons/WeaponArmIK.gd: (1) حد مطلق لارتفاع الكتف وقت الجلوس (0.88م) + نسبة 0.66 بدل 0.72، ويُطبَّق كمان على السلاح غير المصوَّب. (2) قياس طول الوقوف ما عاد يتلوث بوضعية الركوع/النهوض. (3) مكان السلاح المحمول نسبةً للصدر له خانتين (واقف / جالس) فما يتسرب وضع الجلوس لما تجري واقف.
- ما جُرّب بالتشغيل (قراءة وتحليل فيديو فقط).

---

# RivalStreet – تحديث AdminKillPanel أخف (2026-12-10)
- ui/AdminKillPanel.gd: القائمة تنخفي أثناء البناء (بدون إعادة ترتيب لكل صف)، فهرس السكربتات يُعاد استخدامه 8 ثواني بدل مسح المشهد كله كل فتح/ضغطة، وسلسلة السكربتات الأساسية تُحسب مرة وحدة لكل سكربت، والتحديث الخلفي كل 8 ث بدل 2 ث.
- spawn الشرطة: راجعته، هو أصلاً pooled ويطلع كوب/سيارة واحدة كل فريم أو فاصل (PoliceDirector)، فما غيّرته. التقطيع هناك غالباً من بناء جسم جديد لما الـpool يفرغ، ويحتاج قياس بالتشغيل.
- ما جُرّب بالتشغيل.

---

# RivalStreet – تقليل التقطيعات: pooling للرصاص (2026-12-10)
- weapons/HeliBullet.gd: صار فيه HeliBullet.spawn(...) يعيد استخدام الرصاصات (كان كل رصاصة تنشئ 5+ عقد وتحذفها). الضوء محدود بـ4 ويُعاد استخدامه، ومربع الوميض مشترك.
- weapons/BulletFx.gd: Tracer يُعاد استخدامه من pool (حد 24) بدل queue_free.
- تحديث نقاط الاستدعاء: NetCombat.gd, PoliceGun.gd, HeliGun.gd, ArmoredTurret.gd.
- فلاش الفوهة كان pooled أصلاً. ما جُرّب بالتشغيل.

---

# RivalStreet – لاق الكراج والشاشة الرئيسية (2026-12-10)
- ui/main_menu/MenuPages.gd: بناء الكراج المسبق ما عاد يصير في أول فريمات القائمة؛ يُقرأ garage_workshop.glb بخيط تحميل خلفي، وبعد 2.5 ثانية (لما تهدأ القائمة) يُبنى المشهد.
- garage/GarageStage.gd: Glow مطفي في الورشة (تمريرة كاملة الشاشة ثقيلة على الجوال).
- ui/profile/ProfileStage.gd: دقة رسم الكراج 0.85 ← 0.75.
- ما جُرّب بالتشغيل.

---

# RivalStreet – شكل وميض الرصاصة (2026-12-10)
- weapons/Bullet.gd + weapons/BulletFx.gd: الخط صار 0.22م (كان 2.4م مستطيل)، شريطين متقاطعين رفيعين بنهايتين متدرجتين (تتلاشى الحواف). tracer_mesh() و tracer_texture() في BulletFx.

---

# RivalStreet – غيوم غير منتظمة + مؤثرات الرصاص حسب السطح + علامات رصاص على جسم السيارة (2026-12-10)

## 1) الغيوم (world/CloudField.gd + world/cloud_puff.gdshader)
- كل سحابة لها طابعها: منخفضة عريضة مسطحة (28%) / برج عالي ضيق (20%) / عادية، مع ميلان للقمة (قص الرياح) فما تطلع متماثلة.
- 1-4 رؤوس بارتفاعات مختلفة، أحجام فقاعات متفاوتة (+ فقاعة كبيرة أحيانا)، و20% من الفقاعات "قطع ممزقة" تطلع من جوانب السحابة.
- الشيدر: كل فقاعة صارت بيضاوية (أعرض من طولها بنسب مختلفة وبميلان خفيف) والحافة فيها فصوص وضجيج أقوى = ما عاد في شكل دائري.

## 2) الرصاص حسب السطح (weapons/BulletFx.gd، vehicles/damage/CollisionSparks.gd)
- خشب: رقاقات/شظايا فقط (بدون دخان ولا غبار). حديد: شرارة بسيطة فقط. حجر/خرسانة/بلاط: شرارة صغيرة + غبار + فتات حجر.
- أسفلت: غبار داكن + شرارة خفيفة. رمل: غبار رملي. عشب/طين: غبار + كتل تراب. حصى: غبار + فتات. ماء: رذاذ بدون علامة. السيارة: شرارة (9 شرارات).
- السطح يُعرف من meta "surface" في الجسم (SurfaceLookup) وإذا ما فيه وسم يُستخدم اسم الجسم (wood/crate/metal/pipe ...).
- علامات الرصاص: شكل مختلف لكل خامة (ثقب غامق + حلقة تلف بحافة مسننة + شقوق) بدل البقعة السوداء الناعمة، وبإضاءة المشهد (مو unshaded).

## 3) علامة الرصاص ما تعلق بالهواء (weapons/BulletFx.gd)
- على السيارة العلامة تصير ابن (child) لمجسم السيارة اللي انضرب (MeshInstance3D) = تمشي مع السيارة، وإذا انفصلت قطعة (باب/غطاء) تروح معها. الأجسام المتحركة (RigidBody / AnimatableBody) نفس الشي.

## 4) الرصاصة تضرب جسم السيارة الظاهر مو الكوليجن (weapons/CarMeshRay.gd جديد + WeaponShooting.gd + PoliceGun.gd)
- بعد ما الفيزياء تقول "انضربت السيارة" يرمى نفس خط الرصاصة على مجسمات السيارة (TriangleMesh/BVH يُبنى مرة لكل مجسم عند أول رصاصة قريبة منه) ويرجع نقطة السطح الحقيقية + normal + المجسم. نفس النقطة تُستخدم لتحديد القطعة/الزجاج المتضرر، العلامة، الشرارة، وتنرسل أونلاين.
- لو ما لقى مجسم (مثلا فتحة باب مكسور) يبقى كشف الفيزياء القديم.

## 5) كوليجن السيارة على جسمها بالضبط (vehicles/car/CarCollision.gd)
- بدل صندوق + إسفين تقريبي: 8 قطع محدبة مقصوصة من مجسم الجسم الفعلي (كل قطعة <= 36 نقطة، تتداخل بخلية وحدة بدون فجوات). تتبع خط السقف والجوانب المنحنية والأطراف.
- نفس القواعد القديمة: القاع ما ينزل تحت belly_y ويرتفع عند الأطراف، تحت الكبوت تبقى تحت قاعدته، الكبوت/الصدامات/الأبواب لها شيباتها الخاصة.
- البناء مرة واحدة عند إنشاء السيارة (حد أقصى 4500 نقطة)، بدون تكلفة في الفريمات. FIT_SHAPES = false يرجع القديم. لو المجسم ناقص نقاط يرجع القديم تلقائياً.

## ملفات أخرى
- boot/WarmUp.gd: BulletFx.warm_step() بناء علامات الرصاص فريم لكل خامة (بدون تجمّد).
- لم تُجرَّب بالتشغيل (قراءة وتحليل فقط).

---

# RivalStreet – Aiming-stance clips for the player (2026-12-09)

- player/AimStance.gd (new): Idle_Crouching_Aiming / Walk_With_Rifle / Rifle_Run / Walk_Crouching_Forward_Right (+ mirrored left) play while the player is aiming with a weapon. Files: Idle_Crouching_Aiming.fbx + Walk_Crouching_Forward_Right.fbx (new), Aim_Walk_With_Rifle.fbx + Aim_Rifle_Run.fbx (new names: the old Walk_With_Rifle / Rifle_Run used by the weapon stay untouched). Registered under unique names (aim_idle, aim_walk, aim_run, aim_crouch_right, aim_crouch_left): no old clip is replaced. Playback speed follows the real speed; backwards / air / dead / knocked / not aiming = the AnimationTree takes over as before. ENABLED = false (player/AimStance.gd) switches it off.
- weapons/controller/WeaponProcess.gd: one line, AimStance.tick(...) right after player.set("weapon_aim", ...).

---

# RivalStreet – لمبة M5 الخلفية: شادر مضاء بدل unshaded

- vehicles/car/CarBase.gd (M5_TAIL_SHADER): صار مضاء (مو unshaded) بنفس خامة الـ glb (LampTailBar: أبيض، roughness 0.12) فتحتفظ اللمبة بلمعتها وانعكاساتها وخطوطها. مطفية = نفس المجسم، وعند التشغيل الألوان (أزرق ← أصفر ← أحمر + التوهج اللي يمشي) تنضاف عبر EMISSION فقط.

---

# RivalStreet – إصلاحات (شعاع الشمس + السوبرا + تصادم المطاعم)

## 1) شعاع الشمس (ui/SunFlare.gd)
- القديم: 14-22 مثلث رفيع حاد الحواف موزعين بالتساوي 360 درجة ويدورون = شكل نجمة/خطوط غير واقعي.
- الجديد: شيدر واحد (RAY_SHADER) على مربع صغير حول الشمس: أشعة عريضة ناعمة بعروض وسطوع غير متساوي، تخفت مع البعد، متقطعة شوي (غبار/أوراق)، أقوى تحت الشمس، تتحرك ببطء بدون دوران. الغروب = أدفأ وأقوى.
- الجودة المنخفضة بدون الخطوط الرفيعة، وجودة "إيقاف" بدون أشعة (مثل قبل).

## 2) السوبرا تغوص في الأرض (vehicles/cars/supra/supra_data.gd + car/CarBase.gd + CarSetup.gd + CarCollision.gd)
- السبب: أدنى جزء صلب من جسم السوبرا 0.12-0.15م فوق الأرض، بس التعليق كان يسمح بنزول 0.2م زيادة عند أقصى ضغط، وتصادم الجسم من الأسفل (0.30م) ما يمنع شي = الجسم يدخل الأرض ثم يرتد.
- الحل: سفر التعليق أقصر ("spring_len": 0.22) + قاع تصادم حقيقي ("belly_y": 0.13). مفتاح جديد اختياري "belly_y" بالبروفايل (الباقي 0.30 مثل قبل، ما تغيّر شي لبقية السيارات).

## 3) تصادم المطاعم (world/CityDressing.gd)
- المطاعم الأربعة (الأول في Map.tscn كان فيه Collision فاضي) صارت لها جدران وسقف وأعمدة من مثلثات المجسم نفسه (شكل واحد مشترك، 2947 مثلث)، الأبواب تبقى مفتوحة. المثلثات تحت 0.45م (خطوط، أرصفة، أرضيات) ما تدخل عشان الكفرات ما تنط.

---

# RivalStreet – تعديلات الأداء (الدفعة 1)

انسخ المجلدات فوق مشروعك (الملفات هذه فقط، ما لمست ملفات السيارات/الكراج/اللاعب اللي عدّلتها أنت).

## 1) إزالة التزامن مع خيط الرندر
- boot/GlitchGuard.gd: `global_shader_parameter_get` (دالة للمحرر فقط) كانت تشتغل على الجوال: 2883 خطأ بالجلسة، وكل استدعاء يوقف خيط الرندر. الحماية القديمة (`has_feature("editor")`) ما منعتها على الـAPK. الآن ما تشتغل أبداً خارج المحرر (3 شروط).
- boot/ErrorLog.gd: اسم كرت الشاشة يُقرأ مرة وحدة، وذاكرة الفيديو كل ثانيتين بدل كل خطأ (كل قراءة = تزامن مع الرندر).

## 2) بناء الغابة على فريمات (التجمّد 8 ثواني ← أقصى فريم ~360ms)
- world/maps/forest/ForestBase.gd: إشارة `map_ready` + `_fslice()` (يعطي الفريم كل 5ms).
- ForestCore/Terrain/Mines/Mesh: المراحل الثقيلة (الارتفاعات، المناجم، الشبكة) صارت متقطعة على فريمات.
- world/maps/ForestScatter.gd: الأشجار/العشب/النباتات/الصخور متقطعة + رفع الـMultiMesh بـbuffer واحد.
- ui/main_menu/MenuGame.gd + MenuMaps.gd: شاشة التحميل تنتظر `map_ready` وتبقى متحركة؛ معاينة المنيو ما تبني غابة ثانية لو ضغط اللاعب Play.
- النتيجة مطابقة 100% للأصل: نفس الأشجار (26531)، نفس hash للمواضع والارتفاعات والمناجم، نفس عدد العقد (1427).

## 2026-12-09
- PoliceCop: a dead cop no longer ragdolls; he vanishes at once with the weapon in his hand (DEATH_RAGDOLL = false; set true for the old ragdoll).
- PoliceLod / PoliceDirector: cops close to the camera are always the full body; faster cull tick + pre-wake; pose written at once when a cop is drawn again.
- RPG fired by the player = 3 stars (WantedSystem CRIME_STARS "fire_rpg").
- DeathScreen: whole game in slow motion (Engine.time_scale 0.3) while dead (offline only); respawn timer still 5 real seconds.
- Ragdoll death back on (weapon follows the right hand and vanishes with the body); cops in view are always the full body at any distance.
- Police shots now have sound: gun shot by distance, bullet whiz past the player, tracer (PoliceCop._shot_fx, PoliceGun.mg).
- SWAT bodies are built in the background only as many as the next star level needs and never while fps < 25 (stops the 130 ms hitch every 3 s).
- Ragdoll corpses: at most 5 at once, 12 s lifetime. PoliceGuard no longer switches the ragdoll off for good after a closed game.

## 2026-12-17 – Island map, section 2 (sea + rivers) and terrain from "عالم ٣٢٥ كم"
- world/maps/island/IslandShape.gd: the ground is now the exact ground of the HTML "عالم ٣٢٥ كم" (30 x 30 km, 900 km²). Its height grid (689 x 689) was exported from the HTML itself into world/maps/island/island_height.bin and is read with the same cubic B-spline; the city pads (IslandFlats.gd) use the HTML flatten rule; ground colours use the HTML palette and blend rules. The 4 rivers are trenches below sea level, as in the HTML.
- world/maps/island/IslandWater.gd + island_water.gdshader (new): the sea fills everything below y = 0 (sea and rivers). Wave mesh from world/SeaController.gd (same waves as the swimmer feels, weather, spray, underwater look) + one far plane. Water depth comes from the depth texture (foam on every shore, green shallows, dark deep water).
- world/maps/island/IslandPlaces.gd (new): the 9 cities and 15 villages with the HTML coordinates (for section 5).
- IslandMap.gd: water built by IslandWater; spawn at the harbour town; menu preview keeps a flat sea.
- export_presets.cfg: include_filter="world/maps/island/*.bin" (the height grid is a data file; without this the APK would not contain it).
- No lakes: the HTML world has none (only the 4 rivers and a few pools inside towns).

## 2026-12-17 – Rust (GDExtension), batch 1: island terrain
- rust/ (new crate rivalstreet_native, godot-rust gdext, api 4.4+): class IslandTerrainRs = height_at, color_at, compute_chunk (the whole quadtree tile: vertices, normals, colours, indices, skirt). Same maths as IslandShape.gd / IslandMap._compute; `cargo test` checks it against numbers from the HTML and from the GDScript.
- rivalstreet_native.gdextension (new): libraries res://bin/librivalstreet_native.android.arm64.so and ...linux.x86_64.so.
- .github/workflows/rust-native.yml (new): builds both libraries on GitHub, runs the tests, commits them into bin/ (or download them from the Actions artifact).
- IslandShape.gd / IslandMap.gd: use the Rust class when ClassDB knows it, otherwise the GDScript maths (nothing else changed). The log line "IslandMap: terrain maths = Rust" or "GDScript" says which one runs.
- Next batches: water (SeaWaves / WaterQuery), then the new sections (trees, roads, cars) directly in Rust with a GDScript twin.


## 2026-12-17 – Island map realism pass (terrain data only, no code change)
Problem found by measuring island_height.bin: the whole land was a raised table (median 144 m, only 17 % of land under 50 m, 57 % steeper than 8 deg), slopes were hard-capped at 30.8 deg (8753 cells at the cap), the 4 rivers were 120-150 m deep gorges with water at sea level 7-10 km inland, 4 villages stood on the sea bed (105 m rock pillars in the sea) and the harbour sat on a 52 m cliff.
- island_height.bin (remapped, same 689 x 689 u16 format): low ground lowered (median 144 m -> 44 m, coastal plains, full height only 7 km inland), mountains raised: the single spike became a wide range with shoulders and several ridged summits (seeded noise, crests and gullies), highest peak ~1.94 km (the .bin can store at most 1.99 km: H_HI = 40). Land height curve y' = 2050 * (y / ymax)^1.2, slope limit that grows with height (0.45 on plains, ~0.87 on rock faces) instead of one hard cap. Coast line and sea floor unchanged. Slopes > 15 deg 30 % -> 10 % of land (all in the mountains), cap cluster 8753 -> ~1000 cells spread over crests.
- Rivers: channel bed only 1-4 m deep (water stays at y = 0), land rises at most ~4 deg away from the river (flood plain); the range keeps its height. Banks are dry land.
- IslandFlats.gd / IslandPlaces.gd: every pad height re-measured from the new ground (min 3 m). Harbour quay at 3 m. Villages Pine, Sidr, Olive, Hill were in the sea: moved to the nearest dry gentle spot (x/z changed in both files).
- Rust tests: reference heights updated; the tree test samples the temperate south-west (the centre is above the tree line, the south-east is desert). `cargo test`: 8 passed. The compiled libraries need no rebuild: the data is read at run time.
- Side effects: snow / rock colours and the tree line use absolute heights, so the range is snowier and rockier now and the lowlands are greener; the HTML desert ripples in the north-east are smoothed away.

## 2026-12-18 – Island map: finer ground texture, 2 km object range, faster drone
- island_ground.gdshader: texture tiles 4 x smaller (grass / sand / soil 1 tile per 1 m, rock 1 per 4 m; all still a whole number of tiles in a 512 m chunk, so no seams). Texture detail now fades out between 300 m and 1100 m (was 140-360 m). New macro variation: two cheap reads of the grass texture at 32 m and 128 m tiles at every distance, so far ground is not one flat colour blob (macro_strength 0.55). Ground colour itself is still per vertex (16 m near the camera, up to 256 m far tiles): raising IslandMap.QUADS to 64 would make it finer but costs 4 x the ground vertices.
- IslandRocks.gd: big rocks AND stones drawn up to 2000 m (were 460 / 130); cells are 512 m now (same rocks: they are placed by global hash cells).
- IslandTrees.gd: trees drawn up to 2000 m (was 240). Up to 320 m every tree; beyond that every 6th tree, 1.7 x bigger (FAR_KEEP / FAR_SCALE) to keep the phone budget. The island has no separate grass objects (grass is the ground texture).
- DroneBase.gd: top speed 250 km/h: FLY_SPEED 30 -> 69.4 m/s, MAX_SPEED 42 -> 70, FLY_ACCEL_MAX 24 -> 45, attack run STRIKE_SPEED 40 -> 69.4 (SPOOL 40, ACCEL_MAX 70). Backwards / strafe speeds unchanged.

## 2026-12-18 – Island map: mountains in many places, finer relief, snow texture, no speed noise on the drone
- island_height.bin: 18 ridged mountain massifs spread over the whole land (north, south, east, west; up to ~900 m above the plains) plus small hills and finer gully/crest detail. Untouched: sea floor, rivers, coast (mountains start ~280 m inland), city pads (IslandFlats), and the main range. Same 689 x 689 u16 format, no code change. Mountain/steep land share (> 300 m) about 3.8 % -> 6.6 % of the grid; mid hills (150-300 m) doubled.
- assets/terrain/snow_color.jpg (NEW, 1024 x 1024 seamless): used by island_ground.gdshader on snow (1 tile per 4 m close up, 1 per 32 m as soft drifts at every distance). IslandGround.gd makes the mipmaps and compresses it to ETC2 on phones (same path as the other ground textures). Without the file the old sand grain is used.
- DroneView.gd: the light video noise at high speed is turned off (it looked like a glitch at 250 km/h). The noise after an explosion or crash is unchanged.

- Second terrain pass (same day, island_height.bin replaced again): the map still looked flat, so relief was added everywhere: rolling hills in zones (50-250 m), 6 mountain chains along curved lines, 10 massifs, winding valleys cut into hills and mountains, terraced mesas in the desert corner. Land steeper than 8 deg: 15 % -> ~55 %; land under 50 m: 86 % -> ~60 %. Pads, rivers, coast, sea floor untouched.

## 2026-12-22 – Section 3 fix: protection when the hit comes from behind
- player/RagdollBrace.gd: when the surface is behind the body the arms are no longer driven. Floor behind: only the chin tucks. Wall behind: no muscle movement.
- Measured (Godot 4.8 headless, Test_Lab, 45 Hz, 8 seeds, head = largest head velocity change in one tick): wall behind 4.94 -> 2.21 m/s (no brace 2.20), back fall 2.38 -> 2.12.
- Still open: the body settles later than without protection in some wall / stairs cases; drop feet preparation makes only a small difference.

## 2026-12-22 – Section 4: tumbling on ground, slopes and stairs
- player/RagdollRoll.gd (new): eases back bones that spin faster than 9 rad/s, limits the upward bounce of the whole body after a fall, raises damping once the body is slow (restored when it rolls again or gets up). Player bodies only (not npc_mode). No raycasts.
- player/RagdollController.gd: starts / stops it. MovementTuning.gd section 9: settings.
- Measured (Godot 4.8 headless, Test_Lab, 8 cases, 2 x 8 seeds): ticks at the 20 rad/s guard 14-54 -> 0, peak hips spin 10-20 -> 10-15 rad/s, settle time about the same or shorter.

## 2026-12-22 – Section 5: physical get-up (local player)
- player/PhysicalGetUp.gd (new): the ragdoll stays simulated while getting up; the get-up clip is only the target pose, each bone is pulled to it with a limited acceleration (plus weight support). Blocked / hit hard / no ground = goes limp and retries; after 4 tries the old animated get-up is used.
- player/parts/PlayerHealth.gd, PlayerBase.gd: wiring. PlayerPuppet.gd: a new fall clears the "get-up already played" window. MovementTuning.gd section 10: settings (GETUP_PHYSICAL switches it off).
- Remote players still see the animated get-up.

## 2026-12-24 – City editor, section 2: asset folder res://city_assets/
- world/editor/AssetLibrary.gd (new): finds GLB / GLTF / TSCN by itself in res://city_assets/<category>/ (a new folder = a new category), GLB / GLTF in user://city_assets/, images in textures/. Optional <name>.json next to a file: name, height / length / scale, collision, night_light, distance, node. The models the city already uses are listed when their files exist. instantiate(id) builds a ready node (section 4 will use it).
- world/editor/AssetBrowser.gd (new): the list in the city project panel ("الأصول"): categories, try in front of the camera (not saved), add a GLB from the device.
- world/editor/AssetNightLight.gd (new): asset lights on at night only.
- world/editor/CityProjectPanel.gd: handles touch itself (the buttons did not answer a finger: emulate_mouse_from_touch is off), and also opens for the developer name in release builds.
- city_assets/ (new): category folders + README.md.
- Not run in Godot: checked by reading and a GDScript syntax parser only.

## 2026-12-24 – City editor, section 3: editor base
- world/editor/CityEditor.gd (new): developer editor opened from the city project panel ("دخول المحرر"): fly camera with 4 speeds, top view (pan / pinch zoom), map to jump anywhere, tap and rectangle selection, delete, undo / redo. Touch first, mouse + keyboard too.
- world/editor/EditorIndex.gd, EditorHistory.gd, EditorMap.gd (new): pickable shapes of the project's elements, undo / redo steps, the map.
- world/editor/CityProject.gd: index_of, insert_item, revision.
- world/editor/CityProjectPanel.gd: "دخول المحرر"; the section 1 test button (delete nearest building) is gone.
- Deleted elements are marked red; the city is rebuilt without them the next time the map is entered (live update is section 10).
- Not run in Godot: checked by reading and a GDScript syntax parser only.
