class_name PoliceFootAI
extends Node
## Police section 5: the thinking of ONE cop on foot (child of the PoliceCop). PoliceDirector calls think() every THINK seconds.
##   * line clear and near  -> straight to the goal (the cop's own side-step handles small things);
##   * otherwise            -> a route over the street graph (PoliceNav), followed with a look-ahead point, re-planned every ~0.8 s;
##   * role &"flank"        -> goal = a slot on a ring around the player (encirclement); role &"chase" = the player himself;
##   * the player drives away fast -> the cop stops and watches (a cop on foot cannot catch a car; the cars do that);
##   * stuck (no progress 1.5 s) -> goes to the nearest street point first, then plans again.

const KEEP_DIST: float = 3.0
const RING_R: float = 6.0
const LOOK: float = 5.0
const REPLAN_S: float = 0.8
const DIRECT_MAX: float = 45.0

var cop: PoliceCop
var role: StringName = &"chase"
var slot: float = 0.0               # angle (rad) on the ring around the player, role flank
var ring: float = RING_R            # distance of that slot
var squad: StringName = &"front"    # squad job from PoliceDirector: front / flank_l / flank_r / rear / fire / tyre

var _route: PackedVector2Array = PackedVector2Array()
var _idx: int = 0
var _replan: float = 0.0
var _goal := Vector2(INF, INF)
var _last := Vector2.ZERO
var _prog_t: float = 0.0
var _detour: float = 0.0
var _cov_t: float = 0.0             # SWAT: seconds left in the current expose / take-cover phase
var _cov_hide: bool = false
var _cover := Vector2(INF, INF)


static func attach(c: PoliceCop) -> PoliceFootAI:
	var ai := PoliceFootAI.new()
	ai.cop = c
	ai._replan = randf() * REPLAN_S   # cops do not all plan on the same frame
	c.add_child(ai)
	return ai


## pl = the player (feet), pvel his velocity, in_car = he is driving. Returns the distance to the player.
func think(dt: float, pl: Vector3, pvel: Vector3, in_car: bool) -> float:
	var _tm: int = GameMonitor.t0()
	var _r: float = _think_timed(dt, pl, pvel, in_car)
	GameMonitor.t1("PoliceFootAI.think (تفكير شرطي راجل)", _tm)
	return _r


func _think_timed(dt: float, pl: Vector3, pvel: Vector3, in_car: bool) -> float:
	if cop == null or not is_instance_valid(cop) or not cop.alive or cop.exiting:
		return INF
	var me := Vector2(cop.global_position.x, cop.global_position.z)
	var g := Vector2(pl.x, pl.z)
	var d: float = me.distance_to(g)
	var pspeed: float = Vector2(pvel.x, pvel.z).length()
	if in_car and pspeed > 6.0 and d > 14.0:
		cop.stop_moving()
		return d
	if d <= KEEP_DIST + 1.0 and role != &"flank":
		cop.stop_moving()
		return d
	var covers: bool = ((cop.swat or squad == &"flank_l" or squad == &"flank_r") and squad != &"front") or cop.is_hurt() or squad == &"fire"   # the front man pushes on; the covering fire hides between bursts
	if covers and d < 34.0 and d > 7.0 and not in_car:   # SWAT: expose (advance + shoot) 2-3.5 s, then take cover 2 s
		_cov_t -= dt
		if _cov_t <= 0.0:
			_cov_hide = not _cov_hide
			_cov_t = 1.3 if _cov_hide else randf_range(2.5, 4.0)
			_cover = _find_cover(me, pl) if _cov_hide else Vector2(INF, INF)
		if _cov_hide and _cover.x != INF:
			if me.distance_to(_cover) > 0.8:
				cop.go_to(Vector3(_cover.x, cop.global_position.y, _cover.y), &"run")
			else:
				cop.stop_moving()
			return d
	var aim: Vector2 = g
	if not in_car and pspeed > 1.5 and d > 10.0:   # running away on foot: head for where he is going (cut him off), not where he is
		aim = g + Vector2(pvel.x, pvel.z) * clampf(d / 12.0, 0.4, 1.6)
	var aim_base: Vector2 = aim
	if role == &"flank" and d < 50.0:
		# own slot; blocked: try a little to each side, then closer
		for off in [Vector2(0.0, 1.0), Vector2(0.45, 1.0), Vector2(-0.45, 1.0), Vector2(0.0, 0.6)]:
			var a: float = slot + off.x
			var spot: Vector2 = aim_base + Vector2(cos(a), sin(a)) * ring * off.y
			if _clear_flat(aim_base, spot, 0.9):
				aim = spot
				break
		if me.distance_to(aim) < 1.2:
			cop.stop_moving()
			return d
	var mode: StringName = &"run" if d > (7.0 if squad == &"front" else 12.0) else &"walk"
	if d > 70.0:
		mode = &"dash"   # coming out of the station: fast
	elif d > 28.0:
		mode = &"sprint"
	_track_progress(dt, me)
	if _detour > 0.0:
		_detour -= dt
		var e: Dictionary = PoliceNav.nearest_edge(me)
		if int(e["a"]) >= 0:
			var sp: Vector2 = e["point"]
			cop.go_to(Vector3(sp.x, cop.global_position.y, sp.y), mode)
			return d
	var tgt: Vector2 = aim
	if me.distance_to(aim) < DIRECT_MAX and _clear_flat(me, aim, 1.4):
		_route.resize(0)
	else:
		_replan -= dt
		if (_replan <= 0.0 or _route.size() < 2 or aim.distance_to(_goal) > 16.0) and PoliceNav.allow():
			_replan = REPLAN_S + randf() * 0.25
			_route = PoliceNav.route(me, aim)
			_idx = 0
			_goal = aim
		if _route.size() >= 2:
			var f: Dictionary = PoliceNav.follow(_route, me, LOOK, _idx)
			_idx = int(f["idx"])
			tgt = f["target"]
	cop.go_to(Vector3(tgt.x, cop.global_position.y, tgt.y), mode)
	return d


func _clear_flat(a: Vector2, b: Vector2, h: float) -> bool:
	var space := cop.get_world_3d().direct_space_state
	var y: float = cop.global_position.y + h
	var q := PoliceGun.ray(Vector3(a.x, y, a.y), Vector3(b.x, y, b.y))
	return space.intersect_ray(q).is_empty()


func _track_progress(dt: float, me: Vector2) -> void:
	_prog_t += dt
	if _prog_t >= 1.5:
		if me.distance_to(_last) < 0.6:
			_detour = 2.0
			_replan = 0.0
		_last = me
		_prog_t = 0.0


## A point 2-8 m from the cop where a wall blocks the line to the player (nearest one); INF when none is found.
func _find_cover(me: Vector2, pl: Vector3) -> Vector2:
	var space := cop.get_world_3d().direct_space_state
	var y: float = cop.global_position.y + 1.3
	var to := Vector3(pl.x, pl.y + 1.2, pl.z)
	var best := Vector2(INF, INF)
	var bd: float = INF
	for i in 10:
		var a: float = randf() * TAU
		var r: float = randf_range(2.0, 8.0)
		var p: Vector2 = me + Vector2(cos(a), sin(a)) * r
		if p.distance_to(Vector2(pl.x, pl.z)) < 6.0:
			continue
		var from := Vector3(p.x, y, p.y)
		if r < bd and not space.intersect_ray(PoliceGun.ray(from, to)).is_empty() and _clear_flat(me, p, 0.9):   # distance first: no rays for a spot that cannot win
			bd = r
			best = p
	return best
