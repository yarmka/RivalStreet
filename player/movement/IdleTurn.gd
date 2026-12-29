extends "res://player/movement/MovementModule.gd"
## Section 8: turning on the spot (idle + stick pushed in another direction).
##
##   * The heading error (body -> stick) picks the clip: a small error plays a SHORT variant of Left_Turn / Right_Turn, a big one the whole clip,
##     a very big one (about 180 deg) two passes in a row. Below IDLE_TURN_MIN_DEG nothing plays (the chest twist of section 5 covers it).
##   * The body root is turned along the clip's own yaw curve (scaled a little to hit the exact angle), so the planted foot pivots instead of sliding.
##   * A quick flick of the stick plays the turn. Holding / pushing the stick never waits for a clip: the player walks at once (the clip is dropped).
## Not used while crouching, aiming, in first person, injured, swimming ... With a weapon in hands the ARMED clips are used (Armed_Left_Turn + its mirror).
## Local player only. All numbers: MovementTuning.gd, section 8. Clips: IdleTurnData.gd.

const T = preload("res://player/movement/MovementTuning.gd")

var _active: bool = false
var _aborting: bool = false
var _state: String = ""          # clip / animation state of the current pass
var _side: String = "left"
var _side_sign: float = 1.0      # +1 = left (yaw increases), -1 = right
var _t: float = 0.0              # clip time of the pass (s)
var _end: float = 0.0            # clip time where the pass ends
var _speed: float = 1.0          # playback speed of the pass
var _scale: float = 1.0          # yaw of the clip x this = the yaw the body really turns
var _prev: float = 0.0           # yaw already applied in this pass (rad, game sign)
var _rate: float = 0.0           # rad/s of the last tick (for the ease-out)
var _passes: int = 0
var _wait: float = 0.0           # seconds the pass waited for its animation to start
var _anim_started: bool = false
var _abort_t: float = 0.0
var _in_t: float = 0.0           # seconds of stick input while standing
var _cool: float = 0.0
var _aim_pass: bool = false      # the current pass was started by the AIM button (target = aim point), not by the stick
var _flick_dir: Vector3 = Vector3.ZERO   # last stick direction of the current push
var _stood: bool = false         # the body was standing when the push started
var _aim_pending: bool = false   # standing + aiming at a side: Player must NOT snap the body to the aim yaw, the turn clip does it


func reset() -> void:
	_active = false
	_aborting = false
	_passes = 0
	_in_t = 0.0
	_cool = 0.0
	_rate = 0.0
	_aim_pass = false
	_aim_pending = false


func on_disabled() -> void:
	reset()


func is_turning() -> bool:
	return _active


## Player multiplies its own body yaw step by this: while a clip turns the body, the old eased turn stands still.
## Player's aim branch asks this before it snaps the body to the aim yaw: true while the armed turn clip owns the body.
func holds_aim_body() -> bool:
	return _active or _aim_pending


func turn_rate_scale() -> float:
	return 0.0 if _active else 1.0


# ------------------------------------------------------------------ physics
func velocity_step(delta: float, on_floor: bool, world_dir: Vector3) -> void:
	_cool = maxf(0.0, _cool - delta)
	var has_input: bool = world_dir.length_squared() > 0.01
	var armed: bool = _armed()
	# ARMED turn: only when the AIM button is held (and the body is standing). Pushing the stick toward a side with a weapon never plays it.
	var aim_now: bool = armed and _flag("weapon_aim") and float(_p.get("aim_override_t")) > 0.0
	var aim_ctx: bool = aim_now or (_active and _aim_pass)
	var allowed: bool = T.IDLE_TURN_ENABLED and on_floor and not _blocked(aim_ctx)
	_aim_pending = false
	var run_now: bool = _run_held()
	if _active:
		if run_now and not _aim_pass:
			_stop()          # the player pressed run / sprint: the turn animation is cancelled at once, the run starts
			_cool = 0.6      # ... and the turn must not start again while the run button is down
			return
		if not allowed:
			_stop()
			return
		if has_input:
			_stop()   # moving always wins: drop the turn clip, walk / strafe starts this same tick
			return
		_drive(delta, aim_now if _aim_pass else true, world_dir if _aim_pass else _flick_dir)
		return
	var speed: float = Vector2(_p.velocity.x, _p.velocity.z).length()
	var standing: bool = speed <= T.IDLE_TURN_MAX_SPEED and float(_p.gait) <= T.IDLE_TURN_MAX_GAIT
	if armed and not aim_now and has_input:
		_in_t = 0.0   # armed and not aiming: the stick never starts a turn clip
		return
	if not allowed or run_now or _cool > 0.0:
		_in_t = 0.0
		return
	var err: float = 0.0
	if aim_now:
		if has_input or not standing:
			_in_t = 0.0
			return
		err = _error(world_dir, true)
		if absf(err) < deg_to_rad(T.IDLE_TURN_ARMED_MIN_DEG):
			return
		_aim_pending = true   # the body waits for the clip instead of snapping to the aim yaw
		_in_t += delta
		if _in_t < T.IDLE_TURN_CONFIRM:
			return
	else:
		if has_input:   # the stick is down: the player walks normally, only remember the push
			if _in_t == 0.0:
				_stood = standing
			_in_t += delta
			_flick_dir = world_dir
			return
		var flick: bool = _in_t > 0.0 and _in_t <= T.IDLE_TURN_FLICK_MAX and _stood
		_in_t = 0.0
		if not flick or armed:
			return
		err = _error(_flick_dir, false)
		if absf(err) < deg_to_rad(T.IDLE_TURN_MIN_DEG):
			return
		world_dir = _flick_dir
	_passes = 0
	if _begin_pass(err, "", aim_now):
		_hold()
	else:
		_aim_pending = false


func _drive(delta: float, has_input: bool, world_dir: Vector3) -> void:
	_hold()
	if _aborting:
		_abort_t += delta
		_rate *= exp(-T.IDLE_TURN_ABORT_DECAY * delta)
		_rotate(_rate * delta)
		if absf(_rate) < 0.05 or _abort_t > 0.4:
			_stop()
		return
	if not has_input and _t / maxf(_end, 0.01) < T.IDLE_TURN_ABORT_BELOW:
		_aborting = true   # the stick was let go early: ease out where the body is
		_abort_t = 0.0
		return
	if not _anim_started:
		_wait += delta   # the clip starts on the next animation update: do not run ahead of it
		if _wait < 0.15:
			return
	_t = minf(_t + delta * _speed, _end)
	var yaw: float = _side_sign * _scale * AnimationCatalog.turn_progress(_side, _t)
	var step: float = yaw - _prev
	_prev = yaw
	_rate = step / maxf(delta, 0.0001)
	_rotate(step)
	if _t >= _end:
		var err: float = _error(world_dir, _aim_pass)
		if has_input and _passes < 2 and absf(err) >= deg_to_rad(T.IDLE_TURN_CHAIN_MIN_DEG):
			_begin_pass(err, _state, _aim_pass)   # a second pass for a very big turn (or a stick that moved on)
		else:
			_stop()


## Picks the variant for heading error `err` (rad, + = left) and starts the pass. `avoid` = the clip that just played (cannot restart in place).
func _begin_pass(err: float, avoid: String, aim: bool = false) -> bool:
	var side: String = "left" if err > 0.0 else "right"
	var armed: bool = _armed()
	if armed:
		side = "armed_" + side   # a weapon in hands: the armed clips (right = the mirrored left one)
	var list: Array = AnimationCatalog.turn_variants.get(side, [])
	if list.is_empty():
		return false   # the clip files are not in the project: nothing changes
	var full: float = float(list[list.size() - 1]["angle"])
	var want: float = absf(err)
	if want > full * T.IDLE_TURN_FULL_TOLERANCE:
		want = full
	var best: int = -1
	var best_cost: float = INF
	for i in list.size():
		var entry: Dictionary = list[i]
		if String(entry["clip"]) == avoid:
			continue
		var cost: float = absf(log(maxf(float(entry["angle"]), 0.01) / maxf(want, 0.01)))
		if cost < best_cost:
			best_cost = cost
			best = i
	if best < 0:
		return false
	var pick: Dictionary = list[best]
	_side = side
	_side_sign = 1.0 if side.ends_with("left") else -1.0
	_state = String(pick["clip"])
	_end = float(pick["end"])
	var s_min: float = T.IDLE_TURN_ARMED_SCALE_MIN if armed else T.IDLE_TURN_SCALE_MIN
	var s_max: float = T.IDLE_TURN_ARMED_SCALE_MAX if armed else T.IDLE_TURN_SCALE_MAX
	var v_small: float = T.IDLE_TURN_ARMED_SPEED_SMALL if armed else T.IDLE_TURN_SPEED_SMALL
	var v_big: float = T.IDLE_TURN_ARMED_SPEED_BIG if armed else T.IDLE_TURN_SPEED_BIG
	_scale = clampf(want / maxf(float(pick["angle"]), 0.01), s_min, s_max)
	_speed = lerpf(v_small, v_big, smoothstep(deg_to_rad(30.0), deg_to_rad(100.0), want))
	_t = 0.0
	_prev = 0.0
	_rate = 0.0
	_wait = 0.0
	_anim_started = false
	_aborting = false
	_active = true
	_aim_pass = aim
	_passes += 1
	return true


func _stop() -> void:
	_active = false
	_aim_pass = false
	_aim_pending = false
	_aborting = false
	_passes = 0
	_in_t = 0.0
	_cool = T.IDLE_TURN_COOLDOWN


# ------------------------------------------------------------------ animation
func animation_step(_delta: float) -> bool:
	if not _active or _aborting:
		return false
	var clip_len: float = float(_p._play_clip([_state]))
	if clip_len <= 0.0:
		_stop()
		return false
	_p._set_time_scale(StringName(_state), _speed)
	_anim_started = true
	return true


# ------------------------------------------------------------------ helpers
## Keeps the body standing while the clip turns it.
func _hold() -> void:
	var v: Vector3 = _p.velocity
	v.x = 0.0
	v.z = 0.0
	_p.velocity = v
	_p.gait = 0.0
	_p._start_t = 0.0


func _rotate(step: float) -> void:
	var root: Node3D = _p.visual_root
	root.rotation.y = wrapf(root.rotation.y + step, -PI, PI)


## Signed heading error body -> stick in the same convention as Player's own body yaw (+ = turn left).
func _error(world_dir: Vector3, aim: bool = false) -> float:
	var wanted: float = atan2(-world_dir.x, -world_dir.z) + deg_to_rad(float(_p.get("model_yaw_degrees")))
	if aim:
		wanted = float(_p.get("aim_override_yaw")) + deg_to_rad(float(_p.get("model_yaw_degrees")))   # the aim point (same yaw the body would snap to)
	var root: Node3D = _p.visual_root
	return angle_difference(root.rotation.y, wanted)


func _blocked(aim_ctx: bool = false) -> bool:
	if _flag("_knocked") or _flag("_rolling") or _flag("_dead") or _flag("swimming") or _flag("car_busy") or _flag("is_puppet"):
		return true
	if _flag("_is_crouched") or _flag("_first_person"):
		return true
	if not aim_ctx and (_flag("weapon_aim") or _flag("_in_strafe") or float(_p.get("aim_override_t")) > 0.0):
		return true
	if float(_p.get("_landing_timer")) > 0.0:
		return true
	if not T.IDLE_TURN_WHEN_ARMED and _armed() and not AnimationCatalog.turn_variants.has("armed_left"):
		return true   # armed, but the armed clips are not in the project: the old behaviour stays
	var ms: Variant = _p.get("_move_sys")
	return ms != null and ms.has_method("is_injured") and ms.is_injured()


## Run or sprint button held (keyboard or touch).
func _run_held() -> bool:
	if Input.is_action_pressed("run") or Input.is_action_pressed("sprint"):
		return true
	var tc: Variant = _p.get("_touch_controls")
	if tc != null and is_instance_valid(tc):
		return bool(tc.get("run_held")) or bool(tc.get("sprint_held"))
	return false


## A weapon is in the hands: the armed turn clips are used.
func _armed() -> bool:
	var wc: Node = _p.get_node_or_null("Weapons")
	return wc != null and wc.get("equipped") == true


func _flag(var_name: String) -> bool:
	return _p.get(var_name) == true
