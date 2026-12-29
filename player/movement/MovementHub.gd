extends RefCounted
## The single door between Player.gd and the new movement modules.
## Player.gd holds ONE MovementHub and makes three calls: physics_step(), frame_step(), reset().
## The hub runs the modules in a fixed order and skips the disabled ones.
##
## Order (fixed, because later modules read what earlier ones decided):
##     locomotion_physics -> transitions -> idle_turn -> turn_dynamics -> landing -> balance -> inertia -> reaction -> foot_ik
## (foot IK runs last: it corrects the final pose, it never decides movement)

const MovementTuning = preload("res://player/movement/MovementTuning.gd")
const MovementModule = preload("res://player/movement/MovementModule.gd")

const ORDER: Array[String] = ["motor", "locomotion_physics", "transitions", "idle_turn", "turn_dynamics", "landing", "balance", "inertia", "reaction", "env_contact", "foot_ik", "air_land"]

var _p: Node
var _mods: Dictionary = {}   # name -> MovementModule


func setup(player: Node) -> void:
	_p = player
	_register_modules()
	if MovementTuning.DEBUG_LOG:
		print("[MovementHub] master=", MovementTuning.MASTER_ENABLED, " modules=", _mods.keys())


## Each section adds ONE line here when its module is built, e.g.
##     _add("foot_ik", preload("res://player/movement/FootIK.gd").new())
func _register_modules() -> void:
	_add("motor", preload("res://player/movement/HumanMotorController.gd").new())   # first: balance reads its decisions
	_add("locomotion_physics", preload("res://player/movement/LocomotionPhysics.gd").new())
	_add("transitions", preload("res://player/movement/MoveTransitions.gd").new())
	_add("idle_turn", preload("res://player/movement/IdleTurn.gd").new())   # before turn_dynamics: it switches the chest twist off while a clip turns the body
	_add("turn_dynamics", preload("res://player/movement/TurnDynamics.gd").new())   # before reaction / foot_ik: its modifier runs before theirs
	_add("reaction", preload("res://player/movement/BodyReaction.gd").new())   # before foot_ik: its modifier runs before the foot IK
	_add("balance", preload("res://player/movement/BalanceSystem.gd").new())
	_add("landing", preload("res://player/movement/LandingDynamics.gd").new())
	_add("inertia", preload("res://player/movement/InertiaSystem.gd").new())   # last speed changer: limits whatever the modules before it asked for
	_add("env_contact", preload("res://player/movement/EnvContact.gd").new())   # after reaction: its arms win on a wall
	_add("foot_ik", preload("res://player/movement/FootIK.gd").new())
	_add("air_land", preload("res://player/movement/AirLand.gd").new())   # after foot_ik: it bends the legs from where the IK put the feet


func _add(name_: String, mod: MovementModule) -> void:
	if mod == null or _mods.has(name_):
		return
	_mods[name_] = mod
	mod.setup(_p, name_, bool(MovementTuning.ENABLED.get(name_, true)))
	if MovementTuning.DEBUG_LOG:
		print("[MovementHub] + ", name_, " enabled=", mod.enabled)


func has_module(name_: String) -> bool:
	return _mods.has(name_)


func get_module(name_: String) -> MovementModule:
	return _mods.get(name_, null) as MovementModule


func is_enabled(name_: String) -> bool:
	var m: MovementModule = get_module(name_)
	return MovementTuning.MASTER_ENABLED and m != null and m.enabled


## Switch one module on or off at run time (for testing a single system alone).
func set_enabled(name_: String, value: bool) -> void:
	var m: MovementModule = get_module(name_)
	if m == null or m.enabled == value:
		return
	m.enabled = value
	if not value:
		m.on_disabled()
	if MovementTuning.DEBUG_LOG:
		print("[MovementHub] ", name_, " -> ", value)


func physics_step(delta: float) -> void:
	if not MovementTuning.MASTER_ENABLED or _mods.is_empty():
		return
	for n in ORDER:
		var m: MovementModule = _mods.get(n, null) as MovementModule
		if m != null and m.enabled:
			m.physics_step(delta)


## Player calls this on the ground, after the ground velocity of this tick is computed and before move_and_slide().
func velocity_step(delta: float, on_floor: bool, world_dir: Vector3) -> void:
	if not MovementTuning.MASTER_ENABLED or _mods.is_empty():
		return
	for n in ORDER:
		var m: MovementModule = _mods.get(n, null) as MovementModule
		if m != null and m.enabled:
			m.velocity_step(delta, on_floor, world_dir)


## True when a module owns the animation this frame (e.g. a stop clip is playing).
func animation_step(delta: float) -> bool:
	if not MovementTuning.MASTER_ENABLED or _mods.is_empty():
		return false
	var owned: bool = false
	for n in ORDER:
		var m: MovementModule = _mods.get(n, null) as MovementModule
		if m != null and m.enabled and m.animation_step(delta):
			owned = true
	return owned


func before_travel(from_state: StringName, to_state: StringName) -> void:
	if not MovementTuning.MASTER_ENABLED or _mods.is_empty():
		return
	for n in ORDER:
		var m: MovementModule = _mods.get(n, null) as MovementModule
		if m != null and m.enabled:
			m.before_travel(from_state, to_state)


## Torso lean target (Vector2: x = forward, y = side, radians, before lean_strength) from the first enabled module that provides one.
## Returns null when no module does: Player then uses its old lean code.
func lean_target(basis: Basis, no_speed_lean: bool) -> Variant:
	if not MovementTuning.MASTER_ENABLED:
		return null
	for n in ORDER:
		var m: MovementModule = _mods.get(n, null) as MovementModule
		if m != null and m.enabled and m.provides_lean():
			return m.lean_target(basis, no_speed_lean)
	return null


## The local player was hit by a bullet (called from Player.bullet_hit after the damage).
func on_hit(zone: String, dir: Vector3, amount: float) -> void:
	if not MovementTuning.MASTER_ENABLED or _mods.is_empty():
		return
	for n in ORDER:
		var m: MovementModule = _mods.get(n, null) as MovementModule
		if m != null and m.enabled:
			m.on_hit(zone, dir, amount)


## True while the armed in-place turn (aim button toward a side) owns the body yaw: Player must not snap the body to the aim yaw then.
func holds_aim_body() -> bool:
	if not MovementTuning.MASTER_ENABLED:
		return false
	var m: MovementModule = _mods.get("idle_turn", null) as MovementModule
	return m != null and m.enabled and m.has_method("holds_aim_body") and m.holds_aim_body()


## Multiplier of the body yaw step (1 = unchanged): the product over the enabled modules that provide one.
func turn_rate_scale() -> float:
	if not MovementTuning.MASTER_ENABLED:
		return 1.0
	var scale: float = 1.0
	for n in ORDER:
		var m: MovementModule = _mods.get(n, null) as MovementModule
		if m != null and m.enabled:
			scale *= m.turn_rate_scale()
	return scale


## Extra torso lean (radians, + = forward) that modules add on top of the lean target.
func lean_extra() -> float:
	if not MovementTuning.MASTER_ENABLED:
		return 0.0
	var extra: float = 0.0
	for n in ORDER:
		var m: MovementModule = _mods.get(n, null) as MovementModule
		if m != null and m.enabled:
			extra += m.lean_extra()
	return extra


func frame_step(delta: float) -> void:
	if not MovementTuning.MASTER_ENABLED or _mods.is_empty():
		return
	for n in ORDER:
		var m: MovementModule = _mods.get(n, null) as MovementModule
		if m != null and m.enabled:
			m.frame_step(delta)


func reset() -> void:
	for n in ORDER:
		var m: MovementModule = _mods.get(n, null) as MovementModule
		if m != null:
			m.reset()
