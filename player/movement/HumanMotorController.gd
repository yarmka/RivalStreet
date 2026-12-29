extends "res://player/movement/MovementModule.gd"
## Central motor control (local player). It only DECIDES: how strong the muscles are, what the body is doing, how a fall is taken and
## how fast it gets back up. The work stays in the systems that already do it (BalanceSystem, RagdollController, PlayerHealth get-up).
## A healthy, rested body (strength 1) behaves exactly as before. Numbers: MovementTuning.gd, section 7.

const T = preload("res://player/movement/MovementTuning.gd")

enum State { STANDING, STUMBLING, FALLING, DOWN, GETTING_UP, DEAD }

var fatigue: float = 0.0    # 0 rested .. 1 exhausted
var state: int = State.STANDING
var _fall_strength: float = 1.0   # strength he had when the last fall began (the get-up of that fall uses it)


## 0 unhurt .. 1: lost health, plus the leg wound that makes him limp.
func injury() -> float:
	var h: Object = _p.get("health") as Object
	var lost: float = 1.0 - float(h.call("ratio")) if h != null else 0.0
	if _p.get("limping") == true:
		lost += T.MOTOR_LIMP_INJURY
	return clampf(lost, 0.0, 1.0)


## 1 = full muscle strength, MOTOR_MIN_STRENGTH = barely able to hold himself.
func strength() -> float:
	if not enabled:
		return 1.0
	return clampf(1.0 - T.MOTOR_INJURY_LOSS * injury() - T.MOTOR_FATIGUE_LOSS * fatigue, T.MOTOR_MIN_STRENGTH, 1.0)


## How much harder the same push throws him off balance (1 = normal).
func balance_sensitivity() -> float:
	return lerpf(T.MOTOR_WEAK_SENSITIVITY, 1.0, strength())


## Speed at which the balance meter settles again (1 = normal).
func balance_recovery() -> float:
	return lerpf(T.MOTOR_WEAK_RECOVERY, 1.0, strength())


func getup_speed_scale() -> float:
	return lerpf(T.MOTOR_WEAK_GETUP, 1.0, _fall_strength)


## Decides how a knock-down is taken. tone/rest/fade feed RagdollController.set_muscles, down_secs replaces the time on the ground.
## A very hard hit or a body with almost no strength left goes passive (tone 0).
func plan_fall(launch: Vector3, down_secs: float) -> Dictionary:
	var s: float = strength()
	_fall_strength = s
	var passive: bool = launch.length() >= T.MOTOR_PASSIVE_SPEED or s <= T.MOTOR_PASSIVE_STRENGTH
	var tone: float = 0.0 if passive else RagdollController.KNOCK_TONE * s
	# from standing the body folds instead of tipping over like a board (others see it through the pose stream)
	tone *= lerpf(T.MOTOR_SOFT_FALL_TONE, 1.0, clampf(launch.length() / T.MOTOR_SOFT_FALL_SPEED, 0.0, 1.0))
	var plan: Dictionary = {
		"passive": passive,
		"tone": tone,
		"rest": minf(RagdollController.KNOCK_TONE_REST * s, tone),
		"fade": RagdollController.KNOCK_TONE_FADE,
		"brace": 0.0 if passive else s,   # protective movement (RagdollBrace): none when the body is passive
		"down_secs": down_secs * lerpf(T.MOTOR_WEAK_DOWN_TIME, 1.0, s),
	}
	fatigue = minf(fatigue + T.MOTOR_FATIGUE_PER_FALL, 1.0)   # after the plan: this fall uses the strength he had when it began
	return plan


## Every rendered frame, also while he is down: fatigue and the state of the body.
func frame_step(delta: float) -> void:
	state = _read_state()
	var speed: float = Vector2(_p.velocity.x, _p.velocity.z).length()
	if state == State.STANDING and speed > float(_p.run_speed) * T.MOTOR_EFFORT_SPEED and _p.get("car_busy") != true:
		fatigue = minf(fatigue + delta / T.MOTOR_TIRE_SECS, 1.0)
	elif state == State.STANDING or state == State.DOWN:
		var calm: float = 1.0 if speed < 0.2 else T.MOTOR_MOVING_REST
		fatigue = maxf(fatigue - delta * calm / T.MOTOR_REST_SECS, 0.0)


func _read_state() -> int:
	if _p.get("_dead") == true:
		return State.DEAD
	if _p.get("_getup_active") == true:
		return State.GETTING_UP
	if _p.get("_knocked") == true:
		var rag: Object = _p.get("_ragdoll") as Object
		return State.DOWN if rag == null or bool(rag.call("settled")) else State.FALLING
	var hub: Object = _p.get("_mv_hub") as Object
	var bal: Object = hub.call("get_module", "balance") if hub != null else null
	return State.STUMBLING if bal != null and bal.get("_stumbling") == true else State.STANDING


func reset() -> void:
	fatigue = 0.0
	_fall_strength = 1.0
	state = State.STANDING
