extends "res://world/npc/actor/NpcReactions.gd"


func _probe_dist(dir: float, ahead: float, th: Vector2) -> float:
	var smp: Array = NpcPathData.sample(_route, _s + dir * ahead)
	return NpcPathData.to_world(smp[0]).distance_to(th)


## Direction along the route that leads away from the threat (14 m and 40 m ahead are compared; the current direction gets a 1.5 m bonus).
## If both directions lead closer / are blocked (dead end) it looks for another route first (_flee_try_hop); only after several failed
## attempts in a row does the citizen give up and surrender.
func _flee_pick_dir(try_hop: bool = false) -> void:
	var th: Vector2 = _threat_now()
	var length: float = float(_route["length"])
	var closed: bool = bool(_route["closed"])
	var cur: float = Vector2(global_position.x, global_position.z).distance_to(th)
	var best_dir: float = 0.0
	var best_score: float = -INF
	var best_dist: float = 0.0
	for dir in [1.0, -1.0]:
		var remain: float = INF
		if not closed:
			remain = (length - _s) if dir > 0.0 else _s
		if remain < 3.0:
			continue
		var d_near: float = _probe_dist(dir, minf(remain, 14.0), th)
		var d_far: float = _probe_dist(dir, minf(remain, 40.0), th)
		var score: float = d_near + 0.5 * d_far + (1.5 if dir == _dir else 0.0)
		if score > best_score:
			best_score = score
			best_dir = dir
			best_dist = d_near
	var cornered: bool = best_dir == 0.0 or best_dist < cur - 2.0
	if cornered or try_hop:
		if _flee_try_hop(th):
			return
	if cornered:
		_flee_corner_n += 1
		if best_dir == 0.0 or _flee_corner_n >= 4:
			_flee_corner_n = 0
			_start_surrender()              # nowhere to go at all
			return
	else:
		_flee_corner_n = 0
	if best_dir != 0.0 and best_dir != _dir:
		_dir = best_dir
		_turn_cd = TURN_COOLDOWN


## Looks for a point on ANOTHER route within HOP_RADIUS that is farther from the threat and visible (no wall in between); runs there in a
## straight line (steering around cars / people, see _hop_move) and continues on that route.
func _flee_try_hop(th: Vector2) -> bool:
	if _hop_cd > 0.0 or not is_inside_tree():
		return false
	var me := Vector2(global_position.x, global_position.z)
	var cur: float = me.distance_to(th)
	var radius: float = HOP_RADIUS * (1.0 + 0.8 * float(mini(_hop_fail, 3)))
	var cands: Array = []
	for i in NpcPathData.count():
		if i == _route_index:
			continue
		var b: Rect2 = NpcPathData.bounds(i)
		if not Rect2(b.position + NpcPathData.world_offset, b.size).grow(radius).has_point(me):
			continue
		var r: Dictionary = NpcPathData.smooth_route(i)
		var rlen: float = float(r["length"])
		var s: float = 0.0
		while s <= rlen:
			var p: Vector2 = NpcPathData.to_world(NpcPathData.sample(r, s)[0])
			var dm: float = me.distance_to(p)
			if dm >= 1.5 and dm <= radius:
				var gain: float = p.distance_to(th) - cur
				if gain >= HOP_MIN_GAIN:
					cands.append([gain - dm * 0.5 + _rng.randf_range(0.0, 4.0), i, s, p])
			s += 4.0
	if cands.is_empty():
		_hop_cd = 1.5
		_hop_fail += 1
		return false
	cands.sort_custom(func(x: Array, y: Array) -> bool: return float(x[0]) > float(y[0]))
	var space := get_world_3d().direct_space_state
	for k in mini(cands.size(), 14):
		var c: Array = cands[k]
		var p2: Vector2 = c[3]
		var q := PhysicsRayQueryParameters3D.create(Vector3(me.x, global_position.y + 0.9, me.y), Vector3(p2.x, global_position.y + 0.9, p2.y))
		q.collision_mask = 1
		if not space.intersect_ray(q).is_empty():
			continue                         # a wall is in the way
		_hop_active = true
		_hop_to = p2
		_hop_route = int(c[1])
		_hop_s = float(c[2])
		_hop_t = 0.0
		_hop_limit = me.distance_to(p2) / 2.0 + 4.0
		_hop_fail = 0
		return true
	_hop_cd = 1.5
	_hop_fail += 1
	return false


## One step of the straight run to the other route: steers around cars / people in front, slows down right behind them.
func _hop_move(delta: float) -> void:
	_hop_t += delta
	if _hit_stun > 0.0:
		_hit_stun -= delta
		speed = move_toward(speed, 1.2, BRAKE * delta)   # staggers on, does not freeze
	var me := Vector2(global_position.x, global_position.z)
	var to: Vector2 = _hop_to - me
	var dist: float = to.length()
	if dist < 0.7 or _hop_t > _hop_limit:
		_hop_join(true)
		return
	var dir: Vector2 = to / dist
	var right := Vector2(-dir.y, dir.x)
	var steer: Vector2 = dir
	var slow: float = 1.0
	for k in NpcWorld.obs_pos.size():
		if NpcWorld.obs_id[k] == npc_id:
			continue
		var rel: Vector2 = NpcWorld.obs_pos[k] - me
		var r_o: float = NpcWorld.obs_rad[k]
		var ahead: float = rel.dot(dir)
		if ahead < 0.0 or ahead > 4.0 + r_o:
			continue
		var lat: float = rel.dot(right)
		if absf(lat) >= r_o + BODY_RADIUS + 0.35:
			continue
		var side: float = -1.0 if lat > 0.0 else 1.0
		steer += right * side * (1.0 - ahead / (4.0 + r_o)) * 2.0
		if ahead - r_o < 1.2:
			slow = minf(slow, 0.25)
	steer = steer.normalized()
	var goal: float = (WALK_SPEED * _speed_factor if _hop_walk else _flee_speed(RUN_SPEED_WOMEN if female else RUN_SPEED_MEN)) * slow
	if _limp_t > 0.0:
		goal *= LIMP_FACTOR
	speed = move_toward(speed, goal, (BRAKE if goal < speed else ACCEL * 1.5) * delta)
	var np: Vector2 = me + steer * minf(speed * delta, dist)
	var next := Vector3(np.x, NpcPathData.ground_at(np.x, np.y), np.y)
	if _build_blocks(next):
		speed = 0.0
		_hop_t = _hop_limit + 1.0   # give up this run
		return
	global_position = next
	rotation.y = lerp_angle(rotation.y, atan2(steer.x, steer.y), 1.0 - exp(-TURN_RATE * 1.5 * delta))


## Something moved the body off its walking line (a knock, a push...): it walks back to the nearest line instead of being snapped onto it.
func _check_displaced() -> void:
	if _applied_pos == Vector3.INF or _knocked or _dead:
		return
	var dx: float = global_position.x - _applied_pos.x
	var dz: float = global_position.z - _applied_pos.z
	if dx * dx + dz * dz > 0.64:
		_return_to_route()


## Finds the nearest point of ANY walking line (its own line is preferred) and walks there at a normal pace.
func _return_to_route() -> void:
	var me := Vector2(global_position.x, global_position.z)
	var local: Vector2 = me - NpcPathData.world_offset
	var best_i: int = _route_index
	var best_s: float = _s
	var best_d: float = INF
	for i in NpcPathData.count():
		var b: Rect2 = NpcPathData.bounds(i)
		if not b.grow(30.0).has_point(local):
			continue
		var r: Dictionary = NpcPathData.smooth_route(i)
		var rlen: float = float(r["length"])
		var s: float = 0.0
		while s <= rlen:
			var p: Vector2 = NpcPathData.sample(r, s)[0]
			var d: float = p.distance_to(local) + (0.0 if i == _route_index else 2.0)
			if d < best_d:
				best_d = d
				best_i = i
				best_s = s
			s += 1.0
	_applied_pos = global_position
	var target: Vector2 = NpcPathData.to_world(NpcPathData.sample(NpcPathData.smooth_route(best_i), best_s)[0])
	_hop_route = best_i
	_hop_s = best_s
	if best_d == INF or me.distance_to(target) < 0.6:
		_hop_join(false)
		return
	_hop_active = true
	_hop_walk = true
	_hop_to = target
	_hop_t = 0.0
	_hop_limit = me.distance_to(target) / 0.8 + 6.0
	gait = Gait.WALK


## Arrived (or gave up): joins the nearest point of the new route and picks the direction away from the threat.
func _hop_join(pick: bool) -> void:
	_hop_active = false
	_hop_walk = false
	_applied_pos = global_position
	if _react == React.FLEE:
		gait = Gait.RUN
	_hop_cd = 3.0
	var r: Dictionary = NpcPathData.smooth_route(_hop_route)
	var local: Vector2 = Vector2(global_position.x, global_position.z) - NpcPathData.world_offset
	var best_s: float = _hop_s
	var best_d: float = INF
	var rlen: float = float(r["length"])
	var s: float = 0.0
	while s <= rlen:
		var p: Vector2 = NpcPathData.sample(r, s)[0]
		var d2: float = p.distance_squared_to(local)
		if d2 < best_d:
			best_d = d2
			best_s = s
		s += 1.0
	_set_route(_hop_route, best_s)
	_lane_cur = 0.0
	_off = Vector2.ZERO
	_detour_t = 0.0
	_block_t = 0.0
	if pick and _react == React.FLEE:
		_flee_pick_dir(false)
