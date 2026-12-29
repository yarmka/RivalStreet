class_name TrafficCarBreak
extends Node
## Section 4 (traffic cars): the loose parts of an NPC car (front / rear bumper, hood, doors: cut out of the body mesh by TrafficCarParts.gd)
## now BREAK OFF.  One TrafficCarBreak sits under every TrafficCar (TrafficCar.create attaches it, TrafficCar._ready calls setup()).
##
## What breaks a part (every part has its own "limit"; load + 10% permanent wear must reach it):
##  - BULLETS:  the car's collider carries the meta "car_damage" = this node, so Bullet.gd / WeaponController already call bullet_hit() /
##              bullet_passes() on it (the same duck-typed API as vehicles/CarDamage.gd, no change in the weapon code). The load per bullet is
##              CarDamage.FORCE[weapon]; the part nearest to the hit point takes it. The load fades (CarDamage.DECAY), the wear stays.
##  - CRASHES:  TrafficCar._check_push (the player's car rams it) and TrafficCar._wall_crash (it hits a building) call crash(): the impact speed
##              above CRASH_FREE becomes a load shared by the (up to 3) parts nearest to the contact point. HOST / offline only, like the push itself.
##  - BLASTS:   TrafficCar.blast_hit calls blast(): every part closer than BLAST_R takes a load that falls off with the distance.
## A part that breaks is hidden on the car and becomes a RigidBody3D "debris" (same method as CarDamage._detach: real convex shape, scale baked).
##
## PERFORMANCE (the debris of ALL traffic cars share these limits):
##  - at most MAX_DEBRIS live pieces (fewer when the frame rate is low, down to MIN_DEBRIS); a new piece pushes the oldest one into a fast fade-out;
##  - HARD_TOTAL pieces (including the ones still fading) is a hard ceiling: beyond it the oldest are freed at once;
##  - at most SPAWN_PER_FRAME pieces are created in one physics frame, and no piece is created when the camera is far away (the part just vanishes);
##  - cleanup is gradual: a piece lying still fades out after SETTLED_LIFE s, a moving one after MAX_LIFE s, one far from the camera after FAR_LIFE s,
##    and while more than SOFT_FACTOR * cap pieces exist the oldest ones fade slowly (the meshes shrink away, then the body is freed);
##  - one janitor node ticks every CLEAN_TICK s and sleeps when there is no debris; a car nobody touches costs nothing (no _process).
## A recycled car (TrafficCar.place) gets all its parts back (reset()).
## NOT in this section: network sync of the broken parts (section 5).

const LIMIT := {"bumper": 240.0, "hood": 300.0, "door": 380.0}   # load that breaks a part (x a random 0.85..1.2 per car)
const LIMIT_JITTER := Vector2(0.85, 1.2)
const REACH := 0.30            # model units around a part's box that still count as "touched" by a bullet (the collision boxes are not the mesh)
const CRASH_REACH := 0.55      # model units: parts this close to a crash contact point share the load
const CRASH_FREE := 2.0        # m/s of impact that is harmless
const CRASH_GAIN := 60.0       # load per m/s above that
const BLAST_R := 8.0           # m (TrafficCar.BLAST_RADIUS = 7.5 is checked before)

const MAX_DEBRIS := 16
const MIN_DEBRIS := 6
const HARD_TOTAL := 28
const SOFT_FACTOR := 0.6
const SPAWN_PER_FRAME := 6
const FAR_DIST := 80.0         # m from the camera
const FAR_LIFE := 5.0          # s
const SETTLED_LIFE := 18.0     # s (a piece that lies still)
const MAX_LIFE := 30.0         # s (a piece that still moves)
const SOFT_MIN_AGE := 6.0      # s: the soft pressure never removes a piece younger than this
const FADE_SLOW := 1.5
const FADE_NORMAL := 1.0
const FADE_FAST := 0.4
const CLEAN_TICK := 0.25
const EXC_TIME := 1.2          # s a new piece ignores the car it came from (it starts inside the body)

static var _debris: Array = []   # [{rb, born (ms), fade}] oldest first, shared by every traffic car
static var _janitor: Node
static var _mat: PhysicsMaterial
static var _hull: Dictionary = {}   # mesh instance id -> PackedVector3Array (convex hull points of a part mesh; the meshes are cached by TrafficCarParts)
static var _spawn_frame: int = -1
static var _spawn_n: int = 0

var car: Node3D                 # the TrafficCar (kept untyped on purpose: no class cycle)
var _body: Node3D
var _parts: Array[Dictionary] = []   # {node, name, kind, mass, box (part space), rest, limit, load, wear, gone, posed}
var _dirty: bool = false


static func attach(c: Node3D) -> TrafficCarBreak:
	if c == null:
		return null
	var b := TrafficCarBreak.new()
	b.name = "TrafficCarBreak"
	b.car = c
	c.add_child(b)
	b.set_process(false)
	return b


## Called by TrafficCar._ready AFTER TrafficCarParts.prepare (the parts exist then).
func setup(body: Node3D) -> void:
	_parts.clear()
	_body = body
	if body == null or car == null:
		return
	for pn in TrafficCarParts.parts_of(body):
		var meta: Dictionary = pn.get_meta("traffic_part")
		var box := _local_box(pn)
		if box.size.length() < 0.01:
			continue
		var kind := String(meta.get("kind", "door"))
		_parts.append({"node": pn, "name": String(meta.get("name", "")), "kind": kind, "mass": float(meta.get("mass", 20.0)), "box": box,
			"rest": meta.get("rest", pn.transform), "limit": _roll_limit(kind), "load": 0.0, "wear": 0.0, "gone": false, "posed": false})
	if _parts.is_empty():
		return
	car.set_meta("car_damage", self)   # Bullet.gd / WeaponController find the component here


func _roll_limit(kind: String) -> float:
	return float(LIMIT.get(kind, 300.0)) * randf_range(LIMIT_JITTER.x, LIMIT_JITTER.y)


## New parts, no damage (a recycled car, TrafficCar.place). Free when nothing was touched.
func reset() -> void:
	if not _dirty:
		return
	_dirty = false
	set_process(false)
	if _body != null and is_instance_valid(_body):
		TrafficCarParts.restore(_body)
	for p in _parts:
		p["gone"] = false
		p["load"] = 0.0
		p["wear"] = 0.0
		p["posed"] = false
		p["limit"] = _roll_limit(String(p["kind"]))


# ───────────── hits ─────────────

## A bullet touched the car at world_pos (WeaponController._resolve_shot). Runs on every device (the shooter sees the part fly).
func bullet_hit(world_pos: Vector3, dir: Vector3, wid: String = "", sniper: bool = false) -> void:
	if car != null and car.has_method("take_hp"):
		car.call("take_hp", 5.0)   # health: 5 HP per bullet (as the player's car); the host / offline device decides
	var f := float(CarDamage.FORCE.get(wid, CarDamage.FORCE_DEFAULT))
	if sniper:
		f = maxf(f, float(CarDamage.FORCE["sniper"]))
	var best := -1
	var best_s := INF
	for i in _parts.size():
		var p: Dictionary = _parts[i]
		if bool(p["gone"]):
			continue
		var d := _dist_to_box(p, world_pos)
		if d > REACH:
			continue
		var s := d * 10.0 + (p["box"] as AABB).get_volume() * 0.05
		if s < best_s:
			best_s = s
			best = i
	if best >= 0:
		_load(best, f, dir, Vector3.INF, true)


## Nothing is seen inside a traffic car (its driver is only counted), so a broken door is no opening for bullets (Bullet.gd asks this).
func bullet_passes(_world_pos: Vector3, _dir: Vector3 = Vector3.ZERO) -> bool:
	return false


## The car hit something at world_pos with `impact` m/s (HOST / offline): the parts nearest to the contact share the load.
func crash(world_pos: Vector3, dir: Vector3, impact: float) -> void:
	if car != null and car.has_method("take_hp"):
		car.call("take_hp", maxf(impact - CRASH_FREE, 0.0) * 2.5)   # health: 2.5 HP per m/s above the free speed (as the player's car)
	var force := (impact - CRASH_FREE) * CRASH_GAIN
	if force <= 0.0 or _parts.is_empty():
		return
	var cand: Array = []
	for i in _parts.size():
		var p: Dictionary = _parts[i]
		if bool(p["gone"]):
			continue
		var d := _dist_to_box(p, world_pos)
		if d <= CRASH_REACH:
			cand.append([d, i])
	if cand.is_empty():
		return
	cand.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	var n := mini(cand.size(), 3)
	var ws: Array[float] = []
	var tot := 0.0
	for k in n:
		var w := 1.0 / pow(0.05 + float(cand[k][0]), 2.0)
		ws.append(w)
		tot += w
	for k in n:
		_load(int(cand[k][1]), force * ws[k] / tot, dir, Vector3.INF, false)


## RPG blast (TrafficCar.blast_hit, host / offline): every part within BLAST_R takes a load that falls off with its distance.
func blast(blast_pos: Vector3, _k: float = 1.0) -> void:
	for i in _parts.size():
		var p: Dictionary = _parts[i]
		if bool(p["gone"]):
			continue
		var node: Node3D = p["node"]
		var cw: Vector3 = node.global_transform * (p["box"] as AABB).get_center()
		var d := cw.distance_to(blast_pos)
		if d > BLAST_R:
			continue
		var f := (1.0 - d / BLAST_R) * float(CarDamage.BLAST_FORCE)
		_load(i, f, (cw - blast_pos).normalized(), blast_pos, false)


func _dist_to_box(p: Dictionary, world_pos: Vector3) -> float:
	var node: Node3D = p["node"]
	var lp: Vector3 = node.global_transform.affine_inverse() * world_pos   # the part's own space = model units
	var b: AABB = p["box"]
	return lp.distance_to(lp.clamp(b.position, b.end))


## true = the traffic (NPC) cars keep ALL their parts (bumpers / hood / doors never break, never lift); only the windows break (CarGlass.gd).
## Set to false to bring the old breaking back.
const UNBREAKABLE := true


func _load(i: int, force: float, dir: Vector3, origin: Vector3, fx: bool) -> void:
	if UNBREAKABLE:
		return
	var p: Dictionary = _parts[i]
	if bool(p["gone"]):
		return
	_dirty = true
	p["load"] = float(p["load"]) + force
	p["wear"] = float(p["wear"]) + force * float(CarDamage.WEAR_SHARE)
	if float(p["load"]) + float(p["wear"]) >= float(p["limit"]):
		_detach(p, dir, force, origin, fx)
	else:
		set_process(true)   # the load fades and a hood that is hit lifts a little (see _process)


# ───────────── stress pose ─────────────

func _process(delta: float) -> void:
	var fade := exp(-float(CarDamage.DECAY) * delta)
	var live := false
	for p in _parts:
		if bool(p["gone"]):
			continue
		var ld := float(p["load"]) * fade
		if ld < 0.5:
			ld = 0.0
		p["load"] = ld
		if ld > 0.0:
			live = true
		if String(p["kind"]) == "hood":
			_pose_hood(p)
	if not live:
		set_process(false)


## A hood that took hits lifts at its front edge (hinged at the back); the wear keeps it a little lifted for good.
func _pose_hood(p: Dictionary) -> void:
	var stress := clampf((float(p["load"]) + float(p["wear"])) / float(p["limit"]), 0.0, 1.0)
	var ang := clampf((stress - 0.45) * 0.6, 0.0, 0.3)
	var node: Node3D = p["node"]
	var rest: Transform3D = p["rest"]
	if ang <= 0.0:
		if bool(p["posed"]):
			node.transform = rest
			p["posed"] = false
		return
	var b: AABB = p["box"]
	var pivot := Vector3(b.get_center().x, b.position.y, b.end.z)   # front = -Z, so the hinge is the rear edge
	node.transform = rest * Transform3D(Basis.IDENTITY, pivot) * Transform3D(Basis(Vector3.RIGHT, ang), Vector3.ZERO) * Transform3D(Basis.IDENTITY, -pivot)
	p["posed"] = true


# ───────────── detach: the part becomes a RigidBody3D ─────────────

func _detach(p: Dictionary, dir: Vector3, force: float, origin: Vector3, fx: bool) -> void:
	p["gone"] = true
	_dirty = true
	var node: Node3D = p["node"]
	var tree := get_tree()
	var scene: Node = tree.current_scene if tree != null else null
	if scene != null and _may_spawn(node.global_position):
		_spawn_debris(p, scene, dir, force, origin)
	node.visible = false
	if fx and scene != null:   # a bullet tore it off: sparks + a metal bang (a crash / blast already made its own noise)
		CollisionSparks.burst(scene, node.global_transform * (p["box"] as AABB).get_center(), Vector3.UP, 0.8)
		if car != null and car.has_method("_play_crash"):
			car.call("_play_crash", 0.4)


func _may_spawn(at: Vector3) -> bool:
	var vp := get_viewport()
	var cam: Camera3D = vp.get_camera_3d() if vp != null else null
	if cam != null and cam.global_position.distance_to(at) > FAR_DIST * 1.25:
		return false   # nobody sees it: the part just vanishes
	var f := Engine.get_physics_frames()
	if f != _spawn_frame:
		_spawn_frame = f
		_spawn_n = 0
	if _spawn_n >= SPAWN_PER_FRAME:
		return false
	_spawn_n += 1
	return true


func _spawn_debris(p: Dictionary, scene: Node, dir: Vector3, force: float, origin: Vector3) -> void:
	var node: Node3D = p["node"]
	var rel := node.global_transform.affine_inverse()
	var meshes: Array = []
	for n in node.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null or not mi.is_visible_in_tree():
			continue
		meshes.append({"mi": mi, "xf": rel * mi.global_transform})   # plates ride with their bumper
	if meshes.is_empty():
		return
	var box: AABB = p["box"]
	var gt := node.global_transform
	var sc := absf(gt.basis.get_scale().x)   # the model is scaled (NPC_CAR_SCALE): the debris keeps the same world size
	var c := box.get_center()
	var rb := RigidBody3D.new()
	rb.mass = float(p["mass"])
	rb.collision_layer = 0   # nobody collides with it: bullets, the player and cars ignore it
	rb.collision_mask = 1    # it only falls on the world
	if _mat == null:
		_mat = PhysicsMaterial.new()
		_mat.bounce = 0.08
		_mat.friction = 0.9
	rb.physics_material_override = _mat
	scene.add_child(rb)
	rb.global_transform = Transform3D(gt.basis.orthonormalized(), gt * c)
	var pts := PackedVector3Array()
	for e in meshes:
		var src: MeshInstance3D = e["mi"]
		var xf: Transform3D = e["xf"]
		var tb := Transform3D(xf.basis * sc, (xf.origin - c) * sc)
		var m := MeshInstance3D.new()
		m.mesh = src.mesh
		for s in src.mesh.get_surface_count():
			var ov := src.get_surface_override_material(s)
			if ov != null:
				m.set_surface_override_material(s, ov)
		m.transform = tb
		m.layers = src.layers
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		rb.add_child(m)
		for v in _hull_points(src.mesh):
			pts.append(tb * v)
	var cs := CollisionShape3D.new()
	if pts.size() >= 4:
		var cv := ConvexPolygonShape3D.new()
		cv.points = pts
		cs.shape = cv
	else:
		var bs := BoxShape3D.new()
		bs.size = (box.size * sc).max(Vector3.ONE * 0.12)
		cs.shape = bs
	rb.add_child(cs)
	rb.continuous_cd = true   # a fast spinning thin part does not tunnel through the road
	rb.linear_damp = 0.25
	rb.angular_damp = 1.6
	rb.set_meta("half_h", maxf(minf(box.size.x, minf(box.size.y, box.size.z)) * sc * 0.5, 0.04))
	rb.set_meta("gy", float(car.get("ground_y")) if car != null else -1000.0)
	# the part starts INSIDE the body: it is thrown OUT of the car and ignores the car for a moment
	var wc: Vector3 = gt * c
	var car_c: Vector3 = car.global_position
	var mdl = car.get("model")
	if mdl != null:
		car_c = car.global_transform * (mdl.box_center() as Vector3)
	var blast_hit: bool = origin.is_finite()
	var outd: Vector3 = (wc - origin) if blast_hit else (wc - car_c)
	outd.y = maxf(outd.y, 0.0) * 0.5 + (0.4 if blast_hit else 0.15)
	outd = outd.normalized() if outd.length() > 0.01 else Vector3.UP
	var kick := clampf(force * 0.006, 1.0, 6.0)
	var d := dir.normalized() if dir.length() > 0.01 else Vector3.UP
	var base_v: Vector3 = Vector3.ZERO
	if car != null and car.has_method("motion_velocity"):
		base_v = car.call("motion_velocity") as Vector3
	rb.linear_velocity = base_v + outd * (2.5 + kick * 0.5) * (1.6 if blast_hit else 1.0) + d * kick * 0.4 + Vector3.UP * (1.0 + kick * 0.15) \
		+ Vector3(randf_range(-0.5, 0.5), 0.0, randf_range(-0.5, 0.5))
	var spin_axis := outd.cross(Vector3.UP)   # it tumbles about the axis across its way out, like a thrown plank
	if spin_axis.length() < 0.1:
		spin_axis = Vector3.RIGHT
	rb.angular_velocity = spin_axis.normalized() * randf_range(-2.5, 2.5) * (0.5 + kick * 0.15) \
		+ Vector3(randf_range(-0.6, 0.6), randf_range(-0.6, 0.6), randf_range(-0.6, 0.6))
	rb.add_collision_exception_with(car)
	var cref := car
	get_tree().create_timer(EXC_TIME).timeout.connect(func() -> void:
		if is_instance_valid(rb) and is_instance_valid(cref):
			rb.remove_collision_exception_with(cref))
	_register(rb, scene)


static func _hull_points(mesh: Mesh) -> PackedVector3Array:
	var key: int = mesh.get_instance_id()
	if _hull.has(key):
		return _hull[key]
	var pts := PackedVector3Array()
	var sh := mesh.create_convex_shape(true, true) as ConvexPolygonShape3D
	if sh != null:
		pts = sh.points
	_hull[key] = pts
	return pts


static func _local_box(root: Node3D) -> AABB:
	var out := AABB()
	var first := true
	var rel := root.global_transform.affine_inverse()
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var xf := rel * mi.global_transform
		var a := mi.get_aabb()
		for i in 8:
			var q := xf * a.get_endpoint(i)
			if first:
				out = AABB(q, Vector3.ZERO)
				first = false
			else:
				out = out.expand(q)
	return out


# ───────────── shared debris: cap + gradual cleanup ─────────────

static func _cap() -> int:
	var fps := Engine.get_frames_per_second()
	if fps >= 45.0:
		return MAX_DEBRIS
	return int(clampf(remap(fps, 20.0, 45.0, float(MIN_DEBRIS), float(MAX_DEBRIS)), float(MIN_DEBRIS), float(MAX_DEBRIS)))


static func _register(rb: RigidBody3D, scene: Node) -> void:
	_debris.append({"rb": rb, "born": Time.get_ticks_msec(), "fade": false})
	if _janitor == null or not is_instance_valid(_janitor) or not _janitor.is_inside_tree():
		_janitor = Janitor.new()
		_janitor.name = "TrafficDebrisJanitor"
		scene.add_child(_janitor)
	_janitor.set_process(true)
	# over the cap: the oldest pieces that still stand are pushed into a fast fade-out
	var live: Array = []
	for e in _debris:
		if is_instance_valid(e["rb"]) and not bool(e["fade"]):
			live.append(e)
	var over := live.size() - _cap()
	for i in range(maxi(over, 0)):
		_start_fade(live[i], FADE_FAST)
	while _debris.size() > HARD_TOTAL:   # hard ceiling (fading pieces count too): the oldest go at once
		var old: Dictionary = _debris.pop_front()
		if is_instance_valid(old["rb"]):
			(old["rb"] as Node).queue_free()


static func _start_fade(e: Dictionary, dur: float) -> void:
	e["fade"] = true
	if not is_instance_valid(e["rb"]):
		return
	var rb := e["rb"] as RigidBody3D
	var tw := rb.create_tween().set_parallel(true)   # the meshes shrink away instead of vanishing in one frame
	for ch in rb.get_children():
		if ch is MeshInstance3D:
			tw.tween_property(ch, "scale", (ch as Node3D).scale * 0.02, dur)
	tw.chain().tween_callback(rb.queue_free)


static func _clean(cam_pos: Vector3) -> void:
	var now := Time.get_ticks_msec()
	var keep: Array = []
	for e in _debris:
		if is_instance_valid(e["rb"]):
			keep.append(e)
	_debris = keep
	var cap := _cap()
	var soft := maxi(int(float(cap) * SOFT_FACTOR), 3)
	var live := 0
	for e in _debris:
		if not bool(e["fade"]):
			live += 1
	for e in _debris:   # oldest first
		var rb := e["rb"] as RigidBody3D
		var age := float(now - int(e["born"])) / 1000.0
		_ground_guard(rb, age)
		if bool(e["fade"]):
			continue
		var life := SETTLED_LIFE if rb.sleeping else MAX_LIFE
		if cam_pos.is_finite() and rb.global_position.distance_to(cam_pos) > FAR_DIST:
			life = minf(life, FAR_LIFE)
		if age >= life:
			_start_fade(e, FADE_NORMAL)
			live -= 1
		elif live > soft and age >= SOFT_MIN_AGE:
			_start_fade(e, FADE_SLOW)
			live -= 1


## Safety net: a piece that was pushed under the road (a crash, tunnelling) is lifted back onto it.
static func _ground_guard(rb: RigidBody3D, age: float) -> void:
	if rb.sleeping or age < 0.3:
		return
	var gy := float(rb.get_meta("gy", -1000.0))
	if rb.global_position.y >= gy - 0.3:
		return
	var p := rb.global_position
	p.y = gy + float(rb.get_meta("half_h", 0.1))
	rb.global_position = p
	var v := rb.linear_velocity
	v.y = maxf(v.y, 0.0)
	rb.linear_velocity = v


class Janitor extends Node:
	var _acc: float = 0.0

	func _process(delta: float) -> void:
		_acc += delta
		if _acc < TrafficCarBreak.CLEAN_TICK:
			return
		_acc = 0.0
		var vp := get_viewport()
		var cam: Camera3D = vp.get_camera_3d() if vp != null else null
		TrafficCarBreak._clean(cam.global_position if cam != null else Vector3.INF)
		if TrafficCarBreak._debris.is_empty():
			set_process(false)   # wakes up again with the next piece (_register)
