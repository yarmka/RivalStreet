extends Node3D
## Background crowd: 100-250 walkers that cost almost nothing (ONE MultiMesh draw, no skeletons, no physics, no AI).
## They walk the same sidewalk routes as the real citizens (NpcPathData) but only as a picture: you cannot touch or shoot them, they dissolve when
## you come closer than ~10 m (the 14 real citizens of NpcManager are the ones you meet) and thin out at night.
## How it stays cheap: the walk itself runs in world/npc/crowd.gdshader. The CPU writes one straight segment per walker and only touches it again
## when the walker has arrived at the end of that segment (a few events per second for the whole crowd, 60 walkers checked per frame).
## Local only: nothing is sent over the network, every player sees his own crowd. Created / removed by NpcManager.
## Real citizens (2026-12-15): every walker is still a cheap data record, but the ones within ~26 m of the player are handed to a REAL NpcActor
## (CrowdPromoter.gd: skeleton, animation, AI, hit zones) that takes over the walker's route, position and direction, and are taken back when they are
## far away again. A bullet that touches a far walker (bullet_test, called by Bullet.gd) turns that walker into a real citizen on the spot and the
## bullet hits its normal hit zones, so it flinches / flees / dies as a ragdoll exactly like the 14 citizens. A walker that died is gone for a while and
## comes back out of sight (never in view, never closer than RESPAWN_MIN_DIST).

const SHADER: Shader = preload("res://world/npc/crowd.gdshader")
const CityGlobals = preload("res://world/city2/CityGlobals.gd")
const GS = preload("res://ui/GameSettings.gd")
const COUNT_NORMAL: int = 220
const COUNT_WEAK: int = 90          # weak GPUs (GameSettings.is_weak_gpu)
const SPEED_MIN: float = 0.9
const SPEED_MAX: float = 1.7
const LATERAL: float = 0.7          # m: each walker keeps his own line across the sidewalk
const MIN_ROUTE: float = 25.0
const SEG_MIN: float = 2.5          # m: route points closer than this are merged (fewer segment changes)
const PER_FRAME: int = 60
const SHOW_BOXES: bool = false      # the box people are never drawn any more: whoever the player can see is a REAL citizen (CrowdPromoter), whoever he cannot see is frozen data
const VIEW_TICK: float = 0.2
const NEAR_ALWAYS: float = 2.0      # m: a walker this close to the player is never frozen

var _mm: MultiMesh
var _mat: ShaderMaterial
var _t: float = 0.0
var _n: int = 0
var _routes: Array = []             # [PackedVector2Array points (CityRoot space), closed]
var _cum: PackedFloat32Array = PackedFloat32Array()   # running route length, to pick routes by length
var _rt := PackedInt32Array()
var _pk := PackedInt32Array()       # index of the point the walker is walking to
var _dr := PackedInt32Array()       # +1 / -1
var _sp := PackedFloat32Array()
var _lt := PackedFloat32Array()
var _p1 := PackedVector2Array()     # end of the current segment (CityRoot space)
var _t_end := PackedFloat32Array()
var _cursor: int = 0
var _rng := RandomNumberGenerator.new()

const CELL: float = 8.0               # m: cell of the coarse grid used by the bullet test
const HIT_RADIUS: float = 0.34        # m: a bullet closer than this to a walker's axis hits him
const HIT_HEIGHT: float = 1.85
const GRID_TICK: float = 0.25
const WAIT_TICK: float = 1.0
const RESPAWN_MIN_DIST: float = 70.0
const RESPAWN_TRIES: int = 14
const HIDDEN_POS := Vector3(0.0, -1000.0, 0.0)

static var _inst: Node = null         # the live crowd (found through the group once, then cached)

var promoter: Node = null             # CrowdPromoter (set by NpcManager)
var _route_src: Array[int] = []       # NpcPathData index of every crowd route (the real citizens use that index)
var _w0 := PackedVector2Array()       # start of the current segment (world x/z)
var _w1 := PackedVector2Array()       # end of the current segment (world x/z)
var _y0 := PackedFloat32Array()
var _y1 := PackedFloat32Array()
var _t0 := PackedFloat32Array()       # time the current segment started
var _seg := PackedFloat32Array()      # length of the current segment
var _state := PackedByteArray()       # 0 drawn / 1 a real citizen has taken over (hidden) / 2 shot dead, waiting to come back
var _wait := PackedFloat32Array()
var _frz := PackedFloat32Array()      # >= 0: the walker is frozen (the player does not look at him) since this crowd time; -1 = walking
var _view_t: float = 0.0
var _grid: Dictionary = {}            # Vector2i cell -> Array of walker indices (refreshed every GRID_TICK)
var _grid_t: float = 0.0
var _wait_t: float = 0.0


func _ready() -> void:
	name = "CrowdField"
	add_to_group("crowd_field")
	top_level = true
	global_transform = Transform3D.IDENTITY
	CityGlobals.ensure()
	_rng.randomize()
	_build_routes()
	if _routes.is_empty():
		return
	_n = COUNT_WEAK if GS.is_weak_gpu() else COUNT_NORMAL
	_make_instance()
	_rt.resize(_n)
	_pk.resize(_n)
	_dr.resize(_n)
	_sp.resize(_n)
	_lt.resize(_n)
	_p1.resize(_n)
	_t_end.resize(_n)
	_w0.resize(_n)
	_w1.resize(_n)
	_y0.resize(_n)
	_y1.resize(_n)
	_t0.resize(_n)
	_seg.resize(_n)
	_state.resize(_n)
	_wait.resize(_n)
	_frz.resize(_n)
	_frz.fill(-1.0)
	for i in _n:
		_spawn(i)
	_rebuild_grid()


func _build_routes() -> void:
	var total: float = 0.0
	for i in NpcPathData.count():
		var r: Dictionary = NpcPathData.smooth_route(i)
		var length: float = float(r["length"])
		if length < MIN_ROUTE:
			continue
		var pts: PackedVector2Array = r["pts"]
		var cum: PackedFloat32Array = r["cum"]
		if pts.size() < 2:
			continue
		var out := PackedVector2Array()
		var last: float = -1.0e9
		for k in pts.size():
			if out.is_empty() or cum[k] - last >= SEG_MIN:
				out.append(pts[k])
				last = cum[k]
		var closed: bool = bool(r["closed"])
		if not closed and out[out.size() - 1] != pts[pts.size() - 1]:
			out.append(pts[pts.size() - 1])
		if out.size() < 2:
			continue
		total += length
		_routes.append([out, closed])
		_route_src.append(i)
		_cum.append(total)


func _make_instance() -> void:
	_mm = MultiMesh.new()
	_mm.transform_format = MultiMesh.TRANSFORM_3D
	_mm.use_custom_data = true
	_mm.mesh = _build_mesh()
	_mm.instance_count = _n
	# the walkers move inside the shader, so the box that decides "is it on screen" must cover the whole city
	var o: Vector2 = NpcPathData.world_offset
	_mm.custom_aabb = AABB(Vector3(o.x - 520.0, -80.0, o.y - 400.0), Vector3(1040.0, 300.0, 800.0))
	_mat = ShaderMaterial.new()
	_mat.shader = SHADER
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Walkers"
	mmi.visible = SHOW_BOXES
	mmi.multimesh = _mm
	mmi.material_override = _mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(mmi)


func _pick_route() -> int:
	var x: float = _rng.randf() * _cum[_cum.size() - 1]
	return clampi(_cum.bsearch(x), 0, _routes.size() - 1)


func _spawn(i: int) -> void:
	var ri: int = _pick_route()
	var rd: Array = _routes[ri]
	var pts: PackedVector2Array = rd[0]
	var closed: bool = rd[1]
	var n: int = pts.size()
	var dir: int = 1 if _rng.randf() < 0.5 else -1
	var k: int = _rng.randi() % (n if closed else n - 1)
	var a: Vector2 = pts[k]
	var b: Vector2 = pts[(k + 1) % n]
	var d: Vector2 = (b - a).normalized()
	var lat: float = _rng.randf_range(-LATERAL, LATERAL)
	_rt[i] = ri
	_dr[i] = dir
	_pk[i] = k if dir > 0 else (k + 1) % n
	_sp[i] = _rng.randf_range(SPEED_MIN, SPEED_MAX)
	_lt[i] = lat
	_p1[i] = a.lerp(b, _rng.randf()) + Vector2(-d.y, d.x) * lat
	_t_end[i] = _t
	_frz[i] = -1.0
	_advance(i)


## The walker has reached the end of its segment: the next straight piece starts where it stands.
func _advance(i: int) -> void:
	var rd: Array = _routes[_rt[i]]
	var pts: PackedVector2Array = rd[0]
	var closed: bool = rd[1]
	var n: int = pts.size()
	var k: int = _pk[i]
	var nk: int = k + _dr[i]
	if closed:
		nk = posmod(nk, n)
	elif nk < 0 or nk >= n:
		_dr[i] = -_dr[i]
		nk = k + _dr[i]
	_pk[i] = nk
	var a: Vector2 = pts[k]
	var b: Vector2 = pts[nk]
	var d: Vector2 = b - a
	d = d.normalized() if d.length() > 0.001 else Vector2(0.0, 1.0)
	var p0: Vector2 = _p1[i]
	var p1: Vector2 = b + Vector2(-d.y, d.x) * _lt[i]
	_p1[i] = p1
	var mv: Vector2 = p1 - p0
	var seg_len: float = maxf(mv.length(), 0.05)
	var t0: float = _t_end[i]
	if _t - t0 > 1.0:
		t0 = _t   # fell far behind (the game was paused): start now
	_t_end[i] = t0 + seg_len / _sp[i]
	var w0: Vector2 = NpcPathData.to_world(p0)
	var w1: Vector2 = NpcPathData.to_world(p1)
	var y0: float = NpcPathData.ground_at(w0.x, w0.y)
	var y1: float = NpcPathData.ground_at(w1.x, w1.y)
	var yaw: float = atan2(mv.x, mv.y)
	_w0[i] = w0
	_w1[i] = w1
	_y0[i] = y0
	_y1[i] = y1
	_t0[i] = t0
	_seg[i] = seg_len
	var at := Vector3(w0.x, y0, w0.y) if _state[i] == 0 else HIDDEN_POS   # a walker handed to a real citizen is parked far below the city
	_mm.set_instance_transform(i, Transform3D(Basis(Vector3.UP, yaw), at))
	_mm.set_instance_custom_data(i, Color(_sp[i], t0, seg_len, y1 - y0))


func _process(delta: float) -> void:
	if _mm == null or not is_visible_in_tree():
		return
	_t += delta
	_mat.set_shader_parameter("t", _t)
	var count: int = mini(PER_FRAME, _n)
	for k in count:
		var i: int = (_cursor + k) % _n
		if _state[i] == 0 and _frz[i] < 0.0 and _t >= _t_end[i]:
			_advance(i)
	_cursor = (_cursor + count) % _n
	_view_t -= delta
	if _view_t <= 0.0:
		_view_t = VIEW_TICK
		_update_view()
	_grid_t -= delta
	if _grid_t <= 0.0:
		_grid_t = GRID_TICK
		_rebuild_grid()
	_wait_t -= delta
	if _wait_t <= 0.0:
		_wait_t = WAIT_TICK
		for i in _n:
			if _state[i] == 2:
				_wait[i] -= WAIT_TICK
				if _wait[i] <= 0.0:
					_respawn(i)


# ---------------------------------------------------------------- what the player looks at

## Is world point p (a walker's feet) inside the camera's view? (3 heights, so a head over a wall edge still counts). Right next to the player: always.
func in_view(p: Vector3) -> bool:
	var cam: Camera3D = get_viewport().get_camera_3d()
	if cam == null:
		return true
	var cp: Vector3 = cam.global_position
	if Vector2(cp.x - p.x, cp.z - p.z).length() < NEAR_ALWAYS:
		return true
	for h in [0.2, 0.9, 1.7]:
		if cam.is_position_in_frustum(p + Vector3.UP * float(h)):
			return true
	return false


## A walker nobody looks at stands still (no movement, no brain, nothing); when the camera turns back he goes on exactly where he stood.
func _update_view() -> void:
	if get_viewport().get_camera_3d() == null:
		return
	for i in _n:
		if _state[i] != 0:
			continue
		var seen: bool = in_view(walker_pos(i))
		if seen and _frz[i] >= 0.0:
			var shift: float = _t - _frz[i]
			_t0[i] += shift
			_t_end[i] += shift
			_frz[i] = -1.0
		elif not seen and _frz[i] < 0.0:
			_frz[i] = _t


# ---------------------------------------------------------------- real citizens: positions, hand-over, bullets

## Where walker i is right now (world metres).
func walker_pos(i: int) -> Vector3:
	var u: float = 1.0
	var tt: float = _t if _frz[i] < 0.0 else _frz[i]
	if _seg[i] > 0.001:
		u = clampf((tt - _t0[i]) * _sp[i] / _seg[i], 0.0, 1.0)
	var w: Vector2 = _w0[i].lerp(_w1[i], u)
	return Vector3(w.x, lerpf(_y0[i], _y1[i], u), w.y)


func walker_src(i: int) -> int:
	return _route_src[_rt[i]]


func walker_dir(i: int) -> int:
	return _dr[i]


## Distance along the smooth route of walker i (the nearest point of that route to him): where a real citizen has to start.
func walker_s(i: int) -> float:
	var route: Dictionary = NpcPathData.smooth_route(_route_src[_rt[i]])
	var pts: PackedVector2Array = route["pts"]
	var cum: PackedFloat32Array = route["cum"]
	var closed: bool = bool(route["closed"])
	var w: Vector3 = walker_pos(i)
	var p: Vector2 = Vector2(w.x, w.z) - NpcPathData.world_offset
	var n: int = pts.size()
	var best_d: float = INF
	var best_s: float = 0.0
	var last: int = n if closed else n - 1
	for k in last:
		var a: Vector2 = pts[k]
		var b: Vector2 = pts[(k + 1) % n]
		var q: Vector2 = Geometry2D.get_closest_point_to_segment(p, a, b)
		var d: float = q.distance_squared_to(p)
		if d < best_d:
			best_d = d
			best_s = cum[k] + a.distance_to(q)
	return best_s


## Indices of the drawn walkers within `radius` of world x/z `center`, nearest first.
func walkers_near(center: Vector2, radius: float) -> Array:
	var out: Array = []
	var c0 := Vector2i(floori((center.x - radius - 3.0) / CELL), floori((center.y - radius - 3.0) / CELL))
	var c1 := Vector2i(floori((center.x + radius + 3.0) / CELL), floori((center.y + radius + 3.0) / CELL))
	for cx in range(c0.x, c1.x + 1):
		for cz in range(c0.y, c1.y + 1):
			var lst = _grid.get(Vector2i(cx, cz))
			if lst == null:
				continue
			for i in lst:
				if _state[i] != 0:
					continue
				var w: Vector3 = walker_pos(i)
				var d: float = Vector2(w.x, w.z).distance_to(center)
				if d < radius:
					out.append([d, i])
	out.sort_custom(func(a, b): return a[0] < b[0])
	var res: Array = []
	for e in out:
		res.append(int(e[1]))
	return res


## A real citizen has taken walker i over (on = true: hide him) / gives him back (the next adopt() puts him on the route again).
func set_hidden(i: int, on: bool) -> void:
	_state[i] = 1 if on else 0
	if on:
		_mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, HIDDEN_POS))


## Walker i died (or his citizen was removed): he is gone for `wait_s` seconds, then comes back out of sight.
func kill_walker(i: int, wait_s: float) -> void:
	_state[i] = 2
	_wait[i] = wait_s
	_mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, HIDDEN_POS))


## The real citizen of walker i is far away again: the walker goes on from where the citizen stands (route src, distance s, direction dir).
func adopt(i: int, src: int, s: float, dir: int) -> void:
	var ri: int = _route_src.find(src)
	if ri < 0:
		_respawn(i)
		return
	var route: Dictionary = NpcPathData.smooth_route(src)
	var p: Vector2 = NpcPathData.sample(route, s)[0]
	var rd: Array = _routes[ri]
	var pts: PackedVector2Array = rd[0]
	var closed: bool = rd[1]
	var n: int = pts.size()
	var best_k: int = 0
	var best_d: float = INF
	var last: int = n if closed else n - 1
	for k in last:
		var q: Vector2 = Geometry2D.get_closest_point_to_segment(p, pts[k], pts[(k + 1) % n])
		var d: float = q.distance_squared_to(p)
		if d < best_d:
			best_d = d
			best_k = k
	_rt[i] = ri
	_dr[i] = 1 if dir >= 0 else -1
	_pk[i] = best_k if _dr[i] > 0 else (best_k + 1) % n
	_p1[i] = p
	_t_end[i] = _t
	_state[i] = 0
	_frz[i] = -1.0
	_advance(i)


## A new walker somewhere the player cannot see.
func _respawn(i: int) -> void:
	_state[i] = 0
	_frz[i] = -1.0
	for k in RESPAWN_TRIES:
		_spawn(i)
		if _spot_ok(walker_pos(i)):
			return
	kill_walker(i, 8.0)   # no hidden spot right now: try again in a few seconds


func _spot_ok(p: Vector3) -> bool:
	var pl := get_tree().get_first_node_in_group("player") as Node3D
	if pl != null and Vector2(pl.global_position.x - p.x, pl.global_position.z - p.z).length() < RESPAWN_MIN_DIST:
		return false
	var cam: Camera3D = get_viewport().get_camera_3d()
	if cam != null:
		for h in [0.1, 0.9, 1.7]:
			if cam.is_position_in_frustum(p + Vector3.UP * float(h)):
				return false
	return true


func _rebuild_grid() -> void:
	_grid.clear()
	for i in _n:
		if _state[i] != 0:
			continue
		var w: Vector3 = walker_pos(i)
		var key := Vector2i(floori(w.x / CELL), floori(w.z / CELL))
		var lst = _grid.get(key)
		if lst == null:
			lst = []
			_grid[key] = lst
		lst.append(i)


## Bullet.gd calls this every physics step for the segment the bullet flies: {} (nothing) or a hit dictionary like a physics ray's, whose collider is
## the hit zone body of a real citizen that took the walker's place right now (CrowdPromoter.shot_hit).
static func bullet_test(from_node: Node, a: Vector3, b: Vector3) -> Dictionary:
	if _inst == null or not is_instance_valid(_inst):
		_inst = from_node.get_tree().get_first_node_in_group("crowd_field")
		if _inst == null:
			return {}
	return _inst.call("_shot", a, b)


func _shot(a: Vector3, b: Vector3) -> Dictionary:
	if _mm == null or promoter == null or not is_instance_valid(promoter) or not is_visible_in_tree():
		return {}
	var c0 := Vector2i(floori((minf(a.x, b.x) - 3.0) / CELL), floori((minf(a.z, b.z) - 3.0) / CELL))
	var c1 := Vector2i(floori((maxf(a.x, b.x) + 3.0) / CELL), floori((maxf(a.z, b.z) + 3.0) / CELL))
	var best_t: float = 2.0
	var best: int = -1
	for cx in range(c0.x, c1.x + 1):
		for cz in range(c0.y, c1.y + 1):
			var lst = _grid.get(Vector2i(cx, cz))
			if lst == null:
				continue
			for i in lst:
				if _state[i] != 0:
					continue
				var t: float = _seg_hit(a, b, walker_pos(i))
				if t >= 0.0 and t < best_t:
					best_t = t
					best = i
	if best < 0:
		return {}
	return promoter.call("shot_hit", best, a, b, best_t)


## Parameter 0..1 where the segment a-b passes through the upright capsule of a walker standing at wp, or -1.
static func _seg_hit(a: Vector3, b: Vector3, wp: Vector3) -> float:
	var ab := Vector2(b.x - a.x, b.z - a.z)
	var l2: float = ab.length_squared()
	if l2 < 0.000001:
		return -1.0
	var ap := Vector2(wp.x - a.x, wp.z - a.z)
	var t: float = clampf(ap.dot(ab) / l2, 0.0, 1.0)
	var c: Vector2 = Vector2(a.x, a.z) + ab * t
	if c.distance_to(Vector2(wp.x, wp.z)) > HIT_RADIUS:
		return -1.0
	var y: float = lerpf(a.y, b.y, t)
	if y < wp.y - 0.05 or y > wp.y + HIT_HEIGHT:
		return -1.0
	return t


# ---------------------------------------------------------------- the walker mesh: 11 boxes, 264 vertices, 132 triangles
static func _build_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for sx in [-1.0, 1.0]:
		var leg: float = 0.2 if sx < 0.0 else 0.4
		var arm: float = 0.6 if sx < 0.0 else 0.8
		_box(st, Vector3(sx * 0.10, 0.50, 0.0), Vector3(0.15, 0.84, 0.17), 0.75, leg)    # leg (hip pivot at y 0.92)
		_box(st, Vector3(sx * 0.10, 0.04, 0.04), Vector3(0.15, 0.08, 0.26), 1.0, leg)    # shoe
		_box(st, Vector3(sx * 0.26, 1.15, 0.0), Vector3(0.10, 0.62, 0.12), 0.5, arm)     # sleeve (shoulder pivot at y 1.42)
		_box(st, Vector3(sx * 0.26, 0.79, 0.0), Vector3(0.09, 0.10, 0.10), 0.0, arm)     # hand
	_box(st, Vector3(0.0, 1.20, 0.0), Vector3(0.40, 0.56, 0.22), 0.5, 0.0)               # torso
	_box(st, Vector3(0.0, 1.62, 0.0), Vector3(0.19, 0.23, 0.21), 0.0, 0.0)               # head
	_box(st, Vector3(0.0, 1.70, -0.005), Vector3(0.205, 0.10, 0.225), 0.25, 0.0)         # hair
	return st.commit()


## Box with flat normals. Godot draws clockwise triangles as the front side.
static func _box(st: SurfaceTool, c: Vector3, s: Vector3, part: float, limb: float) -> void:
	var h: Vector3 = s * 0.5
	var col := Color(part, limb, 0.0, 1.0)
	var faces: Array = [
		[Vector3(0, 0, 1), Vector3(-h.x, -h.y, h.z), Vector3(h.x, -h.y, h.z), Vector3(h.x, h.y, h.z), Vector3(-h.x, h.y, h.z)],
		[Vector3(0, 0, -1), Vector3(h.x, -h.y, -h.z), Vector3(-h.x, -h.y, -h.z), Vector3(-h.x, h.y, -h.z), Vector3(h.x, h.y, -h.z)],
		[Vector3(1, 0, 0), Vector3(h.x, -h.y, h.z), Vector3(h.x, -h.y, -h.z), Vector3(h.x, h.y, -h.z), Vector3(h.x, h.y, h.z)],
		[Vector3(-1, 0, 0), Vector3(-h.x, -h.y, -h.z), Vector3(-h.x, -h.y, h.z), Vector3(-h.x, h.y, h.z), Vector3(-h.x, h.y, -h.z)],
		[Vector3(0, 1, 0), Vector3(-h.x, h.y, h.z), Vector3(h.x, h.y, h.z), Vector3(h.x, h.y, -h.z), Vector3(-h.x, h.y, -h.z)],
		[Vector3(0, -1, 0), Vector3(-h.x, -h.y, -h.z), Vector3(h.x, -h.y, -h.z), Vector3(h.x, -h.y, h.z), Vector3(-h.x, -h.y, h.z)],
	]
	for f in faces:
		var nrm: Vector3 = f[0]
		for idx in [1, 3, 2, 1, 4, 3]:
			st.set_normal(nrm)
			st.set_color(col)
			st.add_vertex(c + (f[idx] as Vector3))
