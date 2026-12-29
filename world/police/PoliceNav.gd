class_name PoliceNav
extends RefCounted
## Police section 5: routes over the street graph of TrafficLanes (the same streets the traffic uses), so cars and cops go AROUND the
## buildings along streets instead of in a straight line. All positions here are WORLD x/z (Vector2: x = world X, y = world Z).
##   route(from, to) -> waypoints along the street centre lines (from .. nodes .. to), empty when there is no street graph
##   nearest_edge(p) -> {a, b, t, point, dist}  closest street segment (point = projection, in world)
##   street_dist(p)  -> distance to the nearest street centre line minus its half width (<= 0: on the road)
##   follow(route, pos, lookahead, from_idx) -> {target, idx, left} pure-pursuit point on the route

const INF_COST: float = 1.0e12
const ROUTES_PER_FRAME: int = 1
static var _frame: int = -1
static var _used: int = 0


## Route budget: at most ROUTES_PER_FRAME searches in one physics frame (the others try again next time).
static func allow() -> bool:
	var f: int = Engine.get_physics_frames()
	if f != _frame:
		_frame = f
		_used = 0
	if _used >= ROUTES_PER_FRAME:
		return false
	_used += 1
	return true


static func node_w(i: int) -> Vector2:
	return TrafficLanes.to_world(TrafficLanes.node_pos(i))


static func nearest_edge(p: Vector2) -> Dictionary:
	var best := {"a": -1, "b": -1, "t": 0.0, "point": p, "dist": INF_COST}
	var ne: int = TrafficLanes.edge_count()
	for k in ne:
		var ends: Vector2i = TrafficLanes.edge_ends(k)
		var pa: Vector2 = node_w(ends.x)
		var pb: Vector2 = node_w(ends.y)
		var ab: Vector2 = pb - pa
		var l2: float = ab.length_squared()
		var t: float = 0.0 if l2 < 0.0001 else clampf((p - pa).dot(ab) / l2, 0.0, 1.0)
		var q: Vector2 = pa + ab * t
		var d: float = q.distance_to(p)
		if d < float(best["dist"]):
			best = {"a": ends.x, "b": ends.y, "t": t, "point": q, "dist": d}
	return best


## Distance to the nearest street minus its half width: <= 0 means p is on a road.
static func street_dist(p: Vector2) -> float:
	var e: Dictionary = nearest_edge(p)
	if int(e["a"]) < 0:
		return INF_COST
	return float(e["dist"]) - TrafficLanes.edge_width(int(e["a"]), int(e["b"])) * 0.5


## Shortest route over the street graph (Dijkstra, about 65 nodes). Both ends are first snapped to their nearest street segment.
static func route(from: Vector2, to: Vector2) -> PackedVector2Array:
	var out := PackedVector2Array()
	var n: int = TrafficLanes.node_count()
	if n <= 0 or TrafficLanes.edge_count() <= 0:
		return out
	var es: Dictionary = nearest_edge(from)
	var ee: Dictionary = nearest_edge(to)
	if int(es["a"]) < 0 or int(ee["a"]) < 0:
		return out
	var sa: int = int(es["a"])
	var sb: int = int(es["b"])
	var ea: int = int(ee["a"])
	var eb: int = int(ee["b"])
	var s_pt: Vector2 = es["point"]
	var e_pt: Vector2 = ee["point"]
	if sa == ea and sb == eb:   # the same street segment: straight along it
		out.append(from)
		out.append(s_pt)
		out.append(e_pt)
		out.append(to)
		return out
	var dist := PackedFloat32Array()
	dist.resize(n)
	dist.fill(INF_COST)
	var prev := PackedInt32Array()
	prev.resize(n)
	prev.fill(-1)
	var done := PackedByteArray()
	done.resize(n)
	dist[sa] = node_w(sa).distance_to(s_pt)
	dist[sb] = minf(dist[sb], node_w(sb).distance_to(s_pt))
	for _i in n:
		var u: int = -1
		var best: float = INF_COST
		for j in n:
			if done[j] == 0 and dist[j] < best:
				best = dist[j]
				u = j
		if u < 0:
			break
		done[u] = 1
		var pu: Vector2 = node_w(u)
		for nb in TrafficLanes.neighbours(u):
			var v: int = int(nb)
			if done[v] == 1:
				continue
			var nd: float = dist[u] + pu.distance_to(node_w(v))
			if nd < dist[v]:
				dist[v] = nd
				prev[v] = u
	var end_n: int = ea if dist[ea] + node_w(ea).distance_to(e_pt) <= dist[eb] + node_w(eb).distance_to(e_pt) else eb
	if dist[end_n] >= INF_COST:
		return out
	var chain: Array[int] = []
	var c: int = end_n
	var guard: int = 0
	while c >= 0 and guard <= n:   # guard: a broken prev chain must never spin forever (a frozen game is killed by Android after ~5 s)
		chain.push_front(c)
		c = prev[c]
		guard += 1
	out.append(from)
	out.append(s_pt)
	for ci in chain:
		out.append(node_w(ci))
	out.append(e_pt)
	out.append(to)
	return _clean(out)


## Drops points that are on top of each other and the tiny back-and-forth at the snapped ends.
static func _clean(r: PackedVector2Array) -> PackedVector2Array:
	var o := PackedVector2Array()
	for p in r:
		if o.is_empty() or o[o.size() - 1].distance_to(p) > 0.6:
			o.append(p)
	# the first node of the chain may lie behind the start (the start was snapped in the middle of a street): cut that spike
	if o.size() >= 4:
		var d1: Vector2 = o[1] - o[0]
		var d2: Vector2 = o[2] - o[1]
		if d1.dot(d2) < 0.0 and o[0].distance_to(o[2]) < o[1].distance_to(o[2]) * 0.9:
			o.remove_at(1)
	return o


## Pure pursuit: from the route point nearest to `pos` (searched from idx on, never backwards) walks `look` metres along the route.
## Returns {target: Vector2, idx: int (segment the car is on), left: float (route metres still ahead of pos)}.
static func follow(r: PackedVector2Array, pos: Vector2, look: float, from_idx: int = 0) -> Dictionary:
	if r.size() < 2:
		return {"target": pos, "idx": 0, "left": 0.0}
	var idx: int = clampi(from_idx, 0, r.size() - 2)
	var best_d: float = INF_COST
	var best_i: int = idx
	var best_t: float = 0.0
	for i in range(idx, mini(idx + 4, r.size() - 1)):
		var a: Vector2 = r[i]
		var ab: Vector2 = r[i + 1] - a
		var l2: float = ab.length_squared()
		var t: float = 0.0 if l2 < 0.0001 else clampf((pos - a).dot(ab) / l2, 0.0, 1.0)
		var d: float = (a + ab * t).distance_to(pos)
		if d < best_d:
			best_d = d
			best_i = i
			best_t = t
	var remain: float = look
	var cur: Vector2 = r[best_i] + (r[best_i + 1] - r[best_i]) * best_t
	var i2: int = best_i
	var left: float = cur.distance_to(r[best_i + 1])
	for j in range(best_i + 1, r.size() - 1):
		left += r[j].distance_to(r[j + 1])
	while i2 < r.size() - 1:
		var seg_end: Vector2 = r[i2 + 1]
		var sl: float = cur.distance_to(seg_end)
		if sl >= remain:
			cur = cur + (seg_end - cur).normalized() * remain
			return {"target": cur, "idx": best_i, "left": left}
		remain -= sl
		cur = seg_end
		i2 += 1
	return {"target": r[r.size() - 1], "idx": best_i, "left": left}


## Turn angle (rad, 0 = straight) of the route over the next `dist` metres from `pos`; used to slow cars before a corner.
static func turn_ahead(r: PackedVector2Array, idx: int, pos: Vector2, dist: float) -> float:
	if r.size() < 3:
		return 0.0
	var acc: float = 0.0
	var cur: Vector2 = pos
	var worst: float = 0.0
	for i in range(clampi(idx, 0, r.size() - 2), r.size() - 2):
		var nxt: Vector2 = r[i + 1]
		acc += cur.distance_to(nxt)
		if acc > dist:
			break
		var d1: Vector2 = (nxt - r[i]).normalized()
		var d2: Vector2 = (r[i + 2] - nxt).normalized()
		worst = maxf(worst, absf(d1.angle_to(d2)))
		cur = nxt
	return worst
