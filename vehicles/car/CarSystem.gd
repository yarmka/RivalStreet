extends Node
## The cars (BMW M4 + Toyota GR Supra + Dodge Challenger SRT + Nissan 4x4 + Audi RS6 Avant, see Car.gd PROFILES) are NOT in the world at the start: each waits hidden far outside the map (STASH_POS) until the player calls it from the phone.
## request_car(callback): used by the phone's cars app ("طلب"). Moves the car to a free spot AROUND the player
## (flat ground, nothing inside the car's footprint, nothing between the player and the car). callback gets {"ok": bool, "msg": String}.

const STASH_POS := Vector3(-6000.0, -300.0, 6000.0)   # where the car waits (hidden, far outside the 120 m map)
const DISTS: Array[float] = [4.2, 5.2, 6.5, 8.0, 10.0, 13.0, 16.0, 20.0, 26.0]   # distance from the player (m), nearest first
const STEPS := 16                                                    # directions tried per distance (22.5 deg apart)
const CLEAR_HALF := Vector3(1.3, 0.75, 3.0)                          # free space the car needs (half sizes: sideways, height, lengthways)
const CLEAR_LIFT := 0.45                                             # the box starts this high above the ground (kerbs / small bumps are allowed)
const MAX_STEP_Y := 0.6                                              # the spot may differ this much in height from the player's feet
const HILL_GRADE := 0.22     # how much the street may climb per metre between the player and the spot (city hills)
const MAX_FLAT_DY := 0.3                                             # the ground under the 4 corners of the car may differ this much

const CAR_IDS: Array[String] = ["bmw", "supra", "challenger", "nissan", "audi", "m5", "landcruiser", "matv"]
const CAR_NODE_NAMES := {"bmw": "BMW_M4", "supra": "Toyota_GR_Supra", "challenger": "Dodge_Challenger_SRT", "nissan": "Nissan_4x4", "audi": "Audi_RS6_Avant", "m5": "Sport_Sedan_M5", "landcruiser": "Toyota_Land_Cruiser_LC300", "matv": "MATV_Armored"}
var _cars: Dictionary = {}   # car id -> CarVehicle
var _car: CarVehicle         # the car of the request that is being answered right now
var _relaxed := false   # second search pass: allows a little slope / unevenness and does not need a clear line to the player
var _pending: Array = []   # {"cb": Callable, "id": String}


const Prefetch = preload("res://boot/Prefetch.gd")
const LoadConfig = preload("res://boot/LoadConfig.gd")
const LProf = preload("res://boot/LoadProfiler.gd")
var _build_i := 0   # السيارة الجاية اللي تنبني
const CARS_ON := true
const BUILD_WAIT_MS := 30000   # a car model that is still not loaded after this = the request fails
var _net_want: Dictionary = {}   # car id -> true: another player uses this car, build it here too
var _building: Dictionary = {}   # car id -> سيارة تنبني الحين على عدة فريمات (ما تدخل _cars لين تكمل)


## ذاكرة الجوال: ولا سيارة تتحمل مقدماً. السيارة تنبني أول مرة تنطلب من الجوال (أو لما يطلبها لاعب ثاني بالأونلاين) وبعدها تبقى جاهزة.
func _ready() -> void:
	add_to_group("car_system")
	_build_i = CAR_IDS.size()   # nothing is pre-built (on demand only)
	set_process(false)


var _idle_t: float = 0.0
var _calm_wait: float = 0.0
const CALM_MAX_WAIT_S := 20.0
const CALM_MAX_SPEED := 3.5   # m/s: slower than a jog


func _player_calm() -> bool:
	var pl: Node = get_tree().get_first_node_in_group("player")
	if pl == null:
		return true
	if bool(pl.get("car_busy")):
		return false
	var v: Variant = pl.get("velocity")
	return not (v is Vector3) or (v as Vector3).length() < CALM_MAX_SPEED


func _process(delta: float) -> void:
	if _build_i >= CAR_IDS.size():
		set_process(false)
		return
	if not LoadConfig.fast():
		if _model_ready(CAR_IDS[_build_i]):
			_build_one(_build_i)
			_build_i += 1
		return
	# LOAD: باقي السيارات تنبني بالخلفية، سيارة وحدة كل IDLE_CAR_GAP_S ثانية وبس لما الفريمات مرتاحة (ما تنبني 9 سيارات كلها تحت شاشة التحميل)
	_idle_t += delta
	if _idle_t < LoadConfig.IDLE_CAR_GAP_S or not _pending.is_empty() or not _building.is_empty():
		return
	if Engine.get_frames_per_second() < LoadConfig.IDLE_MIN_FPS:
		return
	# the build is one short hitch: let it land in a calm moment (player standing / walking slowly, not in a car), never later than CALM_MAX_WAIT_S
	if not _player_calm():
		_calm_wait += delta
		if _calm_wait < CALM_MAX_WAIT_S:
			return
	if _build_i < CAR_IDS.size() and _model_ready(CAR_IDS[_build_i]):
		_idle_t = 0.0
		_calm_wait = 0.0
		_build_one(_build_i, true)
		_build_i += 1


## حماية: ما نسوي أبداً ResourceLoader.load() متزامن لملف لسه يتحمّل بالخيوط (threaded) - هذا اللي كان يجمّد/يكرّش عند زر البداية.
## هذي ترجع فوراً: تبني بس السيارات اللي ملفاتها جاهزة. الباقي يكمله _process أو build_all_async.
func build_all_now() -> void:
	while _build_i < CAR_IDS.size() and _model_ready(CAR_IDS[_build_i]):
		_build_one(_build_i)
		_build_i += 1


## MenuGame ينتظرها تحت شاشة التحميل: تنتظر كل ملف لين يخلص بالخلفية، وتبني سيارة وحدة في كل فريم (ما فيه تجميد).
func build_all_async(max_wait_s: float = 60.0) -> void:
	var t0 := Time.get_ticks_msec()
	var limit: int = CAR_IDS.size() if not LoadConfig.fast() else mini(LoadConfig.LOADING_CARS, CAR_IDS.size())
	while _build_i < limit:
		if not is_inside_tree():
			return
		var id: String = CAR_IDS[_build_i]
		if _model_ready(id) or float(Time.get_ticks_msec() - t0) / 1000.0 > max_wait_s:
			if _model_ready(id):
				_build_one(_build_i)
			else:
				push_warning("CarSystem: model of '%s' not ready after %.0f s, skipped (built later)" % [id, max_wait_s])
				break
			_build_i += 1
		await LoadConfig.pace(self, true)   # سيارة وحدة في كل خطوة، وبينها وقفة ثابتة
	if _build_i >= CAR_IDS.size():
		set_process(false)
	elif LoadConfig.fast():
		set_process(true)   # الباقي ينبني بالخلفية (_process)


## FAST_LOAD: السيارة المطلوبة من الجوال تنبني الحين لو ملفها جاهز؛ لو لا نطلب ملفها بالأولوية ويرجع "السيارة تتجهز" لين يجهز.
func _ensure_built(id: String) -> void:
	if not CARS_ON or _cars.has(id) or not CAR_IDS.has(id):
		return
	if _model_ready(id):
		var n: int = CAR_IDS.find(id)
		_build_one(n)
		while _build_i < CAR_IDS.size() and _cars.has(CAR_IDS[_build_i]):
			_build_i += 1
	else:
		Prefetch.request([String(Prefetch.CAR_MODELS.get(id, ""))])


func _model_ready(id: String) -> bool:
	var path: String = String(Prefetch.CAR_MODELS.get(id, ""))
	if path == "":
		return true
	if Prefetch.done([path]):
		return true
	# ملف ما انطلب بالخلفية أصلاً ولا موجود في الكاش = آمن نحمّله عادي
	var st := ResourceLoader.load_threaded_get_status(path)
	return st == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE and ResourceLoader.has_cached(path)


func _build_one(n: int, staged: bool = false) -> void:
	var id: String = CAR_IDS[n]
	if _cars.has(id) or _building.has(id):
		return
	var t_car := Time.get_ticks_msec()
	if true:
		var c := CarVehicle.new()
		c.car_id = id   # must be set before add_child (Car.gd reads it in _ready)
		c.name = String(CAR_NODE_NAMES[id])
		c.visible = false
		c.position = STASH_POS + Vector3(40.0 * float(n), 0.0, 0.0)   # every car waits on its own spot
		if staged:
			c.set_meta("staged", true)
			_building[id] = c
		add_child(c)
		# a car that waits hidden in the stash must cost nothing: the perf log showed 9 cars = 7000 nodes with Car / CarDamage / VehicleImpact /
		# TyreFx / CarMirrorScreens / CarDashGauges all running every frame (process=9 physics=9 each) while only one car (or none) is in the world.
		# process_mode DISABLED also takes the chassis body out of the physics space; it wakes up by itself the moment the car becomes visible.
		c.visibility_changed.connect(_sync_car_sleep.bind(c))
		_sync_car_sleep(c)
		while staged and not c.has_meta("built"):
			await get_tree().process_frame
		_building.erase(id)
		_cars[id] = c
	LProf.rec("car build: " + id, t_car)


## Visible car = awake (inherits the pause / process state of the tree), hidden car = asleep (no scripts, no physics body).
func _sync_car_sleep(c: Node) -> void:
	if c == null or not is_instance_valid(c):
		return
	var want: Node.ProcessMode = Node.PROCESS_MODE_INHERIT if (c as Node3D).visible else Node.PROCESS_MODE_DISABLED
	if c.process_mode != want:
		c.process_mode = want


var _guard_t: float = 0.0
var _void_t: float = 1.0


## Section 3 (world separation): every car goes back to its hidden waiting spot (STASH_POS) with no speed and no remote state.
## Called when a world is left or a new one starts (MainMenu), so a car of the old world never shows up in the next one.
## A car that somebody sits in is skipped (it is never moved from under the driver).
func stash_all() -> void:
	_pending.clear()
	_net_want.clear()
	var n := 0
	for id in CAR_IDS:
		var c: CarVehicle = _cars.get(id)
		if c != null and is_instance_valid(c):
			if c.state != CarVehicle.S.IDLE or c.gunner_local:
				c.force_release()   # the driver is put out first: the car never goes to the next map with him inside
			if c.state == CarVehicle.S.IDLE:
				_stash_car(c, n)
		n += 1


## Section 7: the cars standing in the world (parked or driven) as [{id, p:[x,y,z], y:yaw}] for BuildSave (the cars waiting in the stash are not listed).
func world_cars() -> Array:
	var out: Array = []
	for id in CAR_IDS:
		var c: CarVehicle = _cars.get(id)
		if c == null or not is_instance_valid(c) or not c.visible:
			continue
		var xf: Transform3D = c.chassis.global_transform if c.chassis != null else c.global_transform
		if xf.origin.y < -100.0 or not xf.origin.is_finite():
			continue
		out.append({"id": id, "p": [snappedf(xf.origin.x, 0.01), snappedf(xf.origin.y, 0.01), snappedf(xf.origin.z, 0.01)], "y": snappedf(xf.basis.get_euler().y, 0.001)})
	return out


## Section 7: puts the saved cars back where they were left (same look as always, upright, no speed). Cars somebody sits in are skipped.
func restore_cars(list: Array) -> void:
	if false or false:
		return
	for r in list:
		if typeof(r) != TYPE_DICTIONARY:
			continue
		var d: Dictionary = r
		if LoadConfig.fast():
			_ensure_built(String(d.get("id", "")))   # a saved car that was not built yet is built now
		var c: CarVehicle = _cars.get(String(d.get("id", "")))
		var p = d.get("p", null)
		if c == null or not is_instance_valid(c) or typeof(p) != TYPE_ARRAY or (p as Array).size() < 3:
			continue
		if c.state != CarVehicle.S.IDLE or c.is_driven_remotely():
			continue
		var pos := Vector3(float(p[0]), float(p[1]) + 0.25, float(p[2]))
		if not pos.is_finite() or pos.y < -100.0:
			continue
		_car = c
		_place(Transform3D(Basis(Vector3.UP, float(d.get("y", 0.0))), pos))


## Same limit as the player guard: big maps say their own (the city is more than 4 km from the centre).
func _world_limit() -> float:
	var scene := get_tree().current_scene
	var map: Node = scene.get_node_or_null("Map") if scene != null else null
	return float(map.get_meta("world_limit", 3000.0)) if map != null else 3000.0


func _stash_car(c: CarVehicle, n: int) -> void:
	var xf := Transform3D(Basis.IDENTITY, STASH_POS + Vector3(40.0 * float(n), 0.0, 0.0))
	c.global_transform = xf
	if c.chassis != null:
		c.chassis.global_transform = xf
		c.chassis.linear_velocity = Vector3.ZERO
		c.chassis.angular_velocity = Vector3.ZERO
	c.mark_placed()          # drops remote / blast / righting leftovers
	c._authority = false     # nobody re-broadcasts the old pose of a car that is not in the world
	c.visible = false         # last: puts the car to sleep only after it was moved and stopped


func _physics_process(delta: float) -> void:
	if false:   # the FPS team map has no vehicles: a car that leaked in (old world, a late network packet) goes away at once
		_guard_t -= delta
		if _guard_t <= 0.0:
			_guard_t = 0.4
			for id in CAR_IDS:
				var gc: CarVehicle = _cars.get(id)
				if gc != null and is_instance_valid(gc) and gc.visible and gc.state == CarVehicle.S.IDLE:
					_stash_car(gc, CAR_IDS.find(id))
	_void_t -= delta
	if _void_t <= 0.0:   # a parked car that fell out of the world (void / glitch) or got NaN physics numbers goes back to the stash instead of falling forever
		_void_t = 1.0
		for vid in CAR_IDS:
			var vc: CarVehicle = _cars.get(vid)
			if vc == null or not is_instance_valid(vc) or not vc.visible or vc.chassis == null or vc.state != CarVehicle.S.IDLE or vc.is_driven_remotely():
				continue
			var vp: Vector3 = vc.chassis.global_position
			if not vp.is_finite() or vp.y < -80.0 or vp.length() > _world_limit():
				_stash_car(vc, CAR_IDS.find(vid))
	for nid: String in _net_want.keys():
		if _model_ready(nid):   # also starts the background load
			_net_want.erase(nid)
			_build_one(CAR_IDS.find(nid), true)
			break   # one car per frame
	if _pending.is_empty():
		return
	var reqs := _pending.duplicate()
	_pending.clear()
	for rq in reqs:
		var want := String(rq["id"])
		if not _cars.has(want) and CAR_IDS.has(want):
			if _model_ready(want):
				_build_one(CAR_IDS.find(want), true)   # ترجع عند أول فريم، والباقي يكمل لحاله
			elif Time.get_ticks_msec() - int(rq["ms"]) < BUILD_WAIT_MS:
				_pending.append(rq)   # الملف يتحمل بالخلفية
				continue
		if _building.has(want):
			_pending.append(rq)   # الطلب ينتظر لين تكمل
			continue
		_car = _cars.get(want, null)
		var res: Dictionary
		if _car == null or not is_instance_valid(_car):
			res = {"ok": false, "msg": "السيارة تتجهز، حاول بعد ثواني"}
		else:
			res = _do_request()
		var cb: Callable = rq["cb"]
		if cb.is_valid():
			cb.call(res)


## A network packet named a car that is not built on this device yet (other players must see it).
func net_want(path: String) -> void:
	var id: Variant = CAR_NODE_NAMES.find_key(path.get_file())
	if CARS_ON and id != null and not _cars.has(id) and not _building.has(id):
		_net_want[id] = true


## The physics queries must run inside the physics step, so the request is answered on the next physics frame.
func request_car(callback: Callable, id: String = "") -> void:
	if not CARS_ON:
		if callback.is_valid():
			callback.call({"ok": false, "msg": "السيارات مقفلة حالياً"})
		return
	if false:   # the FPS team map: no vehicles
		if callback.is_valid():
			callback.call({"ok": false, "msg": "غير متاح في هذا الماب"})
		return
	if false:   # inside a mining cave: no cars (and no phone)
		if callback.is_valid():
			callback.call({"ok": false, "msg": "لا يمكن طلب سيارة داخل المنجم"})
		return
	if id == "":
		id = String(get_meta("req_car", CAR_IDS[0]))   # the phone sets this meta right before calling
	_pending.append({"cb": callback, "id": id, "ms": Time.get_ticks_msec()})


func _do_request() -> Dictionary:
	var p := get_tree().get_first_node_in_group("player") as CharacterPlayer
	if p == null or p.is_dead():
		return {"ok": false, "msg": "غير متاح الآن"}
	if _car.has_gunner() or _car.is_driven_remotely() or (_car.state != CarVehicle.S.IDLE):   # (a parked copy that only glides to its final pose is NOT "in use": before it blocked the request for up to 0.7 s after every heartbeat)
		return {"ok": false, "msg": "السيارة مستخدمة من لاعب آخر"}   # another player is driving this car right now: it cannot be pulled away from him
	for c in _cars.values():   # the player is inside ANY of the cars
		if (c as CarVehicle).state != CarVehicle.S.IDLE:
			return {"ok": false, "msg": "أنت داخل السيارة"}
	if p.car_busy:
		return {"ok": false, "msg": "أنت داخل السيارة"}
	_car.repair_wreck()   # a burnt / badly damaged car comes back as a new one
	var space := get_viewport().world_3d.direct_space_state
	var ex: Array[RID] = [_car.collision_rid]
	if p is CollisionObject3D:
		ex.append((p as CollisionObject3D).get_rid())
	var base := p.global_position
	var fwd := -p.global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length() > 0.01 else Vector3.FORWARD
	var base_ang := atan2(fwd.x, fwd.z)
	for pass_i in 2:
		_relaxed = pass_i == 1
		var res := _search(space, ex, base, base_ang)
		if bool(res.get("ok", false)):
			return res
	_relaxed = false
	return {"ok": false, "msg": "لا يوجد مكان خالٍ حولك، انتقل إلى مكان أوسع"}


func _search(space: PhysicsDirectSpaceState3D, ex: Array[RID], base: Vector3, base_ang: float) -> Dictionary:
	for dist in DISTS:
		for i in STEPS:
			# 0, +1, -1, +2, -2 ... steps: the spots in front of the player come first
			var k := (i + 1) >> 1
			var ang := base_ang + (float(k) if i % 2 == 1 else -float(k)) * TAU / float(STEPS)
			var dir := Vector3(sin(ang), 0.0, cos(ang))
			var spot := _check_spot(space, ex, base, base + dir * dist, dir)
			if not spot.is_empty():
				_place(spot["xf"])
				return {"ok": true, "msg": "السيارة وصلت"}
	return {"ok": false}


## Puts the car on the spot: no leftover speed, the physics body jumps with it (no rolling away / no ghost at the old place).
func _place(xf: Transform3D) -> void:
	_car.visible = true       # first: wakes the sleeping car (scripts + physics body) before it is moved
	_car.global_transform = xf
	if _car.chassis != null:
		_car.chassis.global_transform = xf
		_car.chassis.linear_velocity = Vector3.ZERO
		_car.chassis.angular_velocity = Vector3.ZERO
	_car.mark_placed()        # drops any leftover remote / blast / righting state of the car (FIX section 1)
	_car.apply_local_look()   # السيارة اللي طلبتها تجي بنفس شكلها المحفوظ في الكراج
	_car._authority = true    # I placed it: my device re-broadcasts it while it is parked
	var lan := get_tree().get_first_node_in_group("lan_net")
	if lan != null and lan.has_method("send_car_place"):
		lan.call("send_car_place", _car)   # everybody sees it appear right now (reliable), not only when somebody sits in it
	# (a car's place is NOT saved: the world file keeps pieces only)


## Returns {"xf": Transform3D} when a car fits at spot (driver side towards the player), otherwise {}.
func _check_spot(space: PhysicsDirectSpaceState3D, ex: Array[RID], player_pos: Vector3, spot: Vector3, dir: Vector3) -> Dictionary:
	var to_p := -dir
	var yaw := atan2(-to_p.z, to_p.x)   # car +X (driver side) points to the player
	var basis := Basis(Vector3.UP, yaw)
	var g := _ground(space, ex, Vector3(spot.x, player_pos.y, spot.z))
	if g.is_empty() or absf(float(g["y"]) - player_pos.y) > MAX_STEP_Y + _flat_dist(spot, player_pos) * HILL_GRADE or float(g["ny"]) < (0.85 if _relaxed else 0.93):
		return {}
	var gy: float = g["y"]
	# the ground under the four corners must be as flat as under the middle (no steps, no ditches)
	for cx in [-1.0, 1.0]:
		for cz in [-2.4, 2.4]:
			var cp: Vector3 = Vector3(spot.x, 0.0, spot.z) + basis * Vector3(cx, 0.0, cz)
			var cg := _ground(space, ex, Vector3(cp.x, player_pos.y, cp.z))
			# measured from the slope under the middle: a hill street is fine, a step or a ditch is not
			if cg.is_empty() or absf(float(cg["y"]) - _on_plane(g, spot, cp)) > (MAX_FLAT_DY * 2.0 if _relaxed else MAX_FLAT_DY):
				return {}
	# lean the car with the ground, so no wheel starts inside the hill
	basis = Basis(Quaternion(Vector3.UP, g["n"] as Vector3)) * basis
	# nothing inside the space the car needs
	var box := BoxShape3D.new()
	box.size = CLEAR_HALF * 2.0
	var sq := PhysicsShapeQueryParameters3D.new()
	sq.shape = box
	sq.transform = Transform3D(basis, Vector3(spot.x, gy, spot.z) + basis.y * (CLEAR_LIFT + CLEAR_HALF.y))
	sq.collision_mask = 1
	sq.exclude = ex
	if not space.intersect_shape(sq, 1).is_empty():
		return {}
	# nothing (wall, fence...) between the player and the car
	var rq := PhysicsRayQueryParameters3D.create(player_pos + Vector3.UP * 1.2, Vector3(spot.x, gy + 1.2, spot.z), 1)
	rq.exclude = ex
	if not _relaxed and not space.intersect_ray(rq).is_empty():
		return {}
	return {"xf": Transform3D(basis, Vector3(spot.x, gy, spot.z))}


## Ground under a point: a ray from 2.5 m above the player's feet downwards (so a roof above is not mistaken for the ground).
func _ground(space: PhysicsDirectSpaceState3D, ex: Array[RID], at: Vector3) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 2.5, at + Vector3.DOWN * 3.0, 1)
	q.exclude = ex
	var h := space.intersect_ray(q)
	if h.is_empty():
		return {}
	return {"y": (h["position"] as Vector3).y, "ny": (h["normal"] as Vector3).y, "n": h["normal"] as Vector3}


func _flat_dist(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


## Height that the ground plane under `spot` (hit `g`) has at point `at`.
func _on_plane(g: Dictionary, spot: Vector3, at: Vector3) -> float:
	var n: Vector3 = g["n"]
	return float(g["y"]) - (n.x * (at.x - spot.x) + n.z * (at.z - spot.z)) / maxf(n.y, 0.5)
