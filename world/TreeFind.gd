extends RefCounted
## Whole-tree node lookup WITH A CACHE (hit and miss).
## `root.find_child(name, true, false)` walks EVERY node of the game (tens of thousands on the city map): called every second by
## a car / ambience / HUD that does not find its node (e.g. no WeatherController on a map) it became a periodic CPU spike
## (the frame-time "20 -> 60 -> back" jumps). Here a found node is returned from the cache; a MISS is remembered for `ttl_ms`
## so the tree is walked at most once per ttl instead of at every call.

static var _c: Dictionary = {}   # node name -> [node or null, retry_at_msec]


static func find(tree: SceneTree, node_name: String, ttl_ms: int = 5000) -> Node:
	if tree == null:
		return null
	var now: int = Time.get_ticks_msec()
	var e: Array = _c.get(node_name, [])
	if not e.is_empty():
		var o: Variant = e[0]
		if is_instance_valid(o):
			if (o as Node).is_inside_tree():
				return o as Node
		elif now < int(e[1]):
			return null
	var f: Node = tree.root.find_child(node_name, true, false)
	_c[node_name] = [f, 0 if f != null else now + ttl_ms]
	return f
