extends "res://player/parts/PlayerPuppetReact.gd"

const UnderwaterLensScript = preload("res://world/UnderwaterLens.gd")   # water on the camera: lens drops + murky underwater look


func _ready() -> void:
	if is_puppet:
		_puppet_ready()
		return
	add_to_group("player")
	add_to_group("profile_listeners") # يحدّث لون المجسم فوراً عند تغيير البروفايل
	PP.load_profile()
	skin_id = PP.skin_id # السكن المحفوظ في البروفايل
	spring_arm.add_excluded_object(get_rid()) # the arm's ray must never hit the player's own capsule
	floor_snap_length = floor_snap
	# Steep ground: the body used to treat anything over 45 degrees as a wall and stopped dead. Now it climbs up to ~55 degrees
	# and keeps its speed ALONG the slope (floor_constant_speed) instead of losing it to the slope projection.
	floor_max_angle = deg_to_rad(SLOPE_CLIMB_MAX_DEG)
	floor_constant_speed = true
	floor_stop_on_slope = true
	_setup_collision_shape()
	visual_root.scale = _visual_scale()
	visual_root.position.y = model_y_offset
	_visual_base_pos = visual_root.position
	_pi_prev = global_position
	_pi_curr = global_position
	visual_root.rotation.y = deg_to_rad(model_yaw_degrees)
	_first_person = start_in_first_person
	_camera_mode = CAMERA_MODES.size() - 1 if start_in_first_person else 0
	_refresh_camera_mode_values()
	_pitch = 0.0 if _first_person else third_person_start_pitch
	camera_pivot.rotation = Vector3(_pitch, _camera_yaw, 0.0)
	_setup_camera_blur()
	var _lens: Node = UnderwaterLensScript.new()
	_lens.name = "UnderwaterLens"
	add_child(_lens)
	_lens.call("setup", self, camera)
	_configure_camera(true)
	_setup_animation_player()
	_cache_animation_names()
	_setup_animation_tree()
	_swim = SwimController.new()
	_swim.setup(self)
	_move_sys = MovementSystem.new()
	_move_sys.setup(self)
	_mv_hub = MovementHub.new()
	_mv_hub.setup(self)
	_setup_health()
	BloodStains.warm_up()
	call_deferred("_initial_ground_snap")
	_setup_first_person_fade()
	_apply_profile_skin()
	_refresh_touch_reference()
	_was_on_floor = is_on_floor()
	_camera_was_on_floor = _was_on_floor
	_prev_player_pos = global_position
	if _anim_player == null:
		push_warning("Animation setup did not complete. Check that the character FBX contains a Skeleton3D and the clips exist in res://assets/animations.")
	elif _animation_names.is_empty():
		push_warning("The animation library contains no usable clips.")
	var wc: Node = preload("res://weapons/controller/WeaponController.gd").new()
	wc.name = "Weapons"
	add_child(wc)
	# The mouse stays visible here (the main menu is on screen); MenuGame._start_game captures it when play begins.
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


## Spawn exactly on the ground (not a metre above it, which made the player drop / jump at the start).
func _initial_ground_snap() -> void:
	await get_tree().physics_frame
	_place_on_ground(global_position)


func _ground_point(pos: Vector3) -> Vector3:
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(pos + Vector3.UP * 4.0, pos + Vector3.DOWN * 40.0, 1, [get_rid()])
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return pos
	return (hit["position"] as Vector3) + Vector3(0.0, 0.02, 0.0)


func _place_on_ground(pos: Vector3) -> void:
	get_tree().call_group("rival_terrain", "ensure_ground", pos)
	global_position = _ground_point(pos)
	velocity = Vector3.ZERO
	_spawn_grace = 1.0
	_was_airborne = false
	_air_peak_y = global_position.y
	_last_fall_height = 0.0
	_pre_move_vertical_speed = 0.0
	_clear_air_and_landing_state()
	apply_floor_snap()
	_reset_camera_follow()


## Spawn / respawn: the player appears already standing. No leftover fall, landing, jump, roll or knee-dip state from
## before the death may survive, and the first physics frames count as "on the floor" (CharacterBody3D only refreshes
## is_on_floor() after a move_and_slide, so without this the body started one frame in the air and played fall -> land).
func _clear_air_and_landing_state() -> void:
	_ground_lock_frames = 3
	_was_on_floor = true
	_camera_was_on_floor = true
	_landing_timer = 0.0
	_jump_start_timer = 0.0
	_jump_buffer_timer = 0.0
	_coyote_timer = COYOTE_TIME
	_landing_intensity = 0.0
	_state_hold = 0.0
	_turn_lock_timer = 0.0
	_roll_visual_dy = 0.0
	_squat = 0.0
	_squat_vel = 0.0


func _setup_health() -> void:
	_spawn_position = respawn_position if respawn_position != Vector3.ZERO else global_position
	health = HealthComponent.new()
	health.name = "Health"
	health.max_health = max_health
	health.regen_enabled = health_regen
	add_child(health)
	health.died.connect(_on_died)
	health.damaged.connect(_on_hurt_sound)
	health.damaged.connect(_on_hurt_camera)
	if _target_skeleton != null:
		_ragdoll = RagdollController.new()
		_ragdoll.idle_detached = true   # no PhysicalBone3D in the physics world while alive (see RagdollController)
		_ragdoll.build(_target_skeleton)


func _setup_first_person_fade() -> void:
	_fp_materials.clear()
	for node in visual_root.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.mesh == null:
			continue
		for surf in mi.mesh.get_surface_count():
			var mat: Material = mi.get_active_material(surf)
			var std := mat as StandardMaterial3D
			if std == null:
				continue
			var copy := std.duplicate() as StandardMaterial3D
			# The dither-fade shader variant is ALWAYS on and only its two distances change between third and first person:
			# switching the fade MODE made every body material compile a new shader at the moment of the switch = the big first-person lag.
			copy.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_DITHER
			copy.distance_fade_min_distance = FP_NOFADE_MIN
			copy.distance_fade_max_distance = FP_NOFADE_MAX
			mi.set_surface_override_material(surf, copy)
			_fp_materials.append(copy)
	_fp_fade_applied = false


## يلوّن مجسم اللاعب داخل اللعبة بلون البروفايل المحفوظ (نفس خامات الشخصية الحقيقية، فيظهر اللون في كل الكاميرات).
func _apply_profile_skin() -> void:
	if not CharacterSkin.tints_profile(skin_id):
		return # السكنات الأخرى بخاماتها الأصلية بلا تلوين
	var color: Color = puppet_color if is_puppet else PP.get_color()
	for mat in _fp_materials:
		PP.style_material(mat, color, PP.is_joint_material(mat))


func _on_profile_changed() -> void:
	if not is_puppet and skin_id != PP.skin_id and _target_skeleton != null:
		skin_id = PP.skin_id
		visual_root.scale = _visual_scale()
		CharacterSkin.apply(_target_skeleton, skin_id)
		_setup_first_person_fade()
	_apply_profile_skin()


## يرجّع اللاعب لبداية جديدة (نقطة الظهور + صحة كاملة). تستدعيه القائمة الرئيسية عند الرجوع إليها أو عند بدء ماب جديد.
func reset_to_spawn() -> void:
	if _intro_active:
		_finish_intro()   # back to the menu / a new map while the cinematic runs
	for r in [&"car_cin", &"pass_cin", &"drone"]:   # قفل سينماتك ما يعبر لماب جديد
		set_lock(r, false)
	_has_death_position = false   # a new start is not a respawn after a death: a random safe point, not "far from the death"
	if _dead:
		respawn()
	else:
		_rolling = false
		_set_crouched_forced(false)
		_go_to_spawn_point(false)
		if health != null:
			health.revive()
	call_deferred("_initial_ground_snap") # بعد أول إطار فيزياء تكون أرضية الماب الجديد جاهزة


func _update_first_person_fade() -> void:
	camera.near = 0.02 if _first_person else 0.05   # first person: nothing is cut off by the near plane when looking down / at the gun
	var want: bool = _first_person and not _dead
	if want == _fp_fade_applied:
		return
	_fp_fade_applied = want
	for mat in _fp_materials:
		mat.distance_fade_min_distance = _fp_fade_min if want else FP_NOFADE_MIN
		mat.distance_fade_max_distance = _fp_fade_max if want else FP_NOFADE_MAX


## WeaponController: with a weapon in hand the arms are only a few cm from the first-person camera, so the
## near-body fade must be much tighter or the arms and hands vanish.
func set_fp_fade(min_d: float, max_d: float) -> void:
	_fp_fade_min = min_d
	_fp_fade_max = max_d
	if not _fp_fade_applied:
		return   # third person: the fade stays switched off (distances ~0); the values are used when first person starts
	for mat in _fp_materials:
		mat.distance_fade_min_distance = min_d
		mat.distance_fade_max_distance = max_d
