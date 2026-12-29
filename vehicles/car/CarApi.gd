extends "res://vehicles/car/CarBase.gd"
## تعريفات مبدئية للدوال المشتركة (التنفيذ في الملفات اللاحقة)


func _fit_model() -> void:
	pass


func _build_wheels() -> void:
	pass


func _build_collision() -> void:
	pass


func _debug_overlay(s: float) -> void:
	pass


func _speed() -> float:
	return 0.0


func _build_extras() -> void:
	pass


func _update_lamps() -> void:
	pass


func _refresh_head_lights() -> void:
	pass


func _build_steering_wheel() -> void:
	pass


func _gunner_free(p: CharacterPlayer) -> bool:
	return false


func _gunner_enter(p: CharacterPlayer) -> void:
	pass


func gunner_leave() -> void:
	pass


func _pass_free(p: CharacterPlayer) -> int:
	return 0


func _pass_enter(p: CharacterPlayer, i: int) -> void:
	pass


func pass_leave(forced: bool = false) -> void:
	pass


func _pass_next_cam() -> void:
	pass


func _setup_seat_doors() -> void:
	pass


func _rel(n: Node3D) -> Transform3D:
	return Transform3D()


func _aabb_of(root: Node3D) -> AABB:
	return AABB()


func _build_ui() -> void:
	pass


func _fade_to(a: float, dur: float = 0.2) -> void:
	pass


func _player() -> CharacterPlayer:
	return null


func _on_button() -> void:
	pass


func _ensure_clip(p: CharacterPlayer, path: String, key: String) -> bool:
	return false


func _attach_modifier(p: CharacterPlayer) -> bool:
	return false


func _seek(p: CharacterPlayer, t: float) -> void:
	pass


func _heading(p: CharacterPlayer) -> Vector3:
	return Vector3.ZERO


func _hips(p: CharacterPlayer) -> Vector3:
	return Vector3.ZERO


func _ex() -> Array[RID]:
	return []


func _pilot_phys(p: CharacterPlayer, on: bool) -> void:
	pass


func _enter(p: CharacterPlayer) -> void:
	pass


func _exit(p: CharacterPlayer) -> void:
	pass


func _water_exit(p: CharacterPlayer) -> void:
	pass


func _bail_out(p: CharacterPlayer) -> void:
	pass


func _sample_exit_grabs(p: CharacterPlayer, hp: Vector3 = Vector3.INF, side: int = 1, dz: float = 0.0) -> void:
	pass


func _set_prompt(on: bool) -> void:
	pass


func _ss(a: float, b: float, t: float) -> float:
	return 0.0


func _lowest_foot(p: CharacterPlayer) -> Vector3:
	return Vector3.ZERO


func _ground_at(p: CharacterPlayer, pos: Vector3, top: float) -> float:
	return 0.0


func _ground_step(p: CharacterPlayer, free: bool, dt: float) -> void:
	pass


func _cam_state(p: CharacterPlayer) -> Dictionary:
	return {}


func _cam_anchor(cp: Dictionary) -> Vector3:
	return Vector3.ZERO


func _walk_pose(p: CharacterPlayer) -> Dictionary:
	return {}


func _mix(a: Dictionary, b: Dictionary, w: float) -> Dictionary:
	return {}


func _cin_start(p: CharacterPlayer, mode: int, dur: float, from: Dictionary) -> void:
	pass


func _cin_end(p: CharacterPlayer, release: bool) -> void:
	pass


func _cinema(p: CharacterPlayer, delta: float) -> void:
	pass


func _hold_seated(p: CharacterPlayer) -> void:
	pass


func _finish_exit(p: CharacterPlayer) -> void:
	pass


func _abort(p: CharacterPlayer) -> void:
	pass


func _blast_update(delta: float, grounded := 0) -> void:
	pass


func repair_wreck() -> void:
	pass


func _restore_upright() -> void:
	pass


func _decals_refresh() -> void:
	pass


func apply_local_look() -> void:
	pass


func _local_control() -> bool:
	return false


func _net_tick(delta: float) -> void:
	pass


func _net_quiet() -> void:
	pass


func _crash_sparks(strength: float) -> void:
	pass


func _side_contact() -> bool:
	return false


## Declared here because CarPassengers (an ancestor of CarBoarding) uses them; CarBoarding overrides the functions.
const BOARD_CAM_ARM := 2.7   # m: the player's own camera is pulled back this far while he boards / leaves, so the animation (hand on the handle) can be seen
var _cam_ign := false


func _cam_ignore_car(p: CharacterPlayer, on: bool) -> void:
	pass


func _door_view_pose(p: CharacterPlayer, side: float = 1.0) -> Dictionary:
	return {}


func _cam_face_door(p: CharacterPlayer, dt: float, side: float = 1.0) -> void:
	pass
