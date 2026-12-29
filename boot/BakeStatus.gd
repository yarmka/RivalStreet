extends RefCounted
## حالة الخبز لكل جزء. مواقع الخبز تكتب هنا، وشريط المطور (ui/BakeHud.gd) يقرأ منه.
## تنحفظ في user://baked/status.json مع رقم النسخة.

const VERSION := 1
const FILE := "user://baked/status.json"
const ITEMS: Array = [
	["terrain", "تضاريس المدينة"],
	["surface", "سطوح الشوارع والأرصفة"],
	["lanes", "مسارات المرور (السيارات)"],
	["walks", "مسارات المشاة"],
	["merge", "دمج مجسمات المدينة"],
	["meshes", "بنك المجسمات"],
	["npc", "حركات الشخصيات"],
	["puddles", "حوض الطقس (البرك)"],
	["snow", "قناع الثلج"],
]
const CITY_ONLY: Array = ["terrain", "surface", "lanes", "walks", "merge", "npc"]

static var states: Dictionary = {}   # id -> [state, note]   state: wait / run / done / live / fail / skip


static func begin(city: bool) -> void:
	for it in ITEMS:
		var id: String = it[0]
		if not city and CITY_ONLY.has(id):
			states[id] = ["skip", "للمدينة فقط"]
		elif id != "npc" or not states.has(id):   # حركات الشخصيات تبقى في الذاكرة طول الجلسة
			states[id] = ["wait", ""]


static func put(id: String, state: String, note: String = "") -> void:
	if states.get(id, []) == [state, note]:
		return
	states[id] = [state, note]
	if state == "fail":
		push_warning("[BAKE] failed: %s %s" % [id, note])
	_save()


static func state(id: String) -> String:
	return String((states.get(id, ["wait", ""]) as Array)[0])


static func note(id: String) -> String:
	return String((states.get(id, ["wait", ""]) as Array)[1])


static func _save() -> void:
	DirAccess.make_dir_recursive_absolute(FILE.get_base_dir())
	var f := FileAccess.open(FILE, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"version": VERSION, "items": states}))
