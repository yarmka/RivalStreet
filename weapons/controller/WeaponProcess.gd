extends "res://weapons/controller/WeaponAnimation.gd"

const AIM_STANCE = preload("res://player/AimStance.gd")


func _game_running() -> bool:
	var mm := get_tree().get_first_node_in_group("main_menu")
	return mm == null or bool(mm.get("_started"))


## The body is doing a move that needs both arms / the whole body (slide, roll, climb): the weapon is put away for that moment,
## otherwise the arms stay stretched up to the gun while the body lies on the ground or hangs from a ledge.
## Aimed run: the gun is pushed forward (away from the chest / head) by an amount that grows with the real ground speed.
const AIM_RUN_PUSH_MAX := 0.09     # m at full aimed-run speed (raise = gun further from the body)
const AIM_RUN_PUSH_SPEED := 3.0    # m/s that gives the full push
var _run_push := 0.0
var _pitch_before := 0.0
## Carry stance (not aiming): x = muzzle pitch, y = yaw across the body (deg), driven by a spring.
var _carry := Vector2.ZERO
var _carry_v := Vector2.ZERO
var _calm_t := 0.0
const CARRY_RELAX_AFTER := 4.0   # s without aiming -> relaxed carry (muzzle down)


## Physical wall raise (every frame, also for remote players): one ray from the shoulder along the aim drives a damped spring.
func _wall_tick(delta: float) -> void:
	if _ik == null:
		return
	if player == null or not equipped or not _ik.active or _ik.shoulder_mid == Vector3.ZERO:
		_wall_x = 0.0
		_wall_v = 0.0
		_ik.wall_raise = 0.0
		return
	var spec: Array = WALL_SPEC.get(weapon_id, WALL_SPEC["m4"])
	var reach: float = spec[0]
	var o: Vector3 = _ik.shoulder_mid + _ik.aim_basis.x * 0.1
	var q := PhysicsRayQueryParameters3D.create(o, o - _ik.aim_basis.z * reach)
	q.collision_mask = 1
	q.exclude = [player.get_rid()]
	var hit := player.get_world_3d().direct_space_state.intersect_ray(q)
	var goal := 0.0
	if not hit.is_empty() and (hit["normal"] as Vector3).y < 0.7:   # floors and gentle slopes do not raise the gun
		goal = clampf((reach - o.distance_to(hit["position"])) / 0.3, 0.0, 1.0)
	var k: float = spec[1]
	var h := minf(delta, 0.033)
	_wall_v += ((goal - _wall_x) * k - _wall_v * 1.6 * sqrt(k)) * h
	_wall_x = clampf(_wall_x + _wall_v * h, 0.0, 1.1)
	_ik.wall_raise = _wall_x


func _body_busy() -> bool:
	if player == null:
		return false
	if bool(player.get("_rolling")):
		return true
	var ms = player.get("_move_sys")
	if ms != null and is_instance_valid(ms):
		return ms.call("is_sliding") == true or ms.call("is_climbing") == true
	return false


func _process(delta: float) -> void:
	_pump_copy()
	if _is_puppet:
		_puppet_tick(delta)
		if _ik != null and _ik.active:
			_update_recoil_anim(delta)
			_ik.pos_offset += _rc_p
			_ik.rot_offset = _ik.rot_offset * _recoil_basis()
		_wall_tick(delta)
		return
	var running := _game_running()
	if _dmg_ind == null and player != null and player.get("health") != null:
		_dmg_ind = DamageIndicator.new()
		add_child(_dmg_ind)
		_dmg_ind.call("setup", player)
	if running != _was_running:
		_was_running = running
		_last_idx = -999
		if running:
			_warm_all.call_deferred()
		if not running:
			equipped = false
			state = S.HIDDEN
			_set_rifle(false)
			_aiming = false
	if running:
		if false and WeaponDB.current_id() == "rpg":   # holding the RPG when the map starts: switch to the M4
			WeaponDB.select(WeaponDB.index_of("m4"))
		if false and WeaponDB.current_id() != "fist":
			WeaponDB.select(WeaponDB.index_of("fist"))   # any other way of changing the weapon is undone at once
		var idx := WeaponDB.current_index()
		if idx != _last_idx:
			_last_idx = idx
			var wid := String(WeaponDB.LIST[idx]["id"])
			var want := WEAPON_IDS.has(wid)
			if want and (not equipped or wid != weapon_id):
				_select_weapon(wid)
				equip()
			elif not want and equipped:
				unequip()
	var fp_mode := bool(player.get("_first_person"))
	var show := state != S.HIDDEN and not (bool(player.get("_dead")) or bool(player.get("_knocked")))
	if not show or state == S.HOLSTERING:
		_aiming = false
	var busy := show and _body_busy()
	player.set("weapon_aim", _aiming)
	AIM_STANCE.tick(player, show and _rifle_on and _aiming and not busy, delta)   # aiming-stance clips (player/AimStance.gd); off = ENABLED in AimStance.gd
	# first-person ADS: holding the aim button for ADS_HOLD_MS aims AND puts the sight in the middle of the screen (tap again to leave)
	if _touches.values().has("aim") and not _aim_long_done and Time.get_ticks_msec() - _aim_press_ms >= ADS_HOLD_MS and show and equipped:
		_aim_long_done = true
		if fp_mode and weapon_id != "rpg" and weapon_id != "sniper":
			_aiming = true
			_ads = not (_aim_was and _ads)
			if not _ads:
				_aiming = false
		elif _aim_was:
			_aiming = true   # a long press never switches aiming off
	if not _aiming or not fp_mode or state == S.HOLSTERING or not show:
		_ads = false
	_ads_e = move_toward(_ads_e, 1.0 if _ads else 0.0, delta * 5.0)
	_ik.ads_blend = _smoother(_ads_e)
	_ik.ads_cam = player.get("camera") as Camera3D
	_ik.ads_sight_h = float(ADS_SIGHT_H.get(weapon_id, 0.06))
	_ik.ads_depth = float(ADS_DEPTH.get(weapon_id, 0.42))
	_ik.ads_back = float(ADS_BACK.get(weapon_id, 0.4))
	var ads_fade := _ads_e > 0.2
	if ads_fade != _fade_ads and player.has_method("set_fp_fade"):
		_fade_ads = ads_fade
		player.call("set_fp_fade", 0.01 if ads_fade else FP_FADE_ARMED.x, 0.03 if ads_fade else FP_FADE_ARMED.y)
	var armed := show and _rifle_on
	if armed != _fade_armed and player.has_method("set_fp_fade"):
		_fade_armed = armed
		player.call("set_fp_fade", FP_FADE_ARMED.x if armed else 0.26, FP_FADE_ARMED.y if armed else 0.40)
	_hit_flash = maxf(0.0, _hit_flash - delta)
	if _skull_t > 0.0:
		_skull_t = maxf(0.0, _skull_t - delta)
		if _hud != null:
			_hud.queue_redraw()
	_pitch_before = float(player.get("_pitch"))   # before this frame's recoil is added
	_shake_t = _shake_t.move_toward(Vector2.ZERO, delta * 60.0)
	_gun_kick = move_toward(_gun_kick, 0.0, delta * 9.0)
	if _recoil_pending > 0.0:
		var rstep := _recoil_pending * (1.0 - exp(-28.0 * delta))
		_recoil_pending -= rstep
		_recoil_debt += rstep
		var pivot := player.get("camera_pivot") as Node3D
		if pivot != null and not (bool(player.get("_dead")) or bool(player.get("_knocked"))):
			var np := clampf(float(player.get("_pitch")) + rstep, -1.25, 1.15)
			player.set("_pitch", np)
			pivot.rotation.x = np
	_shake = _shake.lerp(_shake_t, 1.0 - exp(-40.0 * delta))
	_update_recoil_aim(delta, show)
	_update_environment(delta, show)
	_snipe_cd = maxf(0.0, _snipe_cd - delta)
	var sniping := weapon_id == "sniper" and equipped and show and _aiming
	_scope_e = move_toward(_scope_e, 1.0 if sniping else 0.0, delta * 3.2)
	var scoped_in := _scope_e > 0.9
	player.set("scope_zoom", _zoom if _scope_e > 0.0 else 1.0)
	player.set("scope_ease", smoothstep(0.0, 1.0, _scope_e))
	if _scope != null and _hud != null:
		var sh: Dictionary = {}
		if _scope_e > 0.6:
			var rc := _aim_cast()
			var h: Dictionary = rc["hit"]
			if not h.is_empty():
				var o: Vector3 = rc["o"]
				sh = {"position": h["position"], "normal": h["normal"], "dist": o.distance_to(h["position"])}
		_scope.call("tick", delta, smoothstep(0.0, 1.0, _scope_e), _nv, sh, _hud.size)
		# my laser dot is shown to the other players too (about 14 times a second while it is on)
		_laser_t -= delta
		if not sh.is_empty():
			if _laser_t <= 0.0:
				_laser_t = 0.07
				_laser_on = true
				var lan_l := _lan()
				if lan_l != null and lan_l.has_method("send_laser"):
					lan_l.call("send_laser", sh["position"], true)
		elif _laser_on:
			_laser_on = false
			var lan_o := _lan()
			if lan_o != null and lan_o.has_method("send_laser"):
				lan_o.call("send_laser", Vector3.ZERO, false)
	var ik_show := show and not busy
	if _ik != null:
		var still := _ik.get_parent().get_node_or_null("UpperStill")
		if still != null:
			still.set("armed", ik_show)
			still.set("aiming", _aiming)
	if _rig != null:
		_rig.visible = ik_show and not scoped_in
	if _ik != null:
		_ik.weight = move_toward(_ik.weight, 1.0 if ik_show else 0.0, delta * (6.0 if ik_show else 24.0))
		_ik.active = _ik.weight > 0.001
		_update_aim(fp_mode, delta)
		var t: Dictionary = tune["fp" if fp_mode else "tp"]
		var ae := _smoother(_aim_t)
		var rest := 1.0 - ae
		var kick := _gun_kick * _gun_kick
		_update_proc_anim(delta, ae)
		_update_recoil_anim(delta)
		var jit_p := _rc_p   # per-shot spring recoil (no random shake)
		_ik.aim_blend = ae
		_ik.hold_live = Vector2(player.velocity.x, player.velocity.z).length() < 0.4
		_ik.steady = bool(player.get("limping"))
		_ik.fit_key = weapon_id
		_ik.ads_kick = _recoil_basis()
		_update_carry(delta, ae)
		var run_sp := Vector2(player.velocity.x, player.velocity.z).length()
		var push_goal := clampf(run_sp / AIM_RUN_PUSH_SPEED, 0.0, 1.0) * AIM_RUN_PUSH_MAX * ae if (player.is_on_floor() and not bool(player.get("_is_crouched"))) else 0.0
		_run_push = lerpf(_run_push, push_goal, 1.0 - exp(-8.0 * delta))
		_ik.pos_offset = _wpos(t, weapon_id) + _low_pos.lerp(_aim_pos, ae) + jit_p + _proc_pos + Vector3(0.0, 0.0, -_run_push)
		var rot := Basis.from_euler(Vector3(deg_to_rad(t["rot"].x), deg_to_rad(t["rot"].y), deg_to_rad(t["rot"].z)))
		# ميلان السلاح للجنب وقت عدم التصويب
		rot = rot * Basis(Vector3.UP, deg_to_rad(_rest_yaw) * rest) * Basis(Vector3(0.0, 0.0, 1.0), deg_to_rad(_rest_roll) * rest)
		# رعشة السلاح عند الإطلاق: الفوهة ترتفع + اهتزاز عشوائي
		rot = rot * _recoil_basis()
		rot = rot * _proc_rot
		_ik.rot_offset = rot
		_wall_tick(delta)
		_ik.ads_blend *= 1.0 - minf(_wall_x, 1.0)   # sights leave the screen centre while the gun is raised
		_ik.scale_mul = float(t["scale"]) * lerpf(1.0, 1.0 if (weapon_id == "rpg" or weapon_id == "sniper" or weapon_id == "shotgun" or weapon_id == "uzi" or weapon_id == "akm") else AIM_SCALE_MUL, ae) * _wscale(weapon_id) * _rpg_size_fix(weapon_id, ae)
	if _flash != null:
		if _flash_t > 0.0 and _ik != null and ik_show and not scoped_in:
			_flash_t -= delta
			if not _flash.visible:
				_flash.global_transform = _ik.muzzle_xf(_flash_roll, _flash_scale) # first frame, before the IK runs
			_flash.visible = true
			_ik.flash_roll = _flash_roll
			_ik.flash_scale = _flash_scale * (0.55 + 0.45 * clampf(_flash_t / _flash_dur, 0.0, 1.0))
			_update_flash_light(clampf(_flash_t / _flash_dur, 0.0, 1.0))
		else:
			_flash.visible = false
	_update_overlay(delta, show)
	_update_hud(delta, show and running, fp_mode)


## Recoil recovery, sideways recoil, spread decay, aim fatigue and aim assist (items 9-16).
func _update_recoil_aim(delta: float, show: bool) -> void:
	_since_shot += delta
	# the part of the climb the player already pulled down himself must not be returned a second time
	_recoil_debt = maxf(0.0, _recoil_debt - maxf(0.0, _pitch_seen - _pitch_before))
	if _since_shot > 0.08:
		_bloom = move_toward(_bloom, 0.0, BLOOM_DECAY * delta)
	_sway_t += delta
	_aim_hold_t = _aim_hold_t + delta if (_aiming and show) else 0.0
	var pv := player.get("camera_pivot") as Node3D
	var alive := pv != null and not (bool(player.get("_dead")) or bool(player.get("_knocked")))
	if _yaw_pending != 0.0:
		var ystep := _yaw_pending * (1.0 - exp(-28.0 * delta))
		_yaw_pending -= ystep
		if absf(_yaw_pending) < 0.00001:
			_yaw_pending = 0.0
		if alive:
			var ny := wrapf(float(player.get("_camera_yaw")) + ystep, -PI, PI)
			player.set("_camera_yaw", ny)
			pv.rotation = Vector3(pv.rotation.x, ny, 0.0)
	if _recoil_debt > 0.0:
		if _since_shot > RECOIL_RECOVER_DELAY and _recoil_pending < 0.0005 and alive:
			var rec := _recoil_debt * (1.0 - exp(-RECOIL_RECOVER_RATE * delta))
			_recoil_debt -= rec
			var np := clampf(float(player.get("_pitch")) - rec * RECOIL_RECOVER_FRAC, -1.25, 1.15)
			player.set("_pitch", np)
			pv.rotation = Vector3(np, pv.rotation.y, 0.0)
		if _recoil_debt < 0.0003:
			_recoil_debt = 0.0
	# aim assist: look slows down while the crosshair is on a person (the ray is cast ~16 times a second, not every frame)
	_assist_t -= delta
	if _aiming and show and weapon_id != "rpg":
		if _assist_t <= 0.0:
			_assist_t = 0.06
			var ar := _aim_cast()
			var ah: Dictionary = ar["hit"]
			var ac = ah.get("collider") if not ah.is_empty() else null
			var on: bool = ac != null and is_instance_valid(ac) and (ac.has_method("npc_hit") or ac.has_method("zone_for_shape"))
			_assist_goal = AIM_ASSIST_SLOW if on else 1.0
	else:
		_assist_goal = 1.0
	_pitch_seen = float(player.get("_pitch"))
	_assist_cur = lerpf(_assist_cur, _assist_goal, 1.0 - exp(-14.0 * delta))
	var tcn: Node = get_tree().get_first_node_in_group("touch_controls")   # (_tc() lives in WeaponInput, which is BELOW this script in the chain)
	if tcn != null:
		tcn.set("look_scale", _assist_cur)


## 0 -> 1 -> 0 smooth pulse between a and b (seconds).
func _bump(t: float, a: float, b: float) -> float:
	if t <= a or t >= b:
		return 0.0
	return sin(PI * (t - a) / (b - a))


## Procedural weapon motion on top of the IK pose: fire kick per weapon, bolt / pump cycle, timed reload,
## walking bob, and a small lag when the camera turns. Offsets: +z = back, +y = up; euler x negative = muzzle up.
var _gait_amp := 0.0


## Spring-damper that brings the gun home after each shot.
func _update_recoil_anim(delta: float) -> void:
	var prof: Dictionary = RECOIL_ANIM.get(weapon_id, RECOIL_ANIM["m4"])
	var k: float = float(prof["k"])
	var c: float = float(prof["c"])
	var steps := ceili(minf(delta, 0.05) * 240.0)   # small fixed steps: the same kick height at 30 and 60 fps
	var h := minf(delta, 0.05) / float(maxi(steps, 1))
	for i in steps:
		_rc_pv += (-_rc_p * k - _rc_pv * c) * h
		_rc_p += _rc_pv * h
		_rc_rv += (-_rc_r * k - _rc_rv * c) * h
		_rc_r += _rc_rv * h
	_rc_p.z = minf(_rc_p.z, float(prof["back"]) * float(prof["cap"]))
	_rc_r.x = minf(_rc_r.x, float(prof["up"]) * float(prof["cap"]))
	# layered: gun first, then the shoulder, then the chest
	var w := sqrt(k)
	_sh_push = lerpf(_sh_push, _rc_p.z, 1.0 - exp(-3.0 * w * delta))
	_chest_rc = _chest_rc.lerp(Vector3(_rc_p.z, _rc_r.x, _rc_r.z), 1.0 - exp(-1.5 * w * delta))
	_ik.body_recoil = _chest_rc
	_ik.body_shoulder = float(prof["sh"]) * _sh_push / float(prof["back"])


func _recoil_basis() -> Basis:
	return Basis.from_euler(Vector3(deg_to_rad(-_rc_r.x), deg_to_rad(_rc_r.y), deg_to_rad(_rc_r.z)))


## Relaxed / ready / sprint carry. Fades out completely while aiming (ae = 1).
func _update_carry(delta: float, ae: float) -> void:
	_calm_t = 0.0 if _aiming else _calm_t + delta
	var goal := Vector2.ZERO
	var sp := Vector2(player.velocity.x, player.velocity.z).length()
	if weapon_id != "rpg":
		if player.is_on_floor() and sp > float(player.get("sprint_speed")) * 0.85:
			goal = Vector2(-12.0, 28.0)
		elif _calm_t > CARRY_RELAX_AFTER:
			goal = Vector2(-14.0, 0.0)
	var k: float = WALL_SPEC.get(weapon_id, WALL_SPEC["m4"])[1]
	var h := minf(delta, 0.033)
	_carry_v += ((goal - _carry) * k * 0.5 - _carry_v * 1.6 * sqrt(k * 0.5)) * h
	_carry += _carry_v * h
	_ik.carry = _carry * (1.0 - ae)
var _fade_ads := false


func _update_proc_anim(delta: float, ae: float) -> void:
	var pos := Vector3.ZERO
	var eul := Vector3.ZERO   # degrees
	var wid := weapon_id
	# 17: fire kick (back + muzzle climb) for the weapons whose model has no fire clip, and a heavier one for the big guns
	var k := _gun_kick * _gun_kick
	match wid:
		"uzi":
			pos.z += 0.012 * k
			eul.x -= 1.2 * k
		"akm":
			pos.z += 0.020 * k
			eul.x -= 2.0 * k
		"sniper":
			pos.z += 0.040 * k
			eul.x -= 3.0 * k
		"shotgun":
			pos.z += 0.055 * k
			eul.x -= 4.5 * k
	# 19 / 20: bolt after a sniper shot (sound at 0.55 s), pump after a shotgun shot (sound at 0.3 s)
	_cycle_t += delta
	if _cycle_kind == "bolt":
		eul.z += 24.0 * _bump(_cycle_t, 0.10, 0.95)
		eul.x -= 3.0 * _bump(_cycle_t, 0.15, 0.50)
		pos.z += 0.05 * _bump(_cycle_t, 0.25, 0.62)
		if _cycle_t > 1.0:
			_cycle_kind = ""
	elif _cycle_kind == "pump":
		eul.x -= 2.5 * _bump(_cycle_t, 0.0, 0.30)
		pos.z += 0.05 * _bump(_cycle_t, 0.04, 0.40)
		if _cycle_t > 0.5:
			_cycle_kind = ""
	# 21 / 22: timed reload (these weapons have no reload clip): the gun drops and tilts, with a dip at every magazine / shell moment
	var proc_rl := _reloading and (wid == "uzi" or wid == "akm" or wid == "sniper" or wid == "shotgun" or wid == "rpg")
	if proc_rl and not _rl_prev:
		_rl_t = 0.0
	_rl_prev = proc_rl
	_rl_w = move_toward(_rl_w, 1.0 if proc_rl else 0.0, delta * 5.0)
	if proc_rl:
		_rl_t += delta
	if _rl_w > 0.001:
		var u := clampf(_rl_t / maxf(_rl_dur, 0.1), 0.0, 1.0)
		var env := _smoother(minf(u / 0.15, 1.0)) * _smoother(minf((1.0 - u) / 0.15, 1.0))
		if not proc_rl:
			env = 0.0
		pos.y -= 0.07 * env
		pos.z += 0.03 * env
		eul.x += 22.0 * env
		eul.z += 14.0 * env
		for ev in _rl_events:
			var dip := _bump(_rl_t, float(ev) - 0.12, float(ev) + 0.12)
			pos.y -= 0.025 * dip
			eul.x += 4.0 * dip
	# 25: walking / running bob (almost gone while aiming)
	var sp := Vector2(player.velocity.x, player.velocity.z).length()
	var moving := clampf(sp / 5.0, 0.0, 1.0) if player.is_on_floor() else 0.0
	_bob_amp = lerpf(_bob_amp, moving * (1.0 - 0.85 * ae), 1.0 - exp(-8.0 * delta))
	_bob_t += delta * lerpf(6.0, 12.0, clampf(sp / 6.0, 0.0, 1.0))
	pos += Vector3(sin(_bob_t * 0.5) * 0.008, -absf(sin(_bob_t)) * 0.010, 0.0) * _bob_amp
	eul.z += sin(_bob_t * 0.5) * 1.5 * _bob_amp
	# 25b: aimed walk / run: the gun sways with the SAME gait cycle as the legs (phase read from the aim clip), so the arms are never frozen while the body runs
	var gait_ap := player.get("_anim_player") as AnimationPlayer
	var gait_on := gait_ap != null and gait_ap.is_playing() and String(gait_ap.current_animation).begins_with("aim_") \
			and gait_ap.current_animation_length > 0.1 and sp > 0.5 and player.is_on_floor() and not bool(player.get("_is_crouched"))
	_gait_amp = lerpf(_gait_amp, clampf((sp - 0.4) / 2.4, 0.0, 1.0) if gait_on else 0.0, 1.0 - exp(-7.0 * delta))
	if gait_on and _gait_amp > 0.001:
		var ph := gait_ap.current_animation_position / gait_ap.current_animation_length * TAU
		var ga := _gait_amp
		ga *= 0.3   # steadier gun / hands while walking aimed (was the full gait sway)
		pos += Vector3(sin(ph) * 0.010, cos(2.0 * ph) * 0.011, sin(2.0 * ph) * 0.007) * ga
		eul += Vector3(cos(2.0 * ph) * 1.1, sin(ph) * 1.3, sin(ph) * 2.0) * ga
	# 26: the gun lags behind a turning camera and catches up
	var yc := float(player.get("_camera_yaw"))
	var pc := float(player.get("_pitch"))
	if not _lag_inited:
		_lag_inited = true
		_lag_yaw = yc
		_lag_pitch = pc
	var dy := clampf(angle_difference(_lag_yaw, yc) / maxf(delta, 0.001), -8.0, 8.0)
	var dp := clampf((pc - _lag_pitch) / maxf(delta, 0.001), -8.0, 8.0)
	_lag_yaw = yc
	_lag_pitch = pc
	var lk: float = WALL_SPEC.get(weapon_id, WALL_SPEC["m4"])[1]
	var lh := minf(delta, 0.033)
	_lag_v += ((Vector2(dy, dp) - _lag) * lk - _lag_v * 1.4 * sqrt(lk)) * lh
	_lag += _lag_v * lh
	var lw := (1.0 - 0.7 * ae) * sqrt(130.0 / lk)
	pos.x += clampf(_lag.x * 0.005, -0.03, 0.03) * lw
	pos.y -= clampf(_lag.y * 0.005, -0.03, 0.03) * lw
	eul.y -= clampf(_lag.x * 1.2, -6.0, 6.0) * lw
	eul.x += clampf(_lag.y * 1.2, -6.0, 6.0) * lw
	_proc_pos = pos
	_proc_rot = Basis.from_euler(Vector3(deg_to_rad(eul.x), deg_to_rad(eul.y), deg_to_rad(eul.z)))


## Muzzle-flash light per weapon (range / brightness / tint) fading with the flash. The light already lives inside the flash node.
func _update_flash_light(k: float) -> void:
	if _flash == null:
		return
	if _flash_light == null or not is_instance_valid(_flash_light):
		var ls := _flash.find_children("*", "OmniLight3D", true, false)
		if ls.is_empty():
			return
		_flash_light = ls[0] as OmniLight3D
	var rng := 1.5
	var en := 3.2
	var col := Color(1.0, 0.70, 0.38)
	match weapon_id:
		"sniper":
			rng = 2.4
			en = 4.5
			col = Color(1.0, 0.65, 0.30)
		"shotgun":
			rng = 2.2
			en = 4.2
			col = Color(1.0, 0.55, 0.22)
		"akm":
			rng = 1.8
			en = 3.6
			col = Color(1.0, 0.62, 0.28)
		"uzi":
			rng = 1.3
			en = 2.6
			col = Color(1.0, 0.78, 0.45)
		"pistol":
			rng = 1.1
			en = 2.4
			col = Color(1.0, 0.72, 0.40)
	_flash_light.omni_range = rng
	_flash_light.light_energy = en * k * preload("res://weapons/FireFx.gd").light_mul()
	_flash_light.light_color = col


## How enclosed the player is (rays up and around, 3 times a second) -> reverb wetness of the gunshots.
func _update_environment(delta: float, show: bool) -> void:
	_env_t -= delta
	if _env_t > 0.0 or not show or player == null:
		return
	_env_t = 0.3
	var space := player.get_world_3d().direct_space_state
	var o: Vector3 = player.global_position + Vector3(0.0, 1.5, 0.0)
	var hits := 0.0
	var q := PhysicsRayQueryParameters3D.create(o, o + Vector3.UP * 9.0)
	q.collision_mask = 1
	q.exclude = [player.get_rid()]
	if not space.intersect_ray(q).is_empty():
		hits += 0.5
	for i in 8:
		var d := Vector3(cos(TAU * float(i) / 8.0), 0.0, sin(TAU * float(i) / 8.0))
		var q2 := PhysicsRayQueryParameters3D.create(o, o + d * 14.0)
		q2.collision_mask = 1
		q2.exclude = [player.get_rid()]
		if not space.intersect_ray(q2).is_empty():
			hits += 0.0625
	_env_enc = lerpf(_env_enc, hits, 0.5)
	WeaponSfx.set_environment(_env_enc)
