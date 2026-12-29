extends RefCounted
## Smart spawn / respawn choice. The map (world/Map.tscn) has 4 Marker3D nodes in the group "spawn_point" (node "SpawnPoints").
## Every marker has  metadata/yaw  = the direction the player faces after the spawn (same convention as the camera yaw).
##
## Rules (pick):
##  1. A point is UNSAFE when a living remote player is closer than SAFE_RADIUS, or a car stands on it (CAR_RADIUS).
##  2. After a death: the SAFE point that is FARTHEST from the place where the player died (island map: markers with meta "random_respawn" -> a random safe point, any city, never the same twice in a row).
##  3. Start of a map (no death place): a random SAFE point (a different one each time, never the same one twice in a row).
##  4. If every point is unsafe: the point whose nearest enemy is the farthest away.
## Markers that live inside a preview SubViewport (map cards in the main menu) are ignored.


const SAFE_RADIUS: float = 40.0
const CAR_RADIUS: float = 5.0
const FPS_FREE_RADIUS: float = 2.5   # FPS map: a square is taken when a living player stands this close

static var _last_index: int = -1


## Returns {"pos": Vector3, "yaw": float}, or an empty Dictionary when the map has no spawn points.
## death_pos: world position of the death, or null when there was no death (map start).
static func pick(tree: SceneTree, death_pos: Variant = null) -> Dictionary:
	var pts: Array = []
	for n in tree.get_nodes_in_group("spawn_point"):
		var m := n as Node3D
		if m == null or not m.is_inside_tree() or m.get_viewport() is SubViewport:
			continue
		pts.append(m)
	if pts.is_empty():
		return {}
	if false:   # FPS team map: fixed red squares, one player per square (side by side), never the same square as someone alive
		return _pick_fps(tree, pts)
	var enemies: Array = []
	for n in tree.get_nodes_in_group("remote_player"):
		var p := n as Node3D
		if p != null and p.is_inside_tree() and not bool(p.get("puppet_dead")):
			enemies.append(p.global_position)
	var cars: Array = []
	for n in tree.get_nodes_in_group("cars"):
		var c := n as Node3D
		if c != null and c.is_inside_tree():
			cars.append(c.global_position)
	var info: Array = []   # per point: [marker, d_enemy, d_death, safe]
	for m in pts:
		var pos: Vector3 = (m as Node3D).global_position
		var d_enemy: float = INF
		for e in enemies:
			d_enemy = minf(d_enemy, _flat(pos, e))
		var blocked: bool = false
		for c in cars:
			if _flat(pos, c) < CAR_RADIUS:
				blocked = true
		var d_death: float = _flat(pos, death_pos) if death_pos is Vector3 else 0.0
		info.append([m, d_enemy, d_death, d_enemy >= SAFE_RADIUS and not blocked])
	var safe: Array = info.filter(func(r): return r[3])
	var chosen: Array
	if not safe.is_empty():
		if death_pos is Vector3 and not bool((safe[0][0] as Node3D).get_meta("random_respawn", false)):
			chosen = safe[0]
			for r in safe:
				if r[2] > chosen[2]:
					chosen = r
		else:
			var pool: Array = safe.filter(func(r): return pts.find(r[0]) != _last_index)
			if pool.is_empty():
				pool = safe
			chosen = pool[randi() % pool.size()]
	else:
		chosen = info[0]
		for r in info:
			if r[1] > chosen[1]:
				chosen = r
	var marker: Node3D = chosen[0]
	_last_index = pts.find(marker)
	return {"pos": marker.global_position, "yaw": float(marker.get_meta("yaw", 0.0))}


## FPS team map: the fixed square of a player of team ("red" / "blue") with order slot (0..3) inside his team.
## Markers named RedSpawn* / BlueSpawn* are used for their team (sorted by name). A team without its own markers
## (the map has only RedSpawn1..10 for now): red takes the squares from the left end of the row, blue from the right end.
static func pick_team(tree: SceneTree, team: String, slot: int) -> Dictionary:
	var all: Array = []
	var own: Array = []
	var prefix: String = "blue" if team == "blue" else "red"
	for n in tree.get_nodes_in_group("spawn_point"):
		var m := n as Node3D
		if m == null or not m.is_inside_tree() or m.get_viewport() is SubViewport:
			continue
		all.append(m)
		if String(m.name).to_lower().begins_with(prefix):
			own.append(m)
	if all.is_empty():
		return {}
	var list: Array
	if not own.is_empty():
		own.sort_custom(func(a, b): return String(a.name).naturalnocasecmp_to(String(b.name)) < 0)
		list = own
	else:
		all.sort_custom(func(a, b): return (a as Node3D).global_position.x < (b as Node3D).global_position.x)
		if team == "blue":
			all.reverse()
		list = all
	var marker: Node3D = list[posmod(slot, list.size())]
	return {"pos": marker.global_position, "yaw": float(marker.get_meta("yaw", 0.0))}


## FPS team map: a random FREE square (nobody alive within FPS_FREE_RADIUS), a different one than last time when possible.
static func _pick_fps(tree: SceneTree, pts: Array) -> Dictionary:
	var taken: Array = []
	for n in tree.get_nodes_in_group("remote_player"):
		var p := n as Node3D
		if p != null and p.is_inside_tree() and not bool(p.get("puppet_dead")):
			taken.append(p.global_position)
	var free: Array = []
	for m in pts:
		var ok: bool = true
		for t in taken:
			if _flat((m as Node3D).global_position, t) < FPS_FREE_RADIUS:
				ok = false
				break
		if ok:
			free.append(m)
	if free.is_empty():
		free = pts
	var pool: Array = free.filter(func(m): return pts.find(m) != _last_index)
	if pool.is_empty():
		pool = free
	var marker: Node3D = pool[randi() % pool.size()]
	_last_index = pts.find(marker)
	return {"pos": marker.global_position, "yaw": float(marker.get_meta("yaw", 0.0))}


static func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


## Middle of all the spawn points of the map (world position), or null when there are none: the cinematic looks at it.
static func center(tree: SceneTree) -> Variant:
	var sum := Vector3.ZERO
	var n: int = 0
	for m in tree.get_nodes_in_group("spawn_point"):
		var p := m as Node3D
		if p == null or not p.is_inside_tree() or p.get_viewport() is SubViewport:
			continue
		sum += p.global_position
		n += 1
	if n == 0:
		return null
	return sum / float(n)
