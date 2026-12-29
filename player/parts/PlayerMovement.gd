extends "res://player/parts/PlayerAnimation.gd"


func _try_step_up(_delta: float) -> void:
	# direction of intent: the input direction (walking slowly or being blocked by the curb leaves almost no velocity)
	var dir := _move_dir
	dir.y = 0.0
	if dir.length() < 0.1:
		dir = Vector3(velocity.x, 0.0, velocity.z)
	if dir.length() < 0.05:
		return
	var motion := dir.normalized() * 0.18 # fixed probe distance, independent of speed
	var xf := global_transform
	var probe := KinematicCollision3D.new()
	if not test_move(xf, motion, probe):
		return # nothing in the way
	# A walkable slope (hill, mountain path) is climbed by move_and_slide itself. Treating it as a "step" lifted the body
	# every frame and the drawn body (see _step_dy) sank into the ground and then glided up. Only real steps / kerbs go on.
	if probe.get_normal().y >= cos(floor_max_angle) - 0.02:
		return
	var lift := Vector3.UP * STEP_UP_HEIGHT
	if test_move(xf, lift):
		return # low ceiling
	var raised := xf.translated(lift)
	if test_move(raised, motion):
		return # the obstacle is higher than a step: a jump is needed
	var col := KinematicCollision3D.new()
	if not test_move(raised.translated(motion), -lift, col):
		return
	var rise: float = STEP_UP_HEIGHT + col.get_travel().y
	if rise > 0.02 and col.get_normal().y > 0.7:
		global_position.y += rise + 0.01
		global_position += motion * 0.5 # a small nudge onto the step so slow walking does not slide back off
		# stair treads are left to the foot IK: the big curb leg-raise is only for real kerbs
		if _step_up_fx != null and not is_puppet and not _rolling and rise > STAIR_MAX_RISE + 0.02:
			_step_up_fx.call("start", rise)
		_step_slow = 0.7   # walk more slowly while climbing the kerb
		_step_dy -= rise + 0.01 # the body and camera are drawn at the old height and glide up (see _update_render_offset)
		# STAIRS: every tread is a small step-up. The glide used to be slower than the climb, so the lag piled up tread after
		# tread and the body / camera sank into the stairs. Small rises keep the lag capped (the catch-up is faster too).
		if rise <= STAIR_MAX_RISE:
			_step_dy = maxf(_step_dy, -STAIR_VISUAL_LAG)
			_step_chain_t = STAIR_CHAIN_TIME


func _track_fall() -> void:
	# Remember the highest point of each airborne phase; the drop to the landing spot is the fall height.
	if not is_on_floor():
		if not _was_airborne:
			_was_airborne = true
			_air_peak_y = global_position.y
		else:
			_air_peak_y = maxf(_air_peak_y, global_position.y)
		_update_fall_scream()
	elif _was_airborne:
		_was_airborne = false
		_fall_scream_used = false
		_stop_fall_scream()
		_last_fall_height = maxf(0.0, _air_peak_y - global_position.y)
		if _spawn_grace > 0.0:
			_last_fall_height = 0.0
		elif fall_damage_enabled and health != null:
			health.apply_fall(_last_fall_height, absf(_pre_move_vertical_speed))
			if _last_fall_height >= health.bleed_fall_height:
				_on_hard_fall()
			if _last_fall_height > health.safe_fall_height and not health.is_dead and not _knocked and not is_puppet:
				# damaging fall: the body goes limp and keeps tumbling; every new ground hit hurts again (see _tick_fall_impacts)
				var hv := Vector3(velocity.x, 0.0, velocity.z)
				_begin_knock(hv * 1.1, Vector3.ZERO, 2.5)   # no upward kick: it made him hop before collapsing
				_fall_knock = true
				_fk_prev_v = Vector3.ZERO
				_fk_cool = 0.3
	else:
		_last_fall_height = 0.0


## A high fall: a big blood pool where the player hit the ground, then bleeding for a few minutes (small drops follow).
func _on_hard_fall() -> void:
	if health != null and not health.is_dead:
		health.start_bleeding()
	_blood_splat(0.0, 1, 1.5, 1.8, 260.0, false)      # the pool under the body
	_blood_splat(1.3, 6, 0.4, 0.9, 240.0, false)      # splashes around it
	_drip_timer = 1.0


func _update_bleeding(delta: float) -> void:
	if health == null or _dead or not health.is_bleeding():
		return
	_drip_timer -= delta
	if _drip_timer <= 0.0 and is_on_floor():
		_drip_timer = 1.6
		var moving: bool = Vector2(velocity.x, velocity.z).length() > 0.4
		_blood_splat(0.12 if moving else 0.30, 1, 0.14, 0.32 if not moving else 0.24, 150.0, true)


func _blood_splat(radius: float, count: int, size_min: float, size_max: float, life: float, drip: bool) -> void:
	var root: Node = get_tree().current_scene
	if root == null:
		return
	var space := get_world_3d().direct_space_state
	for i in count:
		var ang: float = randf() * TAU
		var dist: float = radius * sqrt(randf())
		var p: Vector3 = global_position + Vector3(cos(ang) * dist, 0.0, sin(ang) * dist)
		var q := PhysicsRayQueryParameters3D.create(p + Vector3.UP * 0.6, p + Vector3.DOWN * 1.4, 1, [get_rid()])
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			continue
		BloodStains.add(root, hit["position"], hit["normal"], randf_range(size_min, size_max), life, drip)


func _sync_gait_to_actual_speed(delta: float) -> void:
	# What the body REALLY does decides what the legs play. Against a wall the real speed is ~0, so the
	# animation drops to idle instead of running/walking in place.
	var real_velocity: Vector3 = get_real_velocity()
	var real_speed: float = Vector2(real_velocity.x, real_velocity.z).length()
	# On a slope part of the real speed is vertical. Counting only the flat part made a normal climb look like "pushing into a wall":
	# the blocked latch then capped the gait, the body slowed further and the player stopped on steep ground.
	var on_slope: bool = is_on_floor() and get_floor_normal().y < 0.985
	if on_slope:
		real_speed = Vector3(real_velocity.x, maxf(real_velocity.y, 0.0), real_velocity.z).length()
	_real_speed_smoothed = lerpf(_real_speed_smoothed, real_speed, 1.0 - exp(-18.0 * delta))
	if not is_on_floor():
		_anim_gait = gait
		_blocked_timer = 0.0
		_blocked_latch = false
		return
	var commanded: float = _gait_to_speed(gait)
	# A walkable slope is only "blocked" when the body is really stuck (almost no speed); flat ground keeps the old 45 % rule.
	var blocked_ratio: float = 0.2 if on_slope else 0.45
	if _has_move_input and commanded >= 0.5 and _real_speed_smoothed < commanded * blocked_ratio:
		_blocked_timer += delta
		if _blocked_timer > (0.4 if on_slope else 0.12):
			_blocked_latch = true
	else:
		_blocked_timer = 0.0
	var release_speed: float = commanded * 0.45 if on_slope else walk_speed * 0.8
	if _blocked_latch and (not _has_move_input or _real_speed_smoothed > release_speed):
		_blocked_latch = false
	var anim_target: float = minf(gait, _speed_to_gait(_real_speed_smoothed + 0.03))
	_anim_gait = lerpf(_anim_gait, anim_target, 1.0 - exp(-12.0 * delta)) # light smoothing: legs never jerk between speeds
