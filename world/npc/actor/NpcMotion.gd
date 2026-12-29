extends "res://world/npc/actor/NpcDeath.gd"

const WaterFx = preload("res://world/WaterEffects.gd")   # section 4: slowdown in the water


# ---------------------------------------------------------------- movement

func _update_speed(delta: float) -> void:
	_recent_speed = maxf(speed, _recent_speed - delta * 2.0)
	var goal: float = target_speed()
	if _end_wait > 0.0:
		_end_wait -= delta
		goal = 0.0
	if _hit_stun > 0.0:
		_hit_stun -= delta
		goal *= STUN_MOVE   # a hit citizen staggers on (slowed) instead of freezing on the spot
	if goal > 0.0:
		goal = _avoid(goal, delta)
	var brake: float = BRAKE_HARD if _react == React.SURRENDER else BRAKE
	speed = move_toward(speed, goal, (brake if goal < speed else ACCEL) * delta)


func _advance(delta: float) -> void:
	var length: float = float(_route["length"])
	_s += speed * delta * _dir * WaterFx.speed_factor(self)   # section 4: wading slows
	if _route["closed"]:
		_s = fposmod(_s, length)
	else:
		if _s >= length and _dir > 0.0:
			_s = length
			speed = 0.0
			if _react == React.FLEE:
				_flee_pick_dir()               # dead end: run back the other way or give up (surrender)
			else:
				_dir = -1.0
				_end_wait = END_WAIT
		elif _s <= 0.0 and _dir < 0.0:
			_s = 0.0
			speed = 0.0
			if _react == React.FLEE:
				_flee_pick_dir()
			else:
				_dir = 1.0
				_end_wait = END_WAIT


func _apply_transform(delta: float, snap: bool) -> void:
	var smp: Array = NpcPathData.sample(_route, _s)
	var d: Vector2 = smp[1]
	d *= _dir
	var right := Vector2(-d.y, d.x)
	var lane_goal: float = _lane_now()
	if snap:
		_lane_cur = lane_goal
	else:
		_lane_cur = lerpf(_lane_cur, lane_goal, 1.0 - exp(-(DETOUR_RATE if _detour_t > 0.0 else LANE_RATE) * delta))
	_off = right * _lane_cur
	var p: Vector2 = NpcPathData.to_world(smp[0]) + _off
	var next := Vector3(p.x, NpcPathData.ground_at(p.x, p.y), p.y)
	if not snap and _build_blocks(next):
		_dir = -_dir          # a player's building is on the walking line: turn back
		_s = fposmod(_s + speed * delta * _dir * 2.0, float(_route["length"])) if _route["closed"] else clampf(_s + speed * delta * _dir * 2.0, 0.0, float(_route["length"]))
		speed = 0.0
		return
	global_position = next
	_applied_pos = global_position
	var yaw: float = atan2(d.x, d.y)
	if snap:
		rotation.y = yaw
		return
	if _react == React.SURRENDER and NpcWorld.player_valid:
		if speed < 0.3:
			var to_pl := Vector2(NpcWorld.player_pos.x - p.x, NpcWorld.player_pos.z - p.y)
			if to_pl.length_squared() > 0.01:
				rotation.y = lerp_angle(rotation.y, atan2(to_pl.x, to_pl.y), 1.0 - exp(-TURN_RATE * 0.8 * delta))
		return
	if _pause_t > 0.0 and _face != Vector2.ZERO and speed < 0.05:
		var to_face: Vector2 = _face - p
		if to_face.length_squared() > 0.01:
			rotation.y = lerp_angle(rotation.y, atan2(to_face.x, to_face.y), 1.0 - exp(-TURN_RATE * 0.6 * delta))
		return
	if speed > 0.05 or _end_wait > 0.0 or _pause_t > 0.0:
		rotation.y = lerp_angle(rotation.y, yaw, 1.0 - exp(-TURN_RATE * delta))
