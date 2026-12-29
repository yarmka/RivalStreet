extends RefCounted
## حالة فرق ماب الـFPS (4 ضد 4): الفريق الأحمر / الأزرق / أو اللعب ضد الروبوت.
## تكتبها واجهة اختيار الفريق (ui/TeamSelect.gd) وتقرأها بقية اللعبة (السبون، الأسماء، النتيجة...).
##
##   const FpsTeams = preload("res://world/maps/FpsTeams.gd")
##   FpsTeams.my_team            # "red" / "blue" / "bots" / "" (لم يختر بعد)
##   FpsTeams.set_roster(red, blue)   # كل عنصر {"name": String, "me": bool}  (الشبكة تستدعيها لاحقاً)

const RED: String = "red"
const BLUE: String = "blue"
const BOTS: String = "bots"
const TEAM_SIZE: int = 4
## مستويات الروبوت (نفس ترقيم FpsBotCombat/FpsBotSense: 0 سهل، 1 متوسط، 2 صعب)
const LEVEL_NAMES: Array[String] = ["سهل", "متوسط", "صعب"]

const COLOR_RED := Color(0.93, 0.22, 0.24)
const COLOR_BLUE := Color(0.20, 0.52, 0.98)

static var red: Array = []        # [{"name": String, "me": bool}, ...] (حتى TEAM_SIZE)
static var blue: Array = []
static var my_team: String = ""
static var bot_mine: int = 4      # حجم فريقي بوضع الروبوت (أنا + زملاء روبوتات): 1..TEAM_SIZE
static var bot_enemy: int = 4     # عدد روبوتات الخصم: 1..TEAM_SIZE
static var bot_level: int = 1     # مستوى الروبوت المختار (يُقرأ عند وضع BOTS)
static var my_slot: int = 0       # ترتيبي داخل فريقي (0..3): يحدد مربع الظهور


## يمسح كل شيء (عند فتح الواجهة أو الرجوع للقائمة).
static func reset() -> void:
	red = []
	blue = []
	my_team = ""
	my_slot = 0
	bot_level = 1
	bot_mine = TEAM_SIZE
	bot_enemy = TEAM_SIZE


## يستبدل القائمتين (نسخ مستقلة، ومقصوصة على حجم الفريق).
static func set_roster(red_list: Array, blue_list: Array) -> void:
	red = _clip(red_list)
	blue = _clip(blue_list)


static func _clip(list: Array) -> Array:
	var out: Array = []
	for e in list:
		if out.size() >= TEAM_SIZE:
			break
		if e is Dictionary:
			out.append((e as Dictionary).duplicate())
	return out


static func team_color(team: String) -> Color:
	return COLOR_BLUE if team == BLUE else COLOR_RED


static func team_name(team: String) -> String:
	match team:
		RED:
			return "الفريق الأحمر"
		BLUE:
			return "الفريق الأزرق"
		BOTS:
			return "وضع الروبوت"
	return ""


static func count(team: String) -> int:
	return blue.size() if team == BLUE else red.size()


static func is_full(team: String) -> bool:
	return count(team) >= TEAM_SIZE


## الفريق الأقل عدداً (عند التساوي: عشوائي).
static func balanced_team() -> String:
	if red.size() < blue.size():
		return RED
	if blue.size() < red.size():
		return BLUE
	return RED if randi() % 2 == 0 else BLUE


## الفريق المقابل.
static func opposite(team: String) -> String:
	return BLUE if team == RED else RED
