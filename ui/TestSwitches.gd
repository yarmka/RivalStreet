class_name TestSwitches
extends RefCounted
## Load-test switches (pause menu > "الأنظمة", second section): each heavy visual feature can be turned on / off ON ITS OWN, to find out what
## slows the phone down. Everything goes back to its default when the player leaves the game.

const GS = preload("res://ui/GameSettings.gd")

## [id, Arabic title, on by default on a strong GPU, on by default on a weak GPU]
const ITEMS: Array = [
	["rain_drops", "قطرات المطر", true, true],
	["rain_splash", "رذاذ ارتطام المطر بالأرض", true, true],
	["rain_sound", "صوت المطر", true, true],
	["puddles", "البرك والأرض المبللة", true, true],
	["rain_fog", "ضباب المطر", true, true],
	["win_glow", "إضاءة نوافذ المباني", true, true],
]

static var _v: Dictionary = {}   # id -> bool (only what the player changed)


static func is_on(id: String) -> bool:
	if _v.has(id):
		return bool(_v[id])
	for it in ITEMS:
		if String(it[0]) == id:
			return bool(it[3]) if GS.is_weak_gpu() else bool(it[2])
	return true


static func set_on(id: String, on: bool) -> void:
	_v[id] = on
	if id == "win_glow":
		_apply_windows()


static func reset_all() -> void:
	_v.clear()
	_apply_windows()


## Night windows of the buildings (world/city2/CityWindows.gd reads the global win_glow).
static func _apply_windows() -> void:
	preload("res://world/city2/CityGlobals.gd").ensure()   # the global must exist first (PauseMenu calls this before any city is built)
	RenderingServer.global_shader_parameter_set(&"win_glow", 1.0 if is_on("win_glow") else 0.0)
