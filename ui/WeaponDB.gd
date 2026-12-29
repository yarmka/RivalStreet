extends RefCounted
## Single source of truth for the weapons (wheel, minimap band and the future player code all read from here).
## To add a weapon: drop its white silhouette PNG into ui/icons/weapons/ and append one entry to LIST.
## The wheel divides itself into exactly LIST.size() equal segments, so there are never empty slots.
## Use through:  const WeaponDB = preload("res://ui/WeaponDB.gd")


## id, name shown in the wheel centre / icon file, default magazine, default reserve, has_ammo  (id "pistol" = Beretta 92, icon pistol.png)
## Order = clockwise around the wheel. "fist" is always drawn at the bottom.
const LIST: Array = [
	{"id": "pistol",  "name": "BERETTA", "mag": 15, "reserve": 150, "ammo": true},
	{"id": "uzi",     "name": "UZI",     "mag": 32, "reserve": 320, "ammo": true},
	{"id": "m4",      "name": "M4A1",    "mag": 45, "reserve": 240, "ammo": true},
	{"id": "akm",     "name": "AKM",     "mag": 30, "reserve": 240, "ammo": true},
	{"id": "sniper",  "name": "M82",     "mag": 5,  "reserve": 40,  "ammo": true},
	{"id": "fist",    "name": "FISTS",   "mag": 0,  "reserve": 0,   "ammo": false},
	{"id": "shotgun", "name": "SHOTGUN", "mag": 8,  "reserve": 48,  "ammo": true},
	{"id": "rpg",     "name": "RPG-7",   "mag": 1,  "reserve": 6,   "ammo": true},
]
const ICON_DIR := "res://ui/icons/weapons/%s.png"
const START_WEAPON := "fist"

static var current: int = -1
static var _ammo: Dictionary = {}   # id -> [mag, reserve]
static var _tex: Dictionary = {}


static func count() -> int:
	return LIST.size()


## Indices of the weapons the wheel shows. The FPS team map hides the RPG (no empty slot, the wheel re-divides itself).
static func visible_indices() -> Array[int]:
	var out: Array[int] = []
	for i in LIST.size():
		if false and String(LIST[i]["id"]) == "rpg":
			continue
		out.append(i)
	return out


static func index_of(id: String) -> int:
	for i in LIST.size():
		if LIST[i]["id"] == id:
			return i
	return 0


static func current_index() -> int:
	if current < 0 or current >= LIST.size():
		current = index_of(START_WEAPON)
	return current


static func current_id() -> String:
	return String(LIST[current_index()]["id"])


static func data(index: int) -> Dictionary:
	return LIST[posmod(index, LIST.size())]


static func select(index: int) -> void:
	var i: int = posmod(index, LIST.size())
	if false and String(LIST[i]["id"]) == "rpg":   # the FPS team map: no RPG
		return
	current = i


static func icon(id: String) -> Texture2D:
	if not _tex.has(id):
		var path := ICON_DIR % id
		_tex[id] = ResourceTrace.load_res(path) if ResourceLoader.exists(path) else null
	return _tex[id]


## [magazine, reserve] of a weapon (kept while you switch away and back).
static func ammo(id: String) -> Array:
	if not _ammo.has(id):
		var d: Dictionary = LIST[index_of(id)]
		_ammo[id] = [int(d["mag"]), int(d["reserve"])]
	return _ammo[id]


static func set_ammo(id: String, mag: int, reserve: int) -> void:
	_ammo[id] = [mag, reserve]


## ===== Ammo shop (phone "المتجر" app) =====
## id -> qty bought per purchase, price (﷼), unit word, caliber tag, glyph kind drawn in the app.
## Prices of the weapons other than RPG-7 (100 ﷼ per rocket) and M4A1 (50 rounds for 50 ﷼) are my own numbers: edit freely.
const AMMO_SHOP: Dictionary = {
	"rpg":     {"qty": 1,  "price": 100, "unit": "صاروخ", "cal": "PG-7",    "kind": "rocket"},
	"m4":      {"qty": 50, "price": 50,  "unit": "طلقة",  "cal": "5.56 mm", "kind": "rifle"},
	"akm":     {"qty": 30, "price": 40,  "unit": "طلقة",  "cal": "7.62 mm", "kind": "rifle"},
	"uzi":     {"qty": 64, "price": 40,  "unit": "طلقة",  "cal": "9 mm",    "kind": "pistol"},
	"pistol":  {"qty": 15, "price": 20,  "unit": "طلقة",  "cal": "9×19 mm", "kind": "mag"},      # Beretta 92: one magazine (15) per purchase
	"shotgun": {"qty": 8,  "price": 40,  "unit": "خرطوشة", "cal": "12 GA",  "kind": "shell"},
	"sniper":  {"qty": 5,  "price": 80,  "unit": "طلقة",  "cal": ".50 BMG", "kind": "sniper"},
}
const SHOP_ORDER: Array[String] = ["pistol", "uzi", "m4", "akm", "sniper", "shotgun", "rpg"]   # same order as the weapon wheel
const MAX_RESERVE := 999


## Adds bought ammo to the reserve at once. Returns false (nothing added) when the reserve is already full.
static func add_reserve(id: String, n: int) -> bool:
	var a: Array = ammo(id)
	if int(a[1]) >= MAX_RESERVE:
		return false
	set_ammo(id, int(a[0]), mini(int(a[1]) + n, MAX_RESERVE))
	return true
