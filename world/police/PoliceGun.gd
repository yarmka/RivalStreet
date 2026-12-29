class_name PoliceGun
extends RefCounted
## Police section 8: shooting helpers for the 6-star units (helicopter minigun, Tiger roof gun, RPG soldiers).
## Visual rounds = HeliBullet (authority false: it only draws the tracer, the damage is decided HERE with a hit chance on the local player).

const HeliBullet = preload("res://weapons/HeliBullet.gd")
const HeliGun = preload("res://vehicles/helicopter/HeliGun.gd")
const Rocket = preload("res://weapons/Rocket.gd")
const BulletFx = preload("res://weapons/BulletFx.gd")
const WeaponSfx = preload("res://ui/WeaponSfx.gd")


## The player's own bodies (capsule, his car). Police sight / shooting rays must ignore them: a ray that ends on the player
## would otherwise "hit a wall" = nobody ever sees him or fires. Set by PoliceDirector every frame.
static var skip: Array[RID] = []


static func ray(from: Vector3, to: Vector3) -> PhysicsRayQueryParameters3D:
	var q := PhysicsRayQueryParameters3D.create(from, to, 1)
	q.exclude = skip
	q.hit_from_inside = true   # a muzzle / eye that is INSIDE a wall or building is blocked too (before, such a ray went straight out through the wall)
	return q


## A clear line (world only) from `from` to `to`.
static func clear(node: Node3D, from: Vector3, to: Vector3) -> bool:
	var q := ray(from, to)
	var ex: Array[RID] = q.exclude.duplicate()
	if node is CollisionObject3D:
		ex.append((node as CollisionObject3D).get_rid())   # the shooter's own body never blocks its own line
	elif node is PoliceHeli:
		var hh: Variant = (node as PoliceHeli)._h
		if hh != null and is_instance_valid(hh):
			var ch: Variant = hh.get("chassis")
			if ch is CollisionObject3D:
				ex.append((ch as CollisionObject3D).get_rid())
	q.exclude = ex
	return node.get_world_3d().direct_space_state.intersect_ray(q).is_empty()


## A police round that would hit the player `pl`. On foot it hurts him. INSIDE A CAR the body and the glass stop it: the car takes the hit (HP, dents,
## the pane that is touched cracks and finally shatters, a flat tyre if a wheel is hit) and the driver is hurt only when the round goes through a
## shattered pane / a hole of a broken door (the same rule as the player's own bullets, see Bullet.gd). Returns true when the player was hurt.
static func hit_player(pl: Node3D, from: Vector3, aim: Vector3, dmg: float, zone: String) -> bool:
	if pl == null or not is_instance_valid(pl) or not pl.has_method("bullet_hit") or bool(pl.get("_dead")):
		return false
	var dir: Vector3 = (aim - from).normalized()
	if not bool(pl.get("car_busy")):
		pl.call("bullet_hit", dmg, dir, zone)
		return true
	var q := PhysicsRayQueryParameters3D.create(from, aim + dir * 2.0, 0xFFFFFFFF)
	if pl is CollisionObject3D:
		q.exclude = [(pl as CollisionObject3D).get_rid()]
	var hit: Dictionary = pl.get_world_3d().direct_space_state.intersect_ray(q)
	var col: Object = hit.get("collider") as Object if not hit.is_empty() else null
	if col == null or not col.has_meta("car_damage"):
		return false   # the round hit something else on the way (another car, a wall): nothing reaches him
	var pos: Vector3 = hit["position"]
	for mk in ["car_damage", "car_glass"]:
		if col.has_meta(mk):
			var m = col.get_meta(mk)
			if m != null and is_instance_valid(m) and m.has_method("bullet_passes") and bool(m.call("bullet_passes", pos, dir)):
				pl.call("bullet_hit", dmg, dir, zone)   # through the empty window frame / the hole of a broken door: it reaches the driver
				return true
	var root: Node = pl.get_tree().current_scene
	var lan: Node = root.get_node_or_null("MainMenu/LanNet") if root != null else null
	var cdm = col.get_meta("car_damage")
	if cdm != null and is_instance_valid(cdm) and cdm.has_method("bullet_hit"):
		if cdm.has_method("net_origin"):
			cdm.call("net_origin")
		cdm.call("bullet_hit", pos, dir, "pistol", false)   # the car is damaged
		if lan != null and lan.has_method("send_car_bullet"):
			lan.call("send_car_bullet", cdm.get("car"), pos, dir, "pistol", false)
	if col.has_meta("car_glass"):
		var cgl = col.get_meta("car_glass")
		if cgl != null and is_instance_valid(cgl):
			cgl.call("bullet_hit", pos, dir, "pistol", false)   # a pane that is hit cracks, the next rounds shatter it
	BulletFx.impact(root, pos, -dir, col, dir)
	return false


## One machine-gun round at the player: tracer + (with probability `chance`) `dmg` damage on the local player (a car in between takes it, see hit_player).
static func mg(root: Node, pl: Node3D, from: Vector3, at: Vector3, chance: float, dmg: float) -> void:
	var dir: Vector3 = (at - from).normalized()
	if pl != null and is_instance_valid(pl) and bool(pl.get("car_busy")):
		chance = maxf(chance, 0.6)   # the car is a big target
	var hit: bool = randf() <= chance
	var sdir: Vector3 = dir
	if not hit:
		sdir = (dir + Vector3(randf_range(-0.09, 0.09), randf_range(-0.05, 0.07), randf_range(-0.09, 0.09))).normalized()
	HeliBullet.spawn(root, from, sdir, [], false, 0)
	HeliGun.flash(root, from, sdir)
	WeaponSfx.whiz(root, from, from + sdir * 400.0)   # the round passes the player's head
	if hit and pl != null and is_instance_valid(pl):
		if hit_player(pl, from, at, dmg, "chest"):
			var w := WantedSystem.of(pl)
			if w != null:
				w.note_police_hit()


## An RPG rocket from `from` towards `at` (the caller leads the target).
static func rocket(root: Node, from: Vector3, at: Vector3) -> void:
	var r := Rocket.new()
	r.setup(from, (at - from).normalized(), RID(), true)
	root.add_child(r)
