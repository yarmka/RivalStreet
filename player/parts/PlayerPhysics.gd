extends "res://player/parts/PlayerCameraModes.gd"

const WaterFx = preload("res://world/WaterEffects.gd")   # section 4: slowdown in the water


## Safety net (FPS map, section 2): "invulnerable" is only legitimate during the entry cinematic, the team-select screen
## (controls locked) and the hidden spectator state. If it stays on outside those for 2 s something left it stuck: clear it.
func _invuln_watchdog(delta: float) -> void:
	if is_puppet or health == null:
		return
	if health.invulnerable and not controls_locked and not _intro_active and not has_meta("_spec_layer"):
		_invuln_stuck_t += delta
		if _invuln_stuck_t >= 2.0:
			_invuln_stuck_t = 0.0
			health.invulnerable = false
			push_warning("Player: invulnerable was stuck, cleared")
	else:
		_invuln_stuck_t = 0.0


var _safe_pos: Vector3 = Vector3.ZERO
var _safe_ok: bool = false


## Glitch guard: NaN numbers (a bad impulse / teleport), falling through the world (sea floor is -16, so below -40 is the void) or landing at the
## far stash where parked cars wait. The player goes back to the last place he stood safely (or the spawn point): no endless NaN error spam, no
## endless fall, no black screen. Only while on foot and alive (a vehicle / the death ragdoll own the body otherwise).
func _glitch_guard() -> void:
	if _dead or car_busy:
		return
	var p: Vector3 = global_position
	var map: Node = get_parent().get_node_or_null("Map")
	var limit: float = float(map.get_meta("world_limit", 2500.0)) if map != null else 2500.0   # big maps set their own
	var bad: bool = not p.is_finite() or not velocity.is_finite() or p.y < -40.0 or p.length() > limit
	if not bad:
		if p.y > -20.0 and (is_on_floor() or swimming):
			_safe_pos = p
			_safe_ok = true
		return
	push_warning("Player: glitch guard (pos %s) - back to the last safe place" % str(p))
	velocity = Vector3.ZERO
	if _swim != null:
		_swim.reset()
	if _safe_ok:
		global_position = _safe_pos + Vector3.UP * 0.5
	else:
		_go_to_spawn_point(false)


func _physics_process(delta: float) -> void:
	_glitch_guard()
	_invuln_watchdog(delta)
	_physics_step(delta)
	var now: Vector3 = global_position
	_pi_prev = now if (now - _pi_curr).length_squared() > 4.0 else _pi_curr # teleport: no slide
	_pi_curr = now


func _physics_step(delta: float) -> void:
	_spawn_grace = maxf(0.0, _spawn_grace - delta)
	if swimming and _swim != null and (car_busy or _knocked or _dead):
		_swim.reset()   # death / ragdoll / vehicle while in the water: swimming ends without any animation
	_refresh_touch_reference()
	if car_busy:   # car enter / exit animation owns the body: no input, no gravity, no collision
		velocity = Vector3.ZERO
		if _touch_controls != null and not _drive_cam_fresh():   # while driving the look drag belongs to the car camera
			_touch_controls.consume_look()
		return
	if _knocked:
		velocity = Vector3.ZERO
		if _touch_controls != null:
			_touch_controls.consume_look()
		if _getup_active:
			_tick_getup(delta)
		else:
			if _ragdoll != null and _ragdoll.active:   # the body follows the ragdoll (camera too), so there is no jump back
				global_position = _ragdoll.hips_position()
			var tumbling: bool = false
			if _fall_land_t >= 0.0:
				_fall_land_t -= delta
				if _fall_land_t < 0.0:      # the predicted touchdown of a fall that went limp in the air
					_fall_land_t = -1.0
					if health != null and not health.is_dead and fall_damage_enabled:
						health.apply_fall(_fall_land_h, _fall_land_v)
						# head first hurts much more than feet first
						var head: Variant = _ragdoll.bone_transform("Head") if _ragdoll != null and _ragdoll.active else null
						if head != null and (_target_skeleton.global_transform * (head as Transform3D).origin).y < _ragdoll.hips_position().y - 0.15 and not health.is_dead:
							health.take_damage(lerpf(12.0, 60.0, clampf((_fall_land_h - health.safe_fall_height) / 12.0, 0.0, 1.0)))
						if _fall_land_h >= health.bleed_fall_height:
							_on_hard_fall()
			if _fall_knock and _ragdoll != null and _ragdoll.active:
				tumbling = _tick_fall_impacts(delta)
			_knock_t -= delta
			_knock_wait += delta
			if _knock_t <= 0.0:
				if tumbling and _knock_wait < 3.0:
					_knock_t = 0.2   # still rolling: wait until the body settles (but never longer than 3 s: he always gets up)
				else:
					_begin_getup()
		return
	if _dead:
		if _touch_controls != null:
			_touch_controls.consume_look()
		return
	var move_input: Vector2 = Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var running: bool = Input.is_action_pressed("run")
	var sprinting: bool = Input.is_action_pressed("sprint")
	var jump_pressed: bool = Input.is_action_just_pressed("jump")

	if _touch_controls != null:
		move_input = (move_input + _touch_controls.move_vector).limit_length(1.0)
		running = running or _touch_controls.run_held
		sprinting = sprinting or _touch_controls.sprint_held
		jump_pressed = jump_pressed or _touch_controls.consume_jump()
		if _touch_controls.consume_crouch():
			if _move_sys == null or not (_move_sys.try_slide() or _move_sys.try_cover()):
				set_crouched(not _is_crouched)
		if _touch_controls.consume_camera_toggle():
			toggle_camera()

	# Run / sprint pressed while sneaking: the sneak is cancelled and the player runs straight away.
	var run_btn: bool = Input.is_action_pressed("run") or Input.is_action_pressed("sprint")
	if _touch_controls != null:
		run_btn = run_btn or bool(_touch_controls.get("_run_down"))
	if run_btn and not _run_btn_prev and _is_crouched and not _rolling and not (_move_sys != null and _move_sys.is_sliding()):
		set_crouched(false)   # stays crouched only when there is no headroom
		_run_forced_by_cancel = _touch_controls != null and not _is_crouched
	if not run_btn:
		_run_forced_by_cancel = false
	_run_btn_prev = run_btn
	if _run_forced_by_cancel:
		running = true   # touch: the run button normally sprints only after a short delay; right after a sneak it runs at once

	if controls_locked:
		move_input = Vector2.ZERO
		running = false
		sprinting = false
		jump_pressed = false
	elif _ctrl_ramp < 1.0:                       # just stood up: walking speed and jump come back gradually
		_ctrl_ramp = minf(1.0, _ctrl_ramp + delta / 0.6)
		move_input *= smoothstep(0.0, 1.0, _ctrl_ramp)
		running = false
		sprinting = false
		jump_pressed = false


	# RPG in hand: walking only, no run / sprint / jump
	var wpn: Node = get_node_or_null("Weapons")
	if wpn != null and bool(wpn.get("equipped")) and String(wpn.get("weapon_id")) == "rpg":
		running = false
		sprinting = false
		jump_pressed = false

	# Two jump presses (or the double tap on the run button) in front of a wall up to 2 m: climb it.
	var jump_double: bool = false
	if jump_pressed:
		var now_s: float = Time.get_ticks_msec() / 1000.0
		jump_double = now_s - _last_jump_press <= MovementSystem.CLIMB_DOUBLE_WINDOW
		if _touch_controls != null and bool(_touch_controls.get("_jump_via_double_tap")):
			jump_double = true
		_last_jump_press = now_s
		if _touch_controls != null:
			_touch_controls.set("_jump_via_double_tap", false)

	# Jump towards an obstacle (crate, wall) while pushing the stick: climb up it.
	# Two presses climb it even when standing still.
	if jump_pressed and _move_sys != null and not _is_crouched and _move_sys.try_climb(jump_double, move_input.length() > 0.3):
		jump_pressed = false
		_jump_buffer_timer = 0.0

	# Weapon in hand + running: no jump. The jump input (e.g. the double tap on the run button) starts the slide instead.
	if jump_pressed and wpn != null and bool(wpn.get("equipped")) and not _is_crouched:
		var flat_speed: float = Vector2(velocity.x, velocity.z).length()
		if sprinting or running or flat_speed > run_speed * 0.9:
			jump_pressed = false
			if _move_sys != null:
				_move_sys.try_slide()

	if _rolling:
		_update_roll(delta, move_input)
		return

	# swimming (player/SwimController.gd): while it returns true it owns movement, facing and animation this frame
	if _swim != null and _swim.step(delta, move_input, jump_pressed):
		_camera_running = false
		_camera_sprinting = false
		return

	# slide (player/MovementSystem.gd): owns the body while it returns true
	if _move_sys != null and _move_sys.step(delta, move_input, jump_pressed):
		_camera_running = false
		_camera_sprinting = false
		return

	# new movement modules (player/movement/): after the old slide / cover, before the normal ground movement
	if _mv_hub != null and not _dead:
		_mv_hub.physics_step(delta)

	var on_floor_before_move: bool = is_on_floor()
	if _ground_lock_frames > 0:
		_ground_lock_frames -= 1
		on_floor_before_move = true # just (re)spawned: standing, movement allowed at once, no gravity pull this frame
		velocity.y = 0.0
		apply_floor_snap()
	if on_floor_before_move:
		_coyote_timer = COYOTE_TIME
	else:
		_coyote_timer = maxf(0.0, _coyote_timer - delta)
		velocity.y -= gravity * delta

	if jump_pressed:
		_jump_buffer_timer = JUMP_BUFFER_TIME
	else:
		_jump_buffer_timer = maxf(0.0, _jump_buffer_timer - delta)

	if _jump_buffer_timer > 0.0 and _coyote_timer > 0.0 and not _is_crouched:
		_jump_was_running = Vector2(velocity.x, velocity.z).length() > walk_speed * 0.65
		velocity.y = jump_velocity
		_jump_buffer_timer = 0.0
		_coyote_timer = 0.0
		_landing_timer = 0.0
		var jump_alias: String = "run_jump" if _jump_was_running else "jump"
		var jump_clip_length: float = _play_clip([jump_alias])
		var air_time: float = maxf(2.0 * jump_velocity / maxf(gravity, 0.01), 0.2)
		if jump_clip_length > 0.0:
			# Fit the clip's flight part (takeoff -> touchdown) to the real air time so the feet touch down when the body does.
			_set_time_scale(StringName(jump_alias), clampf(float(JUMP_CLIP_AIR_TIME[jump_alias]) / air_time, 0.7, 1.6))
		_jump_start_timer = air_time * 1.08 # keep the jump pose for the whole jump; fall_loop only if the fall lasts longer

	var local_direction := Vector3(move_input.x, 0.0, move_input.y)
	var world_direction := (Basis(Vector3.UP, _camera_yaw) * local_direction).normalized()
	var has_move_input: bool = move_input.length() > 0.08
	_has_move_input = has_move_input
	var target_speed: float = crouch_speed if _is_crouched else (sprint_speed if sprinting else (run_speed if running else walk_speed))
	if _move_sys != null:
		target_speed = _move_sys.speed_cap(target_speed)   # injured limp
	var input_strength: float = remap(clampf(move_input.length(), 0.08, 1.0), 0.08, 1.0, 0.4, 1.0)
	var target_horizontal_velocity: Vector3 = world_direction * target_speed * input_strength if has_move_input else Vector3.ZERO
	var control_rate: float = acceleration if has_move_input else deceleration
	if not on_floor_before_move:
		control_rate *= air_control
	if on_floor_before_move:
		# Gait is the ONLY smoothed value on the ground: body speed and animation both read it.
		var target_gait: float = _speed_to_gait(target_speed * input_strength) if has_move_input else 0.0
		if has_move_input and gait > 1.2 and _move_dir != Vector3.ZERO:
			# Sharp change of direction at speed: brake into it, then accelerate out (pivot).
			var turn_error: float = absf(angle_difference(atan2(_move_dir.x, _move_dir.z), atan2(world_direction.x, world_direction.z)))
			target_gait *= 1.0 - pivot_slowdown * smoothstep(0.9, 2.6, turn_error)
		if has_move_input and not _first_person and aim_override_t <= 0.0:
			# The body turns slowly: until it faces the stick direction the character walks slower, so legs and travel agree.
			var align: float = _body_forward().dot(world_direction)
			target_gait *= lerpf(0.65, 1.0, smoothstep(-0.3, 0.8, align))
		if _blocked_latch:
			# Pushing into a wall: do not wind up to run speed, so leaving the wall accelerates smoothly from walk.
			target_gait = minf(target_gait, _speed_to_gait(_real_speed_smoothed) + 0.35)
		var gait_rate: float = acceleration if target_gait > gait else deceleration
		gait = lerpf(gait, target_gait, 1.0 - exp(-maxf(gait_rate, 0.01) * delta))
		if target_gait == 0.0 and gait < 0.06:
			gait = 0.0 # skip the long exponential tail so the stop settles cleanly
		if has_move_input:
			if gait < 0.12 or _move_dir == Vector3.ZERO:
				_move_dir = world_direction # starting from rest: go where the stick points at once
			else:
				var current_angle: float = atan2(_move_dir.x, _move_dir.z)
				var wanted_angle: float = atan2(world_direction.x, world_direction.z)
				var angle: float = lerp_angle(current_angle, wanted_angle, 1.0 - exp(-direction_turn_rate * delta))
				_move_dir = Vector3(sin(angle), 0.0, cos(angle))
		if _move_dir != Vector3.ZERO:
			var travel_angle: float = atan2(_move_dir.x, _move_dir.z)
			if gait < 0.2:
				_move_yaw_rate = 0.0 # starting from rest: direction snaps, that is not a turn
			else:
				_move_yaw_rate = lerpf(_move_yaw_rate, angle_difference(_prev_move_angle, travel_angle) / maxf(delta, 0.0001), 0.5)
			_prev_move_angle = travel_angle
		var turn_target: float = 1.0
		if not _first_person and aim_override_t <= 0.0 and not weapon_aim:
			turn_target = _turn_anim_factor()
		_speed_turn_factor = lerpf(_speed_turn_factor, turn_target, 1.0 - exp(-14.0 * delta))
		# Starting from rest: the idle -> walk animation crossfade takes a moment, so the body waits for it instead of sliding off first.
		if has_move_input:
			_start_t += delta
		elif gait < 0.02:
			_start_t = 0.0
		_step_slow = maxf(_step_slow - delta, 0.0)
		var ground_speed: float = _gait_to_speed(gait) * _speed_turn_factor * smoothstep(START_DELAY, START_DELAY + 0.26, _start_t) * lerpf(1.0, 0.45, clampf(_step_slow / 0.7, 0.0, 1.0)) * WaterFx.speed_factor(self)   # section 4: wading slows
		# Aiming: side-steps and backwards are capped (realistic, legs no longer sprint sideways); forward keeps run/sprint.
		var cap_goal: float = 99.0
		if weapon_aim and not _first_person and _move_dir != Vector3.ZERO:
			var lm: Vector3 = (global_basis * Basis(Vector3.UP, visual_root.rotation.y - deg_to_rad(model_yaw_degrees))).inverse() * _move_dir
			cap_goal = lerpf(sprint_speed, AIM_SIDE_SPEED, clampf(absf(lm.x) * 1.4, 0.0, 1.0))
			cap_goal = lerpf(cap_goal, AIM_BACK_SPEED, clampf(lm.z * 1.6, 0.0, 1.0))
		_aim_cap = lerpf(_aim_cap, cap_goal, 1.0 - exp(-10.0 * delta))
		ground_speed = minf(ground_speed, _aim_cap)
		velocity.x = _move_dir.x * ground_speed
		velocity.z = _move_dir.z * ground_speed
	else:
		var velocity_blend := 1.0 - exp(-maxf(control_rate, 0.01) * delta)
		velocity.x = lerpf(velocity.x, target_horizontal_velocity.x, velocity_blend)
		velocity.z = lerpf(velocity.z, target_horizontal_velocity.z, velocity_blend)
		# Keep gait equal to the real speed in the air so landing continues smoothly.
		var air_speed := Vector2(velocity.x, velocity.z).length()
		gait = _speed_to_gait(air_speed)
		if air_speed > 0.1:
			_move_dir = Vector3(velocity.x, 0.0, velocity.z) / air_speed

	if aim_override_t > 0.0 and not _first_person and (_mv_hub == null or not _mv_hub.holds_aim_body()):
		# Weapon fire (WeaponController): the body quickly turns toward the aimed point, whatever the movement direction.
		aim_override_t -= delta
		visual_root.rotation.y = lerp_angle(visual_root.rotation.y, aim_override_yaw + deg_to_rad(model_yaw_degrees), 1.0 - exp(-26.0 * delta))
	elif _first_person:
		# First person: the visible body faces where the camera looks, so the view and the body never disagree.
		var fp_yaw: float = _camera_yaw + deg_to_rad(model_yaw_degrees)
		visual_root.rotation.y = lerp_angle(visual_root.rotation.y, fp_yaw, 1.0 - exp(-12.0 * delta))
		_last_move_direction = world_direction
	elif has_move_input:
		# Third-person free camera: the character turns smoothly toward where it is moving.
		# On the ground the body faces where it is really travelling (_move_dir), at a turn rate close to the
		# direction rate, so the feet never slide sideways while the path curves. In the air it follows the input.
		var face_direction: Vector3 = world_direction # the body turns (slowly) toward the stick; the travel direction then follows the BODY
		var desired_visual_yaw: float = atan2(-face_direction.x, -face_direction.z) + deg_to_rad(model_yaw_degrees)
		var face_rate: float = maxf(character_turn_speed, direction_turn_rate * 1.4) if on_floor_before_move else character_turn_speed
		# Slow, eased turn: exponential approach (soft start/finish) capped by a maximum angular speed, and slower
		# the faster the character moves. Replaces the old instant-feeling lerp.
		var turn_slow: float = lerpf(1.0, body_turn_fast_factor, clampf((gait - 1.0) / 2.0, 0.0, 1.0)) * (_mv_hub.turn_rate_scale() if _mv_hub != null else 1.0)
		var yaw_error: float = angle_difference(visual_root.rotation.y, desired_visual_yaw)
		var yaw_step: float = yaw_error * (1.0 - exp(-face_rate * turn_slow * delta))
		var yaw_cap: float = deg_to_rad(body_turn_max_deg_per_sec) * turn_slow * delta
		visual_root.rotation.y = wrapf(visual_root.rotation.y + clampf(yaw_step, -yaw_cap, yaw_cap), -PI, PI)
		if on_floor_before_move and _move_dir != Vector3.ZERO:
			# Travel follows where the body really faces, so the forward-run animation never drifts sideways.
			var follow: float = smoothstep(0.25, 1.0, gait)
			if follow > 0.0:
				var body_dir: Vector3 = _body_forward()
				var a_now: float = atan2(_move_dir.x, _move_dir.z)
				var a_body: float = atan2(body_dir.x, body_dir.z)
				var a_new: float = lerp_angle(a_now, a_body, follow * (1.0 - exp(-16.0 * delta)))
				_move_dir = Vector3(sin(a_new), 0.0, cos(a_new))
				var follow_speed: float = _gait_to_speed(gait) * _speed_turn_factor
				velocity.x = _move_dir.x * follow_speed
				velocity.z = _move_dir.z * follow_speed
		if use_turn_clips and _last_move_direction.length_squared() > 0.1:
			var turn_dot := _last_move_direction.normalized().dot(world_direction.normalized())
			if turn_dot < TURN_TRIGGER_DOT and _turn_lock_timer <= 0.0:
				_play_clip(["turn_180"])
				_turn_lock_timer = 0.55
			elif move_input.x < -0.65 and running and _turn_lock_timer <= 0.0:
				_play_clip(["turn_left"])
				_turn_lock_timer = 0.38
			elif move_input.x > 0.65 and running and _turn_lock_timer <= 0.0:
				_play_clip(["run_turn_right"])
				_turn_lock_timer = 0.38
		_last_move_direction = world_direction
	_turn_lock_timer = maxf(0.0, _turn_lock_timer - delta)

	if not on_floor_before_move and roll_anticipation_enabled and _anticipate_roll(delta):
		velocity.y += gravity * delta # _update_roll applies this frame's gravity itself
		_update_roll(delta, move_input)
		return
	if not on_floor_before_move and _anticipate_fall_ragdoll(delta):
		return   # the ragdoll took over in the air (see _anticipate_fall_ragdoll)

	if _mv_hub != null and not _dead:
		_mv_hub.velocity_step(delta, on_floor_before_move, world_direction if has_move_input else Vector3.ZERO)   # new movement modules: slope speed, stop, reversal

	if _blast_vel.length_squared() > 0.0004:
		velocity.x += _blast_vel.x
		velocity.z += _blast_vel.z
		_blast_vel *= exp(-4.0 * delta)
	if on_floor_before_move:
		_try_step_up(delta)
	_pre_move_vertical_speed = velocity.y # impact speed: read before the floor zeroes it
	move_and_slide()
	_track_fall()
	_update_bleeding(delta)
	_sync_gait_to_actual_speed(delta)
	_update_animation(delta, running, sprinting)
	_update_pose_layers(delta)
	_camera_running = running
	_camera_sprinting = sprinting

	if global_position.y < FALL_RESET_HEIGHT and not _dead:
		_place_on_ground(Vector3(0.0, 2.0, 20.0))
		_coyote_timer = 0.0
		_jump_buffer_timer = 0.0
