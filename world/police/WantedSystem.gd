class_name WantedSystem
extends Node
const TreeFind = preload("res://world/TreeFind.gd")
## Police section 1: the wanted-star system (state + rules + HUD). No police units yet: the cops (section 3+) use the API below.
##
## Levels: 0..6 (all six exist).
##   1 star   a simple crime (killing a citizen): one cop comes, fine FINE_1 (PoliceFine collects it).
##   2 stars  resisting / fleeing / shooting or hitting a cop: more cops, they ram you, fine FINE_2.
##   3 stars  the 600 fine was refused: even more cops, fine FINE_3 (1000).
##   4 stars  the 1000 fine was refused / a cop was killed: no fine any more, they shoot the tyres, then kill you (section 6).
##   5 stars  you kept running for ESC_4_TO_5 s: SWAT (section 7).      6 stars  ESC_5_TO_6 s more: helicopter + armoured + RPG (section 8).
## The stars drop to 0 ONLY when the fine is paid (escaping or dying keeps them). Leaving the city map resets them.
## Per device: only the LOCAL player's crimes count. Active only in the city map (the map has a CityRoot), never in the FPS map.
##
## API (for the other police sections):  var w := WantedSystem.of(self)
##   w.report("shoot_cop")  -> raises the stars to the level of that crime (see CRIME_STARS), refreshes "seen".
##   w.note_seen()          -> a cop sees the player right now.        w.refuse_fine() -> 4 stars (the fine was not paid).
##   w.clear("paid") / w.clear("arrested")   -> stars to 0.            w.fine_for_stars(s) -> 250 / 600 / 1000 / 0.
## Signals: stars_changed(stars, old), crime_reported(kind, stars), cleared(reason), player_died_wanted(stars, by_police) (PoliceFine takes all the money).
## Cops call  w.note_police_hit()  every time they hurt the player (so a death within DEATH_BY_POLICE_S s counts as "killed by the police").

signal stars_changed(stars: int, old_stars: int)
signal crime_reported(kind: String, stars: int)
signal cleared(reason: String)
signal player_died_wanted(stars: int, by_police: bool)

const Wallet = preload("res://ui/Wallet.gd")
const WantedHudScript = preload("res://world/police/WantedHud.gd")

const MAX_STARS: int = 6
const FINE_1: int = 250                 # ﷼, 1 star
const FINE_2: int = 600                 # ﷼, 2 stars
const FINE_3: int = 1000                # ﷼, 3 stars
const FINE_4: int = 2000
const FINE_5: int = 3500
const FINE_6: int = 5000
const ESC_4_TO_5: float = 60.0          # s of pursuit at 4 stars -> 5
const ESC_5_TO_6: float = 75.0          # s of pursuit at 5 stars -> 6
const DEATH_BY_POLICE_S: float = 6.0
const SEEN_WINDOW: float = 10.0         # a cop saw you less than this long ago = the pursuit goes on
const COOL_S := {1: 20.0, 2: 30.0, 3: 38.0, 4: 45.0, 5: 60.0, 6: 75.0}   # s unseen until the stars are gone
## Stars each crime gives at least. Edit to tune.
const CRIME_STARS := {
	"kill_citizen": 1, "hit_citizen": 1,
	"resist": 2, "flee": 2, "hit_cop": 2, "shoot_cop": 2, "ram_cop": 2,
	"refuse_fine_600": 3, "kill_cop": 4, "refuse_fine": 3, "shoot_tyres_resist": 3,
	"fire_rpg": 3,   # firing an RPG = at least 3 stars at once
}
## Violent crimes ADD stars on top of the current level (flee / resist / refused fines stop at ESCAPE_CAP = 3 stars).
const ESCAPE_CAP: int = 3
const ADD_STARS := {"kill_citizen": 1, "kill_cop": 2, "shoot_cop": 1, "hit_cop": 1, "ram_cop": 1}
const ADD_COOLDOWN: float = 2.5          # s: one burst of hits does not add a star per hit
var _add_t: float = -100.0

var stars: int = 0
var since_seen: float = 0.0
var since_crime: float = 0.0

var _player: Node = null
var _was_dead: bool = false
var _esc_t: float = 0.0
var _police_hit_s: float = -100.0
var _hud: Control = null
var locked: bool = false   # world settings: the police system is switched off for everybody
var _director: PoliceDirector = null
var _admin_node: Node = null
var _fine: Node = null   # PoliceFine: stops with the rest while the police are locked


static func of(node: Node) -> WantedSystem:
	if node == null or not node.is_inside_tree():
		return null
	return node.get_tree().get_first_node_in_group("wanted_system") as WantedSystem


func _ready() -> void:
	add_to_group("wanted_system")
	Wallet.listeners.append(_on_wallet)
	var layer := CanvasLayer.new()
	layer.layer = 11   # just above the touch HUD (10), below the death screen (50)
	add_child(layer)
	_hud = Control.new()
	_hud.set_script(WantedHudScript)
	_hud.set("system", self)
	_hud.set_anchors_preset(Control.PRESET_FULL_RECT)
	_hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(_hud)
	var fine_node := PoliceFine.new()
	_fine = fine_node
	add_child(fine_node)   # section 2: the fine + the death penalty
	_director = PoliceDirector.new()
	add_child(_director)
	_bind_lock.call_deferred()


## Event driven (AdminState.locks_changed): the lock arrives from the server, also for a player who joins later.
func _bind_lock() -> void:
	_admin_node = get_tree().get_first_node_in_group("admin_state")
	if _admin_node != null and _admin_node.has_signal("locks_changed") and not _admin_node.is_connected("locks_changed", _on_locks_changed):
		_admin_node.connect("locks_changed", _on_locks_changed)
	_on_locks_changed()


func _on_locks_changed() -> void:
	_sync_lock()
	_set_idle(locked)


## Locked = the police do not exist: no officer, car, helicopter, star, fine or HUD, and nothing of them thinks or ticks
## (the director, the fine and this node stop processing completely until the lock is opened again).
func _set_idle(off: bool) -> void:
	set_process(not off)
	if _director != null and is_instance_valid(_director):
		_director.set_process(not off)
		_director.set_physics_process(not off)
	if _fine != null and is_instance_valid(_fine):
		_fine.set_process(not off)
		if _fine is CanvasItem:
			(_fine as CanvasItem).visible = not off
	if _hud != null and is_instance_valid(_hud):
		_hud.visible = not off


## Follows the admin lock: removes every officer / car / star and hides the station (no collision either).
func _sync_lock() -> void:
	if _admin_node == null or not is_instance_valid(_admin_node):
		_admin_node = get_tree().get_first_node_in_group("admin_state")
	var off: bool = _admin_node != null and bool(_admin_node.get("police_disabled"))
	var st := get_tree().get_first_node_in_group("police_station") as Node3D
	if st != null and st.visible == off:
		st.visible = not off
		st.process_mode = Node.PROCESS_MODE_DISABLED if off else Node.PROCESS_MODE_INHERIT
	if off == locked:
		return
	locked = off
	if off:
		if _director != null:
			_director.admin_wipe()
		clear("admin")


func _exit_tree() -> void:
	Wallet.listeners.erase(_on_wallet)


## Killing a citizen / a traffic driver pays the "npc" reward on the killer's own device: that is the crime.
func _on_wallet(delta: int, tag: String) -> void:
	if tag == "npc" and delta > 0:
		report("kill_citizen")


var _city: Node = null   # cached CityRoot of the current map (the police work only where it exists)


func _world_ok() -> bool:
	if false:
		return false
	if _city != null and is_instance_valid(_city) and _city.is_inside_tree():
		return true
	_city = null
	var root: Node = get_parent()
	var map: Node = root.get_node_or_null("Map") if root != null else null
	if map == null:
		map = TreeFind.find(get_tree(), "Map")   # fallback: the map is not a direct child of our parent
	if map != null:
		_city = map.get_node_or_null("CityRoot")
	return _city != null


func _bind_player() -> void:
	if _player != null and is_instance_valid(_player):
		return
	_player = null
	for p in get_tree().get_nodes_in_group("player"):
		if not bool(p.get("is_puppet")):
			_player = p
			return


func _player_dead() -> bool:
	return _player != null and is_instance_valid(_player) and bool(_player.get("_dead"))


func is_dead() -> bool:
	return _player_dead()


func _process(delta: float) -> void:
	var _tm: int = GameMonitor.t0()
	_process_timed(delta)
	GameMonitor.t1("WantedSystem._process", _tm)


func _process_timed(delta: float) -> void:
	_sync_lock()
	if locked:
		return
	if not _world_ok():
		if stars > 0:
			clear("world_changed")
		_was_dead = false
		return
	_bind_player()
	if _player_dead():
		if not _was_dead:
			_was_dead = true
			if stars > 0:
				var s := stars
				player_died_wanted.emit(s, _now() - _police_hit_s < DEATH_BY_POLICE_S)   # PoliceFine: all the money goes when the police killed you
		return
	_was_dead = false
	if stars <= 0:
		return
	since_seen += delta
	since_crime += delta
	if false and stars >= 4 and stars < MAX_STARS and _pursuit_active():   # stars now come from crimes only
		_esc_t += delta
		if _esc_t >= (ESC_4_TO_5 if stars == 4 else ESC_5_TO_6):
			_set_stars(stars + 1, "survived")


## Cops exist and one saw the player lately (or no cop exists yet: the timers still run).
func _pursuit_active() -> bool:
	return true   # the stars stay until paid, so the pursuit (and the way to SWAT) never pauses


var _warned_world: bool = false


func report(kind: String) -> void:
	if locked:
		return
	if not _world_ok() or _player_dead():
		if not _warned_world:
			_warned_world = true
			print("[Wanted] crime '%s' ignored: world_ok=%s dead=%s (no Map/CityRoot found, or the player is dead)" % [kind, str(_world_ok()), str(_player_dead())])
		return
	since_seen = 0.0
	since_crime = 0.0
	var want: int = int(CRIME_STARS.get(kind, 1))
	if ADD_STARS.has(kind):
		var add: int = int(ADD_STARS[kind])
		if kind == "kill_cop" or _now() - _add_t >= ADD_COOLDOWN:
			_add_t = _now()
			want = maxi(want, stars + add)
	elif want > ESCAPE_CAP:
		want = ESCAPE_CAP
	if want > stars:
		_set_stars(want, kind)
	crime_reported.emit(kind, stars)


func _now() -> float:
	return float(Time.get_ticks_msec()) / 1000.0


func note_police_hit() -> void:
	_police_hit_s = _now()


func note_seen() -> void:
	if stars > 0:
		since_seen = 0.0


func refuse_fine() -> void:
	report("refuse_fine")


func clear(reason: String = "") -> void:
	if stars <= 0:
		return
	var old := stars
	stars = 0
	_esc_t = 0.0
	since_seen = 0.0
	stars_changed.emit(0, old)
	cleared.emit(reason)


func fine_for_stars(s: int) -> int:
	return int([0, FINE_1, FINE_2, FINE_3, FINE_4, FINE_5, FINE_6][clampi(s, 0, MAX_STARS)])


func fine() -> int:
	return fine_for_stars(stars)


func _set_stars(n: int, _why: String) -> void:
	n = clampi(n, 0, MAX_STARS)
	if n == stars:
		return
	push_warning("BREADCRUMB wanted: stars %d -> %d" % [stars, n])
	var old := stars
	stars = n
	_esc_t = 0.0
	since_seen = 0.0
	print("[Wanted] stars %d -> %d (%s)" % [old, n, _why])
	stars_changed.emit(stars, old)
