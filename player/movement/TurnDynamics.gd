extends "res://player/movement/MovementModule.gd"
## Part 2: advanced directional movement (turning).
##
## The body root (Player.visual_root) keeps its own slow, eased turn. This module adds the part that makes a turn look like a body:
##   1. UPPER BODY LEADS   chest / spine / head swing toward the stick direction BEFORE the pelvis and legs follow (lead angle = share of the
##                         heading error, capped, different for walk / run / sprint: light walk leads a lot, a sprint leads little).
##   2. GRADUAL CHAIN      pelvis (small, lags the chest) -> spine -> shoulders (trail the chest a little). Legs keep their animated orientation,
##                         so the feet do not get dragged round (the pelvis twist is cancelled on the thighs).
##   3. MOMENTUM           the lead is a slightly under-damped spring whose stiffness drops with gait: a sprinter's chest is lazier than a walker's.
##                         turn_rate_scale() slows the root turn a little with real speed (Player multiplies its yaw step by it).
##   4. RECOVERY           after a sharp turn at speed (>= TURN_RECOVER_MIN_DEG) the chest swings back past neutral once and the torso leans back a
##                         touch (lean_extra(), read by LocomotionPhysics) = the body catching its balance.
## Strafe / aiming / first person / ragdoll / vehicles / swimming: no twist (the weapon and camera systems own the body there).
## Leg sliding while turning is already handled by Player (travel direction follows the body, speed drops with the heading mismatch), so no
## second sliding fix is added here. Local player only; all numbers: MovementTuning.gd, section 5.

const T = preload("res://player/movement/MovementTuning.gd")
const Modifier = preload("res://player/movement/TurnTwistModifier.gd")

var _mod: SkeletonModifier3D = null
var _err: float = 0.0          # signed heading error body -> stick (rad), set every physics tick
var _has_input: bool = false
var _can_twist: bool = false   # false = body not on its own legs / aiming / strafing: the lead returns to 0
var _blocked_now: bool = false # true = hard stop (ragdoll, car, swim ...): fade out and drop the spring
var _gait: float = 0.0
var _speed: float = 0.0
var _tick: int = -10
var _c: float = 0.0            # chest lead angle (rad)
var _cv: float = 0.0           # its angular velocity
var _cf: float = 0.0           # chest angle filtered (shoulders trail it)
var _pf: float = 0.0           # chest angle filtered slower (pelvis lags it)
var _w: float = 0.0            # fade weight 0..1
var _head: float = 0.0         # head heading (rad, same scale as _c): quicker than the chest
var _last_yaw: float = NAN     # remote body: its yaw at the previous frame
var _peak: float = 0.0         # biggest signed error of the turn in progress
var _recover_t: float = -1.0


func _on_setup() -> void:
	var sk: Skeleton3D = _p.get("_target_skeleton") as Skeleton3D
	if sk == null:
		enabled = false
		return
	_mod = Modifier.new()
	_mod.name = "TurnTwist"
	_mod.influence = 0.0
	sk.add_child(_mod)
	for i in sk.get_child_count():
		if sk.get_child(i) is PoseCache:
			sk.move_child(_mod, sk.get_child(i).get_index())   # before PoseCache, like the other modifiers
			break


func reset() -> void:
	_err = 0.0
	_c = 0.0
	_cv = 0.0
	_cf = 0.0
	_pf = 0.0
	_w = 0.0
	_head = 0.0
	_last_yaw = NAN
	_peak = 0.0
	_recover_t = -1.0
	if _mod != null:
		_mod.call("set_angles", 0.0, 0.0, 0.0, 0.0, 0.0)
		_mod.active = false


func on_disabled() -> void:
	reset()


# ------------------------------------------------------------------ physics tick: read the situation
func velocity_step(_delta: float, on_floor: bool, world_dir: Vector3) -> void:
	_tick = Engine.get_physics_frames()
	var vel := Vector2(_p.velocity.x, _p.velocity.z)
	_speed = vel.length()
	_gait = float(_p.get("gait"))
	_blocked_now = _busy()
	_has_input = world_dir.length_squared() > 0.01
	var armless: bool = _flag("_first_person") or _flag("weapon_aim") or _flag("_in_strafe") or float(_p.get("aim_override_t")) > 0.0
	_can_twist = on_floor and not _blocked_now and not armless and _has_input
	if not _can_twist:
		_err = 0.0
		_peak = 0.0
		return
	var body_f: Vector3 = _p.call("_body_forward")
	_err = angle_difference(atan2(body_f.x, body_f.z), atan2(world_dir.x, world_dir.z))
	_track_turn()


## Watches one turn from start to finish; when a sharp one ends the recovery sway starts.
func _track_turn() -> void:
	var fast: bool = _speed >= T.TURN_RECOVER_MIN_SPEED and _gait >= T.TURN_RECOVER_MIN_GAIT
	if not fast:
		_peak = 0.0
		return
	if absf(_err) > absf(_peak):
		_peak = _err
	elif absf(_peak) >= deg_to_rad(T.TURN_RECOVER_MIN_DEG) and absf(_err) < deg_to_rad(T.TURN_RECOVER_DONE_DEG):
		var strength: float = clampf(absf(_peak) / PI, 0.4, 1.0)
		_cv -= signf(_peak) * T.TURN_RECOVER_KICK * strength   # the chest is thrown back past neutral once
		_recover_t = 0.0
		_peak = 0.0


# ------------------------------------------------------------------ hooks other systems read
## Player multiplies its body yaw step by this: heavier (slower) turn the faster the body really moves.
func turn_rate_scale() -> float:
	var ratio: float = clampf(_speed / maxf(float(_p.get("sprint_speed")), 0.01), 0.0, 1.0)
	return lerpf(1.0, T.TURN_RATE_AT_SPRINT, ratio)


## Added to the torso lean (radians, negative = back) by LocomotionPhysics.
func lean_extra() -> float:
	if _recover_t < 0.0:
		return 0.0
	return -T.TURN_RECOVER_LEAN * sin(PI * clampf(_recover_t / maxf(T.TURN_RECOVER_TIME, 0.05), 0.0, 1.0))


# ------------------------------------------------------------------ remote body
## A puppet has no stick input: the same spring is driven by how fast its (synced) body yaw is turning. Call before frame_step().
func puppet_step(delta: float, yaw: float, gait: float) -> void:
	if delta <= 0.0:
		return
	var rate: float = 0.0 if is_nan(_last_yaw) else angle_difference(_last_yaw, yaw) / delta
	_last_yaw = yaw
	_tick = Engine.get_physics_frames()
	_gait = gait
	var st := String(_p.get("_last_state"))
	_blocked_now = st.begins_with("idle_turn") or st == "roll" or _p.has_meta("car_clip") or _p.has_meta("in_heli")
	_can_twist = not _blocked_now and not _flag("weapon_aim") and st != "strafe" and bool(_p.get_meta("grounded", false))
	_err = clampf(rate * T.TURN_PUPPET_LEAD_SECS, -PI * 0.5, PI * 0.5) if _can_twist else 0.0


# ------------------------------------------------------------------ every rendered frame: spring + modifier
func frame_step(delta: float) -> void:
	if _mod == null:
		return
	var dt: float = minf(delta, 0.1)
	if dt <= 0.0:
		return
	var stale: bool = Engine.get_physics_frames() - _tick > 3   # velocity_step did not run (roll, ragdoll, car ...)
	if stale or _blocked_now:
		_c = 0.0
		_cv = 0.0
		_cf = 0.0
		_pf = 0.0
		_head = 0.0
		_recover_t = -1.0
		_w = move_toward(_w, 0.0, T.TURN_FADE_OUT * dt)
		_push()
		return
	_w = move_toward(_w, 1.0, T.TURN_FADE_IN * dt)

	var max_lead: float = deg_to_rad(_by_gait(T.TURN_MAX_DEG_WALK, T.TURN_MAX_DEG_RUN, T.TURN_MAX_DEG_SPRINT))
	var target: float = 0.0
	if _can_twist:
		var e: float = signf(_err) * maxf(absf(_err) - deg_to_rad(T.TURN_DEADZONE_DEG), 0.0)
		var gain: float = _by_gait(T.TURN_GAIN_WALK, T.TURN_GAIN_RUN, T.TURN_GAIN_SPRINT)
		target = clampf(e * gain, -max_lead, max_lead) * (T.TURN_ARMED_SCALE if _armed() else 1.0)

	# under-damped spring, fixed sub-steps so it behaves the same at 30 / 60 / 120 FPS
	var freq: float = _by_gait(T.TURN_FREQ_WALK, T.TURN_FREQ_RUN, T.TURN_FREQ_SPRINT)
	var steps: int = maxi(1, ceili(dt / (1.0 / 90.0)))
	var h: float = dt / float(steps)
	var hard: float = deg_to_rad(T.TURN_HARD_LIMIT_DEG)
	for i in steps:
		var a: float = freq * freq * (target - _c) - 2.0 * T.TURN_DAMPING * freq * _cv
		_cv += a * h
		_c = clampf(_c + _cv * h, -hard, hard)
	_cf = lerpf(_cf, _c, 1.0 - exp(-T.TURN_SHOULDER_LAG * dt))
	_pf = lerpf(_pf, _c, 1.0 - exp(-T.TURN_PELVIS_LAG * dt))
	_head = lerpf(_head, target, 1.0 - exp(-T.TURN_HEAD_SPEED * dt))
	if _recover_t >= 0.0:
		_recover_t += dt
		if _recover_t >= T.TURN_RECOVER_TIME:
			_recover_t = -1.0
	_push()


func _push() -> void:
	var pelvis: float = _pf * T.TURN_PELVIS_SHARE
	var rest: float = _c - pelvis                       # what the spine chain still has to add so the chest reaches _c
	var shoulder: float = (_cf - _c) * T.TURN_SHOULDER_TRAIL
	var head_max: float = deg_to_rad(T.TURN_HEAD_MAX_DEG)
	var head: float = clampf((_head - _c) * T.TURN_HEAD_SHARE, -head_max, head_max)
	_mod.call("set_angles", pelvis, rest, shoulder, head, _w)
	_mod.active = _w > 0.002 and (absf(_c) > 0.0008 or absf(_cv) > 0.001 or absf(head) > 0.0008)


# ------------------------------------------------------------------ helpers
## walk / run / sprint value from the current gait (0..1 = walk, 2 = run, 3 = sprint; idle uses the walk value: in-place turns).
func _by_gait(walk: float, run: float, sprint: float) -> float:
	var g: float = clampf(_gait, 0.0, 3.0)
	if g <= 1.0:
		return walk
	if g <= 2.0:
		return lerpf(walk, run, g - 1.0)
	return lerpf(run, sprint, g - 2.0)


func _armed() -> bool:
	var wc: Node = _p.get_node_or_null("Weapons")
	return wc != null and wc.get("equipped") == true


func _idle_turn_on() -> bool:   # section 8: a turn clip already turns the body, the chest twist would double it
	var hub: Variant = _p.get("_mv_hub")
	if hub == null:
		return false
	var m: Variant = hub.get_module("idle_turn")
	return m != null and m.enabled and m.is_turning()


func _busy() -> bool:
	return _idle_turn_on() or _flag("_knocked") or _flag("_rolling") or _flag("_dead") or _flag("swimming") or _flag("car_busy") or _flag("is_puppet")


func _flag(var_name: String) -> bool:
	return _p.get(var_name) == true
