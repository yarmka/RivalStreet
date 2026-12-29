extends "res://player/parts/PlayerIntro.gd"


## Picks one of the map's spawn points (world/SpawnPoints.gd) and stands the player there, facing into the city.
## after_death: the point farthest from the death place; otherwise a random safe point. No spawn points on the map: the old start position.
func _go_to_spawn_point(after_death: bool) -> void:
	if false and (FpsTeams.my_team == FpsTeams.RED or FpsTeams.my_team == FpsTeams.BLUE):
		go_to_team_spawn(FpsTeams.my_team, FpsTeams.my_slot)   # FPS team map: every player always comes back on his own square
		return
	var sp: Dictionary = SpawnPoints.pick(get_tree(), _death_position if after_death else null)
	if sp.is_empty():
		_place_on_ground(_spawn_position)
		return
	# a small random offset (the points are checked free for 3 m around): two players joining at the same time do not stand inside each other
	var jitter := Vector3(randf_range(-1.5, 1.5), 0.0, randf_range(-1.5, 1.5))
	if false:   # FPS team map: exactly on the square, so the players stand in a neat row
		jitter = Vector3.ZERO
	_place_on_ground((sp["pos"] as Vector3) + jitter)
	_face_yaw(float(sp["yaw"]))


## FPS team map: stands the player on the square of his team and order slot (called when the match starts, and on every respawn).
func go_to_team_spawn(team: String, slot: int) -> void:
	var sp: Dictionary = SpawnPoints.pick_team(get_tree(), team, slot)
	if sp.is_empty():
		return
	reset_for_new_round()
	_place_on_ground(sp["pos"] as Vector3)
	_face_yaw(float(sp["yaw"]))


## بداية جولة/قيم جديد: يرجّع كل شي لحالته الأصلية (وقفة، قبضة السباحة، سلاح، تدحرج، سقوط، حركة، كاميرا).
func reset_for_new_round() -> void:
	if _swim != null:
		_swim.reset()   # يترك القبضة/التسلق/السباحة
	if _move_sys != null:
		_move_sys.reset()
	if _mv_hub != null:
		_mv_hub.reset()
	leg_hits = 0
	limping = false
	_rolling = false
	_knocked = false
	_cancel_getup()
	_set_crouched_forced(false)
	_move_dir = Vector3.ZERO
	gait = 0.0
	_anim_gait = 0.0
	velocity = Vector3.ZERO
	weapon_aim = false
	weapon_kick = 0.0
	WeaponDB.select(WeaponDB.index_of("fist"))   # اختيار السلاح يرجع على القبضة (WeaponController ينزل السلاح لحالها بالإطار التالي)
	get_tree().call_group("touch_controls", "_on_mine_changed", "fist")   # يحدّث أيقونة السلاح ويقفل العجلة
	for c in get_children():   # السلاح: ينزل، لا تلقيم ولا تصويب ولا إطلاق شغال
		if c.has_method("unequip") and c.has_method("puppet_sync") and not bool(c.get("_is_puppet")):
			c.call("unequip")
	_camera_mode = 0
	_refresh_camera_mode_values()
	_target_spring_length = _cam_distance
	if _anim_tree != null:
		_anim_tree.active = true
		if _anim_playback != null:
			_anim_playback.start(&"locomotion")
			_last_state = &"locomotion"


## Turns the body and the camera to face yaw (camera yaw convention: the camera looks along -Z rotated by yaw).
func _face_yaw(yaw: float) -> void:
	_camera_yaw = yaw
	visual_root.rotation.y = yaw + deg_to_rad(model_yaw_degrees)
	camera_pivot.rotation = Vector3(_pitch, _camera_yaw, 0.0)
	_reset_camera_follow()


func respawn() -> void:
	if not _dead:
		return
	if _ragdoll != null:
		_ragdoll.stop()
	_dead = false
	leg_hits = 0
	limping = false
	death_cam_anchor = null
	visual_root.rotation = Vector3(0.0, visual_root.rotation.y, 0.0)   # never respawn tilted
	visual_root.scale = _visual_scale()
	_cancel_getup()
	_knocked = false
	_rolling = false
	collision_shape.disabled = false # enabled BEFORE placing so the floor snap can find the ground at once
	_set_crouched_forced(false)
	_go_to_spawn_point(_has_death_position)
	_has_death_position = false
	if _anim_tree != null:
		_anim_tree.active = true
		if _anim_playback != null:
			_anim_playback.start(&"locomotion")
			_last_state = &"locomotion"
	if _head_look != null:
		_head_look.active = true
	gait = 0.0
	_anim_gait = 0.0
	_move_dir = Vector3.ZERO
	_pitch = third_person_start_pitch
	camera_pivot.rotation = Vector3(_pitch, _camera_yaw, 0.0)
	_camera_mode = 0 # after a respawn the camera returns to the default close view
	_refresh_camera_mode_values()
	_target_spring_length = _cam_distance
	_reset_camera_follow()
	health.revive()
	get_tree().call_group("lan_net", "local_revived", global_position)


func _set_crouched_forced(value: bool) -> void:
	_is_crouched = value
	if _standing_shape != null:
		var shape := collision_shape.shape as CapsuleShape3D
		if shape != null and not value:
			shape.height = _standing_capsule_height
			collision_shape.position.y = _standing_capsule_position


func _setup_collision_shape() -> void:
	if collision_shape.shape is CapsuleShape3D:
		_standing_shape = (collision_shape.shape as CapsuleShape3D).duplicate() as CapsuleShape3D
		collision_shape.shape = _standing_shape
		_standing_shape.height *= PLAYER_SIZE_MULT      # capsule shrinks with the model (feet stay on the ground: position scales too)
		_standing_shape.radius *= PLAYER_SIZE_MULT
		collision_shape.position.y *= PLAYER_SIZE_MULT
		_standing_capsule_height = _standing_shape.height
		_standing_capsule_position = collision_shape.position.y
