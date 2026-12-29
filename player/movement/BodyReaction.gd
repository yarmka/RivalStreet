extends "res://player/movement/MovementModule.gd"
## Section 4a: the body reacts to bullets (and stumbles) and the reaction is synced to the other players.
##   - LOCAL player: Player.bullet_hit -> MovementHub.on_hit -> on_hit() here: strength from the damage, the spring layer
##     (BodyReactionModifier) gets the kick, and LanNet.send_reaction() tells everybody.
##   - REMOTE body (puppet): LanNet._react -> Player.puppet_react -> hit() here: the same kick with the same numbers, so it looks the same.
## The modifier lives on the skeleton of EVERY player (local and remote), runs by itself, and is switched off by the engine while the
## full ragdoll plays (RagdollController mutes all modifiers), so a knocked down or dead body is never touched.
## Numbers: MovementTuning.gd, section 4.

const T = preload("res://player/movement/MovementTuning.gd")
const Modifier = preload("res://player/movement/BodyReactionModifier.gd")
const Steps = preload("res://player/movement/StumbleStepModifier.gd")
const Balance = preload("res://player/movement/BalanceSystem.gd")

var _mod: SkeletonModifier3D = null
var _steps: SkeletonModifier3D = null
var _last_send_ms: Dictionary = {}   # zone -> ms (per zone: a leg hit must not be dropped by a chest hit in the same tick)


func _on_setup() -> void:
	var sk: Skeleton3D = _p.get("_target_skeleton") as Skeleton3D
	if sk == null:
		enabled = false
		return
	_mod = Modifier.new()
	_mod.name = "BodyReaction"
	sk.add_child(_mod)
	_steps = Steps.new()
	_steps.name = "StumbleSteps"
	sk.add_child(_steps)
	for i in sk.get_child_count():
		if sk.get_child(i) is PoseCache:
			var cache: Node = sk.get_child(i)
			sk.move_child(_mod, cache.get_index())   # before PoseCache (it stores the final pose for the visible body)
			sk.move_child(_steps, cache.get_index())
			break


func is_puppet() -> bool:
	return _p.get("is_puppet") == true


func reset() -> void:
	if _mod != null:
		_mod.call("clear")
	if _steps != null:
		_steps.call("clear")


func on_disabled() -> void:
	reset()


## LOCAL player was hit.
func on_hit(zone: String, dir: Vector3, amount: float) -> void:
	if is_puppet() or _mod == null:
		return
	var strength: float = clampf(amount / T.REACT_DAMAGE_REF, T.REACT_MIN_STRENGTH, T.REACT_MAX_STRENGTH)
	if T.REACT_SPEED_FORCE:   # the result is sent, so the others see the same force
		var v := Vector3(_p.velocity.x, 0.0, _p.velocity.z)
		strength = minf(strength * Balance.motion_factor(v, dir, float(_p.sprint_speed)), T.REACT_MAX_STRENGTH)
	trigger(zone, dir, strength, true)


## Start a reaction. `send` = tell the other players (only the local player does).
func trigger(zone: String, dir: Vector3, strength: float, send: bool) -> void:
	if _mod == null or not enabled or _blocked():
		return
	_face(_mod)
	_mod.call("add_hit", zone, dir, strength)
	if T.STEP_ENABLED and _steps != null and _on_feet():
		if zone == "stumble":
			_steps.call("start", dir, strength)
		elif zone == "leg":
			_steps.call("buckle", strength)
	if send and T.REACT_SYNC:
		var now: int = Time.get_ticks_msec()
		if now - int(_last_send_ms.get(zone, -100000)) >= T.REACT_SEND_INTERVAL_MS:
			_last_send_ms[zone] = now
			_p.get_tree().call_group("lan_net", "send_reaction", zone, dir, strength)


## REMOTE body: a reaction that its owner sent (Player.puppet_react).
func play_remote(zone: String, dir: Vector3, strength: float) -> void:
	if _mod == null or not enabled or _blocked():
		return
	var cam: Camera3D = _p.get_viewport().get_camera_3d() if _p.is_inside_tree() else null
	if cam != null and cam.global_position.distance_to((_p as Node3D).global_position) > T.REACT_PUPPET_MAX_DIST:
		return   # nobody sees it from there
	trigger(zone, dir, strength, false)


func _face(m: SkeletonModifier3D) -> void:
	var vr: Node3D = _p.get("visual_root") as Node3D
	if vr != null:
		m.set("char_right", vr.global_basis.x.normalized())


## Steps only for a body standing on its own legs (not seated, rolling or swimming).
func _on_feet() -> bool:
	return _p.get("car_busy") != true and _p.get("_rolling") != true and _p.get("swimming") != true and not _p.has_meta("car_clip")


## No reaction on a body that is dead or lying in the ragdoll.
func _blocked() -> bool:
	if _p.get("_dead") == true or _p.get("puppet_dead") == true or _p.get("_knocked") == true:
		return true
	var rg: Object = _p.get("_ragdoll") as Object
	return rg != null and rg.get("active") == true
