extends "res://player/parts/PlayerParkour.gd"


## Death camera focus: follows the ragdoll hips but never below the real ground. One ray down finds the floor under the body; if the
## ragdoll ever slips through the world (thin/missing collision) the camera holds its last good spot instead of following it underground.
func _death_cam_focus(hips: Vector3) -> Vector3:
	var q := PhysicsRayQueryParameters3D.create(hips + Vector3(0.0, 1.5, 0.0), hips + Vector3(0.0, -6.0, 0.0), 1)
	q.exclude = [get_rid()]
	var hit: Dictionary = get_world_3d().direct_space_state.intersect_ray(q)
	if not hit.is_empty():
		_death_floor_y = (hit["position"] as Vector3).y
	if hips.y < _death_floor_y - 0.6:
		return Vector3(_death_focus.x, maxf(_death_focus.y, _death_floor_y + 0.6), _death_focus.z)
	var f: Vector3 = hips + Vector3(0.0, 0.35, 0.0)
	f.y = maxf(f.y, _death_floor_y + 0.6)
	_death_focus = f
	return f


const FirstPersonBody = preload("res://player/FirstPersonBody.gd")
var _fp_rig: RefCounted = null
var _fp_extra := Vector2.ZERO


## First person: keeps the lens in front of / above the animated neck (player/FirstPersonBody.gd).
func _fp_rig_update(delta: float) -> void:
	if _fp_rig == null:
		_fp_rig = FirstPersonBody.new()
	if _first_person and not _dead and not _knocked and not car_busy:
		_fp_extra = _fp_rig.update(self, camera, _target_skeleton, delta)
	else:
		_fp_extra = _fp_rig.update(self, null, null, delta)


func _process(delta: float) -> void:
	# Camera work runs per rendered frame (not per physics tick) so it stays smooth on 90/120 Hz phones.
	if camera == null:
		return
	if _mv_hub != null and not car_busy:
		_mv_hub.frame_step(delta)   # new movement modules: visual work per rendered frame
	_update_first_person_fade()
	_aim_zoom_t = move_toward(_aim_zoom_t, 1.0 if (weapon_aim and not _dead) else 0.0, delta * 2.2)
	_aim_ease = smoothstep(0.0, 1.0, _aim_zoom_t) # slow-in / slow-out: cinematic push-in
	var camera_blend: float = 1.0 - exp(-maxf(camera_smoothing, 0.01) * delta)
	_update_render_offset()
	# Touch look is applied per rendered frame (not per physics tick) so the view turns smoothly at any refresh rate.
	if not _dead and _touch_controls != null and is_instance_valid(_touch_controls):
		# cinematic look: the finger's movement is not applied raw but eased in (nothing is lost: the unapplied rest is carried to the next frames)
		_look_pending += _touch_controls.consume_look()
		if _look_pending.length_squared() > 0.0001:
			var look_step: Vector2 = _look_pending * (1.0 - exp(-22.0 * delta))
			_look_pending -= look_step
			_apply_look(look_step * touch_sensitivity)
		else:
			_look_pending = Vector2.ZERO
	if _drive_cam_fresh():
		return   # the car owns the camera (drive_camera_rig, called by vehicles/Car.gd)
	elif _dc_active:
		_drive_cam_release()
	if _dead or _knocked:
		_pivot_base_y = lerpf(_pivot_base_y, third_person_height, camera_blend)
		spring_arm.spring_length = lerpf(spring_arm.spring_length, _target_spring_length, camera_blend * 0.5)
		spring_arm.position.x = lerpf(spring_arm.position.x, 0.0, camera_blend)
		spring_arm.position.z = lerpf(spring_arm.position.z, 0.0, camera_blend)
		if _dead and death_cam_anchor is Vector3:
			camera_pivot.global_position = death_cam_anchor
		elif _ragdoll != null and _ragdoll.active:
			var hp: Vector3 = _ragdoll.hips_position()
			if hp != Vector3.ZERO:   # (0,0,0) = the ragdoll is not in the tree: keep the camera where it is instead of flying to the world origin
				var focus: Vector3 = _death_cam_focus(hp)
				camera_pivot.global_position = camera_pivot.global_position.lerp(focus, 1.0 - exp(-6.0 * delta))
		var tr_d: Vector3 = _trauma_step(delta)
		camera.h_offset = tr_d.x
		camera.v_offset = tr_d.y
		camera.rotation.z = lerpf(camera.rotation.z, 0.0, camera_blend)
		return
	_fp_rig_update(delta)
	_pivot_base_y = lerpf(_pivot_base_y, _camera_target_height() + _fp_extra.y, camera_blend)
	var back_dir := Vector3(camera_pivot.global_basis.z.x, 0.0, camera_pivot.global_basis.z.z)
	var toward: float = 0.0
	if back_dir.length_squared() > 0.0001 and not _first_person:
		toward = maxf(0.0, Vector3(velocity.x, 0.0, velocity.z).dot(back_dir.normalized()))
	var extra_target: float = clampf(toward * 0.10, 0.0, 0.45)
	_cam_extra = lerpf(_cam_extra, extra_target, 1.0 - exp(-(10.0 if extra_target > _cam_extra else 3.0) * delta))
	var arm_target: float = _target_spring_length * lerpf(1.0, AIM_ARM_SCALE, _aim_ease)
	arm_target = lerpf(arm_target, 0.0, scope_ease)
	_drive_cam_extra = lerpf(_drive_cam_extra, _drive_cam_target if (Time.get_ticks_msec() - _drive_cam_stamp) < 250 else 0.0, 1.0 - exp(-3.0 * delta))
	arm_target += _drive_cam_extra
	spring_arm.spring_length = _smooth_arm(arm_target + (_cam_extra if _target_spring_length > 0.01 else 0.0), camera_blend, delta)
	var shoulder_target: float = 0.0 if _first_person else (_cam_shoulder + AIM_SHOULDER_ADD * _aim_ease) * (1.0 - scope_ease)
	spring_arm.position.x = lerpf(spring_arm.position.x, shoulder_target, camera_blend)
	# NOTE: never write camera.position.z: SpringArm3D owns it (it places the camera at the arm length every
	# physics tick). The first-person forward nudge therefore moves the arm itself.
	var forward_target: float = -(FIRST_PERSON_CAMERA_FORWARD + _fp_extra.x) if _first_person else -FIRST_PERSON_CAMERA_FORWARD * scope_ease
	spring_arm.position.z = lerpf(spring_arm.position.z, forward_target, camera_blend)
	_update_camera_follow(delta)
	_update_camera_effects(delta, _camera_running, _camera_sprinting)


func drive_camera(yaw: float, extra: float, rate: float, delta: float) -> void:
	_drive_cam_stamp = Time.get_ticks_msec()
	_drive_cam_target = extra
	if rate > 0.0:
		_camera_yaw = lerp_angle(_camera_yaw, yaw, 1.0 - exp(-rate * delta))
		camera_pivot.rotation = Vector3(_pitch, _camera_yaw, 0.0)


func _drive_cam_fresh() -> bool:
	return (Time.get_ticks_msec() - _drive_cam_stamp) < 250


## Driving camera (called every frame by vehicles/Car.gd). cfg: anchor (world pivot), heading / vel_yaw (camera yaw that looks along the car /
## along its movement), speed, slide, arm, pitch, fov, fp (cockpit: the head is faded), exclude (the car's body RID), reset, shoulder (optional: metres to the right).
## You can turn it by dragging (touch) or with the mouse; it swings back behind the car ~1.8 s after you let go.
var _fp_hd: float = 0.0   # car heading of the previous frame (cockpit camera: the look angle is kept RELATIVE to the car)


func drive_camera_rig(cfg: Dictionary, delta: float) -> void:
	_drive_cam_stamp = Time.get_ticks_msec()
	# Cockpit view with cfg "basis" (the car's transform basis): the camera is bolted to the car (yaw, pitch AND roll of the body) and keeps looking
	# straight ahead; only the player's own look input turns it (relative to the car), and it eases back to the front when he lets go.
	var rigid: bool = bool(cfg["fp"]) and typeof(cfg.get("basis")) == TYPE_BASIS and not bool(cfg.get("free", false))
	var first := not _dc_active
	if first:
		_dc_active = true
		_dc_prev_fp = _first_person
		_dc_sa_mask = spring_arm.collision_mask
	if first or bool(cfg.get("reset", false)):
		_camera_yaw = float(cfg["heading"])
		_pitch = float(cfg["pitch"])
		_dc_look_t = -100000
		_fp_hd = float(cfg["heading"])
		_dc_arm = float(cfg["arm"])
		camera.rotation.z = 0.0
		_drive_roll = 0.0
	var excl: RID = cfg["exclude"]
	if excl != _dc_excl:
		if _dc_excl.is_valid():
			spring_arm.remove_excluded_object(_dc_excl)
		if excl.is_valid():
			spring_arm.add_excluded_object(excl)
		_dc_excl = excl
	_first_person = bool(cfg["fp"])
	spring_arm.collision_mask = 0 if bool(cfg.get("free", false)) else _dc_sa_mask   # helicopter camera: no popping on buildings / trees
	var speed := float(cfg["speed"])
	var keep_look := bool(cfg.get("free", false)) or bool(cfg.get("keep_look", false))   # keep_look (armoured car): never swings back behind the car
	if rigid:
		var rel: float = wrapf(_camera_yaw - _fp_hd, -PI, PI)   # the angle the player gave the camera, relative to the car
		if (Time.get_ticks_msec() - _dc_look_t) > 1800 and not bool(cfg.get("look_back", false)):
			rel = lerp_angle(rel, 0.0, 1.0 - exp(-3.0 * delta))   # no input: back to looking straight ahead
			_pitch = lerpf(_pitch, float(cfg["pitch"]), 1.0 - exp(-2.0 * delta))
		_camera_yaw = wrapf(float(cfg["heading"]) + rel, -PI, PI)
	elif (Time.get_ticks_msec() - _dc_look_t) > 1800:
		if not keep_look:   # "free" (helicopter): the camera stays where you look, the stick is relative to it
			var goal := lerp_angle(float(cfg["heading"]), float(cfg["vel_yaw"]), 0.35)   # a bit towards where the car really goes: shows the slide
			goal += float(cfg.get("lead", 0.0))   # cfg "lead": the camera swings a little INTO the turn before the car has turned (anticipation)
			_camera_yaw = lerp_angle(_camera_yaw, goal, 1.0 - exp(-(2.2 + speed * 0.07) * delta))
		if not keep_look:
			_pitch = lerpf(_pitch, float(cfg["pitch"]), 1.0 - exp(-2.0 * delta))   # (the helicopter's free camera keeps where you look)
	var cb := 1.0 - exp(-8.0 * delta)
	var arm := float(cfg["arm"])
	# Look back (cfg "look_back", held): the camera swings round to the front of the car and looks back at it. Not in cockpit / hood views.
	var lb: bool = bool(cfg.get("look_back", false)) and arm > 0.1 and not bool(cfg.get("free", false))
	if lb:
		_dc_look_t = Time.get_ticks_msec()   # holds off the automatic swing-back while the button is down
		_camera_yaw = lerp_angle(_camera_yaw, wrapf(float(cfg["heading"]) + PI, -PI, PI), 1.0 - exp(-9.0 * delta))
		_pitch = lerpf(_pitch, -0.10, 1.0 - exp(-6.0 * delta))
	elif _dc_was_back:
		_dc_look_t = -100000   # released: swing back behind the car at once (smoothly, by the normal re-centring)
	_dc_was_back = lb
	var slide_pull: float = clampf(float(cfg.get("slide", 0.0)), 0.0, 1.0) * 0.9   # a hard drift: the camera backs off a little to show the whole car
	_dc_arm = lerpf(_dc_arm, arm + ((minf(speed * 0.04, 2.2) + slide_pull) if arm > 0.1 else 0.0), cb)
	# Switching the camera view (cfg "preset" changes): the pivot GLIDES from where it was to the new anchor instead of jumping;
	# the offset is measured once and then fades out, so it never lags behind a fast car.
	var anchor_pos: Vector3 = cfg["anchor"]
	var preset: int = int(cfg.get("preset", -1))
	if first or bool(cfg.get("reset", false)) or preset < 0:
		_dc_off = Vector3.ZERO
	elif preset != _dc_preset:
		_dc_off = (camera_pivot.global_position - anchor_pos).limit_length(6.0)
	_dc_preset = preset
	_dc_off = _dc_off.lerp(Vector3.ZERO, 1.0 - exp(-9.0 * delta))
	camera_pivot.global_position = anchor_pos + _dc_off
	_fp_hd = float(cfg["heading"])
	if rigid:
		var cb3: Basis = (cfg["basis"] as Basis).orthonormalized()
		camera_pivot.global_basis = cb3 * Basis(Vector3.UP, PI) * Basis.from_euler(Vector3(_pitch, _camera_yaw - float(cfg["heading"]), 0.0))
	else:
		camera_pivot.rotation = Vector3(_pitch, _camera_yaw, 0.0)
	if cfg.has("shoulder"):   # helicopter: the camera sits a little to the RIGHT of the vehicle (metres, smoothed; none in the cockpit view)
		spring_arm.position = Vector3(lerpf(spring_arm.position.x, 0.0 if _first_person else float(cfg["shoulder"]), cb), 0.0, 0.0)
	else:
		spring_arm.position = Vector3.ZERO
	spring_arm.spring_length = _smooth_arm(_dc_arm, 1.0, delta)
	camera.fov = lerpf(camera.fov, float(cfg["fov"]) + 14.0 * smoothstep(6.0, 42.0, speed), 1.0 - exp(-4.5 * delta))   # no widening when crawling, a clear rush above ~100 km/h
	camera.near = 0.02 if _first_person else 0.1
	var rumble: float = clampf(float(cfg.get("rumble", 0.0)), 0.0, 1.0)   # cfg "rumble": steady high-speed vibration (a low trauma floor)
	if rumble > 0.0 and camera_shake_enabled:
		trauma = maxf(trauma, rumble * 0.30)
	_update_speed_lines(float(cfg.get("lines", 0.0)), delta)
	_drive_roll = lerpf(_drive_roll, float(cfg.get("roll", 0.0)), cb)   # cfg "roll": banking in radians (cars / helicopter)
	var tr_v: Vector3 = _trauma_step(delta)
	camera.h_offset = tr_v.x
	camera.v_offset = tr_v.y
	camera.rotation.z = (0.0 if rigid else _drive_roll) + tr_v.z   # cockpit: the roll is already in the car's basis


## Radial speed streaks at the screen edge (below the touch HUD). intensity 0..1; hidden (no full-screen pass) when 0.
func _update_speed_lines(target: float, delta: float) -> void:
	if not speed_lines_enabled:
		target = 0.0
	_speed_i = lerpf(_speed_i, clampf(target, 0.0, 1.0), 1.0 - exp(-5.0 * delta))
	if _speed_i < 0.01 and target <= 0.0:
		_speed_i = 0.0
		if _speed_rect != null and is_instance_valid(_speed_rect):
			_speed_rect.visible = false
		return
	if _speed_rect == null or not is_instance_valid(_speed_rect):
		var shader := ResourceTrace.load_res("res://ui/speed_lines.gdshader") as Shader
		if shader == null:
			return
		_speed_layer = CanvasLayer.new()
		_speed_layer.name = "SpeedLinesLayer"
		_speed_layer.layer = 4   # under the touch HUD (10) and the damage vignette (50)
		add_child(_speed_layer)
		_speed_rect = ColorRect.new()
		_speed_rect.name = "SpeedLines"
		_speed_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_speed_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_speed_rect.color = Color.WHITE
		_speed_mat = ShaderMaterial.new()
		_speed_mat.shader = shader
		_speed_rect.material = _speed_mat
		_speed_layer.add_child(_speed_rect)
	_speed_rect.visible = true
	_speed_mat.set_shader_parameter("intensity", _speed_i)


var _look_pending: Vector2 = Vector2.ZERO   # eased touch-look rest (cinematic smoothing)


func _drive_cam_release() -> void:
	_dc_active = false
	var _old_pivot: Vector3 = camera_pivot.global_position   # where the driving camera is right now: the hand-over must start from here, not jump to the body
	spring_arm.collision_mask = _dc_sa_mask
	if _dc_excl.is_valid():
		spring_arm.remove_excluded_object(_dc_excl)
	_dc_excl = RID()
	_first_person = _dc_prev_fp
	_drive_roll = 0.0
	_update_speed_lines(0.0, 1.0)
	camera.rotation.z = 0.0
	camera.fov = walk_fov
	_pitch = 0.0 if _first_person else third_person_start_pitch
	camera_pivot.rotation = Vector3(_pitch, _camera_yaw, 0.0)
	_configure_camera(true)
	_reset_camera_follow()
	if not _dead:
		camera_pivot.global_position = _old_pivot   # bailed out of a moving car: the knocked-down follow code glides the pivot onto the ragdoll (no cut)


func _update_render_offset() -> void:
	if car_busy:   # the car sequence (vehicles/Car.gd) owns visual_root; writing it here every frame made the body drift away
		_render_offset = Vector3.ZERO
		_pi_prev = global_position
		_pi_curr = global_position
		return
	if _dead or _knocked:
		_render_offset = Vector3.ZERO
	else:
		_render_offset = _pi_prev.lerp(_pi_curr, Engine.get_physics_interpolation_fraction()) - global_position
		# the body climbs the kerb over ~0.4 s (not a pop): constant speed with a soft landing at the end, in step with the leg lift
		var catch_up: float = clampf(absf(_step_dy) * 2.0 + 0.24, 0.24, 0.85)
		if _step_chain_t > 0.0:   # climbing stairs: the drawn body keeps up with the treads
			_step_chain_t = maxf(_step_chain_t - get_process_delta_time(), 0.0)
			catch_up = clampf(absf(_step_dy) * 14.0 + 0.8, 0.8, 3.2)
		_step_dy = move_toward(_step_dy, 0.0, catch_up * get_process_delta_time())
		if absf(_step_dy) < 0.001:
			_step_dy = 0.0
		_render_offset.y += _step_dy
	visual_root.position = _visual_base_pos + global_basis.inverse() * _render_offset + Vector3(0.0, _roll_visual_dy, 0.0)


func _reset_camera_follow() -> void:
	_pi_prev = global_position
	_pi_curr = global_position
	_render_offset = Vector3.ZERO
	_cam_lag_h = Vector2.ZERO
	_cam_lag_y = 0.0
	_cam_move_time = 0.0
	_prev_player_pos = global_position
	camera_pivot.position = Vector3(0.0, _pivot_base_y, 0.0)


func _update_camera_follow(delta: float) -> void:
	# The pivot is a child of the player, so "lag" is stored as an offset against the player's movement:
	# each frame the offset absorbs the distance the player moved, then decays. Steady lag = speed / rate.
	var smooth_pos: Vector3 = global_position + _render_offset
	var moved: Vector3 = smooth_pos - _prev_player_pos
	_prev_player_pos = smooth_pos
	var local_render: Vector3 = global_basis.inverse() * _render_offset
	if moved.length_squared() > 9.0:
		_cam_lag_h = Vector2.ZERO # teleport / respawn: no long camera swoop
		_cam_lag_y = 0.0
	var weight_target: float = 1.0 if (camera_follow_enabled and not _first_person) else 0.0
	_cam_follow_weight = lerpf(_cam_follow_weight, weight_target, 1.0 - exp(-8.0 * delta))
	if _cam_follow_weight < 0.002 and weight_target == 0.0:
		_cam_follow_weight = 0.0
		_cam_lag_h = Vector2.ZERO
		_cam_lag_y = 0.0
		camera_pivot.position = Vector3(local_render.x, _pivot_base_y - swim_cam_dip + local_render.y, local_render.z)
		return
	_cam_lag_h -= Vector2(moved.x, moved.z)
	if Vector2(moved.x, moved.z).length() > 0.5 * delta:
		_cam_move_time += delta
	else:
		_cam_move_time = 0.0
	var rate_now: float = lerpf(camera_follow_start_rate, camera_follow_rate, smoothstep(0.0, camera_follow_start_ramp, _cam_move_time))
	_cam_lag_h *= exp(-rate_now * delta)
	if _cam_lag_h.length_squared() > camera_follow_max_lag * camera_follow_max_lag:
		_cam_lag_h = _cam_lag_h.limit_length(camera_follow_max_lag)
	# Never let the lag pull the camera INTO the character (running toward the camera): remove the part of the lag
	# that shortens the distance behind the player.
	var back_h := Vector2(camera_pivot.global_basis.z.x, camera_pivot.global_basis.z.z)
	if back_h.length_squared() > 0.0001:
		back_h = back_h.normalized()
		var along: float = _cam_lag_h.dot(back_h)
		if along < 0.0:
			_cam_lag_h -= back_h * along
	_cam_lag_y -= moved.y
	_cam_lag_y *= exp(-camera_follow_vertical_rate * delta)
	_cam_lag_y = clampf(_cam_lag_y, -camera_follow_vertical_max, camera_follow_vertical_max)
	var world_offset := Vector3(_cam_lag_h.x, _cam_lag_y, _cam_lag_h.y) * _cam_follow_weight
	var local_offset: Vector3 = global_basis.inverse() * world_offset
	camera_pivot.position = Vector3(local_offset.x + local_render.x, _pivot_base_y - swim_cam_dip + local_offset.y + local_render.y, local_offset.z + local_render.z)


func _bob_amplitude_for_gait(g: float) -> float:
	# Metres of vertical camera travel (first person). Walk -> run -> sprint rises gently; nothing at standstill.
	if g <= 0.0:
		return 0.0
	if g <= 1.0:
		return lerpf(0.0, 0.012, g)
	if g <= 2.0:
		return lerpf(0.012, 0.020, g - 1.0)
	return lerpf(0.020, 0.028, minf(g - 2.0, 1.0))


func _bob_cycles_per_second(speed: float) -> float:
	# One cycle = one full stride (left + right step), the same cycle the legs play, so the bob follows the footfalls' pace.
	if AnimationCatalog.sync_ready and AnimationCatalog.sync_length > 0.05:
		return _gait_time_scale(_anim_gait) / AnimationCatalog.sync_length
	return speed * 0.6 # fallback: ~1.65 m per stride


func add_trauma(amount: float, world_dir: Vector3 = Vector3.ZERO) -> void:
	if is_puppet or not camera_shake_enabled or camera == null:
		return
	amount = maxf(amount, 0.0)
	trauma = minf(1.0, trauma + amount)
	if world_dir.length_squared() > 0.0001:
		var l: Vector3 = camera.global_basis.inverse() * world_dir.normalized()
		_hit_kick = (_hit_kick + Vector2(l.x, l.y) * amount * 0.12).limit_length(0.12)
		_hit_roll = clampf(_hit_roll - l.x * amount * 0.05, -0.08, 0.08)


## Advances the trauma state one frame and returns (h_offset, v_offset, roll) to add to the camera.
func _trauma_step(delta: float) -> Vector3:
	if trauma <= 0.0005 and _hit_kick.length_squared() < 0.000001 and absf(_hit_roll) < 0.0002:
		trauma = 0.0
		_hit_kick = Vector2.ZERO
		_hit_roll = 0.0
		return Vector3.ZERO
	trauma = maxf(0.0, trauma - TRAUMA_DECAY * delta)
	var k: float = 1.0 - exp(-8.0 * delta)
	_hit_kick = _hit_kick.lerp(Vector2.ZERO, k)
	_hit_roll = lerpf(_hit_roll, 0.0, k)
	if _trauma_noise == null:
		_trauma_noise = FastNoiseLite.new()
		_trauma_noise.noise_type = FastNoiseLite.TYPE_PERLIN
		_trauma_noise.frequency = 1.0
		_trauma_noise.seed = 7
	var s: float = trauma * trauma * camera_shake_scale
	var t: float = Time.get_ticks_msec() * 0.001 * TRAUMA_FREQ
	return Vector3(
		_trauma_noise.get_noise_2d(t, 0.0) * TRAUMA_MAX_OFFSET * s + _hit_kick.x,
		_trauma_noise.get_noise_2d(t, 31.7) * TRAUMA_MAX_OFFSET * s + _hit_kick.y,
		_trauma_noise.get_noise_2d(t, 77.3) * TRAUMA_MAX_ROLL * s + _hit_roll)


## Hit feedback for the camera (the red screen edges are drawn by DeathScreen.gd).
func _on_hurt_camera(amount: float, hit_direction: Vector3) -> void:
	if is_puppet or _dead:
		return
	add_trauma(clampf(amount / 70.0, 0.12, 0.65), hit_direction)


func _smooth_arm(goal: float, blend: float, delta: float) -> float:
	if _arm_free < 0.0 or absf(spring_arm.spring_length - _arm_written) > 0.002:
		_arm_free = spring_arm.spring_length   # someone else wrote it (mode change, respawn, vehicle): adopt it
		_arm_cap = 99.0
	_arm_free = lerpf(_arm_free, goal, blend)
	if goal < 0.05 or _arm_free < 0.05:
		_arm_cap = 99.0
	elif spring_arm.get_hit_length() < _arm_written - 0.03:
		_arm_cap = maxf(spring_arm.get_hit_length(), 0.05)   # a wall: in at once
	else:
		_arm_cap = minf(_arm_cap + ARM_RELEASE_SPEED * delta, 99.0)
	_arm_written = minf(_arm_free, _arm_cap)
	return _arm_written


func _update_camera_effects(delta: float, running: bool, sprinting: bool) -> void:
	var horizontal_speed: float = Vector2(velocity.x, velocity.z).length()
	var grounded: bool = is_on_floor()
	var moving: bool = grounded and horizontal_speed > 0.35 and _anim_gait > 0.25 and not _is_crouched

	# --- step-synchronised bob ---
	var amp_target: float = 0.0
	if moving and camera_bob_enabled:
		amp_target = _bob_amplitude_for_gait(_anim_gait) * camera_bob_strength * (1.0 if _first_person else 0.5)
	var amp_rate: float = 9.0 if amp_target > _bob_amp else 14.0
	_bob_amp = lerpf(_bob_amp, amp_target, 1.0 - exp(-amp_rate * delta))
	if amp_target == 0.0 and _bob_amp < 0.0004:
		_bob_amp = 0.0 # standing still: exactly zero, no residual wobble
		_step_phase = 0.0
	else:
		_step_phase = fposmod(_step_phase + _bob_cycles_per_second(horizontal_speed) * TAU * delta, TAU)
	var bob_y: float = cos(_step_phase * 2.0) * _bob_amp # two dips per stride = one per step
	var bob_x: float = sin(_step_phase) * _bob_amp * 0.45 # one sway per stride

	# --- landing shake (event driven, decays to exactly zero) ---
	if camera_shake_enabled and grounded and not _camera_was_on_floor:
		_camera_shake_strength = lerpf(0.012, 0.06, _landing_intensity)
	_camera_was_on_floor = grounded
	_camera_shake_strength = lerpf(_camera_shake_strength, 0.0, 1.0 - exp(-6.5 * delta))
	var shake_x: float = 0.0
	var shake_y: float = 0.0
	if camera_shake_enabled and _camera_shake_strength > 0.0008:
		shake_x = sin(Time.get_ticks_msec() * 0.038) * _camera_shake_strength
		shake_y = cos(Time.get_ticks_msec() * 0.052) * _camera_shake_strength * 0.55
	else:
		_camera_shake_strength = 0.0

	var offset_blend: float = 1.0 - exp(-14.0 * delta)
	_camera_offset_x = lerpf(_camera_offset_x, bob_x + shake_x, offset_blend)
	_camera_offset_y = lerpf(_camera_offset_y, bob_y + shake_y, offset_blend)
	if absf(_camera_offset_x) < 0.0002 and absf(_camera_offset_y) < 0.0002 and _bob_amp == 0.0 and _camera_shake_strength == 0.0:
		_camera_offset_x = 0.0
		_camera_offset_y = 0.0
	var tr: Vector3 = _trauma_step(delta)
	camera.h_offset = _camera_offset_x + tr.x
	camera.v_offset = _camera_offset_y + tr.y

	# --- FOV follows speed ---
	var target_fov: float = walk_fov
	if sprinting and horizontal_speed > 0.5:
		target_fov = sprint_fov
	elif running and horizontal_speed > 0.5:
		target_fov = run_fov
	target_fov -= AIM_FOV_ZOOM * _aim_ease
	if scope_ease > 0.0 and scope_zoom > 1.0:
		target_fov = lerpf(target_fov, rad_to_deg(2.0 * atan(tan(deg_to_rad(walk_fov) * 0.5) / scope_zoom)), scope_ease)
	camera.fov = lerpf(camera.fov, target_fov, 1.0 - exp(-maxf(fov_smoothing, 0.01) * delta))

	# --- banking: sideways velocity plus the swing of the travel direction (direction changes) ---
	if camera_lean_enabled:
		var local_velocity: Vector3 = Basis(Vector3.UP, _camera_yaw).inverse() * Vector3(velocity.x, 0.0, velocity.z)
		var lean_roll: float = clampf(-local_velocity.x * 0.010, -0.035, 0.035) if grounded else 0.0
		var turn_roll: float = 0.0
		if grounded and camera_turn_roll_strength > 0.0:
			# Right turn = negative yaw rate = negative roll (same sign convention as the lateral lean above).
			turn_roll = clampf(_move_yaw_rate * 0.008 * clampf(gait / 2.0, 0.0, 1.0), -0.035, 0.035) * camera_turn_roll_strength
		var target_roll: float = clampf(lean_roll + turn_roll, -0.06, 0.06)
		_cam_roll = lerpf(_cam_roll, target_roll, 1.0 - exp(-6.0 * delta))
	camera.rotation.z = (_cam_roll if camera_lean_enabled else 0.0) + tr.z
