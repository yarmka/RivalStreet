extends "res://world/npc/actor/NpcMotion.gd"


# ---------------------------------------------------------------- RivalStreet S6: network puppet

## [net id, x, z, yaw, speed, gait, reaction] of a living citizen (host -> everybody, ~10x/s)
func net_pack() -> Array:
	return [float(net_id), global_position.x, global_position.z, rotation.y, speed, float(gait), float(_react)]


## [net id, model id, route, x, z, yaw] (spawn data; a late joiner builds the same citizen from it)
func net_info() -> Array:
	return [net_id, npc_id, _route_index, global_position.x, global_position.z, rotation.y]


## First sight of a citizen (the roster): stands exactly here, the snapshot buffer starts from this spot.
func net_place(x: float, z: float, yaw: float) -> void:
	if not (is_finite(x) and is_finite(z) and is_finite(yaw)):
		return
	var np := Vector3(x, NpcPathData.ground_at(x, z), z)
	global_position = np
	rotation.y = yaw
	_snap_pos = np
	_snap_ts = -1.0
	_ni.min_delay = 0.11
	_ni.reset_to(Transform3D(Basis(Vector3.UP, yaw), np))
	_net_has = true


## One citizen of a host batch. ts = the HOST's NetInterp.clock() when the batch was made (one stamp for the whole batch).
func net_snap(ts: float, x: float, z: float, yaw: float, spd: float, g: int, r: int) -> void:
	if not (is_finite(ts) and is_finite(x) and is_finite(z) and is_finite(yaw) and is_finite(spd)):
		return
	var np := Vector3(x, NpcPathData.ground_at(x, z), z)
	var v := Vector3.ZERO
	if _net_has and _snap_ts >= 0.0 and ts > _snap_ts + 0.001:
		v = ((np - _snap_pos) / (ts - _snap_ts)).limit_length(8.0)
	_snap_pos = np
	_snap_ts = ts
	_ni.min_delay = 0.11
	_ni.push(ts, Transform3D(Basis(Vector3.UP, yaw), np), v)
	speed = spd
	gait = g
	_react = r
	_recent_speed = maxf(_recent_speed, spd)
	if not _net_has:
		_net_has = true
		global_position = np
		rotation.y = yaw


## The body was put somewhere by an event (stands up, car hit): the snapshot history starts again from here.
func _ni_reset_here() -> void:
	_snap_pos = global_position
	_snap_ts = -1.0
	_ni.reset_to(Transform3D(Basis(Vector3.UP, rotation.y), global_position))


func _puppet_process(delta: float) -> void:
	if not _net_has:
		return
	if _ni.has_data():
		var xf: Transform3D = _ni.sample()
		global_position = xf.origin
		rotation.y = atan2(xf.basis.z.x, xf.basis.z.z)
	_recent_speed = maxf(speed, _recent_speed - delta * 2.0)
	if _lod == Lod.FAR:
		return
	_update_steps(delta)
	_play_for_speed(false)


## The host says this citizen was hit (not killed): flinch + blood + scream, nothing else.
func net_hurt(zone: String, dir: Vector3, pos: Vector3) -> void:
	if _dead:
		return
	_spawn_blood(pos, dir, 8)
	NpcWounds.add(_skel, zone, pos, dir)
	_scream(0.9)
	var side: float = 1.0 if (pos - global_position).dot(global_basis.x) >= 0.0 else -1.0
	_ensure_react()
	_react_mod.call("trigger", zone, side)


## The host says this citizen died: same place, same facing, same push -> the same fall.
func net_die(at: Vector3, yaw: float, dir: Vector3, push: Vector3, vel: Vector3) -> void:
	if _dead:
		return
	if _net_has:
		global_position = Vector3(at.x, NpcPathData.ground_at(at.x, at.z), at.z)
		rotation.y = yaw
	_blast_push = push
	_blast_vel = vel
	_spawn_blood(at + Vector3.UP * 1.2, dir, 16)
	_die(dir)
	_blast_push = Vector3.ZERO
	_blast_vel = Vector3.ZERO


func _play_for_speed(force: bool) -> void:
	if _moving:
		_moving = speed > MOVE_STOP
	else:
		_moving = speed > MOVE_START
	var clip: StringName = &"idle"
	var anim_scale: float = 1.0
	if _moving:
		clip = fast_clip() if speed > FAST_CLIP_SPEED else &"walk"
		var measured: float = float(_speeds.get(String(clip), 1.5))
		anim_scale = clampf(speed / measured, MIN_ANIM_SCALE, MAX_ANIM_SCALE)
	var blend: float = BLEND_TIME
	if _react == React.SURRENDER and _player.has_animation(&"surrender"):
		clip = &"surrender"
		anim_scale = 1.0
		blend = SURRENDER_BLEND
	if clip != _current_clip or force:
		_current_clip = clip
		_player.play(clip, 0.0 if force else blend)
	_player.speed_scale = anim_scale
