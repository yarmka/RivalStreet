extends "res://player/movement/MovementModule.gd"
## Section 3: the moments BETWEEN steady movements.
##
## 1. REVERSAL    a sharp change of direction at speed: the body plants (speed drops fast), swings round, then accelerates out.
##                Player's own turn code (direction_turn_rate, pivot_slowdown, body turn) keeps working; this only adds the plant.
## 2. CROSSFADES  the crossfade time of each animation transition follows the situation (a sprint start).
##                The starting values stay Player._xfade_for(); this module only rescales them.
## The START from rest keeps Player's own START_DELAY ramp; the push-off lean comes from LocomotionPhysics (section 2).
## All numbers: MovementTuning.gd, section 3.

const T = preload("res://player/movement/MovementTuning.gd")

var _plant_t: float = -1.0       # < 0 = not planting; otherwise seconds since the plant began
var _plant_cool: float = 0.0
var _xf: Dictionary = {}         # "from>to" -> [transition resource, the xfade_time Player gave it]
var _xf_root: AnimationNodeStateMachine = null


func reset() -> void:
	_plant_t = -1.0
	_plant_cool = 0.0


func on_disabled() -> void:
	reset()


func is_planting() -> bool:
	return _plant_t >= 0.0


# ------------------------------------------------------------------ physics
func velocity_step(delta: float, on_floor: bool, world_dir: Vector3) -> void:
	_plant_cool = maxf(0.0, _plant_cool - delta)
	var has_input: bool = world_dir.length_squared() > 0.01
	var vel := Vector3(_p.velocity.x, 0.0, _p.velocity.z)
	var speed: float = vel.length()

	if not on_floor or _busy():
		_plant_t = -1.0
		return

	# --- reversal: plant, swing round, accelerate out
	if T.PLANT_ENABLED:
		if _plant_t < 0.0 and has_input and speed >= T.PLANT_MIN_SPEED and _plant_cool <= 0.0:
			var angle: float = absf(angle_difference(atan2(vel.x, vel.z), atan2(world_dir.x, world_dir.z)))
			if angle >= T.PLANT_ANGLE:
				_plant_t = 0.0
				_plant_cool = T.PLANT_COOLDOWN
		if _plant_t >= 0.0:
			_plant_t += delta
			var t01: float = clampf(_plant_t / T.PLANT_TIME, 0.0, 1.0)
			var dip: float = smoothstep(0.0, 0.12, t01) * (1.0 - smoothstep(0.35, 1.0, t01))
			var factor: float = 1.0 - (1.0 - T.PLANT_MIN_FACTOR) * dip
			var cur := Vector3(_p.velocity.x, 0.0, _p.velocity.z)
			_set_vel(cur.x * factor, cur.z * factor)
			if t01 >= 1.0 or not has_input:
				_plant_t = -1.0


# ------------------------------------------------------------------ animation
func before_travel(from_state: StringName, to_state: StringName) -> void:
	var entry: Variant = _xfade_entry(from_state, to_state)
	if entry == null:
		return
	var tr: AnimationNodeStateMachineTransition = entry[0]
	var base: float = float(entry[1])
	var value: float = base
	if to_state == &"locomotion":
		var speed: float = Vector2(_p.velocity.x, _p.velocity.z).length()
		if speed > T.XFADE_FAST_SPEED:
			value = base * T.XFADE_FAST_SCALE
	tr.xfade_time = value


# ------------------------------------------------------------------ helpers
func _xfade_entry(from_state: StringName, to_state: StringName) -> Variant:
	var tree: AnimationTree = _p.get("_anim_tree") as AnimationTree
	if tree == null:
		return null
	var root: AnimationNodeStateMachine = tree.tree_root as AnimationNodeStateMachine
	if root == null:
		return null
	if root != _xf_root:   # the tree was rebuilt (new skin): read the transitions again
		_xf_root = root
		_xf.clear()
		for i in root.get_transition_count():
			var tr: AnimationNodeStateMachineTransition = root.get_transition(i)
			_xf[String(root.get_transition_from(i)) + ">" + String(root.get_transition_to(i))] = [tr, tr.xfade_time]
	return _xf.get(String(from_state) + ">" + String(to_state), null)


func _set_vel(x: float, z: float) -> void:
	var v: Vector3 = _p.velocity
	v.x = x
	v.z = z
	_p.velocity = v


func _busy() -> bool:
	return _flag("_knocked") or _flag("_rolling") or _flag("_dead") or _flag("swimming") \
		or _flag("car_busy")


## A bool variable of the player; false when the player has no such variable.
func _flag(var_name: String) -> bool:
	return _p.get(var_name) == true
