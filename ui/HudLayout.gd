extends RefCounted
## Layout helper for the airplane touch HUD (AirplaneHud.gd).
## NOTE: rewritten from the call sites in AirplaneHud.gd (the original file was not in the uploads): same three functions, same arguments.

## Safe area of the screen in viewport pixels (notch / rounded corners); the whole viewport when the device reports nothing usable.
static func safe_rect(vp: Viewport) -> Rect2:
	var vr: Rect2 = vp.get_visible_rect()
	var win: Vector2i = DisplayServer.window_get_size()
	var sa: Rect2i = DisplayServer.get_display_safe_area()
	if win.x <= 0 or win.y <= 0 or sa.size.x <= 0 or sa.size.y <= 0:
		return vr
	var sc := Vector2(vr.size.x / float(win.x), vr.size.y / float(win.y))
	var off: Vector2i = DisplayServer.window_get_position()
	var r := Rect2(Vector2(sa.position - off) * sc, Vector2(sa.size) * sc).intersection(vr)
	if r.size.x < vr.size.x * 0.5 or r.size.y < vr.size.y * 0.5:
		return vr
	return r


## Screen rects (Rect2) the airplane HUD must stay clear of. Nodes opt in: add them to the group "touch_hud_rects" and give them hud_rects() -> Array.
## Nothing registers today, so this returns [] (the normal touch HUD is normally hidden while flying).
static func touch_hud_rects(tree: SceneTree) -> Array:
	var out: Array = []
	for n in tree.get_nodes_in_group("touch_hud_rects"):
		if n.has_method("hud_rects"):
			for r in n.hud_rects():
				if r is Rect2:
					out.append(r)
	return out


## rects: id -> Rect2 (edited in place). order: ids, highest priority first (a rect never moves for one that comes later).
## Every rect is kept inside area, kept gap pixels away from the avoid rects and from the rects placed before it.
static func resolve(rects: Dictionary, order: Array, area: Rect2, gap: float, avoid: Array) -> void:
	var placed: Array = []
	for id in order:
		if not rects.has(id):
			continue
		var r: Rect2 = _clamp(rects[id], area)
		for _pass in 8:
			var moved := false
			var obstacles: Array = avoid.duplicate()
			obstacles.append_array(placed)
			for o in obstacles:
				if not (o is Rect2):
					continue
				var ob: Rect2 = (o as Rect2).grow(gap)
				if not r.intersects(ob):
					continue
				r.position += _push_out(r, ob, area)
				r = _clamp(r, area)
				moved = true
			if not moved:
				break
		rects[id] = r
		placed.append(r)


static func _clamp(r: Rect2, area: Rect2) -> Rect2:
	var p := r.position
	p.x = clampf(p.x, area.position.x, maxf(area.position.x, area.end.x - r.size.x))
	p.y = clampf(p.y, area.position.y, maxf(area.position.y, area.end.y - r.size.y))
	return Rect2(p, r.size)


## Smallest shift that takes r out of ob, preferring shifts that keep r inside area.
static func _push_out(r: Rect2, ob: Rect2, area: Rect2) -> Vector2:
	var cands: Array = [Vector2(ob.position.x - r.end.x, 0.0), Vector2(ob.end.x - r.position.x, 0.0), Vector2(0.0, ob.position.y - r.end.y), Vector2(0.0, ob.end.y - r.position.y)]
	var best := Vector2.ZERO
	var best_cost := INF
	for c in cands:
		var v: Vector2 = c
		var cost: float = v.length()
		if not area.encloses(Rect2(r.position + v, r.size)):
			cost += 100000.0
		if cost < best_cost:
			best_cost = cost
			best = v
	return best
