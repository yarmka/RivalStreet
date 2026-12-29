extends "res://vehicles/damage/core/CarDamageCrash.gd"
## CarDamage: الطلقات والانفجارات.


# ───────────── hits ─────────────

## A bullet touched the chassis at world_pos (WeaponController._resolve_shot).
func bullet_hit(world_pos: Vector3, dir: Vector3, wid: String = "", sniper: bool = false) -> void:
	var f := float(FORCE.get(wid, FORCE_DEFAULT))
	if sniper:
		f = maxf(f, float(FORCE["sniper"]))
	var wi := _wheel_at(world_pos)
	if wi >= 0 and car != null and car.has_method("tyre_shot"):
		car.call("tyre_shot", wi, _replay)   # the tyre loses its air (Car.gd); a replayed hit also works on a car driven by someone else
	_lose_hp(HP_BULLET_FRONT if (wi < 0 and _is_front_hit(world_pos)) else HP_BULLET, false)   # fixed HP per bullet (the part loads below still use the weapon force)
	_hit_world(world_pos, dir, f, _in_wheel_zone(world_pos))   # the windows are handled by CarGlass.gd


## True when the bullet hit the engine / hood / the front of the car.
func _is_front_hit(world_pos: Vector3) -> bool:
	if car == null:
		return false
	var lp := car.global_transform.affine_inverse() * world_pos
	var bb := _body_box()
	return lp.z >= bb.position.z + bb.size.z * FRONT_FROM


## RPG blast (Car.blast_hit): every part near the blast takes a big load on ALL its anchors.
func blast(blast_pos: Vector3, k: float = 1.0) -> void:
	_lose_hp(BLAST_HP * clampf(k, 0.0, 1.0), true)   # first: a destroyed car is charred BEFORE its parts fly off (they copy the charring)
	for p in _parts:
		if p["gone"]:
			continue
		var node: Node3D = p["node"]
		var cl: Vector3 = (p["to_model"] as Transform3D).affine_inverse() * (p["mbox"] as AABB).get_center()
		var cw: Vector3 = node.global_transform * cl
		var d := cw.distance_to(blast_pos)
		if d > BLAST_R:
			continue
		var f := (1.0 - d / BLAST_R) * BLAST_FORCE
		var dir := (cw - blast_pos).normalized()
		var anchors: Array = p["anch"]
		for i in anchors.size():
			var a: Dictionary = anchors[i]
			if a["dead"] or p["gone"]:
				continue
			a["load"] += f
			a["wear"] += f * WEAR_SHARE
			if float(a["load"]) + float(a["wear"]) >= float(a["limit"]):
				_break_anchor(p, i, dir, f)


## True if the point is on / right next to one of the 4 tyres (a shot at a tyre must not load the door or bumper behind it).
## Index of the tyre (0 FL, 1 FR, 2 RL, 3 RR) the point is on / right next to, -1 if none.
func _wheel_at(world_pos: Vector3) -> int:
	if car == null:
		return -1
	var r := float(car.get("_whl_r")) if car.get("_whl_r") != null else 0.38
	for i in 4:
		var w := car.get_node_or_null("WheelSteer%d" % i) as Node3D
		if w != null and w.global_position.distance_to(world_pos) < r * 1.15:
			return i
	return -1


func _in_wheel_zone(world_pos: Vector3) -> bool:
	if car == null:
		return false
	var r := float(car.get("_whl_r")) if car.get("_whl_r") != null else 0.38
	for i in 4:
		var w := car.get_node_or_null("WheelSteer%d" % i) as Node3D
		if w != null and w.global_position.distance_to(world_pos) < r * 1.15:
			return true
	return false


func _hit_world(world_pos: Vector3, dir: Vector3, force: float, tyre_shot := false) -> void:
	var best: Dictionary = {}
	var best_s := INF
	for p in _parts:
		if p["gone"]:
			continue
		var node: Node3D = p["node"]
		var lp: Vector3 = node.global_transform.affine_inverse() * world_pos   # the part's own space (follows its pose)
		var mp: Vector3 = (p["to_model"] as Transform3D) * lp               # ... in model units (the glb nodes of the other cars are scaled / turned)
		var b: AABB = p["mbox"]
		var d := mp.distance_to(mp.clamp(b.position, b.end))
		if d > (0.02 if tyre_shot else REACH):   # a tyre shot only counts for a part that is really hit, not one merely near the tyre
			continue
		var s := d * 10.0 + b.get_volume() * 0.05
		if s < best_s:
			best_s = s
			best = p
	if best.is_empty():
		return
	var bnode: Node3D = best["node"]
	_load_part(best, bnode.global_transform.affine_inverse() * world_pos, force, dir)
