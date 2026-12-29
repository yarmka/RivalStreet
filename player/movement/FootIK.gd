extends "res://player/movement/MovementModule.gd"
## Section 1: Foot IK. Keeps the feet on uneven ground (stairs, slopes, kerbs, rocks) while standing, walking and running.
##
## This module only MEASURES: every rendered frame it drops one ray under the body and one under each ankle, and hands the height
## differences and ground slopes to FootIKModifier.gd, which bends the legs (see that file). Nothing here touches the movement of the body:
## the capsule, the camera and the speed stay exactly as they were.
##
## IK fades out (it never switches off with a pop) while the body is not walking on the ground: jump, fall, roll, ragdoll, swimming,
## vehicles, climb, cover, slide, curb step-up. Remote players (puppets) have it too when near the camera (IK_PUPPET_MAX_DIST).
## All numbers: MovementTuning.gd, section 1.

const T = preload("res://player/movement/MovementTuning.gd")
const FootIKModifier = preload("res://player/movement/FootIKModifier.gd")

var _mod: SkeletonModifier3D = null
var _w: float = 0.0
var _delta_s: Array[float] = [0.0, 0.0]
var _normal_s: Array[Vector3] = [Vector3.UP, Vector3.UP]
var _vel_s: Array[float] = [0.0, 0.0]
var _ref_y: float = INF   # height the drawn body stands on, last frame


func _on_setup() -> void:
	var sk: Skeleton3D = _p.get("_target_skeleton") as Skeleton3D
	if sk == null:
		push_warning("FootIK: the player has no skeleton yet; foot IK is off.")
		enabled = false
		return
	_mod = FootIKModifier.new()
	_mod.name = "FootIK"
	sk.add_child(_mod)
	# before PoseCache (which stores the final pose for the visible body); PoseCache also moves itself to the end every frame
	for i in sk.get_child_count():
		if sk.get_child(i) is PoseCache:
			sk.move_child(_mod, sk.get_child(i).get_index())
			break


func reset() -> void:
	_w = 0.0
	_delta_s = [0.0, 0.0]
	_vel_s = [0.0, 0.0]
	_ref_y = INF
	_normal_s = [Vector3.UP, Vector3.UP]
	if _mod != null:
		_mod.set("weight", 0.0)
		_mod.call("reset_state")


func on_disabled() -> void:
	reset()


func is_active() -> bool:
	return _w > 0.01


func frame_step(delta: float) -> void:
	if _mod == null or not is_instance_valid(_mod) or delta <= 0.0:
		return
	var allowed: bool = _allowed()
	var goal: float = 1.0 if allowed else 0.0
	_w = move_toward(_w, goal, delta * (T.IK_WEIGHT_IN if goal > _w else T.IK_WEIGHT_OUT))
	_mod.set("weight", _w)
	var basis: Basis = (_p.get("visual_root") as Node3D).global_basis if _p.get("visual_root") != null else Basis.IDENTITY
	_mod.set("char_forward", (-basis.z).normalized())
	if _w <= 0.0 and not allowed:
		_delta_s = [0.0, 0.0]
		_vel_s = [0.0, 0.0]
		_ref_y = INF
		_normal_s = [Vector3.UP, Vector3.UP]
		_mod.set("delta_y", _delta_s)
		_mod.set("normal", _normal_s)
		return
	if not bool(_mod.get("ready_ok")):
		return   # the modifier has not measured the legs yet (first frame)

	var leg: float = float(_mod.get("leg_length"))
	var space: PhysicsDirectSpaceState3D = (_p as Node3D).get_world_3d().direct_space_state
	var body_pos: Vector3 = (_p as Node3D).global_position
	var body_hit: Dictionary = _ray(space, body_pos, body_pos.y + T.IK_RAY_UP * leg, body_pos.y - T.IK_RAY_DOWN * leg)
	var body_y: float = body_pos.y
	if not body_hit.is_empty():
		body_y = (body_hit["position"] as Vector3).y
	var ankles: Array = _mod.get("anim_ankle")
	var rate: float = 1.0 - exp(-14.0 * delta)
	# the drawn body may still be below the capsule (stair glide, see _update_render_offset): measure the feet from where it is drawn
	var lag: Variant = _p.get("_render_offset")
	var ref_y: float = body_y + ((lag as Vector3).y if lag is Vector3 else 0.0)
	var jump: float = 0.0 if _ref_y == INF else ref_y - _ref_y
	_ref_y = ref_y
	if absf(jump) < T.IK_STEP_JUMP or absf(jump) > 0.6:   # slopes move smoothly, teleports are not steps
		jump = 0.0
	var omega: float = T.IK_OFFSET_SMOOTH
	var decay: float = exp(-omega * delta)
	for s in 2:
		var contact: Array = _sole_contact(space, ankles[s], (_mod.get("anim_toe") as Array)[s], body_y, leg)
		var want_delta: float = contact[0]
		var want_normal: Vector3 = contact[1]
		want_delta += body_y - ref_y
		var x: float = _delta_s[s] - jump - want_delta   # critically damped spring: no sudden start, no overshoot
		var temp: float = (_vel_s[s] + omega * x) * delta
		_vel_s[s] = (_vel_s[s] - omega * temp) * decay
		_delta_s[s] = want_delta + (x + temp) * decay
		_normal_s[s] = _normal_s[s].lerp(want_normal, rate).normalized()
	_mod.set("delta_y", _delta_s)
	_mod.set("normal", _normal_s)


## The ground under the whole sole: rays at the heel, the middle and the toes. Returns [height under the ankle - body ground, normal].
func _sole_contact(space: PhysicsDirectSpaceState3D, ankle: Vector3, toe: Vector3, body_y: float, leg: float) -> Array:
	var top: float = body_y + T.IK_RAY_UP * leg
	var bottom: float = body_y - T.IK_RAY_DOWN * leg
	var mid: Dictionary = _ray(space, ankle, top, bottom)
	var fwd := Vector3(toe.x - ankle.x, 0.0, toe.z - ankle.z)
	if fwd.length() < 0.01:
		if mid.is_empty():
			return [0.0, Vector3.UP]
		return [(mid["position"] as Vector3).y - body_y, mid["normal"]]
	fwd = fwd.normalized()
	var heel_at: Vector3 = ankle - fwd * T.IK_HEEL_BACK
	var toe_at: Vector3 = Vector3(toe.x, ankle.y, toe.z) + fwd * T.IK_TOE_TIP
	var heel: Dictionary = _ray(space, heel_at, top, bottom)
	var tip: Dictionary = _ray(space, toe_at, top, bottom)
	var hm: float = (mid["position"] as Vector3).y if not mid.is_empty() else body_y
	var hh: float = (heel["position"] as Vector3).y if not heel.is_empty() else hm
	var ht: float = (tip["position"] as Vector3).y if not tip.is_empty() else hm
	var nm: Vector3 = mid["normal"] if not mid.is_empty() else Vector3.UP
	var length: float = Vector2(toe_at.x - heel_at.x, toe_at.z - heel_at.z).length()
	var support: float
	var rise: float = ht - hh
	if absf(rise) > T.IK_EDGE_DROP:
		# ledge: the sole rests flat on whatever carries the ankle, else on the higher end
		support = hm if hm >= maxf(hh, ht) - T.IK_EDGE_DROP else maxf(hh, ht)
		return [support - body_y, Vector3.UP]
	support = maxf(lerpf(hh, ht, T.IK_HEEL_BACK / maxf(length, 0.01)), hm)
	# pitch from heel to toe, side roll from the surface under the middle
	var slope: Vector3 = (fwd * length + Vector3.UP * rise).normalized()
	var side: Vector3 = fwd.cross(Vector3.UP)
	var n: Vector3 = Vector3.UP + side * (nm.dot(side) / maxf(nm.y, 0.1))
	n = (n - slope * n.dot(slope)).normalized()
	return [support - body_y, n]


func _ray(space: PhysicsDirectSpaceState3D, at: Vector3, top_y: float, bottom_y: float) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(Vector3(at.x, top_y, at.z), Vector3(at.x, bottom_y, at.z), T.IK_RAY_MASK)
	q.exclude = [(_p as CollisionObject3D).get_rid()]
	var hit: Dictionary = space.intersect_ray(q)
	if hit.is_empty() or (hit["normal"] as Vector3).y < T.IK_MIN_NORMAL_Y:
		return {}
	return hit


## True while the body is standing / walking / running on the ground on its own legs.
func _allowed() -> bool:
	if _flag("_rolling") or _flag("_knocked") or _flag("_dead") or _flag("swimming") or _flag("car_busy"):
		return false
	var on_floor: bool = (_p as CharacterBody3D).is_on_floor() or int(_p.get("_ground_lock_frames")) > 0
	if _flag("is_puppet"):   # a remote body does not move_and_slide: the owner sends "grounded", and the state says what he does
		var st := String(_p.get("_last_state"))
		var walking: bool = st in ["", "locomotion", "strafe", "idle", "sneak_walk", "crouch_idle"] or st.begins_with("idle_turn") or st.begins_with("turn_")
		var cam: Camera3D = (_p as Node3D).get_viewport().get_camera_3d()
		on_floor = walking and bool(_p.get_meta("grounded", false)) and not _p.has_meta("car_clip") and not _p.has_meta("in_heli") \
				and cam != null and cam.global_position.distance_to((_p as Node3D).global_position) <= T.IK_PUPPET_MAX_DIST
	if not on_floor:
		return false
	var ms: Object = _p.get("_move_sys") as Object
	if ms != null and (ms.call("is_climbing") == true or ms.call("is_covering") == true or ms.call("is_sliding") == true):
		return false
	var step_fx: Object = _p.get("_step_up_fx") as Object
	if step_fx != null and step_fx.call("is_playing") == true:
		return false
	return true


func _flag(var_name: String) -> bool:
	return _p.get(var_name) == true
