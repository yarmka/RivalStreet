class_name PoliceGuard
extends RefCounted
## Crash protection of the police.
##  * Self healing: a risky step writes a mark to disk (begin) and removes it once the game survived it (end_after). If the game dies
##    natively in between, the next launch finds the mark and keeps that ONE step off (safe fallback). Delete FILE to try it again.
##  * Spawn gate: never two heavy bodies built close together.
##  * finite(): rejects broken positions before they reach the physics engine.

const FILE := "user://police_guard.cfg"
const BUILD_GAP_MS: int = 300

static var _loaded: bool = false
static var _off: Dictionary = {}       # feature -> true
static var _open: Dictionary = {}      # feature -> running count
static var _last_build_ms: int = -100000


static func _load() -> void:
	if _loaded:
		return
	_loaded = true
	var c := ConfigFile.new()
	if c.load(FILE) != OK:
		return
	for f in c.get_value("g", "off", []):
		if String(f) == "ragdoll":
			continue
		_off[String(f)] = true
	for f in c.get_value("g", "open", []):   # still open at launch = the game died during it
		if String(f) == "ragdoll":
			push_warning("PoliceGuard: 'ragdoll' was open when the game closed (ignored: closing the game right after a kill is normal)")
			continue   # a closed game / the editor stop button must not switch the cop ragdoll off for ever
		_off[String(f)] = true
		push_warning("PoliceGuard: '%s' was running when the game closed, safe fallback is on" % String(f))
	_save()


static func _save() -> void:
	var c := ConfigFile.new()
	c.set_value("g", "off", _off.keys())
	c.set_value("g", "open", _open.keys())
	c.save(FILE)


static func ok(feature: String) -> bool:
	_load()
	return not _off.has(feature)


static func begin(feature: String) -> void:
	_load()
	_open[feature] = int(_open.get(feature, 0)) + 1
	if _open[feature] == 1:
		_save()


static func end_after(feature: String, seconds: float) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		_end(feature)
		return
	tree.create_timer(seconds).timeout.connect(func() -> void: PoliceGuard._end(feature))


static func _end(feature: String) -> void:
	if not _open.has(feature):
		return
	_open[feature] = int(_open[feature]) - 1
	if int(_open[feature]) <= 0:
		_open.erase(feature)
		_save()


## True (and the slot is taken) when a new heavy body may be built now.
static func take_build_slot() -> bool:
	var now: int = Time.get_ticks_msec()
	if now - _last_build_ms < BUILD_GAP_MS:
		return false
	_last_build_ms = now
	return true


static func finite(p: Vector3) -> bool:
	return p.is_finite() and absf(p.x) < 100000.0 and absf(p.y) < 10000.0 and absf(p.z) < 100000.0
