extends Node3D
## جذر خريطة المدينة (world/Map.tscn).
##
## الشاطئ والبحر والتصادم صارت كلها تنبني وقت التشغيل على الجهاز داخل world/city2/NewCity.gd (بدون أدوات ولا ملفات مخبوزة داخل المشروع):
##  * أرض المدينة + الشاطئ: ميش واحد من شبكة الارتفاعات، ينخبز أول تشغيل ويتحفظ في user://baked/city/terrain.res (world/city2/CityBake.gd).
##  * تصادم الأرض: HeightMapShape3D من نفس الشبكة (يتبنّى كل تشغيل من الارتفاعات المخبوزة، رخيص).
##  * البحر والنهر: NewCity._build_water + شيدر city_water، وقاع البحر وتصادمه (SeaFloorBody) وجدران حد البحر (SeaLimit) تنبني من الثوابت مباشرة.
## اللي كان هنا (بناء الشاطئ والبحر والعوامات والجدار القديم + أداة tools/BakeWorld.gd + assets/map/*.tres) انحذف.

## حدود بلاطة المدينة القديمة (م). لسه تقرأها world/police/PoliceStation.gd.
const CITY_MIN := Vector2(-308.8, -179.6)
const CITY_MAX := Vector2(137.6, 7.6)

## المدينة تتزيّن على عدة إطارات (world/CityDressing.gd): MenuGame ينتظر map_ready قبل ما يحط اللاعب.
signal map_ready
var map_is_ready: bool = false


func _ready() -> void:
	var dress := get_node_or_null("CityRoot/CityDressing")
	if dress != null and dress.has_signal("dressing_ready") and not bool(dress.get("is_built")):
		await dress.dressing_ready
	map_is_ready = true
	map_ready.emit()
