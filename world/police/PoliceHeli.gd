class_name PoliceHeli
extends Node3D
## Police section 8 (6 stars): the police helicopter. The real Helicopter.tscn is used as a PUPPET (net_puppet = true, no physics: it follows poses we feed
## through net_apply, like another player's helicopter). It circles the player at ALT m, turns its nose to him and fires the 2 minigun barrels in bursts.
## Created / removed by PoliceDirector.

const SCENE := "res://vehicles/helicopter/Helicopter.tscn"
const ALT: float = 26.0
const RADIUS: float = 30.0
const ORBIT_RATE: float = 0.30
const SPEED: float = 0.5            # follow rate (1/s): how hard it steers to its spot (the speed below still caps it)
const MAX_SPEED: float = 30.0       # m/s: a real helicopter is not a rocket (about 108 km/h): a fast car can outrun it
const ACCEL: float = 9.0            # m/s^2
const SPAWN_DIST: float = 380.0     # m: it arrives from far away, it never appears next to the player
const SIGHT: float = 55.0           # m (flat): it sees him only this close AND with a clear line (PoliceDirector._intel_heli)
const SEARCH_START: float = 2.0     # s after it lost sight it still flies to where he was going, then it searches a growing circle
const SEARCH_R0: float = 18.0
const SEARCH_GROW: float = 4.0      # m/s
const SEARCH_MAX: float = 130.0
const BURST_ON: float = 1.4
const BURST_OFF: float = 1.8
const RATE: float = 9.0
const HIT_CHANCE: float = 0.30
const DAMAGE: float = 9.0
const RANGE: float = 80.0
const MUZZLES: Array[Vector3] = [Vector3(0.975, 0.66, 1.06), Vector3(-0.975, 0.66, 1.06)]

var goal := Vector3.ZERO            # where it flies to: what it KNOWS (the player's real place only while it sees him)
var goal_vel := Vector3.ZERO
var real := Vector3.ZERO            # the player's real place (PoliceDirector): used only while `sees`
var real_vel := Vector3.ZERO
var sees: bool = false
const HP_MAX: float = 2200.0          # strong: the player's helicopter has 600 (18 per bullet); a rocket takes ROCKET_DMG
const BULLET_DMG: float = 18.0        # per bullet whatever the weapon (as the player's helicopter): about 120 hits
const ROCKET_DMG: float = 1100.0
var hp: float = HP_MAX
var dead: bool = false
var _dead_t: float = 0.0
var _last := Vector3.ZERO
var _last_v := Vector3.ZERO
var _unseen: float = 0.0
var _known: bool = false
var player: Node3D = null
var _h: Node3D = null
var _a: float = randf() * TAU
var _pos := Vector3.ZERO
var _vel := Vector3.ZERO
var _t: float = 0.0
var _burst: float = 0.0
var _cool: float = 0.0
var _side: int = 0
var _leaving: bool = false
var _net_t: float = 0.0
var _lift: float = 0.0              # extra altitude it climbs while a building is in its way
const CLEAR_R: float = 9.0          # m: rotor radius + margin: it keeps this far from walls / roofs


static func spawn(parent: Node, near: Vector3) -> PoliceHeli:
	var ps := ResourceTrace.load_res(SCENE) as PackedScene
	if ps == null:
		push_warning("PoliceHeli: scene not found " + SCENE)
		return null
	var p := PoliceHeli.new()
	p.name = "PoliceHeli"
	var h := ps.instantiate() as Node3D
	h.set("net_puppet", true)   # BEFORE it enters the tree: no physics, no boarding, no blade kills
	h.set_meta("police_owner", p)   # HeliDamage sends every hit here: the police helicopter has its own health
	p._h = h
	var ang: float = randf() * TAU
	p._pos = near + Vector3(cos(ang), 0.0, sin(ang)) * SPAWN_DIST + Vector3.UP * (ALT + 30.0)   # far away: it flies in, it does not pop up next to him
	p.real = near
	p._last = near
	p.add_to_group("police_heli")   # the minimap shows it
	parent.add_child(p)
	p.add_child(h)
	return p


func leave() -> void:
	_leaving = true


## Hits on the helicopter (HeliDamage routes bullets and blasts here; amount >= 5000 = a rocket). At 0 hp it explodes and falls out of the sky.
func take_damage(amount: float) -> void:
	if dead:
		return
	hp -= ROCKET_DMG if amount >= 5000.0 else BULLET_DMG
	if hp <= 0.0:
		dead = true
		_dead_t = 0.0
		if _h != null and is_instance_valid(_h):
			_h.call("_explode")
			var ch = _h.get("chassis")
			if ch != null:
				(ch as CollisionObject3D).collision_layer = 0
				(ch as CollisionObject3D).collision_mask = 0
			_h.visible = false   # the burning wreck is gone, the fire ball and the black smoke stay (HeliDamage._boom_fx)


var _gate: AiRate.Gate = AiRate.Gate.new()   # AI rate (see AiRate)


func _physics_process(delta: float) -> void:
	delta = _gate.step(delta)
	if delta <= 0.0:
		return
	var _tm: int = GameMonitor.t0()
	_physics_process_timed(delta)
	GameMonitor.t1("PoliceHeli._physics_process", _tm)


func _physics_process_timed(delta: float) -> void:
	if _h == null or not is_instance_valid(_h):
		queue_free()
		return
	if dead:
		_dead_t += delta
		if _dead_t > 40.0:   # the director sends a new one later (it re-spawns it far away)
			queue_free()
		return
	_t += delta
	_update_knowledge(delta)
	var want: Vector3
	if _leaving:
		want = _pos + Vector3(60.0, 60.0, 60.0)
		if _t > 10.0 or _pos.distance_to(goal) > 400.0:
			queue_free()
			return
	else:
		_a += ORBIT_RATE * delta
		want = goal + Vector3(cos(_a), 0.0, sin(_a)) * RADIUS + goal_vel * 0.6
		want.y = goal.y + ALT + _lift
	var dv: Vector3 = ((want - _pos) * SPEED).limit_length(MAX_SPEED)   # the speed it wants, never above MAX_SPEED, reached with a limited acceleration
	_vel = _vel.move_toward(dv, ACCEL * delta)
	_pos += _vel * delta
	_avoid(delta)
	if Vector2(_pos.x - real.x, _pos.z - real.z).length() < 45.0:
		_pos.y = maxf(_pos.y, real.y + 14.0)   # never lower than this above him: it cannot sink into his car or the road
	var to: Vector3 = goal - _pos
	to.y = 0.0
	var nose: Vector3 = to.normalized() if to.length() > 0.5 else Vector3.FORWARD
	var basis := Basis.looking_at(nose, Vector3.UP) * Basis(Vector3.UP, PI)   # the model's nose is +Z
	var xf := Transform3D(basis, _pos)
	_net_t -= delta
	if _net_t <= 0.0:
		_net_t = 0.05
		_h.call("net_apply", [xf, 1.0, true, false, false, null, false, false, false, NetInterp.clock(), _vel])
	if _leaving or player == null or not is_instance_valid(player):
		return
	_fire(delta, xf)


## The helicopter is a puppet (no physics): without this it flew INTO buildings and shot from inside them. Rays ahead / aside / below keep it out of
## walls: it slows, slides along the wall and climbs over the roof (_lift) until the way is free.
func _avoid(delta: float) -> void:
	var space := get_world_3d().direct_space_state
	var ex: Array[RID] = PoliceGun.skip.duplicate()
	if _h != null and is_instance_valid(_h):
		var ch: Variant = _h.get("chassis")
		if ch is CollisionObject3D:
			ex.append((ch as CollisionObject3D).get_rid())
	var blocked: bool = false
	var sp: float = _vel.length()
	if sp > 0.5:
		var dir: Vector3 = _vel / sp
		var look: float = minf(sp * 1.5, 30.0) + CLEAR_R
		for ang in [0.0, 0.6, -0.6]:
			var d: Vector3 = dir.rotated(Vector3.UP, ang)
			var q := PhysicsRayQueryParameters3D.create(_pos, _pos + d * look, 1)
			q.exclude = ex
			q.hit_from_inside = true
			var hit: Dictionary = space.intersect_ray(q)
			if hit.is_empty():
				continue
			blocked = true
			var n: Vector3 = hit["normal"]
			n.y = 0.0
			n = n.normalized() if n.length() > 0.1 else -d
			var dist: float = _pos.distance_to(hit["position"])
			_vel = _vel.slide(n) * 0.9
			if dist < CLEAR_R:
				_pos += n * (CLEAR_R - dist)   # pushed out of the wall
	var dq := PhysicsRayQueryParameters3D.create(_pos, _pos + Vector3.DOWN * (CLEAR_R + 4.0), 1)
	dq.exclude = ex
	dq.hit_from_inside = true
	var dh: Dictionary = space.intersect_ray(dq)
	if not dh.is_empty():   # a roof right under it
		_pos.y = move_toward(_pos.y, (dh["position"] as Vector3).y + CLEAR_R + 2.0, 20.0 * delta)
	if blocked:
		_lift = minf(_lift + 18.0 * delta, 120.0)
	else:
		_lift = maxf(_lift - 5.0 * delta, 0.0)


## What the helicopter knows. While it sees him (PoliceDirector sets `sees`) it follows him exactly; when it loses sight it flies to where he was heading,
## then searches a growing circle around that place. A car that gets out of its sight (roofs, tunnels, distance) shakes it off.
func _update_knowledge(delta: float) -> void:
	if sees:
		_last = real
		_last_v = real_vel
		_unseen = 0.0
		_known = true
		goal = real
		goal_vel = real_vel
		return
	_unseen += delta
	_known = false
	var guess: Vector3 = _last + Vector3(_last_v.x, 0.0, _last_v.z) * minf(_unseen, 4.0)
	if _unseen < SEARCH_START:
		goal = guess
	else:
		var r: float = clampf(SEARCH_R0 + (_unseen - SEARCH_START) * SEARCH_GROW, SEARCH_R0, SEARCH_MAX)
		var a: float = _a * 0.6
		goal = guess + Vector3(cos(a), 0.0, sin(a)) * r
	goal_vel = Vector3.ZERO


func _fire(delta: float, xf: Transform3D) -> void:
	_cool = maxf(_cool - delta, 0.0)
	if not sees:
		return   # it shoots only at what it sees
	_burst -= delta
	if _burst <= -BURST_OFF:
		_burst = BURST_ON
	if _burst <= 0.0 or _cool > 0.0:
		return
	var d: float = _pos.distance_to(real)
	var at: Vector3 = real + Vector3.UP * 1.0
	var from: Vector3 = xf * MUZZLES[_side]
	if d > RANGE or not PoliceGun.clear(self, from, at):
		return
	_cool = 1.0 / RATE
	_side = 1 - _side
	PoliceGun.mg(get_tree().current_scene, player, from, at, HIT_CHANCE, DAMAGE)
