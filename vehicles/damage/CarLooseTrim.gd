class_name CarLooseTrim
extends RefCounted
## Small trim of a car (grille, plates, badges, diffuser...) that pops off whole in a crash near it and scatters. reset() puts it back.
## The thresholds are deterministic (speed lost + distance), so every player sees the same pieces leave.

const REACH := 1.35    # m: how close the contact has to be

var _off: Array[Node3D] = []


func crash(model: Node3D, pos: Vector3, away: Vector3, chassis: RigidBody3D, dv: float, trim: Array) -> void:
	for t in trim:
		if dv < float(t[1]):
			continue
		var n := model.find_child(String(t[0]), true, false) as Node3D
		if n == null or not n.is_visible_in_tree():
			continue
		var meshes: Array = n.find_children("*", "MeshInstance3D", true, false)
		if n is MeshInstance3D:
			meshes.append(n)
		var box := AABB()
		var first := true
		for m in meshes:
			var mi := m as MeshInstance3D
			if mi.mesh == null:
				continue
			var b: AABB = mi.global_transform * mi.get_aabb()
			box = b if first else box.merge(b)
			first = false
		if first or box.get_center().distance_to(pos) > REACH:
			continue
		var side := Vector3(randf_range(-2.0, 2.0), randf_range(1.2, 3.2), randf_range(-2.0, 2.0))
		var vel := chassis.linear_velocity * 0.6 + away.normalized() * randf_range(1.0, 2.5) + side
		CarShards.whole(chassis.get_tree().current_scene, meshes, box.get_center(), box.size, vel, chassis)
		n.visible = false
		_off.append(n)


func reset() -> void:
	for n in _off:
		if is_instance_valid(n):
			n.visible = true
	_off.clear()
