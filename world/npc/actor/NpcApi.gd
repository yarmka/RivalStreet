extends "res://world/npc/actor/NpcBase.gd"
## تعريفات مبدئية للدوال المشتركة (التنفيذ في الملفات اللاحقة)


func _scan_aim(delta: float) -> void:
	pass


func _think_surrender(delta: float) -> void:
	pass


func _scan_danger(delta: float) -> void:
	pass


func _scan_cars(delta: float) -> void:
	pass


func _flee_speed(v: float) -> float:
	return 0.0


func _think_flee(delta: float) -> void:
	pass


func _flee_pick_dir(try_hop: bool = false) -> void:
	pass


func _hop_move(delta: float) -> void:
	pass


func _check_displaced() -> void:
	pass


## True when the step from where the body is to `to` would go into something the player built.
func _build_blocks(to: Vector3) -> bool:
	if not is_inside_tree() or get_tree().get_node_count_in_group("built_piece") == 0:
		return false
	var move: Vector3 = to - global_position
	move.y = 0.0
	if move.length_squared() < 1e-8 or move.length_squared() > 25.0:   # not moving, or a teleport
		return false
	var space := get_world_3d().direct_space_state
	var side: Vector3 = move.normalized().cross(Vector3.UP) * BODY_RADIUS
	for off in [Vector3.ZERO, side, -side]:
		var from: Vector3 = global_position + off + Vector3.UP * 0.6
		var q := PhysicsRayQueryParameters3D.create(from, from + move + move.normalized() * BODY_RADIUS, 1)
		var hit: Dictionary = space.intersect_ray(q)
		if not hit.is_empty() and (hit["collider"] as Node).is_in_group("built_piece"):
			return true
	return false


func _hop_join(pick: bool) -> void:
	pass


func _tick_knock(delta: float) -> void:
	pass


func _die(dir: Vector3) -> void:
	pass


func _spawn_blood(pos: Vector3, dir: Vector3, amount: int) -> void:
	pass


func _apply_outfit() -> void:
	pass


func _update_steps(delta: float) -> void:
	pass


func _start_ragdoll(vel: Vector3, impulse: Vector3, thrown: Vector3 = Vector3.ZERO) -> void:
	pass


func _tick_corpse(delta: float) -> void:
	pass


func _update_speed(delta: float) -> void:
	pass


func _advance(delta: float) -> void:
	pass


func _apply_transform(delta: float, snap: bool) -> void:
	pass


func _ni_reset_here() -> void:
	pass


func _puppet_process(delta: float) -> void:
	pass


func _play_for_speed(force: bool) -> void:
	pass
