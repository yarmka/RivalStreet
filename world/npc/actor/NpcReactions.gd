extends "res://world/npc/actor/NpcBehavior.gd"


# ---------------------------------------------------------------- reaction to a pointed weapon (section 4)

## Is the player's aim ray (NpcWorld) passing through this citizen? Checked ~8x per second; picks surrender or flee at random.
func _scan_aim(delta: float) -> void:
	_scan_t -= delta
	if _scan_t > 0.0:
		return
	_scan_t = 0.12
	if _react_cd > 0.0 or not NpcWorld.aim_active or not NpcWorld.player_valid:
		return
	var chest: Vector3 = global_position + Vector3.UP * 1.3
	if chest.distance_to(NpcWorld.player_pos + Vector3.UP * 1.4) > AIM_RANGE:
		return
	var rel: Vector3 = chest - NpcWorld.aim_origin
	var t: float = rel.dot(NpcWorld.aim_dir)                 # distance along the ray
	if t < 0.5 or t > NpcWorld.aim_hit_dist + 0.8:           # behind the camera, or behind the wall / car the ray hits first
		return
	var perp: float = (rel - NpcWorld.aim_dir * t).length()
	if perp > AIM_RADIUS + 0.01 * t:
		return
	if (chest - (NpcWorld.player_pos + Vector3.UP * 1.4)).dot(NpcWorld.aim_dir) < 0.5:   # must be in front of the player
		return
	if not _can_notice_aim():
		return
	_start_reaction()


## The citizen must face the player (narrow cone) and have a clear line (no wall / car in between).
func _can_notice_aim() -> bool:
	var eye: Vector3 = global_position + Vector3.UP * 1.55
	var target: Vector3 = NpcWorld.player_pos + Vector3.UP * 1.5
	var to: Vector3 = target - eye
	var flat := Vector2(to.x, to.z)
	if flat.length() > 14.0:                  # close citizens sense a weapon even behind their back; far ones must look this way
		var fwd := Vector2(sin(rotation.y), cos(rotation.y))
		if fwd.dot(flat.normalized()) < cos(deg_to_rad(110.0)):
			return false
	var q := PhysicsRayQueryParameters3D.create(eye, target)
	q.collision_mask = 1
	q.exclude = [NpcWorld.player_rid]
	return get_world_3d().direct_space_state.intersect_ray(q).is_empty()


func _start_reaction() -> void:
	_pause_t = 0.0
	_face = Vector2.ZERO
	_end_wait = 0.0
	_hurry_t = 0.0
	_stroll_t = 0.0
	_overtake_t = 0.0
	_block_t = 0.0
	if _rng.randf() < 0.5:
		_start_surrender()
	else:
		_start_flee()


func _start_surrender() -> void:
	if _hop_active:
		_hop_join(false)
	_react = React.SURRENDER
	_sr_waiting = false
	_sr_wait = 0.0
	_lost_t = 0.0
	_sees = true
	_sight_t = 0.0
	gait = Gait.IDLE


func _start_flee(src: Vector2 = Vector2.INF, src_is_player: bool = true) -> void:
	if src != Vector2.INF:
		_threat = src
	_threat_player = src_is_player
	_scream(float(_persona["scream"]))   # frightened (personal chance)
	_react = React.FLEE
	_lost_t = 0.0
	_sees = true
	_flee_check_t = 0.0
	_flee_t = 0.0
	_calming = false
	_flee_prog_t = 0.0
	_flee_prog_d = 0.0
	_flee_corner_n = 0
	_hop_fail = 0
	_flee_best_d = 0.0
	_flee_best_t = 0.0
	_hop_active = false
	gait = Gait.RUN
	_threat_now()
	_flee_pick_dir()


func _end_reaction(rest_time: float) -> void:
	_calming = false
	_panic_delay = -1.0
	if _hop_active:
		_hop_join(false)
	_react = React.NONE
	_react_cd = REACT_COOLDOWN
	_sr_waiting = false
	_event_t = maxf(_event_t, _rng.randf_range(6.0, 14.0))
	if rest_time > 0.0:
		_begin_pause(rest_time, Vector2.ZERO)


## Can this citizen see the player? Distance, line of sight (walls / cars in between block it) and, if use_fov, the field of view in front of it.
func _sees_player(use_fov: bool) -> bool:
	if not NpcWorld.player_valid:
		return false
	var eye: Vector3 = global_position + Vector3.UP * 1.55
	var target: Vector3 = NpcWorld.player_pos + Vector3.UP * 1.5
	var to: Vector3 = target - eye
	if to.length() > (SIGHT_RANGE if use_fov else INF):
		return false
	if use_fov:
		var flat := Vector2(to.x, to.z)
		if flat.length() > 0.5:
			var fwd := Vector2(sin(rotation.y), cos(rotation.y))
			if fwd.dot(flat.normalized()) < cos(deg_to_rad(SIGHT_FOV_HALF_DEG)):
				return false
	var q := PhysicsRayQueryParameters3D.create(eye, target)
	q.collision_mask = 1
	q.exclude = [NpcWorld.player_rid]
	return get_world_3d().direct_space_state.intersect_ray(q).is_empty()


## SURRENDER: stand with raised hands while the player is in sight; when he is gone wait a little, then walk on.
func _think_surrender(delta: float) -> void:
	gait = Gait.IDLE
	_sight_t -= delta
	if _sight_t <= 0.0:
		_sight_t = 0.2
		_sees = _sees_player(true)
	if _sees:
		_lost_t = 0.0
		_sr_waiting = false
		return
	_lost_t += delta
	if not _sr_waiting:
		if _lost_t >= LOST_TIME:
			_sr_waiting = true
			_sr_wait = _rng.randf_range(3.0, 5.0)
		return
	_sr_wait -= delta
	if _sr_wait <= 0.0:
		_end_reaction(0.0)


# ---------------------------------------------------------------- panic and flight (RivalStreet S5)

## Hears a shot / explosion (NpcWorld.report_danger): after the personal reaction delay the citizen runs away from the source.
func _scan_danger(delta: float) -> void:
	if _panic_delay >= 0.0:
		_panic_delay -= delta
		if _panic_delay <= 0.0:
			_panic_delay = -1.0
			_panic_begin()
		return
	var seq: int = NpcWorld.danger_seq
	if seq == _danger_seen:
		return
	_danger_seen = seq
	var src := Vector2(NpcWorld.danger_pos.x, NpcWorld.danger_pos.z)
	var me := Vector2(global_position.x, global_position.z)
	var d: float = me.distance_to(src)
	var radius: float = NpcWorld.danger_radius * float(_persona["hear"])
	if d > radius:
		return
	if _react == React.FLEE:
		_threat = src                       # a new shot: the danger is there
		_threat_player = NpcWorld.danger_from_player
		_calming = false
		return
	if _react != React.NONE or _react_cd > 0.0:
		return
	if d > radius * 0.5 and _rng.randf() > lerpf(1.0, 0.35, (d - radius * 0.5) / (radius * 0.5)):
		return                              # far shots are not always noticed
	_panic_origin = src
	_panic_from_player = NpcWorld.danger_from_player
	var delay: float = float(_persona["delay"])
	if d < 12.0:
		delay *= 0.4
	if delay < 0.2:
		_panic_begin()
		return
	_panic_delay = delay
	if bool(_persona["look"]):
		_begin_pause(delay + 0.2, src)      # stands still and looks toward the sound first


func _panic_begin() -> void:
	_pause_t = 0.0
	_face = Vector2.ZERO
	_end_wait = 0.0
	_hurry_t = 0.0
	_stroll_t = 0.0
	_overtake_t = 0.0
	_block_t = 0.0
	if _react == React.NONE:
		_start_flee(_panic_origin, _panic_from_player)


func _threat_now() -> Vector2:
	if _threat_player and NpcWorld.player_valid:
		_threat = Vector2(NpcWorld.player_pos.x, NpcWorld.player_pos.z)
	return _threat


## Run speed of a fleeing citizen: personal multiplier, tires after `stamina` seconds, slows down gradually while calming.
func _flee_speed(v: float) -> float:
	v *= float(_persona["speed"])
	if _flee_t > float(_persona["stamina"]):
		v *= 0.82
	if _calming and _calm_total > 0.0:
		v = lerpf(WALK_SPEED * _speed_factor, v, clampf(_calm_t / _calm_total, 0.0, 1.0))
	return v


## FLEE: run away along the routes until FLEE_SAFE_DIST (100 m) from the threat, then calm down gradually (run -> walk -> stop).
func _think_flee(delta: float) -> void:
	gait = Gait.RUN
	_flee_t += delta
	_hop_cd = maxf(_hop_cd - delta, 0.0)
	if _calming:
		_calm_t -= delta
		if _calm_t <= 0.0:
			_end_reaction(_rng.randf_range(2.0, 4.0))
			return
	_flee_check_t -= delta
	if _flee_check_t > 0.0:
		return
	_flee_check_t = 0.5
	var dist: float = Vector2(global_position.x, global_position.z).distance_to(_threat_now())
	var lost: bool = _threat_player and not NpcWorld.player_valid
	if _calming:
		if dist < _calm_from - 25.0 and not lost:
			_calming = false                # the danger came closer again: run on
			_flee_best_d = dist
			_flee_best_t = 0.0
		return
	if _hop_active:
		return
	if dist > _flee_best_d + 3.0:
		_flee_best_d = dist
		_flee_best_t = 0.0
	else:
		_flee_best_t += 0.5
	if dist >= FLEE_SAFE_DIST or lost or _flee_t >= FLEE_MAX_TIME or _flee_best_t >= FLEE_STALL_TIME:
		_calm_from = dist
		_calming = true
		_calm_total = float(_persona["calm"])
		_calm_t = _calm_total
		return
	_flee_prog_t += 0.5
	var need_hop: bool = false
	if _flee_prog_t >= 3.0:
		if speed > 0.8 and dist - _flee_prog_d < 3.0:
			need_hop = true                 # no real progress (running round a loop): look for another route
		_flee_prog_d = dist
		_flee_prog_t = 0.0
	_flee_pick_dir(need_hop)


# ---------------------------------------------------------------- jumping out of the way of a fast car

## A fast car (NpcWorld.car_pos / car_vel, > 5 m/s) that would pass closer than ~2 m in the next 1.3 s: the citizen jumps sideways out of its path (away from
## the car's line, onto the free side, never through a wall) and scrams, then rejoins his route. Checked ~8x per second; a hop is not repeated for 2.5 s.
func _scan_cars(delta: float) -> void:
	_dodge_cd = maxf(_dodge_cd - delta, 0.0)
	_car_scan_t -= delta
	if _car_scan_t > 0.0:
		return
	_car_scan_t = 0.12
	if _dodge_cd > 0.0 or _hop_active or _knocked or _dead or NpcWorld.car_pos.is_empty():
		return
	var me := Vector2(global_position.x, global_position.z)
	for k in NpcWorld.car_pos.size():
		var v: Vector2 = NpcWorld.car_vel[k]
		var sp: float = v.length()
		if sp < 5.0:
			continue
		var rel: Vector2 = me - NpcWorld.car_pos[k]
		if rel.length() > 18.0:
			continue
		var dirv: Vector2 = v / sp
		var along: float = rel.dot(dirv)
		if along < 0.5 or along > sp * 1.3 + 2.0:
			continue                          # behind the car / too far ahead to matter
		var side: float = rel.dot(Vector2(-dirv.y, dirv.x))   # lateral offset from the car's line (+ = its left)
		if absf(side) > 2.1:
			continue
		var away := Vector2(-dirv.y, dirv.x) * (1.0 if side >= 0.0 else -1.0)
		for pick in [away, -away]:
			var target: Vector2 = me + pick * 3.0
			var space := get_world_3d().direct_space_state
			var q := PhysicsRayQueryParameters3D.create(Vector3(me.x, global_position.y + 0.9, me.y), Vector3(target.x, global_position.y + 0.9, target.y))
			q.collision_mask = 1
			if not space.intersect_ray(q).is_empty():
				continue
			_pause_t = 0.0
			_face = Vector2.ZERO
			_hop_active = true
			_hop_walk = false
			gait = Gait.RUN
			_hop_to = target
			_hop_route = _route_index
			_hop_s = _s
			_hop_t = 0.0
			_hop_limit = 2.5
			_dodge_cd = 2.5
			_scream(0.7)
			return
