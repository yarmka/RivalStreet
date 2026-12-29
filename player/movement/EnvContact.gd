extends "res://player/movement/MovementModule.gd"
## Section 8: leaning on walls / pillars / doors with a hand or a shoulder.
##   - OWNER: decides (a few rays every CONTACT_SCAN_S), draws it (ContactModifier) and sends it (LanNet.send_contact).
##     Repeated every CONTACT_RESEND_S, so a late joiner gets the current state.
##   - PUPPET: only draws what arrives (Player.puppet_contact -> play_remote). No rays.
## The get-up support against a wall is in PhysicalGetUp.gd (it travels in the ragdoll pose stream).

const T = preload("res://player/movement/MovementTuning.gd")
const Modifier = preload("res://player/movement/ContactModifier.gd")
const SlideFx = preload("res://player/movement/SlideFx.gd")
const SlideBody = preload("res://player/movement/SlideBodyModifier.gd")

var _mod: SkeletonModifier3D = null
var _sk: Skeleton3D = null
var _arm: Array[int] = [-1, -1]
var _fore: Array[int] = [-1, -1]
var _hand: Array[int] = [-1, -1]
var _wish: Vector3 = Vector3.ZERO
var _scan_t: float = 0.0
var _idle_t: float = 0.0
var _scan_ms: int = 0
var _mode: Array[int] = [0, 0]
var _point: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _normal: Array[Vector3] = [Vector3.BACK, Vector3.BACK]
var _sent_flags: int = 0
var _sent_point: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _sent_ms: int = 0
# human touch: one decision per wall (not per scan), with a reaction delay. Owner only; puppets get the resulting flags.
const TOUCH_CHANCE: float = 0.6       # chance to put the hand on a new wall
const ONE_HAND_CHANCE: float = 0.3    # wall in front: only one hand
const FORGET_MS: int = 1500           # away this long = the same wall counts as new
var _walls: Array[Dictionary] = []


func _on_setup() -> void:
	_sk = _p.get("_target_skeleton") as Skeleton3D
	if _sk == null:
		enabled = false
		return
	for s in 2:
		var side: String = "Left" if s == 0 else "Right"
		_arm[s] = _find(side + "Arm")
		_fore[s] = _find(side + "ForeArm")
		_hand[s] = _find(side + "Hand")
		if _arm[s] < 0 or _fore[s] < 0 or _hand[s] < 0:
			enabled = false
			return
	var slide_body: SkeletonModifier3D = SlideBody.new()   # local and remote players
	slide_body.name = "SlideBody"
	slide_body.set("player", _p)
	_sk.add_child(slide_body)
	for i in _sk.get_child_count():
		if _sk.get_child(i) is PoseCache:
			_sk.move_child(slide_body, _sk.get_child(i).get_index())
			break
	var fx: Node = SlideFx.new()   # sound, dust, camera shake
	fx.set("player", _p)
	_p.add_child(fx)
	_mod = Modifier.new()
	_mod.name = "EnvContact"
	_sk.add_child(_mod)
	for i in _sk.get_child_count():
		if _sk.get_child(i) is PoseCache:
			_sk.move_child(_mod, _sk.get_child(i).get_index())   # before PoseCache
			break


func _find(short: String) -> int:
	for p in Modifier.PREFIXES:
		var id: int = _sk.find_bone(p + short)
		if id >= 0:
			return id
	return -1


func velocity_step(_delta: float, _on_floor: bool, world_dir: Vector3) -> void:
	_wish = world_dir


func physics_step(delta: float) -> void:
	if _mod == null or _p.get("is_puppet") == true:
		return
	_scan_ms = Time.get_ticks_msec()
	var speed: float = Vector2(_p.velocity.x, _p.velocity.z).length()
	_idle_t = _idle_t + delta if speed < 0.15 and _wish.length() < 0.1 else 0.0
	_scan_t -= delta
	if _scan_t > 0.0:
		return
	_scan_t = T.CONTACT_SCAN_S
	if _allowed(speed):
		_scan()
	else:
		_mode = [0, 0]
	_publish()


func frame_step(_delta: float) -> void:
	# physics_step stopped (climb, slide, swim, knock...): tell the others to let go
	if _sent_flags != 0 and Time.get_ticks_msec() - _scan_ms > 400:
		_mode = [0, 0]
		_publish()


func _allowed(speed: float) -> bool:
	for flag: String in ["_dead", "_knocked", "_rolling", "swimming", "car_busy", "weapon_aim"]:
		if _p.get(flag) == true:
			return false
	if not (_p as CharacterBody3D).is_on_floor():
		return false
	var wc: Node = _p.get_node_or_null("Weapons")
	if wc != null and wc.get("equipped") == true:
		return false
	return speed <= (T.CONTACT_STUMBLE_SPEED if _stumbling() else T.CONTACT_MAX_SPEED)


func _stumbling() -> bool:
	var hub: Variant = _p.get("_mv_hub")
	if hub == null:
		return false
	var reaction: Object = hub.get_module("reaction")
	if reaction == null:
		return false
	var steps: Object = reaction.get("_steps")
	return steps != null and bool(steps.call("is_running"))


func _bone_pos(id: int) -> Vector3:
	return _sk.global_transform * _sk.get_bone_global_pose(id).origin


func _scan() -> void:
	var shoulder: Array[Vector3] = [_bone_pos(_arm[0]), _bone_pos(_arm[1])]
	var right: Vector3 = shoulder[1] - shoulder[0]
	right.y = 0.0
	if right.length() < 0.01:
		_mode = [0, 0]
		return
	right = right.normalized()
	var fwd: Vector3 = Vector3.UP.cross(right)
	var stumble: bool = _stumbling()
	var found: Array[Dictionary] = [{}, {}]
	var front: Array[bool] = [false, false]
	var side_dist: Array[float] = [99.0, 99.0]
	for s in 2:
		var side: Vector3 = right * (-1.0 if s == 0 else 1.0)
		var reach: float = _bone_pos(_fore[s]).distance_to(shoulder[s]) + _bone_pos(_hand[s]).distance_to(_bone_pos(_fore[s]))
		var from: Vector3 = shoulder[s] + Vector3.DOWN * T.CONTACT_HAND_DROP
		var ahead: Dictionary = _ray(from, fwd, reach)
		if not ahead.is_empty():
			var d: float = from.distance_to(ahead["position"])
			var pushing: bool = _wish.length() > 0.1 and _wish.dot(-(ahead["normal"] as Vector3)) > 0.6
			if d <= T.CONTACT_FRONT_DIST or pushing or stumble:
				found[s] = ahead
				front[s] = true
				continue
		var beside: Dictionary = _ray(from, side, reach)
		if not beside.is_empty():
			found[s] = beside
			side_dist[s] = from.distance_to(beside["position"])
	# beside: one hand only (the nearer wall)
	if not found[0].is_empty() and not found[1].is_empty() and not front[0] and not front[1]:
		found[1 if side_dist[0] <= side_dist[1] else 0] = {}

	var now: int = Time.get_ticks_msec()
	for s in 2:
		if found[s].is_empty():
			_mode[s] = 0
			continue
		var n: Vector3 = found[s]["normal"]
		var p: Vector3 = found[s]["position"]
		var gap: float = (shoulder[s] - p).dot(n)
		if not front[s] and _idle_t >= T.CONTACT_LEAN_DELAY and gap <= T.CONTACT_LEAN_GAP and _p.get("_is_crouched") != true:
			_mode[s] = 2
		elif not stumble and not _wants_touch(s, p, n, front[0] and front[1], now):   # a stumble always catches itself
			_mode[s] = 0
			continue
		else:
			_mode[s] = 1   # the hand only rests: the point names the wall, the modifier slides the hand along it with the body
		_point[s] = p
		_normal[s] = n


## True when this hand should be on this wall now. Same plane (seen recently) = same decision.
func _wants_touch(side: int, p: Vector3, n: Vector3, both: bool, now: int) -> bool:
	_walls = _walls.filter(func(w: Dictionary) -> bool: return now - int(w["seen"]) < FORGET_MS)
	for w in _walls:
		if (w["n"] as Vector3).dot(n) > 0.95 and absf((p - (w["p"] as Vector3)).dot(n)) < 0.2:
			w["seen"] = now
			w["p"] = p
			return bool(w["hands"][side]) and now >= int(w["at"][side])
	var touch: bool = randf() < TOUCH_CHANCE
	var hands: Array[bool] = [touch, touch]
	if touch and both and randf() < ONE_HAND_CHANCE:
		hands[randi() % 2] = false
	var first: int = now + randi_range(80, 300)
	var at: Array[int] = [first, first]
	at[randi() % 2] += randi_range(60, 180)   # the two hands never land together
	_walls.append({"n": n, "p": p, "seen": now, "hands": hands, "at": at})
	return false


## Only fixed world geometry (walls, pillars, doors): no cars, loose objects or people. {} when nothing usable.
func _ray(from: Vector3, dir: Vector3, length: float) -> Dictionary:
	var body := _p as CharacterBody3D
	var q := PhysicsRayQueryParameters3D.create(from, from + dir * length, 1, [body.get_rid()])
	var hit: Dictionary = body.get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty() or not (hit["collider"] is StaticBody3D or hit["collider"] is CSGShape3D or hit["collider"] is GridMap):
		return {}
	if absf((hit["normal"] as Vector3).y) > 0.35:
		return {}
	return hit


func _publish() -> void:
	var flags: int = _mode[0] | (_mode[1] << 2)
	_mod.call("set_contact", flags, _point[0], _normal[0], _point[1], _normal[1], T.CONTACT_SCAN_S * 3.0)
	var now: int = Time.get_ticks_msec()
	var changed: bool = flags != _sent_flags
	if flags != 0:
		# only a change of the wall plane matters (walking along it does not)
		changed = changed or absf((_point[0] - _sent_point[0]).dot(_normal[0])) > 0.05 or absf((_point[1] - _sent_point[1]).dot(_normal[1])) > 0.05
	var repeat: bool = flags != 0 and now - _sent_ms >= int(T.CONTACT_RESEND_S * 1000.0)
	if not (repeat or (changed and (now - _sent_ms >= 150 or flags == 0))):
		return
	_sent_flags = flags
	_sent_point = [_point[0], _point[1]]
	_sent_ms = now
	if _p.is_inside_tree():
		_p.get_tree().call_group("lan_net", "send_contact", flags, _point[0], _normal[0], _point[1], _normal[1])


## REMOTE body: the state its owner sent.
func play_remote(flags: int, pl: Vector3, nl: Vector3, pr: Vector3, nr: Vector3) -> void:
	if _mod != null and enabled:
		_mod.call("set_contact", flags, pl, nl, pr, nr, T.CONTACT_RESEND_S * 2.5)


func reset() -> void:
	_mode = [0, 0]
	_idle_t = 0.0
	_walls.clear()
	if _mod != null:
		_mod.call("clear")
	if _sent_flags != 0:
		_publish()


func on_disabled() -> void:
	reset()
