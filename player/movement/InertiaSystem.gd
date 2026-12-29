extends "res://player/movement/MovementModule.gd"
## Part 3: inertia and body weight.
## Runs LAST among the modules that change the ground speed (after slope, stop, plant, turn, balance), so nothing can change the speed
## of the body instantly. Every physics tick it compares the velocity Player + the other modules want with the velocity the body really
## had, and limits the change in m/s^2, split in three directions relative to the way the body is moving:
##     forward (push-off)  -> ACC        slower to build up the faster the body already is
##     backward (braking)  -> BRAKE      a sprinter needs a longer brake than a walker
##     sideways (swerving) -> LAT        generous: the legs follow the body direction, so a tight limit would make the feet slide
## The limits depend on the state (walk / run / sprint by real speed, crouch, aiming, injured) and on the weapon carried (burden).
## stopping_distance() tells other systems how far the body still travels if the stick is released now.
## Local player only. All numbers: MovementTuning.gd, section 6.

const T = preload("res://player/movement/MovementTuning.gd")

var extra_load: float = 0.0       # 0..1 burden of equipment other than the weapon (backpack, armour: set by future systems)
var _v_out: Vector2 = Vector2.ZERO # velocity this module handed to the body last tick
var _tick: int = -10
var _valid: bool = false
var _limits_now: Vector3 = Vector3.ZERO   # x = ACC, y = BRAKE, z = LAT of the last tick (debug / other systems)


func reset() -> void:
	_v_out = Vector2.ZERO
	_valid = false
	extra_load = 0.0


func on_disabled() -> void:
	reset()


## Distance (m) the body travels from `speed` (default: the real speed now) until it stands, with the stick released.
func stopping_distance(speed: float = -1.0) -> float:
	if speed < 0.0:
		speed = Vector2(_p.velocity.x, _p.velocity.z).length()
	if speed <= 0.01:
		return 0.0
	var brake: float = _limits(speed).y
	return speed * speed / (2.0 * maxf(brake, 0.1))


## Burden 0..1 of what the player carries now (weapon table + extra_load).
func burden() -> float:
	var b: float = extra_load
	var wc: Node = _p.get_node_or_null("Weapons")
	if wc != null and wc.get("equipped") == true:
		b += float(T.INERTIA_BURDEN.get(String(wc.get("weapon_id")), T.INERTIA_BURDEN_DEFAULT))
	return clampf(b, 0.0, 1.0)


func velocity_step(delta: float, on_floor: bool, _world_dir: Vector3) -> void:
	var cur := Vector2(_p.velocity.x, _p.velocity.z)
	var tick: int = Engine.get_physics_frames()
	if delta <= 0.0 or not on_floor or _busy() or not cur.is_finite():
		_valid = false
		_v_out = cur
		_tick = tick
		return
	if not _valid or tick - _tick != 1:
		_valid = true               # first tick on the ground (landing, end of a slide, ragdoll ...): take the velocity as it is
		_v_out = cur
		_tick = tick
		return
	_tick = tick

	# what the body really did last tick (a wall stops it: then the next push-off starts from that, not from the commanded speed)
	var prev: Vector2 = _v_out
	var real3: Vector3 = _p.get_real_velocity()
	var real := Vector2(real3.x, real3.z)
	if real.length() < prev.length() * 0.7:
		prev = real

	var dv: Vector2 = cur - prev
	var out: Vector2 = cur
	var prev_speed: float = prev.length()
	var lim: Vector3 = _limits(maxf(prev_speed, cur.length()))
	_limits_now = lim
	if dv.length() > 0.0001:
		if prev_speed > T.INERTIA_MIN_SPEED:
			var fwd: Vector2 = prev / prev_speed
			var par: float = clampf(dv.dot(fwd), -lim.y * delta, lim.x * delta)
			var side: Vector2 = dv - fwd * dv.dot(fwd)
			var side_max: float = lim.z * delta
			if side.length() > side_max:
				side = side * (side_max / side.length())
			out = prev + fwd * par + side
		else:
			var max_step: float = T.INERTIA_ACC_FROM_REST * _burden_scale(T.INERTIA_BURDEN_ACC) * delta
			if dv.length() > max_step:
				out = prev + dv.normalized() * max_step
	_v_out = out
	var v: Vector3 = _p.velocity
	v.x = out.x
	v.z = out.y
	_p.velocity = v


# ------------------------------------------------------------------ limits
## Vector3(acc, brake, lat) in m/s^2 for a body moving at `speed`.
func _limits(speed: float) -> Vector3:
	var walk: float = float(_p.get("walk_speed"))
	var run: float = float(_p.get("run_speed"))
	var sprint: float = float(_p.get("sprint_speed"))
	var acc: float = _band(speed, walk, run, sprint, T.INERTIA_ACC_WALK, T.INERTIA_ACC_RUN, T.INERTIA_ACC_SPRINT)
	var brake: float = _band(speed, walk, run, sprint, T.INERTIA_BRAKE_WALK, T.INERTIA_BRAKE_RUN, T.INERTIA_BRAKE_SPRINT)
	var lat: float = _band(speed, walk, run, sprint, T.INERTIA_LAT_WALK, T.INERTIA_LAT_RUN, T.INERTIA_LAT_SPRINT)
	if _flag("_is_crouched"):
		acc *= T.INERTIA_CROUCH_ACC
		brake *= T.INERTIA_CROUCH_BRAKE
	if _flag("weapon_aim"):
		acc *= T.INERTIA_AIM_ACC
		brake *= T.INERTIA_AIM_BRAKE
	var ms: Object = _p.get("_move_sys") as Object
	if ms != null and ms.has_method("is_injured") and ms.call("is_injured"):
		acc *= T.INERTIA_INJURED_ACC
		brake *= T.INERTIA_INJURED_BRAKE
	acc *= _burden_scale(T.INERTIA_BURDEN_ACC)
	brake *= _burden_scale(T.INERTIA_BURDEN_BRAKE)
	lat *= _burden_scale(T.INERTIA_BURDEN_LAT)
	return Vector3(acc, brake, lat)


func _band(speed: float, walk: float, run: float, sprint: float, v_walk: float, v_run: float, v_sprint: float) -> float:
	if speed <= walk:
		return v_walk
	if speed <= run:
		return lerpf(v_walk, v_run, (speed - walk) / maxf(run - walk, 0.01))
	return lerpf(v_run, v_sprint, clampf((speed - run) / maxf(sprint - run, 0.01), 0.0, 1.0))


## 1 at no burden, (1 - loss) at full burden.
func _burden_scale(loss: float) -> float:
	return 1.0 - loss * burden()


func _busy() -> bool:
	return _flag("_knocked") or _flag("_rolling") or _flag("_dead") or _flag("swimming") or _flag("car_busy") or _flag("is_puppet")


func _flag(var_name: String) -> bool:
	return _p.get(var_name) == true
