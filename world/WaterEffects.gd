extends Node
## SECTION 2 (water plan): ONE place that knows every body inside the water and tells the water shaders about the nearest ones.
##
## Who is tracked
##   * automatically, from the game's own groups: "player", "remote_player", "cars", "traffic_cars", "helicopters", "npc"
##   * anything else (falling crates, thrown items, boats ...): `WaterEffects.track(node, &"object")`, or just add the node to the
##     group "water_fx" (optional metas on the node: "water_fx_radius", "water_fx_height", "water_fx_bottom").
##
## What is computed for every body, every frame
##   * size      radius (m, footprint) + height (m); measured once from its collision shapes, else a default per kind
##   * velocity  smoothed world velocity (RigidBody velocity when it has one, else from the movement of the node)
##   * immersion `depth` = metres of the body below the water surface (waves included, WaterQuery.surface_y),
##               `immersion` = depth / height, 0..1
##   * events    signal entered_water / exited_water (section 3 makes the rings, spray and sound from these)
##
## What the shaders get (world/water_fx.gdshaderinc, max SLOTS_HARD_MAX slots, the closest `max_effects` bodies to the camera)
##   fx_count
##   fx_a[i] = (x, z, radius, immersion 0..1)
##   fx_b[i] = (dir.x, dir.z, horizontal speed m/s, depth m)           dir = direction of travel (unit, 0 when still)
##   fx_c[i] = (entry impact, seconds since it entered, kind id, body id)   entry impact = fall speed (m/s) when it hit the water
##
## SECTION 3 (done here too): what a body does to the water
##   * entry rings   entered_water / exited_water start a circular wave that runs outwards and fades (size + power from the body's size,
##                   fall speed and speed: big + fast = bigger, stronger ring). Up to RING_MAX rings, sent as rg_count / rg_a / rg_b.
##   * spray + sound a splash of spray particles and a splash sound at the entry point (the same sound / particles look as the sea's)
##   * ripples + wake are drawn by the shader straight from the fx_* arrays: ripples round every body, a V wake behind a moving one.
##
## SECTION 4 (done here too): slowdown in the water
##   Every tracked body gets a smoothed `slow` factor (1 = dry, lower the deeper it is in the water) and a drag coefficient.
##   * speed_factor(node): people, NPCs and cars. A wader slows from the knees (about 0.9 at knee depth, 0.67 at the waist, 0.45 at the chest).
##     A car slows gradually with its depth but never below 35 % engine power: it crawls and CAN drive out (it never drowns or stalls).
##   * drag_k(node): water drag (1/s) for cars (a force on the chassis, see vehicles/car/CarDriving.gd) and for loose bodies.
##   * loose RigidBody objects (kind object) get the drag from here (_physics_process); everything else asks speed_factor / drag_k.
##   Users of speed_factor: player/parts/PlayerPhysics.gd (wading), vehicles/car/CarDriving.gd, vehicles/traffic/TrafficCar.gd, world/npc/actor/NpcMotion.gd.
##   The swimmer keeps its own slowdown (player/SwimController.gd). Helicopters are never slowed.
##
## Performance knobs (section 5 puts them in the settings screen): `enabled`, `max_effects`, `range_m`.

const WaterQuery = preload("res://world/WaterQuery.gd")
const SeaWaves = preload("res://world/SeaWaves.gd")
const GS = preload("res://ui/GameSettings.gd")

const RING_MAX: int = 24                # must match WRG_MAX in world/water_fx.gdshaderinc
const RING_FADE: float = 0.55           # fade rate (1/s) of an entry ring: it lives about 3.85 / fade = 7 s
const TRAIL_FADE: float = 1.1           # fade rate of the rings a moving body leaves behind (about 3.5 s)
const TIME_WRAP: float = 600.0          # the shader clock wraps here
const SLOTS_HARD_MAX: int = 16          # must match WFX_MAX in world/water_fx.gdshaderinc
const SCAN_EVERY: float = 0.5           # seconds between two looks at the groups for new bodies
const FAR_TEST_EVERY: float = 0.5       # bodies beyond range_m only get their water test this often
const TELEPORT_SPEED: float = 90.0      # m/s: a jump faster than this is a teleport, not a speed
const VEL_SMOOTH: float = 12.0          # velocity smoothing (1/s)
const IN_DEPTH: float = 0.03            # m under the surface where a body counts as "in the water" ...
const OUT_DEPTH: float = 0.0            # ... and above which it counts as out again (a little hysteresis)

const PD_RING_MAX: int = 12             # must match pd_a[12] in world/surface_weather.gdshader (rings of wheels / feet in the rain puddles)
const PD_RING_LIFE: float = 1.3         # seconds a puddle ring lives (the shader fades it out by then)

const KIND_OBJECT: StringName = &"object"
const KIND_PLAYER: StringName = &"player"
const KIND_REMOTE: StringName = &"remote_player"
const KIND_CAR: StringName = &"car"
const KIND_TRAFFIC: StringName = &"traffic_car"
const KIND_HELI: StringName = &"heli"
const KIND_NPC: StringName = &"npc"

## kind id sent to the shader (fx_c.z)
const KIND_IDS: Dictionary = {
	&"object": 0.0, &"player": 1.0, &"remote_player": 1.0, &"car": 2.0, &"traffic_car": 2.0, &"heli": 3.0, &"npc": 4.0,
}
## radius, height, lowest point below the node origin (all in metres) when the shapes cannot be measured
const KIND_DEFAULTS: Dictionary = {
	&"object": Vector3(0.3, 0.6, 0.0), &"player": Vector3(0.38, 1.8, 0.0), &"remote_player": Vector3(0.38, 1.8, 0.0),
	&"car": Vector3(1.6, 1.5, 0.0), &"traffic_car": Vector3(1.6, 1.5, 0.0), &"heli": Vector3(2.0, 3.0, 0.0), &"npc": Vector3(0.35, 1.75, 0.0),
}
## group -> kind. The order matters: a node that is in two groups keeps the first kind.
const GROUPS: Array = [
	["player", &"player"], ["remote_player", &"remote_player"], ["cars", &"car"], ["traffic_cars", &"traffic_car"],
	["helicopters", &"heli"], ["npc", &"npc"], ["water_fx", &"object"],
]
## smaller = chosen earlier when there are more bodies than slots (distance / (1 + radius) * weight)
const KIND_WEIGHT: Dictionary = {&"player": 0.3, &"remote_player": 0.6, &"car": 0.6, &"traffic_car": 0.8, &"heli": 0.6, &"npc": 1.0, &"object": 1.0}

static var instance: Node = null

## Switches (section 5 connects them to the settings screen).
static var enabled: bool = true
static var max_effects: int = -1        # -1 = from the graphics preset (see _preset_cap); otherwise 0..SLOTS_HARD_MAX
static var range_m: float = 140.0       # bodies further than this from the camera send nothing to the shader
static var debug: bool = false          # true: the shaders paint a red disc under every effect (checks that this section works)

signal entered_water(info: Dictionary)  # pos (on the surface), radius, height, speed, fall_speed, vel, kind, node
signal exited_water(info: Dictionary)

class Rec extends RefCounted:
	var node: Node3D                    # the node the game owns (checked with is_instance_valid)
	var body: Node3D                    # the node that really moves (a car's chassis); same as node otherwise
	var kind: StringName = &"object"
	var id: int = 0
	var radius: float = 0.4
	var height: float = 1.0
	var bottom: float = 0.0             # lowest point relative to body origin (m)
	var pos: Vector3 = Vector3.ZERO
	var vel: Vector3 = Vector3.ZERO
	var started: bool = false
	var in_water: bool = false
	var depth: float = -1000.0
	var immersion: float = 0.0
	var impact: float = 0.0
	var entered_at: float = 0.0
	var far_t: float = 0.0
	var dist: float = 0.0
	var manual: bool = false            # added with track(): never dropped by the group scan
	var emit_t: float = 0.0             # seconds until the next ring of its trail
	var pud_t: float = 0.0              # seconds until the next puddle splash of this body (feet / wheels)
	var pud_i: int = 0                  # which wheel of a car splashes next
	var pud_snd_t: float = 0.0
	var wheel_in: int = 0               # bit i = wheel i of a car is inside a puddle (so a wheel that ENTERS gets its own burst)
	var wheel_t: PackedFloat32Array = PackedFloat32Array([0.0, 0.0, 0.0, 0.0])   # seconds until that wheel throws its next spray
	var wheel_rr: int = 0               # far cars test one wheel per step (round robin)
	var wake_t: float = 0.0             # seconds until the next bow-wave spray of a car driving through the water
	var wake_snd_t: float = 0.0
	var slow: float = 1.0               # section 4: speed factor from the depth in the water (smoothed)

var _wet_k: float = 0.0                # WeatherController.wetness() (rain puddles); refreshed twice a second
var _wet_poll: float = 0.0
var _pud_fx: int = 2                    # graphics setting "sky_fx"
var _recs: Dictionary = {}              # instance id -> Rec
var _mats: Array[ShaderMaterial] = []
var _scan_t: float = 0.0
var _clock: float = 0.0
var _last_count: int = 0
var _a: PackedVector4Array = PackedVector4Array()
var _b: PackedVector4Array = PackedVector4Array()
var _c: PackedVector4Array = PackedVector4Array()
var _cand: Array = []
var _rings: Array = []                  # {x, z, t0, power, size, decay}
var _last_rings: int = 0
var _shader_t: float = 0.0
var _ra: PackedVector4Array = PackedVector4Array()
var _rb: PackedVector4Array = PackedVector4Array()
var _sc: GDScript = null                # world/SeaController.gd, loaded on first use (it preloads this script)
var _fx_built: bool = false
var _spray: Array[CPUParticles3D] = []
var _spray_i: int = 0
var _wspray_s: Array[CPUParticles3D] = []   # wheel spray in puddles: small bursts ...
var _wspray_b: Array[CPUParticles3D] = []   # ... and big ones (fast car / a wheel that just entered)
var _wspray_si: int = 0
var _wspray_bi: int = 0
var _pd_rings: Array = []               # puddle rings: Vector4(x, z, start time, power)
var _pd_a: PackedVector4Array = PackedVector4Array()
var _pd_last: int = 0
var _wc: Node = null                    # the WeatherController (found in the wetness poll)
var _snd: Array[AudioStreamPlayer3D] = []
var _snd_i: int = 0


## Creates the one WaterEffects under `host` (or returns the existing one).
static func ensure(host: Node) -> Node:
	if instance != null and is_instance_valid(instance):
		return instance
	var fx: Node = ResourceTrace.load_res("res://world/WaterEffects.gd").new()
	fx.name = "WaterEffects"
	host.add_child(fx)
	return fx


## Registers a body from code. `radius` / `height` / `bottom` < 0 (radius, height) = measure from its collision shapes.
static func track(node: Node3D, kind: StringName = KIND_OBJECT, radius: float = -1.0, height: float = -1.0, bottom: float = 0.0) -> void:
	if instance == null or not is_instance_valid(instance) or node == null:
		return
	var fx: Node = instance
	fx.call("_add", node, kind, radius, height, bottom, true)


static func untrack(node: Node) -> void:
	if instance == null or not is_instance_valid(instance) or node == null:
		return
	instance.call("_remove", node.get_instance_id())


func _init() -> void:
	_a.resize(SLOTS_HARD_MAX)
	_b.resize(SLOTS_HARD_MAX)
	_c.resize(SLOTS_HARD_MAX)
	_ra.resize(RING_MAX)
	_rb.resize(RING_MAX)
	_pd_a.resize(PD_RING_MAX)


func _enter_tree() -> void:
	if instance == null or not is_instance_valid(instance):
		instance = self


func _exit_tree() -> void:
	if instance == self:
		instance = null
	if WaterQuery.fx_height.is_valid() and WaterQuery.fx_height.get_object() == self:
		WaterQuery.fx_height = Callable()


func _ready() -> void:
	process_priority = 200      # after the player, the cars and the NPCs have moved this frame
	WaterQuery.fx_height = Callable(self, "height_at")
	entered_water.connect(_on_entered)
	exited_water.connect(_on_exited)
	set_process(true)
	_prebuild_splash.call_deferred()   # build at load, not on the first splash


func _prebuild_splash() -> void:
	if not _fx_built and is_inside_tree():
		_build_splash_fx()


## Gives the shader material of a water surface (lake, river, sea) that wants the effect arrays.
func bind_material(mat: ShaderMaterial) -> void:
	if mat != null and not _mats.has(mat):
		_mats.append(mat)
		_push(mat, _last_count)


func unbind_material(mat: ShaderMaterial) -> void:
	_mats.erase(mat)


## How many effects the shaders get at most (0 = none). Also reads the preset when max_effects is -1.
static func effect_cap() -> int:
	if not enabled:
		return 0
	if max_effects >= 0:
		return mini(max_effects, SLOTS_HARD_MAX)
	return _preset_cap()


## very low / low -> 4, medium / custom -> 8, high / ultra -> 16 (same preset mapping as SeaController quality)
static func _preset_cap() -> int:
	var p: int = int(GS.get_value("preset"))
	if p <= 1:
		return 4
	if p == 3 or p == 4:
		return SLOTS_HARD_MAX
	return 8


# ───────────────────────────── bodies ─────────────────────────────

func _add(node: Node3D, kind: StringName, radius: float, height: float, bottom: float, manual: bool) -> void:
	var key: int = node.get_instance_id()
	if _recs.has(key):
		if manual:
			(_recs[key] as Rec).manual = true
		return
	var r := Rec.new()
	r.node = node
	r.id = key % 4096
	r.kind = kind
	r.manual = manual
	r.body = node
	# a car / helicopter moves its RigidBody "chassis", the node itself is only a holder
	if kind == KIND_CAR or kind == KIND_HELI:
		var ch: Variant = node.get("chassis")
		if ch is Node3D and is_instance_valid(ch as Node3D):
			r.body = ch as Node3D
	var def: Vector3 = KIND_DEFAULTS.get(kind, KIND_DEFAULTS[KIND_OBJECT])
	r.radius = def.x
	r.height = def.y
	r.bottom = def.z
	if kind != KIND_PLAYER and kind != KIND_REMOTE and kind != KIND_NPC:
		var ab: AABB = _shape_bounds(r.body)
		if ab.size.x > 0.05 and ab.size.y > 0.05:
			r.radius = (ab.size.x + ab.size.z) * 0.25
			r.height = ab.size.y
			r.bottom = ab.position.y
	if node.has_meta("water_fx_radius"):
		r.radius = float(node.get_meta("water_fx_radius"))
	if node.has_meta("water_fx_height"):
		r.height = float(node.get_meta("water_fx_height"))
	if node.has_meta("water_fx_bottom"):
		r.bottom = float(node.get_meta("water_fx_bottom"))
	if radius > 0.0:
		r.radius = radius
	if height > 0.0:
		r.height = height
	if bottom != 0.0:
		r.bottom = bottom
	r.radius = maxf(r.radius, 0.05)
	r.height = maxf(r.height, 0.05)
	_recs[key] = r


func _remove(key: int) -> void:
	_recs.erase(key)


## Box of all the collision shapes under `root`, in the local space of `root` (position only, rotation of the shapes ignored).
func _shape_bounds(root: Node3D) -> AABB:
	var box := AABB()
	var first: bool = true
	var inv: Transform3D = root.global_transform.affine_inverse() if root.is_inside_tree() else Transform3D.IDENTITY
	var stack: Array[Node] = [root]
	var guard: int = 0
	while not stack.is_empty() and guard < 200:
		guard += 1
		var n: Node = stack.pop_back()
		if n is CollisionShape3D and (n as CollisionShape3D).shape != null and not (n as CollisionShape3D).disabled:
			var cs := n as CollisionShape3D
			var half: Vector3 = Vector3.ZERO
			var sh: Shape3D = cs.shape
			if sh is BoxShape3D:
				half = (sh as BoxShape3D).size * 0.5
			elif sh is SphereShape3D:
				var sr: float = (sh as SphereShape3D).radius
				half = Vector3(sr, sr, sr)
			elif sh is CapsuleShape3D:
				var cr: float = (sh as CapsuleShape3D).radius
				half = Vector3(cr, (sh as CapsuleShape3D).height * 0.5, cr)
			elif sh is CylinderShape3D:
				var yr: float = (sh as CylinderShape3D).radius
				half = Vector3(yr, (sh as CylinderShape3D).height * 0.5, yr)
			else:
				var da: AABB = sh.get_debug_mesh().get_aabb() if sh != null else AABB()
				half = da.size * 0.5
			var xf: Transform3D = (inv * cs.global_transform) if cs.is_inside_tree() else cs.transform
			var bs: Basis = xf.basis
			half = Vector3(absf(bs.x.x) * half.x + absf(bs.y.x) * half.y + absf(bs.z.x) * half.z,
					absf(bs.x.y) * half.x + absf(bs.y.y) * half.y + absf(bs.z.y) * half.z,
					absf(bs.x.z) * half.x + absf(bs.y.z) * half.y + absf(bs.z.z) * half.z)
			var part := AABB(xf.origin - half, half * 2.0)
			box = part if first else box.merge(part)
			first = false
		for ch in n.get_children():
			stack.append(ch)
	return box


func _scan() -> void:
	# forget bodies that are gone
	for key in _recs.keys():
		var r: Rec = _recs[key]
		if not is_instance_valid(r.node) or not r.node.is_inside_tree():
			_recs.erase(key)
	var tree: SceneTree = get_tree()
	for g in GROUPS:
		for n in tree.get_nodes_in_group(String(g[0])):
			if n is Node3D and not _recs.has(n.get_instance_id()):
				_add(n as Node3D, g[1], -1.0, -1.0, 0.0, false)


# ───────────────────────────── every frame ─────────────────────────────

func _process(delta: float) -> void:
	var cap: int = effect_cap()
	if cap <= 0:
		if not _pd_rings.is_empty():
			_pd_rings.clear()
			_pd_push()
		if _last_count > 0 or _last_rings > 0:
			_last_count = 0
			_last_rings = 0
			for m in _mats:
				_push(m, 0)
		_recs.clear()
		_rings.clear()
		return
	_clock += delta
	_wet_poll -= delta
	if _wet_poll <= 0.0:
		_wet_poll = 0.5
		var wc: Node = get_tree().get_first_node_in_group("weather_controller")
		_wc = wc
		_wet_k = float(wc.call("wetness")) if wc != null and wc.has_method("wetness") else 0.0
		_pud_fx = int(ResourceTrace.load_res("res://ui/GameSettings.gd").call("get_value", "sky_fx"))
	_scan_t -= delta
	if _scan_t <= 0.0:
		_scan_t = SCAN_EVERY
		_scan()
	var cam: Camera3D = get_viewport().get_camera_3d()
	var cam_pos: Vector3 = cam.global_position if cam != null else Vector3.ZERO
	var has_cam: bool = cam != null
	var range2: float = range_m * range_m
	_cand.clear()
	var dead: Array = []
	for key in _recs:
		var r: Rec = _recs[key]
		if not is_instance_valid(r.node) or not r.node.is_inside_tree() or not is_instance_valid(r.body):
			dead.append(key)
			continue
		if not _is_active(r):
			if r.in_water:
				_leave(r)
			r.started = false
			r.slow = 1.0
			continue
		_step_rec(r, delta)
		var d2: float = r.pos.distance_squared_to(cam_pos) if has_cam else 0.0
		r.dist = sqrt(d2)
		var near: bool = d2 <= range2
		if near and _wet_k > 0.05 and _pud_fx >= 1 and r.kind != KIND_OBJECT and r.kind != KIND_HELI and not r.in_water:
			_puddle_step(r, delta)
		if not near:
			r.far_t -= delta
			if r.far_t > 0.0:
				continue
			r.far_t = FAR_TEST_EVERY
		_test_water(r, near)
		r.slow = lerpf(r.slow, _slow_target(r), 1.0 - exp(-6.0 * delta))
		if near and r.in_water:
			_cand.append(r)
			_trail_ring(r, delta)
	for key in dead:
		_recs.erase(key)
	_pd_push()
	# the closest `cap` bodies (big and important ones count as a bit closer)
	var picked: Array = _cand
	if picked.size() > cap:
		# PERF: partial selection of the `cap` best (lowest score) bodies: no full sort and no new lambda per frame (cap <= 16)
		var best: Array = []
		var best_s: PackedFloat32Array = PackedFloat32Array()
		for r2 in picked:
			var sc: float = _score(r2 as Rec)
			if best.size() == cap and sc >= best_s[cap - 1]:
				continue
			var k: int = best.size() if best.size() < cap else cap - 1
			while k > 0 and best_s[k - 1] > sc:
				if k < best.size():
					best[k] = best[k - 1]
					best_s[k] = best_s[k - 1]
				else:
					best.append(best[k - 1])
					best_s.append(best_s[k - 1])
				k -= 1
			if k < best.size():
				best[k] = r2
				best_s[k] = sc
			else:
				best.append(r2)
				best_s.append(sc)
		picked = best
	var n_fx: int = picked.size()   # (the picked list is only what the shader gets: the slowdown above covers every body)
	var n_r: int = _pack_rings()
	if n_fx == 0 and _last_count == 0 and n_r == 0 and _last_rings == 0:
		return
	_last_rings = n_r
	_shader_t = fposmod(_clock, TIME_WRAP)
	for i in range(n_fx):
		var r: Rec = picked[i]
		var spd: float = Vector2(r.vel.x, r.vel.z).length()
		var dir: Vector2 = Vector2(r.vel.x, r.vel.z) / spd if spd > 0.05 else Vector2.ZERO
		_a[i] = Vector4(r.pos.x, r.pos.z, r.radius, r.immersion)
		_b[i] = Vector4(dir.x, dir.y, spd, maxf(r.depth, 0.0))
		_c[i] = Vector4(r.impact, minf(_clock - r.entered_at, 99.0), float(KIND_IDS.get(r.kind, 0.0)), float(r.id))
	for i in range(n_fx, SLOTS_HARD_MAX):
		_a[i] = Vector4.ZERO
		_b[i] = Vector4.ZERO
		_c[i] = Vector4.ZERO
	_last_count = n_fx
	for m in _mats:
		_push(m, n_fx)


func _score(r: Rec) -> float:
	return r.dist / (1.0 + r.radius) * float(KIND_WEIGHT.get(r.kind, 1.0))


## A body that is hidden away (a driver sitting in a car, a dead NPC, a car parked in a garage ...) sends nothing.
func _is_active(r: Rec) -> bool:
	var n: Node3D = r.node
	if not n.is_visible_in_tree():
		return false
	if r.kind == KIND_PLAYER:
		var busy: Variant = n.get("car_busy")
		if busy != null and bool(busy):
			return false     # the car itself is tracked
	return true


func _step_rec(r: Rec, delta: float) -> void:
	var p: Vector3 = r.body.global_position
	var raw: Vector3 = Vector3.ZERO
	if r.body is RigidBody3D:
		raw = (r.body as RigidBody3D).linear_velocity
	elif r.started and delta > 0.0001:
		raw = (p - r.pos) / delta
	if not r.started:
		r.started = true
		r.vel = Vector3.ZERO
	elif raw.length() > TELEPORT_SPEED:
		r.vel = Vector3.ZERO   # teleport / respawn: not a speed
	else:
		r.vel = r.vel.lerp(raw, 1.0 - exp(-VEL_SMOOTH * delta))
	r.pos = p


func _test_water(r: Rec, report: bool) -> void:
	var probe := Vector3(r.pos.x, r.pos.y, r.pos.z)
	var sy: float = WaterQuery.surface_y(probe, false)   # without our own waves: they must not make the body flicker in and out
	if sy <= WaterQuery.NO_WATER * 0.5:
		r.depth = -1000.0
		r.immersion = 0.0
		if r.in_water:
			_leave(r)
		return
	r.depth = sy - (r.pos.y + r.bottom)
	var was: bool = r.in_water
	if not was and r.depth > IN_DEPTH:
		r.in_water = true
		r.entered_at = _clock
		r.impact = maxf(-r.vel.y, 0.0)
		if report:
			entered_water.emit(_info(r, sy))
	elif was and r.depth < OUT_DEPTH:
		_leave(r, sy)
		return
	r.immersion = clampf(r.depth / r.height, 0.0, 1.0) if r.in_water else 0.0


func _leave(r: Rec, surface: float = NAN) -> void:
	r.in_water = false
	r.immersion = 0.0
	if is_nan(surface):
		surface = WaterQuery.surface_y(r.pos, false)
	exited_water.emit(_info(r, surface))


func _info(r: Rec, surface: float) -> Dictionary:
	return {
		"pos": Vector3(r.pos.x, surface, r.pos.z), "radius": r.radius, "height": r.height,
		"speed": Vector2(r.vel.x, r.vel.z).length(), "fall_speed": maxf(-r.vel.y, 0.0), "vel": r.vel,
		"kind": r.kind, "node": r.node, "depth": r.depth,
	}


## Used by section 3 / 4: how deep (m) and how much (0..1) the body of `node` is in the water right now. Not tracked -> depth -1000.
static func depth_of(node: Node) -> float:
	if instance == null or not is_instance_valid(instance) or node == null:
		return -1000.0
	var r: Variant = (instance.get("_recs") as Dictionary).get(node.get_instance_id())
	return (r as Rec).depth if r != null else -1000.0


static func immersion_of(node: Node) -> float:
	if instance == null or not is_instance_valid(instance) or node == null:
		return 0.0
	var r: Variant = (instance.get("_recs") as Dictionary).get(node.get_instance_id())
	return (r as Rec).immersion if r != null else 0.0


func _push(mat: ShaderMaterial, count: int) -> void:
	if mat == null:
		return
	mat.set_shader_parameter("fx_count", count)
	mat.set_shader_parameter("fx_a", _a)
	mat.set_shader_parameter("fx_b", _b)
	mat.set_shader_parameter("fx_c", _c)
	mat.set_shader_parameter("rg_count", _last_rings)
	mat.set_shader_parameter("fx_time", _shader_t)
	mat.set_shader_parameter("rg_a", _ra)
	mat.set_shader_parameter("rg_b", _rb)
	mat.set_shader_parameter("fx_debug", 1.0 if debug else 0.0)


# ───────────────────────────── section 3: rings, spray, sound ─────────────────────────────

## Ring strength 0..1.5 from the size and the speed of the body: bigger and faster = stronger.
static func ring_power(radius: float, speed: float, fall_speed: float) -> float:
	var impact: float = maxf(fall_speed, speed * 0.6)
	return clampf(impact / 6.0 * sqrt(maxf(radius, 0.1) / 0.5), 0.0, 1.5)


func _on_entered(info: Dictionary) -> void:
	var size: float = float(info["radius"])
	var power: float = ring_power(size, float(info["speed"]), float(info["fall_speed"]))
	if power < 0.1:
		return
	var pos: Vector3 = info["pos"]
	_add_ring(pos, power, size)
	_splash(pos, power, size, info["kind"])


func _on_exited(info: Dictionary) -> void:
	var size: float = float(info["radius"])
	var power: float = ring_power(size, float(info["speed"]), 0.0) * 0.4
	if power >= 0.1:
		_add_ring(info["pos"], power, size)


func _add_ring(pos: Vector3, power: float, size: float, decay: float = RING_FADE) -> void:
	var cap: int = clampi(int(effect_cap() * 1.5), 3, RING_MAX)   # 4 / 8 / 16 effects -> 6 / 12 / 24 rings
	while _rings.size() >= cap:
		var drop: int = 0
		for k in range(_rings.size()):   # the oldest trail ring goes first, then the oldest ring
			if float((_rings[k] as Dictionary)["decay"]) > RING_FADE:
				drop = k
				break
		_rings.remove_at(drop)
	_rings.append({"x": pos.x, "z": pos.z, "t0": _clock, "power": power, "size": size, "decay": decay})


## A body that moves in the water keeps sending out rings: each one spreads and fades on its own after the body has moved on.
func _trail_ring(r: Rec, delta: float) -> void:
	r.emit_t -= delta
	var sp: float = Vector2(r.vel.x, r.vel.z).length()
	if sp <= 0.6 or r.emit_t > 0.0:
		return
	r.emit_t = clampf(0.9 / (0.6 + sp * 0.25), 0.18, 0.7)
	var pw: float = clampf(sp / 6.0 * sqrt(maxf(r.radius, 0.1) / 0.5) * 0.6, 0.0, 0.9) * (0.4 + 0.6 * r.immersion)
	if pw >= 0.05:
		_add_ring(r.pos, pw, r.radius, TRAIL_FADE)


## Drops the old rings and fills the arrays for the shader. Returns how many rings are alive.
func _pack_rings() -> int:
	var i: int = 0
	while i < _rings.size():
		var rg0: Dictionary = _rings[i]
		if _clock - float(rg0["t0"]) > 3.85 / float(rg0["decay"]):
			_rings.remove_at(i)
		else:
			i += 1
	var n: int = mini(_rings.size(), RING_MAX)
	for k in range(RING_MAX):
		if k < n:
			var rg: Dictionary = _rings[k]
			_ra[k] = Vector4(float(rg["x"]), float(rg["z"]), _clock - float(rg["t0"]), float(rg["power"]))
			_rb[k] = Vector4(float(rg["size"]), float(rg["decay"]), 0.0, 0.0)
		else:
			_ra[k] = Vector4.ZERO
			_rb[k] = Vector4.ZERO
	return n


func _sea_ctl() -> Variant:
	if _sc == null:
		_sc = ResourceTrace.load_res("res://world/SeaController.gd")
	var inst: Variant = _sc.get("instance")
	return inst if (inst != null and is_instance_valid(inst)) else null


func _build_splash_fx() -> void:
	_fx_built = true
	if _sc == null:
		_sc = ResourceTrace.load_res("res://world/SeaController.gd")
	var bus: StringName = _sc.call("_bus_name")
	var stream: AudioStreamWAV = _sc.call("_make_splash_sound")
	for i in range(4):
		var sp := AudioStreamPlayer3D.new()
		sp.stream = stream
		sp.bus = bus
		sp.unit_size = 8.0
		sp.max_distance = 70.0
		add_child(sp)
		_snd.append(sp)
	var mat: StandardMaterial3D = _sc.call("_puff_material", true)
	var ramp := Gradient.new()
	ramp.offsets = PackedFloat32Array([0.0, 0.2, 1.0])
	ramp.colors = PackedColorArray([Color(0.85, 0.95, 1, 0.0), Color(0.85, 0.95, 1, 0.55), Color(0.85, 0.95, 1, 0.0)])
	for i in range(10):
		var p := CPUParticles3D.new()
		p.one_shot = true
		p.emitting = false
		p.amount = 14
		p.lifetime = 0.7
		p.explosiveness = 0.95
		p.local_coords = false
		p.direction = Vector3.UP
		p.spread = 40.0
		p.gravity = Vector3(0.0, -12.0, 0.0)
		p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
		p.color_ramp = ramp
		var q := QuadMesh.new()
		q.size = Vector2(0.14, 0.14)
		p.mesh = q
		p.material_override = mat
		p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(p)
		_spray.append(p)


## Spray + entry sound at `pos` on the water. The swimmer in the sea already gets its own splash from SwimController.
func _splash(pos: Vector3, power: float, size: float, kind: StringName, with_sound: bool = true) -> void:
	if kind == KIND_PLAYER and _sea_ctl() != null:
		return
	if not _fx_built:
		_build_splash_fx()
	var p: CPUParticles3D = _spray[_spray_i]
	_spray_i = (_spray_i + 1) % _spray.size()
	var pw: float = clampf(power, 0.1, 1.5)
	p.global_position = pos
	p.amount = int(8.0 + 14.0 * pw)
	p.emission_sphere_radius = 0.15 + size * 0.5
	p.initial_velocity_min = 0.8 + 1.4 * pw
	p.initial_velocity_max = 1.6 + 2.6 * pw
	p.scale_amount_min = 0.25 * (0.6 + 0.4 * size)
	p.scale_amount_max = 0.55 * (0.6 + 0.4 * size)
	p.restart()
	p.emitting = true
	if not with_sound:
		return
	var sp: AudioStreamPlayer3D = _snd[_snd_i]
	_snd_i = (_snd_i + 1) % _snd.size()
	sp.global_position = pos
	sp.volume_db = linear_to_db(pw) - 9.0
	sp.pitch_scale = clampf(randf_range(0.85, 1.2) / (0.8 + 0.25 * size), 0.5, 1.6)
	sp.play()


## Height (m) the bodies in the water add to the surface at world x / z. The SAME formula as wfx_eval() in world/water_fx.gdshaderinc
## (without the mesh filtering): swimmers and floating things use it through WaterQuery.surface_y, so they ride the 3D waves.
func height_at(x: float, z: float) -> float:
	if _last_count == 0 and _last_rings == 0:
		return 0.0
	var p := Vector2(x, z)
	var h: float = 0.0
	for i in range(_last_rings):
		var a: Vector4 = _ra[i]
		var b: Vector4 = _rb[i]
		var size: float = maxf(b.x, 0.2)
		var d: float = p.distance_to(Vector2(a.x, a.y))
		var wl: float = 1.2 + 0.9 * size
		var front: float = size * 0.8 + (1.8 + 0.5 * size) * a.z
		var xx: float = d - front
		var w: float = wl * (1.1 + 0.12 * a.z)
		if absf(xx) < w * 3.0:
			var env: float = exp(-a.z * b.y) * smoothstep(0.0, 0.06, a.z)
			var amp: float = 0.18 * a.w * env / sqrt(1.0 + front * 0.8)
			h += amp * cos(TAU / wl * xx) * exp(-xx * xx / (2.0 * w * w))
	for j in range(_last_count):
		var fa: Vector4 = _a[j]
		var fb: Vector4 = _b[j]
		var q: Vector2 = p - Vector2(fa.x, fa.y)
		var r: float = fa.z
		var dd: float = q.length()
		if dd > 30.0 + 10.0 * r:
			continue
		var spd: float = fb.z
		var act: float = maxf(clampf(spd / 4.0, 0.0, 1.5), 0.15) * (0.35 + 0.65 * fa.w)
		var wl2: float = 1.0 + 0.8 * r
		var k: float = TAU / wl2
		h += 0.08 * (0.5 + r) * act * sin(k * dd - k * 1.5 * _shader_t) * exp(-maxf(dd - r, 0.0) / (2.0 + 1.5 * r)) * smoothstep(r * 0.6, r * 1.1, dd)
		if spd > 0.7:
			var dir := Vector2(fb.x, fb.y)
			var behind: float = -q.dot(dir)
			var across: float = q.dot(Vector2(-dir.y, dir.x))
			if behind > 0.3 * r and behind < 25.0 + 8.0 * r:
				var arm: float = 0.30 * behind + 0.7 * r
				var v: float = absf(across) - arm
				var sw: float = 0.45 + 0.07 * behind
				var fade: float = exp(-behind / (9.0 + 5.0 * r)) * smoothstep(0.7, 3.0, spd) * fa.w
				var amp2: float = 0.12 * (0.5 + r) * minf(spd / 6.0, 1.6)
				var stripes: float = 0.55 + 0.45 * cos(behind * 2.2 / (0.6 + 0.4 * r))
				h += amp2 * fade * stripes * exp(-v * v / (sw * sw))
				h -= 0.4 * amp2 * fade * exp(-across * across / (r * r + 0.2))
	return h


# ───────────────────────────── section 4: slowdown ─────────────────────────────

func _slow_target(r: Rec) -> float:
	if not r.in_water:
		return 1.0
	match r.kind:
		KIND_PLAYER, KIND_REMOTE, KIND_NPC:
			return 1.0 - 0.55 * smoothstep(0.08, 0.75, r.immersion)
		KIND_CAR, KIND_TRAFFIC:
			return 1.0 - 0.65 * smoothstep(0.5, 0.85, r.immersion)   # cars: no slowdown until the water fills HALF of the car, then it ramps up
	return 1.0


func _drag_of(r: Rec) -> float:
	if not r.in_water:
		return 0.0
	match r.kind:
		KIND_CAR, KIND_TRAFFIC:
			return 1.4 * smoothstep(0.5, 0.85, r.immersion)   # cars: drag only once half of the car is under water
		KIND_OBJECT:
			return 2.0 * r.immersion
	return 0.0


func _rec_of(node: Node) -> Rec:
	if node == null:
		return null
	return _recs.get(node.get_instance_id()) as Rec


## 1 = no slowdown, lower = slower, by how deep the body is in the water (see the section 4 notes at the top). Untracked body: 1.
static func speed_factor(node: Node) -> float:
	if instance == null or not is_instance_valid(instance) or not enabled:
		return 1.0
	var r: Rec = instance.call("_rec_of", node)
	return r.slow if r != null else 1.0


## Water drag (1/s): a force of -velocity * mass * drag_k is what the water takes from the body. 0 when dry / not tracked.
static func drag_k(node: Node) -> float:
	if instance == null or not is_instance_valid(instance) or not enabled:
		return 0.0
	var r: Rec = instance.call("_rec_of", node)
	return float(instance.call("_drag_of", r)) if r != null else 0.0


## Loose RigidBody objects (kind object) in the water: the drag slows them down gradually (cars do it in CarDriving, they own their forces).
func _physics_process(delta: float) -> void:
	if not enabled:
		return
	for key in _recs:
		var r: Rec = _recs[key]
		if (r.kind == KIND_CAR or r.kind == KIND_TRAFFIC) and r.in_water and r.immersion > 0.10:
			_wake_spray(r, delta)
		if not r.in_water or not (r.body is RigidBody3D) or r.kind == KIND_HELI:
			continue
		var rb: RigidBody3D = r.body as RigidBody3D
		if rb.freeze or rb.is_in_group("boats"):
			continue
		var car := r.kind == KIND_CAR or r.kind == KIND_TRAFFIC
		var imm := clampf(r.immersion, 0.0, 1.0)
		var g := 9.81 * rb.gravity_scale
		var sea := WaterQuery.wave_func.is_valid()
		# loose things float; cars only get lighter (they can still drive out). The slope of the wave carries both.
		var lift := g * imm * (0.45 if car else 1.6)
		var push := Vector3.ZERO
		if sea:
			var s := SeaWaves.slope(r.pos.x, r.pos.z)
			push = Vector3(-s.x, 0.0, -s.y) * g * imm * (0.5 if car else 1.0)
		if not car:
			push.y = -rb.linear_velocity.y * 3.0 * imm   # settles instead of bouncing
		rb.sleeping = false
		rb.apply_central_force((Vector3.UP * lift + push) * rb.mass)
		if not car:
			var f: float = exp(-_drag_of(r) * delta)
			rb.linear_velocity *= f
			rb.angular_velocity *= f


## A car (or traffic car) driving through the water throws a bow wave of spray in front of it, and the water splashes / rushes (quietly, every half second).
## Off on the low "sky_fx" graphics setting.
func _wake_spray(r: Rec, delta: float) -> void:
	var spd: float = Vector2(r.vel.x, r.vel.z).length()
	if spd < 4.0:
		return
	r.wake_t -= delta
	if r.wake_t > 0.0:
		return
	if int(ResourceTrace.load_res("res://ui/GameSettings.gd").call("get_value", "sky_fx")) < 1:
		r.wake_t = 1.0
		return
	r.wake_t = 0.10
	r.wake_snd_t -= 0.10
	var fwd := Vector3(r.vel.x, 0.0, r.vel.z).normalized()
	var wp: Vector3 = r.pos + fwd * r.radius * 0.9
	wp.y = WaterQuery.surface_y(wp, false)
	var power: float = clampf(spd / 24.0, 0.15, 1.1)
	var snd: bool = r.wake_snd_t <= 0.0
	if snd:
		r.wake_snd_t = 0.5
	_splash(wp, power * (0.55 if snd else 0.4), r.radius * 0.5, r.kind, snd)


## Rain puddles: walking / running / driving through a puddle (world/PuddleQuery.gd = the same puddles the ground shader draws) throws up spray, the harder
## (faster) the more, plays a splash and makes rings on the water (the ground shader draws them). Off when the graphics setting "sky_fx" is low, and when it is not wet.
## A car does it per wheel (see _puddle_car); people at their feet.
func _puddle_step(r: Rec, delta: float) -> void:
	var spd: float = Vector2(r.vel.x, r.vel.z).length()
	if r.kind == KIND_CAR or r.kind == KIND_TRAFFIC:
		_puddle_car(r, delta, spd)
		return
	if spd < 1.3:
		return
	r.pud_t -= delta
	if r.pud_t > 0.0:
		return
	r.pud_t = 0.30
	var pos: Vector3 = r.pos
	var power: float = clampf(spd / 8.0, 0.10, 0.85)   # a walk barely splashes, a sprint throws water up
	var amt: float = PuddleQuery.amount(pos.x, pos.z, _wet_k, pos.y)
	if amt < 0.35:
		return
	r.pud_snd_t -= r.pud_t
	var snd: bool = r.pud_snd_t <= 0.0
	if snd:
		r.pud_snd_t = 0.0
	_splash(pos, power * amt, 0.22, KIND_OBJECT, snd)
	_pd_ring(pos, clampf(power * 0.8, 0.15, 0.7))


## A car in the rain: EVERY wheel that is inside a puddle throws water out to its own side, the amount follows the speed. A wheel that just entered the puddle
## gives one big burst + a ring; while it stays in, it sprays regularly and leaves rings. The player's car tests all 4 wheels every 60 ms; traffic cars and
## far cars test one wheel per step (cheap: the puddle formula is noise maths).
func _puddle_car(r: Rec, delta: float, spd: float) -> void:
	if spd < 2.0:
		r.wheel_in = 0
		return
	r.pud_t -= delta
	if r.pud_t > 0.0:
		return
	var full: bool = r.kind == KIND_CAR and r.dist < 60.0
	var tick: float = 0.06 if full else 0.10
	r.pud_t = tick
	r.pud_snd_t -= tick
	var ht: float = 0.85
	var wb: float = 2.9
	var prof: Variant = r.node.get("_prof") if r.node != null else null
	if prof is Dictionary:
		ht = float((prof as Dictionary).get("half_track", ht))
		wb = float((prof as Dictionary).get("wheelbase", wb))
	var bas: Basis = r.body.global_transform.basis
	var fwd := Vector3(r.vel.x, 0.0, r.vel.z) / spd
	var base_pw: float = clampf(spd / 17.0, 0.12, 1.3)
	var first: int = 0
	var count: int = 4
	if not full:
		first = r.wheel_rr
		count = 1
		r.wheel_rr = (r.wheel_rr + 1) % 4
	var dt_w: float = tick if full else tick * 4.0   # time since this wheel was looked at
	for k in range(count):
		var i: int = first + k
		var sx: float = 1.0 if (i % 2) == 0 else -1.0
		var sz: float = 1.0 if (i / 2) % 2 == 0 else -1.0
		var pos: Vector3 = r.pos + bas.x * ht * sx + bas.z * wb * 0.5 * sz
		pos.y = r.pos.y + r.bottom
		var bit: int = 1 << i
		var amt: float = PuddleQuery.amount(pos.x, pos.z, _wet_k, pos.y)
		if amt < 0.35:
			r.wheel_in &= ~bit
			continue
		var was_in: bool = (r.wheel_in & bit) != 0
		r.wheel_in |= bit
		var gap: float = clampf(0.30 - spd * 0.006, 0.12, 0.30)   # faster = more often
		r.wheel_t[i] -= dt_w
		var out: Vector3 = bas.x * sx
		if not was_in:
			_wheel_spray(pos, out, fwd, base_pw * amt * 1.3, true)
			_pd_ring(pos, clampf(0.25 + base_pw * 0.7, 0.25, 0.95))
			r.wheel_t[i] = gap
			if r.pud_snd_t <= 0.0:
				r.pud_snd_t = 0.25
				_splash_sound(pos, base_pw * amt, 0.45)
		elif r.wheel_t[i] <= 0.0:
			r.wheel_t[i] = gap
			_wheel_spray(pos, out, fwd, base_pw * amt * 0.8, false)
			if (int(_clock * 10.0) + i) % 2 == 0:   # every other spray also leaves a ring behind
				_pd_ring(pos, clampf(0.15 + base_pw * 0.45, 0.15, 0.6))


## One ring on the puddle surface (drawn by world/surface_weather.gdshader). The oldest ring goes when all slots are used.
func _pd_ring(pos: Vector3, power: float) -> void:
	if _pud_fx < 1:
		return
	while _pd_rings.size() >= PD_RING_MAX:
		_pd_rings.remove_at(0)
	_pd_rings.append(Vector4(pos.x, pos.z, _clock, power))


## Sends the living rings to the ground material (nothing is sent while there are none).
func _pd_push() -> void:
	var n: int = 0
	var i: int = 0
	while i < _pd_rings.size():
		var rg: Vector4 = _pd_rings[i]
		var age: float = _clock - rg.z
		if age > PD_RING_LIFE:
			_pd_rings.remove_at(i)
			continue
		_pd_a[n] = Vector4(rg.x, rg.y, age, rg.w)
		n += 1
		i += 1
	if n == 0 and _pd_last == 0:
		return
	_pd_last = n
	if _wc != null and is_instance_valid(_wc) and _wc.has_method("set_puddle_rings"):
		_wc.call("set_puddle_rings", _pd_a, n)


## Splash sound only (the same sound as _splash, without particles).
func _splash_sound(pos: Vector3, power: float, size: float) -> void:
	if not _fx_built:
		_build_splash_fx()
	var sp: AudioStreamPlayer3D = _snd[_snd_i]
	_snd_i = (_snd_i + 1) % _snd.size()
	sp.global_position = pos
	sp.volume_db = linear_to_db(clampf(power, 0.1, 1.5)) - 9.0
	sp.pitch_scale = clampf(randf_range(0.85, 1.2) / (0.8 + 0.25 * size), 0.5, 1.6)
	sp.play()


## Water thrown out by ONE wheel: up, to the side of the car and a little backwards. `power` follows the speed. Two pools (small / big) with a fixed particle
## count each, so nothing is re-allocated while driving.
func _wheel_spray(pos: Vector3, out: Vector3, fwd: Vector3, power: float, burst: bool) -> void:
	if _pud_fx < 1:
		return
	if _wspray_s.is_empty():
		_build_wheel_fx()
	var pw: float = clampf(power, 0.08, 1.4)
	var p: CPUParticles3D
	if burst or pw > 0.55:
		p = _wspray_b[_wspray_bi]
		_wspray_bi = (_wspray_bi + 1) % _wspray_b.size()
	else:
		p = _wspray_s[_wspray_si]
		_wspray_si = (_wspray_si + 1) % _wspray_s.size()
	p.global_position = pos
	p.direction = (out * 0.95 + Vector3.UP * 0.85 - fwd * 0.30).normalized()
	p.initial_velocity_min = 1.0 + 2.2 * pw
	p.initial_velocity_max = 1.8 + 3.8 * pw
	p.scale_amount_min = 0.35 + 0.35 * pw
	p.scale_amount_max = 0.70 + 0.70 * pw
	p.restart()
	p.emitting = true


func _build_wheel_fx() -> void:
	if _sc == null:
		_sc = ResourceTrace.load_res("res://world/SeaController.gd")
	var mat: StandardMaterial3D = _sc.call("_puff_material", true)
	var ramp := Gradient.new()
	ramp.offsets = PackedFloat32Array([0.0, 0.2, 1.0])
	ramp.colors = PackedColorArray([Color(0.85, 0.95, 1, 0.0), Color(0.85, 0.95, 1, 0.50), Color(0.85, 0.95, 1, 0.0)])
	var strong: bool = _pud_fx >= 2   # weak graphics preset: fewer particles
	for big in [false, true]:
		for _n in range(8):
			var p := CPUParticles3D.new()
			p.one_shot = true
			p.emitting = false
			p.amount = (12 if strong else 7) if big else (6 if strong else 4)
			p.lifetime = 0.6
			p.explosiveness = 0.9
			p.local_coords = false
			p.spread = 28.0
			p.gravity = Vector3(0.0, -11.0, 0.0)
			p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
			p.emission_sphere_radius = 0.12
			p.color_ramp = ramp
			var q := QuadMesh.new()
			q.size = Vector2(0.30, 0.30)
			p.mesh = q
			p.material_override = mat
			p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(p)
			if big:
				_wspray_b.append(p)
			else:
				_wspray_s.append(p)
