class_name TrafficManager
extends Node
## Cars of the traffic. Section 2: spawns TrafficCars on the lanes of TrafficLanes, steps their TrafficDrivers and arbitrates the
## junctions (one car at a time crosses, first come first served). Obstacles other than traffic cars (citizens, player, the player's
## BMW) come from NpcWorld (refilled by NpcManager ~20x/s).
## Section 3 (performance):
##  * max active cars: max_active, scaled 0.35..1 by PerformanceManager.traffic_scale() (smoothed frame time), never under MIN_ACTIVE;
##  * cars live in a ring around the player (RING_MIN..RING_MAX m); a car that leaves it is moved to a new spot inside it;
##  * safe spawn: never closer than RING_MIN and only out of the camera's view (or at least VIEW_SAFE_DIST away);
##  * far cars: think rate 0.05 .. 0.4 s by distance, stepped less often when hidden; LOD 0 close, 1 mid (no wheel/tilt animation),
##    2 far or out of view (hidden, collision off, still simulated); never hidden within HIDE_MIN_DIST;
##  * pooling: cars removed because the budget shrank are kept (hidden, no processing) and reused instead of building new models.

const Prefetch = preload("res://boot/Prefetch.gd")
const ROAD_Y: float = 0.02              # street surface height in CityRoot space (kerbs are higher: SIDEWALK_Y = 0.16)
const RING_MIN: float = 25.0            # m: nearest spawn distance to the player
const RING_MAX: float = 80.0           # m: farthest spawn distance
const RELOCATE_DIST: float = 120.0      # m: a car this far away is always moved back into the ring
const VIEW_SAFE_DIST: float = 60.0     # m: beyond this a car may spawn even in view (too far to notice)
const SPAWN_MIN_CAR_DIST: float = 16.0
const THINK_INTERVAL: float = 0.05
const STUCK_RESPAWN_S: float = 10.0
const JAM_GHOST_S: float = 8.0         # a car standing this long (not for a citizen / the player) drives through the jam for GHOST_S
const GHOST_S: float = 9.0
const HOLD_TIMEOUT_S: float = 25.0
const MIN_ACTIVE: int = 4
const POOL_MAX: int = 64               # removed cars are kept: building a model costs ~50 ms on a PC (hundreds on a phone) = the 1 FPS hitches
const PARK_Y: float = -700.0           # parked cars wait UNDER the map (hidden, no collision, no processing) and come back from there
const WARM_TOTAL: int = 18             # cars built ahead of time (max_active 14 + spare): none is built in the middle of play
const IDLE_BUILD_S: float = 2.0        # fallback: one car built per this many seconds while the pool is short (was 0.25 s: 18 builds in a row right after the start of play)
const MANAGE_INTERVAL: float = 0.5
const LOD1_DIST: float = 60.0
const LOD2_DIST: float = 130.0
const HIDE_MIN_DIST: float = 30.0       # closer than this a car is never hidden (the player could bump into it)

## Most cars active at the same time (before the PerformanceManager scale).
@export var max_active: int = 14

var drivers: Array = []                 # TrafficDriver
var time: float = 0.0
var stat_visible: int = 0

var _owner: Dictionary = {}             # junction node -> Array[TrafficDriver] that cross it now (several at once if their paths do not meet)
var _pool: Array[TrafficCar] = []
var _map: Node = null
var _ground_y: float = 0.0
var _manage_t: float = 0.0
var _perf: PerformanceManager = null
var _player_cache := Vector2(INF, INF)
var _type_seq: int = 0                  # the first spawns walk through every car type once, so no model is first built later in play
var _idle_t: float = 0.0
var _park_i: int = 0
var _total_built: int = 0               # cars alive in this manager (active + parked)

# ---- RivalStreet S6: shared world. HOST: simulates the traffic around ALL players and sends snapshots; GUEST: puppets only.
const NET_INTERVAL: float = 0.1
const REMOTE_RING_MIN: float = 70.0     # nobody appears closer than this to ANOTHER player (his camera is unknown)
var _remote_xz: Array[Vector2] = []
var _net_t: float = 0.0
var _net_next: int = 1
var _pup: Dictionary = {}               # net id -> [TrafficCar, seconds since the last snapshot]
var _lan_cache: Node = null
var _was_client: bool = false
var _admin_cache: Node = null


## Admin switch (world/AdminState.gd): true = every traffic car is removed and none spawns, for every player.
func _cars_off() -> bool:
	if _admin_cache == null or not is_instance_valid(_admin_cache):
		_admin_cache = get_tree().get_first_node_in_group("admin_state")
		if _admin_cache != null and _admin_cache.has_signal("locks_changed") and not _admin_cache.is_connected("locks_changed", _on_locks_changed):
			_admin_cache.connect("locks_changed", _on_locks_changed)
	return _admin_cache != null and bool(_admin_cache.get("traffic_disabled"))


## The lock changed (also arrives from the server for a player who just joined). Locked = the traffic does not exist at all:
## every car (also the parked ones) is freed once and this node stops processing, so it costs nothing until it is unlocked.
func _on_locks_changed() -> void:
	if _cars_off():
		_remove_all_cars()
		set_physics_process(false)
	else:
		set_physics_process(true)


func _ready() -> void:
	_on_locks_changed.call_deferred()   # also binds to AdminState; a world that was saved locked starts with no cars at all


func _remove_all_cars() -> void:
	for d in drivers:
		var drv: TrafficDriver = d as TrafficDriver
		if is_instance_valid(drv.car):
			drv.car.queue_free()   # really gone (not parked under the map): a locked traffic costs no memory either
	for c in _pool:
		if is_instance_valid(c):
			c.queue_free()
	_pool.clear()
	_total_built = 0   # unlocking builds cars again, one per spawn (_take_car)
	drivers.clear()
	_owner.clear()
	for k in _pup:
		if is_instance_valid(_pup[k][0]):
			_pup[k][0].queue_free()
	_pup.clear()


func _enter_tree() -> void:
	add_to_group("traffic_manager")


func _lan() -> Node:
	if _lan_cache == null or not is_instance_valid(_lan_cache):
		_lan_cache = get_tree().get_first_node_in_group("lan_net")
	return _lan_cache


func _is_client() -> bool:
	var l: Node = _lan()
	return l != null and bool(l.get("in_room")) and not bool(l.get("is_host"))


func _min_dist(p: Vector2) -> float:
	var d: float = p.distance_to(_player_cache)
	for r in _remote_xz:
		d = minf(d, p.distance_to(r))
	return d


## The main menu calls this when a world is left / a new one starts: every traffic car of the old world goes at once.
func world_changed() -> void:
	_clear()


## Traffic cars exist ONLY while the current "Map" is the city (it has a CityRoot).
func _city_ok() -> bool:
	var root: Node = get_parent()
	var map: Node = root.get_node_or_null("Map") if root != null else null
	return map != null and map.get_node_or_null("CityRoot") != null and bool(map.get("map_is_ready"))   # not while the city is still being built


var _gate: AiRate.Gate = AiRate.Gate.new()   # AI rate (see AiRate)
var _light_t: float = 0.0


func _physics_process(delta: float) -> void:
	delta = _gate.step(delta)
	if delta <= 0.0:
		return
	if _map != null and not _city_ok():
		_clear()
	time += delta
	var cl: bool = _is_client()
	if cl != _was_client:
		_was_client = cl
		_clear()
	_check_map()
	if _map == null:
		return
	if _cars_off():
		if not drivers.is_empty() or not _pool.is_empty() or not _pup.is_empty():
			_remove_all_cars()
		_manage_t = 0.0
		return
	if cl:
		_client_tick(delta)
		return
	_player_cache = _player_xz()
	_idle_fill(delta)
	_remote_xz.clear()
	var lan: Node = _lan()
	if lan != null and bool(lan.get("in_room")):
		for rp in lan.call("remote_positions"):
			_remote_xz.append(Vector2(rp.x, rp.z))
	_net_t -= delta
	if _net_t <= 0.0:
		var lan2: Node = _lan()
		var iv: float = float(lan2.call("net_interval")) if lan2 != null and lan2.has_method("net_interval") else NET_INTERVAL
		_net_t = maxf(_net_t + iv, 0.0)
		_host_send()
	for d in drivers:
		var drv: TrafficDriver = d as TrafficDriver
		drv.think_acc += delta
		if drv.think_acc >= drv.think_interval:
			drv.think(drv.think_acc)
			drv.think_acc = 0.0
		drv.step_acc += delta
		var need_acc: float = 0.0 if drv.car.lod == 0 else (0.034 if drv.car.lod == 1 else drv.think_interval)   # near: every tick; mid: 30 Hz; hidden: AI rate
		if drv.step_acc >= need_acc:
			drv.car.step(drv.step_acc)
			drv.step_acc = 0.0
		drv.pos2 = Vector2(drv.car.pos.x, drv.car.pos.z)
	_light_t -= delta
	if _light_t <= 0.0:   # the 2 cars nearest to the player get real head / tail lights at night
		_light_t = 0.25
		TrafficCarLights.pool_update(self, _player_cache, drivers)
	for node in _owner.keys():
		var arr: Array = _owner[node]
		for hi in range(arr.size() - 1, -1, -1):   # PERF: backwards + remove_at, no arr.duplicate() per owner per physics tick
			var holder: TrafficDriver = arr[hi] as TrafficDriver
			holder.hold_t += delta
			if holder.hold_t > HOLD_TIMEOUT_S:
				arr.remove_at(hi)
		if arr.is_empty():
			_owner.erase(node)
	_manage_t -= delta
	if _manage_t <= 0.0:
		_manage_t = 0.2 if drivers.size() < max_active else MANAGE_INTERVAL
		_manage()


func _check_map() -> void:
	var root: Node = get_parent()
	var map: Node = root.get_node_or_null("Map") if root != null else null
	var city: Node3D = map.get_node_or_null("CityRoot") as Node3D if map != null else null
	if city == null:
		if _map != null:
			_clear()
		return
	if is_instance_valid(_map) and map == _map:
		return
	_clear(true)   # a new city map: the parked cars stay (they are only re-aimed at the new ground height when taken)
	_map = map
	NpcPathData.world_offset = Vector2(city.global_position.x, city.global_position.z)   # same value NpcManager sets
	_ground_y = city.global_position.y + ROAD_Y
	_perf = root.get_node_or_null("PerformanceManager") as PerformanceManager
	_manage_t = 0.0
	_type_seq = 0
	var model_paths: Array = []
	for id in TrafficCarCatalog.IDS:   # read the models in the background now: the first spawn of each type then costs nothing on the main thread
		model_paths.append(String(TrafficCarCatalog.CARS[id]["model"]))
	Prefetch.start_background(get_tree(), model_paths)   # one file at a time in the shared queue (10 requests at once before)


func _clear(keep_parked: bool = false) -> void:
	for d in drivers:
		var drv: TrafficDriver = d as TrafficDriver
		if is_instance_valid(drv.car):
			if keep_parked and _pool.size() < POOL_MAX:
				_park(drv.car)
				_pool.append(drv.car)
			else:
				drv.car.queue_free()
	if not keep_parked:
		for c in _pool:
			if is_instance_valid(c):
				c.queue_free()
		_pool.clear()
		_total_built = 0
	drivers.clear()
	_owner.clear()
	for k in _pup:
		if is_instance_valid(_pup[k][0]):
			_pup[k][0].queue_free()
	_pup.clear()
	_map = null


func _player_xz() -> Vector2:
	if NpcWorld.player_valid:
		return Vector2(NpcWorld.player_pos.x, NpcWorld.player_pos.z)
	var pl: Node3D = get_tree().get_first_node_in_group("player") as Node3D
	if pl != null:
		var ap: Vector3 = NpcWorld.anchor_pos(get_tree(), pl)
		return Vector2(ap.x, ap.z)
	return Vector2(INF, INF)


## Street height above the CityRoot origin at world x / z (new city: hills and bridges).
func _road_lift(p: Vector2) -> float:
	var nc = preload("res://world/city2/NewCity.gd")
	if nc.active:
		var l: Vector2 = p - NpcPathData.world_offset
		return nc.road_y(l.x, l.y)
	return 0.0


## Is the car (its middle, front and back) inside the camera's view? Without a camera everything counts as seen.
func _in_view(cam: Camera3D, p: Vector2, dir: Vector2) -> bool:
	if cam == null:
		return true
	var up := Vector3(p.x, _ground_y + _road_lift(p) + 1.0, p.y)
	var f := Vector3(dir.x, 0.0, dir.y) * 4.0
	return cam.is_position_in_frustum(up) or cam.is_position_in_frustum(up + f) or cam.is_position_in_frustum(up - f)


# ---------------------------------------------------------------- budget, ring, LOD (called 2x per second)

func _manage() -> void:
	var cam: Camera3D = get_viewport().get_camera_3d()
	var perf_scale: float = _perf.traffic_scale() if _perf != null else 1.0
	var desired: int = clampi(roundi(float(max_active) * perf_scale), MIN_ACTIVE, max_active)
	var n: int = drivers.size()
	if n < desired:
		_spawn_one(cam)   # one car per call (4 at once = a visible freeze)
	elif n > desired:
		_remove_farthest()
	var moved: int = 0
	var oob: int = 0
	var wb: Rect2 = TrafficLanes.world_bounds(30.0)
	stat_visible = 0
	for d in drivers.duplicate():
		var drv: TrafficDriver = d as TrafficDriver
		if not is_instance_valid(drv.car):
			continue
		if not wb.has_point(drv.pos2) and oob < 3:   # left the map: back onto a road at once (seen or not), or out of the traffic when there is no free spot
			oob += 1
			if not _relocate(drv, cam):
				remove_driver(drv)
			continue
		var dist: float = _min_dist(drv.pos2)
		var dir := Vector2(-sin(drv.car.heading), -cos(drv.car.heading))
		var seen: bool = _in_view(cam, drv.pos2, dir) or drv.pos2.distance_to(_player_cache) > dist + 0.5   # another player's camera is unknown: the car near him counts as seen
		if moved < 2 and (dist > RELOCATE_DIST or (dist > RING_MAX and not seen)):
			if _relocate(drv, cam):
				moved += 1
				continue
		if drv.car.lod < 3 and drv._state == 0 and not drv.car.wrecked and not drv.car.push_active() and drv.route_error() > 10.0:   # left its lane for any reason: back onto the nearest lane (or a new spot)
			drv._resume_after_push(drv.pos2)
			continue
		if drv.stuck_t >= 100.0 and dist > 60.0 and moved < 2:   # lost after a shove (no lane near): it does not stay in the street for ever
			if _relocate(drv, cam):
				moved += 1
				continue
		if drv.stuck_t > STUCK_RESPAWN_S and not seen and dist > RING_MIN:
			if _relocate(drv, cam):
				moved += 1
				continue
		if drv.stuck_t > JAM_GHOST_S and drv.ghost_t <= 0.0 and drv._blocker_kind != 2 and not drv.car.wrecked and not drv.car.push_active():
			drv.ghost_t = GHOST_S
		# level of detail + AI rate by distance
		if dist > LOD2_DIST or (dist > HIDE_MIN_DIST and not seen):
			drv.car.set_lod(2)
		elif dist > LOD1_DIST:
			drv.car.set_lod(1)
		else:
			drv.car.set_lod(0)
		if drv.car.lod < 2:
			stat_visible += 1
		drv.think_interval = 0.05 if dist < 50.0 else (0.1 if dist < 100.0 else (0.2 if dist < 160.0 else 0.4))


func stats_text() -> String:
	return "traffic %d active, %d shown, %d parked (%d built)" % [drivers.size(), stat_visible, _pool.size(), _total_built]


# ---------------------------------------------------------------- spawning

## A lane spot inside the ring around the player, out of the camera's view (or far away), clear of other cars. Returns
## {a, b, p} or an empty dictionary.
func _find_spot(cam: Camera3D, ignore: TrafficDriver) -> Dictionary:
	var ne: int = TrafficLanes.edge_count()
	var pxz: Vector2 = _player_cache
	if not _remote_xz.is_empty() and randi() % (_remote_xz.size() + 1) > 0:
		pxz = _remote_xz[randi() % _remote_xz.size()]
	for attempt in 60:
		var ends: Vector2i = TrafficLanes.edge_ends(randi() % ne)
		var a: int = ends.x
		var b: int = ends.y
		if randf() < 0.5:
			a = ends.y
			b = ends.x
		var lane: PackedVector2Array = TrafficLanes.lane_points(a, b)
		var w0: Vector2 = TrafficLanes.to_world(lane[0])
		var w1: Vector2 = TrafficLanes.to_world(lane[1])
		if w0.distance_to(w1) < 8.0:
			continue
		var p: Vector2 = w0.lerp(w1, randf_range(0.2, 0.8))
		var dist: float = p.distance_to(pxz)
		if dist < RING_MIN or dist > RING_MAX:
			continue
		if dist < VIEW_SAFE_DIST and pxz == _player_cache and _in_view(cam, p, (w1 - w0).normalized()):
			continue
		var near_other: bool = false
		for q in _remote_xz + [_player_cache]:
			if q != pxz and p.distance_to(q) < (REMOTE_RING_MIN if q != _player_cache else RING_MIN):
				near_other = true
		if near_other or (pxz != _player_cache and dist < REMOTE_RING_MIN):
			continue
		var clear: bool = true
		for d in drivers:
			if d != ignore and (d as TrafficDriver).pos2.distance_to(p) < SPAWN_MIN_CAR_DIST:
				clear = false
				break
		if clear:
			return {"a": a, "b": b, "p": p}
	return {}


## Builds ONE car ahead of time and parks it under the map. WarmUp calls it once per frame on the loading screen; _idle_fill is the fallback.
## Returns false when enough cars exist (or nothing can be built).
func prewarm_one() -> bool:
	if _total_built >= WARM_TOTAL or _map == null:
		return false
	var car: TrafficCar = _build_car()
	if car == null:
		return false
	_park(car)
	_pool.append(car)
	return true


func _build_car() -> TrafficCar:
	var nid: int = TrafficCarCatalog.IDS.size()
	var pick: int = _type_seq % nid   # every type is built once, in turn
	_type_seq += 1
	var car: TrafficCar = TrafficCar.create(TrafficCarCatalog.IDS[pick], _ground_y)
	if car != null:
		car.auto_step = false
		car.process_mode = Node.PROCESS_MODE_DISABLED
		add_child(car)
		_total_built += 1
	return car


## Under the map: hidden, collision off, no processing. The car is NEVER deleted for this; it stays in the pool and comes back from here.
func _park(car: TrafficCar) -> void:
	if car == null or not is_instance_valid(car):
		return
	car.set_meta("parked", true)   # GlitchGuard leaves a parked car alone
	car.set_lod(2)
	car.process_mode = Node.PROCESS_MODE_DISABLED
	var i: int = _park_i % 30
	_park_i += 1
	car.global_position = Vector3(float(i) * 6.0, PARK_Y, 0.0)
	car.reset_physics_interpolation()


func _idle_fill(_delta: float) -> void:
	return   # كل السيارات تُبنى في شاشة التحميل (WarmUp)؛ لا بناء أثناء اللعب (prewarm_one يبقى لـ WarmUp)


func _take_car() -> TrafficCar:
	var car: TrafficCar = null
	while car == null and not _pool.is_empty():
		var k: int = randi() % _pool.size()   # a random parked car: the traffic does not always show the same models first
		var c = _pool[k]
		_pool.remove_at(k)
		if is_instance_valid(c):
			car = c as TrafficCar
	if car != null:
		car.ground_y = _ground_y
		if car.has_meta("parked"):
			car.remove_meta("parked")
		car.process_mode = Node.PROCESS_MODE_INHERIT
		car.set_lod(0)
		return car
	if _total_built >= WARM_TOTAL + 6:   # every car exists already (all of them in use): never build more in the middle of play
		return null
	car = _build_car()
	if car != null:
		car.process_mode = Node.PROCESS_MODE_INHERIT
	return car


func _put_on_lane(drv: TrafficDriver, spot: Dictionary) -> void:
	var a: int = spot["a"]
	var b: int = spot["b"]
	var p: Vector2 = spot["p"]
	var lane: PackedVector2Array = TrafficLanes.lane_points(a, b)
	var dir: Vector2 = (lane[1] - lane[0]).normalized()
	drv.car.place(Vector3(p.x, _ground_y + _road_lift(p), p.y), atan2(-dir.x, -dir.y), 0.0)
	drv.cruise = randf_range(10.5, 14.5)
	drv.begin(a, b, p)


func _spawn_one(cam: Camera3D) -> bool:
	var spot: Dictionary = _find_spot(cam, null)
	if spot.is_empty():
		return false
	var car: TrafficCar = _take_car()
	if car == null:
		return false
	var drv := TrafficDriver.new()
	drv.car = car
	drv.mgr = self
	drv.think_interval = THINK_INTERVAL
	_put_on_lane(drv, spot)
	drivers.append(drv)
	return true


## Moves a car that left the ring (or is stuck) to a new spot of the ring; releases its junction reservation first.
func _relocate(drv: TrafficDriver, cam: Camera3D) -> bool:
	var spot: Dictionary = _find_spot(cam, drv)
	if spot.is_empty():
		return false
	_release_all(drv)
	_put_on_lane(drv, spot)
	return true


func _release_all(drv: TrafficDriver) -> void:
	for node in _owner.keys():
		var arr: Array = _owner[node]
		arr.erase(drv)
		if arr.is_empty():
			_owner.erase(node)


## Takes the farthest car (hidden ones first) out of the traffic; its model goes to the pool.
func _remove_farthest() -> void:
	var worst: TrafficDriver = null
	var worst_score: float = -1.0
	for d in drivers:
		var drv: TrafficDriver = d as TrafficDriver
		var score: float = _min_dist(drv.pos2) + (1000.0 if drv.car.lod == 2 else 0.0)
		if score > worst_score:
			worst_score = score
			worst = drv
	if worst != null:
		remove_driver(worst)


func remove_driver(drv: TrafficDriver) -> void:
	_release_all(drv)
	drivers.erase(drv)
	if not is_instance_valid(drv.car):
		return
	if _pool.size() < POOL_MAX:
		_park(drv.car)   # back under the map, ready for the next spawn
		_pool.append(drv.car)
	else:
		_total_built -= 1
		drv.car.queue_free()


# ---------------------------------------------------------------- junctions

func try_enter(st: Dictionary, drv: TrafficDriver) -> bool:
	var node: int = st["node"]
	if drv.ghost_t > 0.0:                                  # gridlock breaker: this car goes through the jam
		claim(node, drv)
		return true
	var mine: PackedVector2Array = drv.crossing_path(st)
	var waited: float = time - drv.wait_start
	# cars already crossing: only a car whose path meets mine stops me (opposite straight / right turns go together)
	for h in _holders(node):
		var o: TrafficDriver = h as TrafficDriver
		if o != drv and _paths_conflict(mine, o.crossing_path(o.stop_for_node(node))):
			return false
	if waited < 10.0:                                     # first come first served among cars whose paths meet (ignored after 10 s)
		for d in drivers:
			var o2: TrafficDriver = d as TrafficDriver
			if o2 != drv and o2.waiting_node == node and o2.wait_start < drv.wait_start:
				if _paths_conflict(mine, o2.crossing_path(o2.stop_for_node(node))):
					return false
	if not _box_clear(node, drv):
		return false
	if not _exit_clear(node, int(st["to"]), drv, waited):
		return false
	claim(node, drv)
	return true


func _holders(node: int) -> Array:
	return _owner.get(node, [])


func claim(node: int, drv: TrafficDriver) -> void:
	var arr: Array = _owner.get(node, [])
	if not arr.has(drv):
		arr.append(drv)
	_owner[node] = arr
	drv.hold_t = 0.0


func release(node: int, drv: TrafficDriver) -> void:
	var arr: Array = _owner.get(node, [])
	arr.erase(drv)
	if arr.is_empty():
		_owner.erase(node)


## Do two routes through a crossing come closer than a car width (+ margin) anywhere? Unknown routes count as conflicting.
var _conflict_memo: Dictionary = {}   # (hash a, hash b) -> bool. The crossing routes of a junction are the same every time: computed once

func _paths_conflict(a: PackedVector2Array, b: PackedVector2Array) -> bool:
	if a.size() < 2 or b.size() < 2:
		return true
	var key: int = hash(a) * 1000003 + hash(b)
	if _conflict_memo.has(key):
		return _conflict_memo[key]
	if _conflict_memo.size() > 4000:
		_conflict_memo.clear()
	var res: bool = _paths_conflict_calc(a, b)
	_conflict_memo[key] = res
	return res


func _paths_conflict_calc(a: PackedVector2Array, b: PackedVector2Array) -> bool:
	# cheap reject: the boxes around the two routes (+2.3 m) do not even touch
	var amin := Vector2(INF, INF)
	var amax := Vector2(-INF, -INF)
	for p in a:
		amin = amin.min(p)
		amax = amax.max(p)
	var bmin := Vector2(INF, INF)
	var bmax := Vector2(-INF, -INF)
	for q in b:
		bmin = bmin.min(q)
		bmax = bmax.max(q)
	if amax.x + 2.3 < bmin.x or bmax.x + 2.3 < amin.x or amax.y + 2.3 < bmin.y or bmax.y + 2.3 < amin.y:
		return false
	var pa: PackedVector2Array = _dense(a)
	var pb: PackedVector2Array = _dense(b)
	for p in pa:
		for q in pb:
			if p.distance_squared_to(q) < 5.3:            # 2.3 m
				return true
	return false


func _dense(pl: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for k in range(pl.size() - 1):
		var n: int = maxi(int(ceil(pl[k].distance_to(pl[k + 1]))), 1)
		for j in n:
			out.append(pl[k].lerp(pl[k + 1], float(j) / float(n)))
	out.append(pl[pl.size() - 1])
	return out


## No car in the crossing that is not a (non-conflicting) holder and not just queueing at its own stop line, and no citizen / player in it.
func _box_clear(node: int, drv: TrafficDriver) -> bool:
	var c: Vector2 = TrafficLanes.to_world(TrafficLanes.node_pos(node))
	var hw: Vector2 = TrafficLanes.node_half_widths(node)
	var holders: Array = _holders(node)
	for d in drivers:
		var o: TrafficDriver = d as TrafficDriver
		if o == drv or holders.has(o):
			continue
		if o.waiting_node == node and o.car.speed < 0.6:
			continue                                      # queueing at its line (the old 1 m margin made two queues block each other)
		if absf(o.pos2.x - c.x) < hw.x + 0.5 and absf(o.pos2.y - c.y) < hw.y + 0.5:
			return false
	for k in NpcWorld.obs_pos.size():
		var p: Vector2 = NpcWorld.obs_pos[k]
		var r: float = NpcWorld.obs_rad[k]
		if absf(p.x - c.x) < hw.x + r and absf(p.y - c.y) < hw.y + r:
			return false
	return true


## The first metres of the lane the car will leave into must not hold a (nearly) standing car; after a long wait only a car
## right at the exit counts, so two queues can not block each other for ever.
func _exit_clear(node: int, to_node: int, drv: TrafficDriver, waited: float) -> bool:
	if to_node < 0:
		return true
	var lane: PackedVector2Array = TrafficLanes.lane_points(node, to_node)
	var dir: Vector2 = (lane[1] - lane[0]).normalized()
	var probe: Vector2 = TrafficLanes.to_world(lane[0] + dir * 4.0)
	var radius: float = 6.5                               # never relaxed: a car that enters without room for itself blocks the whole crossing
	var vmax: float = 3.0
	for d in drivers:
		var o: TrafficDriver = d as TrafficDriver
		if o != drv and o.pos2.distance_to(probe) < radius and o.car.speed < vmax:
			return false
	return true


# ---------------------------------------------------------------- RivalStreet S6: network

## HOST: every car, ~10x/s. A new car gets its id here; the model index tells the guests which model to build.
func _host_send() -> void:
	var l: Node = _lan()
	if l == null or not bool(l.call("is_host_online")) or not bool(l.call("has_peers")):
		return
	var d := PackedFloat32Array()
	for dd in drivers:
		var drv: TrafficDriver = dd as TrafficDriver
		if not is_instance_valid(drv.car):
			continue
		if drv.car.net_id == 0:
			drv.car.net_id = _net_next
			_net_next += 1
		d.append_array(PackedFloat32Array(drv.car.net_pack()))
		d.append(float(TrafficCarCatalog.IDS.find(drv.car.car_id)))
	l.call("host_send_traffic", NetInterp.clock(), d)   # one time stamp per batch


## GUEST: snapshots -> puppets (created on first sight, removed when the host stops sending them).
func net_snaps(ts: float, d: PackedFloat32Array) -> void:
	if _map == null or not _city_ok() or _cars_off() or not is_finite(ts):
		return
	if d.size() > 10 * 96:
		d = d.slice(0, 10 * 96)   # use what fits (it used to throw the whole batch away)
	var i: int = 0
	while i + 9 < d.size():
		var nid: int = int(d[i])
		var entry: Array = _pup.get(nid, [])
		var car: TrafficCar = entry[0] as TrafficCar if not entry.is_empty() else null
		if car == null or not is_instance_valid(car):
			var idx: int = clampi(int(d[i + 9]), 0, TrafficCarCatalog.IDS.size() - 1)
			car = TrafficCar.create(TrafficCarCatalog.IDS[idx], _ground_y)
			if car == null:
				i += 10
				continue
			car.auto_step = false
			car.puppet = true
			car.net_id = nid
			add_child(car)
			entry = [car, 0.0]
			_pup[nid] = entry
		entry[1] = 0.0
		car.net_snap(ts, d[i + 1], d[i + 2], d[i + 3], d[i + 4], d[i + 5], d[i + 6] > 0.5, d[i + 7], d[i + 8])
		i += 10


func _client_tick(delta: float) -> void:
	var cam: Camera3D = get_viewport().get_camera_3d()
	for nid in _pup.keys():
		var entry: Array = _pup[nid]
		var car: TrafficCar = entry[0] as TrafficCar
		if car == null or not is_instance_valid(car):
			_pup.erase(nid)
			continue
		entry[1] = float(entry[1]) + delta
		if float(entry[1]) > 2.0:
			car.queue_free()
			_pup.erase(nid)
			continue
		var dist: float = cam.global_position.distance_to(car.global_position) if cam != null else 0.0
		car.set_lod(2 if dist > 200.0 else (1 if dist > 70.0 else 0))
		car.step(delta)
