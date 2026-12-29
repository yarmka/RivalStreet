class_name PoliceCop
extends Node3D
## Police section 3: ONE patrol cop = the player's own body (player/Player.tscn in puppet mode, like the FPS bots): the same walk / run /
## strafe / aim animations, the same ragdoll when he dies, the same pistol in his hands and the same hit boxes. Look: PoliceOutfit
## (blue shirt, black trousers, "POLICE" on the belly). Group "police" (+ "radar_target": red dot on the minimap).
## This section gives the BODY and its basic controls; the thinking (chasing, ramming, SWAT...) comes in the next sections:
##   go_to(pos, mode &"walk"/&"run"/&"sprint") / stop_moving() / set_look(yaw, aim) / clear_look()
##   fire_at(target: Node3D) -> true if a shot was fired (hit chance = accuracy; a hit hurts the local player and counts as a police hit)
##   take_hit(damage, zone, dir, shooter) -> bullets of the player call it (the HitBox bot_owner hook). Shooting a cop = crime "shoot_cop",
##   killing one = "kill_cop". kill() -> ragdoll, the corpse is removed after CORPSE_TIME s.
## Movement here is simple: straight to the target with a side-step around walls; the street routing is PoliceFootAI (section 5).
##   exit_car(car) (section 5) = gets out of a TrafficCar with the real Exiting_Car.fbx animation (like CarNet._net_puppet); signal exited at the end.

signal died(cop: Node)
signal arrived
signal exited

const PLAYER_SCENE = preload("res://player/Player.tscn")
const WC = preload("res://weapons/controller/WeaponController.gd")
const WeaponSfx = preload("res://ui/WeaponSfx.gd")
const BulletFx = preload("res://weapons/BulletFx.gd")
const GameSfx = preload("res://audio/GameSfx.gd")

const MAX_HP: float = 100.0
const EXIT_ANIM: bool = false          # the exit-car clip is off (crashes): the cop appears beside the door
const SPEEDS := {&"walk": 1.6, &"run": 4.8, &"sprint": 7.0, &"dash": 9.5}
const AIM_CLIPS := {
	&"idle": "res://assets/animations/Idle_Crouching_Aiming.fbx",
	&"crouch_right": "res://assets/animations/Walk_Crouching_Forward_Right.fbx",
	&"run": "res://assets/animations/Rifle_Run.fbx",
	&"walk": "res://assets/animations/Walk_With_Rifle.fbx",
}
const AIM_KEY := "police_aim_"
static var _aim_cache: Dictionary = {}   # skeleton path + clip -> retargeted Animation
var _aim_cur: StringName = &""
var _aim_on: bool = false
const ARRIVE_DIST: float = 1.0
const GROUND_RAY_UP: float = 1.2
const GROUND_RAY_DOWN: float = 3.0
const CORPSE_TIME: float = 12.0
const MAX_CORPSES: int = 5            # more ragdoll corpses than this at once: the oldest ones go at once (each ragdoll is a heavy physics body)
## false = a dead cop does NOT turn into a ragdoll: he vanishes at once together with the weapon in his hand (cheap, no floating gun).
## true = the old behaviour (limp ragdoll body for CORPSE_TIME s).
const DEATH_RAGDOLL: bool = true
const FIRE_INTERVAL: float = 0.34
const PISTOL_DMG_MUL: float = 0.65     # on top of WeaponController.ZONE_DAMAGE
const WORLD_MASK: int = 1
const CLIP_EXIT := "res://assets/animations/Exiting_Car.fbx"
const EXIT_KEY := "police_exit_car"
const SEAT_LOCAL := Vector3(0.42, 0.0, -0.25)     # car space, x is mirrored by the exit side (front = -Z)
const DOOR_LOCAL := Vector3(1.55, 0.0, -0.35)
const SEAT_FLOOR_Y: float = 0.3

var hp: float = MAX_HP * 2.5
var alive: bool = true
var facing: float = 0.0
var aiming: bool = false
var rpg: bool = false                  # section 8: carries an RPG (the director fires its rockets)
var swat: bool = false                 # section 7: SWAT = swat skin, rifle, tougher, hits 50% of shots
var dmg_mul: float = PISTOL_DMG_MUL
var fire_interval: float = FIRE_INTERVAL
var accuracy: float = 0.78             # 0..1 chance that a shot hits (SWAT gets a much higher one later)
var body: CharacterPlayer = null
var weapon: String = "pistol"
var last_attacker: Node = null

var squad_role: StringName = &"chase"   # PoliceDirector squad role: front / flank_l / flank_r / rear / fire / tyre / gunner
var acc_mul: float = 1.0               # multiplies `accuracy` (a gunner shooting from a fast car aims worse)
var mount_car: Node3D = null           # window gunner: the police car this cop rides in (half his body out of the window)
var mount_side: float = 1.0            # +1 = right window, -1 = left window
var mount_off := Vector3(0.88, -0.1, -0.3)   # car space (x is mirrored by mount_side): where the gunner stands
var _vel: Vector3 = Vector3.ZERO
var _target: Vector3 = Vector3.ZERO
var _has_target: bool = false
var _mode: StringName = &"run"
var _look_on: bool = false
var _look_yaw: float = 0.0
var _gait: float = 0.0
var _speed_smooth: float = 0.0
var _strafe_blend: Vector2 = Vector2(0.0, -1.0)
var _state: StringName = &"locomotion"
var _fire_t: float = 0.0
var _corpse_t: float = 0.0
var exiting: bool = false              # section 5: playing the exit-car animation (no walking / shooting meanwhile)
var _x_t: float = 0.0
var _x_len: float = 0.0
var _x_o0 := Vector3.ZERO              # cop node position at the start / end of the clip
var _x_o1 := Vector3.ZERO
var _x_yaw: float = 0.0


## Creates a cop standing at `pos` (feet), looking along yaw.
static func spawn(parent: Node, pos: Vector3, yaw: float, as_swat: bool = false) -> PoliceCop:
	var c := PoliceCop.new()
	if as_swat:
		c.swat = true
		c.weapon = "m4"
		c.accuracy = 0.62
		c.hp = 340.0
		c.dmg_mul = 0.9
		c.fire_interval = 0.2
	parent.add_child(c)
	c.global_position = c.ground_point(pos)
	c.face(yaw)
	return c


## Background build (after the map is open): the heavy Player body is NOT made inside one frame. begin_staged() adds an empty cop (no body, no
## groups, hidden, far under the map); finish_build_staged() then does ONE small step per calm frame (instantiate, add, skin, outfit, low-poly, weapon,
## exit clip). A step waits while the last frame was slow, so the build never lands on top of a frame that is already late.
var staged: bool = false


static func begin_staged(parent: Node, as_swat: bool) -> PoliceCop:
	var c := PoliceCop.new()
	c.staged = true
	if as_swat:
		c.swat = true
		c.weapon = "m4"
		c.accuracy = 0.62
		c.hp = 340.0
		c.dmg_mul = 0.9
		c.fire_interval = 0.2
	c.visible = false
	parent.add_child(c)
	c.set_physics_process(false)
	c.set_process(false)
	c.global_position = Vector3(0.0, -400.0, 0.0)
	return c


## Waits 2 frames, then more while the last frame took over 22 ms (at most 90 frames). False = the cop left the tree (map change): stop building.
func _gap() -> bool:
	for _i in 2:
		if not is_inside_tree():
			return false
		await get_tree().process_frame
	var waited: int = 0
	while is_inside_tree() and get_process_delta_time() > 0.022 and waited < 90:
		waited += 1
		await get_tree().process_frame
	return is_inside_tree()


func finish_build_staged() -> bool:
	if not await _gap():
		return false
	body = PLAYER_SCENE.instantiate()
	body.is_puppet = true
	if not await _gap():
		if is_instance_valid(body) and not body.is_inside_tree():
			body.free()
		body = null
		return false
	add_child(body)   # the Player's own _ready runs here
	body.set_meta("pname", "Police")
	if not await _gap():
		return false
	body.puppet_set_skin(&"swat" if swat else &"ybot")
	if not await _gap():
		return false
	if swat:
		PoliceOutfit.add_label(body)
	else:
		PoliceOutfit.apply_patrol(body)
	if not await _gap():
		return false
	PoliceOutfit.make_low(body)
	if not await _gap():
		return false
	var hb: Variant = body.get("_puppet_hitbox")
	if hb != null:
		hb.set("bot_owner", self)
	var wc: Node = body.get_node_or_null("Weapons")
	if wc != null:
		wc.call("puppet_weapon", weapon)
	_push_anim(0.0)
	face(facing)
	if not await _gap():
		return false
	_ensure_exit_clip()
	return true


## Section 9 (pooling): a living cop that is no longer needed is parked (hidden, no processing, not in the groups) and reused instead of building a new Player body.
var parked: bool = false


func _exit_tree() -> void:
	if exiting:   # removed in the middle of the clip (map change): not a crash
		PoliceGuard.end_after("exit_anim", 0.5)


func park() -> void:
	parked = true
	unmount()
	_stop_aim_clip()
	if exiting:
		_end_exit(false)
	stop_moving()
	clear_look()
	_offscreen = false
	_light = false
	set_far(false)
	_apply_rest()
	rpg = false
	weapon = "m4" if swat else "pistol"
	remove_from_group("police")
	remove_from_group("radar_target")
	visible = false
	set_physics_process(false)
	set_process(false)
	global_position = Vector3(0.0, -400.0, 0.0)
	_set_sleep(true)


## Parked cop: animation / weapon / footsteps off. The body itself is NOT process-disabled: that removes and re-adds its physics
## bones and joints, which can crash the physics engine natively.
func _set_sleep(s: bool) -> void:
	if body == null:
		return
	if body._anim_tree != null:
		body._anim_tree.active = not s
	if not s:
		_offscreen = false
	_set_mods(not s)   # a parked cop (hidden, far under the map) must not run his head-look / IK / retarget modifiers 60 times a second
	var wc: Node = body.get_node_or_null("Weapons")
	if wc != null:
		wc.process_mode = Node.PROCESS_MODE_DISABLED if s else Node.PROCESS_MODE_ALWAYS
	var steps: Node = body.get_node_or_null("Footsteps")
	if steps != null:
		steps.process_mode = Node.PROCESS_MODE_DISABLED if s else Node.PROCESS_MODE_INHERIT


var _is_far: bool = false
var _shadow: bool = true
var _mods: Array = []               # the SkeletonModifier3D nodes THIS cop switched off (only those are switched back on)
var _mods_off: bool = false
var _offscreen: bool = false
var _light: bool = false            # PoliceLod: a mannequin is drawn instead of the heavy body (the body sleeps hidden)


## The skeleton modifiers of the body (head look, foot / hand IK, step-up, body reaction, turn twist, retarget...) are GDScript that runs every frame
## whether the cop is seen or not, and the Player body is NOT process-disabled (see _set_sleep). Off = they stop; on = exactly the ones that were
## active come back. The animation itself is untouched, so the cop is in the right pose again the moment they return.
func _set_mods(on: bool) -> void:
	if body == null:
		return
	if on:
		if not _mods_off:
			return
		_mods_off = false
		for m in _mods:
			if is_instance_valid(m):
				(m as SkeletonModifier3D).active = true
		_mods.clear()
	else:
		if _mods_off:
			return
		_mods_off = true
		_mods.clear()
		for n in body.find_children("*", "SkeletonModifier3D", true, false):
			var sm := n as SkeletonModifier3D
			if sm != null and sm.active:
				sm.active = false
				_mods.append(sm)


## PoliceDirector._cull_tick: not in the camera's view (and not close): the cop is only LOGIC (position, ground, shooting, hit box).
## No drawing (body hidden), no animation tree, no skeleton modifiers, no weapon / footstep nodes, no pose push. A cop in a car,
## leaving a car or parked is left alone. When he is in view again everything returns and the animation continues from the pose he had.
func set_offscreen(off: bool) -> void:
	if body == null or not alive or parked or off == _offscreen:
		return
	if off and (exiting or mount_car != null):
		return
	_offscreen = off
	_set_mods(not (off or _light))
	_apply_rest()
	if not off:
		_wake_pose()


## PoliceLod: light = the heavy body sleeps hidden (no animation / modifiers / weapon nodes) and a shared mannequin is drawn for him.
## Hit boxes, shooting, AI and movement are untouched. Never for a cop in a car, leaving one, parked or dead.
func set_light(on: bool) -> void:
	if body == null or on == _light or not alive or parked:
		return
	if on and (exiting or mount_car != null):
		return
	_light = on
	_set_mods(not (_light or _offscreen))
	_apply_rest()
	if not on:
		_wake_pose()


## He is drawn as the full body again (back in view / no longer a mannequin): the pose is written at once, so he never shows the
## stiff rest pose for a few frames.
func _wake_pose() -> void:
	if body == null or not alive or parked or _offscreen or _light:
		return
	_push_anim(_vel.length())
	body.puppet_anim_tick(0.1)


## True while PoliceLod must draw his mannequin.
func draws_light() -> bool:
	return _light and alive and not parked and not _offscreen and not exiting and mount_car == null


## The mannequin's transform: feet position + facing, with a small bob / lean while he moves (no animation cost).
func light_xform(t: float) -> Transform3D:
	var p: Vector3 = global_position
	var sp: float = clampf(_vel.length() / 4.0, 0.0, 1.0)
	var b := Basis(Vector3.UP, facing)
	if sp > 0.05:
		p.y += absf(sin(t * 9.0 + float(get_instance_id() % 7))) * 0.05 * sp
		b = b * Basis(Vector3.RIGHT, -0.12 * sp)
	return Transform3D(b, p)


## One place decides what runs: far (frozen pose, still drawn) or off screen (nothing drawn, nothing animated).
func _apply_rest() -> void:
	if body == null:
		return
	var hidden_body: bool = _offscreen or _light
	var rest: bool = _is_far or hidden_body
	if body._anim_tree != null and not exiting:
		body._anim_tree.active = not rest
	for n in ["Weapons", "Footsteps"]:
		var node: Node = body.get_node_or_null(n)
		if node != null:
			node.process_mode = Node.PROCESS_MODE_DISABLED if rest else (Node.PROCESS_MODE_ALWAYS if n == "Weapons" else Node.PROCESS_MODE_INHERIT)
	body.visible = not hidden_body


var _hurt_ms: int = -100000
var _tick: int = randi() % 12
var _avoid_dir := Vector3.ZERO


## Shot a moment ago: even a patrol cop looks for cover (PoliceFootAI).
func is_hurt() -> bool:
	return Time.get_ticks_msec() - _hurt_ms < 6000


func set_shadow(on: bool) -> void:
	if on == _shadow or body == null:
		return
	_shadow = on
	for m in body.find_children("*", "MeshInstance3D", true, false):
		(m as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if on else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


## Far from the camera: the pose is frozen (no animation / weapon / footstep cost); it still moves, is seen and can be shot.
func set_far(f: bool) -> void:
	if f == _is_far or body == null or not alive:
		return
	_is_far = f
	_apply_rest()


## Removes a corpse safely: the ragdoll simulation is stopped BEFORE the physics bones are freed.
static var recycle_hook: Callable = Callable()   # set by PoliceDirector: a dead cop goes back to the parked pool instead of being freed


func remove_corpse() -> void:
	remove_from_group("police_corpse")
	visible = false
	if _dead_rig != null and is_instance_valid(_dead_rig):
		_dead_rig.visible = false
	_dead_rig = null
	_dead_hand = null
	var wc0: Node = body.get_node_or_null("Weapons") if body != null else null
	if wc0 != null:
		wc0.process_mode = Node.PROCESS_MODE_DISABLED   # unpark() switches it back on
	set_physics_process(false)
	if body != null and body.puppet_dead and recycle_hook.is_valid() and is_inside_tree():
		# Pooling (log 2026-12-09: a new cop = 140 ms, +128 nodes, +4910 objects every 3 s after a fight): the corpse is revived (ragdoll
		# stopped, hitbox / animation back, same call the network avatars use on respawn) and parked under the map for the next pursuit.
		_corpse_t = 0.0
		body.puppet_revive()
		recycle_hook.call(self)
		return
	if body != null and body._ragdoll != null:
		body._ragdoll.stop()
	queue_free()


func unpark(pos: Vector3, yaw: float) -> void:
	parked = false
	_set_sleep(false)
	_hurt_ms = -100000
	_avoid_dir = Vector3.ZERO
	hp = 420.0 if swat else MAX_HP * 2.5
	alive = true
	exiting = false
	squad_role = &"chase"
	acc_mul = 1.0
	mount_car = null
	_fire_t = 0.0
	_vel = Vector3.ZERO
	add_to_group("police")
	add_to_group("radar_target")
	visible = true
	set_physics_process(true)
	set_process(true)
	global_position = ground_point(pos)
	face(yaw)
	if body != null:
		var wc: Node = body.get_node_or_null("Weapons")
		if wc != null:
			wc.call("puppet_weapon", weapon)
		if body._anim_tree != null:
			body._anim_tree.active = true
		_push_anim(0.0)


func _ready() -> void:
	name = "PoliceCop"
	if staged:
		return   # built piece by piece over many frames (finish_build_staged); not in any group until unpark()
	add_to_group("police")
	add_to_group("radar_target")
	if swat:
		add_to_group("swat")
	body = PLAYER_SCENE.instantiate()
	body.is_puppet = true
	add_child(body)
	body.set_meta("pname", "Police")
	if swat:
		body.puppet_set_skin(&"swat")   # black SWAT skin; the small "POLICE" text (white) is added like the patrol cops
		PoliceOutfit.add_label(body)
	else:
		body.puppet_set_skin(&"ybot")
		PoliceOutfit.apply_patrol(body)
	PoliceOutfit.make_low(body)   # cops: simplified body (~35 % of the player's triangles), same skeleton / animations / hit boxes
	var hb: Variant = body.get("_puppet_hitbox")
	if hb != null:
		hb.set("bot_owner", self)   # the player's bullets call take_hit() on this cop (no network)
	var wc: Node = body.get_node_or_null("Weapons")
	if wc != null:
		wc.call("puppet_weapon", weapon)
	_push_anim(0.0)
	face(facing)


func ground_point(pos: Vector3) -> Vector3:
	if not is_inside_tree():
		return pos
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(pos + Vector3.UP * 1.5, pos + Vector3.DOWN * 3.0, WORLD_MASK)
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		q = PhysicsRayQueryParameters3D.create(pos + Vector3.UP * 6.0, pos + Vector3.DOWN * 40.0, WORLD_MASK)
		hit = space.intersect_ray(q)
	if hit.is_empty():
		return pos
	return (hit["position"] as Vector3) + Vector3(0.0, 0.02, 0.0)


func eye() -> Vector3:
	return global_position + Vector3(0.0, 1.62, 0.0)


func chest() -> Vector3:
	return global_position + Vector3(0.0, 1.3, 0.0)


func is_alive() -> bool:
	return alive


func face(yaw: float) -> void:
	facing = yaw
	if body != null:
		body.visual_root.global_rotation.y = yaw + deg_to_rad(body.model_yaw_degrees)   # the same as Player._face_yaw


# ───────────── controls ─────────────

func go_to(pos: Vector3, mode: StringName = &"run") -> void:
	_target = pos
	_mode = mode
	_has_target = true


func stop_moving() -> void:
	_has_target = false


func is_moving() -> bool:
	return _vel.length() > 0.3


## Look along yaw (like the player's camera). aim = combat pose (strafe animation, pistol raised).
func set_look(yaw: float, aim: bool = true) -> void:
	_look_on = true
	_look_yaw = yaw
	aiming = aim


func clear_look() -> void:
	_look_on = false
	aiming = false


func look_at_point(p: Vector3, aim: bool = true) -> void:
	var d := p - global_position
	set_look(atan2(-d.x, -d.z), aim)


# ───────────── window gunner (rides in a police car) ─────────────

## Rides in `car` as its window gunner: stands at `off` (car space, x mirrored by `side`), upper body out of the window, aims at what look_at_point() says.
func mount(car: Node3D, side: float, off: Vector3) -> void:
	mount_car = car
	mount_side = side
	mount_off = off
	squad_role = &"gunner"
	_has_target = false
	_vel = Vector3.ZERO
	exiting = false
	_tick_mounted(0.0)


func unmount() -> void:
	if mount_car == null:
		return
	mount_car = null
	acc_mul = 1.0
	squad_role = &"chase"
	clear_look()


func _tick_mounted(delta: float) -> void:
	if not is_instance_valid(mount_car):
		mount_car = null
		return
	global_position = mount_car.global_transform * Vector3(mount_off.x * mount_side, mount_off.y, mount_off.z)
	var out_yaw: float = float(mount_car.get("heading")) - mount_side * PI * 0.5   # looks out of his window
	var f: float = lerp_angle(facing, _look_yaw if _look_on else out_yaw, 1.0 - exp(-12.0 * delta))
	face(f)
	if _is_far or body == null:
		return
	_set_motion(Vector3.ZERO, f, delta)
	body.puppet_anim_tick(delta)


## World-only ray for shots / sight; a gunner's own car is ignored.
func _ray(from: Vector3, to: Vector3) -> PhysicsRayQueryParameters3D:
	var q := PoliceGun.ray(from, to)
	if mount_car != null and mount_car is CollisionObject3D:
		var ex: Array[RID] = q.exclude.duplicate()
		ex.append((mount_car as CollisionObject3D).get_rid())
		q.exclude = ex
	return q


## Free line (world only) from the eye to `to`.
func sees_point(to: Vector3) -> bool:
	return get_world_3d().direct_space_state.intersect_ray(_ray(eye(), to)).is_empty()


# ───────────── frame ─────────────

var _gate: AiRate.Gate = AiRate.Gate.new()   # AI rate (see AiRate)
var _lazy_dt: float = 0.0


func _physics_process(delta: float) -> void:
	delta = _gate.step(delta)
	if delta <= 0.0:
		return
	# perf: a walking cop nobody can see moves on every 2nd AI tick, with the skipped time added
	if alive and not exiting and mount_car == null and (_offscreen or _light or _is_far) and _lazy_dt <= 0.0:
		_lazy_dt = delta
		return
	delta += _lazy_dt
	_lazy_dt = 0.0
	var _tm: int = GameMonitor.t0()
	_physics_process_timed(delta)
	GameMonitor.t1("PoliceCop._physics_process (كل شرطي راجل)", _tm)


func _physics_process_timed(delta: float) -> void:
	if not alive:
		_corpse_t += delta
		_follow_weapon()
		if _corpse_t >= CORPSE_TIME:
			remove_corpse()
		return
	if exiting:
		_tick_exit(delta)
		return
	_fire_t = maxf(0.0, _fire_t - delta)
	if mount_car != null:
		_tick_mounted(delta)
		return
	var desired := Vector3.ZERO
	if _has_target:
		var to := _target - global_position
		to.y = 0.0
		if to.length() <= ARRIVE_DIST:
			_has_target = false
			arrived.emit()
		else:
			if _tick % (8 if (_light or _is_far or _offscreen) else 4) == 0 or _avoid_dir == Vector3.ZERO:   # wall check 15 times a second is enough
				_avoid_dir = _avoid(to.normalized())
			desired = _avoid_dir * float(SPEEDS.get(_mode, 4.2))
	if _tick % (12 if (_light or _is_far or _offscreen) else 6) == 0:
		_push = _separation()
		if _push != Vector3.ZERO and not space_free(_push.normalized()):
			_push = Vector3.ZERO
	desired += _push
	_vel = _vel.lerp(desired, 1.0 - exp(-8.0 * delta))
	global_position += _vel * delta
	_tick += 1
	var every: int = 6 if (_is_far or _offscreen) else (8 if _light else 2)
	if _tick % every == 0:
		_snap_to_ground(14.0, delta * float(every))
	var yaw: float = _look_yaw if _look_on else (atan2(-_vel.x, -_vel.z) if _vel.length() > 0.4 else facing)
	var f: float = lerp_angle(facing, yaw, 1.0 - exp(-10.0 * delta))
	face(f)
	if _is_far or _offscreen or _light:
		return   # nobody sees the pose: no gait / animation work, only the position and the shooting
	_set_motion(_vel, f, delta)
	if body != null:
		body.puppet_anim_tick(delta)


## Looks ahead with three feelers (both shoulders at knee height + the chest) and takes the free direction closest to the wish;
## it keeps turning to the same side around an obstacle, so it never shakes left / right against a corner.
var _turn_side: float = 1.0
var _push := Vector3.ZERO


func space_free(d: Vector3) -> bool:
	return _feel(get_world_3d().direct_space_state, d)


func _avoid(dir: Vector3) -> Vector3:
	var space := get_world_3d().direct_space_state
	for ang in [0.0, 30.0, 60.0, 95.0, 135.0]:
		for s in [_turn_side, -_turn_side]:
			var d: Vector3 = dir.rotated(Vector3.UP, deg_to_rad(float(ang) * s))
			if _feel(space, d):
				if ang > 0.0:
					_turn_side = s
				return d
			if ang == 0.0:
				break
	return Vector3.ZERO


func _feel(space: PhysicsDirectSpaceState3D, d: Vector3) -> bool:
	var side: Vector3 = d.cross(Vector3.UP) * 0.34
	for f in [[side, 0.55], [-side, 0.55], [Vector3.ZERO, 1.25]]:
		var from: Vector3 = global_position + (f[0] as Vector3) + Vector3.UP * float(f[1])
		if not space.intersect_ray(PoliceGun.ray(from, from + d * 1.7)).is_empty():
			return false
	return true


## Cops never stand inside each other.
static var _sep_frame: int = -1
static var _sep_nodes: Array = []   # the "police" group, fetched once per physics frame for all cops (not one array per cop)


func _separation() -> Vector3:
	var push := Vector3.ZERO
	var fr: int = Engine.get_physics_frames()
	if fr != _sep_frame:
		_sep_frame = fr
		_sep_nodes = get_tree().get_nodes_in_group("police")
	for o in _sep_nodes:
		if o == self or not is_instance_valid(o):
			continue
		var away: Vector3 = global_position - (o as Node3D).global_position
		away.y = 0.0
		var l: float = away.length()
		if l < 0.9 and l > 0.01:
			push += away / l * (0.9 - l) * 4.0
	return push.limit_length(2.0)


var _snap_q: PhysicsRayQueryParameters3D = null   # PERF: one query object reused every tick (only from / to change)


func _snap_to_ground(rate: float, delta: float) -> void:
	var space := get_world_3d().direct_space_state
	if _snap_q == null:
		_snap_q = PhysicsRayQueryParameters3D.create(Vector3.ZERO, Vector3.ZERO, WORLD_MASK)
	var q: PhysicsRayQueryParameters3D = _snap_q
	q.from = global_position + Vector3.UP * GROUND_RAY_UP
	q.to = global_position + Vector3.DOWN * GROUND_RAY_DOWN
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return
	var p := global_position
	p.y = move_toward(p.y, (hit["position"] as Vector3).y, rate * delta)
	global_position = p


## The same gait / strafe maths as FpsBot.set_motion (player animations).
func _set_motion(velocity: Vector3, yaw: float, delta: float) -> void:
	if body == null:
		return
	var hv := Vector3(velocity.x, 0.0, velocity.z)
	var speed: float = hv.length()
	_speed_smooth = lerpf(_speed_smooth, speed, 1.0 - exp(-12.0 * delta))
	_gait = lerpf(_gait, float(body.call("_speed_to_gait", _speed_smooth)), 1.0 - exp(-12.0 * delta))
	if _gait < 0.03 and speed < 0.05:
		_gait = 0.0
	var local := Vector3.ZERO
	if speed > 0.05:
		local = Basis(Vector3.UP, yaw).inverse() * hv.normalized()
	var forward: float = -local.z
	var strafe: bool = aiming and speed > 0.05 and forward < (0.93 if _state == &"strafe" else 0.85)
	if strafe:
		if _state != &"strafe":
			_strafe_blend = Vector2(local.x, local.z)
		_strafe_blend = _strafe_blend.lerp(Vector2(local.x, local.z), 1.0 - exp(-14.0 * delta))
		_state = &"strafe"
	else:
		_state = &"locomotion"
	if _aim_clip(speed, local):
		return
	_push_anim(speed)


## Aiming stance clips (Idle_Crouching_Aiming / Walk_Crouching_Forward_Right / Rifle_Run / Walk_With_Rifle). Only while aiming; true = a clip is playing.
func _aim_clip(speed: float, local: Vector3) -> bool:
	if not aiming or exiting or body == null or body.puppet_dead or not alive:
		_stop_aim_clip()
		return false
	var k: StringName = &""
	if speed < 0.3:
		k = &"idle"
	elif -local.z > 0.6:
		k = &"run" if speed > 3.0 else &"walk"
	elif local.x > 0.5:
		k = &"crouch_right"
	else:
		_stop_aim_clip()
		return false
	if not _ensure_aim_clip(k):
		_stop_aim_clip()
		return false
	var ap: AnimationPlayer = body._anim_player
	if not _aim_on:
		body._anim_tree.active = false
		_aim_on = true
	if _aim_cur != k:
		_aim_cur = k
		ap.play(AIM_KEY + String(k), 0.2)
	match k:
		&"run":
			ap.speed_scale = clampf(speed / 5.0, 0.8, 1.7)
		&"walk":
			ap.speed_scale = clampf(speed / 1.6, 0.7, 1.5)
		&"crouch_right":
			ap.speed_scale = clampf(speed / 1.4, 0.7, 1.5)
		_:
			ap.speed_scale = 1.0
	return true


func _stop_aim_clip() -> void:
	if not _aim_on:
		return
	_aim_on = false
	_aim_cur = &""
	if body != null and is_instance_valid(body) and body._anim_player != null:
		body._anim_player.stop()
		body._anim_player.speed_scale = 1.0
		body._anim_tree.active = true


func _ensure_aim_clip(k: StringName) -> bool:
	var ap: AnimationPlayer = body._anim_player
	var sk: Skeleton3D = body._target_skeleton
	if ap == null or sk == null:
		return false
	var lib := ap.get_animation_library(&"")
	if lib == null:
		return false
	var key: String = AIM_KEY + String(k)
	if lib.has_animation(key):
		return true
	var sk_path := String(ap.get_parent().get_path_to(sk))
	var ck: String = sk_path + "|" + key
	if _aim_cache.has(ck):
		lib.add_animation(key, _aim_cache[ck])
		return true
	var scene := ResourceTrace.load_res(String(AIM_CLIPS[k])) as PackedScene
	if scene == null:
		return false
	var root := scene.instantiate()
	var src: Animation = null
	for n in root.find_children("*", "AnimationPlayer", true, false):
		for an in (n as AnimationPlayer).get_animation_list():
			var a := (n as AnimationPlayer).get_animation(an)
			if an != "RESET" and (src == null or a.length > src.length):
				src = a
	if src == null:
		root.queue_free()
		return false
	var clip: Animation = src.duplicate(true)
	root.queue_free()
	for i in clip.get_track_count():
		var old := String(clip.track_get_path(i))
		if old.find(":") >= 0:
			var bone: String = old.get_slice(":", old.get_slice_count(":") - 1)
			clip.track_set_path(i, NodePath(sk_path + ":" + bone))
			if clip.track_get_type(i) == Animation.TYPE_POSITION_3D and bone.ends_with("Hips"):
				var v0: Vector3 = clip.track_get_key_value(i, 0)
				for j in clip.track_get_key_count(i):   # in place: the cop's own movement drives the position
					var v: Vector3 = clip.track_get_key_value(i, j)
					clip.track_set_key_value(i, j, Vector3(v0.x, v.y, v0.z))
	clip.loop_mode = Animation.LOOP_LINEAR
	_aim_cache[ck] = clip
	lib.add_animation(key, clip)
	return true


func _push_anim(speed: float) -> void:
	if body == null or body.puppet_dead:
		return
	var ts_loc: float = float(body.call("_gait_time_scale", _gait))
	var ref: float = maxf(float(body.get("_strafe_ref_speed")), 0.01)
	var snap: Array = [String(_state), _gait, _strafe_blend, ts_loc, speed / ref, 1.0, 0.0, aiming, true, false, weapon]
	body.puppet_apply(snap)


# ───────────── shooting / being shot ─────────────

## One pistol shot at `target` (the local player). Needs a clear line (world only); a hit chance of `accuracy` decides if it lands.
func fire_at(target: Node3D) -> bool:
	if not alive or exiting or _fire_t > 0.0 or target == null or not is_instance_valid(target):
		return false
	var aim: Vector3 = target.global_position + Vector3(0.0, 1.2, 0.0)
	var from: Vector3 = eye()
	var q := _ray(from, aim)
	if not get_world_3d().direct_space_state.intersect_ray(q).is_empty():
		return false   # a wall in between
	var muzzle: Vector3 = from + (aim - from).normalized() * 0.9   # the gun barrel pokes ahead of the head: a barrel through a wall / corner never fires
	if not get_world_3d().direct_space_state.intersect_ray(_ray(muzzle, aim)).is_empty():
		return false
	_fire_t = fire_interval
	var wc: Node = body.get_node_or_null("Weapons") if body != null else null
	if wc != null and not _offscreen and not _light:
		wc.call("puppet_fire")   # flash + fire animation (not drawn off screen)
	_shot_fx(from, aim)   # the gun sound + the whiz of the round past the player's head (always, even when the cop is not drawn)
	var acc: float = accuracy * acc_mul
	if bool(target.get("car_busy")):
		acc = maxf(acc, 0.55)   # a car is a big target: the round lands on it (and damages it); the driver is hit only through broken glass (PoliceGun.hit_player)
	if randf() <= acc and target.has_method("bullet_hit") and not bool(target.get("_dead")):
		var zone: String = "chest" if randf() < 0.8 else ("head" if randf() < 0.3 else "leg")
		if PoliceGun.hit_player(target, from, aim, float(WC.ZONE_DAMAGE.get(zone, 25.0)) * PISTOL_DMG_MUL, zone):
			var w := WantedSystem.of(self)
			if w != null:
				w.note_police_hit()
	return true


## Sound of a police shot: the gun (by distance, like a remote player's shot), the whiz of the round when it passes near the listener, a tracer.
func _shot_fx(from: Vector3, to: Vector3) -> void:
	if not is_inside_tree():
		return
	WeaponSfx.play_remote_shot(self, from, "m4" if weapon != "pistol" else "pistol")
	var dir: Vector3 = (to - from).normalized()
	WeaponSfx.whiz(self, from, to + dir * 40.0)   # the round flies on past the target: it can be heard even when it ends at the player
	var cam := get_viewport().get_camera_3d()
	if cam != null and from.distance_to(cam.global_position) < 90.0:
		BulletFx.tracer(get_tree().current_scene, from, to + dir * 6.0, cam.global_position)


## Section 6: one shot at a tyre of the player's car (`wheel` = world position of the tyre, `idx` = wheel index 0..3). Needs a clear line (world only);
## `hit_chance` (0..1) decides if the tyre loses its air (Car.tyre_shot). Returns true when a shot was fired.
func fire_tyre(car: Node, idx: int, wheel: Vector3, hit_chance: float) -> bool:
	if not alive or exiting or _fire_t > 0.0 or car == null or not is_instance_valid(car) or not car.has_method("tyre_shot"):
		return false
	var from: Vector3 = eye()
	var q := _ray(from, wheel + Vector3.UP * 0.3)
	if not get_world_3d().direct_space_state.intersect_ray(q).is_empty():
		return false
	var muzzle: Vector3 = from + ((wheel + Vector3.UP * 0.3) - from).normalized() * 0.9
	if not get_world_3d().direct_space_state.intersect_ray(_ray(muzzle, wheel + Vector3.UP * 0.3)).is_empty():
		return false
	_fire_t = fire_interval
	var wc: Node = body.get_node_or_null("Weapons") if body != null else null
	if wc != null and not _offscreen and not _light:
		wc.call("puppet_fire")
	_shot_fx(from, wheel + Vector3.UP * 0.3)
	if randf() <= hit_chance:
		car.call("tyre_shot", idx)
	return true


## Hit by the player's car at `spd` m/s: from about 25 km/h it kills.
func run_over(spd: float, dir: Vector3) -> void:
	if not alive or Time.get_ticks_msec() - _hurt_ms < 700:
		return
	_hurt_ms = Time.get_ticks_msec()
	hp -= spd * 16.0
	if spd >= 0.56:
		hp = 0.0   # from 2 km/h any car hit throws him down as a ragdoll (cops have no get-up state: it is the death ragdoll)
	var w := WantedSystem.of(self)
	if w != null:
		w.report("kill_cop" if hp <= 0.0 else "ram_cop")
	if hp <= 0.0:
		kill(dir)
	else:
		global_position = ground_point(global_position + Vector3(dir.x, 0.0, dir.z) * 1.6)


## A bullet of the player (WeaponShooting: HitBox.bot_owner.take_hit). Hurting a cop is a crime; killing one is a worse crime.
func take_hit(damage: float, _zone: String, dir: Vector3, shooter: Node = null) -> void:
	if not alive:
		return
	last_attacker = shooter
	hp -= damage
	_hurt_ms = Time.get_ticks_msec()
	var w := WantedSystem.of(self)
	if w != null:
		w.report("kill_cop" if hp <= 0.0 else "shoot_cop")
	if hp <= 0.0:
		kill(dir)


## An explosion (ExplosionFx._citizens): same call as for citizens (amount, direction, push). Hurting a cop is a crime, killing one is a worse crime.
func blast_hit(amount: float, dir: Vector3, push: float) -> void:
	if not alive or parked:
		return
	hp -= amount
	_hurt_ms = Time.get_ticks_msec()
	var w := WantedSystem.of(self)
	if w != null:
		w.report("kill_cop" if hp <= 0.0 else "shoot_cop")
	if hp <= 0.0:
		kill(dir * push * 0.5)


func kill(dir: Vector3 = Vector3.ZERO) -> void:
	if not alive:
		return
	_offscreen = false
	_light = false
	set_far(false)
	_apply_rest()   # drawn + animated again before the ragdoll starts
	_set_mods(true)   # the ragdoll start expects the modifiers as they are while living
	DeathFlash.at(self, global_position)   # light white flash where a cop dies
	unmount()
	_stop_aim_clip()
	alive = false
	hp = 0.0
	_has_target = false
	if exiting:
		_end_exit(false)
	_vel = Vector3.ZERO
	remove_from_group("police")
	add_to_group("police_corpse")
	remove_from_group("radar_target")
	_trim_corpses()
	if body != null and not DEATH_RAGDOLL:
		_vanish_now()
		died.emit(self)
		return
	if body != null:
		if not PoliceGuard.ok("ragdoll"):   # safe fallback: no physics body, he just disappears
			body.puppet_dead = true
			var hb: Variant = body.get("_puppet_hitbox")
			if hb != null:
				hb.set("collision_layer", 0)
			visible = false
			_corpse_t = CORPSE_TIME - 0.2
			died.emit(self)
			return
		PoliceGuard.begin("ragdoll")
		PoliceGuard.end_after("ragdoll", 3.0)
		body.puppet_die(dir)   # the same death as a player: ragdoll + sound, and nobody can shoot him again
		_grab_weapon()
		if body._ragdoll != null:   # police cars (kinematic) never crush a corpse: that blows up the physics
			for pb in body._ragdoll.bones:
				for pv in get_tree().get_nodes_in_group("police_cars"):
					if pv is PhysicsBody3D:
						pb.add_collision_exception_with(pv)
	died.emit(self)


## Keeps at most MAX_CORPSES ragdoll corpses: the oldest ones are made to leave on their next physics tick.
func _trim_corpses() -> void:
	var dead: Array = get_tree().get_nodes_in_group("police_corpse")
	if dead.size() <= MAX_CORPSES:
		return
	dead.sort_custom(func(a: Node, b: Node) -> bool: return float(a.get("_corpse_t")) > float(b.get("_corpse_t")))
	for i in range(dead.size() - MAX_CORPSES):
		if dead[i] != self:
			dead[i].set("_corpse_t", CORPSE_TIME)


## Death without a ragdoll: the body, the weapon in his hand (rig + muzzle flash) and the hit boxes go away TOGETHER in the same frame,
## so no gun is left floating in the air. The node is then recycled by remove_corpse() a moment later.
func _vanish_now() -> void:
	body.puppet_dead = true
	var hb: Variant = body.get("_puppet_hitbox")
	if hb != null:
		hb.set("collision_layer", 0)
	var wc: Node = body.get_node_or_null("Weapons")
	if wc != null:
		var rig: Variant = wc.get("_rig")
		if rig is Node3D:
			(rig as Node3D).visible = false
		var fl: Variant = wc.get("_flash")
		if fl is Node3D:
			(fl as Node3D).visible = false
		wc.process_mode = Node.PROCESS_MODE_DISABLED
	GameSfx.play_at(body, "player_death", global_position + Vector3(0.0, 1.2, 0.0))
	visible = false
	_corpse_t = CORPSE_TIME - 0.05


var _dead_rig: Node3D = null
var _dead_hand: Node3D = null
var _dead_off := Transform3D.IDENTITY


## Ragdoll death: the weapon stays in his hand. Its rig is frozen relative to the right-hand physical bone and follows it while he tumbles.
func _grab_weapon() -> void:
	_dead_rig = null
	_dead_hand = null
	var wc: Node = body.get_node_or_null("Weapons")
	if wc == null or body._ragdoll == null or body._ragdoll.simulator == null:
		return
	var rig: Variant = wc.get("_rig")
	var hand := body._ragdoll.simulator.get_node_or_null("PB_RightHand") as Node3D
	if not (rig is Node3D) or hand == null or not (rig as Node3D).is_inside_tree():
		return
	_dead_rig = rig as Node3D
	_dead_hand = hand
	_dead_off = hand.global_transform.affine_inverse() * _dead_rig.global_transform
	wc.process_mode = Node.PROCESS_MODE_DISABLED   # no IK / hiding: the rig is moved only by _follow_weapon
	_dead_rig.visible = true


func _follow_weapon() -> void:
	if _dead_rig == null or not is_instance_valid(_dead_rig) or _dead_hand == null or not is_instance_valid(_dead_hand) or not _dead_hand.is_inside_tree():
		return
	_dead_rig.global_transform = _dead_hand.global_transform * _dead_off


# ───────────── section 5: getting out of a car ─────────────

static var _exit_cache: Dictionary = {}   # retargeted once, shared by every cop


## Builds the exit clip on this body once (the same method as CarBoarding._ensure_clip: the first animation of the fbx, retargeted to the skeleton).
func _ensure_exit_clip() -> bool:
	var ap: AnimationPlayer = body._anim_player
	var sk: Skeleton3D = body._target_skeleton
	if ap == null or sk == null:
		return false
	var lib := ap.get_animation_library(&"")
	if lib == null:
		return false
	if lib.has_animation(EXIT_KEY):
		return true
	var sk_path := String(ap.get_parent().get_path_to(sk))
	if _exit_cache.has(sk_path):
		lib.add_animation(EXIT_KEY, _exit_cache[sk_path])
		return true
	var scene := ResourceTrace.load_res(CLIP_EXIT) as PackedScene
	if scene == null:
		push_warning("PoliceCop: animation not found: " + CLIP_EXIT)
		return false
	var root := scene.instantiate()
	var src: Animation = null
	for n in root.find_children("*", "AnimationPlayer", true, false):
		for an in (n as AnimationPlayer).get_animation_list():
			var a := (n as AnimationPlayer).get_animation(an)
			if an != "RESET" and (src == null or a.length > src.length):
				src = a
	if src == null:
		root.queue_free()
		return false
	var clip: Animation = src.duplicate(true)
	root.queue_free()
	for i in clip.get_track_count():
		var old := String(clip.track_get_path(i))
		if old.find(":") >= 0:
			clip.track_set_path(i, NodePath(sk_path + ":" + old.get_slice(":", old.get_slice_count(":") - 1)))
	clip.loop_mode = Animation.LOOP_NONE
	_exit_cache[sk_path] = clip
	lib.add_animation(EXIT_KEY, clip)
	return true


func _hips_world() -> Vector3:
	var sk: Skeleton3D = body._target_skeleton
	var i: int = -1
	for pre in ["mixamorig_", "mixamorig:", "mixamorig", ""]:
		i = sk.find_bone(pre + "Hips")
		if i >= 0:
			break
	if i < 0:
		for b in sk.get_bone_count():
			if sk.get_bone_name(b).ends_with("Hips"):
				i = b
				break
	return sk.global_transform * sk.get_bone_global_pose(i).origin if i >= 0 else Vector3.ZERO


func _seek_exit(t: float) -> void:
	body._anim_player.seek(t, true)
	body._target_skeleton.force_update_all_bone_transforms()


## Gets out of `car_node` (a TrafficCar: front = -Z, node.heading). The body is placed in the seat and the Exiting_Car clip plays; the clip's own
## hip movement is kept, the start / end are blended onto the seat and the spot beside the door (the same idea as CarPassengers._pass_exit_begin).
## No clip / skeleton: the cop is simply put beside the door. The cop stays 'exiting' (no walking, no shooting) until the clip ends.
func exit_car(car_node: Node3D) -> void:
	if body == null or not alive or car_node == null:
		return
	_stop_aim_clip()
	var yaw: float = float(car_node.get("heading"))
	face(yaw)
	var xf: Transform3D = car_node.global_transform
	if not EXIT_ANIM or not PoliceGuard.ok("exit_anim") or not _ensure_exit_clip():
		var side_pos: Vector3 = xf * Vector3(-2.3, 0.0, DOOR_LOCAL.z)   # clear of the car (the Tiger is wide)
		global_position = ground_point(side_pos)
		exited.emit()
		return
	PoliceGuard.begin("exit_anim")
	var ap: AnimationPlayer = body._anim_player
	body._anim_tree.active = false
	ap.play(EXIT_KEY)
	ap.pause()
	_x_len = ap.get_animation(EXIT_KEY).length
	var t1: float = maxf(_x_len - 0.02, 0.1)
	# which side does the clip leave towards? (measured on the hips: start vs end, relative to the car's right)
	var vr_pos: Vector3 = body.visual_root.global_position
	_seek_exit(0.0)
	var off0: Vector3 = _hips_world() - vr_pos
	_seek_exit(t1)
	var off1: Vector3 = _hips_world() - vr_pos
	var disp: Vector3 = off1 - off0
	disp.y = 0.0
	var side: float = -1.0 if disp.dot(xf.basis.x) < 0.0 else 1.0
	var seat: Vector3 = xf * Vector3(SEAT_LOCAL.x * side, 0.0, SEAT_LOCAL.z)
	var door: Vector3 = xf * Vector3(DOOR_LOCAL.x * side, 0.0, DOOR_LOCAL.z)
	var gy: float = ground_point(door).y
	var vr_delta: Vector3 = vr_pos - global_position   # body's visual root relative to this node
	_x_o0 = Vector3(seat.x - off0.x, xf.origin.y + SEAT_FLOOR_Y, seat.z - off0.z) - vr_delta
	_x_o1 = Vector3(door.x - off1.x, gy, door.z - off1.z) - vr_delta
	_x_yaw = yaw + side * PI * 0.5 * -1.0   # looks away from the car at the end (like CarPassengers._pass_force_out)
	_x_t = 0.0
	exiting = true
	_has_target = false
	_vel = Vector3.ZERO
	global_position = _x_o0
	_seek_exit(0.0)


func _tick_exit(delta: float) -> void:
	_x_t += delta
	var t1: float = maxf(_x_len - 0.02, 0.1)
	var k: float = clampf(_x_t / t1, 0.0, 1.0)
	_seek_exit(minf(_x_t, t1))
	global_position = _x_o0.lerp(_x_o1, k)
	if k >= 1.0:
		_end_exit(true)


func _end_exit(finished: bool) -> void:
	if exiting:
		PoliceGuard.end_after("exit_anim", 0.5)
	exiting = false
	if body != null:
		body._anim_player.stop()
		body._anim_tree.active = true
		if finished:
			global_position = ground_point(global_position)
			face(_x_yaw)
			_push_anim(0.0)
	if finished:
		exited.emit()
