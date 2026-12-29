extends "res://vehicles/car/CarDoors.gd"


# ───────────── clips ─────────────

## المقطع الخام لكل ملف: نفتح مشهد الـ FBX مرة وحدة فقط في كل اللعبة (كان يتفتح لكل لاعب/أول ركوب = لاق)
static var _src_cache := {}


static func _extract_clip(path: String) -> Animation:
	var scene := ResourceTrace.load_res(path) as PackedScene
	if scene == null:
		push_warning("Car: animation not found: " + path)
		return null
	var root := scene.instantiate()
	var src: Animation = null
	for n in root.find_children("*", "AnimationPlayer", true, false):
		for an in (n as AnimationPlayer).get_animation_list():
			var a := (n as AnimationPlayer).get_animation(an)
			if an != "RESET" and (src == null or a.length > src.length):
				src = a
	var out: Animation = src.duplicate(true) if src != null else null
	root.free()
	return out


func _ensure_clip(p: CharacterPlayer, path: String, key: String) -> bool:
	var ap: AnimationPlayer = p._anim_player
	if ap == null or p._target_skeleton == null:
		return false
	var lib := ap.get_animation_library(&"")
	if lib == null:
		return false
	if lib.has_animation(key):
		return true
	var src: Animation = _src_cache.get(path) as Animation
	if src == null:
		src = _extract_clip(path)
		if src == null:
			return false
		_src_cache[path] = src
	var clip: Animation = src.duplicate(true)
	var sk_path := String(ap.get_parent().get_path_to(p._target_skeleton))
	for i in clip.get_track_count():
		var old := String(clip.track_get_path(i))
		if old.find(":") >= 0:
			clip.track_set_path(i, NodePath(sk_path + ":" + old.get_slice(":", old.get_slice_count(":") - 1)))
	clip.loop_mode = Animation.LOOP_NONE
	lib.add_animation(key, clip)
	return true


## قياس مؤقت: يطبع أي خطوة في الركوب أخذت أكثر من 15 ملّي ثانية (ابحث في السجل عن [CarEnter])
func _perf(step: String, t0: int) -> int:
	var now := Time.get_ticks_usec()
	var ms := float(now - t0) / 1000.0
	if ms > 15.0:
		print("[CarEnter] %s: %.1f ms" % [step, ms])
	return now


func _attach_modifier(p: CharacterPlayer) -> bool:
	if _mod != null and is_instance_valid(_mod):
		return true
	_mod = p._target_skeleton.get_node_or_null("CarPose") as CarPoseModifier
	if _mod == null:
		_mod = CarPoseModifier.new()
		_mod.name = "CarPose"
		p._target_skeleton.add_child(_mod)
	_mod.clear_targets()
	return true


func _seek(p: CharacterPlayer, t: float) -> void:
	p._anim_player.seek(t, true)
	p._target_skeleton.force_update_all_bone_transforms()


func _heading(p: CharacterPlayer) -> Vector3:
	var right := _mod.bone_world(p._target_skeleton, "RightUpLeg") - _mod.bone_world(p._target_skeleton, "LeftUpLeg")
	right.y = 0.0
	return Vector3.UP.cross(right).normalized()


func _hips(p: CharacterPlayer) -> Vector3:
	return _mod.bone_world(p._target_skeleton, "Hips")


# ───────────── sequences ─────────────

func _begin(p: CharacterPlayer, path: String, key: String) -> bool:
	if not _ensure_clip(p, path, key) or not _attach_modifier(p):
		return false
	_clip = key
	_busy = true
	_dprog_open = _door_f   # a door left ajar stays where it is
	_dprog_close = 0.0
	_gate_phase = 0
	_hold_t = 0.0
	_ground_lift = 0.0
	_last_corr = Vector3.ZERO
	_xc_lean = Vector3.ZERO
	p._anim_player.speed_scale = 1.0
	return true


## Every ray / query of this car ignores its own body and the seated driver's bodies.
func _ex() -> Array[RID]:
	var a: Array[RID] = [chassis.get_rid()]
	a.append_array(_pilot_rids)
	return a


func _pilot_phys(p: CharacterPlayer, on: bool) -> void:
	if p == null or not is_instance_valid(p) or chassis == null:
		return
	if on:
		if _pilot_on:
			return
		_pilot_on = true
		_pilot_rids.clear()
		_pilot_bodies.clear()
		for n in p.find_children("*", "CollisionObject3D", true, false):
			_pilot_rids.append((n as CollisionObject3D).get_rid())
			if n is PhysicsBody3D:
				_pilot_bodies.append(n as PhysicsBody3D)
				chassis.add_collision_exception_with(n)
				(n as PhysicsBody3D).add_collision_exception_with(chassis)
		chassis.add_collision_exception_with(p)
		p.add_collision_exception_with(chassis)
		if p._ragdoll != null:
			p._ragdoll.set_vehicle_mode(true)   # the idle ragdoll bones are solid bodies inside the cabin
		p.collision_shape.set_deferred("disabled", true)   # the real body has no collision at all while driving
		return
	if not _pilot_on:
		return
	_pilot_on = false
	for b in _pilot_bodies:
		if is_instance_valid(b):
			chassis.remove_collision_exception_with(b)
			b.remove_collision_exception_with(chassis)
	chassis.remove_collision_exception_with(p)
	p.remove_collision_exception_with(chassis)
	_pilot_rids.clear()
	_pilot_bodies.clear()
	if p._ragdoll != null:
		p._ragdoll.set_vehicle_mode(false)
	if not p.is_dead():
		p.collision_shape.disabled = false   # enabled BEFORE car_end() places the player (the floor snap needs it)


# BOARD_CAM_ARM and _cam_ign now live in CarApi (CarPassengers, an ancestor of this script, uses them).
var _cam_saved_fp := false


## Boarding / leaving with the player's OWN camera: its spring arm must not collide with this car (before: the camera was pushed into the player's head / the roof).
func _cam_ignore_car(p: CharacterPlayer, on: bool) -> void:
	if p == null or not is_instance_valid(p) or p.spring_arm == null or chassis == null or on == _cam_ign:
		return
	_cam_ign = on
	if on:
		# the player's own first-person flag (while a driving camera is active the game keeps it in _dc_prev_fp)
		_cam_saved_fp = p._dc_prev_fp if p._dc_active else p._first_person
		p._first_person = false   # first-person has no body to look at: the third-person view is used for the animation only
		p._target_spring_length = maxf(p._cam_distance, BOARD_CAM_ARM)
	else:
		if p._dc_active:
			p._dc_prev_fp = _cam_saved_fp   # the driving camera remembers the REAL walking view, not the temporary one
		else:
			p._first_person = _cam_saved_fp
			p._target_spring_length = 0.0 if p._first_person else p._cam_distance
	for rid in [chassis.get_rid(), collision_rid]:
		if not (rid as RID).is_valid():
			continue
		if on:
			p.spring_arm.add_excluded_object(rid)
		else:
			p.spring_arm.remove_excluded_object(rid)


## The camera view while he boards / leaves: outside the door, behind the player, pulled back so the whole movement is visible.
func _door_view_pose(p: CharacterPlayer, side: float = 1.0) -> Dictionary:
	var face := -global_transform.basis.x * side
	face.y = 0.0
	return {"anchor": p.global_position + Vector3(0.0, p._camera_target_height(), 0.0), "yaw": atan2(-face.x, -face.z), "pitch": p.third_person_start_pitch,
		"arm": maxf(p._cam_distance, BOARD_CAM_ARM), "fov": p.walk_fov, "fp": false}


## While he boards, the camera turns (gently) behind the player so that it looks at the door he is walking to.
func _cam_face_door(p: CharacterPlayer, dt: float, side: float = 1.0) -> void:
	var face := -global_transform.basis.x * side
	face.y = 0.0
	if face.length() < 0.01:
		return
	var want := atan2(-face.x, -face.z)
	p._camera_yaw = lerp_angle(p._camera_yaw, want, clampf(dt * 3.0, 0.0, 1.0))
	p.camera_pivot.rotation = Vector3(p._pitch, p._camera_yaw, 0.0)   # (the pivot only follows _camera_yaw where the game applies it: here it must be applied by hand)


func _enter(p: CharacterPlayer) -> void:
	# glitch guard: a car waiting in the stash (hidden, 6000 m away), one that is already busy / driven, or a dead player would carry the player to the stash
	if not visible or chassis == null or chassis.global_position.y < -100.0 or not chassis.global_position.is_finite() or _busy or p == null or p.is_dead() or p.is_down() or p.car_busy:
		return
	push_warning("BREADCRUMB car: enter")
	var _p0 := Time.get_ticks_usec()
	if not _begin(p, CLIP_ENTER, "enter_car"):
		return
	_perf("ensure_clip", _p0)
	_door_skip = _door_gone()
	_door_was = 0.0
	_door_snd = false
	# no black fade and no cinematic camera: the player's own camera stays on the player while he walks to the door, opens it and sits down
	var _pt := Time.get_ticks_usec()
	p.car_begin()
	_pt = _perf("car_begin", _pt)
	_pilot_phys(p, true)   # the driver is not a physical body
	_cam_ignore_car(p, true)
	_pt = _perf("pilot_phys", _pt)
	_ui(true, false)
	_pt = _perf("ui", _pt)   # the walking controls vanish as soon as the boarding starts
	_vpos0 = p.visual_root.position
	_base_y = p.global_position.y
	var ap: AnimationPlayer = p._anim_player
	ap.play(_clip)
	ap.pause()
	_seek(p, 0.0)
	_foot_rel = _lowest_foot(p).y - p.visual_root.global_position.y   # standing pose of the clip: where the sole is relative to the body
	# 1) face the door (character looks towards the middle of the car), 2) put the left hand on the handle at GRAB_TIME
	p.global_position = to_global(Vector3(handle_pos.x + 1.1, 0.0, handle_pos.z))
	p.global_position.y = _base_y
	var face := -global_transform.basis.x
	face.y = 0.0
	p.visual_root.global_rotate(Vector3.UP, _heading(p).signed_angle_to(face.normalized(), Vector3.UP))
	_seek(p, GRAB_TIME)
	var hand := _mod.bone_world(p._target_skeleton, "LeftHand")
	var d := handle_world() - hand
	d.y = 0.0
	p.global_position += d
	# 3) where the hips end up at the end vs the seat: the difference is blended in after the grab
	var clip_len := ap.get_animation(_clip).length
	_seek(p, clip_len - 0.02)
	_c_end = to_global(seat_hips) - _hips(p)
	_seek(p, 0.0)
	_vis0 = p.visual_root.global_transform
	_pt = _perf("pose_setup", _pt)
	apply_local_look()   # أنا اللي بركب: السيارة تاخذ شكلي
	_pt = _perf("apply_local_look", _pt)
	state = S.ENTERING
	_running = true
	_guard_board(p)
	var t0 := ENTER_SKIP_T if _door_skip else 0.0   # no door: the clip starts after the hand has opened it and let go, he just walks in
	ap.play(_clip)
	if t0 > 0.0:
		ap.seek(t0, true)


func _exit(p: CharacterPlayer) -> void:
	if not visible or _busy or p == null or not p.car_busy or chassis == null or chassis.global_position.y < -100.0:   # nobody is in this car: nothing to get out of
		return
	if not _begin(p, CLIP_EXIT, "exit_car"):
		return
	_door_was = 0.0
	_door_snd = false
	_stop_driving()
	_door_skip = _door_gone()
	var gy := _ground_at(p, to_global(Vector3(handle_pos.x + 1.0, 0.0, handle_pos.z)), global_position.y + 2.0)   # the REAL ground beside the car now (before it used the height from when he got in: on a slope / ramp the legs were under the ground)
	_base_y = gy if not is_nan(gy) else global_position.y
	_cam_ignore_car(p, true)
	_cin_start(p, 3, 0.8, _cam_state(p))   # short glide from the driving camera to the player's own camera (no side view, no fade)
	var ap: AnimationPlayer = p._anim_player
	ap.play(_clip)
	ap.pause()
	_seek(p, 0.0)
	var fwd := global_transform.basis.z
	fwd.y = 0.0
	p.visual_root.global_rotate(Vector3.UP, _heading(p).signed_angle_to(fwd.normalized(), Vector3.UP))
	_seek(p, 0.0)
	var seat_w := to_global(seat_hips)
	var h0 := _hips(p)
	var d := seat_w - h0
	p.visual_root.global_position += Vector3(d.x, 0.0, d.z)
	_seek(p, 0.0)
	_c0y = seat_w.y - _hips(p).y
	_vis0 = p.visual_root.global_transform
	_sample_exit_grabs(p)   # (the door is NOT forced shut here any more: it stays as it is, only the hand moves it)
	_seek(p, ap.get_animation(_clip).length - 0.02)
	_foot_rel = _lowest_foot(p).y - p.visual_root.global_position.y   # last frame of the clip = standing on the ground
	_seek(p, 0.0)
	_exit_t0 = 0.0
	_exit_t1 = 1e9
	if _door_skip:   # no door: skip the part where the hand opens it and the part where it pulls it shut, the rest of the clip is the same
		_exit_t0 = _xo_t + 0.65   # was +0.9: he started the clip already half way out (the legs were out before the player saw anything)
		_exit_t1 = maxf(maxf(_xc_t - 0.5, _exit_t0 + 0.8), 2.9)   # ends before the hand reaches back for the (missing) door, but not before the body has left the seat
		_cin_dur = maxf((_exit_t1 - _exit_t0 + 0.4) / BOARD_SPEED, 0.5)   # the camera swing lasts as long as what is really played (it used 0.6 x the whole clip: too long / too short)
	state = S.EXITING
	_running = true
	_guard_board(p)
	ap.play(_clip)
	if _exit_t0 > 0.0:
		ap.seek(_exit_t0, true)


## يراقب ركوب / نزول السائق: الأنميشن انقطع أو وقف -> يرجعه، ثم يقفز لآخره، ثم يلغي العملية بأمان.
func _guard_board(p: CharacterPlayer) -> void:
	var ap: AnimationPlayer = p._anim_player
	var clip := _clip
	var seen := [0.0]   # آخر موضع سليم للمقطع
	var busy := func() -> bool: return _running and is_instance_valid(p)
	var progress := func() -> float:
		if ap.current_animation != clip:
			return -1.0
		seen[0] = ap.current_animation_position
		return seen[0]
	var fix := func(n: int) -> void:
		if n >= 3:
			_abort(p)
			return
		ap.active = true
		ap.speed_scale = BOARD_SPEED
		ap.play(clip)
		ap.seek(float(seen[0]) if n == 1 else ap.get_animation(clip).length - 0.02, true)
	ActionGuard.watch(self, "car_board", busy, progress, 1.5, fix)


## where the animated hand is at second t of the exit clip (linear between the samples)
func _xh_at(side: String, t: float) -> Vector3:
	var arr: Array = _xh_pos[side]
	if arr.is_empty():
		return Vector3.INF
	var f := clampf(t / XH_STEP, 0.0, float(arr.size() - 1))
	var i := int(f)
	var j := mini(i + 1, arr.size() - 1)
	return (arr[i] as Vector3).lerp(arr[j] as Vector3, f - float(i))


static var _grab_cache: Dictionary = {}


func _sample_exit_grabs(p: CharacterPlayer, hp: Vector3 = Vector3.INF, side: int = 1, dz: float = 0.0) -> void:
	var ap: AnimationPlayer = p._anim_player
	var n := ap.get_animation(_clip).length
	if not hp.is_finite():
		hp = handle_pos   # (the driver's door; a passenger passes the handle of his own seat)
	var h_closed := to_global(_door_rot_s(0.0, side, dz) * hp)
	var h_open := to_global(_door_rot_s(1.0, side, dz) * hp)
	var best_o := 1e9
	var best_c := 1e9
	_xo_t = 0.8
	_xc_t = maxf(n - 1.2, 2.0)
	_xh_len = n
	_xh_pos = {"L": [], "R": []}
	# the clip's hand path is the same every time for a character: sampled once, then reused (stored relative to the body, in car space)
	var key := "%d:%s" % [p._target_skeleton.get_instance_id(), _clip]
	var cached: Array = _grab_cache.get(key, [])
	var fresh: Array = []
	var origin: Vector3 = p.visual_root.global_position
	var car_basis := global_transform.basis.orthonormalized()
	var k := 0
	var t := 0.0
	while t <= n:
		if cached.is_empty():
			_seek(p, t)
			var inv := car_basis.inverse()
			fresh.append([inv * (_mod.bone_world(p._target_skeleton, "LeftHand") - origin), inv * (_mod.bone_world(p._target_skeleton, "RightHand") - origin)])
		var smp: Array = fresh[k] if cached.is_empty() else cached[k]
		k += 1
		var cy := _c0y * (1.0 - _ss(1.4, 2.8, t))
		for s in ["L", "R"]:
			var hand_p: Vector3 = origin + car_basis * (smp[0 if s == "L" else 1] as Vector3) + Vector3(0.0, cy, 0.0)
			(_xh_pos[s] as Array).append(hand_p)
			if t < n * 0.5:
				var d := hand_p.distance_to(h_closed)
				if d < best_o:
					best_o = d
					_xo_t = t
					_xo_hand = s
			elif t >= n * 0.74:   # only the clip's own door-closing gesture (last quarter): the old search took ANY moment the hand passed near the open handle, e.g. the left hand while stepping out (xc_t 3.4 on Supra / Land Cruiser) -> the door shut by itself ~1.4 s before the arm gesture and the player "closed the air"
				var d2 := hand_p.distance_to(h_open)
				if d2 < best_c:
					best_c = d2
					_xc_t = t
					_xc_hand = s
		t += 0.05
	if cached.is_empty():
		_grab_cache[key] = fresh
	_xo_t = maxf(_xo_t, 0.45)
	_xc_t = clampf(_xc_t, _xo_t + 1.2, maxf(n - 1.0, _xo_t + 1.2))   # the push must fit inside the clip (it used to end after the clip: the door then shut by itself)
	_seek(p, 0.0)


## Snow on the body (roof, bonnet, boot, doors, spoiler): grows while the car stands in snowfall, melts away while it drives.
func _setup_car_snow() -> void:
	var src := ResourceTrace.load_res("res://world/surface_weather.gdshader") as Shader
	if src == null:
		return
	# the car has its OWN snow amount: the wet / rain globals are switched off for it (no puddles on a roof)
	var code := src.code
	code = code.replace("global uniform float weather_snow;", "uniform float weather_snow = 0.0;")
	code = code.replace("global uniform float weather_wet;", "const float weather_wet = 0.0;")
	code = code.replace("global uniform float weather_rain;", "const float weather_rain = 0.0;")
	var sh := Shader.new()
	sh.code = code
	_snow_mat = ShaderMaterial.new()
	_snow_mat.shader = sh
	_snow_mat.render_priority = -10
	for nm in ["Body", "Part_Hood", "Part_Roof", "Part_Trunk", "Part_FenderL", "Part_FenderR", "Part_QuarterL", "Part_QuarterR", "Part_BumperF", "Part_BumperR", "Part_SkirtL", "Part_SkirtR", "Driver_Door", "Passenger_Door", "spoiler", "rooffin", "bumpers", "skirt"]:
		for m in _meshes_of(_model.find_child(nm, true, false)):
			if m.material_overlay == null:
				m.material_overlay = _snow_mat
			elif m.material_overlay.resource_name == CarDamage.INNER_NAME:
				_snow_mat.next_pass = m.material_overlay   # a damaged car: snow on top, the black inner face stays
				m.material_overlay = _snow_mat


func _update_car_snow(delta: float) -> void:
	if _snow_mat == null:
		_setup_car_snow()
		if _snow_mat == null:
			return
	if _wc == null or not is_instance_valid(_wc):
		_wc = get_tree().get_first_node_in_group("weather_controller")
	var spd := absf(_rem_spd) if _remote else (_speed() if _drive else 0.0)
	var falling: bool = _wc != null and _wc.has_method("is_snowing") and bool(_wc.call("is_snowing"))
	if spd > 3.0:
		_car_snow = move_toward(_car_snow, 0.0, delta / 6.0)     # driving: the snow blows off / melts within seconds
	elif spd > 0.5:
		_car_snow = move_toward(_car_snow, 0.0, delta / 20.0)
	elif falling:
		_car_snow = move_toward(_car_snow, 1.0, delta / 60.0)    # standing in the snowfall: a layer builds up over ~a minute
	else:
		_car_snow = move_toward(_car_snow, 0.0, delta / 240.0)   # slow melt when it is not snowing
	_snow_mat.set_shader_parameter("weather_snow", _car_snow)


func _update_visuals(delta: float) -> void:
	_update_flat_fx(delta)
	_update_wheels(delta)
	_feed_tyre_fx(delta)   # after the car + wheels are placed for this frame
	_update_steering_wheel()
	_update_glow()
	if _eng != null:
		var fs := chassis.linear_velocity.dot(chassis.global_transform.basis.z) if (_drive and chassis != null) else 0.0
		var gear_spd := maxf(absf(fs), _ws)   # driven-wheel speed: wheelspin makes the engine rev
		if not _drive:   # a parked / other player's car: the gearbox follows the speed it reports (the driven car's gearbox runs in the physics)
			if _eng.running:
				_gbx.update(delta, gear_spd, _gas_v)
			else:
				_gbx.reset()
		_eng.update(delta, _gas_v, gear_spd)
		if _exh != null:
			_exh.update(delta, _gas_v, _eng.rpm, _eng.running)
	if _tyre != null and _drive:
		_tyre.update(delta, _fx.mark_level if _fx != null else 0.0, _speed())


var _far_acc: float = 0.0
const FAR_PARKED_M: float = 45.0


## True only when nothing is happening to this car and nobody is near enough to see its small parts.
func _parked_far() -> bool:
	if _drive or _remote or _busy or _running or state != S.IDLE or _cin != 0 or _pcin != 0 or chassis == null or not chassis.freeze:
		return false
	if _eng != null and _eng.running:
		return false
	var cam: Camera3D = get_viewport().get_camera_3d()
	return cam != null and cam.global_position.distance_squared_to(global_position) > FAR_PARKED_M * FAR_PARKED_M


func _process(delta: float) -> void:
	_update_car_snow(delta)
	_net_tick(delta)
	if _drive and chassis != null:
		var pf := Engine.get_physics_frames()
		if pf != _pf_seen:   # a new physics step has run: its result (after the step) is the new "current" pose, exactly like Godot's own interpolation
			_pf_seen = pf
			_t_prev = _t_pre   # pose before the LAST step (not the pose seen last frame: with 2-3 ticks in one frame that one is older and the car lagged one tick, then jumped)
			_t_curr = chassis.global_transform
			if _t_prev.origin.distance_squared_to(_t_curr.origin) > 100.0:
				_t_prev = _t_curr   # teleport / respawn: no streak
		global_transform = _t_prev.interpolate_with(_t_curr, Engine.get_physics_interpolation_fraction())
	# a parked car far from the camera: wheels / steering wheel / lamps / engine do not change, update them only twice a second
	if _parked_far():
		_far_acc += delta
		if _far_acc >= 0.5:
			_update_visuals(_far_acc)
			_far_acc = 0.0
	else:
		_far_acc = 0.0
		_update_visuals(delta)
	_gunner_tick(delta)
	_pass_tick(delta)
	_pass_net_tick(delta)
	var p := _player()
	if p == null or _fade == null:
		return
	_tc()   # keeps the HUD signals connected
	if _cin != 0:
		_cinema(p, delta)
	if _pcin != 0:
		_pass_cinema(p, delta)
	if state != S.IDLE and p.is_dead():
		_abort(p)
		return
	if _running:
		_tick(p)
	# the round "get in" button (same look as the other HUD buttons) shows only next to the car
	_set_prompt(state == S.IDLE and _cin == 0 and not _busy and not _remote and not _blast_fly and _wrecked_t <= 0.0 and not _burnt and not _running and _near_door(p) and not p.is_dead() and not p.car_busy and not p.is_down() or _gunner_free(p) or _pass_free(p) >= 0)
	if state == S.SEATED and not _running:
		_hold_seated(p)


func _set_prompt(on: bool) -> void:
	if on == _prompt_on:
		return
	_prompt_on = on
	if on:
		# شكل السيارة (لوحة/زجاج/ألوان/ملصقات) يتجهز وأنت قريب منها، مو لحظة الضغط على الركوب
		# (كان ينبني بعد الضغط مباشرة = لاق قبل فتح الباب). لو الشكل نفسه، apply_local_look ما يسوي شي.
		call_deferred(&"apply_local_look")
	var t := _tc()
	if t != null:
		t.set_car_prompt(on)


func _ss(a: float, b: float, t: float) -> float:
	return smoothstep(a, b, t)


func _tick(p: CharacterPlayer) -> void:
	var ap: AnimationPlayer = p._anim_player
	var dt := get_process_delta_time()
	var entering := state == S.ENTERING
	if (entering or state == S.EXITING) and _cin == 0:
		_cam_face_door(p, dt)
	var t := ap.current_animation_position if ap.is_playing() else ap.get_animation(_clip).length
	var corr := Vector3.ZERO
	var wheel := 0.0
	var hw := {"L": 0.0, "R": 0.0}
	var leg := 0.0
	var phase := 0            # 1 = the hand opens the door now, 2 = the hand pushes it shut now (the clip waits for the hand in these two windows)
	var ph_hand := "L"
	var open_want := 0.0      # what the clip wants (time of the clip): the door only gets there while the hand is on it
	var close_want := 0.0
	if entering:
		# the body only walks in AFTER the door is fully open (before: it started at 1.3 s while the door was half open = he went through the door)
		corr = Vector3(_c_end.x, 0.0, _c_end.z) * _ss(ENTER_SKIP_T, 3.4, t) + Vector3(0.0, _c_end.y, 0.0) * _ss(2.3, 3.3, t)
		open_want = _ss(GRAB_TIME, ENTER_SKIP_T, t)    # the door starts when the hand HOLDS the handle (GRAB_TIME), before it started at 0.9 s, before the hand was there
		close_want = _ss(3.6, 4.5, t)
		hw["L"] = _ss(0.55, 0.85, t) * (1.0 - _ss(ENTER_SKIP_T - 0.05, ENTER_SKIP_T + 0.15, t))   # the hand stays on the handle for the whole pull
		wheel = _ss(4.3, 4.9, t)
		leg = _ss(2.3, 3.0, t)
		if t >= GRAB_TIME and t <= ENTER_SKIP_T:
			phase = 1
	else:
		corr = Vector3(0.0, _c0y * (1.0 - _ss(1.4, 2.8, t)), 0.0)
		open_want = _ss(_xo_t - 0.05, _xo_t + 0.6, t)
		close_want = _ss(_xc_t, _xc_t + 0.9, t)
		# pushing the door shut: the clip was made for another car, so after getting out the body stands too far from THIS car's handle and the
		# arm (two-bone IK stops at its full length) pushed the air. The body now leans / steps towards the handle for the push (the animated
		# hand is brought onto the handle, the arm only has to bridge the last bit), then goes back by the end of the clip.
		if not _door_skip:
			# no fade-out any more (the clip ends only ~0.1 s after the push, so any fade-out was a 0.9 m slide in 0.1 s): the body keeps the
			# lean it had when the door latched shut and he simply ends up standing next to the door he has just closed
			var wc := _ss(_xc_t - 0.5, _xc_t - 0.05, t)
			if wc > 0.001:
				if _dprog_close < 0.9:
					var hp_a := _xh_at(_xc_hand, t)
					if hp_a.is_finite():
						var hd := to_global(_door_rot(_door_f) * handle_pos) - hp_a
						hd.y = 0.0
						if hd.length() > XC_REACH_MAX:
							hd = hd.normalized() * XC_REACH_MAX
						_xc_lean = hd * wc
				corr += _xc_lean
		wheel = 1.0 - _ss(0.3, 0.9, t)
		leg = 1.0 - _ss(2.2, 3.2, t)
		hw[_xo_hand] = maxf(float(hw[_xo_hand]), _ss(_xo_t - 0.35, _xo_t - 0.05, t) * (1.0 - _ss(_xo_t + 0.6, _xo_t + 0.9, t)))
		hw[_xc_hand] = maxf(float(hw[_xc_hand]), _ss(_xc_t - 0.35, _xc_t - 0.05, t) * (1.0 - _ss(_xc_t + 0.9, _xc_t + 1.2, t)))
		if t >= _xo_t and t <= _xo_t + 0.6:
			phase = 1
			ph_hand = _xo_hand
		elif t >= _xc_t - 0.05 and t <= _xc_t + 0.9:
			phase = 2
			ph_hand = _xc_hand
	# the body steps with the door so the hand that pulls it open never loses the handle
	if not _door_skip:
		if entering:
			var aw := float(hw["L"])
			if aw > 0.01:
				corr += _reach_shift(p, "L", handle_world()) * aw
		else:
			# leaving: he leans towards the handle only for the first third of the swing (the door then swings away and the arm just follows as far as it goes),
			# slow ease-out: a big fast step here was a visible lurch out of the seat and back
			var ow := _ss(_xo_t - 0.35, _xo_t - 0.05, t) * (1.0 - _ss(_xo_t + 0.2, _xo_t + 1.0, t))
			if ow > 0.01:
				var tgt := to_global(_door_rot(minf(_door_f, 0.35)) * handle_pos)
				corr += _reach_shift(p, _xo_hand, tgt).limit_length(0.3) * ow
	# ── the door follows the HAND ──
	# It opens only while the hand holds the handle, it shuts only while the hand pushes it (exit). If the hand is not on the door the clip WAITS
	# for it (DOOR_HOLD_MAX); opening then goes on anyway (he has to get through), closing is given up and the door STAYS OPEN. Nothing shuts it by itself.
	var door := _door_f
	var hold := false
	if _door_skip:   # broken-off door: it does not move, makes no sound and no hand reaches for its handle
		door = 0.0
		hw = {"L": 0.0, "R": 0.0}
		_gate_phase = 0
	else:
		if phase != _gate_phase:
			_gate_phase = phase
			_hold_t = 0.0
			_gate_grace = 0.0
		# The raw touch test flips true / false every frame when the hand sits right at the edge of the arm's reach (the body is moved by
		# _reach_shift, which itself depends on the reach = a feedback loop). Each flip stopped the clip for a frame and started it again =
		# the whole boarding stuttered, and because _hold_t was reset by every touch the wait never ran out. Now a touch is kept for 0.25 s
		# and _hold_t is NOT reset by it: the clip waits for the hand at most DOOR_HOLD_MAX per phase.
		if phase != 0 and _hand_on_door(p, ph_hand, float(hw[ph_hand])):
			_gate_grace = 0.25
		else:
			_gate_grace = maxf(_gate_grace - dt, 0.0)
		var touch := phase != 0 and _gate_grace > 0.0
		if phase == 1:
			if touch or _hold_t >= DOOR_HOLD_MAX or _dprog_open > 0.05:   # (once the door is moving it swings on: the hand cannot follow it all the way, never freeze the clip then)
				_dprog_open = maxf(_dprog_open, open_want)
			else:
				hold = true
		else:
			_dprog_open = maxf(_dprog_open, open_want)
		if entering:
			_dprog_close = close_want   # inside the car the hand cannot reach the outer handle: the clip itself shuts it (time of the clip, no timer of its own)
		elif phase == 2:
			if touch:
				_dprog_close = maxf(_dprog_close, close_want)
			elif _hold_t < DOOR_HOLD_MAX:
				hold = true
		door = clampf(_dprog_open - _dprog_close, 0.0, 1.0)
	set_door(door)
	_door_sfx(door)
	if hold:
		_hold_t += dt
	var spd := 0.0 if hold else BOARD_SPEED
	if ap.speed_scale != spd:
		ap.speed_scale = move_toward(ap.speed_scale, spd, dt * 10.0)   # the clip waits until the hand is really on the door (eased, never a hard stop / go)
	_ground_step(p, (not entering) and leg < 0.05, dt)   # feet never in the ground
	corr.y += _ground_lift
	_apply_ik(p, corr, hw, wheel, leg)
	# the body follows the hips (camera follows the body); the visual root stays on the planned path + correction
	var h := _hips(p)
	p.global_position = Vector3(h.x, _base_y, h.z)
	p.visual_root.global_transform = Transform3D(_vis0.basis, _vis0.origin + corr)
	_last_corr = corr
	var done := not ap.is_playing()
	if _door_skip and not entering and t >= _exit_t1 and ap.is_playing():
		ap.pause()   # no door to shut: he is out, the clip stops before the hand reaches back
		done = true
	if done:
		_running = false
		ap.speed_scale = 1.0
		if entering:
			state = S.SEATED
			_busy = false
			_c_hold = corr
			_seat_local = global_transform.affine_inverse() * Transform3D(_vis0.basis, _vis0.origin + corr)
			_cin_start(p, 4, 0.8, _cam_state(p))   # the player camera glides into the driving camera
			_start_driving()
		else:
			_finish_exit(p)


## How far the BODY has to move horizontally so that the arm (upper arm + forearm + palm) can reach `target` with the palm: 0 when it already can.
## Used while the hand pulls the door open: the door swings away from the hand, so the body steps with it (before: the hand was left in the air at
## ~0.5 m from the handle, the clip froze for DOOR_HOLD_MAX and then the door opened by itself). The shoulder is read WITHOUT the previous correction
## (no feedback loop).
func _reach_shift(p: CharacterPlayer, side: String, target: Vector3) -> Vector3:
	if _mod == null:
		return Vector3.ZERO
	var sk := p._target_skeleton
	var pre := "Left" if side == "L" else "Right"
	var sh_w := _mod.bone_world(sk, pre + "Arm")
	var sh := sh_w - Vector3(_last_corr.x, 0.0, _last_corr.z)
	var el := _mod.bone_world(sk, pre + "ForeArm")
	var wr := _mod.bone_world(sk, pre + "Hand")
	var reach := (sh_w.distance_to(el) + el.distance_to(wr) + CarPoseModifier.PALM_OFFSET) * 0.96
	var hv := target - sh
	var hh := Vector3(hv.x, 0.0, hv.z)
	var need_h := sqrt(maxf(reach * reach - hv.y * hv.y, 0.0))
	var ex := hh.length() - need_h
	if ex <= 0.0 or hh.length() < 0.001:
		return Vector3.ZERO
	return hh.normalized() * minf(ex, XC_REACH_MAX)


## The hand counts as ON the door when the arm IK (CarPoseModifier) can really put the palm on the handle: the IK weight is gripping (>= 0.5)
## and the handle is within the arm's reach from the shoulder (upper arm + forearm + palm). The animated hand position can NOT be used here:
## Car.gd runs before the skeleton modifiers are applied, so it always sees the hand WITHOUT the IK (a pickup's high handle was 0.3 m above the
## animated hand = never "touching" = the clip froze for DOOR_HOLD_MAX at every opening / closing and the door was left open after getting out).
func _hand_on_door(p: CharacterPlayer, side: String, w: float) -> bool:
	if w < 0.5 or _mod == null:
		return false
	var sk := p._target_skeleton
	var pre := "Left" if side == "L" else "Right"
	var sh := _mod.bone_world(sk, pre + "Arm")
	var el := _mod.bone_world(sk, pre + "ForeArm")
	var wr := _mod.bone_world(sk, pre + "Hand")
	var reach := sh.distance_to(el) + el.distance_to(wr) + CarPoseModifier.PALM_OFFSET
	return sh.distance_to(handle_world()) <= reach + DOOR_CONTACT_TOL * 0.5


func _lowest_foot(p: CharacterPlayer) -> Vector3:
	var fl := _mod.bone_world(p._target_skeleton, "LeftFoot")
	var fr := _mod.bone_world(p._target_skeleton, "RightFoot")
	return fl if fl.y < fr.y else fr


## ground height under pos (ray from `top` down), NAN if there is none. Ignores the car and the driver.
func _ground_at(p: CharacterPlayer, pos: Vector3, top: float) -> float:
	var q := PhysicsRayQueryParameters3D.create(Vector3(pos.x, top, pos.z), Vector3(pos.x, top - 8.0, pos.z), 1)
	var ex := _ex()
	if collision_rid.is_valid():
		ex.append(collision_rid)
	if p != null:
		ex.append(p.get_rid())
	q.exclude = ex
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	return (hit["position"] as Vector3).y if not hit.is_empty() else NAN


## Keeps the lowest foot on the ground: it can never sink below it (boarding / leaving). While leaving, once the legs are free of the car-floor IK,
## the body is also brought DOWN onto the ground (before it ended at the height of the seat: feet in the ground or floating, then a pop).
func _ground_step(p: CharacterPlayer, free: bool, dt: float) -> void:
	var sk := p._target_skeleton
	if _mod == null or _mod.find_bone(sk, "LeftFoot") < 0 or _mod.find_bone(sk, "RightFoot") < 0:
		return
	var low := _lowest_foot(p)
	var gy := _ground_at(p, low, _base_y + 1.5)
	if is_nan(gy):
		return
	var k := clampf(dt * 14.0, 0.0, 1.0)
	var need := (gy + _foot_rel) - low.y
	if free:
		_ground_lift = clampf(_ground_lift + need * k, -0.7, 0.8)
		_base_y = lerpf(_base_y, gy, k)   # he walks away: the ground under HIM is the base height
	else:
		_ground_lift = clampf(_ground_lift + need * k, 0.0, 0.8)


## Door sounds follow the door itself: the click + swing when it starts to open, the latch when it is shut again.
func _door_sfx(door: float) -> void:
	if door > 0.04 and _door_was <= 0.04:
		_door_snd = true
		GameSfx.play_at(self, "car_door_open", handle_world(), _door_db(), 1.0, maxf(_door_db(), 0.0))
	elif door < 0.04 and _door_was >= 0.04 and _door_snd:
		_door_snd = false
		GameSfx.play_at(self, "car_door_close", handle_world(), _door_db(), 1.0, maxf(_door_db(), 0.0))
	_door_was = door


func _apply_ik(_p: CharacterPlayer, corr: Vector3, hw: Dictionary, wheel: float, leg: float) -> void:
	_last_ik = [float(hw.get("L", 0.0)), float(hw.get("R", 0.0)), wheel, leg, corr.y]
	_apply_ik_mod(_mod, hw, wheel, leg, corr.y)


func _apply_ik_mod(mod: CarPoseModifier, hw: Dictionary, wheel: float, leg: float, corr_y: float) -> void:
	var lw := _wheel_grip(true)
	var rw := _wheel_grip(false)
	# each hand: the door handle (hw) or the steering wheel (wheel), whichever weighs more
	for s in ["L", "R"]:
		var h := float(hw.get(s, 0.0))
		mod.arm_w[s] = maxf(h, wheel)
		mod.arm_target[s] = handle_world() if h > wheel else to_global(lw if s == "L" else rw)
	var off := Vector3(0.0, -corr_y + (p_foot_y - ANIM_ANKLE_Y), 0.0)
	for s in ["L", "R"]:
		mod.leg_w[s] = leg
		mod.leg_offset[s] = off
