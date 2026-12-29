extends "res://player/movement/MovementModule.gd"
## Section 4b: dynamic balance (local player only).
## A meter `imbalance` grows with every hit (more for a leg, more at speed) and falls by itself.
##   below BAL_STUMBLE_AT   nothing but the spring reaction of BodyReaction
##   above BAL_STUMBLE_AT   STUMBLE: the body staggers (speed drops, arms flail through BodyReaction's "stumble" zone), then recovers
##   at BAL_FALL_AT         the body falls: Player._begin_knock (the existing knock-down + ragdoll + get-up, already synced by LanNet.send_fall)
## Bullets do not knock the player down unless BAL_BULLET_FALL is true; other sources (perturb(), for a trip or a collision) always can.
## The meter a force adds depends on the body's real speed and on the direction of the force relative to its motion (motion_factor):
## from the side hurts most, from behind a bit more than at rest, from the front less; at a standstill the direction does not matter.
## Two stages: STAGGER (>= BAL_STUMBLE_AT) and NEAR-FALL (>= BAL_HEAVY_AT). Each stage gives one body kick (BodyReaction) and one LURCH:
## a real shove of the body along the force direction through Player.add_blast_push (no new movement system), never faster than the
## sprint speed, on the ground only, with a cooldown. Nothing is sent over the network: the shoved position is synced like any movement.
## After ANY knock-down (this module's own fall, a car, an explosion) the meter is cleared to BAL_RESUME_LEVEL when the body stands again,
## and a short grace time (BAL_GRACE_SECS) stops an immediate second fall. Physics ticks do not run while the player is down, so this is
## detected with a latch set in frame_step() (which does run).
## Numbers: MovementTuning.gd, section 4.

const T = preload("res://player/movement/MovementTuning.gd")

var imbalance: float = 0.0
var _stumbling: bool = false
var _dir: Vector3 = Vector3.FORWARD
var _source_bullet: bool = true
var _was_down: bool = false     # latched in frame_step while the body is knocked down; consumed in physics_step on standing up
var _grace: float = 0.0         # seconds left in which a fall is not allowed
var _heavy: bool = false        # the near-fall stage already fired in this stumble
var _lurch_ms: int = -100000


func reset() -> void:
	imbalance = 0.0
	_stumbling = false
	_was_down = false
	_grace = 0.0
	_heavy = false
	_lurch_ms = -100000


func on_disabled() -> void:
	reset()


func is_stumbling() -> bool:
	return _stumbling


func on_hit(zone: String, dir: Vector3, amount: float) -> void:
	if _p.get("is_puppet") == true:
		return
	var strength: float = clampf(amount / T.REACT_DAMAGE_REF, T.REACT_MIN_STRENGTH, T.REACT_MAX_STRENGTH)
	var mult: float = 1.0
	match zone:
		"leg": mult = T.BAL_LEG_MULT
		"abdomen": mult = T.BAL_ABDOMEN_MULT
		"head": mult = T.BAL_HEAD_MULT
		"arm": mult = T.BAL_ARM_MULT
	_add(T.BAL_HIT * strength * mult * _motion_factor(dir), dir, true)


## Anything that throws the body off balance (a trip, a collision, an explosion nearby). severity 1.0 = enough to fall a body at rest.
## dir = the way the body is pushed (world). Unlike bullets, this can knock the player down.
## scale_by_motion: a moving body is more or less sensitive depending on its speed and the force direction (see motion_factor);
## pass false when the caller already included the speed in `severity`.
func perturb(dir: Vector3, severity: float, scale_by_motion: bool = true) -> void:
	if _p.get("is_puppet") == true:
		return
	_add(severity * (_motion_factor(dir) if scale_by_motion else 1.0), dir, false)


## How much more (or less) a force unbalances the body NOW: its real speed and the direction of the force relative to the way it moves.
func _motion_factor(dir: Vector3) -> float:
	return motion_factor(Vector3(_p.velocity.x, 0.0, _p.velocity.z), dir, float(_p.sprint_speed))


## vel = horizontal velocity, dir = the way the force pushes (world), top = sprint speed. 1.0 at a standstill.
## Speed: 1 + BAL_SPEED_MULT x (speed / top). Direction (only counts with speed): from behind BAL_DIR_BEHIND, across BAL_DIR_SIDE,
## from the front BAL_DIR_FRONT, blended by the angle and faded in with the speed.
static func motion_factor(vel: Vector3, dir: Vector3, top: float) -> float:
	var v := Vector2(vel.x, vel.z)
	var speed: float = v.length()
	var frac: float = clampf(speed / maxf(top, 0.01), 0.0, 1.0)
	var f: float = 1.0 + T.BAL_SPEED_MULT * frac
	var flat := Vector2(dir.x, dir.z)
	if speed > 0.05 and flat.length() > 0.01:
		var u: float = flat.normalized().dot(v / speed)   # +1 = pushed the way it moves (from behind), -1 = from the front
		var d: float = lerpf(T.BAL_DIR_SIDE, T.BAL_DIR_BEHIND, u) if u >= 0.0 else lerpf(T.BAL_DIR_SIDE, T.BAL_DIR_FRONT, -u)
		f *= lerpf(1.0, d, frac)
	return f


func _add(amount: float, dir: Vector3, bullet: bool) -> void:
	if _busy():
		return
	var motor: Object = _hub_module("motor")
	if motor != null:
		amount *= float(motor.call("balance_sensitivity"))   # tired / hurt legs give way sooner
	var cap: float = 1.6
	if _grace > 0.0 or (bullet and not T.BAL_BULLET_FALL):
		cap = T.BAL_NO_FALL_CAP   # cannot reach the fall value: no instant re-fall, no fall-ready meter left behind
	imbalance = clampf(maxf(imbalance, minf(imbalance + amount, cap)), 0.0, 1.6)   # a cap never lowers a value that is already above it
	var flat := Vector3(dir.x, 0.0, dir.z)
	if flat.length() > 0.01:
		_dir = flat.normalized()
	_source_bullet = bullet
	var will_fall: bool = imbalance >= T.BAL_FALL_AT and (not bullet or T.BAL_BULLET_FALL)
	var kick: bool = false
	if not _stumbling and imbalance >= T.BAL_STUMBLE_AT:
		_stumbling = true
		kick = true
	if _stumbling and not _heavy and imbalance >= T.BAL_HEAVY_AT:
		_heavy = true   # one kick even when a single big hit crosses both stages
		kick = true
	if kick:
		var rd: Object = _hub_module("reaction")
		if rd != null:
			rd.call("trigger", "stumble", _dir, clampf(imbalance, 0.4, 1.0), true)
		if not will_fall:
			_lurch()
	if will_fall:
		_fall()


## 0 at BAL_STUMBLE_AT .. 1 at BAL_FALL_AT.
func _severity() -> float:
	return clampf((imbalance - T.BAL_STUMBLE_AT) / maxf(T.BAL_FALL_AT - T.BAL_STUMBLE_AT, 0.01), 0.0, 1.0)


## A stagger step: the body is shoved along the force direction (m/s, decays by itself in Player).
func _lurch() -> void:
	if _busy() or not _p.is_on_floor() or not _p.has_method("add_blast_push"):
		return
	var now: int = Time.get_ticks_msec()
	if now - _lurch_ms < int(T.BAL_LURCH_COOLDOWN * 1000.0):
		return
	var spd_frac: float = clampf(Vector2(_p.velocity.x, _p.velocity.z).length() / maxf(float(_p.sprint_speed), 0.01), 0.0, 1.0)
	var mag: float = T.BAL_LURCH_SPEED * lerpf(T.BAL_LURCH_MIN, 1.0, _severity()) * (1.0 + T.BAL_LURCH_SPEED_GAIN * spd_frac)
	var l: Vector3 = limit_lurch(Vector3(_p.velocity.x, 0.0, _p.velocity.z), _dir * mag, float(_p.sprint_speed))
	if l.length() < 0.05:
		return
	_lurch_ms = now
	_p.call("add_blast_push", l)


## Shrinks the shove so that (cur + shove) never goes above max(top_speed, |cur|): a stagger must not become a speed boost.
static func limit_lurch(cur: Vector3, shove: Vector3, top_speed: float) -> Vector3:
	var cap: float = maxf(top_speed, cur.length())
	var a: float = shove.length_squared()
	if a < 0.000001 or (cur + shove).length() <= cap:
		return shove
	var bq: float = 2.0 * cur.dot(shove)
	var c: float = cur.length_squared() - cap * cap
	var disc: float = bq * bq - 4.0 * a * c
	if disc < 0.0:
		return Vector3.ZERO
	var k: float = clampf((-bq + sqrt(disc)) / (2.0 * a), 0.0, 1.0)
	return shove * k


## Runs every rendered frame, also while the body is down (physics_step does not): remember that it was knocked.
func frame_step(_delta: float) -> void:
	if _p.get("_knocked") == true:
		_was_down = true


## The body stands again after a knock-down: no meter left over, and a short time in which it cannot fall again.
func _resume() -> void:
	_was_down = false
	imbalance = minf(imbalance, T.BAL_RESUME_LEVEL)
	_stumbling = false
	_heavy = false
	_grace = T.BAL_GRACE_SECS


func physics_step(delta: float) -> void:
	if _was_down and _p.get("_knocked") != true:
		_resume()
	var decay: float = T.BAL_DECAY * (T.BAL_GRACE_DECAY_MULT if _grace > 0.0 else 1.0)
	_grace = maxf(0.0, _grace - delta)
	var motor: Object = _hub_module("motor")
	if motor != null:
		decay *= float(motor.call("balance_recovery"))
	imbalance = maxf(0.0, imbalance - decay * delta)
	if _heavy and imbalance < T.BAL_HEAVY_AT * 0.7:
		_heavy = false
	if _stumbling and imbalance < T.BAL_STUMBLE_AT * 0.6:
		_stumbling = false
		_heavy = false


func velocity_step(_delta: float, on_floor: bool, _world_dir: Vector3) -> void:
	if not on_floor or imbalance <= T.BAL_STUMBLE_AT or _busy():
		return
	var f: float = lerpf(1.0, T.BAL_STUMBLE_SLOW, smoothstep(T.BAL_STUMBLE_AT, T.BAL_FALL_AT, imbalance))
	var v: Vector3 = _p.velocity
	v.x *= f
	v.z *= f
	_p.velocity = v


func _fall() -> void:
	if _busy():
		return
	var speed_v := Vector3(_p.velocity.x, 0.0, _p.velocity.z)
	var launch: Vector3 = speed_v * 0.6 + _dir * 1.5 + Vector3.UP * 1.5
	var push: Vector3 = _dir * 60.0
	imbalance = T.BAL_AFTER_FALL
	_stumbling = false
	_heavy = false
	_was_down = true   # cleared by _resume() when the body stands again
	_p.call("_begin_knock", launch, push, T.BAL_KNOCK_SECS)


func _hub_module(name_: String) -> Object:
	var hub: Object = _p.get("_mv_hub") as Object
	return hub.call("get_module", name_) if hub != null else null


func _busy() -> bool:
	return _p.get("_knocked") == true or _p.get("_dead") == true or _p.get("_rolling") == true or _p.get("car_busy") == true \
		or _p.get("swimming") == true
