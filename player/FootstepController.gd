extends Node
## Footsteps that follow the animation, on whatever the character is standing on.
##
## WHY NOT A TIMER: a timer drifts from the legs (walk, run, sprint, crouch and every blend in between all have different
## cycles). Instead this reads the real foot bones of the animated skeleton every frame. A foot that was lifted and comes
## back down to the lowest point it ever reaches is a footfall: the sound starts on that very frame, so it always matches
## the leg that is on screen, whichever clip or blend is playing. It works the same for the local player and for remote
## players (puppets), because it only looks at the skeleton and at where the body moves.
##
## What it plays (all from audio/FootstepSfx.gd, procedural):
##   * a step on every footfall, with the sound of the surface under THAT foot (ray down from the foot, then
##     world/SurfaceLookup.gd turns the hit into asphalt / concrete / tile / sand / wet sand / wading water / wood / metal ...)
##   * the gait picks the sound: sneak (crouched or creeping), walk, run (louder, harder, faster; sprint a little more)
##   * a jump push-off and a landing (strength from the fall speed), and a body thump when a roll starts
## Sound comes out of the feet through AudioStreamPlayer3D, so other players' steps get quieter and duller with distance.

const FootstepSfx = preload("res://audio/FootstepSfx.gd")
const SurfaceLookup = preload("res://world/SurfaceLookup.gd")
const ExtraSfx = preload("res://audio/ExtraSfx.gd")

const BREATH_AFTER: float = 5.0        # s of sprinting before the player is out of breath once he stops
const BREATH_MAX_DB: float = -14.0     # the loudest breath (after a long sprint)
const BREATH_NEAR: float = 6.0         # only for the player the camera is on / next to (not for other players' bodies)

const POOL_SIZE: int = 8
const GROUND_MASK: int = 1
const LIFT_HEIGHT: float = 0.055       # a foot must rise this far over its lowest point before its next landing counts
const PLANT_HEIGHT: float = 0.025      # ... and the footfall is the moment it is back within this distance of the lowest point
const MIN_FOOT_INTERVAL: float = 0.17  # the same foot cannot step twice faster than this (s)
const MIN_ANY_INTERVAL: float = 0.07
const SPAWN_GRACE: float = 0.8         # no sounds right after the spawn / respawn while the body settles
const HEAR_DISTANCE: float = 70.0      # beyond this from the camera nothing is computed at all
const WALK_MAX_SPEED: float = 2.1      # m/s: below = walk, above = run
const CREEP_MAX_SPEED: float = 0.55    # below this (not crouched) the steps are the quiet shuffling ones
const SPRINT_MIN_SPEED: float = 4.0
const LAND_MIN_AIR_TIME: float = 0.14
const LAND_MIN_SPEED: float = 1.6

var _body: Node3D
var _skel: Skeleton3D
var _ankle: Array[int] = [-1, -1]
var _toe: Array[int] = [-1, -1]
var _base: Array[float] = [1000.0, 1000.0]    # lowest foot height seen so far (slowly forgotten)
var _prev_h: Array[float] = [0.0, 0.0]
var _lifted: Array[bool] = [false, false]
var _last_t: Array[float] = [-10.0, -10.0]
var _last_any: float = -10.0
var _pool: Array[AudioStreamPlayer3D] = []
var _pool_i: int = 0
var _variant: int = 0
var _prev_pos: Vector3 = Vector3.ZERO
var _speed: float = 0.0
var _vy: float = 0.0
var _grounded: bool = true
var _air_time: float = 0.0
var _fall_speed: float = 0.0
var _grace: float = SPAWN_GRACE
var _was_rolling: bool = false
var _clock: float = 0.0
var _warming: bool = true
var _bus: StringName = &"Master"
var _sprint_t: float = 0.0       # how long the sprint has lasted
var _breath_left: int = 0
var _breath_gap: float = 0.0
var _breath_k: float = 0.0
var _breath_p: AudioStreamPlayer


func setup(body: Node3D, skeleton: Skeleton3D) -> void:
	_body = body
	_skel = skeleton
	_prev_pos = body.global_position
	_bus = &"SFX" if AudioServer.get_bus_index("SFX") != -1 else &"Master"
	for side in 2:
		var prefix: String = "Left" if side == 0 else "Right"
		_ankle[side] = _find_bone(prefix + "Foot")
		_toe[side] = _find_bone(prefix + "ToeBase")
	if _ankle[0] < 0 or _ankle[1] < 0:
		push_warning("FootstepController: the foot bones (LeftFoot / RightFoot) were not found; there will be no footsteps.")
		set_process(false)
		return
	for i in POOL_SIZE:
		var p := AudioStreamPlayer3D.new()
		p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		p.unit_size = 3.5
		p.max_distance = 40.0
		p.max_db = 0.0
		p.attenuation_filter_cutoff_hz = 6500.0   # far steps are duller
		p.bus = _bus
		add_child(p)
		_pool.append(p)


func _find_bone(bone_name: String) -> int:
	var i: int = _skel.find_bone(bone_name)
	if i >= 0:
		return i
	for b in _skel.get_bone_count():
		if _skel.get_bone_name(b).ends_with(bone_name):   # "mixamorig:LeftFoot" and similar
			return b
	return -1


func _process(delta: float) -> void:
	if _skel == null or not is_instance_valid(_skel) or _body == null or not _body.is_inside_tree():
		return
	if _body != null and _body.get("swimming") == true:
		return   # swimming: no footsteps, no landing thud
	_clock += delta
	if _warming:
		_warming = FootstepSfx.warm_next()   # builds one sound per frame in the background: no hitch at the first step
	_update_motion(delta)
	_update_breath(delta)
	if _grace > 0.0:
		_grace -= delta
		_track_feet(delta, false)
		return
	var cam: Camera3D = get_viewport().get_camera_3d()
	if cam != null and cam.global_position.distance_to(_body.global_position) > HEAR_DISTANCE:
		_track_feet(delta, false)
		return
	var dead: bool = bool(_body.get("_dead"))
	var rolling: bool = bool(_body.get("_rolling"))
	_update_air(delta, dead)
	if rolling and not _was_rolling and _grounded and not dead:
		_play_at(_body.global_position, "land", -9.0, 0.9, true)   # the body hits the ground when a roll starts
	_was_rolling = rolling
	_track_feet(delta, _grounded and not dead and not rolling)


# ------------------------------------------------------------------------------------------------ breathing

## A long sprint ends -> 2-3 tired breaths, louder and more of them the longer it lasted. Only the body the camera is on.
func _update_breath(delta: float) -> void:
	if _speed > SPRINT_MIN_SPEED and _grounded:
		_sprint_t += delta
	elif _speed < 2.5:
		if _sprint_t >= BREATH_AFTER and _breath_left == 0:
			var cam: Camera3D = get_viewport().get_camera_3d()
			if cam != null and cam.global_position.distance_to(_body.global_position) < BREATH_NEAR:
				_breath_k = clampf((_sprint_t - BREATH_AFTER) / 12.0, 0.0, 1.0)
				_breath_left = 2 if _breath_k < 0.5 else 3
				_breath_gap = 0.4
		_sprint_t = 0.0
	if _breath_left <= 0:
		return
	_breath_gap -= delta
	if _breath_gap > 0.0:
		return
	if _breath_p == null:
		_breath_p = AudioStreamPlayer.new()
		_breath_p.stream = ExtraSfx.breath()
		_breath_p.bus = _bus
		add_child(_breath_p)
	_breath_p.volume_db = BREATH_MAX_DB - (1.0 - _breath_k) * 8.0
	_breath_p.pitch_scale = randf_range(0.92, 1.05)
	_breath_p.play()
	_breath_left -= 1
	_breath_gap = 1.9 + (1.0 - _breath_k) * 0.4   # the next one starts after this one is over


# ------------------------------------------------------------------------------------------------ body motion

func _update_motion(delta: float) -> void:
	var pos: Vector3 = _body.global_position
	if pos.distance_to(_prev_pos) > 3.0:
		# teleport / respawn: forget the old state
		_prev_pos = pos
		_speed = 0.0
		_vy = 0.0
		_air_time = 0.0
		_fall_speed = 0.0
		_grounded = true
		_grace = SPAWN_GRACE * 0.5
		return
	var vel: Vector3 = (pos - _prev_pos) / maxf(delta, 0.0001)
	_speed = lerpf(_speed, Vector2(vel.x, vel.z).length(), 1.0 - exp(-12.0 * delta))
	_vy = vel.y
	_prev_pos = pos


## Takeoff and landing. "On the ground" = a ray from the body origin finds ground right under it (so it also works for
## remote players, whose physics is off) or the CharacterBody says so.
func _update_air(delta: float, dead: bool) -> void:
	var hit: Dictionary = _ray_down(_body.global_position, 0.2, 0.26)
	var on_floor: bool = not hit.is_empty()
	if _body is CharacterBody3D and not bool(_body.get("is_puppet")):
		on_floor = on_floor or (_body as CharacterBody3D).is_on_floor()
	if on_floor:
		if not _grounded:
			if _air_time > LAND_MIN_AIR_TIME and _fall_speed > LAND_MIN_SPEED and not dead:
				var k: float = clampf((_fall_speed - LAND_MIN_SPEED) / 8.0, 0.0, 1.0)
				var pos: Vector3 = hit["position"] if not hit.is_empty() else _body.global_position
				_play_at(pos, "land", lerpf(-8.0, 3.0, k), lerpf(1.05, 0.88, k), true, hit.get("collider"))
			for s in 2:
				_lifted[s] = false   # both feet just came down: no extra step right after the landing
				_last_t[s] = _clock
		_grounded = true
		_air_time = 0.0
		_fall_speed = 0.0
	else:
		if _grounded and _vy > 1.8 and not dead:
			_play_at(_body.global_position, "jump", 0.0, 1.0, true, null)
		_grounded = false
		_air_time += delta
		_fall_speed = maxf(_fall_speed, -_vy)


# ------------------------------------------------------------------------------------------------ the feet

func _foot_height(side: int) -> float:
	var xf: Transform3D = _skel.global_transform
	var ankle: Vector3 = (xf * _skel.get_bone_global_pose(_ankle[side])).origin
	var low: float = ankle.y - 0.06
	if _toe[side] >= 0:
		low = minf(low, (xf * _skel.get_bone_global_pose(_toe[side])).origin.y)
	return low - _skel.global_position.y


func _track_feet(delta: float, audible: bool) -> void:
	for side in 2:
		var h: float = _foot_height(side)
		var vy: float = (h - _prev_h[side]) / maxf(delta, 0.0001)
		_prev_h[side] = h
		_base[side] = minf(_base[side] + 0.01 * delta, h)   # lowest point, forgotten at 1 cm/s
		var rel: float = h - _base[side]
		if _lifted[side]:
			if rel < PLANT_HEIGHT and vy <= 0.2:
				_lifted[side] = false
				if audible:
					_footfall(side)
		elif rel > LIFT_HEIGHT:
			_lifted[side] = true


func _footfall(side: int) -> void:
	if _clock - _last_t[side] < MIN_FOOT_INTERVAL or _clock - _last_any < MIN_ANY_INTERVAL:
		return
	_last_t[side] = _clock
	_last_any = _clock
	var xf: Transform3D = _skel.global_transform
	var foot: Vector3 = (xf * _skel.get_bone_global_pose(_ankle[side])).origin
	var hit: Dictionary = _ray_down(foot, 0.4, 0.9)
	var surface: String = "concrete"
	var pos: Vector3 = Vector3(foot.x, _skel.global_position.y, foot.z)
	var collider: Object = null
	if not hit.is_empty():
		pos = hit["position"]
		collider = hit.get("collider")
		surface = SurfaceLookup.resolve(collider, pos, true)

	var crouched: bool = bool(_body.get("_is_crouched"))
	var gait: String = "walk"
	var extra_db: float = 0.0
	var pitch: float = 1.0
	if crouched or _speed < CREEP_MAX_SPEED:
		gait = "sneak"
	elif _speed < WALK_MAX_SPEED:
		gait = "walk"
	else:
		gait = "run"
		if _speed > SPRINT_MIN_SPEED:
			extra_db = 2.0     # a sprint hits the ground harder and faster
			pitch = 1.05
	pitch *= (0.985 if side == 0 else 1.015)
	_play_at(pos, gait, extra_db, pitch, false, collider, surface)


# ------------------------------------------------------------------------------------------------ playback

func _ray_down(from: Vector3, up: float, down: float) -> Dictionary:
	var space: PhysicsDirectSpaceState3D = _body.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(from + Vector3.UP * up, from + Vector3.DOWN * down, GROUND_MASK)
	q.collide_with_areas = false
	if _body is CollisionObject3D:
		q.exclude = [(_body as CollisionObject3D).get_rid()]
	return space.intersect_ray(q)


## gait: "sneak" | "walk" | "run" | "land" | "jump". The surface is looked up from the collider unless it is given.
func _play_at(pos: Vector3, gait: String, extra_db: float, pitch: float, look_up: bool, collider: Object = null, surface: String = "") -> void:
	if _pool.is_empty():
		return
	if surface == "":
		surface = SurfaceLookup.resolve(collider, pos, true) if collider != null else "concrete"
		if collider == null and look_up:
			var hit: Dictionary = _ray_down(pos, 0.3, 0.6)
			if not hit.is_empty():
				surface = SurfaceLookup.resolve(hit.get("collider"), hit["position"], true)
	_variant = (_variant + 1 + (randi() % 2)) % FootstepSfx.VARIANTS   # never the same take twice in a row
	var p: AudioStreamPlayer3D = _pool[_pool_i]
	_pool_i = (_pool_i + 1) % _pool.size()
	p.stream = FootstepSfx.stream(surface, gait, _variant)
	p.volume_db = FootstepSfx.db_for(surface, gait) + extra_db + randf_range(-1.5, 1.5)
	p.pitch_scale = pitch * randf_range(0.94, 1.06)
	p.max_distance = 14.0 if gait == "sneak" else (30.0 if gait == "walk" else 50.0)
	p.global_position = pos + Vector3.UP * 0.05
	p.play()
