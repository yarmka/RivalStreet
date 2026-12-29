extends "res://world/npc/actor/NpcCore.gd"


func _process(delta: float) -> void:
	if _dead:
		_ensure_auto_anim()
		_tick_corpse(delta)
		return
	if _knocked:
		_ensure_auto_anim()
		_tick_knock(delta)
		return
	if puppet:
		_puppet_process(delta)
		return
	if _route.is_empty():
		return
	if not _hop_active:
		_check_displaced()
	if _lod == Lod.FAR or _cull != 0:
		# hidden (far), off screen or behind a wall: the same AI and route logic, only at a low rate (FAR 2 Hz, culled 10 Hz) and without any animation
		_far_acc += delta
		if _far_acc < (FAR_TICK if _lod == Lod.FAR else CULL_TICK):
			return
		if _player.active and _lod != Lod.FAR:
			_apply_anim_state()                  # e.g. a get-up clip switched the player back on while the citizen is culled
		var d: float = _far_acc
		_far_acc = 0.0
		_tick_timers(d)
		_think(d)
		if _hop_active:
			_hop_move(d)
			return
		_update_speed(d)
		_advance(d)
		_apply_transform(d, false)
		return
	if true:
		# every visible citizen (near and mid): the whole step (AI, walking) 25 times a second with the time collected since the last one
		_logic_acc += delta
		if _logic_acc < AiRate.tick - 0.004:
			return
		delta = _logic_acc
		_logic_acc = 0.0
	_tick_timers(delta)
	_think(delta)
	if _hop_active:
		_hop_move(delta)
		_play_for_speed(false)
		_mid_advance(delta)
		return
	_update_speed(delta)
	_advance(delta)
	_apply_transform(delta, false)
	_play_for_speed(false)
	_mid_advance(delta)


## MID citizens: the AnimationPlayer is in manual mode (_apply_anim_state), so the pose moves forward here with the same time step as the logic.
func _mid_advance(d: float) -> void:
	if _lod != Lod.MID or not _player.active:
		return
	if int(_player.callback_mode_process) != AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL:
		_apply_anim_state()                      # back from a knock-down / get-up: MID is stepped by hand again
		if int(_player.callback_mode_process) != AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL:
			return
	_player.advance(d)


## The citizen's voice (audio/sfx/npc): women and men scream differently; one scream at a time, then a pause.
func _scream(chance: float = 1.0) -> void:
	if _dead or _scream_cd > 0.0 or _rng.randf() > chance:
		return
	_scream_cd = _rng.randf_range(2.2, 3.4)
	GameSfx.voice(self, "npc_scream_f" if female else "npc_scream_m")


func _tick_timers(delta: float) -> void:
	_update_steps(delta)
	_scream_cd = maxf(_scream_cd - delta, 0.0)
	_event_t -= delta
	_hurry_t = maxf(_hurry_t - delta, 0.0)
	_stroll_t = maxf(_stroll_t - delta, 0.0)
	_turn_cd = maxf(_turn_cd - delta, 0.0)
	_overtake_t = maxf(_overtake_t - delta, 0.0)
	_limp_t = maxf(_limp_t - delta, 0.0)
	if _bleed_t > 0.0:
		_bleed_t -= delta
		_drip_t -= delta
		if _drip_t <= 0.0:
			_drip_t = 0.7 if speed > 0.5 else 1.5
			BloodStains.add(get_tree().current_scene, Vector3(global_position.x, NpcPathData.ground_at(global_position.x, global_position.z) + 0.02, global_position.z), Vector3.UP, randf_range(0.18, 0.32), 90.0, true)
	for k in _stop_cd.keys():
		var left: float = float(_stop_cd[k]) - delta
		if left <= 0.0:
			_stop_cd.erase(k)
		else:
			_stop_cd[k] = left


func _think(delta: float) -> void:
	_react_cd = maxf(_react_cd - delta, 0.0)
	if _react == React.NONE:
		_scan_cars(delta)
		_scan_aim(delta)
	if _react == React.NONE or _react == React.FLEE:
		_scan_danger(delta)
	if _react == React.SURRENDER:
		_think_surrender(delta)
		return
	if _react == React.FLEE:
		_think_flee(delta)
		return
	if _pause_t > 0.0:
		_pause_t -= delta
		gait = Gait.IDLE
		if _pause_t <= 0.0:
			_pause_t = 0.0
			_face = Vector2.ZERO
			_event_t = maxf(_event_t, _rng.randf_range(6.0, 14.0))
		return
	gait = Gait.RUN if _hurry_t > 0.0 else Gait.WALK
	if _end_wait > 0.0:
		return
	_check_stops()
	if _pause_t <= 0.0:
		_check_random()


func _begin_pause(seconds: float, look_at_world: Vector2) -> void:
	_pause_t = seconds
	_face = look_at_world
	_hurry_t = 0.0
	gait = Gait.IDLE


## Restaurants and street corners of the route: when the citizen reaches one, it may stop for a while (once per cooldown).
func _check_stops() -> void:
	var stops: Array = NpcPoi.stops_for(_route_index)
	for i in stops.size():
		if _stop_cd.has(i):
			continue
		var st: Dictionary = stops[i]
		if _route_dist(float(st["s"])) > POI_REACH:
			continue
		var is_restaurant: bool = StringName(st["kind"]) == &"restaurant"
		if _rng.randf() < (0.7 if is_restaurant else 0.2):
			_stop_cd[i] = 90.0
			if is_restaurant:
				var c: Vector2 = st["face"]
				_begin_pause(_rng.randf_range(6.0, 14.0), NpcPathData.to_world(c))
			else:
				_begin_pause(_rng.randf_range(2.0, 5.0), Vector2.ZERO)
			return
		_stop_cd[i] = 30.0


## Small random behaviour so the street does not look scripted.
func _check_random() -> void:
	if _event_t > 0.0:
		return
	_event_t = _rng.randf_range(10.0, 28.0)
	var r: float = _rng.randf()
	if r < 0.40:
		_begin_pause(_rng.randf_range(2.0, 6.0), Vector2.ZERO)
	elif r < 0.60:
		if _turn_cd <= 0.0:
			_reverse()
	elif r < 0.78:
		_hurry_t = _rng.randf_range(3.0, 7.0)
	else:
		_stroll_t = _rng.randf_range(8.0, 14.0)


func _reverse() -> void:
	_dir = -_dir
	_turn_cd = TURN_COOLDOWN
	_end_wait = 0.5                   # stand for a moment and turn on the spot


## Metres along the route between the citizen and distance s (shortest way on closed routes).
func _route_dist(s_other: float) -> float:
	var length: float = float(_route["length"])
	var d: float = absf(_s - s_other)
	if _route["closed"]:
		d = minf(d, length - d)
	return d


func _lane_default() -> float:
	return -LANE if _overtake_t > 0.0 else LANE


func _lane_now() -> float:
	return _lane_goal if _detour_t > 0.0 else _lane_default()


## Can a citizen stand at lateral lane `lane` for the stretch [a0, a1] metres ahead? (all sampled points must be sidewalk paving)
func _lane_walkable(me: Vector2, d: Vector2, right: Vector2, lane: float, side: float, a0: float, a1: float) -> bool:
	if absf(lane) > MAX_OFF:
		return false
	var off: Vector2 = NpcPathData.world_offset
	var base: Vector2 = me + right * (lane - _lane_cur)
	var edge: Vector2 = right * side * 0.25
	for a: float in [a0, (a0 + a1) * 0.5, a1]:
		var p: Vector2 = base + d * a
		if not SurfaceLookupScript.is_sidewalk(p.x, p.y, off):
			return false
		var q: Vector2 = p + edge
		if not SurfaceLookupScript.is_sidewalk(q.x, q.y, off):
			return false
	return true


## Section 1: instead of only stopping, the citizen works out whether it can walk AROUND whatever is in front of it (a car, the player,
## another citizen): it tries to pass on either side, checks that the strip beside the obstacle is really sidewalk, and shifts its lane.
## Only when no side is free does it slow down / stop (and after STUCK_TIME overtake on the other side of the pavement, then turn around).
## Returns the allowed speed.
func _avoid(goal: float, delta: float) -> float:
	var smp: Array = NpcPathData.sample(_route, _s)
	var d: Vector2 = smp[1]
	d *= _dir
	var right := Vector2(-d.y, d.x)
	var me := Vector2(global_position.x, global_position.z)
	_detour_t = maxf(_detour_t - delta, 0.0)
	var lane: float = _lane_now()
	var limit: float = goal
	var blocked: bool = false
	var pick_lane: float = 0.0
	var pick_found: bool = false
	var pick_cost: float = 1.0e9
	for k in NpcWorld.obs_pos.size():
		if NpcWorld.obs_id[k] == npc_id:
			continue
		var rel: Vector2 = NpcWorld.obs_pos[k] - me
		var r_o: float = NpcWorld.obs_rad[k]
		var ahead: float = rel.dot(d)
		if ahead < -(r_o + 0.6) or ahead > LOOK_AHEAD + r_o + 0.8:
			continue
		var lat: float = rel.dot(right) + _lane_cur          # obstacle lateral position relative to the route centre line
		var clear: float = r_o + BODY_RADIUS + 0.12
		if absf(lat - lane) >= clear + 0.05:
			continue                                          # not in the way of the lane I walk in
		if _detour_t > 0.0 and ahead < 0.0:
			_detour_t = DETOUR_HOLD                           # still beside it: keep the detour lane
			continue
		if ahead < -0.1 or ahead > LOOK_AHEAD + r_o:
			continue
		# something is in my lane: can I pass it on the right or on the left?
		var gap: float = ahead - r_o - BODY_RADIUS
		var found_here: bool = false
		for sgn: float in [1.0, -1.0]:
			var cand: float = lat + sgn * clear
			var cost: float = absf(cand - lane)
			if cost < pick_cost and _lane_walkable(me, d, right, cand, sgn, ahead - r_o - 0.6, ahead + r_o + 0.6):
				pick_cost = cost
				pick_lane = cand
				found_here = true
		if found_here:
			pick_found = true
			limit = minf(limit, goal * clampf(gap / 0.9, 0.55, 1.0))   # keeps walking while stepping aside
		else:
			pick_found = false
			pick_cost = 1.0e9
			blocked = true
			limit = minf(limit, goal * clampf(gap / 1.2, 0.0, 1.0))
			break
	if pick_found and not blocked:
		_lane_goal = pick_lane
		_detour_t = DETOUR_HOLD
	_wall_t -= delta
	if _wall_t <= 0.0:
		_wall_t = 0.2
		_wall_ahead = false
		if is_inside_tree() and _lod == Lod.NEAR and speed > 0.2:
			var fwd3 := Vector3(d.x, 0.0, d.y)
			var space := get_world_3d().direct_space_state
			for h: float in [0.3, 1.0]:
				var from3: Vector3 = global_position + Vector3.UP * h
				var q := PhysicsRayQueryParameters3D.create(from3, from3 + fwd3 * 0.9)
				q.collision_mask = 1
				if not space.intersect_ray(q).is_empty():
					_wall_ahead = true
					break
	if _wall_ahead:
		blocked = true
		limit = 0.0
	if blocked and limit < 0.15:
		_block_t += delta
		_free_t = 0.0
	else:
		_block_t = maxf(_block_t - delta * 2.0, 0.0)
		_free_t += delta
		if _free_t > 4.0:
			_stuck_stage = 0
	if _block_t > STUCK_TIME:
		_block_t = 0.0
		_stuck_stage += 1
		if _stuck_stage == 1:
			_overtake_t = OVERTAKE_TIME      # try the other side of the sidewalk
			_detour_t = 0.0
		else:
			_stuck_stage = 0
			_overtake_t = 0.0
			_detour_t = 0.0
			if _react == React.FLEE:
				_flee_pick_dir()
			else:
				_reverse()
	return limit
