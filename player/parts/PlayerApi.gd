extends "res://player/parts/PlayerBase.gd"
## تعريفات مبدئية للدوال المشتركة (التنفيذ في الملفات اللاحقة)


func _puppet_begin_getup(up: bool, pos: Vector3, yaw: float, dur: float) -> bool:
	return false


func _ensure_getup_blend() -> void:
	pass


func _puppet_cancel_getup() -> void:
	pass


func _place_on_ground(pos: Vector3) -> void:
	pass


func _setup_first_person_fade() -> void:
	pass


func _apply_profile_skin() -> void:
	pass


func _on_hurt_sound(amount: float, _hit_direction: Vector3) -> void:
	pass


func _on_died(hit_direction: Vector3) -> void:
	pass


func _finish_intro() -> void:
	pass


func _go_to_spawn_point(after_death: bool) -> void:
	pass


func respawn() -> void:
	pass


func _set_crouched_forced(value: bool) -> void:
	pass


func _setup_collision_shape() -> void:
	pass


func _refresh_camera_mode_values() -> void:
	pass


func _setup_camera_blur() -> void:
	pass


func _configure_camera(instant: bool) -> void:
	pass


func _body_forward() -> Vector3:
	return Vector3.ZERO


func _refresh_touch_reference() -> void:
	pass


func _setup_animation_player() -> void:
	pass


func _cache_animation_names() -> void:
	pass


func _gait_to_speed(g: float) -> float:
	return 0.0


func _speed_to_gait(speed: float) -> float:
	return 0.0


func _try_step_up(_delta: float) -> void:
	pass


func _track_fall() -> void:
	pass


func _on_hard_fall() -> void:
	pass


func _update_bleeding(delta: float) -> void:
	pass


func _sync_gait_to_actual_speed(delta: float) -> void:
	pass


func _visual_scale() -> Vector3:
	return Vector3.ZERO


func _set_time_scale(state: StringName, value: float) -> void:
	pass


func _setup_animation_tree() -> void:
	pass


func _smooth_curve() -> Curve:
	return null


func _add_blend_1d_point(space: AnimationNodeBlendSpace1D, alias_name: String, position: float) -> void:
	pass


func _add_blend_2d_point(space: AnimationNodeBlendSpace2D, alias_name: String, position: Vector2) -> void:
	pass


func _find_clip(candidates: Array) -> String:
	return ""


func _play_clip(candidates: Array) -> float:
	return 0.0


func _turn_anim_factor() -> float:
	return 0.0


func _update_animation(delta: float, _running: bool, _sprinting: bool) -> void:
	pass


func _anticipate_roll(delta: float) -> bool:
	return false


func _anticipate_fall_ragdoll(delta: float) -> bool:
	return false


func _update_roll(delta: float, move_input: Vector2) -> void:
	pass


func _start_landing_bend(intensity: float) -> void:
	pass


func _update_pose_layers(delta: float) -> void:
	pass


func _drive_cam_fresh() -> bool:
	return false


func _reset_camera_follow() -> void:
	pass


func _on_hurt_camera(amount: float, hit_direction: Vector3) -> void:
	pass
