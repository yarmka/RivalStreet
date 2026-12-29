extends "res://vehicles/damage/core/CarDamageCarve.gd"
## CarDamage: مساعدات: صناديق القطع، الأشكال، الإضافات.


# the box of the part's meshes in MODEL space
func _model_box(root: Node3D, inv: Transform3D) -> AABB:
	var out := AABB()
	var first := true
	var list: Array = root.find_children("*", "MeshInstance3D", true, false)
	if root is MeshInstance3D:
		list.append(root)
	for n in list:
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null or not mi.visible:
			continue
		var b: AABB = (inv * mi.global_transform) * mi.get_aabb()
		out = b if first else out.merge(b)
		first = false
	return out


## loose nodes that belong to a part (the Supra's hood stays and pistons): hidden when the part is gone, back with repair()
func _show_extras(pname: String, on: bool) -> void:
	if model == null or not CFG.has(car_id) or not (CFG[car_id] as Dictionary).has(pname):
		return
	for nm in (CFG[car_id][pname] as Dictionary).get("extra", []):
		var n := model.find_child(String(nm), true, false) as Node3D
		if n != null:
			n.visible = on


func _paint_material() -> Material:
	var body: Node = model.find_child("Part_Hood", true, false)
	if body == null:
		return null
	for n in body.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		var m: Material = mi.get_active_material(0)
		if m != null:
			return m
	return null


## true when the part (by its CFG name, e.g. "Driver_Door") exists on this car and is broken off (Car.gd: no door to grab when getting in / out).
func is_part_gone(pname: String) -> bool:
	for p in _parts:
		if String(p["name"]) == pname:
			return bool(p["gone"])
	return false


# the box of the part's meshes in the part's own space
func _local_box(root: Node3D) -> AABB:
	var out := AABB()
	var first := true
	var rel := root.global_transform.affine_inverse()
	var list: Array = root.find_children("*", "MeshInstance3D", true, false)
	if root is MeshInstance3D:
		list.append(root)
	for n in list:
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null or not mi.visible:
			continue
		var b: AABB = (rel * mi.global_transform) * mi.get_aabb()
		if first:
			out = b
			first = false
		else:
			out = out.merge(b)
	return out


# ───────────── helpers ─────────────

## The rear step carries the stub tailpipes of the Nissan (its glb has none): when the step is gone they go with it.
func _on_part_gone(pname: String) -> void:
	_show_extras(pname, false)
	if pname != "Part_StepR" or car == null:
		return
	var ex: Node = car.get_node_or_null("ExhaustFx")
	if ex != null and ex.has_method("hide_tubes"):
		ex.call("hide_tubes")


## Switch the part's own collision shape on the chassis (made in Car._add_part_shapes) on / off. Deferred: this runs from physics callbacks.
func _set_shape(pname: String, on: bool) -> void:
	if chassis == null:
		return
	var shapes: Dictionary = chassis.get_meta("part_shapes", {})
	var cs := shapes.get(pname) as CollisionShape3D
	if cs != null and is_instance_valid(cs):
		cs.set_deferred("disabled", not on)


## the car's body box in car space (Car._build_collision stores it on the chassis)
func _body_box() -> AABB:
	if chassis != null and chassis.has_meta("body_box"):
		return chassis.get_meta("body_box") as AABB
	return AABB(Vector3(-0.9, 0.3, -2.25), Vector3(1.8, 1.08, 4.5))


## A bullet that touched the chassis at world_pos: true when it hit the HOLE of a broken door (nothing is there any more), so the
## bullet flies on and can hit the driver (Bullet.gd asks this). Works for EVERY door that has "hole": true in CFG (driver, passenger, Supra DoorRF);
## a broken spoiler is also kind "door" but leaves no hole, so it is not flagged.
func bullet_passes(world_pos: Vector3, dir: Vector3 = Vector3.ZERO) -> bool:
	var lp := car.global_transform.affine_inverse() * world_pos
	for p in _parts:
		if p["gone"] and bool((p["cfg"] as Dictionary).get("hole", false)) and (p["car_box"] as AABB).grow(0.12).has_point(lp):
			return true
	return false


# ───────────── network: hits decided on another device are replayed here ─────────────

func _lan() -> Node:
	var root := get_tree().current_scene if is_inside_tree() else null
	return root.get_node_or_null("MainMenu/LanNet") if root != null else null


## Who burns the car down and explodes it: the device that decided the hits; with no network event at all (RPG only), the host / offline player.
func _may_explode() -> bool:
	if _originated:
		return true
	if _got_remote:
		return false
	return multiplayer.is_server()
