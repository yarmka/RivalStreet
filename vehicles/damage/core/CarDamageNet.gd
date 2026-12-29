extends "res://vehicles/damage/core/CarDamageHits.gd"
## CarDamage: مزامنة الأونلاين.


## Called by the shooter's device when its bullet hit this car (WeaponShooting): this device now decides the explosion.
func net_origin() -> void:
	_originated = true


func net_bullet(world_pos: Vector3, dir: Vector3, wid: String, sniper: bool) -> void:
	_got_remote = true
	_replay = true
	bullet_hit(world_pos, dir, wid, sniper)
	if chassis != null and chassis.has_meta("car_glass"):
		var cgl = chassis.get_meta("car_glass")
		if cgl != null and is_instance_valid(cgl):
			cgl.call("bullet_hit", world_pos, dir, wid, sniper)
	_replay = false


func net_crash(hp_loss: float, poss: PackedVector3Array, dir: Vector3, forces: PackedFloat32Array) -> void:
	_got_remote = true
	_replay = true
	_lose_hp(hp_loss, false)
	for i in poss.size():
		_hit_world(poss[i], dir, forces[i])
		_crumple_add(poss[i], forces[i], dir)
	_crush_from_forces(poss, forces, dir)
	_replay = false


func net_repair() -> void:
	_replay = true
	if car != null and bool(car.get("_burnt")) and car.has_method("repair_wreck"):
		car.call("repair_wreck")
	else:
		if car != null and car.has_method("_fix_tyres"):
			car.call("_fix_tyres")
		repair()
	_replay = false
	_originated = false
	_got_remote = false


## a hit of another device is about to be replayed here (helicopter gun): this device does not decide the explosion
func net_origin_remote() -> void:
	_got_remote = true


## State for a newcomer: [hp, exploded, burning, [gone part names], [flat tyre indexes], [glass stages]]. Empty = nothing to send.
func net_snapshot() -> Array:
	if not is_damaged() and not (car != null and bool(car.get("_burnt"))):
		var gl0: Node = car.get_node_or_null("CarGlass") if car != null else null
		if gl0 == null or not gl0.has_method("net_stages") or (gl0.call("net_stages") as Array).is_empty():
			return []
	var gone: Array = []
	for p in _parts:
		if bool(p["gone"]):
			gone.append(String(p["name"]))
		for sg in p.get("segs", []):
			if int(sg["state"]) > 0:
				gone.append("%s/%s/%d" % [p["name"], sg["name"], sg["state"]])
	var flat: Array = []
	var fo = car.get("_flat_on") if car != null else null
	if fo is Array:
		for i in 4:
			if bool((fo as Array)[i]):
				flat.append(i)
	var stages: Array = []
	var gl: Node = car.get_node_or_null("CarGlass") if car != null else null
	if gl != null and gl.has_method("net_stages"):
		stages = gl.call("net_stages")
	return [hp, exploded, burning, gone, flat, stages, net_dent()]


func net_apply_snapshot(a: Array) -> void:
	if a.size() < 6:
		return
	_got_remote = true
	_replay = true
	for p in _parts:
		for sg in p.get("segs", []):
			for st in [1, 2]:
				if (a[3] as Array).has("%s/%s/%d" % [p["name"], sg["name"], st]):
					sg["state"] = st
					if st == 2:
						(sg["node"] as Node3D).visible = false
						_after_segment_lost(p, sg)
		if (a[3] as Array).has(String(p["name"])) and not bool(p["gone"]):
			p["gone"] = true   # silently: no flying debris for a part that broke before this player came
			(p["node"] as Node3D).visible = false
			_set_shape(String(p["name"]), false)
			_on_part_gone(String(p["name"]))
	hp = float(a[0])
	if bool(a[1]) and not exploded:
		exploded = true
		_wreck()
		_start_fire(true)
	elif bool(a[2]) and not burning:
		burning = true
		_start_fire(false)
	if car != null and car.has_method("tyre_shot"):
		for i in (a[4] as Array):
			car.call("tyre_shot", int(i), true)
	var gl: Node = car.get_node_or_null("CarGlass") if car != null else null
	if gl != null and gl.has_method("net_apply_stages"):
		gl.call("net_apply_stages", a[5])
	if a.size() >= 7:
		net_apply_dent(a[6] as Array)
	_replay = false
