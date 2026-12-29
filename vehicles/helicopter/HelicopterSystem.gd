extends Node
## The MH-6 helicopter is NOT in the world at the start: it waits hidden far outside the map (STASH_POS) until the player calls it from the phone
## (cars app -> "طلب"). request_helicopter(callback): moves it to a free spot AROUND the player (flat ground, enough room for the body / rotor,
## nothing between the player and it). callback gets {"ok": bool, "msg": String}.  Same idea as vehicles/CarSystem.gd.

const HELI_SCENE := "res://vehicles/helicopter/Helicopter.tscn"
const STASH_POS := Vector3(6000.0, -300.0, 6000.0)   # where it waits (hidden, far outside the 120 m map; the NPCs ignore it)
const DISTS: Array[float] = [8.0, 10.0, 12.0, 15.0, 19.0, 24.0, 30.0]   # distance from the player (m), nearest first
const STEPS := 16                                                     # directions tried per distance (22.5 deg apart)
const LIFT := 0.35                                                    # the free-space box starts this high above the ground
const MAX_STEP_Y := 0.6                                               # the spot may differ this much in height from the player's feet
const HILL_GRADE := 0.22                                              # how much the street may climb per metre to the spot (city hills)
const MAX_FLAT_DY := 0.3                                              # the ground under the skids may differ this much (relaxed: double)
# free space (box half sizes: sideways, height, lengthways) and its centre offset along the nose (model: origin under the mast, nose = +Z)
const FULL_HALF := Vector3(4.2, 1.5, 5.0)     # rotor disc + tail boom
const FULL_OFF_Z := -0.8
const BODY_HALF := Vector3(1.4, 1.3, 4.4)     # last resort (very tight city): body + tail only, the parked rotor may overlap a wall
const BODY_OFF_Z := -1.6
const SKID_PTS: Array[Vector2] = [Vector2(-1.3, -2.0), Vector2(1.3, -2.0), Vector2(-1.3, 2.0), Vector2(1.3, 2.0)]

var _heli: HelicopterVehicle
var _pass := 0   # 0 = strict, 1 = relaxed (a little slope, no clear line to the player), 2 = body-only room
var _pending: Array[Callable] = []


func _ready() -> void:
	add_to_group("helicopter_system")
	_heli = _spawn_heli()


func _spawn_heli() -> HelicopterVehicle:
	var ps := ResourceTrace.load_res(HELI_SCENE) as PackedScene
	if ps == null:
		push_warning("HelicopterSystem: scene not found: " + HELI_SCENE)
		return null
	var h := ps.instantiate() as HelicopterVehicle
	h.name = "MH6_Helicopter"
	h.visible = false
	h.position = STASH_POS
	add_child(h)
	return h


## Map change (MainMenu._isolate_world): the pilot is put out, the helicopter goes back to its hidden waiting spot.
func stash_all() -> void:
	_pending.clear()
	if _heli == null or not is_instance_valid(_heli):
		return
	_heli.force_release()
	_heli.visible = false
	_heli.teleport(Transform3D(Basis.IDENTITY, STASH_POS))


func _physics_process(_d: float) -> void:
	if _heli == null or _pending.is_empty():
		return
	var cbs := _pending.duplicate()
	_pending.clear()
	var res := _do_request()
	for cb in cbs:
		if cb.is_valid():
			cb.call(res)


## The physics queries must run inside the physics step, so the request is answered on the next physics frame.
func request_helicopter(callback: Callable) -> void:
	if false:   # the FPS team map: no vehicles
		if callback.is_valid():
			callback.call({"ok": false, "msg": "غير متاح في هذا الماب"})
		return
	if false:   # inside a mining cave: no vehicles / drones
		if callback.is_valid():
			callback.call({"ok": false, "msg": "لا يمكن الطلب داخل المنجم"})
		return
	_pending.append(callback)


func _do_request() -> Dictionary:
	var p := get_tree().get_first_node_in_group("player") as CharacterPlayer
	if p == null or p.is_dead():
		return {"ok": false, "msg": "غير متاح الآن"}
	if p.car_busy:
		return {"ok": false, "msg": "أنت داخل مركبة"}
	if _heli.piloted:
		return {"ok": false, "msg": "الهليكوبتر قيد الاستخدام"}
	var ds := get_tree().get_first_node_in_group("drone_system")
	if ds != null and ds.has_method("is_busy") and bool(ds.call("is_busy")):
		return {"ok": false, "msg": "الدرون قيد التحكم"}   # the player is looking through the drone
	# a wrecked helicopter cannot be repaired: calling again brings a NEW one (the wreck is removed once the new one has a spot)
	var old: HelicopterVehicle = null
	if _heli.wrecked or _heli.tail_broken or _heli.exploded:
		var fresh := _spawn_heli()
		if fresh == null:
			return {"ok": false, "msg": "غير متاح الآن"}
		old = _heli
		_heli = fresh
	var space := get_viewport().world_3d.direct_space_state
	var ex: Array[RID] = [_heli.chassis.get_rid()]
	if p is CollisionObject3D:
		ex.append((p as CollisionObject3D).get_rid())
	var base := p.global_position
	var fwd := -p.global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length() > 0.01 else Vector3.FORWARD
	var base_ang := atan2(fwd.x, fwd.z)
	for pass_i in 3:
		_pass = pass_i
		var res := _search(space, ex, base, base_ang)
		if bool(res.get("ok", false)):
			if old != null:
				old.queue_free()
				res["msg"] = "وصلت هليكوبتر جديدة"
			return res
	_pass = 0
	if old != null:   # no room: forget the new one, the wreck stays
		_heli.queue_free()
		_heli = old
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
				_heli.teleport(spot["xf"])
				_heli.visible = true
				_heli._net_flown = true   # a called helicopter is shown to everybody (parked heartbeat), not only after it flew
				return {"ok": true, "msg": "الهليكوبتر وصلت"}
	return {"ok": false}


## Returns {"xf": Transform3D} when the helicopter fits at spot (nose pointing away from the player), otherwise {}.
func _check_spot(space: PhysicsDirectSpaceState3D, ex: Array[RID], player_pos: Vector3, spot: Vector3, dir: Vector3) -> Dictionary:
	var basis := Basis(Vector3.UP, atan2(dir.x, dir.z))   # model +Z (the nose) = dir
	var relaxed := _pass >= 1
	var g := _ground(space, ex, Vector3(spot.x, player_pos.y, spot.z))
	if g.is_empty() or absf(float(g["y"]) - player_pos.y) > MAX_STEP_Y + Vector2(spot.x - player_pos.x, spot.z - player_pos.z).length() * HILL_GRADE or float(g["ny"]) < (0.85 if relaxed else 0.93):
		return {}
	var gy: float = g["y"]
	# the ground under the skids must be as flat as under the mast
	for sp in SKID_PTS:
		var cp: Vector3 = Vector3(spot.x, 0.0, spot.z) + basis * Vector3(sp.x, 0.0, sp.y)
		var cg := _ground(space, ex, Vector3(cp.x, player_pos.y, cp.z))
		if cg.is_empty() or absf(float(cg["y"]) - _on_plane(g, spot, cp)) > (MAX_FLAT_DY * 2.0 if relaxed else MAX_FLAT_DY):
			return {}
	# lean with the ground so no skid starts inside the hill
	basis = Basis(Quaternion(Vector3.UP, g["n"] as Vector3)) * basis
	# nothing inside the space it needs
	var half := BODY_HALF if _pass == 2 else FULL_HALF
	var off_z := BODY_OFF_Z if _pass == 2 else FULL_OFF_Z
	var box := BoxShape3D.new()
	box.size = half * 2.0
	var sq := PhysicsShapeQueryParameters3D.new()
	sq.shape = box
	sq.transform = Transform3D(basis, Vector3(spot.x, gy, spot.z) + basis * Vector3(0.0, LIFT + half.y, off_z))
	sq.collision_mask = 1
	sq.exclude = ex
	if not space.intersect_shape(sq, 1).is_empty():
		return {}
	# nothing (wall, fence...) between the player and the helicopter (strict pass only)
	if _pass == 0:
		var rq := PhysicsRayQueryParameters3D.create(player_pos + Vector3.UP * 1.2, Vector3(spot.x, gy + 1.2, spot.z), 1)
		rq.exclude = ex
		if not space.intersect_ray(rq).is_empty():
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


## Height that the ground plane under `spot` (hit `g`) has at point `at`.
func _on_plane(g: Dictionary, spot: Vector3, at: Vector3) -> float:
	var n: Vector3 = g["n"]
	return float(g["y"]) - (n.x * (at.x - spot.x) + n.z * (at.z - spot.z)) / maxf(n.y, 0.5)
