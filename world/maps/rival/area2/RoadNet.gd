extends RefCounted
## Turns the loose street lines of a plan ("roads": [width, points, type]) into a connected network:
## dead ends are extended to the next street (never through a building or off the land), short tails past a junction are cut,
## junctions closer than MERGE become one, and every node knows its arms. Pure maths: same plan = same network on every phone.
## Used by CityStreets.gd (meshes, markings, street furniture).

const CELL := 64.0
const TRIM := 30.0       # a tail shorter than this past the last junction is cut off
const REACH := 140.0     # how far a dead end may be extended to meet a street
const MERGE := 17.0      # junction points closer than this become one node
const LINK := 150.0      # longest street added to close a dead end
const CORNER_LINK := 280.0

var nodes: Array[Vector2] = []
var arms: Array = []     # per node: indices into edges
var edges: Array = []    # {"a": node, "b": node, "pts": PackedVector2Array (a..b), "w": float, "t": int}

var _lines: Array = []   # {"pts": PackedVector2Array, "w": float, "t": int}
var _grid := {}          # cell -> [[line, segment]]
var _blocks := {}        # cell -> [[centre, ux, half_u, half_v]]
var _lands: Array = []


func build(roads: Array, buildings: Array, lands: Array) -> void:
	for r in roads:
		var pts := PackedVector2Array()
		for p in r[1]:
			pts.append(Vector2(p[0], p[1]))
		if pts.size() > 1:
			_lines.append({"pts": pts, "w": float(r[0]), "t": int(r[2])})
	for e in buildings:
		var c := Vector2(e[0], e[1])
		var b := [c, Vector2.from_angle(deg_to_rad(float(e[7]))), float(e[2]) * 0.5, float(e[3]) * 0.5]
		var k := Vector2i((c / CELL).floor())
		if not _blocks.has(k):
			_blocks[k] = []
		_blocks[k].append(b)
	for poly in lands:
		var v := PackedVector2Array()
		for p in poly:
			v.append(Vector2(p[0], p[1]))
		_lands.append(v)
	for i in _lines.size():
		_index(i)
	for pass_ in 2:          # a second pass: an extended street is a new target for the others
		for i in _lines.size():
			_fix_end(i, false)
			_fix_end(i, true)
	_graph()
	if _link_dead_ends():       # close the comb teeth: neighbouring dead ends get a connecting street
		_regraph()
	for pass_ in 2:             # what is still closed: an L-shaped street around the block
		if _link_corners():
			_regraph()
	_drop_islands()


## Streets that do not reach the rest of the network are not drawn.
func _drop_islands() -> void:
	var group := PackedInt32Array()
	group.resize(nodes.size())
	group.fill(-1)
	var sizes := {}
	for n in nodes.size():
		if group[n] >= 0 or arms[n].is_empty():
			continue
		var todo := [n]
		group[n] = n
		sizes[n] = 0
		while not todo.is_empty():
			var m: int = todo.pop_back()
			sizes[n] += 1
			for e in arms[m]:
				var o: int = edges[e]["b"] if edges[e]["a"] == m else edges[e]["a"]
				if group[o] < 0:
					group[o] = n
					todo.append(o)
	var kept := edges.filter(func(e): return int(sizes[group[e["a"]]]) >= 12)
	if kept.size() == edges.size():
		return
	edges = kept
	for n in nodes.size():
		arms[n] = []
	for e in edges.size():
		arms[edges[e]["a"]].append(e)
		arms[edges[e]["b"]].append(e)


func _regraph() -> void:
	nodes.clear()
	arms.clear()
	edges.clear()
	_graph()


## Two dead ends that cannot see each other: straight on from one, turn once, into the other (or into any street).
func _link_corners() -> bool:
	var ends := []
	for n in nodes.size():
		if arms[n].size() == 1:
			ends.append([n, -direction(arms[n][0], n)])
	var done := {}
	var added := false
	for a in ends:
		if done.has(a[0]):
			continue
		var p := nodes[a[0]]
		var best := CORNER_LINK
		var path := PackedVector2Array()
		var other := -1
		for b in ends:
			if b[0] == a[0] or done.has(b[0]):
				continue
			var q := nodes[b[0]]
			if p.distance_to(q) >= best:
				continue
			for lead: Array in [a, b]:       # which end goes straight first
				var from := p if lead == a else q
				var to := q if lead == a else p
				var dir: Vector2 = lead[1]
				var t := (to - from).dot(dir)
				if t < MERGE:
					continue
				var c := from + dir * t
				var l1 := from.distance_to(c)
				var l2 := c.distance_to(to)
				if l2 < MERGE * 2.0 or l1 + l2 >= best:
					continue
				if _clear(from, dir, l1, 11.0) and _clear(c, (to - c) / l2, l2, 11.0) and not _crosses(from, c) and not _crosses(c, to):
					best = l1 + l2
					path = PackedVector2Array([from, c, to])
					other = b[0]
		for turn: float in [PI * 0.25, -PI * 0.25, PI * 0.5, -PI * 0.5, 0.0]:   # or any street ahead
			var dir: Vector2 = (a[1] as Vector2).rotated(turn)
			var x: Variant = _first_hit(p, dir, minf(best, LINK))
			if x == null:
				continue
			var l := p.distance_to(x)
			if l < best and l >= MERGE * 2.0 and _clear(p, dir, l, 11.0):
				best = l
				path = PackedVector2Array([p, x])
				other = -1
		if not path.is_empty():
			done[a[0]] = true
			if other >= 0:
				done[other] = true
			_lines.append({"pts": path, "w": 11.0, "t": 0})
			_index(_lines.size() - 1)
			added = true
	return added


# ───────────── dead ends ─────────────
func _index(i: int) -> void:
	var pts: PackedVector2Array = _lines[i]["pts"]
	for s in pts.size() - 1:
		for k in _cells(pts[s], pts[s + 1], 2.0):
			if not _grid.has(k):
				_grid[k] = []
			if not _grid[k].has([i, s]):
				_grid[k].append([i, s])


func _cells(a: Vector2, b: Vector2, grow: float) -> Array:
	var out := []
	var box := Rect2(a, Vector2.ZERO).expand(b).grow(grow)
	for x in range(floori(box.position.x / CELL), floori(box.end.x / CELL) + 1):
		for y in range(floori(box.position.y / CELL), floori(box.end.y / CELL) + 1):
			out.append(Vector2i(x, y))
	return out


func _near(a: Vector2, b: Vector2, grow: float) -> Array:
	var seen := {}
	for k in _cells(a, b, grow):
		for it in _grid.get(k, []):
			seen[it] = true
	return seen.keys()


## Distances along p -> p + d * len where another street is met.
func _hits(line: int, p: Vector2, d: Vector2, length: float) -> Array:
	var out := []
	var q := p + d * length
	for it in _near(p, q, 2.0):
		if it[0] == line:
			continue
		var pts: PackedVector2Array = _lines[it[0]]["pts"]
		var a := pts[it[1]]
		var b := pts[it[1] + 1]
		if absf((b - a).normalized().cross(d)) < 0.3:
			continue
		var x: Variant = Geometry2D.segment_intersects_segment(p - d * 0.6, q, a, b)
		if x != null:
			out.append(((x as Vector2) - p).dot(d))
	return out


func _blocked(p: Vector2, margin: float) -> bool:
	var k := Vector2i((p / CELL).floor())
	for x in range(-1, 2):
		for y in range(-1, 2):
			for b in _blocks.get(k + Vector2i(x, y), []):
				var r: Vector2 = p - b[0]
				var ux: Vector2 = b[1]
				if absf(r.dot(ux)) < b[2] + margin and absf(r.dot(ux.orthogonal())) < b[3] + margin:
					return true
	return false


func _on_land(p: Vector2) -> bool:
	if _lands.is_empty():
		return true
	for v in _lands:
		if Geometry2D.is_point_in_polygon(p, v):
			return true
	return false


func _clear(p: Vector2, d: Vector2, length: float, w: float) -> bool:
	var side := d.orthogonal() * w * 0.5
	var s := 2.0
	while s < length:
		var m := p + d * s
		if not _on_land(m) or _blocked(m, 0.3) or _blocked(m + side, 0.3) or _blocked(m - side, 0.3):
			return false
		s += 4.0
	return true


func _fix_end(i: int, at_start: bool) -> void:
	var pts: PackedVector2Array = _lines[i]["pts"]
	var n := pts.size()
	var end := pts[0] if at_start else pts[n - 1]
	var prev := pts[1] if at_start else pts[n - 2]
	var length := end.distance_to(prev)
	if length < 0.5:
		return
	var out := (end - prev) / length
	# already on a junction
	if not _hits(i, end - out * 1.0, out, 3.0).is_empty():
		return
	# a short tail past the last junction of the last segment: cut it
	var back := 1.0e9
	for h in _hits(i, end, -out, minf(TRIM, length - 1.0)):
		back = minf(back, h)
	if back <= TRIM:
		pts[0 if at_start else n - 1] = end - out * back
		_lines[i]["pts"] = pts
		return
	# otherwise run on to the next street
	var fwd := 1.0e9
	for h in _hits(i, end, out, REACH):
		if h > 0.0:
			fwd = minf(fwd, h)
	if fwd <= REACH and _clear(end, out, fwd, _lines[i]["w"]):
		pts[0 if at_start else n - 1] = end + out * fwd
		_lines[i]["pts"] = pts
		_index(i)


## A dead end reaches sideways / forwards for the nearest other street or dead end (never through a building or another street).
func _link_dead_ends() -> bool:
	var ends := []
	for n in nodes.size():
		if arms[n].size() == 1:
			ends.append([n, -direction(arms[n][0], n), arms[n][0]])
	var done := {}
	var added := false
	for a in ends:
		if done.has(a[0]):
			continue
		var p := nodes[a[0]]
		var best := LINK
		var target := Vector2.ZERO
		var other := -1
		for b in ends:
			if b[0] == a[0] or done.has(b[0]):
				continue
			var v: Vector2 = nodes[b[0]] - p
			var l := v.length()
			if l >= best or l < MERGE or v.dot(a[1]) < -0.15 * l or (-v).dot(b[1]) < -0.15 * l:
				continue
			if _clear(p, v / l, l, 11.0) and not _crosses(p, nodes[b[0]]):
				best = l
				target = nodes[b[0]]
				other = b[0]
		for dir in [a[1], a[1].rotated(PI * 0.5), a[1].rotated(-PI * 0.5)]:   # straight on, then left / right
			var x: Variant = _first_hit(p, dir, best)
			if x != null and p.distance_to(x) < best and p.distance_to(x) >= MERGE * 2.0 and _clear(p, dir, p.distance_to(x), 11.0):
				best = p.distance_to(x)
				target = x
				other = -1
		if best < LINK:
			done[a[0]] = true
			if other >= 0:
				done[other] = true
			_lines.append({"pts": PackedVector2Array([p, target]), "w": 11.0, "t": 0})
			_index(_lines.size() - 1)
			added = true
	return added


func _first_hit(p: Vector2, d: Vector2, length: float) -> Variant:
	var q := p + d * (length + 0.5)
	var best: Variant = null
	for it in _near(p, q, 2.0):
		var pts: PackedVector2Array = _lines[it[0]]["pts"]
		var x: Variant = Geometry2D.segment_intersects_segment(p + d * 3.0, q, pts[it[1]], pts[it[1] + 1])
		if x != null and absf((pts[it[1] + 1] - pts[it[1]]).normalized().cross(d)) > 0.5:
			if best == null or p.distance_to(x) < p.distance_to(best):
				best = x
	return best


## Would the link a-b cross a street on the way?
func _crosses(a: Vector2, b: Vector2) -> bool:
	var d := (b - a).normalized()
	for it in _near(a, b, 2.0):
		var pts: PackedVector2Array = _lines[it[0]]["pts"]
		if Geometry2D.segment_intersects_segment(a + d * 3.0, b - d * 3.0, pts[it[1]], pts[it[1] + 1]) != null:
			return true
	return false


# ───────────── graph ─────────────
func _graph() -> void:
	var cuts: Array = []       # per line: [[param (segment + t), point id]]
	var points: Array[Vector2] = []
	for i in _lines.size():
		var pts: PackedVector2Array = _lines[i]["pts"]
		var list := []
		for s in [0, pts.size() - 1]:
			list.append([float(s), points.size()])
			points.append(pts[s])
		cuts.append(list)
	for i in _lines.size():
		var pi: PackedVector2Array = _lines[i]["pts"]
		for s in pi.size() - 1:
			var a := pi[s]
			var b := pi[s + 1]
			var la := a.distance_to(b)
			if la < 0.1:
				continue
			var da := (b - a) / la
			for it in _near(a, b, 2.0):
				var j: int = it[0]
				if j <= i:
					continue
				var pj: PackedVector2Array = _lines[j]["pts"]
				var c := pj[it[1]]
				var d := pj[it[1] + 1]
				var lc := c.distance_to(d)
				if lc < 0.1 or absf(da.cross((d - c) / lc)) < 0.25:
					continue
				var x: Variant = Geometry2D.segment_intersects_segment(a - da * 0.8, b + da * 0.8, c - (d - c) / lc * 0.8, d + (d - c) / lc * 0.8)
				if x == null:
					continue
				var id := points.size()
				points.append(x)
				cuts[i].append([s + clampf(((x as Vector2) - a).dot(da) / la, 0.0, 1.0), id])
				cuts[j].append([int(it[1]) + clampf(((x as Vector2) - c).dot(d - c) / (lc * lc), 0.0, 1.0), id])
	# merge the points that are almost on each other into one node
	var node_of := PackedInt32Array()
	node_of.resize(points.size())
	var sums: Array[Vector2] = []
	var counts := PackedInt32Array()
	var seeds: Array[Vector2] = []
	var near := {}
	var order := range(_lines.size() * 2, points.size())
	order.append_array(range(_lines.size() * 2))
	for id in order:           # real crossings first, then the line ends
		var p := points[id]
		var k := Vector2i((p / MERGE).floor())
		var found := -1
		var best := MERGE
		for x in range(-1, 2):
			for y in range(-1, 2):
				for c in near.get(k + Vector2i(x, y), []):
					var dist := seeds[c].distance_to(p)
					if dist < best:
						best = dist
						found = c
		if found < 0:
			found = seeds.size()
			seeds.append(p)
			sums.append(Vector2.ZERO)
			counts.append(0)
			if not near.has(k):
				near[k] = []
			near[k].append(found)
		node_of[id] = found
		sums[found] += p
		counts[found] += 1
	for c in seeds.size():
		nodes.append(sums[c] / counts[c])
		arms.append([])
	var pair := {}             # node pair -> edge (two streets side by side become one)
	for i in _lines.size():
		var pts: PackedVector2Array = _lines[i]["pts"]
		var list: Array = cuts[i]
		list.sort_custom(func(a, b): return a[0] < b[0])
		for c in list.size() - 1:
			var u: int = node_of[list[c][1]]
			var v: int = node_of[list[c + 1][1]]
			if u == v:
				continue
			var key := Vector2i(mini(u, v), maxi(u, v))
			if pair.has(key):
				var old: Dictionary = edges[pair[key]]
				old["w"] = maxf(old["w"], _lines[i]["w"])
				old["t"] = maxi(old["t"], _lines[i]["t"])
				continue
			var path := PackedVector2Array([nodes[u]])
			for s in range(floori(list[c][0]) + 1, ceili(list[c + 1][0])):
				if pts[s].distance_to(nodes[u]) > 4.0 and pts[s].distance_to(nodes[v]) > 4.0:
					path.append(pts[s])
			path.append(nodes[v])
			pair[key] = edges.size()
			edges.append({"a": u, "b": v, "pts": path, "w": _lines[i]["w"], "t": _lines[i]["t"]})
	for e in edges.size():
		arms[edges[e]["a"]].append(e)
		arms[edges[e]["b"]].append(e)
	_prune()


## Short loose stubs, and the second of two streets that leave a node in almost the same direction, are removed.
func _prune() -> void:
	var dead := {}
	for e in edges.size():          # merging junctions may have pushed a street into a building: drop it
		if _through_building(e):
			dead[e] = true
	var degree := PackedInt32Array()
	degree.resize(nodes.size())
	for e in edges.size():
		if not dead.has(e):
			degree[edges[e]["a"]] += 1
			degree[edges[e]["b"]] += 1
	for n in nodes.size():
		var list: Array = arms[n]
		for i in list.size():
			for j in range(i + 1, list.size()):
				var a: int = list[i]
				var b: int = list[j]
				var along := direction(a, n).dot(direction(b, n))
				if dead.has(a) or dead.has(b) or along < 0.77:     # arms less than 40 degrees apart: thin wedges
					continue
				var drop := a if length(a) > length(b) else b     # the longer one crosses the block askew
				var u: int = edges[drop]["a"]
				var v: int = edges[drop]["b"]
				# nearly the same direction: always; a sharper wedge: only when both ends stay connected
				if length(drop) < 220.0 and (along > 0.93 or (degree[u] >= 3 and degree[v] >= 3)):
					dead[drop] = true
					degree[u] -= 1
					degree[v] -= 1
	var again := true
	while again:
		again = false
		for e in edges.size():
			if dead.has(e):
				continue
			for end in [edges[e]["a"], edges[e]["b"]]:
				var live := 0
				for x in arms[end]:
					if not dead.has(x):
						live += 1
				if live == 1 and length(e) < TRIM:
					dead[e] = true
					again = true
					break
	var kept := []
	for e in edges.size():
		if not dead.has(e):
			kept.append(edges[e])
	edges = kept
	for n in nodes.size():
		arms[n] = []
	for e in edges.size():
		arms[edges[e]["a"]].append(e)
		arms[edges[e]["b"]].append(e)


func _through_building(e: int) -> bool:
	var pts: PackedVector2Array = edges[e]["pts"]
	var h := float(edges[e]["w"]) * 0.5 - 0.6
	for i in pts.size() - 1:
		var a := pts[i]
		var d := pts[i + 1] - a
		var l := d.length()
		if l < 2.0:
			continue
		var u := d / l
		var box := Rect2(a, Vector2.ZERO).expand(pts[i + 1]).grow(CELL)
		for x in range(floori(box.position.x / CELL), floori(box.end.x / CELL) + 1):
			for y in range(floori(box.position.y / CELL), floori(box.end.y / CELL) + 1):
				for bl in _blocks.get(Vector2i(x, y), []):
					var r: Vector2 = bl[0] - a
					var ux: Vector2 = bl[1]
					var rad: float = bl[2] + bl[3]
					if absf(r.cross(u)) > h + rad or r.dot(u) < -rad or r.dot(u) > l + rad:
						continue          # far from this street: the cheap test rejects almost every building
					var s := 1.0
					while s < l - 1.0:
						for k in [-1.0, 0.0, 1.0]:
							var m: Vector2 = a + u * s + u.orthogonal() * h * k - bl[0]
							if absf(m.dot(ux)) < bl[2] and absf(m.dot(ux.orthogonal())) < bl[3]:
								return true
						s += 3.0
	return false


func length(e: int) -> float:
	var pts: PackedVector2Array = edges[e]["pts"]
	var l := 0.0
	for i in pts.size() - 1:
		l += pts[i].distance_to(pts[i + 1])
	return l


## Unit vector leaving node n along edge e.
func direction(e: int, n: int) -> Vector2:
	var pts: PackedVector2Array = edges[e]["pts"]
	return (pts[1] - pts[0]).normalized() if edges[e]["a"] == n else (pts[pts.size() - 2] - pts[pts.size() - 1]).normalized()
