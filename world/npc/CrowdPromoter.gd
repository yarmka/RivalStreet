extends Node
## Hands the background walkers (CrowdField, 220 cheap MultiMesh people) over to REAL citizens (NpcActor: skeleton, animation, AI, hit zones) when it matters:
##  * NEAR: every walker within PROMOTE_DIST of the player becomes a real citizen that starts on the walker's route, at his position, walking his way.
##    When that citizen is clean (full health, no reaction, not hurt) and farther than DEMOTE_DIST, he is parked again and the walker goes on from where he stood.
##    Cost = the size of the pool (at most _max_live real citizens at once), never the 220.
##  * SHOT: a bullet that touches a far walker (CrowdField.bullet_test) turns him into a real citizen on the spot (shot_hit), the bullet hits his normal zones
##    (head / chest / abdomen / arm / leg), and from there he is a normal citizen: flinch, flee, die as a ragdoll with the skeleton back.
##  * A citizen that died frees its walker slot: the walker comes back after a while, out of sight (CrowdField.kill_walker / _respawn).
## The real citizens made here are local to this device (net_id 0: nothing of them is sent to other players; every player has his own crowd).
## They live in NpcManager._actors, so LOD, wall culling, avoidance and the aim reactions treat them like the 14 citizens, but NpcManager does not refill them.
## Built by NpcManager together with the CrowdField.

const GS = preload("res://ui/GameSettings.gd")
const PROMOTE_DIST: float = 70.0     # a walker the player LOOKS AT and closer than this becomes a real citizen (weak GPUs: PROMOTE_DIST_WEAK)
const PROMOTE_DIST_WEAK: float = 45.0
const DEMOTE_DIST: float = 95.0      # a clean real citizen farther than this goes back to being a walker
const UNSEEN_DEMOTE: float = 0.8     # a clean citizen the player has not looked at for this long goes back to being (frozen) data
const UNSEEN_SLEEP: float = 1.0      # a hurt / fleeing one that is not looked at for this long is frozen completely (hidden, no brain, no hit zones)
const RETIRE_DIST: float = 95.0      # a hurt citizen this far away (or after RETIRE_TIME) is removed, his walker returns later
const RETIRE_TIME: float = 150.0
const TICK: float = 0.25
const POOL_EVERY: float = 0.6        # one spare real citizen is built this often (through the shared build slot) until the pool is full
const PARK := Vector3(0.0, -650.0, 0.0)
const ZONE_SHAPE: Dictionary = {"head": 0, "chest": 1, "abdomen": 2, "arm": 3, "leg": 5}   # shape index of each zone in NpcHitBox (HitBox.gd order)

var _mgr: Node = null                # NpcManager
var _crowd: Node = null              # CrowdField
var _pool: Array = []                # parked NpcActors ready to be put on the street
var _live: Dictionary = {}           # walker index -> {"actor": NpcActor, "t": seconds hurt}
var _rng := RandomNumberGenerator.new()
var _t: float = 0.0
var _build_t: float = 0.0
var _next_model: int = 0
var _max_live: int = 28
var _pool_target: int = 14
var _promote_dist: float = PROMOTE_DIST


func setup(mgr: Node, crowd: Node) -> void:
	_mgr = mgr
	_crowd = crowd
	_rng.randomize()
	var weak: bool = GS.is_weak_gpu()
	_max_live = 12 if weak else 28
	_pool_target = 6 if weak else 14
	_promote_dist = PROMOTE_DIST_WEAK if weak else PROMOTE_DIST
	crowd.set("promoter", self)


func has_live() -> bool:
	return not _live.is_empty()


func _exit_tree() -> void:
	for a in _pool:
		if is_instance_valid(a):
			a.queue_free()
	_pool.clear()
	_live.clear()


func _process(delta: float) -> void:
	if _mgr == null or not is_instance_valid(_mgr) or _crowd == null or not is_instance_valid(_crowd):
		return
	if bool(_mgr.call("_npcs_off")):
		return
	_build_t += delta
	if _pool.size() < _pool_target and _build_t >= POOL_EVERY and _mgr.get("_map") != null and (_mgr.get("_queue") as Array).is_empty() and PoliceGuard.take_build_slot():
		_build_t = 0.0
		var a: NpcActor = _build()
		if a != null:
			_pool.append(a)
	_t -= delta
	if _t <= 0.0:
		_t = TICK
		_tick()


func _build() -> NpcActor:
	var ids: Array = NpcCatalog.ids()
	if ids.is_empty():
		return null
	var a: NpcActor = NpcActor.new()
	_mgr.add_child(a)
	var id: int = int(ids[_next_model % ids.size()])
	_next_model += 1
	if a.setup(id, 0, 0.0, _rng):
		a.park(PARK)
		return a
	a.queue_free()
	return null


func _tick() -> void:
	var pl := get_tree().get_first_node_in_group("player") as Node3D
	if pl == null:
		return
	var ap: Vector3 = NpcWorld.anchor_pos(get_tree(), pl)
	var pp := Vector2(ap.x, ap.z)
	for key in _live.keys():
		var i: int = int(key)
		var e: Dictionary = _live[key]
		var a := e["actor"] as NpcActor
		if a == null or not is_instance_valid(a):
			_live.erase(key)
			_crowd.call("kill_walker", i, _rng.randf_range(40.0, 80.0))
			continue
		if a.is_dead():
			_live.erase(key)   # the corpse stays where it fell and vanishes by itself; the walker comes back later
			_crowd.call("kill_walker", i, _rng.randf_range(60.0, 110.0))
			continue
		var d: float = Vector2(a.global_position.x, a.global_position.z).distance_to(pp)
		var asleep: bool = bool(e.get("sleep", false))
		var seen: bool = bool(_crowd.call("in_view", a.global_position)) if not asleep else bool(_crowd.call("in_view", e["pos"]))
		if seen:
			e["unseen"] = 0.0
			if asleep:
				_wake(e, a)
				asleep = false
		else:
			e["unseen"] = float(e.get("unseen", 0.0)) + TICK
		if asleep:
			continue                      # frozen: no timers, no retire, nothing
		if _is_clean(a):
			e["t"] = 0.0
			if d > DEMOTE_DIST or float(e["unseen"]) >= UNSEEN_DEMOTE:
				_demote(i, a)
		else:
			if float(e["unseen"]) >= UNSEEN_SLEEP and not a.is_down():
				_sleep(e, a)
				continue
			e["t"] = float(e["t"]) + TICK
			if d > RETIRE_DIST or float(e["t"]) > RETIRE_TIME:
				_retire(i, a)
	if _live.size() >= _max_live or _pool.is_empty():
		return
	for w in _crowd.call("walkers_near", pp, _promote_dist):
		if _live.size() >= _max_live or _pool.is_empty():
			break
		if not bool(_crowd.call("in_view", _crowd.call("walker_pos", int(w)))):
			continue                      # only what the player looks at is made real
		_promote(int(w), false)


## Unhurt and calm: safe to turn back into a walker without anybody noticing.
func _is_clean(a: NpcActor) -> bool:
	if a.hp < NpcActor.MAX_HP - 0.5 or a.reaction() != NpcActor.React.NONE or a.is_down():
		return false
	if float(a.get("_bleed_t")) > 0.0 or float(a.get("_limp_t")) > 0.0 or float(a.get("_hit_stun")) > 0.0:
		return false
	if float(a.get("_panic_delay")) >= 0.0 or bool(a.get("_hop_active")):
		return false
	return true


func _actors() -> Array:
	return _mgr.get("_actors")


func _promote(i: int, force_build: bool) -> NpcActor:
	var a: NpcActor = null
	while a == null and not _pool.is_empty():
		var c = _pool.pop_back()
		if is_instance_valid(c):
			a = c as NpcActor
	if a == null:
		if not force_build:
			return null
		a = _build()   # a shot at a far walker with an empty pool: build one now (one citizen, once)
		if a == null:
			return null
	var src: int = int(_crowd.call("walker_src", i))
	var s: float = float(_crowd.call("walker_s", i))
	var dir: int = int(_crowd.call("walker_dir", i))
	a.unpark(src, s, _rng)
	a.set("_dir", float(dir))
	a.call("_apply_transform", 0.0, true)
	a.call("_play_for_speed", true)
	a.set_lod(NpcActor.Lod.NEAR)
	a.set_cull(0)
	_crowd.call("set_hidden", i, true)
	_actors().append(a)
	_live[i] = {"actor": a, "t": 0.0}
	return a


func _demote(i: int, a: NpcActor) -> void:
	var src: int = a.current_route()
	var s: float = float(a.get("_s"))
	var dir: int = 1 if float(a.get("_dir")) >= 0.0 else -1
	_live.erase(i)
	_actors().erase(a)
	a.park(PARK)
	_pool.append(a)
	_crowd.call("adopt", i, src, s, dir)


## A hurt / fleeing citizen the player does not look at: frozen completely (hidden, no AI, no physics, no hit zones) where he stands.
func _sleep(e: Dictionary, a: NpcActor) -> void:
	e["sleep"] = true
	e["pos"] = a.global_position
	_actors().erase(a)
	a.sleep()


func _wake(e: Dictionary, a: NpcActor) -> void:
	e["sleep"] = false
	e["unseen"] = 0.0
	a.wake()
	_actors().append(a)


func _retire(i: int, a: NpcActor) -> void:
	_live.erase(i)
	_actors().erase(a)
	a.queue_free()
	_crowd.call("kill_walker", i, _rng.randf_range(30.0, 60.0))


## CrowdField._shot: the bullet segment from..to touches walker i at parameter t. He becomes a real citizen now and the bullet gets a physics-style hit
## dictionary on that citizen's hit zone (WeaponController._resolve_shot then does the damage, blood and flinch exactly as for any citizen). {} = no hit.
func shot_hit(i: int, from: Vector3, to: Vector3, t: float) -> Dictionary:
	var wp: Vector3 = _crowd.call("walker_pos", i)
	var a: NpcActor = _promote(i, true)
	if a == null:
		return {}
	var hb = a.get("_hitbox")
	if hb == null or not is_instance_valid(hb):
		return {}
	var pos: Vector3 = from.lerp(to, t)
	var rel: float = pos.y - wp.y
	var zone: String = "chest"
	if rel < 0.82:
		zone = "leg"
	elif rel < 1.15:
		zone = "abdomen"
	elif rel < 1.5:
		zone = "chest"
	else:
		zone = "head"
	if zone != "head" and zone != "leg" and Vector2(pos.x - wp.x, pos.z - wp.z).length() > 0.22:
		zone = "arm"
	var dir: Vector3 = (to - from).normalized()
	return {"collider": hb, "shape": int(ZONE_SHAPE[zone]), "position": pos, "normal": -dir, "face_index": -1}
