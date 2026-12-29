extends "res://player/parts/PlayerAnimUpdate.gd"

var _aim_calm: float = 1.0   # 1 = normal body lean, small while walking / running aimed (see the lean block in the pose layers)


## Distance (m) from the feet to the ground the body will reach, measured at the horizontal position it will have by
## then. Returns {} when there is no walkable ground below within `max_depth`.
func _probe_ground(max_depth: float) -> Dictionary:
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	var origin: Vector3 = global_position
	var excluded: Array[RID] = [get_rid()]
	var query := PhysicsRayQueryParameters3D.create(origin + Vector3.UP * 0.4, origin + Vector3.DOWN * max_depth)
	query.exclude = excluded
	query.collision_mask = collision_mask
	var hit: Dictionary = space.intersect_ray(query)
	if hit.is_empty():
		return {}
	var d0: float = maxf(origin.y - (hit["position"] as Vector3).y, 0.0)
	var speed_down: float = maxf(-velocity.y, 0.0)
	var t0: float = (-speed_down + sqrt(speed_down * speed_down + 2.0 * gravity * d0)) / maxf(gravity, 0.01)
	# second ray at the spot the body will be over when it arrives (a ledge or a lower step ahead)
	var ahead: Vector3 = origin + Vector3(velocity.x, 0.0, velocity.z) * t0
	var query2 := PhysicsRayQueryParameters3D.create(ahead + Vector3.UP * 0.4, ahead + Vector3.DOWN * max_depth)
	query2.exclude = excluded
	query2.collision_mask = collision_mask
	var hit2: Dictionary = space.intersect_ray(query2)
	if not hit2.is_empty():
		hit = hit2
	var normal: Vector3 = hit["normal"]
	if normal.y < 0.7:
		return {} # too steep to roll on
	var ground_y: float = (hit["position"] as Vector3).y
	return {"distance": maxf(origin.y - ground_y, 0.0), "ground_y": ground_y}


## Called every airborne physics frame. Starts the roll once the touchdown is `roll_contact_time` away.
func _anticipate_roll(delta: float) -> bool:
	if not roll_enabled or _dead or _rolling or _spawn_grace > 0.0 or not _was_airborne or not AnimationCatalog.has_roll():
		return false
	if velocity.y > -3.0 or _air_peak_y - global_position.y < 0.15:
		return false
	var roll_clip: String = _find_clip(["roll"])
	if roll_clip.is_empty() or not _clip_states.has(roll_clip):
		return false
	var contact: float = AnimationCatalog.roll_contact_time
	var probe: Dictionary = _probe_ground(40.0)
	if probe.is_empty():
		return false
	var d: float = float(probe["distance"])
	var fall_height: float = _air_peak_y - float(probe["ground_y"])
	if fall_height < roll_min_fall_height or fall_height > roll_max_fall_height:
		return false
	# time to impact: d = v*t + g*t^2/2
	var v: float = -velocity.y
	var t_hit: float = (-v + sqrt(v * v + 2.0 * gravity * d)) / maxf(gravity, 0.01)
	if t_hit > contact + delta * 0.5:
		return false # not yet: the ground is still too far for the clip's lead-in
	var scale_needed: float = contact / maxf(t_hit, 0.02)
	if scale_needed > 1.8:
		return false # detected too late to line the clip up: use the plain landing
	_begin_roll(clampf(scale_needed, 0.8, 1.8), float(probe["ground_y"]))
	return true


## A damaging fall: the body goes limp IN THE AIR shortly before touchdown (same ground prediction as the roll), keeping its real
## speed, so he hits the ground as a ragdoll instead of landing, bouncing up and only then collapsing. The fall damage is applied at
## the predicted touchdown moment (see _physics_step); the first ground hit of the ragdoll itself is not counted twice.
func _anticipate_fall_ragdoll(delta: float) -> bool:
	if not fall_damage_enabled or health == null or health.is_dead or _dead or _knocked or _rolling or is_puppet or swimming:
		return false
	if _spawn_grace > 0.0 or not _was_airborne or _ragdoll == null or velocity.y > -3.0:
		return false
	if _air_peak_y - global_position.y < 0.15:
		return false
	var probe: Dictionary = _probe_ground(40.0)
	if probe.is_empty():
		return false
	var fall_height: float = _air_peak_y - float(probe["ground_y"])
	if fall_height <= health.safe_fall_height:
		return false
	var d: float = float(probe["distance"])
	var v: float = -velocity.y
	var t_hit: float = (-v + sqrt(v * v + 2.0 * gravity * d)) / maxf(gravity, 0.01)
	if t_hit > RAGDOLL_AIR_LEAD:
		return false
	_begin_knock(Vector3(velocity.x, velocity.y, velocity.z), Vector3.ZERO, 2.5)
	_fall_knock = true
	_fk_prev_v = Vector3.ZERO
	_fk_cool = t_hit + 0.6          # the touchdown hit of this ragdoll is already paid for by the fall damage
	_fall_land_t = t_hit
	_fall_land_h = fall_height
	_fall_land_v = v + gravity * t_hit
	return true


func _begin_roll(clip_scale: float, ground_y: float) -> void:
	# Roll the way the body is travelling; when falling (almost) straight down, roll the way it faces.
	var travel := Vector3(velocity.x, 0.0, velocity.z)
	var direction: Vector3
	if travel.length() > 0.8:
		direction = travel.normalized()
	else:
		direction = visual_root.global_basis * Vector3.BACK
		direction.y = 0.0
		if direction.length_squared() < 0.0001:
			direction = Vector3.FORWARD
		direction = direction.normalized()
	_roll_dir = direction
	_move_dir = direction
	# The visible body turns to the roll direction while it is still in the air (clip forward = the model's +Z).
	var local_dir: Vector3 = global_basis.inverse() * direction
	_roll_target_yaw = atan2(local_dir.x, local_dir.z)

	_roll_time = 0.0
	_roll_prev_dist = 0.0
	_roll_air_time = 0.0
	_roll_scale = clip_scale
	_roll_ground_y = ground_y
	_roll_visual_dy = 0.0
	_landing_timer = 0.0
	_jump_start_timer = 0.0
	_jump_buffer_timer = 0.0
	_turn_lock_timer = 0.0
	_in_strafe = false
	_squat = 0.0
	_squat_vel = 0.0
	_roll_was_crouched = _is_crouched
	set_crouched(true) # smaller capsule (its bottom stays at the feet) + lower camera while tumbling
	_roll_pre = true
	_rolling = true
	_state_hold = 0.0
	_play_clip(["roll"])
	_set_time_scale(&"roll", _roll_scale)


func _update_roll(delta: float, move_input: Vector2) -> void:
	var contact: float = AnimationCatalog.roll_contact_time
	var roll_length: float = AnimationCatalog.roll_length
	_roll_time += delta * _roll_scale

	if _roll_pre:
		# Still falling: physics keeps the real fall, the clip plays its tuck and reaches the touchdown pose together
		# with the feet. The clip's own hips drop is cancelled so the body is not lowered twice.
		visual_root.rotation.y = lerp_angle(visual_root.rotation.y, _roll_target_yaw, 1.0 - exp(-16.0 * delta))
		var skeleton_scale: float = 1.0
		if _target_skeleton != null:
			skeleton_scale = _target_skeleton.global_basis.get_scale().y
		_roll_visual_dy = -clampf(AnimationCatalog.roll_hips_drop_at(_roll_time) * skeleton_scale, 0.0, 1.0)
		velocity.y -= gravity * delta
		_pre_move_vertical_speed = velocity.y
		move_and_slide()
		_track_fall()
		if is_on_floor():
			_roll_pre = false
			_roll_visual_dy = 0.0
			_roll_prev_dist = AnimationCatalog.roll_distance_at(_roll_time) * roll_distance_scale * _skin_scale()
			_landing_intensity = 0.35 # a gentle camera shake at touchdown
		elif _roll_time > contact + 0.35 or global_position.y < FALL_RESET_HEIGHT:
			_end_roll() # the expected ground never came (walked off an edge): normal fall logic takes over
		_update_pose_layers(delta)
		return

	# After touchdown the clip is no longer squeezed to match the fall: it eases to a calmer speed, and the final get-up
	# (second half of the part after the contact) is slower still.
	var tail_start: float = contact + (roll_length - contact) * 0.5
	var scale_target: float = roll_recover_speed if _roll_time < tail_start else roll_getup_speed
	_roll_scale = lerpf(_roll_scale, scale_target, 1.0 - exp(-9.0 * delta))
	_set_time_scale(&"roll", _roll_scale)

	var control_time: float = contact + (roll_length - contact) * roll_control_time_ratio
	if _roll_time >= control_time and move_input.length() > 0.3:
		_end_roll()
		return
	if _roll_time >= roll_length:
		_end_roll()
		return
	# Root motion: the clip's hips travel (removed from the animation) moves the capsule instead, so collisions still work.
	var distance_now: float = AnimationCatalog.roll_distance_at(_roll_time) * roll_distance_scale * _skin_scale()
	var step: float = maxf(0.0, distance_now - _roll_prev_dist)
	_roll_prev_dist = distance_now
	var roll_speed: float = step / maxf(delta * _roll_scale, 0.0001)
	velocity.x = _roll_dir.x * roll_speed
	velocity.z = _roll_dir.z * roll_speed
	if is_on_floor():
		_roll_air_time = 0.0
		velocity.y = minf(velocity.y, 0.0)
	else:
		velocity.y -= gravity * delta
		_roll_air_time += delta
	_pre_move_vertical_speed = velocity.y
	move_and_slide()
	_track_fall()
	_update_pose_layers(delta)
	if _roll_air_time > 0.3:
		_end_roll() # rolled off an edge: let the normal fall logic take over
		return
	if global_position.y < FALL_RESET_HEIGHT:
		_end_roll()


func _end_roll() -> void:
	_rolling = false
	_roll_pre = false
	_roll_visual_dy = 0.0
	_roll_scale = 1.0
	if _anim_tree != null and _anim_tree.tree_root != null:
		_set_time_scale(&"roll", 1.0)
	if not _roll_was_crouched:
		set_crouched(false) # stays crouched when there is no headroom; the crouch walk then takes over
	velocity.x = 0.0
	velocity.z = 0.0
	gait = 0.0
	_anim_gait = 0.0
	_prev_gait = 0.0
	_move_dir = Vector3.ZERO
	_was_on_floor = is_on_floor()
	_camera_was_on_floor = _was_on_floor
	_state_hold = 0.0


func _start_landing_bend(intensity: float) -> void:
	if not landing_bend_enabled:
		return
	# Kick the knee-bend spring: stronger impact = deeper dip. The spring then returns smoothly to standing.
	_squat_vel = lerpf(1.6, 7.6, intensity) * landing_bend_strength


func _update_landing_spring(delta: float) -> void:
	if _squat <= 0.0 and _squat_vel == 0.0:
		return
	var step: float = minf(delta, 1.0 / 30.0)
	_squat_vel += (-SQUAT_STIFFNESS * _squat - SQUAT_DAMPING * _squat_vel) * step
	_squat += _squat_vel * step
	if _squat < 0.0: # never extend past the normal standing pose
		_squat = 0.0
		_squat_vel = maxf(_squat_vel, 0.0) * 0.2
	_squat = minf(_squat, SQUAT_MAX_ANGLE)
	if _squat < 0.002 and absf(_squat_vel) < 0.05:
		_squat = 0.0
		_squat_vel = 0.0


func _update_pose_layers(delta: float) -> void:
	if _head_look == null:
		return
	var effective_head_scale: float = FIRST_PERSON_HEAD_SCALE if _first_person else head_scale_ratio
	_head_look.active = lean_enabled or head_look_enabled or landing_bend_enabled or not is_equal_approx(effective_head_scale, 1.0)
	_head_look.head_scale = effective_head_scale
	var cb: Basis = _character_basis()
	_head_look.char_right = cb.x.normalized()
	_head_look.char_forward = (-cb.z).normalized()
	if _step_up_fx != null:
		_step_up_fx.set("char_right", cb.x.normalized())
	if car_busy:
		# in a car (vehicles/Car.gd owns the body): the car's speed must never lean / squat the driver forward (global_position follows the car)
		_lean_forward = 0.0
		_lean_forward_vel = 0.0
		_lean_roll = 0.0
		_squat = 0.0
		_squat_vel = 0.0
		_head_look.lean_forward = 0.0
		_head_look.lean_roll = 0.0
		_head_look.squat = 0.0
		return
	if _rolling:
		# The roll clip owns the whole body: no lean, no look-at, no knee dip on top of it (head scale above still applies).
		_lean_forward = 0.0
		_lean_forward_vel = 0.0
		_lean_roll = 0.0
		_look_yaw = 0.0
		_look_pitch = 0.0
		_squat = 0.0
		_squat_vel = 0.0
		_prev_h_velocity = Vector3(velocity.x, 0.0, velocity.z)
		_prev_gait = gait
		_head_look.yaw = 0.0
		_head_look.look_pitch = 0.0
		_head_look.lean_forward = 0.0
		_head_look.lean_roll = 0.0
		_head_look.squat = 0.0
		return

	# --- lean: forward on acceleration / speed, sideways into lateral acceleration ---
	var h_velocity := Vector3(velocity.x, 0.0, velocity.z)
	var accel: Vector3 = (h_velocity - _prev_h_velocity) / maxf(delta, 0.0001)
	_prev_h_velocity = h_velocity
	var grounded: bool = is_on_floor()
	var target_forward: float = 0.0
	var target_roll: float = 0.0
	if lean_enabled and grounded and not _first_person:
		# new movement modules (LocomotionPhysics): lean from the real acceleration + slope. null = no module -> old code below.
		var phys_lean: Variant = _mv_hub.lean_target(cb, _in_strafe or _is_crouched) if _mv_hub != null else null
		if phys_lean is Vector2:
			target_forward = (phys_lean as Vector2).x * lean_strength
			target_roll = (phys_lean as Vector2).y * lean_strength
		else:
			var local_accel: Vector3 = cb.inverse() * accel
			var max_accel: float = maxf(sprint_speed * acceleration, 1.0)
			var accel_side: float = clampf(local_accel.x / max_accel * 2.0, -1.0, 1.0)
			var speed_ratio: float = clampf(h_velocity.length() / maxf(sprint_speed, 0.01), 0.0, 1.0)
			var speed_lean: float = 0.0 if (_in_strafe or _is_crouched) else 0.06 * speed_ratio
			# Braking leans the torso back, pushing off leans it forward; driven by the gait's own rate of change
			# (same source as the legs), so a sprint stop leans ~8 degrees and a walk stop barely any.
			var gait_rate: float = (gait - _prev_gait) / maxf(delta, 0.0001)
			var brake_lean: float = clampf(gait_rate * 0.006, -0.16, 0.05)
			target_forward = (brake_lean + speed_lean) * lean_strength
			target_roll = accel_side * 0.09 * lean_strength # also covers the sideways lean of a curving path
			# Lean into the turn itself (follows the swing of the travel direction), scaled by speed.
			target_roll -= clampf(_move_yaw_rate * 0.012 * speed_ratio, -0.10, 0.10) * turn_lean_strength * lean_strength
	# Walking / running while aiming: the body leans (forward / sideways) much less, so the torso and the gun on it stay steady
	var aim_move_goal: float = 0.15 if (weapon_aim and grounded and not _is_crouched and h_velocity.length() > 0.3) else 1.0
	_aim_calm = lerpf(_aim_calm, aim_move_goal, 1.0 - exp(-8.0 * delta))
	target_forward *= _aim_calm
	target_roll *= _aim_calm
	_prev_gait = gait
	_update_landing_spring(delta)
	target_forward += _squat * 0.35 # torso folds forward a little as the knees bend
	weapon_kick = move_toward(weapon_kick, 0.0, delta * 8.0)
	target_forward -= weapon_kick * 0.12 # every shot pushes the back a little backwards
	# aiming up (at the sky): the back arches backwards and the head lifts towards the aimed point
	var aim_up: float = clampf(_pitch, 0.0, 1.3) * _aim_ease   # only while aiming (zoomed)
	target_forward -= aim_up * AIM_UP_BACK_BEND
	if weapon_aim and not _is_crouched:
		# aiming: no lean or knee fold at all, the back stays straight
		target_forward = minf(-aim_up * AIM_UP_BACK_BEND, 0.0)
		target_roll = 0.0
		_lean_forward = minf(_lean_forward, 0.0)
		_lean_forward_vel = minf(_lean_forward_vel, 0.0)
	# Slightly under-damped spring: the torso overshoots a hair on a hard stop, then settles.
	var lean_step: float = minf(delta, 1.0 / 30.0)
	_lean_forward_vel += (90.0 * (target_forward - _lean_forward) - 13.0 * _lean_forward_vel) * lean_step
	_lean_forward += _lean_forward_vel * lean_step
	_lean_roll = lerpf(_lean_roll, target_roll, 1.0 - exp(-8.0 * delta))

	# --- look: keep head/spine aimed where the camera looks, even when the body is turned ---
	var target_yaw: float = 0.0
	var target_pitch: float = 0.0
	if head_look_enabled and not _first_person:
		var character_yaw: float = visual_root.rotation.y - deg_to_rad(model_yaw_degrees)
		var camera_offset: float = angle_difference(character_yaw, _camera_yaw)
		target_yaw = clampf(camera_offset * HEAD_YAW_FOLLOW, -HEAD_YAW_MAX, HEAD_YAW_MAX)
		target_pitch = clampf(_pitch, -0.15 if weapon_aim else -0.6, 0.5) * HEAD_PITCH_FOLLOW
		target_pitch += aim_up * AIM_UP_HEAD_LIFT
	var look_blend: float = 1.0 - exp(-5.0 * delta)
	_look_yaw = lerpf(_look_yaw, target_yaw * head_look_strength, look_blend)
	_look_pitch = lerpf(_look_pitch, target_pitch * head_look_strength, look_blend)

	_head_look.yaw = _look_yaw
	_head_look.look_pitch = _look_pitch
	_head_look.lean_forward = _lean_forward
	_head_look.lean_roll = _lean_roll
	_head_look.squat = _squat
