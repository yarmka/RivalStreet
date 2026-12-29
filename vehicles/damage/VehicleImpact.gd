class_name VehicleImpact
extends Node
## Section 2: a moving car hits citizens (run-over). One child node on every car.
## AUTHORITY: it runs only where the car is simulated: the driver's device for a player car, the HOST for a traffic car.
## Host / offline: applies the hit to the citizen directly. Guest driver: reports it to the host (LanNet.client_npc_car), the host
## validates and applies it ONCE, then tells everybody (host_npc_car). A per-citizen cooldown stops the same contact being counted twice.

const BloodStains = preload("res://world/BloodStains.gd")
const PathData = preload("res://world/npc/NpcPathData.gd")
const MIN_SPEED := 0.56     # m/s (= 2 km/h): from this speed a car hit throws a citizen / player down (ragdoll)
const COOLDOWN := 1.5
const REACH := 0.35         # citizen body radius added to the car box
var car: Node3D
var _cd: Dictionary = {}    # citizen instance id -> seconds left


static func attach(c: Node3D) -> void:
	var v := VehicleImpact.new()
	v.name = "VehicleImpact"
	v.car = c
	c.add_child(v)


## 0..1 from speed (m/s) and car mass (kg). ~57 km/h with a 1500 kg car = 1.
static func severity(speed: float, mass: float) -> float:
	return clampf((speed - MIN_SPEED) / (16.0 - MIN_SPEED) * sqrt(mass / 1500.0), 0.0, 1.0)


static func damage(sev: float) -> float:
	return lerpf(12.0, 160.0, pow(sev, 1.15))     # a citizen has 100 HP: ~40 km/h and up kills


static var _npc_frame: int = -1
static var _npc_list: Array[Node] = []


## The citizen list is built ONCE per physics frame and shared by every car (was: one new array per car per step, 25+ cars).
func _npcs() -> Array[Node]:
	var fr: int = Engine.get_physics_frames()
	if fr != _npc_frame:
		_npc_frame = fr
		_npc_list = get_tree().get_nodes_in_group("npc")
	return _npc_list


func _info() -> Dictionary:
	if car is CarVehicle:
		if not bool(car.get("_drive")) or bool(car.get("_remote")):
			return {}
		var ch: RigidBody3D = car.get("chassis")
		if ch == null:
			return {}
		return {"vel": ch.linear_velocity, "xf": ch.global_transform, "center": ch.global_position,
			"half": Vector2((car as CarVehicle).half_track + 0.1, (car as CarVehicle).real_length * 0.5), "mass": (car as CarVehicle).p_mass}
	if car is MotoBike:
		var m := car as MotoBike
		if m.freeze:
			return {}
		return {"vel": m.linear_velocity, "xf": m.global_transform, "center": m.global_position,
			"half": Vector2(0.35, 1.1), "mass": MotoBike.MASS}
	if car is TrafficCar:
		var t := car as TrafficCar
		if t.puppet or t.wrecked or t.model == null:
			return {}
		var sz: Vector3 = t.model.info["size"]
		return {"vel": t.forward() * t.speed, "xf": t.global_transform, "center": t.global_transform * t.model.box_center(),
			"half": Vector2(sz.x * 0.5, sz.z * 0.5), "mass": 1400.0}
	return {}


func _anchor() -> Node3D:
	if car is CarVehicle:
		return car.get("chassis")
	return car


func _anchor_id() -> String:
	if car is TrafficCar:
		return "T:%d" % (car as TrafficCar).net_id
	var a := _anchor()
	return String(a.get_path()) if a != null else ""


func _physics_process(delta: float) -> void:
	for k in _cd.keys():
		_cd[k] -= delta
		if _cd[k] <= 0.0:
			_cd.erase(k)
	if car == null or not car.is_inside_tree():
		return
	if car is TrafficCar and (car as TrafficCar).lod >= 2:
		return   # hidden / far traffic car: nobody can see a run-over there (it used to scan every citizen on every physics step)
	var info := _info()
	if info.is_empty():
		return
	var vel: Vector3 = info["vel"]
	var flat := Vector3(vel.x, 0.0, vel.z)
	var spd := flat.length()
	if spd < MIN_SPEED:
		return
	var xf: Transform3D = info["xf"]
	var half: Vector2 = info["half"]
	var c: Vector3 = info["center"]
	var bx := Vector3(xf.basis.x.x, 0.0, xf.basis.x.z).normalized()
	var bz := Vector3(xf.basis.z.x, 0.0, xf.basis.z.z).normalized()
	var fwd := flat / spd
	var near_r: float = half.x + half.y + 2.0 * REACH   # every citizen the box test below can accept is inside this flat radius: the rest skip the calls
	var near_r2: float = near_r * near_r
	for n in _npcs():
		var a := n as NpcActor
		if a == null:
			continue
		var rel0: Vector3 = a.global_position - c
		if rel0.x * rel0.x + rel0.z * rel0.z > near_r2:
			continue
		if a.is_dead() or a.is_down() or _cd.has(a.get_instance_id()):
			continue
		var rel: Vector3 = rel0
		if absf(rel.y) > 2.2 or rel.dot(fwd) < -0.25 * half.y:
			continue
		if absf(rel.dot(bx)) < half.x + REACH and absf(rel.dot(bz)) < half.y + REACH:
			_hit(a, vel, float(info["mass"]), c)
	_hit_players(info, vel, spd, fwd, bx, bz, half, c)


## Players: the local player (only for a traffic car: you never hit yourself with your own car) and the remote players.
## The victim's own device applies the result (Player.vehicle_hit); a remote victim gets LanNet.send_vehicle_hit.
func _hit_players(info: Dictionary, _vel: Vector3, spd: float, fwd: Vector3, bx: Vector3, bz: Vector3, half: Vector2, c: Vector3) -> void:
	var mass: float = float(info["mass"])
	var sev: float = severity(spd, mass)
	var amount: float = damage(sev)
	var impulse: Vector3 = fwd * (40.0 + 260.0 * sev)
	var lan: Node = get_tree().get_first_node_in_group("lan_net")
	if car is TrafficCar:
		var p := get_tree().get_first_node_in_group("player") as CharacterPlayer
		if p != null and not p.is_puppet and not p.is_dead() and not p.is_down() and (not p.car_busy or p.has_meta("on_bike")) and not _cd.has(-1) and _inside(p.global_position, c, fwd, bx, bz, half):
			_cd[-1] = COOLDOWN
			p.vehicle_hit(amount, impulse, spd)
			_blood(p.global_position, sev, c, lan, p)
	if lan == null:
		return
	for v in lan.call("car_victims"):
		var key: int = 1000000 + int(v[0])
		if _cd.has(key) or not _inside(v[1], c, fwd, bx, bz, half):
			continue
		_cd[key] = COOLDOWN
		lan.call("send_vehicle_hit", int(v[0]), amount, impulse, spd)
		_blood(v[1], sev, c, lan)


func _inside(pos: Vector3, c: Vector3, fwd: Vector3, bx: Vector3, bz: Vector3, half: Vector2) -> bool:
	var rel: Vector3 = pos - c
	return absf(rel.y) <= 2.2 and rel.dot(fwd) >= -0.25 * half.y and absf(rel.dot(bx)) < half.x + REACH and absf(rel.dot(bz)) < half.y + REACH


func _hit(a: NpcActor, vel: Vector3, mass: float, c: Vector3) -> void:
	_cd[a.get_instance_id()] = COOLDOWN
	if car is MotoBike:
		(car as MotoBike).hit_person(a.global_position + Vector3.UP * 0.8)
	var lan: Node = get_tree().get_first_node_in_group("lan_net")
	if a.puppet:
		if lan != null:
			lan.call("client_npc_car", a.net_id, vel, mass, c)
	else:
		if car is CarVehicle or car is MotoBike:
			a.credit_peer = a.multiplayer.get_unique_id() if a.multiplayer.multiplayer_peer != null else 1   # I drive this car
			var w: WantedSystem = WantedSystem.of(self)   # running a citizen over is a crime (1 star)
			if w != null:
				w.report("hit_citizen")
		a.car_hit(vel, mass, c)
	_blood(a.global_position, severity(Vector2(vel.x, vel.z).length(), mass), c, lan, a)


## The ground stain appears where the thrown body lands / slides to (not suddenly under it at the moment of the hit).
func _ground_blood_later(victim: Node3D, start: Vector3, sev: float, c: Vector3, lan: Node) -> void:
	await get_tree().create_timer(0.9).timeout
	if not is_inside_tree():
		return
	var at: Vector3 = start
	if victim is NpcActor:
		var npc := victim as NpcActor
		if not is_instance_valid(npc) or npc.is_dead():
			return                                          # a corpse already gets its own pool
		at = npc.global_position
	elif victim != null and is_instance_valid(victim):
		at = victim.global_position
	else:
		var away := Vector3(start.x - c.x, 0.0, start.z - c.z)
		if away.length() > 0.1:
			at = start + away.normalized() * (1.5 + 3.0 * sev)
	var ground := Vector3(at.x, PathData.ground_y + 0.02, at.z)
	var gsize := 0.9 + 1.2 * sev
	BloodStains.add(get_tree().current_scene, ground, Vector3.UP, gsize, 90.0)
	if lan != null:
		lan.call("send_blood", ground, Vector3.UP, gsize, "")


## Blood on the ground under the citizen and on the car (a child of the car body, so it follows every surface). Others get it via send_blood.
func _blood(npc_pos: Vector3, sev: float, c: Vector3, lan: Node, victim: Node3D = null) -> void:
	_ground_blood_later(victim, npc_pos, sev, c, lan)     # not under the body at once: where the body really lands
	var anchor := _anchor()
	if anchor == null or car.get_world_3d() == null:
		return
	# The stain sticks to the car's REAL surface: a horizontal ray from the victim towards the car body (bumper / bonnet edge / door),
	# never a ray from above (that one hit the roof wedge and left the stain floating in the air).
	var to_car := Vector3(c.x - npc_pos.x, 0.0, c.z - npc_pos.z)
	if to_car.length() < 0.05:
		return
	to_car = to_car.normalized()
	var base_y: float = anchor.global_position.y
	var csize := 0.30 + 0.40 * sev
	for k in (2 if sev > 0.55 else 1):               # a hard hit splashes a second, smaller mark next to the first
		var h: float = base_y + randf_range(0.50, 0.78)
		var side := Vector3(-to_car.z, 0.0, to_car.x) * (0.0 if k == 0 else randf_range(-0.35, 0.35))
		var from := Vector3(npc_pos.x, h, npc_pos.z) + side - to_car * 0.9
		var q := PhysicsRayQueryParameters3D.create(from, from + to_car * 5.0, 1)
		var r := car.get_world_3d().direct_space_state.intersect_ray(q)
		if r.is_empty() or not (r["collider"] == anchor or car.is_ancestor_of(r["collider"])):
			continue
		var sz: float = csize * (1.0 if k == 0 else 0.55)
		BloodStains.add(anchor, r["position"], r["normal"], sz, 60.0, false, true)
		if lan != null:
			var inv := anchor.global_transform.affine_inverse()
			lan.call("send_blood", inv * (r["position"] as Vector3), inv.basis * (r["normal"] as Vector3), sz, _anchor_id())
