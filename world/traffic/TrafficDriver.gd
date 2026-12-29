class_name TrafficDriver
extends RefCounted
## Section 2 (car traffic): the AI of ONE traffic car. It only writes car.target_speed and car.steer_input (TrafficCar does the rest).
##  * Route: a polyline (world x/z) built from TrafficLanes: lane of the current street, connector through the crossing, next lane...
##    It is extended while less than PATH_EXTEND_M is left; at a crossing the next street is chosen at random (60 % straight on).
##  * Steering: pure pursuit on the route. Speed: cruise speed, limited by curves (lateral comfort), by the stop line of a junction,
##    and by whatever is ahead on the route (cars of the traffic, citizens, the player, the player's car).
##  * Junctions (3+ streets): the car stops at the stop line, waits STOP_DWELL, then asks TrafficManager.try_enter(): one car at a time
##    crosses (first come first served), only if the crossing box and the exit lane are free. The player/citizens in the box also block.
## Called by TrafficManager at think_interval (section 3 will raise it for far cars).

const BRAKE_COMFORT := 3.5      # m/s^2 used to plan stops
const MIN_GAP := 2.5            # m kept to the thing in front when standing
const HEADWAY := 1.2            # s of gap added per m/s of speed
const STOP_DWELL := 0.7         # s a car stands at the stop line before it may enter
const CAR_HALF_LEN := 2.3
const CAR_HALF_W := 1.0
const CHECK_RANGE := 45.0       # m ahead on the route that are checked for obstacles
const PATH_EXTEND_M := 50.0
const LAT_ACC_COMFORT := 3.5    # m/s^2 allowed in curves
const MIN_CURVE_SPEED := 3.5

var car: TrafficCar
var mgr: TrafficManager
var cruise: float = 12.0
var think_interval: float = 0.05
var think_acc: float = 0.0
var step_acc: float = 0.0       # time not yet simulated (far cars are stepped less often)
var pos2 := Vector2.ZERO        # world x/z of the car (written by the manager every frame)
var waiting_node: int = -1      # junction this car is queueing at (-1 = none)
var wait_start: float = 0.0
var hold_t: float = 0.0         # s this car has held the junction reservation
var stuck_t: float = 0.0        # s standing still
var ghost_t: float = 0.0        # > 0: gridlock breaker, traffic cars are ignored (it drives through the jam)

var _path := PackedVector2Array()
var _idx: int = 0               # the car is on the segment _path[_idx] -> _path[_idx + 1]
var _base: int = 0              # absolute index of _path[0] (the front of the route is trimmed away)
var _stops: Array = []          # {i abs index of the stop point, node, from, to, exit abs index, granted}
var _pending: Dictionary = {}   # the stop whose connector has not been appended yet
var _from: int = -1
var _to: int = -1
var _dwell: float = 0.0

# ---- section 3: a car blocked by something that does not move (honk, then U-turn in several moves or drive around it)
const HONK_AFTER := 3.0
const DECIDE_MIN := 9.0
const DECIDE_MAX := 14.0
const DETOUR_SPEED := 4.5
const DETOUR_MAX_S := 16.0
const UT_SEG_LEN := 4.2
const UT_SPEED := 1.8
var blocked_t: float = 0.0
var _pushed: bool = false
var _blocker_kind: int = 0          # 0 nothing | 1 queue / moving traffic (just wait) | 2 something that stands still (honk, then get away)
var _blocker_pos := Vector2.ZERO
var _honk_cd: float = 0.0
var _danger_seen: int = 0           # last NpcWorld danger event this driver evaluated
var _decide_at: float = 0.0
var _state: int = 0                 # 0 driving | 1 U-turn | 2 detour around the blocker
var _ignore_pos := Vector2.ZERO
var _off_cur: float = 0.0           # detour: lateral offset of the target point (m, + = left)
var _off_goal: float = 0.0
var _state_t: float = 0.0
var _ut_head: float = 0.0
var _ut_s: float = 1.0
var _ut_gear: int = -1              # -1 reverse, +1 forward
var _ut_seg: float = 0.0
var _ut_count: int = 0
var _ut_a: int = -1
var _ut_b: int = -1


## Starts on the lane a->b at world position `start` (x/z).
func begin(a: int, b: int, start: Vector2) -> void:
	_from = a
	_to = b
	var lane: PackedVector2Array = TrafficLanes.lane_points(a, b)
	_path = PackedVector2Array([start, TrafficLanes.to_world(lane[1])])
	_idx = 0
	_base = 0
	_stops.clear()
	_pending = {}
	waiting_node = -1
	wait_start = 0.0
	hold_t = 0.0
	stuck_t = 0.0
	_dwell = 0.0
	step_acc = 0.0
	think_acc = 0.0
	blocked_t = 0.0
	_state = 0
	_off_cur = 0.0
	_honk_cd = 0.0
	car.reversing = false
	pos2 = start
	_register_stop(b, a)
	_extend()


func _register_stop(node: int, from_node: int) -> void:
	if TrafficLanes.is_junction(node):
		_pending = {"i": _base + _path.size() - 1, "node": node, "from": from_node, "to": -1, "exit": -1, "granted": false}
		_stops.append(_pending)
	else:
		_pending = {}


## Section 1 (smart junctions): the pending / granted stop of this car at a junction node ({} if none).
func stop_for_node(node: int) -> Dictionary:
	for st in _stops:
		if int(st["node"]) == node:
			return st
	return {}


## The part of the route that crosses the junction of stop `st` (stop line -> exit of the crossing). Empty = not known yet.
func crossing_path(st: Dictionary) -> PackedVector2Array:
	if st.is_empty() or int(st["exit"]) < 0:
		return PackedVector2Array()
	var a: int = maxi(int(st["i"]) - _base, 0)
	var b: int = mini(int(st["exit"]) - _base + 1, _path.size() - 1)
	if b <= a:
		return PackedVector2Array()
	return _path.slice(a, b + 1)


## Distance (m) from the car to its own route (0 on the route). Big = the car has left its lane.
func route_error() -> float:
	if _path.size() < 2:
		return 0.0
	var p: Vector2 = pos2
	var best: float = INF
	for k in range(maxi(_idx - 1, 0), mini(_idx + 2, _path.size() - 1)):
		var a: Vector2 = _path[k]
		var ab: Vector2 = _path[k + 1] - a
		var l2: float = ab.length_squared()
		var t: float = 0.0 if l2 < 0.0001 else clampf((p - a).dot(ab) / l2, 0.0, 1.0)
		best = minf(best, (a + ab * t).distance_to(p))
	return best


func _remaining() -> float:
	var d: float = 0.0
	for k in range(_idx, _path.size() - 1):
		d += _path[k].distance_to(_path[k + 1])
	if _idx < _path.size() - 1:   # minus what the car has already driven on the current segment (a long street was never extended in time)
		var a: Vector2 = _path[_idx]
		var ab: Vector2 = _path[_idx + 1] - a
		var l2: float = ab.length_squared()
		if l2 > 0.0001:
			d -= clampf((pos2 - a).dot(ab) / l2, 0.0, 1.0) * sqrt(l2)
	return d


const ORBIT_M: float = 35.0   # m: the distance round the player the traffic tries to keep


func _extend() -> void:
	var guard: int = 0
	while _remaining() < PATH_EXTEND_M and guard < 6:
		guard += 1
		var c: int = _choose_next(_from, _to)
		var con: PackedVector2Array = TrafficLanes.connector(_from, _to, c, 6)
		for k in range(1, con.size()):
			_path.append(TrafficLanes.to_world(con[k]))
		if not _pending.is_empty():
			_pending["to"] = c
			_pending["exit"] = _base + _path.size() - 1
		var lane: PackedVector2Array = TrafficLanes.lane_points(_to, c)
		_path.append(TrafficLanes.to_world(lane[1]))
		_from = _to
		_to = c
		_register_stop(_to, _from)


func _choose_next(from_n: int, at: int) -> int:
	var opts: Array = TrafficLanes.next_nodes(from_n, at)
	if opts.size() == 1:
		return int(opts[0])
	# far from every player: take the road that stays closest to a ring round him, so the cars keep circling nearby
	if mgr != null and mgr._min_dist(TrafficLanes.to_world(TrafficLanes.node_pos(at))) > ORBIT_M and randf() < 0.85:
		var pick: int = int(opts[0])
		var score: float = INF
		for o in opts:
			var k: float = absf(mgr._min_dist(TrafficLanes.to_world(TrafficLanes.node_pos(int(o)))) - ORBIT_M)
			if k < score:
				score = k
				pick = int(o)
		return pick
	var d_in: Vector2 = (TrafficLanes.node_pos(at) - TrafficLanes.node_pos(from_n)).normalized()
	var straight: int = -1
	var best: float = 0.9
	for o in opts:
		var d: Vector2 = (TrafficLanes.node_pos(int(o)) - TrafficLanes.node_pos(at)).normalized()
		if d.dot(d_in) > best:
			best = d.dot(d_in)
			straight = int(o)
	if straight >= 0 and randf() < 0.6:
		return straight
	return int(opts[randi() % opts.size()])


func _advance(pos: Vector2) -> void:
	while _idx < _path.size() - 2:
		var a: Vector2 = _path[_idx]
		var ab: Vector2 = _path[_idx + 1] - a
		if (pos - a).dot(ab) >= ab.length_squared():
			_idx += 1
		else:
			break
	if _idx > 6:
		var n: int = _idx - 1
		_path = _path.slice(n)
		_base += n
		_idx -= n


## The route point `dist` metres ahead of the car's projection on the route.
func _lookahead(pos: Vector2, dist: float) -> Vector2:
	var a: Vector2 = _path[_idx]
	var ab: Vector2 = _path[_idx + 1] - a
	var t: float = clampf((pos - a).dot(ab) / maxf(ab.length_squared(), 0.0001), 0.0, 1.0)
	var p: Vector2 = a + ab * t
	var rem: float = dist
	var i: int = _idx + 1
	while i < _path.size():
		var b: Vector2 = _path[i]
		var seg: float = p.distance_to(b)
		if seg >= rem and seg > 0.0001:
			return p + (b - p) * (rem / seg)
		rem -= seg
		p = b
		i += 1
	return p


## Route distance from the car to the route point with absolute index abs_i (negative = already passed).
func _dist_to_abs(pos: Vector2, abs_i: int) -> float:
	var local: int = abs_i - _base
	if local <= _idx:
		return -pos.distance_to(_path[maxi(local, 0)])
	var d: float = pos.distance_to(_path[_idx + 1])
	for k in range(_idx + 1, local):
		d += _path[k].distance_to(_path[k + 1])
	return d


## Route distance to the first place where the route passes within `thr` of point p (INF = never within max_s).
func _corridor_s(p: Vector2, thr: float, max_s: float, pos: Vector2) -> float:
	var s: float = 0.0
	var a: Vector2 = pos
	var i: int = _idx + 1
	while i < _path.size() and s <= max_s:
		var b: Vector2 = _path[i]
		var ab: Vector2 = b - a
		var l2: float = ab.length_squared()
		var t: float = 0.0 if l2 < 0.0001 else clampf((p - a).dot(ab) / l2, 0.0, 1.0)
		if (a + ab * t).distance_squared_to(p) < thr * thr:
			return s + sqrt(l2) * t
		s += sqrt(l2)
		a = b
		i += 1
	return INF


func _curve_speed(alpha: float, chord: float) -> float:
	var s: float = absf(sin(alpha))
	if s < 0.05:
		return INF
	return maxf(sqrt(LAT_ACC_COMFORT * chord / (2.0 * s)), MIN_CURVE_SPEED)


var _sig_hold: float = 0.0

## Indicator: on while the route 8 - 24 m ahead turns away from the car's heading by more than ~22 degrees (junction turns, sharp bends),
## kept 1.2 s after the turn so it does not flicker. U-turns / detours flash the side they move to.
func _update_signal(dt: float, alpha: float, dist: float) -> void:
	_sig_hold = maxf(_sig_hold - dt, 0.0)
	if car.turn_signal == 2 and blocked_t > 0.5:
		return
	if dist > 3.0 and absf(alpha) > 0.38 and car.speed > 0.8:
		car.turn_signal = 1 if alpha > 0.0 else -1
		_sig_hold = 1.2
	elif _sig_hold <= 0.0:
		car.turn_signal = 0


func think(dt: float) -> void:
	var p3: Vector3 = car.pos
	var pos := Vector2(p3.x, p3.z)
	pos2 = pos
	if car.wrecked or car.driver_killed:  # rolled over / the driver was shot dead: stays where it lies, others honk / drive around it
		car.target_speed = 0.0
		stuck_t += dt
		blocked_t = 0.0
		_pushed = true
		return
	if car.push_active():                 # shoved by the player's car: waits until it stops sliding
		car.target_speed = 0.0
		_pushed = true
		stuck_t = 0.0
		return
	if _pushed:
		_pushed = false
		_resume_after_push(pos)
	_advance(pos)
	_extend()
	var h: float = car.heading
	var fwd := Vector2(-sin(h), -cos(h))
	var left := Vector2(-cos(h), sin(h))
	var spd: float = car.speed
	_honk_cd = maxf(_honk_cd - dt, 0.0)
	ghost_t = maxf(ghost_t - dt, 0.0)
	if _state == 1:
		car.turn_signal = 1
		_think_uturn(dt, pos, fwd)
		return
	if _state == 2:
		car.turn_signal = 1
		_think_detour(dt, pos, fwd, left)
		return

	# ---- steering: pure pursuit
	var look: float = clampf(spd * 0.7 + 3.5, 4.0, 12.0)
	var v1: Vector2 = _lookahead(pos, look) - pos
	var chord1: float = maxf(v1.length(), 0.5)
	var alpha1: float = atan2(v1.dot(left), v1.dot(fwd))
	var delta: float = atan(2.0 * car.wheelbase * sin(alpha1) / chord1)
	car.steer_input = clampf(delta / TrafficCar.MAX_STEER, -1.0, 1.0)

	# ---- speed: cruise, curves, junction stop line, obstacles ahead
	_hear_danger(pos)
	car.panic_t = maxf(car.panic_t - dt, 0.0)
	var vt: float = minf(cruise, car.max_speed * 0.8)
	if car.panic_t > 0.0:   # scared: faster than cruise (obstacle / stop line / curve limits below still apply) and honking
		vt = minf(cruise * 1.4, car.max_speed * 0.95)
		if _honk_cd <= 0.0:
			car.honk()
			_honk_cd = 1.5
	vt = minf(vt, _curve_speed(alpha1, chord1))
	var v2: Vector2 = _lookahead(pos, clampf(spd * 1.5 + 6.0, 8.0, 24.0)) - pos
	vt = minf(vt, _curve_speed(atan2(v2.dot(left), v2.dot(fwd)), maxf(v2.length(), 1.0)))
	_update_signal(dt, atan2(v2.dot(left), v2.dot(fwd)), v2.length())
	var sl: float = _stop_limit(pos, dt)
	var ol: float = _obstacle_limit(pos, fwd)
	vt = minf(vt, sl)
	vt = minf(vt, ol)
	vt = _avoid(pos, fwd, left, vt)
	car.target_speed = maxf(vt, 0.0)
	_track_blocked(dt, spd, sl, ol, pos, fwd, left)
	if blocked_t > 2.0 and _blocker_kind == 2:
		car.turn_signal = 2   # hazard lights: stuck behind something that does not move

	if spd < 0.3:
		stuck_t += dt
	else:
		stuck_t = 0.0


## Gunshots / explosions near the car (NpcWorld.report_danger, the same events the citizens hear): the driver gets scared, floors it and honks, like a
## car that was shot at. Close ones scare more than far ones; every car evaluates each event once.
func _hear_danger(pos: Vector2) -> void:
	var seq: int = NpcWorld.danger_seq
	if seq == _danger_seen:
		return
	_danger_seen = seq
	var d: float = pos.distance_to(Vector2(NpcWorld.danger_pos.x, NpcWorld.danger_pos.z))
	var radius: float = NpcWorld.danger_radius * 0.8
	if d > radius:
		return
	if d > radius * 0.5 and randf() > 0.5:
		return                           # a far shot is not always noticed
	car.panic_t = maxf(car.panic_t, lerpf(6.0, 3.0, clampf(d / maxf(radius, 1.0), 0.0, 1.0)))


## Predicts collisions with players / player cars (closest approach in the next 2.5 s): brakes, swerves to the free side, gets out of
## the way of a car coming fast from behind, honks. Returns the new speed target (steer_input is nudged here).
func _avoid(pos: Vector2, fwd: Vector2, left: Vector2, vt: float) -> float:
	car._scan_threats()
	var my_v: Vector2 = fwd * car.speed
	for t in TrafficCar._threats:
		var tp: Vector3 = t[0]
		var tv3: Vector3 = t[1]
		var tv := Vector2(tv3.x, tv3.z)
		if tv.length_squared() < 16.0:
			continue   # slow / standing things are handled by the obstacle logic
		var rel: Vector2 = Vector2(tp.x, tp.z) - pos
		var rv: Vector2 = tv - my_v
		if rel.length_squared() > 2500.0 or rv.length_squared() < 4.0:
			continue
		var tc: float = -rel.dot(rv) / rv.length_squared()
		if tc <= 0.05 or tc > 2.5:
			continue
		var miss: Vector2 = rel + rv * tc
		if miss.length() > 3.0:
			continue
		var away: float = -1.0 if miss.dot(left) > 0.0 else 1.0   # +1 = swerve left
		if not _side_free(pos, fwd, left, away):
			away = 0.0
		if _honk_cd <= 0.0:
			car.honk()
			_honk_cd = 3.0
		var along: float = rel.dot(fwd)
		car.steer_input = clampf(car.steer_input + away * clampf(1.3 - tc * 0.4, 0.3, 1.0), -1.0, 1.0)
		if along < -1.0 and tv.dot(fwd) > car.speed:
			vt = maxf(vt, minf(car.speed + 4.0, car.max_speed)) if vt > 2.0 else vt   # rammed from behind: speed up and move over
		elif tc < 1.6 or absf(rel.dot(left)) > 2.0:
			vt = 0.0
	return vt


func _side_free(pos: Vector2, fwd: Vector2, left: Vector2, side: float) -> bool:
	for d in mgr.drivers:
		var o: TrafficDriver = d as TrafficDriver
		if o == self:
			continue
		var r: Vector2 = o.pos2 - pos
		var lat: float = r.dot(left) * side
		if lat > 0.8 and lat < 4.5 and r.dot(fwd) > -5.0 and r.dot(fwd) < 9.0:
			return false
	return true


## Speed limit from the first junction stop line that was not yet granted (and bookkeeping of the junction reservation).
func _stop_limit(pos: Vector2, dt: float) -> float:
	var limit: float = INF
	var i: int = 0
	while i < _stops.size():
		var st: Dictionary = _stops[i]
		var node: int = st["node"]
		if st["granted"]:
			if int(st["exit"]) >= 0 and int(st["exit"]) - _base <= _idx:   # the car left the crossing
				mgr.release(node, self)
				_stops.remove_at(i)
				continue
			i += 1
			continue
		var s: float = _dist_to_abs(pos, int(st["i"]))
		if s < -1.5:                                  # drove over the line without a grant (e.g. spawned there)
			st["granted"] = true
			mgr.claim(node, self)
			i += 1
			continue
		limit = sqrt(2.0 * BRAKE_COMFORT * maxf(s - 0.2, 0.0))
		if s < 12.0 and waiting_node != node:
			waiting_node = node
			wait_start = mgr.time
		if s < 1.5 and car.speed < 0.4:
			_dwell += dt
			if _dwell >= STOP_DWELL and mgr.try_enter(st, self):
				st["granted"] = true
				waiting_node = -1
				_dwell = 0.0
				limit = INF
		elif s >= 1.5:
			_dwell = 0.0
		break                                          # only the first ungranted stop matters
	return limit


## Speed limit from the nearest thing on the route ahead: car following with a time gap, stopping for pedestrians / the player.
func _obstacle_limit(pos: Vector2, fwd: Vector2) -> float:
	var best_gap: float = INF
	var best_v: float = 0.0
	var bk: int = 0
	var bp := Vector2.ZERO
	var r2: float = CHECK_RANGE * CHECK_RANGE
	for d in mgr.drivers:
		var o: TrafficDriver = d as TrafficDriver
		if o == self:
			continue
		var rel: Vector2 = o.pos2 - pos
		if rel.length_squared() > r2 or rel.dot(fwd) < -0.5:
			continue
		if ghost_t > 0.0 or (_state == 2 and o.pos2.distance_to(_ignore_pos) < 2.2):
			continue
		var dh: float = o.car.heading - car.heading
		var ext_lat: float = absf(sin(dh)) * CAR_HALF_LEN + absf(cos(dh)) * CAR_HALF_W
		var ext_along: float = absf(cos(dh)) * CAR_HALF_LEN + absf(sin(dh)) * CAR_HALF_W
		var s: float = _corridor_s(o.pos2, CAR_HALF_W + ext_lat + 0.2, CHECK_RANGE, pos)
		if s == INF:
			continue
		var gap: float = s - CAR_HALF_LEN - ext_along
		if gap < best_gap:
			best_gap = gap
			best_v = maxf(o.car.speed * cos(dh), 0.0)
			bk = 2 if (o.car.speed < 0.3 and o.stuck_t > 2.0 and o.blocked_t <= 0.5 and o.waiting_node == -1 and o._state == 0) else 1
			bp = o.pos2
	for k in NpcWorld.obs_pos.size():
		var p: Vector2 = NpcWorld.obs_pos[k]
		var rel2: Vector2 = p - pos
		if rel2.length_squared() > r2 or rel2.dot(fwd) < -0.5:
			continue
		if _state == 2 and p.distance_to(_ignore_pos) < 2.2:
			continue
		var rad: float = NpcWorld.obs_rad[k]
		var s2: float = _corridor_s(p, CAR_HALF_W + rad + 0.4, CHECK_RANGE, pos)
		if s2 == INF:
			continue
		var gap2: float = s2 - CAR_HALF_LEN - rad
		if gap2 < best_gap:
			best_gap = gap2
			best_v = 0.0
			bk = 2
			bp = p
	_blocker_kind = bk
	_blocker_pos = bp
	if best_gap == INF:
		return INF
	var desired: float = MIN_GAP + HEADWAY * car.speed
	var v_stop: float = sqrt(best_v * best_v + 2.0 * BRAKE_COMFORT * maxf(best_gap - MIN_GAP, 0.0))
	var v_follow: float = best_v + (best_gap - desired) * 0.6
	return maxf(minf(v_stop, v_follow), 0.0)


# ---------------------------------------------------------------- section 3: blocked by something that does not move

## Counts how long the car has been standing because of an obstacle (not a stop line). Something standing still gets honked at
## after HONK_AFTER s; after a random 9 - 14 s the driver either drives around it (when the oncoming lane is free) or turns round.
func _track_blocked(dt: float, spd: float, sl: float, ol: float, pos: Vector2, fwd: Vector2, left: Vector2) -> void:
	if spd < 0.3 and ol < 0.25 and sl > 1.0 and _blocker_kind > 0:
		blocked_t += dt
	else:
		blocked_t = maxf(blocked_t - dt * 2.0, 0.0)
		_decide_at = 0.0
		return
	if _blocker_kind != 2:
		return
	if blocked_t > HONK_AFTER and _honk_cd <= 0.0:
		car.honk()
		_honk_cd = randf_range(3.5, 6.0)
	if _decide_at <= 0.0:
		_decide_at = randf_range(DECIDE_MIN, DECIDE_MAX)
	if blocked_t > _decide_at:
		_decide_at = 0.0
		var opp: Dictionary = _opposite_lane(pos, fwd, left)
		if opp.is_empty():
			blocked_t = HONK_AFTER
			return
		if randf() < 0.5 and _detour_free(pos, fwd, left, opp):
			_begin_detour(opp)
		else:
			_begin_uturn(pos, opp)


## The nearest lane of the opposite direction beside the car: {a, b, side (+1 left / -1 right), lat (m), head}. {} = none.
func _opposite_lane(pos: Vector2, fwd: Vector2, left: Vector2) -> Dictionary:
	var best: Dictionary = {}
	var best_d: float = 14.0
	for k in TrafficLanes.edge_count():
		var ends: Vector2i = TrafficLanes.edge_ends(k)
		for rev in 2:
			var a: int = ends.x if rev == 0 else ends.y
			var b: int = ends.y if rev == 0 else ends.x
			var lane: PackedVector2Array = TrafficLanes.lane_points(a, b)
			var w0: Vector2 = TrafficLanes.to_world(lane[0])
			var w1: Vector2 = TrafficLanes.to_world(lane[1])
			var len: float = w0.distance_to(w1)
			if len < 1.0:
				continue
			var dir: Vector2 = (w1 - w0) / len
			if dir.dot(fwd) > -0.8:
				continue
			var t: float = clampf((pos - w0).dot(dir), 0.0, len)
			var q: Vector2 = w0 + dir * t
			var dist: float = pos.distance_to(q)
			if dist < best_d:
				best_d = dist
				best = {"a": a, "b": b, "side": 1.0 if (q - pos).dot(left) >= 0.0 else -1.0, "lat": clampf(dist, 2.5, 6.0), "head": atan2(-dir.x, -dir.y)}
	return best


## Anything coming towards us in the oncoming lane within 45 m, or a citizen standing there?
func _detour_free(pos: Vector2, fwd: Vector2, left: Vector2, opp: Dictionary) -> bool:
	var off: float = float(opp["side"]) * float(opp["lat"])
	for d in mgr.drivers:
		var o: TrafficDriver = d as TrafficDriver
		if o == self:
			continue
		var rel: Vector2 = o.pos2 - pos
		var ahead: float = rel.dot(fwd)
		if ahead > -3.0 and ahead < 45.0 and absf(rel.dot(left) - off) < 3.0 and o.car.speed > 0.5:
			return false
	for k in NpcWorld.obs_pos.size():
		var rel2: Vector2 = NpcWorld.obs_pos[k] - pos
		var ahead2: float = rel2.dot(fwd)
		if ahead2 > 0.0 and ahead2 < 16.0 and absf(rel2.dot(left) - off) < 2.0 + NpcWorld.obs_rad[k] and NpcWorld.obs_pos[k].distance_to(_blocker_pos) > 2.2:
			return false
	return true


func _begin_detour(opp: Dictionary) -> void:
	_state = 2
	_state_t = 0.0
	_ignore_pos = _blocker_pos
	_off_cur = 0.0
	_off_goal = float(opp["side"]) * float(opp["lat"])


func _think_detour(dt: float, pos: Vector2, fwd: Vector2, left: Vector2) -> void:
	_advance(pos)
	_extend()
	_state_t += dt
	var along: float = (_ignore_pos - pos).dot(fwd)          # > 0: the blocker is still ahead
	var passed: bool = along < -(CAR_HALF_LEN + 2.5)
	var target: float = 0.0 if passed else _off_goal
	_off_cur = move_toward(_off_cur, target, 1.6 * dt)
	var look: float = clampf(car.speed * 0.7 + 3.5, 4.0, 10.0)
	var tp: Vector2 = _lookahead(pos, look) + left * _off_cur
	var v1: Vector2 = tp - pos
	var chord: float = maxf(v1.length(), 0.5)
	var alpha: float = atan2(v1.dot(left), v1.dot(fwd))
	car.steer_input = clampf(atan(2.0 * car.wheelbase * sin(alpha) / chord) / TrafficCar.MAX_STEER, -1.0, 1.0)
	var vt: float = minf(DETOUR_SPEED, _curve_speed(alpha, chord))
	vt = minf(vt, _stop_limit(pos, dt))
	vt = minf(vt, _obstacle_limit(pos, fwd))
	# oncoming traffic / citizens in the lane we are borrowing
	if not passed:
		for d in mgr.drivers:
			var o: TrafficDriver = d as TrafficDriver
			if o == self or o.pos2.distance_to(_ignore_pos) < 2.2:
				continue
			var rel: Vector2 = o.pos2 - pos
			var ahead: float = rel.dot(fwd)
			if ahead > 0.0 and ahead < 30.0 and absf(rel.dot(left) - _off_cur) < 2.6:
				vt = minf(vt, sqrt(2.0 * BRAKE_COMFORT * maxf(ahead - 6.0, 0.0)))
		for k in NpcWorld.obs_pos.size():
			var p: Vector2 = NpcWorld.obs_pos[k]
			if p.distance_to(_ignore_pos) < 2.2:
				continue
			var rel2: Vector2 = p - pos
			var ahead2: float = rel2.dot(fwd)
			if ahead2 > 0.0 and ahead2 < 12.0 and absf(rel2.dot(left) - _off_cur) < 1.8 + NpcWorld.obs_rad[k]:
				vt = minf(vt, sqrt(2.0 * BRAKE_COMFORT * maxf(ahead2 - 2.0 - NpcWorld.obs_rad[k], 0.0)))
	car.target_speed = maxf(vt, 0.0)
	if car.speed < 0.3 and not passed:
		stuck_t += dt
	else:
		stuck_t = 0.0
	if (passed and absf(_off_cur) < 0.2) or _state_t > DETOUR_MAX_S or (stuck_t > 6.0 and not passed):
		_state = 0
		blocked_t = 0.0
		_off_cur = 0.0


## U-turn in several moves: reverse with the wheels turned, drive forward with them turned the other way, ... until the car faces
## the opposite lane (a real 3-point turn), then it follows that lane. Every move stops when something is in the way.
func _begin_uturn(pos: Vector2, opp: Dictionary) -> void:
	_state = 1
	_state_t = 0.0
	_ut_a = int(opp["a"])
	_ut_b = int(opp["b"])
	_ut_head = float(opp["head"])
	_ut_s = float(opp["side"])
	_ut_seg = 0.0
	_ut_count = 0
	var h: float = car.heading
	var f := Vector2(-sin(h), -cos(h))
	_ut_gear = -1 if not _dir_blocked(pos, -f, 3.4) else 1


func _dir_blocked(pos: Vector2, dirv: Vector2, dist: float) -> bool:
	var perp := Vector2(-dirv.y, dirv.x)
	for d in mgr.drivers:
		var o: TrafficDriver = d as TrafficDriver
		if o == self:
			continue
		var rel: Vector2 = o.pos2 - pos
		var ahead: float = rel.dot(dirv)
		if ahead > 0.0 and ahead < dist + CAR_HALF_LEN and absf(rel.dot(perp)) < 2.3:
			return true
	for k in NpcWorld.obs_pos.size():
		var rel2: Vector2 = NpcWorld.obs_pos[k] - pos
		var ahead2: float = rel2.dot(dirv)
		if ahead2 > 0.0 and ahead2 < dist + 1.0 and absf(rel2.dot(perp)) < 1.5 + NpcWorld.obs_rad[k]:
			return true
	return false


func _think_uturn(dt: float, pos: Vector2, fwd: Vector2) -> void:
	_state_t += dt
	var rem: float = fposmod((_ut_head - car.heading) * _ut_s, TAU)       # rotation still to do in the turning direction
	var aligned: bool = rem < 0.3 or rem > TAU - 0.3
	var want_rev: bool = _ut_gear < 0
	if aligned and not car.reversing:
		_finish_uturn(pos)
		return
	if aligned and car.reversing:
		_ut_gear = 1                                                      # straighten out: change to forward, then finish
		want_rev = false
	if car.reversing != want_rev:                                         # stand still, then change gear
		car.target_speed = 0.0
		if car.speed < 0.05:
			car.reversing = want_rev
			_ut_seg = 0.0
		return
	car.steer_input = (-_ut_s if want_rev else _ut_s)                     # reversing turns the nose the same way with opposite lock
	car.target_speed = UT_SPEED
	_ut_seg += car.speed * dt
	var dirv: Vector2 = -fwd if want_rev else fwd
	if _ut_seg > UT_SEG_LEN or _dir_blocked(pos, dirv, 2.4):
		_ut_gear = -_ut_gear
		_ut_seg = 0.0
		_ut_count += 1
		car.target_speed = 0.0
		if _dir_blocked(pos, -dirv, 2.4) and _ut_count > 1:
			_abort_uturn()
			return
	if _ut_count > 9 or _state_t > 40.0:
		_abort_uturn()


func _finish_uturn(pos: Vector2) -> void:
	car.reversing = false
	mgr._release_all(self)
	begin(_ut_a, _ut_b, pos)           # resets the state, follows the opposite lane from here


func _abort_uturn() -> void:
	car.reversing = false
	car.target_speed = 0.0
	_state = 0
	blocked_t = HONK_AFTER             # keeps honking, decides again later


# ---------------------------------------------------------------- section 4: after being shoved

## The car stopped sliding: it joins the nearest lane that points roughly the way it faces (it may have been turned by the hit).
func _resume_after_push(pos: Vector2) -> void:
	var h: float = car.heading
	var f := Vector2(-sin(h), -cos(h))
	var best_a: int = -1
	var best_b: int = -1
	var best_score: float = 1.0e9
	for k in TrafficLanes.edge_count():
		var ends: Vector2i = TrafficLanes.edge_ends(k)
		for rev in 2:
			var a: int = ends.x if rev == 0 else ends.y
			var b: int = ends.y if rev == 0 else ends.x
			var lane: PackedVector2Array = TrafficLanes.lane_points(a, b)
			var w0: Vector2 = TrafficLanes.to_world(lane[0])
			var w1: Vector2 = TrafficLanes.to_world(lane[1])
			var len: float = w0.distance_to(w1)
			if len < 1.0:
				continue
			var dir: Vector2 = (w1 - w0) / len
			var al: float = dir.dot(f)
			if al < 0.3:
				continue
			var q: Vector2 = w0 + dir * clampf((pos - w0).dot(dir), 0.0, len)
			var score: float = pos.distance_to(q) + (1.0 - al) * 6.0
			if score < best_score:
				best_score = score
				best_a = a
				best_b = b
	mgr._release_all(self)
	_state = 0
	blocked_t = 0.0
	if best_a < 0 or best_score > 18.0:
		stuck_t = 100.0                    # lost: the manager puts it somewhere else
		return
	begin(best_a, best_b, pos)
