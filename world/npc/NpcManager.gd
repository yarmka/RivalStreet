extends Node
class_name NpcManager
## Section 2: puts the 14 citizens into the city. Add this node to main.tscn (done). It waits for the map ("Map" is created by the main menu
## when a map is loaded), tells NpcPathData where the city is, and spawns one citizen per frame on distinct sidewalk routes.
## When the map is replaced or removed the citizens are removed too.
## Section 3 (AI): the behaviour itself lives in NpcActor; this node
##  * gives every citizen its OWN route (28 routes, 14 citizens, never two on one route); routes that pass a restaurant are used first, so the
##    restaurant stops (NpcPoi) really happen; the other routes are drawn at random, long ones preferred (spread over the whole city);
##  * spreads the start positions (no two citizens start closer than MIN_START_GAP, nobody appears closer than MIN_SPAWN_DISTANCE to the player);
##  * refills NpcWorld (player, remote players, cars, citizens) ~20x per second so the citizens can avoid them.
## Section 4 (reaction to being aimed at): every 0.1 s the manager reads the local player's weapon (Player/Weapons: `equipped`, Player.weapon_aim,
##  WeaponController._aim_cast() = the ray through the aim dot) and publishes it in NpcWorld; each citizen decides for itself (NpcActor).
## Section 5 (this update):
##  * distance LOD (every LOD_TICK s): NEAR (< NEAR_DIST) full animation, MID (< FAR_DIST) animation every 2nd frame, FAR (>= FAR_DIST) hidden,
##    not animated, AI at 2 Hz - state, route position and behaviour are kept, so a citizen is where it should be when the player returns;
##  * a citizen that died is replaced after RESPAWN_MIN..MAX seconds, but ONLY at a sidewalk point the player cannot see: at least
##    SPAWN_MIN_DISTANCE away, outside the camera's view (frustum, 3 heights) and, inside a wide cone in front of the camera, only behind a wall.
##    If no such point exists the spawn simply waits (retries twice a second) - it never spawns in view. The first spawns follow the same rule.

const Prefetch = preload("res://boot/Prefetch.gd")
const ParkedCarsScript = preload("res://world/city2/ParkedCars.gd")   # parked cars along the kerbs, see ParkedCars.gd
const CrowdFieldScript = preload("res://world/npc/CrowdField.gd")   # background walkers: one MultiMesh, see CrowdField.gd
const CrowdPromoterScript = preload("res://world/npc/CrowdPromoter.gd")   # turns walkers into real citizens near the player / when shot
const MIN_ROUTE_LENGTH: float = 40.0
const TARGET_COUNT: int = 14              # citizens alive at once (one per route)
const MIN_SPAWN_DISTANCE: float = 45.0   # nobody appears closer than this to the player (and never inside the camera's view)
const SPAWN_CONE_DEG: float = 70.0       # inside this half angle in front of the camera a spawn point must be behind a wall
const SPAWN_TRIES: int = 40
const SPAWN_RETRY: float = 0.5
const RESPAWN_MIN: float = 12.0
const RESPAWN_MAX: float = 25.0
const NEAR_DIST: float = 30.0
const FAR_DIST: float = 90.0
const LOD_HYST: float = 8.0
const LOD_TICK: float = 0.25
const MIN_START_GAP: float = 10.0        # nobody appears closer than this to another citizen
const MAP_CHECK_TIME: float = 1.0
const OBSTACLE_TICK: float = 0.05
const AIM_TICK: float = 0.1
# ---- smart culling (no citizen is removed or hidden for good): a citizen that the camera cannot see - outside the view or behind a wall - has its
# animation paused and its AI slowed down (NpcActor.set_cull); it wakes the moment it could be seen.
const CULL_TICK_M: float = 0.1
const CULL_MIN_DIST: float = 32.0       # closer than this nobody is culled (footsteps are heard to 28 m, shadows and mirrors show close citizens)
const CULL_VIEW_MARGIN: float = 6.0     # metres around the citizen in the view test: nobody freezes in sight while the camera turns
const CULL_RAYS_PER_TICK: int = 4       # wall tests (3 rays each) per tick, shared round-robin
const CULL_MASK: int = 1                # the world (the same mask the citizens use for walls)
const CULL_RAY_SKIP: float = 3.0        # the ray starts this far from the camera (the player's own car / camera arm never counts as a wall)

var _map: Node
var _actors: Array[NpcActor] = []
var _queue: Array = []                    # [npc id, route index]
var _check_t: float = 0.3
var _obs_t: float = 0.0
var _aim_t: float = 0.0
var _lod_t: float = 0.0
var _spawn_wait: float = 0.0
var _respawn_q: Array[float] = []         # seconds until the next replacement citizen may be placed
var _rng := RandomNumberGenerator.new()
var _cull_t: float = 0.0
var _cull_i: int = 0
var _crowd: Node3D = null
var _car_last: Dictionary = {}            # car instance id -> [x/z, time]: speed of the cars from two refills (NpcWorld.car_vel)
var _promo: Node = null                   # CrowdPromoter (lives and dies with the crowd)
var _parked: Node3D = null

# ---- RivalStreet S6: shared world. The HOST owns the citizens (spawn, AI, HP, death) and numbers them; the other players' games build
# identical PUPPETS from the host's roster and move them with its snapshots. Hits made on a puppet are sent to the host (see NpcActor.apply_hit).
const SNAP_INTERVAL: float = 0.1         # fallback (the real rate comes from LanNet.net_interval(): 20 / 15 / 10 Hz by the number of guests)
const ROSTER_INTERVAL: float = 2.0
const REMOTE_SPAWN_GAP: float = 70.0      # nobody appears closer than this to ANOTHER player either
var _net_next: int = 1
var _snap_t: float = 0.0
var _roster_t: float = 0.5
var _roster_dirty: bool = true
var _puppets: Dictionary = {}             # net id -> puppet NpcActor (client side)
var _pending_roster: Array = []
var _has_roster: bool = false
var _lan_cache: Node = null
var _was_client: bool = false
var _admin_cache: Node = null
var _was_off: bool = false
const SPARE_MAX: int = 4                  # citizens built ahead and parked UNDER the map: a replacement takes one of them (nothing is built then)
const SPARE_PARK := Vector3(0.0, -650.0, 0.0)
const SPARE_EVERY_S: float = 3.0
var _spares: Array[NpcActor] = []
var _spare_t: float = 0.0


## Admin switch (world/AdminState.gd): true = all NPCs are stopped and removed, for every player.
func _npcs_off() -> bool:
	if _admin_cache == null or not is_instance_valid(_admin_cache):
		_admin_cache = get_tree().get_first_node_in_group("admin_state")
		if _admin_cache != null and _admin_cache.has_signal("locks_changed") and not _admin_cache.is_connected("locks_changed", _on_locks_changed):
			_admin_cache.connect("locks_changed", _on_locks_changed)
	return _admin_cache != null and bool(_admin_cache.get("npcs_disabled"))


## The lock changed (also arrives from the server for a player who just joined). Locked = the citizens do not exist at all:
## every actor, spare and queue is freed once and this node stops processing, so it costs nothing until it is unlocked.
func _on_locks_changed() -> void:
	if _npcs_off():
		_was_off = true
		_remove_all_npcs()
		set_process(false)
	else:
		set_process(true)   # _process_timed sees _was_off and plans a fresh crowd (a guest gets the host's roster)


func _remove_all_npcs() -> void:
	for a in _actors:
		if is_instance_valid(a):
			a.queue_free()
	_free_spares()
	_actors.clear()
	_queue.clear()
	_respawn_q.clear()
	_puppets.clear()
	_pending_roster = []
	NpcWorld.clear()


func _ready() -> void:
	_rng.randomize()
	add_to_group("npc_manager")
	_on_locks_changed.call_deferred()   # also binds to AdminState; a world that was saved locked starts with no citizens at all


func actors() -> Array[NpcActor]:
	return _actors


func _lan() -> Node:
	if _lan_cache == null or not is_instance_valid(_lan_cache):
		_lan_cache = get_tree().get_first_node_in_group("lan_net")
	return _lan_cache


## true while this game is a guest of somebody else's room: the citizens are then puppets of the host's.
func _is_client() -> bool:
	var l: Node = _lan()
	return l != null and bool(l.get("in_room")) and not bool(l.get("is_host"))


func _remote_positions() -> Array:
	var l: Node = _lan()
	if l == null or not bool(l.get("in_room")):
		return []
	return l.call("remote_positions")


func net_dirty() -> void:
	_roster_dirty = true


func find_net(nid: int) -> NpcActor:
	for a in _actors:
		if is_instance_valid(a) and a.net_id == nid:
			return a
	return null


## Section 3 (world separation): citizens exist ONLY while the current "Map" is the city (it has a CityRoot). Any other map (the forest,
## the FPS map...) never has citizens, not even for one second after the map was swapped.
func _city_ok() -> bool:
	var root: Node = get_parent()
	var map: Node = root.get_node_or_null("Map") if root != null else null
	return map != null and map.get_node_or_null("CityRoot") != null and bool(map.get("map_is_ready"))   # not while the city is still being built


## The main menu calls this when a world is left / a new one starts: everything of the old world goes at once.
func world_changed() -> void:
	_clear()
	if _npcs_off():
		return   # locked: nothing is loaded or warmed for citizens
	# the loading screen is up: start the heavy one-time loads now instead of during the first spawns while playing
	var npc_paths: Array = []
	for cid in NpcCatalog.ids():
		var mp: String = NpcCatalog.path_of(int(cid))
		if ResourceLoader.exists(mp):
			npc_paths.append(mp)
	Prefetch.start_background(get_tree(), npc_paths)   # one file at a time in the shared queue (all of them at once before)
	NpcAnimBank.prewarm()
	_pending_roster = []
	_has_roster = false
	_check_t = 0.0


func _process(delta: float) -> void:
	var _tm: int = GameMonitor.t0()
	_process_timed(delta)
	GameMonitor.t1("NpcManager._process", _tm)


func _process_timed(delta: float) -> void:
	if (_map != null or not _actors.is_empty()) and not _city_ok():
		_clear()
		_pending_roster = []
		return
	var client: bool = _is_client()
	if client != _was_client:
		# joined / left a room: the other kind of citizen must go (a guest never keeps its own, a host never keeps puppets)
		_was_client = client
		var keep: Array = _pending_roster
		_clear()
		_pending_roster = keep
		_check_t = 0.0
	_check_t -= delta
	if _check_t <= 0.0:
		_check_t = MAP_CHECK_TIME
		_check_map()
		_crowd_sync()
	if _npcs_off():
		_was_off = true
		if not _actors.is_empty() or not _queue.is_empty() or not _respawn_q.is_empty() or not _pending_roster.is_empty():
			_remove_all_npcs()
		return                                   # admin switched the NPCs off: nobody spawns, nobody moves, nothing is sent
	if _was_off:
		_was_off = false                         # switched back on: the host plans a fresh crowd (a guest gets the host's roster)
		_has_roster = false
		if not client and _map != null:
			_plan_spawns()
	if client:
		_queue.clear()
		_respawn_q.clear()
		if _map != null and not _pending_roster.is_empty():
			_apply_roster()
	else:
		_spare_tick(delta)
		_spawn_wait -= delta
		if _spawn_wait <= 0.0:
			if not _queue.is_empty():
				_spawn_next()
			elif not _respawn_q.is_empty():
				_respawn_tick(delta)
		for i in _respawn_q.size():
			_respawn_q[i] -= delta
		_host_net_tick(delta)
	_lod_t -= delta
	if _lod_t <= 0.0:
		_lod_t = LOD_TICK
		_update_lod()
	if client and not (_promo != null and is_instance_valid(_promo) and bool(_promo.call("has_live"))):
		return                                   # puppets: no obstacle map, no aim scan (the host's AI does that); a guest with local crowd citizens still needs them
	_cull_t -= delta
	if _cull_t <= 0.0:
		_cull_t = CULL_TICK_M
		_update_cull()
	_obs_t -= delta
	if _obs_t <= 0.0:
		_obs_t = OBSTACLE_TICK
		_update_obstacles()
	_aim_t -= delta
	if _aim_t <= 0.0:
		_aim_t = AIM_TICK
		_update_aim()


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
	_clear()
	_map = map
	NpcPathData.world_offset = Vector2(city.global_position.x, city.global_position.z)
	NpcPathData.ground_y = city.global_position.y + NpcPathData.SIDEWALK_Y
	NpcPathData.city_y = city.global_position.y
	_plan_spawns()


## The background crowd lives only while the city is ready and the admin has not switched the NPCs off.
func _crowd_sync() -> void:
	if _crowd != null and not is_instance_valid(_crowd):
		_crowd = null
	var off: bool = _npcs_off()
	if _parked != null and not is_instance_valid(_parked):
		_parked = null
	if _parked == null and _map != null and _city_ok():
		var cr := _map.get_node_or_null("CityRoot") as Node3D
		if cr != null:
			var pc = ParkedCarsScript.new()
			pc.configure(cr.global_position.y + 0.02)
			add_child(pc)
			_parked = pc
	if _crowd == null:
		if not off and _map != null and _city_ok():
			_crowd = CrowdFieldScript.new()
			add_child(_crowd)
			if _promo != null and is_instance_valid(_promo):
				_promo.queue_free()
			_promo = CrowdPromoterScript.new()
			add_child(_promo)
			_promo.call("setup", self, _crowd)
	else:
		_crowd.visible = not off


func _stop_crowd() -> void:
	if _promo != null and is_instance_valid(_promo):
		_promo.queue_free()
	_promo = null
	if _crowd != null and is_instance_valid(_crowd):
		_crowd.queue_free()
	_crowd = null
	if _parked != null and is_instance_valid(_parked):
		_parked.queue_free()
	_parked = null


func _clear() -> void:
	_stop_crowd()
	for a in _actors:
		if is_instance_valid(a):
			a.queue_free()
	_free_spares()
	_actors.clear()
	_queue.clear()
	_respawn_q.clear()
	_puppets.clear()
	_map = null
	NpcWorld.clear()
	NpcWorld.clear_player()


## Smart culling every CULL_TICK_M s. A citizen farther than CULL_MIN_DIST is (1) off screen when its sphere (+ margin) is outside the camera's frustum, or
## (2) behind a wall when head, chest and knees are all hidden from the camera by the world (two tests in a row). Walls are tested for CULL_RAYS_PER_TICK
## citizens per tick; the others keep their state until their turn. Puppets (a guest's copy of the host's citizens) are never culled.
func _update_cull() -> void:
	var cam: Camera3D = get_viewport().get_camera_3d()
	var n: int = _actors.size()
	if cam == null or n == 0:
		return
	var planes: Array = cam.get_frustum()
	if planes.size() < 6:
		return
	var sgn: float = _frustum_sign(cam, planes)
	var cp: Vector3 = cam.global_position
	var space: PhysicsDirectSpaceState3D = cam.get_world_3d().direct_space_state
	var rays: int = 0
	_cull_i = (_cull_i + 1) % n
	for k in n:
		var a: NpcActor = _actors[(_cull_i + k) % n]
		if not is_instance_valid(a) or a.is_dead() or a.puppet or a.is_down():
			continue
		var ap: Vector3 = a.global_position
		if ap.distance_to(cp) < CULL_MIN_DIST:
			a.set_cull(0)
			continue
		if not _sphere_in_view(planes, sgn, ap + Vector3.UP * 0.9, 1.3 + CULL_VIEW_MARGIN):
			a.set_cull(1)
			continue
		if rays >= CULL_RAYS_PER_TICK:
			continue                              # no ray budget left this tick: it keeps its state until its turn
		rays += 1
		var blocked: bool = true
		for h in [0.35, 1.0, 1.7]:
			var to: Vector3 = ap + Vector3.UP * float(h)
			var from: Vector3 = cp + (to - cp).normalized() * CULL_RAY_SKIP
			var q := PhysicsRayQueryParameters3D.create(from, to)
			q.collision_mask = CULL_MASK
			if NpcWorld.player_rid.is_valid():
				q.exclude = [NpcWorld.player_rid]
			if space.intersect_ray(q).is_empty():
				blocked = false
				break
		a.note_occluded(blocked)


## Which way do the frustum planes face? Measured, not assumed (the same probe as PerformanceManager): a point in front of the camera is inside.
func _frustum_sign(cam: Camera3D, planes: Array) -> float:
	var probe: Vector3 = cam.global_position - cam.global_basis.z * 3.0
	var above: int = 0
	for plane in planes:
		if (plane as Plane).distance_to(probe) > 0.001:
			above += 1
	return -1.0 if above > 3 else 1.0


func _sphere_in_view(planes: Array, sgn: float, center: Vector3, radius: float) -> bool:
	for plane in planes:
		if (plane as Plane).distance_to(center) * sgn > radius:
			return false
	return true


## Moving obstacles for the citizens' avoidance: the citizens themselves, the player, remote players and cars.
func _update_obstacles() -> void:
	NpcWorld.clear()
	for a in _actors:
		if is_instance_valid(a) and not a.is_dead():
			NpcWorld.add(Vector2(a.global_position.x, a.global_position.z), NpcWorld.RADIUS_CITIZEN, a.npc_id)
	var tree: SceneTree = get_tree()
	for p in tree.get_nodes_in_group("player"):
		var n3 := p as Node3D
		if n3 != null:
			var ap: Vector3 = NpcWorld.anchor_pos(tree, n3)
			NpcWorld.add(Vector2(ap.x, ap.z), NpcWorld.RADIUS_PLAYER, 0)
	for p in tree.get_nodes_in_group("remote_player"):
		var n3 := p as Node3D
		if n3 != null:
			NpcWorld.add(Vector2(n3.global_position.x, n3.global_position.z), NpcWorld.RADIUS_PLAYER, 0)
	var now: float = Time.get_ticks_msec() * 0.001
	var seen: Dictionary = {}
	for c in tree.get_nodes_in_group("cars"):
		var n3 := c as Node3D
		if n3 != null:
			var cp := Vector2(n3.global_position.x, n3.global_position.z)
			NpcWorld.add(cp, NpcWorld.RADIUS_CAR, 0)
			var key: int = n3.get_instance_id()
			var prev = _car_last.get(key)
			if prev != null and now - float(prev[1]) > 0.02:
				var v: Vector2 = (cp - (prev[0] as Vector2)) / (now - float(prev[1]))
				if v.length() > 3.0 and v.length() < 90.0:
					NpcWorld.car_pos.append(cp)
					NpcWorld.car_vel.append(v)
			seen[key] = [cp, now]
	_car_last = seen


## The local player's position and, while a weapon is held in aim mode, its aim ray.
func _update_aim() -> void:
	NpcWorld.clear_player()
	var pl := get_tree().get_first_node_in_group("player") as Node3D
	if pl == null:
		return
	NpcWorld.player_valid = true
	NpcWorld.player_pos = NpcWorld.anchor_pos(get_tree(), pl)
	var body := pl as CollisionObject3D
	if body != null:
		NpcWorld.player_rid = body.get_rid()
	var wc: Node = pl.get_node_or_null("Weapons")
	if wc == null or not bool(wc.get("equipped")) or not wc.has_method("_aim_cast"):
		return
	var r: Dictionary = wc.call("_aim_cast")
	var o: Vector3 = r["o"]
	var dir: Vector3 = r["dir"]
	var target: Vector3 = r["target"]
	if dir.length_squared() < 0.5:
		return
	NpcWorld.aim_active = true
	NpcWorld.aim_origin = o
	NpcWorld.aim_dir = dir.normalized()
	NpcWorld.aim_hit_dist = o.distance_to(target)


## One citizen per route. Routes with a restaurant stop first (random citizens), then the rest at random with a preference for long routes.
func _plan_spawns() -> void:
	var pool: Array[int] = []
	var weights: Array[float] = []
	var first: Array[int] = []
	for i in NpcPathData.count():
		var len_i: float = float(NpcPathData.smooth_route(i)["length"])
		if len_i < MIN_ROUTE_LENGTH:
			continue
		if NpcPoi.has_kind(i, &"restaurant"):
			first.append(i)
		else:
			pool.append(i)
			weights.append(len_i)
	var base_ids: Array = NpcCatalog.ids()
	var ids: Array = []
	while ids.size() < TARGET_COUNT and not base_ids.is_empty():
		var round_ids: Array = base_ids.duplicate()
		round_ids.shuffle()
		ids.append_array(round_ids)
	ids = ids.slice(0, TARGET_COUNT)
	for id in ids:
		var route: int = -1
		if not first.is_empty():
			route = first.pop_front()
		elif not pool.is_empty():
			var total: float = 0.0
			for w in weights:
				total += w
			var pick: float = _rng.randf() * total
			var k: int = 0
			while k < pool.size() - 1 and pick > weights[k]:
				pick -= weights[k]
				k += 1
			route = pool[k]
			pool.remove_at(k)
			weights.remove_at(k)
		else:
			break
		_queue.append([int(id), route])


## Distance LOD of every living citizen (with hysteresis so nobody flips between two levels at the border).
func _update_lod() -> void:
	var pl := get_tree().get_first_node_in_group("player") as Node3D
	if pl == null:
		return
	var ap_l: Vector3 = NpcWorld.anchor_pos(get_tree(), pl)
	var pp := Vector2(ap_l.x, ap_l.z)
	var others: Array = [] if _is_client() else _remote_positions()   # the host keeps everybody's surroundings fully alive
	var alive: Array[NpcActor] = []
	for a in _actors:
		if not is_instance_valid(a):
			continue
		alive.append(a)
		if a.is_dead():
			continue
		var d: float = Vector2(a.global_position.x, a.global_position.z).distance_to(pp)
		for o in others:
			d = minf(d, Vector2(a.global_position.x, a.global_position.z).distance_to(Vector2(o.x, o.z)))
		var cur: int = a.lod()
		var want: int = cur
		match cur:
			NpcActor.Lod.NEAR:
				if d > NEAR_DIST + LOD_HYST:
					want = NpcActor.Lod.MID if d < FAR_DIST else NpcActor.Lod.FAR
			NpcActor.Lod.MID:
				if d < NEAR_DIST:
					want = NpcActor.Lod.NEAR
				elif d > FAR_DIST + LOD_HYST:
					want = NpcActor.Lod.FAR
			_:
				if d < FAR_DIST:
					want = NpcActor.Lod.NEAR if d < NEAR_DIST else NpcActor.Lod.MID
		if want != cur:
			a.set_lod(want)
	if alive.size() != _actors.size():
		_actors = alive


func _on_actor_died(_a: NpcActor) -> void:
	_roster_dirty = true
	_respawn_q.append(_rng.randf_range(RESPAWN_MIN, RESPAWN_MAX))


## Replacement citizen: waits for its timer, then a random sidewalk point the player cannot see (see _spawn_hidden).
func _respawn_tick(_delta: float) -> void:
	var ready_i: int = -1
	for i in _respawn_q.size():
		if _respawn_q[i] <= 0.0:
			ready_i = i
			break
	if ready_i < 0:
		return
	_spawn_wait = SPAWN_RETRY
	var used_routes := {}
	var used_ids := {}
	for a in _actors:
		if is_instance_valid(a) and not a.is_dead():
			used_routes[a.current_route()] = true
			used_ids[a.npc_id] = true
	var ids: Array = []
	for id in NpcCatalog.ids():
		if not used_ids.has(id):
			ids.append(id)
	if ids.is_empty():
		ids = NpcCatalog.ids()                 # more citizens than models: a model may repeat
	var routes: Array[int] = []
	for i in NpcPathData.count():
		if float(NpcPathData.smooth_route(i)["length"]) >= MIN_ROUTE_LENGTH and not used_routes.has(i):
			routes.append(i)
	if routes.is_empty():
		for i in NpcPathData.count():
			if float(NpcPathData.smooth_route(i)["length"]) >= MIN_ROUTE_LENGTH:
				routes.append(i)
	var pick: Array = _find_hidden_spot(routes)
	if pick.is_empty():
		return                                  # nowhere out of sight right now: try again in SPAWN_RETRY seconds
	_respawn_q.remove_at(ready_i)
	_place(int(ids[_rng.randi() % ids.size()]), int(pick[0]), float(pick[1]))


func _spawn_next() -> void:
	var item: Array = _queue[0]
	var route_index: int = int(item[1])
	var pick: Array = _find_hidden_spot([route_index])
	if pick.is_empty():
		# this citizen's own route has no hidden point right now; try the other routes of the queue, else wait
		var others: Array[int] = []
		for q in _queue:
			others.append(int(q[1]))
		pick = _find_hidden_spot(others)
		if pick.is_empty():
			_spawn_wait = SPAWN_RETRY
			return
		route_index = int(pick[0])
		for q in _queue:                       # keep "one citizen per route": the citizen that owned that route takes this one's route
			if int(q[1]) == route_index:
				q[1] = int(item[1])
				break
	_queue.pop_front()
	_place(int(item[0]), route_index, float(pick[1]))


func _free_spares() -> void:
	for a in _spares:
		if is_instance_valid(a):
			a.queue_free()
	_spares.clear()


## Once the first crowd exists: one spare citizen is built every SPARE_EVERY_S (through the shared build gap) and parked under the map.
func _spare_tick(delta: float) -> void:
	if _map == null or not _queue.is_empty() or _spares.size() >= SPARE_MAX:
		return
	_spare_t += delta
	if _spare_t < SPARE_EVERY_S or not PoliceGuard.take_build_slot():
		return
	_spare_t = 0.0
	var used := {}
	for a in _actors:
		if is_instance_valid(a):
			used[a.npc_id] = true
	for a in _spares:
		if is_instance_valid(a):
			used[a.npc_id] = true
	var ids: Array = []
	for id in NpcCatalog.ids():
		if not used.has(id):
			ids.append(id)
	if ids.is_empty() or NpcPathData.count() == 0:
		return
	var actor := NpcActor.new()
	add_child(actor)
	if actor.setup(int(ids[_rng.randi() % ids.size()]), 0, 0.0, _rng):
		actor.park(SPARE_PARK)
		_spares.append(actor)
	else:
		actor.queue_free()


## A parked citizen whose model is not on the street right now (null: none ready, the caller builds one).
func _take_spare() -> NpcActor:
	var live := {}
	for a in _actors:
		if is_instance_valid(a) and not a.is_dead():
			live[a.npc_id] = true
	for i in range(_spares.size() - 1, -1, -1):
		var sp: NpcActor = _spares[i]
		if not is_instance_valid(sp):
			_spares.remove_at(i)
		elif not live.has(sp.npc_id):
			_spares.remove_at(i)
			return sp
	return null


func _place(id: int, route_index: int, s: float) -> void:
	var spare: NpcActor = _take_spare()
	if spare != null:
		spare.net_id = _net_next
		_net_next += 1
		spare.unpark(route_index, s, _rng)
		_roster_dirty = true
		spare.died.connect(_on_actor_died)
		_actors.append(spare)
		return
	var actor := NpcActor.new()
	actor.net_id = _net_next
	_net_next += 1
	add_child(actor)
	if actor.setup(id, route_index, s, _rng):
		_roster_dirty = true
		actor.died.connect(_on_actor_died)
		_actors.append(actor)
	else:
		actor.queue_free()


## [route index, distance along it] of a random point of one of `routes` that is hidden from the player, or [] if SPAWN_TRIES random points all fail.
func _find_hidden_spot(routes: Array) -> Array:
	if routes.is_empty():
		return []
	var cam: Camera3D = get_viewport().get_camera_3d()
	var pl := get_tree().get_first_node_in_group("player") as Node3D
	if cam == null or pl == null:
		return []                               # nobody to hide from yet: do not spawn blind
	for attempt in SPAWN_TRIES:
		var ri: int = int(routes[_rng.randi() % routes.size()])
		var route: Dictionary = NpcPathData.smooth_route(ri)
		var s: float = _rng.randf() * float(route["length"])
		var p: Vector2 = NpcPathData.to_world(NpcPathData.sample(route, s)[0])
		if _spawn_hidden(p, cam, pl):
			return [ri, s]
	return []


## True when a citizen standing at world x/z `p` could not be seen by the player's camera right now, and does not overlap another citizen.
func _spawn_hidden(p: Vector2, cam: Camera3D, pl: Node3D) -> bool:
	var ap_s: Vector3 = NpcWorld.anchor_pos(get_tree(), pl)
	if Vector2(ap_s.x, ap_s.z).distance_to(p) < MIN_SPAWN_DISTANCE:
		return false
	var cp: Vector3 = cam.global_position
	if Vector2(cp.x, cp.z).distance_to(p) < MIN_SPAWN_DISTANCE:
		return false
	for rp in _remote_positions():
		if Vector2(rp.x, rp.z).distance_to(p) < REMOTE_SPAWN_GAP:
			return false
	for a in _actors:
		if is_instance_valid(a) and not a.is_dead() and Vector2(a.global_position.x, a.global_position.z).distance_to(p) < MIN_START_GAP:
			return false
	var base := Vector3(p.x, NpcPathData.ground_at(p.x, p.y), p.y)
	for h in [0.1, 0.9, 1.7]:
		if cam.is_position_in_frustum(base + Vector3.UP * float(h)):
			return false
	var to := Vector2(p.x - cp.x, p.y - cp.z)
	var fwd := Vector2(-cam.global_basis.z.x, -cam.global_basis.z.z)
	if to.length_squared() > 0.01 and fwd.length_squared() > 0.01:
		var ang: float = absf(rad_to_deg(fwd.normalized().angle_to(to.normalized())))
		if ang < SPAWN_CONE_DEG:
			# in front of the camera (just outside the frustum, or hidden by something): only OK behind a wall at head AND chest height
			var space := cam.get_world_3d().direct_space_state
			for h in [1.0, 1.7]:
				var q := PhysicsRayQueryParameters3D.create(cp, base + Vector3.UP * float(h))
				q.collision_mask = 1
				if space.intersect_ray(q).is_empty():
					return false
	return true


# ---------------------------------------------------------------- RivalStreet S6: network

## HOST: snapshot of every living citizen ~10x/s, the full roster every 2 s (and at once after a spawn / death / new player).
func _host_net_tick(delta: float) -> void:
	var l: Node = _lan()
	if l == null or not bool(l.call("is_host_online")):
		return
	if not bool(l.call("has_peers")):
		return
	_snap_t -= delta
	if _snap_t <= 0.0:
		var iv: float = float(l.call("net_interval")) if l.has_method("net_interval") else SNAP_INTERVAL
		_snap_t = maxf(_snap_t + iv, 0.0)   # keeps the remainder: a steady rate whatever the frame rate
		var d := PackedFloat32Array()
		for a in _actors:
			if is_instance_valid(a) and not a.is_dead() and a.net_id > 0:
				d.append_array(PackedFloat32Array(a.net_pack()))
		l.call("host_send_npc_snap", NetInterp.clock(), d)   # ONE time stamp for the whole batch
	_roster_t -= delta
	if _roster_t <= 0.0 or _roster_dirty:
		_roster_t = ROSTER_INTERVAL
		_roster_dirty = false
		var list: Array = []
		for a in _actors:
			if is_instance_valid(a) and not a.is_dead() and a.net_id > 0:
				list.append(a.net_info())
		l.call("host_send_npc_roster", list)


## CLIENT: the host's list of living citizens -> identical puppets (never a duplicate: one puppet per host id).
func net_roster(list: Array) -> void:
	if _npcs_off() or not _city_ok():
		return
	_pending_roster = list
	_has_roster = true
	if _map != null:
		_apply_roster()


func _apply_roster() -> void:
	var list: Array = _pending_roster
	_pending_roster = []
	var seen := {}
	for e in list:
		var nid: int = int(e[0])
		seen[nid] = true
		if _puppets.has(nid) and is_instance_valid(_puppets[nid]):
			continue
		var a := NpcActor.new()
		a.puppet = true
		a.net_id = nid
		add_child(a)
		if a.setup(int(e[1]), int(e[2]), 0.0, _rng):
			a.net_place(float(e[3]), float(e[4]), float(e[5]))
			_puppets[nid] = a
			_actors.append(a)
		else:
			a.queue_free()
	for nid in _puppets.keys():
		var a: NpcActor = _puppets[nid] as NpcActor
		if a == null or not is_instance_valid(a):
			_puppets.erase(nid)
		elif not seen.has(nid):
			if not a.is_dead():
				a.queue_free()               # the host no longer has this citizen
			_puppets.erase(nid)              # a corpse keeps lying until its own timer removes it


## CLIENT: one host batch (ts = the host's clock when it was made, then 7 floats per citizen: id, x, z, yaw, speed, gait, reaction).
func net_snaps(ts: float, d: PackedFloat32Array) -> void:
	if _npcs_off() or _map == null or not is_finite(ts):
		return
	if d.size() > 7 * 128:
		d = d.slice(0, 7 * 128)   # use what fits (it used to throw the whole batch away)
	var i: int = 0
	while i + 6 < d.size():
		var a: NpcActor = _puppets.get(int(d[i])) as NpcActor
		if a != null and is_instance_valid(a) and not a.is_dead():
			a.net_snap(ts, d[i + 1], d[i + 2], d[i + 3], d[i + 4], int(d[i + 5]), int(d[i + 6]))
		i += 7


## CLIENT: hit / death of a citizen as the host decided it.
func net_hurt(nid: int, zone: String, dir: Vector3, pos: Vector3, died: bool, at: Vector3, yaw: float, push: Vector3, vel: Vector3) -> void:
	var a: NpcActor = _puppets.get(nid) as NpcActor
	if a == null or not is_instance_valid(a):
		return
	if died:
		a.net_die(at, yaw, dir, push, vel)
	else:
		a.net_hurt(zone, dir, pos)


## CLIENT: a citizen was hit by a car (0 knocked down / 1 killed / 2 stands up), exactly as the host decided it.
func net_car(nid: int, kind: int, at: Vector3, yaw: float, dir: Vector3, push: Vector3, launch: Vector3) -> void:
	var a: NpcActor = _puppets.get(nid) as NpcActor
	if a != null and is_instance_valid(a):
		a.net_car(kind, at, yaw, dir, push, launch)


func _exit_tree() -> void:
	_actors.clear()
	NpcWorld.clear()
	NpcWorld.clear_player()
